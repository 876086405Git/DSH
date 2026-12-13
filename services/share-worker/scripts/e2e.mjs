#!/usr/bin/env node
// End-to-end check against a running dshgo-share (local `wrangler dev` or the
// live domain):
//
//   upload a sample ciphertext → fetch it → decrypt with WebCrypto (here and
//   with site/share/viewer.js) → /c/<id> serves the viewer → /share/ is up →
//   / is the home page → delete with the token → the blob is 404.
//   Two fresh fish → hosted cards → opaque visit frames → signed reads/ACK → hidden cards.
//
//   node scripts/e2e.mjs https://go.chimneys.ai
//   node scripts/e2e.mjs http://127.0.0.1:8787 --admin-key-file <file>   (also checks admin delete)

import assert from 'node:assert/strict';
import { createHash, generateKeyPairSync, randomBytes, sign } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { gunzipSync, gzipSync } from 'node:zlib';

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, '../../..');

const b64url = (bytes) => Buffer.from(bytes).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

/** A conversation file: the app-written fixture when present, else a tiny one. */
export function sampleFile() {
  const fixture = join(repo, 'app/test/replay/fixtures/timeline.json');
  if (existsSync(fixture)) return JSON.parse(readFileSync(fixture, 'utf8')).file;
  return JSON.stringify({ dshgo: 2, kind: 'conversation', name: 'e2e', code: 'e2e' });
}

export async function seal(text, rawKey) {
  const key = await crypto.subtle.importKey('raw', rawKey, { name: 'AES-GCM' }, false, ['encrypt']);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, gzipSync(Buffer.from(text, 'utf8'))));
  const out = new Uint8Array(16 + ct.length);
  out.set([0x44, 0x53, 0x47, 0x31]);
  out.set(iv, 4);
  out.set(ct, 16);
  return out;
}

export async function open(bytes, rawKey) {
  assert.deepEqual([...bytes.slice(0, 4)], [0x44, 0x53, 0x47, 0x31]);
  const key = await crypto.subtle.importKey('raw', rawKey, { name: 'AES-GCM' }, false, ['decrypt']);
  const plain = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: bytes.slice(4, 16) }, key, bytes.slice(16));
  return gunzipSync(Buffer.from(plain)).toString('utf8');
}

