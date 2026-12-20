// Regression tests for host lifecycle decoupling (B1-B4):
// - B1: cold host / passive rooms presence refresh never launches unrequested backend.detect()
// - B2: WslScanner fast mode skips reg.exe; run.mjs does not block spawn on OS env probes
// - B3: run.mjs honors stop file before RESTART/delay and wakes promptly during retry sleep;
//       hub.busy() guards installs; hub.dispose() bounds stuck probes; server.close() drops keep-alive sockets
// - B4: claimHost runs before Gateway creates identity.json; GET /dsh-go/v1/dsh caps cold --version wait;
//       refreshAutostart stays bounded when OS login-item tooling hangs
import assert from 'node:assert/strict';
import childProcess, { execFile } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { request as httpRequest } from 'node:http';
import { syncBuiltinESMExports } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { CliEnvironmentManager } from '../agent-host/lib/agents/cli-env.js';
import { WslScanner } from '../agent-host/lib/agents/wsl-scan.js';
import { Node } from '../agent-host/lib/hive/node.js';
import { startAgentHost } from '../agent-host/lib/server.js';
import { refreshAutostart } from '../agent-host/lib/service/autostart.js';

const execFileAsync = promisify(execFile);
const WINDOWS = process.platform === 'win32';
const RUNNER_SRC = fileURLToPath(new URL('../agent-host/lib/service/run.mjs', import.meta.url));
const tick = () => new Promise(resolve => setImmediate(resolve));

function makeDir(t, prefix = 'agent-host-decouple-') {
  const dir = mkdtempSync(join(tmpdir(), prefix));
  t.after(async () => {
    await delay(50);
    rmSync(dir, { recursive: true, force: true, maxRetries: 15, retryDelay: 150 });
  });
  return dir;
}

test('B1: passive peers.around() and cold Rooms load never trigger full backend.detect()', async t => {
  const dataRoot = makeDir(t);
  let detectCalls = 0;
  const backend = id => ({
    id,
    descriptor: { label: id },
    async detect() {
      detectCalls += 1;
      return { installed: true };
    },
  });
  const hub = new AgentHub({
    dataRoot,
    peers: [],
    load: async () => ({
      CLAUDE_SDK_VERSION: '0.9.9',
      claudeBackend: backend('claude'),
      codexBackend: backend('codex'),
      ACP_PRESETS: [],
      createAcpBackend: spec => backend(`acp:${spec.key}`),
      useClaudeSdkModule() {},
      closeAllCodexHubs() {},
    }),
  });
  t.after(() => hub.dispose());

  // Wait past Rooms' 120ms look() debounce on cold start with zero rooms.
  await hub.rooms.ready;
  await delay(200);
  assert.equal(detectCalls, 0, 'cold host with no rooms must not trigger backend.detect()');

  // Even when peers.around({ passive: true }) runs explicitly (as Rooms.#tellHere does), it must not probe.
  const around = await hub.peers.around({ passive: true });
  assert.deepEqual(around.agents, []);
  assert.equal(detectCalls, 0, 'passive presence refresh must not trigger backend.detect()');

  // When a remote paired peer actually connects on Hive, the host discovers and advertises its real agents once.
  const remote = new Node('remote-peer');
  let left, right;
  left = hub.node.link(remote.id, frame => queueMicrotask(() => right.receive(frame)));
  right = remote.link(hub.node.id, frame => queueMicrotask(() => left.receive(frame)));
  t.after(() => { left.down(); right.down(); });
  for (let i = 0; i < 80; i += 1) {
    const here = [...hub.node.feed('hive').entries.values()].map(([, body]) => body.here).findLast(Boolean);
    if (here?.agents?.length === 3) break;
    await delay(25);
  }
  const advertised = [...hub.node.feed('hive').entries.values()].map(([, body]) => body.here).findLast(Boolean);
  assert.deepEqual(advertised?.agents?.map(a => a.id).sort(), ['acp:dsh', 'claude', 'codex']);
  assert.equal(detectCalls, 3, 'remote peer connection triggers discovery once across all backends');
});

