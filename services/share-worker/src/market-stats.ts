// Market & Workshop interaction stats: deduplicated installs/downloads,
// idempotent likes, structured reaction tags, 14-day trending scores, and
// static R2 snapshot publishing (dl.chimneys.ai/market/stats.json).
//
// Write routes (Ed25519 signed, IP-guarded, no raw pubkey or IP stored):
//   POST /api/market/v1/install      record one deduplicated install
//   PUT  /api/market/v1/like         idempotent like/unlike toggle
//   PUT  /api/market/v1/reactions    idempotent 0..2 whitelist reaction tags
//   GET  /api/market/v1/me           recover this device's likes & reactions
//
// Public read fallback (primary reads go directly to dl.chimneys.ai):
//   GET|HEAD /market/stats.json

import { json, readCapped } from './api';
import type { Env } from './env';
import { COMMON, matchesEtag, type Ctx } from './files';
import { decodeFishBase64 } from './fish-canonical';
import { burstAllowed, clientKey } from './limits';
import { addDays, deviceCode, hmacHex, nextDayStart, statsDay } from './stats';
import { REGISTRY_OBJECT_NAME } from './whale-island';
import { kind as isWorkshopKind, sha256 } from './workshop-common';
import { loadState } from './workshop-state';

export const MARKET_STATS_OBJECT_NAME = 'global';
export const STATS_R2_KEY = 'market/stats.json';
export const MARKET_REACTION_TAGS = ['stable', 'adapted', 'useful', 'cute', 'polished', 'fun'] as const;
export type MarketReactionTag = (typeof MARKET_REACTION_TAGS)[number];

const REACTION_SET = new Set<string>(MARKET_REACTION_TAGS);
const MAX_REACTIONS_PER_ITEM = 2;
const MAX_ITEMS = 10_000;
const MAX_BODY = 2048;
const SIGN_WINDOW_S = 300;
const DAY_MS = 86_400_000;
const TREND_DAYS = 14;
const DAILY_RETENTION_DAYS = 30;
const DECAY_LAMBDA = 0.15;

export const MAX_DAILY_LIKES_PER_IP = 60;
export const MAX_DAILY_LIKES_PER_IP_ITEM = 3;
export const MAX_DAILY_INSTALLS_PER_IP = 100;
export const MAX_DAILY_INSTALLS_PER_IP_ITEM = 5;
export const MAX_DAILY_REACTIONS_PER_IP = 120;
export const MAX_DAILY_REACTIONS_PER_IP_ITEM = 6;

const PACKAGE_RE = /^(?:@[a-z0-9][a-z0-9._~-]*\/)?[a-z0-9][a-z0-9._~-]*$/;
const WORKSHOP_ID_RE = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });

export interface ParsedMarketTarget {
  key: string;
  domain: 'plugin' | 'workshop';
  id: string;
}

export interface MarketStatsItem {
  d: number;
  l: number;
  t: number;
  r?: Record<string, number>;
  is?: number;
}

export interface MarketStatsSnapshot {
  schema: 1;
  generatedAt: string;
  plugins: Record<string, MarketStatsItem>;
  workshop: Record<string, MarketStatsItem>;
}

export function isMarketStatsPath(path: string): boolean {
  return path === '/market/stats.json' || path.startsWith('/api/market/v1/');
}

export function parseMarketTarget(raw: unknown): ParsedMarketTarget | null {
  if (typeof raw !== 'string') return null;
  if (raw.startsWith('plugin:')) {
    const pkg = raw.slice('plugin:'.length);
    if (pkg.length < 1 || pkg.length > 214 || !PACKAGE_RE.test(pkg)) return null;
    return { key: raw, domain: 'plugin', id: pkg };
  }
  if (raw.startsWith('workshop:')) {
    const rest = raw.slice('workshop:'.length);
    const slash = rest.indexOf('/');
    if (slash < 1 || rest.indexOf('/', slash + 1) !== -1) return null;
    const k = rest.slice(0, slash);
    const id = rest.slice(slash + 1);
    if (!isWorkshopKind(k) || id.length < 1 || id.length > 40 || !WORKSHOP_ID_RE.test(id)) return null;
    return { key: raw, domain: 'workshop', id: rest };
  }
  return null;
}

export function isValidReactionTag(value: unknown): value is MarketReactionTag {
  return typeof value === 'string' && REACTION_SET.has(value);
}

/** Verifies an Ed25519-signed request using domain prefix `dsh.market.req.v1`.
 *  Headers: X-Market-Key (32B base64url), X-Market-Time (unix seconds, ±300s),
 *  X-Market-Sig (64B base64url). */
