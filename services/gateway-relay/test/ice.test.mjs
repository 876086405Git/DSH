import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHmac } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import {
  computeProof,
  decodeKey32,
  generateX25519KeyPair,
  keyHash,
  toBase64Url,
  x25519SharedSecret,
} from '../src/crypto.js';
import {
  DEFAULT_TURN_TTL_SEC,
  MAX_TURN_TTL_SEC,
  MIN_TURN_TTL_SEC,
  buildIceServers,
  clampTurnTtlSec,
  parseIceConfig,
  parseStunUrls,
  parseTurnUrls,
} from '../src/ice.js';
import { createRelayServer } from '../src/server.js';

function openWs(url) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(url);
    ws.binaryType = 'arraybuffer';
    const messages = [];
    const waiters = [];
    let closedEvent = null;

    ws.addEventListener('message', (ev) => {
      const item = typeof ev.data === 'string'
        ? { isBinary: false, data: ev.data }
        : { isBinary: true, data: Buffer.from(ev.data) };
      if (waiters.length) waiters.shift().resolve(item);
      else messages.push(item);
    });
    ws.addEventListener('close', (ev) => {
      closedEvent = { code: ev.code, reason: ev.reason };
      while (waiters.length) waiters.shift().reject(new Error(`closed (${ev.code})`));
    });

    const handle = {
      sendJson(obj) { ws.send(JSON.stringify(obj)); },
      close(code = 1000, reason = '') { ws.close(code, reason); },
      nextMessage(timeoutMs = 3000) {
        if (messages.length) return Promise.resolve(messages.shift());
        if (closedEvent) return Promise.reject(new Error(`closed (${closedEvent.code})`));
        return new Promise((res, rej) => {
          const timer = setTimeout(() => rej(new Error('timeout waiting for message')), timeoutMs);
          waiters.push({
            resolve: (item) => { clearTimeout(timer); res(item); },
            reject: (err) => { clearTimeout(timer); rej(err); },
          });
        });
      },
      async nextJson(timeoutMs = 3000) {
        const msg = await this.nextMessage(timeoutMs);
        assert.equal(msg.isBinary, false);
        return JSON.parse(msg.data);
      },
    };

    ws.addEventListener('open', () => resolve(handle), { once: true });
    ws.addEventListener('error', () => {
      if (ws.readyState !== WebSocket.OPEN) reject(new Error(`ws connect failed: ${url}`));
    }, { once: true });
  });
}

async function registerHost(wsUrl, keyPair = generateX25519KeyPair()) {
  const id = keyHash(keyPair.publicKey);
  const pubB64 = toBase64Url(keyPair.publicKey);
  const conn = await openWs(`${wsUrl}/v1/host?id=${id}`);
  conn.sendJson({ type: 'register', v: 1, publicKey: pubB64 });
  const challenge = await conn.nextJson();
  const shared = x25519SharedSecret(keyPair.privateKey, decodeKey32(challenge.serverPublicKey));
  conn.sendJson({ type: 'prove', proof: computeProof(shared, challenge.nonce, pubB64) });
  const registered = await conn.nextJson();
  assert.equal(registered.type, 'registered');
  return { conn, id, registered };
}

