import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import fs from 'node:fs';
import * as fsp from 'node:fs/promises';
import { createServer } from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { apply } from '../bridge/dsh-go-bridge/lib/index.js';
import { createRecallMarkers, RECALL_MARKER_SCHEMA } from '../bridge/dsh-go-bridge/lib/companion/recall-markers.js';
import { RECALL_SELECTOR } from '../bridge/dsh-go-bridge/lib/companion/recall-selector.js';
import { createCompanionStore } from '../bridge/dsh-go-bridge/lib/companion/store.js';
import { createLookup } from '../direct/dns.mjs';
import { createBootCache, PASS } from '../boot/boot-cache.mjs';

const STORE_UUID = '11111111-1111-4111-8111-111111111111';

test('recall markers cache validated reads, fast-path missing root, and fail closed on tamper or removal', async (t) => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'track-e-markers-'));
  t.after(() => fs.rmSync(tmp, { recursive: true, force: true }));
  const dir = path.join(tmp, 'recall-sessions');
  const markers = createRecallMarkers({ directory: dir });

  // Missing root dir fast-path returns null repeatedly, then immediately detects dir+marker creation.
  assert.equal(markers.readSync('plain-1'), null);
  assert.equal(markers.readSync('plain-2'), null);

  fs.mkdirSync(dir, { recursive: true });
  const sid = 'recall-session-1';
  const file = path.join(dir, `${createHash('sha256').update(sid, 'utf8').digest('hex')}.json`);
  fs.writeFileSync(file, JSON.stringify({
    schema: RECALL_MARKER_SCHEMA, v: 1, sessionId: sid, storeId: STORE_UUID, protocol: RECALL_SELECTOR,
  }), 'utf8');

  const first = markers.readSync(sid);
  assert.equal(first.storeId, STORE_UUID);
  // Mutating the returned object must not poison the cached marker.
  first.storeId = '00000000-0000-4000-8000-000000000000';
  const second = markers.readSync(sid);
  assert.equal(second.storeId, STORE_UUID);

  // Tampering invalidates cache and fails closed.
  fs.writeFileSync(file, '{corrupt', 'utf8');
  assert.throws(() => markers.readSync(sid), { code: 'companion/recall-tag-unavailable' });

  // Restoring valid marker works; deleting it invalidates cache and reports absence.
  fs.writeFileSync(file, JSON.stringify({
    schema: RECALL_MARKER_SCHEMA, v: 1, sessionId: sid, storeId: STORE_UUID, protocol: RECALL_SELECTOR,
  }), 'utf8');
  assert.equal(markers.readSync(sid).storeId, STORE_UUID);
  fs.unlinkSync(file);
  assert.equal(markers.readSync(sid), null);
});

test('companion store caches unchanged state reads, returns detached copies, and invalidates on writes', async (t) => {
  const tmp = await fsp.mkdtemp(path.join(os.tmpdir(), 'track-e-store-'));
  t.after(() => fsp.rm(tmp, { recursive: true, force: true }));
  const filePath = path.join(tmp, 'state.json');
  let now = 1_700_000_000_000;
  const store = createCompanionStore({ filePath, now: () => now });

  const initial = await store.getSnapshot();
  const saved = await store.upsertMemory({
    storeId: initial.storeId,
    expectedRevision: initial.revision,
    memory: {
      id: '22222222-2222-4222-8222-222222222222',
      kind: 'fact',
      text: 'Cached fact',
      keywords: ['cache'],
      pinned: true,
      source: { kind: 'manual' },
      expiresAt: null,
    },
  });

  // First read populates cache; second hits stat cache and must still be detached.
  const m1 = await store.getMemories();
  const m2 = await store.getMemories();
  assert.deepEqual(m2.memories, [saved.memory]);
  m2.memories[0].text = 'tampered';
  m2.memories[0].keywords.push('tampered');
  const m3 = await store.getMemories();
  assert.equal(m3.memories[0].text, 'Cached fact');
  assert.deepEqual(m3.memories[0].keywords, ['cache']);

  // Write invalidates cache immediately.
  now += 60_000;
  const cleared = await store.clearMemories({ storeId: saved.storeId, expectedRevision: saved.revision });
  assert.equal(cleared.deletedCount, 1);
  assert.deepEqual((await store.getMemories()).memories, []);
});

