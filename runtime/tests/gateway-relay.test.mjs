// End-to-end tests for `dsh-go-relay/1` client, Gateway relay integration, cross-WAN two-computer
// Hive over relay, token auth, and `dsh-go-agents` CLI pairing/relay commands. Uses a minimal
// in-process RFC 6455 relay server implementing the exact `dsh-go-relay/1` protocol.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { dialGateway, fingerprint, parseLink } from '../agent-host/lib/gateway/gateway.js';
import { dh, generateKey } from '../agent-host/lib/gateway/noise.js';
import { computeRelayProof, dialRelay, normalizeRelayUrl, relayKeyHash } from '../agent-host/lib/gateway/relay.js';
import { startAgentHost } from '../agent-host/lib/server.js';

const execFileAsync = promisify(execFile);
const CLI = fileURLToPath(new URL('../agent-host/bin/dsh-go-agents.js', import.meta.url));
const TIMEOUT = { timeout: 45_000 };

const home = mkdtempSync(join(tmpdir(), 'gw-relay-home-'));
const savedEnv = {
  HOME: process.env.HOME,
  USERPROFILE: process.env.USERPROFILE,
  DSH_GO_RELAY_URL: process.env.DSH_GO_RELAY_URL,
  DSH_GO_RELAY_TOKEN: process.env.DSH_GO_RELAY_TOKEN,
  DSH_GO_P2P: process.env.DSH_GO_P2P,
};
process.env.HOME = process.env.USERPROFILE = home;
delete process.env.DSH_GO_RELAY_URL;
delete process.env.DSH_GO_RELAY_TOKEN;
// Keep relay-only tests deterministic without background WebRTC P2P auto-upgrade.
process.env.DSH_GO_P2P = '0';
after(() => {
  for (const [k, v] of Object.entries(savedEnv)) {
    if (v === undefined) delete process.env[k];
    else process.env[k] = v;
  }
  rmSync(home, { recursive: true, force: true });
});

function cleanup(t) {
  const undo = [];
  t.after(async () => { for (const fn of undo.reverse()) await fn(); });
  return fn => undo.push(fn);
}

async function until(check, ms = 10_000) {
  for (const stop = Date.now() + ms; ;) {
    const value = await check();
    if (value) return value;
    if (Date.now() > stop) throw new Error(`timed out: ${check}`);
    await sleep(15);
  }
}

// ── minimal RFC 6455 + dsh-go-relay/1 test server ────────────────────────────

function wsFrame(opcode, payload) {
  const body = Buffer.isBuffer(payload) ? payload : Buffer.from(payload);
  const header = body.length < 126
    ? Buffer.from([0x80 | opcode, body.length])
    : body.length < 65536
      ? Buffer.from([0x80 | opcode, 126, body.length >> 8, body.length & 0xff])
      : (() => {
        const b = Buffer.alloc(10);
        b[0] = 0x80 | opcode;
        b[1] = 127;
        b.writeBigUInt64BE(BigInt(body.length), 2);
        return b;
      })();
  return Buffer.concat([header, body]);
}

function acceptWs(req, socket, head) {
  const key = req.headers['sec-websocket-key'];
  const accept = createHash('sha1').update(`${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11`).digest('base64');
  socket.write(
    `HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${accept}\r\n\r\n`,
  );
  let closed = false;
  let buf = head?.length ? Buffer.from(head) : Buffer.alloc(0);
  let fragOpcode = 0;
  let fragParts = [];
  const handlers = { text: () => {}, binary: () => {}, close: () => {} };

  const ws = {
    socket,
    get closed() { return closed; },
    onText(fn) { handlers.text = fn; },
    onBinary(fn) { handlers.binary = fn; },
    onClose(fn) { handlers.close = fn; },
    sendText(obj) { if (!closed && !socket.destroyed) socket.write(wsFrame(0x01, typeof obj === 'string' ? obj : JSON.stringify(obj))); },
    sendBinary(data) { if (!closed && !socket.destroyed) socket.write(wsFrame(0x02, data)); },
    close(code = 1000, reason = '') {
      if (closed) return;
      closed = true;
      if (!socket.destroyed) {
        const r = Buffer.from(reason);
        const payload = Buffer.alloc(2 + r.length);
        payload.writeUInt16BE(code, 0);
        r.copy(payload, 2);
        socket.end(wsFrame(0x08, payload));
      }
      handlers.close(code);
    },
    destroy() {
      if (closed) return;
      closed = true;
      socket.destroy();
      handlers.close(1006);
    },
  };

  const pump = () => {
    while (buf.length >= 2) {
      const fin = (buf[0] & 0x80) !== 0;
      const opcode = buf[0] & 0x0f;
      const masked = (buf[1] & 0x80) !== 0;
      let len = buf[1] & 0x7f;
      let at = 2;
      if (len === 126) {
        if (buf.length < 4) return;
        len = buf.readUInt16BE(2);
        at = 4;
      } else if (len === 127) {
        if (buf.length < 10) return;
        len = Number(buf.readBigUInt64BE(2));
        at = 10;
      }
      const need = at + (masked ? 4 : 0) + len;
      if (buf.length < need) return;
      let payload = buf.subarray(at + (masked ? 4 : 0), need);
      if (masked) {
        const mask = buf.subarray(at, at + 4);
        payload = Buffer.from(payload);
        for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i & 3];
      } else {
        payload = Buffer.from(payload);
      }
      buf = buf.subarray(need);

      if (opcode === 0x08) { ws.close(1000); return; }
      if (opcode === 0x09) { if (!closed) socket.write(wsFrame(0x0a, payload)); continue; }
      if (opcode === 0x0a) continue;
      if (opcode === 0x00) {
        fragParts.push(payload);
        if (!fin) continue;
        const full = Buffer.concat(fragParts);
        const op = fragOpcode;
        fragParts = [];
        fragOpcode = 0;
        if (op === 0x01) handlers.text(full.toString('utf8'));
        else if (op === 0x02) handlers.binary(full);
      } else if (!fin) {
        fragOpcode = opcode;
        fragParts = [payload];
      } else if (opcode === 0x01) {
        handlers.text(payload.toString('utf8'));
      } else if (opcode === 0x02) {
        handlers.binary(payload);
      }
    }
  };

  socket.on('data', chunk => { buf = buf.length ? Buffer.concat([buf, chunk]) : chunk; pump(); });
  socket.on('error', () => ws.destroy());
  socket.on('close', () => {
    if (!closed) { closed = true; handlers.close(1006); }
  });
  if (buf.length) pump();
  return ws;
}

