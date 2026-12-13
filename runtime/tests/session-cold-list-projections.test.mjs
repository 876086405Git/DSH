import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test, { before, after } from 'node:test';
import { pathToFileURL } from 'node:url';

const prefixArg = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
const options = { skip: !prefixArg && 'requires a prepared DSH_TEST_PREFIX or DSH_PREFIX', timeout: 20000 };
let runtime;
before(async () => { if (prefixArg) runtime = await openRuntime(); });
after(async () => { await runtime?.close(); });

async function openRuntime() {
  const prefix = resolve(prefixArg), root = await fs.mkdtemp(join(tmpdir(), 'cold-summary-'));
  const previous = { home: process.env.DSH_HOME, telemetry: process.env.DSH_TELEMETRY_DISABLED };
  process.env.DSH_HOME = root;
  process.env.DSH_TELEMETRY_DISABLED = '1';
  const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
  const [{ Context }, { Session }, jsonl, { default: SessionData }, { boot, loadOverlayPatches }, { provideCmdline }] =
    await Promise.all(['cordis', 'dsh-session-store', 'dsh-session-persistence-jsonl', 'dsh-session-data-persisted',
      'dsh-app-boot', 'dsh-cmdline'].map(load));
  const { z } = createRequire(join(prefix, 'node_modules/dsh/package.json'))('zod');
  let ctx;
  async function close() {
    await ctx?.fiber.dispose();
    await fs.rm(root, { recursive: true, force: true });
    if (previous.home === undefined) delete process.env.DSH_HOME; else process.env.DSH_HOME = previous.home;
    if (previous.telemetry === undefined) delete process.env.DSH_TELEMETRY_DISABLED; else process.env.DSH_TELEMETRY_DISABLED = previous.telemetry;
  }
  try {
    const main = join(root, 'main.json');
    await fs.writeFile(main, '[]');
    const patches = ['dsh-base', 'dsh-web-app'].flatMap(name => loadOverlayPatches('dsh',
      join(prefix, 'node_modules/@deepseek-ai', name, 'cordis.patch.yml')));
    for (const id of ['session-title-llm', 'session-telemetry-otel', 'desktop-product-telemetry', 'web-runtime',
      'web-search-deepseek', 'web-deepseek-api', 'web-fetch-http', 'tool-web', 'llm-pi-ai', 'llm-deepseek-account',
      'typert-loader', 'directory-picker', 'harness-dev-context', 'remote-connection', 'creation-recommendations',
      'plugin-recommendations']) patches.push({ id, disabled: true });
    ctx = await boot('dsh', main, patches, child => provideCmdline(child, {
      args: ['--host', '127.0.0.1', '--port', '0', '--no-open'],
      exit: code => { throw new Error(`unexpected CLI exit ${code}`); },
    }), pathToFileURL(join(prefix, 'node_modules/dsh/package.json')).href);
  } catch (error) { await close(); throw error; }
  async function seed(id) {
    const writer = new Context();
    try {
      await writer.plugin(SessionData).await();
      await writer.plugin(jsonl, { root: join(root, 'sessions'), compression: 'zstd' }).await();
      const cwd = join(root, id); await fs.mkdir(cwd);
      const data = await writer.sessionData.create(id, { cwd });
      const session = Session.fromData(data, { mode: 'create' });
      session.append('turn/start', { turn: 1 });
      session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
      try { await data.flush(); } finally { await data.close(); }
      const path = writer.sessionPersistence.locate(session.header).path;
      const bytes = await fs.readFile(path);
      assert.equal(ctx.sessionProjectionCache.checkpointRowsForHeader(session.header), undefined);
      return { id, header: session.header, path, bytes };
    } finally { await writer.fiber.dispose(); }
  }
  async function list(id, signal) {
    const result = await ctx.sessionController.list({}, signal);
    const row = result.items.find(item => item.sessionId === id);
    assert.ok(row, `missing ${id}`);
    return row;
  }
  async function point(id, key) {
    const lease = await ctx.sessionQuery.observeSession(id);
    try { return lease.projections.values[key]; } finally { lease[Symbol.dispose](); }
  }
  async function define(t, definition) {
    const handle = await ctx.sessionProjections.register(definition);
    t.after(() => handle.dispose());
    return handle;
  }
  const scalar = (t, key, value, stateVersion = 1) => define(t, {
    key, stateSchema: z.string(), init: () => value, apply: state => state,
    wire: { viewSchema: z.string(), view: state => state }, stateVersion,
  });
  async function unchanged(source) {
    assert.deepEqual(await fs.readFile(source.path), source.bytes);
    assert.equal(ctx.sessions.get(source.id), undefined);
    assert.equal(ctx.sessionProjectionCache.checkpointRowsForHeader(source.header), undefined);
  }
  return { ctx, z, seed, list, point, define, scalar, unchanged, close };
}

