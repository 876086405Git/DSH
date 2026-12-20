// Hardening regressions for agent-host lifecycle, instance/install locks, autostart refresh,
// DSH launcher/process-tree teardown, and Noise gateway/wire/firewall paths.
// Never modifies host firewall rules, registry keys, or user home files.
import assert from 'node:assert/strict';
import childProcess from 'node:child_process';
import dgram from 'node:dgram';
import { EventEmitter, once } from 'node:events';
import fs, { mkdir, mkdtemp, readFile, readdir, rm, stat, utimes, writeFile } from 'node:fs/promises';
import { syncBuiltinESMExports } from 'node:module';
import net from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setImmediate as tick, setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { createDsh } from '../agent-host/lib/dsh.js';
import { FIREWALL_QUERY_SCRIPT, parseFirewallState } from '../agent-host/lib/gateway/firewall.js';
import { dialGateway, Gateway, parseLink } from '../agent-host/lib/gateway/gateway.js';
import { generateKey } from '../agent-host/lib/gateway/noise.js';
import { DATA, WINDOW, Wire } from '../agent-host/lib/gateway/wire.js';
import { Node } from '../agent-host/lib/hive/node.js';
import { claimHost, claimInstall } from '../agent-host/lib/instance.js';
import { startAgentHost } from '../agent-host/lib/server.js';

const exec = promisify(childProcess.execFile);
const windows = process.platform === 'win32';
const host = '127.0.0.1';
const listen = { host, discoveryPort: null };
const cli = fileURLToPath(new URL('../agent-host/bin/dsh-go-agents.js', import.meta.url));

async function workspace(t) {
  const root = await mkdtemp(join(tmpdir(), 'host-gw-'));
  const undo = [];
  t.after(async () => {
    for (const fn of undo.reverse()) await fn();
    await rm(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 });
  });
  return { root, defer: fn => undo.push(fn) };
}

async function tcp(defer, accept) {
  const server = net.createServer(accept).listen(0, host);
  await once(server, 'listening');
  defer(() => server.close());
  return server.address().port;
}

async function until(check) {
  for (const end = Date.now() + 5000; !check(); await delay(10)) assert(Date.now() < end, `timeout: ${check}`);
}

test('claimHost: busy live owner keeps host.json on timeout, while refused port with reused pid is reclaimed', async t => {
  const { root, defer } = await workspace(t);
  let busy;
  const port = await tcp(defer, socket => { busy = socket; socket.resume(); });
  const owner = { url: `http://${host}:${port}`, pid: process.pid };
  const next = { ...owner, url: `http://${host}:0` };
  await claimHost(root, owner);
  await assert.rejects(claimHost(root, next), { code: 'already-running' });
  assert.equal(await readFile(join(root, 'host.json'), 'utf8'), JSON.stringify(owner));
  busy.server.close();
  busy.destroy();
  await (await claimHost(root, next))();
});

test('claimInstall: corrupt or empty locks are reclaimed immediately; a live holder times out cleanly', async t => {
  const { root } = await workspace(t);
  const lock = join(root, 'install.lock');
  for (const corrupt of ['', '{truncated', 'null', '{}', '{"pid":"bad"}', '{"pid":0}', '{"pid":-5}']) {
    await writeFile(lock, corrupt);
    const release = await claimInstall(lock, { timeoutMs: 200 });
    const content = JSON.parse(await readFile(lock, 'utf8'));
    assert.equal(content.pid, process.pid);
    await release();
  }
  // A live holder blocks until released or until timeoutMs expires.
  await writeFile(lock, JSON.stringify({ pid: process.pid, id: 'held' }));
  await assert.rejects(claimInstall(lock, { timeoutMs: 60 }), { code: 'install-lock-timeout' });
  // Release mid-wait lets the contender acquire the lock.
  const waiting = claimInstall(lock, { timeoutMs: 2000 });
  await delay(40);
  await rm(lock, { force: true });
  const acquired = await waiting;
  await acquired();
});

