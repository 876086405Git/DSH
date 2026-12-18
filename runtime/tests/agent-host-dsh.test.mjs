// DSH boot, readiness probe, proxy bypass, shim resolution, version caching, and failure reporting
// (runtime/agent-host/lib/dsh.js). Every test runs against a temporary home and data directory.
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, utimesSync, writeFileSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { createDsh, findDsh } from '../agent-host/lib/dsh.js';
import { startAgentHost } from '../agent-host/lib/server.js';

const TIMEOUT = { timeout: 30_000 };
const WINDOWS = process.platform === 'win32';

/** LIFO cleanup so child processes stop before their cwd temp directories are removed. */
function cleanup(t) {
  const undo = [];
  t.after(async () => { for (const fn of undo.reverse()) await fn(); });
  return fn => undo.push(fn);
}

function makeWorkspace(undo) {
  const root = mkdtempSync(join(tmpdir(), 'dsh-boot-test-'));
  const home = join(root, 'home');
  const dataRoot = join(home, '.dsh-go', 'agents');
  mkdirSync(dataRoot, { recursive: true });
  undo(async () => {
    await delay(100);
    rmSync(root, { recursive: true, force: true, maxRetries: 15, retryDelay: 200 });
  });
  return { root, home, dataRoot };
}

function writeFakeDsh(dir, script, { shimStyle = 'npm' } = {}) {
  const bin = join(dir, 'bin');
  const entryDir = join(bin, 'node_modules', '@deepseek-ai', 'dsh', 'lib');
  mkdirSync(entryDir, { recursive: true });
  const entry = join(entryDir, 'bin.js');
  writeFileSync(entry, script, { mode: 0o755 });
  if (WINDOWS) {
    if (shimStyle === 'npm') {
      writeFileSync(join(bin, 'dsh.cmd'), '@ECHO off\r\nSETLOCAL\r\nSET dp0=%~dp0\r\n"%_prog%" "%dp0%\\node_modules\\@deepseek-ai\\dsh\\lib\\bin.js" %*\r\n');
    } else if (shimStyle === 'no-slash') {
      writeFileSync(join(bin, 'dsh.cmd'), '@node "%~dp0node_modules\\@deepseek-ai\\dsh\\lib\\bin.js" %*\r\n');
    } else if (shimStyle === 'fallback') {
      writeFileSync(join(bin, 'dsh.cmd'), `@ECHO off\r\nnode "${entry}" %*\r\n`);
    }
  } else {
    if (shimStyle === 'env-node') {
      writeFileSync(join(bin, 'dsh'), `#!/usr/bin/env node\n${script}`, { mode: 0o755 });
    } else {
      writeFileSync(join(bin, 'dsh'), `#!/bin/sh\nexec "${process.execPath}" "${entry}" "$@"\n`, { mode: 0o755 });
    }
  }
  return { bin, entry };
}

const STRICT_DSH_SCRIPT = `
const args = process.argv.slice(2);
if (args[0] === '--version') { console.log('0.3.0-strict'); process.exit(0); }
if (args.join(' ') !== 'web --host 127.0.0.1 --port 0 --no-open') process.exit(2);
const token = 'launch_token_a+b/c';
const server = require('node:http').createServer((req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1');
  // Real dsh web rejects Authorization: Bearer on GET / and only mints dsh-auth-* on GET /?token=...
  if (req.method === 'GET' && url.pathname === '/' && url.searchParams.get('token') === token) {
    res.writeHead(303, { location: './', 'set-cookie': 'dsh-auth-strict=v1.sig; Max-Age=2592000; Path=/; HttpOnly; SameSite=Strict' });
    res.end();
    return;
  }
  res.statusCode = 401;
  res.end('unauthorized');
});
server.listen(0, '127.0.0.1', () => console.log('dsh web: http://127.0.0.1:' + server.address().port + '/?token=' + encodeURIComponent(token)));
`;

test('dsh boot: probes GET /?token=... directly (bypassing env proxy) and rejects Bearer-only mismatch', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, home, dataRoot } = makeWorkspace(undo);
  const { bin } = writeFakeDsh(root, STRICT_DSH_SCRIPT);
  const dsh = createDsh({
    dataRoot,
    home,
    env: {
      PATH: bin, // no node directory on PATH: must use bundled process.execPath
      HTTP_PROXY: 'http://127.0.0.1:1',
      HTTPS_PROXY: 'http://127.0.0.1:1',
      ALL_PROXY: 'socks5://127.0.0.1:1',
      NODE_USE_ENV_PROXY: '1',
    },
    startMs: 15_000,
  });
  undo(() => dsh.stop());

  const before = await dsh.status();
  assert.deepEqual(before, { v: 1, installed: true, version: '0.3.0-strict', running: false, port: null, token: null });

  const started = await dsh.start();
  assert.equal(started.installed, true);
  assert.equal(started.version, '0.3.0-strict');
  assert.equal(started.running, true);
  assert.ok(started.port > 0);
  assert.equal(started.token, 'launch_token_a+b/c');

  const again = await dsh.start();
  assert.equal(again.port, started.port, 'running DSH is reused');
  assert.deepEqual(await dsh.endpoint(), { port: started.port, token: started.token });
});

