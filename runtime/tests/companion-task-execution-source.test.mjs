// Actual TaskStore/Domain/JSON, Agent factory, JSONL, Approval and Gateway.
// Remote principals and the non-runner foreground opportunity are explicit peers.
import test from 'node:test';
import assert from 'node:assert/strict';
import { rm } from 'node:fs/promises';
import { dirname } from 'node:path';
import { createTaskFixture as fixture, tick, waitFor } from './fixtures/companion-task-engine.mjs';
import { NotesTaskError } from '../bridge/dsh-go-bridge/lib/companion/notes-content.js';
import { createNotesExecutionOwner } from '../bridge/dsh-go-bridge/lib/companion/task-execution.js';
assert.ok(process.env.DSH_PREFIX, 'Set DSH_PREFIX to the complete patched runtime; never silently skip');
const integration = (name, run) => test(name, { timeout: 15000, concurrency: false }, run);
const request = { requestedMode: 'workspace-write', justification: 'Write the originally selected synthetic task output' };
const events = opened => opened.agent.session.readEvents();
const ownerType = 'plugin:dsh-go/session-owner';
const ownerRecords = (f, log) => log.events.map(f.engine.session.pluginRecordOf).filter(record => record?.type === ownerType);
async function persisted(f, id) {
  const reader = await f.ctx.sessionPersistence.open(id, 'read');
  try { return await reader.read(); } finally { await reader.close(); }
}

integration('real factory reserves the durable ID and keeps the original workspace instead of the chosen folder', async t => {
  const f = await fixture(t), flushes = [];
  let announced;
  const flush = f.ctx.sessions.flush.bind(f.ctx.sessions);
  t.mock.method(f.ctx.sessions, 'flush', async session => {
    const result = await flush(session);
    if (session.id === f.store.read('task-1').execution?.agentId) {
      const log = await persisted(f, session.id);
      flushes.push({ registered: !!f.ctx.agents.get(session.id), markers: ownerRecords(f, log),
        starts: log.events.filter(event => event.type === 'turn/start').length });
    }
    return result;
  });
  f.ctx.on('agent/created', async ({ agent }) => {
    if (agent.id === f.store.read('task-1').execution?.agentId) announced = await persisted(f, agent.id);
  });
  const opened = await f.execution.openExecution(f.store.read('task-1'));
  assert.equal(f.creates.length, 1); assert.equal(f.creates[0].meta.cwd, f.home);
  assert.notEqual(f.creates[0].meta.cwd, f.notes);
  assert.equal(f.store.read('task-1').execution.prepared, false);
  assert.equal(opened.selected.provider, f.route.provider);
  assert.equal((await events(opened)).find(e => e.type === 'sandbox/mode').data.mode, 'read-only');
  assert.notEqual(opened.agent.id, 'light:phone-room'); assert.equal(f.client.frames.length, 0);
  const read = t.mock.method(f.store, 'read'); opened.guard();
  assert.equal(read.mock.callCount(), 0, 'owner guard reads the stored record without copying');
  assert.equal(flushes[0].registered, false, 'owner marker is durable before Agent publication');
  assert.equal(flushes[0].starts, 0);
  assert.equal(flushes[0].markers.length, 1);
  assert.deepEqual(flushes[0].markers[0].data, { kind: 'companion-fixed-task', sessionId: opened.agent.id });
  assert.deepEqual(ownerRecords(f, announced), flushes[0].markers);
  await opened.runTurn(async () => {}); await opened.flush();
  const log = await persisted(f, opened.agent.id);
  assert(ownerRecords(f, log)[0].seq < log.events.find(event => event.type === 'turn/start').seq);
  assert.equal(f.requests.length, 0);
  const competing = createNotesExecutionOwner(f.ctx, f.store);
  try {
    await assert.rejects(competing.openExecution(f.store.read('task-1')), { status: 409, code: 'companion/task-conflict' });
  } finally { await competing.close(); }
  assert.deepEqual(ownerRecords(f, await persisted(f, opened.agent.id)), flushes[0].markers);
});

integration('same durable task Agent resumes from actual JSONL without minting a replacement', async t => {
  const f = await fixture(t), first = await f.execution.openExecution(f.store.read('task-1'));
  await f.reopen();
  assert.equal(f.ctx.agents.get(first.agent.id), undefined);
  const disk = await f.ctx.get('sessionPersistence').stat(first.agent.id);
  assert.equal(disk.location.kind, 'jsonl');
  const second = await f.execution.openExecution(f.store.read('task-1'));
  assert.equal(first.agent.id, second.agent.id); assert.notEqual(first.agent, second.agent);
  assert.equal(f.creates.length, 1); assert.equal(f.resumes.length, 1);
  const markers = ownerRecords(f, await persisted(f, second.agent.id));
  assert.equal(markers.length, 1, 'resume does not append another owner marker');
  assert.deepEqual(markers[0].data, { kind: 'companion-fixed-task', sessionId: first.agent.id });
});

