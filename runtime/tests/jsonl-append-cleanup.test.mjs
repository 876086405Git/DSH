// Actual JSONL live routing; controlled sync and close rejections after real append I/O.
// DSH_PREFIX=/path/to/patched-prefix node --test runtime/tests/jsonl-append-cleanup.test.mjs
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
  const root = await fs.mkdtemp(join(tmpdir(), 'dsh-jsonl-append-cleanup-'));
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
  const header = buildSessionHeader('append-cleanup-fixture', { cwd: root, createdAt: 1797033600000 });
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

function observeAppendCleanup(path, failOnce) {
  const open = fs.open;
  const syncFailure = Object.assign(new Error('controlled append sync EIO after real I/O'), { code: 'EIO' });
  const closeFailure = Object.assign(new Error('controlled append close EIO after real close'), { code: 'EIO' });
  const state = { syncRejected: 0, closeRejected: 0, handles: 0, rollbackOpens: 0, io: [] };
  fs.open = async function (file, flags, ...args) {
    const handle = await open.call(this, file, flags, ...args);
    if (String(file) !== path) return handle;
    if (flags === 'r+') state.rollbackOpens++;
    if (flags !== 'a') return handle;
    const number = ++state.handles;
    const write = handle.writeFile.bind(handle), sync = handle.sync.bind(handle), close = handle.close.bind(handle);
    let wrote = false, synced = false;
    handle.writeFile = async (...writeArgs) => {
      const result = await write(...writeArgs);
      wrote = true;
      state.io.push([number, 'writeFile']);
      return result;
    };
    handle.sync = async (...syncArgs) => {
      const result = await sync(...syncArgs);
      synced = true;
      state.io.push([number, 'sync']);
      if (failOnce && state.syncRejected === 0) {
        assert(wrote);
        state.syncRejected++;
        throw syncFailure;
      }
      return result;
    };
    handle.close = async (...closeArgs) => {
      const result = await close(...closeArgs);
      state.io.push([number, 'close']);
      if (failOnce && state.closeRejected === 0) {
        assert(wrote && synced, 'the first append reached both real I/O operations');
        assert.equal(handle.fd, -1, 'the real descriptor has closed');
        state.closeRejected++;
        throw closeFailure;
      }
      return result;
    };
    return handle;
  };
  syncBuiltinESMExports();
  return {
    syncFailure, closeFailure, state,
    restore() { fs.open = open; syncBuiltinESMExports(); },
  };
}

for (const failOnce of [false, true]) {
  test(failOnce
    ? 'sync and close rejections still roll back before retry and preserve both causes'
    : 'ordinary append and later event remain readable without a rollback', async t => {
    const f = await fixture(t);
    const fault = observeAppendCleanup(f.path, failOnce);
    try {
      const a = user('A: retry this same accepted event.', 'append-a');
      f.session.append('user/message', a, { surfaceOp: 'append' });
      if (failOnce) {
        await assert.rejects(f.ctx.sessions.flush(f.session), error => {
          assert(error instanceof AggregateError);
          assert.deepEqual(error.errors, [fault.syncFailure, fault.closeFailure]);
          return true;
        });
        const failedBytes = await fs.readFile(f.path);
        t.diagnostic(JSON.stringify({ prefixBytes: f.before.length, failedBytes: failedBytes.length, ...fault.state }));
        assert(failedBytes.equals(f.before), 'a close error must not skip restoration of the accepted prefix');
        assert.equal(fault.state.rollbackOpens, 1, 'rollback uses a fresh real descriptor');
      } else assert.equal(await f.ctx.sessions.flush(f.session), true);

      assert.equal(await f.ctx.sessions.flush(f.session), true);
      const rows = (await fs.readFile(f.path, 'utf8')).trimEnd().split('\n').map(JSON.parse);
      assert.deepEqual(rows.filter(row => Number.isInteger(row.seq)).map(row => row.seq), [0, 1, 2, 3, 4, 5, 6, 7]);
      assert.equal(rows.filter(row => row.type === 'user/message' && row.data.id === a.id).length, 1);
      const b = user('B: this later event receives a successful flush.', 'append-b');
      f.session.append('user/message', b, { surfaceOp: 'append' });
      const expected = f.validate();
      assert.equal(await f.ctx.sessions.flush(f.session), true);
      const durableBytes = await fs.readFile(f.path);
      fault.restore();
      await f.close();
      assert((await fs.readFile(f.path)).equals(durableBytes));
      const cold = await f.openContext();
      const read = await cold.sessionData.open(f.header.id, { mode: 'read' });
      try {
        assert.deepEqual(read.snapshotEvents(), expected);
        t.diagnostic(JSON.stringify({ ...fault.state, coldSeq: read.snapshotEvents().map(event => event.seq) }));
      } finally { await read.close(); }
      assert.equal(fault.state.syncRejected, failOnce ? 1 : 0);
      assert.equal(fault.state.closeRejected, failOnce ? 1 : 0);
      // The retry first re-truncates to the boundary the failed writer kept (jsonl-rollback-retry).
      assert.equal(fault.state.rollbackOpens, failOnce ? 2 : 0);
    } finally { fault.restore(); }
  });
}
