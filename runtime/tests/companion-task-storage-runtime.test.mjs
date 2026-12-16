// Whole pinned 0.3 Cordis/Storage/Domain/JSON/atomic-write modules and unchanged
// bridge task store. Real local files and child processes; no model/network.
// The physical runner below is an explicit controlled asynchronous boundary.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtemp, readFile, rm, statfs, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { pathToFileURL } from 'node:url';
import { promisify } from 'node:util';
import test from 'node:test';

const harness = process.env.COMPANION_TASK_STORAGE_HARNESS ?? process.env.COMPANION_TASK_HARNESS;
const integration = (name, run) => test(name, {
  skip: !harness && 'Prepare the whole-module companion task storage runtime fixture',
  concurrency: false, timeout: 15000,
}, run);
const execute = promisify(execFile);
const hash = value => createHash('sha256').update(value).digest('hex');
let loaded;
async function modules() {
  if (loaded) return loaded;
  const evidence = JSON.parse(await readFile(join(harness, 'source-evidence.json'), 'utf8'));
  assert.equal(evidence.scope, 'whole real 0.3 storage modules; unchanged bridge; no source extraction');
  for (const [path, expected] of Object.entries(evidence.sources)) {
    assert.equal(hash(await readFile(join(evidence.prefix, 'node_modules', path))), expected, path);
  }
  for (const [name, expected] of Object.entries(evidence.bridge)) {
    assert.equal(hash(await readFile(join(harness, 'companion', name))), expected, name);
    assert.equal(hash(await readFile(new URL(`../bridge/dsh-go-bridge/lib/companion/${name}`, import.meta.url))), expected, name);
  }
  const load = name => import(pathToFileURL(join(evidence.prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')).href);
  const [cordis, storage, json, domain, bridge, zod] = await Promise.all([
    load('cordis'), load('dsh-storage'), load('dsh-storage-json'), load('dsh-storage-domain'),
    import(pathToFileURL(join(harness, 'companion/task-store.js')).href),
    import(pathToFileURL(join(harness, 'node_modules/zod/index.js')).href),
  ]);
  loaded = { cordis, storage, json, domain, bridge, evidence, z: zod.z };
  return loaded;
}

async function owner(root) {
  const m = await modules(), ctx = new m.cordis.Context();
  try {
    await ctx.plugin(m.storage.Storage).await();
    await ctx.plugin(m.json, { root }).await();
    await ctx.plugin(m.domain, { backend: 'json' }).await();
    const store = await m.bridge.openCompanionTaskStore({ facility: ctx.storageDomain, fs: {} });
    return { ctx, store, backend: ctx.storage.backend.get('json'), facility: ctx.storageDomain, m };
  } catch (error) { await ctx.fiber.dispose(); throw error; }
}

async function fixture(t) {
  const base = resolve(process.env.DSH_COMPANION_TASK_IO_ROOT ?? tmpdir());
  const filesystem = await statfs(base, { bigint: true });
  assert.equal(process.platform, 'linux');
  assert([0xef53n, 0x58465342n, 0x9123683en].includes(filesystem.type),
    'DSH_COMPANION_TASK_IO_ROOT must name a real supported local filesystem; do not override statfs');
  const root = await mkdtemp(join(base, 'companion-storage-runtime-'));
  const f = await owner(root);
  t.after(async () => {
    try { await f.ctx.fiber.dispose(); }
    finally { await rm(root, { recursive: true, force: true }); }
  });
  return { ...f, root };
}

integration('actual 0.3 Cordis storage mounts use the real local medium and preserve task identity on reopen', async t => {
  const f = await fixture(t), id = f.store.hostStoreId;
  assert.equal(f.backend.dshGoCompanionStatfs, undefined, 'this runtime suite does not fake the filesystem');
  assert.equal(JSON.parse(await readFile(join(f.root, 'companion_tasks.json'), 'utf8')).global.hostStoreId, id);
  assert.equal((await readFile(join(f.root, 'companion_tasks.json.lock'), 'utf8')).split('\n')[0], `${process.pid}`);
  await f.ctx.fiber.dispose();
  await assert.rejects(readFile(join(f.root, 'companion_tasks.json.lock')), { code: 'ENOENT' });
  const next = await owner(f.root);
  try { assert.equal(next.store.hostStoreId, id); }
  finally { await next.ctx.fiber.dispose(); }
});

integration('actual separate processes cannot load a held task snapshot and can reopen only after release', async t => {
  const f = await fixture(t), prefix = f.m.evidence.prefix;
  const moduleUrl = name => pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')).href;
  const worker = `
import { Context } from ${JSON.stringify(moduleUrl('cordis'))};
import { Storage } from ${JSON.stringify(moduleUrl('dsh-storage'))};
import * as json from ${JSON.stringify(moduleUrl('dsh-storage-json'))};
import * as domain from ${JSON.stringify(moduleUrl('dsh-storage-domain'))};
import { openCompanionTaskStore } from ${JSON.stringify(pathToFileURL(join(harness, 'companion/task-store.js')).href)};
const ctx = new Context();
try {
  await ctx.plugin(Storage).await();
  await ctx.plugin(json, { root: process.env.TASK_STORAGE_ROOT }).await();
  await ctx.plugin(domain, { backend: 'json' }).await();
  try {
    const store = await openCompanionTaskStore({ facility: ctx.storageDomain, fs: {} });
    console.log(JSON.stringify({ opened: true, id: store.hostStoreId }));
  } catch (error) { console.log(JSON.stringify({ opened: false, code: error.code })); }
} finally { await ctx.fiber.dispose(); }
`;
  const run = async () => JSON.parse((await execute(process.execPath, ['--input-type=module', '-e', worker], {
    env: { ...process.env, TASK_STORAGE_ROOT: f.root }, timeout: 7000, maxBuffer: 65536,
  })).stdout.trim());
  assert.deepEqual(await run(), { opened: false, code: 'FILE_LOCK_TIMEOUT' });
  const id = f.store.hostStoreId;
  await f.ctx.fiber.dispose();
  assert.deepEqual(await run(), { opened: true, id });
});

integration('actual Cordis teardown waits for physical work and its final durable receipt before releasing ownership', async t => {
  const f = await fixture(t), entered = Promise.withResolvers(), release = Promise.withResolvers();
  const order = [];
  let operation, stops = 0;
  f.store.attachRunner({ wake() {}, async stop() { stops++; await operation; order.push('stopped'); } });
  operation = f.store.enqueue(async () => {
    entered.resolve(); await release.promise;
    await writeFile(join(f.root, 'physical.txt'), 'effect completed'); order.push('physical');
    await f.store.domain.global.set({ ...f.store.domain.global.get(), createdAtMs: 1234 }); order.push('receipt');
  });
  await entered.promise;
  let closed = false;
  const closing = f.ctx.fiber.dispose().then(() => { closed = true; order.push('closed'); });
  try {
    await delay(20);
    assert.equal(f.store.stopping, true);
    assert.equal(closed, false);
    assert.equal((await readFile(join(f.root, 'companion_tasks.json.lock'), 'utf8')).split('\n')[0], `${process.pid}`);
  } finally { release.resolve(); }
  await operation; await closing;
  assert.equal(stops, 1);
  assert.deepEqual(order, ['physical', 'receipt', 'stopped', 'closed']);
  assert.equal(await readFile(join(f.root, 'physical.txt'), 'utf8'), 'effect completed');
  const next = await owner(f.root);
  try { assert.equal(next.store.domain.global.get().createdAtMs, 1234); }
  finally { await next.ctx.fiber.dispose(); }
});

integration('ordinary real domains synchronously reject new writes when close starts', async t => {
  const f = await fixture(t);
  const spec = f.m.domain.defineDomain({ name: 'ordinary', version: 1,
    global: { schema: f.m.z.object({ count: f.m.z.number() }), initial: { count: 0 } }, tables: {} });
  const ordinary = await f.facility.open(spec);
  const closing = ordinary.close();
  await assert.rejects(ordinary.global.set({ count: 1 }), { code: 'closed' });
  await closing;
  const reopened = await f.facility.open(spec);
  assert.deepEqual(reopened.global.get(), { count: 0 });
  await reopened.close();
});

integration('unprotected routes and actual unsupported media fail before task data can be loaded', async t => {
  const f = await fixture(t);
  await f.store.close();
  let loads = 0;
  f.ctx.storage.backend.register('unprotected', { kv: { open() { loads++; throw new Error('unexpected load'); } } });
  const facility = new f.m.domain.DomainFacility(f.ctx, { backend: 'json', routes: { companion_tasks: 'unprotected' } });
  await assert.rejects(f.m.bridge.openCompanionTaskStore({ facility, fs: {} }), { code: 'facet-unsupported' });
  assert.equal(loads, 0);
  // The system temp directory may share the supported medium used above.
  // This Linux suite uses real shared-memory storage for the negative case.
  const root = await mkdtemp(join('/dev/shm', 'companion-unsupported-medium-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const filesystem = await statfs(root, { bigint: true });
  assert(![0xef53n, 0x58465342n, 0x9123683en].includes(filesystem.type), 'this negative case needs a real unsupported medium');
  const backend = new f.m.json.JsonStorageBackend(root);
  try {
    await assert.rejects(backend.kv.open({ name: 'companion_tasks', version: 3, layout: 'single', tables: [], hasGlobal: false }),
      { code: 'facet-unsupported' });
    await assert.rejects(readFile(join(root, 'companion_tasks.json')), { code: 'ENOENT' });
  } finally { await backend.close(); }
});