test('buildIceServers handles empty, STUN-only, TURN+secret HMAC-SHA1, and TTL clamping', () => {
  assert.deepEqual(buildIceServers(), []);
  assert.deepEqual(buildIceServers({ turnUrls: ['turn:turn.example.com:3478'] }), []);
  assert.deepEqual(buildIceServers({ turnSecret: 'unused-without-urls' }), []);

  // Scheme validation
  assert.deepEqual(
    parseStunUrls('stun:stun.example.com:3478, stuns:stun2.example.com:5349, http://bad.example, stun:'),
    ['stun:stun.example.com:3478', 'stuns:stun2.example.com:5349'],
  );
  assert.deepEqual(
    parseTurnUrls('turn:turn.example.com:3478?transport=udp, turns:turn.example.com:5349?transport=tcp, stun:wrong:3478'),
    ['turn:turn.example.com:3478?transport=udp', 'turns:turn.example.com:5349?transport=tcp'],
  );
  assert.throws(() => parseStunUrls('https://not-stun.example', { strict: true }), /Invalid STUN_URLS/);
  assert.throws(() => parseTurnUrls('stun:not-turn.example:3478', { strict: true }), /Invalid TURN_URLS/);

  // TTL clamping
  assert.equal(clampTurnTtlSec(undefined), DEFAULT_TURN_TTL_SEC);
  assert.equal(clampTurnTtlSec(''), DEFAULT_TURN_TTL_SEC);
  assert.equal(clampTurnTtlSec(10), MIN_TURN_TTL_SEC);
  assert.equal(clampTurnTtlSec(500_000), MAX_TURN_TTL_SEC);
  assert.equal(clampTurnTtlSec('7200'), 7200);
  assert.equal(clampTurnTtlSec(-5), DEFAULT_TURN_TTL_SEC);
  assert.throws(() => parseIceConfig({ TURN_TTL_SEC: '0' }, { strict: true }), /Invalid TURN_TTL_SEC/);

  // STUN-only
  const stunOnly = buildIceServers({
    stunUrls: ['stun:stun.example.com:3478'],
    subject: 'AbCdEf0123456789',
    nowMs: 1_700_000_000_500,
  });
  assert.deepEqual(stunOnly, [{ urls: ['stun:stun.example.com:3478'] }]);
  assert.equal('username' in stunOnly[0], false);
  assert.equal('credential' in stunOnly[0], false);

  // STUN + coturn TURN HMAC-SHA1 credential
  const turnSecret = 'coturn-static-auth-secret-do-not-leak';
  const subject = 'AbCdEf012345_extra_chars_here';
  const nowMs = 1_700_000_000_900;
  const both = buildIceServers({
    stunUrls: 'stun:stun.example.com:3478',
    turnUrls: 'turn:turn.example.com:3478?transport=udp,turns:turn.example.com:5349?transport=tcp',
    turnSecret,
    turnTtlSec: 30, // clamped to 60
    subject,
    nowMs,
  });
  assert.equal(both.length, 2);
  assert.deepEqual(both[0], { urls: ['stun:stun.example.com:3478'] });

  const expectedUsername = `${Math.floor(nowMs / 1000) + 60}:AbCdEf012345`;
  const expectedCredential = createHmac('sha1', turnSecret).update(expectedUsername).digest('base64');
  assert.deepEqual(both[1], {
    urls: ['turn:turn.example.com:3478?transport=udp', 'turns:turn.example.com:5349?transport=tcp'],
    username: expectedUsername,
    credential: expectedCredential,
  });
  assert.equal(JSON.stringify(both).includes(turnSecret), false);
});

