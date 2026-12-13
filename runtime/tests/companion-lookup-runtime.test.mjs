// Whole 0.3 Cordis/Loader/Web/Auth/Account/Credentials modules and loopback HTTP.
// Only upstream responses, selected Agent data and explicit scheduling gates
// are controlled. This is not a paid endpoint or full task/Host integration.
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_COMPANION_LOOKUP_PREFIX;
const integration = (name, run) => test(name, {
  skip: !prefix && 'Set DSH_COMPANION_LOOKUP_PREFIX to the verified 0.3 companion prefix',
  concurrency: false, timeout: 15000,
}, run);
const original = {
  cordis: '22507e8afba2c336732120c55ca7e41e9a1bba6fed727f7e01446a521b3ec243',
  'cordis-plugin-loader': '7d434738dbbe5b12db22aba93aa7542a5a0031d1c5340a6e55f8a5547ad8178e',
  'dsh-web': '3baf15a50bb0af333b2868ff7207ac9b271efaa42ed8f6ec9a2bbdf87d574200',
  'dsh-deepseek-auth': '1ffa573f7818e45866f66532dc9183f1379a1330ba94835db1ec5a5fdfa1e346',
  'dsh-deepseek-account': '23f282775261fc30c27c6283245f57a03db6bd2c0916ddc6dda2828e4c689742',
  'dsh-credentials-local': 'a76638918c0c9d81350abc9c5b61325a58bb8a64b6af4262dd7bc467cbc69957',
  'dsh-credentials': '6155be56e9d428fa707d2dbc4a51d90d5ea5c9ce5ae4b9157a3778b454ae3da0',
  'dsh-authorization': 'ef2905155609f020cd3daf697ee5232c7c8c8cea9c87dbad02aa80ef43954f38',
};
const deferred = () => {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return { promise, resolve };
};
const TOKEN = 'synthetic-companion-lookup-account';
const KEY = 'synthetic-companion-lookup-key';
const query = '青桥美术馆 本城 开放公告';
const empty = { results: [] };
const json = (res, value, status = 200) => {
  res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(value));
};

