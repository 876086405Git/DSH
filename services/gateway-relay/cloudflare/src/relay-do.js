// Cloudflare Durable Object (WebSocket Hibernation API) implementing dsh-go-relay/1.
// One RelayRoom DO instance is addressed per host keyHash (`env.RELAY_ROOM.idFromName(keyHash)`).
// All durable per-socket state is persisted via `ws.serializeAttachment` so idle hosts survive DO hibernation.
import {
  buildIceServers,
  computeProof,
  constantTimeEqual,
  decodeKey32,
  generateX25519KeyPair,
  isKeyHash,
  keyHash,
  parseIceConfig,
  randomToken,
  toBase64Url,
  x25519SharedSecret,
} from './crypto.js';

export const DEFAULT_HEARTBEAT_MS = 25_000;
export const DEFAULT_TICKET_TTL_MS = 20_000;
export const DEFAULT_HANDSHAKE_TIMEOUT_MS = 15_000;
export const DEFAULT_MAX_STREAMS_PER_HOST = 64;
export const DEFAULT_MAX_FRAME_BYTES = 131_072; // 128 KiB

const HANDSHAKING_STATES = new Set([
  'await-register',
  'await-prove',
  'await-dial',
  'await-attach',
]);

export function normalizeBasePath(input) {
  const raw = String(input ?? '').trim();
  if (!raw || raw === '/') return '';
  const stripped = raw.replace(/^\/+|\/+$/g, '');
  return stripped ? `/${stripped}` : '';
}

export function stripBasePath(pathname, basePath) {
  if (!basePath) return pathname;
  if (pathname === basePath) return '/';
  if (pathname.startsWith(`${basePath}/`)) return pathname.slice(basePath.length);
  return null;
}

function parsePositiveInt(value, fallback) {
  if (value === undefined || value === null || value === '') return fallback;
  const n = Number(value);
  return Number.isInteger(n) && n > 0 ? n : fallback;
}

