import assert from 'node:assert/strict';
import fs from 'node:fs';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
test('同一同步预检只读一次引擎版本，下一次预检重新读取', {
  skip: !prefix && '请设置 DSH_PREFIX 指向已准备的引擎',
}, async t => {
  const boot = join(resolve(prefix), 'node_modules/@deepseek-ai/dsh-app-boot');
  const { prepareProfileEntries } = await import(pathToFileURL(join(boot, 'lib/index.js')));
  const ownManifest = fs.realpathSync(join(boot, 'package.json'));
  const root = await mkdtemp(join(tmpdir(), 'profile-runtime-version-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const profile = join(root, 'profile');
  await mkdir(profile);
  const entries = ['a', 'b'].map(name => ({ id: name, name }));
  for (const { name } of entries) {
    await writeFile(join(root, name + '.json'), JSON.stringify({ name, version: '1.0.0' }));
  }
  const services = {
    profileContext: { dir: profile },
    pluginPackages: { packageOf: name => ({ manifestPath: join(root, name + '.json') }) },
  };
  const ctx = { get: name => services[name] };
  const reads = t.mock.method(fs, 'readFileSync');
  const valid = t.mock.method(createRequire(join(boot, 'package.json'))('semver'), 'valid');
  for (const expected of [1, 2]) {
    const prepared = prepareProfileEntries(ctx, entries, pathToFileURL(profile + '/').href);
    assert.deepEqual(prepared.map(row => row.disabled === true), [false, false]);
    assert.equal(reads.mock.calls.filter(call => call.arguments[0] === ownManifest).length, expected);
    assert.equal(valid.mock.callCount(), 3 * expected, 'each call validates the runtime getter once and its two explicit uses');
  }
});

test('preflight without a located manifest never reads or validates the runtime version', {
  skip: !prefix && '请设置 DSH_PREFIX 指向已准备的引擎',
}, async t => {
  const boot = join(resolve(prefix), 'node_modules/@deepseek-ai/dsh-app-boot');
  const { prepareProfileEntries } = await import(pathToFileURL(join(boot, 'lib/index.js')));
  const ownManifest = fs.realpathSync(join(boot, 'package.json'));
  const root = await mkdtemp(join(tmpdir(), 'profile-preflight-empty-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const services = { profileContext: { dir: root }, pluginPackages: { packageOf: () => undefined } };
  const ctx = { get: name => services[name] };
  const reads = t.mock.method(fs, 'readFileSync');
  const valid = t.mock.method(createRequire(join(boot, 'package.json'))('semver'), 'valid');
  assert.deepEqual(prepareProfileEntries(ctx, [], pathToFileURL(root + '/').href), []);
  assert.equal(prepareProfileEntries(ctx, [{ id: 'missing', name: 'not-installed' }], pathToFileURL(root + '/').href).length, 1);
  assert.equal(reads.mock.calls.filter(call => call.arguments[0] === ownManifest).length, 0);
  assert.equal(valid.mock.callCount(), 0);
});
