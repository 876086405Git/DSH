// Zero-knowledge blind relay client for `dsh-go-relay/1`. Only carries ciphertext: the host
// registers by proving possession of its X25519 private key, attaches incoming data WebSockets
// into Gateway.#accept as Node Duplex streams, and dials peer hosts across WAN.
import { createHash, createHmac } from 'node:crypto';
import { EventEmitter } from 'node:events';
import { isIPv4, isIPv6 } from 'node:net';
import { Duplex } from 'node:stream';
import { dh } from './noise.js';
import { normalizeIceServers } from './rtc.js';

const WS_MAX_FRAME = 64 * 1024;
const WS_HIGH_WATER = 256 * 1024;
const DEFAULT_HEARTBEAT_MS = 25_000;

export class RelayError extends Error {
  constructor(code, message = code) { super(message); this.code = code; }
}

function isPrivateIPv4(a, b) {
  return a === 127
    || a === 10
    || (a === 172 && b >= 16 && b <= 31)
    || (a === 192 && b === 168)
    || (a === 100 && b >= 64 && b <= 127);
}

function parseIPv6Groups(address) {
  const bare = address.toLowerCase();
  const [head, tail] = bare.split('::');
  if (bare.split('::').length > 2) return null;
  const expand = part => {
    if (!part) return [];
    const items = part.split(':');
    const out = [];
    for (const item of items) {
      if (item.includes('.')) {
        if (!isIPv4(item)) return null;
        const octets = item.split('.').map(Number);
        out.push((octets[0] << 8) | octets[1], (octets[2] << 8) | octets[3]);
      } else {
        const value = Number.parseInt(item, 16);
        if (!/^[0-9a-f]{1,4}$/.test(item) || Number.isNaN(value)) return null;
        out.push(value);
      }
    }
    return out;
  };
  const left = expand(head), right = tail !== undefined ? expand(tail) : [];
  if (!left || !right) return null;
  const missing = 8 - left.length - right.length;
  if (tail === undefined ? missing !== 0 : missing < 1) return null;
  return [...left, ...new Array(missing).fill(0), ...right];
}

function isPrivateOrLoopbackHost(hostname) {
  const host = hostname.toLowerCase();
  if (host === 'localhost' || (host.length > 6 && !host.startsWith('.') && host.endsWith('.local'))) return true;
  if (isIPv4(host)) {
    const [a, b] = host.split('.').map(Number);
    return isPrivateIPv4(a, b);
  }
  const bare = host.startsWith('[') && host.endsWith(']') ? host.slice(1, -1) : host;
  if (!isIPv6(bare)) return false;
  const groups = parseIPv6Groups(bare);
  if (!groups) return false;
  const allZeroPrefix = groups.slice(0, 5).every(g => g === 0);
  if (allZeroPrefix && groups[5] === 0 && groups[6] === 0 && groups[7] === 1) return true; // ::1
  if ((groups[0] & 0xfe00) === 0xfc00) return true; // fc00::/7
  if ((groups[0] & 0xffc0) === 0xfe80) return true; // fe80::/10
  if (allZeroPrefix && groups[5] === 0xffff) {
    return isPrivateIPv4(groups[6] >> 8, groups[6] & 0xff); // ::ffff:a.b.c.d
  }
  return false;
}

/**
 * Validates and normalizes a relay URL into canonical `http(s)://...` without trailing slash.
 * Plain `http://`/`ws://` is accepted only for loopback and private-network hosts.
 */
export function normalizeRelayUrl(input) {
  if (typeof input !== 'string' || !input.trim()) {
    throw new RelayError('bad-relay', 'relay URL must be a non-empty string');
  }
  let url;
  try { url = new URL(input.trim()); }
  catch { throw new RelayError('bad-relay', 'invalid relay URL'); }
  if (url.username || url.password) {
    throw new RelayError('bad-relay', 'relay URL must not include credentials');
  }
  if (url.search || url.hash) {
    throw new RelayError('bad-relay', 'relay URL must not include query or fragment');
  }
  let protocol;
  if (url.protocol === 'https:' || url.protocol === 'wss:') {
    protocol = 'https:';
  } else if (url.protocol === 'http:' || url.protocol === 'ws:') {
    if (!isPrivateOrLoopbackHost(url.hostname)) {
      throw new RelayError('bad-relay', 'plain http/ws relay URL is only allowed for loopback or private hosts');
    }
    protocol = 'http:';
  } else {
    throw new RelayError('bad-relay', 'relay URL must use https, wss, or local http/ws');
  }
  if (!url.hostname) throw new RelayError('bad-relay', 'relay URL must include a host');
  const path = url.pathname.replace(/\/+$/, '');
  return `${protocol}//${url.host}${path}`;
}

