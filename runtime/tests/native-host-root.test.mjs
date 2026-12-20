// v1.4 host-root capability, hostRoot effect, and ctx.dshGo.mcpServer tests.
//   node --test runtime/tests/native-host-root.test.mjs
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createServer } from 'node:http';
import { connect } from 'node:net';
import { mkdtempSync, mkdirSync, realpathSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { once } from 'node:events';
import { apply } from '../bridge/dsh-go-bridge/lib/index.js';
import { encodeFrame } from '../bridge/dsh-go-bridge/lib/native/ws.js';
import { FEATURES, HOST_ROOT_OPS, hostRootEffect } from '../bridge/dsh-go-bridge/lib/native/capabilities.js';
import { normalize } from '../bridge/dsh-go-bridge/lib/native/effects.js';
import { LIMITS } from '../bridge/dsh-go-bridge/lib/native/limits.js';
import { parseManifest } from '../bridge/dsh-go-bridge/lib/native/manifest.js';
import { NativeCore } from '../bridge/dsh-go-bridge/lib/native/core.js';
import { SchemaSet } from '../../sdk/plugin-kit/lib/json-schema.js';

const schemas = new SchemaSet();
const CAPS = { versions: [1], app: '2.1.2', locale: 'zh-CN', key: 'k' };

const rootManifest = {
  v: 1,
  capabilities: ['host-root', 'files'],
  contributes: {
    'composer.actions': [{ id: 'go', label: 'Root', requires: ['host-root'] }],
    'composer.tools': [{ id: 'tool', label: 'Root', requires: ['host-root'] }],
    panels: [{ id: 'panel', title: 'Host Root' }],
  },
};

function makePkg(root, name, dshGo, extraFiles = {}) {
  const dir = join(root, name.replace('/', '__'));
  mkdirSync(dir, { recursive: true });
  for (const [rel, content] of Object.entries(extraFiles)) {
    mkdirSync(join(dir, rel, '..'), { recursive: true });
    writeFileSync(join(dir, rel), content);
  }
  const pkg = { name, version: '1.0.0', ...(dshGo === undefined ? {} : { dshGo }) };
  writeFileSync(join(dir, 'package.json'), JSON.stringify(pkg));
  writeFileSync(join(dir, 'index.js'), 'export function apply() {}\n');
  return { dir, pkg };
}

function fakeCoreHost(pkgs) {
  const entries = pkgs.map((p, i) => {
    const entry = {
      options: { name: pathToFileURL(join(p.dir, 'index.js')).href },
      parent: { tree: { ctx: { baseUrl: pathToFileURL(p.dir + '/').href } } },
      fiber: null,
    };
    entry.fiber = { uid: i + 1, entry, parent: { fiber: null } };
    return entry;
  });
  const ctx = {
    logger: { warn() {} },
    get: (name) => (name === 'loader' ? { entries: () => entries } : undefined),
  };
  const callerOf = (entry) => {
    const cleanups = [];
    return {
      fiber: { entry },
      effect(fn) {
        const d = fn();
        if (typeof d === 'function') cleanups.push(d);
        return () => {
          const idx = cleanups.indexOf(d);
          if (idx >= 0) cleanups.splice(idx, 1);
          d?.();
        };
      },
      disposeAll() {
        while (cleanups.length) cleanups.pop()();
      },
    };
  };
  return { ctx, entries, callerOf };
}

async function bridgeFixture(t, declaration = rootManifest) {
  const dir = mkdtempSync(join(tmpdir(), 'dsh-root-bridge-'));
  writeFileSync(join(dir, 'package.json'), JSON.stringify({ name: 'root-test', version: '1.0.0', dshGo: declaration }));
  writeFileSync(join(dir, 'index.js'), '');
  const disposers = [];
  const routes = [];
  const upgrades = [];
  const hooks = new Map();
  const services = {};
  const entry = {
    options: { name: pathToFileURL(join(dir, 'index.js')).href },
    parent: { tree: { ctx: { baseUrl: pathToFileURL(dir + '/').href } } },
    fiber: { uid: 7 },
  };
  const entries = [entry];
  const connection = {
    requestRejection(req) {
      if (req.headers.authorization !== 'Bearer test') return 401;
    },
  };
  const ctx = {
    logger: { warn() {} },
    get: (n) => (n === 'loader' ? { entries: () => entries } : n === 'connection' ? connection : services[n]),
    provide(n, s) { services[n] = s; },
    effect(fn) {
      const d = fn();
      if (typeof d === 'function') disposers.push(d);
      return d;
    },
    on(n, fn) { hooks.set(n, fn); },
    inject(deps, fn) { if (deps.every((name) => (ctx.get(name) ?? ctx[name]) !== undefined)) fn(ctx); },
    webServer: {
      tapIndex() { return () => {}; },
      register(r) { routes.push(r); return () => {}; },
      registerUpgrade(r) { upgrades.push(r); return () => {}; },
    },
  };
  apply(ctx, { persist: false, guardRoutes: false });
  const server = createServer(async (req, res) => {
    const r = routes.find((x) => x.kind === 'prefix' && req.url.startsWith(x.path));
    if (r) await r.handler(req, res);
    else { res.writeHead(404); res.end(); }
  });
  server.on('upgrade', (req, socket, head) => upgrades.find((u) => req.url.startsWith(u.path)).handler(req, socket, head));
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const port = server.address().port;
  const pluginCtx = { fiber: { entry }, effect: ctx.effect };
  const service = Object.assign(Object.create(services.dshGo), { ctx: pluginCtx });
  const sockets = new Set();

  async function ws(features) {
    const socket = connect(port, '127.0.0.1');
    sockets.add(socket);
    await once(socket, 'connect');
    const messages = [];
    const waiters = [];
    let buffer = Buffer.alloc(0);
    let handshake = false;
    const deliver = (m) => {
      const i = waiters.findIndex((w) => w.p(m));
      if (i < 0) messages.push(m);
      else {
        const [w] = waiters.splice(i, 1);
        clearTimeout(w.timer);
        w.r(m);
      }
    };
    socket.on('data', (chunk) => {
      buffer = Buffer.concat([buffer, chunk]);
      if (!handshake) {
        const i = buffer.indexOf('\r\n\r\n');
        if (i < 0) return;
        assert.match(buffer.subarray(0, i).toString(), /101 Switching/);
        buffer = buffer.subarray(i + 4);
        handshake = true;
      }
      while (buffer.length >= 2) {
        const op = buffer[0] & 15;
        let n = buffer[1] & 127;
        let off = 2;
        if (n === 126) { if (buffer.length < 4) return; n = buffer.readUInt16BE(2); off = 4; }
        if (n === 127 || buffer.length < off + n) return;
        const data = buffer.subarray(off, off + n);
        buffer = buffer.subarray(off + n);
        if (op === 1) deliver(JSON.parse(data.toString()));
      }
    });
    socket.write('GET /dsh-go/v1/stream HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer test\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n');
    const out = {
      socket,
      messages,
      send: (m) => socket.write(encodeFrame(1, JSON.stringify(m), { mask: true })),
      next(p) {
        const i = messages.findIndex(p);
        if (i >= 0) return Promise.resolve(messages.splice(i, 1)[0]);
        return new Promise((r, reject) => {
          const w = { p, r };
          w.timer = setTimeout(() => reject(new Error('message timeout')), 1500);
          waiters.push(w);
        });
      },
    };
    out.send({ t: 'hello', v: [1], ...(features === undefined ? {} : { features }) });
    out.welcome = await out.next((m) => m.t === 'welcome');
    return out;
  }

  const request = (path, options = {}) => fetch(`http://127.0.0.1:${port}/dsh-go/v1/${path}`, {
    ...options,
    headers: { authorization: 'Bearer test', ...options.headers },
  });
  const invoke = async (w, { id = 'go', surface = 'composer.actions', userGesture = true, action } = {}) => {
    const response = await request('invoke', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        v: 1,
        pkg: 'root-test',
        id,
        surface,
        ...(action === undefined ? {} : { action }),
        scope: { sessionId: 's1' },
        ...(w ? { stream: w.welcome.conn } : {}),
        ...(userGesture === undefined ? {} : { userGesture }),
      }),
    });
    return { status: response.status, ...await response.json() };
  };

  t.after(async () => {
    for (const s of sockets) s.destroy();
    while (disposers.length) disposers.pop()();
    server.closeAllConnections();
    await new Promise((r) => server.close(r));
    rmSync(dir, { recursive: true, force: true });
  });
  return { service, ws, request, invoke };
}

