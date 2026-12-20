// ds-harness-remote v1 Host tunnel: keeps a Control WS online, accepts clients over
// relay / relay.attach / WebRTC DataChannel ("dsh" + RTCH), runs Noise IK responder with
// strict ordered counter replay protection, and routes harness.transport.describe,
// harness.remote.call, harness.remote.stream.{open,close}, and local DSH proxy.
import { timingSafeEqual } from 'node:crypto';
import { EventEmitter } from 'node:events';
import { request as httpRequest } from 'node:http';
import { homedir } from 'node:os';
import { agentFailure, agentString, createAgentCommands, runAgentCommand } from '../agents/commands.js';
import { AgentError } from '../agents/hub.js';
import { readAgentImage } from '../agents/image-bytes.js';
import { takeFrames, watchFrames } from '../agents/link.js';
import { watchAgent } from '../agents/watch.js';
import { NoiseSession } from '../gateway/noise.js';
import { RtcChunkCodec } from '../gateway/p2p.js';
import { defaultStunIceServers, hasRtcFactory, mergeIceServers, resolveRtcFactory } from '../gateway/rtc.js';
import {
  acceptNegotiatedCapabilities, classifyControlClose, createControlFrame, createNoisePrologue,
  createRemoteMessage, decodeControlFrame, decodeRelayDataFrame, decodeRemoteMessage, DshfCodec,
  encodeControlFrame, encodeRelayDataFrame, encodeRemoteMessage, fromBase64Url, IDENTITY_KEY_RE,
  LARGE_SECURE_MESSAGE_BYTES, MAX_CONTROL_FRAME_BYTES, MAX_RELAY_FRAME_BYTES, MAX_SECURE_MESSAGE_BYTES,
  ProtocolError, remoteClientVersion, toBase64Url, uuidV7,
} from './protocol.js';
import { controlSocketUrl, RemoteApiError } from './server-api.js';

const REMOTE_DATA_CHANNEL_LABEL = 'dsh';
const MAX_STREAMS_PER_CONN = 32;
const TERMINAL_HOST_CLOSE_CODES = new Set([
  'DEVICE_REVOKED', 'AUTH_REQUIRED', 'ACCOUNT_AUTH_REQUIRED',
  'CONNECTION_REPLACED', 'UNSUPPORTED_VERSION', 'CAPABILITY_NOT_SUPPORTED',
  'DEVICE_OWNERSHIP_REQUIRED', 'FORBIDDEN', 'PERMISSION_DENIED',
]);
const ENDPOINT_SEGMENT_RE = /^[A-Za-z0-9_$.-]+$/;

function isValidRemoteEndpoint(endpoint) {
  if (typeof endpoint !== 'string' || !endpoint) return false;
  const segments = endpoint.split('/');
  return segments.length > 0 && segments.every(s => s.length > 0 && s !== '.' && s !== '..' && ENDPOINT_SEGMENT_RE.test(s));
}

/** Feeds a neighbouring computer may read over Hive (matches gateway.js). */
export function allowedFeed(name) {
  if (typeof name !== 'string') return false;
  const own = name.slice(name.indexOf('/') + 1);
  return own === 'hive' || own === 'talk' || own.startsWith('t/') || own.startsWith('to/');
}

function asBuffer(data) {
  if (Buffer.isBuffer(data)) return data;
  if (data instanceof ArrayBuffer) return Buffer.from(data);
  if (ArrayBuffer.isView(data)) return Buffer.from(data.buffer, data.byteOffset, data.byteLength);
  if (typeof data === 'string') return Buffer.from(data, 'utf8');
  return Buffer.alloc(0);
}

function listenEvent(target, event, handler) {
  if (!target) return () => {};
  if (typeof target.addEventListener === 'function') {
    target.addEventListener(event, handler);
    return () => target.removeEventListener(event, handler);
  }
  const prop = `on${event}`;
  target[prop] = handler;
  return () => { if (target[prop] === handler) target[prop] = null; };
}

function safeCloseWs(ws, code = 1000, reason = '') {
  if (!ws) return;
  try {
    if (ws.readyState === WebSocket.OPEN || ws.readyState === WebSocket.CONNECTING) {
      if (reason) ws.close(code, reason);
      else ws.close(code);
    }
  } catch { /* already closing */ }
}

function safeCloseDc(dc) {
  if (!dc) return;
  try { if (dc.readyState !== 'closed') dc.close(); } catch { /* ignore */ }
}

function safeClosePc(pc) {
  if (!pc) return;
  try {
    const res = pc.close();
    if (res && typeof res.catch === 'function') res.catch(() => {});
  } catch { /* ignore */ }
}

function serializeCandidate(cand) {
  if (!cand || typeof cand.candidate !== 'string' || !cand.candidate) return null;
  const out = { candidate: cand.candidate };
  if (cand.sdpMid !== undefined) out.sdpMid = cand.sdpMid;
  if (Number.isInteger(cand.sdpMLineIndex)) out.sdpMLineIndex = cand.sdpMLineIndex;
  return out;
}

/** Exchanges `dsh web` launch token for its loopback `dsh-auth-*` session cookie. */
function loginLocalDsh(port, token) {
  return new Promise((resolve, reject) => {
    const req = httpRequest({
      host: '127.0.0.1',
      port,
      path: `/?token=${encodeURIComponent(token)}`,
      method: 'GET',
      agent: false,
      timeout: 5000,
    }, res => {
      const cookies = [].concat(res.headers['set-cookie'] ?? []);
      const hit = cookies.find(c => c.startsWith('dsh-auth-'));
      res.resume();
      if ((res.statusCode === 303 || res.statusCode === 302) && hit) {
        resolve(hit.split(';', 1)[0]);
      } else {
        reject(new Error(`DSH login failed (HTTP ${res.statusCode})`));
      }
    });
    req.on('timeout', () => { req.destroy(new Error('DSH login timed out')); });
    req.on('error', reject);
    req.end();
  });
}