const sameStr = (a, b) => {
  const ba = Buffer.from(String(a ?? ''));
  const bb = Buffer.from(String(b ?? ''));
  return ba.length === bb.length && timingSafeEqual(ba, bb);
};

async function startTestRelay(undo, { token = null, basePath = '', heartbeatMs = 25_000 } = {}) {
  const hosts = new Map(); // keyHash -> ws
  const pending = new Map(); // streamId -> { keyHash, ticket, dialerWs, timer }
  const activePairs = new Set(); // { a, b }
  const stats = { registrations: 0, pongs: 0, streams: 0, binaryFrames: 0, receivedAuths: [] };

  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    if (url.pathname === `${basePath}/healthz`) {
      res.writeHead(200, { 'content-type': 'application/json', 'cache-control': 'no-store' });
      res.end(JSON.stringify({ ok: true, protocol: 'dsh-go-relay/1' }));
      return;
    }
    res.writeHead(404);
    res.end();
  });

  server.on('upgrade', (req, socket, head) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    const path = url.pathname;
    if (!path.startsWith(`${basePath}/v1/`)) {
      socket.end('HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n');
      return;
    }
    const route = path.slice(basePath.length);
    const idParam = url.searchParams.get('id');
    const ws = acceptWs(req, socket, head);

    if (route === '/v1/host') {
      let step = 'register';
      let expectedProof = null;
      let hostHash = null;
      let pingTimer = null;
      ws.onText(raw => {
        const msg = JSON.parse(raw);
        if (step === 'register') {
          if (msg.type !== 'register' || msg.v !== 1 || typeof msg.publicKey !== 'string') {
            ws.sendText({ type: 'error', code: 'bad-request', message: 'invalid register' });
            return ws.close(4000);
          }
          stats.receivedAuths.push(msg.auth);
          const pubBuf = Buffer.from(msg.publicKey, 'base64url');
          if (pubBuf.length !== 32) {
            ws.sendText({ type: 'error', code: 'bad-request', message: 'invalid key' });
            return ws.close(4000);
          }
          hostHash = relayKeyHash(pubBuf);
          if (idParam && idParam !== hostHash) {
            ws.sendText({ type: 'error', code: 'bad-request', message: 'id mismatch' });
            return ws.close(4000);
          }
          if (token && !sameStr(msg.auth, token)) {
            ws.sendText({ type: 'error', code: 'unauthorized', message: 'invalid relay token' });
            return ws.close(4001);
          }
          const nonce = randomBytes(32).toString('base64url');
          const eph = generateKey();
          const shared = dh(eph.privateKey, pubBuf);
          expectedProof = createHmac('sha256', shared)
            .update(`dsh-go-relay/1:register:${nonce}:${msg.publicKey}`)
            .digest('base64url');
          step = 'prove';
          ws.sendText({ type: 'challenge', nonce, serverPublicKey: eph.publicKey.toString('base64url') });
        } else if (step === 'prove') {
          if (msg.type !== 'prove' || !sameStr(msg.proof, expectedProof)) {
            ws.sendText({ type: 'error', code: 'auth-failed', message: 'bad proof' });
            return ws.close(4001);
          }
          const prev = hosts.get(hostHash);
          if (prev && prev !== ws) prev.close(4003, 'replaced');
          hosts.set(hostHash, ws);
          step = 'ready';
          stats.registrations++;
          ws.sendText({ type: 'registered', v: 1, heartbeatMs });
          pingTimer = setInterval(() => ws.sendText({ type: 'ping', t: Date.now() }), heartbeatMs);
          pingTimer.unref();
        } else if (step === 'ready') {
          if (msg.type === 'pong') stats.pongs++;
          else if (msg.type === 'ping') ws.sendText({ type: 'pong', t: msg.t });
        }
      });
      ws.onClose(() => {
        clearInterval(pingTimer);
        if (hostHash && hosts.get(hostHash) === ws) hosts.delete(hostHash);
      });
      return;
    }

    if (route === '/v1/dial') {
      ws.onText(raw => {
        const msg = JSON.parse(raw);
        if (msg.type !== 'dial' || msg.v !== 1 || typeof msg.target !== 'string') {
          ws.sendText({ type: 'error', code: 'bad-request', message: 'invalid dial' });
          return ws.close(4000);
        }
        if (token && !sameStr(msg.auth, token)) {
          ws.sendText({ type: 'error', code: 'unauthorized', message: 'invalid relay token' });
          return ws.close(4001);
        }
        if (idParam && idParam !== msg.target) {
          ws.sendText({ type: 'error', code: 'bad-request', message: 'target mismatch' });
          return ws.close(4000);
        }
        const hostWs = hosts.get(msg.target);
        if (!hostWs) {
          ws.sendText({ type: 'error', code: 'host-offline', message: 'host is offline' });
          return ws.close(4004);
        }
        const streamId = randomBytes(16).toString('base64url');
        const ticket = randomBytes(32).toString('base64url');
        const timer = setTimeout(() => {
          if (!pending.delete(streamId)) return;
          ws.sendText({ type: 'error', code: 'timeout', message: 'host did not answer' });
          ws.close(4008);
        }, 20_000);
        timer.unref();
        pending.set(streamId, { keyHash: msg.target, ticket, dialerWs: ws, timer });
        ws.onClose(() => {
          const entry = pending.get(streamId);
          if (entry) { clearTimeout(entry.timer); pending.delete(streamId); }
        });
        hostWs.sendText({ type: 'incoming', streamId, ticket });
      });
      return;
    }

    if (route === '/v1/attach') {
      ws.onText(raw => {
        const msg = JSON.parse(raw);
        const entry = msg.type === 'attach' && msg.v === 1 ? pending.get(msg.streamId) : null;
        if (!entry || !sameStr(entry.ticket, msg.ticket) || (idParam && idParam !== entry.keyHash)) {
          ws.sendText({ type: 'error', code: 'invalid-ticket', message: 'invalid ticket' });
          return ws.close(4001);
        }
        clearTimeout(entry.timer);
        pending.delete(msg.streamId);
        const dialerWs = entry.dialerWs;
        const pair = { a: dialerWs, b: ws };
        activePairs.add(pair);
        stats.streams++;
        dialerWs.onBinary(data => { stats.binaryFrames++; ws.sendBinary(data); });
        ws.onBinary(data => { stats.binaryFrames++; dialerWs.sendBinary(data); });
        const tearDown = () => {
          activePairs.delete(pair);
          dialerWs.close(1000);
          ws.close(1000);
        };
        dialerWs.onClose(tearDown);
        ws.onClose(tearDown);
        dialerWs.sendText({ type: 'ready', streamId: msg.streamId });
        ws.sendText({ type: 'ready', streamId: msg.streamId });
      });
      return;
    }

    ws.close(4004);
  });

  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const url = `http://127.0.0.1:${port}${basePath}`;
  undo(async () => {
    for (const hostWs of [...hosts.values()]) hostWs.destroy();
    for (const pair of [...activePairs]) { pair.a.destroy(); pair.b.destroy(); }
    for (const entry of [...pending.values()]) { clearTimeout(entry.timer); entry.dialerWs.destroy(); }
    await new Promise(resolve => server.close(resolve));
  });
  return {
    url,
    port,
    hosts,
    activePairs,
    stats,
    cutStreams() {
      for (const pair of [...activePairs]) { pair.a.destroy(); pair.b.destroy(); }
    },
  };
}

