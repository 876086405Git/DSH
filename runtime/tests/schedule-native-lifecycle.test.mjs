import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import { fixture, gate, grant, details, signal, required, UserQuestionError, load } from './fixtures/session-first-write-runtime.mjs';

const pending = f => {
  const entered = gate(), answer = gate(); let request;
  f.question(q => { request = q; entered.release(); return answer.promise; });
  return { entered: entered.promise, approve: () => answer.release(grant(request)), request: () => request };
};
const awaitQuestion = (q, operation) => Promise.race([q.entered, operation.then(
  () => { throw Error('mutation completed before explicit user consent'); },
  error => { throw error; },
)]);

test('real UserQuestions absence and rejection keep Schedule and tool error categories distinct', { timeout: 10000 }, async t => {
  const f = await fixture(t);
  const { apply } = await load('dsh-tool-schedule'), tools = new Map();
  apply({ systemPrompt: { section() {}, getSectionOrder() { return 0; } }, schedule: f.schedule,
    tools: { register(definition) { tools.set(definition.name, definition); } },
    inject(_dependencies, callback) { callback(this); } });
  const create = () => tools.get('schedule_create').execute({ title: 'Synthetic', prompt: 'Harmless',
    rrule: 'DTSTART:20991230T230000Z\nRRULE:FREQ=DAILY;COUNT=1', target: 'this_session' }, { agent: f.agent, signal: signal() });
  assert.equal((await create()).code, 'authorization_unavailable');
  for (const answer of [q => ({ answers: [{ id: q.questions[0].id, selected: ['拒绝 / Reject'] }] }),
    () => { throw new UserQuestionError('User cancelled synthetic question', 'ASK_CANCELLED'); }]) {
    const stop = f.question(answer);
    try { assert.equal((await create()).code, 'authorization_rejected'); }
    finally { stop(); }
  }
  assert.deepEqual(await f.stored(), []);
  const stop = f.question(grant);
  try { assert.ok((await create()).id); } finally { stop(); }
  assert.equal((await f.stored()).length, 1);
});

test('real confirmation precedes disk mutation and commits the exact immutable reviewed candidate', { timeout: 10000 }, async t => {
  const f = await fixture(t), q = pending(f), input = f.request();
  const creating = f.schedule.create(input, f.id, signal());
  await awaitQuestion(q, creating);
  assert.deepEqual(await f.stored(), []);
  assert.equal(q.request().agent, f.agent);
  assert.equal(q.request().purpose, 'schedule-authorization');
  const reviewed = details(q.request()).task;
  input.prompt = 'unreviewed mutation';
  q.approve(); await creating;
  assert.deepEqual(await f.stored(), [reviewed]);
  assert.equal(q.request().signal.aborted, true);
});

test('a concurrent human edit is not blocked by a question and invalidates its stale candidate', { timeout: 10000 }, async t => {
  const f = await fixture(t), seed = await f.seed(), q = pending(f);
  const editing = f.schedule.edit({ id: seed.id, action: 'update', patch: { prompt: 'reviewed change' } }, f.id, signal());
  await awaitQuestion(q, editing);
  await f.schedule.remoteEdit({ id: seed.id, action: 'update', patch: { title: 'concurrent human edit' } }, signal());
  q.approve();
  assert.equal((await editing).code, 'schedule_conflict');
  const [stored] = await f.stored();
  assert.equal(stored.record.title, 'concurrent human edit');
  assert.equal(stored.record.prompt, 'SCHEDULE_NATIVE_PROBE');
});

for (const kind of ['caller', 'service']) test(`real ${kind} cancellation rejects a late answer without a task`, { timeout: 10000 }, async t => {
  const f = await fixture(t), q = pending(f), caller = new AbortController();
  const creating = f.schedule.create(f.request(), f.id, caller.signal);
  const outcome = creating.then(value => ({ value }), error => ({ error }));
  await awaitQuestion(q, creating);
  if (kind === 'caller') caller.abort(); else await f.scheduleFork.dispose();
  assert.ok(required((await outcome).error));
  q.approve(); await settle();
  assert.equal(q.request().signal.aborted, true);
  if (kind === 'caller') assert.deepEqual(await f.stored(), []);
});

test('a cold authorization actor uses the current controller lease before asking outside the FIFO', { timeout: 10000 }, async t => {
  const f = await fixture(t); await f.ctx.sessions.flush(f.agent.session); await f.owner.dispose();
  const q = pending(f), original = f.controller.resolveAgent, calls = [];
  t.mock.method(f.controller, 'resolveAgent', async id => {
    assert.ok(f.schedule.operation, 'controller access is within a Schedule operation');
    assert.equal(f.schedule.operation.controller, f.controller);
    calls.push(id); return original(id);
  });
  const creating = f.schedule.create(f.request(), f.id, signal());
  await awaitQuestion(q, creating);
  assert.deepEqual(calls, [f.id]);
  assert.equal(f.schedule.operation, undefined, 'human consent holds no Schedule FIFO slot');
  assert.equal(q.request().agent, f.ctx.agents.get(f.id));
  assert.deepEqual(await f.schedule.deleteInactive(), { deleted: 0 });
  q.approve(); await creating;
  assert.equal((await f.stored()).length, 1);
});

