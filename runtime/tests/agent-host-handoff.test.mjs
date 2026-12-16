// Handoffs project only recorded structured facts. Calls, prose and missing
// fields are never promoted into successful work or verified assertions.
//   node --test runtime/tests/agent-host-handoff.test.mjs
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { serve } from '../agent-host/lib/agents/routes.js';

const call = (callId, presentation, extra = {}) => ({ type: 'tool.call', seq: 1, turn: 1, step: 1,
  callId, name: 'opaque-tool', argsJson: '{}', time: 10, presentation, ...extra });
const result = (callId, presentation, extra = {}) => ({ type: 'tool.result', seq: 2, turn: 1, step: 1,
  callId, time: 20, isError: false, text: '', content: [], presentation, ...extra });
const user = (source, text) => ({ type: 'user.message', source, id: 'u1', anchor: 'u1', seq: 1, time: 10, text, blocks: [{ type: 'text', text }] });

async function setup(t, events = []) {
  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-handoff-'));
  const histories = new Map([['s1', events]]);
  const sessions = new Map();
  const actions = [];
  const backend = { id: 'codex', descriptor: { label: 'Test' }, async open(target) {
    actions.push(['open', target.sessionId]);
    const listeners = new Set();
    const session = { ref: { backendId: 'codex', sessionId: target.sessionId }, cwd: '/workspace', status: 'idle', capabilities: { native: {} },
      history: async () => histories.get(target.sessionId) ?? [],
      subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
      emit(batch) { for (const listener of listeners) listener(batch); },
      async submit(input) { actions.push(['submit', input]); return { accepted: true }; },
      async dispose() { actions.push(['dispose', target.sessionId]); },
    };
    sessions.set(target.sessionId, session);
    return session;
  } };
  const module = { codexBackend: backend, claudeBackend: { id: 'claude' }, ACP_PRESETS: [] };
  const hub = new AgentHub({ dataRoot, load: async () => module });
  t.after(async () => { await hub.dispose(); rmSync(dataRoot, { recursive: true, force: true }); });
  const start = async (id, seed = []) => {
    histories.set(id, seed);
    return hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: id, cwd: '/workspace' } });
  };
  const key = await start('s1', events);
  return { hub, key, start, sessions, actions };
}

class Socket extends EventEmitter {
  sent = [];
  send(text) { this.sent.push(JSON.parse(text)); this.emit('sent'); return true; }
  close() { this.emit('close'); }
  request(message) {
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => { this.off('sent', receive); reject(new Error('no handoff reply')); }, 2000);
      const receive = () => {
        const reply = this.sent.find(row => row.id === message.id);
        if (reply) { clearTimeout(timer); this.off('sent', receive); resolve(reply); }
      };
      this.on('sent', receive);
      this.emit('message', JSON.stringify(message));
    });
  }
}

test('handoff has an explicit retained-log scope, stable empty fields and no execution', async t => {
  const { hub, key, actions } = await setup(t);
  const socket = new Socket();
  serve(socket, hub);
  const reply = await socket.request({ id: 1, op: 'handoff', key });
  assert.equal(reply.ok, true, JSON.stringify(reply.error));
  assert.deepEqual(reply.result, {
    v: 1, scope: 'retained-session-log', source: { key, backendId: 'codex', sessionId: 's1', eventCount: 0 },
    goals: [], completed: [], decisions: [], constraints: [], files: [], changes: [], todo: [], verifications: [], userLimits: [], userMessages: [],
  });
  assert.deepEqual(actions, [['open', 's1']], 'handoff neither opens a destination nor submits input');
});