async function fixture(t, options = {}) {
  const require = createRequire(join(resolve(prefix), 'package.json'));
  const modules = {};
  const load = async name => {
    const entry = require.resolve('@deepseek-ai/' + name);
    if (original[name]) assert.equal(createHash('sha256').update(await readFile(entry)).digest('hex'), original[name], name);
    return modules[name] ??= await import(pathToFileURL(entry));
  };
  const relative = 'node_modules/@deepseek-ai/dsh-web-deepseek-api/lib/index.js';
  const pins = JSON.parse(await readFile(new URL('../patches/pins.json', import.meta.url), 'utf8'));
  assert.equal(createHash('sha256').update(await readFile(join(prefix, relative))).digest('hex'),
    pins.patches['companion/dsh-web-deepseek-api.diff']['0.3.0-rc.1'][relative].after);
  assert.equal(JSON.parse(await readFile(require.resolve('@deepseek-ai/dsh-web-deepseek-api/package.json'), 'utf8')).version, '0.3.0-rc.1');
  const { Context } = await load('cordis');
  const ctx = new Context(), directory = await mkdtemp(join(tmpdir(), 'dsh-lookup-runtime-'));
  const servers = [], requests = [], fetches = [], events = [], stops = [], reads = [];
  t.after(async () => {
    for (const stop of stops.reverse()) stop();
    await ctx.fiber.dispose();
    await Promise.all(servers.map(server => new Promise(done => { server.close(done); server.closeAllConnections(); })));
    await rm(directory, { force: true, recursive: true });
  });
  const peer = async kind => {
    const server = createServer(async (req, res) => {
      const raw = Buffer.concat(await Array.fromAsync(req)).toString();
      const body = raw ? JSON.parse(raw) : undefined;
      if (req.url === '/auth-api/v0/users/logout') {
        json(res, { code: 0, data: { biz_code: 0, biz_data: null } }); return;
      }
      const record = { kind, path: req.url, headers: req.headers, body };
      requests.push(record);
      if (options.respond) return options.respond(record, res);
      json(res, req.url.endsWith('/fetch') ? { title: '馆方公告', content: '# 测试公告' } : empty);
    });
    servers.push(server); server.listen(0, '127.0.0.1'); await once(server, 'listening');
    return `http://127.0.0.1:${server.address().port}`;
  };
  const [searchOrigin, fetchOrigin, accountOrigin] = await Promise.all(['search', 'fetch', 'account'].map(peer));
  const nativeFetch = globalThis.fetch;
  t.mock.method(globalThis, 'fetch', (url, init) => {
    assert.equal(new URL(url).hostname, '127.0.0.1', 'runtime tests never contact a public endpoint');
    if (new URL(url).pathname === '/auth-api/v0/users/logout') return nativeFetch(url, init);
    assert.equal(init.redirect, 'error');
    fetches.push({ url, at: performance.now() });
    if (options.syncFetchError) throw new Error('synthetic synchronous fetch failure');
    return nativeFetch(url, init);
  });
  const mount = async (name, config, exportName = 'default') => {
    const fiber = ctx.plugin((await load(name))[exportName], config); await fiber.await(); return fiber;
  };
  await mount('cordis-plugin-loader', { baseUrl: pathToFileURL(join(resolve(prefix), 'node_modules', '@deepseek-ai') + '/') });
  await mount('dsh-web');
  await mount('dsh-credentials-local', { path: join(directory, 'credentials.yaml'), watch: false }, 'LocalCredentialProvider');
  const { credentialKey, credentialRef } = await load('dsh-credentials');
  const searchRef = credentialRef('LOOKUP_SEARCH_' + randomUUID().replaceAll('-', '_'));
  const fetchRef = credentialRef('LOOKUP_FETCH_' + randomUUID().replaceAll('-', '_'));
  if (!options.missingKey) { await ctx.credentials.set(searchRef, KEY); await ctx.credentials.set(fetchRef, KEY + '-fetch'); }
  await mount('dsh-authorization');
  await mount('dsh-deepseek-account', { platformOrigin: accountOrigin, inferenceOrigin: accountOrigin,
    allowLoopbackHttp: true, desktopPlatform: 'linux', logoutMaxRetries: 0, logoutRetryDelayMs: 1 }, 'DeepSeekAccount');
  const accountKey = credentialKey('deepseek-account-platform', 'default');
  if (options.account) await ctx.credentials.modifyRecord(accountKey, async () => ({ kind: 'grant',
    payload: { version: 1, issuer: accountOrigin, token: TOKEN } }));
  await mount('dsh-deepseek-auth');
  stops.push(ctx.deepseekAuth.connect('account', 'chosen-account', () => ({ baseURL: accountOrigin })));
  stops.push(ctx.deepseekAuth.connect('api-key', 'chosen-key', () => ({ baseURL: searchOrigin, reference: searchRef })));
  for (const name of ['dsh-session-data-persisted', 'dsh-session-projection', 'dsh-agent']) await mount(name);
  const agent = { id: randomUUID(), ctx, session: { requestContext: () => ({ provider: 'chosen-account' }),
    deriveMessages: () => [{ role: 'user', source: { kind: 'user' }, content: [{ type: 'text', text: 'UNRELATED_PRIVATE_PROMPT' }] }] } };
  const resolveKey = ctx.credentials.resolve.bind(ctx.credentials);
  t.mock.method(ctx.credentials, 'resolve', async reference => {
    reads.push(reference); options.authEntered?.resolve(); await options.authGate;
    return resolveKey(reference);
  });
  const values = { count: 9, sendOriginalQuestion: true, searchRequestsPerSecond: 20,
    searchBaseURL: searchOrigin + '/v1/tools', searchApiKeyEnv: searchRef, searchBilling: 'auto',
    fetchBaseURL: fetchOrigin + '/v1/tools', fetchApiKeyEnv: fetchRef, fetchBilling: 'auto', ...options.config };
  const module = await load('dsh-web-deepseek-api');
  await ctx.loader.create({ id: 'lookup', name: pathToFileURL(join(prefix, relative)).href, config: values });
  const entry = ctx.loader.resolve('lookup'); await entry.fiber.await();
  const abort = new AbortController();
  const observer = { guard() { options.guard?.(); }, observe(event) { events.push(event); options.observe?.(event); } };
  const prepare = (request, suppliedObserver = observer) => ctx.web.prepareCompanionLookupCall(
    { llmProvider: 'chosen-other', ...request }, abort.signal, suppliedObserver);
  return { ctx, entry, module, events, requests, fetches, reads, prepare, abort, accountKey, searchOrigin, fetchOrigin, accountOrigin,
    searchRef, fetchRef, observer,
    ordinary: request => ctx.agents.withInitiator(agent, () => ctx.web.search(request, abort.signal)),
    async change(changes) {
      const uid = entry.fiber.uid;
      await entry.update({ config: { ...entry.options.config, ...changes } });
      assert.equal(entry.fiber.uid, uid, 'real Loader keeps this volatile update on the same plugin fiber');
    },
  };
}

