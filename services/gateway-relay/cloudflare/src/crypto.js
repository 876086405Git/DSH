// Pure Web Crypto primitives for dsh-go-relay/1 (zero Node builtins; runs on Cloudflare Workers & Node 22).
// Uses the same raw-key PKCS8/SPKI DER wrappers as services/gateway-relay/src/crypto.js.

export const PROTOCOL = 'dsh-go-relay/1';
export const KEY_HASH_RE = /^[A-Za-z0-9_-]{43}$/;

export const DEFAULT_TURN_TTL_SEC = 3600;
export const MIN_TURN_TTL_SEC = 60;
export const MAX_TURN_TTL_SEC = 86_400;

export const STUN_URL_RE = /^stuns?:[^\s\u0000-\u001f\u007f]+$/i;
export const TURN_URL_RE = /^turns?:[^\s\u0000-\u001f\u007f]+$/i;

// DER prefixes matching RFC 8410 raw 32-byte X25519 keys.
const PKCS8_X25519 = new Uint8Array([
  0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06,
  0x03, 0x2b, 0x65, 0x6e, 0x04, 0x22, 0x04, 0x20,
]);
const SPKI_X25519 = new Uint8Array([
  0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65,
  0x6e, 0x03, 0x21, 0x00,
]);

const utf8 = new TextEncoder();

function toBytes(input) {
  if (input instanceof Uint8Array) return input;
  if (input instanceof ArrayBuffer) return new Uint8Array(input);
  if (ArrayBuffer.isView(input)) return new Uint8Array(input.buffer, input.byteOffset, input.byteLength);
  return new Uint8Array(input);
}

function concatBytes(a, b) {
  const out = new Uint8Array(a.length + b.length);
  out.set(a, 0);
  out.set(b, a.length);
  return out;
}

export function toBase64(bytes) {
  const view = toBytes(bytes);
  let bin = '';
  for (let i = 0; i < view.length; i++) bin += String.fromCharCode(view[i]);
  return btoa(bin);
}

