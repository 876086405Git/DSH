// Inventory permissions belong to one live instance and its last published list.
// The hub reads it through the bundled dsh-TUI inventory() export.
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { createAgentCommands as hostCommands, runAgentCommand as hostRun } from '../agent-host/lib/agents/commands.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { createAgentCommands as bridgeCommands, runAgentCommand as bridgeRun } from '../bridge/dsh-go-bridge/lib/agents/commands.js';

const hostVendor = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
const bridgeVendor = await import('../bridge/dsh-go-bridge/lib/vendor/agent-backends/agent-backends.mjs');

const deferred = () => { let resolve; const promise = new Promise(yes => { resolve = yes; }); return { promise, resolve }; };
const listing = paths => ({ mcpServers: [{ name: 'fixture', status: 'pending', toolCount: 3, scope: null }],
  skills: [{ name: 'review', description: 'Read changes', scope: 'project' }], subagents: [{ name: 'reader', description: 'Read only' }],
  instructionFiles: paths.map(path => ({ path, scope: 'project', exists: existsSync(path) })),
});
const ok = reply => { assert.equal(reply.ok, true, JSON.stringify(reply.error)); return reply.result; };
const fails = (reply, code) => { assert.equal(reply.ok, false); assert.equal(reply.error.code, code); };
const entered = (gate, operation) => Promise.race([gate.promise,
  operation.then(reply => assert.fail(`returned before provider: ${JSON.stringify(reply)}`))]);

async function fixture(t, Hub, commands, run, vendor) {
  const root = mkdtempSync(join(tmpdir(), 'agent-inventory-')), cwd = join(root, 'project'), home = join(root, 'home');
  mkdirSync(cwd); mkdirSync(home);
  const saved = Object.fromEntries(['HOME', 'USERPROFILE', 'DSH_HOME'].map(key => [key, process.env[key]]));
  Object.assign(process.env, { HOME: home, USERPROFILE: home, DSH_HOME: join(root, 'dsh') });
  const a = join(cwd, 'A.md'), b = join(cwd, 'B.md'), outside = join(cwd, 'unlisted.md');
  for (const path of [a, b, outside]) writeFileSync(path, path === a ? 'first\n' : 'second\n');
  const sessions = new Map(), seen = []; let provider = async () => listing([a]);
  const backend = { id: 'codex', descriptor: { label: 'Fixture' }, async open(target) {
    const session = { ref: { backendId: 'codex', sessionId: target.sessionId }, cwd, status: 'idle',
      capabilities: { inventory: () => { seen.push(session); return provider(); } },
      history: async () => [], subscribe: () => () => {}, async dispose() { session.status = 'disposed'; } };
    sessions.set(target.sessionId, session); return session;
  } };
  const hub = new Hub({ dataRoot: join(root, 'host'),
    load: async () => ({ codexBackend: backend, claudeBackend: { id: 'claude' }, ACP_PRESETS: [], inventory: vendor.inventory }) });
  const ops = commands(hub), call = (op, message = {}) => run(ops, { op, key: 'codex/same', ...message });
  const start = () => hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 'same', cwd } });
  t.after(async () => { await hub.dispose(); for (const [key, value] of Object.entries(saved)) {
    if (value === undefined) delete process.env[key]; else process.env[key] = value;
  } rmSync(root, { recursive: true, force: true }); });
  await start();
  return { root, cwd, a, b, outside, hub, sessions, seen, call, start, setProvider: next => { provider = next; } };
}

