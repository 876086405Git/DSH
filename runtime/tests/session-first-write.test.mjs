// Real Agent, Schedule, SessionData, JSONL and native writer leases.
// DSH_PREFIX=<isolated S03+S21 prefix> node --test runtime/tests/session-first-write.test.mjs
import assert from 'node:assert/strict';
import test from 'node:test';
import { fixture, gate, load, signal } from './fixtures/session-first-write-runtime.mjs';

const { createUserMessage } = await load('dsh-llm');
const message = text => createUserMessage({ content: [{ type: 'text', text }], source: { kind: 'user' } });

async function storedEvents(f) {
  const handle = await f.ctx.sessionPersistence.open(f.id, 'read');
  try {
    const { events } = await handle.read();
    assert.deepEqual(events.map(event => event.seq), events.map((_, index) => index));
    return events;
  } finally { await handle.close(); }
}

test('notification first write and immediate manual delivery settle under the mutation fence', { timeout: 20000 }, async t => {
  const f = await fixture(t);
  const notificationStart = gate(), firstWrite = gate(), releaseWrite = gate();
  const activation = gate(), releaseActivation = gate(), noticeOwnsFence = gate();
  const persistence = f.ctx.sessionPersistence, seam = persistence.dshGoDeletion;
  const originalMaterialize = persistence.materialize, originalMutation = seam.withMutation;
  let stage = 'create', paused = false;
  // Delay the already asynchronous notice until management has returned. Its
  // first persistence then starts independently of that completed operation.
  f.schedule.notifications = notificationStart.promise;
  t.mock.method(seam, 'withMutation', function (operation) {
    const invokedAs = stage;
    return originalMutation(async () => {
      if (invokedAs === 'notice') noticeOwnsFence.release();
      return operation();
    });
  });
  t.mock.method(persistence, 'materialize', async function (header, ...args) {
    if (header.id === f.id && !paused) {
      paused = true; firstWrite.release(); await releaseWrite.promise;
    }
    return originalMaterialize.call(this, header, ...args);
  });
  const stop = f.ctx.on('schedule/resolve-agent', async (_id, next) => {
    activation.release(); await releaseActivation.promise; return next();
  });
  try {
    const task = await f.schedule.remoteCreate(f.request(), signal());
    stage = 'notice'; notificationStart.release();
    await firstWrite.promise;
    stage = 'run';
    const running = f.schedule.run({ id: task.id }, signal());
    const outcome = running.then(value => ({ value }), error => ({ error }));
    // Old order: delivery owns M before the notice's materialize. New order:
    // the notice owns M first. Requiring activation in both would deadlock the
    // test's own gates even when production has the correct earlier fence.
    await Promise.race([activation.promise, noticeOwnsFence.promise]);
    releaseWrite.release(); releaseActivation.release();
    const result = await outcome;
    await f.schedule.notifications;
    if (result.error) throw result.error;
    assert.equal(result.value.id, task.id);
    assert.equal((await f.schedule.history({ id: task.id, limit: 10 })).records.length, 1);
    assert.ok((await storedEvents(f)).length > 0);
  } finally {
    notificationStart.release(); releaseWrite.release(); releaseActivation.release(); stop();
  }
});

test('management returns while its asynchronous notice is still waiting for first persistence', { timeout: 20000 }, async t => {
  const f = await fixture(t), entered = gate(), release = gate();
  const persistence = f.ctx.sessionPersistence, original = persistence.materialize;
  let paused = false, noticeSettled = false;
  t.signal.addEventListener('abort', () => release.release(), { once: true });
  t.mock.method(persistence, 'materialize', async function (header, ...args) {
    if (header.id === f.id && !paused) { paused = true; entered.release(); await release.promise; }
    return original.call(this, header, ...args);
  });
  try {
    const task = await f.schedule.remoteCreate(f.request(), signal());
    f.schedule.notifications.then(() => { noticeSettled = true; });
    await entered.promise;
    assert.equal(noticeSettled, false);
    assert.equal((await f.stored()).some(value => value.record.id === task.id), true);
    release.release();
    await f.schedule.notifications;
    assert.ok((await storedEvents(f)).length > 0);
    assert.equal((await f.schedule.history({ id: task.id, limit: 10 })).records.length, 0);
  } finally { release.release(); }
});

for (const hasEvents of [false, true]) {
  test(`an existing mutation owner can flush while an external cold ${hasEvents ? 'live drain' : 'empty flush'} is waiting`, { timeout: 20000 }, async t => {
    const f = await fixture(t), held = gate(), continueOwner = gate();
    const seam = f.ctx.sessionPersistence.dshGoDeletion;
    if (hasEvents) f.agent.inject(message('FIRST_WRITE_ORDER'));
    const owner = seam.withMutation(async () => {
      held.release(); await continueOwner.promise;
      await f.ctx.sessions.flush(f.agent.session);
    });
    const ownerOutcome = owner.then(() => ({}), error => ({ error }));
    t.signal.addEventListener('abort', () => continueOwner.release(), { once: true });
    try {
      await held.promise;
      const outside = f.ctx.sessions.flush(f.agent.session);
      const outsideOutcome = outside.then(() => ({}), error => ({ error }));
      continueOwner.release();
      const outcomes = await Promise.all([ownerOutcome, outsideOutcome]);
      for (const result of outcomes) if (result.error) throw result.error;
      const events = await storedEvents(f);
      assert.equal(events.length > 0, hasEvents);
    } finally { continueOwner.release(); await ownerOutcome; }
  });
}

