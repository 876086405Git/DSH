// Real profile, package ownership, Loader, HMR and ConfigEditor from DSH_PREFIX.
// Temporary packages and launcher readiness are controlled inputs. Requests use
// the bridge handler directly; this does not exercise HTTP, App or mobile hosts.
import assert from 'node:assert/strict';
import {AsyncLocalStorage, createHook} from 'node:async_hooks';
import {mkdtemp, mkdir, readFile, writeFile, symlink, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import test from 'node:test';
import {createPluginConfig} from '../bridge/dsh-go-bridge/lib/plugin-config.js';

assert(process.env.DSH_PREFIX, 'DSH_PREFIX must name a prepared runtime');
const modules = join(resolve(process.env.DSH_PREFIX), 'node_modules');
const moduleFile = name => pathToFileURL(join(modules, '@deepseek-ai', name, 'lib/index.js'));
const {boot, loadProfileDirectory, createRuntimeResolution, PluginPackages, readProfilePatches} =
  await import(moduleFile('dsh-app-boot'));
const {withFileLock} = await import(moduleFile('dsh-atomic-write'));
const original = service => service?.[Symbol.for('cordis.original')] ?? service;
const base = '/dsh-go/v1/plugin-config';

async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), 'bridge-config-lifecycle-'));
  let ctx;
  t.after(async () => {
    try {await ctx?.fiber.dispose();}
    finally {await rm(root, {recursive: true, force: true});}
  });
  const home = join(root, 'home'), install = join(root, 'installation');
  const dir = join(home, 'profiles', 'fixture'), extra = join(root, 'extra');
  for (const path of [home, install, dir, extra]) await mkdir(path, {recursive: true});
  await symlink(modules, join(root, 'node_modules'), 'junction');
  await symlink(modules, join(install, 'node_modules'), 'junction');
  await mkdir(join(dir, 'node_modules'));
  await symlink(install, join(dir, 'node_modules', 'fixture-host'), 'junction');
  await symlink(extra, join(dir, 'node_modules', 'fixture-extra'), 'junction');
  const save = (path, data) => writeFile(path, JSON.stringify(data));
  const schema = "import z from '@deepseek-ai/schemastery';\nexport const Config=z.object({count:z.number().default(1)});\nexport function apply(){}\n";
  await save(join(install, 'package.json'), {name: 'fixture-host', version: '1.0.0', type: 'module',
    exports: {'.': './index.js', './package.json': './package.json'},
    dependencies: {'@deepseek-ai/dsh-config-editor': '0.3.0-rc.1',
      '@deepseek-ai/dsh-plugin-manager': '0.3.0-rc.1', '@deepseek-ai/dsh-hmr': '0.3.0-rc.1',
      '@deepseek-ai/cordis-plugin-timer': '1.3.0'},
    dsh: {bundle: {patch: 'cordis.patch.json'}}});
  await writeFile(join(install, 'index.js'), "export const name='fixture-core';\n" + schema);
  await save(join(install, 'cordis.patch.json'), [{insert: [
    {id: 'fixture-core', name: 'fixture-host'},
    {id: 'config-editor', name: '@deepseek-ai/dsh-config-editor'},
    {id: 'plugin-manager', name: '@deepseek-ai/dsh-plugin-manager'},
    {id: 'timer', name: '@deepseek-ai/cordis-plugin-timer'},
    {id: 'hmr', name: '@deepseek-ai/dsh-hmr', config: {root: []}},
  ]}]);
  await save(join(extra, 'package.json'), {name: 'fixture-extra', version: '1.0.0', type: 'module',
    exports: {'.': './index.js'}, dsh: {bundle: {patch: 'cordis.patch.json'}}});
  await writeFile(join(extra, 'index.js'), "export const name='fixture-extra';\n" + schema);
  await save(join(extra, 'cordis.patch.json'), [{insert: [
    {id: 'fixture-extra', name: 'fixture-extra', config: {count: 3}},
  ]}]);
  const manifestPath = join(dir, 'package.json'), patchPath = join(dir, 'cordis.patch.yml');
  await save(manifestPath, {name: 'fixture-profile', private: true,
    dependencies: {'fixture-extra': 'file:' + extra},
    dsh: {profile: {bundles: ['fixture-host', 'fixture-extra']}}});
  await save(patchPath, []);
  await save(join(dir, 'cordis.yml'), []);
  const installAnchor = join(install, 'package.json');
  const profile = loadProfileDirectory('dsh', dir, installAnchor);
  assert.deepEqual(profile.skippedBundles, []);
  const resolution = await createRuntimeResolution({installAnchor, profile, home});
  const facts = {name: 'fixture', dir, home, installAnchor, cwd: root, patchPath,
    startedBundles: profile.layers.map(layer => layer.packageName), overlayPaths: [], telemetryDisabledEnv: '1'};
  const readyCallbacks = new Set();
  ctx = await boot('dsh', join(dir, 'cordis.yml'), readProfilePatches('dsh', facts, profile), async scope => {
    scope.provide('profileContext', facts);
    scope.provide('appReady', {onReady(callback) {
      readyCallbacks.add(callback); return () => readyCallbacks.delete(callback);
    }});
    await scope.plugin(PluginPackages, {resolution});
  });
  assert(ctx.get('hmr'), 'real HMR must be active');
  for (const callback of readyCallbacks) callback();
  await ctx.hmr.applicationReady;
  await ctx.hmr.runExclusive(async () => {});
  let config;
  await ctx.plugin({name: 'bridge-config-probe', apply(scope) {
    config = createPluginConfig(scope, {
      readBody: req => Buffer.from(JSON.stringify(req.body)),
      send: (res, status, body) => Object.assign(res, {status, body}),
    });
  }});
  const request = async (method = 'GET', body, id = 'fixture-extra') => {
    const res = {};
    assert.equal(await config.handle({method, body, headers: {'content-type': 'application/json'}, resume() {}}, res, base + '/' + id), true);
    return res;
  };
  assert.equal((await request('GET', undefined, 'fixture-core')).status, 403);
  const entry = [...ctx.loader.entries()].find(item => item.options.id === 'fixture-extra');
  return {ctx, entry, request, save, patchPath, manifestPath};
}

