// Real 0.3 Loader, HMR watcher, manifests and native WebSocket routes.
// The plugin and its data source are controlled; no provider or App is required.
import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { setTimeout as delay, setImmediate as immediate } from 'node:timers/promises';
import { NativeCore } from '../bridge/dsh-go-bridge/lib/native/core.js';
import { effectiveLimits } from '../bridge/dsh-go-bridge/lib/native/limits.js';
import { createNativeRoutes } from '../bridge/dsh-go-bridge/lib/native/routes.js';

const prefix = process.env.DSH_PREFIX;
const PKG = 'panel-manifest-fixture';

async function fixture(t, kind = 'panel', realClock = false) {
  const moduleFile = name => pathToFileURL(join(resolve(prefix), 'node_modules/@deepseek-ai', name, 'lib/index.js'));
  const { boot } = await import(moduleFile('dsh-app-boot'));
  if (!realClock) t.mock.timers.enable({ apis: ['Date'], now: Date.now() });
  const dir = await mkdtemp(join(tmpdir(), 'panel-manifest-'));
  let ctx, core, routes, server, ws;
  const probe = { starts: 0, cleanups: 0, emitters: [], rejectors: [], hmrTransactions: 0, dirtyEvents: 0 };
  const surface = kind === 'panel' ? 'panels' : kind === 'strip' ? 'composer.strip' : 'turn.note';
  const value = text => kind === 'note' ? { t1: { text } } : { text };
  const write = async (which, version, declared = true) => writeFile(join(dir, which, 'package.json'), JSON.stringify({
    name: which === 'main' ? PKG : 'unrelated-manifest-fixture', version, type: 'module',
    dshGo: { v: 1, contributes: { [surface]: declared ? [{ id: 'info', ...(kind === 'panel' ? { title: 'Info' } : {}) }] : [] } },
  }));
  await mkdir(join(dir, 'main')); await mkdir(join(dir, 'other'));
  await write('main', '1.0.0'); await write('other', '1.0.0');
  await writeFile(join(dir, 'main', 'plugin.mjs'), `
import { readFileSync } from 'node:fs';
export const inject = ['dshGo', 'probe'];
export function apply(ctx) {
  const data = (scope, emit) => {
    ctx.probe.starts++; ctx.probe.emitters.push(emit);
    if (scope.sessionId.startsWith('pending-')) {
      return new Promise((resolve, reject) => ctx.probe.rejectors.push(reject));
    }
    const text = 'manifest-' + JSON.parse(readFileSync(new URL('./package.json', import.meta.url), 'utf8')).version;
    emit(${kind === 'note' ? '{ t1: { text } }' : '{ text }'});
    return () => { ctx.probe.cleanups++; };
  };
  ctx.dshGo.${kind === 'note' ? 'turnNote' : kind}('info', ${kind === 'panel' ? "{ view: { type: 'text', text: 'Manifest value' }, data }" : 'data'});
}
`);
  await writeFile(join(dir, 'other', 'plugin.mjs'), 'export function apply() {}');
  const config = join(dir, 'main.json');
  await writeFile(config, JSON.stringify([
    { id: 'timer', name: moduleFile('cordis-plugin-timer').href },
    { id: 'hmr', name: moduleFile('dsh-hmr').href, config: { base: dir, root: ['main', 'other'], debounce: 10 } },
    { id: 'panel', name: pathToFileURL(join(dir, 'main', 'plugin.mjs')).href },
    { id: 'other', name: pathToFileURL(join(dir, 'other', 'plugin.mjs')).href },
  ]));
  t.after(async () => {
    ws?.close(); routes?.dispose(); await ctx?.fiber.dispose(); core?.dispose();
    server?.closeAllConnections(); if (server) await new Promise(r => server.close(r));
    await rm(dir, { recursive: true, force: true });
  });
  ctx = await boot('dsh', config, [], c => {
    core = new NativeCore(c, effectiveLimits({}), 'test');
    c.provide('dshGo', core.service); c.provide('probe', probe);
    // Match the bridge's native lifecycle invalidation, including its timers.
    for (const name of ['internal/plugin', 'internal/status']) c.on(name, () => {
      probe.dirtyEvents++; core.markDirty();
    });
  });
  await ctx.loader.await();
  assert(ctx.loader.resolve('include:panel')?.fiber, 'real loader mounted the plugin');
  const hmr = ctx.hmr[Symbol.for('cordis.original')];
  const runExclusive = hmr.runExclusive.bind(hmr);
  let observed;
  // Observe completion of the actual watcher's transaction without replacing
  // its operation, module comparison or reload decisions.
  t.mock.method(hmr, 'runExclusive', operation => {
    const result = runExclusive(operation);
    if (observed) { probe.hmrTransactions++; result.then(observed.resolve, observed.reject); observed = undefined; }
    return result;
  });
  const changeManifest = async (which, version, declared = true) => {
    const done = Promise.withResolvers();
    observed = done;
    await write(which, version, declared);
    const timer = setTimeout(() => done.reject(Error('HMR did not observe the manifest write')), 2000);
    try { await done.promise; } finally { clearTimeout(timer); }
    // Expire only the catalog's wall-clock cache; stream scheduling keeps its
    // real monotonic clock and the actual HMR transaction has already finished.
    if (realClock) await delay(2100);
    else t.mock.timers.tick(5000);
  };
  routes = createNativeRoutes(core);
  server = createServer((req, res) => { const url = new URL(req.url, 'http://local'); void routes.handle(req, res, url.pathname, url); });
  server.on('upgrade', (req, socket, head) => routes.upgrade(req, socket, head));
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  ws = new WebSocket(`ws://127.0.0.1:${server.address().port}/dsh-go/v1/stream`);
  const messages = [], waiters = [];
  ws.addEventListener('message', event => {
    const message = JSON.parse(event.data); messages.push(message);
    for (const w of [...waiters]) if (w.accept(message)) {
      waiters.splice(waiters.indexOf(w), 1); clearTimeout(w.timer); w.resolve(message);
    }
  });
  const next = accept => {
    const found = messages.find(accept); if (found) return Promise.resolve(found);
    return new Promise((resolve, reject) => {
      const w = { accept, resolve, timer: setTimeout(() => reject(Error('WS response deadline')), 2000) };
      waiters.push(w);
    });
  };
  const send = message => ws.send(JSON.stringify(message));
  await once(ws, 'open'); send({ t: 'hello', v: [1] }); await next(m => m.t === 'welcome');
  const subscribe = (sub, sessionId = 'fixture') => send({ t: 'sub', sub, pkg: PKG, id: 'info', scope: { sessionId } });
  subscribe('old');
  const first = await next(m => m.t === 'data' && m.sub === 'old');
  const regKind = kind === 'panel' ? 'panels' : kind === 'strip' ? 'strips' : 'notes';
  const before = core.plugin(PKG), registration = core.registration(PKG, regKind, 'info');
  return { core, probe, changeManifest, messages, next, send, subscribe, first, before, registration, regKind, value };
}

