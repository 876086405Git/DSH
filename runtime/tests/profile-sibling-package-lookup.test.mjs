import assert from 'node:assert/strict';
import { mkdir, mkdtemp, realpath, rm, writeFile } from 'node:fs/promises';
import Module from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
test('安装包的同级依赖共用父清单的查找器', {
  skip: !prefix && '请设置 DSH_PREFIX 指向已准备的引擎',
}, async t => {
  const { createRuntimeResolution } = await import(pathToFileURL(
    join(resolve(prefix), 'node_modules/@deepseek-ai/dsh-app-boot/lib/index.js')));
  const root = await mkdtemp(join(tmpdir(), 'profile-sibling-lookup-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const pkg = join(root, 'pkg');
  const anchor = join(pkg, 'package.json');
  for (const name of ['first', 'second']) {
    const dir = join(pkg, 'node_modules', name);
    await mkdir(dir, { recursive: true });
    await writeFile(join(dir, 'package.json'), JSON.stringify({ name, version: '1.0.0' }));
  }
  await writeFile(anchor, JSON.stringify({
    name: 'fixture', version: '1.0.0', dependencies: { first: '*', second: '*' },
  }));
  const canonical = await realpath(pkg);
  const parents = t.mock.method(Module, '_nodeModulePaths');
  const result = await createRuntimeResolution({ installAnchor: anchor, home: root });
  assert.deepEqual(result.entries.map(entry => entry.name), ['fixture', 'first', 'second']);
  assert.equal(parents.mock.calls.filter(call => call.arguments[0] === canonical).length, 1);
});

test('profile bundle dependency closure also reuses each parent resolver within one computation', {
  skip: !prefix && '请设置 DSH_PREFIX 指向已准备的引擎',
}, async t => {
  const { createRuntimeResolution } = await import(pathToFileURL(
    join(resolve(prefix), 'node_modules/@deepseek-ai/dsh-app-boot/lib/index.js')));
  const root = await mkdtemp(join(tmpdir(), 'profile-bundle-siblings-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const installation = join(root, 'installation'), dir = join(root, 'home/profiles/web');
  const bundle = join(dir, 'node_modules/sample-bundle');
  const anchor = join(installation, 'package.json');
  await mkdir(installation, { recursive: true });
  await mkdir(bundle, { recursive: true });
  await writeFile(anchor, JSON.stringify({ name: 'fixture', version: '1.0.0' }));
  await writeFile(join(dir, 'package.json'), JSON.stringify({ name: 'profile' }));
  await writeFile(join(bundle, 'package.json'), JSON.stringify({ name: 'sample-bundle', version: '1.0.0', dependencies: { first: '*', second: '*' } }));
  for (const name of ['first', 'second', 'third']) {
    const child = join(bundle, 'node_modules', name);
    await mkdir(child, { recursive: true });
    await writeFile(join(child, 'package.json'), JSON.stringify({ name, version: '1.0.0', ...(name === 'first' ? { dependencies: { third: '*' } } : {}) }));
  }
  const profile = { dir, layers: [{ packageName: 'sample-bundle', packageDir: bundle, patches: [], patchPaths: [] }], skippedBundles: [] };
  const canonical = await realpath(bundle), first = await realpath(join(bundle, 'node_modules/first'));
  const parents = t.mock.method(Module, '_nodeModulePaths');
  for (const count of [1, 2]) {
    const result = await createRuntimeResolution({ installAnchor: anchor, profile, home: join(root, 'home') });
    assert.deepEqual(result.entries.filter(row => row.scope === 'profile').map(row => row.name), ['first', 'second', 'third']);
    assert.equal(parents.mock.calls.filter(call => call.arguments[0] === canonical).length, count);
    assert.equal(parents.mock.calls.filter(call => call.arguments[0] === first).length, count);
  }
});
