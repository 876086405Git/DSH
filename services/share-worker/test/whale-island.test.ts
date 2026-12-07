// Whale Island DNA derivation, GitHub star verification, and global SQLite DO
// registry (src/whale-island-dna.ts, src/whale-island.ts).
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';

import { afterEach, describe, expect, it, vi } from 'vitest';

import worker, { WhaleIslandRegistry as ExportedRegistry } from '../src/index';
import {
  WHALE_ISLAND_ACCENT_PALETTES,
  WHALE_ISLAND_COMBINATION_SPACE,
  WHALE_ISLAND_DEFAULT_MOODS,
  WHALE_ISLAND_HERO_PROPS,
  WHALE_ISLAND_LAYOUTS,
  WHALE_ISLAND_PLANT_STYLES,
  WHALE_ISLAND_SCHEMA_VERSION,
  WHALE_ISLAND_THEMES,
  WHALE_ISLAND_WHALE_ACCESSORIES,
  WHALE_ISLAND_WHALE_PALETTES,
  WHALE_ISLAND_WINDOW_STYLES,
  canonicalWhaleIslandDna,
  computeWhaleIslandDnaHash,
  deriveWhaleIslandDna,
  type WhaleIslandDna,
} from '../src/whale-island-dna';
import {
  MAX_DNA_ATTEMPTS,
  REGISTRY_OBJECT_NAME,
  WhaleIslandRegistry,
  claimWhaleIsland,
  verifyGitHubStargazer,
  whaleIslandStats,
  type GitHubFetch,
  type WhaleIslandClaimResponse,
} from '../src/whale-island';
import { makeCtx, makeEnv, workerFirst } from './fakes';

const ORIGIN = 'https://go.chimneys.ai';
const T0 = Date.parse('2026-12-07T10:00:00.000Z');
const SAMPLE_SALT = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

/** Real in-memory SQLite adapter matching Cloudflare DurableObjectStorage.sql
 *  and transactionSync semantics so DDL, AUTOINCREMENT, UNIQUE constraints,
 *  and rollbacks are exercised against SQLite itself. */
class SqliteDoStorage {
  readonly db = new DatabaseSync(':memory:');
  private txDepth = 0;

  readonly sql = {
    exec: <T extends Record<string, SqlStorageValue>>(query: string, ...bindings: SqlStorageValue[]) => {
      const stmt = this.db.prepare(query);
      const trimmed = query.trimStart().toUpperCase();
      const rows = trimmed.startsWith('SELECT')
        ? (stmt.all(...bindings) as T[])
        : (stmt.run(...bindings), [] as T[]);
      let index = 0;
      return {
        toArray: () => rows.slice(),
        one: () => {
          if (rows.length !== 1) throw new Error(`Expected 1 row, got ${rows.length}`);
          return rows[0]!;
        },
        next: () =>
          index < rows.length ? { done: false as const, value: rows[index++]! } : { done: true as const, value: undefined },
        [Symbol.iterator]: function* () {
          yield* rows;
        },
      };
    },
  };

  transactionSync<T>(closure: () => T): T {
    const outer = this.txDepth === 0;
    const savepoint = `sp_${this.txDepth}`;
    this.txDepth++;
    this.db.exec(outer ? 'BEGIN IMMEDIATE' : `SAVEPOINT ${savepoint}`);
    try {
      const result = closure();
      this.db.exec(outer ? 'COMMIT' : `RELEASE SAVEPOINT ${savepoint}`);
      return result;
    } catch (err) {
      this.db.exec(outer ? 'ROLLBACK' : `ROLLBACK TO SAVEPOINT ${savepoint}`);
      if (!outer) this.db.exec(`RELEASE SAVEPOINT ${savepoint}`);
      throw err;
    } finally {
      this.txDepth--;
    }
  }
}

class FakeWhaleIslandNamespace {
  objects = new Map<string, { registry: WhaleIslandRegistry; storage: SqliteDoStorage }>();
  now = () => T0;
  fail = false;

  idFromName(name: string) {
    return name;
  }

  getInstance(name = REGISTRY_OBJECT_NAME) {
    let entry = this.objects.get(name);
    if (!entry) {
      const storage = new SqliteDoStorage();
      const registry = new WhaleIslandRegistry({ storage } as unknown as DurableObjectState);
      registry.now = () => this.now();
      entry = { registry, storage };
      this.objects.set(name, entry);
    }
    return entry;
  }

