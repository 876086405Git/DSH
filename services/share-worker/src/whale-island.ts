// Global Whale Island registry: sequential numbering and DNA deduplication
// backed by a singleton SQLite Durable Object (WhaleIslandRegistry).
//
//   POST /api/island/claim   verify GitHub Bearer token + 204 star on
//                            ccch1mneyyy/dsh-go, then atomically claim or
//                            return the user's permanent numbered island,
//                            attested for the requested fishId
//   GET  /api/island/stats   public count of claimed islands (no PII)

import { failureCategory, json } from './api';
import type { Env } from './env';
import { burstAllowed, clientKey, hashKey } from './limits';
import { GITHUB_REPO } from './routes';
import {
  WHALE_ISLAND_SCHEMA_VERSION,
  bytesToHex,
  deriveWhaleIslandDna,
  type WhaleIslandDerivedDna,
  type WhaleIslandDna,
} from './whale-island-dna';

export const REGISTRY_OBJECT_NAME = 'global';
export const MAX_DNA_ATTEMPTS = 64;

const GITHUB_API_ORIGIN = 'https://api.github.com';
const GITHUB_TIMEOUT_MS = 10_000;
const GITHUB_USER_AGENT = 'dshgo-share (+https://go.chimneys.ai)';
const BEARER_RE = /^Bearer\s+([A-Za-z0-9_.-]{1,255})$/i;

export type GitHubFetch = (input: string, init?: RequestInit) => Promise<Response>;

export type GitHubVerifyResult =
  | { ok: true; githubId: number; handle: string }
  | { ok: false; status: 401; error: 'unauthorized' }
  | { ok: false; status: 403; error: 'not_starred' }
  | { ok: false; status: 502; error: 'github_upstream_error' };

export interface WhaleIslandClaimResponse {
  schemaVersion: typeof WHALE_ISLAND_SCHEMA_VERSION;
  serialNo: number;
  githubId: number;
  handle: string;
  fishId: string;
  dnaHash: string;
  dna: WhaleIslandDna;
  workerSignature?: string;
  claimedAt: string;
  totalClaimed: number;
}

type RegistryClaim = Omit<WhaleIslandClaimResponse, 'fishId' | 'workerSignature'>;

export interface WhaleIslandStatsResponse {
  schemaVersion: typeof WHALE_ISLAND_SCHEMA_VERSION;
  totalClaimed: number;
}

type IslandRow = {
  serial_no: number;
  github_id: number;
  github_login: string;
  dna_hash: string;
  dna_json: string;
  claimed_at: string;
};

type MetaRow = {
  value: string;
};

type CountRow = {
  total: number;
};

type HitRow = {
  hit: number;
};

function extractBearerToken(request: Request): string | null {
  const raw = request.headers.get('Authorization')?.trim();
  if (!raw) return null;
  return BEARER_RE.exec(raw)?.[1] ?? null;
}

function githubHeaders(token: string): Record<string, string> {
  return {
    Authorization: `Bearer ${token}`,
    Accept: 'application/vnd.github+json',
    'User-Agent': GITHUB_USER_AGENT,
    'X-GitHub-Api-Version': '2022-11-28',
  };
}

function cancelBody(response: Response): void {
  void response.body?.cancel().catch(() => {});
}

/** Verifies the GitHub OAuth token and confirms the user has starred
 *  `ccch1mneyyy/dsh-go` (HTTP 204). Never logs or echoes the token. */
export async function verifyGitHubStargazer(
  token: string,
  fetcher: GitHubFetch = (input, init) => fetch(input, init),
): Promise<GitHubVerifyResult> {
  const headers = githubHeaders(token);

  let userRes: Response;
  try {
    // Manual redirects prevent the Bearer credential from leaving api.github.com.
    userRes = await fetcher(`${GITHUB_API_ORIGIN}/user`, {
      method: 'GET',
      headers,
      redirect: 'manual',
      signal: AbortSignal.timeout(GITHUB_TIMEOUT_MS),
    });
  } catch {
    return { ok: false, status: 502, error: 'github_upstream_error' };
  }

  if (userRes.status === 401) {
    cancelBody(userRes);
    return { ok: false, status: 401, error: 'unauthorized' };
  }
  if (userRes.status !== 200) {
    cancelBody(userRes);
    return { ok: false, status: 502, error: 'github_upstream_error' };
  }

  let githubId: number;
  let handle: string;
  try {
    const payload = (await userRes.json()) as { id?: unknown; login?: unknown };
    if (
      typeof payload?.id !== 'number' ||
      !Number.isSafeInteger(payload.id) ||
      payload.id < 1 ||
      typeof payload?.login !== 'string' ||
      payload.login.trim().length === 0 ||
      payload.login.length > 256
    ) {
      return { ok: false, status: 502, error: 'github_upstream_error' };
    }
    githubId = payload.id;
    handle = payload.login.trim();
  } catch {
    return { ok: false, status: 502, error: 'github_upstream_error' };
  }

  let starRes: Response;
  try {
    starRes = await fetcher(`${GITHUB_API_ORIGIN}/user/starred/${GITHUB_REPO}`, {
      method: 'GET',
      headers,
      redirect: 'manual',
      signal: AbortSignal.timeout(GITHUB_TIMEOUT_MS),
    });
  } catch {
    return { ok: false, status: 502, error: 'github_upstream_error' };
  }
  cancelBody(starRes);

  if (starRes.status === 204) return { ok: true, githubId, handle };
  if (starRes.status === 401) return { ok: false, status: 401, error: 'unauthorized' };
  if (starRes.status === 404) return { ok: false, status: 403, error: 'not_starred' };
  return { ok: false, status: 502, error: 'github_upstream_error' };
}