for (const [kind, change] of [['panel', 'none'], ['panel', 'main'], ['panel', 'other'], ['strip', 'main'], ['note', 'main']]) test(`${kind} feed follows ${change} manifest`, { skip: !prefix, timeout: 8000 }, async t => {
  const f = await fixture(t, kind);
  if (change !== 'none') await f.changeManifest(change, '1.0.10');
  f.subscribe('new');
  const second = await f.next(m => m.t === 'data' && m.sub === 'new');
  f.send({ t: 'ping', at: 1 }); await f.next(m => m.t === 'pong' && m.at === 1);
  const after = f.core.plugin(PKG);
  assert.equal(after.uid, f.before.uid);
  assert.equal(f.core.registration(PKG, f.regKind, 'info'), f.registration);
  console.log(JSON.stringify({ kind, change, hmrTransactions: f.probe.hmrTransactions, before: { uid: f.before.uid, stamp: f.before.stamp }, after: { uid: after.uid, stamp: after.stamp }, first: f.first, second, starts: f.probe.starts, cleanups: f.probe.cleanups }));
  if (change === 'main') {
    assert.notEqual(after.stamp, f.before.stamp);
    assert.notEqual(second.rev, f.first.rev, 'new subscriber must not reuse the previous manifest data');
    assert.deepEqual(second.data, f.value('manifest-1.0.10'));
    assert.equal(f.probe.starts, 2); assert.equal(f.probe.cleanups, 1);
    assert.deepEqual(f.messages.filter(m => m.t === 'end'), [{ t: 'end', sub: 'old', reason: 'not-found' }]);
  } else {
    assert.equal(after.stamp, f.before.stamp); assert.equal(second.rev, f.first.rev);
    assert.equal(f.probe.starts, 1); assert.equal(f.probe.cleanups, 0);
    assert.deepEqual(second.data, f.first.data);
  }
});

