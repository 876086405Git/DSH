// Loopback bridge dispatch against the old and current WebServer admission contracts.
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {createServer} from 'node:http';
import {connect} from 'node:net';
import {test} from 'node:test';
import {apply} from '../bridge/dsh-go-bridge/lib/index.js';

async function fixture(t, {modern, late = false}) {
  const dispose = [], consumers = [], provided = new Map();
  const peer = {principal: {kind: 'owner'}, signal: new AbortController().signal};
  let available = !late, server;
  const admit = req => req.headers.authorization === 'Bearer fixture' ? {peer} : {rejection: 401};
  const connection = modern ? {admit} : {requestRejection: req => admit(req).rejection};
  class WebServer {
    exact = new Map(); prefixes = new Map(); upgrades = new Map();
    register(route) {
      const table = route.kind === 'exact' ? this.exact : this.prefixes;
      table.set(route.path, route);
      return () => table.delete(route.path);
    }
    registerUpgrade(route) { this.upgrades.set(route.path, route); return () => this.upgrades.delete(route.path); }
    tapIndex() { return () => {}; }
    getOrigin() { return `http://127.0.0.1:${server.address().port}`; }
  }
  const webServer = new WebServer();
  const register = (path, auth) => webServer.register({kind: 'exact', path, auth,
    handler(_req, res, admitted) { res.end(admitted === peer ? 'owner' : 'anonymous'); }});
  register('/fixture/required');
  register('/fixture/public', 'anonymous');
  register('/fixture/denied', 'deny');
  const ctx = {
    webServer, logger: {warn() {}}, on() {},
    provide(name, value) { provided.set(name, value); },
    get(name) {
      if (name === 'webServer') return webServer;
      if (name === 'connection') return available ? connection : undefined;
      return provided.get(name);
    },
    effect(fn) { const stop = fn(); if (typeof stop === 'function') dispose.push(stop); },
    inject(deps, fn) {
      if (deps.length === 1 && deps[0] === 'connection') consumers.push(fn);
      if (deps.every(name => this.get(name) !== undefined)) fn(ctx);
    },
  };
  apply(ctx, {persist: false});
  register('/fixture/late');
  webServer.registerUpgrade({path: '/fixture/upgrade', handler(_req, socket, _head, admitted) {
    socket.end(`HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n${admitted === peer ? 'owner' : 'anonymous'}`);
  }});
  const admission = (req, route) => {
    if (!modern) return {};
    if (route.auth === 'deny') return {rejection: 403};
    if (route.auth === 'anonymous') return {};
    return available ? admit(req) : {rejection: 503};
  };
  server = createServer(async (req, res) => {
    const path = new URL(req.url, 'http://fixture').pathname;
    const route = webServer.exact.get(path) ?? [...webServer.prefixes.values()].find(row => path.startsWith(row.path));
    if (!route) { res.writeHead(404); res.end(); return; }
    const result = admission(req, route);
    if (result.rejection) { res.writeHead(result.rejection); res.end(); return; }
    await route.handler(req, res, result.peer);
  });
  server.on('upgrade', (req, socket, head) => {
    const route = webServer.upgrades.get(req.url), result = admission(req, route);
    if (result.rejection) { socket.end(`HTTP/1.1 ${result.rejection} Refused\r\nConnection: close\r\n\r\n`); return; }
    route.handler(req, socket, head, result.peer);
  });
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  t.after(async () => {
    dispose.reverse().forEach(stop => stop());
    server.closeAllConnections(); await new Promise(resolve => server.close(resolve));
  });
  return {
    async request(path, authenticated = true) {
      const response = await fetch(webServer.getOrigin() + path, {
        headers: authenticated ? {authorization: 'Bearer fixture'} : {},
      });
      const text = await response.text();
      return {status: response.status, text, body: text.startsWith('{') ? JSON.parse(text) : undefined};
    },
    setConnection(present) {
      available = present;
      if (present) consumers.forEach(fn => fn(ctx));
    },
    async upgrade() {
      const socket = connect(server.address().port, '127.0.0.1');
      t.after(() => socket.destroy());
      await once(socket, 'connect');
      socket.write('GET /fixture/upgrade HTTP/1.1\r\nHost: localhost\r\nConnection: Upgrade\r\nUpgrade: fixture\r\nAuthorization: Bearer fixture\r\n\r\n');
      let response = '';
      for await (const chunk of socket) response += chunk;
      return response;
    },
  };
}

for (const late of [false, true]) test(`native route policy retains Peer and anonymous routes, late=${late}`, async t => {
  const host = await fixture(t, {modern: true, late});
  if (late) {
    assert.equal((await host.request('/dsh-go/v1/capabilities')).status, 503);
    host.setConnection(true);
  }
  assert.equal((await host.request('/fixture/public', false)).text, 'anonymous');
  assert.equal((await host.request('/fixture/required')).text, 'owner');
  assert.equal((await host.request('/fixture/late')).text, 'owner');
  assert.equal((await host.request('/fixture/required', false)).status, 401);
  assert.equal((await host.request('/fixture/denied')).status, 403);
  assert.match(await host.upgrade(), /\r\n\r\nowner$/);
  const inventory = (await host.request('/dsh-go/v1/inventory')).body;
  assert.equal(inventory.routeGuardMode, 'native');
  assert.equal(inventory.routeGuard, true);
  host.setConnection(false);
  assert.equal((await host.request('/fixture/required')).status, 503);
  host.setConnection(true);
  assert.equal((await host.request('/fixture/required')).text, 'owner');
});

test('legacy fallback covers earlier and later routes across connection restart', async t => {
  const host = await fixture(t, {modern: false});
  for (const path of ['/fixture/required', '/fixture/late']) {
    assert.equal((await host.request(path, false)).status, 401);
    assert.equal((await host.request(path)).status, 200);
  }
  host.setConnection(false);
  assert.equal((await host.request('/fixture/required')).status, 503);
  host.setConnection(true);
  const inventory = (await host.request('/dsh-go/v1/inventory')).body;
  assert.equal(inventory.routeGuardMode, 'bridge');
  assert.equal(inventory.routeGuard, true);
});
