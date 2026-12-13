// Actual published fold, accepted native Session events, live SessionData and JSONL replay.
// Stream visits measure the real fold only; this is not a wall-clock performance claim.
import test from 'node:test';
import assert from 'node:assert/strict';
import { fixture, load } from './fixtures/projection-native-runtime.mjs';
const { apply } = await load('dsh-session-stats');
const { AssistantStreamAccumulator, createAssistantMessage } = await load('dsh-llm');
let definition;
await apply({ sessionProjections: { register(value) { definition = value; } } });
const stateOf = (ctx, subject) => ctx.sessionData.getState(subject, 'sessionStats').value;
function stream(texts, start = 10) {
  const a = new AssistantStreamAccumulator();
  for (let i = 0; i < texts.length; i++) a.push({ time: start + i,
    chunk: { type: 'text-delta', index: 0, text: texts[i] } });
  a.push({ time: start + texts.length, chunk: { type: 'usage', usage: { outputTokens: 0 } } });
  a.push({ time: start + texts.length + 1,
    chunk: { type: 'finish', reason: { kind: 'error', failure: { code: 'NETWORK_ERROR', message: 'retry' } } } });
  return a.snapshot();
}
async function prepare(t, first = ['first'], next = Array(64).fill('')) {
  const f = await fixture(t, { plugins: ['dsh-session-stats'] }), live = await f.open();
  const owner = await live.create(), s = owner.agent.session;
  s.append('turn/start', { turn: 1 });
  const start = s.append('step/start', { turn: 1, step: 1 });
  let state = definition.apply(definition.init(), start);
  if (first !== null) state = definition.apply(state,
    s.append('assistant/attempt', { turn: 1, step: 1, stream: stream(first, 0) }));
  assert.deepEqual(stateOf(live.ctx, s), state, 'Actual native registry has the same accepted prefix');
  const event = s.append('assistant/attempt', { turn: 1, step: 1, stream: stream(next) });
  return { f, live, owner, s, state, event };
}
function visits(acceptedStream, action) {
  const original = Array.prototype[Symbol.iterator];
  let records = 0;
  Array.prototype[Symbol.iterator] = function () {
    const iterator = Reflect.apply(original, this, []);
    if (this !== acceptedStream) return iterator;
    return { next() { const r = iterator.next(); if (!r.done) records++; return r; },
      [Symbol.iterator]() { return this; } };
  };
  try { return { value: action(), records }; }
  finally { Array.prototype[Symbol.iterator] = original; }
}

test('already known token skips later accepted attempt stream and returns identical state', async t => {
  const { live, s, state, event } = await prepare(t), before = JSON.stringify(state);
  assert.equal(state.openStep.firstTokenTime, 0);
  const r = visits(event.data.stream, () => definition.apply(state, event));
  assert.equal(r.value, state);
  assert.equal(JSON.stringify(state), before);
  assert.deepEqual(stateOf(live.ctx, s), state);
  t.diagnostic(JSON.stringify({ knownTokenStreamRecordVisits: r.records }));
  assert.equal(r.records, 0, 'Old stream record visits removed, not total CPU instructions');
});

test('unknown first token still scans packed empty members and uses exact first time', async t => {
  const { live, s, state, event } = await prepare(t, null, ['', '', 'token']);
  const r = visits(event.data.stream, () => definition.apply(state, event));
  assert.equal(r.records, 1);
  assert.equal(r.value.openStep.firstTokenTime, 12);
  assert.equal(state.openStep.firstTokenTime, null);
  assert.deepEqual(stateOf(live.ctx, s), r.value);
});

test('empty packed and usage-only attempts keep unknown token and original state', async t => {
  for (const values of [[], ['', '', '']]) {
    const { live, s, state, event } = await prepare(t, null, values);
    const r = visits(event.data.stream, () => definition.apply(state, event));
    assert.equal(r.value, state);
    assert.equal(r.records, values.length ? 3 : 2);
    assert.deepEqual(stateOf(live.ctx, s), state);
  }
});