async function startHost(undo, { dataRoot, name = 'host', gateway, dsh } = {}) {
  const root = dataRoot ?? mkdtempSync(join(tmpdir(), 'gw-relay-host-'));
  const service = await startAgentHost({
    host: '127.0.0.1',
    dataRoot: root,
    gateway: {
      name,
      listen: { host: '127.0.0.1', port: 0, discoveryPort: null },
      backoff: { min: 40, max: 300 },
      ...gateway,
    },
    dsh: { home, env: { PATH: '' }, ...dsh },
  });
  const url = new URL(service.url), token = url.searchParams.get('token');
  const api = async (path, body) => {
    const response = await fetch(`${url.origin}${path}`, {
      method: body ? 'POST' : 'GET',
      headers: { authorization: `Bearer ${token}`, ...body ? { 'content-type': 'application/json' } : {} },
      body: body && JSON.stringify(body),
      signal: AbortSignal.timeout(20_000),
    });
    return { status: response.status, ...await response.json() };
  };
  undo(async () => {
    await service.close();
    if (!dataRoot) rmSync(root, { recursive: true, force: true });
  });
  return {
    service,
    gateway: service.gateway,
    root,
    token,
    url,
    api,
    state: () => api('/dsh-go/v1/gateway'),
    post: body => api('/dsh-go/v1/gateway', body),
  };
}

/** Strips LAN addresses from a pairing link so only `&r=` remains. */
const relayOnlyLink = link => {
  const parsed = new URL(link);
  parsed.searchParams.set('a', '');
  return parsed.toString();
};

// ── unit tests: URL normalization, keyHash, proof, parseLink ─────────────────

