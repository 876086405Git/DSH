// MarketStats SQLite DO, Ed25519 request verification, anti-abuse guards,
// 14-day trending scores, Cron snapshot export with Whale Island creator lookup,
// passive Workshop download fallback, and /p/<pkg> stats display.
import { generateKeyPairSync, sign } from 'node:crypto';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

import worker, { MarketStats, WhaleIslandRegistry } from '../src/index';
import {
  MARKET_REACTION_TAGS,
  MARKET_STATS_OBJECT_NAME,
  MAX_DAILY_INSTALLS_PER_IP_ITEM,
  MAX_DAILY_LIKES_PER_IP_ITEM,
  STATS_R2_KEY,
  publishMarketStats,
} from '../src/market-stats';
import { resetStatsMemo } from '../src/stats';
import { REGISTRY_OBJECT_NAME } from '../src/whale-island';
import { makeCtx, makeEnv } from './fakes';
import { PetBucket } from './pet-market-fakes';
import { SqliteDoStorage } from './sqlite-do-storage';
import { metaFor, pet } from './workshop-fixtures';

const ORIGIN = 'https://go.chimneys.ai';
const DAY_MS = 86_400_000;
const BASE_TIME = Date.parse('2026-12-10T04:00:00.000Z'); // 2026-12-10 12:00 UTC+8

function b64url(bytes: Uint8Array): string {
  return Buffer.from(bytes).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function makeIdentity() {
  const { publicKey, privateKey } = generateKeyPairSync('ed25519');
  const spki = publicKey.export({ format: 'der', type: 'spki' });
  const rawPub = new Uint8Array(spki.subarray(spki.length - 32));
  return { pubKey: b64url(rawPub), privateKey };
}

async function signedRequest(
  id: ReturnType<typeof makeIdentity>,
  method: string,
  path: string,
  body?: unknown,
  opts: { timeSec?: number; ip?: string; extraHeaders?: Record<string, string> } = {},
): Promise<Request> {
  const timeSec = opts.timeSec ?? Math.floor(Date.now() / 1000);
  const rawBody = body === undefined ? '' : typeof body === 'string' ? body : JSON.stringify(body);
  const bodyBytes = new TextEncoder().encode(rawBody);
  const digest = await crypto.subtle.digest('SHA-256', bodyBytes);
  const bodyHash = Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, '0')).join('');
  const payload = Buffer.from(`dsh.market.req.v1\n${method}\n${path}\n${timeSec}\n${bodyHash}`, 'utf8');
  const sig = b64url(new Uint8Array(sign(null, payload, id.privateKey)));
  const headers: Record<string, string> = {
    'X-Market-Key': id.pubKey,
    'X-Market-Time': String(timeSec),
    'X-Market-Sig': sig,
    'CF-Connecting-IP': opts.ip ?? '198.51.100.10',
    ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}),
    ...opts.extraHeaders,
  };
  return new Request(`${ORIGIN}${path}`, { method, headers, ...(body !== undefined ? { body: rawBody } : {}) });
}

function makeStatsNamespace(nowFn: () => number) {
  const storage = Object.assign(new SqliteDoStorage(), { setAlarm: vi.fn(async (_at: number) => {}) });
  let instance = new MarketStats({ storage } as unknown as DurableObjectState);
  instance.now = nowFn;
  const ns = {
    idFromName: (name: string) => name,
    get: (_id: string) => ({
      fetch: (url: string, init?: RequestInit) => instance.fetch(new Request(url, init)),
    }),
  };
  return {
    ns: ns as unknown as DurableObjectNamespace,
    storage,
    get instance() { return instance; },
    restart() {
      instance = new MarketStats({ storage } as unknown as DurableObjectState);
      instance.now = nowFn;
    },
  };
}