test('wrong turn or step and no open step do not inspect the stream', async t => {
  const { live, s, state } = await prepare(t);
  for (const [turn, step] of [[2, 1], [1, 2]]) {
    const event = s.append('assistant/attempt', { turn, step, stream: stream(['x']) });
    const r = visits(event.data.stream, () => definition.apply(state, event));
    assert.equal(r.records, 0);
    assert.equal(r.value, state);
    assert.deepEqual(stateOf(live.ctx, s), state);
  }
  const event = s.append('assistant/attempt', { turn: 1, step: 1, stream: stream(['x']) });
  const initial = definition.init();
  assert.equal(definition.apply(initial, event), initial);
});

test('later attempts retain first token and final native/cold wire totals remain exact', async t => {
  const f = await fixture(t, { plugins: ['dsh-session-stats'] }), live = await f.open();
  const owner = await live.create(), s = owner.agent.session;
  t.mock.timers.enable({ apis: ['Date'], now: 100 });
  s.append('turn/start', { turn: 1 });
  let state = definition.apply(definition.init(), s.append('step/start', { turn: 1, step: 1 }));
  for (const time of [110, 130, 150]) state = definition.apply(state,
    s.append('assistant/attempt', { turn: 1, step: 1, stream: stream(['token'], time) }));
  t.mock.timers.tick(100);
  state = definition.apply(state, s.append('assistant/message', { turn: 1, step: 1,
    message: createAssistantMessage({ source: { provider: 'p', model: 'm' }, content: [{ type: 'text', text: 'done' }] }),
    usage: { outputTokens: 4 }, stream: stream(['done'], 180) }, { surfaceOp: 'append' }));
  state = definition.apply(state, s.append('step/end', { turn: 1, step: 1 }));
  state = definition.apply(state, s.append('turn/end', { turn: 1, reason: { kind: 'completed' } }));
  const expected = { turns: 1, steps: 1, llmMs: 100, toolMs: 0, ttftMs: 10, ttftSteps: 1, decodeMs: 90, decodeTokens: 4 };
  assert.deepEqual(definition.wire.view(state), expected);
  assert.deepEqual(live.ctx.sessionProjections.getProjections(s, ['sessionStats']).values.sessionStats, expected);
  await live.ctx.sessions.flush(s);
  const events = await s.readEvents();
  await live.retire(owner);
  const cold = await live.cold();
  assert.deepEqual(await cold.readEvents(), events);
  assert.deepEqual(live.ctx.sessionProjections.getProjections(cold, ['sessionStats']).values.sessionStats, expected);
});

test('new step clears token and real persisted seeded SessionData replays the admitted snapshot', async t => {
  const { live, s, state, event } = await prepare(t);
  let expected = definition.apply(state, event);
  expected = definition.apply(expected, s.append('step/end', { turn: 1, step: 1 }));
  expected = definition.apply(expected, s.append('step/start', { turn: 1, step: 2 }));
  assert.equal(expected.openStep.firstTokenTime, null);
  expected = definition.apply(expected, s.append('assistant/attempt', { turn: 1, step: 2, stream: stream(['new'], 30) }));
  assert.equal(stateOf(live.ctx, s).openStep.firstTokenTime, 30);
  expected = definition.apply(expected, s.append('step/end', { turn: 1, step: 2 }));
  expected = definition.apply(expected, s.append('turn/end', { turn: 1, reason: { kind: 'completed' } }));
  const events = await s.readEvents();
  const restored = await live.ctx.sessionData.create(s.id + '-replay', {}, { seed: events });
  try {
    await restored.flush();
    assert.deepEqual(stateOf(live.ctx, restored), expected);
    assert.deepEqual(stateOf(live.ctx, s), expected);
    assert.deepEqual(await restored.readEvents(), events);
  } finally { await restored.close(); }
  const cold = await live.cold(s.id + '-replay');
  assert.deepEqual(await cold.readEvents(), events);
  assert.deepEqual(stateOf(live.ctx, cold), expected);
});