test('relay: normalizeRelayUrl enforces TLS on public hosts and allows local/private plain http/ws', () => {
  assert.equal(normalizeRelayUrl('https://relay.example.com/'), 'https://relay.example.com');
  assert.equal(normalizeRelayUrl('wss://relay.example.com:443/sub/path///'), 'https://relay.example.com/sub/path');
  assert.equal(normalizeRelayUrl('https://relay.example.com:8443/r/'), 'https://relay.example.com:8443/r');

  for (const [input, expected] of [
    ['http://127.0.0.1:8787/', 'http://127.0.0.1:8787'],
    ['ws://127.0.0.1:8787/relay/', 'http://127.0.0.1:8787/relay'],
    ['ws://[::1]:8787/r', 'http://[::1]:8787/r'],
    ['http://localhost:8080', 'http://localhost:8080'],
    ['http://10.0.0.5:8787', 'http://10.0.0.5:8787'],
    ['http://172.16.0.1:8787', 'http://172.16.0.1:8787'],
    ['http://172.31.255.254:8787', 'http://172.31.255.254:8787'],
    ['http://192.168.1.50:8787', 'http://192.168.1.50:8787'],
    ['http://100.64.0.1:8787', 'http://100.64.0.1:8787'],
    ['http://100.127.255.254:8787', 'http://100.127.255.254:8787'],
    ['http://[fc00::1]:8787', 'http://[fc00::1]:8787'],
    ['http://[fd12:3456::1]:8787', 'http://[fd12:3456::1]:8787'],
    ['http://[fe80::1]:8787', 'http://[fe80::1]:8787'],
    ['ws://home-server.local:8787/', 'http://home-server.local:8787'],
  ]) {
    assert.equal(normalizeRelayUrl(input), expected, input);
  }

  for (const bad of [
    '',
    '   ',
    'not-a-url',
    'ftp://relay.example.com',
    'http://relay.example.com',
    'ws://8.8.8.8:8787',
    'http://172.15.0.1:8787',
    'http://172.32.0.1:8787',
    'http://100.63.255.255:8787',
    'http://100.128.0.1:8787',
    'http://[2001:db8::1]:8787',
    'http://.local:8787',
    'https://user:pass@relay.example.com',
    'https://relay.example.com/?q=1',
    'https://relay.example.com/#frag',
  ]) {
    assert.throws(() => normalizeRelayUrl(bad), { code: 'bad-relay' }, `should reject ${bad}`);
  }
});

test('relay: relayKeyHash, computeRelayProof and parseLink handle valid and invalid inputs', () => {
  const host = generateKey();
  const server = generateKey();
  const hash = relayKeyHash(host.publicKey);
  assert.match(hash, /^[A-Za-z0-9_-]{43}$/);
  assert.equal(hash, relayKeyHash(host.publicKey.toString('base64url')));
  assert.throws(() => relayKeyHash(Buffer.alloc(16)), { code: 'bad-key' });

  const nonce = randomBytes(32).toString('base64url');
  const pubStr = host.publicKey.toString('base64url');
  const proof = computeRelayProof({
    privateKey: host.privateKey,
    serverPublicKey: server.publicKey,
    nonce,
    publicKey: pubStr,
  });
  const expected = createHmac('sha256', dh(server.privateKey, host.publicKey))
    .update(`dsh-go-relay/1:register:${nonce}:${pubStr}`)
    .digest('base64url');
  assert.equal(proof, expected);
  // All-zero low-order X25519 public key must be rejected.
  assert.throws(() => computeRelayProof({
    privateKey: host.privateKey,
    serverPublicKey: Buffer.alloc(32),
    nonce,
    publicKey: pubStr,
  }));

  const lanOnly = parseLink(`dshgo://pair?v=1&k=${pubStr}&s=sec&n=Desk&a=127.0.0.1:47200`);
  assert.deepEqual(lanOnly, { publicKey: pubStr, secret: 'sec', name: 'Desk', addresses: ['127.0.0.1:47200'], relay: null });

  const relayOnly = parseLink(`dshgo://pair?v=1&k=${pubStr}&s=sec&n=Desk&a=&r=${encodeURIComponent('wss://relay.example.com/r/')}`);
  assert.deepEqual(relayOnly, { publicKey: pubStr, secret: 'sec', name: 'Desk', addresses: [], relay: 'https://relay.example.com/r' });

  const noAddrParam = parseLink(`dshgo://pair?v=1&k=${pubStr}&s=sec&r=${encodeURIComponent('https://relay.example.com')}`);
  assert.deepEqual(noAddrParam.addresses, []);
  assert.equal(noAddrParam.relay, 'https://relay.example.com');

  assert.throws(() => parseLink(`dshgo://pair?v=1&k=${pubStr}&s=sec&a=`), { code: 'bad-link' });
  assert.throws(() => parseLink(`dshgo://pair?v=1&k=${pubStr}&s=sec&r=${encodeURIComponent('http://public.example.com')}`), { code: 'bad-link' });
});

// ── host registration, pairing over relay, streams, and path tracking ────────

