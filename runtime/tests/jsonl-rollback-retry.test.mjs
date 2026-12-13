// A failed rollback must be repaired before the live writer retries the same batch.
// DSH_PREFIX=/path/to/patched-prefix node --test runtime/tests/jsonl-rollback-retry.test.mjs
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { syncBuiltinESMExports } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

if (!process.env.DSH_PREFIX) throw Error('Set DSH_PREFIX to a prepared JSONL prefix');
const packages = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
const load = name => import(pathToFileURL(join(packages, name, 'lib/index.js')));
const { Context } = await load('cordis');
const { SessionStore, validateSessionLog } = await load('dsh-session-store');
const { PersistedSessionDataService } = await load('dsh-session-data-persisted');
const { buildSessionHeader, KNOWN_SESSION_EVENT_TYPES } = await load('dsh-session');
const { createSystemMessage, createUserMessage, createAssistantMessage } = await load('dsh-llm');
const { assertReleasedV4Relationships } = await load('dsh-session-format-v3-to-v4');
const Jsonl = await load('dsh-session-persistence-jsonl');

const user = (text, rpcId) => createUserMessage({
  content: [{ type: 'text', text }], source: { kind: 'user', rpcId },
});

async function fixture(t) {
  const root = await fs.mkdtemp(join(tmpdir(), 'dsh-jsonl-rollback-retry-'));
  const previousHome = process.env.DSH_HOME;
  process.env.DSH_HOME = join(root, 'dsh-home');
  await fs.mkdir(process.env.DSH_HOME);
  const contexts = new Set();
  let close = async () => {};
  t.after(async () => {
    try {
      await close();
      for (const ctx of contexts) await ctx.fiber.dispose();
    } finally {
      if (previousHome === undefined) delete process.env.DSH_HOME;
      else process.env.DSH_HOME = previousHome;
      await fs.rm(root, { recursive: true, force: true });
    }
  });
  async function openContext() {
    const ctx = new Context();
    contexts.add(ctx);
    new SessionStore(ctx);
    await ctx.plugin(PersistedSessionDataService).await();
    await Jsonl.apply(ctx, { root: join(root, 'sessions'), compression: 'none', listConcurrency: 1 });
    return ctx;
  }
  const ctx = await openContext();
  const header = buildSessionHeader('rollback-retry-fixture', { cwd: root, createdAt: 1797033600000 });
  const data = await ctx.sessionData.create(header);
  const session = ctx.sessions.prepare(data, { mode: 'create' });
  const detach = ctx.sessions.enter(session);
  ctx.sessions.announce(session);
  let closed = false;
  close = async () => {
    if (closed) return;
    closed = true;
    try { await data.close(); }
    finally { detach(); }
    await ctx.fiber.dispose();
    contexts.delete(ctx);
  };
  session.append('turn/start', { turn: 1 });
  session.append('step/start', { turn: 1, step: 1 });
  session.append('system/message', {
    turn: 1, step: 1, message: createSystemMessage('Synthetic persisted system head.'),
  }, { surfaceOp: 'append' });
  session.append('user/message', user('Stored question.', 'stored-question'), { surfaceOp: 'append' });
  session.append('assistant/message', {
    turn: 1, step: 1,
    message: createAssistantMessage({
      content: [{ type: 'text', text: 'Stored answer.' }],
      source: { provider: 'synthetic-history', model: 'stored-text-only' },
    }),
    stream: [],
  }, { surfaceOp: 'append' });
  session.append('step/end', { turn: 1, step: 1 });
  session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
  const validate = () => {
    const events = session.snapshotEvents();
    validateSessionLog(header, events, 0, 'shared-frozen', ctx.sessions.messageProjections);
    assertReleasedV4Relationships({ header, events, inheritedEventCount: 0 }, KNOWN_SESSION_EVENT_TYPES);
    return events;
  };
  validate();
  assert.equal(await ctx.sessions.flush(session), true);
  const path = ctx.sessionPersistence.locate(header).path;
  const before = await fs.readFile(path);
  assert(before.length > 0, 'fault starts only after the real prefix has materialized');
  return { ctx, session, header, path, before, close, openContext, validate };
}