/** Singleton SQLite Durable Object (bound as WHALE_ISLAND_REGISTRY).
 *  Internal routes: POST /claim, GET /stats. */
export class WhaleIslandRegistry {
  private initialized = false;
  private cachedSaltHex: string | null = null;
  private cachedTotal?: number;

  /** Injectable clock for deterministic tests. */
  now = () => Date.now();

  /** Injectable DNA derivation hook for deterministic collision tests. */
  deriveDna: (githubId: number, saltHex: string, attempt?: number) => Promise<WhaleIslandDerivedDna> =
    deriveWhaleIslandDna;

  constructor(
    private readonly state: DurableObjectState,
    _env?: unknown,
  ) {}

  private ensureSchema(): void {
    if (this.initialized) return;
    const sql = this.state.storage.sql;
    this.state.storage.transactionSync(() => {
      sql.exec(`
        CREATE TABLE IF NOT EXISTS islands (
          serial_no INTEGER PRIMARY KEY AUTOINCREMENT,
          github_id INTEGER UNIQUE NOT NULL,
          github_login TEXT NOT NULL,
          dna_hash TEXT UNIQUE NOT NULL,
          dna_json TEXT NOT NULL,
          claimed_at TEXT NOT NULL
        )
      `);
      sql.exec(`
        CREATE TABLE IF NOT EXISTS meta (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        )
      `);
      const existing = sql.exec<MetaRow>('SELECT value FROM meta WHERE key = ?', 'dna_salt').toArray();
      if (existing.length === 0) {
        const saltHex = bytesToHex(crypto.getRandomValues(new Uint8Array(32)));
        sql.exec('INSERT OR IGNORE INTO meta (key, value) VALUES (?, ?)', 'dna_salt', saltHex);
      }
    });
    this.initialized = true;
  }

  private getSaltHex(): string {
    this.ensureSchema();
    if (this.cachedSaltHex !== null) return this.cachedSaltHex;
    const row = this.state.storage.sql.exec<MetaRow>('SELECT value FROM meta WHERE key = ?', 'dna_salt').one();
    this.cachedSaltHex = row.value;
    return row.value;
  }

  private totalClaimed(): number {
    return this.cachedTotal ??= this.state.storage.sql.exec<CountRow>('SELECT COUNT(*) AS total FROM islands').one().total;
  }

  private toClaimResponse(row: IslandRow, handle: string, totalClaimed: number): RegistryClaim {
    return {
      schemaVersion: WHALE_ISLAND_SCHEMA_VERSION,
      serialNo: row.serial_no,
      githubId: row.github_id,
      handle,
      dnaHash: row.dna_hash,
      dna: JSON.parse(row.dna_json) as WhaleIslandDna,
      claimedAt: row.claimed_at,
      totalClaimed,
    };
  }

  private findAndRefreshExisting(githubId: number, handle: string): RegistryClaim | null {
    this.ensureSchema();
    const sql = this.state.storage.sql;
    return this.state.storage.transactionSync(() => {
      const existing = sql
        .exec<IslandRow>(
          'SELECT serial_no, github_id, github_login, dna_hash, dna_json, claimed_at FROM islands WHERE github_id = ?',
          githubId,
        )
        .toArray();
      const row = existing[0];
      if (!row) return null;
      if (row.github_login !== handle) {
        sql.exec('UPDATE islands SET github_login = ? WHERE github_id = ?', handle, githubId);
      }
      return this.toClaimResponse(row, handle, this.totalClaimed());
    });
  }