  /** Simulates a cold Durable Object restart keeping the same SQLite database. */
  restart(name = REGISTRY_OBJECT_NAME): WhaleIslandRegistry {
    const existing = this.getInstance(name);
    const fresh = new WhaleIslandRegistry({ storage: existing.storage } as unknown as DurableObjectState);
    fresh.now = () => this.now();
    existing.registry = fresh;
    return fresh;
  }

  get(id: string) {
    return {
      fetch: async (url: string, init?: RequestInit) => {
        if (this.fail) throw new Error('durable object unavailable');
        const { registry } = this.getInstance(id);
        return registry.fetch(new Request(url, init));
      },
    };
  }
}

function makeRegistryEnv(overrides: Record<string, unknown> = {}) {
  const registryNs = new FakeWhaleIslandNamespace();
  const base = makeEnv({
    WHALE_ISLAND_REGISTRY: registryNs as unknown as DurableObjectNamespace,
    ...overrides,
  });
  return { ...base, registryNs };
}

function claimRequest(token?: string, method = 'POST') {
  const headers: Record<string, string> = {};
  if (token !== undefined) headers.Authorization = token;
  return new Request(`${ORIGIN}/api/island/claim`, { method, headers });
}

function mockGitHubFetcher(options: {
  userStatus?: number;
  userBody?: unknown;
  userError?: Error;
  starStatus?: number;
  starError?: Error;
  onCall?: (url: string, init?: RequestInit) => void;
}): GitHubFetch {
  return async (url, init) => {
    options.onCall?.(url, init);
    if (url === 'https://api.github.com/user') {
      if (options.userError) throw options.userError;
      const status = options.userStatus ?? 200;
      if (typeof options.userBody === 'string') {
        return new Response(options.userBody, { status, headers: { 'Content-Type': 'application/json' } });
      }
      return Response.json(options.userBody ?? { id: 1001, login: 'octocat' }, { status });
    }
    if (url === 'https://api.github.com/user/starred/ccch1mneyyy/dsh-go') {
      if (options.starError) throw options.starError;
      const status = options.starStatus ?? 204;
      return new Response(status === 204 ? null : JSON.stringify({ message: 'status ' + status }), { status });
    }
    throw new Error(`Unexpected GitHub URL: ${url}`);
  };
}

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('whale-island-dna schema and deterministic derivation', () => {
  it('matches the exact unified v1 enum lists, order, and combination space', () => {
    expect(WHALE_ISLAND_SCHEMA_VERSION).toBe(1);
    expect(WHALE_ISLAND_THEMES).toEqual([
      'cream_studio',
      'midnight_galaxy',
      'forest_letter',
      'sunset_amber',
      'deepsea_cabin',
      'sakura_loft',
    ]);
    expect(WHALE_ISLAND_LAYOUTS).toEqual([
      'classic_studio',
      'window_desk',
      'cozy_loft',
      'collector_gallery',
    ]);
    expect(WHALE_ISLAND_WINDOW_STYLES).toEqual([
      'arched_french',
      'porthole_brass',
      'bay_lattice',
    ]);
    expect(WHALE_ISLAND_WHALE_PALETTES).toEqual([
      'deepy_royal',
      'sakura_mochi',
      'matcha_mint',
      'taro_lavender',
      'honey_butter',
      'glacier_cyan',
      'midnight_ink',
      'peach_sunset',
    ]);
    expect(WHALE_ISLAND_WHALE_ACCESSORIES).toEqual([
      'starry_cap',
      'gold_crown',
      'beret_artist',
      'sprout_leaf',
      'sleep_mask',
    ]);
    expect(WHALE_ISLAND_ACCENT_PALETTES).toEqual([
      'terracotta_oat',
      'emerald_brass',
      'nordic_cobalt',
      'dusty_rose',
      'mustard_walnut',
      'sage_linen',
    ]);
    expect(WHALE_ISLAND_PLANT_STYLES).toEqual([
      'monstera',
      'fiddle_cactus',
      'olive_tree',
      'bonsai_pine',
    ]);
    expect(WHALE_ISLAND_HERO_PROPS).toEqual([
      'vinyl_turntable',
      'brass_telescope',
      'ship_bottle',
      'retro_arcade',
    ]);
    expect(WHALE_ISLAND_DEFAULT_MOODS).toEqual(['night', 'sunset', 'morning']);
    expect(WHALE_ISLAND_COMBINATION_SPACE).toBe(6 * 4 * 3 * 8 * 5 * 6 * 4 * 4 * 3);
  });

  it('derives deterministic DNA and canonical SHA-256 dnaHash', async () => {
    const first = await deriveWhaleIslandDna(42, SAMPLE_SALT, 0);
    const second = await deriveWhaleIslandDna(42, SAMPLE_SALT.toUpperCase());
    expect(second).toEqual(first);
    expect(first.dna.schemaVersion).toBe(1);
    expect(first.dnaHash).toMatch(/^[0-9a-f]{64}$/);
    expect(first.dnaHash).toBe(await computeWhaleIslandDnaHash(first.dna));

    // Changing attempt, githubId, or salt changes the derived DNA.
    const nextAttempt = await deriveWhaleIslandDna(42, SAMPLE_SALT, 1);
    const otherUser = await deriveWhaleIslandDna(43, SAMPLE_SALT, 0);
    const otherSalt = await deriveWhaleIslandDna(42, 'ff'.repeat(32), 0);
    expect(nextAttempt.dnaHash).not.toBe(first.dnaHash);
    expect(otherUser.dnaHash).not.toBe(first.dnaHash);
    expect(otherSalt.dnaHash).not.toBe(first.dnaHash);
  });

  it('computes identical dnaHash for identical trait sets and distinct hashes when any trait differs', async () => {
    const base: WhaleIslandDna = {
      schemaVersion: 1,
      theme: 'cream_studio',
      layout: 'classic_studio',
      windowStyle: 'arched_french',
      whalePalette: 'deepy_royal',
      whaleAccessory: 'starry_cap',
      accentPalette: 'terracotta_oat',
      plantStyle: 'monstera',
      heroProp: 'vinyl_turntable',
      defaultMood: 'night',
    };
    const sameCopy: WhaleIslandDna = { ...base };
    const altered: WhaleIslandDna = { ...base, heroProp: 'retro_arcade' };

    expect(canonicalWhaleIslandDna(base)).toBe(
      'v1|cream_studio|classic_studio|arched_french|deepy_royal|starry_cap|terracotta_oat|monstera|vinyl_turntable|night',
    );
    expect(await computeWhaleIslandDnaHash(sameCopy)).toBe(await computeWhaleIslandDnaHash(base));
    expect(await computeWhaleIslandDnaHash(altered)).not.toBe(await computeWhaleIslandDnaHash(base));
  });

  it('spreads derivations across all trait dimensions for distinct GitHub IDs', async () => {
    const seen = {
      theme: new Set<string>(),
      layout: new Set<string>(),
      windowStyle: new Set<string>(),
      whalePalette: new Set<string>(),
      whaleAccessory: new Set<string>(),
      accentPalette: new Set<string>(),
      plantStyle: new Set<string>(),
      heroProp: new Set<string>(),
      defaultMood: new Set<string>(),
      hashes: new Set<string>(),
    };

    for (let id = 1; id <= 120; id++) {
      const { dna, dnaHash } = await deriveWhaleIslandDna(id, SAMPLE_SALT, 0);
      expect(WHALE_ISLAND_THEMES).toContain(dna.theme);
      expect(WHALE_ISLAND_LAYOUTS).toContain(dna.layout);
      expect(WHALE_ISLAND_WINDOW_STYLES).toContain(dna.windowStyle);
      expect(WHALE_ISLAND_WHALE_PALETTES).toContain(dna.whalePalette);
      expect(WHALE_ISLAND_WHALE_ACCESSORIES).toContain(dna.whaleAccessory);
      expect(WHALE_ISLAND_ACCENT_PALETTES).toContain(dna.accentPalette);
      expect(WHALE_ISLAND_PLANT_STYLES).toContain(dna.plantStyle);
      expect(WHALE_ISLAND_HERO_PROPS).toContain(dna.heroProp);
      expect(WHALE_ISLAND_DEFAULT_MOODS).toContain(dna.defaultMood);
      seen.theme.add(dna.theme);
      seen.layout.add(dna.layout);
      seen.windowStyle.add(dna.windowStyle);
      seen.whalePalette.add(dna.whalePalette);
      seen.whaleAccessory.add(dna.whaleAccessory);
      seen.accentPalette.add(dna.accentPalette);
      seen.plantStyle.add(dna.plantStyle);
      seen.heroProp.add(dna.heroProp);
      seen.defaultMood.add(dna.defaultMood);
      seen.hashes.add(dnaHash);
    }

    expect(seen.theme.size).toBe(WHALE_ISLAND_THEMES.length);
    expect(seen.layout.size).toBe(WHALE_ISLAND_LAYOUTS.length);
    expect(seen.windowStyle.size).toBe(WHALE_ISLAND_WINDOW_STYLES.length);
    expect(seen.whalePalette.size).toBe(WHALE_ISLAND_WHALE_PALETTES.length);
    expect(seen.whaleAccessory.size).toBe(WHALE_ISLAND_WHALE_ACCESSORIES.length);
    expect(seen.accentPalette.size).toBe(WHALE_ISLAND_ACCENT_PALETTES.length);
    expect(seen.plantStyle.size).toBe(WHALE_ISLAND_PLANT_STYLES.length);
    expect(seen.heroProp.size).toBe(WHALE_ISLAND_HERO_PROPS.length);
    expect(seen.defaultMood.size).toBe(WHALE_ISLAND_DEFAULT_MOODS.length);
    expect(seen.hashes.size).toBe(120);
  });

  it('rejects invalid githubId, attempt, or saltHex arguments', async () => {
    await expect(deriveWhaleIslandDna(0, SAMPLE_SALT)).rejects.toThrow(RangeError);
    await expect(deriveWhaleIslandDna(-5, SAMPLE_SALT)).rejects.toThrow(RangeError);
    await expect(deriveWhaleIslandDna(1.5, SAMPLE_SALT)).rejects.toThrow(RangeError);
    await expect(deriveWhaleIslandDna(10, SAMPLE_SALT, -1)).rejects.toThrow(RangeError);
    await expect(deriveWhaleIslandDna(10, SAMPLE_SALT, 0.5)).rejects.toThrow(RangeError);
    await expect(deriveWhaleIslandDna(10, '')).rejects.toThrow(RangeError);
    await expect(deriveWhaleIslandDna(10, 'abc')).rejects.toThrow(RangeError);
    await expect(deriveWhaleIslandDna(10, 'zzzz')).rejects.toThrow(RangeError);
  });
});

