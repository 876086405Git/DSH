// Two real hosts over localhost, each with its own temporary data root and home: the gateway's pairing,
// its tunnels, the hive between two computers, and what happens when connections are cut. Nothing here
// reads the person's own files.
import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import dgram from 'node:dgram';
import http from 'node:http';
import net from 'node:net';
import { tmpdir } from 'node:os';
import { delimiter, dirname, join } from 'node:path';
import { after, test } from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';
import { AGENTS_CHANNEL_PATH } from '../agent-host/lib/agents/routes.js';
import { dialGateway, fingerprint, parseLink } from '../agent-host/lib/gateway/gateway.js';
import { generateKey, NoiseSession } from '../agent-host/lib/gateway/noise.js';
import { frame, Messages, PING } from '../agent-host/lib/gateway/wire.js';
import { startAgentHost } from '../agent-host/lib/server.js';

// Whatever looks at the home directory sees an empty one.
const home = mkdtempSync(join(tmpdir(), 'gw-home-'));
const saved = { HOME: process.env.HOME, USERPROFILE: process.env.USERPROFILE };
process.env.HOME = process.env.USERPROFILE = home;
after(() => {
  for (const [name, value] of Object.entries(saved)) if (value === undefined) delete process.env[name]; else process.env[name] = value;
  rmSync(home, { recursive: true, force: true });
});

const TIMEOUT = { timeout: 60_000 };
const RUNS = Number(process.env.RUNS ?? 6);

async function until(check, ms = 8000) {
  for (const stop = Date.now() + ms; ;) {
    const value = await check();
    if (value) return value;
    if (Date.now() > stop) throw new Error(`timed out: ${check}`);
    await sleep(15);
  }
}

/** Things to undo at the end of a test, last first. */
function cleanup(t) {
  const undo = [];
  t.after(async () => { for (const run of undo.reverse()) await run(); });
  return run => undo.push(run);
}

async function startHost(undo, { dataRoot, name = 'host', gateway, dsh } = {}) {
  const root = dataRoot ?? mkdtempSync(join(tmpdir(), 'gw-host-'));
  const service = await startAgentHost({
    host: '127.0.0.1', dataRoot: root,
    gateway: { name, listen: { host: '127.0.0.1', port: 0, discoveryPort: null }, backoff: { min: 30, max: 250 }, ...gateway },
    dsh: { home, env: { PATH: '' }, ...dsh },
  });
  const url = new URL(service.url), token = url.searchParams.get('token');
  const api = async (path, body) => {
    const response = await fetch(`${url.origin}${path}`, { method: body ? 'POST' : 'GET', headers: { authorization: `Bearer ${token}` }, body: body && JSON.stringify(body), signal: AbortSignal.timeout(15_000) });
    return { status: response.status, ...await response.json() };
  };
  undo(async () => { await service.close(); if (!dataRoot) rmSync(root, { recursive: true, force: true }); });
  return { service, gateway: service.gateway, root, token, url, api, state: () => api('/dsh-go/v1/gateway'), post: body => api('/dsh-go/v1/gateway', body) };
}

/** A device's side: a key of its own and what it takes to dial a host. */
function device(undo, name = 'Phone') {
  const identity = generateKey();
  const dial = async (host, { pair, hello, pingMs } = {}) => {
    const result = await dialGateway({
      addresses: host.addresses, hostKey: Buffer.from(host.publicKey, 'base64url'), identity, pingMs,
      hello: { name, platform: 'android', ...pair && { pair }, ...hello },
    });
    undo(() => result.wire.close());
    return result;
  };
  return { identity, dial, id: fingerprint(identity.publicKey) };
}

/** Opens a pairing: what the link says, and the state that came with it. */
async function pairing(host) {
  const state = await host.post({ action: 'pair' });
  return { ...parseLink(state.pairing.link), link: state.pairing.link, state };
}

const portOf = address => Number(address.split(':').at(-1));