export async function runSocial(base, { log = console.log } = {}) {
  base = base.replace(/\/+$/, '');
  const sha256 = (value) => createHash('sha256').update(value).digest('hex');
  const checked = async (response, status, label) => {
    const result = await response;
    assert.equal(result.status, status, `social ${label}`);
    return result;
  };
  const identity = (fishName) => {
    const { publicKey, privateKey } = generateKeyPairSync('ed25519');
    const signingKey = publicKey.export({ format: 'jwk' }).x;
    const id = sha256(Buffer.concat([Buffer.from('dsh.fish.id.v1\n'), Buffer.from(signingKey, 'base64url')])).slice(0, 20);
    const payload = { schema: 'dsh.fish.card.v2', fishId: id, signingKey,
      publicKey: generateKeyPairSync('x25519').publicKey.export({ format: 'jwk' }).x,
      fishName, ownerAlias: '', publicPersona: '远游', greetingLine: '你好', tags: [], whaleIsland: null, updatedAtMs: Date.now() };
    // This fixture has only scalar fields, an empty tags array, and a null island.
    const canonical = JSON.stringify(Object.fromEntries(Object.keys(payload).sort().map(key => [key, payload[key]])));
    const card = { ...payload, signature: sign(null, Buffer.from(canonical), privateKey).toString('base64url') };
    const url = (action) => `${base}/api/fish/v1/${id}/${action}`;
    let lastTime = 0;
    const request = (method, action, body) => {
      // Two identical GETs in one millisecond must still have distinct signatures.
      const time = lastTime = Math.max(Date.now(), lastTime + 1);
      const message = `dsh.fish.req.v1\n${method}\n${new URL(url(action)).pathname}\n${time}\n${sha256(body ?? '')}`;
      return fetch(url(action), { method, body, headers: {
        'X-Fish-Key': signingKey, 'X-Fish-Time': String(time),
        'X-Fish-Sig': sign(null, Buffer.from(message), privateKey).toString('base64url'),
      } });
    };
    return { card, url, request };
  };
  const fish = [identity('小汐'), identity('泡泡')];
  const inbox = async (target) => (await checked(target.request('GET', 'mail'), 200, 'read mail')).json();
  const exchange = async (target, label) => {
    // Test opaque transport at the frame ceiling. Noise interoperability is
    // exercised separately by fish-mail-e2e.dart; no plaintext is sent here.
    const bytes = randomBytes(8192);
    await checked(fetch(target.url('mail'), { method: 'POST', body: bytes }), 204, label);
    const { frames } = await inbox(target);
    assert.equal(frames.length, 1, `social ${label}: one delivered frame`);
    assert.equal(frames[0].body, bytes.toString('base64url'), `social ${label}: exact opaque bytes`);
    assert.match(frames[0].id, /^[0-9a-f-]{36}$/);
    assert.ok(Number.isSafeInteger(frames[0].at), 'relay timestamp');
    assert.deepEqual((await inbox(target)).frames, frames, 'reading does not remove mail');
    await checked(target.request('POST', 'mail/ack', JSON.stringify({ ids: [frames[0].id] })), 204, 'ack');
    assert.deepEqual((await inbox(target)).frames, [], 'ack removes the delivered frame');
    log(`ok - social ${label}: ${bytes.length} bytes delivered, retained until ACK`);
  };
  try {
    for (const target of fish) {
      await checked(target.request('PUT', 'card', JSON.stringify(target.card)), 204, 'host card');
      const card = await checked(fetch(target.url('card')), 200, 'get card');
      assert.deepEqual(await card.json(), target.card);
    }
    log('ok - social two fresh identities publish and read their signed cards');
    await exchange(fish[1], 'pair');
    await exchange(fish[0], 'pair_ok');
    for (const [target, label] of [
      [fish[1], 'visit_open G0'], [fish[0], 'visit_reply H0'],
      [fish[1], 'visit_reply G1'], [fish[0], 'visit_reply H1'],
      [fish[1], 'visit_end'], [fish[0], 'visit_decline'],
    ]) await exchange(target, label);
  } finally {
    await Promise.all(fish.map(async target => {
      await checked(target.request('DELETE', 'card'), 204, 'hide card');
      await checked(fetch(target.url('card')), 404, 'hidden card');
    }));
  }
  log('ok - social both temporary cards are hidden');
}

