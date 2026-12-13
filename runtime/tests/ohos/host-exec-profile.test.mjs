// Linux profile/argv capture plus the real strict preload; the observer exits
// before the actual DSH CLI runs. This does not start a Host or an SSH service.
// DSH_PREFIX is a composed payload. Native inputs are the existing Linux test
// fixtures: DSH_GO_OHOS_NATIVE_LIBRARY_DIR and DSH_OHOS_PUBLICATION_FIXTURE.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmod, copyFile, mkdir, mkdtemp, readFile, realpath, rm, stat, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { after, before, test } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '../../..');
const bundle = '@deepseek-ai/dsh-client-ui-exec-host';
const cleanEnv = { PATH: `${dirname(process.execPath)}:/usr/bin:/bin`, LANG: 'C.UTF-8' };
const report = { node: process.version, scope: 'Linux Host argv/profile capture and strict pre-CLI observation; no Host/SSH/device run',
  builds: [], captures: [], launches: [], cleanup: [] };
let work, prefix, native, publication, drivers, observer, workerEntry, template;

function run(file, args, options = {}) {
  const result = spawnSync(file, args, { encoding: 'utf8', timeout: 15000, maxBuffer: 2 * 1024 * 1024,
    env: cleanEnv, ...options });
  return { command: [file, ...args], status: result.status, signal: result.signal,
    error: result.error?.message ?? null, stdout: result.stdout, stderr: result.stderr };
}

function succeeded(result) {
  assert.equal(result.error, null, result.error ?? 'child process setup');
  assert.equal(result.signal, null, result.stderr);
  assert.equal(result.status, 0, result.stderr || result.stdout);
}

async function bytes(path) {
  try { return await readFile(path, 'utf8'); }
  catch (error) { if (error.code === 'ENOENT') return null; throw error; }
}

const observerSource = `
import { writeFileSync, existsSync } from 'node:fs';
import { Worker, isMainThread } from 'node:worker_threads';
if (isMainThread) {
  const config = JSON.parse(process.env.OHOS_EXEC_PROFILE_CASE);
  writeFileSync(config.entered, 'entered\\n');
  const observed = { argv: process.argv.slice(2), entry: process.argv[1], platform: process.platform,
    wasmAbsent: typeof WebAssembly === 'undefined',
    network: !!globalThis[Symbol.for('dsh.go.ohos.net')]?.globalDispatcherApi,
    publication: !!globalThis[Symbol.for('dsh.go.ohos.publication')],
    nodeWorkerPreload: globalThis[Symbol.for('dsh.go.ohos.nodeWorker.preload')] };
  try {
    if (config.worker) {
      const worker = new Worker(config.worker, { argv: ['web'],
        env: { ...process.env, DSH_HOME: config.sentinel } });
      observed.worker = await new Promise((resolve, reject) => {
        let message;
        const timer = setTimeout(() => { void worker.terminate(); reject(Error('ordinary Worker did not exit')); }, 5000);
        worker.once('message', value => { message = value; });
        worker.once('error', error => { clearTimeout(timer); void worker.terminate(); reject(error); });
        worker.once('exit', code => { clearTimeout(timer);
          if (code !== 0 || !message) reject(Error('ordinary Worker exit ' + code));
          else resolve({ ...message, exitCode: code });
        });
      });
      observed.workerHomeExistsAfterExit = existsSync(config.sentinel);
    }
    writeFileSync(config.observed, JSON.stringify(observed));
    await globalThis[Symbol.for('dsh.go.ohos.net')].dispatcher.destroy();
    process.exit(0);
  } catch (error) { console.error(error); process.exit(1); }
}
`;

const workerSource = `
import { existsSync } from 'node:fs';
import { parentPort, isMainThread } from 'node:worker_threads';
const observed = { ran: true, isMainThread, home: process.env.DSH_HOME,
  homeExists: existsSync(process.env.DSH_HOME), execArgv: process.execArgv,
  platform: process.platform, wasmAbsent: typeof WebAssembly === 'undefined',
  nodeWorkerPreload: globalThis[Symbol.for('dsh.go.ohos.nodeWorker.preload')] };
await globalThis[Symbol.for('dsh.go.ohos.net')].dispatcher.destroy();
parentPort.postMessage(observed);
parentPort.close();
`;