export function toBase64Url(bytes) {
  return toBase64(bytes).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function fromBase64Url(value) {
  if (typeof value !== 'string') return null;
  const padLen = (4 - (value.length % 4)) % 4;
  const b64 = value.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat(padLen);
  let bin;
  try {
    bin = atob(b64);
  } catch {
    return null;
  }
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

export function isKeyHash(value) {
  return typeof value === 'string' && KEY_HASH_RE.test(value);
}

/** Decodes a canonical unpadded 32-byte base64url string, or returns null. */
export function decodeKey32(value) {
  if (!isKeyHash(value)) return null;
  const bytes = fromBase64Url(value);
  if (!bytes || bytes.length !== 32 || toBase64Url(bytes) !== value) return null;
  return bytes;
}

/** `base64urlNoPad(SHA256(publicKey32))`. */
export async function keyHash(publicKey) {
  const digest = await crypto.subtle.digest('SHA-256', toBytes(publicKey));
  return toBase64Url(new Uint8Array(digest));
}

/** Generates a raw 32-byte X25519 `{ privateKey, publicKey }` pair via Web Crypto. */
export async function generateX25519KeyPair() {
  const kp = await crypto.subtle.generateKey({ name: 'X25519' }, true, ['deriveBits']);
  const [pkcs8, spki] = await Promise.all([
    crypto.subtle.exportKey('pkcs8', kp.privateKey),
    crypto.subtle.exportKey('spki', kp.publicKey),
  ]);
  return {
    privateKey: new Uint8Array(pkcs8).slice(-32),
    publicKey: new Uint8Array(spki).slice(-32),
  };
}

/** Computes 32-byte X25519 shared secret; returns null for invalid or low-order (all-zero) keys. */
export async function x25519SharedSecret(privateKey, publicKey) {
  try {
    const privRaw = toBytes(privateKey);
    const pubRaw = toBytes(publicKey);
    if (privRaw.length !== 32 || pubRaw.length !== 32) return null;
    const [privKey, pubKey] = await Promise.all([
      crypto.subtle.importKey('pkcs8', concatBytes(PKCS8_X25519, privRaw), { name: 'X25519' }, false, ['deriveBits']),
      crypto.subtle.importKey('spki', concatBytes(SPKI_X25519, pubRaw), { name: 'X25519' }, false, []),
    ]);
    const bits = new Uint8Array(
      await crypto.subtle.deriveBits({ name: 'X25519', public: pubKey }, privKey, 256),
    );
    if (bits.length !== 32 || bits.every((b) => b === 0)) return null;
    return bits;
  } catch {
    return null;
  }
}

export async function computeProof(sharedSecret, nonce, publicKeyB64u) {
  const key = await crypto.subtle.importKey(
    'raw',
    toBytes(sharedSecret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const mac = await crypto.subtle.sign(
    'HMAC',
    key,
    utf8.encode(`${PROTOCOL}:register:${nonce}:${publicKeyB64u}`),
  );
  return toBase64Url(new Uint8Array(mac));
}

export function randomToken(bytes) {
  const buf = new Uint8Array(bytes);
  crypto.getRandomValues(buf);
  return toBase64Url(buf);
}

/** Constant-time string comparison via SHA-256 digest so variable lengths never leak. */
export async function constantTimeEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string') return false;
  const [da, db] = await Promise.all([
    crypto.subtle.digest('SHA-256', utf8.encode(a)),
    crypto.subtle.digest('SHA-256', utf8.encode(b)),
  ]);
  if (typeof crypto.subtle.timingSafeEqual === 'function') {
    return crypto.subtle.timingSafeEqual(da, db);
  }
  const ua = new Uint8Array(da);
  const ub = new Uint8Array(db);
  let diff = 0;
  for (let i = 0; i < ua.length; i++) diff |= ua[i] ^ ub[i];
  return diff === 0;
}

export function parseIceUrls(input, schemeRe) {
  const rawItems = Array.isArray(input)
    ? input
    : typeof input === 'string'
      ? input.split(',')
      : [];
  const urls = [];
  for (const raw of rawItems) {
    if (typeof raw !== 'string') continue;
    const item = raw.trim();
    if (!item || !schemeRe.test(item)) continue;
    urls.push(item);
  }
  return urls;
}

export function parseStunUrls(input) {
  return parseIceUrls(input, STUN_URL_RE);
}

export function parseTurnUrls(input) {
  return parseIceUrls(input, TURN_URL_RE);
}

export function clampTurnTtlSec(value) {
  if (value === undefined || value === null || value === '') return DEFAULT_TURN_TTL_SEC;
  const n = Number(value);
  if (!Number.isInteger(n) || n <= 0) return DEFAULT_TURN_TTL_SEC;
  return Math.min(MAX_TURN_TTL_SEC, Math.max(MIN_TURN_TTL_SEC, n));
}

export function parseIceConfig(env = {}) {
  return {
    stunUrls: parseStunUrls(env?.STUN_URLS),
    turnUrls: parseTurnUrls(env?.TURN_URLS),
    turnSecret: typeof env?.TURN_SECRET === 'string' && env.TURN_SECRET.length > 0
      ? env.TURN_SECRET
      : null,
    turnTtlSec: clampTurnTtlSec(env?.TURN_TTL_SEC),
  };
}

/**
 * Pure Web Crypto coturn REST ephemeral ICE server builder (`HMAC-SHA1` + standard base64).
 * Returns `[]` when neither STUN nor TURN+secret is configured.
 */
export async function buildIceServers({
  stunUrls,
  turnUrls,
  turnSecret,
  turnTtlSec,
  subject,
  nowMs,
} = {}) {
  const servers = [];
  const stun = parseStunUrls(stunUrls);
  if (stun.length > 0) {
    servers.push({ urls: stun });
  }
  const turn = parseTurnUrls(turnUrls);
  const secret = typeof turnSecret === 'string' && turnSecret.length > 0 ? turnSecret : null;
  if (turn.length > 0 && secret) {
    const ttlSec = clampTurnTtlSec(turnTtlSec);
    const now = Number.isFinite(nowMs) ? nowMs : Date.now();
    const expiry = Math.floor(now / 1000) + ttlSec;
    const safeSubject = String(subject ?? '').replace(/[^A-Za-z0-9_-]/g, '').slice(0, 12) || 'relay';
    const username = `${expiry}:${safeSubject}`;
    const key = await crypto.subtle.importKey(
      'raw',
      utf8.encode(secret),
      { name: 'HMAC', hash: 'SHA-1' },
      false,
      ['sign'],
    );
    const mac = await crypto.subtle.sign('HMAC', key, utf8.encode(username));
    const credential = toBase64(new Uint8Array(mac));
    servers.push({ urls: turn, username, credential });
  }
  return servers;
}