export async function verifyMarketRequest(
  request: Request,
  maxBytes: number,
  nowMs = Date.now(),
): Promise<{ pubKeyText: string; bytes: Uint8Array } | Response> {
  const keyText = request.headers.get('X-Market-Key');
  const sigText = request.headers.get('X-Market-Sig');
  const timeText = request.headers.get('X-Market-Time');
  const rawKey = decodeFishBase64(keyText, 32);
  const rawSig = decodeFishBase64(sigText, 64);
  if (!keyText || !rawKey || !rawSig || !timeText || !/^[0-9]{1,12}$/.test(timeText) || !Number.isSafeInteger(Number(timeText))) {
    return json(401, { error: 'bad_signature' });
  }
  const nowSec = Math.floor(nowMs / 1000);
  if (Math.abs(nowSec - Number(timeText)) > SIGN_WINDOW_S) {
    return json(401, { error: 'stale_request' });
  }
  const bytes = await readCapped(request, maxBytes);
  if (!bytes) return json(413, { error: 'too_large' });
  const bodyHash = await sha256(bytes);
  const pathname = new URL(request.url).pathname;
  const payload = encoder.encode(`dsh.market.req.v1\n${request.method}\n${pathname}\n${timeText}\n${bodyHash}`);
  const key = await crypto.subtle.importKey('raw', rawKey, 'Ed25519', false, ['verify']);
  const ok = await crypto.subtle.verify('Ed25519', key, rawSig, payload);
  if (!ok) return json(401, { error: 'bad_signature' });
  return { pubKeyText: keyText, bytes };
}

function parseJsonObject(bytes: Uint8Array): Record<string, unknown> | null {
  try {
    const parsed: unknown = JSON.parse(decoder.decode(bytes));
    return parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed)
      ? (parsed as Record<string, unknown>)
      : null;
  } catch {
    return null;
  }
}

function isJsonContentType(request: Request): boolean {
  return request.headers.get('Content-Type')?.split(';')[0]?.trim().toLowerCase() === 'application/json';
}

// ── Durable Object: MarketStats ──────────────────────────────────────────

type CounterRow = { item_key: string; downloads: number; likes: number; updated_at: number };
type ReactionCountRow = { item_key: string; tag: string; count: number };
type DailyRow = { item_key: string; day: string; downloads: number; likes_delta: number };
type CountRow = { count: number };
type MetaRow = { value: string };

export class MarketStats {
  now = () => Date.now();
  private initialized = false;
  private alarmDay?: string;

  constructor(private readonly state: DurableObjectState) {}

  private ensureSchema(): void {
    if (this.initialized) return;
    const sql = this.state.storage.sql;
    this.state.storage.transactionSync(() => {
      sql.exec(`
        CREATE TABLE IF NOT EXISTS item_counters (
          item_key   TEXT PRIMARY KEY,
          downloads  INTEGER NOT NULL DEFAULT 0,
          likes      INTEGER NOT NULL DEFAULT 0,
          updated_at INTEGER NOT NULL
        )
      `);
      sql.exec(`
        CREATE TABLE IF NOT EXISTS item_installs (
          item_key    TEXT NOT NULL,
          device_hash TEXT NOT NULL,
          day         TEXT NOT NULL,
          PRIMARY KEY (item_key, device_hash)
        ) WITHOUT ROWID
      `);
      sql.exec(`
        CREATE TABLE IF NOT EXISTS item_likes (
          item_key   TEXT NOT NULL,
          voter_hash TEXT NOT NULL,
          day        TEXT NOT NULL,
          PRIMARY KEY (item_key, voter_hash)
        ) WITHOUT ROWID
      `);
      sql.exec(`
        CREATE TABLE IF NOT EXISTS item_reactions (
          item_key   TEXT NOT NULL,
          voter_hash TEXT NOT NULL,
          tag        TEXT NOT NULL,
          PRIMARY KEY (item_key, voter_hash, tag)
        ) WITHOUT ROWID
      `);
      sql.exec(`
        CREATE TABLE IF NOT EXISTS item_reaction_counts (
          item_key TEXT NOT NULL,
          tag      TEXT NOT NULL,
          count    INTEGER NOT NULL DEFAULT 0,
          PRIMARY KEY (item_key, tag)
        ) WITHOUT ROWID
      `);
      sql.exec(`
        CREATE TABLE IF NOT EXISTS item_daily (
          item_key    TEXT NOT NULL,
          day         TEXT NOT NULL,
          downloads   INTEGER NOT NULL DEFAULT 0,
          likes_delta INTEGER NOT NULL DEFAULT 0,
          PRIMARY KEY (item_key, day)
        ) WITHOUT ROWID
      `);
      sql.exec('CREATE INDEX IF NOT EXISTS item_daily_day ON item_daily(day)');
      sql.exec(`
        CREATE TABLE IF NOT EXISTS ip_guard (
          day     TEXT NOT NULL,
          ip_hash TEXT NOT NULL,
          scope   TEXT NOT NULL,
          count   INTEGER NOT NULL,
          PRIMARY KEY (day, ip_hash, scope)
        ) WITHOUT ROWID
      `);
      sql.exec(`
        CREATE TABLE IF NOT EXISTS meta (
          key   TEXT PRIMARY KEY,
          value TEXT NOT NULL
        )
      `);
    });
    this.initialized = true;
  }

  private getMeta(key: string): string | null {
    const rows = this.state.storage.sql.exec<MetaRow>('SELECT value FROM meta WHERE key = ?', key).toArray();
    return rows[0]?.value ?? null;
  }

  private setMeta(key: string, value: string): void {
    this.state.storage.sql.exec('INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value', key, value);
  }