for (const [name, Hub, commands, run, vendor] of [['host', HostHub, hostCommands, hostRun, hostVendor], ['bridge', BridgeHub, bridgeCommands, bridgeRun, bridgeVendor]]) {
  test(`${name}: inventory operations require a live session`, async t => {
    const f = await fixture(t, Hub, commands, run, vendor);
    for (const op of ['inventory', 'instruction-file', 'instruction-file-save']) {
      fails(await f.call(op, { key: 'codex/absent', path: f.a, text: 'new' }), 'not-live');
    }
    assert.equal(readFileSync(f.a, 'utf8'), 'first\n');
  });

  test(`${name}: inventory preserves four lists and only their exact paths authorize file access`, async t => {
    const f = await fixture(t, Hub, commands, run, vendor);
    fails(await f.call('instruction-file', { path: f.a }), 'bad-request');
    assert.deepEqual(ok(await f.call('inventory')), listing([f.a]));
    assert.equal(f.seen[0], f.sessions.get('same'));
    assert.deepEqual(ok(await f.call('instruction-file', { path: f.a })), { path: f.a, text: 'first\n' });
    fails(await f.call('instruction-file', { path: f.outside }), 'bad-request');
    fails(await f.call('instruction-file-save', { path: f.outside, text: 'changed' }), 'bad-request');
    fails(await f.call('instruction-file', { path: 'A.md' }), 'bad-request');
    assert.equal(readFileSync(f.outside, 'utf8'), 'second\n');
    assert.equal(f.seen.length, 1, 'file operations never silently refresh inventory');
  });

  test(`${name}: successful lists replace paths, failures retain them, and empty lists revoke them`, async t => {
    const f = await fixture(t, Hub, commands, run, vendor); ok(await f.call('inventory'));
    f.setProvider(async () => { throw new Error('fixture query failed'); });
    fails(await f.call('inventory'), 'failed'); ok(await f.call('instruction-file', { path: f.a }));
    f.setProvider(async () => listing([f.b])); ok(await f.call('inventory'));
    fails(await f.call('instruction-file', { path: f.a }), 'bad-request'); ok(await f.call('instruction-file', { path: f.b }));
    f.setProvider(async () => listing([])); ok(await f.call('inventory'));
    fails(await f.call('instruction-file-save', { path: f.b, text: '' }), 'bad-request');
  });

  test(`${name}: detach and same-live resume retain permission, close and reopen clear it`, async t => {
    const f = await fixture(t, Hub, commands, run, vendor); ok(await f.call('inventory'));
    const original = f.sessions.get('same'); f.hub.attach('codex/same', () => {}).detach(); await f.start();
    assert.equal(f.sessions.get('same'), original); ok(await f.call('instruction-file', { path: f.a }));
    await f.hub.close('codex/same'); await f.start(); assert.notEqual(f.sessions.get('same'), original);
    fails(await f.call('instruction-file', { path: f.a }), 'bad-request');
  });

  test(`${name}: a closed instance's late inventory cannot authorize a reopened key`, async t => {
    const f = await fixture(t, Hub, commands, run, vendor), started = deferred(), result = deferred();
    f.setProvider(() => { started.resolve(); return result.promise; }); const pending = f.call('inventory'); await entered(started, pending);
    await f.hub.close('codex/same'); await f.start(); f.setProvider(async () => listing([f.b])); ok(await f.call('inventory'));
    result.resolve(listing([f.a])); fails(await pending, 'not-live');
    fails(await f.call('instruction-file', { path: f.a }), 'bad-request'); ok(await f.call('instruction-file', { path: f.b }));
  });

  test(`${name}: concurrent inventories publish in successful completion order`, async t => {
    const f = await fixture(t, Hub, commands, run, vendor), s1 = deferred(), r1 = deferred(), s2 = deferred(), r2 = deferred();
    f.setProvider(() => { s1.resolve(); return r1.promise; }); const first = f.call('inventory'); await entered(s1, first);
    f.setProvider(() => { s2.resolve(); return r2.promise; }); const second = f.call('inventory'); await entered(s2, second);
    r2.resolve(listing([f.b])); ok(await second); ok(await f.call('instruction-file', { path: f.b }));
    r1.resolve(listing([f.a])); ok(await first); ok(await f.call('instruction-file', { path: f.a }));
    fails(await f.call('instruction-file', { path: f.b }), 'bad-request');
  });

  test(`${name}: text including empty content and over 4096 characters round trips unchanged`, async t => {
    const f = await fixture(t, Hub, commands, run, vendor); ok(await f.call('inventory'));
    for (const text of ['  \n中文\r\n' + 'x'.repeat(12_000), '']) {
      assert.deepEqual(ok(await f.call('instruction-file-save', { path: f.a, text })), { path: f.a });
      assert.deepEqual(ok(await f.call('instruction-file', { path: f.a })), { path: f.a, text });
      assert.equal(readFileSync(f.a, 'utf8'), text);
    }
    assert.deepEqual(readdirSync(f.cwd).sort(), ['A.md', 'B.md', 'unlisted.md']);
    fails(await f.call('instruction-file-save', { path: f.a, text: null }), 'bad-request');
  });

  test(`${name}: listed missing files can be created but missing parents cannot`, async t => {
    const f = await fixture(t, Hub, commands, run, vendor), fresh = join(f.cwd, 'NEW.md'), parent = join(f.cwd, 'absent'), nested = join(parent, 'NEW.md');
    f.setProvider(async () => listing([fresh, nested])); assert.equal(ok(await f.call('inventory')).instructionFiles[0].exists, false);
    fails(await f.call('instruction-file', { path: fresh }), 'failed');
    ok(await f.call('instruction-file-save', { path: fresh, text: 'created\n' })); assert.equal(readFileSync(fresh, 'utf8'), 'created\n');
    fails(await f.call('instruction-file-save', { path: nested, text: 'not created' }), 'failed'); assert.equal(existsSync(parent), false);
  });

  test(`${name}: failed publication preserves the destination and cleans its temporary file`, async t => {
    const f = await fixture(t, Hub, commands, run, vendor), directory = join(f.cwd, 'directory');
    mkdirSync(directory); writeFileSync(join(directory, 'sentinel'), 'untouched');
    f.setProvider(async () => listing([directory])); ok(await f.call('inventory')); const before = readdirSync(f.cwd).sort();
    fails(await f.call('instruction-file-save', { path: directory, text: 'not a directory' }), 'failed');
    assert.deepEqual(readdirSync(f.cwd).sort(), before); assert.equal(readFileSync(join(directory, 'sentinel'), 'utf8'), 'untouched');
  });
}
