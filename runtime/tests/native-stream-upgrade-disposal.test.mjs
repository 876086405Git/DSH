// Real 0.3 WebServer, Connection, Peer, Cordis disposal and WebSocket transport.
// Only the local credential verifier and public upgrade middleware wait are controlled.
import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { cp, mkdir, mkdtemp, rm, symlink } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const prefix = process.env.DSH_PREFIX;
const entry = process.env.DSH_BRIDGE_ENTRY
  ?? fileURLToPath(new URL('../bridge/dsh-go-bridge/lib/index.js', import.meta.url));
let modules, runtime, priorHome;
after(async () => {
  if (runtime === undefined) return;
  if (priorHome === undefined) delete process.env.DSH_HOME;
  else process.env.DSH_HOME = priorHome;
  await rm(runtime, { recursive: true, force: true });
});

async function loadRuntime() {
  const require = createRequire(join(resolve(prefix), 'package.json'));
  const load = name => import(pathToFileURL(require.resolve(name)).href);
  const [{ Context }, { default: WebServer }, Connection, { default: WebSocket }] = await Promise.all([
    load('@deepseek-ai/cordis'), load('@deepseek-ai/dsh-host-webserver'),
    load('@deepseek-ai/dsh-client-connection'), load('ws'),
  ]);
  runtime = await mkdtemp(join(tmpdir(), 'dsh-native-upgrade-owner-'));
  priorHome = process.env.DSH_HOME;
  process.env.DSH_HOME = join(runtime, 'home');
  await mkdir(process.env.DSH_HOME);
  await cp(dirname(dirname(resolve(entry))), join(runtime, 'bridge'), { recursive: true });
  await symlink(join(resolve(prefix), 'node_modules'), join(runtime, 'node_modules'), 'junction');
  const Bridge = await import(pathToFileURL(join(runtime, 'bridge/lib/index.js')).href);
  return { Context, WebServer, Connection, WebSocket, Bridge };
}

async function fixture(t) {
  const { Context, WebServer, Connection, WebSocket, Bridge } = await (modules ??= loadRuntime());
  const ctx = new Context(), clients = [];
  const arrived = Promise.withResolvers(), release = Promise.withResolvers();
  t.after(async () => {
    release.resolve();
    for (const client of clients) client.terminate();
    await ctx.fiber.dispose();
  });
  await ctx.plugin(WebServer, { host: '127.0.0.1', port: 0, compression: 'none' });
  await ctx.plugin(Connection);
  const owner = ctx.connection.createPeer({ principal: { kind: 'owner' } });
  ctx.connection.authentication.register({ authenticate(request) {
    const value = request.headers instanceof Headers
      ? request.headers.get('authorization') : request.headers.authorization;
    if (value === 'Bearer local-upgrade-fixture') return owner;
  } });
  let paused = false;
  ctx.on('webserver/upgrade', async (req, _socket, _head, peer, next) => {
    assert.equal(req.url, '/dsh-go/v1/stream');
    assert.equal(peer.principal.kind, 'owner');
    if (!paused) {
      paused = true;
      arrived.resolve();
      await release.promise;
    }
    await next();
  });
  const mount = () => ctx.plugin(Bridge, { persist: false });
  const bridge = await mount();
  function connect() {
    const ws = new WebSocket(ctx.webServer.getOrigin().replace('http:', 'ws:') + '/dsh-go/v1/stream', {
      headers: { authorization: 'Bearer local-upgrade-fixture' },
    });
    clients.push(ws);
    ws.on('error', () => {});
    const opened = new Promise(resolve => {
      ws.once('open', () => resolve({ opened: true }));
      ws.once('error', error => resolve({ opened: false, code: error.code, message: error.message }));
    });
    return { ws, opened };
  }
  async function welcome(client) {
    const result = new Promise(resolve => client.ws.once('message', bytes => resolve(JSON.parse(bytes.toString()))));
    client.ws.send(JSON.stringify({ t: 'hello', v: [1] }));
    const message = await result;
    assert.equal(message.t, 'welcome');
    return message;
  }
  return { ctx, bridge, mount, owner, connect, welcome, arrived: arrived.promise, release: release.resolve };
}

for (const stage of ['live', 'retired', 'replaced']) {
  test(`native stream captured upgrade with ${stage} bridge`, {
    skip: !prefix && 'Set DSH_PREFIX to the patched 0.3 runtime', concurrency: false, timeout: 5000,
  }, async t => {
    const f = await fixture(t), client = f.connect();
    await f.arrived;
    assert.equal(f.owner.signal.aborted, false);
    if (stage !== 'live') {
      await f.bridge.dispose();
      assert.equal(f.ctx.webServer.upgrades.has('/dsh-go/v1/stream'), false);
    }
    if (stage === 'replaced') await f.mount();
    f.release();
    const outcome = await client.opened;
    if (outcome.opened) await f.welcome(client);
    let fresh;
    if (stage === 'replaced') {
      const next = f.connect();
      fresh = await next.opened;
      assert.equal(fresh.opened, true);
      await f.welcome(next);
    }
    t.diagnostic(JSON.stringify({ stage, captured: outcome, fresh, ownerAborted: f.owner.signal.aborted }));
    assert.equal(outcome.opened, stage === 'live', 'only an upgrade whose bridge still owns the route may open');
  });
}