  private bumpRevision(): number {
    const next = Number(this.getMeta('rev') ?? '0') + 1;
    this.setMeta('rev', String(next));
    return next;
  }

  private getCounter(itemKey: string): { downloads: number; likes: number; exists: boolean } {
    const row = this.state.storage.sql
      .exec<{ downloads: number; likes: number }>('SELECT downloads, likes FROM item_counters WHERE item_key = ?', itemKey)
      .toArray()[0];
    return row ? { downloads: row.downloads, likes: row.likes, exists: true } : { downloads: 0, likes: 0, exists: false };
  }

  private totalItems(): number {
    return this.state.storage.sql.exec<CountRow>('SELECT COUNT(*) AS count FROM item_counters').one().count;
  }

  private guardCount(day: string, ipHash: string, scope: string): number {
    const row = this.state.storage.sql
      .exec<CountRow>('SELECT count FROM ip_guard WHERE day = ? AND ip_hash = ? AND scope = ?', day, ipHash, scope)
      .toArray()[0];
    return row?.count ?? 0;
  }

  private bumpGuard(day: string, ipHash: string, scope: string, delta: number): void {
    this.state.storage.sql.exec(
      'INSERT INTO ip_guard (day, ip_hash, scope, count) VALUES (?, ?, ?, ?) ON CONFLICT(day, ip_hash, scope) DO UPDATE SET count = count + excluded.count',
      day, ipHash, scope, delta,
    );
  }

  private reactionsForItem(itemKey: string): Record<string, number> {
    const rows = this.state.storage.sql
      .exec<{ tag: string; count: number }>('SELECT tag, count FROM item_reaction_counts WHERE item_key = ? AND count > 0 ORDER BY tag', itemKey)
      .toArray();
    const out: Record<string, number> = {};
    for (const r of rows) out[r.tag] = r.count;
    return out;
  }

  private async ensureCleanupAlarm(nowMs: number): Promise<void> {
    const day = statsDay(nowMs);
    if (this.alarmDay === day) return;
    await this.state.storage.setAlarm(nextDayStart(nowMs));
    this.alarmDay = day;
  }

  async alarm(): Promise<void> {
    this.ensureSchema();
    const nowMs = this.now();
    const today = statsDay(nowMs);
    const dailyCutoff = addDays(today, -DAILY_RETENTION_DAYS);
    const sql = this.state.storage.sql;
    const hasRemaining = this.state.storage.transactionSync(() => {
      sql.exec('DELETE FROM ip_guard WHERE day < ?', today);
      sql.exec('DELETE FROM item_daily WHERE day < ?', dailyCutoff);
      const guardLeft = sql.exec('SELECT 1 FROM ip_guard LIMIT 1').toArray().length > 0;
      const dailyLeft = sql.exec('SELECT 1 FROM item_daily LIMIT 1').toArray().length > 0;
      return guardLeft || dailyLeft;
    });
    this.alarmDay = undefined;
    if (hasRemaining) {
      await this.state.storage.setAlarm(nextDayStart(nowMs));
      this.alarmDay = today;
    }
  }

  private handleInstall(itemKey: string, deviceHash: string, ipHash: string): { status: number; body: Record<string, unknown>; mutated: boolean } {
    const nowMs = this.now();
    const today = statsDay(nowMs);
    const sql = this.state.storage.sql;
    return this.state.storage.transactionSync(() => {
      const existing = sql
        .exec('SELECT 1 FROM item_installs WHERE item_key = ? AND device_hash = ?', itemKey, deviceHash)
        .toArray();
      if (existing.length > 0) {
        const cur = this.getCounter(itemKey);
        return { status: 200, body: { target: itemKey, downloads: cur.downloads, likes: cur.likes, counted: false }, mutated: false };
      }
      const cur = this.getCounter(itemKey);
      if (!cur.exists && this.totalItems() >= MAX_ITEMS) {
        return { status: 503, body: { error: 'capacity_exceeded' }, mutated: false };
      }
      if (
        this.guardCount(today, ipHash, 'dl:all') >= MAX_DAILY_INSTALLS_PER_IP ||
        this.guardCount(today, ipHash, `dl:${itemKey}`) >= MAX_DAILY_INSTALLS_PER_IP_ITEM
      ) {
        return { status: 429, body: { error: 'rate_limited' }, mutated: false };
      }
      this.bumpGuard(today, ipHash, 'dl:all', 1);
      this.bumpGuard(today, ipHash, `dl:${itemKey}`, 1);
      sql.exec('INSERT INTO item_installs (item_key, device_hash, day) VALUES (?, ?, ?)', itemKey, deviceHash, today);
      sql.exec(
        'INSERT INTO item_counters (item_key, downloads, likes, updated_at) VALUES (?, 1, 0, ?) ON CONFLICT(item_key) DO UPDATE SET downloads = downloads + 1, updated_at = excluded.updated_at',
        itemKey, nowMs,
      );
      sql.exec(
        'INSERT INTO item_daily (item_key, day, downloads, likes_delta) VALUES (?, ?, 1, 0) ON CONFLICT(item_key, day) DO UPDATE SET downloads = downloads + 1',
        itemKey, today,
      );
      this.bumpRevision();
      return { status: 200, body: { target: itemKey, downloads: cur.downloads + 1, likes: cur.likes, counted: true }, mutated: true };
    });
  }