test('relay: host registers via X25519 challenge-response, embeds &r= in pair(), and serves agents & hive streams over relay', TIMEOUT, async t => {
  const undo = cleanup(t);
  const relay = await startTestRelay(undo, { basePath: '/relay', heartbeatMs: 120 });
  const host = await startHost(undo, { name: 'studio' });

  // Idle host does not connect even after configuring relay until pairing or paired devices exist.
  const configured = await host.post({ action: 'relay', enabled: true, url: `${relay.url}/` });
  assert.equal(configured.status, 200);
  assert.deepEqual(configured.relay, {
    enabled: true, url: relay.url, hasToken: false, status: 'off', error: null,
  });

  // pair() connects to relay and waits briefly so relay.status is already 'connected' and link has &r=.
  const pairedState = await host.post({ action: 'pair' });
  assert.equal(pairedState.status, 200);
  assert.equal(pairedState.relay.status, 'connected');
  assert.equal(pairedState.relay.error, null);
  const parsed = parseLink(pairedState.pairing.link);
  assert.equal(parsed.relay, relay.url);

  // Verify heartbeat ping/pong is answered by RelayClient.
  await until(() => relay.stats.pongs >= 1);

  // Dialer pairs over relay ONLY (no LAN addresses), then opens both `agents` HTTP and `hive` streams.
  const phoneKey = generateKey();
  const phoneId = fingerprint(phoneKey.publicKey);
  const dialed = await dialGateway({
    addresses: [],
    relay: parsed.relay,
    hostKey: Buffer.from(parsed.publicKey, 'base64url'),
    identity: phoneKey,
    hello: { name: 'Phone', platform: 'ios', pair: parsed.secret },
  });
  undo(() => dialed.wire.close());
  assert.equal(dialed.path, 'relay');
  assert.equal(dialed.reply.name, 'studio');
  assert.equal(dialed.reply.token, host.token);

  // Host adopts the connection once the dialer's initial encrypted PING arrives through the relay.
  await until(async () => (await host.state()).devices[0]?.online === true);
  const afterPair = await host.state();
  assert.deepEqual(
    afterPair.devices.map(({ id, name, kind, online, path }) => ({ id, name, kind, online, path })),
    [{ id: phoneId, name: 'Phone', kind: 'app', online: true, path: 'relay' }],
  );

  // Open `agents` stream and send a real HTTP GET /dsh-go/v1/gateway through the relay!
  const httpStream = dialed.wire.open('agents');
  const httpResponse = await new Promise((resolve, reject) => {
    const chunks = [];
    httpStream.on('data', chunk => chunks.push(chunk));
    httpStream.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    httpStream.on('error', reject);
    httpStream.end(`GET /dsh-go/v1/gateway HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer ${dialed.reply.token}\r\nConnection: close\r\n\r\n`);
  });
  assert.match(httpResponse, /^HTTP\/1\.1 200 OK/);
  const body = JSON.parse(httpResponse.split('\r\n\r\n')[1]);
  assert.equal(body.id, afterPair.id);
  assert.equal(body.devices[0].path, 'relay');

  // Open `hive` stream and verify JSON node greeting arrives over relay.
  const hiveStream = dialed.wire.open('hive');
  const hiveLine = await new Promise((resolve, reject) => {
    let text = '';
    hiveStream.setEncoding('utf8');
    hiveStream.on('data', chunk => {
      text += chunk;
      const idx = text.indexOf('\n');
      if (idx >= 0) resolve(JSON.parse(text.slice(0, idx)));
    });
    hiveStream.on('error', reject);
  });
  assert.equal(hiveLine.node, host.gateway.node().id);
  hiveStream.destroy();

  // Rejected stranger over relay receives Noise error cleanly.
  await assert.rejects(
    dialGateway({
      addresses: [],
      relay: parsed.relay,
      hostKey: Buffer.from(parsed.publicKey, 'base64url'),
      identity: generateKey(),
      hello: { name: 'Stranger', platform: 'android' },
    }),
    { code: 'unknown' },
  );

  // Large transfer (>300 KiB) over relay exercises multi-frame binary WS streaming & backpressure.
  const large = randomBytes(320 * 1024).toString('base64');
  const hostNode = host.gateway.node();
  hostNode.feed('t/big').append({ payload: large });
  const bigStream = dialed.wire.open('hive');
  const gotBig = await new Promise((resolve, reject) => {
    let buf = '';
    let sentSub = false;
    bigStream.setEncoding('utf8');
    bigStream.on('data', chunk => {
      buf += chunk;
      for (let idx; (idx = buf.indexOf('\n')) >= 0;) {
        const line = buf.slice(0, idx);
        buf = buf.slice(idx + 1);
        if (!line) continue;
        const msg = JSON.parse(line);
        if (!sentSub && msg.node) {
          sentSub = true;
          bigStream.write(`${JSON.stringify({ node: 'phone-probe' })}\n`);
          bigStream.write(`${JSON.stringify(['open', 1, `${hostNode.id}/t/big`, {}])}\n`);
        } else if (Array.isArray(msg) && msg[0] === 'data' && msg[1] === 1 && Array.isArray(msg[2])) {
          const hit = msg[2].find(entry => entry?.[1]?.payload === large);
          if (hit) resolve(hit[1].payload);
        }
      }
    });
    bigStream.on('error', reject);
  });
  assert.equal(gotBig, large);
  bigStream.destroy();

  // Removing the last device disconnects relay and closes listener.
  await host.post({ action: 'remove', id: phoneId });
  await until(() => dialed.wire.closed);
  const idle = await host.state();
  assert.equal(idle.listening, false);
  assert.equal(idle.relay.status, 'off');
  await until(() => relay.hosts.size === 0);
});

// ── two computers join over Relay ONLY and exchange Hive frames ──────────────

test('relay: two computers pair via join() over relay only, exchange Hive frames, and reconnect after cut', TIMEOUT, async t => {
  const undo = cleanup(t);
  const relay = await startTestRelay(undo);
  const a = await startHost(undo, { name: 'alpha' });
  const b = await startHost(undo, { name: 'beta' });

  await a.post({ action: 'relay', enabled: true, url: relay.url });
  const aPair = await a.post({ action: 'pair' });
  assert.equal(aPair.relay.status, 'connected');

  // Strip LAN addresses completely so computer B MUST pair & talk over relay.
  const link = relayOnlyLink(aPair.pairing.link);
  const joined = await b.post({ action: 'join', link });
  assert.equal(joined.status, 200);
  assert.deepEqual(
    joined.devices.map(({ name, kind, online, path }) => ({ name, kind, online, path })),
    [{ name: 'alpha', kind: 'computer', online: true, path: 'relay' }],
  );
  await until(async () => (await a.state()).devices[0]?.online === true);
  assert.equal((await a.state()).devices[0].path, 'relay');

  // Exchange real Hive frames both ways over relay!
  const nodeA = a.gateway.node(), nodeB = b.gateway.node();
  await until(() => nodeA.reaches(nodeB.id) && nodeB.reaches(nodeA.id));
  const fromA = [], fromB = [];
  nodeB.subscribe(`${nodeA.id}/t/chat`, {}, entries => fromA.push(...entries.map(e => e[1].text)));
  nodeA.subscribe(`${nodeB.id}/talk`, {}, entries => fromB.push(...entries.map(e => e[1].text)));
  nodeA.feed('t/chat').append({ text: 'wan-hello-1' });
  nodeB.feed('talk').append({ text: 'wan-reply-1' });
  await until(() => fromA.length === 1 && fromB.length === 1);
  assert.deepEqual(fromA, ['wan-hello-1']);
  assert.deepEqual(fromB, ['wan-reply-1']);

  // Cut the relay data stream: computer B redials over relay automatically and resumes Hive!
  relay.cutStreams();
  await until(async () => (await b.state()).devices[0]?.online === false);
  await until(async () => (await b.state()).devices[0]?.online === true);
  assert.equal((await b.state()).devices[0].path, 'relay');
  nodeA.feed('t/chat').append({ text: 'wan-hello-2' });
  await until(() => fromA.length === 2);
  assert.deepEqual(fromA, ['wan-hello-1', 'wan-hello-2']);

  // Also verify hybrid fallback: unreachable LAN address + valid relay falls back to relay.
  const c = await startHost(undo, { name: 'gamma' });
  const aPair2 = await a.post({ action: 'pair' });
  const unreachableLan = new URL(aPair2.pairing.link);
  unreachableLan.searchParams.set('a', '127.0.0.1:1');
  const joinedC = await c.post({ action: 'join', link: unreachableLan.toString() });
  assert.equal(joinedC.status, 200);
  assert.equal(joinedC.devices[0].online, true);
  assert.equal(joinedC.devices[0].path, 'relay');
});

