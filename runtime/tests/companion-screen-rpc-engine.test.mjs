// Actual codec and dispatcher boundary test. Actual 0.3 Zod/Remote metadata, Cordis,
// Registry, actual Connection client/Host Fetch RPC, Gateway, Peer, and
// SessionController.prompt. The screen writer and
// ordinary SessionCommandController are explicit sinks, not Agent/JSONL claims.
import assert from 'node:assert/strict';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';

const prefix = process.env.DSH_PREFIX;
const origin = process.env.DSH_PRISTINE_PREFIX;
const integration = (name, run) => test(name, { skip: !prefix || !origin, timeout: 15000, concurrency: false }, run);
const base = prefix && join(prefix, 'node_modules/@deepseek-ai');
const load = (name, file = 'lib/index.js') => import(pathToFileURL(join(base, name, file)));
const methods = async (at) => {
  const base = join(at, 'node_modules/@deepseek-ai/dsh-api-session-controller/lib');
  const { TYPERT } = await import(pathToFileURL(join(base, 'typert.host.js')));
  const { TYPERT_REMOTE } = await import(pathToFileURL(join(base, 'typert.remote-client.js')));
  return { TYPERT, TYPERT_REMOTE, list: [TYPERT.invocations.find(item => item.method === 'prompt'), TYPERT_REMOTE.methods['session/prompt']] };
};
const ordinary = (content = [{ type: 'text', text: 'Synthetic actual user prompt' }], mode = 'queue') => ({
  requestId: 'synthetic-request', sessionId: 'synthetic-session', mode, content, clientTimeZone: 'Asia/Shanghai',
});
const screen = (saw = '二十以内') => ({
  kind: 'companion-screen-line', sessionId: 'synthetic-session', id: 'screen::synthetic-original',
  text: 'Synthetic already spoken words', ...(saw === null ? {} : { saw }), saidAtUtc: 1796004000000,
  source: { provider: 'synthetic-provider', model: 'synthetic-model' },
});

integration('actual pristine host/remote ordinary and strict codecs admit empty retry but reject the disjoint screen wire', async () => {
  for (const method of (await methods(origin)).list) for (const strict of [false, true]) {
    const parser = method.input({ strict }).create();
    assert.deepEqual(parser.parse({ request: ordinary([]) }), { request: ordinary([]) });
    assert.throws(() => parser.parse({ request: screen() }));
    assert.throws(() => parser.parse({ request: screen(null) }));
  }
});

integration('generated candidate retains both user forms and screen fields in all four actual codecs', async () => {
  const actual = await methods(prefix), baseline = await methods(origin);
  const { assertSupportedJsonSchema, validateJsonSchemaValue } = await load('dsh-tools');
  assert.deepEqual(Object.keys(actual.TYPERT_REMOTE.methods), Object.keys(baseline.TYPERT_REMOTE.methods));
  for (const method of actual.list) for (const strict of [false, true]) {
    const input = method.input({ strict }), parser = input.create();
    assert.equal(input.jsonSchemaError, undefined);
    assertSupportedJsonSchema(input.jsonSchema);
    for (const request of [ordinary(), ordinary([], 'steer'), { kind: 'user', ...ordinary([]) },
      ordinary([{ type: 'image', mediaType: 'image/png', data: 'synthetic', name: 'fixture.png' }, { type: 'file', receiptId: 'synthetic-file' }]),
      screen(), screen(null)]) {
      assert.deepEqual(parser.parse({ request }), { request });
      assert.deepEqual(validateJsonSchemaValue(input.jsonSchema, { request }), []);
    }
    assert.throws(() => parser.parse({ request: { ...ordinary(), kind: 'companion-screen-line' } }));
    assert.throws(() => parser.parse({ request: { ...screen(), kind: 'user' } }));
    assert.throws(() => parser.parse({ request: { ...screen(), kind: 'unknown-future-kind' } }));
    assert.throws(() => parser.parse({ request: { ...screen(), saw: 7 } }));
    assert.throws(() => parser.parse({ request: { ...screen(), saidAtUtc: 'yesterday' } }));
    assert.throws(() => parser.parse({ request: screen(), extraArgument: true }));
    const mixed = { ...ordinary(), ...screen(), wirePrincipal: { kind: 'owner' } };
    if (strict) assert.throws(() => parser.parse({ request: mixed }));
    else assert.deepEqual(parser.parse({ request: mixed }), { request: screen() });
    assert.equal(validateJsonSchemaValue(input.jsonSchema, { request: mixed }).length === 0, !strict);
  }
});

