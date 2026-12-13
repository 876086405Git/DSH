// Published batch module and Cordis dispatch, with synthetic owners and pipeline.
// DSH_PREFIX=<prepared prefix> node --test runtime/tests/phone-caller-batch.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

if (!process.env.DSH_PREFIX) throw new Error('Set DSH_PREFIX to the prepared patched runtime');
const base = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
const { executeToolBatch } = await import(pathToFileURL(join(base, 'dsh-tools/lib/pipeline.js')));
const { Context } = await import(pathToFileURL(join(base, 'cordis/lib/index.js')));
const agent = (t, id) => {
  const ctx = new Context(), emitted = [];
  let seq = 0;
  t.after(() => ctx.fiber.dispose());
  ctx.on('dsh-go/phone-run-end', payload => emitted.push(payload));
  return { session: { id, append() { return seq++; } }, ctx, emitted };
};
const publish = (owner, subject, type, data) => owner.ctx.emit('session/event', subject, { type, data });
let seq = 0;
async function call(owner, turn, before = async () => {}) {
  let captured;
  const pipeline = {
    executionMode: () => ({ kind: 'parallel' }),
    async prepare(exec) { await before(); return { kind: 'dispatch', exec }; },
    async dispatch(exec) { captured = exec; return { result: { content: [], isError: false } }; },
    async complete(_exec, outcome) { return outcome.result; },
  };
  await executeToolBatch({
    calls: [{ id: String(++seq), name: 'screen', arguments: JSON.stringify({ phoneCaller: { sessionId: 'forged', runId: 'forged' } }) }],
    ...(owner ? { agent: owner } : {}), ...(turn === undefined ? {} : { log: { turn, step: 1 } }),
    signal: new AbortController().signal,
  }, pipeline);
  return captured;
}

test('owner and turn survive delay; same turn stable, recreated Agent distinct, raw args ignored', async t => {
  const a = agent(t, 'A'), b = agent(t, 'B');
  const gate = Promise.withResolvers(), entered = Promise.withResolvers();
  const old = call(a, 1, async () => { entered.resolve(); await gate.promise; });
  await entered.promise;
  const next = await call(a, 2), other = await call(b, 1);
  gate.resolve();
  const previous = await old, same = await call(a, 1), restored = await call(agent(t, 'A'), 1);
  assert.equal(previous.phoneCaller.sessionId, 'A');
  assert.equal(other.phoneCaller.sessionId, 'B');
  assert.equal(previous.phoneCaller.runId, same.phoneCaller.runId);
  for (const item of [next, other, restored]) assert.notEqual(item.phoneCaller.runId, previous.phoneCaller.runId);
  assert.equal(previous.arguments.phoneCaller.sessionId, 'forged');
  assert.ok(Object.isFrozen(previous.phoneCaller));
  assert.throws(() => { previous.phoneCaller.sessionId = 'B'; }, TypeError);
});

test('calls without host Agent or logged turn retain legacy attribution', async t => {
  assert.equal((await call(undefined, undefined)).phoneCaller, undefined);
  assert.equal((await call(agent(t, 'A'), undefined)).phoneCaller, undefined);
});


test('published batch emits each end once for its exact turn and original session object', async t => {
  const a = agent(t, 'A'), b = agent(t, 'B');
  const first = await call(a, 1), next = await call(a, 2);
  publish(a, b.session, 'turn/end', { turn: 1 });
  publish(a, a.session, 'step/end', { turn: 1 });
  publish(a, a.session, 'agent/turn-stopping', { turn: 1 });
  assert.equal(a.emitted.length, 0);
  for (const turn of [1, 2]) publish(a, a.session, 'turn/end', { turn });
  assert.deepEqual(a.emitted.map(({ runId }) => runId), [first.phoneCaller.runId, next.phoneCaller.runId]);
  assert.ok(a.emitted.every(e => e.agent === a && e.sessionId === 'A'));
  const restored = agent(t, 'A');
  const fresh = await call(restored, 1);
  publish(restored, restored.session, 'turn/end', { turn: 1 });
  assert.equal(restored.emitted[0].runId, fresh.phoneCaller.runId);
  assert.notEqual(fresh.phoneCaller.runId, first.phoneCaller.runId);
});


test('end classification is finite and never forwards reason bodies', async t => {
  const a = agent(t, 'classification'); await call(a, 1);
  const cases = [
    [{ kind: 'completed', body: 'secret' }, 'completed'],
    ...['aborted', 'error', 'blocked', 'max-tokens'].map(kind => [{ kind, message: 'secret' }, 'other']),
    [null, 'unknown'], [{ kind: 'new-future-kind', message: 'secret' }, 'unknown'],
  ];
  for (const [reason, expected] of cases) {
    publish(a, a.session, 'turn/end', { turn: 1, reason });
    const event = a.emitted.at(-1);
    assert.equal(event.completion, expected);
    assert.deepEqual(Object.keys(event).sort(), ['agent', 'completion', 'runId', 'sessionId']);
  }
});
