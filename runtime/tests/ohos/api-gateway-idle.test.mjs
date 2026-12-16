// Real Cordis, WebServer, gateway and WebSockets; only interval time is controlled.
// Connection admission is an explicit peer fixture, not an authentication test.
import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { once } from 'node:events';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
if (!prefix) throw new Error('Set DSH_TEST_PREFIX or DSH_PREFIX to the pinned patched runtime');
const require = createRequire(join(resolve(prefix), 'package.json'));
const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
const [{ Context }, { WebServer }, { TypertGatewayService }, { REMOTE_STREAM_MUX_PATH }, { Peer }] = await Promise.all([
  load('cordis'), load('dsh-host-webserver'), load('dsh-api-gateway'), load('dsh-api-gateway/stream-protocol'),
  load('dsh-client-connection'),
]);
const { default: WebSocket } = await import(pathToFileURL(require.resolve('ws')));

async function until(predicate, message) {
  const deadline = performance.now() + 2000;
  while (!predicate()) {
    if (performance.now() >= deadline) throw new Error(message);
    await new Promise(resolve => setTimeout(resolve, 5));
  }
}

async function fixture(t, { heartbeatIntervalMs = 2000 } = {}) {
  const ctx = new Context(), clients = [], peers = new Set(), timers = new Map();
  let fired = 0, disposed = false;
  t.mock.timers.enable({ apis: ['setInterval'] });
  const set = globalThis.setInterval, clear = globalThis.clearInterval;
  t.mock.method(globalThis, 'setInterval', (callback, ms, ...args) => {
    const tracked = ms === 2000 || ms === 60000;
    const timer = set(() => { if (tracked) fired++; callback(...args); }, ms);
    if (tracked) timers.set(timer, ms);
    return timer;
  });
  t.mock.method(globalThis, 'clearInterval', timer => { timers.delete(timer); return clear(timer); });
  const dispose = async () => {
    if (disposed) return;
    disposed = true;
    for (const client of clients) client.socket.terminate();
    await ctx.fiber.dispose();
  };
  t.after(async () => {
    try { await dispose(); }
    finally { t.mock.restoreAll(); t.mock.timers.reset(); }
  });
  ctx.provide('typert', {});
  ctx.provide('remoteAccess', {});
  ctx.provide('connection', { rpc: { intercept() { return () => {}; } } });
  ctx.on('webserver/authorize', request => {
    assert.equal(request.transport, 'upgrade');
    assert.equal(request.url.pathname, REMOTE_STREAM_MUX_PATH);
    const peer = new Peer(ctx, { principal: { kind: 'owner' } });
    peers.add(peer);
    peer.signal.addEventListener('abort', () => peers.delete(peer), { once: true });
    request.socket.once('close', () => { void peer.dispose(); });
    return { kind: 'allow', peer };
  });
  await ctx.plugin(WebServer, { host: '127.0.0.1', port: 0, compression: 'none' }).await();
  const gatewayConfig = { streamInboxBytes: 262144, websocketCompression: 'none' };
  if (heartbeatIntervalMs !== null) gatewayConfig.websocketHeartbeatIntervalMs = heartbeatIntervalMs;
  const gateway = ctx.plugin(TypertGatewayService, gatewayConfig);
  await gateway.await();
  return {
    ctx, dispose, retireGateway: () => gateway.dispose(), tick: ms => t.mock.timers.tick(ms),
    pauseUpgrade() {
      const arrived = Promise.withResolvers(), resume = Promise.withResolvers();
      ctx.on('webserver/upgrade', async (_req, _socket, _head, _peer, next) => {
        arrived.resolve();
        await resume.promise;
        await next();
      });
      return { arrived: arrived.promise, resume: resume.resolve };
    },
    fired: () => fired, timers: () => timers.size, timerIntervals: () => [...timers.values()], peers: () => peers.size,
    async open(options = {}) {
      const socket = new WebSocket(ctx.webServer.getOrigin().replace('http:', 'ws:') + REMOTE_STREAM_MUX_PATH, options);
      const client = { socket, pings: 0, closed: false };
      clients.push(client);
      socket.on('ping', () => client.pings++);
      socket.on('close', () => { client.closed = true; });
      await once(socket, 'open');
      return client;
    },
    async close(client) {
      const closed = once(client.socket, 'close');
      client.socket.close();
      await closed;
      await new Promise(resolve => setImmediate(resolve));
    },
  };
}

test('gateway has no idle heartbeat before its first WebSocket', async t => {
  const f = await fixture(t);
  f.tick(60000);
  assert.equal(f.fired(), 0);
  assert.equal(f.timers(), 0);
});

test('last WebSocket close stops all heartbeat callbacks during an idle minute', async t => {
  const f = await fixture(t), client = await f.open();
  assert.equal(f.timers(), 1);
  f.tick(2000);
  await until(() => client.pings === 1, 'first real ping not received');
  await f.close(client);
  await until(() => f.peers() === 0, 'peer scope did not retire');
  const before = f.fired();
  f.tick(60000);
  assert.equal(f.fired() - before, 0, 'an empty gateway must not wake every two seconds');
  assert.equal(f.timers(), 0);
});