test('server: host.json and /dsh-go/v1/agent-host responses expose program executable path', async t => {
  const { root, defer } = await workspace(t);
  const service = await startAgentHost({ dataRoot: root, build: 'build-hash', gateway: { listen } });
  defer(() => service.close());
  const recorded = JSON.parse(await readFile(join(root, 'host.json'), 'utf8'));
  assert.equal(recorded.program, process.execPath);
  const url = new URL(service.url);
  const headers = { authorization: `Bearer ${url.searchParams.get('token')}` };
  const ping = await (await fetch(new URL('/dsh-go/v1/agent-host?ping=1', url), { headers })).json();
  assert.equal(ping.program, process.execPath);
  const full = await (await fetch(new URL('/dsh-go/v1/agent-host', url), { headers })).json();
  assert.equal(full.program, process.execPath);
});

test('server: gateway construction failure lets serve exit cleanly rather than holding HTTP open', async t => {
  const { root } = await workspace(t);
  await writeFile(join(root, 'gateway'), 'not a directory');
  await assert.rejects(exec(process.execPath, [cli, 'serve', '--data', root], { timeout: 4000, windowsHide: true }),
    failure => failure.code === 1 && !failure.killed && /gateway/.test(failure.stderr));
});

test('server: split UTF-8 characters survive readJson and oversized JSON is rejected without side effects', async t => {
  const { root, defer } = await workspace(t);
  const service = await startAgentHost({ dataRoot: root, gateway: { listen } });
  defer(() => service.close());
  const gateway = service.gateway;
  const handle = gateway.handle.bind(gateway);
  gateway.handle = (req, ...args) => handle({
    method: req.method,
    async *[Symbol.asyncIterator]() {
      for await (const chunk of req) for (const byte of chunk) yield Buffer.of(byte);
    },
  }, ...args);
  const url = new URL(service.url);
  const rename = name => fetch(new URL('/dsh-go/v1/gateway', url), {
    method: 'POST',
    headers: { authorization: `Bearer ${url.searchParams.get('token')}` },
    body: JSON.stringify({ action: 'rename', name }),
  });
  assert.equal((await (await rename('电脑')).json()).name, '电脑');
  assert.equal((await rename('中'.repeat(1400))).status, 400);
  assert.equal(gateway.name, '电脑');
});

// Use only a synthetic login item, even if this machine has the host installed.
async function installer(t, root, { failAdd = false } = {}) {
  if (process.platform === 'darwin') {
    const home = process.env.HOME;
    process.env.HOME = root;
    t.after(() => { process.env.HOME = home; });
  }
  const original = process.env.DSH_GO_HOST_HOME;
  process.env.DSH_GO_HOST_HOME = join(root, 'program');
  const service = await import(`../agent-host/lib/service/install.js?root=${encodeURIComponent(root)}&f=${failAdd}`);
  if (original === undefined) delete process.env.DSH_GO_HOST_HOME;
  else process.env.DSH_GO_HOST_HOME = original;
  const login = { command: '', writes: 0, failAdd, dropNextCurrent: false, queries: 0 };
  t.mock.method(childProcess, 'execFile', (file, args, options, done) => {
    if (file !== 'reg') return done(new Error('not installed'), '', '');
    if (args[0] === 'add') {
      login.writes++;
      if (login.failAdd) return done(new Error('access denied'), '', 'ERROR: Access is denied.');
      login.command = args.at(-1);
    }
    if (args[0] === 'query') {
      login.queries++;
      if (login.dropNextCurrent && login.queries % 2 === 0) {
        login.dropNextCurrent = false;
        return done(new Error('missing'), '', '');
      }
    }
    done(login.command ? null : new Error('missing'), `    dsh-go-agents    REG_SZ    ${login.command}\r\n`, '');
  });
  syncBuiltinESMExports();
  t.after(() => { t.mock.restoreAll(); syncBuiltinESMExports(); });
  return { ...service, login, update: id => service.install({ id, dataRoot: root }) };
}

