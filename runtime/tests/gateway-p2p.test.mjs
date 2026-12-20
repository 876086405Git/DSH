// Tests for WebRTC P2P direct upgrade (`relay -> p2p` over encrypted in-band `p2p` stream):
// - Byte-exact `RTCH` 8 KiB chunk codec matching packages/dsh_remote/lib/src/transport/rtc_chunking.dart
// - ICE server normalization / merging / env config (`DSH_GO_P2P`, `DSH_GO_STUN_URLS`)
// - Deterministic mock-RTC upgrade, handover, failure/timeout isolation, and backward compatibility
// - Real Node 22 WebRTC DataChannel (`dsh-gw`) loopback via vendored `werift-dc.mjs` with relay shut down
import assert from 'node:assert/strict';
import { createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { EventEmitter } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';
import { dialGateway, fingerprint, parseLink } from '../agent-host/lib/gateway/gateway.js';
import { dh, generateKey } from '../agent-host/lib/gateway/noise.js';
import {
  initiateP2pUpgrade,
  P2P_CHANNEL_LABEL,
  RTCH_HEADER_BYTES,
  RTCH_MAX_MESSAGE_BYTES,
  RTCH_PAYLOAD_BYTES,
  RtcChunkCodec,
  RtcChunkError,
  rtcToDuplex,
} from '../agent-host/lib/gateway/p2p.js';
import { relayKeyHash } from '../agent-host/lib/gateway/relay.js';
import {
  DEFAULT_STUN_URLS,
  defaultStunIceServers,
  explicitStunIceServers,
  hasRtcFactory,
  isP2pDisabled,
  mergeIceServers,
  normalizeIceServers,
  parseStunUrls,
  resolveRtcFactory,
} from '../agent-host/lib/gateway/rtc.js';
import { startAgentHost } from '../agent-host/lib/server.js';

const TIMEOUT = { timeout: 45_000 };

const home = mkdtempSync(join(tmpdir(), 'gw-p2p-home-'));
const savedEnv = {
  HOME: process.env.HOME,
  USERPROFILE: process.env.USERPROFILE,
  DSH_GO_RELAY_URL: process.env.DSH_GO_RELAY_URL,
  DSH_GO_RELAY_TOKEN: process.env.DSH_GO_RELAY_TOKEN,
  DSH_GO_P2P: process.env.DSH_GO_P2P,
  DSH_GO_STUN_URLS: process.env.DSH_GO_STUN_URLS,
  DSH_GO_DISABLE_NATIVE_RTC: process.env.DSH_GO_DISABLE_NATIVE_RTC,
};
process.env.HOME = process.env.USERPROFILE = home;
delete process.env.DSH_GO_RELAY_URL;
delete process.env.DSH_GO_RELAY_TOKEN;
delete process.env.DSH_GO_P2P;
delete process.env.DSH_GO_STUN_URLS;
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

async function until(check, ms = 12_000) {
  for (const stop = Date.now() + ms; ;) {
    const value = await check();
    if (value) return value;
    if (Date.now() > stop) throw new Error(`timed out: ${check}`);
    await sleep(15);
  }
}

const relayOnlyLink = link => {
  const parsed = new URL(link);
  parsed.searchParams.set('a', '');
  return parsed.toString();
};

// ── minimal in-process RFC 6455 + dsh-go-relay/1 test server (with iceServers) ─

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
  socket.on('close', () => { if (!closed) { closed = true; handlers.close(1006); } });
  if (buf.length) pump();
  return ws;
}

const sameStr = (a, b) => {
  const ba = Buffer.from(String(a ?? ''));
  const bb = Buffer.from(String(b ?? ''));
  return ba.length === bb.length && timingSafeEqual(ba, bb);
};