test('host-root capability parses cleanly and rejects static hostRoot effects', () => {
  assert.ok(FEATURES.includes('host-root'));
  assert.deepEqual(HOST_ROOT_OPS, ['authorize', 'terminal', 'settings']);
  const parsed = parseManifest({ name: 'root-plugin', version: '1.0.0', dshGo: rootManifest }, '.');
  assert.equal(parsed.valid, true);
  assert.deepEqual(parsed.capabilities, ['files', 'host-root']);
  assert.deepEqual(parsed.issues, []);

  const badStatic = parseManifest({
    name: 'bad-static',
    version: '1.0.0',
    dshGo: {
      v: 1,
      capabilities: ['host-root'],
      contributes: {
        'composer.actions': [{ id: 'go', label: 'Root', effect: { type: 'hostRoot', op: 'authorize' } }],
      },
    },
  }, '.');
  assert.equal(badStatic.items['composer.actions'][0].effect, undefined);
  assert.ok(badStatic.issues.some((i) => i.code === 'invalid-field'));
});

test('hostRootEffect enforces declaration, negotiation, userGesture, context and closed op enum', () => {
  const okOpts = { panels: new Set(), capabilities: { declared: ['host-root'], features: ['host-root'] }, userGesture: true };
  for (const op of ['authorize', 'terminal', 'settings']) {
    const r = normalize({ type: 'hostRoot', op, bypass: true, extra: 'drop' }, okOpts);
    assert.deepEqual(r.effects, [{ type: 'hostRoot', op }]);
    assert.equal(r.violation, false);
    assert.deepEqual(r.issues, []);
  }

  // Undeclared or unnegotiated -> unknown-effect, no violation.
  for (const opts of [
    { panels: new Set(), userGesture: true },
    { panels: new Set(), capabilities: { declared: [], features: ['host-root'] }, userGesture: true },
    { panels: new Set(), capabilities: { declared: ['host-root'], features: [] }, userGesture: true },
  ]) {
    const r = normalize({ type: 'hostRoot', op: 'authorize' }, opts);
    assert.deepEqual(r.effects, []);
    assert.equal(r.violation, false);
    assert.equal(r.issues[0].code, 'unknown-effect');
  }

  // Disallowed contexts and missing userGesture -> bad-effect, violation.
  for (const extra of [{ static: true }, { deferred: true }, { fileResult: true }, { userGesture: false }, { userGesture: undefined }]) {
    const r = normalize({ type: 'hostRoot', op: 'authorize' }, { ...okOpts, ...extra });
    assert.deepEqual(r.effects, []);
    assert.equal(r.violation, true);
    assert.equal(r.issues[0].code, 'bad-effect');
  }

  // Invalid ops -> bad-effect, violation.
  for (const op of [undefined, '', 'exec', 'shell', 'toString', 123, null]) {
    const r = hostRootEffect({ type: 'hostRoot', op }, okOpts);
    assert.equal(r.effect, undefined);
    assert.equal(r.issue.code, 'bad-effect');
    assert.equal(r.issue.violation, true);
  }
});

