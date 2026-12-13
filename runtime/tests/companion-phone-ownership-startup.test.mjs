import assert from 'node:assert/strict';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import * as bridge from '../bridge/dsh-go-bridge/lib/index.js';
import { createFixture, loadEngine } from './fixtures/companion-recall-engine.mjs';

test('bridge phone ownership follows the actual projection service lifecycle', {
  skip: !process.env.DSH_PREFIX && 'DSH_PREFIX must name the patched runtime', timeout: 30000,
}, async () => {
  const engine = await loadEngine();
  const home = await mkdtemp(join(tmpdir(), 'dsh-go-phone-startup-'));
  const previousHome = process.env.DSH_HOME;
  process.env.DSH_HOME = home;
  const ctx = new engine.cordis.Context();
  const routes = new Set();
  const handles = [];
  let server, mounted, projections, resumedFixture;
  try {
    ctx.provide('profileContext', { dir: home, installAnchor: join(engine.base, 'dsh-session/package.json') });
    // Explicit ports: owner authentication, HTTP route registration, preset
    // lookup and the Agent facade. Cordis, bridge apply, Session, projection,
    // HTTP handlers and the JSONL writer are the installed implementations.
    ctx.provide('connection', {
      requestRejection: () => undefined,
      admit: () => ({ peer: { principal: { kind: 'owner' } } }),
    });
    ctx.provide('webServer', {
      tapIndex: () => () => {}, registerUpgrade: () => () => {},
      register(route) { routes.add(route); return () => routes.delete(route); },
    });
    await ctx.plugin((await engine.load('dsh-session-data-persisted')).default);
    await ctx.plugin(engine.session.SessionStore);
    await ctx.plugin(await engine.load('dsh-session-persistence-jsonl'), {
      root: join(home, 'sessions'), compression: 'none', listConcurrency: 1,
    });
    const agents = new Map();
    const addAgent = async id => {
      const data = await ctx.sessionData.create(id);
      handles.push(data);
      const session = ctx.sessions.prepare(data, { mode: 'create' });
      await data.flush();
      const detach = ctx.sessions.enter(session);
      ctx.effect(() => detach);
      ctx.sessions.announce(session);
      session.append('agent-preset/selected', { agentPreset: 'dsh-go-companion-full' });
      const agent = { id: session.id, session,
        ctx: { get: name => name === 'llm' ? { dshGoPhoneMemory: true } : undefined } };
      agents.set(agent.id, agent);
      return agent;
    };
    const agent = await addAgent('PHONE_STARTUP_SERVICE_ORDER');
    const session = agent.session;
    ctx.provide('agents', agents);
    ctx.provide('agentPresets', { presetForSession: () => 'dsh-go-companion-full' });
    ctx.provide('sessionController', { resolveAgent: async id => ({ agent: agents.get(id) }) });
    const startBridge = () => ctx.plugin({ name: 'phone-startup-bridge', apply(host) {
      assert.equal(bridge.apply(host, { persist: false, guardRoutes: false }), undefined,
        'optional phone support must preserve the bridge synchronous apply contract');
    } });
    const ownershipReady = () => new Promise(resolve => {
      ctx.inject(['dshGoCompanionPhoneOwnership'], serviceCtx => resolve(serviceCtx.get('dshGoCompanionPhoneOwnership')));
    });
    mounted = startBridge();
    await mounted;
    server = createServer((req, res) => {
      const path = new URL(req.url, 'http://local').pathname;
      const route = [...routes].find(route => route.kind === 'exact' ? route.path === path : path.startsWith(route.path));
      if (route) void route.handler(req, res);
      else { res.writeHead(404); res.end(); }
    });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    const root = `http://127.0.0.1:${server.address().port}/dsh-go/v1`;
    const info = async (target = agent) => {
      const response = await fetch(`${root}/companion/prompt-context?sessionId=${target.id}`);
      assert.equal(response.status, 200);
      return response.json();
    };
    const binding = { sessionId: agent.id, archiveId: 'phone-startup-archive', controlRevision: 2, historyAfterSeq: 3 };
    const post = async (endpoint, body) => {
      const response = await fetch(`${root}/companion/${endpoint}`, {
        method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body),
      });
      return { status: response.status, body: await response.json() };
    };
    const bind = (value = binding) => post('phone-memory/bind', value);
    const block = JSON.stringify({ type: 'companion_memory', version: 3, scope: 'real',
      items: [{ id: 'startup-card', kind: 'episode', layer: 'card', collection: 'our_story', text: 'RAM_PHONE_MEMORY' }] });
    const prepare = async (requestId, target = agent, phone = binding) => post('prompt-context', {
      v: 1, instanceId: (await info(target)).instanceId, sessionId: target.id, requestId, events: [],
      phoneMemory: { archiveId: phone.archiveId, controlRevision: phone.controlRevision,
        historyAfterSeq: phone.historyAfterSeq, block },
    });

    // The optional projection has not mounted: phone memory still uses RAM.
    assert.equal((await fetch(`${root}/capabilities`)).status, 200);
    assert.equal((await info()).phoneMemory, true);
    assert.deepEqual(await bind(), { status: 200, body: binding });
    assert.equal((await prepare('before-projection')).status, 200);
    assert.equal(session.snapshotEvents().filter(event => event.type === 'plugin:dsh-go/companion-phone-ownership').length, 0);
    // Older Hosts without an install anchor also retain the same RAM path.
    const profile = ctx.get('profileContext'), installAnchor = profile.installAnchor;
    delete profile.installAnchor;
    const unsupportedReady = ownershipReady();
    projections = ctx.plugin((await engine.load('dsh-session-projection')).SessionProjectionRegistry);
    await projections;
    assert.equal((await unsupportedReady).supported, false);
    assert.equal((await info()).phoneMemory, true);
    assert.equal((await prepare('unsupported-persistence')).status, 200);
    assert.equal(session.snapshotEvents().filter(event => event.type === 'plugin:dsh-go/companion-phone-ownership').length, 0);
    await projections.dispose(); projections = undefined;
    profile.installAnchor = installAnchor;
    const ready = ownershipReady();
    projections = ctx.plugin((await engine.load('dsh-session-projection')).SessionProjectionRegistry);
    await projections;
    assert.equal((await ready).supported, true);
    assert.equal((await info()).phoneMemory, true);
    assert.deepEqual(await bind(), { status: 200, body: binding });
    assert.equal(session.snapshotEvents().filter(event => event.type === 'plugin:dsh-go/companion-phone-ownership').length, 1);
    assert.equal((await prepare('after-projection')).status, 200);
    assert.equal(session.snapshotEvents().filter(event => event.type === 'plugin:dsh-go/companion-phone-ownership').length, 1,
      'the clean RAM owner is backfilled once, not written again by prepare');
    assert.equal(await ctx.sessions.flush(session), true);

    const late = await addAgent('PHONE_CREATED_AFTER_PROJECTION');
    const lateBinding = { ...binding, sessionId: late.id };
    assert.deepEqual(await bind(lateBinding), { status: 200, body: lateBinding });
    assert.equal((await prepare('late-binding-ready', late, lateBinding)).status, 200);
    assert.equal(late.session.snapshotEvents().filter(event => event.type === 'plugin:dsh-go/companion-phone-ownership').length, 1);

    // Removing the dependency removes its adapter, without disabling the
    // bridge. Restart it while absent, then restore the same recorded Session.
    await projections.dispose();
    projections = undefined;
    assert.equal(ctx.get('dshGoCompanionPhoneOwnership'), undefined);
    assert.equal((await fetch(`${root}/capabilities`)).status, 200);
    assert.equal((await info()).phoneMemory, true);
    assert.equal((await prepare('projection-unloaded')).status, 200);
    await mounted.dispose();
    mounted = startBridge();
    await mounted;
    const beforeRestore = await info();
    assert.equal(beforeRestore.memoryMode, 'query');
    const context = ctx.get('dshGoCompanionContext');
    const oldQuery = context.captureMemory(agent);
    assert.equal(oldQuery.allowed, true);
    const restoredReady = ownershipReady();
    projections = ctx.plugin((await engine.load('dsh-session-projection')).SessionProjectionRegistry);
    await projections;
    assert.equal((await restoredReady).supported, true);
    // A query captured before the projection appeared must discover the
    // same Session's ownership before it can accept recalled query text.
    assert.throws(() => context.prepare(agent, {
      v: 1, instanceId: beforeRestore.instanceId, sessionId: agent.id,
      requestId: 'query-before-phone-restoration', events: [], query: 'old host query',
    }, [{ text: 'MUST_NOT_ENTER_PHONE_LEASE' }], undefined, oldQuery),
    error => error.code === 'companion/memory-mode-conflict');
    const restored = await info();
    assert.equal(restored.phoneMemory, true);
    assert.equal(restored.memoryMode, 'phone');
    assert.equal(ctx.get('dshGoCompanionContext').captureMemory(agent).allowed, false);
    assert.deepEqual(await bind(), { status: 200, body: binding });
    assert.equal(session.snapshotEvents().filter(event => event.type === 'plugin:dsh-go/companion-phone-ownership').length, 1);

    // The binding created after late mount is durable across a new engine
    // Context, using the actual JSONL open/resume path rather than a seed.
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
    server = undefined;
    await mounted.dispose(); mounted = undefined;
    for (const handle of handles.splice(0)) await handle.close();
    await ctx.fiber.dispose();
    resumedFixture = await createFixture({ withRecall: false, home, keepHome: true });
    await resumedFixture.ctx.plugin(await engine.load('dsh-session-persistence-jsonl'), {
      root: join(home, 'sessions'), compression: 'none', listConcurrency: 1,
    });
    const { agent: resumed } = await resumedFixture.ctx.agents.resume({ resumeSessionId: late.id,
      agentOptions: resumedFixture.route,
      setup: async agentCtx => { await resumedFixture.ctx.agentPresets.mount(agentCtx, 'dsh-go-companion-full'); },
    });
    assert.notEqual(resumed.session, late.session);
    assert.equal(resumed.id, late.id);
    const restoredLate = resumedFixture.promptContext.info(resumed);
    assert.equal(restoredLate.phoneMemory, true);
    assert.equal(restoredLate.memoryMode, 'phone');
    assert.deepEqual(resumedFixture.promptContext.bindPhone(resumed, lateBinding), lateBinding);
    assert.equal(resumed.session.snapshotEvents().filter(event => event.type === 'plugin:dsh-go/companion-phone-ownership').length, 1);
  } finally {
    if (server) {
      server.closeAllConnections();
      await new Promise(resolve => server.close(resolve));
    }
    await resumedFixture?.dispose();
    await mounted?.dispose();
    for (const handle of handles) await handle.close();
    await ctx.fiber.dispose();
    if (previousHome === undefined) delete process.env.DSH_HOME;
    else process.env.DSH_HOME = previousHome;
    await rm(home, { recursive: true, force: true });
  }
});
