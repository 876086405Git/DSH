import test from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import * as nodeCrypto from '../../src/crypto.js';
import { buildIceServers as nodeBuildIceServers } from '../../src/ice.js';
import * as cfCrypto from '../src/crypto.js';
import worker, { RelayRoom } from '../src/worker.js';

/**
 * Realistic in-memory Cloudflare WebSocketPair + DurableObjectState (Hibernation API) harness.
 * Enforces structuredClone + <=2 KiB attachments and supports simulated DO hibernation/rehydration.
 */
function createCloudflareHarness(envOverrides = {}) {
  let currentNowMs = 1_750_000_000_000;
  const now = () => currentNowMs;

  class MockWebSocket {
    static OPEN = 1;
    static CLOSED = 3;

    readyState = MockWebSocket.OPEN;
    #peer = null;
    #attachment = null;
    #queue = [];
    #waiters = [];
    #closeEvent = null;
    #closeWaiters = [];
    #hibernationHost = null; // { state, getInstance }
    #inboundChain = Promise.resolve();

    _link(peer) {
      this.#peer = peer;
    }

    _attachToHibernation(host) {
      this.#hibernationHost = host;
    }

    serializeAttachment(value) {
      const encoded = JSON.stringify(value);
      assert.ok(encoded.length <= 2048, `attachment exceeds CF 2 KiB limit (${encoded.length}B)`);
      this.#attachment = structuredClone(value);
    }

    deserializeAttachment() {
      return this.#attachment === null ? null : structuredClone(this.#attachment);
    }

    send(data) {
      if (this.readyState !== MockWebSocket.OPEN) {
        throw new Error('WebSocket is not open');
      }
      const cloned = typeof data === 'string'
        ? data
        : data instanceof ArrayBuffer
          ? data.slice(0)
          : data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength);
      this.#peer?._deliverMessage(cloned);
    }

    close(code = 1000, reason = '') {
      if (this.readyState === MockWebSocket.CLOSED) return;
      this.readyState = MockWebSocket.CLOSED;
      this.#hibernationHost?.state._removeSocket(this);
      this.#finishLocalClose({ code, reason });
      this.#peer?._deliverClose(code, reason);
    }

    _deliverMessage(data) {
      if (this.readyState !== MockWebSocket.OPEN) return;
      if (this.#hibernationHost) {
        const host = this.#hibernationHost;
        // Dispatch through DO webSocketMessage in arrival order.
        this.#inboundChain = this.#inboundChain.then(async () => {
          if (this.readyState !== MockWebSocket.OPEN) return;
          const instance = host.getInstance();
          await instance.webSocketMessage(this, data);
        });
        return;
      }
      if (this.#waiters.length > 0) this.#waiters.shift().resolve(data);
      else this.#queue.push(data);
    }

    _deliverClose(code, reason) {
      if (this.readyState === MockWebSocket.CLOSED) return;
      this.readyState = MockWebSocket.CLOSED;
      if (this.#hibernationHost) {
        const host = this.#hibernationHost;
        this.#hibernationHost.state._removeSocket(this);
        this.#inboundChain = this.#inboundChain.then(async () => {
          const instance = host.getInstance();
          await instance.webSocketClose(this, code, reason, true);
        });
      }
      this.#finishLocalClose({ code, reason });
    }

    #finishLocalClose(ev) {
      if (this.#closeEvent) return;
      this.#closeEvent = ev;
      while (this.#closeWaiters.length > 0) this.#closeWaiters.shift()(ev);
      while (this.#waiters.length > 0) {
        this.#waiters.shift().reject(new Error(`closed (${ev.code})`));
      }
    }

    // Client-side test helpers
    sendJson(obj) {
      this.send(JSON.stringify(obj));
    }

    nextMessage(timeoutMs = 2000) {
      if (this.#queue.length > 0) return Promise.resolve(this.#queue.shift());
      if (this.#closeEvent) return Promise.reject(new Error(`closed (${this.#closeEvent.code})`));
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error('timeout waiting for message')), timeoutMs);
        this.#waiters.push({
          resolve: (item) => { clearTimeout(timer); resolve(item); },
          reject: (err) => { clearTimeout(timer); reject(err); },
        });
      });
    }

    async nextJson(timeoutMs = 2000) {
      const msg = await this.nextMessage(timeoutMs);
      assert.equal(typeof msg, 'string', 'expected JSON text frame');
      return JSON.parse(msg);
    }

    async nextBin(timeoutMs = 2000) {
      const msg = await this.nextMessage(timeoutMs);
      assert.ok(msg instanceof ArrayBuffer, 'expected binary ArrayBuffer frame');
      return new Uint8Array(msg);
    }

    waitClose(timeoutMs = 2000) {
      if (this.#closeEvent) return Promise.resolve(this.#closeEvent);
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error('timeout waiting for close')), timeoutMs);
        this.#closeWaiters.push((ev) => { clearTimeout(timer); resolve(ev); });
      });
    }

    /** Waits until any in-flight DO webSocketMessage/Close handler settles. */
    flush() {
      return this.#peer ? this.#peer.#inboundChain : this.#inboundChain;
    }
  }

  class MockWebSocketPair {
    constructor() {
      const client = new MockWebSocket();
      const server = new MockWebSocket();
      client._link(server);
      server._link(client);
      this[0] = client;
      this[1] = server;
    }
  }

  const rooms = new Map(); // name -> { state, instance, env }

  function createRoomRecord(name) {
    let alarmAt = null;
    const sockets = new Map(); // ws -> Set<tag>
    const state = {
      id: { name, toString: () => name },
      storage: {
        async setAlarm(ts) { alarmAt = ts; },
        async getAlarm() { return alarmAt; },
        async deleteAlarm() { alarmAt = null; },
      },
      acceptWebSocket(ws, tags = []) {
        sockets.set(ws, new Set(tags));
        ws._attachToHibernation(record);
      },
      getWebSockets(tag) {
        const out = [];
        for (const [ws, tags] of sockets.entries()) {
          if (ws.readyState === MockWebSocket.CLOSED) continue;
          if (tag === undefined || tags.has(tag)) out.push(ws);
        }
        return out;
      },
      _removeSocket(ws) {
        sockets.delete(ws);
      },
      _getAlarm() {
        return alarmAt;
      },
      _clearAlarm() {
        alarmAt = null;
      },
    };

    const record = {
      state,
      instance: null,
      getInstance() {
        if (!record.instance) {
          record.instance = new RelayRoom(state, env);
          record.instance.now = now;
        }
        return record.instance;
      },
      hibernate() {
        // Drop JS object instance while keeping DurableObjectState, open WebSockets, attachments, and alarm.
        record.instance = null;
      },
    };
    return record;
  }

  const env = {
    ...envOverrides,
    RELAY_ROOM: {
      idFromName(name) {
        return { name, toString: () => name };
      },
      get(id) {
        const name = typeof id === 'string' ? id : id.name;
        if (!rooms.has(name)) rooms.set(name, createRoomRecord(name));
        const record = rooms.get(name);
        return {
          fetch(request) {
            return record.getInstance().fetch(request);
          },
        };
      },
    },
  };

  async function withWsPair(fn) {
    const prev = globalThis.WebSocketPair;
    globalThis.WebSocketPair = MockWebSocketPair;
    try {
      return await fn();
    } finally {
      if (prev === undefined) delete globalThis.WebSocketPair;
      else globalThis.WebSocketPair = prev;
    }
  }

  return {
    env,
    rooms,
    now,
    setNow(ms) { currentNowMs = ms; },
    advanceTime(ms) { currentNowMs += ms; },
    fetch(url, init) {
      return withWsPair(() => worker.fetch(new Request(url, init), env));
    },
    async connectWs(url) {
      const res = await withWsPair(() => worker.fetch(
        new Request(url, { method: 'GET', headers: { upgrade: 'websocket' } }),
        env,
      ));
      assert.equal(res.status, 101, `expected 101 upgrade, got ${res.status}`);
      assert.ok(res.webSocket, 'missing webSocket on 101 response');
      return res.webSocket;
    },
    async runAlarm(roomName) {
      const record = rooms.get(roomName);
      assert.ok(record, `no room found for ${roomName}`);
      const due = record.state._getAlarm();
      if (due === null || currentNowMs < due) return false;
      record.state._clearAlarm();
      await record.getInstance().alarm();
      return true;
    },
    getAlarm(roomName) {
      return rooms.get(roomName)?.state._getAlarm() ?? null;
    },
    hibernate(roomName) {
      rooms.get(roomName)?.hibernate();
    },
  };
}