// ── RELAY_TOKEN auth, configureRelay toggling, persistence & env overrides ───

test('relay: RELAY_TOKEN auth, configureRelay toggling, token secrecy, persistence, and env overrides', TIMEOUT, async t => {
  const undo = cleanup(t);
  const relay = await startTestRelay(undo, { token: 'top-secret-token' });
  const rootA = mkdtempSync(join(tmpdir(), 'gw-relay-auth-a-'));
  undo(() => rmSync(rootA, { recursive: true, force: true }));
  let a = await startHost(undo, { dataRoot: rootA, name: 'auth-a' });
  const b = await startHost(undo, { name: 'auth-b' });

  // Wrong token fails host registration with 'unauthorized'.
  await a.post({ action: 'relay', enabled: true, url: relay.url, token: 'wrong-token' });
  const badPair = await a.post({ action: 'pair' });
  assert.equal(badPair.relay.status, 'error');
  assert.equal(badPair.relay.error, 'unauthorized');
  assert.equal(badPair.relay.hasToken, true);
  assert.equal('token' in badPair.relay, false, 'plaintext token must never be exposed in GET/POST state');

  // Set correct token -> connects cleanly.
  const fixed = await a.post({ action: 'relay', token: 'top-secret-token' });
  assert.equal(fixed.status, 200);
  await until(async () => (await a.state()).relay.status === 'connected');
  assert.equal((await a.state()).relay.error, null);

  const link = relayOnlyLink((await a.post({ action: 'pair' })).pairing.link);

  // Dialing without token or with wrong token fails with allowlisted 'relay-auth'.
  const noTok = await b.post({ action: 'join', link });
  assert.equal(noTok.status, 502);
  assert.equal(noTok.error.code, 'relay-auth');
  const wrongTok = await b.post({ action: 'join', link, relayToken: 'nope' });
  assert.equal(wrongTok.status, 502);
  assert.equal(wrongTok.error.code, 'relay-auth');

  // Dialing with right token succeeds and saves token privately in devices.json (not in GET state).
  const okJoin = await b.post({ action: 'join', link, relayToken: 'top-secret-token' });
  assert.equal(okJoin.status, 200);
  assert.equal(okJoin.devices[0].path, 'relay');
  assert.equal('relayToken' in okJoin.devices[0], false);
  const devicesFile = join(b.root, 'gateway', 'devices.json');
  if (process.platform !== 'win32') assert.equal(statSync(devicesFile).mode & 0o777, 0o600);
  assert.equal(JSON.parse(readFileSync(devicesFile, 'utf8'))[0].relayToken, 'top-secret-token');

  // Toggling relay off disconnects host control WS; toggling back on reconnects preserving token.
  const disabled = await a.post({ action: 'relay', enabled: false });
  assert.deepEqual([disabled.relay.enabled, disabled.relay.status, disabled.relay.hasToken], [false, 'off', true]);
  await until(() => relay.hosts.size === 0);
  // Offline host maps to 'unreachable' for dialers.
  await assert.rejects(
    dialRelay({ relayUrl: relay.url, targetPublicKey: a.gateway.key.publicKey, auth: 'top-secret-token' }),
    { code: 'unreachable' },
  );

  // Re-enable without passing token -> keeps existing token and reconnects.
  await a.post({ action: 'relay', enabled: true });
  await until(async () => (await a.state()).relay.status === 'connected');

  // Persisted relay config survives host restart.
  await a.service.close();
  a = await startHost(undo, { dataRoot: rootA, name: 'auth-a' });
  await until(async () => (await a.state()).relay.status === 'connected');
  assert.equal((await a.state()).relay.hasToken, true);

  // Clear token with null -> fails auth again.
  const cleared = await a.post({ action: 'relay', token: null });
  assert.equal(cleared.relay.hasToken, false);
  await until(async () => (await a.state()).relay.status === 'error');

  // Env override DSH_GO_RELAY_URL / DSH_GO_RELAY_TOKEN works without writing token to identity.json.
  const envHost = await startHost(undo, {
    name: 'env-host',
    gateway: { env: { DSH_GO_RELAY_URL: relay.url, DSH_GO_RELAY_TOKEN: 'top-secret-token' } },
  });
  const envPaired = await envHost.post({ action: 'pair' });
  assert.equal(envPaired.relay.enabled, true);
  assert.equal(envPaired.relay.status, 'connected');
  assert.equal(envPaired.relay.hasToken, true);
  const idJson = JSON.parse(readFileSync(join(envHost.root, 'gateway', 'identity.json'), 'utf8'));
  assert.equal(idJson.relay, undefined, 'env token must not be written to identity.json');
});

