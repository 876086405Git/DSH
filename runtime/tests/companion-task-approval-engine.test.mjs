// Actual 0.3 Agent/Session/JSONL/ApprovalService/API Remotes/Gateway.
// Peer identities and (in the first probe) task binding files are explicit fixture boundaries;
// no copied pending map, event scheduler, model call or external network.
import assert from 'node:assert/strict';
import { mkdtemp, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import test from 'node:test';
import { createTaskEngine as fixture } from './fixtures/companion-task-engine.mjs';
import { openCompanionTaskStore } from '../bridge/dsh-go-bridge/lib/companion/task-store.js';
import { createNotesExecutionOwner } from '../bridge/dsh-go-bridge/lib/companion/task-execution.js';

const prefix = process.env.DSH_PREFIX;
const integration = (name, run) => test(name, { skip: !prefix, timeout: 15000, concurrency: false }, run);
const tick = () => new Promise(resolve => setImmediate(resolve));
const deferred = () => Promise.withResolvers();


integration('actual task audit A and transport E are persisted before initial and reconnect cards', async t => {
  const f = await fixture(t);
  const first = await f.client();
  const asked = deferred(), flushAllowed = deferred(), savedA = deferred(), dispatchAllowed = deferred();
  const seenE = deferred(), persistEAllowed = deferred(), delivered = deferred();
  let binding, taskResult;
  const running = f.agent.dshGoRunTaskTurn(async signal => {
    const request = { agent: f.agent, toolName: 'companion.notes.writePage', reason: 'fixture fixed work', signal };
    const release = f.dshGoBindTaskDelivery(request, async ({ eventId, agentId }) => {
      assert.equal(agentId, f.agent.id);
      assert(binding?.approvalId);
      seenE.resolve(eventId);
      await persistEAllowed.promise;
      binding = { ...binding, eventId };
      await f.persist(binding);
      delivered.resolve();
    });
    try {
      taskResult = await f.approval.dshGoRequestTask(request, { asked: async ({ approvalId }) => {
        asked.resolve(approvalId);
        await flushAllowed.promise;
        assert.equal(await f.ctx.sessions.flush(f.agent.session), true);
        binding = { approvalId, eventId: null };
        await f.persist(binding);
        savedA.resolve();
        await dispatchAllowed.promise;
      } });
      return taskResult;
    } finally { release(); }
  });
  const approvalId = await asked.promise;
  assert.equal(f.agent.status, 'running');
  await tick();
  assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  assert.equal(first.frames.length, 0);
  const whileAsked = await f.client();
  await tick(); assert.equal(whileAsked.frames.length, 0);
  flushAllowed.resolve(); await savedA.promise;
  assert.deepEqual(JSON.parse(await readFile(f.bindingFile, 'utf8')), { approvalId, eventId: null });
  assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  dispatchAllowed.resolve();
  const eventId = await seenE.promise;
  assert.notEqual(eventId, approvalId);
  assert.equal(f.gateway.getPendingRemoteEvents().length, 1);
  const whileE = await f.client();
  await tick();
  for (const c of [first, whileAsked, whileE]) assert.equal(c.frames.length, 0);
  persistEAllowed.resolve(); await delivered.promise; await tick();
  for (const c of [first, whileAsked, whileE]) {
    assert.equal(c.frames.length, 1);
    assert.equal(c.frames[0].eventId, eventId);
    assert.equal(c.frames[0].agentId, f.agent.id);
    assert.deepEqual(Object.keys(c.frames[0].request).sort(), ['reason', 'toolName']);
  }
  assert.deepEqual(JSON.parse(await readFile(f.bindingFile, 'utf8')), { approvalId, eventId });
  assert.equal((await f.answer(first, eventId)).ok, true);
  const result = await running;
  assert.equal(result.approvalId, approvalId);
  assert.equal(result.outcome, 'allowed-once');
  assert.equal(result.signalCancellation, null);
  assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  assert.equal(f.agent.status, 'idle');
  const types = (await f.agent.session.readEvents()).map(event => event.type);
  assert.deepEqual(types.filter(type => type.startsWith('turn/') || type.startsWith('approval/')),
    ['turn/start', 'approval/asked', 'approval/decided', 'turn/end']);
  assert.equal(f.requests.length, 0, 'fixed work must not issue a model request');
});

integration('actual cancellation while E is held cannot revive delivery on late completion or reconnect', async t => {
  const f = await fixture(t), first = await f.client();
  const entered = deferred(), release = deferred();
  let result;
  const running = f.agent.dshGoRunTaskTurn(async signal => {
    const request = { agent: f.agent, toolName: 'companion.notes.writePage', signal };
    const unbind = f.dshGoBindTaskDelivery(request, async () => {
      entered.resolve(); await release.promise;
    });
    try {
      result = await f.approval.dshGoRequestTask(request, {
        asked: async () => assert.equal(await f.ctx.sessions.flush(f.agent.session), true),
      });
      return result;
    } finally { unbind(); }
  });
  const rejected = assert.rejects(running);
  await entered.promise;
  f.agent.cancel({ kind: 'user' });
  await rejected;
  assert.equal(result.outcome, 'cancelled');
  assert.deepEqual(result.signalCancellation.reason, { kind: 'user' });
  assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  release.resolve(); await tick();
  const reconnected = await f.client(); await tick();
  assert.equal(first.frames.length, 0);
  assert.equal(reconnected.frames.length, 0);
  assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  const events = await f.agent.session.readEvents();
  assert.equal(events.find(event => event.type === 'approval/decided').data.outcome, 'cancelled');
  assert.deepEqual(events.at(-1).data.reason, { kind: 'aborted', reason: { kind: 'user' } });
});

integration('actual transport cancellation wins before a later foreground signal without claiming that signal', async t => {
  const f = await fixture(t), client = await f.client();
  const ready = deferred(), abort = new AbortController();
  const reason = Object.assign(new Error('synthetic foreground closed'), { notesReason: 'foreground_withdrawn' });
  // Public post-commit observer changes foreground lifetime after the decision won.
  f.ctx.on('session/event', (session, event) => {
    if (session === f.agent.session && event.type === 'approval/decided') abort.abort(reason);
  });
  const running = f.agent.dshGoRunTaskTurn(async turnSignal => {
    const request = { agent: f.agent, toolName: 'companion.notes.writePage',
      signal: AbortSignal.any([turnSignal, abort.signal]) };
    const release = f.dshGoBindTaskDelivery(request, async () => { ready.resolve(); });
    try { return await f.approval.dshGoRequestTask(request, {
      asked: async () => assert.equal(await f.ctx.sessions.flush(f.agent.session), true),
    }); } finally { release(); }
  });
  await ready.promise; await tick();
  const card = client.frames.find(frame => frame.type === 'waterfall');
  assert(card);
  // 'cancelled' is a legal transport result; this does not claim a UI cancelled button.
  assert.equal((await f.answer(client, card.eventId, 'cancelled')).ok, true);
  const result = await running;
  assert.equal(result.outcome, 'cancelled');
  assert.equal(abort.signal.aborted, true);
  assert.equal(result.signalCancellation, null);
});

integration('actual foreground signal wins before a late transport answer and keeps its exact reason', async t => {
  const f = await fixture(t), client = await f.client();
  const ready = deferred(), abort = new AbortController();
  const reason = Object.assign(new Error('synthetic task owner stopping'), { notesReason: 'task_owner_stopping' });
  const running = f.agent.dshGoRunTaskTurn(async turnSignal => {
    const request = { agent: f.agent, toolName: 'companion.notes.writePage',
      signal: AbortSignal.any([turnSignal, abort.signal]) };
    const release = f.dshGoBindTaskDelivery(request, async () => { ready.resolve(); });
    try { return await f.approval.dshGoRequestTask(request, {
      asked: async () => assert.equal(await f.ctx.sessions.flush(f.agent.session), true),
    }); } finally { release(); }
  });
  await ready.promise; await tick();
  const card = client.frames.find(frame => frame.type === 'waterfall');
  assert(card);
  abort.abort(reason);
  assert.equal((await f.answer(client, card.eventId, 'allowed-once')).ok, true);
  const result = await running;
  assert.equal(result.outcome, 'cancelled');
  assert.equal(result.signalCancellation.reason, reason);
  assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
});

integration('actual maintenance rejects a fixed turn and a queued followup wakes once after fixed work', async t => {
  const f = await fixture(t, { model: true });
  const gate = deferred();
  const maintenance = f.agent.runMaintenance(() => gate.promise);
  assert.equal(f.agent.status, 'idle');
  assert.throws(() => f.agent.dshGoRunTaskTurn(() => assert.fail('busy task must not start')), /active work/);
  gate.resolve(); await maintenance;
  const taskGate = deferred(), started = deferred();
  const running = f.agent.dshGoRunTaskTurn(async () => { started.resolve(); await taskGate.promise; });
  await started.promise;
  f.agent.followup(f.input('Queued behind fixed work'));
  assert.equal(f.requests.length, 0);
  taskGate.resolve(); await running; await f.agent.whenIdle();
  assert.equal(f.requests.length, 1);
  assert.equal(f.agent.status, 'idle');
  const events = await f.agent.session.readEvents();
  const starts = events.filter(event => event.type === 'turn/start');
  const ends = events.filter(event => event.type === 'turn/end');
  assert.equal(starts.length, 2); assert.equal(ends.length, 2);
  assert.equal(starts[1].data.turn, starts[0].data.turn + 1);
});

integration('actual bridge execution persists TaskStore identities and resumes the same approval from JSONL', async t => {
  // The JSON backend intentionally rejects tmpfs. Select a real host filesystem
  // explicitly in ephemeral CI; never stub its statfs/lock/identity checks.
  const home = await mkdtemp(join(process.env.DSH_TASK_FS_ROOT ?? process.cwd(), 'task-approval-host-'));
  const f = await fixture(t, { home });
  await f.mount('dsh-storage');
  await f.mount('dsh-storage-json', { root: join(home, 'storage') });
  await f.mount('dsh-storage-domain', { backend: 'json' });
  await f.mount('dsh-sandbox-policy', { mode: 'read-only', workspaceRoot: home });
  await f.mount('dsh-fs-sandbox', { cwd: home });
  const facility = f.ctx.get('storageDomain'), fs = f.ctx.get('fs');
  let store = await openCompanionTaskStore({ facility, fs });
  f.cleanup(() => store.close());
  const identity = { v: 1, hostStoreId: store.hostStoreId };
  const { folderRef } = await store.bindFolder({ ...identity, path: home });
  const inputs = [];
  for (let index = 0; index < 4; index++) {
    const name = 'synthetic-receipt-' + index + '.txt';
    await writeFile(join(home, name), 'Synthetic receipt ' + index + '\nTotal: 1.00\n');
    const input = await store.bindInput({ ...identity, kind: 'host.receipts_to_sheet', folderRef, name });
    inputs.push({ sourceRef: input.sourceRef, version: input.version });
  }
  const taskId = 'approval-store-real';
  await store.create({ ...identity, taskId, taskRev: 1, kind: 'host.receipts_to_sheet',
    origin: { sourceSessionId: 'light:synthetic-room', messageId: 'synthetic-message', itemNo: 0 },
    hostSessionId: null, deadlineAtMs: null, afterExit: 'continue', allowQueue: true,
    args: { inputs, outputDirRef: folderRef, outputName: 'synthetic-receipts.xlsx', writeMode: 'createNew' },
  });
  const execution = createNotesExecutionOwner(f.ctx, store);
  f.cleanup(() => execution.close());
  const opened = await execution.openExecution(store.read(taskId), undefined, { requireModel: false });
  const first = await f.client();
  const eReached = deferred(), saveEAllowed = deferred();
  const saveApproval = store.saveApproval.bind(store);
  const gate = t.mock.method(store, 'saveApproval', async (id, rev, binding) => {
    if (binding.eventId && binding.outcome === null) {
      eReached.resolve(binding.eventId);
      await saveEAllowed.promise;
    }
    return saveApproval(id, rev, binding);
  });
  const approval = opened.approve('writeSheet', {
    requestedMode: 'workspace-write', justification: 'Write the explicitly selected synthetic receipt sheet',
  });
  f.cleanup(async () => {
    saveEAllowed.resolve();
    opened.agent.cancel({ kind: 'user' });
    await approval.catch(() => {});
  });
  const eventId = await eReached.promise;
  const pendingA = store.read(taskId).notes['1'].approval;
  assert(pendingA.approvalId);
  assert.equal(pendingA.eventId, null);
  assert.equal(pendingA.agentId, opened.agent.id);
  assert.equal(f.gateway.getPendingRemoteEvents().length, 1);
  const reconnected = await f.client();
  await tick();
  assert.equal(first.frames.length, 0);
  assert.equal(reconnected.frames.length, 0);
  saveEAllowed.resolve();
  await Promise.all([first.firstFrame.promise, reconnected.firstFrame.promise]);
  assert.equal(first.frames.length, 1);
  assert.equal(reconnected.frames.length, 1);
  const persistedE = store.snapshot(taskId).approval;
  assert.equal(persistedE.eventId, eventId);
  assert.equal(persistedE.approvalId, pendingA.approvalId);
  assert.equal(persistedE.callId, null);
  assert.equal(first.frames[0].request.toolName, 'companion.receipts.writeSheet');
  assert.equal(Object.hasOwn(first.frames[0].request, 'callId'), false);
  assert.equal((await f.answer(first, eventId)).ok, true);
  const policy = await approval;
  gate.mock.restore();
  assert.equal(policy.mode, 'workspace-write');
  const completed = store.read(taskId);
  assert.equal(completed.notes['1'].approval.outcome, 'allowed-once');
  assert.equal(completed.notes['1'].approval.approvalId, pendingA.approvalId);
  assert.equal(completed.notes['1'].approval.eventId, eventId);
  assert.equal(completed.approval, null);
  assert.equal(f.requests.length, 0);
  await execution.close();
  assert.equal(f.ctx.get('agents').get(opened.agent.id), undefined);
  await store.close();
  store = await openCompanionTaskStore({ facility, fs });
  assert.deepEqual(store.read(taskId).notes['1'].approval, completed.notes['1'].approval);
  const resumedExecution = createNotesExecutionOwner(f.ctx, store);
  f.cleanup(() => resumedExecution.close());
  const resumed = await resumedExecution.openExecution(store.read(taskId), undefined, { requireModel: false });
  assert.equal(resumed.agent.id, opened.agent.id);
  const before = first.frames.length;
  const restoredPolicy = await resumed.approve('writeSheet', {
    requestedMode: 'workspace-write', justification: 'Resume the original explicit task',
  });
  assert.equal(restoredPolicy.mode, 'workspace-write');
  await tick();
  assert.equal(first.frames.length, before);
  assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  const events = await resumed.agent.session.readEvents();
  assert.equal(events.filter(event => event.type === 'approval/asked').length, 1);
  assert.equal(events.filter(event => event.type === 'approval/decided').length, 1);
  assert.equal(f.requests.length, 0);
});

integration('ordinary readonly approval retains its upstream path without a task delivery observer', async t => {
  const f = await fixture(t), client = await f.client();
  await assert.rejects(f.approval.request({ agent: f.agent, toolName: 'synthetic.ordinary' }), /outside an open turn/);
  let request;
  const running = f.agent.dshGoRunTaskTurn(signal => {
    request = Object.freeze({ agent: f.agent, toolName: 'synthetic.ordinary', signal });
    return f.approval.request(request);
  });
  const card = await client.firstFrame.promise;
  assert.equal(card.request.toolName, 'synthetic.ordinary');
  assert.equal(f.gateway.getPendingRemoteEvents().length, 1);
  assert.equal((await f.answer(client, card.eventId)).ok, true);
  assert.equal(await running, 'allowed-once');
  assert.equal(Object.isFrozen(request), true);
  assert.deepEqual(Object.keys(request).sort(), ['agent', 'signal', 'toolName']);
  assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
});

integration('real A and E persistence observer failures fail closed without a card or an orphaned audit', async t => {
  const f = await fixture(t), client = await f.client();
  const aFailure = new Error('Synthetic A storage failure');
  await assert.rejects(f.agent.dshGoRunTaskTurn(signal => f.approval.dshGoRequestTask({
    agent: f.agent, toolName: 'synthetic.task', signal,
  }, { asked: async () => { throw aFailure; } })), error => error === aFailure);
  assert.equal(client.frames.length, 0);
  assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  const result = await f.agent.dshGoRunTaskTurn(async signal => {
    const request = { agent: f.agent, toolName: 'synthetic.task', signal };
    const release = f.dshGoBindTaskDelivery(request, async () => { throw new Error('Synthetic E storage failure'); });
    try { return await f.approval.dshGoRequestTask(request, {
      asked: async () => assert.equal(await f.ctx.sessions.flush(f.agent.session), true),
    }); } finally { release(); }
  });
  assert.equal(result.outcome, 'unavailable');
  await tick();
  assert.equal(client.frames.length, 0);
  assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  const events = await f.agent.session.readEvents();
  const asks = events.filter(event => event.type === 'approval/asked');
  const decisions = events.filter(event => event.type === 'approval/decided');
  assert.equal(asks.length, 2); assert.equal(decisions.length, 2);
  assert.deepEqual(decisions.map(event => event.data.id), asks.map(event => event.data.id));
  assert.deepEqual(decisions.map(event => event.data.outcome), ['unavailable', 'unavailable']);
});

// Original-session notes policy and model ownership use real projections.
// The notes runner and HTTP authentication remain outside this fixture.
integration('real full-origin public context, model selection and policy overrides own notes task snapshots', async t => {
  const home = await mkdtemp(join(process.env.DSH_TASK_FS_ROOT ?? process.cwd(), 'task-full-origin-'));
  const f = await fixture(t, { home });
  await f.mount('dsh-storage');
  await f.mount('dsh-storage-json', { root: join(home, 'storage') });
  await f.mount('dsh-storage-domain', { backend: 'json' });
  await f.mount('dsh-sandbox-policy', { mode: 'read-only', workspaceRoot: home });
  await f.mount('dsh-fs-sandbox', { cwd: home });
  const handle = await f.createAgent('real-full-notes-origin');
  f.cleanup(() => handle.dispose());
  const origin = handle.agent;
  assert.equal(f.ctx.agentPresets.presetForSession(origin.session), 'dsh-go-companion-full');
  const { setApprovalPolicy } = await f.engine.load('dsh-user-approval');
  const { setSandboxMode } = await f.engine.load('dsh-sandbox-policy');
  const originApproval = origin.ctx.get('approval');
  assert.equal(originApproval.overrideOf(origin.session), undefined);
  assert.equal(originApproval.config.policy, 'ask');

  const store = await openCompanionTaskStore({ facility: f.ctx.get('storageDomain'), fs: f.ctx.get('fs') });
  f.cleanup(() => store.close());
  const identity = { v: 1, hostStoreId: store.hostStoreId };
  const { folderRef } = await store.bindFolder({ ...identity, path: home });
  const taskId = 'real-full-origin-notes';
  await store.create({ ...identity, taskId, taskRev: 1, kind: 'host.notes_to_todo',
    origin: { sourceSessionId: 'full:real-full-notes-origin', messageId: 'synthetic-origin-message', itemNo: 0 },
    hostSessionId: origin.id, deadlineAtMs: null, afterExit: 'continue', allowQueue: true,
    args: { folderRef, outputDirRef: folderRef, localDate: '2026-12-11', timeZone: 'Asia/Singapore',
      dateBy: 'modified', outputName: 'synthetic-todo.md', writeMode: 'createNew' },
  });
  const execution = createNotesExecutionOwner(f.ctx, store);
  f.cleanup(() => execution.close());
  const originalSelection = origin.model.current();
  const model = await execution.openModel(store.read(taskId));
  assert.equal(model.origin, origin);
  assert.equal(model.scope, origin.ctx);
  assert.deepEqual(model.selected, originalSelection);
  assert.equal(model.capturedApprovalPolicy, 'ask');
  assert.equal(model.policy.mode, 'read-only');
  model.guard();
  const opened = await execution.openExecution(store.read(taskId));
  assert.equal(opened.scope, opened.agent.ctx);
  assert.deepEqual(opened.selected, originalSelection);
  assert.equal(opened.standingPolicy.workspaceRoot, home);
  assert.equal(opened.agent.ctx.get('approval').overrideOf(opened.agent.session), 'ask');

  const client = await f.client();
  const grant = opened.approve('writePage', { requestedMode: 'workspace-write', justification: 'Synthetic notes approval' });
  f.cleanup(async () => { opened.agent.cancel({ kind: 'user' }); await grant.catch(() => {}); });
  const frame = await client.firstFrame.promise;
  assert.equal(frame.request.toolName, 'companion.notes.writePage');
  assert.equal((await f.answer(client, frame.eventId)).ok, true);
  assert.equal((await grant).mode, 'workspace-write');
  assert.equal(store.read(taskId).notes['1'].approval.outcome, 'allowed-once');

  // Keep the real asynchronous history read; hold its return boundary and
  // change the actual source projection before an old grant can be published.
  const reading = Promise.withResolvers(), releaseRead = Promise.withResolvers();
  const actualRead = opened.agent.session.readEvents.bind(opened.agent.session);
  const historyGate = t.mock.method(opened.agent.session, 'readEvents', async (...args) => {
    reading.resolve(); await releaseRead.promise; return actualRead(...args);
  });
  const publication = t.mock.method(store, 'saveApproval');
  const replay = opened.approve('writePage', { requestedMode: 'workspace-write', justification: 'Synthetic resumed grant' });
  const rejectedReplay = assert.rejects(replay, /changed/);
  f.cleanup(() => { releaseRead.resolve(); });
  await reading.promise;
  origin.model.select({ ...originalSelection, model: 'changed-during-real-history-read' });
  releaseRead.resolve();
  await rejectedReplay;
  assert.equal(publication.mock.callCount(), 0, 'stale source must be rejected before writing the old approval again');
  historyGate.mock.restore(); publication.mock.restore();
  origin.model.select(originalSelection);
  model.guard();

  setApprovalPolicy(origin.session, 'never');
  assert.throws(model.guard, /changed/);
  assert.throws(opened.guard, /changed/);
  const stricter = await execution.openExecution(store.read(taskId));
  assert.equal(stricter.agent.id, opened.agent.id);
  assert.equal(stricter.agent.ctx.get('approval').overrideOf(stricter.agent.session), 'never');
  const beforeFrames = client.frames.length;
  await assert.rejects(stricter.approve('writePage', { requestedMode: 'workspace-write', justification: 'No cached grant after policy change' }));
  await tick();
  assert.equal(client.frames.length, beforeFrames);
  assert.equal(store.read(taskId).notes['1'].approval.outcome, 'rejected');
  const events = await stricter.agent.session.readEvents();
  assert.deepEqual(events.filter(e => e.type === 'approval/decided').map(e => e.data.outcome), ['allowed-once', 'rejected']);

  setApprovalPolicy(origin.session, 'ask');
  model.guard();
  origin.model.select({ ...originalSelection, model: 'different-synthetic-model' });
  assert.throws(model.guard, /changed/);
  origin.model.select(originalSelection);
  model.guard();
  setSandboxMode(origin.session, 'workspace-write');
  assert.throws(model.guard, /changed/);
  setSandboxMode(origin.session, 'read-only');
  model.guard();
  await handle.dispose();
  assert.throws(model.guard, /changed/);
  assert.equal(f.requests.length, 0);
  assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
});