test('install: concurrent publishers copy once and repair missing entry or runner files', async t => {
  const { root } = await workspace(t);
  const { PROGRAM_ROOT, RUNNER, update, readInstalled } = await installer(t, root);
  const cp = fs.cp;
  let copies = 0;
  t.mock.method(fs, 'cp', async (source, ...args) => {
    if (source.endsWith('bin')) { copies++; await delay(40); }
    return cp(source, ...args);
  });
  syncBuiltinESMExports();
  const results = await Promise.allSettled(['one', 'two', 'three'].map(update));
  assert.deepEqual(results.map(result => result.status), Array(3).fill('fulfilled'));
  const { current } = await readInstalled();
  const versions = join(PROGRAM_ROOT, 'versions');
  const bin = join(versions, current.hash, 'bin/dsh-go-agents.js');
  await mkdir(join(versions, '.staging'));
  await rm(join(PROGRAM_ROOT, 'state.json'));
  await update('reuse');
  assert.equal(copies, 1);
  await rm(bin);
  await update('repair');
  assert.deepEqual(await readFile(bin), await readFile(cli));
  const runner = await readFile(RUNNER);
  await utimes(RUNNER, 1, 1);
  await update('unchanged');
  assert.equal((await stat(RUNNER)).mtimeMs, 1000);
  await writeFile(RUNNER, 'incomplete');
  await update('repair runner');
  assert.deepEqual(await readFile(RUNNER), runner);
  await rm(RUNNER);
  await update('runner');
  assert.deepEqual(await readFile(RUNNER), runner);
  assert.deepEqual((await readdir(versions)).sort(), ['.staging', current.hash]);
});

test('install: cleans expired 13-hex incoming uploads while leaving live uploads untouched', async t => {
  const { root } = await workspace(t);
  const { update } = await installer(t, root);
  const name = 'incoming-123456789abcd';
  await mkdir(join(root, name));
  await writeFile(join(root, name + '.tgz'), '');
  await mkdir(join(root, 'incoming-123456789abce'));
  for (const suffix of ['', '.tgz']) await utimes(join(root, name + suffix), 1, 1);
  await update('clean');
  assert.deepEqual((await readdir(root)).filter(n => n.startsWith('incoming-')), ['incoming-123456789abce']);
});

if (windows) test('autostart: cold start refreshes stale login command once, respects off, and survives restricted registry', async t => {
  const { root } = await workspace(t);
  const { update, start, RUNNER, login } = await installer(t, root);
  await update('installed');
  t.mock.method(childProcess, 'spawn', () => { throw new Error('runner reached'); });
  syncBuiltinESMExports();
  const cold = () => assert.rejects(start(root), /runner reached/);
  await cold();
  assert.equal(login.writes, 0);
  login.command = `conhost.exe --headless "old node" "${RUNNER}"`;
  await cold();
  await cold();
  assert.equal(login.command, `conhost.exe --headless "${process.execPath}" "${RUNNER}"`);
  assert.equal(login.writes, 1);
  login.command = `conhost.exe --headless "${process.execPath}" "old runner"`;
  await cold();
  assert.equal(login.writes, 2);
  login.command = `other ${login.command}`;
  await cold();
  assert.equal(login.writes, 3);

  // If the registry entry disappears between on() and current(), current() returns false and rewrites cleanly.
  login.queries = 0;
  login.dropNextCurrent = true;
  await cold();
  assert.equal(login.writes, 4);

  // Restricted registry policy preventing `reg add` must not block cold-start or install.
  login.command = `conhost.exe --headless "stale node" "${RUNNER}"`;
  login.failAdd = true;
  await cold();
  assert.equal(login.writes, 5);
  await update('restricted-policy');
  assert.equal(login.writes, 6);
});