/** The listener of a phone: each connection to it is a stream of `service` over `wire`. */
async function forward(undo, wire, service) {
  const server = net.createServer(socket => {
    const stream = wire.open(service);
    socket.pipe(stream);
    stream.pipe(socket);
    socket.on('error', () => stream.destroy());
    stream.on('error', () => socket.destroy());
    stream.on('close', () => socket.destroy());
    socket.on('close', () => stream.destroy());
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  undo(() => server.close());
  return server.address().port;
}

const request = (port, path, headers) => new Promise((resolve, reject) => {
  http.get({ host: '127.0.0.1', port, path, headers, agent: false }, response => {
    const chunks = [];
    response.on('data', chunk => chunks.push(chunk));
    response.on('end', () => resolve({ status: response.statusCode, body: Buffer.concat(chunks).toString() }));
  }).on('error', reject);
});

/** Sits between two computers, so that their connection can be cut, refused and brought back. */
async function proxy(undo, port) {
  const sockets = new Set();
  let server, accepted = 0;
  const open = at => new Promise((resolve, reject) => {
    server = net.createServer(client => {
      accepted++;
      const upstream = net.connect({ host: '127.0.0.1', port });
      sockets.add(client).add(upstream);
      client.pipe(upstream);
      upstream.pipe(client);
      for (const socket of [client, upstream]) {
        socket.on('error', () => {});
        socket.on('close', () => { sockets.delete(socket); client.destroy(); upstream.destroy(); });
      }
    });
    server.once('error', reject);
    server.listen(at, '127.0.0.1', resolve);
  });
  await open(0);
  const own = server.address().port;
  undo(() => { server.close(); for (const socket of sockets) socket.destroy(); });
  return {
    port: own, get live() { return sockets.size / 2; }, get accepted() { return accepted; },
    cut() { for (const socket of sockets) socket.destroy(); },
    async stop() {
      const closed = new Promise(resolve => server.close(resolve));
      this.cut();
      await closed;
    },
    start: () => open(own),
  };
}

/** The link, but pointing at `address`, for going through a proxy. */
const through = (link, address) => link.replace(/&a=.*$/, `&a=${address}`);

// ── pairing ──────────────────────────────────────────────────────────────────

test('gateway: nothing listens before a pairing; a device pairs once, comes back by its key, and removing the last one closes the port', TIMEOUT, async t => {
  const undo = cleanup(t), host = await startHost(undo), phone = device(undo);
  const idle = await host.state();
  assert.deepEqual([idle.v, idle.listening, idle.port, idle.pairing, idle.devices], [1, false, null, null, []]);
  assert.equal(idle.name, 'host');

  const link = await pairing(host);
  assert.equal(link.name, 'host');
  assert.ok(link.state.listening && link.state.pairing.expires > Date.now());
  assert.equal(fingerprint(Buffer.from(link.publicKey, 'base64url')), idle.id);

  const { wire, reply } = await phone.dial(link, { pair: link.secret });
  assert.deepEqual([reply.v, reply.name, reply.id, reply.token], [1, 'host', idle.id, host.token]);
  assert.equal(typeof reply.version, 'string');
  const paired = await host.state();
  assert.equal(paired.pairing, null);
  assert.deepEqual(paired.devices.map(({ id, name, kind, online, path }) => ({ id, name, kind, online, path })), [{ id: phone.id, name: 'Phone', kind: 'app', online: true, path: 'lan' }]);

  // The secret is used up; a second device cannot use it, and an unknown one is told so.
  await assert.rejects(device(undo).dial({ ...link, addresses: paired.addresses }, { pair: link.secret }), { code: 'expired' });
  await assert.rejects(device(undo).dial({ ...link, addresses: paired.addresses }), { code: 'unknown' });
  assert.equal((await host.state()).devices.length, 1);

  // Known by its key from now on, also after the connection was dropped.
  wire.close();
  await until(async () => !(await host.state()).devices[0].online);
  const again = await phone.dial({ ...link, addresses: paired.addresses });
  assert.equal(again.reply.token, host.token);

  await host.post({ action: 'remove', id: phone.id });
  await until(() => again.wire.closed);
  const empty = await host.state();
  assert.deepEqual([empty.listening, empty.devices.length], [false, 0]);
  await assert.rejects(phone.dial({ ...link, addresses: paired.addresses }), { code: 'unreachable' });
  assert.equal((await host.post({ action: 'remove', id: 'nobody' })).status, 404);
});

test('gateway: a wrong, expired or reused secret and a foreign host key are all refused', TIMEOUT, async t => {
  const undo = cleanup(t), host = await startHost(undo, { gateway: { pairingMs: 400 } });
  const first = await pairing(host);
  await assert.rejects(device(undo).dial(first, { pair: randomBytes(16).toString('base64url') }), { code: 'expired' });
  await assert.rejects(device(undo).dial(first, { pair: first.secret.slice(1) }), { code: 'expired' });
  await sleep(600);
  assert.equal((await host.state()).pairing, null);
  assert.equal((await host.state()).listening, false, 'an expired pairing with no device closes the port again');
  await assert.rejects(device(undo).dial(first, { pair: first.secret }), { code: 'unreachable' });
  const second = await pairing(host);
  assert.notEqual(second.secret, first.secret);
  await assert.rejects(device(undo).dial(second, { pair: first.secret }), { code: 'expired' });
  const cancelled = await host.post({ action: 'cancel' });
  assert.deepEqual([cancelled.pairing, cancelled.listening], [null, false]);
  // A host that is not the one named in the link cannot even be talked to.
  const third = await pairing(host);
  await assert.rejects(device(undo).dial({ ...third, publicKey: generateKey().publicKey.toString('base64url') }, { pair: third.secret }), { code: 'closed' });
  assert.equal((await host.state()).devices.length, 0);
});

test('gateway: identity, devices and the port outlive a restart; the key file is private', TIMEOUT, async t => {
  const undo = cleanup(t), root = mkdtempSync(join(tmpdir(), 'gw-host-'));
  undo(() => rmSync(root, { recursive: true, force: true }));
  const phone = device(undo);
  let host = await startHost(undo, { dataRoot: root });
  const link = await pairing(host);
  await phone.dial(link, { pair: link.secret });
  const before = await host.state();
  if (process.platform !== 'win32') assert.equal(statSync(join(root, 'gateway', 'identity.json')).mode & 0o777, 0o600);
  await host.service.close();
  host = await startHost(undo, { dataRoot: root });
  const after = await host.state();
  assert.deepEqual([after.id, after.port, after.listening, after.devices.map(entry => entry.id)], [before.id, before.port, true, [phone.id]]);
  assert.equal((await phone.dial({ addresses: after.addresses, publicKey: link.publicKey })).reply.id, before.id);
});

test('gateway: handshakes are limited in time, size and number', TIMEOUT, async t => {
  const undo = cleanup(t), host = await startHost(undo, { gateway: { handshakeMs: 400, maxPending: 3 } });
  const { state: { port } } = await pairing(host);
  const open = () => new Promise(resolve => {
    const socket = net.connect(port, '127.0.0.1', () => resolve(socket));
    socket.on('error', () => {});
    undo(() => socket.destroy());
  });
  const closed = socket => new Promise(resolve => socket.destroyed ? resolve() : socket.once('close', resolve));

  const silent = await open(), started = Date.now();
  await closed(silent);
  assert.ok(Date.now() - started < 3000, 'a connection that says nothing is dropped');

  const big = await open();
  big.write(Buffer.from([0xea, 0x60])); // a message of 60000 bytes
  await closed(big);

  const held = [await open(), await open(), await open()];
  const extra = await open();
  await closed(extra);
  assert.ok(held.every(socket => !socket.destroyed), 'the first ones stay while they have time');
});

test('gateway: a connection that stops answering is dropped; one that does is not', TIMEOUT, async t => {
  const undo = cleanup(t), host = await startHost(undo, { gateway: { pingMs: 150 } });
  const first = await pairing(host), phone = device(undo), other = device(undo, 'Other');
  const quiet = await phone.dial(first, { pair: first.secret, pingMs: 150 });
  const second = await pairing(host);
  const healthy = await other.dial(second, { pair: second.secret, pingMs: 150 });
  quiet.socket.pause(); // it hears nothing, so it answers nothing
  await until(async () => (await host.state()).devices.find(entry => entry.id === phone.id).online === false);
  await sleep(500);
  assert.equal(healthy.wire.closed, false);
  assert.equal((await host.state()).devices.find(entry => entry.id === other.id).online, true);
});

// ── tunnels ──────────────────────────────────────────────────────────────────

/** A WebSocket client for the channel, over a plain TCP port. */
function webSocket(port, token) {
  const socket = net.connect(port, '127.0.0.1');
  const frames = [];
  let buffer = Buffer.alloc(0), upgraded = false, head = '';
  socket.on('data', chunk => {
    buffer = Buffer.concat([buffer, chunk]);
    if (!upgraded) {
      const end = buffer.indexOf('\r\n\r\n');
      if (end < 0) return;
      head = buffer.subarray(0, end).toString();
      buffer = buffer.subarray(end + 4);
      upgraded = true;
    }
    while (buffer.length >= 2) {
      let size = buffer[1] & 127, at = 2;
      if (size === 126) { size = buffer.readUInt16BE(2); at = 4; }
      if (buffer.length < at + size) return;
      frames.push(buffer.subarray(at, at + size).toString());
      buffer = buffer.subarray(at + size);
    }
  });
  socket.on('error', () => {});
  socket.write(`GET ${AGENTS_CHANNEL_PATH} HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: ${randomBytes(16).toString('base64')}\r\nAuthorization: Bearer ${token}\r\n\r\n`);
  return {
    socket, frames, get head() { return head; },
    send(text) {
      const body = Buffer.from(text), mask = randomBytes(4);
      socket.write(Buffer.concat([Buffer.from([0x81, 0x80 | body.length]), mask, Buffer.from(body.map((byte, i) => byte ^ mask[i % 4]))]));
    },
  };
}

test('gateway: a paired device reaches the host\'s HTTP API and its WebSocket channel through the agents stream', TIMEOUT, async t => {
  const undo = cleanup(t), host = await startHost(undo), phone = device(undo);
  const link = await pairing(host);
  const { wire, reply } = await phone.dial(link, { pair: link.secret });
  const port = await forward(undo, wire, 'agents');

  const state = await request(port, '/dsh-go/v1/gateway', { authorization: `Bearer ${reply.token}` });
  assert.equal(state.status, 200);
  assert.equal(JSON.parse(state.body).id, (await host.state()).id);
  assert.equal((await request(port, '/dsh-go/v1/gateway')).status, 401, 'the token is still needed');

  const socket = webSocket(port, reply.token);
  undo(() => socket.socket.destroy());
  await until(() => socket.frames.length);
  assert.match(socket.head, /101 Switching Protocols/);
  assert.deepEqual(JSON.parse(socket.frames[0]), { op: 'ready', v: 1 });
  socket.send(JSON.stringify({ id: 7, op: 'nope' }));
  await until(() => socket.frames.length > 1);
  assert.equal(JSON.parse(socket.frames[1]).error.code, 'unknown-op');

  // A service that does not exist is refused, and the connection carries on.
  const stray = wire.open('nothing');
  await until(() => stray.destroyed);
  assert.equal(stray.resetReason, 'no such service');
  assert.equal((await request(port, '/dsh-go/v1/gateway', { authorization: `Bearer ${reply.token}` })).status, 200);
});

test('gateway: a large transfer is not held up by a stream nobody reads, which is held to its credit', TIMEOUT, async t => {
  const undo = cleanup(t);
  // A host whose `agents` service is ours: "E" echoes, "F" talks without end.
  const service = net.createServer(socket => {
    socket.on('error', () => {});
    socket.once('data', first => {
      if (first[0] === 0x45) { socket.write(first.subarray(1)); socket.on('data', chunk => socket.write(chunk)); return; }
      const block = Buffer.alloc(32 * 1024, 7);
      const flood = () => { while (!socket.destroyed && socket.write(block)); };
      socket.on('drain', flood);
      flood();
    });
  });
  await new Promise(resolve => service.listen(0, '127.0.0.1', resolve));
  undo(() => { service.close(); });
  const host = await startHost(undo, { gateway: { target: () => ({ host: '127.0.0.1', port: service.address().port }) } });
  const phone = device(undo), link = await pairing(host);
  const { wire } = await phone.dial(link, { pair: link.secret });

  const stalled = wire.open('agents');
  stalled.write('F');
  await until(() => stalled.readableLength > 0);
  await sleep(300);
  const limit = 256 * 1024 + 64 * 1024;
  assert.ok(stalled.readableLength <= limit, `the flood stops at its credit, not ${stalled.readableLength}`);

  const payload = randomBytes(6 * 1024 * 1024), echo = wire.open('agents');
  const received = [];
  echo.on('data', chunk => received.push(chunk));
  const back = new Promise(resolve => echo.on('end', resolve));
  echo.write(Buffer.concat([Buffer.from('E'), payload]));
  echo.end();
  const started = Date.now();
  await back;
  const digest = data => createHash('sha256').update(data).digest('hex');
  assert.equal(digest(Buffer.concat(received)), digest(payload));
  assert.ok(Date.now() - started < 30_000);
  assert.ok(stalled.readableLength <= limit, 'and still holds');
  // Read, it carries on.
  const before = stalled.readableLength;
  let more = 0;
  stalled.on('data', chunk => { more += chunk.length; });
  await until(() => more > before + 512 * 1024);
});

// ── two computers ────────────────────────────────────────────────────────────

/** `b` joins `a` through a proxy that can be cut. */
async function joined(undo, options = {}) {
  const a = await startHost(undo, { name: 'alpha', ...options.a }), b = await startHost(undo, { name: 'beta', ...options.b });
  const link = await pairing(a), cut = await proxy(undo, portOf(link.addresses[0]));
  const state = await b.post({ action: 'join', link: through(link.link, `127.0.0.1:${cut.port}`) });
  return { a, b, cut, state };
}

const online = async host => (await host.state()).devices[0]?.online;

test('gateway: two computers pair by link, show up as computers on both sides, and exchange hive feeds', TIMEOUT, async t => {
  const undo = cleanup(t), { a, b, state } = await joined(undo);
  assert.equal(state.status, 200);
  assert.deepEqual((await b.state()).devices.map(({ name, kind, online }) => ({ name, kind, online })), [{ name: 'alpha', kind: 'computer', online: true }]);
  await until(() => online(a));
  assert.deepEqual((await a.state()).devices.map(({ name, kind }) => ({ name, kind })), [{ name: 'beta', kind: 'computer' }]);

  const nodeA = a.gateway.node(), nodeB = b.gateway.node();
  await until(() => nodeA.reaches(nodeB.id) && nodeB.reaches(nodeA.id));
  nodeA.feed('t/chat').append({ text: 'one' });
  const got = [], gone = [];
  nodeB.subscribe(`${nodeA.id}/t/chat`, {}, entries => got.push(...entries.map(entry => entry[1].text)));
  await until(() => got.length === 1);
  nodeA.feed('t/chat').append({ text: 'two' });
  await until(() => got.length === 2);
  assert.deepEqual(got, ['one', 'two']);

  // What a phone would not pass on is not passed on here either: a session's feed.
  nodeA.feed('s/secret').append({ type: 'user.message', text: 'private' });
  const peek = [];
  nodeB.subscribe(`${nodeA.id}/s/secret`, {}, entries => peek.push(...entries), { onGone: () => gone.push('s/secret') });
  await until(() => gone.length);
  assert.deepEqual(peek, []);

  // The other way, and feeds of the hive's own (hive + talk).
  nodeB.feed('hive').append({ here: { id: nodeB.id } });
  nodeB.feed('talk').append({ time: 1, from: 'codex/1', to: 'claude/1', kind: 'note', text: 'hi' });
  const seen = [], talks = [];
  nodeA.subscribe(`${nodeB.id}/hive`, {}, entries => seen.push(...entries));
  nodeA.subscribe(`${nodeB.id}/talk`, {}, entries => talks.push(...entries));
  await until(() => seen.length && talks.length);
  assert.equal(talks[0][1].text, 'hi');
});

test('gateway: a computer comes back after the connection is cut, also after being refused for a while', TIMEOUT, async t => {
  const undo = cleanup(t), { a, b, cut } = await joined(undo);
  await until(() => online(a));
  const nodeA = a.gateway.node(), nodeB = b.gateway.node();
  const got = [];
  nodeB.subscribe(`${nodeA.id}/t/log`, {}, entries => got.push(...entries.map(entry => entry[1])));
  const log = nodeA.feed('t/log');
  log.append(1);
  await until(() => got.length === 1);

  cut.cut();
  await until(async () => !(await online(b)));
  await until(() => online(b)); // dialled again by itself
  log.append(2);
  await until(() => got.length === 2);

  await cut.stop();
  await until(async () => !(await online(b)));
  const tried = cut.accepted;
  await sleep(600);
  await cut.start();
  await until(() => online(b), 10_000);
  assert.ok(cut.accepted > tried);
  log.append(3);
  await until(() => got.length === 3);
  assert.deepEqual(got, [1, 2, 3]);
});

test('gateway: removing a computer cuts it off at once, and the other side learns it was removed', TIMEOUT, async t => {
  const undo = cleanup(t), { a, b } = await joined(undo), phone = device(undo);
  // A phone keeps a listening, which is how b can be told.
  const link = await pairing(a);
  await phone.dial(link, { pair: link.secret });
  await until(() => online(a));
  const [{ id }] = (await a.state()).devices;
  await a.post({ action: 'remove', id });
  await until(async () => !(await online(b)));
  // b dials again, is told it is unknown and forgets a.
  await until(async () => (await b.state()).devices.length === 0);
  assert.equal((await a.state()).devices.length, 1);
});

test('gateway: when both computers dial each other there is one connection, also after cuts', TIMEOUT, async t => {
  const undo = cleanup(t), { a, b, cut: toA } = await joined(undo);
  const linkB = await pairing(b), toB = await proxy(undo, portOf(linkB.addresses[0]));
  await a.post({ action: 'join', link: through(linkB.link, `127.0.0.1:${toB.port}`) });
  const settled = async () => toA.live + toB.live === 1 && await online(a) && await online(b);
  await until(settled, 10_000);
  await sleep(300);
  assert.equal(toA.live + toB.live, 1);
  for (let round = 0; round < 3; round++) {
    toA.cut();
    toB.cut();
    await sleep(50);
    await until(settled, 10_000);
    await sleep(250);
    assert.equal(toA.live + toB.live, 1, `after cut ${round + 1}`);
  }
  // And the hive still runs over the one that is left.
  const nodeA = a.gateway.node(), nodeB = b.gateway.node();
  await until(() => nodeA.reaches(nodeB.id));
  const got = [];
  nodeB.subscribe(`${nodeA.id}/t/x`, {}, entries => got.push(...entries));
  nodeA.feed('t/x').append('hello');
  await until(() => got.length === 1);
});

test('gateway: feeds arrive complete and in order through random cuts', TIMEOUT, async t => {
  const undo = cleanup(t), { a, b, cut } = await joined(undo);
  await until(() => online(a));
  const nodeA = a.gateway.node(), nodeB = b.gateway.node(), feed = nodeA.feed('t/seq');
  const got = [];
  nodeB.subscribe(`${nodeA.id}/t/seq`, {}, entries => got.push(...entries.map(entry => entry[1])));
  let seed = Number(process.env.SEED ?? 12345);
  const random = () => (seed = (seed * 1103515245 + 12345) % 2 ** 31) / 2 ** 31;
  let next = 0;
  for (let round = 0; round < RUNS; round++) {
    for (let i = 0, n = 5 + Math.floor(random() * 20); i < n; i++) feed.append(next++);
    await sleep(Math.floor(random() * 60));
    cut.cut();
    await sleep(Math.floor(random() * 80));
  }
  await until(() => got.length >= next, 20_000);
  assert.deepEqual(got, Array.from({ length: next }, (_, i) => i), `seed ${process.env.SEED ?? 12345}`);
});

// ── DSH ──────────────────────────────────────────────────────────────────────

/** A `dsh` that only says its version and serves a web page with `dsh web` token auth, laid out the way npm does. */
function fakeDsh(root) {
  const bin = join(root, 'bin'), entry = join(bin, 'node_modules', '@deepseek-ai', 'dsh', 'bin');
  mkdirSync(entry, { recursive: true });
  writeFileSync(join(entry, 'dsh.js'), `#!/usr/bin/env node
const args = process.argv.slice(2);
if (args[0] === '--version') { console.log('0.0.0-fake'); process.exit(0); }
if (args.join(' ') !== 'web --host 127.0.0.1 --port 0 --no-open') { console.error('unexpected arguments: ' + args.join(' ')); process.exit(2); }
const server = require('node:http').createServer((request, response) => {
  const url = new URL(request.url, 'http://127.0.0.1');
  if (request.method === 'GET' && url.pathname === '/' && url.searchParams.get('token') === 'fake-token') {
    response.writeHead(303, { location: './', 'set-cookie': 'dsh-auth-fake=v1.fake; Path=/; HttpOnly; SameSite=Strict' });
    response.end();
    return;
  }
  if ((request.headers.cookie || '').includes('dsh-auth-fake=v1.fake')) { response.end('fake dsh'); return; }
  response.statusCode = 401;
  response.end('unauthorized');
});
server.listen(0, '127.0.0.1', () => console.log('dsh web: http://127.0.0.1:' + server.address().port + '/?token=fake-token'));
`, { mode: 0o755 });
  if (process.platform === 'win32') {
    writeFileSync(join(bin, 'dsh.cmd'), '@ECHO off\r\nSETLOCAL\r\nSET dp0=%~dp0\r\n"%_prog%"  "%dp0%\\node_modules\\@deepseek-ai\\dsh\\bin\\dsh.js" %*\r\n');
  } else {
    writeFileSync(join(bin, 'dsh'), `#!/bin/sh\nexec "${process.execPath}" "${join(entry, 'dsh.js')}" "$@"\n`, { mode: 0o755 });
  }
  return bin;
}

test('dsh: not installed is said so; a found one is started once, reused, tunnelled and left as it was', TIMEOUT, async t => {
  const undo = cleanup(t), empty = await startHost(undo);
  assert.deepEqual(await empty.api('/dsh-go/v1/dsh'), { status: 200, v: 1, installed: false, version: null, running: false, port: null, token: null });
  const refused = await empty.api('/dsh-go/v1/dsh', { action: 'start' });
  assert.deepEqual([refused.status, refused.error.code], [409, 'not-installed']);
  assert.equal((await empty.api('/dsh-go/v1/dsh', { action: 'nope' })).status, 400);

  const tools = mkdtempSync(join(tmpdir(), 'gw-dsh-'));
  undo(() => rmSync(tools, { recursive: true, force: true }));
  const bin = fakeDsh(tools), before = readdirSync(home).sort();
  const host = await startHost(undo, { dsh: { env: { PATH: `${bin}${delimiter}${dirname(process.execPath)}` } } });
  undo(() => host.service.dsh.stop());
  const found = await host.api('/dsh-go/v1/dsh');
  assert.deepEqual([found.installed, found.version, found.running], [true, '0.0.0-fake', false]);

  const started = await host.api('/dsh-go/v1/dsh', { action: 'start' });
  assert.deepEqual([started.status, started.running, started.token], [200, true, 'fake-token']);
  assert.ok(started.port > 0);
  const again = await host.api('/dsh-go/v1/dsh', { action: 'start' });
  assert.equal(again.port, started.port, 'a running one is reused');
  assert.equal((await host.api('/dsh-go/v1/dsh')).port, started.port);
  assert.equal((await fetch(`http://127.0.0.1:${started.port}/`)).status, 401);
  const login = await fetch(`http://127.0.0.1:${started.port}/?token=${started.token}`, { redirect: 'manual' });
  assert.equal(login.status, 303);
  const cookie = login.headers.get('set-cookie').split(';')[0];

  const link = await pairing(host), phone = device(undo);
  const { wire } = await phone.dial(link, { pair: link.secret });
  const port = await forward(undo, wire, 'dsh');
  assert.equal((await request(port, '/', { cookie })).body, 'fake dsh');

  // Its settings and keys are the person's: nothing was written to the home directory.
  assert.deepEqual(readdirSync(home).sort(), before);
});

test('dsh: a dsh stream with nothing running is refused', TIMEOUT, async t => {
  const undo = cleanup(t), host = await startHost(undo), phone = device(undo), link = await pairing(host);
  const { wire } = await phone.dial(link, { pair: link.secret });
  const stream = wire.open('dsh');
  await until(() => stream.destroyed);
  assert.equal(stream.resetReason, 'DSH is not running');
});

// ── finding it again, and watching it ────────────────────────────────────────

test('gateway: the host answers a discovery request for its own key only, and only while listening', TIMEOUT, async t => {
  const undo = cleanup(t), discoveryPort = 40000 + Math.floor(Math.random() * 20000);
  const host = await startHost(undo, { gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort } } });
  const { state: { id, port } } = await pairing(host);
  const ask = async find => {
    const socket = dgram.createSocket('udp4');
    const answer = new Promise(resolve => socket.once('message', message => resolve(JSON.parse(message))));
    socket.bind(0, '127.0.0.1', () => socket.send(JSON.stringify({ dshgo: 1, find }), discoveryPort, '127.0.0.1'));
    try { return await Promise.race([answer, sleep(400).then(() => null)]); } finally { socket.close(); }
  };
  assert.deepEqual(await ask(id), { dshgo: 1, here: id, port });
  assert.equal(await ask('0123456789abcdef'), null);
  await host.post({ action: 'cancel' });
  assert.equal(await ask(id), null);
});