  private handleLike(itemKey: string, voterHash: string, ipHash: string, liked: boolean): { status: number; body: Record<string, unknown>; mutated: boolean } {
    const nowMs = this.now();
    const today = statsDay(nowMs);
    const sql = this.state.storage.sql;
    return this.state.storage.transactionSync(() => {
      const existing = sql
        .exec('SELECT 1 FROM item_likes WHERE item_key = ? AND voter_hash = ?', itemKey, voterHash)
        .toArray();
      const wasLiked = existing.length > 0;
      const cur = this.getCounter(itemKey);

      if (liked === wasLiked) {
        return { status: 200, body: { target: itemKey, liked, downloads: cur.downloads, likes: cur.likes }, mutated: false };
      }

      if (liked) {
        if (!cur.exists && this.totalItems() >= MAX_ITEMS) {
          return { status: 503, body: { error: 'capacity_exceeded' }, mutated: false };
        }
        if (
          this.guardCount(today, ipHash, 'like:all') >= MAX_DAILY_LIKES_PER_IP ||
          this.guardCount(today, ipHash, `like:${itemKey}`) >= MAX_DAILY_LIKES_PER_IP_ITEM
        ) {
          return { status: 429, body: { error: 'rate_limited' }, mutated: false };
        }
        this.bumpGuard(today, ipHash, 'like:all', 1);
        this.bumpGuard(today, ipHash, `like:${itemKey}`, 1);
        sql.exec('INSERT INTO item_likes (item_key, voter_hash, day) VALUES (?, ?, ?)', itemKey, voterHash, today);
        sql.exec(
          'INSERT INTO item_counters (item_key, downloads, likes, updated_at) VALUES (?, 0, 1, ?) ON CONFLICT(item_key) DO UPDATE SET likes = likes + 1, updated_at = excluded.updated_at',
          itemKey, nowMs,
        );
        sql.exec(
          'INSERT INTO item_daily (item_key, day, downloads, likes_delta) VALUES (?, ?, 0, 1) ON CONFLICT(item_key, day) DO UPDATE SET likes_delta = likes_delta + 1',
          itemKey, today,
        );
        this.bumpRevision();
        return { status: 200, body: { target: itemKey, liked: true, downloads: cur.downloads, likes: cur.likes + 1 }, mutated: true };
      }

      // Unlike: never consumes IP guard quota.
      sql.exec('DELETE FROM item_likes WHERE item_key = ? AND voter_hash = ?', itemKey, voterHash);
      const nextLikes = Math.max(0, cur.likes - 1);
      if (cur.exists) {
        sql.exec('UPDATE item_counters SET likes = ?, updated_at = ? WHERE item_key = ?', nextLikes, nowMs, itemKey);
      }
      sql.exec(
        'INSERT INTO item_daily (item_key, day, downloads, likes_delta) VALUES (?, ?, 0, -1) ON CONFLICT(item_key, day) DO UPDATE SET likes_delta = likes_delta - 1',
        itemKey, today,
      );
      this.bumpRevision();
      return { status: 200, body: { target: itemKey, liked: false, downloads: cur.downloads, likes: nextLikes }, mutated: true };
    });
  }

  private handleReactions(
    itemKey: string,
    voterHash: string,
    ipHash: string,
    tags: MarketReactionTag[],
  ): { status: number; body: Record<string, unknown>; mutated: boolean } {
    const nowMs = this.now();
    const today = statsDay(nowMs);
    const sql = this.state.storage.sql;
    return this.state.storage.transactionSync(() => {
      const prevRows = sql
        .exec<{ tag: string }>('SELECT tag FROM item_reactions WHERE item_key = ? AND voter_hash = ? ORDER BY tag', itemKey, voterHash)
        .toArray();
      const prevSet = new Set<string>(prevRows.map((r) => r.tag));
      const nextSet = new Set<string>(tags);
      const toAdd = tags.filter((t) => !prevSet.has(t));
      const toRemove = prevRows.map((r) => r.tag).filter((t) => !nextSet.has(t));
      const sorted = [...nextSet].sort();

      if (toAdd.length === 0 && toRemove.length === 0) {
        return { status: 200, body: { target: itemKey, tags: sorted, reactions: this.reactionsForItem(itemKey) }, mutated: false };
      }

      if (toAdd.length > 0) {
        const cur = this.getCounter(itemKey);
        if (!cur.exists && this.totalItems() >= MAX_ITEMS) {
          return { status: 503, body: { error: 'capacity_exceeded' }, mutated: false };
        }
        if (
          this.guardCount(today, ipHash, 'react:all') + toAdd.length > MAX_DAILY_REACTIONS_PER_IP ||
          this.guardCount(today, ipHash, `react:${itemKey}`) + toAdd.length > MAX_DAILY_REACTIONS_PER_IP_ITEM
        ) {
          return { status: 429, body: { error: 'rate_limited' }, mutated: false };
        }
        this.bumpGuard(today, ipHash, 'react:all', toAdd.length);
        this.bumpGuard(today, ipHash, `react:${itemKey}`, toAdd.length);
        if (!cur.exists) {
          sql.exec('INSERT OR IGNORE INTO item_counters (item_key, downloads, likes, updated_at) VALUES (?, 0, 0, ?)', itemKey, nowMs);
        }
      }

      for (const tag of toRemove) {
        sql.exec('DELETE FROM item_reactions WHERE item_key = ? AND voter_hash = ? AND tag = ?', itemKey, voterHash, tag);
        sql.exec('UPDATE item_reaction_counts SET count = MAX(0, count - 1) WHERE item_key = ? AND tag = ?', itemKey, tag);
        sql.exec('DELETE FROM item_reaction_counts WHERE item_key = ? AND tag = ? AND count <= 0', itemKey, tag);
      }
      for (const tag of toAdd) {
        sql.exec('INSERT INTO item_reactions (item_key, voter_hash, tag) VALUES (?, ?, ?)', itemKey, voterHash, tag);
        sql.exec(
          'INSERT INTO item_reaction_counts (item_key, tag, count) VALUES (?, ?, 1) ON CONFLICT(item_key, tag) DO UPDATE SET count = count + 1',
          itemKey, tag,
        );
      }
      this.bumpRevision();
      return { status: 200, body: { target: itemKey, tags: sorted, reactions: this.reactionsForItem(itemKey) }, mutated: true };
    });
  }

