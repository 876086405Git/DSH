// One public card and one bounded queue of opaque ciphertext per fishId.
import { failureCategory, json, jsonText, readCapped } from './api';
import type { Env } from './env';
import { FISH_CARD_LIMIT, canonicalJson, decodeFishBase64, fishIdFromKey, verifyFishCard } from './fish-canonical';
import { burstAllowed, clientKey } from './limits';
import { sha256 } from './workshop-common';

const ROUTE = /^\/api\/fish\/v1\/([a-f0-9]{20})\/(card|mail|mail\/ack)$/;
const FRAME_LIMIT = 8192;
const MAILBOX_LIMIT = 64 * 1024;
const SOURCE_FRAMES = 8;
const SOURCE_BYTES = 16 * 1024;
const WEEK = 7 * 86_400_000;
const WINDOW = 5 * 60_000;
const PUBLIC = { 'Cache-Control': 'public, max-age=60' };
const METHODS: Record<string, string[]> = { card: ['GET', 'PUT', 'DELETE'], mail: ['GET', 'POST'], 'mail/ack': ['POST'] };
const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });

const error = (status: number, code: string, extra?: Record<string, string>) => json(status, { error: code }, extra);
const done = () => new Response(null, { status: 204, headers: { 'Cache-Control': 'no-store' } });

function parse(bytes: Uint8Array): unknown {
  try { return JSON.parse(decoder.decode(bytes)); } catch { return undefined; }
}

async function signedBody(request: Request, fishId: string, limit: number): Promise<{ headers: Headers; bytes: Uint8Array } | Response> {
  const key = decodeFishBase64(request.headers.get('X-Fish-Key'), 32);
  const sigText = request.headers.get('X-Fish-Sig');
  const sig = decodeFishBase64(sigText, 64);
  const time = request.headers.get('X-Fish-Time');
  if (!key || !sig || !sigText || !time || !/^[0-9]{1,16}$/.test(time) || !Number.isSafeInteger(Number(time))) {
    return error(401, 'bad_signature');
  }
  if (Math.abs(Date.now() - Number(time)) > WINDOW) return error(401, 'stale_request');
  if (await fishIdFromKey(key) !== fishId) return error(401, 'bad_signature');
  const bytes = await readCapped(request, limit);
  if (!bytes) return error(413, 'too_large');
  const hash = await sha256(bytes);
  const path = new URL(request.url).pathname;
  const payload = encoder.encode(`dsh.fish.req.v1\n${request.method}\n${path}\n${time}\n${hash}`);
  const signingKey = await crypto.subtle.importKey('raw', key, 'Ed25519', false, ['verify']);
  if (!await crypto.subtle.verify('Ed25519', signingKey, sig, payload)) return error(401, 'bad_signature');
  return { headers: new Headers({ 'X-Fish-Time': time, 'X-Fish-Sig': sigText }), bytes };
}

export async function fishMailbox(request: Request, env: Env): Promise<Response> {
  const match = ROUTE.exec(new URL(request.url).pathname);
  if (!match) return error(404, 'not_found');
  const fishId = match[1]!;
  const action = match[2]!;
  const method = request.method;
  if (!METHODS[action]!.includes(method)) return json(405, { error: 'bad_request' }, { Allow: METHODS[action]!.join(', ') });
  const ns = env.BLIND_MAILBOX;
  if (!ns) return error(503, 'internal');
  const url = 'https://mailbox/' + action;
  let stage = 'request';
  try {
    if (action === 'card' && method === 'GET') {
      stage = 'mailbox';
      return await ns.get(ns.idFromName(fishId)).fetch(url);
    }

    if (action === 'mail' && method === 'POST') {
      const client = await sha256('dsh.fish.mail.quota.v1\n' + clientKey(request));
      if (!await burstAllowed(env.FISH_MAIL_LIMIT, client)) return error(429, 'rate_limited', { 'Retry-After': '60' });
      const bytes = await readCapped(request, FRAME_LIMIT);
      if (!bytes) return error(413, 'too_large');
      if (!bytes.length) return error(400, 'bad_request');
      const quotas = env.FISH_MAIL_QUOTA;
      if (!quotas) return error(503, 'internal');
      stage = 'quota';
      const quota = await quotas.get(quotas.idFromName(client)).fetch('https://quota/reserve', {
        method, body: String(bytes.length),
      });
      if (!quota.ok) return quota;
      stage = 'mailbox';
      return await ns.get(ns.idFromName(fishId)).fetch(url, { method, headers: { 'X-Fish-Source': client }, body: bytes });
    }

    // Even a queue of 65,536 one-byte frames fits in a single ack of UUIDs.
    const limit = action === 'mail/ack' ? 4 * 1024 * 1024 : method === 'PUT' ? 16 * 1024 : 0;
    const signed = await signedBody(request, fishId, limit);
    if (signed instanceof Response) return signed;
    const { headers, bytes } = signed;
    let body: string | undefined;
    if (method === 'PUT') {
      const card = parse(bytes);
      if (card === undefined) return error(400, 'bad_request');
      try {
        body = canonicalJson(card);
      } catch (cause) {
        if (cause instanceof TypeError || cause instanceof RangeError) return error(400, 'bad_request');
        throw cause;
      }
      if (encoder.encode(body).byteLength > FISH_CARD_LIMIT) return error(413, 'too_large');
      if (!await verifyFishCard(card, fishId)) return error(401, 'bad_signature');
    } else if (action === 'mail/ack') {
      const ack = parse(bytes) as { ids?: unknown } | undefined;
      if (!Array.isArray(ack?.ids) || !ack.ids.every(id => typeof id === 'string')) return error(400, 'bad_request');
      body = JSON.stringify(ack.ids.filter(id => id.length === 36));
    }
    stage = 'mailbox';
    return await ns.get(ns.idFromName(fishId)).fetch(url, { method, headers, body });
  } catch (cause) {
    // Keep only bounded runtime flags; exception text can contain request data.
    console.error('fish mailbox failed', { method, action, stage, category: failureCategory(cause) });
    return error(503, 'internal');
  }
}