test('gateway: watching sends the state first and again whenever it changes', TIMEOUT, async t => {
  const undo = cleanup(t), host = await startHost(undo), phone = device(undo);
  const response = await fetch(`${host.url.origin}/dsh-go/v1/gateway?watch=1`, { headers: { authorization: `Bearer ${host.token}` } });
  assert.match(response.headers.get('content-type'), /text\/event-stream/);
  const reader = response.body.getReader(), decoder = new TextDecoder(), states = [];
  let pending = '';
  const pump = (async () => {
    for (;;) {
      const { done, value } = await reader.read().catch(() => ({ done: true }));
      if (done) return;
      pending += decoder.decode(value);
      for (let end; (end = pending.indexOf('\n\n')) >= 0;) {
        const block = pending.slice(0, end);
        pending = pending.slice(end + 2);
        if (block.startsWith('data: ')) states.push(JSON.parse(block.slice(6)));
      }
    }
  })();
  undo(async () => { await reader.cancel().catch(() => {}); await pump; });
  await until(() => states.length >= 1);
  assert.equal(states[0].pairing, null);
  const link = await pairing(host);
  await until(() => states.at(-1).pairing?.link === link.link);
  await phone.dial(link, { pair: link.secret });
  await until(() => states.at(-1).devices[0]?.online === true);
  await host.post({ action: 'rename', name: 'desk' });
  await until(() => states.at(-1).name === 'desk');
});

