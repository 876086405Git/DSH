import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { installPublication, publicationSymbol } from '../../ohos/publication/index.mjs';
import { engineFixture } from './lifecycle-engine-fixture.mjs';

let privateHome;
before(async () => {
  privateHome = await fs.mkdtemp(join(tmpdir(), 'lifecycle-engine-home-'));
  process.env.DSH_HOME = privateHome;
  await installPublication();
});
after(async () => {
  // The actual publication owner intentionally lives until process exit.
  assert.equal(globalThis[publicationSymbol]?.pendingCount, 0);
  await fs.rm(privateHome, { recursive: true, force: true });
});
async function fixture(t, options = {}) {
  const root = await fs.mkdtemp(join(tmpdir(), 'lifecycle-engine-'));
  const f = await engineFixture({ root, ...options });
  t.after(async () => { await f.close(); await fs.rm(root, { recursive: true, force: true }); });
  return f;
}

test('cold history indexing preserves duplicate-result and first-sequence identity failures', async t => {
  for (const scenario of ['duplicate-result', 'first-sequence-not-call']) await t.test(scenario, async t => {
    const f = await fixture(t), owner = await f.create();
    f.register('effect', async () => [{ type: 'text', text: 'durable result' }]);
    await owner.run([{ id: 'indexed-call' }]);
    const persisted = await f.readEvents(owner.session.id);
    const call = persisted.find(event => event.type === 'tool/call');
    const result = persisted.find(event => event.type === 'tool/result');
    const damaged = scenario === 'duplicate-result'
      ? [...persisted, { ...result, seq: persisted.length }]
      : [{ ...call, type: 'step/start' }, ...persisted];
    assert.deepEqual(await f.coordinator.reconcileCold(owner.session.id, damaged, []), []);
    const status = await f.coordinator.recoveredCommitted(owner.session.id, damaged);
    assert.equal(status.state, 'result-unknown');
    assert.equal(status.calls[0].reconciliation.basis, 'session-identity-mismatch');
    await assert.rejects(f.coordinator.gate(owner.session.id), { code: 'ERR_OHOS_LIFECYCLE_RESULT_UNKNOWN' });
  });
});

test('actual pinned AgentLoop, ToolRuntime and JSONL persist all four boundaries before claiming completion', async t => {
  const f = await fixture(t), owner = await f.create();
  f.register('effect', async () => {
    assert.equal(f.journal.records.at(-1).body.kind, 'dispatch');
    const fileRows = (await fs.readFile(join(f.root, 'boundary/boundary.jsonl'), 'utf8')).trim().split('\n').map(JSON.parse);
    assert.equal(fileRows.at(-1).body.kind, 'dispatch');
    assert.equal((await f.readEvents(owner.session.id)).at(-1).type, 'tool/call');
    await fs.writeFile(join(f.root, 'workspace/effect.txt'), 'effect once');
    return [{ type: 'text', text: 'final 中文' }];
  });
  await owner.run([{ id: 'same-call-id' }]);
  assert.equal(await fs.readFile(join(f.root, 'workspace/effect.txt'), 'utf8'), 'effect once');
  assert.deepEqual(f.journal.records.map(row => row.body.kind), ['header', 'prepared', 'dispatch', 'returned', 'outcome', 'committed']);
  const records = await f.readEvents(owner.session.id), call = records.find(row => row.type === 'tool/call'), result = records.find(row => row.type === 'tool/result');
  assert.deepEqual(result.sourceEventSeqs, [call.seq]);
  assert.equal(result.data.message.content[0].text, 'final 中文');
  assert.equal(f.coordinator.status(owner.session.id).state, 'completed');
  assert.equal(f.coordinator.status(owner.session.id).calls[0].active, false);
});

test('a durable title after the tool call does not invalidate its checkpoint', async t => {
  let firstFlush = true, f;
  f = await fixture(t, {
    async flushSession(session) {
      if (firstFlush) {
        firstFlush = false;
        session.append('session/title', { title: 'Updated title', messageSeqs: [], source: { kind: 'user' } });
      }
      return f.ctx.sessions.flush(session);
    },
  });
  const owner = await f.create();
  f.register('effect', async () => [{ type: 'text', text: 'committed after title' }]);
  await owner.run([{ id: 'call-before-title' }]);
  const events = await f.readEvents(owner.session.id);
  const callIndex = events.findIndex(event => event.type === 'tool/call');
  assert.equal(events[callIndex + 1].type, 'session/title');
  const result = events.find(event => event.type === 'tool/result');
  assert.deepEqual(result.sourceEventSeqs, [events[callIndex].seq]);
  assert.equal(result.data.message.content[0].text, 'committed after title');
  assert.equal(f.coordinator.status(owner.session.id).state, 'completed');
});