async function registerHost(harness, baseUrl, keyPair, { auth } = {}) {
  const kp = keyPair ?? await cfCrypto.generateX25519KeyPair();
  const id = await cfCrypto.keyHash(kp.publicKey);
  const pubB64 = cfCrypto.toBase64Url(kp.publicKey);
  const ws = await harness.connectWs(`${baseUrl}/v1/host?id=${id}`);
  ws.sendJson({ type: 'register', v: 1, publicKey: pubB64, ...(auth !== undefined ? { auth } : {}) });
  const ch = await ws.nextJson();
  assert.equal(ch.type, 'challenge');
  const serverPub = cfCrypto.decodeKey32(ch.serverPublicKey);
  assert.ok(serverPub);
  const shared = await cfCrypto.x25519SharedSecret(kp.privateKey, serverPub);
  assert.ok(shared);
  const proof = await cfCrypto.computeProof(shared, ch.nonce, pubB64);
  ws.sendJson({ type: 'prove', proof });
  const registered = await ws.nextJson();
  assert.equal(registered.type, 'registered');
  assert.equal(registered.v, 1);
  return { ws, keyPair: kp, id, pubB64, registered };
}

test('Web Crypto X25519, keyHash, proof, and coturn ICE match Node crypto.js & ice.js byte-for-byte', async () => {
  const nodePair = nodeCrypto.generateX25519KeyPair();
  const cfPair = await cfCrypto.generateX25519KeyPair();

  // keyHash cross-check
  assert.equal(await cfCrypto.keyHash(nodePair.publicKey), nodeCrypto.keyHash(nodePair.publicKey));
  assert.equal(await cfCrypto.keyHash(cfPair.publicKey), nodeCrypto.keyHash(cfPair.publicKey));

  // X25519 shared secret cross-check (Node <-> Web Crypto)
  const sharedNode = nodeCrypto.x25519SharedSecret(nodePair.privateKey, cfPair.publicKey);
  const sharedCf = await cfCrypto.x25519SharedSecret(cfPair.privateKey, nodePair.publicKey);
  const sharedCfMirror = await cfCrypto.x25519SharedSecret(nodePair.privateKey, cfPair.publicKey);
  assert.ok(sharedNode && sharedCf && sharedCfMirror);
  assert.deepEqual(Buffer.from(sharedCf), Buffer.from(sharedNode));
  assert.deepEqual(Buffer.from(sharedCfMirror), Buffer.from(sharedNode));

  // Low-order all-zero public key MUST be rejected
  assert.equal(await cfCrypto.x25519SharedSecret(cfPair.privateKey, new Uint8Array(32)), null);

  // Proof cross-check
  const nonce = cfCrypto.randomToken(32);
  const pubB64 = cfCrypto.toBase64Url(nodePair.publicKey);
  assert.equal(
    await cfCrypto.computeProof(sharedCf, nonce, pubB64),
    nodeCrypto.computeProof(sharedNode, nonce, pubB64),
  );

  // Canonical decodeKey32 rejection of non-canonical trailing bits
  assert.equal(cfCrypto.decodeKey32(`${'A'.repeat(42)}B`), null);
  assert.equal(cfCrypto.decodeKey32(`${pubB64}=`), null);

  // constantTimeEqual
  assert.equal(await cfCrypto.constantTimeEqual('abc', 'abc'), true);
  assert.equal(await cfCrypto.constantTimeEqual('abc', 'abcd'), false);
  assert.equal(await cfCrypto.constantTimeEqual('abc', undefined), false);

  // Coturn HMAC-SHA1 ICE credentials cross-check
  const iceArgs = {
    stunUrls: 'stun:stun.example.com:3478',
    turnUrls: 'turn:turn.example.com:3478?transport=udp,turns:turn.example.com:5349?transport=tcp',
    turnSecret: 'shared-coturn-secret-12345',
    turnTtlSec: 1800,
    subject: await cfCrypto.keyHash(cfPair.publicKey),
    nowMs: 1_750_000_000_250,
  };
  const cfIce = await cfCrypto.buildIceServers(iceArgs);
  const nodeIce = nodeBuildIceServers(iceArgs);
  assert.deepEqual(cfIce, nodeIce);
});

