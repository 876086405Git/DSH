// Noise_IK_25519_ChaChaPoly_SHA256 on node:crypto. Same suite as
// packages/dsh_remote/lib/src/crypto/noise_ik.dart and checked against its golden vectors;
// the one difference is that a responder may learn the initiator's key from the first
// message instead of knowing it, so the gateway can tell a paired device from a stranger.
import {
  createCipheriv, createDecipheriv, createHash, createHmac, createPrivateKey, createPublicKey,
  diffieHellman, generateKeyPairSync,
} from 'node:crypto';

export const PROTOCOL = 'Noise_IK_25519_ChaChaPoly_SHA256';
export const MAX_MESSAGE = 65535;
const TAG = 16, DH = 32;
const PKCS8 = Buffer.from('302e020100300506032b656e04220420', 'hex');
const SPKI = Buffer.from('302a300506032b656e032100', 'hex');

export class NoiseError extends Error {
  constructor(code, message) { super(message); this.code = code; }
}

const privateObject = key => createPrivateKey({ key: Buffer.concat([PKCS8, key]), format: 'der', type: 'pkcs8' });
const publicObject = key => createPublicKey({ key: Buffer.concat([SPKI, key]), format: 'der', type: 'spki' });
const sha256 = data => createHash('sha256').update(data).digest();
const hmac = (key, ...data) => data.reduce((mac, part) => mac.update(part), createHmac('sha256', key)).digest();

/** A new X25519 key: `{ privateKey, publicKey }`, 32 bytes each. */
export function generateKey() {
  const { privateKey, publicKey } = generateKeyPairSync('x25519');
  return { privateKey: privateKey.export({ format: 'der', type: 'pkcs8' }).subarray(-32), publicKey: publicKey.export({ format: 'der', type: 'spki' }).subarray(-32) };
}

export function publicKeyOf(privateKey) {
  return createPublicKey(privateObject(privateKey)).export({ format: 'der', type: 'spki' }).subarray(-32);
}

export function dh(privateKey, publicKey) {
  const secret = diffieHellman({ privateKey: privateObject(privateKey), publicKey: publicObject(publicKey) });
  if (secret.every(byte => byte === 0)) throw new NoiseError('INVALID_KEY', 'low-order public key');
  return secret;
}

function hkdf(chain, material) {
  const temp = hmac(chain, material), first = hmac(temp, Buffer.from([1]));
  return [first, hmac(temp, first, Buffer.from([2]))];
}