function postLocalDsh(port, cookie, endpoint, payload, timeoutMs = 60_000) {
  return new Promise((resolve, reject) => {
    const body = Buffer.from(JSON.stringify(payload), 'utf8');
    const req = httpRequest({
      host: '127.0.0.1',
      port,
      path: `/api/${endpoint}`,
      method: 'POST',
      headers: {
        cookie,
        'content-type': 'application/json',
        'content-length': body.length,
      },
      agent: false,
      timeout: timeoutMs,
    }, res => {
      const chunks = [];
      res.on('data', c => chunks.push(c));
      res.on('end', () => {
        const text = Buffer.concat(chunks).toString('utf8');
        resolve({ status: res.statusCode ?? 500, text });
      });
    });
    req.on('timeout', () => { req.destroy(new Error('DSH RPC timed out')); });
    req.on('error', reject);
    req.end(body);
  });
}

export class HostTunnel extends EventEmitter {
  #api;
  #deviceId;
  #key;
  #getAccessToken;
  #hub;
  #gateway;
  #dsh;
  #version;
  #rtcFactory;
  #env;
  #logger;
  #backoff;
  #ws;
  #gatewayUrl = null;
  #limits = { maxControlFrameBytes: MAX_CONTROL_FRAME_BYTES, maxRelayFrameBytes: MAX_RELAY_FRAME_BYTES };
  #negotiated = [];
  #webrtcEnabled = false;
  #heartbeatMs = 25_000;
  #helloTimeoutMs;
  #lastHeard = 0;
  #helloTimer;
  #watchdog;
  #reconnectTimer;
  #wait;
  #stopped = true;
  #authRetry = false;
  #connections = new Map(); // connectionId -> conn
  #dshCookie = null; // { port, token, cookie }
  #clientSeq = 0;
  status = 'off';
  lastError = null;

  constructor({
    api, deviceId, key, getAccessToken, hub, gateway, dsh, version,
    rtcFactory, env = process.env, backoff = {}, helloTimeoutMs = 15_000, logger,
  }) {
    super();
    this.#api = api;
    this.#deviceId = deviceId;
    this.#key = key;
    this.#getAccessToken = getAccessToken;
    this.#hub = hub;
    this.#gateway = gateway;
    this.#dsh = dsh;
    this.#version = remoteClientVersion(version);
    this.#rtcFactory = rtcFactory;
    this.#env = env;
    this.#logger = logger;
    this.#helloTimeoutMs = helloTimeoutMs;
    this.#backoff = { min: 500, max: 30_000, ...backoff };
    this.#wait = this.#backoff.min;
  }

