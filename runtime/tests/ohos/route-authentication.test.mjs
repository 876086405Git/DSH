import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { createRequire, registerHooks } from 'node:module';
import { request } from 'node:http';
import { pathToFileURL } from 'node:url';

const prefix = resolve(process.env.DSH_PREFIX ?? '.');
const require = createRequire(join(prefix, 'package.json'));
const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
const http = (url, { method = 'GET', cookie, headers = {}, body } = {}) => new Promise((yes, no) => {
  const data = body === undefined ? undefined : JSON.stringify(body);
  const req = request(url, { agent: false, method, headers: { ...headers,
    ...(cookie ? { cookie } : {}), ...(data ? { 'content-type': 'application/json' } : {}) } }, res => {
    const chunks = []; res.on('data', chunk => chunks.push(chunk)); res.once('error', no);
    res.once('end', () => yes({ status: res.statusCode, headers: res.headers,
      body: Buffer.concat(chunks).toString('utf8') }));
  });
  req.setTimeout(3000, () => req.destroy(new Error('local HTTP request timed out')));
  req.once('error', no); req.end(data);
});

test('platform routes delegate admission to the real authenticated WebServer', { timeout: 20000 }, async t => {
  // Source modules resolve their actual engine packages from the supplied prefix.
  const runtimeURL = new URL('../../ohos/', import.meta.url).href;
  const hooks = registerHooks({ resolve(specifier, context, next) {
    if (specifier.startsWith('@deepseek-ai/') && context.parentURL?.startsWith(runtimeURL))
      return { url: pathToFileURL(require.resolve(specifier)).href, shortCircuit: true };
    return next(specifier, context);
  } });
  t.after(() => hooks.deregister());
  const [capabilities, { registerLifecycleRoutes }, { registerPhoneRoutes }, { registerLinuxControlRoutes }] = await Promise.all([
    import('../../ohos/capabilities/index.mjs'), import('../../ohos/lifecycle/index.mjs'),
    import('../../ohos/phone/routes.mjs'), import('../../ohos/linux/control.mjs'),
  ]);
  const directory = await mkdtemp(join(tmpdir(), 'ohos-route-auth-'));
  const [{ Context }, web, connection, credentials, token] = await Promise.all([
    'cordis', 'dsh-host-webserver', 'dsh-client-connection',
    'dsh-credentials-local', 'dsh-host-authentication-token',
  ].map(load));
  const ctx = new Context(), simulation = Symbol.for('dsh.go.ohos.sim');
  const previous = globalThis[simulation]; globalThis[simulation] = true;
  t.after(async () => {
    await ctx.fiber.dispose();
    if (previous === undefined) delete globalThis[simulation]; else globalThis[simulation] = previous;
    await rm(directory, { recursive: true, force: true });
  });
  const mount = async (plugin, config) => {
    const fiber = ctx.plugin(plugin.default ?? plugin, config); await fiber.await(); return fiber;
  };
  let businessCalls = 0;
  const result = operation => { businessCalls++; return { v: 1, operation }; };
  // Only downstream control operations are fixtures. Routing, Host/Origin checks,
  // token exchange, signed cookies, Peer lifetime and HTTP dispatch are real.
  const coordinator = { protocolVersion: 1,
    status: () => ({ ...result('status'), closed: false, blocked: false, host: {} }),
    result: async () => result('result'), pause: async () => result('pause'),
    resume: async () => result('resume'), cancel: async () => result('cancel'),
    acknowledgeUnknown: async () => result('acknowledgeUnknown') };
  const queue = { next: () => result('next'), claim: () => result('claim'),
    result: () => result('phone-result'), cancel: () => result('phone-cancel') };
  await mount(web, { host: '127.0.0.1', port: 0, compression: 'none' });
  ctx.provide('ohosLifecycle', coordinator);
  registerLifecycleRoutes(ctx, coordinator, { status: () => ({ fixture: true }) });
  registerPhoneRoutes(ctx, queue);
  registerLinuxControlRoutes(ctx, { status: () => result('linux'), command: async () => result('command') });
  await mount(capabilities);
  const origin = ctx.webServer.getOrigin();
  const paths = ['/dsh-go/v1/runtime-capabilities', '/dsh-go/v1/lifecycle',
    '/dsh-go/v1/lifecycle/result', '/dsh-go/v1/linux',
    ...['next', 'claim', 'result', 'cancel'].map(action => '/dsh-go/v1/phone/' + action)];
  await t.test('all eight registrations explicitly require authentication', () => {
    for (const path of paths) assert.equal(ctx.webServer.exact.get(path).auth, 'required', path);
  });
  await t.test('missing authentication service returns 503 without touching controls', async () => {
    for (const path of paths) assert.equal((await http(new URL(path, origin))).status, 503, path);
    assert.equal(businessCalls, 0);
  });
  await mount(credentials, { path: join(directory, 'credentials.yaml'), watch: false });
  await mount(connection, {});
  await mount(token, {});
  const entries = []; ctx.emit(ctx.webServer, 'webserver/entry-url', origin, entries);
  const entry = entries.find(value => value.label === 'dsh web'); assert(entry);
  const launch = new URL(entry.url); launch.pathname = '/connect';
  const login = await http(launch); assert.equal(login.status, 302);
  const cookie = login.headers['set-cookie'].map(value => value.split(';', 1)[0]).join('; ');
  assert(cookie.startsWith('dsh-auth-'));
  for (const [name, options, status] of [
    ['missing cookie', {}, 401],
    ['invalid cookie', { cookie: cookie.slice(0, -1) + (cookie.endsWith('a') ? 'b' : 'a') }, 401],
    ['different authority', { cookie, headers: { host: 'localhost:' + new URL(origin).port } }, 401],
    ['untrusted Host', { cookie, headers: { host: 'untrusted.invalid' } }, 403],
    ['untrusted Origin', { cookie, headers: { origin: 'https://untrusted.invalid' } }, 403],
  ]) await t.test(name + ' is rejected before every handler', async () => {
    const before = businessCalls;
    for (const path of paths) assert.equal((await http(new URL(path, origin), options)).status, status, path);
    assert.equal(businessCalls, before);
  });
  const identity = { v: 1, engineId: 'finite-engine', bridgeGeneration: 1, owner: 'c'.repeat(64) };
  const cases = [
    ['capabilities', paths[0], {}, body => assert.equal(typeof body.bootId, 'string')],
    ['lifecycle', paths[1], {}, body => assert.equal(body.operation, 'status')],
    ['result', paths[2] + '?sessionId=finite&callSeq=1', {}, body => assert.equal(body.operation, 'result')],
    ['linux', paths[3], {}, body => assert.equal(body.operation, 'linux')],
    ['phone next', paths[4], { method: 'POST', body: identity }, body => assert.equal(body.request.operation, 'next')],
    ['phone claim', paths[5], { method: 'POST', body: { ...identity, requestId: 'finite' } }, body => assert.equal(body.operation, 'claim')],
    ['phone result', paths[6], { method: 'POST', body: { ...identity, requestId: 'finite', executionNonce: 'nonce', result: {} } }, body => assert.equal(body.operation, 'phone-result')],
    ['phone cancel', paths[7], { method: 'POST', body: { ...identity, requestId: 'finite' } }, body => assert.equal(body.operation, 'phone-cancel')],
  ];
  for (const [name, path, options, check] of cases) await t.test('authenticated ' + name + ' reaches its original handler', async () => {
    const response = await http(new URL(path, origin), { ...options, cookie });
    assert.equal(response.status, 200, response.body); check(JSON.parse(response.body));
  });
  await t.test('authenticated controls keep method and body validation', async () => {
    const before = businessCalls;
    assert.equal((await http(new URL(paths[5], origin), { cookie })).status, 405);
    assert.equal((await http(new URL(paths[5], origin), { cookie, method: 'POST', body: {} })).status, 400);
    assert.equal((await http(new URL(paths[1], origin), { cookie, method: 'POST', body: { operation: 'unknown' } })).status, 400);
    assert.equal(businessCalls, before);
  });
});