test('Worker routes healthz, BASE_PATH isolation, 426 upgrade guard, and 400 id validation', async () => {
  const h = createCloudflareHarness({ BASE_PATH: '/relay/edge/' });
  const validId = await cfCrypto.keyHash((await cfCrypto.generateX25519KeyPair()).publicKey);

  // Mounted healthz GET & HEAD
  const res = await h.fetch('https://relay.example.com/relay/edge/healthz');
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('cache-control'), 'no-store');
  assert.deepEqual(await res.json(), { ok: true, protocol: cfCrypto.PROTOCOL });

  const head = await h.fetch('https://relay.example.com/relay/edge/healthz', { method: 'HEAD' });
  assert.equal(head.status, 200);
  assert.equal(await head.text(), '');

  // Root and sibling prefix must 404
  assert.equal((await h.fetch('https://relay.example.com/healthz')).status, 404);
  assert.equal((await h.fetch('https://relay.example.com/relay/edge2/healthz')).status, 404);
  assert.equal((await h.fetch('https://relay.example.com/relay/edge/unknown')).status, 404);

  // Non-WebSocket request to /v1/host -> 426
  const nonWs = await h.fetch(`https://relay.example.com/relay/edge/v1/host?id=${validId}`);
  assert.equal(nonWs.status, 426);

  // Missing or invalid ?id -> 400 invalid-id
  const noId = await h.fetch('https://relay.example.com/relay/edge/v1/host', {
    headers: { upgrade: 'websocket' },
  });
  assert.equal(noId.status, 400);
  assert.deepEqual(await noId.json(), { error: 'invalid-id' });

  const badId = await h.fetch('https://relay.example.com/relay/edge/v1/dial?id=too-short', {
    headers: { upgrade: 'websocket' },
  });
  assert.equal(badId.status, 400);

  // Valid subpath end-to-end tunnel
  const host = await registerHost(h, 'https://relay.example.com/relay/edge');
  const dialer = await h.connectWs(`https://relay.example.com/relay/edge/v1/dial?id=${host.id}`);
  dialer.sendJson({ type: 'dial', v: 1, target: host.id });
  const inc = await host.ws.nextJson();
  const attach = await h.connectWs(`https://relay.example.com/relay/edge/v1/attach?id=${host.id}`);
  attach.sendJson({ type: 'attach', v: 1, streamId: inc.streamId, ticket: inc.ticket });
  const [ra, rd] = await Promise.all([attach.nextJson(), dialer.nextJson()]);
  assert.deepEqual(ra, { type: 'ready', streamId: inc.streamId });
  assert.deepEqual(rd, { type: 'ready', streamId: inc.streamId });

  dialer.close();
  assert.equal((await attach.waitClose()).code, 1000);
  host.ws.close();
});

