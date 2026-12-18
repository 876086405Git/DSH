// DSH managed lifecycle, stop/restart HTTP routes, server close({ restart }) behavior,
// ownership protection against killing unrelated/external processes, CLI orphan cleanup,
// and dual-instance status reporting (issues #3907, #3908, #3895).
import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { createDsh, parseWindowsDshProcesses } from '../agent-host/lib/dsh.js';
import { startAgentHost } from '../agent-host/lib/server.js';

const execFileAsync = promisify(execFile);
const TIMEOUT = { timeout: 30_000 };
const WINDOWS = process.platform === 'win32';
const CLI = fileURLToPath(new URL('../agent-host/bin/dsh-go-agents.js', import.meta.url));

function cleanup(t) {
  const undo = [];
  t.after(async () => { for (const fn of undo.reverse()) await fn(); });
  return fn => undo.push(fn);
}

function makeWorkspace(undo) {
  const root = mkdtempSync(join(tmpdir(), 'dsh-lifecycle-test-'));
  const home = join(root, 'home');
  const dataRoot = join(home, '.dsh-go', 'agents');
  mkdirSync(dataRoot, { recursive: true });
  undo(async () => {
    await delay(100);
    rmSync(root, { recursive: true, force: true, maxRetries: 15, retryDelay: 200 });
  });
  return { root, home, dataRoot };
}

function alive(pid) {
  try { process.kill(pid, 0); return true; }
  catch (failure) { return failure.code === 'EPERM'; }
}

async function waitDead(pid, ms = 4000) {
  for (const until = Date.now() + ms; Date.now() < until;) {
    if (!alive(pid)) return true;
    await delay(25);
  }
  return !alive(pid);
}

function writeCountingFakeDsh(dir) {
  const bin = join(dir, 'bin');
  const entryDir = join(bin, 'node_modules', '@deepseek-ai', 'dsh', 'lib');
  const stateFile = join(dir, 'launches.json');
  mkdirSync(entryDir, { recursive: true });
  const entry = join(entryDir, 'bin.js');
  const script = `
const fs = require('node:fs');
const http = require('node:http');
const args = process.argv.slice(2);
if (args[0] === '--version') { console.log('0.3.0-lifecycle'); process.exit(0); }
if (args.join(' ') !== 'web --host 127.0.0.1 --port 0 --no-open') process.exit(2);
const statePath = ${JSON.stringify(stateFile)};
let state = { count: 0, pids: [] };
try { state = JSON.parse(fs.readFileSync(statePath, 'utf8')); } catch {}
state.count += 1;
state.pids.push(process.pid);
fs.writeFileSync(statePath, JSON.stringify(state));
const token = 'launch-token-' + state.count + '-' + process.pid;
const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1');
  if (req.method === 'GET' && url.pathname === '/' && url.searchParams.get('token') === token) {
    res.writeHead(303, { location: './', 'set-cookie': 'dsh-auth-test=v1.ok; Path=/; HttpOnly' });
    res.end();
    return;
  }
  res.statusCode = 401;
  res.end('unauthorized');
});
server.listen(0, '127.0.0.1', () => {
  console.log('dsh web: http://127.0.0.1:' + server.address().port + '/?token=' + encodeURIComponent(token));
});
`;
  writeFileSync(entry, script, { mode: 0o755 });
  if (WINDOWS) {
    writeFileSync(join(bin, 'dsh.cmd'), '@ECHO off\r\nSETLOCAL\r\nSET dp0=%~dp0\r\n"%_prog%" "%dp0%\\node_modules\\@deepseek-ai\\dsh\\lib\\bin.js" %*\r\n');
  } else {
    writeFileSync(join(bin, 'dsh'), `#!/bin/sh\nexec "${process.execPath}" "${entry}" "$@"\n`, { mode: 0o755 });
  }
  return { bin, stateFile };
}

async function api(hostUrl, action) {
  const url = new URL(hostUrl);
  const token = url.searchParams.get('token');
  const response = await fetch(`${url.origin}/dsh-go/v1/dsh`, {
    method: action ? 'POST' : 'GET',
    headers: { authorization: `Bearer ${token}` },
    body: action ? JSON.stringify({ action }) : undefined,
  });
  return { status: response.status, body: await response.json() };
}