// ── CLI commands: relay, pair, join, devices ─────────────────────────────────

test('relay: CLI pair, join, relay and devices commands talk to running host and report when stopped', TIMEOUT, async t => {
  const undo = cleanup(t);
  const relay = await startTestRelay(undo, { token: 'cli-secret' });
  const runCli = args => execFileAsync(process.execPath, [CLI, ...args], { timeout: 20_000 });

  // Stopped host gives a helpful error.
  const emptyRoot = mkdtempSync(join(tmpdir(), 'gw-cli-empty-'));
  undo(() => rmSync(emptyRoot, { recursive: true, force: true }));
  await assert.rejects(
    runCli(['relay', 'status', '--data', emptyRoot]),
    err => err.code === 1 && /not running/i.test(err.stderr),
  );

  const a = await startHost(undo, { name: 'cli-alpha' });
  const b = await startHost(undo, { name: 'cli-beta' });

  // relay set / status / off / on
  const setOut = await runCli(['relay', 'set', relay.url, '--token', 'cli-secret', '--data', a.root, '--json']);
  const setJson = JSON.parse(setOut.stdout);
  assert.deepEqual([setJson.enabled, setJson.url, setJson.hasToken], [true, relay.url, true]);

  const offOut = await runCli(['relay', 'off', '--data', a.root, '--json']);
  assert.equal(JSON.parse(offOut.stdout).enabled, false);

  const onOut = await runCli(['relay', 'on', '--data', a.root]);
  assert.match(onOut.stdout, /relay:/);

  const statusOut = await runCli(['relay', 'status', '--data', a.root, '--json']);
  assert.equal(JSON.parse(statusOut.stdout).enabled, true);

  // pair --relay --relay-token --json (and human-readable)
  const pairJsonOut = await runCli(['pair', '--relay', relay.url, '--relay-token', 'cli-secret', '--data', a.root, '--json']);
  const pairState = JSON.parse(pairJsonOut.stdout);
  assert.equal(pairState.relay.status, 'connected');
  assert.equal(parseLink(pairState.pairing.link).relay, relay.url);

  const pairTextOut = await runCli(['pair', '--data', a.root]);
  assert.match(pairTextOut.stdout, /^link: dshgo:\/\/pair\?/m);
  assert.match(pairTextOut.stdout, /^expires: /m);
  assert.match(pairTextOut.stdout, /^relay: connected /m);

  // join <relayOnlyLink> --relay-token --json
  const link = relayOnlyLink(pairState.pairing.link);
  const joinOut = await runCli(['join', link, '--relay-token', 'cli-secret', '--data', b.root, '--json']);
  const joinState = JSON.parse(joinOut.stdout);
  assert.equal(joinState.devices.length, 1);
  assert.equal(joinState.devices[0].path, 'relay');

  // devices --json and human-readable
  await until(async () => (await a.state()).devices[0]?.online === true);
  const devJsonOut = await runCli(['devices', '--data', a.root, '--json']);
  const devs = JSON.parse(devJsonOut.stdout);
  assert.equal(devs.length, 1);
  assert.equal(devs[0].name, 'cli-beta');
  assert.equal(devs[0].online, true);
  assert.equal(devs[0].path, 'relay');

  const devTextOut = await runCli(['devices', '--data', a.root]);
  assert.match(devTextOut.stdout, /cli-beta/);
  assert.match(devTextOut.stdout, /online \(relay\)/);
});