test('fast B remains live while original ordered finalization waits for A; C is admitted without a false unknown', async t => {
  const aEntered = Promise.withResolvers(), releaseA = Promise.withResolvers(), cEntered = Promise.withResolvers();
  const stages = [];
  const f = await fixture(t, { onStage(kind, body) { stages.push([kind, body.identity?.callId]); } });
  const owner = await f.create();
  f.register('effect', async ({ label }) => {
    if (label === 'A') { aEntered.resolve(); await releaseA.promise; }
    if (label === 'C') cEntered.resolve();
    await fs.appendFile(join(f.root, 'workspace/order'), label);
    return [{ type: 'text', text: label }];
  }, { isConcurrencySafe: () => true });
  const pending = owner.run(['A', 'B', 'C'].map(label => ({ id: label, arguments: { label } })));
  await aEntered.promise; await cEntered.promise;
  assert.equal(f.coordinator.status(owner.session.id).state, 'running');
  assert(stages.some(([kind, id]) => kind === 'returned' && id === 'B'));
  assert(!stages.some(([kind]) => kind === 'outcome'));
  releaseA.resolve(); await pending;
  assert.deepEqual(stages.filter(([kind]) => kind === 'outcome').map(([, id]) => id), ['A', 'B', 'C']);
  const results = (await f.readEvents(owner.session.id)).filter(row => row.type === 'tool/result');
  assert.deepEqual(results.map(row => row.data.message.content[0].text), ['A', 'B', 'C']);
  assert.equal(f.coordinator.status(owner.session.id).state, 'completed');
});

test('actual session flush rejection is visible and prevents any tool body or dispatch journal entry', async t => {
  const f = await fixture(t), owner = await f.create(); let effects = 0;
  f.register('effect', async () => { effects++; return [{ type: 'text', text: 'must not run' }]; });
  const failure = Object.assign(new Error('checkpoint fixture rejected durable admission'), { code: 'EIO' });
  const off = f.ctx.on('session/flush', () => { throw failure; });
  try { await assert.rejects(owner.run([{ id: 'flush-failure' }])); }
  finally { off(); }
  assert.equal(effects, 0); assert.equal(f.journal.records.length, 1);
  assert.equal(f.coordinator.status(owner.session.id).blocked, true);
});

test('real short journal write after prepared poisons admission and the original tool never executes', async t => {
  let armed = false, effects = 0;
  const f = await fixture(t, { onStage(kind) { if (kind === 'prepared') armed = true; }, journalOptions: { fs: { ...fs, async open(path, ...args) {
    const handle = await fs.open(path, ...args);
    if (!String(path).endsWith('boundary.jsonl')) return handle;
    return new Proxy(handle, { get(target, key) {
      if (key === 'write') return async (bytes, offset, length, position) => {
        if (!armed) return target.write(bytes, offset, length, position);
        await target.write(bytes, offset, Math.min(9, length), position);
        throw Object.assign(new Error('real partial dispatch record then EIO'), { code: 'EIO' });
      };
      const value = target[key]; return typeof value === 'function' ? value.bind(target) : value;
    } });
  } } } });
  const owner = await f.create();
  f.register('effect', async () => { effects++; return [{ type: 'text', text: 'must not run' }]; });
  await assert.rejects(owner.run([{ id: 'dispatch-write-failure' }]), { code: 'EIO' });
  assert.equal(effects, 0); assert.equal(f.journal.records.at(-1).body.kind, 'prepared');
  assert.equal(f.coordinator.status(owner.session.id).blocked, true);
});

test('same callId and same callSeq in two real sessions never share results', async t => {
  const f = await fixture(t), a = await f.create('session-A'), b = await f.create('session-B');
  f.register('effect', async (_args, exec) => {
    await fs.writeFile(join(f.root, 'workspace', exec.agent.session.id), exec.agent.session.id);
    return [{ type: 'text', text: exec.agent.session.id }];
  });
  await a.run([{ id: 'same' }]); await b.run([{ id: 'same' }]);
  const ca = f.coordinator.status(a.session.id).calls[0], cb = f.coordinator.status(b.session.id).calls[0];
  assert.equal(ca.callSeq, cb.callSeq); assert.equal(ca.callId, cb.callId);
  for (const owner of [a, b]) {
    const stored = await f.coordinator.result(owner.session.id, ca.callSeq);
    assert.equal(stored.result.content[0].text, owner.session.id);
    assert.equal(stored.identity.sessionId, owner.session.id);
  }
});

