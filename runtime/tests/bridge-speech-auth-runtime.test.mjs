// Real 0.3 auth/account/credential services and the bridge's existing HTTP routes.
// DSH_PREFIX=<verified 0.3 prefix> node --test runtime/tests/bridge-speech-auth-runtime.test.mjs
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import { readFile, mkdtemp, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { test } from 'node:test';
import { createSpeechRoutes } from '../bridge/dsh-go-bridge/lib/speech.js';

assert.ok(process.env.DSH_PREFIX, 'DSH_PREFIX must name the actual 0.3 runtime; missing dependencies are not skipped');
const require = createRequire(join(process.env.DSH_PREFIX, 'package.json'));
const expected = {
  cordis: ['4.2.0', '22507e8afba2c336732120c55ca7e41e9a1bba6fed727f7e01446a521b3ec243'],
  'dsh-deepseek-auth': ['0.3.0-rc.1', '1ffa573f7818e45866f66532dc9183f1379a1330ba94835db1ec5a5fdfa1e346'],
  'dsh-deepseek-account': ['0.3.0-rc.1', '23f282775261fc30c27c6283245f57a03db6bd2c0916ddc6dda2828e4c689742'],
  'dsh-credentials-local': ['0.3.0-rc.1', 'a76638918c0c9d81350abc9c5b61325a58bb8a64b6af4262dd7bc467cbc69957'],
  'dsh-credentials': ['0.3.0-rc.1', '6155be56e9d428fa707d2dbc4a51d90d5ea5c9ce5ae4b9157a3778b454ae3da0'],
  'dsh-authorization': ['0.3.0-rc.1', 'ef2905155609f020cd3daf697ee5232c7c8c8cea9c87dbad02aa80ef43954f38'],
};
const modules = {};
for (const [name, [version, sha256]] of Object.entries(expected)) {
  const entry = require.resolve('@deepseek-ai/' + name);
  const manifest = JSON.parse(await readFile(require.resolve('@deepseek-ai/' + name + '/package.json'), 'utf8'));
  assert.equal(manifest.version, version, name + ' version differs from the locked source');
  assert.equal(createHash('sha256').update(await readFile(entry)).digest('hex'), sha256, name + ' runtime bytes changed');
  modules[name] = await import(pathToFileURL(entry));
}
const { Context } = modules.cordis;
const { DeepSeekAuth } = modules['dsh-deepseek-auth'];
const { DeepSeekAccount } = modules['dsh-deepseek-account'];
const { LocalCredentialProvider } = modules['dsh-credentials-local'];
const { credentialKey, credentialRef } = modules['dsh-credentials'];
const AuthorizationService = modules['dsh-authorization'].default;
const TOKEN = 'speech-runtime-account-fixture-never-real';
const KEY = 'speech-runtime-key-fixture-never-real';
const ACCOUNT_KEY = credentialKey('deepseek-account-platform', 'default');
const ROOT = '/dsh-go/v1/speech';
const PCM = Buffer.from([1, 0, 2, 0]);
const nativeFetch = globalThis.fetch;
let serial = 0;
const deferred = () => {
  let resolve, reject;
  const promise = new Promise((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
};
async function bounded(promise, label) {
  let timer;
  try { return await Promise.race([promise, new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(label)), 4000);
  })]); } finally { clearTimeout(timer); }
}
const client = { version: '1.2.3', locale: 'en', timezoneOffsetSeconds: 28800 };