test('two clients share one heartbeat and reconnect starts one fresh heartbeat', async t => {
  const f = await fixture(t), first = await f.open(), second = await f.open();
  assert.equal(f.timers(), 1);
  f.tick(2000);
  await until(() => first.pings === 1 && second.pings === 1, 'both sockets must receive a ping');
  await f.close(first);
  assert.equal(f.timers(), 1, 'the remaining live socket still needs heartbeat');
  f.tick(2000);
  await until(() => second.pings === 2, 'remaining socket lost heartbeat');
  await f.close(second);
  await until(() => f.peers() === 0, 'both peer scopes did not retire');
  const before = f.fired();
  f.tick(60000);
  assert.equal(f.fired() - before, 0);
  const third = await f.open();
  assert.equal(f.timers(), 1);
  f.tick(1999);
  assert.equal(third.pings, 0);
  f.tick(1);
  await until(() => third.pings === 1, 'reconnected socket lost heartbeat');
  assert.equal(f.fired() - before, 1);
  await f.close(third);
  await until(() => f.peers() === 0, 'reconnected peer did not retire');
  assert.equal(f.timers(), 0);
});

test('unresponsive socket is still terminated after the existing missed-heartbeat bound', async t => {
  const f = await fixture(t), client = await f.open({ autoPong: false });
  f.tick(2000);
  await until(() => client.pings === 1, 'first ping missing');
  f.tick(2000);
  await until(() => client.pings === 2, 'second ping missing');
  assert.equal(client.closed, false);
  f.tick(2000);
  await until(() => client.closed && f.peers() === 0, 'unresponsive peer was not terminated');
  const before = f.fired();
  f.tick(60000);
  assert.equal(f.fired() - before, 0);
  assert.equal(f.timers(), 0);
});

test('gateway disposal closes live sockets and cancels its heartbeat', async t => {
  const f = await fixture(t), client = await f.open();
  await f.retireGateway();
  await until(() => client.closed && f.peers() === 0, 'socket survived gateway disposal');
  const before = f.fired();
  f.tick(60000);
  assert.equal(f.fired() - before, 0);
  assert.equal(f.timers(), 0);
  assert.equal(f.peers(), 0);
});

test('a captured upgrade resumed after gateway disposal cannot restart heartbeat', async t => {
  const f = await fixture(t);
  // The public waterfall delays dispatch after WebServer captures the real route.
  const upgrade = f.pauseUpgrade();
  const pending = f.open();
  pending.catch(() => {});
  await upgrade.arrived;
  assert.equal(f.peers(), 1, 'the upgrade passed public authorization before being paused');
  await f.retireGateway();
  assert.equal(f.ctx.webServer.upgrades.has(REMOTE_STREAM_MUX_PATH), false);
  upgrade.resume();
  // A retired route may close the carrier or let the closed ws acceptor answer 503.
  await assert.rejects(pending, error => error.code === 'ECONNRESET'
    || error.message === 'Unexpected server response: 503');
  await until(() => f.peers() === 0, 'late upgrade peer was not released');
  f.tick(60000);
  assert.equal(f.fired(), 0);
  assert.equal(f.timers(), 0);
});

test('default gateway config relaxes heartbeat to 60s for direct loopback clients and stops on close', async t => {
  const f = await fixture(t, { heartbeatIntervalMs: null }), client = await f.open();
  assert.deepEqual(f.timerIntervals(), [60000]);
  f.tick(59999);
  assert.equal(f.fired(), 0);
  assert.equal(client.pings, 0);
  f.tick(1);
  await until(() => client.pings === 1, 'loopback client did not receive 60s ping');
  assert.equal(f.fired(), 1);
  await f.close(client);
  await until(() => f.peers() === 0, 'loopback peer did not retire');
  assert.equal(f.timers(), 0);
  f.tick(120000);
  assert.equal(f.fired(), 1);
});

test('default gateway config upgrades to 2s heartbeat while a forwarded client is connected and relaxes back to 60s', async t => {
  const f = await fixture(t, { heartbeatIntervalMs: null });
  const local = await f.open();
  assert.deepEqual(f.timerIntervals(), [60000]);
  const forwarded = await f.open({ headers: { 'x-forwarded-for': '203.0.113.7' } });
  assert.deepEqual(f.timerIntervals(), [2000]);
  f.tick(2000);
  await until(() => local.pings === 1 && forwarded.pings === 1, 'mixed clients missed 2s ping');
  await f.close(forwarded);
  await until(() => f.peers() === 1, 'forwarded peer did not retire');
  assert.deepEqual(f.timerIntervals(), [60000]);
  const before = f.fired();
  f.tick(59999);
  assert.equal(f.fired() - before, 0);
  f.tick(1);
  await until(() => local.pings === 2, 'remaining loopback client lost 60s heartbeat');
  await f.close(local);
  await until(() => f.peers() === 0, 'remaining loopback peer did not retire');
  assert.equal(f.timers(), 0);
});

test('gateway disposal with multiple live sockets never restarts heartbeat mid-teardown', async t => {
  const f = await fixture(t, { heartbeatIntervalMs: null });
  const first = await f.open(), second = await f.open();
  assert.deepEqual(f.timerIntervals(), [60000]);
  await f.retireGateway();
  await until(() => first.closed && second.closed && f.peers() === 0, 'sockets survived disposal');
  assert.equal(f.timers(), 0);
  f.tick(120000);
  assert.equal(f.fired(), 0);
});
