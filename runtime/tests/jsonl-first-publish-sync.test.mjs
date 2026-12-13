// Actual JSONL first publication and live-session flush; one controlled directory-sync rejection.
// DSH_PREFIX=/path/to/prepared-prefix node --test runtime/tests/jsonl-first-publish-sync.test.mjs
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import fs from 'node:fs/promises';
import { syncBuiltinESMExports } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

if (!process.env.DSH_PREFIX) throw Error('Set DSH_PREFIX to a prepared JSONL prefix');
const packages = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
const load = name => import(pathToFileURL(join(packages, name, 'lib/index.js')));
const { Context } = await load('cordis');
const { SessionStore, validateSessionLog } = await load('dsh-session-store');
const { PersistedSessionDataService } = await load('dsh-session-data-persisted');
const { buildSessionHeader, KNOWN_SESSION_EVENT_TYPES } = await load('dsh-session');
// Message constructors only: no adapter, model, AgentLoop, or Host is mounted.
const { createSystemMessage, createUserMessage, createAssistantMessage } = await load('dsh-llm');
const { assertReleasedV4Relationships } = await load('dsh-session-format-v3-to-v4');
const Jsonl = await load('dsh-session-persistence-jsonl');

const describeError = error => error === undefined ? null : ({ name: error.name, code: error.code, message: error.message });
const collisionMessage = id => `refusing to materialize "${id}": a log already exists on disk (open it instead)`;
const isKnownRetryRefusal = (error, id) => error instanceof Error && error.message === collisionMessage(id);

async function inspectFile(path) {
  let bytes;
  try { bytes = await fs.readFile(path); }
  catch (error) { if (error.code === 'ENOENT') return { exists: false }; throw error; }
  const rows = bytes.toString('utf8').trimEnd().split('\n').map(JSON.parse);
  return {
    exists: true, bytes: bytes.length, sha256: createHash('sha256').update(bytes).digest('hex'),
    seq: rows.filter(row => Number.isInteger(row.seq)).map(row => row.seq),
  };
}