async function fixture(t, options = {}) {
  const directory = await mkdtemp(join(tmpdir(), 'dsh-speech-auth-'));
  const servers = [], fibers = [], connections = [];
  const state = { requests: [], keyReads: [], privateReads: 0, failures: [] };
  const keyRef = credentialRef('DSH_SPEECH_AUTH_FIXTURE_' + (++serial));
  const prior = process.env[keyRef];
  if (options.envKey !== undefined) process.env[keyRef] = options.envKey;
  const ctx = new Context();
  let routes, accountFiber;
  t.after(async () => {
    routes?.dispose();
    for (const stop of connections.reverse()) stop();
    for (const fiber of fibers.reverse()) await fiber.dispose();
    await Promise.all(servers.map(server => new Promise(resolve => {
      server.close(resolve); server.closeAllConnections();
    })));
    if (prior === undefined) delete process.env[keyRef]; else process.env[keyRef] = prior;
    await rm(directory, { recursive: true, force: true });
    assert.deepEqual(state.failures, [], 'a real service or route fixture failed');
  });
  async function listen(handler) {
    const server = createServer((req, res) => {
      req.on('error', () => {}); res.on('error', () => {});
      Promise.resolve(handler(req, res)).catch(error => { state.failures.push(error); res.destroy(); });
    });
    servers.push(server); server.listen(0, '127.0.0.1'); await once(server, 'listening');
    return `http://127.0.0.1:${server.address().port}`;
  }
  async function upstream(kind, req, res) {
    const chunks = []; for await (const chunk of req) chunks.push(chunk);
    const record = { kind, path: req.url, headers: req.headers, body: Buffer.concat(chunks) };
    state.requests.push(record);
    if (req.url === '/auth-api/v0/users/logout') {
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ code: 0, data: { biz_code: 0, biz_data: null } })); return;
    }
    if (options.upstream) return options.upstream(req, res, record);
    if (req.url === '/v1/tools/asr') {
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ text: 'runtime transcript', duration_ms: 4 }));
    } else {
      res.writeHead(200, { 'content-type': 'application/octet-stream' }); res.end(PCM);
    }
  }
  const accountOrigin = await listen((req, res) => upstream('account', req, res));
  const keyOrigin = await listen((req, res) => upstream('api-key', req, res));
  t.mock.method(globalThis, 'fetch', (url, init) => {
    assert.equal(new URL(url).hostname, '127.0.0.1', 'fixture attempted a non-loopback request');
    return nativeFetch(url, init);
  });
  async function mount(plugin, config) {
    const fiber = ctx.plugin(plugin, config); fibers.push(fiber); await fiber.await(); return fiber;
  }
  if (options.credentials !== false) {
    await mount(LocalCredentialProvider, { path: join(directory, 'credentials.yaml'), watch: false });
    const resolve = ctx.credentials.resolve.bind(ctx.credentials);
    t.mock.method(ctx.credentials, 'resolve', ref => { state.keyReads.push(ref); return resolve(ref); });
    if (options.key !== undefined) await ctx.credentials.set(keyRef, options.key);
    await ctx.credentials.set(credentialRef('MODEL_ROUTE_KEY'), 'model-key-must-not-be-read');
  }
  const accountConfig = { platformOrigin: accountOrigin, inferenceOrigin: accountOrigin,
    allowLoopbackHttp: true, logoutMaxRetries: 0, logoutRetryDelayMs: 1, desktopPlatform: 'linux' };
  if (options.account !== false) {
    await mount(AuthorizationService);
    accountFiber = await mount(DeepSeekAccount, accountConfig);
    await ctx.credentials.modifyRecord(ACCOUNT_KEY, async () => ({ kind: 'grant',
      payload: { version: 1, issuer: accountOrigin, token: TOKEN } }));
  }
  await mount(DeepSeekAuth);
  connections.push(ctx.deepseekAuth.connect('account', 'speech-account', () => ({ baseURL: accountOrigin })));
  connections.push(ctx.deepseekAuth.connect('api-key', 'model-route', () => ({
    baseURL: keyOrigin, reference: credentialRef('MODEL_ROUTE_KEY'),
  })));
  const bridgeContext = { get(name) {
    const value = ctx.get(name);
    if (name !== 'deepseekAccount' || !value) return value;
    // Only the bridge sees this facade. The real account owner can call its
    // private implementation internally when a public method resolves a grant.
    return new Proxy(value, { get(target, key) {
      if (key === 'resolveToken' || key === 'inferenceOrigin') {
        state.privateReads++; throw new Error('bridge read private account member');
      }
      const member = Reflect.get(target, key);
      return typeof member === 'function' ? member.bind(target) : member;
    } });
  } };
  routes = createSpeechRoutes(bridgeContext, { apiKeyEnv: keyRef,
    send(res, status, body) { res.writeHead(status, { 'content-type': 'application/json', 'cache-control': 'no-store' });
      res.end(JSON.stringify(body)); },
  });
  const bridgeOrigin = await listen((req, res) => routes.handle(req, res, new URL(req.url, 'http://fixture.invalid').pathname));
  const raw = (suffix = '/tts', init = {}) => nativeFetch(bridgeOrigin + ROOT + suffix, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: '{"text":"hello"}', ...init,
  });
  const request = async (suffix, init) => {
    const response = await raw(suffix, init), bytes = Buffer.from(await response.arrayBuffer());
    return { status: response.status, bytes, body: response.headers.get('content-type')?.includes('json')
      ? JSON.parse(bytes.toString()) : undefined };
  };
  return { ctx, state, raw, request, accountOrigin, keyOrigin, keyRef, client,
    async storeAccount(token = TOKEN) { await ctx.credentials.modifyRecord(ACCOUNT_KEY, async () => ({ kind: 'grant',
      payload: { version: 1, issuer: accountOrigin, token } })); },
    async remountAccount() { await accountFiber.dispose();
      accountFiber = await mount(DeepSeekAccount, accountConfig); return ctx.deepseekAccount; },
    async removeAccount() { await accountFiber.dispose(); },
  };
}