  private handleMe(voterHash: string): { likes: string[]; reactions: Record<string, string[]> } {
    const sql = this.state.storage.sql;
    const likes = sql
      .exec<{ item_key: string }>('SELECT item_key FROM item_likes WHERE voter_hash = ? ORDER BY item_key', voterHash)
      .toArray()
      .map((r) => r.item_key);
    const reactionRows = sql
      .exec<{ item_key: string; tag: string }>('SELECT item_key, tag FROM item_reactions WHERE voter_hash = ? ORDER BY item_key, tag', voterHash)
      .toArray();
    const reactions: Record<string, string[]> = {};
    for (const r of reactionRows) {
      let list = reactions[r.item_key];
      if (!list) reactions[r.item_key] = list = [];
      list.push(r.tag);
    }
    return { likes, reactions };
  }

  private buildSnapshot(workshopIslands: Record<string, number>, nowMs: number): MarketStatsSnapshot {
    const sql = this.state.storage.sql;
    const today = statsDay(nowMs);
    const todayMs = Date.parse(`${today}T00:00:00Z`);
    const since = addDays(today, -(TREND_DAYS - 1));

    const counters = sql.exec<CounterRow>('SELECT item_key, downloads, likes, updated_at FROM item_counters').toArray();
    const reactionRows = sql
      .exec<ReactionCountRow>('SELECT item_key, tag, count FROM item_reaction_counts WHERE count > 0 ORDER BY item_key, tag')
      .toArray();
    const dailyRows = sql
      .exec<DailyRow>('SELECT item_key, day, downloads, likes_delta FROM item_daily WHERE day >= ? AND day <= ?', since, today)
      .toArray();

    const reactionsByKey = new Map<string, Record<string, number>>();
    for (const r of reactionRows) {
      let bucket = reactionsByKey.get(r.item_key);
      if (!bucket) reactionsByKey.set(r.item_key, (bucket = {}));
      bucket[r.tag] = r.count;
    }

    const trendByKey = new Map<string, number>();
    for (const r of dailyRows) {
      const dayMs = Date.parse(`${r.day}T00:00:00Z`);
      if (!Number.isFinite(dayMs)) continue;
      const ageDays = Math.max(0, Math.round((todayMs - dayMs) / DAY_MS));
      if (ageDays >= TREND_DAYS) continue;
      const contribution = (r.downloads + Math.max(0, r.likes_delta) * 3) * Math.exp(-DECAY_LAMBDA * ageDays);
      trendByKey.set(r.item_key, (trendByKey.get(r.item_key) ?? 0) + contribution);
    }

    const plugins: Record<string, MarketStatsItem> = {};
    const workshop: Record<string, MarketStatsItem> = {};

    const allKeys = new Set<string>(counters.map((c) => c.item_key));
    for (const wsId of Object.keys(workshopIslands)) allKeys.add(`workshop:${wsId}`);

    const counterMap = new Map(counters.map((c) => [c.item_key, c]));
    for (const key of [...allKeys].sort()) {
      const parsed = parseMarketTarget(key);
      if (!parsed) continue;
      const c = counterMap.get(key);
      const d = c?.downloads ?? 0;
      const l = c?.likes ?? 0;
      const t = Math.round(trendByKey.get(key) ?? 0);
      const r = reactionsByKey.get(key);
      const is = parsed.domain === 'workshop' ? workshopIslands[parsed.id] : undefined;
      if (d === 0 && l === 0 && t === 0 && !r && is === undefined) continue;
      const entry: MarketStatsItem = { d, l, t };
      if (r && Object.keys(r).length > 0) entry.r = r;
      if (is !== undefined) entry.is = is;
      if (parsed.domain === 'plugin') plugins[parsed.id] = entry;
      else workshop[parsed.id] = entry;
    }

    return {
      schema: 1,
      generatedAt: new Date(nowMs).toISOString(),
      plugins,
      workshop,
    };
  }