export class BlindMailbox {
  now = () => Date.now();
  private initialized = false;
  private frameBytes?: number;
  private scheduledAlarm?: number;

  constructor(private readonly state: DurableObjectState) {}

  private schema(): void {
    if (this.initialized) return;
    const sql = this.state.storage.sql;
    sql.exec('CREATE TABLE IF NOT EXISTS frames (id TEXT PRIMARY KEY, at INTEGER NOT NULL, body TEXT NOT NULL, bytes INTEGER NOT NULL)');
    sql.exec('CREATE INDEX IF NOT EXISTS frame_time ON frames(at)');
    // Keep the four-column frame table readable and writable by prior versions.
    // Legacy rows have no source mapping and still count toward total capacity.
    sql.exec('CREATE TABLE IF NOT EXISTS frame_sources (id TEXT PRIMARY KEY REFERENCES frames(id) ON DELETE CASCADE, source TEXT NOT NULL) WITHOUT ROWID');
    sql.exec('CREATE INDEX IF NOT EXISTS frame_sources_source ON frame_sources(source)');
    sql.exec('CREATE TABLE IF NOT EXISTS seen (sig TEXT PRIMARY KEY, until INTEGER NOT NULL) WITHOUT ROWID');
    sql.exec('CREATE INDEX IF NOT EXISTS seen_until ON seen(until)');
    this.initialized = true;
  }

  // Rebuild from SQLite on each cold start, including after a rollback to a
  // version that knows only the frame rows. Warm admissions need no tally I/O.
  private usedBytes(): number {
    return this.frameBytes ??= this.state.storage.sql
      .exec<{ used: number }>('SELECT COALESCE(SUM(bytes),0) AS used FROM frames').one().used;
  }

  private transaction<T>(apply: () => T): T {
    try { return this.state.storage.transactionSync(apply); }
    catch (error) {
      // A failed SQL commit must also discard any tentative in-memory total.
      this.frameBytes = undefined;
      throw error;
    }
  }

  private removeFrames(where: string, value: string | number): boolean {
    const { sql } = this.state.storage;
    let freed = 0;
    let removed = false;
    for (const { bytes, at } of sql.exec<{ bytes: number; at: number }>('DELETE FROM frames WHERE ' + where + ' RETURNING bytes, at', value)) {
      freed += bytes;
      removed ||= at + WEEK === this.scheduledAlarm;
    }
    if (this.frameBytes !== undefined) this.frameBytes -= freed;
    return removed;
  }

  private expire(now: number): void {
    // A known future minimum leaves no expired rows in either table.
    if (this.scheduledAlarm !== undefined && this.scheduledAlarm > now) return;
    const sql = this.state.storage.sql;
    this.removeFrames('at <= ?', now - WEEK);
    sql.exec('DELETE FROM seen WHERE until <= ?', now);
  }