test('run cancellation after target resolution prevents delivery, while later normal and late-cancel runs preserve receipts', { timeout: 10000 }, async t => {
  const f = await fixture(t), task = await f.seed(), entered = gate(), proceed = gate();
  const deliveries = [];
  f.ctx.on('session/event', (session, event) => {
    if (session.id === f.id && event.type === 'agent/inbox/spliced')
      deliveries.push(...event.data.inserted.filter(message => message.source.kind === 'schedule'));
  });
  const stop = f.ctx.on('schedule/resolve-agent', async (id, next) => { entered.release(); await proceed.promise; return next(); });
  const caller = new AbortController(), reason = new Error('cancel during actual activation');
  const running = f.schedule.run({ id: task.id }, caller.signal);
  const outcome = running.then(value => ({ value }), error => ({ error }));
  await Promise.race([entered.promise, running.then(() => { throw Error('run bypassed activation'); })]);
  caller.abort(reason); proceed.release();
  assert.equal((await outcome).error, reason); stop();
  assert.equal(deliveries.length, 0);
  assert.equal((await f.schedule.history({ id: task.id, limit: 10 })).records.length, 0);
  const accepted = await f.schedule.run({ id: task.id }, signal());
  assert.equal(accepted.scheduledAt, task.scheduledAt);
  assert.equal(deliveries.length, 1);
  assert.equal((await f.schedule.history({ id: task.id, limit: 10 })).records.length, 1);
  assert.equal((await f.schedule.run({ id: task.id }, signal())).code, 'schedule_execution_pending');
  const late = await f.seed(), lateCancel = new AbortController();
  f.ctx.on('session/event', (session, event) => {
    if (session.id === f.id && event.type === 'agent/inbox/spliced'
      && event.data.inserted.some(message => message.source.kind === 'schedule')) lateCancel.abort();
  });
  assert.equal((await f.schedule.run({ id: late.id }, lateCancel.signal)).id, late.id);
  assert.equal(lateCancel.signal.aborted, true);
  assert.equal((await f.schedule.history({ id: late.id, limit: 10 })).records.length, 1);
});

test('a borrowed controller provider remains alive through real delivery persistence', { timeout: 10000 }, async t => {
  const f = await fixture(t), task = await f.seed(), entered = gate(), proceed = gate();
  const original = f.controller.resolveAgent;
  t.mock.method(f.controller, 'resolveAgent', async id => { entered.release(); await proceed.promise; return original(id); });
  const running = f.schedule.run({ id: task.id }, signal());
  await Promise.race([entered.promise, running.then(() => { throw Error('run bypassed controller'); })]);
  const disposing = f.provider.dispose();
  await settle(); const closedBeforeDelivery = f.providerClosed();
  proceed.release();
  const result = await running; await disposing;
  assert.equal(closedBeforeDelivery, false);
  assert.equal(result.id, task.id);
  assert.equal(f.providerClosed(), true);
  assert.equal((await f.schedule.history({ id: task.id, limit: 10 })).records.length, 1);
});

for (const subject of ['actor', 'target']) test(`a real ${subject} tombstone committed during consent prevents the reviewed task from being saved`, { timeout: 10000 }, async t => {
  const f = await fixture(t), targetId = f.id + '-target';
  const targetOwner = await f.ctx.agents.create({ sessionId: targetId, meta: { cwd: f.root },
    agentOptions: { provider: 'schedule-fixture', model: 'deterministic' } });
  try {
    await f.ctx.sessions.flush(f.agent.session);
    await f.ctx.sessions.flush(targetOwner.agent.session);
    const q = pending(f), request = f.request(); request.target.sessionId = targetId;
    const creating = f.schedule.create(request, f.id, signal());
    const outcome = creating.then(value => ({ value }), error => ({ error }));
    await awaitQuestion(q, creating);
    const id = subject === 'actor' ? f.id : targetId;
    await f.ctx.sessionPersistence.dshGoDeletion.delete(id, {
      inspectTasks: item => f.schedule.dshGoInspectDeletion(item),
      dispose: async item => { await (item === f.id ? f.owner : targetOwner).dispose(); },
    });
    assert.equal(f.ctx.sessionPersistence.dshGoDeletion.deleted(id), true);
    q.approve();
    assert.equal((await outcome).error?.name, 'SessionPersistenceNotFoundError');
    assert.deepEqual(await f.stored(), []);
  } finally { await targetOwner.dispose(); }
});