  private tryClaimInTransaction(
    githubId: number,
    handle: string,
    dna: WhaleIslandDna,
    dnaHash: string,
  ): RegistryClaim | 'dna_collision' {
    const sql = this.state.storage.sql;
    return this.state.storage.transactionSync(() => {
      // Re-check inside the atomic write transaction in case a concurrent
      // request for the same github_id completed while crypto.subtle awaited.
      const existing = sql
        .exec<IslandRow>(
          'SELECT serial_no, github_id, github_login, dna_hash, dna_json, claimed_at FROM islands WHERE github_id = ?',
          githubId,
        )
        .toArray();
      const row = existing[0];
      if (row) {
        if (row.github_login !== handle) {
          sql.exec('UPDATE islands SET github_login = ? WHERE github_id = ?', handle, githubId);
        }
        return this.toClaimResponse(row, handle, this.totalClaimed());
      }

      const collision = sql.exec<HitRow>('SELECT 1 AS hit FROM islands WHERE dna_hash = ?', dnaHash).toArray();
      if (collision.length > 0) return 'dna_collision';

      const totalClaimed = this.totalClaimed() + 1;
      const claimedAt = new Date(this.now()).toISOString();
      const dnaJson = JSON.stringify(dna);
      sql.exec(
        'INSERT INTO islands (github_id, github_login, dna_hash, dna_json, claimed_at) VALUES (?, ?, ?, ?, ?)',
        githubId,
        handle,
        dnaHash,
        dnaJson,
        claimedAt,
      );
      const inserted = sql
        .exec<IslandRow>(
          'SELECT serial_no, github_id, github_login, dna_hash, dna_json, claimed_at FROM islands WHERE github_id = ?',
          githubId,
        )
        .one();
      return this.toClaimResponse(inserted, handle, totalClaimed);
    });
  }

  private async claim(githubId: number, handle: string): Promise<Response> {
    const existing = this.findAndRefreshExisting(githubId, handle);
    if (existing) return Response.json(existing);

    const saltHex = this.getSaltHex();
    for (let attempt = 0; attempt < MAX_DNA_ATTEMPTS; attempt++) {
      const { dna, dnaHash } = await this.deriveDna(githubId, saltHex, attempt);
      const result = this.tryClaimInTransaction(githubId, handle, dna, dnaHash);
      if (result !== 'dna_collision') {
        this.cachedTotal = result.totalClaimed;
        return Response.json(result);
      }
    }
    return Response.json({ error: 'dna_exhausted' }, { status: 503 });
  }

  private stats(): Response {
    this.ensureSchema();
    const answer: WhaleIslandStatsResponse = {
      schemaVersion: WHALE_ISLAND_SCHEMA_VERSION,
      totalClaimed: this.totalClaimed(),
    };
    return Response.json(answer);
  }

  private lookup(githubIds: number[]): Response {
    this.ensureSchema();
    const sql = this.state.storage.sql;
    const unique = [...new Set(githubIds)];
    const islands: Record<string, number> = {};
    for (let offset = 0; offset < unique.length; offset += 500) {
      const slice = unique.slice(offset, offset + 500);
      const rows = sql
        .exec<{ github_id: number; serial_no: number }>(
          'SELECT github_id, serial_no FROM islands WHERE github_id IN (SELECT value FROM json_each(?))',
          JSON.stringify(slice),
        )
        .toArray();
      for (const row of rows) islands[String(row.github_id)] = row.serial_no;
    }
    return Response.json({ islands, totalClaimed: this.totalClaimed() });
  }

  async fetch(request: Request): Promise<Response> {
    const pathname = new URL(request.url).pathname;
    if (request.method === 'GET' && pathname === '/stats') {
      return this.stats();
    }
    if (request.method === 'POST' && pathname === '/lookup') {
      let body: { githubIds?: unknown };
      try {
        body = (await request.json()) as { githubIds?: unknown };
      } catch {
        return Response.json({ error: 'bad_request' }, { status: 400 });
      }
      if (
        !Array.isArray(body?.githubIds) ||
        body.githubIds.length > 2000 ||
        !body.githubIds.every((id) => typeof id === 'number' && Number.isSafeInteger(id) && id >= 1)
      ) {
        return Response.json({ error: 'bad_request' }, { status: 400 });
      }
      return this.lookup(body.githubIds as number[]);
    }
    if (request.method === 'POST' && pathname === '/claim') {
      let body: { githubId?: unknown; handle?: unknown };
      try {
        body = (await request.json()) as { githubId?: unknown; handle?: unknown };
      } catch {
        return Response.json({ error: 'bad_request' }, { status: 400 });
      }
      if (
        typeof body?.githubId !== 'number' ||
        !Number.isSafeInteger(body.githubId) ||
        body.githubId < 1 ||
        typeof body?.handle !== 'string' ||
        body.handle.trim().length === 0 ||
        body.handle.length > 256
      ) {
        return Response.json({ error: 'bad_request' }, { status: 400 });
      }
      return this.claim(body.githubId, body.handle.trim());
    }
    return Response.json({ error: 'not_found' }, { status: 404 });
  }
}