async function fakeDsh(t, script, name = '含 空格', startMs = 4000) {
  const { root, defer } = await workspace(t);
  const bin = join(root, name);
  await mkdir(bin);
  await writeFile(join(bin, 'web.cjs'), script);
  if (windows) await writeFile(join(bin, 'dsh.cmd'), '@set "BIN=%~dp0"\r\n@node "%BIN%web.cjs" %*\r\n');
  else await writeFile(join(bin, 'dsh'), `#!/bin/sh\nexec "${process.execPath}" "${bin}/web.cjs" "$@"\n`, { mode: 0o755 });
  const dsh = createDsh({ dataRoot: root, home: root, env: { PATH: bin }, startMs });
  defer(() => dsh.stop());
  return { root, dsh };
}

const web = `
const s = require('node:http').createServer((req,res) => res.writeHead(303, {'set-cookie':'dsh-auth-local=test'}).end());
s.listen(0, '127.0.0.1', () => console.log('http://127.0.0.1:' + s.address().port + '/?token=test'));`;

test('dsh: fallback launcher under a Unicode path with spaces runs version, starts web, and stops its child tree cleanly', async t => {
  const { root, dsh } = await fakeDsh(t, `if (process.argv[2] === '--version') console.log('fixture'); else { require('node:fs').writeFileSync('web-child.pid', String(process.pid)); ${web} }`);
  assert.equal((await dsh.status()).version, 'fixture');
  assert.equal((await dsh.start()).running, true);
  const childPid = Number(await readFile(join(root, 'web-child.pid'), 'utf8'));
  await dsh.stop();
  try {
    assert.throws(() => process.kill(childPid, 0), { code: 'ESRCH' });
  } finally {
    try { process.kill(childPid); } catch { /* gone */ }
  }
});