integration('owner marker does not migrate an already persisted unmarked task Session', async t => {
  const f = await fixture(t), id = 'companion-task-unmarked';
  await f.store.bindExecution('task-1', 1, { agentId: id, prepared: false });
  const original = await f.ctx.agents.create({ sessionId: id, agentOptions: f.route });
  assert.equal(await f.ctx.sessions.flush(original.agent.session), true);
  await original.dispose();
  assert.deepEqual(ownerRecords(f, await persisted(f, id)), []);
  const restored = await f.execution.openExecution(f.store.read('task-1'));
  assert.equal(restored.agent.id, id);
  assert.equal(f.creates.length, 1); assert.equal(f.resumes.length, 1);
  assert.deepEqual(ownerRecords(f, await persisted(f, id)), []);
});

for (const outcome of ['false', 'throw']) integration(`owner marker flush ${outcome} keeps the prepared ID unpublished and recoverable`, async t => {
  const f = await fixture(t), failure = new Error('Synthetic owner-marker flush failure'), announced = [];
  f.ctx.on('agent/created', ({ agent }) => { announced.push(agent.id); });
  const flush = f.ctx.sessions.flush.bind(f.ctx.sessions);
  const interrupted = t.mock.method(f.ctx.sessions, 'flush', async session => {
    if (session.id !== f.store.read('task-1').execution?.agentId) return flush(session);
    if (outcome === 'throw') throw failure;
    return false;
  });
  await assert.rejects(f.execution.openExecution(f.store.read('task-1')), outcome === 'throw'
    ? error => error === failure : { status: 503, code: 'companion/task-unavailable' });
  const execution = f.store.read('task-1').execution;
  assert.equal(execution.prepared, true);
  assert.equal(f.ctx.agents.get(execution.agentId), undefined);
  assert.deepEqual(announced, [], 'a failed marker checkpoint cannot publish the task Agent');
  assert.equal(f.requests.length, 0);
  interrupted.mock.restore();
  const recovered = await f.execution.openExecution(f.store.read('task-1'));
  assert.equal(recovered.agent.id, execution.agentId);
  assert.equal(f.store.read('task-1').execution.prepared, false);
  assert.equal(f.creates.length, 1); assert.equal(f.resumes.length, 1);
  assert.equal(ownerRecords(f, await persisted(f, recovered.agent.id)).length, 1);
});

integration('prepared-false missing original JSONL stays unavailable instead of recreating', async t => {
  const f = await fixture(t), first = await f.execution.openExecution(f.store.read('task-1'));
  await f.reopen();
  const disk = await f.ctx.get('sessionPersistence').stat(first.agent.id);
  await rm(dirname(disk.location.path), { recursive: true });
  assert.equal(await f.ctx.get('sessionPersistence').stat(first.agent.id), undefined);
  await assert.rejects(f.execution.openExecution(f.store.read('task-1')), /cannot be recovered/);
  assert.equal(f.creates.length, 1); assert.equal(f.resumes.length, 0);
});

integration('full original model and sandbox policy changes invalidate the real synchronous owner guard', async t => {
  const f = await fixture(t, { full: true }), opened = await f.execution.openExecution(f.store.read('task-1'));
  const selected = f.origin.model.current();
  await f.setModel({ ...selected, model: 'changed-model' }); assert.throws(opened.guard, /changed/);
  await f.setModel(selected); opened.guard();
  await f.setPolicy('workspace-write'); assert.throws(opened.guard, /changed/);
});

integration('actual task approval persists different audit and wire IDs before delivering a card', async t => {
  const f = await fixture(t), opened = await f.execution.openExecution(f.store.read('task-1'));
  const grant = opened.approve('writePage', request), card = await f.card();
  const snapshot = f.store.snapshot('task-1');
  assert.notEqual(snapshot.approval.approvalId, card.eventId);
  assert.equal(snapshot.approval.eventId, card.eventId); assert.equal(snapshot.approval.callId, null);
  assert.equal(snapshot.state, 'waiting'); assert.equal(snapshot.budget.heldMs, 0);
  await f.reply(card); assert.equal((await grant).mode, 'workspace-write');
  assert.equal(f.store.read('task-1').notes['1'].approval.outcome, 'allowed-once');
  assert.equal((await events(opened)).at(-1).type, 'turn/end');
  assert.equal(f.requests.length, 0);
});

