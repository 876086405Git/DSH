// Run against the prepared, patched runtime. No full Host, package manager or model request.
import test from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs';
import { createRequire } from 'node:module';
import { join, resolve, sep } from 'node:path';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';
import { Worker } from 'node:worker_threads';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
if (!prefix) throw new Error('Set DSH_TEST_PREFIX or DSH_PREFIX to the prepared runtime');
const base = join(resolve(prefix), 'node_modules/@deepseek-ai');
const installedRequire = createRequire(join(base, 'dsh/package.json'));
const load = name => import(pathToFileURL(installedRequire.resolve('@deepseek-ai/' + name)));
const [{ Context }, { createRuntimeResolution, PluginPackages, mountRootInclude, recomposeProfile }, { default: Loader }] = await Promise.all([
  load('cordis'), load('dsh-app-boot'), load('cordis-plugin-loader'),
]);
const name = '@fixture/engine-package';

async function fixture(t, { declaration, linked = false, localState = 'installed' } = {}) {
  const root = fs.mkdtempSync(join(tmpdir(), 'profile-root-installation-'));
  let ctx;
  t.after(async () => {
    await ctx?.fiber.dispose();
    fs.rmSync(root, { recursive: true, force: true });
  });
  const home = join(root, 'home');
  const dir = join(home, 'profiles/web');
  const installation = join(root, 'installation/node_modules');
  const anchor = join(installation, '@fixture/dsh/package.json');
  function put(path, packageName, version, extra = {}) {
    fs.mkdirSync(path, { recursive: true });
    fs.writeFileSync(join(path, 'package.json'), JSON.stringify({
      name: packageName, version, main: './index.js', ...extra,
    }));
    fs.writeFileSync(join(path, 'index.js'), 'module.exports = {};\n');
    return path;
  }
  put(join(installation, '@fixture/dsh'), '@fixture/dsh', '2.0.0', {
    dependencies: { [name]: '2.0.0' },
  });
  const fresh = put(join(installation, name), name, '2.0.0');
  const local = join(dir, 'node_modules', name);
  const old = put(linked ? join(root, 'external-copy') : local, name, '1.0.0');
  if (localState === 'absent') fs.rmSync(old, { recursive: true });
  if (localState === 'no-manifest') fs.unlinkSync(join(old, 'package.json'));
  if (linked) {
    fs.mkdirSync(join(dir, 'node_modules/@fixture'), { recursive: true });
    fs.symlinkSync(old, local, 'dir');
  }
  put(dir, 'fixture-profile', '1.0.0', declaration ? {
    [declaration]: { [name]: 'file:' + old },
  } : {});
  const profile = { dir, layers: [], skippedBundles: [] };
  const resolution = await createRuntimeResolution({ installAnchor: anchor, profile, home });
  ctx = new Context();
  await ctx.plugin(PluginPackages, { resolution });
  const selected = parent => ctx.pluginPackages.packageOf(name, pathToFileURL(parent).href);
  return { root, dir, old, fresh, resolution, selected, put, rootURL: dir + sep, ctx, profile, home, anchor };
}

test('an undeclared old root copy yields to installation, while third-party dependencies keep their lookup', async t => {
  const f = await fixture(t);
  assert.equal(f.selected(f.rootURL).dir, f.fresh);
  assert.equal(f.selected(f.rootURL).version, '2.0.0');
  const consumer = f.put(join(f.dir, 'node_modules/consumer'), 'consumer', '1.0.0', {
    dependencies: { [name]: '1.0.0' },
  });
  assert.equal(f.selected(join(consumer, 'index.js')).dir, f.old, 'hoisted dependency stays local');
  const privateConsumer = f.put(join(f.dir, 'node_modules/private-consumer'), 'private-consumer', '1.0.0');
  const privateCopy = f.put(join(privateConsumer, 'node_modules', name), name, '1.0.0');
  assert.equal(f.selected(join(privateConsumer, 'index.js')).dir, privateCopy, 'private dependency stays local');
});

test('each direct declaration category retains the old profile package', async t => {
  for (const declaration of ['dependencies', 'peerDependencies', 'optionalDependencies']) {
    await t.test(declaration, async t => {
      const f = await fixture(t, { declaration });
      assert.equal(fs.realpathSync(f.selected(f.rootURL).dir), f.old);
      assert.equal(f.selected(f.rootURL).version, '1.0.0');
    });
  }
});