async function fixture(t, { at = prefix, screenAvailable = true } = {}) {
  const home = await mkdtemp(join(tmpdir(), 'screen-rpc-codec-'));
  const localBase = join(at, 'node_modules/@deepseek-ai');
  const importPackage = (name) => import(pathToFileURL(join(localBase, name, 'lib/index.js')));
  const { boot } = await importPackage('dsh-app-boot');
  const previous = process.env.DSH_HOME;
  process.env.DSH_HOME = home;
  const main = join(home, 'main.json');
  await writeFile(main, JSON.stringify(['dsh-typert-registry', 'dsh-api-remote-access', 'dsh-client-connection', 'dsh-api-gateway'].map(name => ({
    id: name, name: pathToFileURL(join(localBase, name, 'lib/index.js')).href,
  }))));
  let ctx;
  t.after(async () => {
    try { await ctx?.fiber.dispose(); }
    finally { if (previous === undefined) delete process.env.DSH_HOME; else process.env.DSH_HOME = previous; await rm(home, { recursive: true, force: true }); }
  });
  ctx = await boot('dsh', main, [], host => host.provide('profileContext', { dir: home, installAnchor: join(localBase, 'dsh-api-session-controller/package.json') }));
  const { SessionController } = await importPackage('dsh-api-session-controller');
  const controller = new SessionController(ctx, {});
  const prompts = [], lines = [];
  controller.commands = { async prompt(request, source) { prompts.push({ request, source }); return { accepted: true }; } };
  let behavior = async (_line, current) => ({ status: current() ? 'queued' : 'dropped' });
  if (screenAvailable) ctx.provide('dshGoCompanionScreenLines', { async append(line, current) {
    lines.push({ line, current }); return behavior(line, current);
  } });
  const metadata = await methods(at);
  ctx.get('typert').register(metadata.TYPERT);
  // Explicit public policy permits this synthetic guest's ordinary prompts.
  // The screen branch must still require owner, independent of this grant.
  ctx.get('remoteAccess').registerPolicy('synthetic-guest', { bindings: () => [{
    resource: { kind: 'global' }, role: { name: 'synthetic-prompt', resource: 'global', actions: ['session/prompt'] },
  }] });
  const { Peer } = await importPackage('dsh-client-connection');
  const owner = new Peer(ctx, { principal: { kind: 'owner' } });
  const guest = new Peer(ctx, { principal: { kind: 'synthetic-guest' } });
  const gateway = ctx.get('typertGateway');
  const shared = ctx.get('connection').createSharedFetchHandler('/api');
  const { Context } = await importPackage('cordis');
  const { installConnection } = await import(pathToFileURL(join(localBase, 'dsh-client-connection/lib/client.node.js')));
  const clients = new Map(), frames = [];
  t.after(async () => { for (const client of clients.values()) await client.fiber.dispose(); });
  function clientFor(peer) {
    let client = clients.get(peer);
    if (client) return client;
    client = new Context();
    installConnection(client, { interactions: 'none', transport: { fetch: async (input, init) => {
      const frame = { request: JSON.parse(init.body) };
      frames.push(frame);
      // Public already-authenticated Fetch carrier; no network authentication
      // or Dart RemoteTunnel execution is claimed by this fixture.
      const response = await shared.fetch(new Request(new URL(input, 'http://127.0.0.1/'), init), peer);
      frame.response = await response.clone().json();
      return response;
    } } });
    clients.set(peer, client);
    return client;
  }
  return { ctx, controller, owner, guest, gateway, prompts, lines, metadata, frames,
    setBehavior(fn) { behavior = fn; },
    call(request, peer = owner, signal = new AbortController().signal) {
      return clientFor(peer).get('connection').rpc.call('/api', 'session/prompt', { args: { request } }, signal);
    },
  };
}

integration('actual public Registry refuses a second package at the already mounted endpoint', async t => {
  const f = await fixture(t);
  const descriptor = f.metadata.TYPERT.invocations.find(item => item.method === 'prompt');
  assert.throws(() => f.ctx.get('typert').register({
    package: 'synthetic-screen-bridge', face: 'host', schemas: [],
    invocations: [{ ...descriptor, id: 'synthetic-screen-bridge#session/prompt' }],
    model: { services: [], events: [], objects: [] },
  }), /endpoint "session\/prompt" is already registered/);
  assert.equal(f.ctx.get('typert').local.get('session/prompt'), descriptor);
});

integration('actual Gateway and SessionController preserve ordinary queue/steer and empty retry', async t => {
  const f = await fixture(t);
  for (const request of [ordinary(), ordinary([], 'steer'), { kind: 'user', ...ordinary() }])
    assert.deepEqual(await f.call(request), { ok: true, value: { accepted: true } });
  assert.deepEqual(f.prompts.map(item => item.source.kind), ['user', 'retry', 'user']);
  assert.deepEqual(f.prompts.map(item => item.request.mode), ['queue', 'steer', 'queue']);
  assert.equal(f.lines.length, 0);
  assert.equal(f.frames.length, 3);
  for (const frame of f.frames) {
    assert.equal(frame.request.type, 'client-request');
    assert.equal(frame.response.type, 'server-response');
    assert.equal(frame.response.rpcId, frame.request.rpcId);
  }
});