describe('verifyGitHubStargazer', () => {
  it('calls /user then /user/starred/ccch1mneyyy/dsh-go with Bearer token and manual redirects', async () => {
    const calls: { url: string; init?: RequestInit }[] = [];
    const fetcher = mockGitHubFetcher({
      userBody: { id: 88801, login: 'whale-keeper' },
      starStatus: 204,
      onCall: (url, init) => calls.push({ url, init }),
    });

    const result = await verifyGitHubStargazer('gho_test_token_123', fetcher);
    expect(result).toEqual({ ok: true, githubId: 88801, handle: 'whale-keeper' });
    expect(calls.map((c) => c.url)).toEqual([
      'https://api.github.com/user',
      'https://api.github.com/user/starred/ccch1mneyyy/dsh-go',
    ]);
    for (const call of calls) {
      expect(call.init?.redirect).toBe('manual');
      const headers = new Headers(call.init?.headers);
      expect(headers.get('Authorization')).toBe('Bearer gho_test_token_123');
      expect(headers.get('Accept')).toBe('application/vnd.github+json');
      expect(headers.get('X-GitHub-Api-Version')).toBe('2022-11-28');
      expect(headers.get('User-Agent')).toMatch(/^dshgo-share/);
    }
  });

  it('maps 401 on /user to unauthorized without calling /user/starred', async () => {
    const urls: string[] = [];
    const result = await verifyGitHubStargazer(
      'gho_expired_token',
      mockGitHubFetcher({ userStatus: 401, onCall: (u) => urls.push(u) }),
    );
    expect(result).toEqual({ ok: false, status: 401, error: 'unauthorized' });
    expect(urls).toEqual(['https://api.github.com/user']);
  });

  it('maps 401 on /user/starred to unauthorized and 404 to not_starred', async () => {
    expect(
      await verifyGitHubStargazer('gho_tok', mockGitHubFetcher({ starStatus: 401 })),
    ).toEqual({ ok: false, status: 401, error: 'unauthorized' });

    expect(
      await verifyGitHubStargazer('gho_tok', mockGitHubFetcher({ starStatus: 404 })),
    ).toEqual({ ok: false, status: 403, error: 'not_starred' });
  });

  it('maps unexpected upstream statuses, malformed payloads, and network errors to 502', async () => {
    for (const fetcher of [
      mockGitHubFetcher({ userStatus: 500 }),
      mockGitHubFetcher({ userStatus: 302 }),
      mockGitHubFetcher({ userStatus: 403 }),
      mockGitHubFetcher({ userBody: '{not json' }),
      mockGitHubFetcher({ userBody: { id: 0, login: 'bad' } }),
      mockGitHubFetcher({ userBody: { id: 12, login: '   ' } }),
      mockGitHubFetcher({ userError: new TypeError('network down') }),
      mockGitHubFetcher({ starStatus: 500 }),
      mockGitHubFetcher({ starStatus: 403 }),
      mockGitHubFetcher({ starStatus: 302 }),
      mockGitHubFetcher({ starStatus: 200 }),
      mockGitHubFetcher({ starError: new TypeError('timeout') }),
    ]) {
      expect(await verifyGitHubStargazer('gho_tok', fetcher)).toEqual({
        ok: false,
        status: 502,
        error: 'github_upstream_error',
      });
    }
  });
});