function makeIslandNamespace(nowFn: () => number) {
  const storage = new SqliteDoStorage();
  const registry = new WhaleIslandRegistry({ storage } as unknown as DurableObjectState);
  registry.now = nowFn;
  const ns = {
    idFromName: (name: string) => name,
    get: (_id: string) => ({
      fetch: (url: string, init?: RequestInit) => registry.fetch(new Request(url, init)),
    }),
  };
  return { ns: ns as unknown as DurableObjectNamespace, registry, storage };
}

function setup(overrides: Record<string, unknown> = {}) {
  const nowFn = () => Date.now();
  const statsDo = makeStatsNamespace(nowFn);
  const islandDo = makeIslandNamespace(nowFn);
  const bucket = new PetBucket();
  const f = makeEnv({
    BUCKET: bucket as unknown as R2Bucket,
    MARKET_STATS: statsDo.ns,
    WHALE_ISLAND_REGISTRY: islandDo.ns,
    USAGE_SECRET: 'test-usage-secret-32-bytes-minimum-value',
    ...overrides,
  });
  return { ...f, bucket, statsDo, islandDo };
}

beforeEach(() => {
  resetStatsMemo();
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(BASE_TIME);
});
afterEach(() => {
  vi.restoreAllMocks();
  vi.useRealTimers();
});

describe('MarketStats Ed25519 auth and validation', () => {
  it('rejects missing/bad signatures, stale timestamps, invalid targets, and missing secret', async () => {
    const f = setup();
    const alice = makeIdentity();

    const noSig = await worker.fetch(
      new Request(`${ORIGIN}/api/market/v1/install`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ target: 'plugin:@dsh-go/demo' }),
      }),
      f.env,
      makeCtx().ctx,
    );
    expect(noSig.status).toBe(401);
    expect(await noSig.json()).toEqual({ error: 'bad_signature' });

    const stale = await worker.fetch(
      await signedRequest(alice, 'POST', '/api/market/v1/install', { target: 'plugin:@dsh-go/demo' }, {
        timeSec: Math.floor(BASE_TIME / 1000) - 301,
      }),
      f.env,
      makeCtx().ctx,
    );
    expect(stale.status).toBe(401);
    expect(await stale.json()).toEqual({ error: 'stale_request' });

    // Tampered body invalidates signature.
    const validReq = await signedRequest(alice, 'PUT', '/api/market/v1/like', { target: 'plugin:@dsh-go/demo', liked: true });
    const tampered = new Request(validReq.url, {
      method: 'PUT',
      headers: validReq.headers,
      body: JSON.stringify({ target: 'plugin:@dsh-go/other', liked: true }),
    });
    expect((await worker.fetch(tampered, f.env, makeCtx().ctx)).status).toBe(401);

    // Invalid target key format rejected.
    for (const badTarget of ['plugin:../etc', 'workshop:wallpaper/foo', 'workshop:pet/UPPER', 'unknown:foo']) {
      const res = await worker.fetch(
        await signedRequest(alice, 'POST', '/api/market/v1/install', { target: badTarget }),
        f.env,
        makeCtx().ctx,
      );
      expect(res.status).toBe(400);
    }

    // Missing USAGE_SECRET fails closed with 503.
    const noSecret = setup({ USAGE_SECRET: undefined });
    const res503 = await worker.fetch(
      await signedRequest(alice, 'POST', '/api/market/v1/install', { target: 'plugin:@dsh-go/demo' }),
      noSecret.env,
      makeCtx().ctx,
    );
    expect(res503.status).toBe(503);
    expect(await res503.json()).toEqual({ error: 'stats_unavailable' });
  });
});

