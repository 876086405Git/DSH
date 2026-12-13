import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { setImmediate } from 'node:timers/promises';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
const options = { skip: !prefix && 'requires a prepared DSH_TEST_PREFIX or DSH_PREFIX' };

async function fixture(t) {
  const load = name => import(pathToFileURL(join(resolve(prefix), 'node_modules/@deepseek-ai', name, 'lib/index.js')));
  const [{ Context }, { SessionStore }, { PersistedSessionDataService },
    { SessionProjectionRegistry }, { SqliteSessionQueryEngine }, { createUserMessage }, jsonl] = await Promise.all([
    'cordis', 'dsh-session-store', 'dsh-session-data-persisted', 'dsh-session-projection',
    'dsh-session-query-sqlite', 'dsh-llm', 'dsh-session-persistence-jsonl',
  ].map(load));
  const ctx = new Context();
  const root = await mkdtemp(join(tmpdir(), 'live-search-documents-'));
  t.after(async () => { await ctx.fiber.dispose(); await rm(root, { recursive: true, force: true }); });
  await ctx.plugin(SessionStore);
  await ctx.plugin(PersistedSessionDataService).await();
  await ctx.plugin(SessionProjectionRegistry).await();
  await ctx.plugin(SqliteSessionQueryEngine, { path: ':memory:', openAt: 'first-search' });
  function append(session, text, intent = { surfaceOp: 'append' }) {
    return session.append('user/message', createUserMessage({
      content: [{ type: 'text', text }],
      source: { kind: 'user', rpcId: `${session.id}-${session.seq}` },
    }), intent);
  }
  async function create(id, texts) {
    const data = await ctx.sessionData.create(id, { cwd: '/own-search-workspace' });
    const session = ctx.sessions.prepare(data, { mode: 'create' });
    const detach = ctx.sessions.enter(session);
    ctx.sessions.announce(session);
    for (const text of texts) append(session, text);
    return { session, data, detach };
  }
  async function mount() {
    const fiber = ctx.plugin(jsonl, { root, compression: 'none' });
    await fiber.await();
    return fiber;
  }
  return { ctx, create, append, mount };
}

// Count only iteration over this real immutable source array. SQL results,
// cloned arrays, and unrelated sessions are outside the measured work.
async function traversal(session, operation, fault) {
  const events = session.snapshotEvents();
  const entries = Array.prototype.entries;
  const iterator = Array.prototype[Symbol.iterator];
  const counts = { surface: 0, semantic: 0 };
  function counted(source, key) {
    return {
      next() {
        if (key === 'surface' && fault !== undefined) throw fault;
        const next = source.next();
        if (!next.done) counts[key]++;
        return next;
      },
      [Symbol.iterator]() { return this; },
    };
  }
  Array.prototype.entries = function (...args) {
    const source = Reflect.apply(entries, this, args);
    return this === events ? counted(source, 'surface') : source;
  };
  Array.prototype[Symbol.iterator] = function (...args) {
    const source = Reflect.apply(iterator, this, args);
    return this === events ? counted(source, 'semantic') : source;
  };
  try { return { result: await operation(), counts }; }
  finally {
    Array.prototype.entries = entries;
    Array.prototype[Symbol.iterator] = iterator;
  }
}

test('unchanged live search skips both source passes; append still rebuilds and invalidates its cursor', options, async t => {
  const f = await fixture(t);
  const { session } = await f.create('warm-documents', Array.from({ length: 64 }, (_, i) => `needle ${i}`));
  const events = session.snapshotEvents();
  assert.equal(session.snapshotEvents(), events);
  assert(Object.isFrozen(events) && Object.isFrozen(events[0]) && Object.isFrozen(events[0].data));
  const search = () => f.ctx.sessionQuery.searchSessions({ query: 'needle' });
  const first = await traversal(session, search);
  const warm = await traversal(session, search);
  assert.deepEqual(warm.result, first.result);
  const page = await f.ctx.sessionQuery.searchEvents({ sessionId: session.id, query: 'needle', limit: 1 });
  assert.ok(page.nextCursor);
  f.append(session, 'appendword needle');
  assert.notEqual(session.snapshotEvents(), events);
  const appended = await traversal(session, () => f.ctx.sessionQuery.searchSessions({ query: 'appendword' }));
  assert.equal(appended.result.items[0].header.id, session.id);
  assert.equal(appended.result.items[0].bestMatch.seq, 64);
  await assert.rejects(f.ctx.sessionQuery.searchEvents({ sessionId: session.id, query: 'needle', limit: 1, cursor: page.nextCursor }),
    error => error.code === 'SESSION_QUERY_STALE_CURSOR');
  t.diagnostic(JSON.stringify({ first: first.counts, warm: warm.counts, append: appended.counts }));
  assert.deepEqual(first.counts, { surface: 64, semantic: 64 });
  assert.deepEqual(appended.counts, { surface: 65, semantic: 65 });
  assert.deepEqual(warm.counts, { surface: 0, semantic: 0 });
});

