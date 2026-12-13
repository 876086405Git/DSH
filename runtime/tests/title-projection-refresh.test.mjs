// Run against an isolated published runtime with DSH_PREFIX; no live API or model provider needed.
import assert from 'node:assert/strict';
import test from 'node:test';
import { readFile, writeFile, rm, readdir, stat } from 'node:fs/promises';
import { fixture, gate, titleOf } from './fixtures/title-projection-runtime.mjs';

test('a reader opened before an external checkpoint sees its title and blank metadata', async t => {
  const f = await fixture(t), reader = await f.open(), writer = await f.open();
  const { agent } = await writer.create();
  await writer.title(agent.session, 'created after reader');
  const observe = t.mock.method(reader.ctx.sessionQuery, 'observeSession');
  const rows = await reader.list.list();
  assert.equal(rows.length, 1);
  assert.equal(titleOf(rows[0]), 'created after reader');
  assert.equal(rows[0].blank, true);
  assert.equal(observe.mock.callCount(), 0, 'a valid checkpoint needs no log observation');
  assert.equal(reader.ctx.sessions.get(f.id), undefined, 'listing must not attach a session');
});

test('an external atomic checkpoint replacement refreshes an already loaded title', async t => {
  const f = await fixture(t), writer = await f.open();
  const { agent } = await writer.create();
  await writer.title(agent.session, 'first title');
  const reader = await f.open();
  const observe = t.mock.method(reader.ctx.sessionQuery, 'observeSession');
  assert.equal(titleOf((await reader.list.list())[0]), 'first title');
  await writer.title(agent.session, 'second title');
  assert.equal(titleOf((await reader.list.list())[0]), 'second title');
  assert.equal(observe.mock.callCount(), 0);
});

test('missing or malformed cache uses read-only log observations and revision reuse', async t => {
  const f = await fixture(t), writer = await f.open();
  const { agent } = await writer.create();
  await writer.title(agent.session, 'initial cached title');
  const reader = await f.open();
  const file = f.cacheFile(f.id);
  await rm(file);
  await writer.title(agent.session, 'log-only title', { checkpoint: false });
  let observed = 0, disposed = 0;
  const observe = reader.ctx.sessionQuery.observeSession.bind(reader.ctx.sessionQuery);
  t.mock.method(reader.ctx.sessionQuery, 'observeSession', async (...args) => {
    observed++;
    const lease = await observe(...args), dispose = lease[Symbol.dispose].bind(lease);
    lease[Symbol.dispose] = () => { disposed++; dispose(); };
    return lease;
  });
  assert.equal(titleOf((await reader.list.list())[0]), 'log-only title');
  assert.equal(titleOf((await reader.list.list())[0]), 'log-only title');
  assert.equal(observed, 1); assert.equal(disposed, 1);
  await assert.rejects(readFile(file), { code: 'ENOENT' });
  await writeFile(file, '{broken');
  const brokenStat = await stat(file, { bigint: true });
  const beforeNames = await readdir(file.slice(0, file.lastIndexOf('/')));
  await writer.title(agent.session, 'new log revision', { checkpoint: false });
  assert.equal(titleOf((await reader.list.list())[0]), 'new log revision');
  assert.equal(observed, 2); assert.equal(disposed, 2);
  assert.equal(await readFile(file, 'utf8'), '{broken');
  assert.equal((await stat(file, { bigint: true })).mtimeNs, brokenStat.mtimeNs);
  assert.deepEqual(await readdir(file.slice(0, file.lastIndexOf('/'))), beforeNames,
    'read-only fallback must not create quarantines or replacement records');
  assert.equal(reader.ctx.sessions.get(f.id), undefined);
});

test('deletion between the corpus read and fallback observation produces no stale row', async t => {
  const f = await fixture(t), writer = await f.open();
  const owner = await writer.create();
  await writer.title(owner.agent.session, 'remove me');
  await owner.dispose();
  const staleCheckpoint = await readFile(f.cacheFile(f.id));
  const reader = await f.open(), listed = gate(), proceed = gate();
  const original = reader.ctx.sessionQuery.listSessions.bind(reader.ctx.sessionQuery);
  t.mock.method(reader.ctx.sessionQuery, 'listSessions', async (...args) => {
    const result = await original(...args); listed.release(); await proceed.promise; return result;
  });
  const result = reader.list.list(); await listed.promise;
  await writer.ctx.sessionPersistence.dshGoDeletion.delete(f.id, {
    cleanup: id => writer.ctx.sessionProjectionCache.dshGoForget(id),
  });
  proceed.release();
  assert.deepEqual(await result, []);
  // An external old record may reappear; refresh cannot bypass the existing tombstone guards.
  await writeFile(f.cacheFile(f.id), staleCheckpoint);
  await reader.ctx.sessionProjectionCache.refresh(f.id);
  assert.equal(reader.ctx.sessionProjectionCache.checkpointRowsForHeader(owner.agent.session.header), undefined);
  const { record } = JSON.parse(staleCheckpoint);
  assert.equal(reader.ctx.sessionProjectionCache.recordFor(f.id, record.identity), undefined);
  await reader.ctx.sessionProjectionCache.put(f.id, record.identity, record.rows);
  assert.deepEqual(await readFile(f.cacheFile(f.id)), staleCheckpoint, 'guarded cache writes stay inert');
  assert.deepEqual(await reader.list.list(), []);
});