async function startStandaloneDsh(undo, pidFile, logFile, token = 'remote-token') {
  const script = `
const http = require('node:http');
const token = ${JSON.stringify(token)};
const s = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1');
  if (req.method === 'GET' && url.pathname === '/' && url.searchParams.get('token') === token) {
    res.writeHead(303, { location: './', 'set-cookie': 'dsh-auth-ext=v1.ok; Path=/; HttpOnly' });
    res.end();
    return;
  }
  res.statusCode = 401;
  res.end();
});
s.listen(0, '127.0.0.1', () => console.log('dsh web: http://127.0.0.1:' + s.address().port + '/?token=' + token));
`;
  const child = spawn(process.execPath, ['-e', script], { stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  undo(async () => {
    try { child.kill('SIGKILL'); } catch { /* gone */ }
    await waitDead(child.pid, 2000);
  });
  let line = '';
  for await (const chunk of child.stdout) {
    line += chunk.toString('utf8');
    if (line.includes('\n')) break;
  }
  const match = /http:\/\/127\.0\.0\.1:(\d+)\/\?token=([^\s]+)/.exec(line);
  assert.ok(match, `standalone fake dsh printed launch line: ${line}`);
  writeFileSync(pidFile, String(child.pid));
  writeFileSync(logFile, line);
  return { pid: child.pid, port: Number(match[1]), token: match[2] };
}

test('POST /dsh-go/v1/dsh exposes stop and restart actions with clean status and process teardown', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, home, dataRoot } = makeWorkspace(undo);
  const { bin } = writeCountingFakeDsh(root);
  const host = await startAgentHost({
    host: '127.0.0.1',
    dataRoot,
    gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
    dsh: { home, env: { PATH: bin }, startMs: 15_000 },
  });
  undo(() => host.close());

  const started = await api(host.url, 'start');
  assert.equal(started.status, 200);
  assert.equal(started.body.running, true);
  assert.equal(started.body.managed, true);
  const firstPid = started.body.pid;
  assert.ok(Number.isInteger(firstPid) && firstPid > 0);
  assert.equal(alive(firstPid), true);

  // Restart stops the previous managed process and spawns a brand new one.
  const restarted = await api(host.url, 'restart');
  assert.equal(restarted.status, 200);
  assert.equal(restarted.body.running, true);
  assert.equal(restarted.body.managed, true);
  assert.notEqual(restarted.body.pid, firstPid);
  assert.notEqual(restarted.body.token, started.body.token);
  assert.equal(await waitDead(firstPid), true, 'previous managed dsh web must be terminated on restart');
  const secondPid = restarted.body.pid;
  assert.equal(alive(secondPid), true);

  // Stop ends the managed process, removes web.pid, and reports stopped=true.
  const stopped = await api(host.url, 'stop');
  assert.equal(stopped.status, 200);
  assert.equal(stopped.body.running, false);
  assert.equal(stopped.body.port, null);
  assert.equal(stopped.body.token, null);
  assert.equal(stopped.body.stopped, true);
  assert.equal(await waitDead(secondPid), true, 'managed dsh web must exit on stop');
  assert.equal(existsSync(join(dataRoot, 'dsh', 'web.pid')), false);

  // Repeating stop is idempotent and reports stopped=false.
  const stoppedAgain = await api(host.url, 'stop');
  assert.equal(stoppedAgain.status, 200);
  assert.equal(stoppedAgain.body.running, false);
  assert.equal(stoppedAgain.body.stopped, false);

  // Restart when DSH is not installed returns 409 not-installed.
  const emptyRoot = makeWorkspace(undo);
  const emptyHost = await startAgentHost({
    host: '127.0.0.1',
    dataRoot: emptyRoot.dataRoot,
    gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
    dsh: { home: emptyRoot.home, env: { PATH: '' }, startMs: 5_000 },
  });
  undo(() => emptyHost.close());
  const missing = await api(emptyHost.url, 'restart');
  assert.equal(missing.status, 409);
  assert.equal(missing.body.error.code, 'not-installed');
});