test('RELAY_TOKEN, X25519 proof rejection (4001), host replacement (4003), and low-order key rejection', async () => {
  const token = 'cf-secret-relay-token';
  const h = createCloudflareHarness({ RELAY_TOKEN: token });
  const base = 'https://relay.example.com';
  const kp = await cfCrypto.generateX25519KeyPair();
  const id = await cfCrypto.keyHash(kp.publicKey);
  const pubB64 = cfCrypto.toBase64Url(kp.publicKey);

  // Missing RELAY_TOKEN on host -> 4001 unauthorized
  const noTok = await h.connectWs(`${base}/v1/host?id=${id}`);
  noTok.sendJson({ type: 'register', v: 1, publicKey: pubB64 });
  assert.equal((await noTok.nextJson()).code, 'unauthorized');
  assert.equal((await noTok.waitClose()).code, 4001);

  // Wrong private key proof -> 4001 auth-failed
  const wrongKp = await cfCrypto.generateX25519KeyPair();
  const badProof = await h.connectWs(`${base}/v1/host?id=${id}`);
  badProof.sendJson({ type: 'register', v: 1, publicKey: pubB64, auth: token });
  const ch = await badProof.nextJson();
  const wrongShared = await cfCrypto.x25519SharedSecret(wrongKp.privateKey, cfCrypto.decodeKey32(ch.serverPublicKey));
  badProof.sendJson({ type: 'prove', proof: await cfCrypto.computeProof(wrongShared, ch.nonce, pubB64) });
  assert.equal((await badProof.nextJson()).code, 'auth-failed');
  assert.equal((await badProof.waitClose()).code, 4001);

  // Public key mismatch vs ?id -> 4001 unauthorized
  const otherId = await cfCrypto.keyHash(wrongKp.publicKey);
  const mismatch = await h.connectWs(`${base}/v1/host?id=${otherId}`);
  mismatch.sendJson({ type: 'register', v: 1, publicKey: pubB64, auth: token });
  assert.equal((await mismatch.nextJson()).code, 'unauthorized');
  assert.equal((await mismatch.waitClose()).code, 4001);

  // All-zero low-order public key -> 4001 auth-failed
  const zeroPub = new Uint8Array(32);
  const zeroId = await cfCrypto.keyHash(zeroPub);
  const lowOrder = await h.connectWs(`${base}/v1/host?id=${zeroId}`);
  lowOrder.sendJson({ type: 'register', v: 1, publicKey: cfCrypto.toBase64Url(zeroPub), auth: token });
  assert.equal((await lowOrder.nextJson()).code, 'auth-failed');
  assert.equal((await lowOrder.waitClose()).code, 4001);

  // Valid host registration, then replacement -> old host closed 4003 replaced
  const host1 = await registerHost(h, base, kp, { auth: token });
  const host2 = await registerHost(h, base, kp, { auth: token });
  const closed1 = await host1.ws.waitClose();
  assert.equal(closed1.code, 4003);
  assert.equal(closed1.reason, 'replaced');

  // Dialer without token -> 4001 unauthorized
  const badDial = await h.connectWs(`${base}/v1/dial?id=${id}`);
  badDial.sendJson({ type: 'dial', v: 1, target: id, auth: 'nope' });
  assert.equal((await badDial.nextJson()).code, 'unauthorized');
  assert.equal((await badDial.waitClose()).code, 4001);

  // Dialer with token + attach without token -> ready
  const dialer = await h.connectWs(`${base}/v1/dial?id=${id}`);
  dialer.sendJson({ type: 'dial', v: 1, target: id, auth: token });
  const inc = await host2.ws.nextJson();
  const attach = await h.connectWs(`${base}/v1/attach?id=${id}`);
  attach.sendJson({ type: 'attach', v: 1, streamId: inc.streamId, ticket: inc.ticket });
  const [ra, rd] = await Promise.all([attach.nextJson(), dialer.nextJson()]);
  assert.deepEqual(ra, { type: 'ready', streamId: inc.streamId });
  assert.deepEqual(rd, { type: 'ready', streamId: inc.streamId });

  dialer.close();
  host2.ws.close();
});