function observe(t, ids) {
  const { ctx } = runtime;
  const selected = new Set(ids), original = ctx.sessionQuery.observeSession.bind(ctx.sessionQuery);
  const counts = { calls: 0, acquired: 0, released: 0 };
  t.mock.method(ctx.sessionQuery, 'observeSession', async (...args) => {
    const tracked = selected.has(args[0]);
    if (tracked) counts.calls++;
    const lease = await original(...args);
    if (tracked) {
      counts.acquired++;
      const dispose = lease[Symbol.dispose].bind(lease);
      let released = false;
      lease[Symbol.dispose] = () => {
        if (!released) { released = true; counts.released++; }
        dispose();
      };
    }
    return lease;
  });
  return counts;
}

test('cold fallback returns only registered summary keys and does no excluded projection work', options, async t => {
  const f = runtime, source = await f.seed('summary-selection');
  await f.scalar(t, 'auditSummary', 'shown');
  const detail = { init: 0, apply: 0, view: 0 };
  await f.define(t, {
    key: 'auditDetail', stateSchema: f.z.string(), init: () => { detail.init++; return 'detail'; },
    apply: state => { detail.apply++; return state; },
    wire: { viewSchema: f.z.string(), view: state => { detail.view++; return state; }, summary: false }, stateVersion: 1,
  });
  const row = await f.list(source.id);
  assert.equal(row.projections.kind, 'sequenced');
  assert.equal(row.projections.values.auditSummary, 'shown');
  const extra = Object.keys(row.projections.values).filter(key => !f.ctx.sessionProjections.summaryKeys().has(key));
  t.diagnostic(JSON.stringify({ extra, detail }));
  await f.unchanged(source);
  assert.deepEqual(extra, []);
  assert.deepEqual(detail, { init: 0, apply: 0, view: 0 });
});

test('same log revision follows projection registration, release, and same-key new version', options, async t => {
  const f = runtime, source = await f.seed('registration-generation');
  const revision = (await f.ctx.sessionPersistence.stat(source.id)).revision;
  let handle = await f.scalar(t, 'auditLifecycle', 'first', 1);
  assert.equal((await f.list(source.id)).projections.values.auditLifecycle, 'first');
  const keys = f.ctx.sessionProjections.summaryKeys();
  await handle.dispose();
  handle = await f.scalar(t, 'auditLifecycle', 'second', 2);
  assert.notEqual(f.ctx.sessionProjections.summaryKeys(), keys);
  assert.equal((await f.list(source.id)).projections.values.auditLifecycle, await f.point(source.id, 'auditLifecycle'));
  assert.equal((await f.list(source.id)).projections.values.auditLifecycle, 'second');
  const added = await f.scalar(t, 'auditAdded', 'new key');
  assert.equal((await f.list(source.id)).projections.values.auditAdded, await f.point(source.id, 'auditAdded'));
  await added.dispose(); await handle.dispose();
  const released = await f.list(source.id);
  assert.equal(Object.hasOwn(released.projections.values, 'auditLifecycle'), false);
  assert.equal(Object.hasOwn(released.projections.values, 'auditAdded'), false);
  assert.equal(await f.point(source.id, 'auditLifecycle'), undefined);
  assert.equal((await f.ctx.sessionPersistence.stat(source.id)).revision, revision);
  await f.unchanged(source);
});