async function fixture(t) {
  const root = await fs.mkdtemp(join(tmpdir(), 'dsh-first-publish-sync-'));
  const previousHome = process.env.DSH_HOME;
  process.env.DSH_HOME = join(root, 'dsh-home');
  await fs.mkdir(process.env.DSH_HOME);
  const contexts = new Set();
  let close = async () => {};
  let expectedCloseRefusal;
  t.after(async () => {
    const errors = [];
    try {
      try { await close(); }
      catch (error) {
        // The baseline's failed retry makes close repeat the same refused first write.
        // Only this already-observed rejection is contained; successful runs swallow none.
        if (expectedCloseRefusal && isKnownRetryRefusal(error, expectedCloseRefusal.id)) {
          t.diagnostic(`known failed-retry cleanup: ${error.message}`);
        } else errors.push(error);
      }
      for (const ctx of contexts) {
        try { await ctx.fiber.dispose(); } catch (error) { errors.push(error); }
      }
    } finally {
      if (previousHome === undefined) delete process.env.DSH_HOME;
      else process.env.DSH_HOME = previousHome;
      try { await fs.rm(root, { recursive: true, force: true }); } catch (error) { errors.push(error); }
    }
    if (errors.length) throw new AggregateError(errors, 'first-publication fixture cleanup failed');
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
  const header = buildSessionHeader('first-publish-sync-fixture', { cwd: root, createdAt: 1797033600000 });
  const data = await ctx.sessionData.create(header);
  const session = ctx.sessions.prepare(data, { mode: 'create' });
  const detach = ctx.sessions.enter(session);
  ctx.sessions.announce(session);
  let closed = false;
  close = async () => {
    if (closed) return;
    closed = true;
    try { await data.close(); } finally { detach(); }
    await ctx.fiber.dispose();
    contexts.delete(ctx);
  };
  const path = ctx.sessionPersistence.locate(header).path;
  assert.deepEqual(await inspectFile(path), { exists: false }, 'fixture must not pre-materialize the log');
  const writer = ctx.sessionPersistence.tracker.writers.get(header.id);
  const state = () => ({
    materialized: writer.state.materialized, cursor: writer.state.cursor,
    buffered: writer.buffered.length, drainPaused: writer.drainPaused, hasLease: writer.lease !== undefined,
  });
  function populate() {
    session.append('turn/start', { turn: 1 });
    session.append('step/start', { turn: 1, step: 1 });
    session.append('system/message', {
      turn: 1, step: 1, message: createSystemMessage('Synthetic persisted system head.'),
    }, { surfaceOp: 'append' });
    session.append('user/message', createUserMessage({
      content: [{ type: 'text', text: 'First durable question.' }], source: { kind: 'user', rpcId: 'first-publish-question' },
    }), { surfaceOp: 'append' });
    session.append('assistant/message', {
      turn: 1, step: 1,
      message: createAssistantMessage({
        content: [{ type: 'text', text: 'Stored answer.' }],
        source: { provider: 'synthetic-history', model: 'stored-text-only' },
      }), stream: [],
    }, { surfaceOp: 'append' });
    session.append('step/end', { turn: 1, step: 1 });
    session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
    const expected = session.snapshotEvents();
    validateSessionLog(header, expected, 0, 'shared-frozen', ctx.sessions.messageProjections);
    assertReleasedV4Relationships({ header, events: expected, inheritedEventCount: 0 }, KNOWN_SESSION_EVENT_TYPES);
    return expected;
  }
  return {
    ctx, session, header, path, writer, state, populate, close, openContext,
    containKnownRetryCleanup(error) {
      if (isKnownRetryRefusal(error, header.id)) expectedCloseRefusal = { id: header.id };
    },
  };
}

function observeFinalDirectorySync(finalPath, failOnce) {
  const originalOpen = fs.open;
  const failure = Object.assign(new Error('controlled first-publish directory sync EIO after real publication and sync'), { code: 'EIO' });
  const state = { injected: 0, publishedSyncs: 0, realSyncs: 0, closed: 0, publication: null };
  fs.open = async function (file, flags, ...args) {
    const handle = await originalOpen.call(this, file, flags, ...args);
    if (String(file) !== dirname(finalPath) || flags !== 'r') return handle;
    const sync = handle.sync.bind(handle), close = handle.close.bind(handle);
    let publishedSync = false;
    handle.sync = async (...syncArgs) => {
      const publication = await inspectFile(finalPath);
      if (!publication.exists) return sync(...syncArgs);
      publishedSync = true;
      state.publishedSyncs++;
      const result = await sync(...syncArgs);
      state.realSyncs++;
      state.publication = publication;
      if (failOnce && state.injected === 0) { state.injected++; throw failure; }
      return result;
    };
    handle.close = async (...closeArgs) => {
      const result = await close(...closeArgs);
      if (publishedSync) state.closed++;
      return result;
    };
    return handle;
  };
  syncBuiltinESMExports();
  return { failure, state, restore() { fs.open = originalOpen; syncBuiltinESMExports(); } };
}

for (const failOnce of [false, true]) {
  test(failOnce
    ? 'a published first-write directory-sync rejection can be retried by the same live owner'
    : 'ordinary first publication and repeated flush survive a cold read',
  { skip: process.platform === 'win32' ? 'POSIX directory-sync publication path' : false }, async t => {
    const f = await fixture(t);
    const fault = observeFinalDirectorySync(f.path, failOnce);
    try {
      const expected = f.populate();
      assert.equal(f.state().materialized, false);
      if (failOnce) {
        let firstError;
        try { await f.ctx.sessions.flush(f.session); } catch (error) { firstError = error; }
        t.diagnostic(JSON.stringify({ phase: 'first-rejection', sameError: firstError === fault.failure,
          error: describeError(firstError), fault: fault.state, owner: f.state(), file: await inspectFile(f.path) }));
        assert.equal(firstError, fault.failure, 'the original controlled directory-sync failure remains observable');
      } else assert.equal(await f.ctx.sessions.flush(f.session), true);
      assert.equal(fault.state.injected, failOnce ? 1 : 0);
      assert.equal(fault.state.publishedSyncs, 1);
      assert.equal(fault.state.realSyncs, 1);
      assert.equal(fault.state.closed, 1, 'the real directory descriptor closes after sync');
      assert.deepEqual(fault.state.publication.seq, expected.map(event => event.seq));
      fault.restore();

      let retry, retryError;
      try { retry = await f.ctx.sessions.flush(f.session); } catch (error) { retryError = error; }
      t.diagnostic(JSON.stringify({ phase: 'same-owner-flush', error: describeError(retryError),
        owner: f.state(), file: await inspectFile(f.path) }));
      if (retryError) f.containKnownRetryCleanup(retryError);
      assert.ifError(retryError);
      assert.equal(retry, true);
      assert.equal(f.ctx.sessionPersistence.tracker.writers.get(f.header.id), f.writer, 'retry keeps the same owner');
      const durable = await inspectFile(f.path);
      await f.close();
      assert.deepEqual(await inspectFile(f.path), durable, 'successful close leaves the artifact intact');
      const cold = await f.openContext();
      const read = await cold.sessionData.open(f.header.id, { mode: 'read' });
      try {
        const recovered = read.snapshotEvents();
        assert.deepEqual(recovered, expected);
        t.diagnostic(JSON.stringify({ phase: 'cold-read', injected: fault.state.injected, seq: recovered.map(event => event.seq) }));
      } finally { await read.close(); }
    } finally { fault.restore(); }
  });
}