integration('0.3 lookup keeps fixed task controls and distinct configured search/fetch destinations', async t => {
  const f = await fixture(t);
  assert.deepEqual(await f.ctx.web.companionLookupCapability('chosen-other'),
    { search: true, fetch: true, physicalDispatch: 'fetch-invoked', maxPhysicalRequests: 1 });
  const call = f.prepare({ kind: 'search', query });
  assert.deepEqual(await call.invoke(), { sources: [], truncated: false });
  assert.deepEqual(f.requests[0].body, { query, count: 5, need_content: false });
  assert.equal(f.requests[0].kind, 'search'); assert.equal(f.requests[0].headers.authorization, 'Bearer ' + KEY);
  assert.equal(f.requests[0].headers['x-dsh-auth-token'], undefined);
  assert.deepEqual(f.events.map(event => event.type), ['dispatch', 'http', 'provider-result']);
  assert.equal(f.events[0].boundary, 'fetch-invoked');
  assert.throws(() => call.invoke(), { code: 'WEB_COMPANION_USED' });
  const page = await f.prepare({ kind: 'fetch', url: 'https://museum.invalid/notice' }).invoke();
  assert.equal(page.body.content, '# 测试公告'); assert.equal(page.statusCode, 200);
  assert.deepEqual(f.requests[1].body, { url: 'https://museum.invalid/notice' });
  assert.equal(f.requests[1].kind, 'fetch'); assert.equal(f.requests[1].headers.authorization, 'Bearer ' + KEY + '-fetch');
  assert.deepEqual(f.events.at(-1), { type: 'provider-result', raw: { title: '馆方公告', content: '# 测试公告' } });
  assert.deepEqual(f.reads, [f.searchRef, f.fetchRef]); assert.equal(f.fetches.length, 2);
});

integration('0.3 ordinary web search retains its configured count and real initiator question', async t => {
  const f = await fixture(t);
  await f.ordinary({ query, maxResults: 7 });
  assert.deepEqual(f.requests[0].body, { query, count: 7, need_content: false, ori_question: 'UNRELATED_PRIVATE_PROMPT' });
  assert.equal(f.events.length, 0);
});

for (const field of ['searchBaseURL', 'searchApiKeyEnv', 'searchBilling', 'searchRequestsPerSecond']) {
  integration(`0.3 lookup rejects a live ${field} update after credential await`, async t => {
    const entered = deferred(), release = deferred(); t.after(release.resolve);
    const f = await fixture(t, { authEntered: entered, authGate: release.promise });
    const pending = f.prepare({ kind: 'search', query }).invoke();
    await entered.promise;
    const value = { searchBaseURL: f.searchOrigin + '/changed', searchApiKeyEnv: 'OTHER_REFERENCE',
      searchBilling: 'account', searchRequestsPerSecond: 2 }[field];
    await f.change({ [field]: value }); release.resolve();
    await assert.rejects(pending, { code: 'WEB_COMPANION_STALE' });
    assert.equal(f.fetches.length, 0); assert.equal(f.events.length, 0);
  });
}

integration('0.3 fetch settings do not retire a prepared search and use their own readiness', async t => {
  const f = await fixture(t);
  const call = f.prepare({ kind: 'search', query });
  await f.change({ fetchApiKeyEnv: 'MISSING_LOOKUP_FETCH_KEY', fetchBilling: 'account' });
  assert.deepEqual(await f.ctx.web.companionLookupCapability('chosen-other'),
    { search: true, fetch: false, physicalDispatch: 'fetch-invoked', maxPhysicalRequests: 1 });
  await call.invoke(); assert.equal(f.fetches.length, 1);
});

