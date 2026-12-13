import { afterEach, expect, it, vi } from 'vitest';
import { fishMailbox } from '../src/blind-mailbox';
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
  for (const log of logs) expect(log).not.toHaveBeenCalled();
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
    diagnostics: logs.map(log => log.mock.calls),
  });
  for (const secret of [marker, ip, userAgent, proof, fish]) expect(metadata).not.toContain(secret);
  expect(logs[0]).not.toHaveBeenCalled();
  expect(logs[2]).not.toHaveBeenCalled();
  expect(logs[1]).toHaveBeenCalledTimes(1);
  expect(logs[1]).toHaveBeenCalledWith('fish mailbox failed', {
    method: 'POST', action: 'mail', stage: 'mailbox', category: 'runtime',
  });
  expect([f.downloads, f.checks, f.usage, usageV4].flatMap(dataset => dataset.points)).toEqual([]);
});

it.each([
  ['card', 'GET', 'mailbox', { overloaded: true, retryable: true, remote: true }, 'overloaded'],
  ['card', 'GET', 'mailbox', { retryable: true, remote: true }, 'transient'],
  ['card', 'GET', 'mailbox', { remote: true }, 'remote'],
  ['mail', 'POST', 'quota', {}, 'runtime'],
] as const)('identifies %s %s failures at %s using bounded flags %j', async (action, method, stage, flags, category) => {
  const log = vi.spyOn(console, 'error').mockImplementation(() => {});
  const failure = Object.assign(new Error('private runtime detail'), flags);
  const boxFetch = vi.fn(async () => { throw failure; });
  const quotaFetch = vi.fn(async () => { throw failure; });
  const binding = (fetch: typeof boxFetch) => ({
    idFromName: (name: string) => name, get: () => ({ fetch }),
  }) as unknown as DurableObjectNamespace;
  const f = makeEnv({
    BLIND_MAILBOX: binding(boxFetch), FISH_MAIL_QUOTA: binding(quotaFetch),
    FISH_MAIL_LIMIT: new FakeLimiter(),
  });
  const response = await fishMailbox(new Request(`https://go.chimneys.ai/api/fish/v1/76543210abcdeffedcba/${action}`, {
    method, ...(method === 'POST' ? { body: 'opaque frame' } : {}),
  }), f.env);
  expect(response.status).toBe(503);
  expect(await response.json()).toEqual({ error: 'internal' });
  expect(log).toHaveBeenCalledTimes(1);
  expect(log).toHaveBeenCalledWith('fish mailbox failed', { method, action, stage, category });
  expect(JSON.stringify(log.mock.calls)).not.toContain(failure.message);
  expect(boxFetch).toHaveBeenCalledTimes(stage === 'mailbox' ? 1 : 0);
  expect(quotaFetch).toHaveBeenCalledTimes(stage === 'quota' ? 1 : 0);
});

it('distinguishes request read failures from quota and mailbox failures', async () => {
  const log = vi.spyOn(console, 'error').mockImplementation(() => {});
  const f = makeEnv({
    BLIND_MAILBOX: {} as DurableObjectNamespace,
    FISH_MAIL_LIMIT: new FakeLimiter(),
  });
  const request = new Request('https://go.chimneys.ai/api/fish/v1/76543210abcdeffedcba/mail', { method: 'POST', body: 'opaque' });
  const body = new ReadableStream<Uint8Array>({
    start(controller) { controller.error(new Error('private unreadable body')); },
  });
  Object.defineProperty(request, 'body', { value: body });
  const response = await fishMailbox(request, f.env);
  expect(response.status).toBe(503);
  expect(await response.json()).toEqual({ error: 'internal' });
  expect(log).toHaveBeenCalledTimes(1);
  expect(log).toHaveBeenCalledWith('fish mailbox failed', {
    method: 'POST', action: 'mail', stage: 'request', category: 'runtime',
  });
});

it('does not log ordinary signature and rate rejections', async () => {
  const log = vi.spyOn(console, 'error').mockImplementation(() => {});
  const f = makeEnv({
    BLIND_MAILBOX: {} as DurableObjectNamespace,
    FISH_MAIL_LIMIT: new FakeLimiter(0),
  });
  const url = 'https://go.chimneys.ai/api/fish/v1/76543210abcdeffedcba/mail';
  expect((await fishMailbox(new Request(url), f.env)).status).toBe(401);
  expect((await fishMailbox(new Request(url, { method: 'POST', body: 'opaque' }), f.env)).status).toBe(429);
  expect(log).not.toHaveBeenCalled();
});