before(async () => {
  assert.ok(process.env.DSH_PREFIX, 'DSH_PREFIX is required');
  assert.ok(process.env.DSH_GO_OHOS_NATIVE_LIBRARY_DIR, 'DSH_GO_OHOS_NATIVE_LIBRARY_DIR is required');
  assert.ok(process.env.DSH_OHOS_PUBLICATION_FIXTURE, 'DSH_OHOS_PUBLICATION_FIXTURE is required');
  prefix = await realpath(process.env.DSH_PREFIX);
  native = await realpath(process.env.DSH_GO_OHOS_NATIVE_LIBRARY_DIR);
  publication = await realpath(process.env.DSH_OHOS_PUBLICATION_FIXTURE);
  assert.equal(process.versions.node, JSON.parse(await readFile(join(prefix, 'runtime/ohos/node-version.json'), 'utf8')));
  work = await mkdtemp(join(tmpdir(), 'host-exec-profile-'));
  observer = join(work, 'observe-before-cli.mjs');
  workerEntry = join(work, 'ordinary-worker.mjs');
  await writeFile(observer, observerSource);
  await writeFile(workerEntry, workerSource);
  const core = join(root, 'app/ohos/entry/src/main/cpp');
  drivers = {};
  for (const mode of ['ohos', 'ios']) {
    const driver = join(work, `host-profile-${mode}`);
    const result = run(process.env.CXX || 'c++', ['-std=c++17', '-Wall', '-Wextra', '-Werror',
      ...(mode === 'ios' ? ['-DDSH_IOS_HOST'] : []), '-I', core, join(core, 'host_core.cpp'),
      join(here, 'host-profile.cc'), '-pthread', '-o', driver], { timeout: 60000 });
    report.builds.push({ mode, ...result }); succeeded(result); drivers[mode] = driver;
  }
  // Only HostCore's path validation uses these names; no iOS binary is loaded.
  const frameworks = join(work, 'framework-path-fixture');
  for (const [name, source] of [['DshFlock', 'libdsh_flock.so'], ['DshRequireBuiltin', 'libdsh_require_builtin.so']]) {
    await mkdir(join(frameworks, `${name}.framework`), { recursive: true });
    await copyFile(join(native, source), join(frameworks, `${name}.framework`, name));
  }
  drivers.iosNative = frameworks;
  const { PROFILE_TEMPLATES } = await import(pathToFileURL(join(prefix,
    'node_modules/@deepseek-ai/dsh-official-bundles/lib/index.js')).href);
  template = [...PROFILE_TEMPLATES.web.bundles];
  if (!template.includes(bundle)) template.push(bundle);
});

after(async () => {
  if (work) await rm(work, { recursive: true, force: true });
  if (process.env.OHOS_EXEC_PROFILE_REPORT) {
    await writeFile(process.env.OHOS_EXEC_PROFILE_REPORT, JSON.stringify(report, null, 2) + '\n');
  }
});