  start() {
    if (!this.#stopped) return;
    this.#stopped = false;
    this.#wait = this.#backoff.min;
    this.#authRetry = false;
    void this.#connect(false);
  }

  stop() {
    this.#stopped = true;
    clearTimeout(this.#reconnectTimer);
    clearTimeout(this.#helloTimer);
    clearInterval(this.#watchdog);
    this.#reconnectTimer = this.#helloTimer = this.#watchdog = undefined;
    const ws = this.#ws;
    this.#ws = undefined;
    safeCloseWs(ws, 1000);
    this.#closeAllConnections();
    this.#setStatus('off', null);
  }

  #setStatus(status, error) {
    if (this.status === status && this.lastError === error) return;
    this.status = status;
    this.lastError = error;
    this.emit('status', { status, error });
  }

  #webrtcAvailable() {
    return hasRtcFactory({ rtcFactory: this.#rtcFactory, env: this.#env });
  }

  async #connect(forceRefresh) {
    if (this.#stopped) return;
    clearTimeout(this.#reconnectTimer);
    clearTimeout(this.#helloTimer);
    this.#reconnectTimer = this.#helloTimer = undefined;
    this.#setStatus('connecting', this.lastError);

    let accessToken;
    try {
      accessToken = await this.#getAccessToken(forceRefresh);
    } catch (err) {
      if (this.#stopped) return;
      const code = err?.code || 'AUTH_REQUIRED';
      if (TERMINAL_HOST_CLOSE_CODES.has(code) || err?.retryable === false) {
        this.#stopped = true;
        this.#setStatus('error', code);
        this.emit('terminal', { code, message: err?.message || code });
        return;
      }
      this.#setStatus('error', err?.message || code);
      this.#scheduleReconnect();
      return;
    }
    if (this.#stopped) return;

    let dshVersion = null;
    try {
      const ep = await this.#dsh?.endpoint?.();
      if (ep) dshVersion = (await this.#dsh.status())?.version ?? null;
    } catch { /* best-effort */ }
    if (this.#stopped) return;

    const offered = [
      'transport.relay',
      'transport.relay.attach',
      ...(this.#webrtcAvailable() ? ['transport.lan', 'transport.p2p', 'transport.turn'] : []),
    ];

    let gatewayUrl = this.#api.serverUrl;
    try {
      gatewayUrl = await this.#api.discoverHostGateway(accessToken, this.#deviceId);
    } catch { /* fall back to control plane; hello enforces auth */ }
    if (this.#stopped) return;
    this.#gatewayUrl = gatewayUrl;

    let ws;
    try {
      ws = new WebSocket(controlSocketUrl(gatewayUrl));
    } catch (err) {
      this.#setStatus('error', err?.message || 'CONNECTION_FAILED');
      this.#scheduleReconnect();
      return;
    }
    this.#ws = ws;
    this.#limits = { maxControlFrameBytes: MAX_CONTROL_FRAME_BYTES, maxRelayFrameBytes: MAX_RELAY_FRAME_BYTES };
    let acked = false;
    let closeErrorCode = null;
    let shouldRefresh = false;

    // Bound hello.ack so a silent or half-open Remote server cannot pin HostTunnel in 'connecting'.
    this.#helloTimer = setTimeout(() => {
      if (this.#ws !== ws || this.#stopped || acked) return;
      this.#helloTimer = undefined;
      this.#ws = undefined;
      clearInterval(this.#watchdog);
      this.#watchdog = undefined;
      safeCloseWs(ws, 4009, 'hello timeout');
      this.#closeAllConnections();
      this.#setStatus('error', 'CONNECTION_FAILED');
      this.#scheduleReconnect();
    }, this.#helloTimeoutMs);
    this.#helloTimer.unref?.();

    ws.addEventListener('open', () => {
      if (this.#ws !== ws || this.#stopped) return;
      try {
        this.#sendControl('hello', {
          role: 'host',
          deviceId: this.#deviceId,
          accessToken,
          protocols: [1],
          capabilities: offered,
          ...(this.#version ? { clientVersion: this.#version } : {}),
          ...(dshVersion ? { harnessVersion: dshVersion } : {}),
        });
      } catch (err) {
        closeErrorCode = err?.code || 'CONNECTION_FAILED';
        safeCloseWs(ws, 1000);
      }
    });

    ws.addEventListener('message', event => {
      if (this.#ws !== ws || this.#stopped) return;
      if (typeof event.data !== 'string') {
        closeErrorCode = 'PROTOCOL_MISMATCH';
        safeCloseWs(ws, 1002);
        return;
      }
      let frame;
      try {
        frame = decodeControlFrame(event.data, this.#limits);
      } catch (err) {
        closeErrorCode = err?.code || 'PROTOCOL_MISMATCH';
        safeCloseWs(ws, 1002);
        return;
      }
      this.#lastHeard = Date.now();
      if (!acked) {
        if (frame.type === 'error') {
          const code = frame.payload.code;
          closeErrorCode = code;
          if ((code === 'TOKEN_EXPIRED' || code === 'AUTH_INVALID') && !this.#authRetry) {
            shouldRefresh = true;
          }
          safeCloseWs(ws, 1000);
          return;
        }
        if (frame.type !== 'hello.ack') {
          closeErrorCode = 'INVALID_MESSAGE';
          safeCloseWs(ws, 1002);
          return;
        }
        try {
          this.#negotiated = acceptNegotiatedCapabilities(offered, frame.payload.capabilities);
        } catch (err) {
          closeErrorCode = err?.code || 'CAPABILITY_NOT_SUPPORTED';
          safeCloseWs(ws, 1002);
          return;
        }
        this.#limits = {
          maxControlFrameBytes: frame.payload.maxControlFrameBytes,
          maxRelayFrameBytes: frame.payload.maxRelayFrameBytes,
        };
        this.#heartbeatMs = frame.payload.heartbeatIntervalMs;
        this.#webrtcEnabled = frame.payload.webrtcEnabled !== false
          && this.#negotiated.some(c => c === 'transport.lan' || c === 'transport.p2p' || c === 'transport.turn');
        acked = true;
        clearTimeout(this.#helloTimer);
        this.#helloTimer = undefined;
        this.#authRetry = false;
        this.#wait = this.#backoff.min;
        this.#setStatus('connected', null);
        this.#startWatchdog(ws);
        return;
      }
      void this.#onControlFrame(frame).catch(err => {
        this.#logger?.debug?.(`remote host frame error: ${err?.message ?? err}`);
      });
    });

    ws.addEventListener('error', () => {
      if (this.#ws !== ws || this.#stopped) return;
      closeErrorCode ??= 'CONNECTION_FAILED';
    });

    ws.addEventListener('close', event => {
      if (this.#ws !== ws) return;
      this.#ws = undefined;
      clearTimeout(this.#helloTimer);
      clearInterval(this.#watchdog);
      this.#helloTimer = this.#watchdog = undefined;
      this.#closeAllConnections();
      if (this.#stopped) return;

      const reason = String(event.reason ?? '').trim();
      const code = closeErrorCode
        ?? (event.code === 4004 ? 'DEVICE_REVOKED'
          : (event.code === 4001 && ['AUTH_INVALID', 'TOKEN_EXPIRED', 'DEVICE_REVOKED'].includes(reason)) ? reason
          : event.code === 4002 ? 'AUTH_INVALID'
          : classifyControlClose(event.code, reason).replaced ? 'CONNECTION_REPLACED'
          : 'CONNECTION_FAILED');

      if (TERMINAL_HOST_CLOSE_CODES.has(code)) {
        this.#stopped = true;
        this.#setStatus('error', code);
        this.emit('terminal', { code, message: code });
        return;
      }
      if ((shouldRefresh || code === 'TOKEN_EXPIRED' || code === 'AUTH_INVALID') && !this.#authRetry) {
        this.#authRetry = true;
        this.#setStatus('connecting', null);
        void this.#connect(true);
        return;
      }
      if (code === 'TOKEN_EXPIRED' || code === 'AUTH_INVALID') {
        this.#stopped = true;
        this.#setStatus('error', code);
        this.emit('terminal', { code, message: code });
        return;
      }
      this.#setStatus('error', code);
      this.#scheduleReconnect();
    });
  }

  #startWatchdog(ws) {
    clearInterval(this.#watchdog);
    const timeoutMs = Math.max(15_000, this.#heartbeatMs * 3);
    this.#watchdog = setInterval(() => {
      if (this.#ws !== ws || this.#stopped) return;
      if (Date.now() - this.#lastHeard >= timeoutMs) {
        safeCloseWs(ws, 4009, 'heartbeat timeout');
      }
    }, Math.max(1000, Math.min(this.#heartbeatMs, 15_000)));
    this.#watchdog.unref?.();
  }

  #scheduleReconnect() {
    if (this.#stopped) return;
    clearTimeout(this.#reconnectTimer);
    const delay = this.#wait;
    this.#wait = Math.min(this.#wait * 2, this.#backoff.max);
    this.#reconnectTimer = setTimeout(() => {
      this.#reconnectTimer = undefined;
      void this.#connect(false);
    }, delay);
    this.#reconnectTimer.unref?.();
  }

  #sendControl(type, payload) {
    const ws = this.#ws;
    if (!ws || ws.readyState !== WebSocket.OPEN) throw new Error('Control WS is not open');
    ws.send(encodeControlFrame(createControlFrame(type, payload), this.#limits));
  }

  // ── Incoming Control frames ───────────────────────────────────────────────

  async #onControlFrame(frame) {
    const p = frame.payload;
    switch (frame.type) {
      case 'ping':
        this.#sendControl('pong', { nonce: p.nonce });
        return;
      case 'pong':
        return;
      case 'connect.incoming':
        await this.#handleIncoming(p);
        return;
      case 'signal.offer':
        await this.#handleOffer(p);
        return;
      case 'signal.ice':
        this.#handleIce(p);
        return;
      case 'transport.selected':
        await this.#handleTransportSelected(p);
        return;
      case 'secure.handshake':
        this.#handleHandshake(p);
        return;
      case 'relay': {
        const conn = this.#connections.get(p.connectionId);
        if (!conn || conn.dataSocket || conn.viaRtc) return;
        this.#handleCiphertext(conn, fromBase64Url(p.ciphertext), p.counter);
        return;
      }
      case 'error': {
        if (p.connectionId) {
          this.#closeConnection(p.connectionId, 'peer-disconnected');
          return;
        }
        if (TERMINAL_HOST_CLOSE_CODES.has(p.code)) {
          this.#stopped = true;
          safeCloseWs(this.#ws, 1000);
          this.#setStatus('error', p.code);
          this.emit('terminal', { code: p.code, message: p.message });
        }
        return;
      }
      default:
        return;
    }
  }

  async #handleIncoming(p) {
    const { connectionId, clientDeviceId, clientIdentityKey } = p;
    if (p.authorization !== 'account' || !IDENTITY_KEY_RE.test(clientIdentityKey)) {
      this.#sendControl('connect.rejected', { connectionId, code: 'CONNECTION_REJECTED', message: 'Invalid client.' });
      return;
    }
    // Verify client descriptor against the Server when available.
    try {
      let token = await this.#getAccessToken(false);
      let desc;
      try {
        desc = await this.#api.getDeviceDescriptor(token, clientDeviceId);
      } catch (err) {
        if (err instanceof RemoteApiError && err.status !== 403 && err.isAuthFailure) {
          token = await this.#getAccessToken(true);
          desc = await this.#api.getDeviceDescriptor(token, clientDeviceId);
        } else {
          throw err;
        }
      }
      if (desc.role !== 'client' || desc.identityKey !== clientIdentityKey) {
        this.#sendControl('connect.rejected', {
          connectionId, code: 'PEER_IDENTITY_MISMATCH', message: 'Client identity key mismatch.',
        });
        return;
      }
    } catch (err) {
      if (err instanceof RemoteApiError && (err.code === 'DEVICE_NOT_FOUND' || err.code === 'MEMBERSHIP_REQUIRED' || err.code === 'FORBIDDEN')) {
        this.#sendControl('connect.rejected', { connectionId, code: err.code, message: err.message });
        return;
      }
      // Transient lookup error: reject cleanly so client retries.
      this.#sendControl('connect.rejected', { connectionId, code: 'CONNECTION_REJECTED', message: err?.message || 'Verification failed.' });
      return;
    }

    if (this.#stopped || !this.#ws) return;
    this.#closeConnection(connectionId, 'replaced');

    const noise = new NoiseSession({
      initiator: false,
      privateKey: this.#key.privateKey,
      prologue: createNoisePrologue(connectionId, this.#deviceId, clientDeviceId),
    });
    const conn = {
      connectionId,
      clientDeviceId,
      expectedClientKey: fromBase64Url(clientIdentityKey),
      noise,
      dshfIn: new DshfCodec(),
      dshfOut: new DshfCodec(),
      rtcIn: new RtcChunkCodec(),
      rtcOut: new RtcChunkCodec(),
      assignment: p.relayEndpoint && p.relayTicket
        ? { endpoint: p.relayEndpoint, ticket: p.relayTicket, epoch: p.relayEpoch ?? null }
        : null,
      dataSocket: null,
      dataReady: false,
      rtcPc: null,
      rtcDc: null,
      rtcUnsubs: [],
      rtcRemoteSet: false,
      rtcAnswerSent: false,
      rtcRemoteIce: [],
      rtcLocalIce: [],
      rtcEarlyMessages: [],
      viaRtc: false,
      pendingRtcSelect: false,
      selected: false,
      selectedTransport: null,
      pendingHandshake: null,
      secureReady: false,
      sendChain: Promise.resolve(),
      streams: new Map(), // streamId -> { abort, close? }
      hiveReplies: new Map(), // nodeId -> fn(frame) for hiveOnly links
      dshMux: null,
      abort: new AbortController(),
      closed: false,
    };
    this.#connections.set(connectionId, conn);
    this.#sendControl('connect.accepted', { connectionId });
  }

  // ── WebRTC Answering ──────────────────────────────────────────────────────

  async #handleOffer(p) {
    const conn = this.#connections.get(p.connectionId);
    if (!conn || conn.closed || !this.#webrtcEnabled || conn.rtcPc || conn.selected) return;
    const factory = await resolveRtcFactory({ rtcFactory: this.#rtcFactory, env: this.#env });
    if (!factory || conn.closed || conn.selected) return;

    let turnServers = [];
    try {
      const token = await this.#getAccessToken(false);
      turnServers = await this.#api.getTurnCredentials(token, conn.connectionId, { gateway: this.#gatewayUrl });
    } catch { /* host/STUN candidates still work */ }
    if (conn.closed || conn.selected) return;

    const iceServers = mergeIceServers(turnServers, defaultStunIceServers(this.#env));
    let pc;
    try {
      pc = await factory({ iceServers });
    } catch {
      return;
    }
    if (conn.closed || conn.selected) { safeClosePc(pc); return; }
    conn.rtcPc = pc;

    const flushLocalIce = () => {
      while (conn.rtcLocalIce.length && !conn.closed && !conn.selected) {
        const candidate = conn.rtcLocalIce.shift();
        try {
          this.#sendControl('signal.ice', {
            connectionId: conn.connectionId,
            targetDeviceId: conn.clientDeviceId,
            candidate,
          });
        } catch { break; }
      }
    };

    const attachDc = dc => {
      try { if ('binaryType' in dc) dc.binaryType = 'arraybuffer'; } catch { /* ignore */ }
      conn.rtcDc = dc;
      const onOpen = () => {
        if (conn.closed || conn.rtcDc !== dc) return;
        try {
          this.#sendControl('transport.selected', {
            connectionId: conn.connectionId,
            targetDeviceId: conn.clientDeviceId,
            transport: 'p2p',
          });
        } catch { /* ignore */ }
      };
      const onMsg = ev => {
        if (conn.closed || conn.rtcDc !== dc) return;
        const raw = asBuffer(ev?.data ?? ev);
        if (!conn.viaRtc) { conn.rtcEarlyMessages.push(raw); return; }
        this.#handleRtcRaw(conn, raw);
      };
      const onClose = () => {
        if (conn.viaRtc) this.#closeConnection(conn.connectionId, 'peer-disconnected');
      };
      conn.rtcUnsubs.push(
        listenEvent(dc, 'open', onOpen),
        listenEvent(dc, 'message', onMsg),
        listenEvent(dc, 'close', onClose),
        listenEvent(dc, 'error', onClose),
      );
      if (dc.readyState === 'open') onOpen();
      if (conn.pendingRtcSelect) {
        conn.pendingRtcSelect = false;
        conn.viaRtc = true;
        conn.selected = true;
        const pending = conn.pendingHandshake;
        conn.pendingHandshake = null;
        if (pending) this.#completeHandshake(conn, pending);
        if (conn.rtcEarlyMessages.length) {
          for (const raw of conn.rtcEarlyMessages.splice(0)) this.#handleRtcRaw(conn, raw);
        }
      }
    };

    conn.rtcUnsubs.push(
      listenEvent(pc, 'icecandidate', ev => {
        if (conn.closed || conn.selected) return;
        const payload = serializeCandidate(ev?.candidate ?? ev);
        if (!payload) return;
        if (conn.rtcAnswerSent) {
          try {
            this.#sendControl('signal.ice', {
              connectionId: conn.connectionId,
              targetDeviceId: conn.clientDeviceId,
              candidate: payload,
            });
          } catch { /* ignore */ }
        } else {
          conn.rtcLocalIce.push(payload);
        }
      }),
      listenEvent(pc, 'datachannel', ev => {
        if (conn.closed || conn.rtcDc) return;
        const dc = ev?.channel ?? ev;
        if (!dc || dc.label !== REMOTE_DATA_CHANNEL_LABEL) { safeCloseDc(dc); return; }
        attachDc(dc);
      }),
      listenEvent(pc, 'connectionstatechange', () => {
        if (conn.viaRtc && (pc.connectionState === 'failed' || pc.connectionState === 'closed')) {
          this.#closeConnection(conn.connectionId, 'peer-disconnected');
        }
      }),
      listenEvent(pc, 'iceconnectionstatechange', () => {
        if (conn.viaRtc && (pc.iceConnectionState === 'failed' || pc.iceConnectionState === 'closed')) {
          this.#closeConnection(conn.connectionId, 'peer-disconnected');
        }
      }),
    );

    try {
      await pc.setRemoteDescription({ type: 'offer', sdp: p.sdp });
      if (conn.closed) return;
      conn.rtcRemoteSet = true;
      for (const cand of conn.rtcRemoteIce.splice(0)) {
        Promise.resolve(pc.addIceCandidate(cand)).catch(() => {});
      }
      const answer = await pc.createAnswer();
      if (conn.closed) return;
      await pc.setLocalDescription(answer);
      if (conn.closed) return;
      this.#sendControl('signal.answer', {
        connectionId: conn.connectionId,
        targetDeviceId: conn.clientDeviceId,
        sdp: answer.sdp,
      });
      conn.rtcAnswerSent = true;
      flushLocalIce();
    } catch {
      this.#cleanupRtc(conn);
    }
  }

  #handleIce(p) {
    const conn = this.#connections.get(p.connectionId);
    if (!conn || conn.closed || !p.candidate?.candidate) return;
    const init = {
      candidate: p.candidate.candidate,
      ...(p.candidate.sdpMid != null ? { sdpMid: p.candidate.sdpMid } : {}),
      ...(Number.isInteger(p.candidate.sdpMLineIndex) ? { sdpMLineIndex: p.candidate.sdpMLineIndex } : {}),
    };
    if (conn.rtcPc && conn.rtcRemoteSet) {
      Promise.resolve(conn.rtcPc.addIceCandidate(init)).catch(() => {});
    } else {
      conn.rtcRemoteIce.push(init);
    }
  }

  #handleRtcRaw(conn, raw) {
    if (conn.closed) return;
    let ciphertext;
    try { ciphertext = conn.rtcIn.decode(raw); }
    catch { return this.#closeConnection(conn.connectionId, 'peer-disconnected'); }
    if (!ciphertext) return;
    this.#handleCiphertext(conn, ciphertext, null);
  }

  #cleanupRtc(conn) {
    for (const unsub of conn.rtcUnsubs.splice(0)) unsub();
    safeCloseDc(conn.rtcDc);
    safeClosePc(conn.rtcPc);
    conn.rtcDc = null;
    conn.rtcPc = null;
    conn.viaRtc = false;
  }

  // ── Transport Selection & Relay Data Attach ───────────────────────────────

  async #handleTransportSelected(p) {
    const conn = this.#connections.get(p.connectionId);
    if (!conn || conn.closed || conn.selected) return;
    conn.selectedTransport = p.transport;
    if (p.transport === 'relay') {
      this.#cleanupRtc(conn);
      if (conn.assignment) {
        try { await this.#attachRelayData(conn); }
        catch {
          this.#closeConnection(conn.connectionId, 'peer-disconnected');
          return;
        }
      }
    } else if (conn.rtcDc) {
      conn.viaRtc = true;
    } else if (conn.rtcPc) {
      conn.pendingRtcSelect = true;
      return;
    } else {
      this.#closeConnection(conn.connectionId, 'peer-disconnected');
      return;
    }
    if (conn.closed) return;
    conn.selected = true;
    const pending = conn.pendingHandshake;
    conn.pendingHandshake = null;
    if (pending) this.#completeHandshake(conn, pending);
    if (conn.viaRtc && conn.rtcEarlyMessages.length) {
      for (const raw of conn.rtcEarlyMessages.splice(0)) this.#handleRtcRaw(conn, raw);
    }
  }

  #attachRelayData(conn) {
    const { endpoint, ticket, epoch } = conn.assignment;
    return new Promise((resolve, reject) => {
      let ws;
      try { ws = new WebSocket(endpoint); }
      catch (err) { return reject(err); }
      conn.dataSocket = ws;
      let settled = false;
      const timer = setTimeout(() => {
        if (settled) return;
        settled = true;
        safeCloseWs(ws, 1000);
        reject(new Error('Relay data attach timed out.'));
      }, 10_000);
      timer.unref?.();

      const finishErr = err => {
        clearTimeout(timer);
        if (!settled) { settled = true; reject(err); }
        this.#closeConnection(conn.connectionId, 'peer-disconnected');
      };

      ws.addEventListener('open', () => {
        if (conn.closed || conn.dataSocket !== ws) return safeCloseWs(ws, 1000);
        try {
          ws.send(encodeRelayDataFrame(createControlFrame('relay.attach', {
            connectionId: conn.connectionId,
            deviceId: this.#deviceId,
            peerDeviceId: conn.clientDeviceId,
            ticket,
          }), this.#limits));
        } catch (err) {
          finishErr(err);
        }
      });

      ws.addEventListener('message', event => {
        if (conn.closed || conn.dataSocket !== ws) return;
        if (typeof event.data !== 'string') return finishErr(new ProtocolError('Relay data must be text JSON.'));
        let frame;
        try { frame = decodeRelayDataFrame(event.data, this.#limits); }
        catch (err) { return finishErr(err); }
        const fp = frame.payload;
        if (frame.type === 'relay.ready') {
          if (fp.connectionId !== conn.connectionId || (epoch != null && fp.epoch !== epoch)) {
            return finishErr(new ProtocolError('Relay attach mismatch.'));
          }
          conn.dataReady = true;
          clearTimeout(timer);
          if (!settled) { settled = true; resolve(); }
          return;
        }
        if (frame.type === 'ping') {
          try { ws.send(encodeRelayDataFrame(createControlFrame('pong', fp), this.#limits)); }
          catch { finishErr(new Error('Relay pong failed')); }
          return;
        }
        if (frame.type === 'relay.detach') {
          this.#closeConnection(conn.connectionId, 'peer-disconnected');
          return;
        }
        if (frame.type === 'relay') {
          if (!conn.dataReady || fp.connectionId !== conn.connectionId || fp.targetDeviceId !== this.#deviceId) {
            return finishErr(new ProtocolError('Invalid relay data frame.'));
          }
          this.#handleCiphertext(conn, fromBase64Url(fp.ciphertext), fp.counter);
        }
      });

      ws.addEventListener('error', () => finishErr(new Error('Relay data socket error')));
      ws.addEventListener('close', () => finishErr(new Error('Relay data socket closed')));
    });
  }

  // ── Noise IK Handshake & Transport ────────────────────────────────────────

  #handleHandshake(p) {
    const conn = this.#connections.get(p.connectionId);
    if (!conn || conn.closed || conn.secureReady) return;
    if ((conn.assignment || conn.rtcPc) && !conn.selected) {
      conn.pendingHandshake = p;
      return;
    }
    this.#completeHandshake(conn, p);
  }

  #completeHandshake(conn, p) {
    if (conn.closed || conn.secureReady) return;
    try {
      if (p.step !== 1 || p.targetDeviceId !== this.#deviceId) {
        throw new ProtocolError('Unexpected handshake step.');
      }
      conn.noise.readHandshake(fromBase64Url(p.data));
      if (!conn.noise.remoteStatic || conn.noise.remoteStatic.length !== conn.expectedClientKey.length
        || !timingSafeEqual(conn.noise.remoteStatic, conn.expectedClientKey)) {
        throw new ProtocolError('Peer static key mismatch.', 'PEER_IDENTITY_MISMATCH');
      }
      const reply = conn.noise.writeHandshake(Buffer.alloc(0));
      conn.secureReady = true;
      this.#sendControl('secure.handshake', {
        connectionId: conn.connectionId,
        targetDeviceId: conn.clientDeviceId,
        step: 2,
        data: toBase64Url(reply),
      });
    } catch {
      this.#closeConnection(conn.connectionId, 'peer-disconnected');
    }
  }

  #handleCiphertext(conn, ciphertext, counter) {
    if (conn.closed) return;
    try {
      if (!conn.secureReady || !conn.noise.complete) {
        throw new ProtocolError('Ciphertext arrived before Noise handshake completed.');
      }
      // Strict ordered counter replay protection (fail closed).
      if (counter !== null && counter !== conn.noise.counters.receiving) {
        throw new ProtocolError('Relay counter mismatch (replay or reorder).');
      }
      const decrypted = conn.noise.decrypt(ciphertext);
      const assembled = conn.dshfIn.decode(decrypted);
      if (!assembled) return;
      const msg = decodeRemoteMessage(assembled);
      void this.#onRemoteMessage(conn, msg).catch(err => {
        this.#logger?.debug?.(`remote RPC error: ${err?.message ?? err}`);
      });
    } catch {
      this.#closeConnection(conn.connectionId, 'peer-disconnected');
    }
  }

  #sendRemote(conn, msg) {
    if (conn.closed || !conn.secureReady) return Promise.resolve();
    const run = conn.sendChain.then(() => {
      if (conn.closed || !conn.secureReady) return;
      const plain = encodeRemoteMessage(msg);
      const fragments = conn.dshfOut.encode(plain);
      for (const fragment of fragments) {
        const counter = conn.noise.counters.sending;
        const sealed = conn.noise.encrypt(fragment);
        if (conn.viaRtc) {
          if (!conn.rtcDc || conn.rtcDc.readyState !== 'open') throw new Error('WebRTC DataChannel closed');
          for (const chunk of conn.rtcOut.encode(sealed)) {
            conn.rtcDc.send(new Uint8Array(chunk.buffer, chunk.byteOffset, chunk.byteLength));
          }
        } else {
          const payload = {
            connectionId: conn.connectionId,
            targetDeviceId: conn.clientDeviceId,
            counter,
            ciphertext: toBase64Url(sealed),
          };
          if (conn.dataSocket) {
            if (conn.dataSocket.readyState !== WebSocket.OPEN) throw new Error('Relay data socket closed');
            conn.dataSocket.send(encodeRelayDataFrame(createControlFrame('relay', payload), this.#limits));
          } else {
            this.#sendControl('relay', payload);
          }
        }
      }
    });
    conn.sendChain = run.catch(() => {
      this.#closeConnection(conn.connectionId, 'peer-disconnected');
    });
    return run;
  }

  // ── Decrypted RPC Dispatch ────────────────────────────────────────────────

  async #onRemoteMessage(conn, msg) {
    if (msg.type !== 'rpc.request') return;
    const method = msg.payload?.method;
    const params = msg.payload?.params ?? {};
    const respond = result => this.#sendRemote(conn, createRemoteMessage('rpc.response', {
      requestId: msg.id,
      result,
    }));
    const reject = (code, message, details) => this.#sendRemote(conn, createRemoteMessage('rpc.error', {
      requestId: msg.id,
      code,
      message,
      retryable: false,
      ...(details ? { details } : {}),
    }));

    if (method === 'harness.transport.describe') {
      const ep = await this.#dsh?.endpoint?.().catch(() => undefined);
      const hasDsh = Boolean(ep);
      let dshVersion = null;
      if (hasDsh) {
        try { dshVersion = (await this.#dsh.status())?.version ?? null; } catch { /* ignore */ }
      }
      await respond({
        capabilities: [
          'harness.remote.v3',
          'agent.backends.v1',
          'dsh.go.agents.v1',
          ...(hasDsh ? [] : ['dshgo.agents-only.v1']),
        ],
        harnessVersion: dshVersion,
        gatewayId: this.#gateway?.id ?? null,
        hasDsh,
      });
      return;
    }

    if (method === 'remote.secure.negotiate') {
      const requested = params?.maxMessageBytes;
      if (requested === LARGE_SECURE_MESSAGE_BYTES) {
        conn.dshfIn.enableLargeMessages();
        conn.dshfOut.enableLargeMessages();
        await respond({ maxMessageBytes: LARGE_SECURE_MESSAGE_BYTES });
      } else {
        await respond({ maxMessageBytes: MAX_SECURE_MESSAGE_BYTES });
      }
      return;
    }

    if (method === 'harness.remote.call') {
      const endpoint = params?.endpoint;
      if (!isValidRemoteEndpoint(endpoint)) {
        await reject('INVALID_MESSAGE', 'invalid endpoint');
        return;
      }
      const args = params?.payload?.args ?? params?.args ?? {};
      const result = await this.#dispatchUnary(conn, endpoint, args);
      await respond(result);
      return;
    }

    if (method === 'harness.remote.stream.open') {
      const streamId = params?.streamId;
      const endpoint = params?.endpoint;
      if (typeof streamId !== 'string' || !streamId || !isValidRemoteEndpoint(endpoint)) {
        await reject('INVALID_MESSAGE', 'streamId and valid endpoint are required');
        return;
      }
      if (conn.streams.size >= MAX_STREAMS_PER_CONN) {
        await reject('RATE_LIMITED', 'Too many open streams.');
        return;
      }
      const args = params?.payload?.args ?? params?.args ?? {};
      await this.#openStream(conn, streamId, endpoint, args, respond, reject);
      return;
    }

    if (method === 'harness.remote.stream.close') {
      const streamId = params?.streamId;
      const stream = conn.streams.get(streamId);
      if (stream) {
        conn.streams.delete(streamId);
        stream.abort.abort();
        stream.close?.();
        await this.#sendRemote(conn, createRemoteMessage('event', {
          event: 'harness.remote.stream.closed',
          data: { streamId, reason: 'cancelled' },
        }));
      }
      await respond({ closed: true, streamId });
      return;
    }

    await reject('METHOD_NOT_FOUND', `Unknown method ${String(method)}.`);
  }

  async #dispatchUnary(conn, endpoint, args) {
    if (endpoint === 'agentBackends/call') {
      const request = args?.request ?? {};
      try {
        if (request?.op === 'frames') {
          const node = request.node;
          const replyDenied = conn.hiveReplies.get(node);
          if (replyDenied && Array.isArray(request.frames)) {
            const allowed = [];
            for (const frame of request.frames) {
              if (Array.isArray(frame) && frame[0] === 'open' && !allowedFeed(frame[2])) {
                replyDenied(['data', frame[1], null]);
              } else {
                allowed.push(frame);
              }
            }
            const res = takeFrames(this.#hub, { node, frames: allowed });
            return { ok: true, value: { ok: true, result: res } };
          }
          const res = takeFrames(this.#hub, request);
          return { ok: true, value: { ok: true, result: res } };
        }
        const reply = await runAgentCommand(createAgentCommands(this.#hub), request);
        return { ok: true, value: reply };
      } catch (err) {
        return { ok: true, value: { ok: false, error: agentFailure(err) } };
      }
    }

    if (endpoint === 'agentBackends/image') {
      const request = args?.request ?? {};
      try {
        const key = agentString(request?.key, 1024);
        const id = agentString(request?.id, 1024);
        if (!key || !id) throw new AgentError('bad-request', 'key and image id are required');
        const { bytes } = await readAgentImage(this.#hub, key, id, conn.abort.signal);
        return { ok: true, value: { base64: Buffer.from(bytes).toString('base64') } };
      } catch (err) {
        const failure = agentFailure(err);
        return { ok: false, error: { code: failure.code, message: failure.message, details: {} } };
      }
    }

    // Proxy any other endpoint to local DSH when running.
    const ep = await this.#dsh?.endpoint?.().catch(() => undefined);
    if (!ep) {
      return {
        ok: false,
        error: { code: 'DSH_NOT_AVAILABLE', message: 'DSH is not installed on this computer', details: {} },
      };
    }
    return this.#proxyLocalDshCall(ep, endpoint, args);
  }

  async #getDshCookie(ep) {
    if (this.#dshCookie && this.#dshCookie.port === ep.port && this.#dshCookie.token === ep.token) {
      return this.#dshCookie.cookie;
    }
    const cookie = await loginLocalDsh(ep.port, ep.token);
    this.#dshCookie = { port: ep.port, token: ep.token, cookie };
    return cookie;
  }

  async #proxyLocalDshCall(ep, endpoint, args) {
    const rpcId = uuidV7();
    const envelope = { type: 'client-request', rpcId, method: endpoint, payload: { args } };
    let res;
    try {
      let cookie = await this.#getDshCookie(ep);
      res = await postLocalDsh(ep.port, cookie, endpoint, envelope);
      if (res.status === 401) {
        this.#dshCookie = null;
        cookie = await this.#getDshCookie(ep);
        res = await postLocalDsh(ep.port, cookie, endpoint, envelope);
      }
    } catch (err) {
      this.#dshCookie = null;
      return {
        ok: false,
        error: { code: 'DSH_PROXY_ERROR', message: err?.message || 'Local DSH request failed', details: {} },
      };
    }
    if (res.status !== 200) {
      return {
        ok: false,
        error: { code: 'DSH_PROXY_ERROR', message: `Local DSH returned HTTP ${res.status}`, details: {} },
      };
    }
    try {
      const parsed = JSON.parse(res.text);
      if (parsed?.result && typeof parsed.result === 'object') return parsed.result;
      return { ok: true, value: parsed };
    } catch {
      return { ok: false, error: { code: 'INVALID_MESSAGE', message: 'Invalid JSON from local DSH', details: {} } };
    }
  }

  async #openStream(conn, streamId, endpoint, args, respond, reject) {
    const ac = new AbortController();
    const onConnAbort = () => ac.abort();
    conn.abort.signal.addEventListener('abort', onConnAbort, { once: true });
    const entry = {
      abort: ac,
      close: () => conn.abort.signal.removeEventListener('abort', onConnAbort),
    };

    const emitFrame = value => this.#sendRemote(conn, createRemoteMessage('event', {
      event: 'harness.remote.frame',
      data: { streamId, hasValue: true, value },
    }));
    const emitClosed = (reason, failure) => {
      if (conn.streams.get(streamId) === entry) conn.streams.delete(streamId);
      entry.close?.();
      if (conn.closed) return Promise.resolve();
      return this.#sendRemote(conn, createRemoteMessage('event', {
        event: 'harness.remote.stream.closed',
        data: { streamId, reason, ...(failure ? { failure } : {}) },
      }));
    };

    if (endpoint === 'agentBackends/watch') {
      const request = args?.request ?? {};
      const node = agentString(request?.node, 64);
      const key = node ? undefined : agentString(request?.key, 1024);
      if (!node && !key) {
        entry.close();
        await reject('BAD_REQUEST', 'key is required');
        return;
      }
      conn.streams.set(streamId, entry);
      if (node && request.hiveOnly === true) {
        conn.hiveReplies.set(node, frame => {
          if (!conn.closed && !ac.signal.aborted) void emitFrame({ frames: [frame] });
        });
      }
      const iter = node
        ? watchFrames(this.#hub, node, [ac.signal])
        : watchAgent(this.#hub, key, [ac.signal]);
      await respond({ opened: true, streamId });
      void (async () => {
        try {
          for await (const item of iter) {
            if (conn.closed || ac.signal.aborted) break;
            await emitFrame(item);
          }
          if (conn.streams.has(streamId)) {
            await emitClosed(ac.signal.aborted ? 'cancelled' : 'completed');
          }
        } catch (err) {
          if (conn.streams.has(streamId)) {
            const failure = agentFailure(err);
            await emitClosed('failed', { code: failure.code, message: failure.message, details: err?.details ?? {} });
          }
        } finally {
          if (node) conn.hiveReplies.delete(node);
        }
      })();
      return;
    }

    if (endpoint === '$events') {
      const ep = await this.#dsh?.endpoint?.().catch(() => undefined);
      if (!ep) {
        conn.streams.set(streamId, entry);
        await respond({ opened: true, streamId });
        await emitFrame({
          type: 'ready',
          generation: 1,
          clientId: `remote-client-${++this.#clientSeq}`,
          host: { home: homedir() },
        });
        return;
      }
      await this.#proxyLocalDshStream(conn, ep, streamId, endpoint, args, entry, respond, reject, emitFrame, emitClosed);
      return;
    }

    // Any other stream endpoint requires local DSH.
    const ep = await this.#dsh?.endpoint?.().catch(() => undefined);
    if (!ep) {
      entry.close();
      await reject('DSH_NOT_AVAILABLE', 'DSH is not installed on this computer');
      return;
    }
    await this.#proxyLocalDshStream(conn, ep, streamId, endpoint, args, entry, respond, reject, emitFrame, emitClosed);
  }

  async #proxyLocalDshStream(conn, ep, streamId, endpoint, args, entry, respond, reject, emitFrame, emitClosed) {
    let cookie;
    try { cookie = await this.#getDshCookie(ep); }
    catch (err) {
      entry.close();
      await reject('DSH_PROXY_ERROR', err?.message || 'Failed to authenticate to local DSH');
      return;
    }
    let ws;
    try {
      ws = new WebSocket(`ws://127.0.0.1:${ep.port}/api/remote.mux`, { headers: { cookie } });
    } catch (err) {
      if (this.#dshCookie?.cookie === cookie) this.#dshCookie = null;
      entry.close();
      await reject('DSH_PROXY_ERROR', err?.message || 'Failed to open local DSH stream');
      return;
    }
    let opened = false;
    const prevClose = entry.close;
    entry.close = () => {
      prevClose?.();
      try {
        if (ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify({ type: 'cancel', streamId }));
      } catch { /* ignore */ }
      safeCloseWs(ws, 1000);
    };
    conn.streams.set(streamId, entry);
    await respond({ opened: true, streamId });

    ws.addEventListener('open', () => {
      opened = true;
      if (conn.closed || entry.abort.signal.aborted) return safeCloseWs(ws, 1000);
      ws.send(JSON.stringify({ type: 'open', streamId, endpoint, payload: { args } }));
    });
    ws.addEventListener('message', ev => {
      if (conn.closed || entry.abort.signal.aborted || typeof ev.data !== 'string') return;
      let frame;
      try { frame = JSON.parse(ev.data); } catch { return; }
      if (frame.streamId !== streamId) return;
      if (frame.type === 'item') void emitFrame(frame.value);
      else if (frame.type === 'end') { void emitClosed('completed'); safeCloseWs(ws, 1000); }
      else if (frame.type === 'error') { void emitClosed('failed', frame.error ?? { code: 'internal', message: 'DSH stream failed', details: {} }); safeCloseWs(ws, 1000); }
    });
    ws.addEventListener('close', () => {
      if (!opened && !conn.closed && !entry.abort.signal.aborted && this.#dshCookie?.cookie === cookie) {
        this.#dshCookie = null;
      }
      if (conn.streams.has(streamId)) void emitClosed('completed');
    });
    ws.addEventListener('error', () => {
      if (!opened && this.#dshCookie?.cookie === cookie) this.#dshCookie = null;
      if (conn.streams.has(streamId)) {
        void emitClosed('failed', { code: 'DSH_PROXY_ERROR', message: 'Local DSH stream error', details: {} });
      }
    });
  }

  #closeConnection(connectionId, reason = 'peer-disconnected') {
    const conn = this.#connections.get(connectionId);
    if (!conn || conn.closed) return;
    conn.closed = true;
    this.#connections.delete(connectionId);
    conn.abort.abort();
    for (const stream of conn.streams.values()) {
      stream.abort.abort();
      stream.close?.();
    }
    conn.streams.clear();
    conn.hiveReplies.clear();
    this.#cleanupRtc(conn);
    safeCloseWs(conn.dataSocket, 1000);
    conn.dataSocket = null;
    conn.dshfIn.reset();
    conn.dshfOut.reset();
    conn.rtcIn.reset();
    conn.rtcOut.reset();
    this.emit('client-closed', { connectionId, clientDeviceId: conn.clientDeviceId, reason });
  }

  #closeAllConnections() {
    for (const id of [...this.#connections.keys()]) {
      this.#closeConnection(id, 'closing');
    }
  }
}