test('dsh boot: rejects an unrelated 200-answering server on a stale port and starts a fresh DSH', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, home, dataRoot } = makeWorkspace(undo);
  const { bin } = writeFakeDsh(root, STRICT_DSH_SCRIPT);
  const imposter = http.createServer((req, res) => { res.statusCode = 200; res.end('not dsh'); });
  await new Promise(resolve => imposter.listen(0, '127.0.0.1', resolve));
  undo(() => new Promise(resolve => { imposter.closeAllConnections?.(); imposter.close(resolve); }));

  mkdirSync(join(dataRoot, 'dsh'), { recursive: true });
  writeFileSync(join(dataRoot, 'dsh', 'web.pid'), String(process.pid));
  writeFileSync(join(dataRoot, 'dsh', 'web.log'), `dsh web: http://127.0.0.1:${imposter.address().port}/?token=stale\n`);

  const dsh = createDsh({ dataRoot, home, env: { PATH: bin }, startMs: 15_000 });
  undo(() => dsh.stop());

  assert.equal((await dsh.status()).running, false, 'a 200 server without dsh-auth-* redirect is not DSH');
  const started = await dsh.start();
  assert.equal(started.running, true);
  assert.notEqual(started.port, imposter.address().port);
});

test('dsh boot: fails cleanly with 502 start-failed and redacted token when DSH exits or rejects auth after printing URL', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, home, dataRoot } = makeWorkspace(undo);
  const brokenScript = `
const args = process.argv.slice(2);
if (args[0] === '--version') { console.log('0.3.0-broken'); process.exit(0); }
const server = require('node:http').createServer((req, res) => { res.statusCode = 401; res.end('nope'); });
server.listen(0, '127.0.0.1', () => {
  console.log('dsh web: http://127.0.0.1:' + server.address().port + '/?token=super-secret-launch-token');
  console.error('fatal: auth misconfigured');
});
`;
  const { bin } = writeFakeDsh(root, brokenScript);
  const host = await startAgentHost({
    host: '127.0.0.1',
    dataRoot,
    gateway: { listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
    dsh: { home, env: { PATH: bin }, startMs: 1200 },
  });
  undo(() => host.close());

  const url = new URL(host.url);
  const token = url.searchParams.get('token');
  const response = await fetch(`${url.origin}/dsh-go/v1/dsh`, {
    method: 'POST',
    headers: { authorization: `Bearer ${token}` },
    body: JSON.stringify({ action: 'start' }),
  });
  const body = await response.json();
  assert.equal(response.status, 502);
  assert.equal(body.error.code, 'start-failed');
  assert.doesNotMatch(body.error.message, /super-secret-launch-token/, 'launch token must be redacted from error');
  assert.match(body.error.message, /token=<redacted>/);
  assert.equal(existsSync(join(dataRoot, 'dsh', 'web.pid')), false, 'pid file removed on failure');
});

test('dsh boot: waits until DSH actually answers after printing its URL', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, home, dataRoot } = makeWorkspace(undo);
  const delayedScript = `
const args = process.argv.slice(2);
if (args[0] === '--version') { console.log('0.3.0-delayed'); process.exit(0); }
let probes = 0;
const server = require('node:http').createServer((req, res) => {
  probes += 1;
  if (probes < 3) { res.statusCode = 503; res.end('warming up'); return; }
  const url = new URL(req.url, 'http://127.0.0.1');
  if (url.searchParams.get('token') === 'ready-soon') {
    res.writeHead(303, { location: './', 'set-cookie': 'dsh-auth-delayed=v1.ok; Path=/; HttpOnly' });
    res.end();
    return;
  }
  res.statusCode = 401;
  res.end();
});
server.listen(0, '127.0.0.1', () => console.log('dsh web: http://127.0.0.1:' + server.address().port + '/?token=ready-soon'));
`;
  const { bin } = writeFakeDsh(root, delayedScript);
  const dsh = createDsh({ dataRoot, home, env: { PATH: bin }, startMs: 15_000 });
  undo(() => dsh.stop());

  const started = await dsh.start();
  assert.equal(started.running, true);
  assert.equal(started.token, 'ready-soon');
});

