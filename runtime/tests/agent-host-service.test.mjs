// The standalone process and its authenticated loopback transport, without an agent CLI.
import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { request } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { startAgentHost } from '../agent-host/lib/server.js';
import { contentHash } from '../agent-host/lib/service/install.js';

const cli = fileURLToPath(new URL('../agent-host/bin/dsh-go-agents.js', import.meta.url));
const imagePath = '/dsh-go/v1/agent-backends/image?key=not-live&id=missing';

function channel(url, headers, t) {
  return new Promise((resolve, reject) => {
    const req = request(new URL('/dsh-go/v1/agent-backends/channel', url), {
      headers: {
        connection: 'Upgrade', upgrade: 'websocket',
        'sec-websocket-version': '13', 'sec-websocket-key': randomBytes(16).toString('base64'),
        ...headers,
      },
    });
    t.after(() => req.destroy());
    req.once('error', reject);
    req.once('response', res => { res.resume(); resolve({ status: res.statusCode }); });
    req.once('upgrade', (res, socket, head) => {
      t.after(() => socket.destroy());
      const ready = new Promise((done, fail) => {
        let buffered = Buffer.alloc(0);
        const receive = chunk => {
          buffered = Buffer.concat([buffered, chunk]);
          if (buffered.length < 2) return;
          const length = buffered[1] & 0x7f;
          if (buffered[0] !== 0x81 || buffered[1] & 0x80 || length >= 126) {
            return fail(new Error('expected a small unmasked ready frame'));
          }
          if (buffered.length < 2 + length) return;
          socket.off('data', receive);
          try { done(JSON.parse(buffered.subarray(2, 2 + length).toString('utf8'))); }
          catch (error) { fail(error); }
        };
        socket.on('data', receive);
        socket.once('error', fail);
        socket.once('end', () => fail(new Error('channel ended before ready')));
        receive(head);
      });
      resolve({ status: res.statusCode, socket, ready });
    });
    req.end();
  });
}

async function login(url, signal) {
  const response = await fetch(url, { redirect: 'manual', signal });
  await response.arrayBuffer();
  assert.equal(response.status, 303);
  assert.equal(response.headers.get('location'), '/');
  const cookie = response.headers.get('set-cookie');
  assert.ok(cookie?.startsWith('dsh-go-agents-auth='));
  assert.ok(/;\s*HttpOnly\b/i.test(cookie));
  return cookie.split(';', 1)[0];
}

test('the executable reports its package version without starting a service', async () => {
  const pkg = JSON.parse(await readFile(new URL('../agent-host/package.json', import.meta.url), 'utf8'));
  const { stdout, stderr } = await promisify(execFile)(process.execPath, [cli, '--version'], { timeout: 5000 });
  assert.equal(stdout.trim(), pkg.version);
  assert.equal(stderr, '');
});

test('HTTP and WebSocket accept the host cookie or bearer, with same-origin WebSocket admission', { timeout: 10_000 }, async t => {
  const dataRoot = await mkdtemp(join(tmpdir(), 'agent-host-auth-'));
  let host;
  t.after(async () => { await host?.close(); await rm(dataRoot, { recursive: true, force: true }); });
  host = await startAgentHost({ dataRoot });
  const url = new URL(host.url), token = url.searchParams.get('token');
  const cookie = await login(url, t.signal);
  const image = headers => fetch(new URL(imagePath, url), { headers, signal: t.signal });
  const denied = await image({});
  assert.equal(denied.status, 401);
  assert.equal(typeof (await denied.json()).error.code, 'string');
  for (const headers of [{ cookie }, { authorization: `Bearer ${token}` }]) {
    const admitted = await image(headers);
    assert.equal(admitted.status, 404);
    assert.equal((await admitted.json()).error.code, 'not-live');
    for (const origin of [undefined, url.origin]) {
      const connected = await channel(url, { ...headers, ...(origin ? { origin } : {}) }, t);
      assert.equal(connected.status, 101);
      assert.deepEqual(await connected.ready, { op: 'ready', v: 1 });
      connected.socket.destroy();
    }
  }
  assert.equal((await channel(url, {}, t)).status, 401);
  assert.equal((await channel(url, { cookie, origin: 'http://other.invalid' }, t)).status, 403);
});

test('GET /dsh-go/v1/agent-host?ping=1 answers liveness without querying autostart or installed state', { timeout: 10_000 }, async t => {
  const dataRoot = await mkdtemp(join(tmpdir(), 'agent-host-ping-'));
  let host;
  t.after(async () => { await host?.close(); await rm(dataRoot, { recursive: true, force: true }); });
  host = await startAgentHost({ dataRoot, build: 'test-build-hash' });
  const url = new URL(host.url), token = url.searchParams.get('token');
  const response = await fetch(new URL('/dsh-go/v1/agent-host?ping=1', url), {
    headers: { authorization: `Bearer ${token}` },
    signal: t.signal,
  });
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.v, 1);
  assert.equal(body.build, 'test-build-hash');
  assert.equal(body.restarting, false);
  assert.equal('autostart' in body, false);
  assert.equal('installed' in body, false);
});

test('contentHash returns a stable 16-hex digest across repeated parallel runs', async () => {
  const [first, second] = await Promise.all([contentHash(), contentHash()]);
  assert.match(first, /^[0-9a-f]{16}$/);
  assert.equal(first, second);
});

for (const signal of ['SIGTERM', 'SIGINT']) test(`serve prints a login URL and closes its channel on ${signal}`, {
  timeout: 10_000,
  skip: process.platform === 'win32' && signal === 'SIGINT' && 'Windows does not deliver POSIX SIGINT to a child',
}, async t => {
  const dataRoot = await mkdtemp(join(tmpdir(), 'agent-host-serve-'));
  const child = spawn(process.execPath, [cli, 'serve', '--host', '127.0.0.1', '--port', '0', '--data', dataRoot], {
    env: { ...process.env, DSH_HOME: join(dataRoot, 'missing-dsh') },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  const closed = once(child, 'close');
  const lines = createInterface({ input: child.stdout });
  const stdout = [];
  lines.on('line', line => stdout.push(line));
  let stderr = '';
  child.stderr.setEncoding('utf8').on('data', text => { stderr += text; });
  t.after(async () => {
    if (child.exitCode === null && child.signalCode === null) child.kill('SIGKILL');
    await closed;
    lines.close();
    await rm(dataRoot, { recursive: true, force: true });
  });
  const [line] = await Promise.race([
    once(lines, 'line', { signal: t.signal }),
    closed.then(() => { throw new Error('agent host exited before listening'); }),
  ]);
  const url = new URL(line);
  assert.equal(url.protocol, 'http:');
  assert.equal(url.hostname, '127.0.0.1');
  assert.ok(Number(url.port) > 0);
  assert.ok(url.searchParams.get('token'));
  const cookie = await login(url, t.signal);
  const connected = await channel(url, { cookie, origin: url.origin }, t);
  assert.equal(connected.status, 101);
  assert.deepEqual(await connected.ready, { op: 'ready', v: 1 });
  // Windows kills the child outright, so the socket may reset before it closes.
  const disconnected = new Promise(resolve => connected.socket.once('close', resolve));
  child.kill(signal);
  const result = await closed;
  if (process.platform !== 'win32') assert.deepEqual(result, [0, null]);
  await disconnected;
  assert.deepEqual(stdout, [line]);
  assert.equal(stderr, '');
});