async function startTestRelay(undo, { iceServers = null } = {}) {
  const hosts = new Map();
  const pending = new Map();
  const activePairs = new Set();
  const stats = { dials: 0, streams: 0, binaryFrames: 0 };

  const server = http.createServer((_req, res) => { res.writeHead(404); res.end(); });
  server.on('upgrade', (req, socket, head) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    const ws = acceptWs(req, socket, head);

    if (url.pathname === '/v1/host') {
      let step = 'register', expectedProof = null, hostHash = null;
      ws.onText(raw => {
        const msg = JSON.parse(raw);
        if (step === 'register') {
          const pubBuf = Buffer.from(msg.publicKey, 'base64url');
          hostHash = relayKeyHash(pubBuf);
          const nonce = randomBytes(32).toString('base64url');
          const eph = generateKey();
          const shared = dh(eph.privateKey, pubBuf);
          expectedProof = createHmac('sha256', shared)
            .update(`dsh-go-relay/1:register:${nonce}:${msg.publicKey}`)
            .digest('base64url');
          step = 'prove';
          ws.sendText({ type: 'challenge', nonce, serverPublicKey: eph.publicKey.toString('base64url') });
        } else if (step === 'prove') {
          if (!sameStr(msg.proof, expectedProof)) return ws.close(4001);
          hosts.set(hostHash, ws);
          step = 'ready';
          const reg = { type: 'registered', v: 1, heartbeatMs: 25_000 };
          if (iceServers) reg.iceServers = iceServers;
          ws.sendText(reg);
        } else if (msg.type === 'ping') {
          ws.sendText({ type: 'pong', t: msg.t });
        }
      });
      ws.onClose(() => { if (hostHash && hosts.get(hostHash) === ws) hosts.delete(hostHash); });
      return;
    }

    if (url.pathname === '/v1/dial') {
      ws.onText(raw => {
        const msg = JSON.parse(raw);
        stats.dials++;
        const hostWs = hosts.get(msg.target);
        if (!hostWs) {
          ws.sendText({ type: 'error', code: 'host-offline', message: 'host is offline' });
          return ws.close(4004);
        }
        const streamId = randomBytes(16).toString('base64url');
        const ticket = randomBytes(32).toString('base64url');
        pending.set(streamId, { keyHash: msg.target, ticket, dialerWs: ws });
        ws.onClose(() => pending.delete(streamId));
        hostWs.sendText({ type: 'incoming', streamId, ticket });
      });
      return;
    }

    if (url.pathname === '/v1/attach') {
      ws.onText(raw => {
        const msg = JSON.parse(raw);
        const entry = pending.get(msg.streamId);
        if (!entry || !sameStr(entry.ticket, msg.ticket)) return ws.close(4001);
        pending.delete(msg.streamId);
        const pair = { a: entry.dialerWs, b: ws };
        activePairs.add(pair);
        stats.streams++;
        entry.dialerWs.onBinary(data => { stats.binaryFrames++; ws.sendBinary(data); });
        ws.onBinary(data => { stats.binaryFrames++; entry.dialerWs.sendBinary(data); });
        const tearDown = () => {
          activePairs.delete(pair);
          entry.dialerWs.close(1000);
          ws.close(1000);
        };
        entry.dialerWs.onClose(tearDown);
        ws.onClose(tearDown);
        const ready = { type: 'ready', streamId: msg.streamId };
        if (iceServers) ready.iceServers = iceServers;
        entry.dialerWs.sendText(ready);
        ws.sendText(ready);
      });
      return;
    }

    ws.close(4004);
  });

  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  let stopped = false;
  const stop = async () => {
    if (stopped) return;
    stopped = true;
    for (const hostWs of [...hosts.values()]) hostWs.destroy();
    for (const pair of [...activePairs]) { pair.a.destroy(); pair.b.destroy(); }
    for (const entry of [...pending.values()]) entry.dialerWs.destroy();
    await new Promise(resolve => server.close(resolve));
  };
  undo(stop);
  return { url: `http://127.0.0.1:${port}`, activePairs, stats, stop };
}

