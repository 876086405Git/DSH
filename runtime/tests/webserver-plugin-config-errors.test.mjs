// Native 0.3 admission owns access. Only its plugin-config 503 refusal carries
// the stable business error consumed by the client and App; handlers, other
// paths, 401/403 and upgrades retain their own responses.
import assert from 'node:assert/strict';
import test from 'node:test';
import { createRequire } from 'node:module';
import { request } from 'node:http';
import { connect } from 'node:net';
import { once } from 'node:events';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
if (!prefix) throw Error('Set DSH_TEST_PREFIX or DSH_PREFIX to the runtime');
const require = createRequire(join(resolve(prefix), 'package.json'));
const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
const [{ Context }, { WebServer }, Connection] = await Promise.all([
  load('cordis'), load('dsh-host-webserver'), load('dsh-client-connection'),
]);
const BASE = '/dsh-go/v1/plugin-config';
const unavailable = { v: 1, code: 'host-unavailable', message: '主机配置服务暂不可用，请稍后重试。' };

async function fixture(t) {
  const ctx = new Context(), sockets = [];
  t.after(async () => { for (const socket of sockets) socket.destroy(); await ctx.fiber.dispose(); });
  await ctx.plugin(WebServer, { host: '127.0.0.1', port: 0, compression: 'none' }).await();
  const web = ctx.webServer, origin = web.getOrigin(), calls = [];
  const handler = (req, res, peer) => {
    calls.push({ path: req.url, peer });
    res.setHeader('content-type', 'application/json');
    res.end(JSON.stringify({ v: 1, entries: [] }));
  };
  web.register({ kind: 'prefix', path: BASE, handler });
  for (const path of [BASE + '-other', BASE + '%2Fprivate', '/other']) {
    web.register({ kind: 'exact', path, handler });
  }
  web.register({ kind: 'exact', path: BASE + '/denied', auth: 'deny', handler });
  web.registerUpgrade({ kind: 'exact', path: BASE, handler(req, socket) { calls.push('upgrade'); socket.end(); } });
  const http = (path, { method = 'GET', headers = {} } = {}) => new Promise((done, reject) => {
    const req = request(origin + path, { method, headers, agent: false }, res => {
      const chunks = [];
      res.on('data', chunk => chunks.push(chunk)); res.on('error', reject);
      res.on('end', () => done({ status: res.statusCode, headers: res.headers, body: Buffer.concat(chunks).toString() }));
    });
    req.setTimeout(2500, () => req.destroy(Error('HTTP probe timed out')));
    req.on('error', reject); req.end();
  });
  async function upgrade() {
    const socket = connect(web.port, '127.0.0.1'); sockets.push(socket);
    await once(socket, 'connect');
    const response = new Promise((done, reject) => {
      const chunks = [];
      socket.on('data', chunk => chunks.push(chunk));
      socket.once('error', reject); socket.once('close', () => done(Buffer.concat(chunks).toString()));
      socket.setTimeout(2500, () => socket.destroy(Error('Upgrade probe timed out')));
    });
    socket.write('GET ' + BASE + ' HTTP/1.1\r\nHost: 127.0.0.1:' + web.port + '\r\nConnection: Upgrade\r\nUpgrade: fixture\r\n\r\n');
    return response;
  }
  return { ctx, web, origin, calls, http, upgrade };
}
function assertUnavailable(response) {
  assert.equal(response.status, 503);
  assert.equal(response.headers['content-type'], 'application/json; charset=utf-8');
  assert.equal(response.headers['cache-control'], 'no-store');
  assert.equal(response.headers['x-dsh-go-guard'], 'reject');
  assert.deepEqual(JSON.parse(response.body), unavailable);
}

test('native unavailable GET and POST keep the plugin-config business error', { timeout: 10000 }, async t => {
  const f = await fixture(t);
  for (const path of [BASE, BASE + '?refresh=1', BASE + '/entry', BASE + '/entry/child']) {
    for (const method of ['GET', 'POST']) assertUnavailable(await f.http(path, { method }));
  }
  assert.equal(f.calls.length, 0);
});

test('plugin-config HEAD keeps unavailable headers with no body or handler', { timeout: 10000 }, async t => {
  const f = await fixture(t);
  for (const path of [BASE, BASE + '/entry']) {
    const response = await f.http(path, { method: 'HEAD' });
    assert.equal(response.status, 503);
    assert.equal(response.headers['content-type'], 'application/json; charset=utf-8');
    assert.equal(response.headers['cache-control'], 'no-store');
    assert.equal(response.headers['x-dsh-go-guard'], 'reject');
    assert.equal(response.body, '');
  }
  assert.equal(f.calls.length, 0);
});