describe('POST /api/island/claim and GET /api/island/stats', () => {
  it('rejects missing/invalid Authorization headers and wrong HTTP methods', async () => {
    const { env } = makeRegistryEnv();
    const fetcher = vi.fn<GitHubFetch>();

    for (const header of [undefined, '', 'Basic abc', 'Bearer', 'Bearer ', 'Bearer has space', 'Bearer bad!token']) {
      const res = await claimWhaleIsland(claimRequest(header), env, fetcher);
      expect(res.status, String(header)).toBe(401);
      expect(await res.json()).toEqual({ error: 'unauthorized' });
    }
    expect(fetcher).not.toHaveBeenCalled();

    const wrongClaim = await claimWhaleIsland(claimRequest('Bearer gho_ok', 'GET'), env, fetcher);
    expect(wrongClaim.status).toBe(405);
    expect(wrongClaim.headers.get('Allow')).toBe('POST');

    const wrongStats = await whaleIslandStats(new Request(`${ORIGIN}/api/island/stats`, { method: 'POST' }), env);
    expect(wrongStats.status).toBe(405);
    expect(wrongStats.headers.get('Allow')).toBe('GET');
  });

  it('assigns sequential serial numbers, enforces idempotency on repeat claims, and refreshes renamed handles', async () => {
    const { env, registryNs } = makeRegistryEnv();
    let now = T0;
    registryNs.now = () => now;

    // Initial stats: 0 claimed.
    const stats0 = await whaleIslandStats(new Request(`${ORIGIN}/api/island/stats`), env);
    expect(stats0.status).toBe(200);
    expect(stats0.headers.get('Cache-Control')).toBe('public, max-age=30');
    expect(await stats0.json()).toEqual({ schemaVersion: 1, totalClaimed: 0 });

    // User 1 claims -> serialNo 1.
    const res1 = await claimWhaleIsland(
      claimRequest('Bearer gho_user_1'),
      env,
      mockGitHubFetcher({ userBody: { id: 101, login: 'alice' }, starStatus: 204 }),
    );
    expect(res1.status).toBe(200);
    expect(res1.headers.get('Cache-Control')).toBe('no-store');
    const body1 = (await res1.json()) as WhaleIslandClaimResponse;
    expect(body1.schemaVersion).toBe(1);
    expect(body1.serialNo).toBe(1);
    expect(body1.githubId).toBe(101);
    expect(body1.handle).toBe('alice');
    expect(body1.claimedAt).toBe(new Date(T0).toISOString());
    expect(body1.totalClaimed).toBe(1);
    expect(body1.dnaHash).toBe(await computeWhaleIslandDnaHash(body1.dna));

    // User 2 and User 3 claim -> serialNo 2 and 3.
    now = T0 + 60_000;
    const body2 = (await (
      await claimWhaleIsland(
        claimRequest('Bearer gho_user_2'),
        env,
        mockGitHubFetcher({ userBody: { id: 202, login: 'bob' }, starStatus: 204 }),
      )
    ).json()) as WhaleIslandClaimResponse;
    expect(body2.serialNo).toBe(2);
    expect(body2.totalClaimed).toBe(2);
    expect(body2.dnaHash).not.toBe(body1.dnaHash);

    now = T0 + 120_000;
    const body3 = (await (
      await claimWhaleIsland(
        claimRequest('Bearer gho_user_3'),
        env,
        mockGitHubFetcher({ userBody: { id: 303, login: 'carol' }, starStatus: 204 }),
      )
    ).json()) as WhaleIslandClaimResponse;
    expect(body3.serialNo).toBe(3);
    expect(body3.totalClaimed).toBe(3);
    expect(new Set([body1.dnaHash, body2.dnaHash, body3.dnaHash]).size).toBe(3);

    // User 1 re-claims later after renaming handle: strictly idempotent serialNo/dna/dnaHash/claimedAt, refreshed handle.
    now = T0 + 86_400_000;
    const res1Again = await claimWhaleIsland(
      claimRequest('Bearer gho_user_1'),
      env,
      mockGitHubFetcher({ userBody: { id: 101, login: 'alice_renamed' }, starStatus: 204 }),
    );
    expect(res1Again.status).toBe(200);
    const body1Again = (await res1Again.json()) as WhaleIslandClaimResponse;
    expect(body1Again).toEqual({
      ...body1,
      handle: 'alice_renamed',
      totalClaimed: 3,
    });

    // Verify renamed login persisted in SQLite and meta salt is 64-hex (32 random bytes).
    const storage = registryNs.getInstance().storage;
    const storedRow = storage.sql
      .exec<{ github_login: string }>('SELECT github_login FROM islands WHERE github_id = ?', 101)
      .one();
    expect(storedRow.github_login).toBe('alice_renamed');
    const saltRow = storage.sql.exec<{ value: string }>('SELECT value FROM meta WHERE key = ?', 'dna_salt').one();
    expect(saltRow.value).toMatch(/^[0-9a-f]{64}$/);

    // Public stats contains no PII and reflects 3 claimed islands.
    const stats3 = await whaleIslandStats(new Request(`${ORIGIN}/api/island/stats`), env);
    const statsJson = await stats3.json();
    expect(statsJson).toEqual({ schemaVersion: 1, totalClaimed: 3 });
    expect(JSON.stringify(statsJson)).not.toContain('alice');
    expect(JSON.stringify(statsJson)).not.toContain(saltRow.value);
  });

  it('retries attempt 0..63 on DNA hash collision without skipping serial numbers', async () => {
    const { env, registryNs } = makeRegistryEnv();
    const { registry } = registryNs.getInstance();

    const first = (await (
      await claimWhaleIsland(
        claimRequest('Bearer gho_u1'),
        env,
        mockGitHubFetcher({ userBody: { id: 1, login: 'first' }, starStatus: 204 }),
      )
    ).json()) as WhaleIslandClaimResponse;
    expect(first.serialNo).toBe(1);

    // Force attempts 0 and 1 for user 2 to collide with user 1's DNA, then succeed on attempt 2.
    const attemptsSeen: number[] = [];
    const freshForUser2 = await deriveWhaleIslandDna(2, SAMPLE_SALT, 9);
    expect(freshForUser2.dnaHash).not.toBe(first.dnaHash);
    registry.deriveDna = async (_githubId, _saltHex, attempt = 0) => {
      attemptsSeen.push(attempt);
      if (attempt < 2) return { dna: first.dna, dnaHash: first.dnaHash };
      return freshForUser2;
    };

    const res2 = await claimWhaleIsland(
      claimRequest('Bearer gho_u2'),
      env,
      mockGitHubFetcher({ userBody: { id: 2, login: 'second' }, starStatus: 204 }),
    );
    expect(res2.status).toBe(200);
    const second = (await res2.json()) as WhaleIslandClaimResponse;
    expect(attemptsSeen).toEqual([0, 1, 2]);
    expect(second.serialNo).toBe(2);
    expect(second.dnaHash).toBe(freshForUser2.dnaHash);
    expect(second.totalClaimed).toBe(2);
  });

  it('returns 503 dna_exhausted after 64 colliding attempts without advancing serial_no', async () => {
    const { env, registryNs } = makeRegistryEnv();
    const { registry } = registryNs.getInstance();

    const first = (await (
      await claimWhaleIsland(
        claimRequest('Bearer gho_u1'),
        env,
        mockGitHubFetcher({ userBody: { id: 10, login: 'owner1' }, starStatus: 204 }),
      )
    ).json()) as WhaleIslandClaimResponse;

    const attempts: number[] = [];
    registry.deriveDna = async (_githubId, _saltHex, attempt = 0) => {
      attempts.push(attempt);
      return { dna: first.dna, dnaHash: first.dnaHash };
    };

    const exhausted = await claimWhaleIsland(
      claimRequest('Bearer gho_u2'),
      env,
      mockGitHubFetcher({ userBody: { id: 20, login: 'owner2' }, starStatus: 204 }),
    );
    expect(exhausted.status).toBe(503);
    expect(await exhausted.json()).toEqual({ error: 'dna_exhausted' });
    expect(attempts).toHaveLength(MAX_DNA_ATTEMPTS);
    expect(attempts[0]).toBe(0);
    expect(attempts[attempts.length - 1]).toBe(MAX_DNA_ATTEMPTS - 1);

    // Restore normal derivation: next valid claim still gets serialNo 2.
    registry.deriveDna = deriveWhaleIslandDna;
    const third = (await (
      await claimWhaleIsland(
        claimRequest('Bearer gho_u3'),
        env,
        mockGitHubFetcher({ userBody: { id: 30, login: 'owner3' }, starStatus: 204 }),
      )
    ).json()) as WhaleIslandClaimResponse;
    expect(third.serialNo).toBe(2);
    expect(third.totalClaimed).toBe(2);
  });

  it('stays atomic and idempotent when two claims for the same github_id race concurrently', async () => {
    const { env, registryNs } = makeRegistryEnv();
    const { registry } = registryNs.getInstance();

    const gate = Promise.withResolvers<void>();
    let entered = 0;
    registry.deriveDna = async (githubId, saltHex, attempt = 0) => {
      entered++;
      await gate.promise;
      return deriveWhaleIslandDna(githubId, saltHex, attempt);
    };

    const fetcher = mockGitHubFetcher({ userBody: { id: 777, login: 'racer' }, starStatus: 204 });
    const p1 = claimWhaleIsland(claimRequest('Bearer gho_race'), env, fetcher);
    const p2 = claimWhaleIsland(claimRequest('Bearer gho_race'), env, fetcher);
    while (entered < 2) await Promise.resolve();
    gate.resolve();

    const [r1, r2] = await Promise.all([p1, p2]);
    expect(r1.status).toBe(200);
    expect(r2.status).toBe(200);
    const b1 = (await r1.json()) as WhaleIslandClaimResponse;
    const b2 = (await r2.json()) as WhaleIslandClaimResponse;
    expect(b1).toEqual(b2);
    expect(b1.serialNo).toBe(1);
    expect(b1.totalClaimed).toBe(1);
  });

  it('persists dna_salt and claimed rows across Durable Object cold restarts', async () => {
    const { env, registryNs } = makeRegistryEnv();
    const before = (await (
      await claimWhaleIsland(
        claimRequest('Bearer gho_a'),
        env,
        mockGitHubFetcher({ userBody: { id: 501, login: 'persisted_user' }, starStatus: 204 }),
      )
    ).json()) as WhaleIslandClaimResponse;

    const saltBefore = registryNs
      .getInstance()
      .storage.sql.exec<{ value: string }>('SELECT value FROM meta WHERE key = ?', 'dna_salt')
      .one().value;

    // Cold restart DO instance over the same SQLite database.
    registryNs.restart();

    const saltAfter = registryNs
      .getInstance()
      .storage.sql.exec<{ value: string }>('SELECT value FROM meta WHERE key = ?', 'dna_salt')
      .one().value;
    expect(saltAfter).toBe(saltBefore);

    const after = (await (
      await claimWhaleIsland(
        claimRequest('Bearer gho_a'),
        env,
        mockGitHubFetcher({ userBody: { id: 501, login: 'persisted_user' }, starStatus: 204 }),
      )
    ).json()) as WhaleIslandClaimResponse;
    expect(after).toEqual(before);

    const nextUser = (await (
      await claimWhaleIsland(
        claimRequest('Bearer gho_b'),
        env,
        mockGitHubFetcher({ userBody: { id: 502, login: 'second_after_restart' }, starStatus: 204 }),
      )
    ).json()) as WhaleIslandClaimResponse;
    expect(nextUser.serialNo).toBe(2);
    expect(nextUser.totalClaimed).toBe(2);
  });

  it('never leaks the Bearer token into responses, error logs, or SQLite storage', async () => {
    const secretToken = 'gho_SuperSecretTokenNeverLeak999999';
    const logged: string[] = [];
    vi.spyOn(console, 'error').mockImplementation((...args) => {
      logged.push(args.map((a) => String(a)).join(' '));
    });

    const { env, registryNs } = makeRegistryEnv();
    const responses = [
      await claimWhaleIsland(claimRequest(`Bearer ${secretToken}`), env, mockGitHubFetcher({ userStatus: 401 })),
      await claimWhaleIsland(claimRequest(`Bearer ${secretToken}`), env, mockGitHubFetcher({ starStatus: 404 })),
      await claimWhaleIsland(
        claimRequest(`Bearer ${secretToken}`),
        env,
        mockGitHubFetcher({ userError: new Error(`upstream failed with ${secretToken}`) }),
      ),
      await claimWhaleIsland(
        claimRequest(`Bearer ${secretToken}`),
        env,
        mockGitHubFetcher({ userBody: { id: 9001, login: 'secret_keeper' }, starStatus: 204 }),
      ),
    ];

    for (const res of responses) {
      expect(await res.text()).not.toContain(secretToken);
      expect(JSON.stringify([...res.headers])).not.toContain(secretToken);
    }

    registryNs.fail = true;
    const failedDo = await claimWhaleIsland(
      claimRequest(`Bearer ${secretToken}`),
      env,
      mockGitHubFetcher({ userBody: { id: 9002, login: 'other' }, starStatus: 204 }),
    );
    expect(failedDo.status).toBe(503);
    expect(await failedDo.text()).not.toContain(secretToken);
    expect(logged.join('\n')).not.toContain(secretToken);

    const storage = registryNs.getInstance().storage;
    const allIslands = JSON.stringify(storage.sql.exec<Record<string, SqlStorageValue>>('SELECT * FROM islands').toArray());
    const allMeta = JSON.stringify(storage.sql.exec<Record<string, SqlStorageValue>>('SELECT * FROM meta').toArray());
    expect(allIslands).not.toContain(secretToken);
    expect(allMeta).not.toContain(secretToken);
  });

  it('routes end-to-end through worker.fetch, handles missing binding, and preserves wrangler migrations', async () => {
    expect(ExportedRegistry).toBe(WhaleIslandRegistry);

    const { env } = makeRegistryEnv();
    vi.stubGlobal(
      'fetch',
      mockGitHubFetcher({ userBody: { id: 4242, login: 'e2e_stargazer' }, starStatus: 204 }),
    );

    const claimRes = await worker.fetch(claimRequest('Bearer gho_e2e_token'), env, makeCtx().ctx);
    expect(claimRes.status).toBe(200);
    const claimed = (await claimRes.json()) as WhaleIslandClaimResponse;
    expect(claimed.serialNo).toBe(1);
    expect(claimed.githubId).toBe(4242);
    expect(claimed.handle).toBe('e2e_stargazer');

    const statsRes = await worker.fetch(new Request(`${ORIGIN}/api/island/stats`), env, makeCtx().ctx);
    expect(statsRes.status).toBe(200);
    expect(await statsRes.json()).toEqual({ schemaVersion: 1, totalClaimed: 1 });

    // Missing DO binding fails cleanly with 503.
    const noBindingEnv = makeEnv().env;
    const missingClaim = await worker.fetch(claimRequest('Bearer gho_e2e_token'), noBindingEnv, makeCtx().ctx);
    expect(missingClaim.status).toBe(503);
    expect(await missingClaim.json()).toEqual({ error: 'registry_unavailable' });
    const missingStats = await worker.fetch(new Request(`${ORIGIN}/api/island/stats`), noBindingEnv, makeCtx().ctx);
    expect(missingStats.status).toBe(503);
    expect(await missingStats.json()).toEqual({ error: 'registry_unavailable' });

    // Verify wrangler.jsonc preserves v1/v2 migrations and registers v3 WhaleIslandRegistry.
    const rawJsonc = readFileSync(new URL('../wrangler.jsonc', import.meta.url), 'utf8')
      .replace(/"(?:\\.|[^"\\])*"|\/\/[^\n]*/g, (m) => (m.startsWith('"') ? m : ''))
      .replace(/,(\s*[}\]])/g, '$1');
    const wrangler = JSON.parse(rawJsonc) as {
      durable_objects: { bindings: { name: string; class_name: string }[] };
      migrations: { tag: string; new_sqlite_classes: string[] }[];
    };
    expect(wrangler.durable_objects.bindings).toEqual([
      { name: 'BETA_GUARD', class_name: 'BetaGuard' },
      { name: 'STATS_SALT', class_name: 'StatsSalt' },
      { name: 'WHALE_ISLAND_REGISTRY', class_name: 'WhaleIslandRegistry' },
    ]);
    expect(wrangler.migrations).toEqual([
      { tag: 'v1', new_sqlite_classes: ['BetaGuard'] },
      { tag: 'v2', new_sqlite_classes: ['StatsSalt'] },
      { tag: 'v3', new_sqlite_classes: ['WhaleIslandRegistry'] },
    ]);
    expect(workerFirst('/api/island/claim')).toBe(true);
    expect(workerFirst('/api/island/stats')).toBe(true);
  });
});