test('real 0.3 key normalization does not widen the bridge raw-key contract', async t => {
  const f = await fixture(t, { account: false, key: ' ' + KEY + ' ' });
  const publicAuth = await f.ctx.deepseekAuth.authorize({ consumer: 'fixture', accepts: ['api-key'], billing: 'api-key',
    destination: { path: '/v1/tools/tts' }, connections: { 'api-key': { baseURL: f.keyOrigin, reference: f.keyRef } } });
  assert.equal(publicAuth.headers.authorization, 'Bearer ' + KEY, 'positive control: official auth trims the key');
  f.state.keyReads.length = 0;
  const result = await f.request();
  assert.equal(result.status, 401, 'the bridge must retain its stricter raw-key acceptance set');
  assert.equal(result.body.error.code, 'speech/no-credential');
  assert.deepEqual(f.state.keyReads, [f.keyRef], 'resolve the chosen key exactly once');
  assert.equal(f.state.requests.length, 0);
});

test('real 0.3 environment fallback does not bypass the bridge credentials-service requirement', async t => {
  const f = await fixture(t, { account: false, credentials: false, envKey: KEY });
  const publicAuth = await f.ctx.deepseekAuth.authorize({ consumer: 'fixture', accepts: ['api-key'], billing: 'api-key',
    destination: { path: '/v1/tools/tts' }, connections: { 'api-key': { baseURL: f.keyOrigin, reference: f.keyRef } } });
  assert.equal(publicAuth.headers.authorization, 'Bearer ' + KEY, 'positive control: official auth reads launch environment');
  const result = await f.request();
  assert.equal(result.status, 401);
  assert.equal(result.body.error.code, 'speech/no-credential');
  assert.equal(f.state.requests.length, 0);
});