test('current external links retain the old package, including the explicit file: layout used by r7', async t => {
  for (const declaration of [undefined, 'dependencies']) {
    await t.test(declaration ?? 'undeclared external link', async t => {
      const f = await fixture(t, { declaration, linked: true });
      assert.equal(fs.realpathSync(f.selected(f.rootURL).dir), f.old);
      assert.equal(f.selected(f.rootURL).version, '1.0.0');
    });
  }
});

test('a declared package installed after the generation keeps its first root lookup', async t => {
  const f = await fixture(t, { declaration: 'dependencies', localState: 'absent' });
  f.put(f.old, name, '1.0.0');
  assert.equal(f.selected(f.rootURL).dir, f.old);
  assert.equal(f.selected(f.rootURL).version, '1.0.0');
});

test('a declared local directory without a manifest does not silently become the installed package', async t => {
  const f = await fixture(t, { declaration: 'dependencies', localState: 'no-manifest' });
  assert.equal(f.selected(f.rootURL), undefined);
});

test('plain resolution tables keep their existing installed declarations', async t => {
  const f = await fixture(t, { declaration: 'dependencies' });
  const { declaredPackageNames: omitted, ...table } = f.resolution;
  f.ctx.pluginPackages.replace(table);
  assert.equal(f.selected(f.rootURL).dir, f.old);
});

test('a bundle-bound root row keeps the bundle copy before profile and installation choices', async t => {
  const f = await fixture(t, { declaration: 'dependencies' });
  const bundle = f.put(join(f.dir, 'node_modules/fixture-bundle'), 'fixture-bundle', '1.0.0', {
    dependencies: { [name]: '3.0.0' },
  });
  const bound = f.put(join(bundle, 'node_modules', name), name, '3.0.0');
  f.profile.layers.push({
    packageName: 'fixture-bundle', packageDir: bundle,
    patchPaths: [], patches: [{ insert: [{ id: 'bound-row', name }] }],
  });
  const next = await createRuntimeResolution({ installAnchor: f.anchor, profile: f.profile, home: f.home });
  f.ctx.pluginPackages.replace(next);
  assert.equal(f.selected(f.rootURL).dir, bound);
  assert.equal(f.selected(f.rootURL).version, '3.0.0');
});

test('declarations without installed packages do not change the installed-only local names contract', async t => {
  const f = await fixture(t);
  const names = ['dependency-not-installed', 'peer-not-installed', 'optional-not-installed'];
  const fields = ['dependencies', 'peerDependencies', 'optionalDependencies'];
  const manifest = JSON.parse(fs.readFileSync(join(f.dir, 'package.json'), 'utf8'));
  for (let i = 0; i < fields.length; i++) manifest[fields[i]] = { [names[i]]: '*' };
  fs.writeFileSync(join(f.dir, 'package.json'), JSON.stringify(manifest));
  const next = await f.resolution.computeLatestResolution();
  assert.deepEqual([...next.declaredPackageNames], names);
  assert.deepEqual([...next.localPackageNames], []);
});