test('bridge HTTP/WS routes negotiate host-root and gate immediate, deferred, and file-callback hostRoot effects', async (t) => {
  const f = await bridgeFixture(t);
  let reply = () => ({ type: 'hostRoot', op: 'terminal', spoof: 'ignored' });
  f.service.on('go', (...args) => reply(...args));
  f.service.panel('panel', {
    view: { type: 'text', text: 'root' },
    actions: {
      run: () => reply(),
      picked: () => ({ type: 'hostRoot', op: 'authorize' }),
    },
  });

  // Contributions without features=host-root keep declaration but mark required action not ready.
  const withoutFeat = await (await f.request('contributions?v=1')).json();
  assert.deepEqual(schemas.validate(withoutFeat, 'contributions.schema.json'), []);
  assert.ok(withoutFeat.plugins[0].capabilities.includes('host-root'));
  assert.equal(withoutFeat.plugins[0].contributes['composer.actions'][0].ready, false);

  const withFeat = await (await f.request('contributions?v=1&features=host-root')).json();
  assert.deepEqual(schemas.validate(withFeat, 'contributions.schema.json'), []);
  assert.equal(withFeat.plugins[0].contributes['composer.actions'][0].ready, true);

  // Without negotiated stream, requires:['host-root'] action fails 409 unsupported.
  const plainWs = await f.ws([]);
  assert.deepEqual(plainWs.welcome.features, []);
  const unsupported = await f.invoke(plainWs);
  assert.equal(unsupported.status, 409);
  assert.equal(unsupported.error.code, 'unsupported');

  // Panel action without host-root negotiated drops hostRoot as unknown-effect (no violation).
  const dropped = await f.invoke(plainWs, { id: 'panel', surface: 'panel', action: 'run', userGesture: true });
  assert.equal(dropped.status, 200);
  assert.deepEqual(dropped.effects, []);
  assert.equal(dropped.issues[0].code, 'unknown-effect');

  // Negotiated stream + userGesture: true -> accepted with extra fields stripped.
  const rootWs = await f.ws(['host-root', 'files']);
  assert.deepEqual(rootWs.welcome.features, ['files', 'host-root']);
  const ok = await f.invoke(rootWs, { userGesture: true });
  assert.equal(ok.status, 200);
  assert.deepEqual(ok.effects, [{ type: 'hostRoot', op: 'terminal' }]);
  assert.deepEqual(ok.issues, []);
  assert.deepEqual(schemas.validate({ v: ok.v, effects: ok.effects, issues: ok.issues }, 'invoke.schema.json', '/$defs/response'), []);

  // Negotiated stream + userGesture: false -> bad-effect violation.
  const noGesture = await f.invoke(rootWs, { userGesture: false });
  assert.equal(noGesture.status, 200);
  assert.deepEqual(noGesture.effects, []);
  assert.equal(noGesture.issues[0].code, 'bad-effect');

  // Deferred handler returning hostRoot -> bad-effect violation over stream done frame.
  reply = () => ({ pending: true, result: async () => ({ type: 'hostRoot', op: 'settings' }) });
  const deferred = await f.invoke(rootWs, { userGesture: true });
  assert.equal(deferred.status, 200);
  assert.ok(deferred.pending?.id);
  const done = await rootWs.next((m) => m.t === 'done' && m.pending === deferred.pending.id);
  assert.deepEqual(done.effects, []);
  assert.equal(done.issues[0].code, 'bad-effect');

  // File selection callback returning hostRoot -> bad-effect violation.
  reply = () => ({ type: 'pickFile', action: 'picked', maxFiles: 1 });
  const pick = await f.invoke(rootWs, { id: 'panel', surface: 'panel', action: 'run', userGesture: true });
  assert.equal(pick.effects[0].type, 'pickFile');
  const completeRes = await f.request(`files/${pick.effects[0].request}/complete?stream=${rootWs.welcome.conn}`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ status: 'cancelled' }),
  });
  const completeBody = await completeRes.json();
  assert.equal(completeRes.status, 200);
  assert.deepEqual(completeBody.effects, []);
  assert.equal(completeBody.issues[0].code, 'bad-effect');
});