test('a different Session with the same id builds its own documents and cannot keep old text', options, async t => {
  const f = await fixture(t);
  const old = await f.create('same-id', ['oldtoken']);
  assert.equal((await f.ctx.sessionQuery.searchSessions({ query: 'oldtoken' })).items.length, 1);
  const oldEvents = old.session.snapshotEvents();
  old.detach();
  const next = await f.create('same-id', ['newtoken']);
  assert.notEqual(next.session, old.session);
  assert.notEqual(next.session.snapshotEvents(), oldEvents);
  const fresh = await traversal(next.session, () => f.ctx.sessionQuery.searchSessions({ query: 'newtoken' }));
  assert.equal(fresh.result.items.length, 1);
  assert.deepEqual(fresh.counts, { surface: 1, semantic: 1 });
  assert.equal((await f.ctx.sessionQuery.searchSessions({ query: 'oldtoken' })).items.length, 0);
  const warm = await traversal(next.session, () => f.ctx.sessionQuery.searchSessions({ query: 'newtoken' }));
  assert.deepEqual(warm.result, fresh.result);
  assert.deepEqual(warm.counts, { surface: 0, semantic: 0 });
});

test('unchanged documents retain current and shadowed message classification', options, async t => {
  const f = await fixture(t);
  const { session } = await f.create('surface', ['historicaltoken 中文🙂', 'retainedtoken']);
  f.append(session, 'currenttoken 中文🙂', {
    surfaceOp: { op: 'replace', startSeq: 0, endSeq: 0 }, sourceEventSeqs: [0],
  });
  const search = (query, surface) => f.ctx.sessionQuery.searchEvents({
    sessionId: session.id, query, filters: [{ kind: 'surface', values: [surface] }],
  });
  const current = await search('currenttoken', 'current');
  assert.deepEqual(current.items.map(hit => [hit.seq, hit.surface]), [[2, 'current']]);
  assert.equal((await search('historicaltoken', 'current')).items.length, 0);
  assert.deepEqual((await search('historicaltoken', 'shadowed')).items.map(hit => [hit.seq, hit.surface]), [[0, 'shadowed']]);
  assert.equal((await search('retainedtoken', 'current')).items.length, 1);
  assert.deepEqual(await search('currenttoken', 'current'), current);
});

test('unchanged live snapshots rebuild on persistence availability changes and keep live precedence', options, async t => {
  const f = await fixture(t);
  const { session, detach } = await f.create('live-over-durable', ['historicaltoken']);
  const durablePrefix = session.snapshotEvents();
  f.append(session, 'currenttoken', {
    surfaceOp: { op: 'replace', startSeq: 0, endSeq: 0 }, sourceEventSeqs: [0],
  });
  const events = session.snapshotEvents();
  const request = query => ({ query, eventFilters: [{ kind: 'surface', values: ['current'] }] });
  const search = () => f.ctx.sessionQuery.searchSessions(request('currenttoken'));
  assert.equal((await search()).items[0].persisted, false);
  let persistence = await f.mount();
  const writer = await f.ctx.sessionPersistence.create(session.header);
  try { await writer.append(durablePrefix); await writer.flush(); } finally { await writer.close(); }
  const mounted = await traversal(session, search);
  assert.deepEqual(mounted.counts, { surface: 2, semantic: 2 });
  assert.deepEqual(mounted.result.items.map(hit => [hit.live, hit.persisted]), [[true, true]]);
  assert.equal((await f.ctx.sessionQuery.searchSessions(request('historicaltoken'))).items.length, 0);
  await persistence.dispose();
  const unmounted = await traversal(session, search);
  assert.deepEqual(unmounted.counts, { surface: 2, semantic: 2 });
  assert.deepEqual(unmounted.result.items.map(hit => [hit.live, hit.persisted]), [[true, false]]);
  assert.equal(session.snapshotEvents(), events, 'availability changed without an append');
  persistence = await f.mount();
  assert.equal((await search()).items[0].persisted, true);
  detach();
  const cold = await f.ctx.sessionQuery.searchSessions(request('historicaltoken'));
  assert.deepEqual(cold.items.map(hit => [hit.live, hit.persisted]), [[false, true]]);
  assert.equal((await search()).items.length, 0);
});