integration('actual Gateway dispatches the owner screen once and denies a guest who can send ordinary prompts', async t => {
  const f = await fixture(t);
  assert.equal((await f.call(ordinary(), f.guest)).ok, true);
  const guest = await f.call({ ...screen(), wirePrincipal: { kind: 'owner' } }, f.guest);
  assert.equal(guest.ok, false); assert.equal(guest.error.code, 'remote-access/denied');
  assert.equal(guest.error.details.reason, 'owner-required');
  assert.equal(f.lines.length, 0);
  const accepted = await f.call(screen());
  assert.deepEqual(accepted, { ok: true, value: { accepted: true } });
  assert.equal(f.lines.length, 1);
  const { kind, ...line } = screen();
  assert.deepEqual(f.lines[0].line, line);
  assert.equal(f.lines[0].current(), true);
  assert.deepEqual(await f.call({ ...ordinary(), ...screen() }), { ok: true, value: { accepted: true } });
  assert.equal(f.lines.length, 2);
  assert.deepEqual(f.lines[1].line, line, 'ordinary codec removes unused fields from the selected screen branch');
  assert.equal(f.prompts.length, 1, 'screen request did not reach ordinary command admission');
  assert.equal(f.frames.length, 4, 'each client call emitted one RPC, with no retry');
});

integration('actual Gateway rejects the pristine screen wire before any command or writer dispatch', async t => {
  const f = await fixture(t, { at: origin });
  const result = await f.call(screen());
  assert.equal(result.ok, false); assert.equal(result.error.code, 'gateway/input-invalid');
  assert.equal(f.prompts.length, 0); assert.equal(f.lines.length, 0);
});

integration('actual Connection reports unavailable screen service without ordinary prompt fallback', async t => {
  const f = await fixture(t, { screenAvailable: false });
  const result = await f.call(screen());
  assert.equal(result.ok, false); assert.equal(result.error.code, 'gateway/service-unavailable');
  assert.equal(f.prompts.length, 0); assert.equal(f.lines.length, 0); assert.equal(f.frames.length, 1);
});

integration('actual Connection preserves dropped and invalid screen errors, with one writer dispatch and no user fallback', async t => {
  const f = await fixture(t);
  f.setBehavior(async () => ({ status: 'dropped' }));
  const dropped = await f.call(screen());
  assert.equal(dropped.ok, false); assert.equal(dropped.error.code, 'companion/screen-line-dropped');
  assert.equal(f.lines.length, 1); assert.equal(f.frames.length, 1); assert.equal(f.prompts.length, 0);
  f.setBehavior(async () => { throw Object.assign(new Error('synthetic writer shape rejection'), { code: 'companion/invalid-request', status: 400 }); });
  const invalid = await f.call(screen());
  assert.equal(invalid.ok, false); assert.equal(invalid.error.code, 'companion/invalid-request');
  assert.deepEqual(invalid.error.details, { status: 400 });
  assert.equal(f.lines.length, 2); assert.equal(f.frames.length, 2); assert.equal(f.prompts.length, 0);
});

const gate = () => { let resolve; const promise = new Promise(done => { resolve = done; }); return { promise, resolve }; };

integration('actual caller abort reaches pending screen predicate and cannot acknowledge or fall back', async t => {
  const f = await fixture(t), entered = gate(), release = gate(), controller = new AbortController();
  let before, after;
  f.setBehavior(async (_line, current) => {
    before = current(); entered.resolve(); await release.promise; after = current();
    return { status: after ? 'queued' : 'dropped' };
  });
  const pending = f.call(screen(), f.owner, controller.signal);
  const rejected = assert.rejects(pending, /synthetic caller cancellation/);
  await entered.promise;
  controller.abort(new Error('synthetic caller cancellation')); release.resolve();
  await rejected;
  assert.equal(before, true); assert.equal(after, false);
  assert.equal(f.lines.length, 1); assert.equal(f.frames.length, 1); assert.equal(f.prompts.length, 0);
  assert.equal(f.frames[0].response.result.ok, false);
});

integration('actual Peer disposal reaches pending screen predicate and refuses its later RPC', async t => {
  const f = await fixture(t), entered = gate(), release = gate();
  let before, after;
  f.setBehavior(async (_line, current) => {
    before = current(); entered.resolve(); await release.promise; after = current();
    return { status: after ? 'queued' : 'dropped' };
  });
  const pending = f.call(screen());
  await entered.promise; await f.owner.dispose(); release.resolve();
  const cancelled = await pending;
  assert.equal(cancelled.ok, false);
  assert.equal(before, true); assert.equal(after, false);
  const later = await f.call(screen());
  assert.equal(later.ok, false); assert.equal(later.error.code, 'gateway/peer-disposed');
  assert.equal(f.lines.length, 1); assert.equal(f.frames.length, 2); assert.equal(f.prompts.length, 0);
});