for (const mode of ['late', 'queued', 'withdrawn']) test(`panel ${mode} data retires its manifest owner`, { skip: !prefix, timeout: 8000 }, async t => {
  const f = await fixture(t);
  const oldEmit = f.probe.emitters[0];
  let releaseFlush;
  if (mode === 'queued') {
    const gate = Promise.withResolvers(), schedule = globalThis.setTimeout;
    let held = 0;
    // Gate only the real flush callback scheduled synchronously by this emit.
    // Restore the timer API before HMR; even a slow watcher must finish before
    // that callback runs. Other cases retain completely uncontrolled timers.
    const hold = t.mock.method(globalThis, 'setTimeout', (callback, delay, ...args) => {
      held++;
      return schedule(() => { void gate.promise.then(() => callback(...args)); }, delay);
    });
    try { oldEmit({ text: 'old queued value' }); } finally { hold.mock.restore(); }
    assert.equal(held, 1, 'only the native flush callback is gated');
    releaseFlush = gate.resolve;
  }
  await f.changeManifest('main', '1.0.10', mode !== 'withdrawn');
  if (mode === 'queued') releaseFlush();
  else oldEmit({ text: 'old late value' });
  const boundary = await f.next(m => m.sub === 'old' && (m.t === 'end' || m.t === 'patch' || m.t === 'data' && m.rev !== f.first.rev));
  console.log(JSON.stringify({ mode, boundary, starts: f.probe.starts, cleanups: f.probe.cleanups, hmrTransactions: f.probe.hmrTransactions }));
  assert.deepEqual(boundary, { t: 'end', sub: 'old', reason: 'not-found' });
  assert.equal(f.probe.cleanups, 1);
  f.subscribe('new');
  const next = await f.next(m => m.sub === 'new');
  if (mode === 'withdrawn') {
    assert.deepEqual(next, { t: 'end', sub: 'new', reason: 'not-found' });
    assert.equal(f.probe.starts, 1, 'withdrawal cannot start another producer');
  } else {
    assert.deepEqual(next.data, { text: 'manifest-1.0.10' });
    assert.notEqual(next.rev, f.first.rev);
    assert.equal(f.probe.starts, 2);
    oldEmit({ text: 'stale after replacement' });
    f.send({ t: 'ping', at: 2 }); await f.next(m => m.t === 'pong' && m.at === 2);
    assert.equal(f.messages.some(m => JSON.stringify(m).includes('stale after replacement')), false);
    assert.equal(f.probe.cleanups, 1);
  }
});

for (const change of [false, true]) test(`panel ${change ? 'obsolete' : 'current'} data rejection affects only its manifest`, { skip: !prefix, timeout: 8000 }, async t => {
  const f = await fixture(t, 'panel', true);
  for (let i = 0; i < 5; i++) f.subscribe(`pending-${i}`, `pending-${i}`);
  f.send({ t: 'ping', at: 1 }); await f.next(m => m.t === 'pong' && m.at === 1);
  assert.equal(f.probe.rejectors.length, 5);
  // No pending producer emits or flushes. Let the boot changed timer finish;
  // then a manifest-only watcher transaction need not retire those feeds yet.
  await delay(350);
  assert.equal(f.core.changedTimer, undefined);
  const dirtyEvents = f.probe.dirtyEvents;
  if (change) await f.changeManifest('main', '1.0.10');
  f.subscribe('healthy', 'healthy');
  const fresh = await f.next(m => m.t === 'data' && m.sub === 'healthy');
  const after = f.core.plugin(PKG);
  assert.equal(after.uid, f.before.uid);
  assert.equal(f.core.registration(PKG, 'panels', 'info'), f.registration);
  if (change) assert.notEqual(after.stamp, f.before.stamp);
  else assert.equal(after.stamp, f.before.stamp);
  assert.deepEqual(fresh.data, { text: `manifest-${change ? '1.0.10' : '1.0.0'}` });
  assert.equal(f.probe.dirtyEvents, dirtyEvents);
  assert.equal(f.core.changedTimer, undefined);
  assert.equal([...f.core.feeds.values()].filter(feed => feed.scope.sessionId.startsWith('pending-')).length, 5);
  assert.equal(f.core.health.get(PKG)?.total ?? 0, 0);
  for (const reject of f.probe.rejectors) reject(Error('data failure from original manifest'));
  await immediate();
  f.send({ t: 'ping', at: 2 }); await f.next(m => m.t === 'pong' && m.at === 2);
  const h = f.core.health.get(PKG);
  const health = { total: h?.total ?? 0, consecutive: h?.consecutive ?? 0, degraded: h?.degraded ?? false };
  const healthyEnd = f.messages.find(m => m.t === 'end' && m.sub === 'healthy');
  f.subscribe('after-errors', 'after-errors');
  const subsequent = await f.next(m => m.sub === 'after-errors');
  console.log(JSON.stringify({ change, hmrTransactions: f.probe.hmrTransactions, before: { uid: f.before.uid, stamp: f.before.stamp }, after: { uid: after.uid, stamp: after.stamp }, fresh, health, healthyEnd, subsequent }));
  if (change) {
    assert.deepEqual(health, { total: 0, consecutive: 0, degraded: false }, 'old manifest errors cannot degrade the current producer');
    assert.equal(healthyEnd, undefined);
    assert.deepEqual(subsequent.data, { text: 'manifest-1.0.10' });
    assert.equal(f.messages.filter(m => m.t === 'end' && m.sub.startsWith('pending-') && m.reason === 'not-found').length, 5);
  } else {
    assert.deepEqual(health, { total: 5, consecutive: 5, degraded: true });
    assert.deepEqual(healthyEnd, { t: 'end', sub: 'healthy', reason: 'degraded' });
    assert.deepEqual(subsequent, { t: 'end', sub: 'after-errors', reason: 'degraded' });
  }
});