test('a session made live while cold refresh waits uses its live projection', async t => {
  const f = await fixture(t), writer = await f.open();
  const owner = await writer.create();
  await writer.title(owner.agent.session, 'old checkpoint');
  await owner.dispose();
  const reader = await f.open(), entered = gate(), proceed = gate();
  const refresh = reader.ctx.sessionProjectionCache.refresh?.bind(reader.ctx.sessionProjectionCache);
  assert.ok(refresh, 'cache refresh is available');
  t.mock.method(reader.ctx.sessionProjectionCache, 'refresh', async (...args) => {
    entered.release(); await proceed.promise; return refresh(...args);
  });
  const result = reader.list.list(); await entered.promise;
  const resumed = await reader.resume();
  await reader.title(resumed.agent.session, 'attached during list', { checkpoint: false });
  proceed.release();
  const [row] = await result;
  assert.equal(titleOf(row), 'attached during list');
  assert.equal(row.agentAvailable, true);
});

test('aborting during cold refresh propagates cancellation before any fallback read', async t => {
  const f = await fixture(t), reader = await f.open(), writer = await f.open();
  const { agent } = await writer.create(); await writer.title(agent.session, 'cancellable');
  const entered = gate(), proceed = gate(), abort = new AbortController();
  const refresh = reader.ctx.sessionProjectionCache.refresh?.bind(reader.ctx.sessionProjectionCache);
  assert.ok(refresh, 'cache refresh is available');
  t.mock.method(reader.ctx.sessionProjectionCache, 'refresh', async (...args) => {
    entered.release(); await proceed.promise; return refresh(...args);
  });
  let observations = 0;
  const observe = reader.ctx.sessionQuery.observeSession.bind(reader.ctx.sessionQuery);
  t.mock.method(reader.ctx.sessionQuery, 'observeSession', (...args) => { observations++; return observe(...args); });
  const result = reader.list.list(abort.signal); await entered.promise;
  abort.abort(new Error('cancelled list')); proceed.release();
  await assert.rejects(result, /cancelled list/);
  assert.equal(observations, 0);
});

test('an older overlapping list cannot restore a hint evicted by the newer visible set', async t => {
  const f = await fixture(t), writer = await f.open(), reader = await f.open();
  const otherId = f.id + '-other';
  for (const id of [f.id, otherId]) {
    const { agent } = await writer.create(id);
    await writer.title(agent.session, id, { checkpoint: false });
  }
  await writer.close();
  for (const id of [f.id, otherId]) await rm(f.cacheFile(id), { force: true });
  let includeOther = false;
  const listSessions = reader.ctx.sessionQuery.listSessions.bind(reader.ctx.sessionQuery);
  t.mock.method(reader.ctx.sessionQuery, 'listSessions', async (...args) => {
    const records = await listSessions(...args);
    return includeOther ? records : records.filter(record => record.header.id === f.id);
  });
  const entered = gate(), proceed = gate();
  const observe = reader.ctx.sessionQuery.observeSession.bind(reader.ctx.sessionQuery);
  let observations = 0, disposed = 0;
  t.mock.method(reader.ctx.sessionQuery, 'observeSession', async (...args) => {
    const lease = await observe(...args);
    if (args[0] !== otherId) return lease;
    observations++;
    const dispose = lease[Symbol.dispose].bind(lease);
    lease[Symbol.dispose] = () => { disposed++; dispose(); };
    if (observations === 1) { entered.release(); await proceed.promise; }
    return lease;
  });
  assert.deepEqual((await reader.list.list()).map(row => row.sessionId), [f.id]);
  includeOther = true;
  const older = reader.list.list();
  try {
    await Promise.race([entered.promise, older.then(() => { throw new Error('list bypassed the delayed observation'); })]);
    includeOther = false;
    assert.deepEqual((await reader.list.list()).map(row => row.sessionId), [f.id]);
    proceed.release();
    assert.deepEqual((await older).map(row => row.sessionId).sort(), [f.id, otherId].sort());
    assert.equal(observations, 1);
    assert.equal(disposed, 1);
    includeOther = true;
    const rows = await reader.list.list();
    assert.equal(titleOf(rows.find(row => row.sessionId === otherId)), otherId);
    assert.equal(observations, 2, 'a later appearance must reread the session evicted by the newer list');
    assert.equal(disposed, 2);
    assert.equal(reader.ctx.sessions.get(otherId), undefined);
    await assert.rejects(readFile(f.cacheFile(otherId)), { code: 'ENOENT' });
  } finally { proceed.release(); await older.catch(() => {}); }
});