test('relay: changing or clearing relay URL automatically clears prior token unless replaced', TIMEOUT, async t => {
  const undo = cleanup(t);
  const relayA = await startTestRelay(undo, { token: 'secret-relay-a' });
  const relayB = await startTestRelay(undo, { token: null });
  const host = await startHost(undo, { name: 'token-fence' });

  // Configure Relay A with token and connect via pair().
  const init = await host.post({ action: 'relay', enabled: true, url: relayA.url, token: 'secret-relay-a' });
  assert.equal(init.status, 200);
  assert.equal(init.relay.hasToken, true);
  const paired = await host.post({ action: 'pair' });
  assert.equal(paired.relay.status, 'connected');
  assert.deepEqual(relayA.stats.receivedAuths, ['secret-relay-a']);

  // Saving the same canonical URL (trailing slash) without a token preserves the existing token.
  const sameUrl = await host.post({ action: 'relay', enabled: true, url: `${relayA.url}/` });
  assert.equal(sameUrl.status, 200);
  assert.equal(sameUrl.relay.hasToken, true);
  assert.equal(JSON.parse(readFileSync(join(host.root, 'gateway', 'identity.json'), 'utf8')).relay.token, 'secret-relay-a');

  // Switching URL to Relay B without supplying a token MUST clear the token so secret-relay-a is never sent to B.
  const switched = await host.post({ action: 'relay', enabled: true, url: relayB.url });
  assert.equal(switched.status, 200);
  assert.equal(switched.relay.url, relayB.url);
  assert.equal(switched.relay.hasToken, false);
  assert.equal(JSON.parse(readFileSync(join(host.root, 'gateway', 'identity.json'), 'utf8')).relay.token, null);
  await until(async () => (await host.state()).relay.status === 'connected');
  assert.ok(relayB.stats.receivedAuths.length >= 1);
  assert.equal(relayB.stats.receivedAuths.includes('secret-relay-a'), false, 'token for Relay A must never be sent to Relay B');
  assert.equal(relayB.stats.receivedAuths.at(-1), undefined);

  // Switching URL WITH a new replacement token persists and uses the new token.
  const replaced = await host.post({ action: 'relay', enabled: true, url: relayA.url, token: 'secret-relay-a' });
  assert.equal(replaced.status, 200);
  assert.equal(replaced.relay.hasToken, true);
  await until(async () => (await host.state()).relay.status === 'connected');

  // Clearing URL without passing token clears both enabled and stored token.
  const cleared = await host.post({ action: 'relay', url: null });
  assert.equal(cleared.status, 200);
  assert.deepEqual([cleared.relay.enabled, cleared.relay.url, cleared.relay.hasToken], [false, null, false]);
  assert.equal(JSON.parse(readFileSync(join(host.root, 'gateway', 'identity.json'), 'utf8')).relay.token, null);

  // Env-provided DSH_GO_RELAY_TOKEN for Relay A must also NOT leak to Relay B when URL is overridden.
  const envHost = await startHost(undo, {
    name: 'env-token-fence',
    gateway: { env: { DSH_GO_RELAY_URL: relayA.url, DSH_GO_RELAY_TOKEN: 'secret-relay-a' } },
  });
  await envHost.post({ action: 'pair' });
  const envSwitched = await envHost.post({ action: 'relay', enabled: true, url: relayB.url });
  assert.equal(envSwitched.relay.hasToken, false);
  await until(async () => (await envHost.state()).relay.status === 'connected');
  assert.equal(relayB.stats.receivedAuths.includes('secret-relay-a'), false);
});

test('relay: spoofed blind-relay error code "unknown" never yields GatewayError("unknown") or deletes a paired computer', TIMEOUT, async t => {
  const undo = cleanup(t);
  let spoofCode = 'unknown';
  let dialHits = 0;
  const spoofSockets = new Set();
  const spoofServer = http.createServer((_req, res) => { res.writeHead(404); res.end(); });
  spoofServer.on('upgrade', (req, socket, head) => {
    const ws = acceptWs(req, socket, head);
    spoofSockets.add(ws);
    ws.onClose(() => spoofSockets.delete(ws));
    ws.onText(() => {
      dialHits++;
      ws.sendText({ type: 'error', code: spoofCode, message: `spoof-${spoofCode}` });
      ws.close(4004, spoofCode);
    });
  });
  await new Promise(resolve => spoofServer.listen(0, '127.0.0.1', resolve));
  undo(async () => {
    for (const s of [...spoofSockets]) s.destroy();
    await new Promise(resolve => spoofServer.close(resolve));
  });
  const spoofUrl = `http://127.0.0.1:${spoofServer.address().port}`;
  const targetPub = generateKey().publicKey;

  for (const [rawCode, expectedCode] of [
    ['unauthorized', 'relay-auth'],
    ['relay-auth', 'relay-auth'],
    ['busy', 'busy'],
    ['rate-limit', 'busy'],
    ['host-offline', 'unreachable'],
    ['offline', 'unreachable'],
    ['unreachable', 'unreachable'],
    ['timeout', 'unreachable'],
    ['bad-request', 'relay-error'],
    ['unknown', 'relay-error'],
    ['expired', 'relay-error'],
    ['version', 'relay-error'],
    ['custom-unrecognized', 'relay-error'],
  ]) {
    spoofCode = rawCode;
    await assert.rejects(
      dialRelay({ relayUrl: spoofUrl, targetPublicKey: targetPub }),
      err => err.code === expectedCode,
      `${rawCode} -> ${expectedCode}`,
    );
  }

  // Gateway.#redial must NEVER remove a paired computer when an untrusted relay sends code: 'unknown'.
  spoofCode = 'unknown';
  dialHits = 0;
  const realRelay = await startTestRelay(undo);
  const a = await startHost(undo, { name: 'victim-a' });
  const bRoot = mkdtempSync(join(tmpdir(), 'gw-relay-spoof-b-'));
  undo(() => rmSync(bRoot, { recursive: true, force: true }));
  let b = await startHost(undo, { dataRoot: bRoot, name: 'victim-b' });

  await a.post({ action: 'relay', enabled: true, url: realRelay.url });
  const aPair = await a.post({ action: 'pair' });
  await b.post({ action: 'join', link: relayOnlyLink(aPair.pairing.link) });
  assert.equal((await b.state()).devices.length, 1);
  const peerId = (await b.state()).devices[0].id;

  // Point B's saved peer relay at the spoofing relay and restart B so #redial dials it.
  await b.service.close();
  const devicesPath = join(bRoot, 'gateway', 'devices.json');
  const savedDevices = JSON.parse(readFileSync(devicesPath, 'utf8'));
  savedDevices[0].addresses = [];
  savedDevices[0].relay = spoofUrl;
  const { writeFileSync } = await import('node:fs');
  writeFileSync(devicesPath, JSON.stringify(savedDevices, null, 2));

  b = await startHost(undo, { dataRoot: bRoot, name: 'victim-b', gateway: { backoff: { min: 20, max: 40 } } });
  await until(() => dialHits >= 3);
  const stateAfterSpoof = await b.state();
  assert.equal(stateAfterSpoof.devices.length, 1, 'untrusted relay error "unknown" must never delete a paired device');
  assert.equal(stateAfterSpoof.devices[0].id, peerId);
});
