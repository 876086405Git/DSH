import test from 'node:test';
import assert from 'node:assert/strict';
import {
  KEY_HASH_RE,
  computeProof,
  constantTimeEqual,
  decodeKey32,
  generateX25519KeyPair,
  isKeyHash,
  keyHash,
  publicKeyOf,
  toBase64Url,
  x25519SharedSecret,
} from '../src/crypto.js';

test('X25519 keypair, publicKeyOf, and shared secret symmetry', () => {
  const a = generateX25519KeyPair();
  const b = generateX25519KeyPair();
  assert.equal(a.privateKey.length, 32);
  assert.equal(a.publicKey.length, 32);
  assert.deepEqual(publicKeyOf(a.privateKey), a.publicKey);

  const s1 = x25519SharedSecret(a.privateKey, b.publicKey);
  const s2 = x25519SharedSecret(b.privateKey, a.publicKey);
  assert.ok(s1 && s2);
  assert.equal(s1.length, 32);
  assert.deepEqual(s1, s2);
});

test('x25519SharedSecret rejects low-order all-zero public key', () => {
  const a = generateX25519KeyPair();
  const zero = Buffer.alloc(32, 0);
  assert.equal(x25519SharedSecret(a.privateKey, zero), null);
});

test('keyHash and decodeKey32 enforce 32-byte canonical base64url', () => {
  const { publicKey } = generateX25519KeyPair();
  const pubB64 = toBase64Url(publicKey);
  const hash = keyHash(publicKey);

  assert.match(hash, KEY_HASH_RE);
  assert.equal(isKeyHash(hash), true);
  assert.deepEqual(decodeKey32(pubB64), publicKey);

  // Padded, wrong length, bad chars, and non-canonical trailing bits must be rejected.
  assert.equal(decodeKey32(`${pubB64}=`), null);
  assert.equal(decodeKey32(pubB64.slice(0, 42)), null);
  assert.equal(decodeKey32(pubB64.replace(/.$/, '!')), null);
  const nonCanonical = `${'A'.repeat(42)}B`; // 256th bit set in trailing padding bits
  assert.equal(decodeKey32(nonCanonical), null);
});

test('computeProof binds domain, nonce, and publicKey', () => {
  const a = generateX25519KeyPair();
  const b = generateX25519KeyPair();
  const shared = x25519SharedSecret(a.privateKey, b.publicKey);
  const pub = toBase64Url(a.publicKey);

  const p1 = computeProof(shared, 'nonce-1', pub);
  const p2 = computeProof(shared, 'nonce-1', pub);
  const p3 = computeProof(shared, 'nonce-2', pub);
  assert.equal(p1, p2);
  assert.notEqual(p1, p3);
  assert.match(p1, KEY_HASH_RE);
});

test('constantTimeEqual handles arbitrary lengths and non-strings safely', () => {
  assert.equal(constantTimeEqual('secret-token', 'secret-token'), true);
  assert.equal(constantTimeEqual('secret-token', 'secret-token-2'), false);
  assert.equal(constantTimeEqual('secret-token', 'short'), false);
  assert.equal(constantTimeEqual('', ''), true);
  assert.equal(constantTimeEqual(undefined, 'a'), false);
  assert.equal(constantTimeEqual(null, null), false);
});
