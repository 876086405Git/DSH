import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { writeFile, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { join } from 'node:path';
import test from 'node:test';
import { createCompanionRoutes } from '../bridge/dsh-go-bridge/lib/companion/routes.js';
import { createCompanionScreenLines } from '../bridge/dsh-go-bridge/lib/companion/screen-lines.js';
import { createFixture, assertNoRealNetwork } from './fixtures/companion-recall-engine.mjs';

const fullPreset = 'dsh-go-companion-full';
const screenEvents = session => session.snapshotEvents().filter(event =>
  event.type === 'assistant/message' && event.data.message.id.startsWith('screen:'));

async function persistence(f) {
  await f.ctx.plugin(await f.engine.load('dsh-session-persistence-jsonl'), {
    root: join(f.home, 'sessions'), compression: 'none', listConcurrency: 1,
  }).await();
}

async function phoneHttp(f, httpFetch) {
  // Owner admission and an already displayed screen line are explicit ports.
  // Route validation, actual Agent resolution, Session and JSONL remain real.
  f.ctx.provide('connection', { admit: () => ({ peer: { principal: { kind: 'owner' } } }) });
  const screen = createCompanionScreenLines({ ctx: f.ctx });
  f.ctx.provide('dshGoCompanionScreenLines', screen);
  const routes = createCompanionRoutes({ ctx: f.ctx, promptContext: f.promptContext, store: f.store,
    send(res, status, body) {
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(JSON.stringify(body));
    },
  });
  const server = createServer((req, res) => {
    void routes.handle(req, res, new URL(req.url, 'http://local').pathname);
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const root = `http://127.0.0.1:${server.address().port}/dsh-go/v1/companion`;
  let closed = false;
  return {
    async post(endpoint, body) {
      const response = await httpFetch(`${root}/${endpoint}`, {
        method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body),
      });
      return { status: response.status, body: await response.json() };
    },
    async info(sessionId) {
      const response = await httpFetch(`${root}/prompt-context?sessionId=${encodeURIComponent(sessionId)}`);
      return { status: response.status, body: await response.json() };
    },
    async close() {
      if (closed) return;
      closed = true;
      await routes.dispose();
      screen.dispose();
      server.closeAllConnections();
      await new Promise(resolve => server.close(resolve));
    },
  };
}

test('a phone-bound room keeps pre-user screen history after a complete engine context restart', {
  skip: !process.env.DSH_PREFIX && 'DSH_PREFIX must name the patched runtime', timeout: 30000,
}, async t => {
  const httpFetch = globalThis.fetch;
  const evidence = { phase: 'starting', pid: process.pid, runtimePrefix: process.env.DSH_PREFIX };
  let first, second, firstHttp, secondHttp, home;
  try {
    first = await createFixture({ withRecall: false, home: process.env.S24_HOME, keepHome: true });
    home = first.home;
    await persistence(first);
    const { agent } = await first.createAgent('S24_BOUND_BEFORE_ENGINE_RESTART');
    const oldSession = agent.session;
    firstHttp = await phoneHttp(first, httpFetch);
    const phone = { archiveId: 's24-phone-archive', controlRevision: 4, historyAfterSeq: 7 };
    const binding = { sessionId: agent.id, ...phone };
    const bound = await firstHttp.post('phone-memory/bind', binding);
    assert.deepEqual(bound, { status: 200, body: binding });
    const oldCapability = await firstHttp.info(agent.id);
    assert.equal(oldCapability.status, 200);
    assert.equal(oldCapability.body.memoryMode, 'phone');
    const item = { sessionId: agent.id, id: `screen:${agent.id}:${randomUUID()}`,
      text: 'S24_RESTART_SCREEN：新房间里一起看到的结尾真意外。',
      saidAtUtc: Date.UTC(2026, 11, 2, 3),
      source: { provider: 'screen-provider', model: 'screen-model' } };
    const appended = await firstHttp.post('screen-lines', item);
    assert.equal(appended.status, 200);
    assert.equal(appended.body.status, 'appended');
    assert.equal(await first.ctx.sessions.flush(oldSession), true);
    assert.equal(first.requests.length, 0);
    assert.equal(oldSession.snapshotEvents().some(event => event.type === 'user/message'), false);
    const [originalScreen] = screenEvents(oldSession);
    assert.equal(originalScreen.data.message.id, item.id);
    evidence.first = { instanceId: oldCapability.body.instanceId, memoryMode: oldCapability.body.memoryMode,
      sessionId: agent.id, seq: oldSession.seq, screenId: item.id, screenSeq: originalScreen.seq,
      screenText: item.text, saidAtUtc: item.saidAtUtc, providerRequests: first.requests.length,
      bind: bound, append: appended, flushed: true };
    assertNoRealNetwork(first);
    await firstHttp.close();
    await first.dispose();
    evidence.phase = 'first-context-disposed';

    // Fresh engine services and bridge Maps; only the actual JSONL home is shared.
    // Do not reconstruct a Session by feeding the old object or a manual seed.
    second = await createFixture({ withRecall: false, home, keepHome: true });
    assert.notEqual(second.ctx, first.ctx);
    assert.notEqual(second.promptContext, first.promptContext);
    await persistence(second);
    const { agent: resumed } = await second.ctx.agents.resume({ resumeSessionId: agent.id,
      agentOptions: second.route,
      setup: async agentCtx => { await second.ctx.agentPresets.mount(agentCtx, fullPreset); },
    });
    assert.notEqual(resumed, agent);
    assert.notEqual(resumed.session, oldSession);
    assert.equal(resumed.id, agent.id);
    assert.equal(resumed.session.header.isSeeded, false);
    assert.equal(resumed.session.header.parentSession, undefined);
    assert.equal(resumed.session.inheritedEventCount, 0);
    const restoredScreens = screenEvents(resumed.session);
    assert.equal(restoredScreens.length, 1);
    assert.deepEqual(restoredScreens[0], originalScreen);
    assert.equal(resumed.session.snapshotEvents().some(event => event.type === 'user/message'), false);
    secondHttp = await phoneHttp(second, httpFetch);
    const capability = await secondHttp.info(resumed.id);
    assert.equal(capability.status, 200);
    assert.notEqual(capability.body.instanceId, oldCapability.body.instanceId);
    const requestId = 's24-first-human-after-engine-restart';
    const prepared = await secondHttp.post('prompt-context', {
      v: 1, instanceId: capability.body.instanceId, sessionId: resumed.id, requestId, events: [],
      phoneMemory: { ...phone,
        block: JSON.stringify({ type: 'companion_memory', version: 3, scope: 'real', items: [] }) },
    });
    evidence.phase = 'prepared-after-real-jsonl-resume';
    evidence.second = { instanceId: capability.body.instanceId, memoryMode: capability.body.memoryMode,
      sessionId: resumed.id, differentContext: second.ctx !== first.ctx, differentAgent: resumed !== agent,
      differentSession: resumed.session !== oldSession, seq: resumed.session.seq,
      inheritedEventCount: resumed.session.inheritedEventCount, header: resumed.session.header,
      events: resumed.session.snapshotEvents().map(event => ({ seq: event.seq, type: event.type })),
      restoredScreen: restoredScreens[0], providerRequests: second.requests.length, prepared };
    t.diagnostic(JSON.stringify(evidence));
    assert.equal(prepared.status, 200,
      `phone ownership must survive engine restart; screen remains in S1 but prepare returned ${prepared.status} ${prepared.body.error?.code}`);

    const human = 'S24_FIRST_HUMAN：我也没想到是这个结尾。';
    resumed.followup(second.engine.llm.createUserMessage({ source: { kind: 'user', rpcId: requestId },
      content: [{ type: 'text', text: human }] }));
    await resumed.whenIdle();
    assert.equal(second.requests.length, 1);
    assert.equal(second.requests[0].sessionId, resumed.id);
    assert(JSON.stringify(second.requests[0].body.messages).includes(item.text));
    assert(JSON.stringify(second.requests[0].body.messages).includes(human));
    evidence.phase = 'same-session-first-user-sent';
    evidence.providerRequest = { sessionId: second.requests[0].sessionId, body: second.requests[0].body };
    assertNoRealNetwork(second);
  } finally {
    try {
      if (process.env.S24_EVIDENCE) await writeFile(process.env.S24_EVIDENCE, `${JSON.stringify(evidence, null, 2)}\n`);
    } finally {
      await secondHttp?.close();
      await second?.dispose();
      await firstHttp?.close();
      await first?.dispose();
      if (home && !process.env.S24_HOME) await rm(home, { recursive: true, force: true });
    }
  }
});

test('ordinary phone prepare tolerates persistence failure but still rejects a retired generation', {
  skip: !process.env.DSH_PREFIX && 'DSH_PREFIX must name the patched runtime', timeout: 30000,
}, async () => {
  const httpFetch = globalThis.fetch;
  const f = await createFixture({ withRecall: false });
  const flush = f.ctx.sessions.flush;
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  const warnings = [];
  const stopLogs = f.ctx.logger.exporter({ export(message) {
    if (message.type === 'warn') warnings.push(message.args.join(' '));
  } });
  let http, held;
  try {
    await persistence(f);
    const { agent } = await f.createAgent('PHONE_PREPARE_FLUSH_FAILURE');
    http = await phoneHttp(f, httpFetch);
    const phone = { archiveId: 'phone-optional-flush', controlRevision: 4, historyAfterSeq: 7 };
    const block = JSON.stringify({ type: 'companion_memory', version: 3, scope: 'real',
      items: [{ id: 'flush-card', kind: 'episode', layer: 'card', collection: 'our_story',
        text: 'S24B_PHONE_CARD_WITH_FAILED_FLUSH' }] });
    const prepare = (target, requestId) => http.post('prompt-context', {
      v: 1, instanceId: f.promptContext.info(target).instanceId, sessionId: target.id, requestId, events: [],
      phoneMemory: { ...phone, block },
    });
    // The only failure port is the persistence boundary. Session, ownership
    // projection, HTTP preparation and the later provider request remain real.
    f.ctx.sessions.flush = async () => { throw new Error('S24B_FLUSH_REJECTED'); };
    const prepared = await prepare(agent, 'phone-prepare-despite-flush');
    assert.equal(prepared.status, 200);
    assert.equal(prepared.body.memoryMode, 'phone');
    assert.equal(warnings.filter(line => line.includes('S24B_FLUSH_REJECTED')).length, 1);
    const { agent: failedBind } = await f.createAgent('PHONE_BIND_FLUSH_FAILURE');
    const rejected = await http.post('phone-memory/bind', { sessionId: failedBind.id,
      archiveId: 'phone-bind-flush-failure', controlRevision: 0, historyAfterSeq: 0 });
    assert.equal(rejected.status, 500, 'the explicit bind route may report the injected persistence error');
    f.ctx.sessions.flush = flush;
    agent.followup(f.engine.llm.createUserMessage({ source: { kind: 'user', rpcId: 'phone-prepare-despite-flush' },
      content: [{ type: 'text', text: 'S24B_REAL_USER_AFTER_FLUSH_FAILURE' }] }));
    await agent.whenIdle();
    assert.equal(f.requests.length, 1);
    assert.equal(f.requests[0].sessionId, agent.id);
    assert(JSON.stringify(f.requests[0].body).includes('S24B_PHONE_CARD_WITH_FAILED_FLUSH'));

    const { agent: newer } = await f.createAgent('PHONE_HIGHER_CONTROL_DURING_FLUSH');
    f.ctx.sessions.flush = async session => {
      if (session !== agent.session) return flush.call(f.ctx.sessions, session);
      entered.resolve();
      await release.promise;
      throw new Error('S24B_HELD_FLUSH_REJECTED');
    };
    held = prepare(agent, 'phone-retired-during-flush');
    const boundary = await Promise.race([
      entered.promise.then(() => ({ entered: true })),
      held.then(response => ({ entered: false, response })),
    ]);
    assert.equal(boundary.entered, true, `prepare ended before the held flush: ${JSON.stringify(boundary.response)}`);
    const advanced = await http.post('phone-memory/bind', { sessionId: newer.id, ...phone, controlRevision: 5 });
    assert.equal(advanced.status, 200);
    release.resolve();
    const stale = await held;
    assert.equal(stale.status, 409);
    assert.equal(stale.body.error.code, 'companion/memory-context-stale',
      'a rejected persistence await must still check the same Agent phone generation');
    assert.equal(warnings.filter(line => line.includes('S24B_HELD_FLUSH_REJECTED')).length, 1);
    assert.equal(f.requests.length, 1, 'the stale preparation did not send a second user request');
    assertNoRealNetwork(f);
  } finally {
    release.resolve();
    f.ctx.sessions.flush = flush;
    await held;
    stopLogs();
    await http?.close();
    await f.dispose();
  }
});

test('model restoration retries on the same empty phone-bound Session after its provider becomes available', {
  skip: !process.env.DSH_PREFIX && 'DSH_PREFIX must name the patched runtime', timeout: 15000,
}, async t => {
  const httpFetch = globalThis.fetch;
  const f = await createFixture({ withRecall: false });
  t.after(() => f.dispose());
  await persistence(f);
  const { agent } = await f.createAgent('S24C_PARTIAL_CREATE');
  const session = agent.session;
  const http = await phoneHttp(f, httpFetch);
  t.after(() => http.close());
  const model = { provider: 's24c-later-provider', model: f.route.model, reasoningEffort: 'off' };
  const restore = selection => http.post('restore-model', { sessionId: agent.id, model: selection });
  const unavailable = await restore(model);
  assert.equal(unavailable.status, 409);
  assert.equal(unavailable.body.error.code, 'companion/model-unavailable');

  // App partial-create keeps this empty room, then binds it before retrying
  // its original model. The provider really is absent until registered here.
  const binding = { sessionId: agent.id, archiveId: 'S24C_PHONE', controlRevision: 0, historyAfterSeq: 0 };
  assert.deepEqual(await http.post('phone-memory/bind', binding), { status: 200, body: binding });
  const ownership = session.snapshotEvents().filter(event => event.type === 'plugin:dsh-go/companion-phone-ownership');
  assert.equal(ownership.length, 1);
  assert.deepEqual(f.engine.session.pluginRecordOf(ownership[0]).data, { v: 1, ...binding });
  assert.equal(f.requests.length, 0);
  f.ctx.llm.registerAdapter([model.provider], f.provider);
  assert.deepEqual(await restore(model), { status: 200, body: { sessionId: agent.id, model } });
  assert.equal(f.ctx.agents.get(agent.id), agent);
  assert.equal(agent.session, session);
  assert.deepEqual(agent.model.current(), model);
  assert.equal(f.requests.length, 0, 'restoring configuration does not send a model request');

  // The ownership exception grants no right to overwrite another selection
  // or to restore into a room after ordinary conversation has begun.
  const changed = { provider: f.route.provider, model: f.route.model, reasoningEffort: 'off' };
  agent.model.select(changed);
  assert.equal((await restore(model)).body.error.code, 'companion/selection-changed');
  agent.followup(f.input('S24C_REAL_HISTORY'));
  await agent.whenIdle();
  assert.equal(f.requests.length, 1);
  assert.equal((await restore(changed)).body.error.code, 'companion/model-restore-unavailable');
  assertNoRealNetwork(f);
});

test('explicit phone bind reports an append failure while ordinary preparation keeps its RAM owner', {
  skip: !process.env.DSH_PREFIX && 'DSH_PREFIX must name the patched runtime', timeout: 15000,
}, async () => {
  const httpFetch = globalThis.fetch;
  const f = await createFixture({ withRecall: false });
  const append = f.phoneOwnership.bind;
  let http;
  try {
    await persistence(f);
    assert.equal(f.phoneOwnership.supported, true);
    const { agent } = await f.createAgent('S24C_BIND_APPEND_FAILURE');
    http = await phoneHttp(f, httpFetch);
    const phone = { archiveId: 'S24C_APPEND_FAILURE', controlRevision: 0, historyAfterSeq: 0 };
    const binding = target => ({ sessionId: target.id, ...phone });
    const prepare = (target, requestId) => http.post('prompt-context', {
      v: 1, instanceId: f.promptContext.info(target).instanceId, sessionId: target.id, requestId, events: [],
      phoneMemory: { ...phone, block: '{"type":"companion_memory","version":3,"scope":"real","items":[]}' },
    });
    const proofs = target => target.session.snapshotEvents().filter(event => event.type === 'plugin:dsh-go/companion-phone-ownership');
    // Only the adapter append boundary fails, before writing a record; the
    // actual Session, projection, HTTP route and successful flush stay real.
    f.phoneOwnership.bind = () => { throw new Error('S24C_APPEND_REJECTED'); };
    assert.equal((await http.post('phone-memory/bind', binding(agent))).status, 500);
    assert.equal((await http.info(agent.id)).body.memoryMode, 'phone');
    assert.equal(proofs(agent).length, 0);
    assert.equal(await f.ctx.sessions.flush(agent.session), true);
    assert.equal((await prepare(agent, 'ordinary-after-append-failure')).status, 200);
    assert.equal(proofs(agent).length, 0);
    f.phoneOwnership.bind = append;
    assert.equal((await http.post('phone-memory/bind', binding(agent))).status, 200);
    assert.equal(proofs(agent).length, 1);
    f.phoneOwnership.bind = () => { throw new Error('an existing proof must not be appended again'); };
    assert.equal((await http.post('phone-memory/bind', binding(agent))).status, 200);
    assert.equal(proofs(agent).length, 1);

    const { agent: dirty } = await f.createAgent('S24C_DIRTY_RAM_OWNER');
    assert.equal((await prepare(dirty, 'ordinary-ram-only')).status, 200);
    dirty.followup(f.engine.llm.createUserMessage({ source: { kind: 'user', rpcId: 'ordinary-ram-only' },
      content: [{ type: 'text', text: 'S24C_DIRTY_WITHOUT_PROOF' }] }));
    await dirty.whenIdle();
    assert.equal(f.requests.length, 1);
    assert.equal(proofs(dirty).length, 0);
    f.phoneOwnership.bind = append;
    const unsafe = await http.post('phone-memory/bind', binding(dirty));
    assert.equal(unsafe.status, 409);
    assert.equal(unsafe.body.error.code, 'companion/memory-context-stale');
    assert.equal((await prepare(dirty, 'ordinary-dirty-ram-owner')).status, 200);
    assert.equal(proofs(dirty).length, 0);
    assertNoRealNetwork(f);
  } finally {
    f.phoneOwnership.bind = append;
    await http?.close();
    await f.dispose();
  }
});