for (const change of ['settings', 'unload']) {
  integration(`0.3 capability rechecks both snapshots after the other credential lookup waits: ${change}`, async t => {
    const f = await fixture(t), entered = deferred(), release = deferred(); t.after(release.resolve);
    const describe = f.ctx.credentials.describe.bind(f.ctx.credentials);
    t.mock.method(f.ctx.credentials, 'describe', async ref => {
      if (ref === f.fetchRef) { entered.resolve(); await release.promise; }
      return describe(ref);
    });
    const pending = f.ctx.web.companionLookupCapability('chosen-other');
    await entered.promise;
    if (change === 'settings') await f.change({ searchBilling: 'account' });
    else await f.entry.fiber.dispose();
    release.resolve();
    const capability = await pending;
    assert.equal(capability.search, false); assert.equal(capability.fetch, change === 'settings');
    assert.equal(f.fetches.length, 0);
  });
}

integration('0.3 ordinary search and distinct companion handles share the live request limit', async t => {
  const f = await fixture(t, { config: { searchRequestsPerSecond: 1 } });
  await f.ordinary({ query });
  const entered = deferred(), wait = f.module.DeepSeekSearchApiProvider.prototype.waitForRequestSlot;
  let waiting = 0;
  t.mock.method(f.module.DeepSeekSearchApiProvider.prototype, 'waitForRequestSlot', function(...args) {
    const result = wait.apply(this, args);
    if (++waiting === 2) entered.resolve();
    return result;
  });
  const pending = [1, 2].map(() => f.prepare({ kind: 'search', query }).invoke());
  await entered.promise; await new Promise(setImmediate);
  assert.equal(f.fetches.length, 1, 'both task calls must wait behind the ordinary search');
  f.abort.abort();
  await Promise.all(pending.map(operation => assert.rejects(operation, { code: 'WEB_ABORTED' })));
  assert.equal(f.events.length, 0);
});

for (const change of ['owner', 'settings', 'caller abort', 'account withdrawal']) {
  integration(`0.3 lookup checks ${change} again after waiting on the real shared limiter`, async t => {
    let current = true;
    const f = await fixture(t, { account: true, config: { searchRequestsPerSecond: 1,
      ...change === 'account withdrawal' ? { searchBaseURL: undefined, searchApiKeyEnv: undefined, searchBilling: 'account' } : {} },
      guard() { if (!current) throw Object.assign(new Error('received owner revision changed'), { code: 'LOOKUP_OLD_REVISION' }); } });
    await f.prepare({ kind: 'search', query }).invoke();
    const entered = deferred();
    const wait = f.module.DeepSeekSearchApiProvider.prototype.waitForRequestSlot;
    t.mock.method(f.module.DeepSeekSearchApiProvider.prototype, 'waitForRequestSlot', function(...args) {
      const result = wait.apply(this, args); entered.resolve(); return result;
    });
    const pending = f.prepare({ kind: 'search', query }).invoke();
    await entered.promise;
    if (change === 'owner') current = false;
    else if (change === 'settings') await f.change({ searchBilling: 'account' });
    else if (change === 'caller abort') f.abort.abort();
    else await f.ctx.deepseekAccount.signOut({ version: '1.2.3', locale: 'en', timezoneOffsetSeconds: 28800 });
    const code = { owner: 'LOOKUP_OLD_REVISION', settings: 'WEB_COMPANION_STALE',
      'caller abort': 'WEB_ABORTED', 'account withdrawal': 'WEB_PROVIDER_ERROR' }[change];
    await assert.rejects(pending, { code });
    assert.equal(f.fetches.length, 1, 'a pre-dispatch rejection must not acquire a receipt');
    assert.equal(f.events.filter(event => event.type === 'dispatch').length, 1);
  });
}

integration('0.3 explicit account billing uses the real account grant and suppresses key fallback on 401', async t => {
  const f = await fixture(t, { account: true, config: { searchBaseURL: undefined, searchApiKeyEnv: undefined, searchBilling: 'account' },
    respond(_record, res) { json(res, { error: { message: 'synthetic account rejected' } }, 401); } });
  await assert.rejects(f.prepare({ kind: 'search', query, llmProvider: 'chosen-key' }).invoke(), { code: 'WEB_PROVIDER_ERROR' });
  assert.equal(f.requests.length, 1); assert.equal(f.requests[0].kind, 'account');
  assert.equal(f.requests[0].headers['x-dsh-auth-token'], TOKEN); assert.equal(f.requests[0].headers.authorization, undefined);
  assert.deepEqual(f.reads, []); assert.equal(await f.ctx.credentials.readRecord(f.accountKey), undefined);
  assert.deepEqual(f.events.map(event => event.type), ['dispatch', 'http']);
});

