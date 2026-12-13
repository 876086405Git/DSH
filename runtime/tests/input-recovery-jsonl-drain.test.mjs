// Exercise the actual JSONL live writer. A flush which joins a completed drain
// must include an input appended before that flush, even in the same JS job.
import assert from 'node:assert/strict';
import test from 'node:test';
import { fixture, message, events } from './fixtures/input-recovery-runtime.mjs';

async function writerFixture(t) {
  const f = await fixture(t);
  const { agent } = await f.create();
  await f.ctx.sessions.flush(agent.session);
  const writer = f.ctx.sessionPersistence.tracker.writers.get(agent.id);
  assert(writer && writer.state.materialized);
  assert.equal(writer.buffered.length, 0);
  assert.equal(writer.draining, undefined);
  return { ...f, agent, writer };
}

test('empty drain then synchronous input then session flush commits that input before acknowledgement', async t => {
  const f = await writerFixture(t);
  const trace = [];
  const empty = f.writer.drainLive();
  trace.push({ stage: 'empty-drain-started', buffered: f.writer.buffered.length, shared: !!f.writer.draining });
  f.agent.inbox.append('next-turn', message('after-empty-drain'));
  trace.push({ stage: 'synchronous-input', buffered: f.writer.buffered.length, shared: !!f.writer.draining });
  const flush = f.ctx.sessions.flush(f.agent.session);
  await Promise.all([empty, flush]);
  trace.push({ stage: 'flush-acknowledged', buffered: f.writer.buffered.length, shared: !!f.writer.draining });
  const stored = await f.storedEvents();
  t.diagnostic(JSON.stringify({ trace, storedCount: stored.length, liveCount: events(f.agent).length }));
  assert.deepEqual(stored, events(f.agent));
  assert.equal(f.writer.buffered.length, 0);
  assert.equal(f.adapter.requests.length, 0);
});

test('a nonempty shared drain includes later input in order without duplicate persistence', async t => {
  const f = await writerFixture(t);
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  f.cleanup.push(() => release.resolve());
  const persist = f.writer.persistContiguous;
  const batches = [];
  f.writer.persistContiguous = async function(batch) {
    batches.push(batch.map(event => event.seq));
    if (batches.length === 1) { entered.resolve(); await release.promise; }
    return persist.call(this, batch);
  };
  f.cleanup.push(() => { f.writer.persistContiguous = persist; });
  f.agent.inbox.append('next-turn', message('first-drain-input'));
  const first = f.ctx.sessions.flush(f.agent.session);
  await entered.promise;
  f.agent.inbox.append('next-turn', message('input-during-persistence'));
  const second = f.ctx.sessions.flush(f.agent.session);
  release.resolve();
  await Promise.all([first, second]);
  assert.deepEqual(batches, [[0], [1]]);
  assert.deepEqual(await f.storedEvents(), events(f.agent));
  assert.equal(f.writer.buffered.length, 0);
  assert.equal(f.adapter.requests.length, 0);
});

test('an existing mutation owner can flush when a cold empty drain gains input outside its lease', { timeout: 20000 }, async t => {
  const f = await fixture(t), { agent } = await f.create();
  const writer = f.ctx.sessionPersistence.tracker.writers.get(agent.id);
  assert.equal(writer.state.materialized, false);
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  f.cleanup.push(() => release.resolve());
  const owner = f.ctx.sessionPersistence.dshGoDeletion.withMutation(async () => {
    entered.resolve(); await release.promise;
    await f.ctx.sessions.flush(agent.session);
  });
  const ownerOutcome = owner.then(() => ({ ok: true }), error => ({ error }));
  await entered.promise;
  const outside = writer.drainLive();
  const outsideOutcome = outside.then(() => ({ ok: true }), error => ({ error }));
  agent.inbox.append('next-turn', message('cold-append-after-empty-drain'));
  for (let turn = 0; turn < 12 && writer.buffered.length !== 0; turn++) await Promise.resolve();
  const waiting = { materialized: writer.state.materialized, buffered: writer.buffered.length, shared: !!writer.draining };
  release.resolve();
  const outcomes = await Promise.all([ownerOutcome, outsideOutcome]);
  t.diagnostic(JSON.stringify({ beforeOwnerRelease: waiting, outcomes: outcomes.map(value => value.error?.name ?? 'ok') }));
  assert.deepEqual(outcomes, [{ ok: true }, { ok: true }]);
  assert.deepEqual(waiting, { materialized: false, buffered: 1, shared: false });
  assert.deepEqual(await f.storedEvents(), events(agent));
  assert.equal(f.adapter.requests.length, 0);
});

for (const kind of ['error', 'abort']) test(`shared drain preserves the original ${kind} and its buffered input until explicit retry`, async t => {
  const f = await writerFixture(t);
  const failure = Error(`Synthetic ${kind} from the storage boundary`);
  const abort = new AbortController();
  if (kind === 'abort') abort.abort(failure);
  const persist = f.writer.persistContiguous;
  let attempts = 0;
  f.writer.persistContiguous = async function() {
    attempts++;
    if (kind === 'abort') abort.signal.throwIfAborted();
    throw failure;
  };
  f.cleanup.push(() => { f.writer.persistContiguous = persist; });
  f.agent.inbox.append('next-turn', message(`retained-after-${kind}`));
  const first = f.ctx.sessions.flush(f.agent.session);
  const second = f.ctx.sessions.flush(f.agent.session);
  await Promise.all([
    assert.rejects(first, error => error === failure),
    assert.rejects(second, error => error === failure),
  ]);
  assert.equal(attempts, 1, 'Joining the failed drain must not automatically retry it');
  assert.equal(f.writer.buffered.length, 1);
  assert.equal(f.writer.drainPaused, true);
  assert.deepEqual(await f.storedEvents(), []);
  f.writer.persistContiguous = persist;
  await f.ctx.sessions.flush(f.agent.session);
  assert.deepEqual(await f.storedEvents(), events(f.agent));
  assert.equal(f.writer.buffered.length, 0);
  assert.equal(f.adapter.requests.length, 0);
});