test('cancel stays cancelling until the actual downstream promise finishes cleanup; it preserves the single result', async t => {
  const f = await fixture(t), owner = await f.create();
  const entered = Promise.withResolvers(), sawAbort = Promise.withResolvers(), cleanup = Promise.withResolvers();
  f.register('effect', async (_args, exec) => {
    await fs.appendFile(join(f.root, 'workspace/side-effect'), 'once\n');
    exec.signal.addEventListener('abort', () => sawAbort.resolve(), { once: true });
    entered.resolve(); await cleanup.promise;
    return [{ type: 'text', text: 'completed cleanup' }];
  });
  const work = owner.run([{ id: 'cancel-live' }]); await entered.promise;
  let joined = false;
  const cancellation = f.coordinator.cancel(owner.session.id).then(status => { joined = true; return status; });
  await sawAbort.promise;
  assert.equal(joined, false); assert.equal(f.coordinator.status(owner.session.id).state, 'cancelling');
  cleanup.resolve(); await work; const status = await cancellation;
  assert.equal(status.state, 'terminated'); assert.equal(status.calls[0].phase, 'committed');
  assert.equal(await fs.readFile(join(f.root, 'workspace/side-effect'), 'utf8'), 'once\n');
  assert.equal((await f.readEvents(owner.session.id)).filter(event => event.type === 'tool/result').length, 1);
});

test('new dispatch cannot overtake a durable cancel request while no older call is active', async t => {
  const reached = Promise.withResolvers(), release = Promise.withResolvers(); let effects = 0;
  const f = await fixture(t, { async onStage(kind) { if (kind === 'cancel') { reached.resolve(); await release.promise; } } });
  const owner = await f.create();
  f.register('effect', async () => { effects++; return [{ type: 'text', text: 'forbidden' }]; });
  const cancellation = f.coordinator.cancel(owner.session.id); await reached.promise;
  assert.equal(f.coordinator.status(owner.session.id).state, 'cancelling');
  await assert.rejects(owner.run([{ id: 'cancel-race' }]), { code: 'ERR_OHOS_LIFECYCLE_CANCELLED' });
  assert.equal(effects, 0); release.resolve(); await cancellation;
  assert.equal(f.coordinator.status(owner.session.id).blocked, false);
});

test('acknowledging an unknown cannot reopen admission while a durable cancellation is still joining', async t => {
  const reached = Promise.withResolvers(), release = Promise.withResolvers();
  let effects = 0, joined = false;
  const f = await fixture(t, { async onStage(kind) {
    if (kind === 'cancel') { reached.resolve(); await release.promise; }
  } });
  const owner = await f.create();
  const effectPath = join(f.root, 'workspace/cancel-ack-effect');
  f.register('effect', async () => {
    effects++; await fs.appendFile(effectPath, 'forbidden\n');
    return [{ type: 'text', text: 'must not run before cancellation joins' }];
  });
  const cancellation = f.coordinator.cancel(owner.session.id).then(status => { joined = true; return status; });
  let ackError, dispatchError, beforeRelease, finalStatus;
  try {
    await reached.promise;
    assert.equal(f.coordinator.status(owner.session.id).state, 'cancelling');
    try { await f.coordinator.acknowledgeUnknown(owner.session.id); }
    catch (error) { ackError = error; }
    try { await owner.run([{ id: 'after-ack-before-cancel-join' }]); }
    catch (error) { dispatchError = error; }
    beforeRelease = { joined, effects, state: f.coordinator.status(owner.session.id).state,
      ackError: ackError?.code, dispatchError: dispatchError?.code };
    t.diagnostic(JSON.stringify(beforeRelease));
  } finally {
    release.resolve(); finalStatus = await cancellation;
  }
  assert.equal(effects, 0, 'no tool body may start until the durable cancellation has joined');
  assert.equal(beforeRelease.joined, false);
  assert.equal(beforeRelease.state, 'cancelling');
  assert.equal(ackError?.code, 'ERR_OHOS_LIFECYCLE_STILL_RUNNING');
  assert.equal(dispatchError?.code, 'ERR_OHOS_LIFECYCLE_CANCELLED');
  assert.equal(finalStatus.state, 'terminated');
  await assert.rejects(fs.access(effectPath), { code: 'ENOENT' });
  await f.coordinator.acknowledgeUnknown(owner.session.id);
});