test('dsh boot: caches --version per binary mtime/size and refreshes when binary changes', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, home, dataRoot } = makeWorkspace(undo);
  const countFile = join(root, 'version-calls.txt');
  const makeScript = version => `
const fs = require('node:fs');
const args = process.argv.slice(2);
if (args[0] === '--version') {
  fs.appendFileSync(${JSON.stringify(countFile)}, '1\\n');
  console.log(${JSON.stringify(version)});
  process.exit(0);
}
process.exit(1);
`;
  const { bin, entry } = writeFakeDsh(root, makeScript('0.3.0-a'), { shimStyle: WINDOWS ? 'npm' : 'env-node' });
  const dsh = createDsh({ dataRoot, home, env: { PATH: bin } });

  const [first, second] = await Promise.all([dsh.status(), dsh.status()]);
  const third = await dsh.status();
  assert.equal(first.version, '0.3.0-a');
  assert.equal(second.version, '0.3.0-a');
  assert.equal(third.version, '0.3.0-a');
  assert.equal(readFileSync(countFile, 'utf8').trim().split('\n').length, 1, 'coalesced and cached');

  // Replacing the binary updates mtime/size and invalidates the cache.
  const target = WINDOWS ? entry : join(bin, 'dsh');
  const nextScript = WINDOWS ? makeScript('0.3.1-b') : `#!/usr/bin/env node\n${makeScript('0.3.1-b')}`;
  writeFileSync(target, nextScript, { mode: 0o755 });
  const future = new Date(Date.now() + 5000);
  utimesSync(target, future, future);
  const updated = await dsh.status();
  assert.equal(updated.version, '0.3.1-b');
  assert.equal(readFileSync(countFile, 'utf8').trim().split('\n').length, 2);
});

test('dsh boot: works without node on PATH for direct and fallback shims (bundled Node)', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, home, dataRoot } = makeWorkspace(undo);
  const style = WINDOWS ? 'no-slash' : 'env-node';
  const { bin } = writeFakeDsh(root, STRICT_DSH_SCRIPT, { shimStyle: style });
  const command = findDsh({ home, env: { PATH: bin } });
  assert.ok(command);
  if (WINDOWS) assert.equal(command.file, process.execPath, 'no-slash %~dp0 shim resolves straight to bundled Node');

  const dsh = createDsh({ dataRoot, home, env: { PATH: bin }, startMs: 15_000 });
  undo(() => dsh.stop());
  const started = await dsh.start();
  assert.equal(started.running, true);
  assert.equal(started.version, '0.3.0-strict');
  await dsh.stop();

  if (WINDOWS) {
    const fallbackRoot = mkdtempSync(join(tmpdir(), 'dsh-boot-fallback-'));
    undo(async () => {
      await delay(100);
      rmSync(fallbackRoot, { recursive: true, force: true, maxRetries: 15, retryDelay: 200 });
    });
    const { bin: fallbackBin } = writeFakeDsh(fallbackRoot, STRICT_DSH_SCRIPT, { shimStyle: 'fallback' });
    const fallbackDsh = createDsh({ dataRoot: join(fallbackRoot, 'data'), home, env: { PATH: fallbackBin }, startMs: 15_000 });
    undo(() => fallbackDsh.stop());
    const status = await fallbackDsh.status();
    assert.equal(status.installed, true);
    assert.equal(status.version, '0.3.0-strict', 'fallback .cmd finds bundled node via appended PATH');
  }
});

test('dsh boot: start() returns promptly after readiness without blocking on a slow --version probe', TIMEOUT, async t => {
  const undo = cleanup(t);
  const { root, home, dataRoot } = makeWorkspace(undo);
  const slowVersionScript = `
const args = process.argv.slice(2);
if (args[0] === '--version') { setTimeout(() => { console.log('0.3.0-slow'); process.exit(0); }, 1500); return; }
const token = 'fast-ready-token';
const server = require('node:http').createServer((req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1');
  if (req.method === 'GET' && url.pathname === '/' && url.searchParams.get('token') === token) {
    res.writeHead(303, { location: './', 'set-cookie': 'dsh-auth-fast=v1.sig; Path=/; HttpOnly' });
    res.end();
    return;
  }
  res.statusCode = 401;
  res.end();
});
server.listen(0, '127.0.0.1', () => console.log('dsh web: http://127.0.0.1:' + server.address().port + '/?token=' + token));
`;
  const { bin } = writeFakeDsh(root, slowVersionScript);
  const dsh = createDsh({ dataRoot, home, env: { PATH: bin }, startMs: 15_000 });
  undo(() => dsh.stop());

  const t0 = Date.now();
  const started = await dsh.start();
  const elapsedMs = Date.now() - t0;
  assert.equal(started.running, true);
  assert.equal(started.managed, true);
  assert.equal(started.token, 'fast-ready-token');
  assert.ok(started.pid > 0);
  assert.ok(elapsedMs < 1100, `start() must not wait for 1500ms --version (took ${elapsedMs}ms)`);
});