test('server.close({ restart: true }) keeps managed dsh web alive for handover while close({ restart: false }) stops it', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, home, dataRoot } = makeWorkspace(undo);
  const { bin } = writeCountingFakeDsh(root);
  const dshOpts = { home, env: { PATH: bin }, startMs: 15_000 };
  const gwOpts = { listen: { host: '127.0.0.1', port: 0, discoveryPort: null } };

  const host1 = await startAgentHost({ host: '127.0.0.1', dataRoot, gateway: gwOpts, dsh: dshOpts });
  let host2;
  undo(async () => {
    await host2?.close();
    await host1.close();
  });

  const started = await api(host1.url, 'start');
  assert.equal(started.status, 200);
  const pid = started.body.pid;
  const port = started.body.port;
  const token = started.body.token;
  assert.equal(alive(pid), true);

  // Hot-restart close must preserve the managed dsh web process and its web.pid.
  await host1.close({ restart: true });
  assert.equal(alive(pid), true, 'close({ restart: true }) must keep managed dsh web running');
  assert.equal(existsSync(join(dataRoot, 'dsh', 'web.pid')), true);
  const probe = await fetch(`http://127.0.0.1:${port}/?token=${encodeURIComponent(token)}`, { redirect: 'manual' });
  assert.equal(probe.status, 303);

  // Replacement host reuses the preserved managed dsh web, then real stop terminates it.
  host2 = await startAgentHost({ host: '127.0.0.1', dataRoot, gateway: gwOpts, dsh: dshOpts });
  const status = await api(host2.url);
  assert.equal(status.body.running, true);
  assert.equal(status.body.managed, true);
  assert.equal(status.body.port, port);
  assert.equal(status.body.pid, pid);

  await host2.close({ restart: false });
  assert.equal(await waitDead(pid), true, 'close({ restart: false }) must stop inherited managed dsh web');
  assert.equal(existsSync(join(dataRoot, 'dsh', 'web.pid')), false);
});

test('stop and close never kill external SSH-started dsh web, unrelated recycled PIDs, or another live host\'s dsh web', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, home, dataRoot } = makeWorkspace(undo);
  const { bin } = writeCountingFakeDsh(root);

  // 1) External ~/.dsh-app-remote/web.pid must not be stopped by host stop or host.close().
  const remoteDir = join(home, '.dsh-app-remote');
  mkdirSync(remoteDir, { recursive: true });
  const remote = await startStandaloneDsh(undo, join(remoteDir, 'web.pid'), join(remoteDir, 'web.log'));

  const host = await startAgentHost({
    host: '127.0.0.1',
    dataRoot,
    gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
    dsh: { home, env: { PATH: bin }, startMs: 15_000 },
  });
  undo(() => host.close());

  const before = await api(host.url);
  assert.equal(before.body.running, true);
  assert.equal(before.body.managed, false);
  assert.equal(before.body.port, remote.port);

  const stopRes = await api(host.url, 'stop');
  assert.equal(stopRes.status, 200);
  assert.equal(stopRes.body.stopped, false, 'unmanaged remote dsh web must not be stopped');
  assert.equal(stopRes.body.running, true);
  assert.equal(alive(remote.pid), true);

  await host.close({ restart: false });
  assert.equal(alive(remote.pid), true, 'host close must never kill external .dsh-app-remote dsh web');

  // 2) Stale/recycled web.pid pointing to an unrelated live process must not be killed.
  const bystander = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000);'], { stdio: 'ignore', windowsHide: true });
  undo(async () => {
    try { bystander.kill('SIGKILL'); } catch { /* gone */ }
    await waitDead(bystander.pid, 2000);
  });
  const fakeImposter = http.createServer((req, res) => { res.statusCode = 200; res.end('unrelated'); });
  await new Promise(resolve => fakeImposter.listen(0, '127.0.0.1', resolve));
  undo(() => new Promise(resolve => { fakeImposter.closeAllConnections?.(); fakeImposter.close(resolve); }));

  const staleData = join(root, 'stale-data');
  mkdirSync(join(staleData, 'dsh'), { recursive: true });
  writeFileSync(join(staleData, 'dsh', 'web.pid'), String(bystander.pid));
  writeFileSync(join(staleData, 'dsh', 'web.log'), `dsh web: http://127.0.0.1:${fakeImposter.address().port}/?token=stale\n`);

  const staleDsh = createDsh({ dataRoot: staleData, home: join(root, 'empty-home'), env: { PATH: bin } });
  const staleStop = await staleDsh.stop();
  assert.equal(staleStop.stopped, false);
  assert.equal(alive(bystander.pid), true, 'unrelated recycled PID must not be terminated');
  assert.equal(existsSync(join(staleData, 'dsh', 'web.pid')), false, 'stale web.pid is still cleaned up');

  // 3) A duplicate host failing claimHost must NOT stop the live owner's managed dsh web.
  const ownerHome = join(root, 'owner-home');
  const ownerData = join(ownerHome, '.dsh-go', 'agents');
  mkdirSync(ownerData, { recursive: true });
  const owner = await startAgentHost({
    host: '127.0.0.1',
    dataRoot: ownerData,
    gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
    dsh: { home: ownerHome, env: { PATH: bin }, startMs: 15_000 },
  });
  undo(() => owner.close());
  const owned = await api(owner.url, 'start');
  assert.equal(owned.body.running, true);
  assert.equal(owned.body.managed, true);

  await assert.rejects(
    startAgentHost({
      host: '127.0.0.1',
      dataRoot: ownerData,
      gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
      dsh: { home: ownerHome, env: { PATH: bin }, startMs: 15_000 },
    }),
    { code: 'already-running' },
  );
  assert.equal(alive(owned.body.pid), true, 'failed duplicate claimHost must not kill the live host\'s dsh web');
});