test('concurrent cold service and session flushes materialize one empty artifact', async t => {
  const f = await fixture(t), persistence = f.ctx.sessionPersistence;
  const original = persistence.materialize;
  let materializations = 0;
  t.mock.method(persistence, 'materialize', async function (header, ...args) {
    if (header.id === f.id) materializations++;
    return original.call(this, header, ...args);
  });
  await Promise.all([persistence.flush(), f.ctx.sessions.flush(f.agent.session), persistence.flush()]);
  assert.equal(materializations, 1);
  assert.deepEqual(await storedEvents(f), []);
});

test('warm live durability does not wait for an unrelated mutation lease', { timeout: 20000 }, async t => {
  const f = await fixture(t), seam = f.ctx.sessionPersistence.dshGoDeletion;
  await f.ctx.sessions.flush(f.agent.session);
  const held = gate(), release = gate();
  const owner = seam.withMutation(async () => { held.release(); await release.promise; });
  t.signal.addEventListener('abort', () => release.release(), { once: true });
  try {
    await held.promise;
    f.agent.inject(message('WARM_WRITE'));
    await f.ctx.sessions.flush(f.agent.session);
    assert.ok((await storedEvents(f)).length > 0);
  } finally { release.release(); await owner; }
});

test('closing an untouched created Agent still leaves no durable artifact', async t => {
  const f = await fixture(t), persistence = f.ctx.sessionPersistence;
  await f.owner.dispose();
  assert.equal(await persistence.stat(f.id), undefined);
  assert.equal(persistence.tracker.writers.has(f.id), false);
});

test('closing a pending read handle does not wait for a mutation lease', { timeout: 20000 }, async t => {
  const f = await fixture(t), persistence = f.ctx.sessionPersistence;
  const reader = await persistence.open(f.id, 'read'), held = gate(), release = gate();
  const owner = persistence.dshGoDeletion.withMutation(async () => { held.release(); await release.promise; });
  t.signal.addEventListener('abort', () => release.release(), { once: true });
  try {
    await held.promise;
    await reader.close();
    assert.equal(persistence.tracker.writers.has(f.id), true);
  } finally { release.release(); await owner; await reader.close(); }
});

test('deletion can drain an admitted first writer without reopening input or parent admission', { timeout: 20000 }, async t => {
  const f = await fixture(t), persistence = f.ctx.sessionPersistence, seam = persistence.dshGoDeletion;
  const entered = gate(), release = gate(), disposing = gate();
  const original = persistence.materialize;
  let paused = false;
  t.signal.addEventListener('abort', () => release.release(), { once: true });
  t.mock.method(persistence, 'materialize', async function (header, ...args) {
    if (header.id === f.id && !paused) { paused = true; entered.release(); await release.promise; }
    return original.call(this, header, ...args);
  });
  f.agent.inject(message('FIRST_WRITE_BEFORE_DELETE'));
  // The service-wide durability contract explicitly accepts a concurrently
  // closed writer: close owns its final drain. Session-specific flush can
  // correctly report SessionHandleClosedError once disposal has begun.
  const flushing = persistence.flush();
  const flushed = flushing.then(() => ({}), error => ({ error }));
  let removed;
  try {
    await entered.promise;
    const deletion = seam.delete(f.id, {
      validate: (id, options) => f.ctx.agentLoop.dshGoValidateForDeletion(id, options),
      dispose: (id, options) => { disposing.release(); return f.ctx.agentLoop.dshGoDisposeForDeletion(id, options); },
      inspectTasks: async () => false,
      cleanup: async () => {},
    });
    removed = deletion.then(() => ({}), error => ({ error }));
    await Promise.race([disposing.promise, removed.then(result => { if (result.error) throw result.error; })]);
    assert.equal(seam.pending.has(f.id), true);
    assert.throws(() => f.agent.inject(message('LATE_INPUT')), /being deleted|not found/);
    await assert.rejects(f.ctx.sessionData.create('late-child', {
      origin: 'subagent', parentSession: f.id, delegationDepth: 1,
    }), { name: 'SessionPersistenceNotFoundError' });
    release.release();
    for (const result of await Promise.all([flushed, removed])) if (result.error) throw result.error;
    assert.equal(seam.deleted(f.id), true);
    assert.equal(await persistence.stat(f.id), undefined);
    assert.equal(f.ctx.agents.get(f.id), undefined);
    assert.equal(persistence.tracker.writers.has(f.id), false);
    await assert.rejects(persistence.open(f.id, 'write'), { name: 'SessionPersistenceNotFoundError' });
  } finally { release.release(); await flushed; await removed; }
});
