// X25519 key derivation, keyHash, and HMAC proof primitives for dsh-go-relay/1.
// Uses the same raw-key PKCS8/SPKI DER wrappers as runtime/agent-host/lib/gateway/noise.js.
import {
  createHash, createHmac, createPrivateKey, createPublicKey,
  diffieHellman, generateKeyPairSync, randomBytes, timingSafeEqual,
} from 'node:crypto';

export const PROTOCOL = 'dsh-go-relay/1';
export const KEY_HASH_RE = /^[A-Za-z0-9_-]{43}$/;

const PKCS8_X25519 = Buffer.from('302e020100300506032b656e04220420', 'hex');
const SPKI_X25519 = Buffer.from('302a300506032b656e032100', 'hex');

const privateObject = (raw) => createPrivateKey({ key: Buffer.concat([PKCS8_X25519, raw]), format: 'der', type: 'pkcs8' });
const publicObject = (raw) => createPublicKey({ key: Buffer.concat([SPKI_X25519, raw]), format: 'der', type: 'spki' });

export function toBase64Url(bytes) {
  return Buffer.from(bytes).toString('base64url');
}

export function isKeyHash(value) {
  return typeof value === 'string' && KEY_HASH_RE.test(value);
}

/** Decodes a canonical unpadded 32-byte base64url string, or returns null. */
export function decodeKey32(value) {
  if (!isKeyHash(value)) return null;
  const buf = Buffer.from(value, 'base64url');
  if (buf.length !== 32 || buf.toString('base64url') !== value) return null;
  return buf;
}

/** `base64urlNoPad(SHA256(publicKey32))`. */
export function keyHash(publicKey) {
  return createHash('sha256').update(publicKey).digest('base64url');
}

/** Generates a raw 32-byte X25519 `{ privateKey, publicKey }` pair. */
export function generateX25519KeyPair() {
  const { privateKey, publicKey } = generateKeyPairSync('x25519');
  return {
    privateKey: privateKey.export({ format: 'der', type: 'pkcs8' }).subarray(-32),
    publicKey: publicKey.export({ format: 'der', type: 'spki' }).subarray(-32),
  };
}

export function publicKeyOf(privateKey) {
  return createPublicKey(privateObject(privateKey)).export({ format: 'der', type: 'spki' }).subarray(-32);
}

/** Computes 32-byte X25519 shared secret; returns null for invalid or low-order (all-zero) keys. */
export function x25519SharedSecret(privateKey, publicKey) {
  try {
    const secret = diffieHellman({ privateKey: privateObject(privateKey), publicKey: publicObject(publicKey) });
    if (secret.length !== 32 || secret.every((b) => b === 0)) return null;
    return secret;
  } catch {
    return null;
  }
}

export function computeProof(sharedSecret, nonce, publicKeyB64u) {
  return createHmac('sha256', sharedSecret)
    .update(`${PROTOCOL}:register:${nonce}:${publicKeyB64u}`)
    .digest('base64url');
}

export function randomToken(bytes) {
  return randomBytes(bytes).toString('base64url');
}

/** Constant-time string comparison via SHA-256 digest so variable lengths never leak or throw. */
export function constantTimeEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string') return false;
  return timingSafeEqual(
    createHash('sha256').update(a).digest(),
    createHash('sha256').update(b).digest(),
  );
}