export function relayWsUrl(canonicalUrl, suffix, params) {
  const wsBase = canonicalUrl.replace(/^http/, 'ws');
  const query = params ? `?${new URLSearchParams(params)}` : '';
  return `${wsBase}${suffix}${query}`;
}

/** `base64urlNoPad(SHA256(hostPublicKey32Bytes))` (43 URL-safe chars). */
export function relayKeyHash(publicKey) {
  const buf = typeof publicKey === 'string' ? Buffer.from(publicKey, 'base64url') : Buffer.from(publicKey);
  if (buf.length !== 32) throw new RelayError('bad-key', 'public key must be 32 bytes');
  return createHash('sha256').update(buf).digest('base64url');
}

/**
 * Computes the `dsh-go-relay/1` registration proof:
 * `base64urlNoPad(HMAC-SHA256(X25519(hostPriv, serverPub), "dsh-go-relay/1:register:" + nonce + ":" + publicKey))`.
 */
export function computeRelayProof({ privateKey, serverPublicKey, nonce, publicKey }) {
  const priv = typeof privateKey === 'string' ? Buffer.from(privateKey, 'base64url') : Buffer.from(privateKey);
  const serverPub = typeof serverPublicKey === 'string' ? Buffer.from(serverPublicKey, 'base64url') : Buffer.from(serverPublicKey);
  const pubStr = typeof publicKey === 'string' ? publicKey : Buffer.from(publicKey).toString('base64url');
  if (priv.length !== 32 || serverPub.length !== 32 || Buffer.from(pubStr, 'base64url').length !== 32) {
    throw new RelayError('auth-failed', 'invalid X25519 key length');
  }
  if (typeof nonce !== 'string' || !nonce) {
    throw new RelayError('auth-failed', 'invalid challenge nonce');
  }
  const shared = dh(priv, serverPub);
  return createHmac('sha256', shared)
    .update(`dsh-go-relay/1:register:${nonce}:${pubStr}`)
    .digest('base64url');
}

function closeCodeToError(code) {
  if (code === 4001) return 'unauthorized';
  if (code === 4003) return 'replaced';
  if (code === 4004) return 'host-offline';
  if (code === 4008) return 'timeout';
  if (code === 4009) return 'backpressure';
  if (code === 4029) return 'busy';
  return null;
}

// Isolate untrusted blind-relay dial errors so a relay can never spoof authenticated
// Host refusal codes (`unknown`, `expired`, `version`) before the Noise handshake completes.
function mapRelayDialErrorCode(code) {
  switch (code) {
    case 'unauthorized':
    case 'relay-auth':
      return 'relay-auth';
    case 'busy':
    case 'rate-limit':
      return 'busy';
    case 'host-offline':
    case 'offline':
    case 'unreachable':
    case 'timeout':
    case null:
    case undefined:
    case '':
      return 'unreachable';
    case 'bad-request':
    default:
      return 'relay-error';
  }
}

function safeClose(ws, code = 1000) {
  try {
    if (ws.readyState === WebSocket.OPEN || ws.readyState === WebSocket.CONNECTING) ws.close(code);
  } catch { /* closing an already-closing socket */ }
}

/**
 * Wraps an already-ready binary `WebSocket` in a Node `Duplex` compatible with `Messages`, `Wire`,
 * `Gateway.#accept`, and `dialGateway`. Must be called synchronously inside the `ready` handler so
 * no subsequent binary frame is missed.
 */
