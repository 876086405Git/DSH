import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import worker from '../src/index';
import { resetBetaCache } from '../src/beta';
import { CHANNEL_PREFIX, KEY_PREFIX, channelId, keyId, resetChannelMemo } from '../src/beta-auth';
import { makeCtx, makeEnv } from './fakes';

const SECRET = 'synthetic-beta-secret-0123456789abcdef';
const KEY = 'dsh-k7m3x9qp';
const TOKEN = 'dshc_' + 'A'.repeat(43);

beforeEach(() => {
  resetBetaCache();
  resetChannelMemo();
  vi.spyOn(console, 'log').mockImplementation(() => {});
});
afterEach(() => vi.restoreAllMocks());

async function seeded() {
  const state = makeEnv({ BETA_SECRET: SECRET });
  const grant = JSON.stringify({ label: 'synthetic' });
  state.kv.values.set(KEY_PREFIX + await keyId(SECRET, KEY), grant);
  state.kv.values.set(CHANNEL_PREFIX + await channelId(TOKEN), grant);
  state.bucket.objects.set('beta/update.json', {
    bytes: new TextEncoder().encode(JSON.stringify({ version: '1.0.0',
      assets: { arm64: { name: 'dsh-go-1.0.0-arm64.apk', size: 1234, sha256: 'ab'.repeat(32) } } })),
    uploaded: new Date(), customMetadata: {},
  });
  return state;
}

const unlock = (env: ReturnType<typeof makeEnv>['env'], key = KEY) => worker.fetch(
  new Request('https://go.dshtui.com/beta/api/unlock', { method: 'POST',
    headers: { 'Content-Type': 'application/json', 'CF-Connecting-IP': '198.51.100.29' },
    body: JSON.stringify({ key, lang: 'en' }),
  }), env, makeCtx().ctx,
);

it('rejects a grant store outage without locking a correct key out after recovery', async () => {
  const { env, kv } = await seeded();
  kv.failReads = true;
  const failures = [];
  for (let i = 0; i < 6; i++) {
    const response = await unlock(env);
    failures.push([response.status, await response.json()]);
  }
  kv.failReads = false;
  expect((await unlock(env)).status).toBe(200);
  expect(failures).toEqual(Array.from({ length: 6 }, () => [403, { error: 'invalid_key' }]));
});

it('still locks out six genuinely unknown keys, including a later correct key', async () => {
  const { env } = await seeded();
  const statuses = [];
  for (let i = 0; i < 6; i++) statuses.push((await unlock(env, 'dsh-zzzzzzzz')).status);
  expect(statuses).toEqual([403, 403, 403, 403, 403, 429]);
  const blocked = await unlock(env);
  expect(blocked.status).toBe(429);
  expect(blocked.headers.get('Retry-After')).toBe('600');
});

it('denies a cold channel during a grant store outage without caching that failure', async () => {
  const { env, kv } = await seeded();
  const check = () => worker.fetch(new Request('https://go.dshtui.com/beta/update.json', {
    headers: { Authorization: 'Bearer ' + TOKEN },
  }), env, makeCtx().ctx);
  kv.failReads = true;
  expect((await check()).status).toBe(401);
  kv.failReads = false;
  expect((await check()).status).toBe(200);
});