async function startHost(undo, { name = 'host', gateway } = {}) {
  const root = mkdtempSync(join(tmpdir(), 'gw-p2p-host-'));
  const service = await startAgentHost({
    host: '127.0.0.1',
    dataRoot: root,
    gateway: {
      name,
      listen: { host: '127.0.0.1', port: 0, discoveryPort: null },
      backoff: { min: 40, max: 300 },
      ...gateway,
    },
    dsh: { home, env: { PATH: '' } },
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
    rmSync(root, { recursive: true, force: true });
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

// ── deterministic in-process mock WebRTC network ─────────────────────────────

function createMockRtcNetwork({ mode = 'ok', delayMs = 5 } = {}) {
  let seq = 0;
  const peers = new Map();
  const seenConfigs = [];

  class MockDataChannel extends EventEmitter {
    constructor(label, options = {}) {
      super();
      this.label = label;
      this.ordered = options.ordered ?? true;
      this.binaryType = 'arraybuffer';
      this.readyState = 'connecting';
      this.bufferedAmount = 0;
      this.peer = null;
      this.sentFrames = [];
    }
    addEventListener(type, fn) { this.on(type, fn); }
    removeEventListener(type, fn) { this.off(type, fn); }
    send(data) {
      if (this.readyState !== 'open') throw new Error('channel not open');
      const copy = Buffer.from(data);
      this.sentFrames.push(copy);
      const other = this.peer;
      if (other && other.readyState === 'open') {
        queueMicrotask(() => {
          if (other.readyState === 'open') other.emit('message', { data: copy });
        });
      }
    }
    close() {
      if (this.readyState === 'closed') return;
      this.readyState = 'closed';
      this.emit('close');
      const other = this.peer;
      this.peer = null;
      if (other && other.readyState !== 'closed') {
        other.peer = null;
        queueMicrotask(() => other.close());
      }
    }
  }

  class MockPeerConnection extends EventEmitter {
    constructor(config) {
      super();
      this.id = ++seq;
      this.config = config;
      this.connectionState = 'new';
      this.iceConnectionState = 'new';
      this.remoteId = null;
      this.localDc = null;
      this.remoteCandidates = [];
      this.closed = false;
      peers.set(this.id, this);
      seenConfigs.push(config);
    }
    addEventListener(type, fn) { this.on(type, fn); }
    removeEventListener(type, fn) { this.off(type, fn); }
    createDataChannel(label, options) {
      this.localDc = new MockDataChannel(label, options);
      return this.localDc;
    }
    async createOffer() { return { type: 'offer', sdp: `mock-offer:${this.id}` }; }
    async createAnswer() { return { type: 'answer', sdp: `mock-answer:${this.id}` }; }
    async setLocalDescription(desc) {
      this.localDescription = desc;
      setTimeout(() => {
        if (this.closed) return;
        this.emit('icecandidate', {
          candidate: { candidate: `candidate:${this.id} 1 udp 2122260223 127.0.0.1 ${40000 + this.id} typ host`, sdpMid: '0', sdpMLineIndex: 0 },
        });
      }, delayMs).unref();
    }
    async setRemoteDescription(desc) {
      this.remoteDescription = desc;
      this.remoteId = Number(String(desc.sdp).split(':')[1]);
      if (mode === 'ice-fail') {
        setTimeout(() => {
          if (this.closed) return;
          this.iceConnectionState = 'failed';
          this.connectionState = 'failed';
          this.emit('iceconnectionstatechange');
          this.emit('connectionstatechange');
        }, delayMs * 2).unref();
        return;
      }
      if (mode === 'hang') return;
      if (desc.type === 'answer') {
        const answerer = peers.get(this.remoteId);
        if (!answerer || answerer.closed || !this.localDc) return;
        setTimeout(() => {
          if (this.closed || answerer.closed) return;
          const remoteDc = new MockDataChannel(this.localDc.label, { ordered: this.localDc.ordered });
          this.localDc.peer = remoteDc;
          remoteDc.peer = this.localDc;
          this.connectionState = 'connected';
          this.iceConnectionState = 'connected';
          answerer.connectionState = 'connected';
          answerer.iceConnectionState = 'connected';
          answerer.emit('datachannel', { channel: remoteDc });
          // Open answerer channel slightly after datachannel event (matching werift behavior).
          queueMicrotask(() => {
            if (this.closed || answerer.closed) return;
            remoteDc.readyState = 'open';
            remoteDc.emit('open');
            this.localDc.readyState = 'open';
            this.localDc.emit('open');
          });
        }, delayMs * 2).unref();
      }
    }
    async addIceCandidate(cand) {
      if (this.closed) return;
      this.remoteCandidates.push(cand);
    }
    close() {
      if (this.closed) return;
      this.closed = true;
      this.connectionState = 'closed';
      this.iceConnectionState = 'closed';
      this.localDc?.close();
      peers.delete(this.id);
    }
  }

  return {
    factory: config => new MockPeerConnection(config),
    seenConfigs,
    peers,
  };
}

// ── 1. RTCH chunk codec unit tests ───────────────────────────────────────────

test('p2p RTCH codec: <=8 KiB passthrough, >8 KiB exact 12-byte big-endian header, wraparound & validation', () => {
  const tx = new RtcChunkCodec();
  const rx = new RtcChunkCodec();

  // Passthrough up to 8 KiB exact boundary.
  for (const size of [0, 1, 17, 1024, RTCH_PAYLOAD_BYTES]) {
    const payload = randomBytes(size);
    // Avoid accidental "RTCH" prefix on random data (real Noise frames start with u16 BE len <= 8192).
    if (size >= 4) payload.writeUInt16BE(Math.min(size, 0x2000), 0);
    const encoded = tx.encode(payload);
    assert.equal(encoded.length, 1);
    assert.deepEqual(encoded[0], payload);
    assert.deepEqual(rx.decode(encoded[0]), payload);
  }

  // Exact boundary + 1 (8193 bytes) -> 2 chunks with exact 12-byte big-endian RTCH headers.
  const twoChunksPayload = randomBytes(RTCH_PAYLOAD_BYTES + 1);
  const twoFrames = tx.encode(twoChunksPayload);
  assert.equal(twoFrames.length, 2);
  assert.equal(twoFrames[0].length, RTCH_HEADER_BYTES + RTCH_PAYLOAD_BYTES);
  assert.equal(twoFrames[1].length, RTCH_HEADER_BYTES + 1);
  // Byte-exact header check matching packages/dsh_remote/lib/src/transport/rtc_chunking.dart:
  // magic = "RTCH" (52 54 43 48), messageId = 1 (00 00 00 01), index = 0/1, total = 2 (00 02)
  assert.deepEqual(twoFrames[0].subarray(0, 12), Buffer.from([0x52, 0x54, 0x43, 0x48, 0, 0, 0, 1, 0, 0, 0, 2]));
  assert.deepEqual(twoFrames[1].subarray(0, 12), Buffer.from([0x52, 0x54, 0x43, 0x48, 0, 0, 0, 1, 0, 1, 0, 2]));
  assert.equal(rx.decode(twoFrames[0]), null);
  assert.deepEqual(rx.decode(twoFrames[1]), twoChunksPayload);

  // Larger multi-chunk message (25000 bytes -> 4 chunks, messageId = 2).
  const big = randomBytes(25_000);
  const bigFrames = tx.encode(big);
  assert.equal(bigFrames.length, 4);
  assert.equal(bigFrames[0].readUInt32BE(4), 2);
  assert.equal(bigFrames[3].readUInt16BE(8), 3);
  assert.equal(bigFrames[3].readUInt16BE(10), 4);
  let out = null;
  for (let i = 0; i < bigFrames.length; i++) {
    out = rx.decode(bigFrames[i]);
    if (i < bigFrames.length - 1) assert.equal(out, null);
  }
  assert.deepEqual(out, big);

  // Oversized encode/decode rejected.
  assert.throws(() => tx.encode(Buffer.alloc(RTCH_MAX_MESSAGE_BYTES + 1)), RtcChunkError);
  assert.throws(() => rx.decode(Buffer.alloc(RTCH_MAX_MESSAGE_BYTES + 1)), RtcChunkError);

  // Malformed header (< 12 bytes starting with "RTCH").
  assert.throws(() => rx.decode(Buffer.from('RTCH1234')), RtcChunkError);

  // Invalid metadata: id=0, total=1, total>512, index>=total.
  const makeChunk = (id, index, total, payloadLen) => {
    const f = Buffer.alloc(RTCH_HEADER_BYTES + payloadLen);
    Buffer.from('RTCH').copy(f, 0);
    f.writeUInt32BE(id, 4);
    f.writeUInt16BE(index, 8);
    f.writeUInt16BE(total, 10);
    return f;
  };
  assert.throws(() => rx.decode(makeChunk(0, 0, 2, RTCH_PAYLOAD_BYTES)), RtcChunkError);
  assert.throws(() => rx.decode(makeChunk(10, 0, 1, 10)), RtcChunkError);
  assert.throws(() => rx.decode(makeChunk(10, 0, 513, RTCH_PAYLOAD_BYTES)), RtcChunkError);
  assert.throws(() => rx.decode(makeChunk(10, 2, 2, 10)), RtcChunkError);

  // Invalid chunk lengths: non-final != 8192, final == 0, chunk > 8192.
  assert.throws(() => rx.decode(makeChunk(11, 0, 2, 100)), RtcChunkError);
  assert.throws(() => rx.decode(makeChunk(11, 0, 2, RTCH_PAYLOAD_BYTES + 1)), RtcChunkError);
  const rx2 = new RtcChunkCodec();
  assert.equal(rx2.decode(makeChunk(12, 0, 2, RTCH_PAYLOAD_BYTES)), null);
  assert.throws(() => rx2.decode(makeChunk(12, 1, 2, 0)), RtcChunkError);

  // Out-of-order / duplicate / mismatched total rejected.
  const rx3 = new RtcChunkCodec();
  assert.throws(() => rx3.decode(makeChunk(20, 1, 2, 10)), RtcChunkError);
  assert.equal(rx3.decode(makeChunk(21, 0, 3, RTCH_PAYLOAD_BYTES)), null);
  assert.throws(() => rx3.decode(makeChunk(21, 0, 3, RTCH_PAYLOAD_BYTES)), RtcChunkError);
  assert.equal(rx3.decode(makeChunk(22, 0, 3, RTCH_PAYLOAD_BYTES)), null);
  assert.throws(() => rx3.decode(makeChunk(22, 1, 2, 10)), RtcChunkError);

  // Max 8 in-flight assemblies, stale dropped after 30s.
  const rx4 = new RtcChunkCodec();
  const t0 = 1_000_000;
  for (let id = 1; id <= 8; id++) {
    assert.equal(rx4.decode(makeChunk(id, 0, 2, RTCH_PAYLOAD_BYTES), t0), null);
  }
  assert.throws(() => rx4.decode(makeChunk(9, 0, 2, RTCH_PAYLOAD_BYTES), t0 + 1000), RtcChunkError);
  // After >30s, the 8 stale assemblies expire and id=9 succeeds.
  assert.equal(rx4.decode(makeChunk(9, 0, 2, RTCH_PAYLOAD_BYTES), t0 + 31_000), null);
  assert.equal(rx4.decode(makeChunk(9, 1, 2, 42), t0 + 31_001).length, RTCH_PAYLOAD_BYTES + 42);
});

// ── 2. RTC config & ICE server helper tests ──────────────────────────────────

test('p2p rtc.js: env flags, STUN defaults, ICE server normalization & deduplication, factory tiers', async () => {
  assert.equal(isP2pDisabled({}), false);
  assert.equal(isP2pDisabled({ DSH_GO_P2P: '0' }), true);
  assert.equal(hasRtcFactory({ env: { DSH_GO_P2P: '0' } }), false);
  assert.equal(await resolveRtcFactory({ env: { DSH_GO_P2P: '0' } }), null);

  assert.deepEqual(parseStunUrls({}), DEFAULT_STUN_URLS);
  assert.deepEqual(explicitStunIceServers({}), []);
  assert.deepEqual(defaultStunIceServers({}), [{ urls: DEFAULT_STUN_URLS }]);

  // Explicit empty string disables default STUN.
  assert.deepEqual(parseStunUrls({ DSH_GO_STUN_URLS: '' }), []);
  assert.deepEqual(defaultStunIceServers({ DSH_GO_STUN_URLS: '' }), []);
  assert.deepEqual(explicitStunIceServers({ DSH_GO_STUN_URLS: '' }), []);

  // Custom comma-separated STUN URLs filter invalid schemes.
  const customEnv = { DSH_GO_STUN_URLS: ' stun:a.example:3478 , http://bad , stuns:b.example:5349 ' };
  assert.deepEqual(parseStunUrls(customEnv), ['stun:a.example:3478', 'stuns:b.example:5349']);
  assert.deepEqual(explicitStunIceServers(customEnv), [{ urls: ['stun:a.example:3478', 'stuns:b.example:5349'] }]);

  // Deduplication keeps distinct TURN credentials and collapses duplicate STUN URLs.
  const merged = mergeIceServers(
    normalizeIceServers([{ urls: 'stun:a.example:3478' }, { urls: ['turn:t.example:3478'], username: 'u1', credential: 'c1' }]),
    [{ urls: ['stun:a.example:3478', 'stun:b.example:3478'] }, { urls: ['turn:t.example:3478'], username: 'u1', credential: 'c1' }],
  );
  assert.deepEqual(merged, [
    { urls: ['stun:a.example:3478'] },
    { urls: ['turn:t.example:3478'], username: 'u1', credential: 'c1' },
    { urls: ['stun:b.example:3478'] },
  ]);

  // Injectable factory overrides (function, object, null).
  const fn = () => ({});
  assert.equal(hasRtcFactory({ rtcFactory: fn, env: {} }), true);
  assert.equal(await resolveRtcFactory({ rtcFactory: fn, env: {} }), fn);
  assert.equal(hasRtcFactory({ rtcFactory: null, env: {} }), false);
  assert.equal(await resolveRtcFactory({ rtcFactory: null, env: {} }), null);
});

// ── 3. Deterministic mock-RTC tests ──────────────────────────────────────────

test('p2p mock-RTC: relay upgrades to p2p seamlessly, replaces relay without redial, and serves agents + hive + >8 KiB RTCH', TIMEOUT, async t => {
  const undo = cleanup(t);
  const relayIce = [
    { urls: ['stun:relay-stun.example:3478'] },
    { urls: ['turn:relay-turn.example:3478'], username: '9999:peer', credential: 'hmac-cred' },
  ];
  const relay = await startTestRelay(undo, { iceServers: relayIce });
  const net = createMockRtcNetwork({ mode: 'ok' });

  const a = await startHost(undo, {
    name: 'alpha',
    gateway: { rtcFactory: net.factory, env: { DSH_GO_STUN_URLS: 'stun:host-env.example:3478' } },
  });
  const b = await startHost(undo, {
    name: 'beta',
    gateway: { rtcFactory: net.factory, env: { DSH_GO_STUN_URLS: '' } },
  });

  await a.post({ action: 'relay', enabled: true, url: relay.url });
  const aPair = await a.post({ action: 'pair' });
  assert.equal(aPair.relay.status, 'connected');

  const link = relayOnlyLink(aPair.pairing.link);
  const joined = await b.post({ action: 'join', link });
  assert.equal(joined.status, 200);
  const dialsAfterJoin = relay.stats.dials;

  // Both sides automatically upgrade from `relay` to `p2p` and close the old relay data stream.
  await until(async () => (await a.state()).devices[0]?.path === 'p2p');
  await until(async () => (await b.state()).devices[0]?.path === 'p2p');
  await until(() => relay.activePairs.size === 0);

  // Replacing relay with p2p MUST NOT trigger any spurious #redial over relay!
  await sleep(150);
  assert.equal(relay.stats.dials, dialsAfterJoin, 'replaced relay wire must not trigger #redial');
  assert.equal((await a.state()).devices[0].online, true);
  assert.equal((await b.state()).devices[0].online, true);

  // Verify relay ICE servers + host env STUN were passed into RTCPeerConnection config.
  const allUrls = net.seenConfigs.flatMap(c => (c.iceServers ?? []).flatMap(s => s.urls));
  assert.ok(allUrls.includes('stun:relay-stun.example:3478'));
  assert.ok(allUrls.includes('turn:relay-turn.example:3478'));
  assert.ok(allUrls.includes('stun:host-env.example:3478'));

  // Exchange Hive feeds (including >24 KiB payload crossing RTCH 8 KiB chunk boundaries) purely over P2P!
  const nodeA = a.gateway.node(), nodeB = b.gateway.node();
  await until(() => nodeA.reaches(nodeB.id) && nodeB.reaches(nodeA.id));
  const bigText = randomBytes(24 * 1024).toString('base64');
  const fromA = [], fromB = [];
  nodeB.subscribe(`${nodeA.id}/t/p2p`, {}, entries => fromA.push(...entries.map(e => e[1].text)));
  nodeA.subscribe(`${nodeB.id}/talk`, {}, entries => fromB.push(...entries.map(e => e[1].text)));
  nodeA.feed('t/p2p').append({ text: bigText });
  nodeB.feed('talk').append({ text: 'p2p-reply' });
  await until(() => fromA.length === 1 && fromB.length === 1);
  assert.equal(fromA[0], bigText);
  assert.equal(fromB[0], 'p2p-reply');

  // Phone-style dialer: dials over relay -> checks reply caps & iceServers -> opens `p2p` -> Noise IK handover -> `agents` stream on p2p!
  const phonePair = await a.post({ action: 'pair' });
  const parsed = parseLink(relayOnlyLink(phonePair.pairing.link));
  const phoneKey = generateKey();
  const phoneId = fingerprint(phoneKey.publicKey);
  const relayDial = await dialGateway({
    addresses: [],
    relay: parsed.relay,
    hostKey: Buffer.from(parsed.publicKey, 'base64url'),
    identity: phoneKey,
    rtcFactory: net.factory,
    hello: { name: 'Phone', platform: 'android', pair: parsed.secret },
  });
  undo(() => relayDial.wire.close());
  assert.equal(relayDial.path, 'relay');
  assert.deepEqual(relayDial.reply.caps, ['p2p']);
  assert.ok(relayDial.reply.iceServers.some(s => s.urls.includes('turn:relay-turn.example:3478')));
  assert.ok(relayDial.iceServers.some(s => s.urls.includes('stun:relay-stun.example:3478')));

  const p2pDuplex = await initiateP2pUpgrade({
    wire: relayDial.wire,
    rtcFactory: net.factory,
    iceServers: mergeIceServers(relayDial.iceServers, relayDial.reply.iceServers),
    offerIceServers: relayDial.iceServers,
  });
  assert.ok(p2pDuplex, 'phone-style p2p upgrade should yield an open Duplex');
  const p2pDial = await dialGateway({
    socket: p2pDuplex,
    path: 'p2p',
    hostKey: Buffer.from(parsed.publicKey, 'base64url'),
    identity: phoneKey,
    rtcFactory: net.factory,
    hello: { name: 'Phone', platform: 'android' },
  });
  undo(() => p2pDial.wire.close());
  assert.equal(p2pDial.reply.iceServers, undefined, 'p2p handshake must not bloat reply with iceServers');

  // Direct LAN handshake also omits iceServers even though host has relay TURN + env STUN configured.
  const lanPair = await a.post({ action: 'pair' });
  const lanParsed = parseLink(lanPair.pairing.link);
  const lanDial = await dialGateway({
    addresses: lanParsed.addresses,
    hostKey: Buffer.from(lanParsed.publicKey, 'base64url'),
    identity: generateKey(),
    rtcFactory: net.factory,
    hello: { name: 'LanPhone', platform: 'android', pair: lanParsed.secret },
  });
  undo(() => lanDial.wire.close());
  assert.equal(lanDial.path, 'lan');
  assert.deepEqual(lanDial.reply.caps, ['p2p']);
  assert.equal(lanDial.reply.iceServers, undefined, 'LAN handshake must omit iceServers');

  // Host promotes Phone to path: 'p2p' and closes Phone's old relay wire.
  await until(async () => (await a.state()).devices.find(d => d.id === phoneId)?.path === 'p2p');
  await until(() => relayDial.wire.closed);

  // `agents` HTTP stream works over the P2P connection, while `open('p2p')` on `p2p` is refused.
  const httpStream = p2pDial.wire.open('agents');
  const httpResp = await new Promise((resolve, reject) => {
    const chunks = [];
    httpStream.on('data', chunk => chunks.push(chunk));
    httpStream.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    httpStream.on('error', reject);
    httpStream.end(`GET /dsh-go/v1/gateway HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer ${p2pDial.reply.token}\r\nConnection: close\r\n\r\n`);
  });
  assert.match(httpResp, /^HTTP\/1\.1 200 OK/);
  const body = JSON.parse(httpResp.split('\r\n\r\n')[1]);
  assert.equal(body.devices.find(d => d.id === phoneId)?.path, 'p2p');

  const refusedP2p = p2pDial.wire.open('p2p');
  await until(() => refusedP2p.destroyed);
  assert.equal(refusedP2p.resetReason, 'p2p unavailable');

  // If the P2P DataChannel drops later, Computer B automatically redials over relay and re-upgrades to p2p!
  for (const peer of [...net.peers.values()]) {
    if (peer.localDc?.label === P2P_CHANNEL_LABEL) peer.close();
  }
  await until(async () => relay.stats.dials > dialsAfterJoin);
  await until(async () => (await b.state()).devices[0]?.path === 'p2p');
  await until(async () => (await a.state()).devices.find(d => d.name === 'beta')?.path === 'p2p');
  nodeA.feed('t/p2p').append({ text: 'after-p2p-recovery' });
  await until(() => fromA.length === 2);
  assert.equal(fromA[1], 'after-p2p-recovery');
});

test('p2p mock-RTC: ICE failure, negotiation timeout, and bad signaling abort silently while keeping relay 100% alive', TIMEOUT, async t => {
  const undo = cleanup(t);
  const relay = await startTestRelay(undo);

  // Case A: ICE fails during negotiation.
  const failNet = createMockRtcNetwork({ mode: 'ice-fail' });
  const a1 = await startHost(undo, { name: 'fail-a', gateway: { rtcFactory: failNet.factory, env: { DSH_GO_STUN_URLS: '' } } });
  const b1 = await startHost(undo, { name: 'fail-b', gateway: { rtcFactory: failNet.factory, env: { DSH_GO_STUN_URLS: '' } } });
  await a1.post({ action: 'relay', enabled: true, url: relay.url });
  const link1 = relayOnlyLink((await a1.post({ action: 'pair' })).pairing.link);
  await b1.post({ action: 'join', link: link1 });

  await until(() => failNet.seenConfigs.length >= 2);
  await sleep(120);
  assert.equal((await a1.state()).devices[0].online, true);
  assert.equal((await a1.state()).devices[0].path, 'relay');
  assert.equal((await b1.state()).devices[0].online, true);
  assert.equal((await b1.state()).devices[0].path, 'relay');
  const got1 = [];
  b1.gateway.node().subscribe(`${a1.gateway.node().id}/t/alive`, {}, entries => got1.push(...entries.map(e => e[1])));
  a1.gateway.node().feed('t/alive').append('still-on-relay');
  await until(() => got1.length === 1);
  assert.deepEqual(got1, ['still-on-relay']);

  // Case B: Negotiation timeout (short 150ms timeout).
  const hangNet = createMockRtcNetwork({ mode: 'hang' });
  const a2 = await startHost(undo, { name: 'hang-a', gateway: { rtcFactory: hangNet.factory, p2pTimeoutMs: 150, env: { DSH_GO_STUN_URLS: '' } } });
  const b2 = await startHost(undo, { name: 'hang-b', gateway: { rtcFactory: hangNet.factory, p2pTimeoutMs: 150, env: { DSH_GO_STUN_URLS: '' } } });
  await a2.post({ action: 'relay', enabled: true, url: relay.url });
  const link2 = relayOnlyLink((await a2.post({ action: 'pair' })).pairing.link);
  await b2.post({ action: 'join', link: link2 });

  await sleep(300);
  assert.equal((await a2.state()).devices[0].online, true);
  assert.equal((await a2.state()).devices[0].path, 'relay');
  assert.equal((await b2.state()).devices[0].online, true);
  assert.equal((await b2.state()).devices[0].path, 'relay');
  const got2 = [];
  b2.gateway.node().subscribe(`${a2.gateway.node().id}/t/alive`, {}, entries => got2.push(...entries.map(e => e[1])));
  a2.gateway.node().feed('t/alive').append('survived-timeout');
  await until(() => got2.length === 1);
  assert.deepEqual(got2, ['survived-timeout']);

  // Case C: Malformed signaling line, >128 KiB line, & >64 ICE candidates abort p2p stream without closing relay wire.
  const pair3 = await a1.post({ action: 'pair' });
  const parsed3 = parseLink(relayOnlyLink(pair3.pairing.link));
  const probe = await dialGateway({
    addresses: [],
    relay: parsed3.relay,
    hostKey: Buffer.from(parsed3.publicKey, 'base64url'),
    identity: generateKey(),
    rtcFactory: failNet.factory,
    hello: { name: 'Probe', platform: 'ios', pair: parsed3.secret },
  });
  undo(() => probe.wire.close());

  const collectAbort = stream => new Promise(resolve => {
    let text = '';
    stream.setEncoding('utf8');
    stream.on('data', chunk => { text += chunk; });
    stream.on('end', () => resolve(text));
    stream.on('close', () => resolve(text));
  });

  const badStream = probe.wire.open('p2p');
  const aborted = collectAbort(badStream);
  badStream.write('not-valid-json\n');
  assert.match(await aborted, /"type":"abort"/);
  assert.equal(probe.wire.closed, false, 'bad p2p stream must never close relay wire');

  // >128 KiB single signaling line aborts p2p stream safely.
  const hugeStream = probe.wire.open('p2p');
  const hugeAborted = collectAbort(hugeStream);
  hugeStream.write('x'.repeat(129 * 1024));
  assert.match(await hugeAborted, /"reason":"line-too-large"/);
  assert.equal(probe.wire.closed, false);

  // >64 inbound ICE candidates aborts p2p stream safely.
  const floodNet = createMockRtcNetwork({ mode: 'hang' });
  const floodHost = await startHost(undo, { name: 'flood-a', gateway: { rtcFactory: floodNet.factory, env: { DSH_GO_STUN_URLS: '' } } });
  await floodHost.post({ action: 'relay', enabled: true, url: relay.url });
  const floodPair = parseLink(relayOnlyLink((await floodHost.post({ action: 'pair' })).pairing.link));
  const floodDial = await dialGateway({
    addresses: [],
    relay: floodPair.relay,
    hostKey: Buffer.from(floodPair.publicKey, 'base64url'),
    identity: generateKey(),
    rtcFactory: floodNet.factory,
    hello: { name: 'Flooder', platform: 'ios', pair: floodPair.secret },
  });
  undo(() => floodDial.wire.close());
  const floodStream = floodDial.wire.open('p2p');
  const floodAborted = collectAbort(floodStream);
  floodStream.write(`${JSON.stringify({ type: 'offer', sdp: 'mock-offer:9999' })}\n`);
  for (let i = 0; i < 65; i++) {
    floodStream.write(`${JSON.stringify({ type: 'ice', candidate: { candidate: `candidate:${i} 1 udp 1 127.0.0.1 ${50000 + i} typ host`, sdpMid: '0', sdpMLineIndex: 0 } })}\n`);
  }
  assert.match(await floodAborted, /"reason":"too-many-candidates"/);
  assert.equal(floodDial.wire.closed, false);

  // Verify malformed RTCH chunk closes rtcToDuplex cleanly.
  let closedDc = false;
  const fakeDc = new EventEmitter();
  fakeDc.readyState = 'open';
  fakeDc.label = P2P_CHANNEL_LABEL;
  fakeDc.addEventListener = (e, fn) => fakeDc.on(e, fn);
  fakeDc.removeEventListener = (e, fn) => fakeDc.off(e, fn);
  fakeDc.send = () => {};
  fakeDc.close = () => { closedDc = true; fakeDc.readyState = 'closed'; };
  const fakePc = new EventEmitter();
  fakePc.addEventListener = (e, fn) => fakePc.on(e, fn);
  fakePc.removeEventListener = (e, fn) => fakePc.off(e, fn);
  fakePc.close = () => {};
  const duplex = rtcToDuplex(fakePc, fakeDc);
  const errSeen = new Promise(resolve => duplex.once('error', resolve));
  fakeDc.emit('message', { data: Buffer.from('RTCHbad') });
  const chunkErr = await errSeen;
  assert.ok(chunkErr instanceof RtcChunkError);
  assert.equal(closedDc, true);
});

test('p2p backward compat: peer without caps or DSH_GO_P2P=0 skips P2P cleanly and stays on relay', TIMEOUT, async t => {
  const undo = cleanup(t);
  const relay = await startTestRelay(undo);
  let rtcCalled = 0;
  const spyFactory = () => { rtcCalled++; throw new Error('should not be called'); };

  // Older host with P2P disabled (`DSH_GO_P2P=0`).
  const oldHost = await startHost(undo, { name: 'legacy', gateway: { env: { DSH_GO_P2P: '0' } } });
  const newPeer = await startHost(undo, { name: 'modern', gateway: { rtcFactory: spyFactory, env: { DSH_GO_STUN_URLS: '' } } });
  await oldHost.post({ action: 'relay', enabled: true, url: relay.url });
  const link = relayOnlyLink((await oldHost.post({ action: 'pair' })).pairing.link);

  await newPeer.post({ action: 'join', link });
  await until(async () => (await oldHost.state()).devices[0]?.online === true);
  await sleep(120);
  assert.equal(rtcCalled, 0, 'dialer must not start P2P when host omits caps: ["p2p"]');
  assert.equal((await oldHost.state()).devices[0].path, 'relay');
  assert.equal((await newPeer.state()).devices[0].path, 'relay');

  // Explicitly opening `p2p` against a P2P-disabled host resets the stream while keeping relay alive.
  const pair2 = await oldHost.post({ action: 'pair' });
  const parsed2 = parseLink(relayOnlyLink(pair2.pairing.link));
  const dial2 = await dialGateway({
    addresses: [],
    relay: parsed2.relay,
    hostKey: Buffer.from(parsed2.publicKey, 'base64url'),
    identity: generateKey(),
    rtcFactory: null,
    hello: { name: 'OldPhone', platform: 'ios', pair: parsed2.secret },
  });
  undo(() => dial2.wire.close());
  assert.equal(dial2.reply.caps, undefined);
  const p2pStream = dial2.wire.open('p2p');
  await until(() => p2pStream.destroyed);
  assert.equal(p2pStream.resetReason, 'p2p unavailable');
  assert.equal(dial2.wire.closed, false);
});

// ── 4. Real WebRTC DataChannel loopback via vendored werift-dc.mjs ───────────

test('p2p real werift loopback: two Gateways upgrade relay -> p2p over real ICE+DTLS+SCTP, shut down relay, and exchange Hive frames', TIMEOUT, async t => {
  const undo = cleanup(t);
  const relay = await startTestRelay(undo);
  const weriftEnv = { DSH_GO_DISABLE_NATIVE_RTC: '1', DSH_GO_STUN_URLS: '' };

  const a = await startHost(undo, { name: 'werift-alpha', gateway: { env: weriftEnv } });
  const b = await startHost(undo, { name: 'werift-beta', gateway: { env: weriftEnv } });

  await a.post({ action: 'relay', enabled: true, url: relay.url });
  const aPair = await a.post({ action: 'pair' });
  assert.equal(aPair.relay.status, 'connected');

  const link = relayOnlyLink(aPair.pairing.link);
  const joined = await b.post({ action: 'join', link });
  assert.equal(joined.status, 200);

  // Wait for real ICE + DTLS + SCTP `dsh-gw` DataChannel + Noise IK handover on BOTH Gateways!
  await until(async () => (await a.state()).devices[0]?.path === 'p2p', 15_000);
  await until(async () => (await b.state()).devices[0]?.path === 'p2p', 15_000);
  await until(() => relay.activePairs.size === 0, 5000);

  // Completely shut down the relay server: all traffic now MUST flow over pure P2P UDP!
  await relay.stop();
  const nodeA = a.gateway.node(), nodeB = b.gateway.node();
  await until(() => nodeA.reaches(nodeB.id) && nodeB.reaches(nodeA.id), 10_000);

  // Exchange small + >20 KiB (multi-chunk RTCH) Hive frames both ways with relay dead!
  const largePayload = randomBytes(20 * 1024).toString('base64');
  const fromA = [], fromB = [];
  nodeB.subscribe(`${nodeA.id}/t/direct`, {}, entries => fromA.push(...entries.map(e => e[1].text)));
  nodeA.subscribe(`${nodeB.id}/talk`, {}, entries => fromB.push(...entries.map(e => e[1].text)));

  nodeA.feed('t/direct').append({ text: 'pure-p2p-small' });
  nodeA.feed('t/direct').append({ text: largePayload });
  nodeB.feed('talk').append({ text: 'pure-p2p-reply' });

  await until(() => fromA.length === 2 && fromB.length === 1, 10_000);
  assert.deepEqual(fromA, ['pure-p2p-small', largePayload]);
  assert.deepEqual(fromB, ['pure-p2p-reply']);
  assert.equal((await a.state()).devices[0].path, 'p2p');
  assert.equal((await b.state()).devices[0].path, 'p2p');
});

test('p2p initiateP2pUpgrade: pc.createDataChannel() failure settles cleanly and closes pc without unhandledRejection', TIMEOUT, async t => {
  const undo = cleanup(t);
  const unhandled = [];
  const onUnhandled = err => unhandled.push(err);
  process.on('unhandledRejection', onUnhandled);
  undo(() => process.off('unhandledRejection', onUnhandled));

  const { PassThrough } = await import('node:stream');
  const stream = new PassThrough();
  const sent = [];
  stream.on('data', chunk => sent.push(chunk.toString('utf8')));
  const fakeWire = { closed: false, open: () => stream };

  let pcClosed = false;
  const throwingFactory = () => ({
    createDataChannel() { throw new Error('dc creation failed'); },
    close() { pcClosed = true; },
  });

  const startedAt = Date.now();
  const duplex = await initiateP2pUpgrade({
    wire: fakeWire,
    rtcFactory: throwingFactory,
    timeoutMs: 5000,
  });
  await sleep(30);

  assert.equal(duplex, null);
  assert.equal(pcClosed, true, 'peer connection must be torn down when createDataChannel throws');
  assert.ok(Date.now() - startedAt < 2000, 'must settle immediately instead of waiting for timeout');
  assert.match(sent.join(''), /"reason":"offer-failed"/);
  assert.deepEqual(unhandled, [], `unexpected unhandled rejections: ${unhandled.map(e => e?.message ?? e)}`);
});