// ── review fixes ─────────────────────────────────────────────────────────────

/** A handshake by hand, so that what follows it is ours to decide. `message1` replays a recorded one. */
async function rawHandshake(undo, link, identity, hello, message1) {
  const socket = net.connect(portOf(link.addresses[0]), '127.0.0.1'), received = [];
  socket.on('error', () => {});
  undo(() => socket.destroy());
  const session = new NoiseSession({ initiator: true, privateKey: identity.privateKey, remotePublicKey: Buffer.from(link.publicKey, 'base64url'), prologue: Buffer.from('dsh-go-gateway/1') });
  const messages = new Messages(socket);
  messages.handler = message => received.push(Buffer.from(message));
  const sent = message1 ?? frame(session.writeHandshake(Buffer.from(JSON.stringify({ v: 1, name: 'Phone', platform: 'android', ...hello }))));
  socket.write(sent);
  await until(() => received.length);
  const reply = message1 ? undefined : JSON.parse(session.readHandshake(received.shift()));
  return { socket, session, reply, sent, received };
}

test('gateway: a rejected stranger that keeps its side open is dropped when the handshake time is up', TIMEOUT, async t => {
  const undo = cleanup(t), host = await startHost(undo, { gateway: { handshakeMs: 400, maxPending: 2 } });
  const link = await pairing(host), strangers = [];
  for (let i = 0; i < 2; i++) strangers.push(await rawHandshake(undo, link, generateKey(), {}));
  assert.equal(strangers[0].reply.error, 'unknown');
  for (const { socket } of strangers) socket.write(randomBytes(4000)); // still talking
  await Promise.all(strangers.map(({ socket }) => until(() => socket.destroyed, 3000)));
  const phone = device(undo);
  assert.equal((await phone.dial(link, { pair: link.secret })).reply.id, link.state.id);
});