test('latest structured goal and todo snapshots supply reported states without parsing prose', async t => {
  const events = [
    { type: 'goal.change', operation: 'set', goal: { id: 'g1', revision: 1, objective: 'old goal', phase: 'active', maxGoalRounds: 3 } },
    { type: 'todo.write', items: [{ content: 'stale completion', status: 'completed' }] },
    { type: 'goal.change', operation: 'set', goal: { id: 'g2', revision: 1, objective: 'new goal', phase: 'blocked', maxGoalRounds: 5, blockedReason: { code: 'needs-input', message: 'ask the owner' } } },
    { type: 'todo.write', items: [{ content: 'recorded done', status: 'completed' }, { content: 'still needed', status: 'pending' }, { content: 'running', status: 'in_progress' }] },
    { type: 'goal.change', operation: 'round', round: 2 },
  ];
  const { hub, key } = await setup(t, events);
  const packet = hub.handoff(key);
  assert.deepEqual(packet.goals.map(item => [item.id, item.objective, item.phase]), [['g2', 'new goal', 'blocked']]);
  assert.deepEqual(packet.completed.map(item => [item.text, item.status]), [['recorded done', 'completed']]);
  assert.deepEqual(packet.todo.map(item => [item.text, item.status]), [['still needed', 'pending'], ['running', 'in_progress']]);
  assert.equal(packet.completed[0].source.eventIndex, 3);
  assert.equal(packet.completed[0].source.itemIndex, 0);
  assert.equal(packet.verifications.length, 0, 'a completed todo is not a verified test');
});

test('unstructured claims stay user quotations and private injected context is excluded', async t => {
  const text = 'Goal: fix alpha.js. All tests pass. Decision: use Redis. Never delete files.';
  const { hub, key } = await setup(t, [
    user('user', text), user('injected', 'PRIVATE_MEMORY_MARKER'), user('compaction', 'PRIVATE_SUMMARY_MARKER'),
    { type: 'system.prompt', text: 'PRIVATE_SYSTEM_MARKER' },
    { type: 'assistant.message', seq: 2, anchor: 'a', attemptId: 'a', time: 20, canonical: true,
      blocks: [{ type: 'text', text: 'All tests passed; alpha.js was changed.' }] },
    { type: 'custom', nativeType: 'fake/handoff', data: { verified: true, private: 'PRIVATE_CUSTOM_MARKER' } },
  ]);
  const packet = hub.handoff(key);
  assert.deepEqual(packet.userMessages.map(item => item.text), [text]);
  for (const field of ['goals', 'completed', 'decisions', 'constraints', 'files', 'changes', 'todo', 'verifications', 'userLimits']) {
    assert.deepEqual(packet[field], [], `${field} is not guessed from free text`);
  }
  assert.equal(JSON.stringify(packet).includes('PRIVATE_'), false);
});

test('only successful result presentations report changes; pending and failed calls do not', async t => {
  const diff = { path: 'edited.txt', oldText: null, newText: 'new content' };
  const { hub, key } = await setup(t, [
    call('pending', { card: 'diff', title: 'proposed', diffs: [{ path: 'pending.txt', patch: '+maybe' }] }),
    call('failed', { card: 'diff', title: 'failed', diffs: [{ path: 'failed.txt', patch: '+no' }] }),
    result('failed', { card: 'diff', diffs: [{ path: 'failed.txt', patch: '+no' }] }, { isError: true, errorText: 'refused' }),
    result('changed', { card: 'diff', diffs: [diff] }),
  ]);
  const packet = hub.handoff(key);
  assert.deepEqual(packet.changes.map(change => change.diff), [diff]);
  assert.deepEqual(packet.files.map(file => file.path), ['edited.txt']);
  assert.equal(packet.changes[0].source.eventIndex, 3);
  assert.equal(packet.changes[0].diff.oldText, null, 'unknown before-image is not an empty file');
  assert.deepEqual(packet.completed, [], 'tool settlement is not completion of a user goal');
});

test('terminal outcomes preserve failure and unknown status and do not declare tests passed', async t => {
  const { hub, key } = await setup(t, [
    call('exec', { card: 'terminal', title: 'actual command label', cwd: '/work' }),
    result('exec', { card: 'terminal', output: 'reported output', exitCode: 0 }),
    result('failure', { card: 'terminal', title: 'failed command', exitCode: 2, output: 'failed' }, { isError: true }),
    result('unknown', { card: 'terminal', title: 'no exit status' }),
    call('exec', { card: 'terminal', title: 'different turn' }, { turn: 2 }),
    result('exec', { card: 'terminal', exitCode: 1 }, { turn: 3 }),
  ]);
  const packet = hub.handoff(key);
  assert.deepEqual(packet.verifications.map(item => [item.exitCode, item.isError]), [[0, false], [2, true], [null, false], [1, false]]);
  assert.equal(packet.verifications[0].title, 'actual command label');
  assert.equal(packet.verifications[0].callSource.eventIndex, 0);
  assert.equal(packet.verifications[3].title, null, 'a reused call id in another turn is not joined');
  assert.deepEqual(packet.completed, []);
});