async function fixture(t, label, { safe = false, ios = false } = {}) {
  const directory = await mkdtemp(join(work, `${label}-`));
  t.after(async () => {
    await rm(directory, { recursive: true, force: true });
    report.cleanup.push({ label, removed: await bytes(join(directory, 'argv.json')) === null });
  });
  const guest = join(directory, 'app/runtime/rootfs');
  const home = join(guest, 'root/.dsh'), workspace = join(guest, 'root/workspace'), cache = join(directory, 'cache');
  for (const path of [home, join(guest, 'root/.agents'), workspace, cache]) await mkdir(path, { recursive: true });
  const capturedPath = join(directory, 'argv.json');
  const capture = run(drivers[ios ? 'ios' : 'ohos'], [prefix, guest, home, workspace, cache,
    ios ? drivers.iosNative : native, capturedPath, ...(safe ? ['safe'] : [])]);
  report.captures.push({ label, ios, safe, ...capture }); succeeded(capture);
  const argv = JSON.parse(await readFile(capturedPath, 'utf8'));
  const environment = JSON.parse(await readFile(`${capturedPath}.env.json`, 'utf8'));
  assert.equal(argv.filter(value => value === '--import').length, 1);
  assert.equal(argv[1], '--jitless');
  assert.equal(argv[3], join(prefix, 'runtime/ohos/preload.mjs'));
  assert.equal(argv[4], join(prefix, 'node_modules/@deepseek-ai/dsh/lib/bin.js'));
  const profile = join(home, 'profiles', safe ? 'dsh-app-safe' : 'web');
  const manifest = join(profile, 'package.json');
  const rowBytes = await readFile(join(home, 'ohos-host.patch.json'), 'utf8');
  const rows = JSON.parse(rowBytes);
  report.captures.at(-1).observed = { argv, environment, rows };
  let sequence = 0;
  return { home, profile, manifest, argv, rows,
    async seed(value, raw) {
      await mkdir(profile, { recursive: true });
      await writeFile(manifest, raw ?? JSON.stringify(value) + '\n');
      await chmod(manifest, 0o640);
    },
    read: async () => JSON.parse(await readFile(manifest, 'utf8')),
    async start({ worker = false } = {}) {
      assert.equal(ios, false, 'the iOS macro fixture must never run Node');
      const entered = join(directory, `entered-${++sequence}`), observed = join(directory, `observed-${sequence}.json`);
      const sentinel = join(directory, 'worker-home-must-not-exist');
      const env = { ...cleanEnv, ...environment, NODE_OPTIONS: '--max-old-space-size=256',
        LD_PRELOAD: `${join(native, 'libdsh_host.so')}:${publication}`,
        DSH_GO_OHOS_SIM_PLATFORM: 'openharmony',
        DSH_GO_OHOS_SIM_ADDONS: JSON.stringify(['libdsh_workspace_grants.so', 'libdsh_flock.so', 'libdsh_require_builtin.so'].map(name => join(native, name))),
        OHOS_EXEC_PROFILE_CASE: JSON.stringify({ entered, observed, ...(worker ? { worker: workerEntry, sentinel } : {}) }) };
      // Keep the captured DSH entry/arguments. Only test instrumentation surrounds the sole product import.
      const result = run(process.execPath, [argv[1], '--import', join(root, 'runtime/ohos/sim/preload.mjs'),
        ...argv.slice(2, 4), '--import', observer, ...argv.slice(4)], { env, cwd: workspace });
      const observedBytes = await bytes(observed);
      const record = { label, sequence, environment: env, ...result, observerEntered: await bytes(entered) !== null,
        observed: observedBytes === null ? null : JSON.parse(observedBytes), manifest: await bytes(manifest) };
      report.launches.push(record);
      return record;
    },
  };
}

function observed(result) {
  succeeded(result); assert.equal(result.observerEntered, true); assert.ok(result.observed);
  assert.equal(result.observed.platform, 'openharmony');
  assert.equal(result.observed.wasmAbsent, true);
  assert.equal(result.observed.network, true);
  assert.equal(result.observed.publication, true);
  assert.equal(result.observed.nodeWorkerPreload, 1);
  return result.observed;
}

test('HostCore enables app execution hosts in both OH profiles and leaves the iOS macro row unchanged', async t => {
  const captures = [];
  for (const ios of [false, true]) for (const safe of [false, true]) {
    const f = await fixture(t, `rows-${ios ? 'ios' : 'ohos'}-${safe ? 'safe' : 'normal'}`, { ios, safe });
    captures.push({ ios, row: f.rows.flatMap(row => row.insert ?? []).find(row => row.id === 'dsh-go-bridge') });
    assert.equal(f.rows.some(row => row.id === 'hmr' && row.disabled === true), safe);
  }
  for (const { ios, row } of captures) {
    assert.ok(row);
    assert.equal(row.config?.appExecHosts, ios ? undefined : true);
  }
});

