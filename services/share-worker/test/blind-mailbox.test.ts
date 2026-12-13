import { createHash, createPrivateKey, generateKeyPairSync, sign } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import worker, { BlindMailbox, FishMailQuota } from '../src/index';
import { canonicalJson } from '../src/fish-canonical';
import { FakeLimiter, makeCtx, makeEnv } from './fakes';
import { SqliteDoStorage } from './sqlite-do-storage';

const ORIGIN = 'https://go.chimneys.ai';
const START = 1800000000000;
const FIVE_MIN = 300_000;
const HOUR = 3_600_000;
const WEEK = 7 * 86_400_000;

function identity() {
  const { publicKey, privateKey } = generateKeyPairSync('ed25519');
  const signingKey = publicKey.export({ format: 'jwk' }).x!;
  const id = createHash('sha256').update('dsh.fish.id.v1\n').update(Buffer.from(signingKey, 'base64url')).digest('hex').slice(0, 20);
  const path = (action: string) => `/api/fish/v1/${id}/${action}`;
  const signed = (method: string, action: string, body?: string | Uint8Array<ArrayBuffer>, time = Date.now()) => {
    const payload = ['dsh.fish.req.v1', method, path(action), time, createHash('sha256').update(body ?? '').digest('hex')].join('\n');
    return new Request(ORIGIN + path(action), { method, body, headers: {
      'X-Fish-Time': String(time), 'X-Fish-Key': signingKey, 'X-Fish-Sig': sign(null, Buffer.from(payload), privateKey).toString('base64url'),
    } });
  };
  const unsigned = { schema: 'dsh.fish.card.v2', fishId: id, signingKey,
    publicKey: generateKeyPairSync('x25519').publicKey.export({ format: 'jwk' }).x!, fishName: '汐🐟',
    ownerAlias: '', publicPersona: '远游', greetingLine: '你好', tags: [], whaleIsland: null, updatedAtMs: START };
  const cardWith = (extra: Record<string, unknown> = {}) => {
    const payload = { ...unsigned, ...extra };
    return { ...payload, signature: sign(null, Buffer.from(canonicalJson(payload)), privateKey).toString('base64url') };
  };
  const cardNamed = (fishName: string) => cardWith({ fishName });
  return { id, path, signed, card: cardWith(), cardWith, cardNamed };
}

class Storage extends SqliteDoStorage {
  alarm: number | null = null;
  // Synchronous KV shares the same SQLite transaction/rollback as SQL.
  constructor() { super(); this.db.exec('CREATE TABLE kv (k TEXT PRIMARY KEY, v TEXT)'); }
  readonly kv = {
    get: (k: string) => {
      const row = this.db.prepare('SELECT v FROM kv WHERE k=?').get(k);
      return row ? JSON.parse(row.v as string) : undefined;
    },
    put: (k: string, v: unknown) => this.db.prepare('INSERT OR REPLACE INTO kv VALUES (?,?)').run(k, JSON.stringify(v)),
    delete: (k: string) => this.db.prepare('DELETE FROM kv WHERE k=?').run(k),
  };
  async setAlarm(at: number) { this.alarm = at; }
  async deleteAll() {
    this.db.exec('DELETE FROM kv; DROP TABLE IF EXISTS frame_sources; DROP TABLE IF EXISTS frames; DROP TABLE IF EXISTS seen');
    this.alarm = null;
  }
}

function namespace<T extends BlindMailbox | FishMailQuota>(Type: new(s: DurableObjectState) => T, now?: () => number) {
  const objects = new Map<string, { object: T; storage: Storage }>();
  function create(storage: Storage) {
    const object = new Type({ storage } as unknown as DurableObjectState);
    if (now) object.now = now;
    return object;
  }
  function entry(name: string) {
    let item = objects.get(name);
    if (!item) {
      const storage = new Storage();
      item = { object: create(storage), storage };
      objects.set(name, item);
    }
    return item;
  }
  return {
    binding: {
      idFromName: (name: string) => name,
      get: (id: string) => ({ fetch: (url: string, init?: RequestInit) => entry(id).object.fetch(new Request(url, init)) }),
    } as unknown as DurableObjectNamespace,
    entry, objects,
    restart(name: string) { const item = entry(name); item.object = create(item.storage); },
  };
}

function setup(now?: () => number) {
  const boxes = namespace(BlindMailbox, now), quotas = namespace(FishMailQuota, now), burst = new FakeLimiter();
  const { env } = makeEnv({ BLIND_MAILBOX: boxes.binding, FISH_MAIL_QUOTA: quotas.binding, FISH_MAIL_LIMIT: burst });
  const call = (req: Request) => worker.fetch(req, env, makeCtx().ctx);
  const fish = identity();
  const post = (body: Uint8Array, ip = '192.0.2.1', target = fish) => call(new Request(ORIGIN + target.path('mail'), {
    method: 'POST', headers: { 'CF-Connecting-IP': ip }, body,
  }));
  const get = () => call(fish.signed('GET', 'mail'));
  return { boxes, quotas, fish, post, call, get, burst };
}

async function expectError(r: Response, status: number, code: string, retryAfter?: number) {
  expect(r.status).toBe(status);
  expect(await r.json()).toEqual({ error: code });
  if (retryAfter !== undefined) expect(r.headers.get('Retry-After')).toBe(String(retryAfter));
}

beforeEach(() => { vi.useFakeTimers({ toFake: ['Date'] }); vi.setSystemTime(START); });
afterEach(() => vi.useRealTimers());