test('dsh-go-agents stop CLI cleans up an orphaned managed dsh web when the host is already gone', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, dataRoot } = makeWorkspace(undo);
  const dshDir = join(dataRoot, 'dsh');
  mkdirSync(dshDir, { recursive: true });
  const orphan = await startStandaloneDsh(undo, join(dshDir, 'web.pid'), join(dshDir, 'web.log'), 'orphan-token');
  assert.equal(alive(orphan.pid), true);

  const env = { ...process.env, DSH_GO_HOST_HOME: join(root, 'isolated-host-home') };
  const first = await execFileAsync(process.execPath, [CLI, 'stop', '--data', dataRoot], { env, timeout: 10_000 });
  assert.equal(first.stdout.trim(), 'stopped');
  assert.equal(await waitDead(orphan.pid), true);
  assert.equal(existsSync(join(dshDir, 'web.pid')), false);

  const second = await execFileAsync(process.execPath, [CLI, 'stop', '--data', dataRoot], { env, timeout: 10_000 });
  assert.equal(second.stdout.trim(), 'not running');
});

test('parseWindowsDshProcesses separates external Desktop and web instances from managed dsh web and Electron helpers', () => {
  const managedPid = 4000;
  const known = new Set([managedPid]);
  const rows = [
    // Our own managed `dsh web` child under cmd.exe (web.pid = 4000): excluded.
    { ProcessId: 4010, ParentProcessId: 4000, CommandLine: '"C:\\Program Files\\DeepSeek Harness\\DeepSeek Harness.exe" "C:\\ProgramData\\dsh-cli\\cli.js" web --host 127.0.0.1 --port 0 --no-open' },
    // Official DSH Desktop main process + Electron child processes.
    { ProcessId: 1200, ParentProcessId: 500, CommandLine: '"C:\\Users\\demo\\AppData\\Local\\Programs\\DeepSeek Harness\\DeepSeek Harness.exe"' },
    { ProcessId: 1201, ParentProcessId: 1200, CommandLine: '"C:\\Users\\demo\\AppData\\Local\\Programs\\DeepSeek Harness\\DeepSeek Harness.exe" --type=gpu-process' },
    { ProcessId: 1202, ParentProcessId: 1200, CommandLine: '"C:\\Users\\demo\\AppData\\Local\\Programs\\DeepSeek Harness\\DeepSeek Harness.exe" --type=renderer' },
    // Another unrelated user-launched `dsh web`.
    { ProcessId: 7777, ParentProcessId: 7700, CommandLine: '"C:\\Users\\demo\\AppData\\Local\\Programs\\DeepSeek Harness\\DeepSeek Harness.exe" "cli.js" web --port 9392' },
  ];
  assert.deepEqual(parseWindowsDshProcesses(JSON.stringify(rows), known), [
    { kind: 'desktop', pid: 1200 },
    { kind: 'web', pid: 7777 },
  ]);

  // PowerShell ConvertTo-Json emits a single object when only one row matches.
  assert.deepEqual(
    parseWindowsDshProcesses(JSON.stringify({ ProcessId: 2222, ParentProcessId: 1, CommandLine: '"DeepSeek Harness.exe"' }), known),
    [{ kind: 'desktop', pid: 2222 }],
  );
  assert.deepEqual(parseWindowsDshProcesses('', known), []);
  assert.deepEqual(parseWindowsDshProcesses('not-json', known), []);
});