function observeAppendRollback(path, failOnce) {
  const open = fs.open;
  const syncFailure = Object.assign(new Error('controlled append sync EIO after real sync'), { code: 'EIO' });
  const rollbackFailure = Object.assign(new Error('controlled rollback truncate EIO before truncation'), { code: 'EIO' });
  const state = { syncRejected: 0, rollbackRejected: 0, appendHandles: 0, rollbackHandles: 0, io: [] };
  fs.open = async function (file, flags, ...args) {
    const handle = await open.call(this, file, flags, ...args);
    if (String(file) !== path) return handle;
    if (flags === 'r+') {
      state.rollbackHandles++;
      const truncate = handle.truncate.bind(handle);
      handle.truncate = async (...values) => {
        state.io.push('rollback:truncate');
        if (failOnce && state.rollbackRejected === 0) {
          state.rollbackRejected++;
          throw rollbackFailure;
        }
        return truncate(...values);
      };
    }
    if (flags !== 'a') return handle;
    const number = ++state.appendHandles;
    const write = handle.writeFile.bind(handle), sync = handle.sync.bind(handle);
    let wrote = false;
    handle.writeFile = async (...values) => {
      const result = await write(...values);
      wrote = true;
      state.io.push(`append${number}:write`);
      return result;
    };
    handle.sync = async (...values) => {
      const result = await sync(...values);
      state.io.push(`append${number}:sync`);
      if (failOnce && state.syncRejected === 0) {
        assert(wrote);
        state.syncRejected++;
        throw syncFailure;
      }
      return result;
    };
    return handle;
  };
  syncBuiltinESMExports();
  return { state, syncFailure, rollbackFailure,
    restore() { fs.open = open; syncBuiltinESMExports(); },
  };
}

for (const failOnce of [false, true]) test(failOnce
  ? 'a rejected rollback is repaired before retry so later acknowledged events survive a cold read'
  : 'ordinary appends remain readable without a rollback', async t => {
  const f = await fixture(t);
  const fault = observeAppendRollback(f.path, failOnce);
  const measured = { prefixBytes: f.before.length };
  try {
    const a = user('A: retry this same accepted event.', 'retry-a');
    f.session.append('user/message', a, { surfaceOp: 'append' });
    if (failOnce) {
      await assert.rejects(f.ctx.sessions.flush(f.session), error => {
        assert(error instanceof AggregateError);
        assert.strictEqual(error.errors[0], fault.syncFailure);
        assert.strictEqual(error.errors[1], fault.rollbackFailure);
        return true;
      });
      const failed = await fs.readFile(f.path);
      measured.failedBytes = failed.length;
      assert(failed.length > f.before.length, 'the rejected rollback deliberately leaves the uncertain append');
      assert(failed.subarray(0, f.before.length).equals(f.before), 'earlier acknowledged bytes remain unchanged');
    } else assert.equal(await f.ctx.sessions.flush(f.session), true);

    measured.retryAcknowledged = await f.ctx.sessions.flush(f.session);
    const b = user('B: this later event receives a successful flush.', 'retry-b');
    f.session.append('user/message', b, { surfaceOp: 'append' });
    const expected = f.validate();
    measured.laterAcknowledged = await f.ctx.sessions.flush(f.session);
    const durable = await fs.readFile(f.path);
    const rows = durable.toString('utf8').trimEnd().split('\n').map(JSON.parse);
    measured.physicalSeq = rows.filter(row => Number.isInteger(row.seq)).map(row => row.seq);
    measured.copiesOfA = rows.filter(row => row.type === 'user/message' && row.data.id === a.id).length;
    fault.restore();
    await f.close();
    const cold = await f.openContext();
    let read, coldEvents;
    try {
      read = await cold.sessionData.open(f.header.id, { mode: 'read' });
      coldEvents = read.snapshotEvents();
      measured.coldSeq = coldEvents.map(event => event.seq);
    } catch (error) {
      measured.coldError = String(error);
    } finally { await read?.close(); }
    t.diagnostic(JSON.stringify({ ...measured, ...fault.state }));
    assert.equal(measured.retryAcknowledged, true);
    assert.equal(measured.laterAcknowledged, true);
    assert.deepEqual(measured.physicalSeq, expected.map(event => event.seq));
    assert.equal(measured.copiesOfA, 1);
    assert.deepEqual(coldEvents, expected);
    assert.equal(fault.state.syncRejected, failOnce ? 1 : 0);
    assert.equal(fault.state.rollbackRejected, failOnce ? 1 : 0);
  } finally { fault.restore(); }
});