describe('mail frame alarm scans', () => {
  const fixture = JSON.parse(readFileSync(new URL('./fixtures/fish-card/identity.json', import.meta.url), 'utf8'));
  const source = createHash('sha256').update('dsh.fish.mail.quota.v1\n192.0.2.1').digest('hex');

  function frameBox(now: () => number) {
    const boxes = namespace(BlindMailbox, now);
    const { object, storage } = boxes.entry(fixture.fishId);
    const sql = vi.spyOn(storage.sql, 'exec');
    const post = (byte: number) => object.fetch(new Request('https://mailbox/mail', {
      method: 'POST', headers: { 'X-Fish-Source': source }, body: Uint8Array.of(byte),
    }));
    const observe = (response: Response) => ({
      status: response.status, alarm: storage.alarm,
      minScans: sql.mock.calls.filter(([query]) => query.startsWith('SELECT MIN(deadline)')).length,
      expiryScans: sql.mock.calls.filter(([query]) => query.startsWith('DELETE FROM frames WHERE at <= ?') || query === 'DELETE FROM seen WHERE until <= ?').length,
      frames: storage.db.prepare('SELECT at, bytes, body FROM frames ORDER BY at, rowid').all(),
    });
    return { boxes, storage, sql, post, observe, close() { sql.mockRestore(); storage.db.close(); } };
  }

  describe('mail ack alarm scans', () => {
    const unknownId = 'ffffffff-ffff-ffff-ffff-ffffffffffff';

    function signedMail(f: ReturnType<typeof frameBox>) {
      const privateKey = createPrivateKey({ format: 'jwk', key: {
        kty: 'OKP', crv: 'Ed25519', d: fixture.ed25519Seed, x: fixture.signingKey,
      } });
      const { env } = makeEnv({ BLIND_MAILBOX: f.boxes.binding });
      return (ids?: string[], time = Date.now()) => {
        const method = ids === undefined ? 'GET' : 'POST';
        const path = `/api/fish/v1/${fixture.fishId}/mail${ids === undefined ? '' : '/ack'}`;
        const body = ids === undefined ? undefined : JSON.stringify({ ids });
        const payload = ['dsh.fish.req.v1', method, path, time, createHash('sha256').update(body ?? '').digest('hex')].join('\n');
        return worker.fetch(new Request(ORIGIN + path, { method, body, headers: {
          'X-Fish-Time': String(time), 'X-Fish-Key': fixture.signingKey,
          'X-Fish-Sig': sign(null, Buffer.from(payload), privateKey).toString('base64url'),
        } }), env, makeCtx().ctx);
      };
    }

    describe('future signature alarm scans', () => {
      it('keeps an equal future seen deadline without a MIN scan', async () => {
        const f = frameBox(() => START), signed = signedMail(f);
        const time = START + 120_000, deadline = time + FIVE_MIN + 1;
        try {
          expect((await f.post(7)).status).toBe(204);
          expect((await signed(undefined, time)).status).toBe(200);
          expect(f.storage.alarm).toBe(deadline);
          f.sql.mockClear();
          const response = await signed([], time);
          expect({ observed: f.observe(response), body: await response.text(), cache: response.headers.get('Cache-Control') }).toEqual({
            observed: {
              status: 204, alarm: deadline, minScans: 0, expiryScans: 0,
              frames: [{ at: START, bytes: 1, body: 'Bw' }],
            },
            body: '', cache: 'no-store',
          });
          expect(f.storage.db.prepare('SELECT until FROM seen ORDER BY until').all()).toEqual([
            { until: deadline }, { until: deadline },
          ]);
          expect(f.storage.db.prepare('SELECT COUNT(*) AS count FROM frame_sources').get()).toEqual({ count: 1 });
        } finally { f.close(); }
      });

      it('rescans when a future signed GET adds an earlier deadline', async () => {
        const f = frameBox(() => START), signed = signedMail(f);
        const later = START + 120_000 + FIVE_MIN + 1;
        const earlier = START + 60_000 + FIVE_MIN + 1;
        try {
          expect((await f.post(7)).status).toBe(204);
          expect((await signed(undefined, START + 120_000)).status).toBe(200);
          expect(f.storage.alarm).toBe(later);
          f.sql.mockClear();
          const response = await signed(undefined, START + 60_000);
          expect(f.observe(response)).toEqual({
            status: 200, alarm: earlier, minScans: 1, expiryScans: 0,
            frames: [{ at: START, bytes: 1, body: 'Bw' }],
          });
          expect(await response.json()).toEqual({ frames: [{ id: expect.any(String), at: START, body: 'Bw' }] });
          expect(f.storage.db.prepare('SELECT until FROM seen ORDER BY until').all()).toEqual([
            { until: earlier }, { until: later },
          ]);
        } finally { f.close(); }
      });
    });

    it.each([{ ids: [] }, { ids: [unknownId] }])('keeps a warm minimum without scanning when ack removes no frames: $ids', async ({ ids }) => {
      let now = START;
      const f = frameBox(() => now), signed = signedMail(f);
      try {
        expect((await f.post(7)).status).toBe(204);
        expect((await signed()).status).toBe(200);
        expect(f.storage.alarm).toBe(START + FIVE_MIN + 1);
        f.sql.mockClear();
        now = START + 1000;
        vi.setSystemTime(now);
        const response = await signed(ids);
        expect({ observed: f.observe(response), body: await response.text(), cache: response.headers.get('Cache-Control') }).toEqual({
          observed: {
            status: 204, alarm: START + FIVE_MIN + 1, minScans: 0, expiryScans: 0,
            frames: [{ at: START, bytes: 1, body: 'Bw' }],
          },
          body: '', cache: 'no-store',
        });
        expect(f.storage.db.prepare('SELECT until FROM seen ORDER BY until').all()).toEqual([
          { until: START + FIVE_MIN + 1 }, { until: now + FIVE_MIN + 1 },
        ]);
        expect(f.storage.db.prepare('SELECT COUNT(*) AS count FROM frame_sources').get()).toEqual({ count: 1 });
      } finally { f.close(); }
    });

    it('executes every ack batch and retains earlier deletions when the last batch misses', async () => {
      let now = START - WEEK + 1000;
      const f = frameBox(() => now), signed = signedMail(f);
      try {
        expect((await f.post(7)).status).toBe(204);
        now += 1000;
        expect((await f.post(8)).status).toBe(204);
        now = START;
        const frames = (await (await signed()).json() as { frames: { id: string }[] }).frames;
        expect(frames).toHaveLength(2);
        expect(f.storage.alarm).toBe(START + 1000);
        const ids = Array<string>(1001).fill(unknownId);
        ids[0] = frames[0]!.id;
        ids[500] = frames[1]!.id;
        f.sql.mockClear();
        expect(f.observe(await signed(ids))).toEqual({
          status: 204, alarm: START + FIVE_MIN + 1, minScans: 1, expiryScans: 0, frames: [],
        });
        expect(f.storage.db.prepare('SELECT COUNT(*) AS count FROM frame_sources').get()).toEqual({ count: 0 });
      } finally { f.close(); }
    });

    it('recomputes the minimum when ack removes a zero-byte legacy row', async () => {
      const f = frameBox(() => START), signed = signedMail(f);
      try {
        expect((await f.post(7)).status).toBe(204);
        const legacyId = '00000000-0000-0000-0000-000000000000';
        f.storage.db.prepare('INSERT INTO frames VALUES (?, ?, ?, ?)').run(legacyId, START - WEEK + 1000, '', 0);
        f.boxes.restart(fixture.fishId);
        expect((await signed()).status).toBe(200);
        expect(f.storage.alarm).toBe(START + 1000);
        f.sql.mockClear();
        expect(f.observe(await signed([legacyId]))).toEqual({
          status: 204, alarm: START + FIVE_MIN + 1, minScans: 1, expiryScans: 0,
          frames: [{ at: START, bytes: 1, body: 'Bw' }],
        });
      } finally { f.close(); }
    });

    it('still scans when an empty ack introduces an earlier seen deadline', async () => {
      const f = frameBox(() => START), signed = signedMail(f);
      try {
        expect((await f.post(7)).status).toBe(204);
        expect(f.storage.alarm).toBe(START + WEEK);
        f.sql.mockClear();
        expect(f.observe(await signed([]))).toEqual({
          status: 204, alarm: START + FIVE_MIN + 1, minScans: 1, expiryScans: 0,
          frames: [{ at: START, bytes: 1, body: 'Bw' }],
        });
        expect(f.storage.db.prepare('SELECT until FROM seen').all()).toEqual([{ until: START + FIVE_MIN + 1 }]);
      } finally { f.close(); }
    });

    describe('mail ack retained minimum', () => {
      it('keeps an earlier frame deadline when ack removes a later frame, then scans when the minimum is removed', async () => {
        let now = START - WEEK + 1000;
        const f = frameBox(() => now), signed = signedMail(f);
        try {
          expect((await f.post(7)).status).toBe(204);
          now += 1000;
          expect((await f.post(8)).status).toBe(204);
          now = START;
          vi.setSystemTime(now);
          const received = await signed();
          expect(received.status).toBe(200);
          const frames = (await received.json() as { frames: { id: string }[] }).frames;
          expect(frames).toHaveLength(2);
          expect(f.storage.alarm).toBe(START + 1000);

          now = START + 1;
          vi.setSystemTime(now);
          f.sql.mockClear();
          const later = await signed([frames[1]!.id, unknownId]);
          expect({
            ...f.observe(later),
            sources: f.storage.db.prepare('SELECT id FROM frame_sources ORDER BY id').all(),
          }).toEqual({
            status: 204, alarm: START + 1000, minScans: 0, expiryScans: 0,
            frames: [{ at: START - WEEK + 1000, bytes: 1, body: 'Bw' }],
            sources: [{ id: frames[0]!.id }],
          });

          now = START + 2;
          vi.setSystemTime(now);
          f.sql.mockClear();
          const earliest = await signed([frames[0]!.id]);
          expect({
            ...f.observe(earliest),
            sources: f.storage.db.prepare('SELECT COUNT(*) AS count FROM frame_sources').get(),
          }).toEqual({
            status: 204, alarm: START + FIVE_MIN + 1, minScans: 1, expiryScans: 0,
            frames: [], sources: { count: 0 },
          });
        } finally { f.close(); }
      });

      it('keeps an earlier seen deadline when ack removes every recent frame', async () => {
        let now = START;
        const f = frameBox(() => now), signed = signedMail(f);
        try {
          expect((await f.post(7)).status).toBe(204);
          now += 1;
          expect((await f.post(8)).status).toBe(204);
          vi.setSystemTime(now);
          const received = await signed();
          expect(received.status).toBe(200);
          const frames = (await received.json() as { frames: { id: string }[] }).frames;
          expect(frames).toHaveLength(2);
          const minimum = now + FIVE_MIN + 1;
          expect(f.storage.alarm).toBe(minimum);

          now += 1;
          vi.setSystemTime(now);
          f.sql.mockClear();
          const response = await signed([frames[0]!.id, frames[1]!.id, unknownId]);
          expect({
            ...f.observe(response),
            sources: f.storage.db.prepare('SELECT COUNT(*) AS count FROM frame_sources').get(),
            seen: f.storage.db.prepare('SELECT until FROM seen ORDER BY until').all(),
          }).toEqual({
            status: 204, alarm: minimum, minScans: 0, expiryScans: 0,
            frames: [], sources: { count: 0 },
            seen: [{ until: minimum }, { until: now + FIVE_MIN + 1 }],
          });
        } finally { f.close(); }
      });
    });
    it('keeps a rejected mailbox minimum warm but scans after restart', async () => {
      const signedAt = START + 120_000;
      const expectedAlarm = signedAt + FIVE_MIN + 1;
      const f = frameBox(() => START);
      try {
        const signed = signedMail(f);
        vi.setSystemTime(signedAt);
        const capture = async (response: Response) => ({
          ...f.observe(response),
          body: await response.json(),
          cache: response.headers.get('Cache-Control'),
          seen: f.storage.db.prepare('SELECT sig, until FROM seen ORDER BY sig').all(),
          sources: f.storage.db.prepare('SELECT id FROM frame_sources ORDER BY id').all(),
          lookups: f.sql.mock.calls
            .filter(([query]) => query === 'SELECT 1 FROM seen WHERE sig = ?')
            .map(([, sig]) => sig),
        });

        const first = await capture(await signed());
        expect(first).toEqual({
          status: 200, alarm: expectedAlarm, minScans: 1, expiryScans: 2,
          frames: [], body: { frames: [] }, cache: 'no-store',
          seen: [{ sig: expect.any(String), until: expectedAlarm }],
          sources: [], lookups: [first.seen[0]?.sig],
        });

        f.sql.mockClear();
        const replay = await capture(await signed());
        expect(replay).toEqual({
          ...first,
          status: 401,
          body: { error: 'bad_signature' },
          minScans: 0,
          expiryScans: 0,
        });

        f.boxes.restart(fixture.fishId);
        f.sql.mockClear();
        const coldReplay = await capture(await signed());
        expect(coldReplay).toEqual({
          ...first,
          status: 401,
          body: { error: 'bad_signature' },
          minScans: 1,
          expiryScans: 2,
        });
      } finally { f.close(); }
    });

  });

  it('skips the warm anonymous MIN scan without changing frames or the alarm', async () => {
    let now = START;
    const f = frameBox(() => now);
    try {
      expect((await f.post(7)).status).toBe(204);
      expect(f.storage.alarm).toBe(START + WEEK);
      f.sql.mockClear();
      now = START + 1000;
      const observed = f.observe(await f.post(8));
      expect(observed).toEqual({
        status: 204, alarm: START + WEEK, minScans: 0, expiryScans: 0,
        frames: [{ at: START, bytes: 1, body: 'Bw' }, { at: now, bytes: 1, body: 'CA' }],
      });
    } finally { f.close(); }
  });

  it('scans for an earlier frame after rollback and at the exact deadline', async () => {
    let now = START;
    const f = frameBox(() => now);
    try {
      expect((await f.post(7)).status).toBe(204);
      expect(f.storage.alarm).toBe(START + WEEK);
      f.sql.mockClear();
      now = START - 1;
      const rollback = f.observe(await f.post(8));
      expect(rollback).toEqual({
        status: 204, alarm: START - 1 + WEEK, minScans: 1, expiryScans: 0,
        frames: [{ at: START - 1, bytes: 1, body: 'CA' }, { at: START, bytes: 1, body: 'Bw' }],
      });
      f.sql.mockClear();
      now = START - 1 + WEEK;
      const expired = f.observe(await f.post(9));
      expect(expired).toEqual({
        status: 204, alarm: START + WEEK, minScans: 1, expiryScans: 2,
        frames: [{ at: START, bytes: 1, body: 'Bw' }, { at: now, bytes: 1, body: 'CQ' }],
      });
    } finally { f.close(); }
  });

  it('still scans a signed GET to schedule its shorter seen deadline', async () => {
    let now = START;
    const f = frameBox(() => now);
    try {
      expect((await f.post(7)).status).toBe(204);
      expect(f.storage.alarm).toBe(START + WEEK);
      f.sql.mockClear();
      now = START + 1000;
      const privateKey = createPrivateKey({ format: 'jwk', key: {
        kty: 'OKP', crv: 'Ed25519', d: fixture.ed25519Seed, x: fixture.signingKey,
      } });
      const path = `/api/fish/v1/${fixture.fishId}/mail`;
      const payload = ['dsh.fish.req.v1', 'GET', path, now, createHash('sha256').update('').digest('hex')].join('\n');
      const { env } = makeEnv({ BLIND_MAILBOX: f.boxes.binding });
      const response = await worker.fetch(new Request(ORIGIN + path, { headers: {
        'X-Fish-Time': String(now), 'X-Fish-Key': fixture.signingKey,
        'X-Fish-Sig': sign(null, Buffer.from(payload), privateKey).toString('base64url'),
      } }), env, makeCtx().ctx);
      const observed = f.observe(response);
      const result = await response.json();
      const seen = f.storage.db.prepare('SELECT until FROM seen').all();
      expect({ observed, result, seen }).toEqual({
        observed: {
          status: 200, alarm: now + FIVE_MIN + 1, minScans: 1, expiryScans: 0,
          frames: [{ at: START, bytes: 1, body: 'Bw' }],
        },
        result: { frames: [{ id: expect.any(String), at: START, body: 'Bw' }] },
        seen: [{ until: now + FIVE_MIN + 1 }],
      });
    } finally { f.close(); }
  });
});

