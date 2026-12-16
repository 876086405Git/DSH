import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { createAgentCommands as hostCommands, runAgentCommand as hostRun } from '../agent-host/lib/agents/commands.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { createAgentCommands as bridgeCommands, runAgentCommand as bridgeRun } from '../bridge/dsh-go-bridge/lib/agents/commands.js';

const tick = () => new Promise(resolve => setImmediate(resolve));
const ok = reply => { assert.equal(reply.ok, true, JSON.stringify(reply.error)); return reply.result; };

function fixture(t, Hub, commands, run) {
  const root = mkdtempSync(join(tmpdir(), 'agent-session-controls-'));
  const sessions = new Map();
  const backend = id => ({ id, descriptor: { label: id }, detect: async () => ({ installed: true }), async open(target) {
    const listeners = new Set(), key = `${id}/${target.sessionId}`;
    const session = {
      ref: { backendId: id, sessionId: target.sessionId }, cwd: root, status: 'running', capabilities: {},
      history: async () => [],
      subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
      emit(events) { for (const listener of listeners) listener(events); },
      async dispose() { await session.block; session.status = 'disposed'; },
    };
    sessions.set(key, session);
    return session;
  } });
  const hub = new Hub({ dataRoot: root, maxLive: 8, load: async () => ({
    claudeBackend: backend('claude'), codexBackend: backend('codex'), ACP_PRESETS: [],
  }) });
  const ops = commands(hub);
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  return { hub, sessions, call: message => run(ops, message),
    open: (backendId, sessionId) => hub.start({ backendId, target: { kind: 'resume', sessionId, cwd: root } }) };
}

for (const [name, Hub, commands, run] of [['host', HostHub, hostCommands, hostRun], ['bridge', BridgeHub, bridgeCommands, bridgeRun]]) {
  test(`${name}: live status reports instance start, activity and attached observer count`, async t => {
    t.mock.timers.enable({ apis: ['Date'], now: 1000 });
    const f = fixture(t, Hub, commands, run);
    const key = await f.open('codex', 'saved');
    const view = async () => ok(await f.call({ op: 'list' })).live[0];
    let row = await view();
    assert.equal(row.startedAt, 1000);
    assert.equal(row.lastActive, 1000);
    assert.equal(row.clients, 0);
    t.mock.timers.tick(10);
    const first = f.hub.attach(key, () => {});
    t.mock.timers.tick(10);
    const second = f.hub.attach(key, () => {});
    row = await view();
    assert.equal(row.clients, 2);
    assert.equal(row.lastActive, 1020);
    assert.equal(row.startedAt, 1000);
    t.mock.timers.tick(10);
    first.detach();
    assert.equal((await view()).clients, 1);
    t.mock.timers.tick(10);
    f.sessions.get(key).emit([{ type: 'session.title', title: 'active', source: 'auto' }]);
    row = await view();
    assert.equal(row.lastActive, 1040);
    assert.equal(row.startedAt, 1000);
    second.detach();
    await f.hub.close(key);
    t.mock.timers.tick(10);
    await f.open('codex', 'saved');
    row = await view();
    assert.equal(row.startedAt, 1050);
    assert.equal(row.clients, 0);
  });

  test(`${name}: close-all filters a backend, closes busy sessions and waits for disposal`, async t => {
    const f = fixture(t, Hub, commands, run);
    const keys = [await f.open('codex', 'one'), await f.open('codex', 'two'), await f.open('claude', 'other')];
    const observed = new Map(keys.map(key => [key, []]));
    for (const key of keys) f.hub.attach(key, message => observed.get(key).push(message));
    const gate = Promise.withResolvers();
    f.sessions.get(keys[0]).block = gate.promise;
    let settled = false, reply;
    const closing = f.call({ op: 'close-all', backend: 'codex' }).then(value => { settled = true; return value; });
    try {
      await tick();
      assert.equal(settled, false);
      assert.deepEqual(f.hub.liveSessions().map(row => row.key), [keys[2]]);
      for (const key of keys.slice(0, 2)) assert.deepEqual(observed.get(key), [{ op: 'closed', key, reason: 'closed' }]);
      assert.deepEqual(observed.get(keys[2]), []);
    } finally { gate.resolve(); reply = await closing; }
    assert.deepEqual(ok(reply), { closed: 2 });
    for (const key of keys.slice(0, 2)) assert.equal(f.sessions.get(key).status, 'disposed');
    assert.equal(f.sessions.get(keys[2]).status, 'running');
    assert.deepEqual(ok(await f.call({ op: 'close-all' })), { closed: 1 });
    assert.deepEqual(f.hub.liveSessions(), []);
    assert.deepEqual(ok(await f.call({ op: 'close-all' })), { closed: 0 });
  });

  test(`${name}: close-all waits for a captured session closed by another observer callback`, async t => {
    const f = fixture(t, Hub, commands, run);
    const first = await f.open('codex', 'first');
    const second = await f.open('codex', 'second');
    const gate = Promise.withResolvers();
    f.sessions.get(second).block = gate.promise;
    let nested, settled = false, reply;
    f.hub.attach(first, message => {
      if (message.op === 'closed') nested = f.hub.close(second);
    });
    const closing = f.call({ op: 'close-all' }).then(value => { settled = true; return value; });
    try {
      await tick();
      assert.ok(nested);
      assert.deepEqual(f.hub.liveSessions(), []);
      assert.equal(f.sessions.get(second).status, 'running');
      assert.equal(settled, false);
    } finally {
      gate.resolve();
      reply = await closing;
      await nested;
    }
    assert.deepEqual(ok(reply), { closed: 2 });
    assert.equal(f.sessions.get(second).status, 'disposed');
  });

  test(`${name}: a malformed close-all filter cannot turn into closing every session`, async t => {
    const f = fixture(t, Hub, commands, run);
    const key = await f.open('codex', 'keep');
    for (const backend of [null, '']) {
      const reply = await f.call({ op: 'close-all', backend });
      assert.equal(reply.ok, false);
      assert.equal(reply.error.code, 'bad-request');
      assert.equal(f.hub.liveSessions()[0].key, key);
    }
    assert.deepEqual(ok(await f.call({ op: 'close-all', backend: 'unknown' })), { closed: 0 });
    assert.equal(f.sessions.get(key).status, 'running');
  });
}