test('normal startup only appends the missing bundle and keeps custom fields, mode and repeat bytes', async t => {
  const f = await fixture(t, 'custom');
  const old = { name: 'custom-web', private: true, extra: { keep: [1, false] }, dependencies: { custom: '1.0.0' },
    dsh: { custom: true, profile: { custom: 'kept', bundles: ['custom-first', '@deepseek-ai/dsh-web-app', 'custom-last'] } } };
  await f.seed(old); observed(await f.start());
  assert.deepEqual(await f.read(), { ...old, dsh: { ...old.dsh, profile: { ...old.dsh.profile, bundles: [...old.dsh.profile.bundles, bundle] } } });
  assert.equal((await stat(f.manifest)).mode & 0o777, 0o640);
  const once = await readFile(f.manifest); observed(await f.start());
  assert.deepEqual(await readFile(f.manifest), once);
});

test('a profile already containing the bundle keeps its exact original bytes', async t => {
  const f = await fixture(t, 'already-present');
  const original = `{ "dsh": { "profile": { "bundles": ["first", "${bundle}", "last"] } } }\n`;
  await f.seed(undefined, original); observed(await f.start());
  assert.equal(await readFile(f.manifest, 'utf8'), original);
});

test('a fresh profile receives the official web template and the execution-host bundle', async t => {
  const f = await fixture(t, 'fresh'); observed(await f.start());
  assert.notEqual(await bytes(f.manifest), null, 'preload must prepare the fresh profile before CLI entry');
  assert.deepEqual((await f.read()).dsh.profile.bundles, template);
});

test('a malformed normal manifest prevents the observer and keeps the original bytes', async t => {
  const f = await fixture(t, 'malformed'); await f.seed(undefined, '{broken');
  const result = await f.start();
  assert.equal(await readFile(f.manifest, 'utf8'), '{broken');
  assert.equal(result.error, null); assert.equal(result.signal, null);
  assert.notEqual(result.status, 0, 'malformed profile must stop startup');
  assert.match(result.stderr, /SyntaxError/);
  assert.equal(result.observerEntered, false);
});

test('safe startup resets only its rescue profile, then appends and consumes the reset arguments', async t => {
  const f = await fixture(t, 'safe', { safe: true });
  const web = join(f.home, 'profiles/web'); await mkdir(web, { recursive: true });
  const webManifest = '{"dsh":{"profile":{"bundles":["normal-custom"]}},"extra":true}\n';
  const webOverlay = '[{"id":"web-only","disabled":true}]\n';
  await writeFile(join(web, 'package.json'), webManifest); await writeFile(join(web, 'cordis.patch.yml'), webOverlay);
  await f.seed({ dependencies: { rescueCustom: '1.0.0' }, dsh: { profile: { bundles: ['old-rescue'] } } });
  await writeFile(join(f.profile, 'cordis.patch.yml'), '[{"id":"old-rescue"}]\n');
  const args = f.argv.slice(5); args.splice(2, 2);
  for (let i = 0; i < 2; i++) {
    const result = observed(await f.start());
    assert.equal(await readFile(join(web, 'package.json'), 'utf8'), webManifest);
    assert.equal(await readFile(join(web, 'cordis.patch.yml'), 'utf8'), webOverlay);
    assert.deepEqual(await f.read(), { name: 'dsh-profile-dsh-app-safe', private: true, dependencies: {},
      dsh: { profile: { bundles: template } } });
    assert.deepEqual(result.argv, args);
    assert.doesNotMatch(await readFile(join(f.profile, 'cordis.patch.yml'), 'utf8'), /old-rescue/);
  }
});

test('an ordinary Worker inherits the sole preload without creating its independent DSH_HOME', async t => {
  const f = await fixture(t, 'ordinary-worker');
  const result = observed(await f.start({ worker: true }));
  assert.deepEqual({ ran: result.worker.ran, isMainThread: result.worker.isMainThread, exitCode: result.worker.exitCode,
    homeExists: result.worker.homeExists, after: result.workerHomeExistsAfterExit },
  { ran: true, isMainThread: false, exitCode: 0, homeExists: false, after: false });
  assert.ok(result.worker.execArgv.includes(join(prefix, 'runtime/ohos/preload.mjs')));
  assert.equal(result.worker.platform, 'openharmony');
  assert.equal(result.worker.wasmAbsent, true);
  assert.equal(result.worker.nodeWorkerPreload, 1);
});