  private async schedule(now?: number, minLifetime = WINDOW + 1): Promise<void> {
    const previous = this.scheduledAlarm;
    // A future minimum survives when this request cannot add an earlier deadline.
    if (now !== undefined && previous !== undefined && now < previous && previous <= now + minLifetime) return;
    this.scheduledAlarm = undefined;
    const { next } = this.state.storage.sql.exec<{ next: number | null }>(
      'SELECT MIN(deadline) AS next FROM (SELECT MIN(at) + ? AS deadline FROM frames UNION ALL SELECT MIN(until) FROM seen)', WEEK,
    ).one();
    if (next !== null) {
      if (next !== previous) {
        await this.state.storage.setAlarm(next);
      }
      this.scheduledAlarm = next;
    } else if (this.state.storage.kv.get('card') === undefined) {
      // Dropping individual rows leaves billable SQLite metadata behind.
      this.initialized = false;
      this.frameBytes = undefined;
      this.scheduledAlarm = undefined;
      await this.state.storage.deleteAll();
    }
  }

  async alarm(): Promise<void> {
    // Delivery consumes the persisted alarm, even if the clock moved backward.
    this.scheduledAlarm = undefined;
    this.schema();
    this.transaction(() => this.expire(this.now()));
    await this.schedule();
  }

  // Only fishMailbox can send requests to the binding. Its internal headers
  // carry verified signature/time or the ingress-derived source digest.
  async fetch(request: Request): Promise<Response> {
    const action = new URL(request.url).pathname;
    const method = request.method;
    const { storage } = this.state;
    if (action === '/card' && method === 'GET') {
      const card = storage.kv.get<string>('card');
      return card ? jsonText(200, card, PUBLIC) : json(404, { error: 'not_found' }, PUBLIC);
    }
    const body = method === 'POST' && action === '/mail' ? new Uint8Array(await request.arrayBuffer()) : null;
    const data = method === 'PUT' || action === '/mail/ack' ? await request.text() : '';
    this.schema();
    const now = this.now();
    let removedMinimum = false;
    let minLifetime = body ? WEEK : WINDOW + 1;
    const result = this.transaction(() => {
      this.expire(now);
      const sql = storage.sql;
      if (body) {
        const source = request.headers.get('X-Fish-Source')!;
        const pending = sql.exec<{ frames: number; bytes: number }>(
          'SELECT COUNT(*) AS frames, COALESCE(SUM(f.bytes), 0) AS bytes FROM frame_sources AS s JOIN frames AS f ON f.id = s.id WHERE s.source = ?',
          source,
        ).one();
        if (pending.frames >= SOURCE_FRAMES || pending.bytes + body.length > SOURCE_BYTES) return error(429, 'mailbox_full', { 'Retry-After': '300' });
        const used = this.usedBytes();
        if (used + body.length > MAILBOX_LIMIT) return error(413, 'mailbox_full', { 'Retry-After': '300' });
        const encoded = btoa(String.fromCharCode(...body)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
        const id = crypto.randomUUID();
        sql.exec('INSERT INTO frames VALUES (?, ?, ?, ?)', id, now, encoded, body.length);
        sql.exec('INSERT INTO frame_sources VALUES (?, ?)', id, source);
        this.frameBytes = used + body.length;
        return done();
      }

      const time = Number(request.headers.get('X-Fish-Time'));
      if (Math.abs(now - time) > WINDOW) return error(401, 'stale_request');
      const sig = request.headers.get('X-Fish-Sig')!;
      if (sql.exec('SELECT 1 FROM seen WHERE sig = ?', sig).toArray().length) return error(401, 'bad_signature');
      // Future-dated signatures remain replayable through their own inclusive time window.
      const until = Math.max(now, time) + WINDOW + 1;
      sql.exec('INSERT INTO seen VALUES (?, ?)', sig, until);
      minLifetime = until - now;
      if (action === '/card') {
        if (method === 'PUT') storage.kv.put('card', data);
        else storage.kv.delete('card');
      } else if (action === '/mail/ack') {
        const ids = JSON.parse(data) as string[];
        // Keep each SQLite bound value well below its 2 MiB limit.
        for (let offset = 0; offset < ids.length; offset += 500) {
          removedMinimum = this.removeFrames('id IN (SELECT value FROM json_each(?))', JSON.stringify(ids.slice(offset, offset + 500))) || removedMinimum;
        }
      } else {
        const frames = sql.exec('SELECT id, at, body FROM frames ORDER BY at, rowid').toArray();
        return json(200, { frames });
      }
      return done();
    });
    await this.schedule(removedMinimum ? undefined : now, result.ok ? minLifetime : Infinity);
    return result;
  }
}
