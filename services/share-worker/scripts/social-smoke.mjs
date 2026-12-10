#!/usr/bin/env node
// Read-only checks after deployment. Only GETs; no identities or credentials.
//   npm run smoke:social
//   node scripts/social-smoke.mjs http://127.0.0.1:8787
// A missing card is healthy. This does not exercise signed writes or Noise mail.

import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';

const defaults = ['https://go.chimneys.ai', 'https://go.dshtui.com'];
// Reuse one lookup instead of opening a new mailbox object on every run.
const fishId = '00000000000000000000';
const check = (ok, message) => { if (!ok) throw new Error(message); };
// Cards whose island proof doesn't verify against the app's pinned key lose their island.
const islandKey = readFileSync(new URL('../../../app/lib/companion/social/social_card_codec.dart', import.meta.url), 'utf8')
  .match(/socialIslandPublicKey = '([A-Za-z0-9_-]{43})'/)[1];
const integer = value => Number.isSafeInteger(value) && value >= 0;
async function json(response) {
  check((response.headers.get('content-type') ?? '').includes('application/json'), 'expected JSON content type');
  try { return await response.json(); }
  catch { throw new Error('invalid JSON response'); }
}
const status = (response, expected = 200) => check(response.status === expected, `expected HTTP ${expected}, got ${response.status}`);

const checks = [
  ['/api/workshop/v1/capabilities', async response => {
    status(response);
    const value = await json(response);
    check(value?.schema === 1 && typeof value.features?.uploads === 'boolean'
      && typeof value.features?.companion === 'boolean', 'invalid capabilities');
  }],
  ['/api/ocean/v1/pulse', async response => {
    status(response);
    const value = await json(response);
    check(integer(value?.online) && integer(value?.today) && integer(value?.at)
      && value.online <= value.today, 'invalid pulse counts');
    check(response.headers.get('cache-control') === 'public, max-age=15', 'invalid pulse cache policy');
  }],
  [`/api/fish/v1/${fishId}/card`, async response => {
    check(response.status === 200 || response.status === 404, `expected HTTP 200 or 404, got ${response.status}`);
    const value = await json(response);
    check(response.status === 404 ? value?.error === 'not_found'
      : value?.schema === 'dsh.fish.card.v2' && value.fishId === fishId, 'invalid card response');
  }],
  [`/api/fish/v1/${fishId}/mail`, async response => {
    status(response, 401);
    check((await json(response))?.error === 'bad_signature', 'unsigned mailbox read was not rejected');
  }],
  ['/api/island/v1/attest-key', async response => {
    status(response);
    const value = await json(response);
    check(value?.keyId === 'island-v1', 'invalid island key id');
    check(value.publicKey === islandKey, 'island public key differs from the one pinned in the app');
  }],
  ['/api/github/stars', async response => {
    status(response);
    check(integer((await json(response))?.stars), 'invalid star count');
  }],
  ['/f', async response => {
    status(response);
    check((response.headers.get('content-type') ?? '').includes('text/html'), 'expected HTML content type');
    for (const [header, value] of Object.entries({
      'cache-control': 'no-store', 'referrer-policy': 'no-referrer',
      'x-content-type-options': 'nosniff', 'x-frame-options': 'DENY',
      'cross-origin-opener-policy': 'same-origin',
      'strict-transport-security': 'max-age=31536000',
      'permissions-policy': 'camera=(), microphone=(), geolocation=(), payment=(), usb=()',
    })) check(response.headers.get(header) === value, `invalid ${header}`);
    const csp = (response.headers.get('content-security-policy') ?? '').split(';').map(part => part.trim());
    for (const directive of ['default-src', 'base-uri', 'form-action', 'frame-ancestors']) {
      check(csp.find(part => part.startsWith(directive + ' ')) === `${directive} 'none'`, `invalid CSP ${directive}`);
    }
    const scripts = [...(await response.text()).matchAll(/<script>([\s\S]*?)<\/script>/g)];
    check(scripts.length === 1, 'expected one invitation script');
    const hash = createHash('sha256').update(scripts[0][1]).digest('base64');
    check(csp.find(part => part.startsWith('script-src ')) === `script-src 'sha256-${hash}'`, 'invitation script does not match CSP hash');
  }],
];

async function main() {
  const args = process.argv.slice(2);
  const origins = (args.length ? args : defaults).map(value => {
    const url = new URL(value);
    check(['http:', 'https:'].includes(url.protocol) && !url.username && !url.password
      && url.pathname === '/' && !url.search && !url.hash, 'expected an HTTP(S) origin without credentials, path, query or fragment');
    return url.origin;
  });
  let failures = 0;
  for (const origin of origins) {
    for (const [path, inspect] of checks) {
      let response;
      try {
        response = await fetch(origin + path, { method: 'GET', redirect: 'manual', signal: AbortSignal.timeout(15_000) });
        await inspect(response);
        console.log(`ok - ${origin}${path} (${response.status})`);
      } catch (error) {
        failures++;
        console.error(`not ok - ${origin}${path}: ${response ? error.message : 'request failed or timed out'}`);
      } finally {
        if (response?.body && !response.bodyUsed) await response.body.cancel().catch(() => {});
      }
    }
  }
  console.log(`social smoke: ${failures}/${origins.length * checks.length} checks failed`);
  process.exitCode = failures ? 1 : 0;
}

main().catch(() => {
  console.error('usage: node scripts/social-smoke.mjs [HTTP(S)-origin ...]');
  process.exitCode = 2;
});