if (windows) test('dsh: startup timeout reaps the cmd child tree before dropping web.pid', async t => {
  const { dsh, root } = await fakeDsh(t, `require('node:fs').writeFileSync('child.pid', String(process.pid)); setInterval(()=>{}, 1000);`, 'bin', 1200);
  await assert.rejects(dsh.start(), { code: 'start-failed' });
  const pid = Number(await readFile(join(root, 'child.pid')));
  try { assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' }); }
  finally { try { process.kill(pid); } catch { /* gone */ } }
  await assert.rejects(stat(join(root, 'dsh/web.pid')), { code: 'ENOENT' });
});

test('dsh: slow uncached --version does not hold up an already ready web start', async t => {
  const { dsh } = await fakeDsh(t, `if (process.argv[2] === '--version') setTimeout(() => console.log('late'), 3500); else {${web}}`, 'bin');
  const started = await dsh.start();
  assert.equal(started.running, true);
  assert.equal(started.version, null);
  assert.equal((await dsh.status()).version, 'late');
});

function stalled(t, room) {
  const socket = new EventEmitter();
  const sent = [];
  socket.write = frame => { sent.push(frame[2]); return room; };
  socket.destroy = () => {};
  const wire = new Wire({ socket, session: { encrypt: data => data }, initiator: true, messages: {} });
  t.after(() => wire.close());
  return { wire, socket, sent, stream: wire.open('agents') };
}

for (const wake of [false, true]) test(`wire: RESET ${wake ? 'right after' : 'while awaiting'} drain cancels only that writer`, async t => {
  const { wire, socket, stream, sent } = stalled(t, false);
  const other = wire.open('agents');
  let result;
  let finished = false;
  stream.write(Buffer.alloc(WINDOW), failure => { result = failure; });
  other.write('ok', () => { finished = true; });
  if (wake) socket.emit('drain');
  stream.reset('cancelled');
  await tick();
  assert(result instanceof Error);
  socket.emit('drain');
  await tick();
  assert(finished);
  assert.equal(sent.filter(type => type === DATA).length, 2);
});

test('wire: close rejects any remaining pending drain waiters', async t => {
  const { wire, stream } = stalled(t, false);
  const pending = wire.drained(stream);
  wire.forget(stream);
  await assert.rejects(pending, /closed/);
  const external = wire.drained({ destroyed: false });
  wire.close('done');
  await assert.rejects(external, /closed/);
});

test('wire: each credit wake removes its close listener and simultaneous RESET wins', async t => {
  const { stream, sent } = stalled(t, true);
  let result;
  stream.write(Buffer.alloc(WINDOW + 20), failure => { result = failure; });
  for (let i = 0; i < 16; i++) {
    stream.addCredit(1);
    await tick();
    assert(stream.listenerCount('close') <= 1);
  }
  const count = sent.length;
  stream.addCredit(4);
  stream.reset('cancelled');
  await tick();
  assert(result instanceof Error);
  assert.equal(sent.length, count);
  assert.equal(stream.listenerCount('close'), 0);
});

function localGateway({ root, defer }, options = {}) {
  const gateway = new Gateway({ dataRoot: root, listen, token: () => 'fixture', node: () => new Node('host'), ...options });
  defer(() => gateway.close());
  return gateway;
}

async function phone(gateway, defer, options = {}) {
  const link = parseLink((await gateway.pair()).pairing.link);
  const { wire } = await dialGateway({
    addresses: link.addresses,
    identity: generateKey(),
    hostKey: gateway.key.publicKey,
    hello: { pair: link.secret },
    ...options,
  });
  defer(() => wire.close());
  return wire;
}

test('gateway: local EOF while peer withholds credit delivers the last byte and END', { timeout: 8000 }, async t => {
  const work = await workspace(t);
  const { defer } = work;
  const first = Buffer.alloc(WINDOW, 42);
  const last = Buffer.from([42]);
  const body = Buffer.concat([first, last]);
  const releaseLast = Promise.withResolvers();
  const port = await tcp(defer, socket => {
    socket.write(first);
    releaseLast.promise.then(() => socket.end(last));
  });
  const gateway = localGateway(work, { target: () => ({ host, port }) });
  const wire = await phone(gateway, defer);
  const connect = net.connect;
  const closed = Promise.withResolvers();
  t.mock.method(net, 'connect', options => {
    const socket = connect(options);
    socket.once('close', closed.resolve);
    return socket;
  });
  const stream = wire.open('agents');
  // Wait until the peer holds the entire initial window without reading, exhausting send credit.
  while (stream.readableLength < WINDOW) await delay(5);
  // Send the final byte (< writableHighWaterMark) + EOF so the local socket closes while
  // the last byte is still queued in `stream` awaiting peer credit.
  releaseLast.resolve();
  await closed.promise;
  const chunks = [];
  for await (const chunk of stream) chunks.push(chunk);
  assert.equal(stream.resetReason, undefined);
  assert(Buffer.concat(chunks).equals(body));
});

test('gateway: cancelled DSH lookup does not open a local socket after stream destruction', async t => {
  const work = await workspace(t);
  const first = Promise.withResolvers();
  const barrier = Promise.withResolvers();
  let calls = 0;
  const gateway = localGateway(work, {
    dsh: {
      async endpoint() {
        if (++calls === 1) return first.promise;
        barrier.resolve();
      },
    },
  });
  const wire = await phone(gateway, work.defer);
  const connect = t.mock.method(net, 'connect', () => new net.Socket());
  wire.open('dsh').destroy();
  wire.open('dsh');
  await barrier.promise;
  first.resolve({ port: 1 });
  await tick();
  assert.equal(connect.mock.callCount(), 0);
});

test('gateway: dialGateway tries a full handshake per address and stops on explicit refusals', async t => {
  const work = await workspace(t);
  const { defer } = work;
  const gateway = localGateway(work);
  const { addresses } = await gateway.pair();
  let hits = 0;
  const wrong = await tcp(defer, socket => { hits++; socket.on('error', () => {}); socket.end('not a gateway'); });
  const slow = await tcp(defer, socket => socket.resume());
  const candidates = [`${host}:${wrong}`, `${host}:${slow}`, ...addresses];
  const wire = await phone(gateway, defer, { addresses: candidates, handshakeMs: 300 });
  assert(!wire.closed);
  for (const [code, hello] of [['unknown', {}], ['expired', { pair: 'invalid' }], ['version', { v: 2 }]]) {
    await assert.rejects(dialGateway({
      identity: generateKey(),
      hostKey: gateway.key.publicKey,
      addresses: [...addresses, candidates[0]],
      hello,
    }), { code });
  }
  assert.equal(hits, 1);
});

test('gateway: failed handshakes trigger rediscovery and UDP bind failure releases redial', async t => {
  const work = await workspace(t);
  const { root, defer } = work;
  const bad = await tcp(defer, socket => socket.destroy());
  await mkdir(join(root, 'gateway'));
  const publicKey = generateKey().publicKey.toString('base64url');
  await writeFile(join(root, 'gateway/devices.json'), JSON.stringify([{ id: 'peer', dial: true, publicKey, addresses: [`${host}:${bad}`] }]));
  let attempts = 0;
  let closes = 0;
  t.mock.method(dgram, 'createSocket', () => {
    const socket = new EventEmitter();
    socket.bind = () => {
      // First bind never calls back. The second fails before a listening socket exists.
      if (++attempts > 1) queueMicrotask(() => socket.emit('error', new Error('bind failed')));
    };
    socket.close = () => {
      if (++closes === 2) throw Object.assign(new Error('not running'), { code: 'ERR_SOCKET_DGRAM_NOT_RUNNING' });
    };
    return socket;
  });
  localGateway(work, { backoff: { min: 10, max: 20 }, discovery: { targets: [host] } });
  await until(() => attempts >= 3);
  assert.equal(closes, attempts);
});

test('gateway: rediscovery recovers after listener bind failure and live pairing follows current addresses until expiry', async t => {
  const work = await workspace(t);
  let binds = 0;
  t.mock.method(dgram, 'createSocket', () => {
    const socket = new EventEmitter();
    socket.bind = port => { assert.equal(port, 47115); if (++binds === 1) socket.emit('error', new Error('busy')); };
    socket.close = () => { if (binds === 1) throw Object.assign(new Error('not running'), { code: 'ERR_SOCKET_DGRAM_NOT_RUNNING' }); };
    return socket;
  });
  const gateway = localGateway(work, { listen: { host } });
  const before = (await gateway.pair()).pairing;
  gateway.addresses = () => ['192.0.2.2:9090'];
  const after = gateway.state().pairing;
  await gateway.pair();
  assert.equal(binds, 2);
  assert.deepEqual(parseLink(after.link), { ...parseLink(before.link), addresses: gateway.addresses() });
  assert.equal(after.expires, before.expires);
  t.mock.method(Date, 'now', () => after.expires);
  assert.equal(gateway.state().pairing, null);
});

if (windows) test('firewall: only a missing application filter counts as missing, not permission or rule query errors', async () => {
  async function query(filter, rule = '') {
    const script = `function Get-NetFirewallApplicationFilter { ${filter} }
      function Get-NetFirewallRule { ${rule} }
      ${FIREWALL_QUERY_SCRIPT}`;
    try {
      const { stdout } = await exec('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', script],
        { env: { ...process.env, DSH_GO_PROGRAM: 'C:\\fixture.exe' }, windowsHide: true });
      return parseFirewallState(stdout);
    } catch (failure) {
      assert.equal(failure.code, 1);
      return parseFirewallState('', failure);
    }
  }
  assert.equal(await query("Write-Error -ErrorId CmdletizationQuery_NotFound_AppPath -Category ObjectNotFound 'absent'"), 'missing');
  assert.equal(await query("Write-Error -Category PermissionDenied 'denied'"), null);
  assert.equal(await query("'filter'", "Write-Error 'service unavailable'"), null);
});