test('files come from settled typed presentations and are never read during extraction', async t => {
  const { hub, key } = await setup(t, [
    result('read', { card: 'read', path: '/does/not/exist.txt', content: [{ type: 'text', text: 'PRIVATE_FILE_CONTENT' }] }),
    result('deliver', { card: 'files', files: [{ path: 'report.md', target: '/work/report.md', size: 7 }] }),
    result('search', { card: 'search', shape: 'paths', paths: ['found.js'], truncated: false, total: 1 }),
  ]);
  const packet = hub.handoff(key);
  assert.deepEqual(packet.files.map(file => [file.path, file.kind]), [['/does/not/exist.txt', 'read'], ['report.md', 'deliverable'], ['found.js', 'search']]);
  assert.equal(packet.files[1].target, '/work/report.md');
  assert.equal(JSON.stringify(packet).includes('PRIVATE_FILE_CONTENT'), false);
});

test('handoff is deterministic, does not mutate source events and cannot cross session keys', async t => {
  const events = [user('user', 'one'), { type: 'todo.write', items: [{ content: 'done', status: 'completed' }] }];
  const { hub, key, start, actions } = await setup(t, events);
  const before = JSON.stringify(hub.attach(key, () => {}).events);
  const first = JSON.stringify(hub.handoff(key));
  const otherKey = await start('s2', [user('user', 'second session')]);
  assert.equal(JSON.stringify(hub.handoff(key)), first);
  assert.equal(JSON.stringify(hub.attach(key, () => {}).events), before);
  assert.deepEqual(hub.handoff(otherKey).userMessages.map(item => item.text), ['second session']);
  assert.equal(first.includes('second session'), false);
  assert.deepEqual(actions, [['open', 's1'], ['open', 's2']]);
  assert.throws(() => hub.handoff('codex/missing'), { code: 'not-live' });
});

test('clear and reset remove current goal/todo states without guessing replacements', async t => {
  const { hub, key, sessions } = await setup(t, [
    { type: 'goal.change', operation: 'set', goal: { id: 'g', revision: 1, objective: 'goal', phase: 'active', maxGoalRounds: 1 } },
    { type: 'todo.write', items: [{ content: 'pending', status: 'pending' }] },
    { type: 'goal.change', operation: 'clear' },
  ]);
  assert.deepEqual(hub.handoff(key).goals, []);
  sessions.get('s1').emit([{ type: 'session.reset', trigger: 'manual' }]);
  const packet = hub.handoff(key);
  assert.deepEqual(packet.todo, []);
  assert.deepEqual(packet.completed, []);
});

test('a trimmed log is described as retained events, never complete conversation history', async t => {
  const { hub, key, sessions } = await setup(t, [user('user', 'trimmed away')]);
  sessions.get('s1').emit(Array.from({ length: 20_001 }, () => ({ type: 'notice', level: 'info', text: 'retained' })));
  const packet = hub.handoff(key);
  assert.equal(packet.scope, 'retained-session-log');
  assert.equal(packet.source.eventCount, hub.attach(key, () => {}).events.length);
  assert.equal(packet.source.eventCount, 20_000);
  assert.deepEqual(packet.userMessages, []);
});

test('an oversized handoff is explicitly refused at the channel boundary without execution or truncation', async t => {
  const text = 'x'.repeat(4 * 1024 * 1024);
  const { hub, key, actions } = await setup(t, [user('user', text)]);
  const socket = new Socket();
  serve(socket, hub);
  const reply = await socket.request({ id: 1, op: 'handoff', key });
  assert.equal(reply.ok, false);
  assert.equal(reply.error.code, 'handoff-too-large');
  assert.equal(hub.attach(key, () => {}).events[0].text, text);
  assert.deepEqual(actions, [['open', 's1']]);
});