test('a prepared checkpoint completing after cancel cannot clear the active cancellation admission gate', async t => {
  const flushing = Promise.withResolvers(), releaseFlush = Promise.withResolvers();
  const cancelling = Promise.withResolvers(), releaseCancel = Promise.withResolvers();
  let firstFlush = true, effects = 0, joined = false, f;
  f = await fixture(t, {
    async flushSession(session) {
      if (firstFlush) { firstFlush = false; flushing.resolve(); await releaseFlush.promise; }
      return f.ctx.sessions.flush(session);
    },
    async onStage(kind) {
      if (kind === 'cancel') { cancelling.resolve(); await releaseCancel.promise; }
    },
  });
  const owner = await f.create();
  f.register('effect', async () => {
    effects++; await fs.appendFile(join(f.root, 'workspace/prepared-after-cancel'), 'forbidden\n');
    return [{ type: 'text', text: 'must not run after cancel admission' }];
  });
  const work = owner.run([{ id: 'prepared-after-cancel' }]).then(
    () => ({ fulfilled: true }), error => ({ fulfilled: false, code: error.code }));
  await flushing.promise;
  const cancellation = f.coordinator.cancel(owner.session.id).then(status => { joined = true; return status; });
  let result;
  try {
    await cancelling.promise;
    releaseFlush.resolve(); result = await work;
    t.diagnostic(JSON.stringify({ joined, effects, result, state: f.coordinator.status(owner.session.id).state }));
    assert.equal(joined, false);
  } finally {
    releaseFlush.resolve(); releaseCancel.resolve(); await work; await cancellation;
  }
  assert.equal(effects, 0, 'an earlier gate admission is not permission to dispatch after cancellation starts');
  assert.deepEqual(result, { fulfilled: false, code: 'ERR_OHOS_LIFECYCLE_CANCELLED' });
  await assert.rejects(fs.access(join(f.root, 'workspace/prepared-after-cancel')), { code: 'ENOENT' });
});

