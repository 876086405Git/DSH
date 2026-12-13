// Actual factory/recall/session/inbox composition. Controlled request preparation
// and Session.append faults create the native interrupted claim; no state is seeded.
import assert from 'node:assert/strict';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';
import { createFixture } from './fixtures/companion-recall-engine.mjs';

const tick = () => new Promise(resolve => setImmediate(resolve));
test('retired real recall followup must not recover native interrupted input before refusing the sender',
  { skip: !process.env.DSH_PREFIX, timeout: 15000 }, async t => {
  const f = await createFixture({ prefix: process.env.DSH_PREFIX, withRecall: true });
  t.after(() => f.dispose());
  const id = await f.ctx.loader.create({ id: 'probe-jsonl',
    name: pathToFileURL(join(f.engine.base, 'dsh-session-persistence-jsonl/lib/index.js')).href,
    config: { root: join(f.home, 'sessions'), compression: 'none' } });
  await f.ctx.loader.resolve(id).fiber.await();
  await f.saveMemory('Synthetic confirmed memory for recall ordering.');
  const { agent } = await f.createAgent('recall-native-interrupted-probe');
  const binding = await f.bind(agent.id);
  assert.equal(binding.status, 'ready');
  const admissions = [], actualAdmit = f.coordinator.admit;
  f.coordinator.admit = async input => {
    const permit = await actualAdmit(input);
    admissions.push({ input, permit }); return permit;
  };
  const original = f.input('Synthetic original input kept across a preparation failure.');
  let requestFaults = 0, returnFaults = 0;
  const releaseRequestHook = f.ctx.on('agent/request', (event, next) => {
    if (event.agent !== agent) return next();
    requestFaults++;
    throw new Error('Synthetic supported agent/request preparation failure');
  });
  const actualAppend = agent.session.append.bind(agent.session);
  const appendGate = t.mock.method(agent.session, 'append', (type, data, ...opts) => {
    if (requestFaults && returnFaults === 0 && type === 'agent/inbox/spliced'
      && data.target === 'next-turn' && data.start === 0
      && data.inserted.some(message => message.id === original.id)) {
      returnFaults++;
      throw Object.assign(new Error('Synthetic pre-commit return append failure'), { code: 'EIO' });
    }
    return actualAppend(type, data, ...opts);
  });
  agent.followup(original);
  await agent.whenIdle();
  releaseRequestHook(); appendGate.mock.restore();
  assert.equal(requestFaults, 1); assert.equal(returnFaults, 1);
  assert.equal(agent.status, 'idle'); assert.equal(f.requests.length, 0);
  assert.equal(admissions.length, 1, 'real logical permit was admitted before request preparation');
  const state = () => {
    const entry = agent.session.readonlyView().getState('inbox');
    assert(entry); assert.equal(entry.meta.error, false);
    const native = entry.value;
    return { seq: agent.session.seq, Q: {
      nextTurn: native.queues['next-turn'].map(message => message.id),
      nextStep: native.queues['next-step'].map(message => message.id),
    }, I: { pending: native.claim.pending.map(message => message.id),
      interrupted: native.claim.interrupted.map(message => message.id) }, modelRequests: f.requests.length };
  };
  const failed = state();
  assert.deepEqual(failed.Q, { nextTurn: [], nextStep: [] });
  assert.deepEqual(failed.I, { pending: [], interrupted: [original.id] });
  assert.equal(await f.ctx.sessions.flush(agent.session), true);
  f.coordinator.retireAll('probe-revocation');
  await tick(); await agent.whenIdle();
  assert.equal((await f.coordinator.status(binding.bindingId)).status, 'retired');
  assert.throws(() => f.coordinator.guardTool({ agent, scope: agent, permit: admissions[0].permit }),
    error => error.code === 'companion/recall-retired');
  const before = state(), beforeEvents = await agent.session.readEvents();
  assert.deepEqual(before, failed, 'the real asynchronous recall stop preserves this interrupted claim');
  const late = f.input('Synthetic late followup after recall retirement.');
  let error;
  try { agent.followup(late); } catch (value) { error = value; }
  assert.equal(error?.code, 'companion/recall-retired');
  const after = state(), afterEvents = await agent.session.readEvents();
  assert.equal(await f.ctx.sessions.flush(agent.session), true);
  const persisted = await f.ctx.get('sessionData').open(agent.id, { mode: 'read' });
  let durableTail;
  try { durableTail = (await persisted.readEvents()).filter(event => event.seq >= before.seq); }
  finally { await persisted.close(); }
  const added = afterEvents.slice(beforeEvents.length);
  assert.deepEqual(added, [], 'the refused sender must append no recovery event');
  assert.deepEqual(durableTail, [], 'the independent persisted read has no new recovery event');
  assert.deepEqual(after, before, 'refused followup must not change session cursor or native Q/I');
});