describe('MarketStats installs, likes, reactions, me, and IP anti-abuse', () => {
  it('deduplicates installs per device and enforces per-IP daily per-item cap', async () => {
    const f = setup();
    const alice = makeIdentity();

    const first = await worker.fetch(
      await signedRequest(alice, 'POST', '/api/market/v1/install', { target: 'plugin:@dsh-go/demo' }),
      f.env,
      makeCtx().ctx,
    );
    expect(first.status).toBe(200);
    expect(await first.json()).toEqual({ target: 'plugin:@dsh-go/demo', downloads: 1, likes: 0, counted: true });

    // Repeat install from same device is idempotent and does not consume IP quota.
    for (let i = 0; i < 6; i++) {
      const dup = await worker.fetch(
        await signedRequest(alice, 'POST', '/api/market/v1/install', { target: 'plugin:@dsh-go/demo' }),
        f.env,
        makeCtx().ctx,
      );
      expect(dup.status).toBe(200);
      expect(await dup.json()).toEqual({ target: 'plugin:@dsh-go/demo', downloads: 1, likes: 0, counted: false });
    }

    // Up to MAX_DAILY_INSTALLS_PER_IP_ITEM distinct devices from same IP succeed; next one gets 429.
    for (let i = 2; i <= MAX_DAILY_INSTALLS_PER_IP_ITEM; i++) {
      const res = await worker.fetch(
        await signedRequest(makeIdentity(), 'POST', '/api/market/v1/install', { target: 'plugin:@dsh-go/demo' }),
        f.env,
        makeCtx().ctx,
      );
      expect(res.status).toBe(200);
      expect(await res.json()).toMatchObject({ downloads: i, counted: true });
    }
    const blocked = await worker.fetch(
      await signedRequest(makeIdentity(), 'POST', '/api/market/v1/install', { target: 'plugin:@dsh-go/demo' }),
      f.env,
      makeCtx().ctx,
    );
    expect(blocked.status).toBe(429);
    expect(await blocked.json()).toEqual({ error: 'rate_limited' });

    // Different IP still succeeds.
    const otherIp = await worker.fetch(
      await signedRequest(makeIdentity(), 'POST', '/api/market/v1/install', { target: 'plugin:@dsh-go/demo' }, { ip: '203.0.113.5' }),
      f.env,
      makeCtx().ctx,
    );
    expect(otherIp.status).toBe(200);
    expect(await otherIp.json()).toMatchObject({ downloads: MAX_DAILY_INSTALLS_PER_IP_ITEM + 1, counted: true });
  });

  it('supports idempotent likes/unlikes and never blocks unlikes under IP guard', async () => {
    const f = setup();
    const voters = Array.from({ length: MAX_DAILY_LIKES_PER_IP_ITEM + 1 }, () => makeIdentity());

    for (let i = 0; i < MAX_DAILY_LIKES_PER_IP_ITEM; i++) {
      const res = await worker.fetch(
        await signedRequest(voters[i]!, 'PUT', '/api/market/v1/like', { target: 'workshop:pet/whale', liked: true }),
        f.env,
        makeCtx().ctx,
      );
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ target: 'workshop:pet/whale', liked: true, downloads: 0, likes: i + 1 });
    }

    // Idempotent repeat like by voter[0] succeeds without error or double count.
    const repeat = await worker.fetch(
      await signedRequest(voters[0]!, 'PUT', '/api/market/v1/like', { target: 'workshop:pet/whale', liked: true }),
      f.env,
      makeCtx().ctx,
    );
    expect(repeat.status).toBe(200);
    expect(await repeat.json()).toMatchObject({ liked: true, likes: MAX_DAILY_LIKES_PER_IP_ITEM });

    // 4th distinct voter from the same IP is rate limited.
    const blocked = await worker.fetch(
      await signedRequest(voters[MAX_DAILY_LIKES_PER_IP_ITEM]!, 'PUT', '/api/market/v1/like', { target: 'workshop:pet/whale', liked: true }),
      f.env,
      makeCtx().ctx,
    );
    expect(blocked.status).toBe(429);

    // Unliking still works even while IP is at its daily add-like cap.
    const unlike = await worker.fetch(
      await signedRequest(voters[0]!, 'PUT', '/api/market/v1/like', { target: 'workshop:pet/whale', liked: false }),
      f.env,
      makeCtx().ctx,
    );
    expect(unlike.status).toBe(200);
    expect(await unlike.json()).toEqual({ target: 'workshop:pet/whale', liked: false, downloads: 0, likes: MAX_DAILY_LIKES_PER_IP_ITEM - 1 });
  });

  it('validates structured reaction tags (0..2 whitelist), replaces idempotently, and returns device state via /me', async () => {
    const f = setup();
    const alice = makeIdentity();
    const bob = makeIdentity();

    expect(MARKET_REACTION_TAGS).toEqual(['stable', 'adapted', 'useful', 'cute', 'polished', 'fun']);

    for (const badTags of [['invalid'], ['stable', 'adapted', 'useful'], ['stable', 'stable'], 'stable']) {
      const res = await worker.fetch(
        await signedRequest(alice, 'PUT', '/api/market/v1/reactions', { target: 'plugin:@dsh-go/media', tags: badTags }),
        f.env,
        makeCtx().ctx,
      );
      expect(res.status).toBe(400);
    }

    const r1 = await worker.fetch(
      await signedRequest(alice, 'PUT', '/api/market/v1/reactions', { target: 'plugin:@dsh-go/media', tags: ['useful', 'adapted'] }),
      f.env,
      makeCtx().ctx,
    );
    expect(r1.status).toBe(200);
    expect(await r1.json()).toEqual({
      target: 'plugin:@dsh-go/media',
      tags: ['adapted', 'useful'],
      reactions: { adapted: 1, useful: 1 },
    });

    // Replace alice's tags: drops useful, keeps adapted, adds stable.
    const r2 = await worker.fetch(
      await signedRequest(alice, 'PUT', '/api/market/v1/reactions', { target: 'plugin:@dsh-go/media', tags: ['adapted', 'stable'] }),
      f.env,
      makeCtx().ctx,
    );
    expect(r2.status).toBe(200);
    expect(await r2.json()).toEqual({
      target: 'plugin:@dsh-go/media',
      tags: ['adapted', 'stable'],
      reactions: { adapted: 1, stable: 1 },
    });

    await worker.fetch(
      await signedRequest(alice, 'PUT', '/api/market/v1/like', { target: 'plugin:@dsh-go/media', liked: true }),
      f.env,
      makeCtx().ctx,
    );
    await worker.fetch(
      await signedRequest(bob, 'PUT', '/api/market/v1/like', { target: 'workshop:theme/paper', liked: true }, { ip: '203.0.113.9' }),
      f.env,
      makeCtx().ctx,
    );

    const meAlice = await worker.fetch(await signedRequest(alice, 'GET', '/api/market/v1/me'), f.env, makeCtx().ctx);
    expect(meAlice.status).toBe(200);
    expect(await meAlice.json()).toEqual({
      likes: ['plugin:@dsh-go/media'],
      reactions: { 'plugin:@dsh-go/media': ['adapted', 'stable'] },
    });

    // Clearing reactions does not fail and removes zeroed reaction counts.
    const cleared = await worker.fetch(
      await signedRequest(alice, 'PUT', '/api/market/v1/reactions', { target: 'plugin:@dsh-go/media', tags: [] }),
      f.env,
      makeCtx().ctx,
    );
    expect(cleared.status).toBe(200);
    expect(await cleared.json()).toEqual({ target: 'plugin:@dsh-go/media', tags: [], reactions: {} });
  });

  it('computes 14-day exponentially decayed recentScore and cleans expired ip_guard/item_daily on alarm', async () => {
    const f = setup();
    const target = 'plugin:@dsh-go/trend';

    // Day 0: 2 installs, 1 like → raw = 2 + 3 = 5.
    await worker.fetch(await signedRequest(makeIdentity(), 'POST', '/api/market/v1/install', { target }), f.env, makeCtx().ctx);
    await worker.fetch(await signedRequest(makeIdentity(), 'POST', '/api/market/v1/install', { target }), f.env, makeCtx().ctx);
    await worker.fetch(await signedRequest(makeIdentity(), 'PUT', '/api/market/v1/like', { target, liked: true }), f.env, makeCtx().ctx);

    // Advance 5 days: 1 install, 1 like → raw = 1 + 3 = 4.
    vi.setSystemTime(BASE_TIME + 5 * DAY_MS);
    await worker.fetch(await signedRequest(makeIdentity(), 'POST', '/api/market/v1/install', { target }), f.env, makeCtx().ctx);
    await worker.fetch(await signedRequest(makeIdentity(), 'PUT', '/api/market/v1/like', { target, liked: true }), f.env, makeCtx().ctx);

    await publishMarketStats(f.env);
    const snap5 = JSON.parse(new TextDecoder().decode(f.dl.objects.get(STATS_R2_KEY)!.bytes));
    const expected5 = Math.round(5 * Math.exp(-0.15 * 5) + 4 * Math.exp(0));
    expect(snap5.plugins['@dsh-go/trend']).toEqual({ d: 3, l: 2, t: expected5 });

    // Advance to Day 15 (Day 0 is now 15 days old → outside 14-day window; Day 5 is 10 days old).
    vi.setSystemTime(BASE_TIME + 15 * DAY_MS);
    await publishMarketStats(f.env);
    const snap15 = JSON.parse(new TextDecoder().decode(f.dl.objects.get(STATS_R2_KEY)!.bytes));
    expect(snap15.plugins['@dsh-go/trend']).toEqual({ d: 3, l: 2, t: Math.round(4 * Math.exp(-0.15 * 10)) });

    // Advance to Day 35 and run midnight alarm: old ip_guard and >30d item_daily (Day 0) cleared; exact 30d row (Day 5) kept.
    vi.setSystemTime(BASE_TIME + 35 * DAY_MS);
    await f.statsDo.instance.alarm();
    expect(f.statsDo.storage.sql.exec<{ c: number }>('SELECT COUNT(*) AS c FROM ip_guard').one().c).toBe(0);
    expect(f.statsDo.storage.sql.exec<{ c: number }>('SELECT COUNT(*) AS c FROM item_daily').one().c).toBe(1);
    expect(f.statsDo.storage.sql.exec<{ c: number }>('SELECT COUNT(*) AS c FROM item_counters').one().c).toBe(1);

    // Advance to Day 36 (Day 5 is now 31 days old) and run alarm: all expired item_daily cleared, cumulative counters intact.
    vi.setSystemTime(BASE_TIME + 36 * DAY_MS);
    await f.statsDo.instance.alarm();
    expect(f.statsDo.storage.sql.exec<{ c: number }>('SELECT COUNT(*) AS c FROM item_daily').one().c).toBe(0);
    expect(f.statsDo.storage.sql.exec<{ c: number }>('SELECT COUNT(*) AS c FROM item_counters').one().c).toBe(1);
  });
});

