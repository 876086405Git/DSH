// Real rc.1 WebServer, Connection, Peer, Cordis and WebSocket. The credential
// verifier is controlled; no SSH server or remote bootstrap is modeled here.
import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { once } from 'node:events';
import { mkdir, mkdtemp, rm } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { networkInterfaces, tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const prefix = process.env.DSH_PREFIX;
const entry = process.env.DSH_BRIDGE_ENTRY
  ?? fileURLToPath(new URL('../bridge/dsh-go-bridge/lib/index.js', import.meta.url));
const root = '/dsh-go/v1/exec-hosts';
const saved = {id: 'desk', name: 'Saved computer', host: '192.0.2.1', port: 22,
  user: 'owner', hostKeyType: 'ssh-ed25519', hostKeyFingerprint: 'SHA256:fixture'};
const options = {skip: !prefix && 'Set DSH_PREFIX to the rc.1 packages', concurrency: false, timeout: 5000};
let modules, runtime, priorHome;
after(async () => {
  if (!runtime) return;
  if (priorHome === undefined) delete process.env.DSH_HOME;
  else process.env.DSH_HOME = priorHome;
  await rm(runtime, {recursive: true, force: true});
});

async function load() {
  const require = createRequire(join(resolve(prefix), 'package.json'));
  const engine = name => import(pathToFileURL(require.resolve(name)).href);
  const [{Context}, {default: WebServer}, Connection, {default: WebSocket}, {default: Registry}, Bridge] = await Promise.all([
    engine('@deepseek-ai/cordis'), engine('@deepseek-ai/dsh-host-webserver'),
    engine('@deepseek-ai/dsh-client-connection'), engine('ws'), engine('@deepseek-ai/dsh-exec-host'),
    import(pathToFileURL(resolve(entry)).href),
  ]);
  runtime = await mkdtemp(join(tmpdir(), 'dsh-app-exec-host-routes-'));
  priorHome = process.env.DSH_HOME;
  process.env.DSH_HOME = join(runtime, 'home');
  await mkdir(process.env.DSH_HOME);
  return {Context, WebServer, Connection, WebSocket, Registry, Bridge};
}

async function fixture(t, {enabled = true, pause = false, registry = false} = {}) {
  const {Context, WebServer, Connection, WebSocket, Registry, Bridge} = await (modules ??= load());
  const ctx = new Context(), clients = [];
  const arrived = Promise.withResolvers(), release = Promise.withResolvers();
  t.after(async () => {
    release.resolve();
    for (const ws of clients) ws.terminate();
    await ctx.fiber.dispose();
  });
  await ctx.plugin(WebServer, {host: '127.0.0.1', port: 0, compression: 'none'});
  await ctx.plugin(Connection);
  if (registry) {
    ctx.provide('profileContext', {installAnchor: join(resolve(prefix), 'package.json')});
    await ctx.plugin(Registry);
  }
  const owner = ctx.connection.createPeer({principal: {kind: 'owner'}});
  const guest = ctx.connection.createPeer({principal: {kind: 'guest'}});
  ctx.connection.authentication.register({authenticate(request) {
    const value = request.headers instanceof Headers
      ? request.headers.get('authorization') : request.headers.authorization;
    if (value === 'Bearer route-owner') return owner;
    if (value === 'Bearer route-guest') return guest;
  }});
  let held = false;
  if (pause) ctx.on('webserver/upgrade', async (_req, _socket, _head, _peer, next) => {
    if (!held) { held = true; arrived.resolve(); await release.promise; }
    await next();
  });
  const mount = () => ctx.plugin(Bridge, {persist: false, appExecHosts: enabled});
  const bridge = await mount();
  const request = (path = root, token = 'route-owner', method = 'GET') =>
    fetch(ctx.webServer.getOrigin() + path, {method, headers: token ? {authorization: `Bearer ${token}`} : {}});
  function connect({token = 'route-owner', localAddress} = {}) {
    const ws = new WebSocket(ctx.webServer.getOrigin().replace('http:', 'ws:') + root + '/channel', {
      headers: token ? {authorization: `Bearer ${token}`} : {}, localAddress,
    });
    clients.push(ws);
    const messages = [], waiting = [];
    ws.on('message', bytes => {
      const frame = JSON.parse(bytes.toString());
      const index = waiting.findIndex(item => item.type === frame.type);
      if (index < 0) messages.push(frame);
      else waiting.splice(index, 1)[0].resolve(frame);
    });
    const opened = new Promise(resolve => {
      ws.once('open', () => resolve({opened: true}));
      ws.once('error', error => resolve({opened: false, message: error.message}));
    });
    const closed = new Promise(resolve => ws.once('close', (code, reason) => resolve({code, reason: reason.toString()})));
    return {ws, opened, closed, send: frame => ws.send(JSON.stringify(frame)), next(type) {
      const index = messages.findIndex(frame => frame.type === type);
      if (index >= 0) return Promise.resolve(messages.splice(index, 1)[0]);
      return new Promise(resolve => waiting.push({type, resolve}));
    }};
  }
  return {ctx, bridge, owner, request, connect, mount, arrived: arrived.promise, release: release.resolve};
}

test('execution host metadata is an owner-only implemented route', options, async t => {
  const f = await fixture(t);
  const response = await f.request();
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {v: 1, connected: false, hosts: [], enabled: true, available: false});
  assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.equal((await f.request(root, '')).status, 401);
  assert.equal((await f.request(root, 'route-guest')).status, 403);
  assert.equal((await f.request(root, 'route-owner', 'HEAD')).status, 200);
  assert.equal((await f.request(root, 'route-owner', 'POST')).status, 405);
  assert.ok((await (await f.request('/dsh-go/v1/capabilities')).json()).capabilities.includes('exec-hosts'));
});

