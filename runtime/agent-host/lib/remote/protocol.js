// ds-harness-remote v1 wire framing: Noise prologue, ControlFrame, Relay data frames,
// RemoteMessage, and DSHF 17-byte fragment codec matching packages/dsh_remote byte for byte.
import { createHash, randomBytes } from 'node:crypto';

export const PROTOCOL_VERSION = 1;
export const REMOTE_PROTOCOL_CLIENT_VERSION = '0.6.12';

/**
 * Formats a `ds-harness-remote` compatible `clientVersion` that always satisfies
 * hosted server `modernHost >= 0.2.15` detection even when agent-host's own
 * package version is `< 0.2.15` (e.g. `0.1.0` -> `0.6.12+dsh-go.0.1.0`).
 */
export function remoteClientVersion(hostVersion = '0.1.0') {
  const raw = String(hostVersion ?? '').trim();
  const match = /^v?(\d+)\.(\d+)\.(\d+)(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$/.exec(raw);
  if (match) {
    const major = Number(match[1]);
    const minor = Number(match[2]);
    const patch = Number(match[3]);
    if (major > 0 || minor > 2 || (minor === 2 && patch >= 15)) return raw;
  }
  const clean = raw.replace(/[^0-9A-Za-z.-]/g, '').slice(0, 24);
  return clean ? `${REMOTE_PROTOCOL_CLIENT_VERSION}+dsh-go.${clean}` : `${REMOTE_PROTOCOL_CLIENT_VERSION}+dsh-go`;
}
export const MAX_CONTROL_FRAME_BYTES = 64 * 1024;
export const MAX_RELAY_FRAME_BYTES = 1024 * 1024;
export const MAX_REMOTE_CAPABILITY_ENTRIES = 128;
export const MAX_PROTOCOL_LIST_ENTRIES = 16;
export const CONTROL_LEASE_MS = 300_000;

export const SECURE_FRAGMENT_CHUNK_BYTES = 48 * 1024;
export const MAX_SECURE_MESSAGE_BYTES = 4 * 1024 * 1024;
export const LARGE_SECURE_MESSAGE_BYTES = 16 * 1024 * 1024;
export const MAX_ASSEMBLY_BYTES = 32 * 1024 * 1024;
export const DSHF_HEADER_BYTES = 17;
export const DSHF_VERSION = 1;
const DSHF_MAGIC = Buffer.from([0x44, 0x53, 0x48, 0x46]); // "DSHF"
const DSHF_MAX_IN_FLIGHT = 8;

export const REMOTE_TRANSPORTS = Object.freeze(['lan', 'p2p', 'turn', 'relay']);
export const CONTROL_FRAME_TYPES = Object.freeze([
  'hello', 'hello.ack', 'connect.request', 'connect.incoming', 'connect.accepted',
  'connect.rejected', 'secure.handshake', 'relay', 'signal.offer', 'signal.answer',
  'signal.ice', 'transport.selected', 'connection.lease.request', 'connection.lease.ack',
  'connection.lease.close', 'ping', 'pong', 'error',
]);
const CONTROL_TYPE_SET = new Set(CONTROL_FRAME_TYPES);
const REMOTE_MESSAGE_TYPE_SET = new Set(['rpc.request', 'rpc.response', 'rpc.error', 'event']);

export const TERMINAL_CONNECT_CODES = new Set([
  'AUTH_REQUIRED', 'ACCOUNT_AUTH_REQUIRED', 'CONNECTION_REPLACED', 'CONNECTION_REJECTED',
  'PEER_IDENTITY_MISMATCH', 'MEMBERSHIP_REQUIRED', 'PERMISSION_DENIED', 'FORBIDDEN',
  'DEVICE_OWNERSHIP_REQUIRED', 'DEVICE_REVOKED', 'DEVICE_NOT_FOUND',
  'CAPABILITY_NOT_SUPPORTED', 'UNSUPPORTED_VERSION',
]);

/** Canonical 32-byte X25519 key in unpadded base64url (43 chars, zero trailing bits). */
export const IDENTITY_KEY_RE = /^[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]$/;
const B64URL_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
const B64URL_TABLE = (() => {
  const table = new Int8Array(128).fill(-1);
  for (let i = 0; i < B64URL_ALPHABET.length; i++) table[B64URL_ALPHABET.charCodeAt(i)] = i;
  return table;
})();

export class ProtocolError extends Error {
  constructor(message, code = 'INVALID_MESSAGE') {
    super(message);
    this.name = 'ProtocolError';
    this.code = code;
  }
}

export function isCanonicalBase64Url(value) {
  if (typeof value !== 'string' || value.length === 0) return false;
  const len = value.length;
  const rem = len & 3;
  if (rem === 1) return false;
  if (rem !== 0) {
    const lastCode = value.charCodeAt(len - 1);
    if (lastCode >= 128) return false;
    const lastVal = B64URL_TABLE[lastCode];
    if (lastVal < 0 || (rem === 2 ? (lastVal & 15) !== 0 : (lastVal & 3) !== 0)) return false;
  }
  for (let i = 0; i < len; i++) {
    const code = value.charCodeAt(i);
    if (code >= 128 || B64URL_TABLE[code] < 0) return false;
  }
  return true;
}

export function toBase64Url(bytes) {
  return Buffer.from(bytes).toString('base64url');
}

export function fromBase64Url(value) {
  if (typeof value !== 'string' || !isCanonicalBase64Url(value)) {
    throw new ProtocolError('Value must be canonical unpadded base64url.');
  }
  return Buffer.from(value, 'base64url');
}

/** RFC 9562 time-ordered UUIDv7. */
export function uuidV7(now = Date.now()) {
  const bytes = randomBytes(16);
  let ms = Math.trunc(now);
  for (let i = 5; i >= 0; i--) {
    bytes[i] = ms & 0xff;
    ms = Math.floor(ms / 256);
  }
  bytes[6] = (bytes[6] & 0x0f) | 0x70;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = bytes.toString('hex');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

/** 12 uppercase hex digits from first 6 bytes of SHA-256(key) (matches noise_ik.dart). */
export function identityFingerprint(publicKeyBase64Url) {
  const raw = typeof publicKeyBase64Url === 'string'
    ? fromBase64Url(publicKeyBase64Url)
    : Buffer.from(publicKeyBase64Url);
  return createHash('sha256').update(raw).digest('hex').slice(0, 12).toUpperCase();
}

/** Groups a fingerprint in chunks of 4: `ABCD EF01 2345`. */
export function formatFingerprint(fp) {
  return String(fp).replace(/(.{4})(?=.)/g, '$1 ');
}

/** 64 lowercase hex digits of SHA-256(decodedIdentityKey) (matches device_pairing.dart). */
export function pairingFingerprint(publicKeyBase64Url) {
  const raw = typeof publicKeyBase64Url === 'string'
    ? fromBase64Url(publicKeyBase64Url)
    : Buffer.from(publicKeyBase64Url);
  return createHash('sha256').update(raw).digest('hex');
}

/**
 * UTF-8 `DSH-REMOTE\0v=1\0connection=<id>\0host=<id>\0client=<id>`:
 * exact match to packages/dsh_remote/lib/src/crypto/noise_ik.dart.
 */
export function createNoisePrologue(connectionId, hostDeviceId, clientDeviceId) {
  for (const [name, value] of [
    ['connectionId', connectionId],
    ['hostDeviceId', hostDeviceId],
    ['clientDeviceId', clientDeviceId],
  ]) {
    if (typeof value !== 'string' || value.length === 0 || value.includes('\u0000')) {
      throw new ProtocolError(`${name} is not safe for a Noise prologue.`);
    }
  }
  return Buffer.from(
    `DSH-REMOTE\u0000v=1\u0000connection=${connectionId}\u0000host=${hostDeviceId}\u0000client=${clientDeviceId}`,
    'utf8',
  );
}

/** Parses JSON while rejecting duplicate keys in any object (matches bytes.dart decodeWireJson). */
export function decodeWireJson(text) {
  if (typeof text !== 'string') throw new ProtocolError('Wire frame must be a string.');
  let value;
  try { value = JSON.parse(text); }
  catch { throw new ProtocolError('Wire frame is not valid JSON.'); }
  const stack = [];
  const len = text.length;
  for (let i = 0; i < len; i++) {
    const ch = text.charCodeAt(i);
    if (ch === 0x7b) stack.push(new Set());
    else if (ch === 0x5b) stack.push(null);
    else if (ch === 0x7d || ch === 0x5d) stack.pop();
    else if (ch === 0x22) {
      const start = i;
      let escaped = false;
      for (i++; i < len; i++) {
        const c = text.charCodeAt(i);
        if (c === 0x5c) { escaped = true; i++; }
        else if (c === 0x22) break;
      }
      const top = stack[stack.length - 1];
      if (!top) continue;
      let next = i + 1;
      while (next < len && (text.charCodeAt(next) === 0x20 || text.charCodeAt(next) === 0x0a
        || text.charCodeAt(next) === 0x0d || text.charCodeAt(next) === 0x09)) {
        next++;
      }
      if (next < len && text.charCodeAt(next) === 0x3a) {
        const key = escaped ? JSON.parse(text.slice(start, i + 1)) : text.slice(start + 1, i);
        if (top.has(key)) throw new ProtocolError('Duplicate JSON field.');
        top.add(key);
      }
    }
  }
  return value;
}

// ── ControlFrame & Relay Data Frames ────────────────────────────────────────

const isPlainObject = v => v !== null && typeof v === 'object' && !Array.isArray(v);
const isPositiveSafeInt = v => Number.isSafeInteger(v) && v > 0;
const isNonNegSafeInt = v => Number.isSafeInteger(v) && v >= 0;

function pick(obj, keys) {
  const out = {};
  for (const key of keys) if (Object.hasOwn(obj, key) && obj[key] !== undefined) out[key] = obj[key];
  return out;
}

function reqStr(p, key, max) {
  const v = p[key];
  if (typeof v !== 'string' || v.length === 0 || (max !== undefined && v.length > max)) {
    throw new ProtocolError(`${key} must be a non-empty string.`);
  }
  return v;
}

function optStr(p, key, nullable = false) {
  if (!Object.hasOwn(p, key) || p[key] === undefined) return;
  if (nullable && p[key] === null) return;
  if (typeof p[key] !== 'string') throw new ProtocolError(`${key} must be a string.`);
}

function optBool(p, key) {
  if (Object.hasOwn(p, key) && p[key] !== undefined && typeof p[key] !== 'boolean') {
    throw new ProtocolError(`${key} must be a boolean.`);
  }
}

function reqPosInt(p, key, max) {
  const v = p[key];
  if (!isPositiveSafeInt(v) || (max !== undefined && v > max)) {
    throw new ProtocolError(`${key} must be a positive safe integer.`);
  }
  return v;
}

function reqCaps(p, required) {
  if (!Object.hasOwn(p, 'capabilities') || p.capabilities === undefined) {
    if (required) throw new ProtocolError('capabilities is required.');
    return;
  }
  const caps = p.capabilities;
  if (!Array.isArray(caps) || caps.length > MAX_REMOTE_CAPABILITY_ENTRIES
    || caps.some(c => typeof c !== 'string' || !c) || new Set(caps).size !== caps.length) {
    throw new ProtocolError('capabilities is invalid.');
  }
}

function reqTransports(p) {
  const list = p.preferredTransports;
  if (!Array.isArray(list) || list.length === 0 || list.length > REMOTE_TRANSPORTS.length
    || list.some(t => !REMOTE_TRANSPORTS.includes(t))) {
    throw new ProtocolError('preferredTransports is invalid.');
  }
}

function checkRelayAssignment(p) {
  if (Object.hasOwn(p, 'relayEndpoint') && p.relayEndpoint !== undefined) {
    let parsed;
    try { parsed = new URL(p.relayEndpoint); } catch { throw new ProtocolError('relayEndpoint must be a URL.'); }
    if (!parsed.host) throw new ProtocolError('relayEndpoint must be a URL.');
  }
  if (Object.hasOwn(p, 'relayTicket') && p.relayTicket !== undefined) reqStr(p, 'relayTicket');
  if (Object.hasOwn(p, 'relayNodeId') && p.relayNodeId !== undefined) reqStr(p, 'relayNodeId');
  if (Object.hasOwn(p, 'relayEpoch') && p.relayEpoch !== undefined && !isNonNegSafeInt(p.relayEpoch)) {
    throw new ProtocolError('relayEpoch must be a non-negative safe integer.');
  }
}

function checkRecoveryTickets(p) {
  for (const k of ['recoveryTicket', 'relayRecoveryTicket']) {
    if (Object.hasOwn(p, k) && p[k] !== undefined) reqStr(p, k, 4096);
  }
}

function parseControlPayload(type, input) {
  if (type === 'relay') {
    reqStr(input, 'connectionId');
    reqStr(input, 'targetDeviceId');
    if (!isNonNegSafeInt(input.counter)) throw new ProtocolError('counter must be a non-negative safe integer.');
    if (!isCanonicalBase64Url(input.ciphertext)) throw new ProtocolError('ciphertext must be canonical base64url.');
    return {
      connectionId: input.connectionId,
      targetDeviceId: input.targetDeviceId,
      counter: input.counter,
      ciphertext: input.ciphertext,
    };
  }
  const p = { ...input };
  switch (type) {
    case 'hello':
      if (p.role !== 'host' && p.role !== 'client') throw new ProtocolError('hello.role is invalid.');
      reqStr(p, 'deviceId');
      reqStr(p, 'accessToken');
      if (!Array.isArray(p.protocols) || p.protocols.length === 0 || p.protocols.length > MAX_PROTOCOL_LIST_ENTRIES
        || p.protocols.some(v => !isNonNegSafeInt(v)) || new Set(p.protocols).size !== p.protocols.length) {
        throw new ProtocolError('hello.protocols is invalid.');
      }
      reqCaps(p, true);
      optStr(p, 'clientVersion');
      optStr(p, 'harnessVersion');
      if (Object.hasOwn(p, 'recoveryTickets') && p.recoveryTickets !== undefined) {
        if (!Array.isArray(p.recoveryTickets) || p.recoveryTickets.length > 64
          || p.recoveryTickets.some(t => typeof t !== 'string' || !t || t.length > 4096)) {
          throw new ProtocolError('hello.recoveryTickets is invalid.');
        }
      }
      return pick(p, ['recoveryTickets', 'role', 'deviceId', 'accessToken', 'protocols', 'capabilities', 'clientVersion', 'harnessVersion']);
    case 'hello.ack':
      if (p.protocol !== PROTOCOL_VERSION) throw new ProtocolError('Unsupported protocol.', 'UNSUPPORTED_VERSION');
      reqStr(p, 'serverVersion');
      reqStr(p, 'connectionSessionId');
      reqPosInt(p, 'heartbeatIntervalMs');
      reqPosInt(p, 'maxControlFrameBytes', MAX_CONTROL_FRAME_BYTES);
      reqPosInt(p, 'maxRelayFrameBytes', MAX_RELAY_FRAME_BYTES);
      reqCaps(p, false);
      optBool(p, 'webrtcEnabled');
      if (Object.hasOwn(p, 'webrtcFallbackTimeoutMs') && p.webrtcFallbackTimeoutMs !== undefined) {
        reqPosInt(p, 'webrtcFallbackTimeoutMs');
      }
      return pick(p, ['protocol', 'serverVersion', 'connectionSessionId', 'heartbeatIntervalMs', 'maxControlFrameBytes', 'maxRelayFrameBytes', 'capabilities', 'webrtcEnabled', 'webrtcFallbackTimeoutMs']);
    case 'connect.request':
      reqStr(p, 'hostDeviceId');
      reqTransports(p);
      return pick(p, ['hostDeviceId', 'preferredTransports']);
    case 'connect.incoming':
      reqStr(p, 'connectionId');
      reqStr(p, 'clientDeviceId');
      if (typeof p.clientIdentityKey !== 'string' || !IDENTITY_KEY_RE.test(p.clientIdentityKey)) {
        throw new ProtocolError('connect.incoming.clientIdentityKey is invalid.');
      }
      if (p.authorization !== 'account') throw new ProtocolError('connect.incoming.authorization must be "account".');
      reqTransports(p);
      checkRecoveryTickets(p);
      checkRelayAssignment(p);
      return pick(p, ['relayRecoveryTicket', 'recoveryTicket', 'connectionId', 'clientDeviceId', 'clientIdentityKey', 'authorization', 'preferredTransports', 'relayEndpoint', 'relayTicket', 'relayNodeId', 'relayEpoch']);
    case 'connect.accepted':
      reqStr(p, 'connectionId');
      checkRecoveryTickets(p);
      checkRelayAssignment(p);
      if (Object.hasOwn(p, 'webrtcFallbackTimeoutMs') && p.webrtcFallbackTimeoutMs !== undefined) {
        reqPosInt(p, 'webrtcFallbackTimeoutMs', 2147483647);
      }
      optBool(p, 'parallelConnections');
      return pick(p, ['webrtcFallbackTimeoutMs', 'parallelConnections', 'relayRecoveryTicket', 'recoveryTicket', 'connectionId', 'relayEndpoint', 'relayTicket', 'relayNodeId', 'relayEpoch']);
    case 'connect.rejected':
      reqStr(p, 'connectionId');
      optStr(p, 'code');
      optStr(p, 'message');
      return pick(p, ['connectionId', 'code', 'message']);
    case 'secure.handshake':
      reqStr(p, 'connectionId');
      reqStr(p, 'targetDeviceId');
      if (p.step !== 1 && p.step !== 2) throw new ProtocolError('secure.handshake.step must be 1 or 2.');
      if (!isCanonicalBase64Url(p.data)) throw new ProtocolError('secure.handshake.data must be canonical base64url.');
      return pick(p, ['connectionId', 'targetDeviceId', 'step', 'data']);
    case 'signal.offer':
    case 'signal.answer':
      reqStr(p, 'connectionId');
      reqStr(p, 'targetDeviceId');
      reqStr(p, 'sdp');
      return pick(p, ['connectionId', 'targetDeviceId', 'sdp']);
    case 'signal.ice': {
      reqStr(p, 'connectionId');
      reqStr(p, 'targetDeviceId');
      if (!isPlainObject(p.candidate)) throw new ProtocolError('signal.ice.candidate must be an object.');
      const ice = pick(p.candidate, ['candidate', 'sdpMid', 'sdpMLineIndex', 'usernameFragment']);
      optStr(ice, 'candidate');
      optStr(ice, 'sdpMid', true);
      optStr(ice, 'usernameFragment', true);
      if (Object.hasOwn(ice, 'sdpMLineIndex') && ice.sdpMLineIndex !== null) {
        if (!isNonNegSafeInt(ice.sdpMLineIndex)) ice.sdpMLineIndex = null;
      }
      return { connectionId: p.connectionId, targetDeviceId: p.targetDeviceId, candidate: ice };
    }
    case 'transport.selected':
      reqStr(p, 'connectionId');
      reqStr(p, 'targetDeviceId');
      if (!REMOTE_TRANSPORTS.includes(p.transport)) throw new ProtocolError('transport is invalid.');
      if (Object.hasOwn(p, 'turnNode') && p.turnNode !== undefined) reqStr(p, 'turnNode', 253);
      return pick(p, ['connectionId', 'targetDeviceId', 'transport', 'turnNode']);
    case 'connection.lease.request':
    case 'connection.lease.ack':
      reqStr(p, 'connectionId', 128);
      reqStr(p, 'requestId', 128);
      reqStr(p, 'ticket', 4096);
      if (type === 'connection.lease.ack') {
        if (p.leaseMs !== CONTROL_LEASE_MS) throw new ProtocolError('connection.lease.ack.leaseMs is invalid.');
        return pick(p, ['connectionId', 'requestId', 'ticket', 'leaseMs']);
      }
      return pick(p, ['connectionId', 'requestId', 'ticket']);
    case 'connection.lease.close':
      reqStr(p, 'connectionId', 128);
      return pick(p, ['connectionId']);
    case 'ping':
    case 'pong':
      reqStr(p, 'nonce');
      return pick(p, ['nonce']);
    case 'error':
      reqStr(p, 'code');
      reqStr(p, 'message');
      optBool(p, 'retryable');
      if (Object.hasOwn(p, 'connectionId') && p.connectionId !== undefined) reqStr(p, 'connectionId');
      return pick(p, ['code', 'message', 'retryable', 'connectionId']);
    default:
      throw new ProtocolError('Unknown Control frame type.');
  }
}

function assertFrameSize(bytes, type, limits = {}) {
  const isRelay = type === 'relay';
  const maximum = isRelay ? MAX_RELAY_FRAME_BYTES : MAX_CONTROL_FRAME_BYTES;
  const configured = isRelay ? limits.maxRelayFrameBytes : limits.maxControlFrameBytes;
  const limit = configured == null ? maximum : Math.min(configured, maximum);
  if (limit <= 0) throw new ProtocolError('Control frame limit is invalid.');
  if (bytes > limit) {
    throw new ProtocolError(`${isRelay ? 'Relay' : 'Control'} frame exceeds its limit.`, 'FRAME_TOO_LARGE');
  }
}

export function createControlFrame(type, payload, { id = uuidV7(), timestamp = Date.now() } = {}) {
  return { v: PROTOCOL_VERSION, id, type, timestamp, payload };
}

export function parseControlFrame(input) {
  if (!isPlainObject(input)) throw new ProtocolError('Control frame must be a JSON object.');
  const keys = Object.keys(input);
  if (keys.length !== 5 || !keys.every(k => k === 'v' || k === 'id' || k === 'type' || k === 'timestamp' || k === 'payload')) {
    throw new ProtocolError('Invalid Control envelope fields.');
  }
  if (input.v !== PROTOCOL_VERSION) {
    throw new ProtocolError('Unsupported Control protocol version.', 'UNSUPPORTED_VERSION');
  }
  if (typeof input.id !== 'string' || !input.id) throw new ProtocolError('Control frame id is required.');
  if (typeof input.type !== 'string' || !CONTROL_TYPE_SET.has(input.type)) {
    throw new ProtocolError('Unknown Control frame type.');
  }
  if (!isPositiveSafeInt(input.timestamp)) throw new ProtocolError('Control frame timestamp is invalid.');
  if (!isPlainObject(input.payload)) throw new ProtocolError(`${input.type} payload must be an object.`);
  return {
    v: PROTOCOL_VERSION,
    id: input.id,
    type: input.type,
    timestamp: input.timestamp,
    payload: parseControlPayload(input.type, input.payload),
  };
}

export function encodeControlFrame(frame, limits = {}) {
  if (!frame || typeof frame.id !== 'string' || !frame.id) throw new ProtocolError('Control frame id is required.');
  if (!CONTROL_TYPE_SET.has(frame.type)) throw new ProtocolError('Unknown Control frame type.');
  if (!isPositiveSafeInt(frame.timestamp)) throw new ProtocolError('Control frame timestamp is invalid.');
  const payload = parseControlPayload(frame.type, frame.payload);
  const encoded = JSON.stringify({
    v: PROTOCOL_VERSION,
    id: frame.id,
    type: frame.type,
    timestamp: frame.timestamp,
    payload,
  });
  assertFrameSize(Buffer.byteLength(encoded, 'utf8'), frame.type, limits);
  return encoded;
}

export function decodeControlFrame(text, limits = {}) {
  if (typeof text !== 'string') throw new ProtocolError('Control frame must be text JSON.');
  const bytes = Buffer.byteLength(text, 'utf8');
  if (bytes > MAX_RELAY_FRAME_BYTES) {
    throw new ProtocolError('Control frame exceeds the Relay frame limit.', 'FRAME_TOO_LARGE');
  }
  const parsed = parseControlFrame(decodeWireJson(text));
  assertFrameSize(bytes, parsed.type, limits);
  return parsed;
}

export function encodeRelayDataFrame(frame, limits = {}) {
  if (!frame || typeof frame.id !== 'string' || !frame.id || typeof frame.type !== 'string' || !frame.type
    || !isPositiveSafeInt(frame.timestamp) || !isPlainObject(frame.payload)) {
    throw new ProtocolError('Invalid Relay data frame.');
  }
  const payload = frame.type === 'relay' || frame.type === 'secure.handshake'
    ? parseControlPayload(frame.type, frame.payload)
    : frame.payload;
  const encoded = JSON.stringify({
    v: PROTOCOL_VERSION,
    id: frame.id,
    type: frame.type,
    timestamp: frame.timestamp,
    payload,
  });
  assertFrameSize(Buffer.byteLength(encoded, 'utf8'), 'relay', limits);
  return encoded;
}

export function decodeRelayDataFrame(text, limits = {}) {
  if (typeof text !== 'string') throw new ProtocolError('Relay data frame must be text JSON.');
  assertFrameSize(Buffer.byteLength(text, 'utf8'), 'relay', limits);
  const obj = decodeWireJson(text);
  if (!isPlainObject(obj) || Object.keys(obj).length !== 5 || obj.v !== PROTOCOL_VERSION
    || typeof obj.id !== 'string' || !obj.id || typeof obj.type !== 'string' || !obj.type
    || !isPositiveSafeInt(obj.timestamp) || !isPlainObject(obj.payload)) {
    throw new ProtocolError('Invalid Relay data frame.');
  }
  const payload = obj.type === 'relay' || obj.type === 'secure.handshake'
    ? parseControlPayload(obj.type, obj.payload)
    : obj.payload;
  return { v: PROTOCOL_VERSION, id: obj.id, type: obj.type, timestamp: obj.timestamp, payload };
}

export function acceptNegotiatedCapabilities(offered, negotiated) {
  const accepted = negotiated ?? ['transport.relay'];
  const offeredSet = new Set(offered);
  if (!Array.isArray(accepted) || accepted.some(c => !offeredSet.has(c))) {
    throw new ProtocolError('Server selected a capability that the peer did not offer.', 'CAPABILITY_NOT_SUPPORTED');
  }
  return [...accepted];
}

// ── RemoteMessage (plaintext inside Noise channel) ──────────────────────────

export function createRemoteMessage(type, payload, { id = uuidV7(), timestamp = Date.now() } = {}) {
  if (!REMOTE_MESSAGE_TYPE_SET.has(type)) throw new ProtocolError('Unknown Remote message type.');
  return { v: PROTOCOL_VERSION, id, type, timestamp, payload };
}

export function encodeRemoteMessage(msg) {
  if (!msg || typeof msg.id !== 'string' || !msg.id || !REMOTE_MESSAGE_TYPE_SET.has(msg.type)
    || !isPositiveSafeInt(msg.timestamp)) {
    throw new ProtocolError('Invalid Remote message.');
  }
  return Buffer.from(JSON.stringify({
    v: PROTOCOL_VERSION,
    id: msg.id,
    type: msg.type,
    timestamp: msg.timestamp,
    payload: msg.payload,
  }), 'utf8');
}

export function decodeRemoteMessage(bytes) {
  const buf = Buffer.isBuffer(bytes) ? bytes : Buffer.from(bytes);
  const text = new TextDecoder('utf-8', { fatal: true }).decode(buf);
  const obj = decodeWireJson(text);
  if (!isPlainObject(obj)) throw new ProtocolError('Remote message is not a JSON object.');
  if (obj.v !== PROTOCOL_VERSION) {
    throw new ProtocolError('Unsupported Remote message version.', 'UNSUPPORTED_VERSION');
  }
  if (typeof obj.id !== 'string' || !obj.id) throw new ProtocolError('Remote message id is required.');
  if (typeof obj.type !== 'string' || !REMOTE_MESSAGE_TYPE_SET.has(obj.type)) {
    throw new ProtocolError('Unknown Remote message type.');
  }
  if (!isPositiveSafeInt(obj.timestamp)) throw new ProtocolError('Remote message timestamp is invalid.');
  return { v: PROTOCOL_VERSION, id: obj.id, type: obj.type, timestamp: obj.timestamp, payload: obj.payload };
}

// ── DSHF 17-byte Fragment Codec ─────────────────────────────────────────────

/**
 * `DSHF` | version u8 (1) | messageId u32 BE | index u16 BE | total u16 BE |
 * totalBytes u32 BE | <= 48 KiB chunk. Exact match to SecureMessageCodec in messages.dart.
 */
export class DshfCodec {
  #nextId = 1;
  #limit = MAX_SECURE_MESSAGE_BYTES;
  #assemblies = new Map();

  get maxMessageBytes() { return this.#limit; }

  enableLargeMessages() { this.#limit = LARGE_SECURE_MESSAGE_BYTES; }

  encode(message) {
    const buf = Buffer.isBuffer(message) ? message : Buffer.from(message);
    if (buf.length > this.#limit) {
      throw new ProtocolError('Secure message exceeds the reassembly limit.', 'FRAME_TOO_LARGE');
    }
    if (buf.length <= SECURE_FRAGMENT_CHUNK_BYTES) return [buf];
    const messageId = this.#nextId;
    this.#nextId = messageId === 0xffffffff ? 1 : messageId + 1;
    const total = Math.ceil(buf.length / SECURE_FRAGMENT_CHUNK_BYTES);
    const frames = [];
    for (let index = 0; index < total; index++) {
      const start = index * SECURE_FRAGMENT_CHUNK_BYTES;
      const length = Math.min(SECURE_FRAGMENT_CHUNK_BYTES, buf.length - start);
      const frame = Buffer.allocUnsafe(DSHF_HEADER_BYTES + length);
      DSHF_MAGIC.copy(frame, 0);
      frame.writeUInt8(DSHF_VERSION, 4);
      frame.writeUInt32BE(messageId, 5);
      frame.writeUInt16BE(index, 9);
      frame.writeUInt16BE(total, 11);
      frame.writeUInt32BE(buf.length, 13);
      buf.copy(frame, DSHF_HEADER_BYTES, start, start + length);
      frames.push(frame);
    }
    return frames;
  }

  decode(frame) {
    const buf = Buffer.isBuffer(frame) ? frame : Buffer.from(frame);
    if (!DshfCodec.#isFragment(buf)) {
      if (buf.length > this.#limit) {
        throw new ProtocolError('Secure message exceeds the reassembly limit.', 'FRAME_TOO_LARGE');
      }
      return buf;
    }
    if (buf.length < DSHF_HEADER_BYTES || buf[4] !== DSHF_VERSION) {
      throw new ProtocolError('Secure fragment header is invalid.');
    }
    const messageId = buf.readUInt32BE(5);
    const index = buf.readUInt16BE(9);
    const total = buf.readUInt16BE(11);
    const totalBytes = buf.readUInt32BE(13);
    if (messageId === 0 || total < 2 || index >= total
      || totalBytes <= SECURE_FRAGMENT_CHUNK_BYTES || totalBytes > this.#limit
      || total !== Math.ceil(totalBytes / SECURE_FRAGMENT_CHUNK_BYTES)) {
      throw new ProtocolError('Secure fragment metadata is invalid.');
    }
    const remaining = totalBytes - index * SECURE_FRAGMENT_CHUNK_BYTES;
    const expected = Math.min(remaining, SECURE_FRAGMENT_CHUNK_BYTES);
    const chunk = buf.subarray(DSHF_HEADER_BYTES);
    if (chunk.length !== expected) throw new ProtocolError('Secure fragment length is invalid.');

    let assembly = this.#assemblies.get(messageId);
    if (!assembly) {
      let reserved = totalBytes;
      for (const existing of this.#assemblies.values()) reserved += existing.totalBytes;
      if (index !== 0 || this.#assemblies.size >= DSHF_MAX_IN_FLIGHT || reserved > MAX_ASSEMBLY_BYTES) {
        throw new ProtocolError('Secure fragment sequence is invalid.');
      }
      assembly = { total, totalBytes, chunks: [], received: 0 };
      this.#assemblies.set(messageId, assembly);
    }
    const chunksSoFar = assembly.received === 0 ? 0 : Math.ceil(assembly.received / SECURE_FRAGMENT_CHUNK_BYTES);
    if (assembly.total !== total || assembly.totalBytes !== totalBytes || index !== chunksSoFar) {
      this.#assemblies.delete(messageId);
      throw new ProtocolError('Secure fragment sequence is invalid.');
    }
    assembly.chunks.push(Buffer.from(chunk));
    assembly.received += chunk.length;
    if (index + 1 < total) return null;
    this.#assemblies.delete(messageId);
    if (assembly.received !== totalBytes) throw new ProtocolError('Secure message length is invalid.');
    return Buffer.concat(assembly.chunks, totalBytes);
  }

  reset() {
    this.#nextId = 1;
    this.#limit = MAX_SECURE_MESSAGE_BYTES;
    this.#assemblies.clear();
  }

  static #isFragment(buf) {
    return buf.length >= 4
      && buf[0] === DSHF_MAGIC[0] && buf[1] === DSHF_MAGIC[1]
      && buf[2] === DSHF_MAGIC[2] && buf[3] === DSHF_MAGIC[3];
  }
}

export function classifyControlClose(code, reason) {
  const normalized = String(reason ?? '').trim();
  const shutdown = (code === 4009 || code === 4001 || code === 1013) && normalized === 'server shutdown';
  const heartbeat = (code === 4009 && normalized === 'heartbeat timeout')
    || (code === 4001 && normalized === 'CONNECTION_FAILED');
  return {
    serverShutdown: shutdown,
    heartbeatTimeout: heartbeat,
    rediscoverGateway: code === 1013 && reason === 'rediscover gateway',
    retryable: shutdown || heartbeat || [1000, 1001, 1006, 1011, 1012, 1013].includes(code ?? 1006),
    replaced: code === 4003,
  };
}
