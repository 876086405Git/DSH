import { json, readCapped } from './api';
import type { Env } from './env';
import { burstAllowed, clientKey, hashKey } from './limits';
import { deviceCode, nextDayStart, statsDay } from './stats';

const ONLINE_MS = 5 * 60_000;
const DAY_MS = 86_400_000;

export class OceanPulse {
  now = () => Date.now();
  private midnight = 0;
  private observedAt: number;
  private counts?: { at: number; today: number; online: number };

  constructor(private readonly state: DurableObjectState) {
    const sql = state.storage.sql;
    sql.exec('CREATE TABLE IF NOT EXISTS devices (code TEXT PRIMARY KEY, last_seen INTEGER NOT NULL)');
    sql.exec('CREATE INDEX IF NOT EXISTS devices_seen ON devices(last_seen)');
    sql.exec('CREATE TABLE IF NOT EXISTS clock (id INTEGER PRIMARY KEY, at INTEGER NOT NULL)');
    this.observedAt = sql.exec<{ at: number }>(
      'SELECT MAX(COALESCE((SELECT at FROM clock WHERE id = 1), 0), COALESCE((SELECT MAX(last_seen) FROM devices), 0)) AS at',
    ).one().at;
  }

  // Once a snapshot has expired devices or forgotten a day, a clock step or
  // eviction must not publish an earlier snapshot. Persist only a timestamp.
  private snapshotTime(): number {
    const now = this.now();
    if (now > this.observedAt) {
      this.state.storage.sql.exec('INSERT OR REPLACE INTO clock (id, at) VALUES (1, ?)', now);
      this.observedAt = now;
    }
    return this.observedAt;
  }

  private clearOldDays(midnight: number): void {
    this.state.storage.sql.exec('DELETE FROM devices WHERE last_seen < ?', midnight - DAY_MS);
  }

  async fetch(request: Request): Promise<Response> {
    const at = this.snapshotTime();
    const midnight = nextDayStart(at);
    const sql = this.state.storage.sql;
    const schedule = midnight !== this.midnight;
    if (schedule) this.clearOldDays(midnight);

    const cutoff = at - ONLINE_MS;
    const previous = this.counts;
    let counts: { today: number; online: number };
    if (schedule || !previous) {
      counts = sql.exec<{ online: number; today: number }>(
        'SELECT (SELECT COUNT(*) FROM devices WHERE last_seen >= ?) AS online, (SELECT COUNT(*) FROM devices) AS today',
        cutoff,
      ).one();
    } else {
      // Nothing can expire from an empty online set or before the cutoff moves.
      const expired = previous.online === 0 || previous.at === at ? 0 : sql.exec<{ expired: number }>(
        'SELECT COUNT(*) AS expired FROM devices WHERE last_seen >= ? AND last_seen < ?',
        previous.at - ONLINE_MS, cutoff,
      ).one().expired;
      counts = { today: previous.today, online: previous.online - expired };
    }

    // Only the outer Worker supplies these headers. The timestamp belongs to
    // the salt that produced the code, even if the RPC arrived after midnight.
    const code = request.headers.get('X-Pulse-Code');
    const observed = Number(request.headers.get('X-Pulse-Time'));
    if (code && nextDayStart(observed) === midnight) {
      const seen = Math.min(observed, at);
      const prior = sql.exec<{ last_seen: number }>('SELECT last_seen FROM devices WHERE code = ?', code).toArray()[0];
      if (!prior || seen > prior.last_seen) {
        sql.exec(
          'INSERT INTO devices (code, last_seen) VALUES (?, ?) ON CONFLICT(code) DO UPDATE SET last_seen = excluded.last_seen',
          code, seen,
        );
        if (!prior) counts.today++;
        if (seen >= cutoff && (!prior || prior.last_seen < cutoff)) counts.online++;
      }
    }
    this.counts = { ...counts, at };

    if (schedule) {
      await this.state.storage.setAlarm(midnight);
      this.midnight = midnight;
    }
    return json(200, { ...counts, at }, request.method === 'GET' ? { 'Cache-Control': 'public, max-age=15' } : {});
  }

  async alarm(): Promise<void> {
    const midnight = nextDayStart(this.snapshotTime());
    this.clearOldDays(midnight);
    this.midnight = 0;
    this.counts = undefined;
    // A delayed or retried alarm must preserve today's first heartbeat and
    // leave a cleanup scheduled for its day, even if the object is evicted.
    if (this.state.storage.sql.exec('SELECT 1 FROM devices LIMIT 1').toArray().length) {
      await this.state.storage.setAlarm(midnight);
      this.midnight = midnight;
    }
  }
}

export async function oceanPulse(request: Request, env: Env): Promise<Response> {
  const { method } = request;
  if (method !== 'POST' && method !== 'GET') return json(405, { error: 'bad_request' }, { Allow: 'GET, POST' });
  if (!env.OCEAN_PULSE) return json(404, { error: 'not_found' });
  const client = await hashKey(`pulse:\n${statsDay()}\n${clientKey(request)}`);
  if (!(await burstAllowed(env.READ_LIMIT, `pulse:${client}`))) {
    return json(429, { error: 'rate_limited' }, { 'Retry-After': '60' });
  }

  const headers = new Headers();
  if (method === 'POST') {
    if (request.body && !(await readCapped(request, 0))) return json(400, { error: 'bad_request' });
    const now = Date.now();
    const code = await deviceCode(env, request, now);
    if (code) {
      headers.set('X-Pulse-Time', String(now));
      headers.set('X-Pulse-Code', code);
    }
  }
  const stub = env.OCEAN_PULSE.get(env.OCEAN_PULSE.idFromName('global'));
  return stub.fetch('https://ocean-pulse/', { method, headers });
}