for (const replaceEditor of [false, true]) {
  test(`queued plugin config edit ${replaceEditor ? 'rejects a replaced editor' : 'survives ordinary lock contention'}`, {timeout: 15000}, async t => {
    const f = await fixture(t), hmr = original(f.ctx.hmr);
    const before = await f.request();
    assert.equal(before.status, 200);
    assert.equal(before.body.writable, true);
    const editor = original(f.ctx.configEditor), fiber = f.entry.fiber;
    const editorEntry = [...f.ctx.loader.entries()].find(item => item.options.id === 'config-editor');
    const editorFiber = editorEntry.fiber;
    const held = Promise.withResolvers(), release = Promise.withResolvers(), waiting = Promise.withResolvers();
    const holder = withFileLock(f.manifestPath, async () => {held.resolve(); await release.promise;});
    const requests = new AsyncLocalStorage();
    let observed = false, queued;
    const hook = createHook({init(_id, type) {
      if (observed || requests.getStore() !== 'queued-edit' || type !== 'Timeout') return;
      const stack = new Error().stack ?? '';
      if (!stack.includes('withFileLock') || !stack.includes('/dsh-atomic-write/')) return;
      observed = true;
      // Observe the real lock retry without replacing any service or method.
      waiting.resolve(hmr.executing.getStore());
    }});
    const input = {revision: before.body.revision, ops: [{op: 'set', path: ['count'], value: 4}]};
    try {
      await held.promise;
      hook.enable();
      queued = requests.run('queued-edit', () => f.request('POST', input));
      const store = await Promise.race([waiting.promise, queued.then(value => {
        throw new Error('request settled before file-lock contention: ' + JSON.stringify(value));
      })]);
      assert.equal(store, undefined, 'the queued request must leave HMR available');
      if (replaceEditor) {
        await f.save(f.patchPath, [{id: 'config-editor', config: {generation: 1}}]);
        // Use the public profile reload transaction; the automatic watcher runs
        // this same reconciliation after its write-stabilization delay.
        await hmr.runExclusive(() => hmr.reconcileProfile());
        assert.notEqual(original(f.ctx.configEditor), editor);
        assert.equal(editorEntry.fiber, editorFiber);
        assert.deepEqual(editorEntry.options.config, {generation: 1});
      } else {
        assert.equal(original(f.ctx.configEditor), editor);
      }
      assert.equal(f.entry.fiber, fiber);
      assert.equal((await f.request()).body.revision, before.body.revision);
      const bytes = await readFile(f.patchPath);
      release.resolve();
      await holder;
      const response = await queued;
      assert.equal(response.status, replaceEditor ? 409 : 200, JSON.stringify(response.body));
      if (replaceEditor) {
        assert.equal(response.body.error.code, 'conflict');
        assert.deepEqual(await readFile(f.patchPath), bytes);
        const refreshed = await f.request();
        assert.equal(refreshed.body.value.count, 3);
        assert.equal(refreshed.body.revision, before.body.revision);
        const retry = await f.request('POST', {...input, revision: refreshed.body.revision});
        assert.equal(retry.status, 200, JSON.stringify(retry.body));
      }
      assert.equal((await f.request()).body.value.count, 4);
      assert.equal(original(f.ctx.configEditor).configuration().find(row => row.entry === f.entry).override.count, 4);
    } finally {
      release.resolve();
      await holder;
      await queued;
      hook.disable();
    }
  });
}