test('document fold failures retain their original cause before a write transaction and remain retryable', options, async t => {
  const f = await fixture(t);
  await f.ctx.sessionQuery.searchSessions({ query: 'empty' });
  const { session } = await f.create('fold-failure', ['needle']);
  const db = f.ctx.sessionQuery._db;
  const exec = db.exec.bind(db);
  const writes = [];
  const spy = t.mock.method(db, 'exec', function (sql) {
    if (/^(BEGIN|COMMIT|ROLLBACK)/u.test(sql)) writes.push(sql);
    return exec(sql);
  });
  const fault = new Error('injected document-fold failure');
  const search = () => f.ctx.sessionQuery.searchSessions({ query: 'needle' });
  for (let attempt = 0; attempt < 2; attempt++) {
    await traversal(session, () => assert.rejects(search(), error =>
      error.code === 'SESSION_QUERY_INVALID_SURFACE' && error.cause === fault), fault);
    assert.deepEqual(writes, [], 'source construction fails before BEGIN, with no rollback wrapper');
  }
  const recovered = await search();
  assert.equal(recovered.items.length, 1);
  assert.deepEqual(writes, ['BEGIN IMMEDIATE', 'COMMIT']);
  writes.length = 0;
  f.append(session, 'appendword needle');
  await traversal(session, () => assert.rejects(search(), error =>
    error.code === 'SESSION_QUERY_INVALID_SURFACE' && error.cause === fault), fault);
  assert.deepEqual(writes, []);
  assert.equal((await f.ctx.sessionQuery.searchSessions({ query: 'appendword' })).items.length, 1);
  spy.mock.restore();
});

test('warm search still waits for the real deletion mutation owner and keeps cancellation isolated', options, async t => {
  const f = await fixture(t);
  const { session } = await f.create('fenced', ['needle']);
  await f.mount();
  const first = await f.ctx.sessionQuery.searchSessions({ query: 'needle' });
  const seam = f.ctx.sessionPersistence.dshGoDeletion;
  assert.equal(typeof seam.withMutation, 'function');
  const mutation = seam.withMutation.bind(seam);
  const held = Promise.withResolvers(), release = Promise.withResolvers(), queued = Promise.withResolvers();
  const owner = mutation(async () => { held.resolve(); await release.promise; });
  await held.promise;
  const spy = t.mock.method(seam, 'withMutation', function (...args) {
    queued.resolve();
    return mutation(...args);
  });
  const controller = new AbortController();
  const reason = new Error('this caller stopped');
  let settled = false;
  const operation = traversal(session, async () => {
    const pending = f.ctx.sessionQuery.searchSessions({ query: 'needle' }, { signal: controller.signal });
    pending.then(() => { settled = true; }, () => { settled = true; });
    const rejected = assert.rejects(pending, error => error.code === 'SESSION_QUERY_ABORTED');
    await queued.promise;
    await setImmediate();
    assert.equal(settled, false, 'the warm path cannot pass a held deletion mutation fence');
    controller.abort(reason);
    release.resolve();
    await rejected;
  });
  try {
    assert.deepEqual((await operation).counts, { surface: 0, semantic: 0 });
    assert.equal(controller.signal.reason, reason);
  } finally {
    release.resolve();
    await owner;
    spy.mock.restore();
  }
  const stopped = new AbortController();
  stopped.abort(reason);
  await assert.rejects(f.ctx.sessionQuery.searchSessions({ query: 'needle' }, { signal: stopped.signal }),
    error => error.code === 'SESSION_QUERY_ABORTED');
  assert.deepEqual(await f.ctx.sessionQuery.searchSessions({ query: 'needle' }), first);
});