test('legacy private tool outcomes use the official projection before public AgentRegistry cold resume', async t => {
  const { seedRecovery, hash } = await import('./lifecycle-recovery-fixture.mjs');
  const { recoverySessionData } = await import('../../ohos/lifecycle/recovery-format.mjs');
  const cases = [
    ['v3-outcome', { count: 2 }],
    ['v3-committed', { phase: 'committed', count: 2 }],
    ['current-v4', { current: true }],
    ['returned-unknown', { phase: 'returned' }, true],
    ['changed-call-hash', { damage: 'call-hash' }, true],
    ['changed-call-sequence', { damage: 'call-sequence' }, true],
    ['wrong-wrapper-call', { damage: 'wrapper-call' }, true],
    ['declared-v4-wrapper', { damage: 'declared-current-wrapper' }, true],
    ['changed-committed-hash', { phase: 'committed', damage: 'committed-hash' }, true],
    ['changed-committed-sequence', { phase: 'committed', damage: 'committed-sequence' }, true],
    ['missing-committed-copy', { phase: 'committed', damage: 'missing-private-copy' }, true],
    ['changed-committed-copy', { phase: 'committed', damage: 'changed-private-copy' }, true],
  ];
  for (const [name, options, blocked = false] of cases) await t.test(name, async () => {
    const root = await fs.mkdtemp(join(tmpdir(), 'lifecycle-history-'));
    try {
      const seeded = await seedRecovery(root, options);
      if (!options.damage && options.phase !== 'returned') for (const row of seeded.retained) {
        const projected = await recoverySessionData(row.saved, row.identity, row.call);
        assert.deepEqual(projected, row.expected);
        assert.equal(hash(projected), hash(row.expected), 'detached conversion must have the full catalog JSON identity');
        if (options.current) assert.equal(projected, row.saved.sessionData, 'v4 must not be converted again');
      }
      for (let boot = 0; boot < (blocked ? 1 : 2); boot++) {
        const f = await engineFixture({ root });
        try {
          f.register('effect', async () => {
            await fs.appendFile(join(root, 'workspace/effects.txt'), 'REPLAY\n');
            return [{ type: 'text', text: 'must not replay old calls' }];
          });
          const restored = await f.recover(seeded.id, { publicFactory: true });
          assert.equal(restored.publicAgentFactoryResume, true);
          assert.equal(f.ctx.agents.get(seeded.id).constructor.name, 'ReactLoopAgent');
          const results = restored.events.filter(event => event.type === 'tool/result');
          assert.equal(results.length, seeded.calls.length);
          assert.deepEqual(results.map(event => event.sourceEventSeqs), seeded.calls.map(call => [call.seq]));
          assert.equal(await fs.readFile(join(root, 'workspace/effects.txt'), 'utf8'), seeded.effects);
          assert.equal(restored.status.state, blocked ? 'result-unknown' : 'completed');
          if (blocked) await assert.rejects(f.coordinator.gate(seeded.id), { code: 'ERR_OHOS_LIFECYCLE_RESULT_UNKNOWN' });
          else {
            await f.coordinator.gate(seeded.id);
            assert.deepEqual(results.map(event => event.data), seeded.expected.map(event => event.data));
          }
          for (const row of seeded.retained) if (options.damage !== 'missing-private-copy') {
            assert((await fs.readFile(row.path)).equals(row.bytes), 'format projection must not rewrite the old private result');
          }
        } finally { await f.close(); }
      }
    } finally { await fs.rm(root, { recursive: true, force: true }); }
  });
  await t.test('non-text and extension content match the full official catalog without restoring image lifetimes', async () => {
    const root = await fs.mkdtemp(join(tmpdir(), 'lifecycle-history-content-'));
    try {
      const content = [{ type: 'reasoning', text: 'retained reasoning' },
        { type: 'file', attachment: { attachmentId: 'a'.repeat(64), name: 'proof.txt', bytes: 7 } },
        { type: 'image', attachment: { attachmentId: 'b'.repeat(64), mediaType: 'image/png', bytes: 20, width: 1, height: 1 } },
        { type: 'custom-output', detail: { preserved: true } }];
      const seeded = await seedRecovery(root, { content });
      const row = seeded.retained[0], projected = await recoverySessionData(row.saved, row.identity, row.call);
      assert.deepEqual(projected, row.expected); assert.equal(hash(projected), hash(row.expected));
      assert.equal(projected.message.content.at(-1).type, 'plugin:custom-output');
      const f = await engineFixture({ root });
      try {
        const restored = await f.recover(seeded.id, { publicFactory: true });
        assert.equal(restored.status.state, 'result-unknown');
        assert.equal(restored.status.calls[0].reconciliation.basis, 'outcome-with-external-resource-lifetime');
        assert.equal(restored.events.find(event => event.type === 'tool/result').data.error.code, 'TOOL_OUTCOME_UNKNOWN');
        assert((await fs.readFile(row.path)).equals(row.bytes));
      } finally { await f.close(); }
    } finally { await fs.rm(root, { recursive: true, force: true }); }
  });
  await t.test('new scheduler outcomes persist the current Session format explicitly', async () => {
    const root = await fs.mkdtemp(join(tmpdir(), 'lifecycle-current-outcome-'));
    const f = await engineFixture({ root });
    try {
      const owner = await f.create();
      f.register('effect', async () => [{ type: 'text', text: 'current result' }]);
      await owner.run([{ id: 'current-call' }]);
      const row = f.journal.records.find(record => record.body.kind === 'outcome');
      const saved = await f.journal.readResult(row.body.result);
      assert.equal(saved.sessionFormatVersion, owner.session.header.version);
      assert.equal(saved.sessionData.message.role, 'tool');
      assert.equal(f.coordinator.status(owner.session.id).state, 'completed');
    } finally { await f.close(); await fs.rm(root, { recursive: true, force: true }); }
  });
});