function importAttestKey(secret: string, extractable: boolean): Promise<CryptoKey> {
  const der = atob(secret.replace(/-/g, '+').replace(/_/g, '/'));
  return crypto.subtle.importKey(
    'pkcs8', Uint8Array.from(der, c => c.charCodeAt(0)), 'Ed25519', extractable, ['sign'],
  );
}

export async function whaleIslandAttestKey(request: Request, env: Env): Promise<Response> {
  if (request.method !== 'GET') return json(405, { error: 'bad_request' }, { Allow: 'GET' });
  if (!env.ISLAND_ATTEST_KEY) return json(404, { error: 'not_found' });
  const key = await importAttestKey(env.ISLAND_ATTEST_KEY, true);
  const { x } = await crypto.subtle.exportKey('jwk', key) as JsonWebKey;
  return json(200, { keyId: 'island-v1', publicKey: x });
}

export async function claimWhaleIsland(
  request: Request,
  env: Env,
  fetcher?: GitHubFetch,
): Promise<Response> {
  if (request.method !== 'POST') {
    return json(405, { error: 'method_not_allowed' }, { Allow: 'POST' });
  }
  const token = extractBearerToken(request);
  if (!token) return json(401, { error: 'unauthorized' });

  const key = await hashKey(clientKey(request));
  if (!(await burstAllowed(env.UPLOAD_BURST, `island-claim:${key}`))) {
    return json(429, { error: 'rate_limited' }, { 'Retry-After': '60' });
  }

  // Builds released before social cards post an empty body. They still get
  // their island; only a request naming a fishId receives a proof.
  const raw = await request.text();
  let fishId: unknown;
  if (raw !== '') {
    try {
      fishId = (JSON.parse(raw) as { fishId?: unknown } | null)?.fishId;
    } catch {
      return json(400, { error: 'bad_request' });
    }
    if (typeof fishId !== 'string' || !/^[a-f0-9]{20}$/.test(fishId)) {
      return json(400, { error: 'bad_request' });
    }
  }

  const verified = await verifyGitHubStargazer(token, fetcher);
  if (!verified.ok) return json(verified.status, { error: verified.error });

  const ns = env.WHALE_ISLAND_REGISTRY;
  if (!ns) return json(503, { error: 'registry_unavailable' });

  let stage = 'fetch';
  try {
    const stub = ns.get(ns.idFromName(REGISTRY_OBJECT_NAME));
    const res = await stub.fetch('https://whale-island-registry/claim', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ githubId: verified.githubId, handle: verified.handle }),
    });
    stage = 'decode';
    const payload = await res.json<RegistryClaim>();
    if (!res.ok) return json(res.status, payload);
    if (typeof fishId !== 'string') return json(res.status, payload);
    const claim: WhaleIslandClaimResponse = { ...payload, fishId };
    if (env.ISLAND_ATTEST_KEY) {
      stage = 'import';
      const key = await importAttestKey(env.ISLAND_ATTEST_KEY, false);
      const message = `dsh.island.v2\n${claim.serialNo}\n${claim.githubId}\n${claim.dnaHash}\n${fishId}`;
      stage = 'sign';
      const signature = await crypto.subtle.sign('Ed25519', key, new TextEncoder().encode(message));
      claim.workerSignature = btoa(String.fromCharCode(...new Uint8Array(signature)))
        .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    }
    return json(res.status, claim);
  } catch (e) {
    console.error('whale-island claim failed', e instanceof Error ? e.name : 'error', { stage, category: failureCategory(e) });
    return json(503, { error: 'registry_unavailable' });
  }
}

export async function whaleIslandStats(request: Request, env: Env): Promise<Response> {
  if (request.method !== 'GET') {
    return json(405, { error: 'method_not_allowed' }, { Allow: 'GET' });
  }
  const ns = env.WHALE_ISLAND_REGISTRY;
  if (!ns) return json(503, { error: 'registry_unavailable' });

  try {
    const stub = ns.get(ns.idFromName(REGISTRY_OBJECT_NAME));
    const res = await stub.fetch('https://whale-island-registry/stats', { method: 'GET' });
    if (!res.ok) {
      cancelBody(res);
      return json(503, { error: 'registry_unavailable' });
    }
    const payload = (await res.json()) as WhaleIslandStatsResponse;
    return json(200, payload, { 'Cache-Control': 'public, max-age=30' });
  } catch (e) {
    console.error('whale-island stats failed', e instanceof Error ? e.name : 'error');
    return json(503, { error: 'registry_unavailable' });
  }
}
