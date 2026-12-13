// Actual released rc1/0.3 npm implementations and temporary on-disk data.
// DSH_OLD_PREFIX=<0.2.2-rc.1> DSH_PREFIX=<patched 0.3.0-rc.1> node --test runtime/tests/runtime-upgrade-sessions-schedule-live.mjs
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { resolve, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';

if (!process.env.DSH_OLD_PREFIX || !process.env.DSH_PREFIX) throw Error('Set DSH_OLD_PREFIX and DSH_PREFIX to isolated patched release prefixes');
const loadFrom = prefix => name => import(pathToFileURL(join(resolve(prefix), 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const oldLoad = loadFrom(process.env.DSH_OLD_PREFIX), newLoad = loadFrom(process.env.DSH_PREFIX);
for (const [prefix, version] of [[process.env.DSH_OLD_PREFIX, '0.2.2-rc.1'], [process.env.DSH_PREFIX, '0.3.0-rc.1']]) {
  assert.equal(JSON.parse(await readFile(join(resolve(prefix), 'node_modules/@deepseek-ai/dsh/package.json'), 'utf8')).version, version);
}

async function openRuntime(load, root, compression = 'none') {
  const { Context } = await load('cordis');
  const { apply } = await load('dsh-session-persistence-jsonl');
  const { JsonStorageBackend } = await load('dsh-storage-json');
  const { DomainFacility } = await load('dsh-storage-domain');
  const { ScheduleService, scheduleDomain } = await load('dsh-schedule');
  const ctx = new Context();
  await apply(ctx, { root: join(root, 'sessions'), compression, listConcurrency: 1 });
  const backend = new JsonStorageBackend(join(root, 'storage'));
  ctx.provide('storage', { backend: { get: () => backend } });
  const facility = new DomainFacility(ctx, { backend: 'json' });
  let closed = false;
  return { ctx, backend, facility, ScheduleService, scheduleDomain,
    async close() {
      if (closed) return;
      closed = true;
      await facility.closeAll(); await backend.close(); await ctx.fiber.dispose();
    } };
}

function scheduleService(runtime, domain, agent) {
  const service = Object.create(runtime.ScheduleService.prototype);
  const ctx = {
    agents: new Map([[agent.id, agent]]),
    sessionPersistence: runtime.ctx.sessionPersistence,
    sessionController: { resolveAgent: async () => ({ agent }) },
    get() {},
  };
  Object.defineProperty(service, 'ctx', { value: ctx });
  Object.assign(service, {
    chain: Promise.resolve(), stopping: false,
    getDomain: async () => domain, emitChanged() {}, queueNotification() {},
    runtime: { requestDrive() {}, deliveryFloorEnd() {}, isExecutionActive() { return false; } },
  });
  return service;
}

test('actual rc1 session and schedule continue on 0.3 SessionData and remain readable for ordinary v4/v2 rollback', async t => {
  const root = await mkdtemp(join(tmpdir(), 'dsh-rc1-to-030-'));
  const opened = [];
  t.after(async () => { for (const runtime of opened.reverse()) await runtime.close(); await rm(root, { recursive: true, force: true }); });
  const old = await openRuntime(oldLoad, root); opened.push(old);
  const { Session } = await oldLoad('dsh-session');
  const { createUserMessage: oldMessage } = await oldLoad('dsh-llm');
  const session = Session.create('upgrade-session');
  session.append('user/message', oldMessage({ content: [{ type: 'text', text: 'Persisted by actual rc1' }], source: { kind: 'user', rpcId: 'old-request' } }), { surfaceOp: 'append' });
  session.append('model/selection', { provider: 'test-provider', model: 'old-model' });
  const writer = await old.ctx.sessionPersistence.create(session.header);
  await writer.append(session.snapshotEvents());
  await writer.flush(); await writer.close();
  const domain = await old.facility.open(old.scheduleDomain);
  const agent = { id: session.id, options: {}, session };
  const service = scheduleService(old, domain, agent);
  const original = await service.create({ title: 'Upgrade task', prompt: 'Persisted by actual rc1 schedule',
    timing: { kind: 'every', every_seconds: 3600 }, target: { kind: 'session', sessionId: session.id },
  }, session.id, new AbortController().signal);
  const originalTask = structuredClone(domain.table('tasks').get(original.id));
  const schedulePath = join(root, 'storage/schedule.json');
  const oldSchedule = await readFile(schedulePath, 'utf8');
  assert.equal(JSON.parse(oldSchedule).unit.version, 2);
  const sessionPath = (await old.ctx.sessionPersistence.stat(session.id)).location.path;
  const oldSession = await readFile(sessionPath);
  await old.close();

  const current = await openRuntime(newLoad, root); opened.push(current);
  const reader = await current.ctx.sessionPersistence.open(session.id, 'read');
  const restored = await reader.read(); await reader.close();
  assert.deepEqual(restored.events, session.snapshotEvents());
  const upgradedDomain = await current.facility.open(current.scheduleDomain);
  const migrated = upgradedDomain.table('tasks').get(original.id);
  assert.deepEqual(migrated, originalTask);
  assert.deepEqual(migrated.target, { kind: 'session', sessionId: session.id });
  assert.deepEqual(migrated.involvedSessionIds, [session.id]);
  assert.equal(await readFile(schedulePath, 'utf8'), oldSchedule, 'read-only opening does not rewrite the old schedule');
  assert.deepEqual(await readFile(sessionPath), oldSession, 'read-only opening does not rewrite the old session');
  const upgradedService = scheduleService(current, upgradedDomain, agent);
  const updated = await upgradedService.remoteEdit({ id: original.id, action: 'update', patch: { prompt: 'Continued by actual 0.3 schedule' } }, new AbortController().signal);
  assert.equal(updated.prompt, 'Continued by actual 0.3 schedule');
  assert.equal(JSON.parse(await readFile(schedulePath, 'utf8')).unit.version, 2);
  const { Session: CurrentSession } = await newLoad('dsh-session-store');
  const { PersistedSessionDataService } = await newLoad('dsh-session-data-persisted');
  const { SessionProjectionRegistry } = await newLoad('dsh-session-projection');
  const { modelSelectionProjectionDefinition } = await newLoad('dsh-agent');
  await current.ctx.plugin(PersistedSessionDataService).await();
  await current.ctx.plugin(SessionProjectionRegistry).await();
  const projection = await current.ctx.sessionProjections.register(modelSelectionProjectionDefinition);
  const data = await current.ctx.sessionData.open(session.id, { mode: 'write' });
  let expected;
  try {
    const resumed = CurrentSession.fromData(data, { mode: 'restore' });
    assert.equal(projection.stateOf(resumed).pending.model, 'old-model');
    resumed.append('model/selection', { provider: 'test-provider', model: 'new-model' });
    const { createUserMessage } = await newLoad('dsh-llm');
    resumed.append('user/message', createUserMessage({
      content: [{ type: 'text', text: 'Continued by actual 0.3' }], source: { kind: 'user', rpcId: 'new-request' },
    }), { surfaceOp: 'append' });
    assert.equal(projection.stateOf(resumed).pending.model, 'new-model');
    await data.flush();
    expected = resumed.snapshotEvents();
  } finally { await data.close(); }
  await current.close();

  const rollback = await openRuntime(oldLoad, root); opened.push(rollback);
  const rollbackReader = await rollback.ctx.sessionPersistence.open(session.id, 'read');
  const rollbackSession = await rollbackReader.read(); await rollbackReader.close();
  assert.deepEqual(rollbackSession.events, expected, 'ordinary v4 events written through SessionData remain readable by rc1');
  const rollbackDomain = await rollback.facility.open(rollback.scheduleDomain);
  assert.equal(rollbackDomain.table('tasks').get(original.id).record.prompt, 'Continued by actual 0.3 schedule');
});

for (const compression of ['none', 'zstd']) {
  test(`${compression}: optional SQLite imports old JSONL without rewriting it; latest history requires SQLite`, async t => {
    const root = await mkdtemp(join(tmpdir(), 'dsh-rc1-sqlite-'));
    const contexts = [];
    t.after(async () => {
      for (const ctx of contexts.reverse()) await ctx.fiber.dispose();
      await rm(root, { recursive: true, force: true });
    });
    const old = await openRuntime(oldLoad, root, compression);
    t.after(() => old.close());
    const { Session } = await oldLoad('dsh-session');
    const { createUserMessage } = await oldLoad('dsh-llm');
    const session = Session.create(`old-${compression}`);
    session.append('user/message', createUserMessage({
      content: [{ type: 'text', text: 'Old JSONL history' }], source: { kind: 'user', rpcId: 'old' },
    }), { surfaceOp: 'append' });
    const seed = await old.ctx.sessionPersistence.create(session.header);
    await seed.append(session.snapshotEvents());
    await seed.close();
    const source = (await old.ctx.sessionPersistence.stat(session.id)).location.path;
    const sourceBytes = await readFile(source);
    const { Context } = await newLoad('cordis');
    const sqlite = await newLoad('dsh-session-persistence-sqlite');
    async function openSqlite() {
      const ctx = new Context();
      contexts.push(ctx);
      await ctx.plugin(sqlite, { root: join(root, 'sessions'), compression, coldAfterDays: 0 }).await();
      return ctx;
    }
    const current = await openSqlite();
    assert.equal((await current.sessionPersistence.stat(session.id)).header.id, session.id);
    assert.deepEqual((await current.sessionPersistence.list()).map(row => row.header.id), [session.id]);
    await assert.rejects(stat(join(root, 'sessions/.segments/sessions.sqlite')), { code: 'ENOENT' });
    assert.deepEqual(await readFile(source), sourceBytes);

    const owner = await old.ctx.sessionPersistence.open(session.id, 'write');
    try {
      await assert.rejects(current.sessionPersistence.open(session.id, 'write'), error => error.name === 'SessionAlreadyOwnedError');
    } finally { await owner.close(); }
    await old.close();
    const imported = await current.sessionPersistence.open(session.id, 'read');
    try { assert.deepEqual((await imported.read()).events, session.snapshotEvents()); }
    finally { await imported.close(); }
    assert((await stat(join(root, 'sessions/.segments/sessions.sqlite'))).isFile());
    const writer = await current.sessionPersistence.open(session.id, 'write');
    const next = { type: 'user/message', seq: session.seq, time: Date.now(), surfaceOp: 'append',
      data: createUserMessage({ content: [{ type: 'text', text: 'Continued in SQLite' }], source: { kind: 'user', rpcId: 'new' } }) };
    await writer.append([next]);
    await writer.close();
    await current.fiber.dispose();
    assert.deepEqual(await readFile(source), sourceBytes, 'SQLite continuation never appends to the preserved JSONL generation');

    const reopened = await openSqlite();
    const reader = await reopened.sessionPersistence.open(session.id, 'read');
    try { assert.deepEqual((await reader.read()).events, [...session.snapshotEvents(), next]); }
    finally { await reader.close(); }
    await reopened.fiber.dispose();
    const rollback = await openRuntime(oldLoad, root, compression);
    try {
      const legacy = await rollback.ctx.sessionPersistence.open(session.id, 'read');
      try {
        assert.deepEqual((await legacy.read()).events, session.snapshotEvents(), 'rc1 JSONL alone sees only the imported prefix, not later SQLite events');
      } finally { await legacy.close(); }
    } finally { await rollback.close(); }
  });
}
