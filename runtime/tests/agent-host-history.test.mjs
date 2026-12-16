// Subscribe before history; replay the seed before live events above its sequence watermark.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

const ready = { type: 'session.ready', sessionId: 's1', cwd: '/w', model: 'm1' };
const create = { backendId: 'codex', target: { kind: 'create', cwd: '/w' } };
function fixture(t, history) {
  const root = mkdtempSync(join(tmpdir(), 'agent-history-'));
  const listeners = new Set();
  const session = {
    ref: { backendId: 'codex', sessionId: 's1' }, cwd: '/w', status: 'idle', capabilities: {},
    history: () => history(session),
    subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
    emit(batch) { for (const listener of listeners) listener(batch); },
    async dispose() { session.status = 'disposed'; },
  };
  const hub = new AgentHub({ dataRoot: root, load: async () => ({ claudeBackend: { id: 'claude' }, codexBackend: { id: 'codex', open: async () => session }, ACP_PRESETS: [] }) });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  return { hub, session, listeners };
}

test('an event queued by history is retained after the captured seed', async t => {
  const next = { type: 'session.title', title: 'live', source: 'auto' };
  const { hub } = fixture(t, session => {
    queueMicrotask(() => session.emit([next]));
    return Promise.resolve([ready]);
  });
  const key = await hub.start(create);
  assert.deepEqual(hub.attach(key, () => {}).events, [ready, next]);
});

test('live settlements waiting for the seed compact that seed in event order', async t => {
  const entered = Promise.withResolvers();
  const seed = Promise.withResolvers();
  const { hub, session } = fixture(t, () => { entered.resolve(); return seed.promise; });
  const opening = hub.start(create);
  await entered.promise;
  const message = { type: 'assistant.message', attemptId: 'a1', seq: 1, blocks: [{ type: 'text', text: 'done' }], canonical: true };
  const end = { type: 'assistant.attempt.end', attemptId: 'a1', outcome: 'committed' };
  session.emit([message]);
  session.emit([end]);
  seed.resolve([ready, { type: 'assistant.delta', attemptId: 'a1', delta: { kind: 'text', text: 'partial' } }]);
  const key = await opening;
  assert.deepEqual(hub.attach(key, () => {}).events, [ready, message, end]);
});

test('a rejected seed releases the subscriber and opened process', async t => {
  const entered = Promise.withResolvers();
  const seed = Promise.withResolvers();
  const { hub, session, listeners } = fixture(t, () => { entered.resolve(); return seed.promise; });
  const opening = hub.start(create);
  const failure = assert.rejects(opening, /seed unavailable/);
  await entered.promise;
  session.emit([{ type: 'session.title', title: 'late', source: 'auto' }]);
  seed.reject(new Error('seed unavailable'));
  await failure;
  assert.deepEqual(hub.liveSessions(), []);
  assert.equal(listeners.size, 0);
  assert.equal(session.status, 'disposed');
});

test('the history sequence watermark filters buffered batches while preserving their order', async t => {
  const entered = Promise.withResolvers();
  const gate = Promise.withResolvers();
  const { hub, session } = fixture(t, () => { entered.resolve(); return gate.promise; });
  const message = seq => ({ type: 'user.message', seq, id: `m${seq}`, anchor: `m${seq}`, source: 'user', text: `input ${seq}`, blocks: [], time: seq });
  const low = message(3), high = message(7), next = message(8), last = message(9);
  const unsequenced = { type: 'session.title', title: 'live', source: 'auto' };
  const opening = hub.start(create);
  await entered.promise;
  session.emit([low, next]);
  session.emit([unsequenced, high, last]);
  gate.resolve([ready, low, high]);
  const key = await opening;
  assert.deepEqual(hub.attach(key, () => {}).events, [ready, low, high, next, unsequenced, last]);
});
