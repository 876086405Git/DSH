// Publish only complete sessions; in-flight opens and closes retain ownership.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { AgentHub as BridgeAgentHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';

const tick = () => new Promise(resolve => setImmediate(resolve));
const create = { backendId: 'codex', target: { kind: 'create', cwd: '/w' } };

function fixture(t, hooks = {}, Hub = AgentHub) {
  const root = mkdtempSync(join(tmpdir(), 'agent-start-'));
  const sessions = [];
  const backend = { id: 'codex', async open(target) {
    const session = {
      ref: { backendId: 'codex', sessionId: target.kind === 'resume' ? target.sessionId : `s${sessions.length + 1}` },
      cwd: '/w', status: hooks.status ?? 'idle', capabilities: {},
      history: () => hooks.history ? hooks.history(session) : Promise.resolve([{ type: 'session.ready', sessionId: session.ref.sessionId, cwd: '/w' }]),
      subscribe() { return () => {}; },
      async dispose() { await hooks.dispose?.(session); session.status = 'disposed'; },
    };
    sessions.push(session);
    await hooks.open?.(session);
    return session;
  } };
  const hub = new Hub({ dataRoot: root, maxLive: 1, load: async () => ({ claudeBackend: { id: 'claude' }, codexBackend: backend, ACP_PRESETS: [], closeAllCodexHubs: hooks.unload }) });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  return { hub, sessions };
}

test('concurrent resumes wait for complete history before exposing the live key', async t => {
  const entered = Promise.withResolvers();
  const gate = Promise.withResolvers();
  const { hub, sessions } = fixture(t, { history: () => { entered.resolve(); return gate.promise; } });
  const target = { backendId: 'codex', target: { kind: 'resume', sessionId: 'saved', cwd: '/w' } };
  const first = hub.start(target);
  await entered.promise;
  let secondSettled = false;
  const second = hub.start(target).then(key => { secondSettled = true; return key; });
  await tick();
  const settledBeforeHistory = secondSettled;
  const publishedBeforeHistory = hub.liveSessions();
  gate.resolve([{ type: 'session.ready', sessionId: 'saved', cwd: '/w' }]);
  const [a, b] = await Promise.all([first, second]);
  assert.equal(settledBeforeHistory, false);
  assert.deepEqual(publishedBeforeHistory, []);
  assert.equal(a, b);
  assert.equal(sessions.length, 1);
  assert.equal(hub.attach(b, () => {}).events[0].type, 'session.ready');
});

test('a session finishing open after shutdown is disposed and never published', async t => {
  const entered = Promise.withResolvers();
  const gate = Promise.withResolvers();
  const { hub, sessions } = fixture(t, { open: () => { entered.resolve(); return gate.promise; } });
  const opening = hub.start(create);
  await entered.promise;
  const stopped = hub.dispose();
  gate.resolve();
  await assert.rejects(opening, { code: 'disposed' });
  await stopped;
  assert.deepEqual(hub.liveSessions(), []);
  assert.equal(sessions[0].status, 'disposed');
});

test('in-flight opens cannot exceed the process limit', async t => {
  const entered = Promise.withResolvers();
  const gate = Promise.withResolvers();
  const { hub, sessions } = fixture(t, { status: 'running', open: () => { entered.resolve(); return gate.promise; } });
  const first = hub.start(create);
  await entered.promise;
  const second = hub.start(create).then(key => ({ key }), error => ({ error }));
  await tick();
  const processesWhileOpening = sessions.length;
  gate.resolve();
  await first;
  const result = await second;
  assert.equal(processesWhileOpening, 1);
  assert.equal(result.error?.code, 'too-many-sessions');
});

test('eviction disposes the old process before starting its replacement', async t => {
  const entered = Promise.withResolvers();
  const gate = Promise.withResolvers();
  const { hub, sessions } = fixture(t, { dispose: session => {
    if (session.ref.sessionId === 's1') { entered.resolve(); return gate.promise; }
  } });
  await hub.start(create);
  const replacement = hub.start(create);
  await entered.promise;
  await tick();
  try { assert.equal(sessions.length, 1); }
  finally { gate.resolve(); }
  await replacement;
  assert.equal(sessions[0].status, 'disposed');
  assert.equal(sessions.length, 2);
});

test('a failed history read releases the process and leaves the next open usable', async t => {
  let fail = true;
  const { hub, sessions } = fixture(t, { history: async session => {
    if (fail) throw new Error('history unavailable');
    return [{ type: 'session.ready', sessionId: session.ref.sessionId, cwd: '/w' }];
  } });
  await assert.rejects(hub.start(create), /history unavailable/);
  assert.deepEqual(hub.liveSessions(), []);
  assert.equal(sessions[0].status, 'disposed');
  fail = false;
  const key = await hub.start(create);
  assert.equal(hub.attach(key, () => {}).events.length, 1);
});

test('an explicit close interleaved with opening retains its process slot until disposal', async t => {
  const observations = [];
  for (let depth = 0; depth < 9; depth += 1) {
    const gate = Promise.withResolvers();
    const { hub, sessions } = fixture(t, { dispose: session => session.ref.sessionId === 's1' ? gate.promise : undefined });
    const key = await hub.start(create);
    const opening = hub.start(create);
    for (let i = 0; i < depth; i += 1) await Promise.resolve();
    const closing = hub.close(key);
    await tick();
    observations.push({ depth, processesBeforeDisposal: sessions.length });
    gate.resolve();
    await Promise.all([opening, closing]);
  }
  assert.ok(observations.every(row => row.processesBeforeDisposal === 1), JSON.stringify(observations));
});

// Releasing sessions leaves the vendor's shared Codex process to the async module unload.
for (const [name, Hub] of [['host', AgentHub], ['bridge', BridgeAgentHub]]) {
  test(`${name}: dispose waits for the shared backend to close`, async t => {
    const unload = Promise.withResolvers();
    let unloading = false;
    const { hub } = fixture(t, { unload: () => { unloading = true; return unload.promise; } }, Hub);
    await hub.start(create);
    let disposed = false;
    const stopped = hub.dispose().then(() => { disposed = true; });
    try {
      while (!unloading) await tick();
      await tick();
      assert.equal(disposed, false);
    } finally {
      unload.resolve();
      await stopped;
    }
  });
}