describe('fish cards and blind mail', () => {
  it('publishes the signed card, validates its author and withdraws it without touching mail', async () => {
    const { fish, call, post, get, boxes } = setup();
    const read = () => call(new Request(ORIGIN + fish.path('card')));
    const put = (card: unknown) => call(fish.signed('PUT', 'card', JSON.stringify(card)));
    await expectError(await read(), 404, 'not_found');
    expect((await put(fish.card)).status).toBe(204);
    const published = await read();
    expect(await published.json()).toEqual(fish.card);
    expect(published.headers.get('Cache-Control')).toBe('public, max-age=60');
    await expectError(await put({ ...fish.card, fishName: '伪造' }), 401, 'bad_signature');
    await expectError(await put(identity().card), 401, 'bad_signature');
    expect((await post(Uint8Array.of(0, 255))).status).toBe(204);
    boxes.restart(fish.id);
    expect((await call(fish.signed('DELETE', 'card'))).status).toBe(204);
    const hidden = await read();
    expect(hidden.headers.get('Cache-Control')).toBe('public, max-age=60');
    await expectError(hidden, 404, 'not_found');
    expect((await (await get()).json()).frames[0].body).toBe('AP8');
  });

  it('serves replacements and republications on the next origin read with the same public freshness policy', async () => {
    const { fish, call } = setup();
    const read = () => call(new Request(ORIGIN + fish.path('card')));
    const publicRead = async (expected: typeof fish.card | undefined) => {
      const response = await read();
      expect(response.headers.get('Cache-Control')).toBe('public, max-age=60');
      expect(response.status).toBe(expected ? 200 : 404);
      expect(await response.json()).toEqual(expected ?? { error: 'not_found' });
    };
    const put = (card: typeof fish.card) => call(fish.signed('PUT', 'card', JSON.stringify(card)));
    const mutate = async (response: Promise<Response>) => {
      const result = await response;
      expect(result.status).toBe(204);
      expect(result.headers.get('Cache-Control')).toBe('no-store');
    };

    await publicRead(undefined);
    await mutate(put(fish.card));
    await publicRead(fish.card);
    const renamed = fish.cardNamed('潮生');
    await mutate(put(renamed));
    await publicRead(renamed);
    await mutate(call(fish.signed('DELETE', 'card')));
    await publicRead(undefined);
    vi.setSystemTime(START + 1);
    await mutate(put(fish.card));
    await publicRead(fish.card);
  });

  it('limits the full canonical card and authenticates the original body in each spelling', async () => {
    const { fish, call } = setup();
    const sign = (s: string) => fish.signed('PUT', 'card', s);
    const baseSize = Buffer.byteLength(canonicalJson(fish.cardWith({ extension: '' })));
    for (const size of [8191, 8192, 8193]) {
      const card = fish.cardWith({ extension: 'x'.repeat(size - baseSize) });
      const canonical = canonicalJson(card);
      expect(Buffer.byteLength(canonical)).toBe(size);
      const pretty = JSON.stringify(card, null, 2);
      const escaped = canonical.replace('x', '\\u0078');
      for (const raw of [canonical, pretty, escaped]) {
        const res = await call(sign(raw));
        if (size <= 8192) expect(res.status).toBe(204);
        else await expectError(res, 413, 'too_large');
      }
      const wrong = sign(canonical);
      await expectError(await call(new Request(wrong.url, { method: 'PUT', headers: wrong.headers, body: pretty })), 401, 'bad_signature');
    }
  });

  it('accepts a 16 KiB PUT body and rejects the first byte above that limit', async () => {
    const { fish, call } = setup();
    const text = JSON.stringify(fish.card);
    const padded = text + ' '.repeat(16 * 1024 - Buffer.byteLength(text));
    expect((await call(fish.signed('PUT', 'card', padded))).status).toBe(204);
    await expectError(await call(fish.signed('PUT', 'card', padded + ' ')), 413, 'too_large');
  });

  it('preserves signed UTF-8 content and rejects invalid JSON and UTF-8', async () => {
    const { fish, call } = setup();
    const card = fish.cardWith({ greetingLine: '两  个 🐳 " \\ 好' });
    expect((await call(fish.signed('PUT', 'card', JSON.stringify(card)))).status).toBe(204);
    expect(await (await call(new Request(ORIGIN + fish.path('card')))).json()).toEqual(card);
    for (const raw of ['{"x":1 2}', '\ufeff{}', '{"x":0.5}', '{"x":9007199254740992}']) {
      await expectError(await call(fish.signed('PUT', 'card', raw)), 400, 'bad_request');
    }
    await expectError(await call(fish.signed('PUT', 'card', Uint8Array.of(34, 0xc3, 0x28, 34))), 400, 'bad_request');
  });

  it('rejects missing or stale proof before requesting any PUT body bytes', async () => {
    const { fish, call } = setup();
    for (const [headers, error] of [[{}, 'bad_signature'], [fish.signed('PUT', 'card', '', START - FIVE_MIN - 1).headers, 'stale_request']] as const) {
      let reads = 0;
      const stream = new ReadableStream({ pull(controller) { reads++; controller.close(); } }, { highWaterMark: 0 });
      const req = new Request(ORIGIN + fish.path('card'), { method: 'PUT', body: stream, duplex: 'half', headers });
      await expectError(await call(req), 401, error);
      expect(reads).toBe(0);
    }
  });

  it('binds the signed method, path, clock and exact body bytes before using the mailbox', async () => {
    const { fish, call, boxes } = setup();
    await expectError(await call(new Request(ORIGIN + fish.path('mail'))), 401, 'bad_signature');
    const forged = fish.signed('PUT', 'card', JSON.stringify(fish.card));
    forged.headers.set('X-Fish-Sig', Buffer.alloc(64).toString('base64url'));
    await expectError(await call(forged), 401, 'bad_signature');
    const wrongBody = fish.signed('PUT', 'card', JSON.stringify(fish.card));
    await expectError(await call(new Request(wrongBody.url, {
      method: 'PUT', headers: wrongBody.headers, body: ' ' + JSON.stringify(fish.card),
    })), 401, 'bad_signature');
    const get = fish.signed('GET', 'mail');
    await expectError(await call(new Request(ORIGIN + fish.path('card'), { method: 'DELETE', headers: get.headers })), 401, 'bad_signature');
    await expectError(await call(new Request(ORIGIN + identity().path('mail'), { headers: get.headers })), 401, 'bad_signature');
    for (const time of [START - FIVE_MIN - 1, START + FIVE_MIN + 1]) {
      await expectError(await call(fish.signed('GET', 'mail', undefined, time)), 401, 'stale_request');
    }
    expect(boxes.objects.size).toBe(0);
  });

  it('accepts just one concurrent mutation and remembers a future-dated signature for its entire valid life', async () => {
    const { fish, call, boxes } = setup();
    const time = START + FIVE_MIN;
    const run = () => call(fish.signed('DELETE', 'card', undefined, time));
    expect((await Promise.all([run(), run()])).map(r => r.status).sort()).toEqual([204, 401]);
    boxes.restart(fish.id);
    vi.setSystemTime(time + FIVE_MIN);
    await boxes.entry(fish.id).object.alarm();
    await expectError(await run(), 401, 'bad_signature');
    vi.setSystemTime(time + FIVE_MIN + 1);
    await boxes.entry(fish.id).object.alarm();
    await expectError(await run(), 401, 'stale_request');
    expect((await call(fish.signed('GET', 'mail', undefined, Date.now() - FIVE_MIN))).status).toBe(200);
  });

  it('limits one IP group to eight queued frames per recipient across restart and ack', async () => {
    const { fish, boxes, post, get, call } = setup();
    const one = Uint8Array.of(1), source = '2001:db8::1:2:3:192.0.2.1';
    const attempts = await Promise.all(Array.from({ length: 9 }, (_, i) => post(one, i % 2 ? source : '2001:db8:0:1:2:3:c000:201')));
    expect(attempts.filter(r => r.status === 204)).toHaveLength(8);
    await expectError(attempts.find(r => r.status === 429)!, 429, 'mailbox_full', 300);
    expect((await post(one, '2001:db8::2:2:3:192.0.2.1')).status).toBe(204);
    expect((await post(one, source, identity())).status).toBe(204);
    boxes.restart(fish.id);
    await expectError(await post(one, source), 429, 'mailbox_full');
    const { frames } = await (await get()).json();
    expect(frames).toHaveLength(9);
    const ack = () => call(fish.signed('POST', 'mail/ack', JSON.stringify({ ids: [frames[0].id, frames[0].id] })));
    expect((await ack()).status).toBe(204);
    expect((await post(one, source)).status).toBe(204);
    vi.setSystemTime(START + 1);
    expect((await ack()).status).toBe(204);
    await expectError(await post(one, source), 429, 'mailbox_full');
  });

  it('limits one IP group to 16 KiB of queued raw bytes and frees that share on expiry', async () => {
    let now = START;
    const { fish, post, boxes, get, call } = setup(() => now);
    const bytes = new Uint8Array(8192), source = '192.0.2.10';
    expect((await post(bytes, source)).status).toBe(204);
    expect((await post(bytes, source)).status).toBe(204);
    await expectError(await post(Uint8Array.of(1), source), 429, 'mailbox_full', 300);
    expect((await post(bytes, '192.0.2.11')).status).toBe(204);
    const { frames } = await (await get()).json();
    expect((await call(fish.signed('POST', 'mail/ack', JSON.stringify({ ids: [frames[0].id] })))).status).toBe(204);
    expect((await post(bytes, source)).status).toBe(204);
    await expectError(await post(Uint8Array.of(1), source), 429, 'mailbox_full');
    boxes.restart(fish.id);
    now = START + WEEK - 1;
    await expectError(await post(Uint8Array.of(1), source), 429, 'mailbox_full');
    now++;
    await boxes.entry(fish.id).object.alarm();
    expect(boxes.entry(fish.id).storage.db.prepare("SELECT name FROM sqlite_schema WHERE type='table' AND name <> 'kv'").all()).toEqual([]);
    boxes.restart(fish.id);
    expect((await post(bytes, source)).status).toBe(204);
    expect((await post(bytes, source)).status).toBe(204);
    await expectError(await post(Uint8Array.of(1), source), 429, 'mailbox_full');
  });

  it('counts older unattributed frames in total capacity while assigning only new deliveries to a source', async () => {
    const { fish, boxes, post, get } = setup();
    const { db } = boxes.entry(fish.id).storage;
    db.exec('CREATE TABLE frames (id TEXT PRIMARY KEY, at INTEGER NOT NULL, body TEXT NOT NULL, bytes INTEGER NOT NULL)');
    const bytes = new Uint8Array(8192);
    for (let i = 0; i < 7; i++) db.prepare('INSERT INTO frames VALUES (?, ?, ?, ?)').run('legacy-' + i, START, Buffer.from(bytes).toString('base64url'), bytes.length);
    boxes.restart(fish.id);
    expect((await post(bytes)).status).toBe(204);
    await expectError(await post(Uint8Array.of(1), '192.0.2.2'), 413, 'mailbox_full');
    expect((await (await get()).json()).frames).toHaveLength(8);
    expect(db.prepare('SELECT source FROM frame_sources').all()).toEqual([{ source: expect.stringMatching(/^[a-f0-9]{64}$/) }]);
  });

  it('holds at most 64 KiB of opaque frame bytes across simultaneous posts and deletes only acknowledged ids', async () => {
    const { fish, post, call, get } = setup();
    const bytes = new Uint8Array(8192).fill(255);
    await expectError(await post(new Uint8Array(8193)), 413, 'too_large');
    await expectError(await call(fish.signed('PUT', 'card', ' '.repeat(8193))), 400, 'bad_request');
    await expectError(await post(new Uint8Array()), 400, 'bad_request');
    const attempts = await Promise.all(Array.from({ length: 9 }, (_, i) => post(bytes, '192.0.2.' + (i + 10))));
    expect(attempts.filter(r => r.status === 204)).toHaveLength(8);
    await expectError(attempts.find(r => r.status === 413)!, 413, 'mailbox_full', 300);
    const received = await get();
    expect(received.headers.get('Cache-Control')).toBe('no-store');
    const { frames } = await received.json();
    expect(frames).toHaveLength(8);
    expect(new Set(frames.map(f => f.id)).size).toBe(8);
    expect(frames.every(f => f.at === START && f.body === Buffer.from(bytes).toString('base64url'))).toBe(true);
    await expectError(await call(fish.signed('POST', 'mail/ack', '{"ids":[0]}')), 400, 'bad_request');
    const ack = fish.signed('POST', 'mail/ack', JSON.stringify({ ids: [frames[0].id, frames[0].id, 'unknown'] }));
    expect((await call(ack)).status).toBe(204);
    vi.setSystemTime(START + 1);
    expect((await post(Uint8Array.of(42))).status).toBe(204);
    const remaining = (await (await get()).json()).frames;
    expect(remaining.map(f => f.id).slice(0, 7)).toEqual(frames.slice(1).map(f => f.id));
    expect(remaining.at(-1)).toMatchObject({ at: START + 1, body: 'Kg' });
  });

  it('frees expired capacity on access and cleans abandoned frames at the scheduled alarm after eviction', async () => {
    const { fish, post, boxes, get } = setup();
    const bytes = new Uint8Array(8192);
    for (let i = 0; i < 8; i++) await post(bytes, '192.0.2.' + (i + 10));
    const box = boxes.entry(fish.id);
    expect(box.storage.alarm).toBe(START + WEEK);
    vi.setSystemTime(START + WEEK - 1);
    await expectError(await post(bytes), 413, 'mailbox_full');
    vi.setSystemTime(START + WEEK);
    boxes.restart(fish.id);
    expect((await post(Uint8Array.of(1))).status).toBe(204);
    expect((await (await get()).json()).frames).toEqual([{ id: expect.any(String), at: START + WEEK, body: 'AQ' }]);
    vi.setSystemTime(START + 2 * WEEK);
    await box.object.alarm();
    expect((await (await get()).json()).frames).toEqual([]);
  });

  it('expires a frame at its exact deadline on a warm object without an alarm', async () => {
    let now = START - WEEK;
    const { fish, post, boxes, get } = setup(() => now);
    expect((await post(Uint8Array.of(7))).status).toBe(204);
    const { storage } = boxes.entry(fish.id);
    expect(storage.alarm).toBe(START);

    now = START;
    const response = await get();
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ frames: [] });
    expect(storage.alarm).toBe(START + FIVE_MIN + 1);
  });

  it('rearms a consumed alarm at the same deadline after the clock moves backward', async () => {
    const { fish, post, boxes, get } = setup();
    expect((await post(Uint8Array.of(7))).status).toBe(204);
    const box = boxes.entry(fish.id), deadline = START + WEEK;
    expect(box.storage.alarm).toBe(deadline);

    // Delivery consumes the alarm, but the wall clock may now precede its deadline.
    box.storage.alarm = null;
    vi.setSystemTime(deadline - 1);
    await box.object.alarm();
    expect(box.storage.alarm).toBe(deadline);

    box.storage.alarm = null;
    vi.setSystemTime(deadline);
    await box.object.alarm();
    expect((await (await get()).json()).frames).toEqual([]);
  });

  it('retries the same alarm deadline after scheduling fails', async () => {
    const { fish, post, boxes } = setup();
    const { storage } = boxes.entry(fish.id);
    vi.spyOn(storage, 'setAlarm').mockRejectedValueOnce(new Error('storage failure'));
    await expectError(await post(Uint8Array.of(7)), 503, 'internal');
    expect(storage.alarm).toBe(null);
    expect((await post(Uint8Array.of(8))).status).toBe(204);
    expect(storage.alarm).toBe(START + WEEK);
  });

  it.each(['MIN', 'setAlarm'] as const)('recovers an earlier deadline after %s fails before a replay', async failure => {
    let now = START;
    const { fish, call, boxes } = setup(() => now);
    const future = fish.signed('GET', 'mail', undefined, START + FIVE_MIN);
    expect((await call(future.clone())).status).toBe(200);
    const { storage } = boxes.entry(fish.id);
    const later = START + 2 * FIVE_MIN + 1;
    expect(storage.alarm).toBe(later);

    if (failure === 'MIN') {
      const exec = storage.sql.exec.bind(storage.sql);
      let failed = false;
      vi.spyOn(storage.sql, 'exec').mockImplementation((query, ...bindings) => {
        if (!failed && query.startsWith('SELECT MIN(deadline)')) {
          failed = true;
          throw new Error('alarm scan failed');
        }
        return exec(query, ...bindings);
      });
    } else {
      vi.spyOn(storage, 'setAlarm').mockRejectedValueOnce(new Error('alarm update failed'));
    }

    await expectError(await call(fish.signed('GET', 'mail', undefined, START)), 503, 'internal');
    expect(storage.alarm).toBe(later);
    now = START + FIVE_MIN;
    await expectError(await call(future), 401, 'bad_signature');
    expect(storage.alarm).toBe(START + FIVE_MIN + 1);
  });

  it('backfills an existing queue across restart, late expiry, repeated acks and a storage rollback', async () => {
    const { fish, boxes, post, call, get } = setup();
    const bytes = new Uint8Array(8192);
    // Build an old-format data set with live and soon-to-expire rows, no cached total.
    await post(bytes);
    vi.setSystemTime(START + 60_000);
    for (let i = 0; i < 7; i++) await post(bytes, '192.0.2.' + (i + 10));
    const { storage } = boxes.entry(fish.id);
    boxes.restart(fish.id);
    await expectError(await post(Uint8Array.of(1)), 413, 'mailbox_full');
    vi.setSystemTime(START + WEEK);
    await boxes.entry(fish.id).object.alarm();
    const { frames } = await (await get()).json();
    expect(frames).toHaveLength(7);
    const ack = () => call(fish.signed('POST', 'mail/ack', JSON.stringify({ ids: [frames[0].id, frames[0].id] })));
    // Fail the SQL commit after applying the mutation: its tentative total must roll back too.
    const transaction = storage.transactionSync.bind(storage);
    vi.spyOn(storage, 'transactionSync').mockImplementationOnce(apply => transaction(() => {
      apply();
      throw new Error('storage failure');
    }));
    expect((await ack()).status).toBe(503);
    expect((await ack()).status).toBe(204);
    vi.setSystemTime(START + WEEK + 1);
    expect((await ack()).status).toBe(204);
    expect((await post(bytes)).status).toBe(204);
    expect((await post(bytes, '192.0.2.2')).status).toBe(204);
    await expectError(await post(Uint8Array.of(1), '192.0.2.3'), 413, 'mailbox_full');
  });

  it('recounts prior-version inserts and deletes after a rollback and redeployment', async () => {
    const { fish, boxes, post } = setup();
    const bytes = new Uint8Array(8192);
    for (let i = 0; i < 7; i++) await post(bytes, '192.0.2.' + (i + 10));
    const { db } = boxes.entry(fish.id).storage;
    // The prior version operates on frame rows while the current code is off-line.
    db.prepare('INSERT INTO frames VALUES (?, ?, ?, ?)').run('old-id', START, Buffer.from(bytes).toString('base64url'), bytes.length);
    boxes.restart(fish.id);
    await expectError(await post(Uint8Array.of(1)), 413, 'mailbox_full');
    db.prepare('DELETE FROM frames WHERE id = ?').run('old-id');
    boxes.restart(fish.id);
    expect((await post(bytes)).status).toBe(204);
    await expectError(await post(Uint8Array.of(1)), 413, 'mailbox_full');
  });

  it('reclaims an idle hidden mailbox, preserves a remaining card or replay marker, and accepts a new delivery', async () => {
    const { fish, boxes, get, post, call } = setup();
    await call(fish.signed('PUT', 'card', JSON.stringify(fish.card)));
    const box = boxes.entry(fish.id);
    vi.setSystemTime(START + FIVE_MIN + 1);
    await box.object.alarm();
    const read = () => call(new Request(ORIGIN + fish.path('card')));
    expect(await (await read()).json()).toEqual(fish.card);

    const deletedAt = Date.now();
    const hide = () => call(fish.signed('DELETE', 'card', undefined, deletedAt));
    expect((await hide()).status).toBe(204);
    vi.setSystemTime(deletedAt + FIVE_MIN);
    await box.object.alarm();
    await expectError(await hide(), 401, 'bad_signature');

    vi.setSystemTime(deletedAt + FIVE_MIN + 1);
    await box.object.alarm();
    expect(box.storage.db.prepare("SELECT name FROM sqlite_schema WHERE type='table' AND name <> 'kv'").all()).toEqual([]);
    expect(box.storage.alarm).toBe(null);
    expect((await read()).status).toBe(404);
    expect((await post(Uint8Array.of(7))).status).toBe(204);
    expect((await (await get()).json()).frames).toEqual([{ id: expect.any(String), at: Date.now(), body: 'Bw' }]);
  });

  it('enforces both per-minute admission and a rolling per-client byte quota shared by all recipients', async () => {
    let now = START;
    const { burst, fish, post, quotas } = setup(() => now);
    const fish2 = identity(), bytes = new Uint8Array(8192);
    burst.allow = 0;
    await expectError(await post(bytes), 429, 'rate_limited', 60);
    expect(quotas.objects.size).toBe(0);
    burst.allow = Infinity;
    for (let i = 0; i < 32; i++) {
      now = START + i;
      const res = await post(bytes, i % 2 ? '2001:db8::1' : '2001:db8::2', i % 2 ? fish : fish2);
      expect(res.status).toBe(i < 4 ? 204 : 429); // Recipient-share rejections still reserve the hourly allowance.
    }
    expect(quotas.objects.size).toBe(1);
    const name = [...quotas.objects.keys()][0]!;
    quotas.restart(name);
    now = START + HOUR - 1;
    await expectError(await post(Uint8Array.of(1), '2001:db8::3', identity()), 429, 'rate_limited', 1);
    expect((await post(bytes, '2001:db8:0:1::1', identity())).status).toBe(204);
    now = START + HOUR;
    await quotas.entry(name).object.alarm();
    expect((await post(bytes, '2001:db8::4', identity())).status).toBe(204);
    await expectError(await post(Uint8Array.of(1), '2001:db8::4', identity()), 429, 'rate_limited');
  });

  it('rounds hourly count backoff up to the first reservation expiry across restart', async () => {
    const quotas = namespace(FishMailQuota), client = 'opaque-test-name';
    const reserve = () => quotas.entry(client).object.fetch(new Request('https://quota/reserve', { method: 'POST', body: '1' }));
    expect((await reserve()).status).toBe(204);
    vi.setSystemTime(START + 1000);
    for (let i = 1; i < 128; i++) expect((await reserve()).status).toBe(204);
    vi.setSystemTime(START + HOUR - 1001);
    await expectError(await reserve(), 429, 'rate_limited', 2);
    quotas.restart(client);
    vi.setSystemTime(START + HOUR - 1);
    await expectError(await reserve(), 429, 'rate_limited', 1);
    vi.setSystemTime(START + HOUR);
    const admitted = await reserve();
    expect(admitted.status).toBe(204);
    expect(admitted.headers.get('Retry-After')).toBeNull();
    await expectError(await reserve(), 429, 'rate_limited', 1);
  });

  it('never ages a later admission before an earlier one across a wall-clock correction and cold restart', async () => {
    let now = START;
    const { post, quotas } = setup(() => now);
    const later = START + 600_000;
    const boxes = Array.from({ length: 17 }, identity);
    const bytes = new Uint8Array(8192);
    // Commit 256 KiB across sixteen recipients, with a backward clock correction in between.
    for (let i = 0; i < 32; i++) {
      now = i < 16 ? later : START;
      expect((await post(bytes, undefined, boxes[Math.floor(i / 2)])).status).toBe(204);
    }
    await expectError(await post(Uint8Array.of(1), undefined, boxes[16]), 429, 'rate_limited', 4200);
    const [name] = quotas.objects.keys();
    quotas.restart(name!);
    now = START + HOUR;
    await quotas.entry(name!).object.alarm();
    expect(quotas.entry(name!).storage.alarm).toBe(later + HOUR);
    await expectError(await post(Uint8Array.of(1), undefined, boxes[16]), 429, 'rate_limited', 600);
    now = later + HOUR - 1;
    await expectError(await post(bytes, undefined, boxes[16]), 429, 'rate_limited', 1);
    now = later + HOUR;
    await quotas.entry(name!).object.alarm();
    expect((await post(bytes, undefined, boxes[16])).status).toBe(204);
  });

  it('restores the admission order of an older client quota before pruning and scheduling', async () => {
    const quotas = namespace(FishMailQuota);
    const { object, storage } = quotas.entry('opaque-test-name');
    const peak = START + 1000;
    // A prior Worker stored raw clock readings in commit order.
    storage.kv.put('deliveries', [
      { at: START - 3000, bytes: 128 }, { at: peak, bytes: 2 }, { at: START - 1000, bytes: 2 },
    ]);
    vi.setSystemTime(START - 3000 + HOUR);
    await object.alarm();
    expect(storage.alarm).toBe(peak + HOUR);
    // A rolling-byte budget of 256 KiB admits this amount only after BOTH remaining charges expire.
    const reserve = (n: number) => object.fetch(new Request('https://quota/reserve', { method: 'POST', body: String(n) }));
    // Fill all but three bytes, respecting the Worker's per-frame ingress cap.
    for (let i = 0; i < 31; i++) expect((await reserve(8192)).status).toBe(204);
    expect((await reserve(8185)).status).toBe(204);
    vi.setSystemTime(START - 1000 + HOUR);
    await expectError(await reserve(4), 429, 'rate_limited');
    vi.setSystemTime(peak + HOUR);
    expect((await reserve(4)).status).toBe(204);
  });
  it('persists expirations even when admission is denied, then accepts the freed byte after a clock correction', async () => {
    const quotas = namespace(FishMailQuota);
    const client = 'opaque-test-name';
    const reserve = (n: number) => quotas.entry(client).object.fetch(new Request('https://quota/reserve', {
      method: 'POST', body: String(n),
    }));
    await reserve(1);
    vi.setSystemTime(START + HOUR / 2);
    for (let i = 0; i < 31; i++) await reserve(8192);
    await reserve(8191);
    vi.setSystemTime(START + HOUR - 1);
    // The first expiry need not free enough bytes for this frame.
    await expectError(await reserve(2), 429, 'rate_limited', 1);
    vi.setSystemTime(START + HOUR);
    await expectError(await reserve(2), 429, 'rate_limited', 1800);
    expect(quotas.entry(client).storage.alarm).toBe(START + HOUR * 1.5);
    quotas.restart(client);
    vi.setSystemTime(START + HOUR - 1);
    expect((await reserve(1)).status).toBe(204);
    await expectError(await reserve(1), 429, 'rate_limited');
  });

  it('preserves replay and source limits in existing rowid tables across restart, ack and expiry', async () => {
    const { fish, boxes, post, call, get } = setup();
    const { storage } = boxes.entry(fish.id);
    // These tables were created before the WITHOUT ROWID deployment.
    storage.db.exec(`
      CREATE TABLE frames (id TEXT PRIMARY KEY, at INTEGER NOT NULL, body TEXT NOT NULL, bytes INTEGER NOT NULL);
      CREATE TABLE frame_sources (id TEXT PRIMARY KEY REFERENCES frames(id) ON DELETE CASCADE, source TEXT NOT NULL);
      CREATE TABLE seen (sig TEXT PRIMARY KEY, until INTEGER NOT NULL);
    `);
    const bytes = new Uint8Array(8192).fill(7);
    expect((await post(bytes)).status).toBe(204);
    expect((await post(bytes)).status).toBe(204);
    const priorGet = fish.signed('GET', 'mail', undefined, START + FIVE_MIN);
    const frames = (await (await call(priorGet.clone())).json()).frames;
    expect(frames).toHaveLength(2);

    boxes.restart(fish.id);
    vi.setSystemTime(START + 2 * FIVE_MIN);
    await expectError(await call(priorGet.clone()), 401, 'bad_signature');
    await expectError(await post(Uint8Array.of(1)), 429, 'mailbox_full');
    const ack = fish.signed('POST', 'mail/ack', JSON.stringify({ ids: [frames[0].id, frames[0].id] }));
    expect((await call(ack)).status).toBe(204);
    expect(storage.db.prepare('SELECT COUNT(*) AS n FROM frame_sources').get()).toEqual({ n: 1 });
    expect((await post(bytes)).status).toBe(204);
    await expectError(await post(Uint8Array.of(1)), 429, 'mailbox_full');
    const remaining = (await (await get()).json()).frames;
    expect(remaining).toEqual([
      frames[1],
      { id: expect.any(String), at: Date.now(), body: Buffer.from(bytes).toString('base64url') },
    ]);

    boxes.restart(fish.id);
    vi.setSystemTime(START + WEEK);
    expect((await post(bytes)).status).toBe(204);
    expect((await (await get()).json()).frames.map(frame => frame.at)).toEqual([
      START + 2 * FIVE_MIN, START + WEEK,
    ]);
    vi.setSystemTime(START + 2 * WEEK);
    await boxes.entry(fish.id).object.alarm();
    expect(storage.alarm).toBe(null);
    expect((await post(Uint8Array.of(9))).status).toBe(204);
    expect((await (await get()).json()).frames).toEqual([
      { id: expect.any(String), at: Date.now(), body: 'CQ' },
    ]);
  });

});
