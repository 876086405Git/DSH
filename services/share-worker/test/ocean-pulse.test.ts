import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import worker, { OceanPulse } from '../src/index';
import { resetStatsMemo } from '../src/stats';
import { makeCtx, makeEnv } from './fakes';
import { SqliteDoStorage } from './sqlite-do-storage';

const URL = 'https://go.chimneys.ai/api/ocean/v1/pulse';
const DAY = 86_400_000;
const MIDNIGHT = Date.parse('2026-12-08T16:00:00Z'); // UTC+8
const START = MIDNIGHT - 3_600_000;

function setup() {
  const storage = Object.assign(new SqliteDoStorage(), { setAlarm: vi.fn(async (_at: number) => {}) });
  const state = { storage } as unknown as DurableObjectState;
  let pulse = new OceanPulse(state);
  const namespace = {
    idFromName: (name: string) => name,
    get: () => ({ fetch: (url: string, init?: RequestInit) => pulse.fetch(new Request(url, init)) }),
  };
  const f = makeEnv({ OCEAN_PULSE: namespace as unknown as DurableObjectNamespace });
  const call = (method = 'GET', agent = 'one', body?: string) =>
    worker.fetch(new Request(URL, { method, body, headers: { 'User-Agent': agent, 'CF-Connecting-IP': '192.0.2.1' } }), f.env, makeCtx().ctx);
  const counts = async (method?: string, agent?: string) => (await call(method, agent)).json();
  return { ...f, call, counts, storage, get pulse() { return pulse; }, restart() { pulse = new OceanPulse(state); } };
}

beforeEach(() => {
  resetStatsMemo();
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(START);
});
afterEach(() => vi.useRealTimers());