  async fetch(request: Request): Promise<Response> {
    this.ensureSchema();
    const pathname = new URL(request.url).pathname;

    if (request.method === 'POST' && pathname === '/install') {
      const body = (await request.json()) as { itemKey: string; deviceHash: string; ipHash: string };
      const res = this.handleInstall(body.itemKey, body.deviceHash, body.ipHash);
      if (res.mutated) await this.ensureCleanupAlarm(this.now());
      return Response.json(res.body, { status: res.status });
    }

    if (request.method === 'PUT' && pathname === '/like') {
      const body = (await request.json()) as { itemKey: string; voterHash: string; ipHash: string; liked: boolean };
      const res = this.handleLike(body.itemKey, body.voterHash, body.ipHash, body.liked);
      if (res.mutated) await this.ensureCleanupAlarm(this.now());
      return Response.json(res.body, { status: res.status });
    }

    if (request.method === 'PUT' && pathname === '/reactions') {
      const body = (await request.json()) as { itemKey: string; voterHash: string; ipHash: string; tags: MarketReactionTag[] };
      const res = this.handleReactions(body.itemKey, body.voterHash, body.ipHash, body.tags);
      if (res.mutated) await this.ensureCleanupAlarm(this.now());
      return Response.json(res.body, { status: res.status });
    }

    if (request.method === 'POST' && pathname === '/me') {
      const body = (await request.json()) as { voterHash: string };
      return Response.json(this.handleMe(body.voterHash));
    }

    if (request.method === 'POST' && pathname === '/export') {
      const body = (await request.json()) as {
        workshopIslands?: Record<string, number>;
        stateSig?: string;
        force?: boolean;
      };
      const nowMs = this.now();
      const today = statsDay(nowMs);
      const rev = this.getMeta('rev') ?? '0';
      const sig = `${rev}:${today}:${body.stateSig ?? ''}`;
      const lastSig = this.getMeta('published_sig');
      if (!body.force && lastSig === sig) {
        return Response.json({ dirty: false, sig });
      }
      const snapshot = this.buildSnapshot(body.workshopIslands ?? {}, nowMs);
      return Response.json({ dirty: true, sig, snapshot });
    }

    if (request.method === 'POST' && pathname === '/mark-published') {
      const body = (await request.json()) as { sig: string };
      if (typeof body.sig === 'string') this.setMeta('published_sig', body.sig);
      return new Response(null, { status: 204 });
    }

    return Response.json({ error: 'not_found' }, { status: 404 });
  }
}

// ── Caching & Snapshot Helpers ───────────────────────────────────────────

const STATS_CACHE_TTL_MS = 300_000;
const statsMemory = new WeakMap<Env, { at: number; snapshot: MarketStatsSnapshot; text: string }>();

function validStatsSnapshot(v: unknown): v is MarketStatsSnapshot {
  if (!v || typeof v !== 'object' || Array.isArray(v)) return false;
  const o = v as Record<string, unknown>;
  return (
    o.schema === 1 &&
    typeof o.generatedAt === 'string' &&
    !!o.plugins && typeof o.plugins === 'object' && !Array.isArray(o.plugins) &&
    !!o.workshop && typeof o.workshop === 'object' && !Array.isArray(o.workshop)
  );
}

/** Reads the cached stats snapshot for `/p/<pkg>` rendering without blocking
 *  or failing the page when unavailable. */
export async function loadCachedMarketStats(env: Env, nowMs = Date.now()): Promise<MarketStatsSnapshot | null> {
  const cached = statsMemory.get(env);
  if (cached && nowMs - cached.at < STATS_CACHE_TTL_MS) return cached.snapshot;
  if (!env.DL) return null;
  try {
    const obj = await env.DL.get(STATS_R2_KEY);
    if (!obj) return null;
    const text = await obj.text();
    const parsed: unknown = JSON.parse(text);
    if (!validStatsSnapshot(parsed)) return null;
    statsMemory.set(env, { at: nowMs, snapshot: parsed, text });
    return parsed;
  } catch {
    return cached?.snapshot ?? null;
  }
}