integration('already decided approval survives actual Agent disposal and JSONL resume without another card', async t => {
  const f = await fixture(t); let opened = await f.execution.openExecution(f.store.read('task-1'));
  const result = opened.approve('writePage', request); await f.reply(await f.card()); await result;
  await f.reopen(); opened = await f.execution.openExecution(f.store.read('task-1'));
  assert.equal((await opened.approve('writePage', request)).mode, 'workspace-write');
  assert.equal(f.client.frames.length, 1);
  assert.equal((await events(opened)).filter(e => e.type === 'approval/asked').length, 1);
});

integration('actual never policy rejects without any Remote card', async t => {
  const f = await fixture(t, { full: true, approvalPolicy: 'never' });
  const opened = await f.execution.openExecution(f.store.read('task-1'));
  await assert.rejects(opened.approve('writePage', request), /user rejected/);
  assert.equal(f.client.frames.length, 0);
  assert.equal(f.store.read('task-1').notes['1'].approval.outcome, 'rejected');
});

integration('failed real SessionStore durability acknowledgement prevents a task approval', async t => {
  const f = await fixture(t), opened = await f.execution.openExecution(f.store.read('task-1'));
  // The selected failure is the persistence boundary, not a replacement Session.
  t.mock.method(f.ctx.sessions, 'flush', async () => false);
  await assert.rejects(opened.approve('writePage', request), /durab|persist|checkpoint/i);
  assert.equal(f.client.frames.length, 0);
});

integration('a cached real task Agent takes stricter original policy and cannot reuse the old grant', async t => {
  const f = await fixture(t, { full: true }), first = await f.execution.openExecution(f.store.read('task-1'));
  const grant = first.approve('writePage', request); await f.reply(await f.card()); await grant;
  const { setApprovalPolicy } = await f.engine.load('dsh-user-approval');
  setApprovalPolicy(f.origin.session, 'never');
  const next = await f.execution.openExecution(f.store.read('task-1'));
  await assert.rejects(next.approve('writePage', request), /user rejected/);
  assert.equal(f.client.frames.length, 1); assert.equal(f.creates.length, 1);
});

for (const full of [false, true]) integration('zero-model receipts retain the real fixed turn and approval: ' + (full ? 'full' : 'light'), async t => {
  const f = await fixture(t, { full, receipts: true, model: false });
  const opened = await f.execution.openExecution(f.store.read('task-1'), undefined, { requireModel: false });
  assert.equal(opened.selected, null); assert.deepEqual(f.creates[0].agentOptions, {});
  const markers = ownerRecords(f, await persisted(f, opened.agent.id));
  assert.equal(markers.length, 1);
  assert.deepEqual(markers[0].data, { kind: 'companion-fixed-task', sessionId: opened.agent.id });
  await f.setModel({ provider: f.route.provider, model: 'newly-configured' });
  assert.doesNotThrow(opened.guard);
  assert.equal(f.store.read('task-1').execution.provider, undefined);
  const result = opened.approve('writeSheet', request), card = await f.card();
  assert.equal(f.store.snapshot('task-1').approval.stepKey, 'writeSheet');
  assert.equal(f.store.snapshot('task-1').budget.heldMs, 0);
  await f.reply(card); assert.equal((await result).mode, 'workspace-write');
  const log = await events(opened); assert.equal(log.at(-1).type, 'turn/end');
  assert(!log.some(event => /message|model|llm|inbox/.test(event.type)));
  await f.reopen();
  const restored = await f.execution.openExecution(f.store.read('task-1'), undefined, { requireModel: false });
  assert.equal(restored.agent.id, opened.agent.id); assert.deepEqual(f.resumes[0].agentOptions, {});
  assert.deepEqual(ownerRecords(f, await persisted(f, restored.agent.id)), markers);
  assert.equal((await restored.approve('writeSheet', request)).mode, 'workspace-write');
  assert.equal(f.client.frames.length, 1); assert.equal(f.requests.length, 0);
});

integration('optional zero-model receipts do not relax notes configured-model requirement', async t => {
  const f = await fixture(t, { model: false });
  await assert.rejects(f.execution.openExecution(f.store.read('task-1')), /not configured/);
  await assert.rejects(f.execution.openExecution(f.store.read('task-1'), undefined, { requireModel: false }), /not configured/);
  assert.equal(f.creates.length, 0); assert.equal(f.store.read('task-1').execution, null);
});

