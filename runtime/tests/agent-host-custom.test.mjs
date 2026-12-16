// Custom ACP registration is durable host configuration, not a live process.
// Failed writes must leave it unchanged; removing it must not close a session.
//   node --test runtime/tests/agent-host-custom.test.mjs
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { serve } from '../agent-host/lib/agents/routes.js';
import { AgentHub as BridgeAgentHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';

class Socket extends EventEmitter {
  pending = new Map();
  send(text) {
    const message = JSON.parse(text);
    this.pending.get(message.id)?.(message);
    this.pending.delete(message.id);
  }
  request(message) {
    const reply = new Promise(resolve => this.pending.set(message.id, resolve));
    this.emit('message', JSON.stringify(message));
    return reply;
  }
}

function fixture(t, Hub = AgentHub) {
  const root = mkdtempSync(join(tmpdir(), 'custom-acp-'));
  const hubs = [], specs = [], opened = [], detected = [];
  const backend = (id, label = id) => ({
    id, descriptor: { label },
    async detect() { detected.push(id); return { installed: true }; },
    async open(target) {
      const session = {
        ref: { backendId: id, sessionId: 'session-1' }, cwd: target.cwd,
        status: 'idle', capabilities: {}, history: async () => [],
        subscribe: () => () => {},
        async dispose() { session.status = 'disposed'; },
      };
      opened.push(session);
      return session;
    },
  });
  const module = {
    claudeBackend: backend('claude'), codexBackend: backend('codex'),
    ACP_PRESETS: [{ key: 'agy', label: 'Antigravity', command: 'agy', args: ['acp'] }],
    createAcpBackend(spec) { specs.push(spec); return backend(`acp:${spec.key}`, spec.label); },
  };
  const makeHub = (load = async () => module) => {
    const hub = new Hub({ dataRoot: root, load });
    hubs.push(hub);
    return hub;
  };
  const hub = makeHub();
  t.after(async () => { await Promise.all(hubs.map(item => item.dispose())); rmSync(root, { recursive: true, force: true }); });
  return { root, hub, makeHub, specs, opened, detected, backend };
}

const spec = label => ({ label, command: 'C:\\Program Files\\Agent\\agent.exe', args: ['acp', 'literal spaces & symbols'] });

test('custom agents survive hub restart and preserve literal argv without extra host grants', async t => {
  const { hub, makeHub, specs, detected } = fixture(t);
  const row = await hub.addCustomAgent({ ...spec('My agent'), env: { PRIVATE_TOKEN: 'not-forwarded' }, mcpServers: ['not-forwarded'] });
  assert.match(row.id, /^acp:custom-/);
  assert.deepEqual(row, { id: row.id, ...spec('My agent') });
  assert.deepEqual(detected, [], 'saving configuration does not probe or start its command');
  const custom = specs.find(item => `acp:${item.key}` === row.id);
  assert.deepEqual(Object.keys(custom).sort(), ['args', 'command', 'key', 'label']);
  assert.deepEqual(await makeHub().customAgents(), [row]);
  const rows = await hub.list();
  assert.deepEqual(rows.map(item => item.id), ['claude', 'codex', 'acp:agy', row.id]);
  assert.equal(rows.at(-1).custom, true);
  assert.equal(rows[2].custom, undefined);
});

test('concurrent additions and removal persist without losing other registrations', async t => {
  const { hub, makeHub } = fixture(t);
  const [a, b] = await Promise.all([hub.addCustomAgent(spec('A')), hub.addCustomAgent(spec('B'))]);
  assert.notEqual(a.id, b.id);
  assert.deepEqual(await hub.customAgents(), [a, b]);
  await hub.removeCustomAgent(a.id);
  assert.deepEqual(await makeHub().customAgents(), [b]);
  await assert.rejects(hub.removeCustomAgent('acp:agy'), { code: 'unknown-custom-agent' });
  assert.deepEqual(await hub.customAgents(), [b]);
});

test('invalid command configuration does not persist or register a backend', async t => {
  const { hub, root } = fixture(t);
  for (const raw of [null, {}, { ...spec(''), label: '' }, { ...spec('A'), command: 'bad\0command' },
    { ...spec('A'), args: 'acp' }, { ...spec('A'), args: [1] }, { ...spec('A'), args: ['bad\0arg'] }]) {
    await assert.rejects(hub.addCustomAgent(raw), { code: 'bad-request' });
  }
  assert.deepEqual(await hub.customAgents(), []);
  assert.throws(() => readFileSync(join(root, 'custom-acp.json')), { code: 'ENOENT' });
});

test('removing a registration prevents new opens but preserves its existing live session', async t => {
  const { hub, opened } = fixture(t);
  const row = await hub.addCustomAgent(spec('A'));
  const key = await hub.start({ backendId: row.id, target: { kind: 'create', cwd: tmpdir() } });
  await hub.removeCustomAgent(row.id);
  assert.equal(opened[0].status, 'idle');
  assert.equal(hub.attach(key, () => {}).key, key);
  assert.equal(await hub.start({ backendId: row.id, target: { kind: 'resume', sessionId: 'session-1' } }), key);
  assert.equal(opened.length, 1);
  await assert.rejects(hub.start({ backendId: row.id, target: { kind: 'create', cwd: tmpdir() } }), { code: 'unknown-backend' });
});

test('invalid persisted configuration is reported and never replaced with an empty list', async t => {
  const { hub, root } = fixture(t);
  const path = join(root, 'custom-acp.json');
  writeFileSync(path, '{broken');
  await assert.rejects(hub.customAgents(), { code: 'custom-agents-invalid' });
  await assert.rejects(hub.addCustomAgent(spec('A')), { code: 'custom-agents-invalid' });
  assert.equal(readFileSync(path, 'utf8'), '{broken');
});

for (const [name, Hub] of [['host', AgentHub], ['bridge', BridgeAgentHub]]) {
  test(`${name}: invalid persisted structures reject the whole file without replacing it`, async t => {
    const { hub, root } = fixture(t, Hub);
    const path = join(root, 'custom-acp.json');
    const stored = { key: 'custom-persisted', ...spec('Saved agent') };
    for (const raw of [null, {}, [null], [spec('Missing key')], [{ ...stored, key: 'agy' }],
      [{ ...stored, key: 'custom-' }], [{ ...stored, key: 'custom-bad\0key' }],
      [{ ...stored, args: 'acp' }], [stored, { ...stored, label: 'Duplicate' }],
      [stored, { ...stored, key: 'custom-second', command: 'bad\0command' }]]) {
      const original = `${JSON.stringify(raw)}\n`;
      writeFileSync(path, original);
      await assert.rejects(hub.customAgents(), { code: 'custom-agents-invalid' });
      await assert.rejects(hub.addCustomAgent(spec('New agent')), { code: 'custom-agents-invalid' });
      assert.equal(readFileSync(path, 'utf8'), original);
    }
    // A rejected file is not cached: fixing it takes effect on the next read.
    writeFileSync(path, `${JSON.stringify([stored])}\n`);
    assert.deepEqual(await hub.customAgents(), [{ id: 'acp:custom-persisted', ...spec('Saved agent') }]);
  });
}

test('the owner channel exposes custom configuration through add, list and remove', async t => {
  const { hub } = fixture(t);
  const socket = new Socket();
  serve(socket, hub);
  const added = await socket.request({ id: 1, op: 'custom-agent-add', agent: spec('From channel') });
  assert.equal(added.ok, true);
  assert.deepEqual(await socket.request({ id: 2, op: 'custom-agents' }), { id: 2, ok: true, result: { agents: [added.result] } });
  assert.deepEqual(await socket.request({ id: 3, op: 'custom-agent-remove', backend: added.result.id }), { id: 3, ok: true, result: {} });
  assert.deepEqual(await hub.customAgents(), []);
  socket.emit('close');
});

test('the bundled ACP factory receives literal custom arguments in a real child process', async t => {
  const { root, makeHub, backend } = fixture(t);
  const script = join(root, 'agent.cjs');
  const argvPath = join(root, 'argv.json');
  writeFileSync(script, String.raw`
const rl = require('node:readline').createInterface({ input: process.stdin });
require('node:fs').writeFileSync(process.argv[2], JSON.stringify(process.argv.slice(3)));
const send = value => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', ...value }) + '\n');
rl.on('line', line => {
  const message = JSON.parse(line);
  if (message.method === 'initialize') send({ id: message.id, result: { protocolVersion: 1, agentCapabilities: {} } });
  if (message.method === 'session/new') send({ id: message.id, result: { sessionId: 'custom-session' } });
});
`);
  const real = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
  const hub = makeHub(async () => ({ ...real, claudeBackend: backend('claude'), codexBackend: backend('codex'), ACP_PRESETS: [] }));
  const args = ['spaces stay together', '& echo literal', '$HOME', 'quote"tail\\'];
  const row = await hub.addCustomAgent({ label: 'Local echo', command: process.execPath, args: [script, argvPath, ...args] });
  const key = await hub.start({ backendId: row.id, target: { kind: 'create', cwd: root } });
  assert.equal(key, `${row.id}/custom-session`);
  assert.deepEqual(JSON.parse(readFileSync(argvPath, 'utf8')), args);
});
