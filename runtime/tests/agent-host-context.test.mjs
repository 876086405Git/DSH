// How full the context is reaches clients that only listen: after every
// response, and from the backend's own count at open and when a turn ends.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';

const settle = () => new Promise(resolve => setImmediate(resolve));
const reply = (usage, extra = {}) => ({ type: 'assistant.message', attemptId: 'a', blocks: [], usage, ...extra });

async function fixture(t, Hub, { usage, history = [] }) {
  const root = mkdtempSync(join(tmpdir(), 'agent-context-'));
  let emit;
  const hub = new Hub({ dataRoot: root, load: async () => ({
    claudeBackend: { id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: true }), open: async () => ({
      ref: { backendId: 'claude', sessionId: 's1' }, cwd: root, status: 'idle', capabilities: { context: { usage } },
      history: async () => history, subscribe(listener) { emit = listener; return () => {}; }, dispose: async () => {},
    }) },
    codexBackend: { id: 'codex', descriptor: { label: 'Codex' }, detect: async () => ({ installed: false }) },
    ACP_PRESETS: [],
  }) });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  const key = await hub.start({ backendId: 'claude', target: { kind: 'resume', sessionId: 's1', cwd: root } });
  const seen = [];
  const attached = hub.attach(key, message => { if (message.op === 'events') seen.push(...message.events); });
  seen.push(...attached.events);
  await settle();
  return { hub, key, emit: events => emit(events), take: () => seen.splice(0).filter(event => event.type.startsWith('context.')) };
}

for (const [name, Hub] of [['host', HostHub], ['bridge', BridgeHub]]) {
  test(`${name}: opening tells the context, each response moves it, a turn's end counts again`, async t => {
    let used = 10;
    const f = await fixture(t, Hub, { usage: async () => ({ used, max: 200, categories: [] }) });
    assert.deepEqual(f.take(), [{ type: 'context.usage', used: 10, max: 200 }]);
    f.emit([{ type: 'turn.start', turn: 1 }, reply({ input: 3, cacheRead: 20, cacheWrite: 5, output: 2 })]);
    await settle();
    assert.deepEqual(f.take(), [{ type: 'context.usage', used: 30 }]);
    used = 34;
    f.emit([{ type: 'turn.end', turn: 1, reason: { kind: 'completed' } }]);
    await settle();
    assert.deepEqual(f.take(), [{ type: 'context.usage', used: 34, max: 200 }]);
    assert.deepEqual(f.hub.attach(f.key, () => {}).events.filter(event => event.type === 'context.usage').length, 1);
  });

  test(`${name}: a subagent's response, or one without counts, leaves the context alone`, async t => {
    const f = await fixture(t, Hub, { usage: async () => { throw new Error('not yet'); } });
    f.emit([reply({ input: 900 }, { parentCallId: 'task1' }), reply(undefined), reply({ input: 0, output: 0 })]);
    await settle();
    assert.deepEqual(f.take(), []);
  });

  test(`${name}: a count asked before a newer response only tells the window`, async t => {
    let answer;
    const f = await fixture(t, Hub, { usage: () => new Promise(resolve => { answer = resolve; }) });
    f.emit([reply({ input: 50 })]);
    answer({ used: 10, max: 200, categories: [] });
    await settle();
    assert.deepEqual(f.take(), [{ type: 'context.usage', used: 50 }, { type: 'context.capacity', contextWindow: 200 }]);
  });

  test(`${name}: a backend that reports its own context is not second-guessed`, async t => {
    let reads = 0;
    const own = { type: 'context.usage', used: 7, max: 100 };
    const f = await fixture(t, Hub, { usage: async () => { reads += 1; return { used: 1, max: 2 }; }, history: [own] });
    f.emit([reply({ input: 50 }), { type: 'turn.end', turn: 1, reason: { kind: 'completed' } }]);
    await settle();
    assert.equal(reads, 0);
    assert.deepEqual(f.take(), [own]);
  });
}