test('gateway: a recorded handshake replayed does not throw the device off', TIMEOUT, async t => {
  const undo = cleanup(t), host = await startHost(undo, { gateway: { handshakeMs: 500 } });
  const link = await pairing(host), phone = device(undo);
  await phone.dial(link, { pair: link.secret }).then(({ wire }) => wire.close());
  await until(async () => !(await host.state()).devices[0].online);
  const live = await rawHandshake(undo, link, phone.identity, {});
  live.socket.write(frame(live.session.encrypt(Buffer.from([PING, 0, 0, 0, 0]))));
  await until(async () => (await host.state()).devices[0].online);

  const replay = await rawHandshake(undo, link, phone.identity, {}, live.sent);
  assert.ok(replay.received.length === 1);
  assert.equal((await host.state()).devices[0].online, true);
  await until(() => replay.socket.destroyed, 3000); // it never says anything that decrypts
  assert.equal(live.socket.destroyed, false);
  assert.equal((await host.state()).devices[0].online, true);
  // Garbage as the first message is dropped at once.
  const junk = await rawHandshake(undo, link, phone.identity, {});
  junk.socket.write(frame(randomBytes(40)));
  await until(() => junk.socket.destroyed, 3000);
});

test('gateway: a known id with another public key is unknown', TIMEOUT, async t => {
  const undo = cleanup(t), root = mkdtempSync(join(tmpdir(), 'gw-host-'));
  undo(() => rmSync(root, { recursive: true, force: true }));
  const phone = device(undo);
  let host = await startHost(undo, { dataRoot: root });
  const link = await pairing(host);
  await phone.dial(link, { pair: link.secret });
  await host.service.close();
  const file = join(root, 'gateway', 'devices.json'), devices = JSON.parse(readFileSync(file, 'utf8'));
  devices[0].publicKey = generateKey().publicKey.toString('base64url');
  writeFileSync(file, JSON.stringify(devices));
  host = await startHost(undo, { dataRoot: root });
  await assert.rejects(phone.dial({ ...link, addresses: (await host.state()).addresses }), { code: 'unknown' });
});