test('saved-host wire data exposes metadata and owner revocation settles active channels', options, async t => {
  const f = await fixture(t), app = f.connect();
  assert.equal((await app.opened).opened, true);
  assert.deepEqual(await app.next('ready'), {v: 1, type: 'ready'});
  const broker = f.ctx.get('dshGoExecHosts'), changed = once(broker, 'hosts');
  app.send({v: 1, type: 'hosts', hosts: [{...saved, privateKey: 'must-not-be-published'}]});
  await changed;
  const snapshot = await (await f.request()).json();
  assert.deepEqual(snapshot.hosts, [{...saved, handle: 'app-ssh-desk'}]);
  assert.equal(snapshot.connected, true);
  const opening = broker.open('desk', 'printf fixture');
  const message = await app.next('open');
  assert.equal(message.command, 'printf fixture');
  app.send({type: 'opened', id: message.id});
  const channel = await opening;
  const rejected = assert.rejects(channel.done, {code: 'EXEC_HOST_APP_OFFLINE'});
  await f.owner.dispose();
  assert.equal((await app.closed).code, 1008);
  await rejected;
  assert.equal(broker.connected, false);
  assert.deepEqual(broker.hosts, []);
});

test('App host metadata reaches the official registry through the mounted bridge and retires on disconnect', options, async t => {
  const f = await fixture(t, {registry: true}), app = f.connect();
  assert.equal((await app.opened).opened, true);
  await app.next('ready');
  const registered = Promise.withResolvers(), removed = Promise.withResolvers();
  f.ctx.on('exec-hosts/change', () => {
    if (f.ctx.execHosts.list().length) registered.resolve();
    else removed.resolve();
  });
  app.send({v: 1, type: 'hosts', hosts: [saved]});
  await registered.promise;
  assert.deepEqual(f.ctx.execHosts.list(), [{handle: 'app-ssh-desk', displayName: saved.name}]);
  assert.equal((await (await f.request()).json()).available, true);
  app.ws.close();
  await removed.promise;
  assert.deepEqual(f.ctx.execHosts.list(), []);
});

test('execution host channel refuses missing credentials, guests and disabled local transport', options, async t => {
  const f = await fixture(t, {enabled: false});
  const snapshot = await (await f.request()).json();
  assert.equal(snapshot.enabled, false);
  assert.equal(snapshot.available, false);
  for (const [token, status] of [['', 401], ['route-guest', 403], ['route-owner', 404]]) {
    const result = await f.connect({token}).opened;
    assert.equal(result.opened, false);
    assert.match(result.message, new RegExp(`\\b${status}\\b`));
  }
});

let externalAddress;
try {
  externalAddress = Object.values(networkInterfaces()).flat().find(item => item && !item.internal && item.family === 'IPv4')?.address;
} catch { /* Some test sandboxes do not expose network interfaces. */ }
test('an authenticated non-loopback socket cannot become the App transport', {
  ...options, skip: options.skip || (!externalAddress && 'No non-loopback local address'),
}, async t => {
  const f = await fixture(t);
  const result = await f.connect({localAddress: externalAddress}).opened;
  assert.equal(result.opened, false);
  assert.match(result.message, /\b403\b/);
  assert.equal(f.ctx.get('dshGoExecHosts').connected, false);
});

for (const stage of ['live', 'retired', 'replaced']) {
  test(`execution host captured upgrade with ${stage} bridge`, options, async t => {
    const f = await fixture(t, {pause: true}), app = f.connect();
    await f.arrived;
    if (stage !== 'live') await f.bridge.dispose();
    if (stage === 'replaced') await f.mount();
    f.release();
    const result = await app.opened;
    assert.equal(result.opened, stage === 'live');
    if (result.opened) assert.equal((await app.next('ready')).v, 1);
    else assert.match(result.message, /\b503\b/);
    if (stage === 'replaced') {
      const next = f.connect();
      assert.equal((await next.opened).opened, true);
      assert.equal((await next.next('ready')).v, 1);
    }
  });
}