describe('ocean pulse', () => {
  it('counts distinct daily devices, renews a heartbeat, and expires the exact five-minute window', async () => {
    const f = setup();
    const empty = await f.call();
    expect(empty.headers.get('Cache-Control')).toBe('public, max-age=15');
    expect(await empty.json()).toEqual({ at: START, today: 0, online: 0 });
    expect(f.salts.calls).toBe(0);
    const first = await f.call('POST');
    expect(first.headers.get('Cache-Control')).toBe('no-store');
    expect(await first.json()).toEqual({ at: START, today: 1, online: 1 });
    await f.counts('POST', 'another device');

    vi.setSystemTime(START + 180_000);
    expect(await f.counts('POST')).toEqual({ at: START + 180_000, today: 2, online: 2 });
    f.restart();
    vi.setSystemTime(START + 300_000);
    expect(await f.counts()).toEqual({ at: START + 300_000, today: 2, online: 2 });
    vi.setSystemTime(START + 300_001);
    expect(await f.counts()).toEqual({ at: START + 300_001, today: 2, online: 1 });
    vi.setSystemTime(START + 480_001);
    expect(await f.counts()).toEqual({ at: START + 480_001, today: 2, online: 0 });
  });

  it('returns counts on salt failure without recording a device, then recovers', async () => {
    const f = setup();
    f.salts.fail = true;
    expect(await f.counts('POST')).toEqual({ at: START, today: 0, online: 0 });
    f.salts.fail = false;
    expect(await f.counts('POST')).toEqual({ at: START, today: 1, online: 1 });
    resetStatsMemo();
    f.salts.fail = true;
    expect(await f.counts('POST', 'another device')).toEqual({ at: START, today: 1, online: 1 });
  });

  it('resets at UTC+8 midnight before a delayed alarm, and its retry preserves the new day', async () => {
    const f = setup();
    vi.setSystemTime(MIDNIGHT - 1);
    await f.counts('POST');
    expect(f.storage.setAlarm).toHaveBeenLastCalledWith(MIDNIGHT);
    vi.setSystemTime(MIDNIGHT);
    expect(await f.counts()).toEqual({ at: MIDNIGHT, today: 0, online: 0 });
    await f.counts('POST', 'today');
    f.restart();
    await f.pulse.alarm();
    expect(f.storage.setAlarm).toHaveBeenLastCalledWith(MIDNIGHT + DAY);
    expect(await f.counts()).toEqual({ at: MIDNIGHT, today: 1, online: 1 });
    vi.setSystemTime(MIDNIGHT + DAY);
    await f.pulse.alarm();
    expect(await f.counts()).toEqual({ at: MIDNIGHT + DAY, today: 0, online: 0 });
  });

  it('keeps the day and last snapshot time across clock rollback, alarm delivery and eviction', async () => {
    const f = setup();
    vi.setSystemTime(MIDNIGHT + 1);
    await f.counts('POST');
    const firstClient = f.readLimit.keys.at(-1);
    vi.setSystemTime(MIDNIGHT - 1);
    f.restart();
    resetStatsMemo();
    expect(await f.counts('POST', 'yesterday')).toEqual({ at: MIDNIGHT + 1, today: 1, online: 1 });
    expect(f.readLimit.keys.at(-1)).not.toBe(firstClient);
    expect(f.readLimit.keys.join(' ')).not.toContain('192.0.2.1');
    await f.pulse.alarm();
    expect(f.storage.setAlarm).toHaveBeenLastCalledWith(MIDNIGHT + DAY);
    vi.setSystemTime(MIDNIGHT + 2);
    resetStatsMemo();
    expect(await f.counts('POST')).toEqual({ at: MIDNIGHT + 2, today: 1, online: 1 });
    vi.setSystemTime(MIDNIGHT + 300_003);
    expect(await f.counts()).toEqual({ at: MIDNIGHT + 300_003, today: 1, online: 0 });
    vi.setSystemTime(MIDNIGHT + 5);
    f.restart();
    expect(await f.counts()).toEqual({ at: MIDNIGHT + 300_003, today: 1, online: 0 });
    vi.setSystemTime(MIDNIGHT + 300_004);
    expect(await f.counts('POST')).toEqual({ at: MIDNIGHT + 300_004, today: 1, online: 1 });
  });

  it('drops a heartbeat whose daily code arrives after midnight', async () => {
    const f = setup();
    vi.setSystemTime(MIDNIGHT - 1);
    const ready = Promise.withResolvers<void>(), release = Promise.withResolvers<void>();
    const fetch = f.pulse.fetch.bind(f.pulse);
    vi.spyOn(f.pulse, 'fetch').mockImplementationOnce(async request => {
      ready.resolve();
      await release.promise;
      return fetch(request);
    });
    const old = f.counts('POST');
    await ready.promise;
    vi.setSystemTime(MIDNIGHT);
    await f.counts('POST', 'today');
    release.resolve();
    expect(await old).toEqual({ at: MIDNIGHT, today: 1, online: 1 });
  });

  it('keeps the newer last_seen when RPCs arrive out of order on one day', async () => {
    const f = setup();
    const ready = Promise.withResolvers<void>(), release = Promise.withResolvers<void>();
    const fetch = f.pulse.fetch.bind(f.pulse);
    vi.spyOn(f.pulse, 'fetch').mockImplementationOnce(async request => {
      ready.resolve();
      await release.promise;
      return fetch(request);
    });
    const earlier = f.counts('POST');
    await ready.promise;
    vi.setSystemTime(START + 180_000);
    await f.counts('POST');
    release.resolve();
    await earlier;
    vi.setSystemTime(START + 300_001);
    expect(await f.counts()).toEqual({ at: START + 300_001, today: 1, online: 1 });
  });

  it('agrees with a full scan as devices expire, return, arrive late, or survive object restarts', async () => {
    const f = setup();
    const seen = new Map<string, number>();
    let seed = 1702, now = MIDNIGHT - 2_000_000;
    const random = (max: number) => ((seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0) % max);
    for (let i = 0; i < 1000; i++) {
      const before = now;
      now += random(16_000);
      if (before < MIDNIGHT && now >= MIDNIGHT) seen.clear();
      if (i % 43 === 0) f.restart();
      f.pulse.now = () => now;
      if (i % 97 === 0) await f.pulse.alarm();
      const headers = new Headers();
      if (random(5) !== 0) {
        const observed = now - random(420_000);
        const code = String(random(17));
        headers.set('X-Pulse-Time', String(observed));
        headers.set('X-Pulse-Code', code);
        if ((now < MIDNIGHT) === (observed < MIDNIGHT)) {
          seen.set(code, Math.max(observed, seen.get(code) ?? 0));
        }
      }
      const response = await f.pulse.fetch(new Request('https://ocean-pulse/', { method: 'POST', headers }));
      expect(await response.json()).toEqual({
        at: now, today: seen.size, online: [...seen.values()].filter(t => t >= now - 300_000).length,
      });
    }
  });

  it('rejects unsupported methods and nonempty heartbeat bodies before recording', async () => {
    const f = setup();
    expect((await f.call('PUT')).status).toBe(405);
    const nonempty = await f.call('POST', 'one', 'unexpected');
    expect(nonempty.status).toBe(400);
    expect(await nonempty.json()).toEqual({ error: 'bad_request' });
    expect(await f.counts()).toEqual({ at: START, today: 0, online: 0 });
  });

  it('applies the client burst limit before a read or heartbeat', async () => {
    const f = setup();
    f.readLimit.allow = 0;
    for (const method of ['GET', 'POST']) {
      const denied = await f.call(method);
      expect(denied.status).toBe(429);
      expect(await denied.json()).toEqual({ error: 'rate_limited' });
    }
    expect(f.salts.calls).toBe(0);
    f.readLimit.allow = 10;
    expect(await f.counts()).toEqual({ at: START, today: 0, online: 0 });
  });
});

