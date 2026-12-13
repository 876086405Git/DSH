import test from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { engineFixture } from './lifecycle-engine-fixture.mjs';
import { seedAbandonment, replaceCurrent } from './lifecycle-abandon-fixture.mjs';

const basis = 'explicit-abandon-unknown-without-replay';
async function setup(t) {
  const root = await fs.mkdtemp(join(tmpdir(), 'dsh-abandon-'));
  t.after(() => fs.rm(root, { recursive: true, force: true }));
  return { root, proof: await seedAbandonment(root) };
}
async function recovered(root, proof, bootId, operation, options = {}) {
  const f = await engineFixture({ root, bootId, ...options });
  let executions = 0;
  f.register('effect', async () => { executions++; throw new Error('Recovery must not dispatch the old effect'); });
  try {
    const result = await f.recover(proof.id, { publicFactory: true });
    assert.equal(result.publicAgentFactoryResume, true);
    return await operation(f, result);
  } finally {
    await f.close();
    assert.equal(executions, 0);
    assert.equal(await fs.readFile(join(root, 'workspace/effects.txt'), 'utf8'), 'once\n');
    assert.deepEqual(await fs.readFile(proof.resultPath), proof.resultBytes);
  }
}
async function acknowledge(root, proof) {
  return recovered(root, proof, 'ack', async (f, result) => {
    assert.equal(result.status.state, 'result-unknown');
    await assert.rejects(f.coordinator.gate(proof.id), { code: 'ERR_OHOS_LIFECYCLE_RESULT_UNKNOWN' });
    await f.coordinator.acknowledgeUnknown(proof.id);
    await f.coordinator.gate(proof.id);
    return result.events;
  });
}

test('legacy restart abandonment survives two further cold owners and a later append', async t => {
  const { root, proof } = await setup(t);
  const first = await acknowledge(root, proof);
  let observation;
  for (const boot of ['cold-2', 'cold-3']) await recovered(root, proof, boot, async (f, result) => {
    assert.equal(result.status.state, 'completed');
    await f.coordinator.gate(proof.id);
    const old = result.status.calls.find(row => row.callSeq === proof.call.seq);
    assert.equal(old.reconciliation.basis, basis);
    assert(old.reconciliation.observation);
    if (observation) assert.deepEqual(old.reconciliation.observation, observation);
    observation = old.reconciliation.observation;
    assert.equal(result.status.calls.find(row => row.callSeq === proof.targetCall.seq).reconciliation.observation, undefined);
    assert.deepEqual(result.events.filter(event => event.type === 'tool/result'), first.filter(event => event.type === 'tool/result'));
    if (boot === 'cold-3') {
      const agent = f.ctx.agents.get(proof.id);
      agent.session.append('agent/inbox/spliced', { target: 'next-step', start: 0, inserted: [] });
      assert.equal(await f.ctx.sessions.flush(agent.session), true);
    }
  });
  await recovered(root, proof, 'after-append', async (f, result) => {
    assert.equal(result.status.state, 'completed');
    await f.coordinator.gate(proof.id);
    assert(result.events.length > observation.eventCount);
    assert.deepEqual(result.status.calls.find(row => row.callSeq === proof.call.seq).reconciliation.observation, observation);
  });
});

for (const change of ['changed', 'shortened']) test(`abandonment refuses a ${change} observed prefix`, async t => {
  const { root, proof } = await setup(t);
  const events = structuredClone(await acknowledge(root, proof));
  if (change === 'changed') events[2].data.message.content[0].text += ' replaced';
  await replaceCurrent(proof, change === 'shortened' ? events.slice(0, 7) : events);
  await recovered(root, proof, change, async (f, result) => {
    assert.equal(result.status.state, 'result-unknown');
    await assert.rejects(f.coordinator.gate(proof.id), { code: 'ERR_OHOS_LIFECYCLE_RESULT_UNKNOWN' });
    assert.equal(result.status.calls.find(row => row.callSeq === proof.call.seq).reconciliation.basis, 'session-identity-mismatch');
  });
});