test('real 0.3 account authorization sends its full headers and keeps canonical GET separate', async t => {
  const f = await fixture(t, { key: KEY });
  const released = await f.ctx.deepseekAccount.resolveRequestCredential(f.accountOrigin + '/v1/tools/tts');
  assert.ok(released);
  assert.ok(Object.keys(released.headers).some(name => name !== 'x-dsh-auth-token'), 'real account omitted client identity');
  const speech = await f.request();
  assert.equal(speech.status, 200); assert.deepEqual(speech.bytes, PCM);
  const transcript = await f.request('/asr', { headers: { 'content-type': 'audio/ogg' }, body: Buffer.from('OggS-fixture') });
  assert.deepEqual(transcript.body, { text: 'runtime transcript', duration_ms: 4 });
  const status = await f.request('', { method: 'GET', body: undefined, headers: {} });
  assert.deepEqual(status.body, { v: 1, credential: null }, 'private deployments must not redefine the canonical status URL');
  assert.equal(f.state.requests.length, 2);
  for (const record of f.state.requests) {
    assert.equal(record.kind, 'account');
    for (const [header, value] of Object.entries(released.headers)) assert.equal(record.headers[header.toLowerCase()], value);
  }
  assert.deepEqual(f.state.keyReads, []);
  assert.equal(f.state.privateReads, 0);
});

test('real 0.3 key fallback selects its own origin and the bridge reference exactly once', async t => {
  const f = await fixture(t, { key: KEY });
  await f.ctx.credentials.deleteRecord(ACCOUNT_KEY);
  const result = await f.request();
  assert.equal(result.status, 200);
  assert.deepEqual(f.state.keyReads, [f.keyRef]);
  assert.equal(f.state.requests[0].kind, 'api-key');
  assert.equal(f.state.requests[0].headers.authorization, 'Bearer ' + KEY);
  assert.equal(f.state.requests[0].headers['x-dsh-auth-token'], undefined);
  assert.equal(f.state.privateReads, 0);
});

for (const change of ['reload', 'new login', 'unmounted', 'store failure']) {
  test(`real 0.3 account rejection after ${change} preserves the old response and the correct grant`, async t => {
    const arrived = deferred(), release = deferred(); t.after(release.resolve);
    const f = await fixture(t, { key: KEY, upstream: async (_req, res) => {
      arrived.resolve(); await release.promise;
      res.writeHead(401, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: { message: 'fixture rejected ' + TOKEN } }));
    } });
    const original = await f.ctx.deepseekAccount.resolveRequestCredential(f.accountOrigin + '/v1/tools/tts');
    const pending = f.request(); await bounded(arrived.promise, 'upstream did not receive the account request');
    if (change === 'reload' || change === 'new login') await f.remountAccount();
    if (change === 'new login') await f.storeAccount(TOKEN + '-new');
    if (change === 'unmounted') await f.removeAccount();
    if (change === 'store failure') t.mock.method(f.ctx.credentials, 'deleteRecord', async () => {
      throw new Error('fixture storage failure ' + TOKEN);
    });
    release.resolve();
    const result = await bounded(pending, 'real reject lost or blocked the upstream 401');
    assert.equal(result.status, 401); assert.equal(result.body.error.code, 'speech/sign-in-required');
    assert.equal(result.bytes.toString().includes(TOKEN), false);
    const stored = await f.ctx.credentials.readRecord(ACCOUNT_KEY);
    if (change === 'reload') assert.equal(stored, undefined);
    else assert.equal(stored.payload.token, change === 'new login' ? TOKEN + '-new' : TOKEN);
    assert.equal(original.revoked.aborted, false,
      'an unloaded owner cannot signal its old request; the bridge must preserve the known 401 independently');
    assert.deepEqual(f.state.keyReads, []);
    assert.equal(f.state.requests.length, 1, 'rejection must not retry with another billing kind');
    assert.equal(f.state.privateReads, 0);
  });
}