describe('zero-online snapshots', () => {
  it('skips warm empty scans while rebuilding after eviction or midnight', async () => {
    const f = setup();
    const sql = vi.spyOn(f.storage.sql, 'exec');
    const expiredScans = () => sql.mock.calls.filter(([query]) => query.startsWith('SELECT COUNT(*) AS expired')).length;
    const fullScans = () => sql.mock.calls.filter(([query]) => query.includes('(SELECT COUNT(*) FROM devices) AS today')).length;
    const cold = await f.call();
    expect(cold.headers.get('Cache-Control')).toBe('public, max-age=15');
    expect(await cold.json()).toEqual({ at: START, today: 0, online: 0 });
    expect(fullScans()).toBe(1);

    sql.mockClear();
    vi.setSystemTime(START + 1);
    expect(await f.counts()).toEqual({ at: START + 1, today: 0, online: 0 });
    expect(expiredScans()).toBe(0);
    expect(fullScans()).toBe(0);
    expect(f.storage.db.prepare('SELECT at FROM clock WHERE id = 1').get()).toEqual({ at: START + 1 });
    expect(f.storage.setAlarm).toHaveBeenCalledTimes(1);

    f.restart();
    sql.mockClear();
    vi.setSystemTime(START + 2);
    expect(await f.counts()).toEqual({ at: START + 2, today: 0, online: 0 });
    expect(fullScans()).toBe(1);
    expect(f.storage.setAlarm).toHaveBeenCalledTimes(2);

    sql.mockClear();
    vi.setSystemTime(MIDNIGHT);
    expect(await f.counts()).toEqual({ at: MIDNIGHT, today: 0, online: 0 });
    expect(fullScans()).toBe(1);
    expect(f.storage.setAlarm).toHaveBeenLastCalledWith(MIDNIGHT + DAY);
    expect(f.salts.calls).toBe(0);
  });

  it('retains offline daily devices and admits returning heartbeats without a scan', async () => {
    const f = setup();
    const sql = vi.spyOn(f.storage.sql, 'exec');
    const expiredScans = () => sql.mock.calls.filter(([query]) => query.startsWith('SELECT COUNT(*) AS expired')).length;
    const beat = async (code: string, at: number) => (await f.pulse.fetch(new Request('https://ocean-pulse/', {
      method: 'POST', headers: { 'X-Pulse-Code': code, 'X-Pulse-Time': String(at) },
    }))).json();
    expect(await beat('0', START)).toEqual({ at: START, today: 1, online: 1 });

    sql.mockClear();
    vi.setSystemTime(START + 300_000);
    expect(await f.counts()).toEqual({ at: START + 300_000, today: 1, online: 1 });
    expect(expiredScans()).toBe(1);
    sql.mockClear();
    vi.setSystemTime(START + 300_001);
    expect(await f.counts()).toEqual({ at: START + 300_001, today: 1, online: 0 });
    expect(expiredScans()).toBe(1);

    sql.mockClear();
    vi.setSystemTime(START + 300_002);
    expect(await f.counts()).toEqual({ at: START + 300_002, today: 1, online: 0 });
    expect(expiredScans()).toBe(0);
    expect(f.storage.db.prepare('SELECT code, last_seen FROM devices').all()).toEqual([{ code: '0', last_seen: START }]);
    sql.mockClear();
    vi.setSystemTime(START);
    expect(await f.counts()).toEqual({ at: START + 300_002, today: 1, online: 0 });
    expect(expiredScans()).toBe(0);

    sql.mockClear();
    vi.setSystemTime(START + 300_003);
    expect(await beat('0', START + 300_003)).toEqual({ at: START + 300_003, today: 1, online: 1 });
    expect(expiredScans()).toBe(0);
    sql.mockClear();
    vi.setSystemTime(START + 300_004);
    expect(await beat('1', START + 300_004)).toEqual({ at: START + 300_004, today: 2, online: 2 });
    expect(expiredScans()).toBe(1);
    expect(f.salts.calls).toBe(0);
  });
});

