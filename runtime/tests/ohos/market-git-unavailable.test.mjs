import test from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, mkdir, writeFile, readFile, readdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { delimiter, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { promisify } from 'node:util';

const prefix = resolve(process.env.OHOS_TEST_DSH_PREFIX);
const caseName = process.env.DSH_MARKET_GIT_CASE;

async function observe(ohos) {
  assert.equal(process.platform === 'openharmony', ohos);
  if (ohos) assert.equal(globalThis.WebAssembly, undefined);
  const packageFile = name => join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js');
  const { boot } = await import(pathToFileURL(packageFile('dsh-app-boot')));
  const { PluginManager } = await import(pathToFileURL(packageFile('dsh-plugin-manager')));
  const { default: PluginMarket } = await import(pathToFileURL(packageFile('dsh-plugin-market')));
  const { RemoteError } = await import(pathToFileURL(packageFile('dsh-typert-protocol')));
  const directory = await mkdtemp(join(tmpdir(), 'dsh-market-git-'));
  const profile = join(directory, 'profile'), cache = join(directory, 'cache');
  const callsFile = join(directory, 'calls.jsonl'), main = join(profile, 'cordis.yml');
  const index = 'git+https://git.example.test/owner/plugins.git';
  const previousPath = process.env.PATH;
  let ctx;
  try {
    await mkdir(profile);
    await writeFile(main, '[]\n');
    await writeFile(join(profile, 'package.json'), JSON.stringify({ name: 'ohos-market-profile',
      private: true, dependencies: {}, dsh: { profile: { bundles: [] } } }));
    await writeFile(join(directory, 'git'), `#!${process.execPath}\nrequire('node:fs').appendFileSync(${JSON.stringify(callsFile)}, JSON.stringify(process.argv.slice(2)) + '\\n');\nprocess.exit(1);\n`, { mode: 0o700 });
    process.env.PATH = directory + delimiter + previousPath;
    ctx = await boot('dsh', main, [{ insert: [
      { id: 'manager', name: pathToFileURL(packageFile('dsh-plugin-manager')).href,
        config: { registry: 'https://registry.example.test', fallbackRegistries: [] } },
      { id: 'market', name: pathToFileURL(packageFile('dsh-plugin-market')).href,
        config: { indexes: [index], detailCacheDir: cache, detailGitTimeoutMs: 2000 } },
    ] }], c => c.provide('profileContext', {
      name: 'web', cwd: profile, dir: profile, home: directory,
      installAnchor: join(prefix, 'node_modules/@deepseek-ai/dsh/package.json'),
      patchPath: join(profile, 'cordis.patch.yml'), overlayPaths: [], startedBundles: [], telemetryDisabledEnv: '1',
    }));
    assert(ctx.pluginManager instanceof PluginManager);
    assert(ctx.pluginMarket instanceof PluginMarket);
    const error = await ctx.pluginMarket.search(index, { sort: { kind: 'index' }, offset: 0, limit: 10 })
      .then(() => undefined, error => error);
    assert(error instanceof RemoteError);
    assert.equal(error.code, 'plugin-market/fetch-failed');
    assert.equal(error.details.reason, 'Git is unavailable on the Host');
    const indexes = ctx.pluginMarket.listIndexes();
    assert.deepEqual(indexes, [{ url: index, error: error.message }]);
    await ctx.fiber.dispose(); ctx = undefined;
    let calls = [];
    try {
      calls = (await readFile(callsFile, 'utf8')).trim().split('\n').filter(Boolean).map(JSON.parse);
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
    }
    assert.deepEqual(await readdir(cache), [], 'failed reads release locks and remove partial clones');
    return { ohos, failure: { code: error.code, message: error.message, details: error.details }, calls };
  } finally {
    process.env.PATH = previousPath;
    await ctx?.fiber.dispose();
    await rm(directory, { recursive: true, force: true });
  }
}

async function isolatedCase(ohos) {
  // Only the child installs the real process-denying preload; the canary records executions.
  const flags = ['--unhandled-rejections=strict', '--expose-internals', '--experimental-import-meta-resolve'];
  if (ohos) flags.push('--jitless', '--import', fileURLToPath(new URL('../../ohos/sim/preload.mjs', import.meta.url)));
  const { stdout, stderr } = await promisify(execFile)(process.execPath, [...flags, fileURLToPath(import.meta.url)], {
    env: { ...process.env, DSH_MARKET_GIT_CASE: ohos ? 'ohos' : 'native',
      DSH_GO_OHOS_SIM_PLATFORM: ohos ? 'openharmony' : '', DSH_GO_OHOS_SIM_ADDONS: '[]' },
    timeout: 5000,
  });
  const observed = JSON.parse(stdout);
  const diagnostics = stderr.trim().split('\n').filter(Boolean).map(line => {
    assert(line.startsWith('[ohos-sim] '), line);
    return JSON.parse(line.slice('[ohos-sim] '.length));
  });
  assert(diagnostics.every(item => item.category === 'spawn' && item.operation === 'child_process.spawn'));
  if (!ohos) assert.deepEqual(diagnostics, []);
  console.log(JSON.stringify({ marketGitObservation: observed, blockedSpawnAttempts: diagnostics.length }));
  return observed;
}

if (caseName) {
  assert(['native', 'ohos'].includes(caseName));
  console.log(JSON.stringify(await observe(caseName === 'ohos')));
} else {
  test('non-OH public market still starts git before reporting its failure', { timeout: 10000 }, async () => {
    const observed = await isolatedCase(false);
    assert.equal(observed.calls.length, 1);
    assert.equal(observed.calls[0].at(-1), '--version');
  });

  test('OH public market reports git unavailable without starting a process', { timeout: 10000 }, async () => {
    const observed = await isolatedCase(true);
    assert.deepEqual(observed.calls, []);
  });
}
