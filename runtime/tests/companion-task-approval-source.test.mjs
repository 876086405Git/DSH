// Actual 0.3 Agent, Session/JSONL, ApprovalService, Gateway and API Remotes.
// Only the remote peer identity, synthetic network endpoint and explicit task
// owner/CAS observer are fixture boundaries; no extracted or replacement driver.
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { join } from 'node:path';
import test from 'node:test';
import { createTaskEngine, tick, waitFor } from './fixtures/companion-task-engine.mjs';
import { textResponse } from './fixtures/companion-recall-engine.mjs';

assert.ok(process.env.DSH_PREFIX, 'Set DSH_PREFIX to the patched actual 0.3 runtime; never silently skip');
const integration = (name, run) => test(name, { timeout: 15000, concurrency: false }, run);
const deferred = () => Promise.withResolvers();
const audit = async f => (await f.agent.session.readEvents())
  .filter(event => /^(turn|approval)\//.test(event.type));
const cards = client => client.frames.filter(frame => frame.type === 'waterfall');
const card = (client, index = 0) => waitFor(() => cards(client)[index], 'expected real approval card');

async function fixture(t, options) {
  const f = await createTaskEngine(t, options);
  const client = await f.client();
  async function approved(signal, observers = {}, input) {
    const request = input ?? { agent: f.agent, toolName: 'companion.notes-to-todos.publish',
      reason: 'Synthetic fixed notes operation', signal };
    let approvalId;
    const unbind = f.dshGoBindTaskDelivery(request, value => observers.remote?.({ approvalId, ...value }));
    try {
      const result = await f.approval.dshGoRequestTask(request, { asked: async value => {
        approvalId = value.approvalId;
        if (observers.asked) await observers.asked(value);
        else assert.equal(await f.ctx.sessions.flush(f.agent.session), true);
      } });
      assert.equal(await f.ctx.sessions.flush(f.agent.session), true);
      signal.throwIfAborted();
      return result;
    } finally { unbind(); }
  }
  return { ...f, owner: client, approved, answer: (eventId, result = 'allowed-once', who = client) => f.answer(who, eventId, result) };
}

integration('fixed notes work owns a real durable turn; audit A differs from transport E', async t => {
  const f = await fixture(t), states = [];
  f.ctx.on('agent/status', event => { if (event.agent === f.agent) states.push(event.status); });
  let mapped, effects = 0;
  const running = f.agent.dshGoRunTaskTurn(async signal => {
    const grant = await f.approved(signal, { remote: async binding => {
      mapped = { taskId: 'notes-1', taskRev: 2, step: 'publish', callId: null, ...binding };
      await f.persist(mapped);
    } });
    if (grant.outcome === 'allowed-once') effects++;
    return grant;
  });
  assert.equal(f.agent.status, 'running');
  const frame = await card(f.owner);
  assert.equal(mapped.eventId, frame.eventId); assert.notEqual(mapped.approvalId, frame.eventId);
  assert.equal(mapped.taskRev, 2); assert.equal(mapped.callId, null);
  assert.deepEqual(Object.keys(frame.request).sort(), ['reason', 'toolName']);
  assert.deepEqual(JSON.parse(await readFile(f.bindingFile, 'utf8')), mapped);
  assert.equal(effects, 0);
  await f.answer(frame.eventId);
  const outcome = await running;
  assert.equal(outcome.approvalId, mapped.approvalId); assert.equal(outcome.outcome, 'allowed-once');
  assert.equal(effects, 1); assert.equal(f.agent.status, 'idle');
  const events = await audit(f);
  assert.deepEqual(events.map(e => e.type), ['turn/start', 'approval/asked', 'approval/decided', 'turn/end']);
  const data = await f.ctx.get('sessionData').open(f.agent.id, 'read');
  try { assert.deepEqual((await data.readEvents()).filter(e => /^(turn|approval)\//.test(e.type)), events); }
  finally { await data.close(); }
  assert.deepEqual(states, ['running', 'idle']); assert.equal(f.requests.length, 0);
});

integration('real ordinary running, maintenance and fixed work reject a second task before audit writes', async t => {
  const entered = deferred(), release = deferred();
  const f = await fixture(t, { model: true, transport: async () => {
    entered.resolve(); await release.promise; return textResponse();
  } });
  f.cleanup(() => { release.resolve(); });
  const unchanged = async () => {
    const before = await f.agent.session.readEvents();
    assert.throws(() => f.agent.dshGoRunTaskTurn(() => assert.fail('busy callback must not run')), /active work/);
    assert.deepEqual(await f.agent.session.readEvents(), before);
  };
  const maintenanceGate = deferred(), maintenance = f.agent.runMaintenance(() => maintenanceGate.promise);
  await unchanged(); maintenanceGate.resolve(); await maintenance;
  const fixedGate = deferred(), fixedStarted = deferred();
  const fixed = f.agent.dshGoRunTaskTurn(async () => { fixedStarted.resolve(); await fixedGate.promise; });
  await fixedStarted.promise; await unchanged(); fixedGate.resolve(); await fixed;
  f.agent.followup(f.input('Synthetic ordinary turn'));
  await entered.promise; await unchanged(); release.resolve(); await f.agent.whenIdle();
  assert.equal(f.requests.length, 1);
});

integration('idle approval fails closed and the original never policy emits no card', async t => {
  const f = await fixture(t, { policy: 'never' });
  const before = await f.agent.session.readEvents();
  await assert.rejects(f.approval.dshGoRequestTask({ agent: f.agent, toolName: 'fixed' }, { asked() {} }), /outside an open turn/);
  assert.deepEqual(await f.agent.session.readEvents(), before);
  const result = await f.agent.dshGoRunTaskTurn(signal => f.approved(signal));
  assert.equal(result.outcome, 'rejected'); assert.equal(cards(f.owner).length, 0);
});

integration('real first delivery and reconnect wait for the task A/E binding to finish', async t => {
  const f = await fixture(t), reached = deferred(), release = deferred();
  f.cleanup(() => { release.resolve(); });
  const running = f.agent.dshGoRunTaskTurn(signal => f.approved(signal, { remote: async binding => {
    reached.resolve(); await release.promise; await f.persist(binding);
  } }));
  await reached.promise;
  assert.equal(f.gateway.getPendingRemoteEvents().length, 1); assert.equal(cards(f.owner).length, 0);
  const reconnected = await f.client(); await tick(); assert.equal(cards(reconnected).length, 0);
  release.resolve();
  const [first, next] = await Promise.all([card(f.owner), card(reconnected)]);
  assert.equal(first.eventId, next.eventId);
  assert.equal(JSON.parse(await readFile(f.bindingFile, 'utf8')).eventId, first.eventId);
  await f.answer(first.eventId); assert.equal((await running).outcome, 'allowed-once');
});

for (const phase of ['asked', 'remote']) integration(`real ${phase} persistence failure closes unavailable without delivery`, async t => {
  const f = await fixture(t);
  const running = f.agent.dshGoRunTaskTurn(signal => f.approved(signal, {
    [phase]: async () => { throw new Error('synthetic binding disk unavailable'); },
  }));
  if (phase === 'asked') await assert.rejects(running, /binding disk unavailable/);
  else assert.equal((await running).outcome, 'unavailable');
  assert.equal(cards(f.owner).length, 0); assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  const events = await audit(f);
  assert.equal(events.find(e => e.type === 'approval/decided').data.outcome, 'unavailable');
  assert.equal(events.at(-1).type, 'turn/end'); assert.equal(f.requests.length, 0);
});

integration('cancellation before binding finishes cannot revive a remote card', async t => {
  const f = await fixture(t), reached = deferred(), release = deferred();
  const running = f.agent.dshGoRunTaskTurn(signal => f.approved(signal, { remote: async () => {
    reached.resolve(); await release.promise;
  } }));
  const rejected = assert.rejects(running);
  await reached.promise; f.agent.cancel({ kind: 'user' }); await rejected;
  release.resolve(); await tick();
  assert.equal(cards(f.owner).length, 0); assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  assert.equal((await audit(f)).at(-1).data.reason.kind, 'aborted');
});

integration('a decided old transport E cannot settle the next real approval', async t => {
  const f = await fixture(t);
  const first = f.agent.dshGoRunTaskTurn(signal => f.approved(signal));
  const old = await card(f.owner); await f.answer(old.eventId, 'rejected'); await first;
  const next = f.agent.dshGoRunTaskTurn(signal => f.approved(signal));
  const fresh = await card(f.owner, 1); assert.notEqual(fresh.eventId, old.eventId);
  await f.answer(old.eventId); assert.equal(f.gateway.getPendingRemoteEvents().length, 1);
  await f.answer(fresh.eventId, 'rejected'); assert.equal((await next).outcome, 'rejected');
});

integration('SIGKILL and actual JSONL resume close the interrupted turn without reviving its approval', async t => {
  const home = await mkdtemp(join(process.env.DSH_TASK_FS_ROOT ?? process.cwd(), 'task-crash-real-'));
  const helper = new URL('./fixtures/companion-task-engine.mjs', import.meta.url).href;
  const code = `
    import { createTaskEngine } from ${JSON.stringify(helper)};
    process.on('message', () => {});
    const f = await createTaskEngine({ after() {} }, { home: ${JSON.stringify(home)}, keepHome: true });
    await f.client();
    await f.agent.dshGoRunTaskTurn(async signal => {
      let approvalId;
      const request = { agent: f.agent, toolName: 'companion.notes-to-todos.publish', signal };
      f.dshGoBindTaskDelivery(request, async ({eventId}) => {
        await f.persist({approvalId, eventId});
        process.send({approvalId, eventId});
        await new Promise(() => {});
      });
      await f.approval.dshGoRequestTask(request, {asked: async binding => {
        approvalId = binding.approvalId;
        if (!await f.ctx.sessions.flush(f.agent.session)) throw new Error('actual asked flush failed');
      }});
    });
  `;
  const child = spawn(process.execPath, ['--max-old-space-size=128', '--input-type=module', '-e', code],
    { env: process.env, stdio: ['ignore', 'pipe', 'pipe', 'ipc'] });
  let stderr = '';
  child.stderr.on('data', data => { stderr += data; }); child.stdout.resume();
  t.after(() => { if (child.exitCode === null && child.signalCode === null) child.kill('SIGKILL'); });
  const exited = once(child, 'exit');
  const [old] = await Promise.race([once(child, 'message'), exited.then(([code, signal]) => {
    throw new Error(`crash fixture exited before persisted binding: ${code}/${signal}: ${stderr}`);
  })]);
  child.kill('SIGKILL'); assert.deepEqual(await exited, [null, 'SIGKILL']);
  const f = await fixture(t, { home, resume: true });
  t.after(() => rm(home, { recursive: true, force: true }));
  const recovered = await audit(f);
  assert.deepEqual(recovered.map(e => e.type), ['turn/start', 'approval/asked', 'turn/end']);
  assert.equal(recovered.at(-1).data.reason.kind, 'interrupted');
  assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  await f.answer(old.eventId); assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  const next = f.agent.dshGoRunTaskTurn(signal => f.approved(signal));
  const fresh = await card(f.owner);
  assert.notEqual(fresh.eventId, old.eventId);
  const asked = (await audit(f)).filter(e => e.type === 'approval/asked').at(-1);
  assert.notEqual(asked.data.id, old.approvalId);
  await f.answer(old.eventId); assert.equal(f.gateway.getPendingRemoteEvents().length, 1);
  await f.answer(fresh.eventId, 'rejected'); assert.equal((await next).outcome, 'rejected');
  assert.equal(f.requests.length, 0);
});

integration('fixed work queues one ordinary model turn without fabricated fixed-step model history', async t => {
  const f = await fixture(t, { model: true }), release = deferred(), reached = deferred();
  const task = f.agent.dshGoRunTaskTurn(async () => { reached.resolve(); return release.promise; });
  await reached.promise;
  f.agent.followup(f.input('Synthetic message queued behind fixed work'));
  assert.equal(f.requests.length, 0);
  assert.equal((await f.agent.session.readEvents()).some(e => e.type === 'step/start'), false);
  release.resolve('done'); assert.equal(await task, 'done'); await f.agent.whenIdle();
  assert.equal(f.requests.length, 1); assert.equal(f.agent.status, 'idle');
  const events = await f.agent.session.readEvents();
  const firstEnd = events.findIndex(e => e.type === 'turn/end');
  assert.equal(events.slice(0, firstEnd).some(e => /^(step\/|assistant\/|tool\/)/.test(e.type)), false);
  assert.equal(events.filter(e => e.type === 'turn/start').length, 2);
  assert.equal(events.filter(e => e.type === 'turn/end').length, 2);
});

integration('actual missing JSONL durability prevents the fixed effect callback', async t => {
  const f = await fixture(t, { persistence: false }); let effects = 0;
  await assert.rejects(f.agent.dshGoRunTaskTurn(() => { effects++; }), /durabl/);
  assert.equal(effects, 0); assert.equal(f.agent.status, 'idle'); await f.agent.whenIdle();
});

integration('ordinary approval retains the existing optional caller-provided call id', async t => {
  const f = await fixture(t);
  const running = f.agent.dshGoRunTaskTurn(signal => f.approval.request({
    agent: f.agent, toolName: 'existing.tool', callId: 'existing-model-call', signal,
  }));
  const frame = await card(f.owner);
  assert.deepEqual({ ...frame.request }, { toolName: 'existing.tool', callId: 'existing-model-call' });
  await f.answer(frame.eventId, 'rejected'); assert.equal(await running, 'rejected');
});

integration('actual Gateway projection rejects functions and symbol fields before creating a remote event', async t => {
  const f = await fixture(t);
  for (const [extra, pattern] of [[{ observer() {} }, /lossless JSON/], [{ [Symbol('task')]: 'never wire' }, /non-JSON/]]) {
    let error;
    f.gateway.startRemoteEvent({ event: 'approval/request', request: { agent: f.agent, ...extra },
      context: { agentId: f.agent.id, subject: f.agent, value: f.agent.ctx },
      resolve: () => assert.fail('invalid request must not resolve'), reject: value => { error = value; } });
    assert.match(error?.message ?? '', pattern);
    assert.equal(f.gateway.getPendingRemoteEvents().length, 0);
  }
  assert.equal(cards(f.owner).length, 0);
});

integration('disposed fixed work drains its callback and never wakes the queued ordinary model turn', async t => {
  const f = await fixture(t, { model: true }), release = deferred(), reached = deferred();
  let idle = false;
  const running = f.agent.dshGoRunTaskTurn(async () => { reached.resolve(); await release.promise; });
  const rejected = assert.rejects(running);
  await reached.promise;
  const idleWait = f.agent.whenIdle().then(() => { idle = true; });
  f.agent.followup(f.input('Synthetic queued message that must remain stopped'));
  f.agent.cancel({ kind: 'disposed' }, { keepInbox: true });
  await tick(); assert.equal(idle, false); assert.equal(f.requests.length, 0);
  release.resolve(); await rejected; await idleWait;
  assert.equal(f.requests.length, 0); assert.equal(f.agent.status, 'idle');
});

integration('an explicit task owner CAS rejects a stale real grant before the fixed effect', async t => {
  const f = await fixture(t); let currentRev = 2, effects = 0;
  const captured = Object.freeze({ taskId: 'notes-1', taskRev: 2, step: 'publish' });
  // The task-owner revision boundary is explicit here. TaskStore's concrete
  // revision and approval ownership are exercised by task-execution-source.
  const guard = () => { if (currentRev !== captured.taskRev) throw new Error('task revised'); };
  const running = f.agent.dshGoRunTaskTurn(async signal => {
    guard();
    const grant = await f.approved(signal, {
      asked: async () => { guard(); assert.equal(await f.ctx.sessions.flush(f.agent.session), true); }, remote: guard,
    });
    guard(); if (grant.outcome === 'allowed-once') effects++;
  });
  const rejected = assert.rejects(running, /task revised/);
  const frame = await card(f.owner); currentRev = 3; await f.answer(frame.eventId);
  await rejected; assert.equal(effects, 0);
});

integration('actual public sandbox escalation delegates to original approval without changing standing policy', async t => {
  const f = await fixture(t), { approveEscalation, validateEscalationArgs } = await f.engine.load('dsh-sandbox');
  await f.mount('dsh-sandbox-policy', { mode: 'read-only', workspaceRoot: f.home });
  const policy = f.agent.ctx.get('sandboxPolicy');
  const standing = Object.freeze(policy.resolve({ session: f.agent.session })); let binding;
  const running = f.agent.dshGoRunTaskTurn(async signal => {
    validateEscalationArgs('workspace-write', 'Synthetic fixed notes publish');
    const mode = await approveEscalation({ requestedMode: 'workspace-write', effectiveMode: standing.mode,
      justification: 'Synthetic fixed notes publish', subject: 'operation' }, {
      agent: f.agent, toolName: 'companion.notes-to-todos.publish', signal,
      approver: { async request(request) {
        // The public helper supplies an absent optional callId as undefined.
        // This explicit facade follows the production task owner: omit that
        // property before the actual lossless JSON Remote boundary.
        assert.equal(request.callId, undefined);
        const normalized = { ...request }; delete normalized.callId;
        binding = await f.approved(signal, {}, normalized); return binding.outcome;
      } },
    });
    return { ...standing, mode };
  });
  const frame = await card(f.owner);
  assert.equal(Object.hasOwn(frame.request, 'callId'), false);
  assert.match(frame.request.reason, /^escalate sandbox to workspace-write:/); assert.ok(frame.request.displayReason.zh);
  await f.answer(frame.eventId);
  assert.deepEqual(await running, { ...standing, mode: 'workspace-write' });
  assert.equal(standing.mode, 'read-only'); assert.ok(binding.approvalId); assert.equal(f.requests.length, 0);
  assert.deepEqual(policy.resolve({ session: f.agent.session }), standing);
});

integration('0.3 narrower escalation keeps effective policy and non-grants remain fail-closed', async t => {
  const f = await fixture(t), { approveEscalation } = await f.engine.load('dsh-sandbox'); let asks = 0;
  await f.mount('dsh-sandbox-policy', { mode: 'workspace-write', workspaceRoot: f.home });
  const policy = f.agent.ctx.get('sandboxPolicy'), standing = policy.resolve({ session: f.agent.session });
  // Official 0.3 changed this from a rejection to retaining the effective mode;
  // a narrower request never narrows an existing operation or triggers approval.
  assert.equal(await approveEscalation({ requestedMode: 'read-only', effectiveMode: standing.mode, subject: 'operation' },
    { agent: f.agent, approver: { request() { asks++; } } }), 'workspace-write');
  assert.equal(asks, 0);
  assert.deepEqual(policy.resolve({ session: f.agent.session }), standing);
  await assert.rejects(approveEscalation({ requestedMode: 'invalid', effectiveMode: 'read-only', subject: 'operation' },
    { agent: f.agent, approver: { request() { asks++; } } }), /unsupported sandbox escalation/);
  assert.equal(asks, 0);
  for (const result of ['rejected', 'cancelled', 'unavailable']) {
    // Controlled outcome is the public EscalationApprover interface, not a
    // replacement approval engine. Actual policy and transport are tested above.
    await assert.rejects(approveEscalation({ requestedMode: 'workspace-write', effectiveMode: 'read-only',
      justification: 'Synthetic fixed work', subject: 'operation' }, {
      agent: f.agent, approver: { async request() { return result; } },
    }));
  }
  assert.equal(f.requests.length, 0); assert.equal(cards(f.owner).length, 0);
});