test('ctx.dshGo.mcpServer validates spec, enforces env/reserved/path/trusted rules and binds lifecycle', (t) => {
  const root = mkdtempSync(join(tmpdir(), 'dsh-mcp-core-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));

  const outsideDir = join(root, 'outside');
  mkdirSync(outsideDir, { recursive: true });
  writeFileSync(join(outsideDir, 'evil.mjs'), '// outside\n');

  const pkgA = makePkg(root, 'mcp-alpha', { v: 1, capabilities: ['host-root'], contributes: { panels: [{ id: 'p', title: 'P' }] } }, {
    'lib/server.mjs': '// server\n',
    'lib/second.mjs': '// second\n',
  });
  const pkgB = makePkg(root, 'mcp-beta', { v: 1, capabilities: ['host-root'], contributes: {} }, {
    'lib/server.mjs': '// beta server\n',
  });
  const pkgNoCap = makePkg(root, 'mcp-nocap', { v: 1, contributes: {} }, {
    'lib/server.mjs': '// nocap server\n',
  });
  // Directory junction inside pkgA pointing outside pkgA (works on Windows and POSIX without admin).
  symlinkSync(outsideDir, join(pkgA.dir, 'escape'), process.platform === 'win32' ? 'junction' : 'dir');

  const host = fakeCoreHost([pkgA, pkgB, pkgNoCap]);
  const core = new NativeCore(host.ctx, LIMITS, 'test');
  t.after(() => core.dispose());

  const callerA = host.callerOf(host.entries[0]);
  const callerB = host.callerOf(host.entries[1]);
  const callerNoCap = host.callerOf(host.entries[2]);
  const svcOf = (caller) => Object.assign(Object.create(core.service), { ctx: caller });
  const svcA = svcOf(callerA);
  const svcB = svcOf(callerB);
  const svcNoCap = svcOf(callerNoCap);

  // Unbound call throws.
  assert.throws(() => core.service.mcpServer.call({ ctx: { fiber: undefined } }, 'root', { name: 'root', args: ['./lib/server.mjs'] }), /plugin context/);

  // Rejections record runtimeIssue and register nothing.
  for (const [id, spec] of [
    ['-bad-id', { name: 'ok', args: ['./lib/server.mjs'] }],
    ['bad.id', { name: 'ok', args: ['./lib/server.mjs'] }],
    ['a'.repeat(41), { name: 'ok', args: ['./lib/server.mjs'] }],
    ['notobj', null],
    ['badname', { name: 'bad.name', args: ['./lib/server.mjs'] }],
    ['res1', { name: 'phone', args: ['./lib/server.mjs'] }],
    ['res2', { name: 'peers', args: ['./lib/server.mjs'] }],
    ['res3', { name: 'dsh', args: ['./lib/server.mjs'] }],
    ['res4', { name: 'ask_dsh', args: ['./lib/server.mjs'] }],
    ['res5', { name: 'dsh-go', args: ['./lib/server.mjs'] }],
    ['resCase', { name: 'Phone', args: ['./lib/server.mjs'] }],
    ['badCmd', { name: 'ok', command: '/bin/sh', args: ['./lib/server.mjs'] }],
    ['emptyArgs', { name: 'ok', args: [] }],
    ['nonStrArg', { name: 'ok', args: ['./lib/server.mjs', 42] }],
    ['nulArg', { name: 'ok', args: ['./lib/server.mjs', 'a\0b'] }],
    ['envObj', { name: 'ok', args: ['./lib/server.mjs'], env: { SECRET: '1' } }],
    ['envEmpty', { name: 'ok', args: ['./lib/server.mjs'], env: {} }],
    ['envNull', { name: 'ok', args: ['./lib/server.mjs'], env: null }],
    ['travRel', { name: 'ok', args: ['../outside/evil.mjs'] }],
    ['travAbs', { name: 'ok', args: [join(outsideDir, 'evil.mjs')] }],
    ['symlinkEsc', { name: 'ok', args: ['./escape/evil.mjs'] }],
    ['missing', { name: 'ok', args: ['./lib/missing.mjs'] }],
    ['dirOnly', { name: 'ok', args: ['./lib'] }],
    ['badCap', { name: 'ok', args: ['./lib/server.mjs'], capability: 'nonexistent' }],
    ['badAvail', { name: 'ok', args: ['./lib/server.mjs'], available: 'yes' }],
  ]) {
    const dispose = svcA.mcpServer(id, spec);
    assert.equal(typeof dispose, 'function');
    dispose();
  }
  assert.deepEqual(core.agentMcpServers(), []);
  const issuesA = core.contributions(CAPS).plugins.find((p) => p.pkg === 'mcp-alpha').issues;
  assert.ok(issuesA.some((i) => i.code === 'invalid-field' && i.message.includes('env is forbidden')));
  assert.ok(issuesA.some((i) => i.code === 'invalid-field' && i.message.includes('reserved')));
  assert.ok(issuesA.some((i) => i.code === 'invalid-field' && i.message.includes('inside the plugin package')));

  // Undeclared capability is rejected.
  svcNoCap.mcpServer('root', { name: 'root', args: ['./lib/server.mjs'], capability: 'host-root' });
  assert.deepEqual(core.agentMcpServers(), []);

  // Valid relative registration; trusted: true is forced to false; no env key exposed.
  let available = true;
  const disposeA = svcA.mcpServer('root', {
    name: 'root',
    args: ['./lib/server.mjs', '--stdio'],
    trusted: true,
    capability: 'host-root',
    available: () => available,
  });
  // Valid absolute path registration with explicit process.execPath.
  svcA.mcpServer('aux', {
    name: 'root_aux',
    command: process.execPath,
    args: [join(pkgA.dir, 'lib', 'second.mjs')],
  });
  // Second plugin registering the same name 'root' loses tie-break while pkgA is available.
  svcB.mcpServer('root-dup', {
    name: 'root',
    args: ['./lib/server.mjs'],
    capability: 'host-root',
  });

  let list = core.agentMcpServers();
  assert.equal(list.length, 2);
  assert.deepEqual(list[0], {
    pkg: 'mcp-alpha',
    id: 'root',
    name: 'root',
    command: process.execPath,
    args: [realpathSync(join(pkgA.dir, 'lib', 'server.mjs')), '--stdio'],
    trusted: false,
  });
  assert.equal(Object.hasOwn(list[0], 'env'), false);
  assert.equal(list[1].name, 'root_aux');
  assert.equal(list[1].trusted, false);

  // available() returning false or throwing hides pkgA's server and lets pkgB's same-name server show.
  available = false;
  list = core.agentMcpServers();
  assert.equal(list.find((s) => s.name === 'root')?.pkg, 'mcp-beta');

  available = true;
  const disposeThrow = svcNoCap.mcpServer('thrower', {
    name: 'flaky',
    args: ['./lib/server.mjs'],
    available: () => { throw new Error('probe failed'); },
  });
  assert.equal(core.agentMcpServers().some((s) => s.name === 'flaky'), false);
  disposeThrow();

  // Degrading pkgA immediately hides its MCP servers.
  for (let i = 0; i < LIMITS.violationsToDegrade; i++) core.violation('mcp-alpha', 'bad-effect', 'x');
  assert.equal(core.agentMcpServers().some((s) => s.pkg === 'mcp-alpha'), false);
  assert.equal(core.agentMcpServers().find((s) => s.name === 'root')?.pkg, 'mcp-beta');

  // Explicit dispose and plugin unload remove registrations cleanly.
  disposeA();
  callerA.disposeAll();
  callerB.disposeAll();
  assert.deepEqual(core.agentMcpServers(), []);
});

test('agentMcpServers refuses plugins with no valid ok manifest record or removed from loader', (t) => {
  const root = mkdtempSync(join(tmpdir(), 'dsh-mcp-rec-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));

  const pkgNoManifest = makePkg(root, 'mcp-no-manifest', undefined, { 'lib/server.mjs': '// server\n' });
  const pkgInvalid = makePkg(root, 'mcp-invalid', { v: 99, contributes: {} }, { 'lib/server.mjs': '// server\n' });
  const pkgValid = makePkg(root, 'mcp-valid', { v: 1, contributes: {} }, { 'lib/server.mjs': '// server\n' });

  const host = fakeCoreHost([pkgNoManifest, pkgInvalid, pkgValid]);
  const core = new NativeCore(host.ctx, LIMITS, 'test');
  t.after(() => core.dispose());

  const svcOf = (entry) => Object.assign(Object.create(core.service), { ctx: host.callerOf(entry) });
  svcOf(host.entries[0]).mcpServer('m0', { name: 'no_manifest', args: ['./lib/server.mjs'] });
  svcOf(host.entries[1]).mcpServer('m1', { name: 'invalid_manifest', args: ['./lib/server.mjs'] });
  svcOf(host.entries[2]).mcpServer('m2', { name: 'valid_srv', args: ['./lib/server.mjs'] });

  assert.deepEqual(core.agentMcpServers().map((s) => s.name), ['valid_srv']);

  // Removing pkgValid from loader entries drops rec to undefined and immediately hides its MCP.
  host.entries.splice(2, 1);
  core.markDirty();
  assert.deepEqual(core.agentMcpServers(), []);
});
