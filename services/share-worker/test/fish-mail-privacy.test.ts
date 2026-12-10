import { afterEach, expect, it, vi } from 'vitest';
import worker from '../src/index';
import { FakeDataset, FakeLimiter, makeCtx, makeEnv } from './fakes';

afterEach(() => vi.restoreAllMocks());

it('keeps fish mail bytes out of errors, quota requests, diagnostics and analytics', async () => {
  const marker = 'recipient-only-test-ciphertext';
  const ip = '192.0.2.108', fish = '76543210abcdeffedcba';
  const userAgent = 'distinctive-private-user-agent';
  const proof = 'private-query-marker';
  const logs = [vi.spyOn(console, 'log'), vi.spyOn(console, 'error'), vi.spyOn(console, 'warn')];
  logs.forEach(log => log.mockImplementation(() => {}));
  const quotaNames: string[] = [], boxNames: string[] = [];
  const quotaRequests: Request[] = [], boxRequests: Request[] = [];
  let fail = false;
  function binding(names: string[], requests: Request[], response: (r: Request) => Promise<Response>): DurableObjectNamespace {
    return {
      idFromName: (key: string) => { names.push(key); return key; },
      get: () => ({ fetch: (url: string, init?: RequestInit) => {
        const request = new Request(url, init);
        requests.push(request.clone());
        return response(request);
      } }),
    } as unknown as DurableObjectNamespace;
  }
  const limiter = new FakeLimiter(), usageV4 = new FakeDataset();
  const ctx = makeCtx();
  const f = makeEnv({
    FISH_MAIL_LIMIT: limiter,
    USAGE_V4: usageV4 as unknown as AnalyticsEngineDataset,
    FISH_MAIL_QUOTA: binding(quotaNames, quotaRequests, async () => new Response(null, { status: 204 })),
    BLIND_MAILBOX: binding(boxNames, boxRequests, async req => {
      if (fail) throw new Error('storage unavailable: ' + await req.text());
      return new Response(null, { status: 204 });
    }),
  });
  const path = `https://go.chimneys.ai/api/fish/v1/${fish}/mail?debug=${proof}`;
  const post = () => worker.fetch(new Request(path, { method: 'POST', body: marker, headers: {
    'CF-Connecting-IP': ip, 'User-Agent': userAgent, Cookie: 'token=' + proof,
    Authorization: 'Bearer ' + proof, 'X-Fish-Sig': proof, 'X-Fish-Time': '1', 'X-Fish-Source': proof,
  } }), f.env, ctx.ctx);

  expect((await post()).status).toBe(204);
  fail = true;
  const error = await post();
  expect(error.status).toBeGreaterThanOrEqual(500);
  await ctx.settle();
  const errorBody = await error.json();
  expect(Object.keys(errorBody)).toEqual(['error']);

  expect(boxNames).toEqual([fish, fish]);
  expect(quotaNames).toHaveLength(2);
  expect(quotaNames[1]).toBe(quotaNames[0]);
  expect(limiter.keys).toHaveLength(2);
  for (const r of boxRequests) {
    expect(await r.text()).toBe(marker);
    expect(r.headers.get('X-Fish-Source')).toBe(quotaNames[0]);
  }
  const metadata = JSON.stringify({
    quotaNames, limiter: limiter.keys, errorBody, errorHeaders: [...error.headers],
    internals: [...quotaRequests, ...boxRequests].map(r => [r.url, [...r.headers]]),
    quotaBodies: await Promise.all(quotaRequests.map(r => r.text())),
  });
  for (const secret of [marker, ip, userAgent, proof]) expect(metadata).not.toContain(secret);
  for (const log of logs) expect(log).not.toHaveBeenCalled();
  expect([f.downloads, f.checks, f.usage, usageV4].flatMap(dataset => dataset.points)).toEqual([]);
});
