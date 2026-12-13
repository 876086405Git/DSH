import assert from 'node:assert/strict';
import test from 'node:test';
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const prefix = resolve(process.env.DSH_PREFIX);
const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const { boot } = await load('dsh-app-boot');
const { Peer } = await load('dsh-client-connection');
const { default: Registry } = await load('dsh-typert-registry');
const { default: Access } = await load('dsh-api-remote-access');
const { default: Gateway } = await load('dsh-api-gateway');

// Actual Gateway, Remote service and file operations; no package process is
// needed for an invalid spec or a bundle that was never installed.
for (const strict of [false, true]) {
  test(`plugin mutations retain public Remote arguments (${strict ? 'generated' : 'SRC'})`, async t => {
    const dir = await mkdtemp(join(tmpdir(), 'plugin-manager-remote-'));
    let ctx;
    t.after(async () => { await ctx?.fiber.dispose(); await rm(dir, { recursive: true, force: true }); });
    const home = join(dir, 'home');
    await mkdir(home);
    await writeFile(join(dir, 'package.json'), JSON.stringify({ name: 'fixture-profile', private: true,
      dependencies: {}, dsh: { profile: { bundles: [] } } }));
    const main = join(dir, 'cordis.yml');
    const patchPath = join(dir, 'cordis.patch.yml');
    const manager = process.env.DSH_MANAGER_MODULE ?? join(prefix, 'node_modules/@deepseek-ai/dsh-plugin-manager/lib/index.js');
    const rows = [{ insert: [{ id: 'manager', name: pathToFileURL(manager).href }] }];
    await writeFile(main, '[]\n');
    await writeFile(patchPath, JSON.stringify(rows));
    ctx = await boot('dsh', main, rows, context => context.provide('profileContext', {
      dir, home, installAnchor: join(prefix, 'node_modules/@deepseek-ai/dsh/package.json'),
      patchPath, overlayPaths: [], startedBundles: [], telemetryDisabledEnv: '1',
      packageManager: { command: 'pnpm', env: {} },
    }));
    await ctx.plugin(Registry).await();
    await ctx.plugin(Access).await();
    await ctx.plugin(Gateway, {}).await();
    if (strict) {
      const { TYPERT } = await import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai/dsh-plugin-manager/lib/typert.host.js')));
      ctx.typert.register(TYPERT);
    }
    const peer = new Peer(ctx, { principal: { kind: 'owner' } });
    for (const [endpoint, args, code] of [
      ['pluginManager/installBundle', { spec: '', options: {} }, 'invalid-spec'],
      ['pluginManager/removeBundle', { name: 'fixture-not-installed' }, 'not-removable'],
    ]) {
      const result = await ctx.typertGateway.dispatchRpc(endpoint, { args }, new AbortController().signal, peer);
      assert.equal(result.ok, true, JSON.stringify(result));
      assert.equal(result.value.application, 'failed');
      assert.equal(result.value.error.code, code);
      assert.equal(result.value.changed, false);
      assert.equal(result.value.packageResult, undefined);
      const privateArgs = endpoint.endsWith('/installBundle')
        ? { expectedInstalled: { name: 'fixture-not-installed', version: '1.0.0' } }
        : { selection: { enabled: true } };
      const extra = await ctx.typertGateway.dispatchRpc(endpoint, { args: { ...args, ...privateArgs } }, new AbortController().signal, peer);
      assert.equal(extra.ok, false, 'internal update state must not become an accepted wire field');
      assert.equal(extra.error.code, 'gateway/arguments-invalid');
    }
  });
}