async function resolveWorkshopIslands(env: Env): Promise<{ workshopIslands: Record<string, number>; workshopRev: number; islandCount: number }> {
  let workshopRev = 0;
  const authorByWork = new Map<string, number>();
  try {
    const snapshot = await loadState(env);
    workshopRev = snapshot.state.revision;
    const byId = new Map(snapshot.state.submissions.map((s) => [s.submissionId, s]));
    for (const sid of snapshot.state.current) {
      const s = byId.get(sid);
      if (s) authorByWork.set(`${s.metadata.kind}/${s.metadata.id}`, s.owner.accountId);
    }
  } catch {
    // Missing/corrupt workshop state leaves islands empty rather than failing stats export.
  }

  const workshopIslands: Record<string, number> = {};
  let islandCount = 0;
  if (env.WHALE_ISLAND_REGISTRY && authorByWork.size > 0) {
    try {
      const githubIds = [...new Set(authorByWork.values())];
      const stub = env.WHALE_ISLAND_REGISTRY.get(env.WHALE_ISLAND_REGISTRY.idFromName(REGISTRY_OBJECT_NAME));
      const res = await stub.fetch('https://whale-island-registry/lookup', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ githubIds }),
      });
      if (res.ok) {
        const data = (await res.json()) as { islands?: Record<string, number>; totalClaimed?: number };
        islandCount = typeof data.totalClaimed === 'number' ? data.totalClaimed : 0;
        if (data.islands) {
          for (const [workId, githubId] of authorByWork) {
            const serial = data.islands[String(githubId)];
            if (typeof serial === 'number' && Number.isSafeInteger(serial) && serial >= 1) {
              workshopIslands[workId] = serial;
            }
          }
        }
      } else {
        islandCount = -1;
      }
    } catch {
      islandCount = -1;
    }
  }
  return { workshopIslands, workshopRev, islandCount };
}

/** Cron publisher: exports aggregated MarketStats + workshop creator islands
 *  onto the public R2 bucket `DL` at `market/stats.json` only when dirty or
 *  when the public object does not yet exist. */
export async function publishMarketStats(env: Env): Promise<void> {
  if (!env.MARKET_STATS || !env.DL) return;
  const { workshopIslands, workshopRev, islandCount } = await resolveWorkshopIslands(env);
  const stateSig = `${workshopRev}:${islandCount}`;
  const stub = env.MARKET_STATS.get(env.MARKET_STATS.idFromName(MARKET_STATS_OBJECT_NAME));

  let res = await stub.fetch('https://market-stats/export', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ workshopIslands, stateSig, force: false }),
  });
  if (!res.ok) throw new Error(`market-stats-export-failed:${res.status}`);
  let data = (await res.json()) as { dirty: boolean; sig: string; snapshot?: MarketStatsSnapshot };

  if (!data.dirty) {
    const head = await env.DL.head(STATS_R2_KEY);
    if (head) return;
    res = await stub.fetch('https://market-stats/export', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ workshopIslands, stateSig, force: true }),
    });
    if (!res.ok) throw new Error(`market-stats-export-failed:${res.status}`);
    data = (await res.json()) as { dirty: boolean; sig: string; snapshot?: MarketStatsSnapshot };
  }

  if (!data.snapshot) return;
  const text = JSON.stringify(data.snapshot);
  await env.DL.put(STATS_R2_KEY, text, {
    httpMetadata: { contentType: 'application/json; charset=utf-8', cacheControl: 'public, max-age=300' },
  });
  statsMemory.set(env, { at: Date.now(), snapshot: data.snapshot, text });
  // Only mark published if island lookup succeeded (islandCount >= 0) so transient failures retry.
  if (islandCount >= 0) {
    await stub.fetch('https://market-stats/mark-published', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ sig: data.sig }),
    });
  }
}

/** Passive legacy fallback for public Workshop ZIP downloads (GET without Range
 *  or `bytes=0-`, and without `X-Market-Client-Telemetry: 1`). Never throws. */
export async function recordPassiveWorkshopDownload(
  env: Env,
  request: Request,
  kind: string,
  id: string,
  nowMs = Date.now(),
): Promise<void> {
  if (!env.MARKET_STATS || !env.USAGE_SECRET) return;
  try {
    const target = parseMarketTarget(`workshop:${kind}/${id}`);
    if (!target) return;
    const today = statsDay(nowMs);
    const code = await deviceCode(env, request, nowMs);
    if (!code) return;
    const [deviceHash, ipHash] = await Promise.all([
      hmacHex(env.USAGE_SECRET, `mpd\n${today}\n${code}`, 16),
      hmacHex(env.USAGE_SECRET, `mip\n${today}\n${clientKey(request)}`, 16),
    ]);
    const stub = env.MARKET_STATS.get(env.MARKET_STATS.idFromName(MARKET_STATS_OBJECT_NAME));
    await stub.fetch('https://market-stats/install', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ itemKey: target.key, deviceHash, ipHash }),
    });
  } catch {
    // Passive counting never interferes with ZIP downloads.
  }
}

// ── Public HTTP Router ───────────────────────────────────────────────────

const STATS_PUBLIC_HEADERS: Record<string, string> = {
  ...COMMON,
  'Content-Type': 'application/json; charset=utf-8',
  'Access-Control-Allow-Origin': '*',
  'Cache-Control': 'public, max-age=300',
};