test('near-prefix and unrelated admission refusals retain native plain 503', { timeout: 10000 }, async t => {
  const f = await fixture(t);
  for (const path of [BASE + '-other', BASE + '%2Fprivate', '/other']) {
    const response = await f.http(path);
    assert.equal(response.status, 503);
    assert.equal(response.body, 'authentication unavailable');
    assert.equal(response.headers['cache-control'], 'no-store');
    assert.equal(response.headers['content-type'], undefined);
    assert.equal(response.headers['x-dsh-go-guard'], undefined);
  }
});

test('anonymous and admitted handlers own their 503 body unchanged', { timeout: 10000 }, async t => {
  const f = await fixture(t);
  f.web.register({ kind: 'exact', path: BASE + '/public', auth: 'anonymous', handler(req, res) {
    res.writeHead(503, { 'content-type': 'text/plain' }); res.end('anonymous handler unavailable');
  } });
  const anonymous = await f.http(BASE + '/public');
  assert.equal(anonymous.status, 503); assert.equal(anonymous.body, 'anonymous handler unavailable');
  assert.equal(anonymous.headers['content-type'], 'text/plain'); assert.equal(anonymous.headers['x-dsh-go-guard'], undefined);
  await f.ctx.plugin(Connection).await();
  const peer = f.ctx.connection.createPeer({ principal: { kind: 'owner' } });
  f.ctx.connection.authentication.register({ authenticate() { return peer; } });
  f.web.register({ kind: 'exact', path: BASE + '/handler503', handler(req, res, admitted) {
    assert.equal(admitted, peer);
    res.writeHead(503, { 'content-type': 'application/json' }); res.end(JSON.stringify({ error: { code: 'backend-specific' } }));
  } });
  const admitted = await f.http(BASE + '/handler503');
  assert.equal(admitted.status, 503);
  assert.deepEqual(JSON.parse(admitted.body), { error: { code: 'backend-specific' } });
  assert.equal(admitted.headers['x-dsh-go-guard'], undefined);
});

test('no provider, untrusted source and deny stay native 401 or 403', { timeout: 10000 }, async t => {
  const f = await fixture(t);
  await f.ctx.plugin(Connection).await();
  for (const [path, headers, expected, text] of [
    [BASE, {}, 401, 'unauthorized'],
    [BASE, { host: 'attacker.invalid' }, 403, 'forbidden'],
    [BASE, { origin: 'http://attacker.invalid' }, 403, 'forbidden'],
    [BASE + '/denied', {}, 403, 'forbidden'],
  ]) {
    const response = await f.http(path, { headers });
    assert.equal(response.status, expected); assert.equal(response.body, text);
    assert.equal(response.headers['content-type'], undefined);
    assert.equal(response.headers['x-dsh-go-guard'], undefined);
  }
  assert.equal(f.calls.length, 0);
});

test('actual provider failure and Connection unload recover to admitted requests', { timeout: 10000 }, async t => {
  const f = await fixture(t);
  const connection = f.ctx.plugin(Connection); await connection.await();
  const release = f.ctx.connection.authentication.register({ authenticate() { throw Error('private provider diagnostic'); } });
  const failed = await f.http(BASE);
  assertUnavailable(failed); assert.ok(!failed.body.includes('private provider diagnostic'));
  await release();
  assert.equal((await f.http(BASE)).status, 401);
  const peer = new Connection.Peer(connection.ctx, { principal: { kind: 'owner' } });
  f.ctx.connection.authentication.register({ authenticate() { return peer; } });
  assert.equal((await f.http(BASE)).status, 200); assert.equal(f.calls.length, 1);
  await connection.dispose();
  assert.equal(peer.signal.aborted, true);
  assertUnavailable(await f.http(BASE));
  await f.ctx.plugin(Connection).await();
  const next = f.ctx.connection.createPeer({ principal: { kind: 'owner' } });
  f.ctx.connection.authentication.register({ authenticate() { return next; } });
  assert.equal((await f.http(BASE)).status, 200); assert.equal(f.calls.length, 2);
});

test('native upgrade refusal is unchanged and cannot enter its handler', { timeout: 10000 }, async t => {
  const f = await fixture(t);
  const response = await f.upgrade();
  assert.match(response, /^HTTP\/1\.1 503 Service Unavailable\r\n/);
  assert.match(response, /Content-Type: text\/plain; charset=utf-8\r\n/);
  assert.ok(response.endsWith('service unavailable'));
  assert.ok(!response.toLowerCase().includes('x-dsh-go-guard'));
  assert.equal(f.calls.length, 0);
});
