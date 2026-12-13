import test from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, writeFile, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { promisify } from 'node:util';

const prefix = resolve(process.env.OHOS_TEST_DSH_PREFIX);
const caseName = process.env.DSH_FORGE_GH_CASE;

async function observe(ohos) {
  assert.equal(process.platform === 'openharmony', ohos);
  if (ohos) assert.equal(globalThis.WebAssembly, undefined);
  const packageFile = name => join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js');
  const { boot } = await import(pathToFileURL(packageFile('dsh-app-boot')));
  const { ForgeService } = await import(pathToFileURL(packageFile('dsh-experimental-forge')));
  const directory = await mkdtemp(join(tmpdir(), 'dsh-forge-gh-'));
  const executable = join(directory, 'controlled-gh.mjs');
  const callsFile = join(directory, 'calls.jsonl');
  const main = join(directory, 'cordis.yml');
  let ctx;
  try {
    await writeFile(executable, `#!${process.execPath}\nimport { appendFileSync } from 'node:fs';\nappendFileSync(${JSON.stringify(callsFile)}, JSON.stringify(process.argv.slice(2)) + '\\n');\nprocess.stdout.write('controlled gh: authenticated\\n');\n`, { mode: 0o700 });
    await writeFile(main, '[]\n');
    ctx = await boot('dsh', main, [{ insert: [
      { id: 'forge', name: pathToFileURL(packageFile('dsh-experimental-forge')).href },
      { id: 'forge-github', name: pathToFileURL(packageFile('dsh-experimental-forge-github')).href,
        config: { ghCommand: executable, hosts: ['github.com'], timeoutMs: 2000, maxOutputBytes: 8192 } },
    ] }]);
    assert(ctx.forge instanceof ForgeService);
    const ref = ctx.forge.changeRequestFromUrl('https://github.com/example/project/pull/1');
    assert(ref);
    const readiness = await ctx.forge.readiness(ref.repository, new AbortController().signal);
    const read = ohos ? await ctx.forge.readDescription(ref, new AbortController().signal) : undefined;
    await ctx.fiber.dispose();
    ctx = undefined;
    let calls = [];
    try {
      calls = (await readFile(callsFile, 'utf8')).trim().split('\n').filter(Boolean).map(JSON.parse);
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
    }
    return { ohos, readiness, read, calls };
  } finally {
    await ctx?.fiber.dispose();
    await rm(directory, { recursive: true, force: true });
  }
}

async function isolatedCase(ohos) {
  // The outer gate is native; only this child installs the real spawn-denying preload.
  const flags = ['--unhandled-rejections=strict', '--expose-internals', '--experimental-import-meta-resolve'];
  if (ohos) flags.push('--jitless', '--import', fileURLToPath(new URL('../../ohos/sim/preload.mjs', import.meta.url)));
  const { stdout, stderr } = await promisify(execFile)(process.execPath, [...flags, fileURLToPath(import.meta.url)], {
    env: { ...process.env, DSH_FORGE_GH_CASE: ohos ? 'ohos' : 'native',
      DSH_GO_OHOS_SIM_PLATFORM: ohos ? 'openharmony' : '', DSH_GO_OHOS_SIM_ADDONS: '[]' },
    timeout: 5000,
  });
  const observed = JSON.parse(stdout);
  // Denied attempts are expected here; the canary records actual executions separately.
  const diagnostics = stderr.trim().split('\n').filter(Boolean).map(line => {
    assert(line.startsWith('[ohos-sim] '), line);
    return JSON.parse(line.slice('[ohos-sim] '.length));
  });
  assert(diagnostics.every(item => item.category === 'spawn' && item.operation === 'child_process.spawn'));
  if (!ohos) assert.deepEqual(diagnostics, []);
  console.log(JSON.stringify({ forgeGhObservation: observed, blockedSpawnAttempts: diagnostics.length }));
  return observed;
}

if (caseName) {
  assert(['native', 'ohos'].includes(caseName));
  console.log(JSON.stringify(await observe(caseName === 'ohos')));
} else {
  test('non-OH public forge readiness retains the real configured gh invocation', { timeout: 10000 }, async () => {
    const observed = await isolatedCase(false);
    assert.deepEqual(observed.readiness, { state: 'ready', message: null, signIn: null });
    assert.deepEqual(observed.calls, [['auth', 'status', '--hostname', 'github.com']]);
  });

  test('OH public forge readiness reports unavailable without starting configured gh', { timeout: 10000 }, async () => {
    const observed = await isolatedCase(true);
    assert.equal(observed.readiness.state, 'unavailable');
    assert.equal(observed.readiness.signIn, null);
    assert.equal(typeof observed.readiness.message, 'string');
    assert.equal(observed.read.code, 'unavailable');
    assert.equal(typeof observed.read.message, 'string');
    assert.deepEqual(observed.calls, []);
  });
}