test('host-offline (4004), busy (4029), single-use ticket replay & concurrent attach race (4001)', async () => {
  const h = createCloudflareHarness({ MAX_STREAMS_PER_HOST: '2' });
  const base = 'https://relay.example.com';

  // 1. Offline host -> 4004
  const offlineId = await cfCrypto.keyHash((await cfCrypto.generateX25519KeyPair()).publicKey);
  const dOff = await h.connectWs(`${base}/v1/dial?id=${offlineId}`);
  dOff.sendJson({ type: 'dial', v: 1, target: offlineId });
  assert.equal((await dOff.nextJson()).code, 'host-offline');
  assert.equal((await dOff.waitClose()).code, 4004);

  // 2. Busy cap (MAX_STREAMS_PER_HOST = 2) -> 4029
  const host = await registerHost(h, base);
  const d1 = await h.connectWs(`${base}/v1/dial?id=${host.id}`);
  const d2 = await h.connectWs(`${base}/v1/dial?id=${host.id}`);
  d1.sendJson({ type: 'dial', v: 1, target: host.id });
  d2.sendJson({ type: 'dial', v: 1, target: host.id });
  const inc1 = await host.ws.nextJson();
  const inc2 = await host.ws.nextJson();

  const d3 = await h.connectWs(`${base}/v1/dial?id=${host.id}`);
  d3.sendJson({ type: 'dial', v: 1, target: host.id });
  assert.equal((await d3.nextJson()).code, 'busy');
  assert.equal((await d3.waitClose()).code, 4029);

  // 3. Wrong ticket -> 4001 invalid-ticket
  const badAttach = await h.connectWs(`${base}/v1/attach?id=${host.id}`);
  badAttach.sendJson({ type: 'attach', v: 1, streamId: inc1.streamId, ticket: 'wrong-ticket' });
  assert.equal((await badAttach.nextJson()).code, 'invalid-ticket');
  assert.equal((await badAttach.waitClose()).code, 4001);

  // 4. Concurrent attach race for the SAME single-use ticket: exactly one succeeds, one fails 4001
  const a1 = await h.connectWs(`${base}/v1/attach?id=${host.id}`);
  const a2 = await h.connectWs(`${base}/v1/attach?id=${host.id}`);
  a1.sendJson({ type: 'attach', v: 1, streamId: inc1.streamId, ticket: inc1.ticket });
  a2.sendJson({ type: 'attach', v: 1, streamId: inc1.streamId, ticket: inc1.ticket });
  const [m1, m2] = await Promise.all([a1.nextJson(), a2.nextJson()]);
  const types = [m1.type, m2.type].sort();
  assert.deepEqual(types, ['error', 'ready']);
  const loser = m1.type === 'error' ? { ws: a1, msg: m1 } : { ws: a2, msg: m2 };
  const winner = m1.type === 'ready' ? a1 : a2;
  assert.equal(loser.msg.code, 'invalid-ticket');
  assert.equal((await loser.ws.waitClose()).code, 4001);
  assert.equal((await d1.nextJson()).type, 'ready');

  // 5. Post-consumption replay -> 4001 invalid-ticket
  const replay = await h.connectWs(`${base}/v1/attach?id=${host.id}`);
  replay.sendJson({ type: 'attach', v: 1, streamId: inc1.streamId, ticket: inc1.ticket });
  assert.equal((await replay.nextJson()).code, 'invalid-ticket');
  assert.equal((await replay.waitClose()).code, 4001);

  // 6. Host disconnect cancels remaining waiting-attach dialer (d2) immediately with 4008
  assert.ok(inc2.streamId);
  host.ws.close();
  assert.equal((await d2.nextJson()).code, 'timeout');
  assert.equal((await d2.waitClose()).code, 4008);

  winner.close();
  assert.equal((await d1.waitClose()).code, 1000);

  // 7. Dialer disconnects before attach -> attach fails 4001 and stream slot is released
  const hostRe = await registerHost(h, base, host.keyPair);
  const dDrop = await h.connectWs(`${base}/v1/dial?id=${hostRe.id}`);
  dDrop.sendJson({ type: 'dial', v: 1, target: hostRe.id });
  const incDrop = await hostRe.ws.nextJson();
  dDrop.close();
  await dDrop.flush();

  const lateAttach = await h.connectWs(`${base}/v1/attach?id=${hostRe.id}`);
  lateAttach.sendJson({ type: 'attach', v: 1, streamId: incDrop.streamId, ticket: incDrop.ticket });
  assert.equal((await lateAttach.nextJson()).code, 'invalid-ticket');
  assert.equal((await lateAttach.waitClose()).code, 4001);
  hostRe.ws.close();
  await hostRe.ws.flush();
  assert.equal(h.getAlarm(hostRe.id), null);
});