integration('proven foreground withdrawal can reask only after a new explicit opportunity', async t => {
  const f = await fixture(t, { pause: true });
  await assert.rejects(f.execution.openExecution(f.store.read('task-1')), /changed/);
  assert.equal(f.creates.length, 0);
  f.setForeground(true); const first = new AbortController();
  let owner = await f.execution.openExecution(f.store.read('task-1'), first.signal);
  const rejected = assert.rejects(owner.approve('writePage', request)), old = await f.card();
  f.setForeground(false); first.abort(new NotesTaskError('foreground_withdrawn')); await rejected;
  const saved = f.store.read('task-1').notes['1'].approval;
  assert.equal(saved.outcome, 'cancelled'); assert.equal(saved.foregroundInterrupted, true);
  assert.equal(f.store.snapshot('task-1').approval, null); assert.equal(f.store.snapshot('task-1').cancelRequested, false);
  await assert.rejects(f.execution.openExecution(f.store.read('task-1')), /changed/);
  f.setForeground(true); owner = await f.execution.openExecution(f.store.read('task-1'), new AbortController().signal);
  let settled = false;
  const next = owner.approve('writePage', request).then(value => { settled = true; return value; });
  const fresh = await f.card(1);
  assert.notEqual(fresh.eventId, old.eventId);
  assert.notEqual(f.store.snapshot('task-1').approval.approvalId, saved.approvalId);
  assert.equal(fresh.agentId, old.agentId);
  await f.reply(old); await tick(); assert.equal(settled, false);
  await f.reply(fresh); assert.equal((await next).mode, 'workspace-write');
  assert.equal(f.creates.length, 1);
  assert.equal(f.store.read('task-1').notes['1'].approval.foregroundInterrupted, undefined);
  assert.equal((await events(owner)).filter(e => e.type === 'approval/decided').length, 2);
});

for (const outcome of ['rejected', 'cancelled']) integration('a prior explicit ' + outcome + ' decision cannot become a fresh foreground card', async t => {
  const f = await fixture(t, { pause: true }); f.setForeground(true);
  const controller = new AbortController();
  let owner = await f.execution.openExecution(f.store.read('task-1'), controller.signal);
  const rejected = assert.rejects(owner.approve('writePage', request), /user rejected|was cancelled/);
  await f.reply(await f.card(), outcome); await rejected;
  assert.equal(f.store.read('task-1').notes['1'].approval.foregroundInterrupted, undefined);
  f.setForeground(false); controller.abort(new NotesTaskError('foreground_withdrawn')); f.setForeground(true);
  owner = await f.execution.openExecution(f.store.read('task-1'), new AbortController().signal);
  await assert.rejects(owner.approve('writePage', request), /did not authorize/);
  assert.equal(f.client.frames.length, 1);
});

for (const boundary of ['decision append', 'decision flush']) for (const reason of ['foreground_withdrawn', 'task_owner_stopping'])
integration(`independent cancellation before ${boundary} cannot inherit later ${reason}`, async t => {
  const f = await fixture(t, { pause: true }); f.setForeground(true);
  const controller = new AbortController();
  let owner = await f.execution.openExecution(f.store.read('task-1'), controller.signal);
  const rejected = assert.rejects(owner.approve('writePage', request), error => error === controller.signal.reason);
  const old = await f.card();
  let abortedAtDecision, decisionVisible;
  const entered = Promise.withResolvers(), held = Promise.withResolvers();
  f.cleanup(() => held.resolve());
  const withdraw = () => { f.setForeground(false); controller.abort(new NotesTaskError(reason)); };
  const observe = async session => {
    const decision = (await session.readEvents()).find(event => event.type === 'approval/decided');
    if (decision?.data.outcome !== 'cancelled' || decisionVisible !== undefined) return false;
    decisionVisible = true; abortedAtDecision = controller.signal.aborted; return true;
  };
  if (boundary === 'decision append') {
    f.ctx.on('session/event', (session, event) => {
      if (session !== owner.agent.session || event.type !== 'approval/decided') return;
      decisionVisible = true; abortedAtDecision = controller.signal.aborted; withdraw();
    });
  } else {
    const flush = f.ctx.sessions.flush.bind(f.ctx.sessions);
    t.mock.method(f.ctx.sessions, 'flush', async session => {
      if (session === owner.agent.session && await observe(session)) { entered.resolve(); await held.promise; }
      return flush(session);
    });
  }
  await f.reply(old, 'cancelled');
  if (boundary === 'decision flush') { await entered.promise; withdraw(); held.resolve(); }
  await rejected;
  assert.equal(decisionVisible, true); assert.equal(abortedAtDecision, false);
  const saved = f.store.read('task-1').notes['1'].approval;
  assert.equal(saved.outcome, 'cancelled'); assert.equal(saved.foregroundInterrupted, undefined);
  assert.equal(f.store.snapshot('task-1').cancelRequested, false);
  f.setForeground(true); owner = await f.execution.openExecution(f.store.read('task-1'), new AbortController().signal);
  await assert.rejects(owner.approve('writePage', request), /did not authorize/);
  assert.equal(f.client.frames.length, 1); assert.equal(f.creates.length, 1);
});