export async function run(base, { adminKey = null, log = console.log } = {}) {
  base = base.replace(/\/+$/, '');
  const step = (name) => log(`ok - ${name}`);
  const text = sampleFile();
  const rawKey = crypto.getRandomValues(new Uint8Array(32));
  const blob = await seal(text, rawKey);
  const post = (body, ttl = '7d', type = 'application/octet-stream') =>
    fetch(`${base}/api/v1/c?ttl=${ttl}`, { method: 'POST', body, headers: { 'Content-Type': type } });

  const bad = new Uint8Array(blob);
  bad[0] = 0x7b;
  assert.equal((await post(bad)).status, 400, 'bad magic');
  assert.equal((await post(blob, '7d', 'text/html')).status, 415, 'bad content type');
  step('refuses a blob that is not DSG1 or not octet-stream');

  const res = await post(blob);
  assert.equal(res.status, 201, `upload: ${res.status} ${await res.clone().text()}`);
  const { id, deleteToken, expiresAt } = await res.json();
  assert.match(id, /^[0-9A-J][0-9A-Za-z]{9}$/, 'a 7d id');
  assert.ok(deleteToken && expiresAt);
  const days = (Date.parse(expiresAt) - Date.now()) / 86_400_000;
  assert.ok(days > 6.9 && days < 7.1, `expires in ${days} days`);
  step(`upload → ${id} (expires ${expiresAt})`);

  const got = await fetch(`${base}/api/v1/c/${id}`);
  assert.equal(got.status, 200);
  assert.equal(got.headers.get('content-type'), 'application/octet-stream');
  assert.equal(got.headers.get('x-content-type-options'), 'nosniff');
  const bytes = new Uint8Array(await got.arrayBuffer());
  assert.deepEqual(bytes, blob);
  step(`fetch: ${bytes.length} bytes, octet-stream + nosniff`);

  assert.equal(await open(bytes, rawKey), text);
  step('decrypt with node WebCrypto');

  const viewerPath = join(repo, 'site/share/viewer.js');
  if (existsSync(viewerPath)) {
    await import(pathToFileURL(viewerPath).href);
    const V = globalThis.DshgoViewer;
    if (V?.decryptHosted) {
      assert.equal(await V.decryptHosted(bytes.buffer, b64url(rawKey)), text);
      const opened = await V.openFile(await V.decryptHosted(bytes.buffer, b64url(rawKey)));
      step(`decrypt + open with the share page's viewer.js: 「${opened.conversation.title}」, ${opened.conversation.entries.length} entries`);
    }
  }

  const page = await fetch(`${base}/c/${id}`);
  assert.equal(page.status, 200);
  assert.match(page.headers.get('content-type') ?? '', /text\/html/);
  const csp = page.headers.get('content-security-policy') ?? '';
  assert.match(csp, /default-src 'none'/);
  assert.match(csp, /connect-src 'self'/);
  assert.match(csp, /frame-ancestors 'none'/);
  assert.match(await page.text(), /dv-root/);
  step('/c/<id> serves the viewer with a strict CSP');

  const landing = await fetch(`${base}/share/`);
  assert.equal(landing.status, 200);
  assert.match(await landing.text(), /share\.js/);
  assert.equal((await fetch(`${base}/share/share.js`)).status, 200);
  step('/share/ is up');

  const home = await fetch(`${base}/`);
  assert.equal(home.status, 200);
  const homeCsp = home.headers.get('content-security-policy') ?? '';
  assert.match(homeCsp, /default-src 'none'/);
  assert.match(homeCsp, /frame-ancestors 'none'/);
  assert.doesNotMatch(homeCsp, /unsafe-eval/);
  assert.match(await home.text(), /<title>DSH Go/);
  const shot = await fetch(`${base}/assets/features/01-local-engine.webp`);
  assert.equal(shot.status, 200);
  assert.equal(shot.headers.get('content-type'), 'image/webp');
  assert.equal(shot.headers.get('cache-control'), 'public, max-age=3600');
  await shot.arrayBuffer();
  assert.match((await fetch(`${base}/app.js`)).headers.get('content-type') ?? '', /javascript/);
  step('/ is the home page, with its own CSP; its files are served at their own paths');

  const wrong = await fetch(`${base}/api/v1/c/${id}`, { method: 'DELETE', headers: { Authorization: `Bearer ${b64url(rawKey)}` } });
  assert.equal(wrong.status, 403);
  const del = await fetch(`${base}/api/v1/c/${id}`, { method: 'DELETE', headers: { Authorization: `Bearer ${deleteToken}` } });
  assert.equal(del.status, 204);
  assert.equal((await fetch(`${base}/api/v1/c/${id}`)).status, 404);
  step('delete with the token → 404');

  if (adminKey) {
    const res2 = await post(blob, 'forever');
    assert.equal(res2.status, 201);
    const second = await res2.json();
    assert.equal(second.expiresAt, null);
    const admin = await fetch(`${base}/api/v1/c/${second.id}`, { method: 'DELETE', headers: { 'X-Admin-Key': adminKey } });
    assert.equal(admin.status, 204);
    assert.equal((await fetch(`${base}/api/v1/c/${second.id}`)).status, 404);
    step('admin delete → 404');
  }
  await runSocial(base, { log });
  return { id };
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const base = process.argv[2];
  if (!base) {
    console.error('usage: node scripts/e2e.mjs <base-url> [--admin-key-file <file>]');
    process.exit(2);
  }
  const at = process.argv.indexOf('--admin-key-file');
  const adminKey = at > 0 ? readFileSync(process.argv[at + 1], 'utf8').trim() : null;
  run(base, { adminKey }).then(
    () => console.log('e2e: all passed'),
    (e) => {
      console.error('e2e: FAILED', e?.message ?? e);
      process.exit(1);
    },
  );
}
