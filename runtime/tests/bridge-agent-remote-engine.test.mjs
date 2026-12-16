// Actual installed 0.3 Cordis, Registry, Gateway, Connection codec and Peer.
// The agent hub is an explicit sink; no real Agent CLI or external Remote
// Host allowlist is exercised. Run with DSH_PREFIX pointing at the runtime.
import assert from 'node:assert/strict';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';
import { AGENT_REMOTE_METADATA, mountAgentHost } from '../bridge/dsh-go-bridge/lib/agents/remote.js';
import { hubSink, tick } from './agent-remote-fixture.mjs';

const prefix = process.env.DSH_PREFIX;
const integration = (name, run) => test(name, {
  skip: !prefix && 'requires the installed 0.3 runtime at DSH_PREFIX', timeout: 15000, concurrency: false,
}, run);

async function fixture(t) {
  const home = await mkdtemp(join(tmpdir(), 'agent-remote-engine-'));
  const base = join(prefix, 'node_modules/@deepseek-ai');
  const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')));
  const previous = process.env.DSH_HOME;
  process.env.DSH_HOME = home;
  const profile = join(home, 'main.json');
  await writeFile(profile, JSON.stringify(['dsh-typert-registry', 'dsh-api-remote-access', 'dsh-client-connection', 'dsh-api-gateway']
    .map(name => ({ id: name, name: pathToFileURL(join(base, name, 'lib/index.js')).href }))));
  let ctx;
  const clients = new Map();
  t.after(async () => {
    try { for (const client of clients.values()) await client.fiber.dispose(); await ctx?.fiber.dispose(); }
    finally { if (previous === undefined) delete process.env.DSH_HOME; else process.env.DSH_HOME = previous; await rm(home, { recursive: true, force: true }); }
  });
  const { boot } = await load('dsh-app-boot');
  ctx = await boot('dsh', profile, [], host => host.provide('profileContext', {
    dir: home, installAnchor: join(base, 'dsh-api-gateway/package.json'),
  }));
  const hub = hubSink();
  mountAgentHost(ctx, { hub });
  const registry = ctx.get('typert');
  const deadline = Date.now() + 2000;
  while (!registry.local.get('agentBackends/call')) {
    if (Date.now() >= deadline) throw new Error('agent Remote endpoints did not register');
    await tick();
  }
  // This grant admits the synthetic guest at the generic Gateway. The agent
  // service must still require the real invocation peer to be an owner.
  ctx.get('remoteAccess').registerPolicy('synthetic-guest', { bindings: () => [{
    resource: { kind: 'global' }, role: { name: 'agent-fixture', resource: 'global', actions: ['agentBackends/call', 'agentBackends/watch', 'agentBackends/image'] },
  }] });
  const { Peer } = await load('dsh-client-connection');
  const owner = new Peer(ctx, { principal: { kind: 'owner' } });
  const guest = new Peer(ctx, { principal: { kind: 'synthetic-guest' } });
  const gateway = ctx.get('typertGateway');
  const shared = ctx.get('connection').createSharedFetchHandler('/api');
  const { Context } = await load('cordis');
  const { installConnection } = await import(pathToFileURL(join(base, 'dsh-client-connection/lib/client.node.js')));
  const frames = [];
  function clientFor(peer) {
    if (clients.has(peer)) return clients.get(peer);
    const client = new Context();
    installConnection(client, { interactions: 'none', transport: { fetch: async (input, init) => {
      const frame = { request: JSON.parse(init.body) };
      frames.push(frame);
      const response = await shared.fetch(new Request(new URL(input, 'http://127.0.0.1/'), init), peer);
      frame.response = await response.clone().json();
      return response;
    } } });
    clients.set(peer, client);
    return client;
  }
  return { ctx, registry, hub, owner, guest, frames,
    call(request, peer = owner) {
      return clientFor(peer).get('connection').rpc.call('/api', 'agentBackends/call', { args: { request } }, new AbortController().signal);
    },
    image(request, peer = owner) {
      return clientFor(peer).get('connection').rpc.call('/api', 'agentBackends/image', { args: { request } }, new AbortController().signal);
    },
    watch(key, peer = owner, signal = new AbortController().signal) {
      return gateway.stream({ namespace: 'agentBackends', method: 'watch', args: { request: { key } }, peer, signal });
    },
  };
}

integration('actual Registry/Cordis/Connection routes an owner through src-json and keeps the guest out', async t => {
  const f = await fixture(t);
  const open = { op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/work' } };
  const denied = await f.call({ ...open, principal: { kind: 'owner' } }, f.guest);
  assert.equal(denied.ok, true);
  assert.equal(denied.value.error.code, 'owner-required');
  assert.equal(f.hub.starts.length, 0);
  const accepted = await f.call(open);
  assert.equal(accepted.value.result.key, 'codex/s1');
  assert.equal(f.hub.starts.length, 1);
  assert.equal(f.hub.observers('codex/s1'), 0);
  assert.equal((await f.call({ op: 'list' }, f.guest)).value.error.code, 'owner-required');
  assert.equal((await f.call({ op: 'list' })).value.result.live.length, 1);
  f.hub.image = () => ({ async read() { return Uint8Array.of(2, 4, 6); } });
  assert.deepEqual(await f.image({ key: 'codex/s1', id: 'image' }), { ok: true, value: { base64: 'AgQG' } });
  assert.equal((await f.image({ key: 'codex/s1', id: 'image' }, f.guest)).error.code, 'owner-required');
  for (const frame of f.frames) {
    assert.equal(frame.request.type, 'client-request');
    assert.equal(frame.response.type, 'server-response');
    assert.equal(frame.response.rpcId, frame.request.rpcId);
  }
});

integration('actual Gateway stream abort and Peer disposal detach without closing the agent', async t => {
  const f = await fixture(t);
  const opened = await f.call({ op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/work' } });
  const key = opened.value.result.key;
  await assert.rejects(f.watch(key, f.guest), { code: 'owner-required' });
  for (const cause of ['caller', 'peer']) {
    const abort = new AbortController();
    const iterator = (await f.watch(key, f.owner, abort.signal))[Symbol.asyncIterator]();
    assert.equal((await iterator.next()).value.op, 'attached');
    const pending = iterator.next();
    const rejected = assert.rejects(pending, { code: 'gateway/cancelled' });
    if (cause === 'caller') abort.abort(); else await f.owner.dispose();
    await rejected;
    assert.equal(f.hub.observers(key), 0);
    assert.equal(f.hub.liveSessions().length, 1);
    assert.deepEqual(f.hub.closes, []);
  }
});

integration('actual Registry rejects duplicate endpoint ownership and withdraws bridge metadata on disposal', async t => {
  const f = await fixture(t);
  assert.throws(() => f.registry.register({ ...AGENT_REMOTE_METADATA, package: 'duplicate-agent-fixture',
    invocations: AGENT_REMOTE_METADATA.invocations.map(descriptor => ({ ...descriptor, id: `duplicate#${descriptor.method}` })),
  }), /endpoint "agentBackends\/call" is already registered/);
  await f.ctx.fiber.dispose();
  assert.equal(f.registry.local.get('agentBackends/call'), undefined);
  assert.equal(f.registry.local.get('agentBackends/watch'), undefined);
  assert.equal(f.registry.local.get('agentBackends/image'), undefined);
  assert.equal(f.hub.disposed, 1);
});
