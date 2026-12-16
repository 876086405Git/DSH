// Cached catalog replies belong to their requesting channel; query lifetime
// belongs to the hub. No real agent, account or network service.
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setImmediate as turn, setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const pending = () => Promise.withResolvers();
const row = id => ({ id, title: { text: id }, cwd: '/fixture' });
const ids = reply => { assert.equal(reply.ok, true, JSON.stringify(reply.error)); return reply.result.sessions.map(item => item.id); };
const notices = socket => socket.sent.filter(frame => frame.op === 'sessions');
async function early(promise) {
  let result;
  promise.then(value => { result = value; });
  await turn();
  assert.notEqual(result, undefined, 'a cache hit must not await its refresh');
  return result;
}
async function until(check) {
  for (let i = 0; i < 250; i++) { const result = check(); if (result) return result; await delay(5); }
  assert.fail('fixture did not reach its observation point');
}

class Socket extends EventEmitter {
  sent = [];
  waiting = new Map();
  nextId = 0;
  send(text) {
    const frame = JSON.parse(text);
    this.sent.push(frame);
    if (this.waiting.has(frame.id)) { this.waiting.get(frame.id)(frame); this.waiting.delete(frame.id); }
    return true;
  }
  close() { this.emit('close'); }
  request(fields) {
    const id = ++this.nextId;
    const result = new Promise(resolve => this.waiting.set(id, resolve));
    this.emit('message', JSON.stringify({ id, ...fields }));
    return result;
  }
}