integration('0.3 missing credentials and cancellation during real key resolution stay before dispatch', async t => {
  const missing = await fixture(t, { missingKey: true });
  assert.equal((await missing.ctx.web.companionLookupCapability('chosen-other')).search, false);
  await assert.rejects(missing.prepare({ kind: 'search', query }).invoke(), { code: 'WEB_PROVIDER_CREDENTIAL_MISSING' });
  assert.equal(missing.fetches.length, 0); assert.equal(missing.events.length, 0);
  const entered = deferred(), release = deferred(); t.after(release.resolve);
  const cancelled = await fixture(t, { authEntered: entered, authGate: release.promise });
  const pending = cancelled.prepare({ kind: 'search', query }).invoke();
  await entered.promise; cancelled.abort.abort(); release.resolve();
  await assert.rejects(pending, { code: 'WEB_ABORTED' });
  assert.equal(cancelled.fetches.length, 0); assert.equal(cancelled.events.length, 0);
});

for (const status of [402, 404, 429, 503]) {
  integration(`0.3 lookup observes HTTP ${status} once without retrying`, async t => {
    const f = await fixture(t, { respond(_record, res) { json(res, { error: { message: 'synthetic failure' } }, status); } });
    await assert.rejects(f.prepare({ kind: 'search', query }).invoke(), { code: 'WEB_PROVIDER_ERROR' });
    assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
    assert.deepEqual(f.events.map(event => event.type), ['dispatch', 'http']); assert.equal(f.events[1].status, status);
  });
}

integration('0.3 malformed JSON and invalid decoded results retain distinct observations', async t => {
  let sequence = 0;
  const f = await fixture(t, { respond(_record, res) {
    res.writeHead(200, { 'content-type': 'application/json' }); res.end(++sequence === 1 ? '{' : '{"results":"bad"}');
  } });
  await assert.rejects(f.prepare({ kind: 'search', query }).invoke(), { code: 'WEB_PROVIDER_ERROR' });
  assert.deepEqual(f.events.map(event => event.type), ['dispatch', 'http']); f.events.length = 0;
  await assert.rejects(f.prepare({ kind: 'search', query }).invoke(), { code: 'WEB_PROVIDER_ERROR' });
  assert.deepEqual(f.events.map(event => event.type), ['dispatch', 'http', 'provider-result']);
  assert.deepEqual(f.events[2].raw, { results: 'bad' });
});

integration('0.3 lookup abort after headers preserves status but cannot publish a partial provider result', async t => {
  const headers = deferred();
  const f = await fixture(t, { respond(_record, res) { res.writeHead(200, { 'content-type': 'application/json' }); res.flushHeaders(); },
    observe(event) { if (event.type === 'http') headers.resolve(); } });
  const pending = f.prepare({ kind: 'search', query }).invoke();
  await headers.promise; f.abort.abort();
  await assert.rejects(pending, { code: 'WEB_ABORTED' });
  assert.deepEqual(f.events.map(event => event.type), ['dispatch', 'http']); assert.equal(f.requests.length, 1);
});

integration('0.3 synchronous fetch failure is an invocation and invalid controls never invoke fetch', async t => {
  const f = await fixture(t, { syncFetchError: true });
  await assert.rejects(f.prepare({ kind: 'search', query }).invoke(), { code: 'WEB_PROVIDER_ERROR' });
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 0);
  assert.deepEqual(f.events.map(event => event.type), ['dispatch']);
  for (const request of [{ kind: 'search', query: '😀'.repeat(129) }, { kind: 'search', query, count: 10 },
    { kind: 'search', query, apiKey: 'forbidden' }, { kind: 'fetch', url: 'https://user:password@museum.invalid/' },
    { kind: 'fetch', url: 'file:///private' }]) assert.throws(() => f.prepare(request), { code: 'WEB_COMPANION_INVALID' });
  assert.equal(f.fetches.length, 1);
});

integration('0.3 old prepared handles remain retired after the real plugin reloads', async t => {
  const f = await fixture(t), old = f.prepare({ kind: 'search', query });
  await f.entry.fiber.dispose(); await f.entry.init(); await f.entry.fiber.await();
  assert.throws(() => old.invoke(), { code: 'WEB_COMPANION_STALE' });
  await f.prepare({ kind: 'search', query }).invoke();
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
});