test('alarm drives 20s ticket expiry, handshake timeout, and host heartbeat (4008)', async () => {
  const h = createCloudflareHarness({
    HEARTBEAT_MS: '25000',
    TICKET_TTL_MS: '20000',
    HANDSHAKE_TIMEOUT_MS: '15000',
  });
  const base = 'https://relay.example.com';

  const host = await registerHost(h, base);
  assert.equal(host.registered.heartbeatMs, 25_000);

  // Client ping -> server pong
  host.ws.sendJson({ type: 'ping', t: 777 });
  assert.deepEqual(await host.ws.nextJson(), { type: 'pong', t: 777 });

  // 1. Ticket expires via alarm at +20s -> 4008 timeout
  const dialer = await h.connectWs(`${base}/v1/dial?id=${host.id}`);
  dialer.sendJson({ type: 'dial', v: 1, target: host.id });
  await host.ws.nextJson(); // incoming
  await dialer.flush();

  h.advanceTime(20_000);
  await h.runAlarm(host.id);
  assert.equal((await dialer.nextJson()).code, 'timeout');
  assert.equal((await dialer.waitClose()).code, 4008);

  // 2. Host heartbeat: 1st ping answered with pong resets missedPongs
  h.advanceTime(5_000); // now at +25s since last ping/pong
  await h.runAlarm(host.id);
  const p1 = await host.ws.nextJson();
  assert.equal(p1.type, 'ping');
  host.ws.sendJson({ type: 'pong', t: p1.t });
  await host.ws.flush();

  // 3. Unresponsive host misses 2 pings -> closed 4008 on 3rd interval, pending dialer cancelled too
  h.advanceTime(25_000);
  await h.runAlarm(host.id);
  assert.equal((await host.ws.nextJson()).type, 'ping');

  h.advanceTime(25_000);
  await h.runAlarm(host.id);
  assert.equal((await host.ws.nextJson()).type, 'ping');

  // Open a pending dial right before the fatal 3rd heartbeat deadline
  const pendingDial = await h.connectWs(`${base}/v1/dial?id=${host.id}`);
  pendingDial.sendJson({ type: 'dial', v: 1, target: host.id });
  await host.ws.nextJson(); // incoming
  await pendingDial.flush();

  // Move to fatal heartbeat deadline (+25s; pending dial expires at +20s so test with fresh pending dial at +20s)
  h.advanceTime(19_000);
  const dLate = await h.connectWs(`${base}/v1/dial?id=${host.id}`);
  dLate.sendJson({ type: 'dial', v: 1, target: host.id });
  await host.ws.nextJson();
  await dLate.flush();

  h.advanceTime(6_000); // +25s since 2nd ping -> host heartbeat timeout!
  await h.runAlarm(host.id);
  assert.equal((await host.ws.waitClose()).code, 4008);
  assert.equal((await dLate.nextJson()).code, 'timeout');
  assert.equal((await dLate.waitClose()).code, 4008);
  assert.equal((await pendingDial.nextJson()).code, 'timeout');
  assert.equal((await pendingDial.waitClose()).code, 4008);
  assert.equal(h.getAlarm(host.id), null);

  // 4. Silent socket handshake timeout (15s) -> 4008 timeout
  const silentHost = await h.connectWs(`${base}/v1/host?id=${host.id}`);
  h.advanceTime(15_000);
  await h.runAlarm(host.id);
  assert.equal((await silentHost.nextJson()).code, 'timeout');
  assert.equal((await silentHost.waitClose()).code, 4008);
  assert.equal(h.getAlarm(host.id), null);
});