for (const [name, path] of [['host', '../agent-host/'], ['bridge', '../bridge/dsh-go-bridge/']]) {
  const [{ AgentHub }, { serve }, { createAgentCommands, runAgentCommand }, vendor] = await Promise.all([
    import(new URL(`${path}lib/agents/hub.js`, import.meta.url)),
    import(new URL(`${path}lib/agents/routes.js`, import.meta.url)),
    import(new URL(`${path}lib/agents/commands.js`, import.meta.url)),
    import(new URL(`${path}lib/vendor/agent-backends/agent-backends.mjs`, import.meta.url)),
  ]);
  function fixture(t) {
    const root = mkdtempSync(join(tmpdir(), 'catalog-cache-'));
    const calls = [], plans = [], gates = [], sockets = [], tokens = new Map();
    const backends = new Map();
    let label = 'old';
    const backend = id => {
      const value = { id, descriptor: { label: id }, catalog: { list(options) {
        calls.push({ backend: id, ...options });
        return plans.length ? plans.shift().promise : Promise.resolve([row(`${label}:${id}:${options.cwd ?? '*'}`)]);
      } } };
      backends.set(id, value);
      return value;
    };
    const hub = new AgentHub({ dataRoot: root, load: async () => ({ ...vendor,
      claudeBackend: backend('claude'), codexBackend: backend('codex'), ACP_PRESETS: [],
      createAcpBackend: spec => backend(`acp:${spec.key}`),
      fileChannelTokens: () => ({ read: key => tokens.get(key), write: (key, value) => tokens.set(key, value), erase: key => tokens.delete(key) }),
    }) });
    const connect = () => { const socket = new Socket(); sockets.push(socket); serve(socket, hub); return socket; };
    const hold = () => { const gate = pending(); gates.push(gate); plans.push(gate); return gate; };
    t.after(async () => {
      for (const socket of sockets) socket.close();
      for (const gate of gates) gate.resolve([]);
      await hub.dispose();
      rmSync(root, { recursive: true, force: true });
    });
    return { hub, connect, hold, calls, setLabel: value => { label = value; },
      pauseCatalog(id) {
        const backend = backends.get(id), catalog = backend.catalog;
        backend.catalog = undefined;
        return () => { backend.catalog = catalog; };
      },
    };
  }
  const request = (socket, fields = {}) => socket.request({ op: 'sessions', backend: 'codex', ...fields });

  test(`${name}: a cached miss shares one read, then a hit replies before a fast refresh push`, async t => {
    const f = fixture(t), socket = f.connect(), cold = f.hold();
    const first = request(socket, { cached: true }), second = request(socket, { cached: true });
    await until(() => f.calls.length);
    await turn();
    assert.equal(f.calls.length, 1);
    cold.resolve([row('seed')]);
    assert.deepEqual(ids(await first), ['seed']);
    assert.deepEqual(ids(await second), ['seed']);
    assert.deepEqual(notices(socket), []);
    const before = socket.sent.length;
    f.setLabel('fresh');
    assert.deepEqual(ids(await request(socket, { cached: true })), ['seed']);
    await until(() => notices(socket).length === 1);
    assert.deepEqual(socket.sent.slice(before).map(frame => frame.op ?? 'reply'), ['reply', 'sessions']);
    assert.deepEqual(notices(socket)[0], { op: 'sessions', backend: 'codex', cwd: null,
      sessions: [{ id: 'fresh:codex:*', title: 'fresh:codex:*', cwd: '/fixture' }] });
  });

  test(`${name}: a held refresh is shared and channel close releases only that observer`, async t => {
    const f = fixture(t), one = f.connect(), two = f.connect();
    await request(one);
    const refresh = f.hold();
    assert.deepEqual(ids(await early(request(one, { cached: true }))), ['old:codex:*']);
    assert.deepEqual(ids(await early(request(two, { cached: true }))), ['old:codex:*']);
    assert.equal(f.calls.length, 2);
    const beforeClose = one.sent.length;
    one.close();
    refresh.resolve([row('updated')]);
    await until(() => notices(two).length === 1);
    assert.equal(one.sent.length, beforeClose);
    assert.deepEqual(notices(two)[0].sessions.map(item => item.id), ['updated']);
  });

  test(`${name}: refresh failure preserves the successful cache and scopes stay separate`, async t => {
    const f = fixture(t), socket = f.connect();
    for (const fields of [{}, { cwd: '/a' }, { backend: 'claude', cwd: '/a' }]) await request(socket, fields);
    const failed = f.hold();
    assert.deepEqual(ids(await early(request(socket, { cached: true, cwd: '/a' }))), ['old:codex:/a']);
    failed.reject(new Error('synthetic catalog failure'));
    await turn();
    assert.deepEqual(notices(socket), []);
    f.setLabel('new');
    const later = f.hold();
    assert.deepEqual(ids(await early(request(socket, { cached: true, cwd: '/a' }))), ['old:codex:/a']);
    later.resolve([row('new-a')]);
    await until(() => notices(socket).length === 1);
    const all = f.hold();
    assert.deepEqual(ids(await early(request(socket, { cached: true, cwd: '' }))), ['old:codex:*']);
    all.resolve([row('new-all')]);
    await until(() => notices(socket).length === 2);
    assert.equal(notices(socket)[1].cwd, null);
    assert.deepEqual(ids(await request(socket, { backend: 'claude', cwd: '/a', cached: true })), ['old:claude:/a']);
    await until(() => notices(socket).length === 3);
    assert.equal(notices(socket)[2].cwd, '/a');
  });

  test(`${name}: a temporarily absent catalog preserves its cached scope until a later request can refresh`, async t => {
    const f = fixture(t), socket = f.connect();
    await request(socket, { cwd: '/a' });
    await request(socket, { backend: 'claude', cwd: '/a' });
    const restore = f.pauseCatalog('codex');
    assert.deepEqual(ids(await request(socket, { cwd: '/a', cached: true })), ['old:codex:/a']);
    assert.deepEqual(ids(await request(socket, { cwd: '/other', cached: true })), []);
    assert.equal(f.calls.length, 2);
    assert.deepEqual(notices(socket), []);
    f.setLabel('current');
    restore();
    await turn();
    assert.equal(f.calls.length, 2, 'catalog recovery alone does not schedule a retry');
    assert.deepEqual(ids(await request(socket, { cwd: '/a', cached: true })), ['old:codex:/a']);
    await until(() => notices(socket).length === 1);
    assert.deepEqual(notices(socket)[0].sessions.map(item => item.id), ['current:codex:/a']);
    assert.equal(f.calls.length, 3);
  });

  test(`${name}: a late refresh cannot replace a later successful current read`, async t => {
    const f = fixture(t), socket = f.connect();
    await request(socket);
    const stale = f.hold();
    assert.deepEqual(ids(await early(request(socket, { cached: true }))), ['old:codex:*']);
    f.setLabel('current');
    assert.deepEqual(ids(await request(socket)), ['current:codex:*']);
    stale.resolve([row('stale')]);
    await until(() => notices(socket).length === 1);
    assert.deepEqual(notices(socket)[0].sessions.map(item => item.id), ['current:codex:*']);
    const check = f.hold();
    assert.deepEqual(ids(await early(request(socket, { cached: true }))), ['current:codex:*']);
    check.resolve([]);
  });

  test(`${name}: key changes invalidate old cache and late refresh ownership`, async t => {
    const f = fixture(t), socket = f.connect();
    await request(socket);
    const old = f.hold();
    assert.deepEqual(ids(await early(request(socket, { cached: true }))), ['old:codex:*']);
    await f.hub.saveApiKey('codex', { name: 'Fixture', baseUrl: 'https://example.invalid/v1', key: 'synthetic-key' });
    const fresh = f.hold();
    const first = request(socket, { cached: true });
    await until(() => f.calls.length === 3);
    old.resolve([row('old-source')]);
    await turn();
    assert.deepEqual(notices(socket), []);
    const second = request(socket, { cached: true });
    await turn();
    assert.equal(f.calls.length, 3, 'old cleanup cannot erase the newer in-flight read');
    fresh.resolve([row('new-source')]);
    assert.deepEqual(ids(await first), ['new-source']);
    assert.deepEqual(ids(await second), ['new-source']);
  });

  test(`${name}: removing a custom backend prevents a late refresh notification`, async t => {
    const f = fixture(t), socket = f.connect();
    const custom = await f.hub.addCustomAgent({ label: 'Fixture', command: 'never-run', args: [] });
    await request(socket, { backend: custom.id });
    const old = f.hold();
    await early(request(socket, { backend: custom.id, cached: true }));
    await f.hub.removeCustomAgent(custom.id);
    old.resolve([row('removed-source')]);
    await turn();
    assert.deepEqual(notices(socket), []);
    assert.equal((await request(socket, { backend: custom.id, cached: true })).error.code, 'unknown-backend');
  });

  test(`${name}: unary commands keep current-read behavior even with a cached field`, async t => {
    const f = fixture(t), socket = f.connect();
    await request(socket);
    f.setLabel('current');
    const commands = createAgentCommands(f.hub);
    assert.deepEqual(ids(await runAgentCommand(commands, { op: 'sessions', backend: 'codex', cached: true })), ['current:codex:*']);
    f.setLabel('later');
    assert.deepEqual(ids(await runAgentCommand(commands, { op: 'sessions', backend: 'codex', cached: true })), ['later:codex:*']);
    assert.deepEqual(notices(socket), []);
  });

  test(`${name}: disposal waits for a background ACP refresh and suppresses its notification`, { timeout: 15000 }, async t => {
    const root = mkdtempSync(join(tmpdir(), 'catalog-background-')), records = join(root, 'records');
    mkdirSync(records);
    const hub = new AgentHub({ dataRoot: join(root, 'data'), load: async () => ({ ...vendor,
      claudeBackend: { id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: false }) },
      codexBackend: { id: 'codex', descriptor: { label: 'Codex' }, detect: async () => ({ installed: false }) },
      ACP_PRESETS: [{ key: 'catalog-fixture', label: 'Fixture', command: process.execPath,
        args: [fileURLToPath(new URL('./fixtures/agent-host-catalog.cjs', import.meta.url)), records] }],
    }) });
    const rows = () => readdirSync(records).filter(name => /^\d+\.(initialize|listing)\.json$/.test(name)).map(name => JSON.parse(readFileSync(join(records, name), 'utf8')));
    const release = pid => {
      const file = join(records, `${pid}.release.json`);
      writeFileSync(file + '.tmp', '{}'); renameSync(file + '.tmp', file);
    };
    const socket = new Socket(); serve(socket, hub);
    t.after(async () => {
      for (const record of rows()) if (record.phase === 'listing') release(record.pid);
      socket.close(); await hub.dispose(); rmSync(root, { recursive: true, force: true });
    });
    await hub.list();
    const first = request(socket, { backend: 'acp:catalog-fixture', cwd: root });
    const warm = await until(() => rows().find(record => record.phase === 'listing'));
    release(warm.pid); assert.deepEqual(ids(await first), []);
    const hit = request(socket, { backend: 'acp:catalog-fixture', cwd: root, cached: true });
    const refreshing = await until(() => rows().find(record => record.phase === 'listing' && record.pid !== warm.pid));
    assert.deepEqual(ids(await early(hit)), []);
    let closed = false;
    const disposal = hub.dispose().then(() => { closed = true; });
    await turn(); assert.equal(closed, false);
    release(refreshing.pid);
    await disposal;
    assert.throws(() => process.kill(refreshing.pid, 0), { code: 'ESRCH' });
    assert.deepEqual(notices(socket), []);
  });
}