test('B2: WslScanner fast mode preserves cold/rescan availability while skipping repeat reg.exe calls', async t => {
  const root = makeDir(t);
  let regCalls = 0;
  let wslCalls = 0;
  let regOutput = '    DistributionName    REG_SZ    Ubuntu\r\n';
  const scanner = new WslScanner({
    dataRoot: root,
    platform: 'win32',
    runReg: async () => { regCalls += 1; return regOutput; },
    runWsl: async () => { wslCalls += 1; return { ok: true, stdout: Buffer.alloc(0), elapsedMs: 1 }; },
  });
  // Truly cold (no memory or disk cache): queries reg.exe once so Phase 2 knows WSL is available.
  const cold = await scanner.scan({ fast: true });
  assert.equal(cold.available, true);
  assert.equal(cold.distros[0].name, 'Ubuntu');
  assert.equal(cold.distros[0].state, 'asleep');
  assert.equal(regCalls, 1);
  assert.equal(wslCalls, 0);

  // Subsequent fast scan and fast rescan reuse cached registry distros without spawning reg.exe or wsl.exe.
  const warm = await scanner.scan({ fast: true });
  const warmRescan = await scanner.scan({ fast: true, refresh: true });
  assert.equal(warm.available, true);
  assert.equal(warmRescan.available, true);
  assert.equal(regCalls, 1);
  assert.equal(wslCalls, 0);

  // Non-WSL machine caches empty list for fast scans, expires after LXSS_TTL_MS,
  // and manual fast rescan (also forwarded through AgentHub.listSnapshot) re-checks immediately.
  const nonWslRoot = makeDir(t);
  let now = 1_700_000_000_000;
  let nonWslRegCalls = 0;
  let hasDistro = false;
  const nonWsl = new WslScanner({
    dataRoot: nonWslRoot,
    platform: 'win32',
    now: () => now,
    runReg: async () => { nonWslRegCalls += 1; return hasDistro ? '    DistributionName    REG_SZ    Debian\r\n' : ''; },
    runWsl: async () => { wslCalls += 1; return { ok: true, stdout: Buffer.alloc(0), elapsedMs: 1 }; },
  });
  assert.equal((await nonWsl.scan({ fast: true })).available, false);
  assert.equal((await nonWsl.scan({ fast: true })).available, false);
  assert.equal(nonWslRegCalls, 1);

  // Forwarding `refresh: true` from AgentHub.listSnapshot({ mode: 'fast', refresh: true }) re-queries empty cache immediately.
  const stubCliEnv = new CliEnvironmentManager({ platform: 'win32', home: nonWslRoot, execPath: process.execPath, runReg: async () => '', existsSync: () => false });
  const wslHub = new AgentHub({
    dataRoot: nonWslRoot,
    cliEnv: stubCliEnv,
    wslScanner: nonWsl,
    load: async () => ({
      CLAUDE_SDK_VERSION: '0.9.9',
      claudeBackend: { id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: false }) },
      codexBackend: { id: 'codex', descriptor: { label: 'Codex' }, detect: async () => ({ installed: false }) },
      ACP_PRESETS: [],
    }),
  });
  t.after(() => wslHub.dispose());
  hasDistro = true;
  const hubRescan = await wslHub.listSnapshot({ mode: 'fast', refresh: true });
  assert.equal(hubRescan.wsl?.available, true);
  assert.equal(hubRescan.wsl?.distros[0].name, 'Debian');
  assert.equal(nonWslRegCalls, 2);
  assert.equal(wslCalls, 0);

  // Automatic fast scan keeps non-empty cache even past LXSS_TTL_MS, while empty cache expires after LXSS_TTL_MS.
  now += 20_000;
  assert.equal((await nonWsl.scan({ fast: true })).available, true);
  assert.equal(nonWslRegCalls, 2);
  const expiringRoot = makeDir(t);
  let expNow = 1_700_000_000_000;
  let expRegCalls = 0;
  let expHasDistro = false;
  const expiring = new WslScanner({
    dataRoot: expiringRoot,
    platform: 'win32',
    now: () => expNow,
    runReg: async () => { expRegCalls += 1; return expHasDistro ? '    DistributionName    REG_SZ    Ubuntu\r\n' : ''; },
    runWsl: async () => { wslCalls += 1; return { ok: true, stdout: Buffer.alloc(0), elapsedMs: 1 }; },
  });
  assert.equal((await expiring.scan({ fast: true })).available, false);
  assert.equal(expRegCalls, 1);
  expHasDistro = true;
  expNow += 15_000;
  assert.equal((await expiring.scan({ fast: true })).available, true);
  assert.equal(expRegCalls, 2);
  assert.equal(wslCalls, 0);

  // Fresh scanner with persisted disk cache runs fast mode with ZERO reg.exe and ZERO wsl.exe calls.
  writeFileSync(join(root, 'wsl-scan-cache.json'), JSON.stringify({
    version: 1,
    distros: { Ubuntu: { probedAt: 123, clis: [{ backendId: 'claude', command: 'claude', executablePath: '/usr/bin/claude', source: 'path' }] } },
  }));
  let diskRegCalls = 0;
  const warmDisk = new WslScanner({
    dataRoot: root,
    platform: 'win32',
    runReg: async () => { diskRegCalls += 1; return ''; },
    runWsl: async () => { wslCalls += 1; return { ok: true, stdout: Buffer.alloc(0), elapsedMs: 1 }; },
  });
  const snapshot = await warmDisk.scan({ fast: true });
  assert.equal(snapshot.available, true);
  assert.equal(snapshot.distros[0].name, 'Ubuntu');
  assert.equal(snapshot.distros[0].state, 'asleep');
  assert.equal(snapshot.distros[0].clis.length, 1);
  assert.equal(diskRegCalls, 0);
  assert.equal(wslCalls, 0);
});