test('gateway: a pairing with less than the renewal time left gets a new secret', TIMEOUT, async t => {
  const undo = cleanup(t), host = await startHost(undo, { gateway: { pairingMs: 1500, renewMs: 900 } });
  const first = await pairing(host);
  assert.equal((await pairing(host)).secret, first.secret);
  await sleep(800);
  const second = await pairing(host);
  assert.notEqual(second.secret, first.secret);
  await assert.rejects(device(undo).dial(second, { pair: first.secret }), { code: 'expired' });
});

test('dsh: the log is private, and another program on the port is not DSH', TIMEOUT, async t => {
  const undo = cleanup(t), tools = mkdtempSync(join(tmpdir(), 'gw-dsh-'));
  undo(() => rmSync(tools, { recursive: true, force: true }));
  const host = await startHost(undo, { dsh: { env: { PATH: `${fakeDsh(tools)}${delimiter}${dirname(process.execPath)}` } } });
  undo(() => host.service.dsh.stop());
  // A stale pid file and log that name a port something else answers on, with a 401.
  const other = http.createServer((request, response) => { response.statusCode = 401; response.end(); });
  await new Promise(resolve => other.listen(0, '127.0.0.1', resolve));
  undo(() => other.close());
  mkdirSync(join(host.root, 'dsh'), { recursive: true });
  writeFileSync(join(host.root, 'dsh', 'web.pid'), String(process.pid));
  writeFileSync(join(host.root, 'dsh', 'web.log'), `dsh web: http://127.0.0.1:${other.address().port}/?token=stale\n`);
  assert.equal((await host.api('/dsh-go/v1/dsh')).running, false);
  const started = await host.api('/dsh-go/v1/dsh', { action: 'start' });
  assert.equal(started.running, true);
  assert.notEqual(started.port, other.address().port);
  if (process.platform !== 'win32') {
    assert.equal(statSync(join(host.root, 'dsh', 'web.log')).mode & 0o777, 0o600);
    assert.equal(statSync(join(host.root, 'dsh')).mode & 0o777, 0o700);
  }
});

test('gateway: a computer that moved is found by asking the network, and its new address is kept', TIMEOUT, async t => {
  const undo = cleanup(t), discoveryPort = 40000 + Math.floor(Math.random() * 20000);
  const { a, b, cut } = await joined(undo, {
    a: { gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort } } },
    b: { gateway: { discovery: { port: discoveryPort, targets: ['127.0.0.1'] } } },
  });
  await until(() => online(a));
  await cut.stop(); // the address b knows is gone for good
  await until(async () => !(await online(b)));
  await until(() => online(b), 10_000);
  const kept = JSON.parse(readFileSync(join(b.root, 'gateway', 'devices.json'), 'utf8'))[0].addresses[0];
  assert.equal(kept, (await a.state()).addresses[0]);
});