integration('actual runner and store stop drain the pending task; JSONL reopen needs a new foreground opportunity', async t => {
  const f = await fixture(t, { pause: true, realRunner: true });
  const initial = f.store.snapshot('task-1');
  const body = { v: 1, hostStoreId: initial.hostStoreId, hostExecutionId: initial.hostExecutionId,
    taskRev: 1, sourceSessionId: initial.origin.sourceSessionId };
  const first = f.store.foreground('task-1', body, new AbortController().signal), old = await f.card();
  assert.equal(f.store.snapshot('task-1').approval.stepKey, 'writePage');
  assert.deepEqual(f.store.snapshot('task-1').steps.map(value => [value.stepKey, value.state]),
    [['selectInputs', 'done'], ['readInputs', 'done']]);
  await f.store.stop(); await first;
  const stopped = f.store.read('task-1');
  assert.equal(stopped.notes['1'].approval.outcome, 'cancelled');
  assert.equal(stopped.notes['1'].approval.foregroundInterrupted, true);
  assert.equal(stopped.cancelRequested, false); assert.equal(f.ctx.agents.get(stopped.execution.agentId), undefined);
  const data = await f.ctx.get('sessionData').open(stopped.execution.agentId, 'read');
  try { assert.equal((await data.readEvents()).at(-1).type, 'turn/end'); } finally { await data.close(); }
  await f.restartStore();
  const restored = f.store.snapshot('task-1');
  assert.equal(restored.hostStoreId, initial.hostStoreId); assert.equal(restored.hostExecutionId, initial.hostExecutionId);
  assert.equal(restored.taskRev, 1); assert.equal(restored.state, 'waiting');
  assert.equal(f.client.frames.filter(frame => frame.type === 'waterfall').length, 1);
  const next = f.store.foreground('task-1', body, new AbortController().signal), fresh = await f.card(1);
  assert.notEqual(fresh.eventId, old.eventId); assert.equal(fresh.agentId, old.agentId);
  await f.reply(old); await tick(); assert.equal(f.store.snapshot('task-1').approval.eventId, fresh.eventId);
  await f.reply(fresh, 'rejected'); await next;
  assert.equal(f.store.read('task-1').notes['1'].approval.outcome, 'rejected');
  assert.equal(f.store.read('task-1').notes['1'].approval.foregroundInterrupted, undefined);
  assert.equal(f.creates.length, 1); assert.equal(f.resumes.length, 1);
  assert.equal(f.store.snapshot('task-1').steps.length, 2); assert.equal(f.requests.length, 0);
});

integration('owner marker survives caller cancellation during policy setup without an unhandled flush', async t => {
  const f = await fixture(t), controller = new AbortController();
  const reason = new Error('Caller cancelled during task policy setup');
  let cancelled = false;
  f.ctx.on('session/event', (session, event) => {
    if (cancelled || event.type !== 'approval/policy' || session.id !== f.store.read('task-1').execution?.agentId) return;
    cancelled = true;
    controller.abort(reason);
  });
  await assert.rejects(f.execution.openExecution(f.store.read('task-1'), controller.signal), error => error === reason);
  assert.equal(cancelled, true);
  const execution = f.store.read('task-1').execution;
  assert.equal(execution.prepared, true);
  assert.equal(f.ctx.agents.get(execution.agentId), undefined);
  const markers = ownerRecords(f, await persisted(f, execution.agentId));
  assert.equal(markers.length, 1);
  assert.deepEqual(markers[0].data, { kind: 'companion-fixed-task', sessionId: execution.agentId });
  const resumed = await f.execution.openExecution(f.store.read('task-1'), new AbortController().signal);
  assert.equal(resumed.agent.id, execution.agentId);
  assert.equal(f.creates.length, 1); assert.equal(f.resumes.length, 1);
  assert.deepEqual(ownerRecords(f, await persisted(f, resumed.agent.id)), markers);
  await resumed.runTurn(async () => {}); await resumed.flush();
  const log = await persisted(f, resumed.agent.id);
  assert(markers[0].seq < log.events.find(event => event.type === 'turn/start').seq);
  assert.equal(f.requests.length, 0);
});