test('mismatched abandonment refuses unavailable or empty reads without durable acknowledgement', async t => {
  const { root, proof } = await setup(t);
  await recovered(root, proof, 'read-fault', async f => {
    const before = f.journal.records.length;
    for (const read of [async () => { throw Object.assign(new Error('missing Session'), { code: 'SESSION_NOT_FOUND' }); },
      async () => [], async () => [{}]]) {
      f.coordinator.readEvents = read;
      await assert.rejects(f.coordinator.acknowledgeUnknown(proof.id));
      assert.equal(f.journal.records.length, before);
      assert.equal(f.coordinator.status(proof.id).state, 'result-unknown');
    }
  });
});

test('cancel beginning during the evidence read prevents acknowledgement', async t => {
  const { root, proof } = await setup(t);
  const reading = Promise.withResolvers(), releaseRead = Promise.withResolvers();
  const cancelling = Promise.withResolvers(), releaseCancel = Promise.withResolvers();
  await recovered(root, proof, 'cancel-read', async f => {
    const read = f.coordinator.readEvents;
    f.coordinator.readEvents = async (...args) => { reading.resolve(); await releaseRead.promise; return read(...args); };
    const ack = f.coordinator.acknowledgeUnknown(proof.id);
    await reading.promise;
    const cancel = f.coordinator.cancel(proof.id);
    await cancelling.promise;
    try {
      releaseRead.resolve();
      await assert.rejects(ack, { code: 'ERR_OHOS_LIFECYCLE_STILL_RUNNING' });
      assert.equal(f.journal.records.filter(row => row.body.basis === basis).length, 0);
      await assert.rejects(f.coordinator.gate(proof.id), { code: 'ERR_OHOS_LIFECYCLE_CANCELLED' });
    } finally { releaseRead.resolve(); releaseCancel.resolve(); await cancel; }
  }, { async onStage(kind) { if (kind === 'cancel') { cancelling.resolve(); await releaseCancel.promise; } } });
});

test('cancel beginning after one durable acknowledgement prevents acknowledging the next row', async t => {
  const { root, proof } = await setup(t);
  const cancelling = Promise.withResolvers(), releaseCancel = Promise.withResolvers();
  let owner, cancel;
  await recovered(root, proof, 'cancel-write', async f => {
    owner = f;
    try {
      await assert.rejects(f.coordinator.acknowledgeUnknown(proof.id), { code: 'ERR_OHOS_LIFECYCLE_STILL_RUNNING' });
      assert.equal(f.journal.records.filter(row => row.body.basis === basis).length, 1);
      await assert.rejects(f.coordinator.gate(proof.id), { code: 'ERR_OHOS_LIFECYCLE_CANCELLED' });
    } finally { releaseCancel.resolve(); await cancel; }
    // Only the normally matching untracked row remains. Its established ack
    // contract must not acquire the new Session-read prerequisite.
    f.coordinator.readEvents = async () => { throw new Error('Normal acknowledgement must not read Session evidence'); };
    await f.coordinator.acknowledgeUnknown(proof.id);
    await f.coordinator.gate(proof.id);
  }, { async onStage(kind, body) {
    if (kind === 'cancel') { cancelling.resolve(); await releaseCancel.promise; }
    if (owner && !cancel && kind === 'reconciled' && body.basis === basis) {
      cancel = owner.coordinator.cancel(proof.id); await cancelling.promise;
    }
  } });
});

test('durable abandonment cannot clear a corrupted journal', async t => {
  const { root, proof } = await setup(t);
  await acknowledge(root, proof);
  await fs.appendFile(join(root, 'boundary/boundary.jsonl'), '{incomplete');
  const f = await engineFixture({ root, bootId: 'corrupt' });
  try {
    assert(f.journal.corruption);
    await assert.rejects(f.coordinator.acknowledgeUnknown(proof.id), { code: 'ERR_OHOS_LIFECYCLE_BLOCKED' });
    await assert.rejects(f.coordinator.gate(proof.id), { code: 'ERR_OHOS_LIFECYCLE_BLOCKED' });
  } finally { await f.close(); }
});