test('result HTTP projects verified private outcomes without changing recovery state', async t => {
  const [{ seedRecovery }, { createHostAuthFixture }, { registerLifecycleRoutes }, http] = await Promise.all([
    import('./lifecycle-recovery-fixture.mjs'), import('./host-auth-fixture.mjs'),
    import('../../ohos/lifecycle/index.mjs'), import('node:http'),
  ]);
  const request = (url, headers = {}) => new Promise((resolve, reject) => {
    const req = http.get(url, { headers }, res => {
      const chunks = [];
      res.on('data', chunk => chunks.push(chunk));
      res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, text: Buffer.concat(chunks).toString('utf8') }));
      res.on('error', reject);
    });
    req.on('error', reject);
  });
  const cases = [
    ['current-v4', { current: true }, { resume: true, reads: 0 }],
    ['current-v4-unavailable-session', { current: true }, { unavailable: true, reads: 0 }],
    ['legacy-v3', {}, { resume: true }],
    ['legacy-before-resume', {}, {}],
    ['returned-before-resume', { phase: 'returned' }, { reads: 0 }],
    ['missing-call', { damage: 'call-sequence' }, { error: 'ERR_OHOS_LIFECYCLE_RESULT_CONTEXT' }],
    ['unavailable-session', {}, { unavailable: true, error: 'ERR_OHOS_LIFECYCLE_RESULT_CONTEXT' }],
    ['changed-call-hash', { damage: 'call-hash' }, { error: 'ERR_OHOS_LIFECYCLE_IDENTITY' }],
    ['changed-private-copy', { damage: 'changed-private-copy' }, { error: 'ERR_OHOS_LIFECYCLE_CORRUPT', reads: 0 }],
  ];
  for (const [name, seed, expected] of cases) await t.test(name, async () => {
    const root = await fs.mkdtemp(join(tmpdir(), 'lifecycle-result-http-'));
    let f, host;
    try {
      const seeded = await seedRecovery(root, seed);
      if (expected.unavailable) await fs.rename(join(root, 'sessions'), join(root, 'sessions-unavailable'));
      f = await engineFixture({ root });
      if (expected.unavailable) await assert.rejects(f.readEvents(seeded.id));
      if (expected.resume) await f.recover(seeded.id, { publicFactory: true });
      const beforeStatus = f.coordinator.status(seeded.id);
      const beforeJournal = await fs.readFile(join(root, 'boundary/boundary.jsonl'));
      const beforeEvents = expected.unavailable ? undefined : await f.readEvents(seeded.id);
      const returned = f.journal.records.find(row => row.body.kind === 'returned');
      const originalResult = await f.journal.readResult(returned.body.result);
      const reads = [], readEvents = f.coordinator.readEvents;
      f.coordinator.readEvents = (...args) => { reads.push(args); return readEvents(...args); };
      host = await createHostAuthFixture({ directory: root, prefix: process.env.DSH_LIFECYCLE_TEST_PREFIX,
        registerRoutes(ctx) { registerLifecycleRoutes(ctx, f.coordinator, { status: () => ({}) }); } });
      const url = host.origin + '/dsh-go/v1/lifecycle/result?sessionId=' + encodeURIComponent(seeded.id)
        + '&callSeq=' + beforeStatus.calls[0].callSeq;
      assert.equal((await request(url)).status, 401);
      assert.equal(reads.length, 0, 'authentication rejects before the result service');
      const login = await request(host.entryUrl);
      assert.equal(login.status, 303);
      const cookie = login.headers['set-cookie'].find(value => value.startsWith('dsh-auth-')).split(';')[0];
      const response = await request(url, { cookie }), body = JSON.parse(response.text);
      if (expected.error) {
        assert.equal(response.status, 409); assert.equal(body.error.code, expected.error);
        assert.equal(Object.hasOwn(body, 'sessionData'), false);
      } else {
        assert.equal(response.status, 200);
        assert.deepEqual(body.identity, returned.body.identity);
        assert.deepEqual(body.result, originalResult);
        assert.equal(body.final, seed.phase !== 'returned');
        if (body.final) {
          assert.deepEqual(body.sessionData, seeded.expected[0].data);
          if (expected.resume) assert.deepEqual(body.sessionData,
            beforeEvents.find(row => row.type === 'tool/result').data);
        } else assert.equal(Object.hasOwn(body, 'sessionData'), false);
      }
      assert.equal(reads.length, expected.reads ?? 1);
      if (reads.length) assert.deepEqual(reads[0], [seeded.id, beforeStatus.calls[0].callSeq, 1]);
      assert.deepEqual(f.coordinator.status(seeded.id), beforeStatus);
      assert((await fs.readFile(join(root, 'boundary/boundary.jsonl'))).equals(beforeJournal));
      if (beforeEvents) assert.deepEqual(await f.readEvents(seeded.id), beforeEvents);
      for (const retained of seeded.retained) assert((await fs.readFile(retained.path)).equals(retained.bytes));
      assert.equal(await fs.readFile(join(root, 'workspace/effects.txt'), 'utf8'), seeded.effects);
    } finally {
      await host?.close(); await f?.close(); await fs.rm(root, { recursive: true, force: true });
    }
  });
});