test('registration changes during a warm stat cannot publish an earlier summary definition', options, async t => {
  const f = runtime, source = await f.seed('registration-during-stat');
  const handle = await f.scalar(t, 'auditWaiting', 'before', 1);
  await f.list(source.id);
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  const stat = f.ctx.sessionPersistence.stat.bind(f.ctx.sessionPersistence);
  let held = false;
  t.mock.method(f.ctx.sessionPersistence, 'stat', async (...args) => {
    const value = await stat(...args);
    if (args[0] === source.id && !held) { held = true; entered.resolve(); await release.promise; }
    return value;
  });
  const pending = f.list(source.id);
  try {
    await Promise.race([entered.promise, pending.then(() => { throw new Error('list bypassed the expected stat'); })]);
    await handle.dispose();
    await f.scalar(t, 'auditWaiting', 'after', 2);
    release.resolve();
    assert.equal((await pending).projections.values.auditWaiting, 'after');
    assert.equal(await f.point(source.id, 'auditWaiting'), 'after');
  } finally { release.resolve(); await pending.catch(() => {}); }
  await f.unchanged(source);
});

test('a real persistence replacement rereads the same revision and keeps its new hints reusable', options, async t => {
  const f = runtime, source = await f.seed('persistence-identity');
  const initial = await f.list(source.id);
  const old = f.ctx.sessionPersistence.identity;
  const revision = (await f.ctx.sessionPersistence.stat(source.id)).revision;
  const listOwner = f.ctx.sessionController.listState;
  const entry = [...f.ctx.loader.entries()].find(item => item.options.name === '@deepseek-ai/dsh-session-persistence-jsonl');
  assert.ok(entry?.fiber);
  await entry.update({ disabled: true });
  const ready = Promise.withResolvers();
  const waiter = f.ctx.inject(['sessionController'], () => { ready.resolve(); });
  try {
    await entry.update({ disabled: false });
    await ready.promise;
  } finally { await waiter.dispose(); }
  // Cordis unloads dependent owners with the provider. This is a real lifecycle
  // boundary, so verify the new owner instead of invoking a disposed list owner.
  assert.notEqual(f.ctx.sessionController.listState, listOwner);
  assert.notEqual(f.ctx.sessionPersistence.identity, old);
  assert.equal((await f.ctx.sessionPersistence.stat(source.id)).revision, revision);
  const counts = observe(t, [source.id]);
  assert.deepEqual(await f.list(source.id), initial);
  assert.equal(counts.calls, 1);
  assert.equal(counts.acquired, counts.released);
  assert.deepEqual(await f.list(source.id), initial);
  assert.equal(counts.calls, 1, 'new-instance hints are reusable after one authoritative read');
  await f.unchanged(source);
});

test('an excluded detail view failure does not remove valid summary metadata', options, async t => {
  const f = runtime, source = await f.seed('excluded-failure');
  const fault = new Error('excluded detail view failed');
  let views = 0;
  await f.define(t, {
    key: 'auditFailingDetail', stateSchema: f.z.null(), init: () => null, apply: state => state,
    wire: { viewSchema: f.z.null(), view: () => { views++; throw fault; }, summary: false }, stateVersion: 1,
  });
  const row = await f.list(source.id);
  assert.equal(typeof row.projections?.values.sessionListMetadata.blank, 'boolean');
  assert.equal(views, 0);
  await assert.rejects(f.ctx.sessionQuery.observeSession(source.id), error =>
    error.code === 'SESSION_QUERY_CORRUPT_SESSION' && error.cause === fault);
  assert.equal(views, 1, 'the real detail reader still evaluates and reports the failing view');
  assert.deepEqual(await f.list(source.id), row);
  await f.unchanged(source);
});

