// Real 0.3 Agent factory, Session publication and independent JSONL durability.
import assert from 'node:assert/strict';
import test from 'node:test';
import { fixture, interruptedSeed, events } from './fixtures/input-recovery-runtime.mjs';

for (const operation of ['create', 'resume']) test(`factory ${operation} recovery is flushed after Session publication and before Agent publication`, async t => {
  const f = await fixture(t);
  const { input, seed } = await interruptedSeed(f);
  if (operation === 'resume') await f.seed(f.id, seed);
  const order = [];
  let observed = 0;
  f.ctx.on('session/created', session => { if (session.id === f.id) order.push('session'); });
  f.ctx.on('session/event', (session, event) => {
    if (session.id === f.id && event.type === 'agent/inbox/spliced' && event.data.inserted.some(value => value.id === input.id)) order.push('recovery');
  });
  f.ctx.on('session/flush', session => { if (session.id === f.id) order.push('flush'); });
  f.ctx.on('agent/created', async ({ agent }) => {
    if (agent.id !== f.id) return;
    observed++;
    order.push('agent');
    assert.equal(f.ctx.sessions.get(agent.id), agent.session);
    assert.deepEqual(agent.inbox.nextTurn, observed === 1 ? [input] : []);
    assert.deepEqual(await f.storedEvents(agent.id), events(agent), 'Independent JSONL read sees recovery before Agent publication');
  });
  const first = operation === 'resume' ? await f.resume() : await f.create({ seed });
  assert.deepEqual(order, ['session', 'recovery', 'flush', 'agent']);
  assert.deepEqual(first.agent.inbox.nextTurn, [input]);
  assert.equal(first.agent.status, 'idle');
  assert.equal(f.adapter.requests.length, 0);
  const inserted = agent => events(agent).filter(event => event.type === 'agent/inbox/spliced' && event.data.inserted.some(value => value.id === input.id));
  assert.equal(inserted(first.agent).length, 2, 'Original insertion plus exactly one recovery');
  await f.retire(first);
  const resumed = await f.resume();
  assert.deepEqual(resumed.agent.inbox.nextTurn, [], 'Disposal of a ready owner explicitly cancels pending input');
  assert.equal(inserted(resumed.agent).length, 2, 'Reattachment cannot append duplicate recovery');
  assert.equal(observed, 2);
  assert.equal(f.adapter.requests.length, 0);
});

test('recovery flush rejection prevents Agent publication, releases ownership and permits explicit resume', async t => {
  const f = await fixture(t);
  const { input, seed } = await interruptedSeed(f);
  let published = 0;
  f.ctx.on('agent/created', ({ agent }) => { if (agent.id === f.id) published++; });
  const fault = Error('Synthetic recovery flush failure');
  const stop = f.ctx.on('session/flush', session => { if (session.id === f.id) throw fault; });
  f.cleanup.push(stop);
  await assert.rejects(f.create({ seed }), error => error === fault);
  assert.equal(published, 0);
  assert.equal(f.ctx.agents.get(f.id), undefined);
  assert.equal(f.ctx.sessions.get(f.id), undefined);
  assert.equal(f.ctx.sessionPersistence.tracker.writers.has(f.id), false);
  stop();
  const resumed = await f.resume();
  assert.deepEqual(resumed.agent.inbox.nextTurn, [input]);
  assert.equal(published, 1);
  assert.equal(f.adapter.requests.length, 0);
});

test('caller cancellation during the recovery checkpoint prevents Agent publication without losing durable input', async t => {
  const f = await fixture(t);
  const { input, seed } = await interruptedSeed(f);
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  f.cleanup.push(() => release.resolve());
  const stop = f.ctx.on('session/flush', async session => {
    if (session.id !== f.id) return;
    entered.resolve();
    await release.promise;
  });
  f.cleanup.push(stop);
  let published = 0;
  f.ctx.on('agent/created', ({ agent }) => { if (agent.id === f.id) published++; });
  const abort = new AbortController();
  const reason = Error('Synthetic cancel during recovery');
  const pending = f.create({ seed, signal: abort.signal });
  const rejected = assert.rejects(pending, error => error === reason);
  await entered.promise;
  abort.abort(reason);
  release.resolve();
  await rejected;
  assert.equal(published, 0);
  assert.equal(f.ctx.agents.get(f.id), undefined);
  assert.equal(f.ctx.sessions.get(f.id), undefined);
  assert.equal(f.ctx.sessionPersistence.tracker.writers.has(f.id), false);
  stop();
  const resumed = await f.resume();
  assert.deepEqual(resumed.agent.inbox.nextTurn, [input]);
  assert.equal(published, 1);
  assert.equal(f.adapter.requests.length, 0);
});