test('B2: run.mjs does not spawn shell/reg env probes before starting the host', () => {
  const source = readFileSync(RUNNER_SRC, 'utf8');
  assert.doesNotMatch(source, /shellEnvironment|reg\.exe|DSH_GO_SHELL_PROBE/);
});

test('B3: run.mjs exits immediately when stop file appears before RESTART or during backoff sleep', { timeout: 15_000 }, async t => {
  const root = makeDir(t);
  const runner = join(root, 'run.mjs');
  const countFile = join(root, 'runs.txt');
  const versionDir = join(root, 'versions', 'v1', 'bin');
  mkdirSync(versionDir, { recursive: true });
  writeFileSync(runner, readFileSync(RUNNER_SRC, 'utf8'));
  writeFileSync(join(root, 'state.json'), JSON.stringify({ current: { id: '1', hash: 'v1' } }));

  // Case 1: child writes `stop` and exits RESTART (75); runner must NOT respawn.
  writeFileSync(join(versionDir, 'dsh-go-agents.js'), `
    const fs = require('node:fs');
    const path = require('node:path');
    fs.appendFileSync(${JSON.stringify(countFile)}, 'restart\\n');
    fs.writeFileSync(path.join(${JSON.stringify(root)}, 'stop'), '');
    process.exit(75);
  `);
  await execFileAsync(process.execPath, [runner], { timeout: 5_000 });
  assert.equal(readFileSync(countFile, 'utf8').trim().split('\n').length, 1, 'stop file must override RESTART exit 75');

  // Case 2: child crashes (exit 1); runner enters retry backoff and stop file wakes it well before 1s+2s backoff finishes.
  writeFileSync(countFile, '');
  writeFileSync(join(versionDir, 'dsh-go-agents.js'), `
    const fs = require('node:fs');
    fs.appendFileSync(${JSON.stringify(countFile)}, 'crash\\n');
    process.exit(1);
  `);
  const proc = childProcess.spawn(process.execPath, [runner], { stdio: 'ignore', windowsHide: true });
  const exited = new Promise(resolve => proc.once('exit', code => resolve(code)));
  // Wait until run.mjs has cleared any old stop file, spawned child #1, and observed the first crash.
  for (let i = 0; i < 80 && !readFileSync(countFile, 'utf8').includes('crash'); i += 1) await delay(25);
  assert.ok(readFileSync(countFile, 'utf8').includes('crash'), 'child #1 must have run before writing stop file');
  const stopAt = Date.now();
  writeFileSync(join(root, 'stop'), '');
  const code = await exited;
  const elapsed = Date.now() - stopAt;
  assert.equal(code, 0);
  assert.ok(elapsed < 900, `expected prompt exit on stop file during backoff, got ${elapsed}ms`);
  assert.equal(readFileSync(countFile, 'utf8').trim().split('\n').length, 1);
});

test('B3: hub.dispose() releases a permanently hung background detection after the grace timeout', async t => {
  const dataRoot = makeDir(t);
  let entered;
  const started = new Promise(resolve => { entered = resolve; });
  const never = new Promise(() => {});
  const hub = new AgentHub({
    dataRoot,
    load: async () => ({
      CLAUDE_SDK_VERSION: '0.9.9',
      claudeBackend: { id: 'claude', descriptor: { label: 'Claude' }, detect: () => { entered(); return never; } },
      codexBackend: { id: 'codex', descriptor: { label: 'Codex' }, detect: async () => ({ installed: true }) },
      ACP_PRESETS: [],
    }),
  });
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const listing = hub.list({ only: ['claude'] });
  await started;
  await tick();
  let disposed = false;
  const disposing = hub.dispose().then(() => { disposed = true; });
  await tick();
  assert.equal(disposed, false, 'dispose gives raw probes a bounded grace period');
  t.mock.timers.tick(5_000);
  await disposing;
  assert.equal(disposed, true, 'dispose must not hang forever on a stuck probe');
  t.mock.timers.runAll();
  await listing;
});

test('B3: server.close() finishes promptly even with an idle HTTP keep-alive socket open', { timeout: 10_000 }, async t => {
  const dataRoot = makeDir(t);
  const host = await startAgentHost({
    host: '127.0.0.1',
    dataRoot,
    gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
  });
  const url = new URL(host.url);
  const token = url.searchParams.get('token');
  await new Promise((resolve, reject) => {
    const req = httpRequest(new URL('/dsh-go/v1/agent-host?ping=1', url), {
      headers: { authorization: `Bearer ${token}`, connection: 'keep-alive' },
    }, res => {
      res.resume();
      res.once('end', resolve);
    });
    req.once('error', reject);
    req.end();
  });
  const started = Date.now();
  await host.close();
  assert.ok(Date.now() - started < 2_000, 'keep-alive socket must not stall close()');
});