test('a selected summary failure retains the unavailable row and releases its observation before retry', options, async t => {
  const f = runtime, source = await f.seed('selected-failure');
  const fault = new Error('selected summary view failed');
  const bad = await f.define(t, {
    key: 'auditFailingSummary', stateSchema: f.z.string(), init: () => 'state', apply: state => state,
    wire: { viewSchema: f.z.string(), view: () => { throw fault; } }, stateVersion: 1,
  });
  const counts = observe(t, [source.id]);
  const row = await f.list(source.id);
  assert.equal(row.projections, undefined);
  assert.equal(row.blank, false);
  assert.equal(row.running, false);
  assert.equal(row.agentAvailable, false);
  assert.equal(counts.acquired, counts.released);
  await bad.dispose();
  await f.scalar(t, 'auditFailingSummary', 'recovered', 2);
  assert.equal((await f.list(source.id)).projections.values.auditFailingSummary, 'recovered');
  assert.equal(counts.acquired, counts.released);
  await f.unchanged(source);
});

test('caller cancellation during cold source stat preserves the reason and cannot poison the next list', options, async t => {
  const f = runtime, source = await f.seed('cancelled-read');
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  const stat = f.ctx.sessionPersistence.stat.bind(f.ctx.sessionPersistence);
  const counts = observe(t, [source.id]);
  let held = false;
  t.mock.method(f.ctx.sessionPersistence, 'stat', async (...args) => {
    const value = await stat(...args);
    if (args[0] === source.id && !held) { held = true; entered.resolve(); await release.promise; }
    return value;
  });
  const controller = new AbortController(), reason = new Error('list caller cancelled');
  const pending = f.list(source.id, controller.signal);
  const rejected = assert.rejects(pending, error => error === reason);
  try {
    await Promise.race([entered.promise, pending.then(() => { throw new Error('list bypassed the expected stat'); })]);
    controller.abort(reason); release.resolve(); await rejected;
  } finally { release.resolve(); await pending.catch(() => {}); }
  assert.equal(counts.acquired, counts.released);
  assert.equal(typeof (await f.list(source.id)).projections.values.sessionListMetadata.blank, 'boolean');
  assert.equal(counts.acquired, counts.released);
  await f.unchanged(source);
});

test('lightweight hints preserve warm reuse beyond the native prepared-observation capacity', options, async t => {
  const f = runtime, sources = [];
  for (let index = 0; index < 7; index++) sources.push(await f.seed(`summary-capacity-${index}`));
  assert.equal(f.ctx.sessionQuery.config.preparedSessionCacheSize, 5);
  const ids = new Set(sources.map(source => source.id));
  const counts = observe(t, ids), io = { stat: 0, open: 0 }, work = { apply: 0, view: 0 };
  for (const name of ['stat', 'open']) {
    const original = f.ctx.sessionPersistence[name].bind(f.ctx.sessionPersistence);
    t.mock.method(f.ctx.sessionPersistence, name, (...args) => {
      if (ids.has(args[0])) io[name]++;
      return original(...args);
    });
  }
  await f.define(t, {
    key: 'auditCost', stateSchema: f.z.object({ id: f.z.string(), count: f.z.number() }),
    init: header => ({ id: header.id, count: 0 }),
    apply: state => { if (ids.has(state.id)) work.apply++; return { ...state, count: state.count + 1 }; },
    wire: { viewSchema: f.z.number(), view: state => { if (ids.has(state.id)) work.view++; return state.count; } }, stateVersion: 1,
  });
  const first = await f.ctx.sessionController.list({});
  assert.equal(counts.calls, 7); assert.deepEqual(io, { stat: 7, open: 7 });
  assert.deepEqual(work, { apply: 14, view: 7 });
  const warm = await f.ctx.sessionController.list({});
  assert.deepEqual(warm, first);
  assert.equal(counts.calls, 7); assert.deepEqual(io, { stat: 14, open: 7 });
  assert.deepEqual(work, { apply: 14, view: 7 });
  assert.equal(counts.acquired, counts.released);
  t.diagnostic(JSON.stringify({ rows: 7, preparedCapacity: 5, counts, io, work }));
  for (const source of sources) await f.unchanged(source);
});