test('a declaration-only recompose publishes once and releases the previous root package cache', async t => {
  const f = await fixture(t, { localState: 'absent' });
  f.ctx.baseUrl = pathToFileURL(f.rootURL).href;
  f.ctx.provide('profileContext', { ...f.profile, home: f.home, installAnchor: f.anchor, overlayPaths: [] });
  await f.ctx.plugin(Loader);
  const main = join(f.dir, 'cordis.yml');
  fs.writeFileSync(main, '[]\n');
  await mountRootInclude(f.ctx, main);
  await f.ctx.loader.await();
  const service = f.ctx.pluginPackages[Symbol.for('cordis.original')] ?? f.ctx.pluginPackages;
  assert.equal(f.selected(f.rootURL).dir, f.fresh);
  const beforeCache = service.packages;
  const before = service.resolution;
  const replace = t.mock.method(service, 'replace');
  const manifest = JSON.parse(fs.readFileSync(join(f.dir, 'package.json'), 'utf8'));
  manifest.dependencies = { [name]: '*' };
  fs.writeFileSync(join(f.dir, 'package.json'), JSON.stringify(manifest));
  await recomposeProfile(f.ctx, [], 'fixture');
  assert.equal(replace.mock.callCount(), 1);
  assert.deepEqual(service.resolution.entries, before.entries);
  assert.deepEqual(service.resolution.localPackageNames, []);
  assert.deepEqual(service.resolution.declaredPackageNames, [name]);
  assert.notEqual(service.packages, beforeCache);
  const publishedCache = service.packages;
  await recomposeProfile(f.ctx, [], 'fixture');
  assert.equal(replace.mock.callCount(), 1, 'unchanged tables retain the published generation');
  assert.equal(service.packages, publishedCache);
  f.put(f.old, name, '1.0.0');
  assert.equal(f.selected(f.rootURL).dir, f.old, 'the first lookup after late installation observes the declaration');
  fs.rmSync(f.old, { recursive: true });
  delete manifest.dependencies;
  fs.writeFileSync(join(f.dir, 'package.json'), JSON.stringify(manifest));
  await recomposeProfile(f.ctx, [], 'fixture');
  assert.equal(replace.mock.callCount(), 2);
  assert.deepEqual(service.resolution.declaredPackageNames, []);
  assert.equal(f.selected(f.rootURL).dir, f.fresh);
});

async function resolveInWorker(t, f) {
  const probe = join(f.root, 'resolve-worker.mjs');
  fs.writeFileSync(probe, `
    import { parentPort, workerData, getEnvironmentData, threadId } from 'node:worker_threads';
    import { createRequire } from 'node:module';
    await import(workerData.bootstrap);
    const { requireBuiltin } = createRequire(workerData.boot)('node-addon-require-builtin');
    const loader = requireBuiltin('internal/modules/esm/loader').getOrInitializeCascadedLoader();
    const resolved = 'getOrCreateModuleJob' in loader
      ? loader.resolveSync(workerData.parent, { specifier: workerData.name, attributes: {} })
      : loader.resolveSync(workerData.name, workerData.parent, {});
    const resolution = getEnvironmentData('@deepseek-ai/dsh-app-boot/profile-resolution').resolution;
    parentPort.postMessage({ url: resolved.url, declared: resolution.declaredPackageNames, local: resolution.localPackageNames, threadId });
  `);
  const worker = new Worker(pathToFileURL(probe), { workerData: {
    bootstrap: pathToFileURL(join(base, 'dsh-app-boot/lib/worker/profile-resolution-bootstrap.js')).href,
    boot: join(base, 'dsh-app-boot/lib/index.js'), parent: pathToFileURL(f.rootURL).href, name,
  } });
  t.after(() => worker.terminate());
  const output = await new Promise((resolve, reject) => {
    worker.once('message', resolve);
    worker.once('error', reject);
    worker.once('exit', code => { if (code !== 0) reject(new Error('worker exit ' + code)); });
  });
  assert(output.threadId > 0);
  return output;
}

test('real Workers apply root precedence to inherited current and older plain resolution tables', async t => {
  await t.test('undeclared physical copy yields to installation', async t => {
    const f = await fixture(t);
    const result = await resolveInWorker(t, f);
    assert.equal(result.url, pathToFileURL(join(f.fresh, 'index.js')).href);
    assert.deepEqual(result.declared, []);
  });
  await t.test('declared late installation stays local', async t => {
    const f = await fixture(t, { declaration: 'dependencies', localState: 'absent' });
    f.put(f.old, name, '1.0.0');
    const result = await resolveInWorker(t, f);
    assert.equal(result.url, pathToFileURL(join(f.old, 'index.js')).href);
    assert.deepEqual(result.declared, [name]);
    assert.deepEqual(result.local, []);
  });
  await t.test('older plain table retains its installed declaration', async t => {
    const f = await fixture(t, { declaration: 'dependencies' });
    const { declaredPackageNames: omitted, ...table } = f.resolution;
    f.ctx.pluginPackages.replace(table);
    const result = await resolveInWorker(t, f);
    assert.equal(result.url, pathToFileURL(join(f.old, 'index.js')).href);
    assert.equal(result.declared, undefined);
    assert.deepEqual(result.local, [name]);
  });
});