test('real 0.3 sign-out revokes a speech request after its listeners and before headers', async t => {
  const arrived = deferred(), closed = deferred();
  const f = await fixture(t, { upstream: async (_req, res) => {
    res.once('close', closed.resolve); arrived.resolve(); await closed.promise;
  } });
  const released = await f.ctx.deepseekAccount.resolveRequestCredential(f.accountOrigin + '/v1/tools/tts');
  const observations = [];
  const stop = f.ctx.on('deepseek-account/signed-out', () => { observations.push(released.revoked.aborted); });
  t.after(stop);
  const pending = f.request(); await bounded(arrived.promise, 'speech did not reach the upstream');
  await f.ctx.deepseekAccount.signOut(client);
  const result = await bounded(pending, 'real sign-out left speech hanging');
  assert.equal(result.status, 401); assert.equal(result.body.error.code, 'speech/sign-in-required');
  assert.deepEqual(observations, [false]); assert.equal(released.revoked.aborted, true);
  await bounded(closed.promise, 'real sign-out did not cancel upstream I/O');
  assert.equal(f.state.privateReads, 0);
});

test('real 0.3 sign-out during an account read blocks the late billable request', async t => {
  const reading = deferred(), release = deferred(); t.after(release.resolve);
  const f = await fixture(t);
  const readRecord = f.ctx.credentials.readRecord.bind(f.ctx.credentials);
  let held = false;
  t.mock.method(f.ctx.credentials, 'readRecord', async key => {
    const record = await readRecord(key);
    if (!held && key === ACCOUNT_KEY) { held = true; reading.resolve(); await release.promise; }
    return record;
  });
  const pending = f.request(); await bounded(reading.promise, 'account credential read did not start');
  await f.ctx.deepseekAccount.signOut(client); release.resolve();
  const result = await bounded(pending, 'late revoked credential did not settle');
  assert.equal(result.status, 401); assert.equal(result.body.error.code, 'speech/sign-in-required');
  assert.equal(f.state.requests.filter(record => record.path.startsWith('/v1/tools/')).length, 0);
  assert.equal(f.state.privateReads, 0);
});

test('real configured invalid key cannot become a usable bridge credential', async t => {
  const f = await fixture(t, { account: false, key: 'illegal key with spaces' });
  const [candidate] = f.ctx.deepseekAuth.candidates({ consumer: 'fixture', accepts: ['api-key'], billing: 'api-key',
    destination: { path: '/v1/tools/tts' }, connections: { 'api-key': { baseURL: f.keyOrigin, reference: f.keyRef } } });
  assert.equal(await candidate.configured(), true);
  await assert.rejects(candidate.resolve(), error => error.code === 'INVALID_CREDENTIAL');
  f.state.keyReads.length = 0;
  const result = await f.request();
  assert.equal(result.status, 401); assert.equal(result.body.error.code, 'speech/no-credential');
  assert.deepEqual(f.state.keyReads, [f.keyRef]);
  assert.equal(f.state.requests.length, 0);
});

for (const [key, prefix] of [[KEY, ''], ['QmVhcmVy', ''], ['xQmVhcmVy', 'x']]) test(`real bridge key redaction covers an encoded complete Authorization value, overlapping=${key !== KEY}, offset=${prefix.length}`, async t => {
  let transcript = false;
  const encoded = Buffer.from('Bearer ' + key).toString('base64');
  const f = await fixture(t, { account: false, key, upstream(_req, res) {
    res.writeHead(transcript ? 200 : 400, { 'content-type': 'application/json' });
    res.end(JSON.stringify(transcript ? { text: prefix + encoded, duration_ms: 1 } : { error: { message: prefix + encoded } }));
  } });
  const failure = await f.request();
  assert.equal(failure.status, 400);
  assert.equal(failure.body.error.message, 'DeepSeek speech request failed (HTTP 400): [redacted]',
    'a short key must not leave a recoverable suffix of the complete encoded header');
  transcript = true;
  const result = await f.request('/asr', { headers: { 'content-type': 'audio/wav' }, body: Buffer.from('RIFF-fixture') });
  assert.equal(result.status, 502); assert.equal(result.body.error.code, 'speech/upstream-unreachable');
});
