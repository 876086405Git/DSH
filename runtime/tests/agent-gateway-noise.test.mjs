// The Noise implementation against the vectors of packages/dsh_remote (the Dart side checks the same file).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { generateKey, NoiseSession } from '../agent-host/lib/gateway/noise.js';

const b64 = text => Buffer.from(text, 'base64url');
const { vectors: [vector] } = JSON.parse(readFileSync(new URL('../../packages/dsh_remote/test/fixtures/noise-ik.json', import.meta.url), 'utf8'));
const { staticKeys: { initiator: ini, responder: res }, ephemeralPrivateKeys: eph, handshake, transport } = vector;
const pair = () => {
  const prologue = b64(vector.prologue.bytes);
  return [
    new NoiseSession({ initiator: true, privateKey: b64(ini.privateKey), remotePublicKey: b64(res.publicKey), prologue, ephemeral: b64(eph.initiator) }),
    new NoiseSession({ initiator: false, privateKey: b64(res.privateKey), prologue, ephemeral: b64(eph.responder) }),
  ];
};

test('noise: the golden handshake and transport messages match byte for byte', () => {
  const [client, host] = pair();
  const one = client.writeHandshake(b64(handshake.message1.payload));
  assert.equal(one.toString('base64url'), handshake.message1.message);
  assert.equal(host.readHandshake(one).toString('base64url'), handshake.message1.payload);
  assert.equal(host.remoteStatic.toString('base64url'), ini.publicKey);
  const two = host.writeHandshake(b64(handshake.message2.payload));
  assert.equal(two.toString('base64url'), handshake.message2.message);
  assert.equal(client.readHandshake(two).toString('base64url'), handshake.message2.payload);
  for (const step of transport) {
    const [from, to] = step.sender === 'initiator' ? [client, host] : [host, client];
    const sealed = from.encrypt(b64(step.plaintext));
    assert.equal(sealed.toString('base64url'), step.ciphertext);
    assert.deepEqual(to.decrypt(sealed), b64(step.plaintext));
  }
  assert.deepEqual(client.counters, { sending: 2, receiving: 1 });
});

test('noise: tampering, replay, other prologue and a wrong host key fail', () => {
  const [client, host] = pair();
  host.readHandshake(client.writeHandshake());
  client.readHandshake(host.writeHandshake());
  const a = client.encrypt(Buffer.from('first'));
  assert.deepEqual(host.decrypt(a), Buffer.from('first'));
  assert.throws(() => host.decrypt(a), { code: 'NOISE_DECRYPT_FAILED' });
  const forged = client.encrypt(Buffer.from('second'));
  forged[0] ^= 1;
  assert.throws(() => host.decrypt(forged), { code: 'NOISE_DECRYPT_FAILED' });

  const [other] = pair(), stranger = generateKey();
  const rival = new NoiseSession({ initiator: false, privateKey: stranger.privateKey, prologue: b64(vector.prologue.bytes) });
  assert.throws(() => rival.readHandshake(other.writeHandshake()), { code: 'NOISE_DECRYPT_FAILED' });
  const [, third] = pair(), changed = new NoiseSession({ initiator: true, privateKey: b64(ini.privateKey), remotePublicKey: b64(res.publicKey), prologue: Buffer.from('another') });
  assert.throws(() => third.readHandshake(changed.writeHandshake()), { code: 'NOISE_DECRYPT_FAILED' });
  assert.throws(() => host.writeHandshake(), { code: 'NOISE_HANDSHAKE_ORDER' });
});

// ── the vectors for the Dart side (fixtures/gateway/v1.json) ───────────────────

import { writeFileSync } from 'node:fs';
import { fingerprint } from '../agent-host/lib/gateway/gateway.js';
import { CREDIT, DATA, END, frame, OPEN, PING, PONG, RESET } from '../agent-host/lib/gateway/wire.js';

const FIXTURE = new URL('./fixtures/gateway/v1.json', import.meta.url);
const bytes = start => Buffer.from(Array.from({ length: 32 }, (_, i) => (start + i) & 255));
const u = value => value.toString('base64url');