async function serveStatsJson(request: Request, env: Env): Promise<Response> {
  if (request.method === 'OPTIONS') {
    return new Response(null, {
      status: 204,
      headers: {
        ...COMMON,
        'Access-Control-Allow-Origin': '*',
        'Access-Control-Allow-Methods': 'GET, HEAD, OPTIONS',
        'Access-Control-Allow-Headers': 'If-None-Match',
        'Access-Control-Max-Age': '300',
      },
    });
  }
  if (request.method !== 'GET' && request.method !== 'HEAD') {
    return new Response(null, { status: 405, headers: { ...COMMON, Allow: 'GET, HEAD, OPTIONS' } });
  }
  const head = request.method === 'HEAD';
  let text: string | null = null;
  if (env.DL) {
    try {
      const obj = await env.DL.get(STATS_R2_KEY);
      if (obj) text = await obj.text();
    } catch {
      // Fall through to live export when R2 read fails.
    }
  }
  if (text === null) {
    if (!env.MARKET_STATS) return json(503, { error: 'stats_unavailable' });
    const { workshopIslands } = await resolveWorkshopIslands(env);
    const stub = env.MARKET_STATS.get(env.MARKET_STATS.idFromName(MARKET_STATS_OBJECT_NAME));
    const res = await stub.fetch('https://market-stats/export', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ workshopIslands, stateSig: 'fallback', force: true }),
    });
    if (!res.ok) return json(503, { error: 'stats_unavailable' });
    const data = (await res.json()) as { snapshot?: MarketStatsSnapshot };
    if (!data.snapshot) return json(503, { error: 'stats_unavailable' });
    text = JSON.stringify(data.snapshot);
  }
  const tag = `"${await sha256(text)}"`;
  const headers = { ...STATS_PUBLIC_HEADERS, ETag: tag };
  if (matchesEtag(request.headers.get('If-None-Match'), tag)) {
    return new Response(null, { status: 304, headers });
  }
  return new Response(head ? null : text, {
    status: 200,
    headers: { ...headers, 'Content-Length': String(encoder.encode(text).length) },
  });
}

export async function marketStats(request: Request, env: Env, _ctx: Ctx): Promise<Response> {
  const pathname = new URL(request.url).pathname;
  if (pathname === '/market/stats.json') return serveStatsJson(request, env);

  const action = pathname.slice('/api/market/v1'.length);
  const expectedMethod =
    action === '/install' ? 'POST'
      : action === '/like' || action === '/reactions' ? 'PUT'
        : action === '/me' ? 'GET'
          : null;
  if (!expectedMethod) return json(404, { error: 'not_found' });
  if (request.method !== expectedMethod) {
    return json(405, { error: 'method_not_allowed' }, { Allow: expectedMethod });
  }
  if (!env.MARKET_STATS || !env.USAGE_SECRET) {
    return json(503, { error: 'stats_unavailable' });
  }

  const client = clientKey(request);
  if (!(await burstAllowed(env.MARKET_STATS_LIMIT, `mstats:${client}`))) {
    return json(429, { error: 'rate_limited' }, { 'Retry-After': '60' });
  }

  if (expectedMethod !== 'GET' && !isJsonContentType(request)) {
    return json(415, { error: 'unsupported_media_type' });
  }

  const verified = await verifyMarketRequest(request, expectedMethod === 'GET' ? 0 : MAX_BODY);
  if (verified instanceof Response) return verified;

  const stub = env.MARKET_STATS.get(env.MARKET_STATS.idFromName(MARKET_STATS_OBJECT_NAME));
  const today = statsDay();

  if (action === '/me') {
    const voterHash = await hmacHex(env.USAGE_SECRET, `ml\n${verified.pubKeyText}`, 16);
    const res = await stub.fetch('https://market-stats/me', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ voterHash }),
    });
    return json(res.status, await res.json());
  }

  const body = parseJsonObject(verified.bytes);
  if (!body) return json(400, { error: 'bad_request' });
  const target = parseMarketTarget(body.target);
  if (!target) return json(400, { error: 'bad_request' });

  const ipHash = await hmacHex(env.USAGE_SECRET, `mip\n${today}\n${client}`, 16);

  if (action === '/install') {
    if (Object.keys(body).length !== 1) return json(400, { error: 'bad_request' });
    const deviceHash = await hmacHex(env.USAGE_SECRET, `mi\n${verified.pubKeyText}`, 16);
    const res = await stub.fetch('https://market-stats/install', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ itemKey: target.key, deviceHash, ipHash }),
    });
    return json(res.status, await res.json());
  }

  const voterHash = await hmacHex(env.USAGE_SECRET, `ml\n${verified.pubKeyText}`, 16);

  if (action === '/like') {
    if (Object.keys(body).length !== 2 || typeof body.liked !== 'boolean') {
      return json(400, { error: 'bad_request' });
    }
    const res = await stub.fetch('https://market-stats/like', {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ itemKey: target.key, voterHash, ipHash, liked: body.liked }),
    });
    return json(res.status, await res.json());
  }

  // PUT /api/market/v1/reactions
  if (
    Object.keys(body).length !== 2 ||
    !Array.isArray(body.tags) ||
    body.tags.length > MAX_REACTIONS_PER_ITEM ||
    !body.tags.every(isValidReactionTag) ||
    new Set(body.tags).size !== body.tags.length
  ) {
    return json(400, { error: 'bad_request' });
  }
  const res = await stub.fetch('https://market-stats/reactions', {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ itemKey: target.key, voterHash, ipHash, tags: body.tags }),
  });
  return json(res.status, await res.json());
}