class Cipher {
  nonce = 0;
  constructor(key) { this.key = key; }
  #iv() {
    // 32 zero bits, then the counter little endian.
    const iv = Buffer.alloc(12);
    iv.writeUInt32LE(this.nonce % 2 ** 32, 4);
    iv.writeUInt32LE(Math.floor(this.nonce / 2 ** 32), 8);
    return iv;
  }
  encrypt(ad, plain) {
    const cipher = createCipheriv('chacha20-poly1305', this.key, this.#iv(), { authTagLength: TAG });
    cipher.setAAD(ad);
    const sealed = Buffer.concat([cipher.update(plain), cipher.final(), cipher.getAuthTag()]);
    this.nonce++;
    return sealed;
  }
  decrypt(ad, sealed) {
    if (sealed.length < TAG) throw new NoiseError('NOISE_MESSAGE_INVALID', 'message shorter than its tag');
    try {
      const decipher = createDecipheriv('chacha20-poly1305', this.key, this.#iv(), { authTagLength: TAG });
      decipher.setAAD(ad);
      decipher.setAuthTag(sealed.subarray(-TAG));
      const plain = Buffer.concat([decipher.update(sealed.subarray(0, -TAG)), decipher.final()]);
      this.nonce++;
      return plain;
    } catch { throw new NoiseError('NOISE_DECRYPT_FAILED', 'message authentication failed'); }
  }
}

export class NoiseSession {
  /**
   * `initiator`: whether this side dials. `privateKey`, `remotePublicKey` (required to initiate; a
   * responder learns it as `remoteStatic`), `prologue`, `ephemeral` (a private key, for the vectors).
   */
  constructor({ initiator, privateKey, remotePublicKey, prologue, ephemeral }) {
    this.initiator = initiator;
    this.s = { privateKey, publicKey: publicKeyOf(privateKey) };
    this.seed = ephemeral;
    this.rs = initiator ? remotePublicKey : undefined;
    this.h = Buffer.from(PROTOCOL);
    this.ck = this.h;
    this.#mixHash(prologue);
    this.#mixHash(initiator ? remotePublicKey : this.s.publicKey);
    this.turn = 0;
    this.send = this.receive = undefined;
  }

  get complete() { return this.send !== undefined; }
  get remoteStatic() { return this.rs; }

  #mixHash(data) { this.h = sha256(Buffer.concat([this.h, data])); }
  #mixKey(material) {
    const [ck, key] = hkdf(this.ck, material);
    this.ck = ck;
    this.key = new Cipher(key);
  }
  #seal(plain) {
    const sealed = this.key.encrypt(this.h, plain);
    this.#mixHash(sealed);
    return sealed;
  }
  #open(sealed) {
    const plain = this.key.decrypt(this.h, sealed);
    this.#mixHash(sealed);
    return plain;
  }
  #order(writing) {
    if (this.complete || (this.turn === 0) !== (this.initiator === writing)) throw new NoiseError('NOISE_HANDSHAKE_ORDER', 'handshake message out of order');
  }

  /** Message 1 for the initiator, message 2 for the responder. */
  writeHandshake(payload = Buffer.alloc(0)) {
    this.#order(true);
    const e = this.seed ? { privateKey: this.seed, publicKey: publicKeyOf(this.seed) } : generateKey();
    this.#mixHash(e.publicKey);
    const parts = [e.publicKey];
    if (this.initiator) {
      this.#mixKey(dh(e.privateKey, this.rs));
      parts.push(this.#seal(this.s.publicKey));
      this.#mixKey(dh(this.s.privateKey, this.rs));
      this.e = e;
    } else {
      this.#mixKey(dh(e.privateKey, this.re));
      this.#mixKey(dh(e.privateKey, this.rs));
    }
    parts.push(this.#seal(payload));
    this.turn++;
    this.#finish();
    const message = Buffer.concat(parts);
    if (message.length > MAX_MESSAGE) throw new NoiseError('NOISE_MESSAGE_INVALID', 'handshake message too large');
    return message;
  }

  /** The payload of the other side's handshake message. */
  readHandshake(message) {
    this.#order(false);
    const least = this.initiator ? DH + TAG : DH + DH + 2 * TAG;
    if (message.length < least || message.length > MAX_MESSAGE) throw new NoiseError('NOISE_MESSAGE_INVALID', 'handshake message has the wrong size');
    this.re = Buffer.from(message.subarray(0, DH));
    this.#mixHash(this.re);
    let payload;
    if (this.initiator) {
      this.#mixKey(dh(this.e.privateKey, this.re));
      this.#mixKey(dh(this.s.privateKey, this.re));
      payload = this.#open(message.subarray(DH));
    } else {
      this.#mixKey(dh(this.s.privateKey, this.re));
      this.rs = this.#open(message.subarray(DH, 2 * DH + TAG));
      this.#mixKey(dh(this.s.privateKey, this.rs));
      payload = this.#open(message.subarray(2 * DH + TAG));
    }
    this.turn++;
    this.#finish();
    return payload;
  }

  #finish() {
    if (this.turn < 2) return;
    const [first, second] = hkdf(this.ck, Buffer.alloc(0)), one = new Cipher(first), two = new Cipher(second);
    [this.send, this.receive] = this.initiator ? [one, two] : [two, one];
  }

  /** At most 65519 bytes. */
  encrypt(plain) {
    if (!this.complete) throw new NoiseError('NOISE_NOT_READY', 'handshake is not complete');
    if (plain.length + TAG > MAX_MESSAGE) throw new NoiseError('NOISE_MESSAGE_INVALID', 'message too large');
    return this.send.encrypt(Buffer.alloc(0), plain);
  }

  decrypt(sealed) {
    if (!this.complete) throw new NoiseError('NOISE_NOT_READY', 'handshake is not complete');
    return this.receive.decrypt(Buffer.alloc(0), sealed);
  }

  /** Counters for the vectors: next nonce of each direction. */
  get counters() { return { sending: this.send?.nonce ?? 0, receiving: this.receive?.nonce ?? 0 }; }
}