test('GET /dsh-go/v1/dsh exposes externalInstances and dualInstance when another DSH Desktop or web instance runs concurrently', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, home, dataRoot } = makeWorkspace(undo);
  const { bin } = writeCountingFakeDsh(root);

  let external = [{ kind: 'desktop', pid: 4242 }];
  const host = await startAgentHost({
    host: '127.0.0.1',
    dataRoot,
    gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
    dsh: { home, env: { PATH: bin }, startMs: 15_000, detectExternal: () => external },
  });
  undo(() => host.close());

  // Before starting managed dsh web: reports external desktop instance without dualInstance.
  const before = await api(host.url);
  assert.equal(before.status, 200);
  assert.equal(before.body.running, false);
  assert.deepEqual(before.body.externalInstances, [{ kind: 'desktop', pid: 4242 }]);
  assert.equal('dualInstance' in before.body, false);

  // Once managed dsh web is also started: dualInstance becomes true.
  const started = await api(host.url, 'start');
  assert.equal(started.status, 200);
  assert.equal(started.body.running, true);
  assert.equal(started.body.managed, true);
  assert.equal(started.body.dualInstance, true);
  assert.deepEqual(started.body.externalInstances, [{ kind: 'desktop', pid: 4242 }]);

  // Also detects a concurrent ~/.dsh-app-remote/web.pid alongside managed web.pid.
  external = [];
  const remoteDir = join(home, '.dsh-app-remote');
  mkdirSync(remoteDir, { recursive: true });
  const remote = await startStandaloneDsh(undo, join(remoteDir, 'web.pid'), join(remoteDir, 'web.log'), 'second-web');
  const dualWeb = await api(host.url);
  assert.equal(dualWeb.body.running, true);
  assert.equal(dualWeb.body.managed, true);
  assert.equal(dualWeb.body.dualInstance, true);
  assert.deepEqual(dualWeb.body.externalInstances, [{ kind: 'web', pid: remote.pid }]);

  // Stopping managed dsh web leaves the remote one running and clears dualInstance.
  const afterStop = await api(host.url, 'stop');
  assert.equal(afterStop.body.stopped, true);
  assert.equal(afterStop.body.running, true);
  assert.equal(afterStop.body.managed, false);
  assert.equal('dualInstance' in afterStop.body, false);
  assert.equal('externalInstances' in afterStop.body, false);
  assert.equal(alive(remote.pid), true);
});

test('concurrent start() while stop() is tearing down waits for stop() and keeps the new web.pid intact', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, home, dataRoot } = makeWorkspace(undo);
  const { bin } = writeCountingFakeDsh(root);
  const dsh = createDsh({ dataRoot, home, env: { PATH: bin }, startMs: 15_000 });
  undo(() => dsh.stop());

  const first = await dsh.start();
  assert.equal(first.running, true);
  assert.equal(first.managed, true);
  const firstPid = first.pid;
  assert.equal(alive(firstPid), true);

  // Fire start() concurrently while stop() is still terminating firstPid and removing web.pid.
  const stopPromise = dsh.stop();
  const startPromise = dsh.start();
  const [stopResult, second] = await Promise.all([stopPromise, startPromise]);

  assert.equal(stopResult.stopped, true);
  assert.equal(await waitDead(firstPid), true, 'previous managed process must exit');
  assert.equal(second.running, true);
  assert.equal(second.managed, true);
  assert.notEqual(second.pid, firstPid, 'concurrent start must spawn a fresh process after stop finishes');
  assert.notEqual(second.token, first.token);
  assert.equal(alive(second.pid), true);

  const pidPath = join(dataRoot, 'dsh', 'web.pid');
  assert.equal(existsSync(pidPath), true, 'stop() teardown must not delete the newly started web.pid');
  assert.equal(Number(readFileSync(pidPath, 'utf8')), second.pid);
  const probe = await fetch(`http://127.0.0.1:${second.port}/?token=${encodeURIComponent(second.token)}`, { redirect: 'manual' });
  assert.equal(probe.status, 303);

  const finalStop = await dsh.stop();
  assert.equal(finalStop.stopped, true);
  assert.equal(await waitDead(second.pid), true);
});
