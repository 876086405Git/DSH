// Transport-agnostic state machine for dsh-go-relay/1.
// Only depends on a minimal WebSocket adapter ({ sendText, sendBinary, close, on, writableLength, closed })
// so both the Node server and a future per-host Cloudflare Worker Durable Object share the same contract.
import {
  computeProof, constantTimeEqual, decodeKey32, generateX25519KeyPair,
  isKeyHash, keyHash, randomToken, toBase64Url, x25519SharedSecret,
} from './crypto.js';
import { buildIceServers, clampTurnTtlSec, parseStunUrls, parseTurnUrls } from './ice.js';

export const DEFAULT_HEARTBEAT_MS = 25_000;
export const DEFAULT_TICKET_TTL_MS = 20_000;
export const DEFAULT_HANDSHAKE_TIMEOUT_MS = 15_000;
export const DEFAULT_MAX_STREAMS_PER_HOST = 64;
export const DEFAULT_MAX_TOTAL_STREAMS = 1024;
export const DEFAULT_MAX_FRAME_BYTES = 131_072; // 128 KiB
export const DEFAULT_MAX_BACKPRESSURE_BYTES = 2 * 1024 * 1024; // 2 MiB

function parseJsonObject(data, isBinary) {
  if (isBinary || typeof data !== 'string') return null;
  try {
    const parsed = JSON.parse(data);
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

function fail(ws, code, message, closeCode) {
  if (ws.closed) return;
  ws.sendText(JSON.stringify({ type: 'error', code, message }));
  ws.close(closeCode, code);
}

export class RelayHub {
  #relayToken;
  #heartbeatMs;
  #ticketTtlMs;
  #handshakeTimeoutMs;
  #maxStreamsPerHost;
  #maxTotalStreams;
  #maxFrameBytes;
  #maxBackpressureBytes;
  #stunUrls;
  #turnUrls;
  #turnSecret;
  #turnTtlSec;
  #now;

  #hosts = new Map(); // keyHash -> { keyHash, ws, heartbeatTimer, missedPongs }
  #pending = new Map(); // streamId -> { streamId, keyHash, ticket, dialerWs, expiresAt, timer, onAttached }
  #activePairs = new Set(); // { keyHash, dialerWs, hostWs, closed }
  #hostStreamCounts = new Map(); // keyHash -> pending + active count
  #totalStreams = 0;
  #handshaking = new Map(); // ws -> timer
  #closed = false;

  constructor(options = {}) {
    this.#relayToken = typeof options.relayToken === 'string' && options.relayToken.length > 0
      ? options.relayToken
      : null;
    this.#heartbeatMs = options.heartbeatMs ?? DEFAULT_HEARTBEAT_MS;
    this.#ticketTtlMs = options.ticketTtlMs ?? DEFAULT_TICKET_TTL_MS;
    this.#handshakeTimeoutMs = options.handshakeTimeoutMs ?? DEFAULT_HANDSHAKE_TIMEOUT_MS;
    this.#maxStreamsPerHost = options.maxStreamsPerHost ?? DEFAULT_MAX_STREAMS_PER_HOST;
    this.#maxTotalStreams = options.maxTotalStreams ?? DEFAULT_MAX_TOTAL_STREAMS;
    this.#maxFrameBytes = options.maxFrameBytes ?? DEFAULT_MAX_FRAME_BYTES;
    this.#maxBackpressureBytes = options.maxBackpressureBytes ?? DEFAULT_MAX_BACKPRESSURE_BYTES;
    this.#stunUrls = parseStunUrls(options.stunUrls);
    this.#turnUrls = parseTurnUrls(options.turnUrls);
    this.#turnSecret = typeof options.turnSecret === 'string' && options.turnSecret.length > 0
      ? options.turnSecret
      : null;
    this.#turnTtlSec = clampTurnTtlSec(options.turnTtlSec);
    this.#now = typeof options.now === 'function' ? options.now : Date.now;
  }

  stats() {
    return {
      hosts: this.#hosts.size,
      pending: this.#pending.size,
      active: this.#activePairs.size,
      totalStreams: this.#totalStreams,
    };
  }

  handleHost(ws, queryId) {
    if (this.#closed) return ws.close(1001, 'going away');
    let state = 'await-register';
    let pendingChallenge = null;
    let hostEntry = null;

    this.#armHandshake(ws, 'registration timed out');

    ws.on('message', (data, isBinary) => {
      const msg = parseJsonObject(data, isBinary);
      if (!msg) return fail(ws, 'bad-request', 'expected JSON object', 4000);

      if (state === 'await-register') {
        if (msg.type !== 'register') return fail(ws, 'unauthorized', 'expected register message', 4001);
        const rawPub = msg.v === 1 ? decodeKey32(msg.publicKey) : null;
        if (!rawPub) return fail(ws, 'unauthorized', 'invalid version or publicKey', 4001);
        const derivedId = keyHash(rawPub);
        if (queryId && derivedId !== queryId) {
          return fail(ws, 'unauthorized', 'publicKey does not match id', 4001);
        }
        if (this.#relayToken && !constantTimeEqual(msg.auth, this.#relayToken)) {
          return fail(ws, 'unauthorized', 'invalid relay token', 4001);
        }
        const ephemeral = generateX25519KeyPair();
        const shared = x25519SharedSecret(ephemeral.privateKey, rawPub);
        if (!shared) return fail(ws, 'auth-failed', 'invalid public key', 4001);

        const nonce = randomToken(32);
        pendingChallenge = {
          keyHash: derivedId,
          expectedProof: computeProof(shared, nonce, msg.publicKey),
        };
        state = 'await-prove';
        ws.sendText(JSON.stringify({
          type: 'challenge',
          nonce,
          serverPublicKey: toBase64Url(ephemeral.publicKey),
        }));
        return;
      }

      if (state === 'await-prove') {
        if (msg.type !== 'prove' || !constantTimeEqual(msg.proof, pendingChallenge.expectedProof)) {
          return fail(ws, 'auth-failed', 'invalid proof', 4001);
        }
        this.#clearHandshake(ws);
        const id = pendingChallenge.keyHash;
        pendingChallenge = null;

        const existing = this.#hosts.get(id);
        hostEntry = { keyHash: id, ws, heartbeatTimer: null, missedPongs: 0 };
        // Swap map entry before closing the old socket so its close handler does not remove us.
        this.#hosts.set(id, hostEntry);
        if (existing) {
          clearInterval(existing.heartbeatTimer);
          existing.ws.close(4003, 'replaced');
        }

        state = 'registered';
        const registered = { type: 'registered', v: 1, heartbeatMs: this.#heartbeatMs };
        const iceServers = this.#mintIceServers(id);
        if (iceServers.length > 0) registered.iceServers = iceServers;
        ws.sendText(JSON.stringify(registered));
        hostEntry.heartbeatTimer = setInterval(() => {
          if (ws.closed) return;
          if (hostEntry.missedPongs >= 2) {
            ws.close(4008, 'heartbeat timeout');
            return;
          }
          hostEntry.missedPongs++;
          ws.sendText(JSON.stringify({ type: 'ping', t: Date.now() }));
        }, this.#heartbeatMs);
        hostEntry.heartbeatTimer.unref?.();
        return;
      }

      if (state === 'registered') {
        if (msg.type === 'pong') {
          hostEntry.missedPongs = 0;
          return;
        }
        if (msg.type === 'ping') {
          hostEntry.missedPongs = 0;
          ws.sendText(JSON.stringify({ type: 'pong', t: typeof msg.t === 'number' ? msg.t : Date.now() }));
          return;
        }
        fail(ws, 'bad-request', 'unexpected control message', 4000);
      }
    });

    ws.on('close', () => {
      this.#clearHandshake(ws);
      if (!hostEntry) return;
      clearInterval(hostEntry.heartbeatTimer);
      if (this.#hosts.get(hostEntry.keyHash) !== hostEntry) return;
      this.#hosts.delete(hostEntry.keyHash);
      for (const pending of [...this.#pending.values()]) {
        if (pending.keyHash === hostEntry.keyHash) {
          this.#cancelPending(pending.streamId, 'host did not answer');
        }
      }
    });
  }

  handleDial(ws, queryId) {
    if (this.#closed) return ws.close(1001, 'going away');
    let state = 'await-dial';
    let pendingStreamId = null;
    let pair = null;

    this.#armHandshake(ws, 'dial timed out');

    ws.on('message', (data, isBinary) => {
      if (state === 'bridged') {
        this.#forward(pair, ws, pair.hostWs, data, isBinary);
        return;
      }
      if (state === 'waiting-attach') {
        if (pendingStreamId) this.#dropPending(pendingStreamId);
        fail(ws, 'bad-request', 'unexpected message before ready', 4000);
        return;
      }

      const msg = parseJsonObject(data, isBinary);
      if (!msg || msg.type !== 'dial' || msg.v !== 1) {
        return fail(ws, 'bad-request', 'invalid dial request', 4000);
      }
      if (this.#relayToken && !constantTimeEqual(msg.auth, this.#relayToken)) {
        return fail(ws, 'unauthorized', 'invalid relay token', 4001);
      }
      if (!isKeyHash(msg.target) || (queryId && msg.target !== queryId)) {
        return fail(ws, 'bad-request', 'invalid target', 4000);
      }
      this.#clearHandshake(ws);

      const target = msg.target;
      const host = this.#hosts.get(target);
      if (!host || host.ws.closed) {
        return fail(ws, 'host-offline', 'host is offline', 4004);
      }
      const hostCount = this.#hostStreamCounts.get(target) ?? 0;
      if (hostCount >= this.#maxStreamsPerHost || this.#totalStreams >= this.#maxTotalStreams) {
        return fail(ws, 'busy', 'host is busy', 4029);
      }

      const streamId = randomToken(16);
      const ticket = randomToken(32);
      const timer = setTimeout(() => this.#cancelPending(streamId, 'host did not answer'), this.#ticketTtlMs);
      timer.unref?.();

      this.#incStream(target);
      pendingStreamId = streamId;
      state = 'waiting-attach';
      this.#pending.set(streamId, {
        streamId,
        keyHash: target,
        ticket,
        dialerWs: ws,
        expiresAt: this.#now() + this.#ticketTtlMs,
        timer,
        onAttached: (attachedPair) => {
          pair = attachedPair;
          pendingStreamId = null;
          state = 'bridged';
        },
      });

      host.ws.sendText(JSON.stringify({ type: 'incoming', streamId, ticket }));
    });

    ws.on('close', () => {
      this.#clearHandshake(ws);
      if (pendingStreamId) this.#dropPending(pendingStreamId);
      if (pair) this.#closePair(pair, ws, 1000, 'peer closed', pair.hostWs, 1000, 'peer closed');
    });
  }

  handleAttach(ws, queryId) {
    if (this.#closed) return ws.close(1001, 'going away');
    let state = 'await-attach';
    let pair = null;

    this.#armHandshake(ws, 'attach timed out');

    ws.on('message', (data, isBinary) => {
      if (state === 'bridged') {
        this.#forward(pair, ws, pair.dialerWs, data, isBinary);
        return;
      }

      const msg = parseJsonObject(data, isBinary);
      if (!msg || msg.type !== 'attach' || msg.v !== 1
        || typeof msg.streamId !== 'string' || typeof msg.ticket !== 'string') {
        return fail(ws, 'invalid-ticket', 'invalid attach request', 4001);
      }
      this.#clearHandshake(ws);

      const pending = this.#pending.get(msg.streamId);
      if (!pending) {
        return fail(ws, 'invalid-ticket', 'invalid or expired ticket', 4001);
      }
      if (this.#now() > pending.expiresAt) {
        this.#cancelPending(pending.streamId, 'host did not answer');
        return fail(ws, 'invalid-ticket', 'ticket expired', 4001);
      }
      if (!queryId || pending.keyHash !== queryId || !constantTimeEqual(msg.ticket, pending.ticket)) {
        return fail(ws, 'invalid-ticket', 'invalid ticket', 4001);
      }
      if (pending.dialerWs.closed) {
        this.#dropPending(pending.streamId);
        return fail(ws, 'invalid-ticket', 'dialer already disconnected', 4001);
      }

      // Consume the one-time ticket immediately so replays always fail with invalid-ticket.
      this.#pending.delete(pending.streamId);
      clearTimeout(pending.timer);

      pair = {
        keyHash: pending.keyHash,
        dialerWs: pending.dialerWs,
        hostWs: ws,
        closed: false,
      };
      this.#activePairs.add(pair);
      pending.onAttached(pair);
      state = 'bridged';

      const readyMsg = { type: 'ready', streamId: pending.streamId };
      const iceServers = this.#mintIceServers(pending.keyHash);
      if (iceServers.length > 0) readyMsg.iceServers = iceServers;
      const ready = JSON.stringify(readyMsg);
      ws.sendText(ready);
      pending.dialerWs.sendText(ready);
    });

    ws.on('close', () => {
      this.#clearHandshake(ws);
      if (pair) this.#closePair(pair, ws, 1000, 'peer closed', pair.dialerWs, 1000, 'peer closed');
    });
  }

  close() {
    if (this.#closed) return;
    this.#closed = true;

    for (const [ws, timer] of [...this.#handshaking]) {
      clearTimeout(timer);
      this.#handshaking.delete(ws);
      ws.close(1001, 'going away');
    }
    for (const pending of [...this.#pending.values()]) {
      this.#dropPending(pending.streamId);
      pending.dialerWs.close(1001, 'going away');
    }
    for (const pair of [...this.#activePairs]) {
      this.#closePair(pair, pair.dialerWs, 1001, 'going away', pair.hostWs, 1001, 'going away');
    }
    for (const host of [...this.#hosts.values()]) {
      clearInterval(host.heartbeatTimer);
      this.#hosts.delete(host.keyHash);
      host.ws.close(1001, 'going away');
    }
  }

  #armHandshake(ws, message) {
    const timer = setTimeout(() => {
      this.#handshaking.delete(ws);
      fail(ws, 'timeout', message, 4008);
    }, this.#handshakeTimeoutMs);
    timer.unref?.();
    this.#handshaking.set(ws, timer);
  }

  #clearHandshake(ws) {
    const timer = this.#handshaking.get(ws);
    if (!timer) return;
    clearTimeout(timer);
    this.#handshaking.delete(ws);
  }

  #incStream(id) {
    this.#totalStreams++;
    this.#hostStreamCounts.set(id, (this.#hostStreamCounts.get(id) ?? 0) + 1);
  }

  #decStream(id) {
    this.#totalStreams = Math.max(0, this.#totalStreams - 1);
    const next = (this.#hostStreamCounts.get(id) ?? 1) - 1;
    if (next <= 0) this.#hostStreamCounts.delete(id);
    else this.#hostStreamCounts.set(id, next);
  }

  #dropPending(streamId) {
    const pending = this.#pending.get(streamId);
    if (!pending) return null;
    this.#pending.delete(streamId);
    clearTimeout(pending.timer);
    this.#decStream(pending.keyHash);
    return pending;
  }

  #cancelPending(streamId, message) {
    const pending = this.#dropPending(streamId);
    if (!pending) return;
    fail(pending.dialerWs, 'timeout', message, 4008);
  }

  #forward(pair, from, to, data, isBinary) {
    if (pair.closed) return;
    if (!isBinary) {
      this.#closePair(pair, from, 1003, 'binary frames only', to, 1000, 'peer closed');
      return;
    }
    if (data.length > this.#maxFrameBytes) {
      this.#closePair(pair, from, 1009, 'message too big', to, 1000, 'peer closed');
      return;
    }
    if (to.writableLength > this.#maxBackpressureBytes) {
      this.#closePair(pair, to, 4009, 'backpressure', from, 1000, 'peer closed');
      return;
    }
    to.sendBinary(data);
    if (!pair.closed && to.writableLength > this.#maxBackpressureBytes) {
      this.#closePair(pair, to, 4009, 'backpressure', from, 1000, 'peer closed');
    }
  }

  #mintIceServers(subject) {
    return buildIceServers({
      stunUrls: this.#stunUrls,
      turnUrls: this.#turnUrls,
      turnSecret: this.#turnSecret,
      turnTtlSec: this.#turnTtlSec,
      subject,
      nowMs: this.#now(),
    });
  }

  #closePair(pair, firstWs, firstCode, firstReason, secondWs, secondCode, secondReason) {
    if (pair.closed) return;
    pair.closed = true;
    this.#activePairs.delete(pair);
    this.#decStream(pair.keyHash);
    firstWs.close(firstCode, firstReason);
    secondWs.close(secondCode, secondReason);
  }
}