test('RelayServer omits iceServers when unconfigured and mints fresh TURN credentials per stream', async (t) => {
  // 1. Unconfigured: iceServers MUST be omitted from registered and ready
  const plain = createRelayServer({ host: '127.0.0.1', port: 0 });
  const plainInfo = await plain.start();
  t.after(() => plain.close());

  const h0 = await registerHost(plainInfo.wsUrl);
  assert.equal('iceServers' in h0.registered, false);
  const d0 = await openWs(`${plainInfo.wsUrl}/v1/dial?id=${h0.id}`);
  d0.sendJson({ type: 'dial', v: 1, target: h0.id });
  const inc0 = await h0.conn.nextJson();
  const a0 = await openWs(`${plainInfo.wsUrl}/v1/attach?id=${h0.id}`);
  a0.sendJson({ type: 'attach', v: 1, streamId: inc0.streamId, ticket: inc0.ticket });
  const [ra0, rd0] = await Promise.all([a0.nextJson(), d0.nextJson()]);
  assert.equal('iceServers' in ra0, false);
  assert.equal('iceServers' in rd0, false);
  d0.close();
  a0.close();
  h0.conn.close();

  // 2. Configured STUN + TURN with controllable clock
  let currentNowMs = 1_750_000_000_000;
  const secret = 'relay-turn-super-secret-value';
  const relay = createRelayServer({
    host: '127.0.0.1',
    port: 0,
    stunUrls: ['stun:stun.example.com:3478'],
    turnUrls: ['turn:turn.example.com:3478?transport=udp', 'turns:turn.example.com:5349?transport=tcp'],
    turnSecret: secret,
    turnTtlSec: 120,
    now: () => currentNowMs,
  });
  const info = await relay.start();
  t.after(() => relay.close());

  const host = await registerHost(info.wsUrl);
  assert.equal(Array.isArray(host.registered.iceServers), true);
  assert.equal(host.registered.iceServers.length, 2);
  assert.deepEqual(host.registered.iceServers[0], { urls: ['stun:stun.example.com:3478'] });
  const regUser = `${Math.floor(currentNowMs / 1000) + 120}:${host.id.slice(0, 12)}`;
  assert.equal(host.registered.iceServers[1].username, regUser);
  assert.equal(
    host.registered.iceServers[1].credential,
    createHmac('sha1', secret).update(regUser).digest('base64'),
  );
  assert.equal(JSON.stringify(host.registered).includes(secret), false);

  // Advance clock by 45s before stream 1 -> ready must mint fresh credentials
  currentNowMs += 45_000;
  const d1 = await openWs(`${info.wsUrl}/v1/dial?id=${host.id}`);
  d1.sendJson({ type: 'dial', v: 1, target: host.id });
  const inc1 = await host.conn.nextJson();
  const a1 = await openWs(`${info.wsUrl}/v1/attach?id=${host.id}`);
  a1.sendJson({ type: 'attach', v: 1, streamId: inc1.streamId, ticket: inc1.ticket });
  const [ra1, rd1] = await Promise.all([a1.nextJson(), d1.nextJson()]);

  const s1User = `${Math.floor(currentNowMs / 1000) + 120}:${host.id.slice(0, 12)}`;
  const s1Cred = createHmac('sha1', secret).update(s1User).digest('base64');
  for (const frame of [ra1, rd1]) {
    assert.equal(frame.type, 'ready');
    assert.equal(frame.streamId, inc1.streamId);
    assert.equal(frame.iceServers.length, 2);
    assert.equal(frame.iceServers[1].username, s1User);
    assert.equal(frame.iceServers[1].credential, s1Cred);
    assert.equal(JSON.stringify(frame).includes(secret), false);
  }
  assert.notEqual(ra1.iceServers[1].username, host.registered.iceServers[1].username);

  // Advance clock another 30s for stream 2 -> freshly minted again
  currentNowMs += 30_000;
  const d2 = await openWs(`${info.wsUrl}/v1/dial?id=${host.id}`);
  d2.sendJson({ type: 'dial', v: 1, target: host.id });
  const inc2 = await host.conn.nextJson();
  const a2 = await openWs(`${info.wsUrl}/v1/attach?id=${host.id}`);
  a2.sendJson({ type: 'attach', v: 1, streamId: inc2.streamId, ticket: inc2.ticket });
  const [ra2, rd2] = await Promise.all([a2.nextJson(), d2.nextJson()]);
  assert.notEqual(ra2.iceServers[1].username, ra1.iceServers[1].username);
  assert.deepEqual(ra2.iceServers, rd2.iceServers);

  d1.close();
  a1.close();
  d2.close();
  a2.close();
  host.conn.close();
});

test('CLI wires STUN/TURN env vars without leaking TURN_SECRET and rejects invalid schemes', async (t) => {
  const binPath = fileURLToPath(new URL('../bin/dsh-go-relay.js', import.meta.url));
  const turnSecret = 'cli-turn-secret-never-appear-in-logs';
  const child = spawn(process.execPath, [binPath], {
    env: {
      ...process.env,
      HOST: '127.0.0.1',
      PORT: '0',
      STUN_URLS: 'stun:stun.example.com:3478',
      TURN_URLS: 'turn:turn.example.com:3478?transport=udp',
      TURN_SECRET: turnSecret,
      TURN_TTL_SEC: '300',
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  t.after(() => {
    if (child.exitCode === null) child.kill();
  });

  const line = await new Promise((resolve, reject) => {
    let out = '';
    const timer = setTimeout(() => reject(new Error(`CLI startup timeout: ${out}`)), 5000);
    child.stdout.on('data', (chunk) => {
      out += chunk.toString('utf8');
      if (out.includes('\n')) {
        clearTimeout(timer);
        resolve(out.trim());
      }
    });
    child.once('exit', (code) => {
      clearTimeout(timer);
      reject(new Error(`CLI exited early (${code}): ${out}`));
    });
  });

  assert.equal(line.includes(turnSecret), false, 'TURN_SECRET must never appear in logs');
  assert.match(line, /ice=stun\+turn/);
  const match = line.match(/http:\/\/127\.0\.0\.1:(\d+)/);
  assert.ok(match);

  const host = await registerHost(`ws://127.0.0.1:${match[1]}`);
  assert.equal(host.registered.iceServers.length, 2);
  assert.equal(JSON.stringify(host.registered).includes(turnSecret), false);
  host.conn.close();

  // Invalid STUN_URLS scheme exits with code 2
  const badExit = await new Promise((resolve) => {
    const bad = spawn(process.execPath, [binPath], {
      env: { ...process.env, HOST: '127.0.0.1', PORT: '0', STUN_URLS: 'http://not-stun.example' },
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    bad.once('exit', (code) => resolve(code));
  });
  assert.equal(badExit, 2);
});