export function wsToDuplex(ws) {
  ws.binaryType = 'arraybuffer';
  let wsClosed = ws.readyState === WebSocket.CLOSED || ws.readyState === WebSocket.CLOSING;
  let drainTimer = null;
  let pendingWrite = null;

  const finishWrite = err => {
    clearTimeout(drainTimer);
    drainTimer = null;
    const cb = pendingWrite;
    pendingWrite = null;
    cb?.(err);
  };

  const duplex = new Duplex({
    allowHalfOpen: false,
    read() {},
    write(chunk, _encoding, callback) {
      if (wsClosed || ws.readyState !== WebSocket.OPEN) {
        return callback(new RelayError('closed', 'relay socket is closed'));
      }
      const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
      try {
        for (let offset = 0; offset < buf.length; offset += WS_MAX_FRAME) {
          const end = Math.min(offset + WS_MAX_FRAME, buf.length);
          ws.send(new Uint8Array(buf.buffer, buf.byteOffset + offset, end - offset));
        }
      } catch (failure) {
        return callback(failure);
      }
      if (ws.bufferedAmount <= WS_HIGH_WATER) return callback();
      pendingWrite = callback;
      const poll = () => {
        if (wsClosed || ws.readyState !== WebSocket.OPEN || duplex.destroyed) {
          return finishWrite(new RelayError('closed', 'relay socket closed while draining'));
        }
        if (ws.bufferedAmount <= WS_HIGH_WATER) return finishWrite();
        drainTimer = setTimeout(poll, 5);
        drainTimer.unref();
      };
      drainTimer = setTimeout(poll, 5);
      drainTimer.unref();
    },
    final(callback) {
      if (!wsClosed && ws.readyState === WebSocket.OPEN) safeClose(ws, 1000);
      callback();
    },
    destroy(error, callback) {
      finishWrite(error || new RelayError('closed', 'relay socket destroyed'));
      ws.removeEventListener('message', onMessage);
      ws.removeEventListener('close', onClose);
      ws.removeEventListener('error', onError);
      safeClose(ws, 1000);
      callback(error);
    },
  });

  const onMessage = event => {
    if (duplex.destroyed) return;
    let buf = null;
    if (event.data instanceof ArrayBuffer) buf = Buffer.from(event.data);
    else if (ArrayBuffer.isView(event.data)) buf = Buffer.from(event.data.buffer, event.data.byteOffset, event.data.byteLength);
    if (buf && buf.length > 0) duplex.push(buf);
  };

  const onClose = () => {
    wsClosed = true;
    finishWrite(new RelayError('closed', 'relay socket closed'));
    if (duplex.destroyed) return;
    duplex.push(null);
    if (duplex.readableLength === 0) duplex.destroy();
    else duplex.once('end', () => duplex.destroy());
  };

  const onError = () => {
    if (!duplex.destroyed) duplex.destroy(new RelayError('closed', 'relay socket error'));
  };

  ws.addEventListener('message', onMessage);
  ws.addEventListener('close', onClose);
  ws.addEventListener('error', onError);

  if (wsClosed) {
    duplex.push(null);
    duplex.destroy();
  }
  return duplex;
}

/**
 * Outbound host control WebSocket client: registers with X25519 challenge-response, maintains
 * heartbeat + exponential backoff reconnection, and auto-attaches incoming peer streams.
 */
export class RelayClient extends EventEmitter {
  #key;
  #publicKeyStr;
  #onStream;
  #backoff;
  #connectTimeoutMs;
  #attachTimeoutMs;
  #maxPending;
  #logger;
  #ws;
  #reconnectTimer;
  #connectTimer;
  #heartbeatTimer;
  #attaching = new Set();
  #stopped = true;
  #wait;
  status = 'off';
  lastError = null;
  iceServers = [];

  constructor({ url, token = null, key, onStream, backoff = {}, connectTimeoutMs = 10_000, attachTimeoutMs = 15_000, maxPending = 32, logger }) {
    super();
    this.url = normalizeRelayUrl(url);
    this.token = token || null;
    this.#key = key;
    this.#publicKeyStr = Buffer.from(key.publicKey).toString('base64url');
    this.keyHash = relayKeyHash(key.publicKey);
    this.#onStream = onStream;
    this.#backoff = { min: 1000, max: 60_000, ...backoff };
    this.#connectTimeoutMs = connectTimeoutMs;
    this.#attachTimeoutMs = attachTimeoutMs;
    this.#maxPending = maxPending;
    this.#logger = logger;
    this.#wait = this.#backoff.min;
  }