function parseJsonObject(message) {
  if (typeof message !== 'string') return null;
  try {
    const parsed = JSON.parse(message);
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

function binaryByteLength(message) {
  if (message instanceof ArrayBuffer) return message.byteLength;
  if (ArrayBuffer.isView(message)) return message.byteLength;
  return -1;
}

function makeUpgradeResponse(webSocket) {
  try {
    return new Response(null, { status: 101, webSocket });
  } catch {
    // Node 22's WHATWG Response rejects status 101; local DO test harnesses read { status: 101, webSocket }.
    return { status: 101, webSocket, headers: new Headers() };
  }
}

function safeCloseCode(code) {
  return code === 1000 || (code >= 3000 && code <= 4999) ? code : 1000;
}

export class RelayRoom {
  #ctx;
  #env;
  #partners = new Map(); // ws -> partnerWs (in-memory hot-path cache, rebuilt lazily after hibernation)
  #closedSockets = new WeakSet();

  constructor(ctx, env = {}) {
    this.#ctx = ctx;
    this.#env = env ?? {};
  }

  /** Overridable clock for deterministic tests. */
  now = () => Date.now();

  #relayToken() {
    return typeof this.#env.RELAY_TOKEN === 'string' && this.#env.RELAY_TOKEN.length > 0
      ? this.#env.RELAY_TOKEN
      : null;
  }

  #heartbeatMs() {
    return parsePositiveInt(this.#env.HEARTBEAT_MS, DEFAULT_HEARTBEAT_MS);
  }

  #ticketTtlMs() {
    return parsePositiveInt(this.#env.TICKET_TTL_MS, DEFAULT_TICKET_TTL_MS);
  }

  #handshakeTimeoutMs() {
    return parsePositiveInt(this.#env.HANDSHAKE_TIMEOUT_MS, DEFAULT_HANDSHAKE_TIMEOUT_MS);
  }

  #maxStreamsPerHost() {
    return parsePositiveInt(this.#env.MAX_STREAMS_PER_HOST, DEFAULT_MAX_STREAMS_PER_HOST);
  }

  #maxFrameBytes() {
    return parsePositiveInt(this.#env.MAX_FRAME_BYTES, DEFAULT_MAX_FRAME_BYTES);
  }

  async fetch(request) {
    const url = new URL(request.url);
    const route = stripBasePath(url.pathname, normalizeBasePath(this.#env.BASE_PATH));
    if (route !== '/v1/host' && route !== '/v1/dial' && route !== '/v1/attach') {
      return new Response(JSON.stringify({ error: 'not-found' }), {
        status: 404,
        headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' },
      });
    }
    if (request.method !== 'GET' || request.headers.get('upgrade')?.toLowerCase() !== 'websocket') {
      return new Response('Expected WebSocket upgrade', {
        status: 426,
        headers: { 'cache-control': 'no-store' },
      });
    }

    const queryId = url.searchParams.get('id') || null;
    const pair = new globalThis.WebSocketPair();
    const client = pair[0];
    const server = pair[1];
    const handshakeDeadline = this.now() + this.#handshakeTimeoutMs();

    let role;
    let state;
    if (route === '/v1/host') {
      role = 'host';
      state = 'await-register';
    } else if (route === '/v1/dial') {
      role = 'dial';
      state = 'await-dial';
    } else {
      role = 'attach';
      state = 'await-attach';
    }

    this.#ctx.acceptWebSocket(server, [role]);
    server.serializeAttachment({ role, state, queryId, handshakeDeadline });
    await this.#scheduleNextAlarm();
    return makeUpgradeResponse(client);
  }

  async webSocketMessage(ws, message) {
    if (this.#closedSockets.has(ws)) return;
    const att = this.#readAttachment(ws);
    if (!att || att.state === 'closed' || att.state === 'replaced') return;

    // Fast path: bridged binary pass-through runs strictly synchronously to preserve frame order.
    if (att.state === 'bridged') {
      this.#forwardBridged(ws, att, message);
      return;
    }

    if (att.role === 'host') {
      await this.#handleHostMessage(ws, att, message);
    } else if (att.role === 'dial') {
      await this.#handleDialMessage(ws, att, message);
    } else if (att.role === 'attach') {
      await this.#handleAttachMessage(ws, att, message);
    }
  }

  async webSocketClose(ws, code = 1000, reason = '') {
    await this.#handleDisconnect(ws, safeCloseCode(code), reason);
  }

  async webSocketError(ws) {
    await this.#handleDisconnect(ws, 1000, 'socket error');
  }

  async alarm() {
    const now = this.now();

    for (const ws of this.#ctx.getWebSockets('host')) {
      if (this.#closedSockets.has(ws)) continue;
      const att = this.#readAttachment(ws);
      if (att?.state !== 'registered' || typeof att.nextPingAt !== 'number' || now < att.nextPingAt) continue;
      if (att.missedPongs >= 2) {
        this.#closeSocket(ws, 4008, 'heartbeat timeout');
        if (!this.#findRegisteredHost(att.keyHash)) {
          this.#cancelPendingForHost(att.keyHash, 'host did not answer');
        }
      } else {
        att.missedPongs += 1;
        att.nextPingAt = now + this.#heartbeatMs();
        ws.serializeAttachment(att);
        this.#sendJson(ws, { type: 'ping', t: now });
      }
    }

    for (const ws of this.#ctx.getWebSockets('dial')) {
      if (this.#closedSockets.has(ws)) continue;
      const att = this.#readAttachment(ws);
      if (att?.state === 'waiting-attach' && typeof att.expiresAt === 'number' && now >= att.expiresAt) {
        this.#fail(ws, 'timeout', 'host did not answer', 4008);
      }
    }

    for (const ws of this.#ctx.getWebSockets()) {
      if (this.#closedSockets.has(ws)) continue;
      const att = this.#readAttachment(ws);
      if (!att || !HANDSHAKING_STATES.has(att.state) || typeof att.handshakeDeadline !== 'number') continue;
      if (now >= att.handshakeDeadline) {
        const msg = att.role === 'host'
          ? 'registration timed out'
          : att.role === 'dial'
            ? 'dial timed out'
            : 'attach timed out';
        this.#fail(ws, 'timeout', msg, 4008);
      }
    }

    await this.#scheduleNextAlarm();
  }

  async #handleHostMessage(ws, att, message) {
    const msg = parseJsonObject(message);
    if (!msg) return this.#failAndReschedule(ws, 'bad-request', 'expected JSON object', 4000);

    if (att.state === 'await-register') {
      if (msg.type !== 'register') {
        return this.#failAndReschedule(ws, 'unauthorized', 'expected register message', 4001);
      }
      const rawPub = msg.v === 1 ? decodeKey32(msg.publicKey) : null;
      if (!rawPub) {
        return this.#failAndReschedule(ws, 'unauthorized', 'invalid version or publicKey', 4001);
      }

      // Guard against interleaved messages while Web Crypto awaits complete.
      ws.serializeAttachment({ ...att, state: 'registering' });

      const derivedId = await keyHash(rawPub);
      if (this.#isGone(ws, 'registering')) return;
      if (att.queryId && derivedId !== att.queryId) {
        return this.#failAndReschedule(ws, 'unauthorized', 'publicKey does not match id', 4001);
      }
      const relayToken = this.#relayToken();
      if (relayToken && !(await constantTimeEqual(msg.auth, relayToken))) {
        if (!this.#isGone(ws, 'registering')) {
          return this.#failAndReschedule(ws, 'unauthorized', 'invalid relay token', 4001);
        }
        return;
      }

      const ephemeral = await generateX25519KeyPair();
      const shared = await x25519SharedSecret(ephemeral.privateKey, rawPub);
      if (this.#isGone(ws, 'registering')) return;
      if (!shared) {
        return this.#failAndReschedule(ws, 'auth-failed', 'invalid public key', 4001);
      }

      const nonce = randomToken(32);
      const expectedProof = await computeProof(shared, nonce, msg.publicKey);
      if (this.#isGone(ws, 'registering')) return;

      ws.serializeAttachment({
        role: 'host',
        state: 'await-prove',
        queryId: att.queryId,
        keyHash: derivedId,
        expectedProof,
        handshakeDeadline: att.handshakeDeadline,
      });
      this.#sendJson(ws, {
        type: 'challenge',
        nonce,
        serverPublicKey: toBase64Url(ephemeral.publicKey),
      });
      return;
    }

    if (att.state === 'await-prove') {
      if (msg.type !== 'prove' || typeof msg.proof !== 'string') {
        return this.#failAndReschedule(ws, 'auth-failed', 'invalid proof', 4001);
      }
      ws.serializeAttachment({ ...att, state: 'proving' });

      const proofOk = await constantTimeEqual(msg.proof, att.expectedProof);
      if (this.#isGone(ws, 'proving')) return;
      if (!proofOk) {
        return this.#failAndReschedule(ws, 'auth-failed', 'invalid proof', 4001);
      }

      const iceServers = await this.#mintIceServers(att.keyHash);
      if (this.#isGone(ws, 'proving')) return;

      // Mark any older host control socket replaced before closing so its disconnect does not cancel dials.
      for (const other of this.#ctx.getWebSockets('host')) {
        if (other === ws || this.#closedSockets.has(other)) continue;
        const otherAtt = this.#readAttachment(other);
        if (otherAtt?.state === 'registered' && otherAtt.keyHash === att.keyHash) {
          other.serializeAttachment({ ...otherAtt, state: 'replaced' });
          this.#closeSocket(other, 4003, 'replaced');
        }
      }

      const heartbeatMs = this.#heartbeatMs();
      ws.serializeAttachment({
        role: 'host',
        state: 'registered',
        keyHash: att.keyHash,
        missedPongs: 0,
        nextPingAt: this.now() + heartbeatMs,
      });

      const registered = { type: 'registered', v: 1, heartbeatMs };
      if (iceServers.length > 0) registered.iceServers = iceServers;
      this.#sendJson(ws, registered);
      await this.#scheduleNextAlarm();
      return;
    }

    if (att.state === 'registered') {
      if (msg.type === 'pong') {
        ws.serializeAttachment({ ...att, missedPongs: 0, nextPingAt: this.now() + this.#heartbeatMs() });
        await this.#scheduleNextAlarm();
        return;
      }
      if (msg.type === 'ping') {
        const now = this.now();
        ws.serializeAttachment({ ...att, missedPongs: 0, nextPingAt: now + this.#heartbeatMs() });
        this.#sendJson(ws, { type: 'pong', t: typeof msg.t === 'number' ? msg.t : now });
        await this.#scheduleNextAlarm();
        return;
      }
      return this.#failAndReschedule(ws, 'bad-request', 'unexpected control message', 4000);
    }

    return this.#failAndReschedule(ws, 'bad-request', 'unexpected control message', 4000);
  }

  async #handleDialMessage(ws, att, message) {
    if (att.state === 'waiting-attach') {
      return this.#failAndReschedule(ws, 'bad-request', 'unexpected message before ready', 4000);
    }
    if (att.state !== 'await-dial') {
      return this.#failAndReschedule(ws, 'bad-request', 'invalid dial request', 4000);
    }
    const msg = parseJsonObject(message);
    if (!msg || msg.type !== 'dial' || msg.v !== 1) {
      return this.#failAndReschedule(ws, 'bad-request', 'invalid dial request', 4000);
    }

    ws.serializeAttachment({ ...att, state: 'dialing' });

    const relayToken = this.#relayToken();
    if (relayToken && !(await constantTimeEqual(msg.auth, relayToken))) {
      if (!this.#isGone(ws, 'dialing')) {
        return this.#failAndReschedule(ws, 'unauthorized', 'invalid relay token', 4001);
      }
      return;
    }
    if (this.#isGone(ws, 'dialing')) return;

    if (!isKeyHash(msg.target) || (att.queryId && msg.target !== att.queryId)) {
      return this.#failAndReschedule(ws, 'bad-request', 'invalid target', 4000);
    }

    const hostWs = this.#findRegisteredHost(msg.target);
    if (!hostWs) {
      return this.#failAndReschedule(ws, 'host-offline', 'host is offline', 4004);
    }

    if (this.#countStreamsForHost(msg.target) >= this.#maxStreamsPerHost()) {
      return this.#failAndReschedule(ws, 'busy', 'host is busy', 4029);
    }

    const streamId = randomToken(16);
    const ticket = randomToken(32);
    const expiresAt = this.now() + this.#ticketTtlMs();
    if (!this.#sendJson(hostWs, { type: 'incoming', streamId, ticket })) {
      this.#closeSocket(hostWs, 1000, 'send failed');
      this.#cancelPendingForHost(msg.target, 'host did not answer');
      return this.#failAndReschedule(ws, 'host-offline', 'host is offline', 4004);
    }

    ws.serializeAttachment({
      role: 'dial',
      state: 'waiting-attach',
      keyHash: msg.target,
      streamId,
      ticket,
      expiresAt,
    });
    await this.#scheduleNextAlarm();
  }

  async #handleAttachMessage(ws, att, message) {
    if (att.state !== 'await-attach') {
      return this.#failAndReschedule(ws, 'invalid-ticket', 'invalid attach request', 4001);
    }
    const msg = parseJsonObject(message);
    if (!msg || msg.type !== 'attach' || msg.v !== 1
      || typeof msg.streamId !== 'string' || typeof msg.ticket !== 'string') {
      return this.#failAndReschedule(ws, 'invalid-ticket', 'invalid attach request', 4001);
    }

    ws.serializeAttachment({ ...att, state: 'attaching' });

    const pending = this.#findPendingDialer(msg.streamId);
    if (!pending) {
      return this.#failAndReschedule(ws, 'invalid-ticket', 'invalid or expired ticket', 4001);
    }
    if (this.now() > pending.att.expiresAt) {
      this.#fail(pending.ws, 'timeout', 'host did not answer', 4008);
      return this.#failAndReschedule(ws, 'invalid-ticket', 'ticket expired', 4001);
    }
    if (!att.queryId || pending.att.keyHash !== att.queryId) {
      return this.#failAndReschedule(ws, 'invalid-ticket', 'invalid ticket', 4001);
    }

    const ticketOk = await constantTimeEqual(msg.ticket, pending.att.ticket);
    if (this.#isGone(ws, 'attaching')) return;
    if (!ticketOk) {
      return this.#failAndReschedule(ws, 'invalid-ticket', 'invalid ticket', 4001);
    }

    // Re-check synchronously after await so two concurrent attaches can never replay the same ticket.
    const latestDialerAtt = this.#readAttachment(pending.ws);
    if (this.#closedSockets.has(pending.ws)
      || latestDialerAtt?.state !== 'waiting-attach'
      || latestDialerAtt.streamId !== msg.streamId) {
      return this.#failAndReschedule(ws, 'invalid-ticket', 'invalid or expired ticket', 4001);
    }
    if (this.now() > latestDialerAtt.expiresAt) {
      this.#fail(pending.ws, 'timeout', 'host did not answer', 4008);
      return this.#failAndReschedule(ws, 'invalid-ticket', 'ticket expired', 4001);
    }

    const targetKeyHash = latestDialerAtt.keyHash;
    const streamId = latestDialerAtt.streamId;

    // Consume single-use ticket immediately before awaiting ICE credential minting.
    pending.ws.serializeAttachment({ role: 'dial', state: 'claiming', keyHash: targetKeyHash, streamId });
    ws.serializeAttachment({ role: 'attach', state: 'claiming', keyHash: targetKeyHash, streamId });

    const iceServers = await this.#mintIceServers(targetKeyHash);
    const dialerGone = this.#isGone(pending.ws, 'claiming');
    const attachGone = this.#isGone(ws, 'claiming');
    if (dialerGone || attachGone) {
      if (!dialerGone) this.#closeSocket(pending.ws, 1000, 'peer closed');
      if (!attachGone) this.#closeSocket(ws, 1000, 'peer closed');
      await this.#scheduleNextAlarm();
      return;
    }

    pending.ws.serializeAttachment({ role: 'dial', state: 'bridged', keyHash: targetKeyHash, streamId });
    ws.serializeAttachment({ role: 'attach', state: 'bridged', keyHash: targetKeyHash, streamId });
    this.#partners.set(pending.ws, ws);
    this.#partners.set(ws, pending.ws);

    const readyMsg = { type: 'ready', streamId };
    if (iceServers.length > 0) readyMsg.iceServers = iceServers;
    const readyText = JSON.stringify(readyMsg);
    this.#sendRaw(ws, readyText);
    this.#sendRaw(pending.ws, readyText);
    await this.#scheduleNextAlarm();
  }

  #forwardBridged(ws, att, message) {
    const partner = this.#getPartner(ws, att);
    if (!partner || this.#closedSockets.has(partner)) {
      this.#closeSocket(ws, 1000, 'peer closed');
      return;
    }
    if (typeof message === 'string') {
      this.#closePair(ws, 1003, 'binary frames only', partner, 1000, 'peer closed');
      return;
    }
    const byteLength = binaryByteLength(message);
    if (byteLength < 0) {
      this.#closePair(ws, 1003, 'binary frames only', partner, 1000, 'peer closed');
      return;
    }
    if (byteLength > this.#maxFrameBytes()) {
      this.#closePair(ws, 1009, 'message too big', partner, 1000, 'peer closed');
      return;
    }
    try {
      partner.send(message);
    } catch {
      this.#closePair(partner, 4009, 'backpressure', ws, 1000, 'peer closed');
    }
  }

  async #handleDisconnect(ws, closeCode, closeReason) {
    if (this.#closedSockets.has(ws)) return;
    const att = this.#readAttachment(ws);
    this.#closedSockets.add(ws);
    try {
      if (att) ws.serializeAttachment({ ...att, state: 'closed' });
    } catch {}
    try {
      ws.close(closeCode, closeReason);
    } catch {}

    if (att?.role === 'host' && att.state === 'registered') {
      if (!this.#findRegisteredHost(att.keyHash)) {
        this.#cancelPendingForHost(att.keyHash, 'host did not answer');
      }
    } else if (att && (att.state === 'bridged' || att.state === 'claiming')) {
      const partner = this.#getPartner(ws, att);
      this.#partners.delete(ws);
      if (partner) {
        this.#partners.delete(partner);
        this.#closeSocket(partner, 1000, 'peer closed');
      }
    }

    await this.#scheduleNextAlarm();
  }

  #readAttachment(ws) {
    try {
      return ws.deserializeAttachment() ?? null;
    } catch {
      return null;
    }
  }

  #isGone(ws, expectedState) {
    if (this.#closedSockets.has(ws)) return true;
    return this.#readAttachment(ws)?.state !== expectedState;
  }

  #findRegisteredHost(targetKeyHash) {
    for (const ws of this.#ctx.getWebSockets('host')) {
      if (this.#closedSockets.has(ws)) continue;
      const att = this.#readAttachment(ws);
      if (att?.state === 'registered' && att.keyHash === targetKeyHash) return ws;
    }
    return null;
  }

  #findPendingDialer(streamId) {
    for (const ws of this.#ctx.getWebSockets('dial')) {
      if (this.#closedSockets.has(ws)) continue;
      const att = this.#readAttachment(ws);
      if (att?.state === 'waiting-attach' && att.streamId === streamId) return { ws, att };
    }
    return null;
  }

  #countStreamsForHost(targetKeyHash) {
    let count = 0;
    for (const ws of this.#ctx.getWebSockets('dial')) {
      if (this.#closedSockets.has(ws)) continue;
      const att = this.#readAttachment(ws);
      if (att?.keyHash === targetKeyHash
        && (att.state === 'waiting-attach' || att.state === 'claiming' || att.state === 'bridged')) {
        count += 1;
      }
    }
    return count;
  }

  #getPartner(ws, att) {
    const cached = this.#partners.get(ws);
    if (cached && !this.#closedSockets.has(cached)) return cached;
    if (!att?.streamId) return null;
    const partnerTag = att.role === 'dial' ? 'attach' : 'dial';
    for (const candidate of this.#ctx.getWebSockets(partnerTag)) {
      if (candidate === ws || this.#closedSockets.has(candidate)) continue;
      const cAtt = this.#readAttachment(candidate);
      if (cAtt && (cAtt.state === 'bridged' || cAtt.state === 'claiming') && cAtt.streamId === att.streamId) {
        this.#partners.set(ws, candidate);
        this.#partners.set(candidate, ws);
        return candidate;
      }
    }
    return null;
  }

  #cancelPendingForHost(targetKeyHash, message) {
    for (const ws of this.#ctx.getWebSockets('dial')) {
      if (this.#closedSockets.has(ws)) continue;
      const att = this.#readAttachment(ws);
      if (att?.state === 'waiting-attach' && att.keyHash === targetKeyHash) {
        this.#fail(ws, 'timeout', message, 4008);
      }
    }
  }

  #sendJson(ws, payload) {
    return this.#sendRaw(ws, JSON.stringify(payload));
  }

  #sendRaw(ws, data) {
    if (this.#closedSockets.has(ws)) return false;
    try {
      ws.send(data);
      return true;
    } catch {
      return false;
    }
  }

  #closeSocket(ws, code, reason) {
    if (this.#closedSockets.has(ws)) return;
    this.#closedSockets.add(ws);
    this.#partners.delete(ws);
    try {
      const att = this.#readAttachment(ws);
      if (att && att.state !== 'replaced') ws.serializeAttachment({ ...att, state: 'closed' });
    } catch {}
    try {
      ws.close(code, reason);
    } catch {}
  }

  #closePair(firstWs, firstCode, firstReason, secondWs, secondCode, secondReason) {
    this.#partners.delete(firstWs);
    this.#partners.delete(secondWs);
    this.#closeSocket(firstWs, firstCode, firstReason);
    this.#closeSocket(secondWs, secondCode, secondReason);
  }

  #fail(ws, code, message, closeCode) {
    if (this.#closedSockets.has(ws)) return;
    this.#sendJson(ws, { type: 'error', code, message });
    this.#closeSocket(ws, closeCode, code);
  }

  async #failAndReschedule(ws, code, message, closeCode) {
    this.#fail(ws, code, message, closeCode);
    await this.#scheduleNextAlarm();
  }

  async #mintIceServers(subject) {
    const ice = parseIceConfig(this.#env);
    return buildIceServers({
      ...ice,
      subject,
      nowMs: this.now(),
    });
  }

  async #scheduleNextAlarm() {
    let earliest = Infinity;
    for (const ws of this.#ctx.getWebSockets()) {
      if (this.#closedSockets.has(ws)) continue;
      const att = this.#readAttachment(ws);
      if (!att) continue;
      if (att.state === 'registered' && typeof att.nextPingAt === 'number') {
        earliest = Math.min(earliest, att.nextPingAt);
      } else if (att.state === 'waiting-attach' && typeof att.expiresAt === 'number') {
        earliest = Math.min(earliest, att.expiresAt);
      } else if (HANDSHAKING_STATES.has(att.state) && typeof att.handshakeDeadline === 'number') {
        earliest = Math.min(earliest, att.handshakeDeadline);
      }
    }
    if (Number.isFinite(earliest)) {
      await this.#ctx.storage.setAlarm(earliest);
    } else if (typeof this.#ctx.storage.deleteAlarm === 'function') {
      await this.#ctx.storage.deleteAlarm();
    }
  }
}