test('bidirectional binary pass-through, DO hibernation survival, 128 KiB limit, and text rejection', async () => {
  const h = createCloudflareHarness();
  const base = 'https://relay.example.com';
  const host = await registerHost(h, base);

  // Simulate Cloudflare DO hibernation after host registration!
  h.hibernate(host.id);

  async function openTunnel() {
    const dialer = await h.connectWs(`${base}/v1/dial?id=${host.id}`);
    dialer.sendJson({ type: 'dial', v: 1, target: host.id });
    const inc = await host.ws.nextJson();
    const attach = await h.connectWs(`${base}/v1/attach?id=${host.id}`);
    attach.sendJson({ type: 'attach', v: 1, streamId: inc.streamId, ticket: inc.ticket });
    await Promise.all([attach.nextJson(), dialer.nextJson()]);
    return { dialer, attach };
  }

  // 1. Bidirectional binary pass-through including exact 128 KiB and empty frames across hibernation
  const t1 = await openTunnel();
  const small = new Uint8Array(randomBytes(64));
  const exactMax = new Uint8Array(randomBytes(131_072));
  const replyMax = new Uint8Array(randomBytes(131_072));

  t1.dialer.send(small);
  assert.deepEqual(await t1.attach.nextBin(), small);

  // Hibernate DO mid-tunnel and verify binary frames still find partner via attachment scan!
  h.hibernate(host.id);
  t1.dialer.send(exactMax);
  t1.dialer.send(new Uint8Array(0));
  assert.deepEqual(await t1.attach.nextBin(), exactMax);
  assert.equal((await t1.attach.nextBin()).byteLength, 0);

  t1.attach.send(replyMax);
  assert.deepEqual(await t1.dialer.nextBin(), replyMax);

  t1.dialer.close(1000, 'bye');
  assert.equal((await t1.attach.waitClose()).code, 1000);

  // 2. Oversized binary frame (128 KiB + 1 byte) -> sender 1009, partner 1000
  const t2 = await openTunnel();
  t2.dialer.send(new Uint8Array(131_073));
  assert.equal((await t2.dialer.waitClose()).code, 1009);
  assert.equal((await t2.attach.waitClose()).code, 1000);

  // 3. Unexpected text frame after ready -> sender 1003, partner 1000
  const t3 = await openTunnel();
  t3.attach.sendJson({ type: 'unexpected' });
  assert.equal((await t3.attach.waitClose()).code, 1003);
  assert.equal((await t3.dialer.waitClose()).code, 1000);

  host.ws.close();
});