describe('unchanged-cutoff snapshots', () => {
  it('skips unchanged-cutoff scans while preserving heartbeat updates and cold rebuilding', async () => {
    const f = setup();
    const sql = vi.spyOn(f.storage.sql, 'exec');
    const expiredScans = () => sql.mock.calls.filter(([query]) => query.startsWith('SELECT COUNT(*) AS expired')).length;
    const fullScans = () => sql.mock.calls.filter(([query]) => query.includes('(SELECT COUNT(*) FROM devices) AS today')).length;
    const counts = async () => (await f.pulse.fetch(new Request('https://ocean-pulse/'))).json();
    const beat = async (code: string, at: number) => (await f.pulse.fetch(new Request('https://ocean-pulse/', {
      method: 'POST', headers: { 'X-Pulse-Code': code, 'X-Pulse-Time': String(at) },
    }))).json();
    expect(await beat('0', START)).toEqual({ at: START, today: 1, online: 1 });

    sql.mockClear();
    expect(await counts()).toEqual({ at: START, today: 1, online: 1 });
    expect(expiredScans()).toBe(0);
    expect(await beat('1', START - 300_001)).toEqual({ at: START, today: 2, online: 1 });
    expect(expiredScans()).toBe(0);
    expect(await beat('1', START - 1)).toEqual({ at: START, today: 2, online: 2 });
    expect(expiredScans()).toBe(0);
    expect(await beat('1', START - 2)).toEqual({ at: START, today: 2, online: 2 });
    expect(expiredScans()).toBe(0);
    expect(f.storage.db.prepare('SELECT code, last_seen FROM devices ORDER BY code').all()).toEqual([
      { code: '0', last_seen: START }, { code: '1', last_seen: START - 1 },
    ]);

    vi.setSystemTime(START - 1);
    expect(await counts()).toEqual({ at: START, today: 2, online: 2 });
    expect(expiredScans()).toBe(0);
    vi.setSystemTime(START + 300_000);
    expect(await counts()).toEqual({ at: START + 300_000, today: 2, online: 1 });
    expect(expiredScans()).toBe(1);

    f.restart();
    sql.mockClear();
    expect(await counts()).toEqual({ at: START + 300_000, today: 2, online: 1 });
    expect(fullScans()).toBe(1);
    expect(expiredScans()).toBe(0);
    expect(f.salts.calls).toBe(0);
  });
});