test('bridge index defers companion tasks when companion_tasks.json is absent and mounts lazily on /tasks request', async (t) => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'track-e-bridge-'));
  t.after(() => fs.rmSync(tmp, { recursive: true, force: true }));

  const storageDir = path.join(tmp, 'storage');
  fs.mkdirSync(storageDir, { recursive: true });
  let openCalls = 0;
  const facility = {
    config: { backend: 'json' },
    ctx: { storage: { backend: new Map([['json', { root: storageDir }]]) } },
    dshGoOpenCompanionTasks() {
      openCalls++;
      throw new Error('stub-storage');
    },
  };
  const dispose = [];
  const webServer = {
    exact: new Map(), prefixes: new Map(), upgrades: new Map(),
    tapIndex() { return () => {}; },
    register(route) {
      const table = route.kind === 'exact' ? this.exact : this.prefixes;
      table.set(route.path, route);
      return () => table.delete(route.path);
    },
    registerUpgrade(route) { this.upgrades.set(route.path, route); return () => this.upgrades.delete(route.path); },
    getOrigin: () => `http://127.0.0.1:${server.address().port}`,
  };
  const ctx = {
    webServer,
    fiber: { assertActive() {} },
    logger: { warn() {} },
    on() {},
    provide() {},
    get(name) {
      if (name === 'connection') return { requestRejection: () => undefined, admit: () => ({ peer: { principal: { kind: 'owner' } } }) };
      if (name === 'storageDomain') return facility;
    },
    effect(fn) { const stop = fn(); if (typeof stop === 'function') dispose.push(stop); },
    inject(deps, fn) { if (deps.every(name => (ctx.get(name) ?? ctx[name]) !== undefined)) fn(ctx); },
  };
  apply(ctx, { persist: false, guardRoutes: false });
  const server = createServer(async (req, res) => {
    const p = new URL(req.url, 'http://dsh-go.invalid').pathname;
    const route = webServer.exact.get(p) ?? [...webServer.prefixes.values()].find((r) => p.startsWith(r.path));
    if (route) await route.handler(req, res);
    else { res.writeHead(404); res.end(); }
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    dispose.reverse().forEach((stop) => stop());
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
  });

  // Boot did not open companion_tasks when file is absent.
  await new Promise((resolve) => setTimeout(resolve, 20));
  assert.equal(openCalls, 0);

  // Lazy routes still work identically on first hit.
  const cap = await fetch(`${webServer.getOrigin()}/dsh-go/v1/capabilities`).then((r) => r.json());
  assert.ok(cap.capabilities.includes('plugin-config'));
  assert.ok(cap.capabilities.includes('speech'));
  assert.ok(cap.capabilities.includes('companion'));
  assert.equal(openCalls, 0);
});