function vectors() {
  const prologue = Buffer.from('dsh-go-gateway/1');
  const keys = { initiator: bytes(0x10), responder: bytes(0x50) }, ephemeral = { initiator: bytes(0x90), responder: bytes(0xd0) };
  const publicOf = side => new NoiseSession({ initiator: true, privateKey: keys[side], remotePublicKey: bytes(1), prologue }).s.publicKey;
  const run = (hello, reply) => {
    const client = new NoiseSession({ initiator: true, privateKey: keys.initiator, remotePublicKey: publicOf('responder'), prologue, ephemeral: ephemeral.initiator });
    const host = new NoiseSession({ initiator: false, privateKey: keys.responder, prologue, ephemeral: ephemeral.responder });
    const one = client.writeHandshake(Buffer.from(hello)); host.readHandshake(one);
    const two = host.writeHandshake(Buffer.from(reply)); client.readHandshake(two);
    return { client, host, hello, reply, message1: u(one), message2: u(two), framed1: frame(one).toString('hex'), framed2: frame(two).toString('hex') };
  };
  const hello = JSON.stringify({ v: 1, name: 'Phone', platform: 'android', pair: 'cGFpci1zZWNyZXQtMTIzNA' });
  const reply = JSON.stringify({ v: 1, name: 'Desk', id: fingerprint(publicOf('responder')), platform: 'win32', version: '0.1.0', token: 'host-token' });
  const ok = run(hello, reply), refused = run(JSON.stringify({ v: 1, name: 'Phone', platform: 'android' }), JSON.stringify({ v: 1, error: 'unknown' }));
  const header = (type, stream, content = Buffer.alloc(0)) => {
    const out = Buffer.alloc(5);
    out.writeUInt8(type, 0);
    out.writeUInt32BE(stream, 1);
    return Buffer.concat([out, content]);
  };
  const credit = Buffer.alloc(4); credit.writeUInt32BE(65536);
  const steps = [
    ['initiator', 'open agents', header(OPEN, 1, Buffer.from('{"service":"agents"}'))],
    ['initiator', 'data', header(DATA, 1, Buffer.from('GET /dsh-go/v1/gateway HTTP/1.1\r\n\r\n'))],
    ['responder', 'credit', header(CREDIT, 1, credit)],
    ['responder', 'open hive', header(OPEN, 2, Buffer.from('{"service":"hive"}'))],
    ['initiator', 'end', header(END, 1)],
    ['responder', 'reset', header(RESET, 2, Buffer.from('refused'))],
    ['initiator', 'ping', header(PING, 0)],
    ['responder', 'pong', header(PONG, 0)],
  ];
  const transport = steps.map(([sender, name, plain]) => {
    const [from, to] = sender === 'initiator' ? [ok.client, ok.host] : [ok.host, ok.client];
    const sealed = from.encrypt(plain);
    assert.deepEqual(to.decrypt(sealed), plain);
    return { sender, name, plaintext: u(plain), ciphertext: u(sealed), framed: frame(sealed).toString('hex') };
  });
  return {
    fixtureFormat: 'dsh-go.gateway-vectors', fixtureFormatVersion: 1, suite: 'Noise_IK_25519_ChaChaPoly_SHA256', encoding: 'base64url-no-padding',
    note: 'Synthetic keys. The handshake payloads are the exact UTF-8 bytes of the JSON given. A message on the pipe is u16 big endian length + Noise message (framed, hex).',
    prologue: { text: 'dsh-go-gateway/1', bytes: u(prologue) },
    staticKeys: { initiator: { privateKey: u(keys.initiator), publicKey: u(publicOf('initiator')) }, responder: { privateKey: u(keys.responder), publicKey: u(publicOf('responder')) } },
    ephemeralPrivateKeys: { initiator: u(ephemeral.initiator), responder: u(ephemeral.responder) },
    ids: { note: 'id = first 16 hex digits of sha256(public key); the UDP discovery "find" is the same', initiator: fingerprint(publicOf('initiator')), responder: fingerprint(publicOf('responder')) },
    handshakes: [
      { name: 'paired', hello: ok.hello, reply: ok.reply, message1: ok.message1, message2: ok.message2, framed1: ok.framed1, framed2: ok.framed2 },
      { name: 'unknown device, host answers with an error and closes', hello: refused.hello, reply: refused.reply, message1: refused.message1, message2: refused.message2, framed1: refused.framed1, framed2: refused.framed2 },
    ],
    transportNote: 'continues the first handshake; plaintext is u8 type, u32 big endian stream, content (types: 0 open, 1 data, 2 end, 3 reset, 4 credit, 5 ping, 6 pong)',
    transport,
    link: {
      text: `dshgo://pair?v=1&k=${u(publicOf('responder'))}&s=cGFpci1zZWNyZXQtMTIzNA&n=Desk&a=192.168.1.20:47200,10.0.0.5:47200`,
      parsed: { v: 1, k: u(publicOf('responder')), s: 'cGFpci1zZWNyZXQtMTIzNA', n: 'Desk', a: ['192.168.1.20:47200', '10.0.0.5:47200'] },
    },
    discovery: { find: JSON.stringify({ dshgo: 1, find: fingerprint(publicOf('responder')) }), here: JSON.stringify({ dshgo: 1, here: fingerprint(publicOf('responder')), port: 47200 }) },
  };
}

test('noise: fixtures/gateway/v1.json holds the vectors this code produces', () => {
  const made = vectors();
  if (process.env.UPDATE_GATEWAY_FIXTURE) writeFileSync(FIXTURE, `${JSON.stringify(made, null, 2)}\n`);
  assert.deepEqual(JSON.parse(readFileSync(FIXTURE, 'utf8')), made);
});