test('STUN/TURN iceServers are omitted when unconfigured and freshly minted on registered & ready', async () => {
  // 1. Unconfigured -> omitted
  const plain = createCloudflareHarness();
  const h0 = await registerHost(plain, 'https://relay.example.com');
  assert.equal('iceServers' in h0.registered, false);
  const d0 = await plain.connectWs(`https://relay.example.com/v1/dial?id=${h0.id}`);
  d0.sendJson({ type: 'dial', v: 1, target: h0.id });
  const inc0 = await h0.ws.nextJson();
  const a0 = await plain.connectWs(`https://relay.example.com/v1/attach?id=${h0.id}`);
  a0.sendJson({ type: 'attach', v: 1, streamId: inc0.streamId, ticket: inc0.ticket });
  const [ra0, rd0] = await Promise.all([a0.nextJson(), d0.nextJson()]);
  assert.equal('iceServers' in ra0, false);
  assert.equal('iceServers' in rd0, false);
  d0.close();
  h0.ws.close();

  // 2. STUN + TURN with secret -> coturn HMAC-SHA1 credentials matching Node ice.js, zero secret leak
  const turnSecret = 'cf-turn-secret-never-sent-to-clients';
  const h = createCloudflareHarness({
    STUN_URLS: 'stun:stun.cloudflare.com:3478',
    TURN_URLS: 'turn:turn.example.com:3478?transport=udp,turns:turn.example.com:5349?transport=tcp',
    TURN_SECRET: turnSecret,
    TURN_TTL_SEC: '900',
  });
  const base = 'https://relay.example.com';

  const host = await registerHost(h, base);
  const expectedRegIce = nodeBuildIceServers({
    stunUrls: h.env.STUN_URLS,
    turnUrls: h.env.TURN_URLS,
    turnSecret,
    turnTtlSec: 900,
    subject: host.id,
    nowMs: h.now(),
  });
  assert.deepEqual(host.registered.iceServers, expectedRegIce);
  assert.equal(JSON.stringify(host.registered).includes(turnSecret), false);

  // Advance clock by 60s before stream -> freshly minted credentials on BOTH sides
  h.advanceTime(60_000);
  const dialer = await h.connectWs(`${base}/v1/dial?id=${host.id}`);
  dialer.sendJson({ type: 'dial', v: 1, target: host.id });
  const inc = await host.ws.nextJson();
  const attach = await h.connectWs(`${base}/v1/attach?id=${host.id}`);
  attach.sendJson({ type: 'attach', v: 1, streamId: inc.streamId, ticket: inc.ticket });
  const [ra, rd] = await Promise.all([attach.nextJson(), dialer.nextJson()]);

  const expectedStreamIce = nodeBuildIceServers({
    stunUrls: h.env.STUN_URLS,
    turnUrls: h.env.TURN_URLS,
    turnSecret,
    turnTtlSec: 900,
    subject: host.id,
    nowMs: h.now(),
  });
  assert.deepEqual(ra.iceServers, expectedStreamIce);
  assert.deepEqual(rd.iceServers, expectedStreamIce);
  assert.notEqual(ra.iceServers[1].username, host.registered.iceServers[1].username);
  assert.equal(JSON.stringify(ra).includes(turnSecret), false);
  assert.equal(JSON.stringify(rd).includes(turnSecret), false);

  dialer.close();
  host.ws.close();

  // 3. STUN-only (invalid schemes filtered; TURN without secret omitted)
  const stunHarness = createCloudflareHarness({
    STUN_URLS: 'http://bad.example, stun:stun.cloudflare.com:3478',
    TURN_URLS: 'turn:unused-without-secret.example:3478',
  });
  const stunHost = await registerHost(stunHarness, base);
  assert.deepEqual(stunHost.registered.iceServers, [{ urls: ['stun:stun.cloudflare.com:3478'] }]);
  stunHost.ws.close();
});