  start() {
    if (!this.#stopped) return;
    this.#stopped = false;
    this.#wait = this.#backoff.min;
    this.#connect();
  }

  stop() {
    if (this.#stopped && this.status === 'off') return;
    this.#stopped = true;
    clearTimeout(this.#reconnectTimer);
    clearTimeout(this.#connectTimer);
    clearInterval(this.#heartbeatTimer);
    this.#reconnectTimer = this.#connectTimer = this.#heartbeatTimer = undefined;
    const ws = this.#ws;
    this.#ws = undefined;
    if (ws) safeClose(ws, 1000);
    for (const entry of [...this.#attaching]) entry.abort();
    this.#attaching.clear();
    this.iceServers = [];
    this.#setStatus('off', null);
  }

  reconnectNow() {
    if (this.#stopped || this.#ws) return;
    clearTimeout(this.#reconnectTimer);
    this.#reconnectTimer = undefined;
    this.#wait = this.#backoff.min;
    this.#connect();
  }

  /** Waits briefly until relay settles to connected/error/off, or `timeoutMs` elapses. */
  waitConnected(timeoutMs = 3000) {
    if (this.status === 'connected') return Promise.resolve(true);
    if (this.status === 'off') return Promise.resolve(false);
    if (this.status === 'error' && !this.#ws) {
      this.reconnectNow();
      if (!this.#ws) return Promise.resolve(false);
    }
    return new Promise(resolve => {
      const done = () => {
        clearTimeout(timer);
        this.off('status', onStatus);
        resolve(this.status === 'connected');
      };
      const onStatus = () => {
        if (this.status === 'connected' || this.status === 'error' || this.status === 'off') done();
      };
      const timer = setTimeout(done, timeoutMs);
      timer.unref();
      this.on('status', onStatus);
    });
  }

  #setStatus(status, error) {
    if (this.status === status && this.lastError === error) return;
    this.status = status;
    this.lastError = error;
    this.emit('status', { status, error });
  }

  #connect() {
    if (this.#stopped) return;
    clearTimeout(this.#reconnectTimer);
    clearTimeout(this.#connectTimer);
    clearInterval(this.#heartbeatTimer);
    this.#reconnectTimer = this.#connectTimer = this.#heartbeatTimer = undefined;
    this.#setStatus('connecting', this.lastError);

    let ws;
    try {
      ws = new WebSocket(relayWsUrl(this.url, '/v1/host', { id: this.keyHash }));
    } catch (failure) {
      this.#setStatus('error', failure.message || 'invalid relay URL');
      this.#scheduleReconnect();
      return;
    }
    ws.binaryType = 'arraybuffer';
    this.#ws = ws;

    let phase = 'registering';
    let protocolError = null;
    let transportError = null;
    let lastHeard = Date.now();
    let pinged = false;

    const fail = code => {
      if (this.#ws !== ws) return;
      protocolError ??= code;
      safeClose(ws, 1000);
    };

    this.#connectTimer = setTimeout(() => fail('timeout'), this.#connectTimeoutMs);
    this.#connectTimer.unref();

    ws.addEventListener('open', () => {
      if (this.#ws !== ws || this.#stopped) return;
      const body = { type: 'register', v: 1, publicKey: this.#publicKeyStr };
      if (this.token) body.auth = this.token;
      try { ws.send(JSON.stringify(body)); } catch { fail('unreachable'); }
    });

    ws.addEventListener('message', event => {
      if (this.#ws !== ws || this.#stopped || typeof event.data !== 'string') return;
      let msg;
      try { msg = JSON.parse(event.data); } catch { return fail('protocol-error'); }
      if (!msg || typeof msg !== 'object') return fail('protocol-error');
      if (msg.type === 'error') {
        return fail(typeof msg.code === 'string' && msg.code ? msg.code : msg.message || 'relay-error');
      }
      if (phase === 'registering' && msg.type === 'challenge') {
        let proof;
        try {
          proof = computeRelayProof({
            privateKey: this.#key.privateKey,
            serverPublicKey: msg.serverPublicKey,
            nonce: msg.nonce,
            publicKey: this.#publicKeyStr,
          });
        } catch {
          return fail('auth-failed');
        }
        phase = 'proving';
        try { ws.send(JSON.stringify({ type: 'prove', proof })); } catch { fail('unreachable'); }
        return;
      }
      if (phase === 'proving' && msg.type === 'registered' && msg.v === 1) {
        clearTimeout(this.#connectTimer);
        this.#connectTimer = undefined;
        phase = 'registered';
        lastHeard = Date.now();
        this.#wait = this.#backoff.min;
        this.iceServers = normalizeIceServers(msg.iceServers);
        this.#setStatus('connected', null);
        const heartbeatMs = Number.isFinite(msg.heartbeatMs) && msg.heartbeatMs > 0 ? msg.heartbeatMs : DEFAULT_HEARTBEAT_MS;
        this.#heartbeatTimer = setInterval(() => {
          if (this.#ws !== ws || this.#stopped) return;
          const quiet = Date.now() - lastHeard;
          if (quiet >= heartbeatMs * 2.5) return fail('timeout');
          if (!pinged && quiet >= heartbeatMs * 1.5) {
            pinged = true;
            try { ws.send(JSON.stringify({ type: 'ping', t: Date.now() })); } catch { fail('unreachable'); }
          }
        }, Math.max(50, Math.min(heartbeatMs / 2, 5000)));
        this.#heartbeatTimer.unref();
        return;
      }
      if (phase !== 'registered') return fail('protocol-error');
      lastHeard = Date.now();
      pinged = false;
      if (msg.type === 'ping') {
        try { ws.send(JSON.stringify({ type: 'pong', t: msg.t })); } catch { fail('unreachable'); }
      } else if (msg.type === 'incoming') {
        this.#attach(msg.streamId, msg.ticket);
      }
    });

    ws.addEventListener('error', () => {
      if (this.#ws !== ws || this.#stopped) return;
      transportError ??= 'unreachable';
    });

    ws.addEventListener('close', event => {
      if (this.#ws !== ws) return;
      this.#ws = undefined;
      clearTimeout(this.#connectTimer);
      clearInterval(this.#heartbeatTimer);
      this.#connectTimer = this.#heartbeatTimer = undefined;
      if (this.#stopped) return;
      const reason = protocolError ?? closeCodeToError(event.code) ?? transportError ?? 'disconnected';
      this.#logger?.debug?.(`relay disconnected (${reason})`);
      this.#setStatus('error', reason);
      this.#scheduleReconnect();
    });
  }

  #scheduleReconnect() {
    if (this.#stopped) return;
    clearTimeout(this.#reconnectTimer);
    const delay = this.#wait;
    this.#wait = Math.min(this.#wait * 2, this.#backoff.max);
    this.#reconnectTimer = setTimeout(() => {
      this.#reconnectTimer = undefined;
      this.#connect();
    }, delay);
    this.#reconnectTimer.unref();
  }

  #attach(streamId, ticket) {
    if (this.#stopped || typeof streamId !== 'string' || !streamId || typeof ticket !== 'string' || !ticket) return;
    if (this.#attaching.size >= this.#maxPending) return;

    let ws;
    try {
      ws = new WebSocket(relayWsUrl(this.url, '/v1/attach', { id: this.keyHash }));
    } catch { return; }
    ws.binaryType = 'arraybuffer';

    let settled = false;
    const cleanup = () => {
      clearTimeout(timer);
      ws.removeEventListener('open', onOpen);
      ws.removeEventListener('message', onMessage);
      ws.removeEventListener('error', onFail);
      ws.removeEventListener('close', onFail);
      this.#attaching.delete(entry);
    };
    const abort = () => {
      if (settled) return;
      settled = true;
      cleanup();
      safeClose(ws, 1000);
    };
    const entry = { abort };
    this.#attaching.add(entry);

    const timer = setTimeout(abort, this.#attachTimeoutMs);
    timer.unref();

    const onOpen = () => {
      if (settled || this.#stopped) return abort();
      try { ws.send(JSON.stringify({ type: 'attach', v: 1, streamId, ticket })); } catch { abort(); }
    };
    const onMessage = event => {
      if (settled || this.#stopped || typeof event.data !== 'string') return abort();
      let msg;
      try { msg = JSON.parse(event.data); } catch { return abort(); }
      if (msg?.type !== 'ready' || msg.streamId !== streamId) return abort();
      settled = true;
      cleanup();
      const iceServers = normalizeIceServers(msg.iceServers);
      const duplex = wsToDuplex(ws);
      duplex.iceServers = iceServers;
      this.#onStream?.(duplex, { streamId, iceServers });
      if (this.listenerCount('stream') > 0) this.emit('stream', duplex, { streamId, iceServers });
    };
    const onFail = () => abort();

    ws.addEventListener('open', onOpen);
    ws.addEventListener('message', onMessage);
    ws.addEventListener('error', onFail);
    ws.addEventListener('close', onFail);
  }
}

/**
 * Dials a host through a `dsh-go-relay/1` server and returns a ready Node `Duplex`
 * carrying raw binary frames for the Noise IK handshake.
 */
export function dialRelay({ relayUrl, targetPublicKey, auth, timeoutMs = 15_000 }) {
  const canonical = normalizeRelayUrl(relayUrl);
  const target = relayKeyHash(targetPublicKey);
  return new Promise((resolve, reject) => {
    let ws;
    try {
      ws = new WebSocket(relayWsUrl(canonical, '/v1/dial', { id: target }));
    } catch (failure) {
      return reject(new RelayError('bad-relay', failure.message || 'invalid relay URL'));
    }
    ws.binaryType = 'arraybuffer';

    let settled = false;
    let protocolError = null;
    const cleanup = () => {
      clearTimeout(timer);
      ws.removeEventListener('open', onOpen);
      ws.removeEventListener('message', onMessage);
      ws.removeEventListener('error', onError);
      ws.removeEventListener('close', onClose);
    };
    const fail = error => {
      if (settled) return;
      settled = true;
      cleanup();
      safeClose(ws, 1000);
      reject(error);
    };

    const timer = setTimeout(() => fail(new RelayError('timeout', 'relay dial timed out')), timeoutMs);
    timer.unref();

    const onOpen = () => {
      if (settled) return;
      const body = { type: 'dial', v: 1, target };
      if (auth) body.auth = auth;
      try { ws.send(JSON.stringify(body)); } catch { fail(new RelayError('unreachable', 'failed to send relay dial')); }
    };

    const onMessage = event => {
      if (settled) return;
      if (typeof event.data !== 'string') return fail(new RelayError('protocol-error', 'unexpected binary frame before ready'));
      let msg;
      try { msg = JSON.parse(event.data); } catch { return fail(new RelayError('protocol-error', 'invalid relay message')); }
      if (msg?.type === 'ready') {
        settled = true;
        cleanup();
        const duplex = wsToDuplex(ws);
        duplex.iceServers = normalizeIceServers(msg.iceServers);
        return resolve(duplex);
      }
      if (msg?.type === 'error') {
        const rawCode = typeof msg.code === 'string' ? msg.code : '';
        const code = mapRelayDialErrorCode(rawCode);
        const message = typeof msg.message === 'string' && msg.message ? msg.message : (rawCode || code);
        protocolError = new RelayError(code, message);
        return fail(protocolError);
      }
      fail(new RelayError('protocol-error', 'unexpected relay message'));
    };

    const onError = () => {
      if (!settled && !protocolError) fail(new RelayError('unreachable', 'could not connect to relay'));
    };

    const onClose = event => {
      if (settled) return;
      const closeErr = closeCodeToError(event.code);
      const code = protocolError?.code ?? (closeErr ? mapRelayDialErrorCode(closeErr) : 'unreachable');
      fail(protocolError ?? new RelayError(code, event.reason || code));
    };

    ws.addEventListener('open', onOpen);
    ws.addEventListener('message', onMessage);
    ws.addEventListener('error', onError);
    ws.addEventListener('close', onClose);
  });
}