test('B3: hub.busy() reflects active installs so restart-idle does not interrupt them', async t => {
  const dataRoot = makeDir(t);
  const entered = Promise.withResolvers();
  const release = Promise.withResolvers();
  const gatedCliEnv = new CliEnvironmentManager({
    platform: 'win32',
    home: dataRoot,
    execPath: process.execPath,
    runReg: () => { entered.resolve(); return release.promise; },
    existsSync: () => false,
  });
  const hub = new AgentHub({
    dataRoot,
    cliEnv: gatedCliEnv,
    load: async () => ({
      CLAUDE_SDK_VERSION: '0.9.9',
      claudeBackend: { id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: false }) },
      codexBackend: { id: 'codex', descriptor: { label: 'Codex' }, detect: async () => ({ installed: false }) },
      ACP_PRESETS: [],
    }),
  });
  t.after(() => { release.resolve(''); return hub.dispose(); });
  assert.equal(hub.busy(), false);
  const installing = hub.install('claude');
  await entered.promise;
  assert.equal(hub.busy(), true, 'active install must mark hub busy');
  const disposing = hub.dispose();
  release.resolve('');
  await Promise.all([disposing, installing]);
  assert.equal(hub.busy(), false);
});

test('B4: duplicate host failing claimHost does not create gateway identity.json', { timeout: 10_000 }, async t => {
  const dataRoot = makeDir(t);
  const owner = await startAgentHost({
    host: '127.0.0.1',
    dataRoot,
    gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
  });
  t.after(() => owner.close());
  // Remove owner's gateway dir to prove a rejected duplicate never recreates or mutates it.
  rmSync(join(dataRoot, 'gateway'), { recursive: true, force: true });
  await assert.rejects(
    startAgentHost({
      host: '127.0.0.1',
      dataRoot,
      gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
    }),
    { code: 'already-running' },
  );
  assert.equal(existsSync(join(dataRoot, 'gateway', 'identity.json')), false, 'duplicate host must not run Gateway side effects before claimHost');
});

test('B4: GET /dsh-go/v1/dsh caps slow cold --version probe while keeping it warm for subsequent status', { timeout: 15_000 }, async t => {
  const root = makeDir(t);
  const bin = join(root, 'bin');
  mkdirSync(bin, { recursive: true });
  const script = join(bin, 'dsh.js');
  writeFileSync(script, `
    if (process.argv[2] === '--version') {
      setTimeout(() => console.log('0.9.9-slow'), 3_200);
    }
  `);
  if (WINDOWS) {
    writeFileSync(join(bin, 'dsh.cmd'), `@ECHO off\r\n"${process.execPath}" "${script}" %*\r\n`);
  } else {
    writeFileSync(join(bin, 'dsh'), `#!/bin/sh\nexec "${process.execPath}" "${script}" "$@"\n`, { mode: 0o755 });
  }
  const host = await startAgentHost({
    host: '127.0.0.1',
    dataRoot: join(root, 'data'),
    gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
    dsh: { home: root, env: { PATH: bin } },
  });
  t.after(() => host.close());

  const url = new URL(host.url);
  const started = Date.now();
  const res = await fetch(`${url.origin}/dsh-go/v1/dsh`, {
    headers: { authorization: `Bearer ${url.searchParams.get('token')}` },
  });
  const body = await res.json();
  const elapsed = Date.now() - started;
  assert.equal(res.status, 200);
  assert.equal(body.installed, true);
  assert.equal(body.version, null);
  assert.ok(elapsed < 2_800, `cold GET /dsh-go/v1/dsh should cap version probe, took ${elapsed}ms`);

  // The pending probe continues and populates cache for the next call.
  const full = await host.dsh.status();
  assert.equal(full.version, '0.9.9-slow');
});

test('B4: refreshAutostart passes tight timeoutMs to OS login-item tooling', async t => {
  const seenTimeouts = [];
  t.mock.method(childProcess, 'execFile', (_file, _args, options, done) => {
    seenTimeouts.push(options?.timeout);
    done(null, '', '');
    return { stdin: { end() {} } };
  });
  syncBuiltinESMExports();
  t.after(() => { t.mock.restoreAll(); syncBuiltinESMExports(); });
  await refreshAutostart('/fake/run.mjs', { timeoutMs: 1_234 });
  if (process.platform !== 'darwin') {
    assert.ok(seenTimeouts.length >= 1);
    assert.ok(seenTimeouts.every(ms => ms === 1_234), `expected timeoutMs 1234, got ${JSON.stringify(seenTimeouts)}`);
  }
});