describe('publishMarketStats, WhaleIsland /lookup, passive Workshop download, and /p/<pkg>', () => {
  it('merges workshop author Whale Island serialNo into stats.json and skips clean R2 writes', async () => {
    const f = setup();
    // Claim Whale Island #1 for GitHub user 42.
    const claimRes = await f.islandDo.registry.fetch(
      new Request('https://whale-island-registry/claim', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ githubId: 42, handle: 'creator42' }),
      }),
    );
    expect(claimRes.status).toBe(200);
    expect((await claimRes.json() as { serialNo: number }).serialNo).toBe(1);

    // Direct /lookup verification.
    const lookupRes = await f.islandDo.registry.fetch(
      new Request('https://whale-island-registry/lookup', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ githubIds: [42, 99999] }),
      }),
    );
    expect(lookupRes.status).toBe(200);
    expect(await lookupRes.json()).toEqual({ islands: { '42': 1 }, totalClaimed: 1 });

    // Publish a Workshop pet owned by GitHub user 42.
    vi.spyOn(globalThis, 'fetch').mockImplementation(async () => Response.json({ id: 42, login: 'creator42' }));
    const bytes = pet();
    const meta = metaFor(bytes);
    const created = await worker.fetch(
      new Request(`${ORIGIN}/api/workshop/v1/submissions`, {
        method: 'POST',
        headers: {
          Authorization: 'Bearer synthetic_tok',
          'X-Workshop-Account-Origin': 'https://github.com',
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ ...meta, requestId: 'stats_workshop_req_01' }),
      }),
      f.env,
      makeCtx().ctx,
    );
    expect(created.status).toBe(201);
    const { submission } = (await created.json()) as { submission: { submissionId: string } };
    const uploaded = await worker.fetch(
      new Request(`${ORIGIN}/api/workshop/v1/submissions/${submission.submissionId}/archive`, {
        method: 'PUT',
        headers: {
          Authorization: 'Bearer synthetic_tok',
          'X-Workshop-Account-Origin': 'https://github.com',
          'Content-Type': 'application/zip',
        },
        body: bytes,
      }),
      f.env,
      makeCtx().ctx,
    );
    expect(uploaded.status).toBe(200);
    const approved = await worker.fetch(
      new Request(`${ORIGIN}/api/workshop/v1/admin/submissions/${submission.submissionId}/review`, {
        method: 'POST',
        headers: { 'X-Admin-Key': f.env.ADMIN_KEY!, 'Content-Type': 'application/json' },
        body: JSON.stringify({ decision: 'approve', reason: 'Looks good' }),
      }),
      f.env,
      makeCtx().ctx,
    );
    expect(approved.status).toBe(200);

    // Passive download fallback on public Workshop ZIP (no Range, no telemetry opt-out).
    const dlPath = `/market/workshop/pet/${meta.id}/${meta.version}/${meta.sha256}.zip`;
    const ctx1 = makeCtx();
    const dl1 = await worker.fetch(
      new Request(`${ORIGIN}${dlPath}`, { headers: { 'CF-Connecting-IP': '198.51.100.7', 'User-Agent': 'LegacyApp/1.0' } }),
      f.env,
      ctx1.ctx,
    );
    expect(dl1.status).toBe(200);
    await ctx1.settle();

    // Same IP+UA same day deduplicates; Range: bytes=10- and X-Market-Client-Telemetry: 1 are skipped.
    for (const headers of [
      { 'CF-Connecting-IP': '198.51.100.7', 'User-Agent': 'LegacyApp/1.0' },
      { 'CF-Connecting-IP': '203.0.113.8', 'User-Agent': 'LegacyApp/1.0', Range: 'bytes=10-' },
      { 'CF-Connecting-IP': '203.0.113.9', 'User-Agent': 'NewApp/2.0', 'X-Market-Client-Telemetry': '1' },
    ]) {
      const c = makeCtx();
      await worker.fetch(new Request(`${ORIGIN}${dlPath}`, { headers }), f.env, c.ctx);
      await c.settle();
    }

    // Export via publishMarketStats and verify dirty-skipping.
    const putSpy = vi.spyOn(f.dl, 'put');
    await publishMarketStats(f.env);
    expect(putSpy).toHaveBeenCalledTimes(1);
    const published = JSON.parse(new TextDecoder().decode(f.dl.objects.get(STATS_R2_KEY)!.bytes));
    expect(published.workshop['pet/sample']).toEqual({ d: 1, l: 0, t: 1, is: 1 });
    expect(JSON.stringify(published)).not.toContain('githubId');

    // Second publish with nothing changed skips R2 put.
    await publishMarketStats(f.env);
    expect(putSpy).toHaveBeenCalledTimes(1);

    // Fallback HTTP route GET/HEAD /market/stats.json serves matching JSON with ETag & 304.
    const httpGet = await worker.fetch(new Request(`${ORIGIN}/market/stats.json`), f.env, makeCtx().ctx);
    expect(httpGet.status).toBe(200);
    expect(httpGet.headers.get('Access-Control-Allow-Origin')).toBe('*');
    expect(httpGet.headers.get('Cache-Control')).toBe('public, max-age=300');
    const etag = httpGet.headers.get('ETag')!;
    expect(await httpGet.json()).toEqual(published);
    const notMod = await worker.fetch(
      new Request(`${ORIGIN}/market/stats.json`, { headers: { 'If-None-Match': etag } }),
      f.env,
      makeCtx().ctx,
    );
    expect(notMod.status).toBe(304);
  });

  it('displays plugin install & like stats on /p/<pkg> when stats.json exists and omits gracefully when absent', async () => {
    const f = setup({ MARKET_SOURCE_URL: 'https://example.com/stats-landing/' });
    const entry = {
      version: '1.0.0',
      tier: 'official',
      title: { zh: '媒体插件', en: 'Media Plugin' },
      summary: { zh: '生图与生视频', en: 'Images and video' },
      risk: { level: 'low', flags: ['network'] },
      integrity: 'sha512-' + 'A'.repeat(86) + '==',
      checkedAt: '2026-12-10T00:00:00Z',
      blockedVersions: [],
      dshGo: { adapted: true, features: ['media'] },
      screenshots: [],
    };
    const index = {
      format: 1,
      title: { en: 'DSH Go' },
      plugins: [{ name: '@dsh-go/media', versions: [{ version: '1.0.0', source: { type: 'npm' } }] }],
    };
    const sidecar = { schema: 1, generatedAt: '2026-12-10T00:00:00Z', plugins: { '@dsh-go/media': entry } };
    vi.spyOn(globalThis, 'fetch').mockImplementation(async (input) =>
      Response.json(String(input).endsWith('index.json') ? index : sidecar),
    );

    // Without stats.json: renders cleanly without stats row.
    const plainRes = await worker.fetch(
      new Request(`${ORIGIN}/p/@dsh-go/media`, { headers: { 'Accept-Language': 'zh-CN' } }),
      f.env,
      makeCtx().ctx,
    );
    expect(plainRes.status).toBe(200);
    const plainHtml = await plainRes.text();
    expect(plainHtml).not.toContain('class="stats"');

    // Populate stats.json in DL and test fresh env.
    const f2 = setup({ MARKET_SOURCE_URL: 'https://example.com/stats-landing-2/' });
    await f2.dl.put(
      STATS_R2_KEY,
      JSON.stringify({
        schema: 1,
        generatedAt: '2026-12-10T08:00:00.000Z',
        plugins: { '@dsh-go/media': { d: 42, l: 17, t: 55 } },
        workshop: {},
      }),
      { httpMetadata: { contentType: 'application/json; charset=utf-8' } },
    );

    const zhRes = await worker.fetch(
      new Request(`${ORIGIN}/p/@dsh-go/media`, { headers: { 'Accept-Language': 'zh-CN' } }),
      f2.env,
      makeCtx().ctx,
    );
    expect(zhRes.status).toBe(200);
    const zhHtml = await zhRes.text();
    expect(zhHtml).toContain('42 次安装');
    expect(zhHtml).toContain('17 赞');

    const enRes = await worker.fetch(
      new Request(`${ORIGIN}/p/@dsh-go/media`, { headers: { 'Accept-Language': 'en-US' } }),
      f2.env,
      makeCtx().ctx,
    );
    const enHtml = await enRes.text();
    expect(enHtml).toContain('42 installs');
    expect(enHtml).toContain('17 likes');
  });
});

it('exports MarketStats class and uses global object name', () => {
  expect(typeof MarketStats).toBe('function');
  expect(MARKET_STATS_OBJECT_NAME).toBe('global');
  expect(REGISTRY_OBJECT_NAME).toBe('global');
});