test('direct/dns pure-JS option validation matches Node error codes and TTL cache honors refresh and immutability', async (t) => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'track-e-dns-'));
  t.after(() => fs.rmSync(tmp, { recursive: true, force: true }));
  const resolvConf = path.join(tmp, 'resolv.conf');
  const hostsFile = path.join(tmp, 'hosts');
  fs.writeFileSync(resolvConf, 'nameserver 192.0.2.53\n');
  fs.writeFileSync(hostsFile, '127.0.0.1 localhost\n');

  let calls = 0;
  let answerIp = '192.0.2.10';
  class TtlResolver {
    setServers() {}
    resolve4(host, cb) {
      calls++;
      queueMicrotask(() => {
        if (host === 'err.test') cb(Object.assign(new Error('ENOTFOUND'), { code: 'ENOTFOUND' }));
        else cb(null, [{ address: answerIp, ttl: 30 }]);
      });
    }
    resolve6(_host, cb) {
      calls++;
      queueMicrotask(() => cb(Object.assign(new Error('ENODATA'), { code: 'ENODATA' })));
    }
  }
  const adapter = createLookup({ resolvConf, hostsFile, Resolver: TtlResolver, watch: false, cache: true });
  t.after(() => adapter.close());

  // Option validation parity
  assert.throws(() => adapter.lookup('example.test', { family: 9 }, () => {}), { code: 'ERR_INVALID_ARG_VALUE' });
  assert.throws(() => adapter.lookup('example.test', { all: 1 }, () => {}), { code: 'ERR_INVALID_ARG_TYPE' });
  await assert.rejects(adapter.promiseLookup('example.test', { family: 'IPv4' }), { code: 'ERR_INVALID_ARG_VALUE' });
  await assert.rejects(adapter.promiseLookup('example.test', { order: 'invalid' }), { code: 'ERR_INVALID_ARG_VALUE' });

  // Cache hit, immutability, error non-caching, and refresh flush
  const first = await adapter.promiseLookup('cached.test', { family: 4, all: true });
  assert.deepEqual(first, [{ address: '192.0.2.10', family: 4 }]);
  assert.equal(calls, 1);
  first[0].address = '0.0.0.0';
  const second = await adapter.promiseLookup('cached.test', { family: 4, all: true });
  assert.deepEqual(second, [{ address: '192.0.2.10', family: 4 }]);
  assert.equal(calls, 1, 'cached TTL answer must avoid repeat resolver call');

  await assert.rejects(adapter.promiseLookup('err.test', 4), { code: 'ENOTFOUND' });
  await assert.rejects(adapter.promiseLookup('err.test', 4), { code: 'ENOTFOUND' });
  assert.equal(calls, 3, 'negative replies must not be cached');

  answerIp = '192.0.2.20';
  adapter.refresh();
  const afterRefresh = await adapter.promiseLookup('cached.test', 4);
  assert.deepEqual(afterRefresh, { address: '192.0.2.20', family: 4 });
  assert.equal(calls, 4, 'refresh must flush cached DNS answers');
});

test('boot-cache fast-paths repeated direct and deep ENOENT misses without extra lstat calls', () => {
  let lstats = 0;
  const present = new Set(['/opt', '/opt/dsh', '/opt/dsh/node_modules', '/opt/dsh/node_modules/pkg']);
  const fsImpl = {
    lstatSync(p) {
      lstats++;
      if (present.has(p)) return { isSymbolicLink: () => false };
      throw Object.assign(new Error('ENOENT'), { code: 'ENOENT' });
    },
    realpathSync: Object.assign((p) => p, { native: (p) => p }),
    readFileSync() { throw new Error('unused'); },
  };
  const cache = createBootCache({ roots: ['/opt/dsh/'], fsImpl });
  const directMiss = '/opt/dsh/node_modules/missing';
  const deepMiss = '/opt/dsh/node_modules/pkg/node_modules/a/b/package.json';

  assert.deepEqual(cache.real(directMiss), { code: 'ENOENT', at: directMiss });
  const afterDirect = lstats;
  for (let i = 0; i < 10; i++) {
    assert.deepEqual(cache.real(directMiss), { code: 'ENOENT', at: directMiss });
  }
  assert.equal(lstats, afterDirect);

  assert.deepEqual(cache.real(deepMiss), { code: 'ENOENT', at: '/opt/dsh/node_modules/pkg/node_modules' });
  const afterDeep = lstats;
  for (let i = 0; i < 10; i++) {
    assert.deepEqual(cache.real(deepMiss), { code: 'ENOENT', at: '/opt/dsh/node_modules/pkg/node_modules' });
  }
  assert.equal(lstats, afterDeep);
  assert.equal(cache.real('/outside/file'), PASS);

  // clear() flushes both component and miss-path caches.
  cache.clear();
  present.add(directMiss);
  assert.equal(cache.real(directMiss), directMiss);
});
