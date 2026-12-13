import assert from 'node:assert/strict';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';
import { NativeCore } from '../bridge/dsh-go-bridge/lib/native/core.js';
import { LIMITS } from '../bridge/dsh-go-bridge/lib/native/limits.js';

const prefix = process.env.DSH_PREFIX;

test('a plugin loaded through a public package subpath owns its native contributions', {
  skip: !prefix && 'DSH_PREFIX must name the 0.3 runtime', timeout: 15000,
}, async t => {
  const { boot, PluginPackages } = await import(pathToFileURL(join(resolve(prefix),
    'node_modules/@deepseek-ai/dsh-app-boot/lib/index.js')));
  const root = await mkdtemp(join(tmpdir(), 'native-package-lookup-'));
  let ctx, core;
  t.after(async () => {
    await ctx?.fiber.dispose();
    core?.dispose();
    await rm(root, { recursive: true, force: true });
  });
  const name = '@native-fixture/subpath';
  const dir = join(root, 'node_modules', name);
  await mkdir(dir, { recursive: true });
  await writeFile(join(dir, 'package.json'), JSON.stringify({
    name, version: '1.0.0', type: 'module', exports: { './native': './native.js' },
    dshGo: { v: 1, title: 'Subpath plugin', contributes: {
      panels: [{ id: 'info', title: 'Info' }],
    } },
  }));
  await writeFile(join(dir, 'native.js'), `export function apply(ctx) {
    ctx.dshGo.panel('info', { view: { type: 'text', text: 'From the installed plugin' } });
  }\n`);
  const config = join(root, 'cordis.json');
  await writeFile(config, JSON.stringify([{ id: 'fixture', name: name + '/native' }]));
  ctx = await boot('dsh', config, [], async c => {
    await c.plugin(PluginPackages);
    core = new NativeCore(c, LIMITS, 'test');
    c.provide('dshGo', core.service);
  });
  const entry = [...ctx.loader.entries()].find(entry => entry.options.id === 'fixture');
  assert(entry?.fiber, 'the real loader mounted the exported subpath');
  assert.equal(core.plugin(name)?.dir, dir);
  const contribution = core.contributions({ versions: [1], app: '99.0.0', locale: 'en', key: 'fixture' });
  assert.equal(contribution.plugins.length, 1);
  assert.equal(contribution.plugins[0].pkg, name);
  assert.equal(contribution.plugins[0].state, 'ok');
  const registration = core.registration(name, 'panels', 'info');
  assert.deepEqual(registration?.def.view, { type: 'text', text: 'From the installed plugin' });
  await entry.fiber.dispose();
  core.markDirty();
  assert.equal(core.registration(name, 'panels', 'info'), undefined, 'real fiber disposal removes registration');
});
