import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { execFile } from 'node:child_process';
import { once } from 'node:events';
import { mkdir, mkdtemp, readdir, rename, rm, rmdir } from 'node:fs/promises';
import { createServer } from 'node:http';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { promisify } from 'node:util';
import { fileURLToPath, pathToFileURL } from 'node:url';
import test from 'node:test';
import { createCompanionRoutes } from '../bridge/dsh-go-bridge/lib/companion/routes.js';
import { createCompanionScreenLines } from '../bridge/dsh-go-bridge/lib/companion/screen-lines.js';
import { createCompanionPhoneOwnership } from '../bridge/dsh-go-bridge/lib/companion/phone-ownership.js';
import { createFixture, loadEngine, textResponse } from './fixtures/companion-recall-engine.mjs';

const options = { skip: !process.env.DSH_PREFIX && 'DSH_PREFIX must name the patched runtime', timeout: 10000 };
const saidAtUtc = Date.UTC(2026, 11, 1, 10);
const line = (id, text = '我们一起看到 star 涨了。', at = saidAtUtc) => ({
  sessionId: id, id: `screen:${id}:${randomUUID()}`, text, saidAtUtc: at,
  source: { provider: 'screen-provider', model: 'screen-model' },
});
const screenEvents = session => session.snapshotEvents().filter(event =>
  event.type === 'assistant/message' && event.data.message.id.startsWith('screen:'));

// Cold-read validation uses the real 0.3 SessionData owner and Session constructor.
function restoredSession(f, reader, read) {
  const log = f.engine.session.checkSessionLog(reader.header.id, structuredClone(reader.header),
    read.events, reader.inheritedEventCount, read.eventState);
  return f.engine.session.Session.fromData(new f.engine.dataTypes.ArraySessionData(log, f.ctx.sessionData), { mode: 'restore' });
}

function nativeClaim(agent) {
  const state = agent.session.readonlyView().getState('inbox');
  assert(state, 'the actual owner inbox state is registered');
  assert.equal(state.meta.error, false);
  return [...state.value.claim.pending, ...state.value.claim.interrupted];
}

async function fixture(t, overrides = {}) {
  const f = await createFixture({ withRecall: false, ...overrides });
  t.after(() => f.dispose());
  await f.ctx.plugin(await f.engine.load('dsh-session-persistence-jsonl'), {
    root: join(f.home, 'sessions'), compression: 'none', listConcurrency: 1,
  }).await();
  const { agent, dispose: disposeAgent } = await f.createAgent('SCREEN_LINES');
  const screen = createCompanionScreenLines({ ctx: f.ctx });
  f.ctx.provide('dshGoCompanionScreenLines', screen);
  t.after(() => screen.dispose());
  return { ...f, agent, disposeAgent, screen };
}

// Real Gateway, registered codecs, Peer and SessionController.prompt. The
// ordinary command admission boundary is a spy; screen writes use the same
// real Agent/JSONL fixture as the HTTP tests above. No external Relay is used.
async function rpcFixture(t, overrides = {}) {
  const f = await fixture(t, overrides);
  await f.ctx.plugin((await f.engine.load('dsh-typert-registry')).default).await();
  // Even a caller allowed ordinary prompts must not author assistant history.
  f.ctx.provide('remoteAccess', { decide: () => ({ kind: 'allow' }) });
  const api = f.ctx.isolate('sessionController');
  await api.plugin((await f.engine.load('dsh-api-gateway')).default).await();
  const { SessionController } = await f.engine.load('dsh-api-session-controller');
  const controller = new SessionController(api, {});
  const prompts = [];
  controller.commands = { async prompt(request, source) {
    prompts.push({ request, source }); return { accepted: true };
  } };
  const { TYPERT } = await import(pathToFileURL(join(f.engine.base, 'dsh-api-session-controller/lib/typert.host.js')));
  f.ctx.typert.register(TYPERT);
  const { Peer } = await f.engine.load('dsh-client-connection');
  const owner = new Peer(f.ctx, { principal: { kind: 'owner' } });
  const guest = new Peer(f.ctx, { principal: { kind: 'screen-test-guest' } });
  const call = (request, peer = owner, signal = new AbortController().signal) => api.typertGateway.invoke({
    namespace: 'session', method: 'prompt', args: { request }, peer, signal,
  });
  return { ...f, api, controller, prompts, owner, guest, call };
}

test('Host and remote codecs keep screen lines disjoint from ordinary prompts', options, async () => {
  const engine = await loadEngine();
  const load = file => import(pathToFileURL(join(engine.base, 'dsh-api-session-controller/lib', file)));
  const { TYPERT } = await load('typert.host.js');
  const { TYPERT_REMOTE } = await load('typert.remote-client.js');
  const request = { kind: 'companion-screen-line', ...line('codec-session') };
  const ordinary = { requestId: 'ordinary', sessionId: 'codec-session', mode: 'queue',
    content: [{ type: 'text', text: '真实输入' }], clientTimeZone: 'Asia/Shanghai' };
  for (const method of [TYPERT.invocations.find(item => item.method === 'prompt'),
    TYPERT_REMOTE.methods['session/prompt']]) {
    for (const strict of [false, true]) {
      const codec = method.input({ strict }).create();
      assert.deepEqual(codec.parse({ request }), { request });
      assert.deepEqual(codec.parse({ request: ordinary }), { request: ordinary });
      assert.equal(method.input({ strict }).jsonSchemaError, undefined);
      assert.throws(() => codec.parse({ request: { ...ordinary, kind: 'companion-screen-line' } }),
        'a mismatched discriminator must never be stripped into a user prompt');
      assert.throws(() => codec.parse({ request: { ...request, saidAtUtc: 'yesterday' } }));
    }
  }
});

test('Host and remote codecs retain optional screen detail in both modes', options, async () => {
  const engine = await loadEngine();
  const load = file => import(pathToFileURL(join(engine.base, 'dsh-api-session-controller/lib', file)));
  const { TYPERT } = await load('typert.host.js');
  const { TYPERT_REMOTE } = await load('typert.remote-client.js');
  const request = { kind: 'companion-screen-line', ...line('codec-screen-detail'), saw: '阿舟又把结局剪成悬念' };
  for (const method of [TYPERT.invocations.find(item => item.method === 'prompt'),
    TYPERT_REMOTE.methods['session/prompt']]) {
    for (const strict of [false, true]) {
      const codec = method.input({ strict }).create();
      assert.deepEqual(codec.parse({ request }), { request });
      assert.throws(() => codec.parse({ request: { ...request, saw: 4 } }));
    }
  }
});

test('Gateway writes a full-companion line without dispatching a user prompt', options, async t => {
  const f = await rpcFixture(t), item = line(f.agent.id);
  const request = { kind: 'companion-screen-line', ...item };
  assert.deepEqual(await f.call(request), { accepted: true });
  assert.deepEqual(await f.call(request), { accepted: true });
  assert.equal((await f.screen.append(item)).status, 'duplicate', 'HTTP and RPC share Agent identity');
  assert.equal(screenEvents(f.agent.session).length, 1);
  assert.equal(screenEvents(f.agent.session)[0].data.saidAtUtc, saidAtUtc);
  assert.equal(f.agent.session.snapshotEvents().filter(event => event.type === 'user/message').length, 0);
  assert.deepEqual(f.prompts, []);
  assert.equal(f.requests.length, 0);
  await f.switchPreset(f.agent, 'ordinary');
  await assert.rejects(f.call({ kind: 'companion-screen-line', ...line(f.agent.id) }),
    error => error.code === 'companion/wrong-session');
  assert.equal(screenEvents(f.agent.session).length, 1);
});

test('Relay reports a permanently rejected screen original before the following valid line', options, async t => {
  const f = await rpcFixture(t);
  const invoke = (original, peer = f.owner) => f.api.typertGateway.invokeRpc(
    'session/prompt', { args: { request: { kind: 'companion-screen-line', ...original } } },
    new AbortController().signal, peer,
  );
  const earlier = { ...line(f.agent.id), id: 'screen::earlier-line' };
  const current = line(f.agent.id, '第二盏灯亮了。');
  const rejected = await invoke(earlier);
  assert.equal(rejected.ok, false);
  assert.equal(rejected.error.code, 'companion/invalid-request');
  assert.equal(rejected.error.details.status, 400);
  const denied = await invoke(current, f.guest);
  assert.equal(denied.error.code, 'remote-access/denied');
  assert.equal(screenEvents(f.agent.session).length, 0);
  assert.equal((await invoke(current)).ok, true);
  assert.deepEqual(screenEvents(f.agent.session).map(event => event.data.message.id), [current.id]);
  assert.deepEqual(f.prompts, []);
});

test('first-bound phone lines keep their unbound id and precede the real user prompt', options, async t => {
  const f = await rpcFixture(t);
  const item = { ...line(f.agent.id, '刚才一起看到的结尾真意外。'),
    id: `screen::${randomUUID()}`, source: { provider: 'unknown', model: 'unknown' } };
  assert.equal((await f.screen.append(item)).status, 'appended');
  assert.deepEqual(await f.call({ kind: 'companion-screen-line', ...item }), { accepted: true });
  assert.equal(screenEvents(f.agent.session).length, 1, 'the phone id deduplicates across HTTP and RPC entry points');
  const [screen] = screenEvents(f.agent.session);
  assert.equal(screen.data.message.id, item.id);
  assert.equal(screen.data.saidAtUtc, item.saidAtUtc);
  assert.deepEqual(screen.data.message.source, { kind: 'model', provider: 'unknown', model: 'unknown' });
  assert.equal(f.requests.length, 0);
  const reader = await f.ctx.sessionPersistence.open(f.agent.id, 'read');
  try {
    const read = await reader.read();
    const restored = restoredSession(f, reader, read);
    assert.equal(screenEvents(restored)[0].data.message.id, item.id);
  } finally { await reader.close(); }
  await f.send(f.agent, '我也没想到会是那个结局。');
  assert.equal(f.requests.length, 1);
  assert(JSON.stringify(f.requests[0].body.messages).includes(item.text));
  const user = f.agent.session.snapshotEvents().find(event => event.type === 'user/message');
  assert(screen.seq < user.seq);
  assert.deepEqual(f.prompts, [], 'screen admission never dispatches the ordinary prompt command');
});

test('a phone-bound clean room keeps screen speech before its first real user preparation', options, async t => {
  const httpFetch = globalThis.fetch;
  const f = await fixture(t);
  f.ctx.provide('connection', { admit: () => ({ peer: { principal: { kind: 'owner' } } }) });
  let preparations = 0, queries = 0;
  const prepare = f.promptContext.prepare;
  f.promptContext.prepare = (...args) => { preparations++; return prepare(...args); };
  const routes = createCompanionRoutes({ ctx: f.ctx, promptContext: f.promptContext,
    store: { ...f.store, async getContext() { queries++; throw Error('Phone binding must not query Host memory'); } },
    send: (res, status, body) => {
      res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(body));
    } });
  const server = createServer((req, res) => routes.handle(req, res, new URL(req.url, 'http://local').pathname));
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  t.after(async () => {
    await routes.dispose(); server.closeAllConnections(); await new Promise(resolve => server.close(resolve));
  });
  const post = async (endpoint, body) => {
    const response = await httpFetch(`http://127.0.0.1:${server.address().port}/dsh-go/v1/companion/${endpoint}`, {
      method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body),
    });
    return { status: response.status, body: await response.json() };
  };
  const agent = f.agent, session = agent.session, before = session.seq, requestId = 'first-user-after-restart';
  const phone = { archiveId: 'restarted-phone', controlRevision: 4, historyAfterSeq: 7 };
  const binding = { sessionId: agent.id, ...phone };
  assert.deepEqual(await post('phone-memory/bind', binding), { status: 200, body: binding });
  assert.equal(preparations, 0); assert.equal(queries, 0);
  assert.equal(session.seq, before + 1); assert.equal(f.requests.length, 0);
  assert.equal(session.eventAt(before).type, 'plugin:dsh-go/companion-phone-ownership');
  assert.equal(session.eventAt(before).ignorable, true);
  assert.equal(f.promptContext.captureMemory(agent).allowed, false, 'a bound room never queries Host memory');
  const capability = f.promptContext.info(agent);
  assert.equal(capability.memoryMode, 'phone'); assert.equal(capability.profileRevision, 0);
  assert.equal(f.promptContext.profile(agent), undefined);
  const usage = f.promptContext.usageSnapshot({ instanceId: capability.instanceId, sessionId: agent.id, requestId });
  assert.equal(usage.state, 'unknown'); assert.deepEqual(usage.gaps, ['not-retained']);
  const item = line(agent.id, '新房间里一起看到的结尾真意外。');
  assert.equal((await post('screen-lines', item)).body.status, 'appended');
  const block = JSON.stringify({ type: 'companion_memory', version: 3, scope: 'real', items: [] });
  assert.equal((await post('prompt-context', {
    v: 1, instanceId: capability.instanceId, sessionId: agent.id, requestId, events: [],
    phoneMemory: { ...phone, block },
  })).status, 200);
  const human = '我也没想到是这个结尾。';
  agent.followup(f.engine.llm.createUserMessage({ source: { kind: 'user', rpcId: requestId },
    content: [{ type: 'text', text: human }] }));
  await agent.whenIdle();
  assert.equal(agent.session, session); assert.equal(f.ctx.agents.get(agent.id), agent);
  assert.equal(preparations, 1); assert.equal(queries, 0); assert.equal(f.requests.length, 1);
  assert.equal(f.requests[0].sessionId, agent.id);
  assert(JSON.stringify(f.requests[0].body.messages).includes(item.text));
  assert(JSON.stringify(f.requests[0].body.messages).includes(human));
  const [screen] = screenEvents(session);
  const user = session.snapshotEvents().find(event => event.type === 'user/message');
  assert.equal(screen.data.message.id, item.id); assert.equal(screen.data.saidAtUtc, item.saidAtUtc);
  assert(screen.seq < user.seq); assert.equal(user.data.source.rpcId, requestId);
});

test('a room that cannot take phone ownership leaves the bound generation alone', options, async t => {
  const f = await fixture(t);
  const phone = { archiveId: 'shared-phone', controlRevision: 4, historyAfterSeq: 7 };
  const bound = { sessionId: f.agent.id, ...phone };
  assert.deepEqual(f.promptContext.bindPhone(f.agent, bound), bound);
  const { agent: spoken } = await f.createAgent('SPOKEN_BEFORE_BINDING');
  assert.equal((await f.screen.append(line(spoken.id))).status, 'appended');
  assert.throws(() => f.promptContext.bindPhone(spoken, { sessionId: spoken.id, ...phone, controlRevision: 5 }),
    error => error.code === 'companion/memory-context-stale');
  assert.deepEqual(f.promptContext.bindPhone(f.agent, bound), bound, 'the refused room did not retire the bound one');
});

test('forking a phone-owned Session does not inherit its phone ownership', options, async t => {
  const f = await fixture(t);
  const phone = { archiveId: 'forked-phone', controlRevision: 4, historyAfterSeq: 7 };
  f.promptContext.bindPhone(f.agent, { sessionId: f.agent.id, ...phone });
  assert.equal((await f.screen.append(line(f.agent.id))).status, 'appended');
  assert.equal(await f.ctx.sessions.flush(f.agent.session), true);
  const forkData = await f.agent.session.readonlyView().fork('PHONE_OWNERSHIP_FORK', { at: f.agent.session.seq - 1 });
  t.after(() => forkData.close());
  const fork = f.engine.session.Session.fromData(forkData, { mode: 'create' });
  assert.equal(fork.header.isSeeded, true);
  assert.equal(fork.inheritedEventCount, f.agent.session.seq);
  const inherited = fork.snapshotEvents().find(event => event.type === 'plugin:dsh-go/companion-phone-ownership');
  assert.equal(inherited.data.sessionId, f.agent.id, 'the real fork copies the parent record');
  const ownership = await createCompanionPhoneOwnership(f.ctx);
  assert.deepEqual(ownership.read(f.agent.session), phone);
  assert.equal(ownership.read(fork), undefined, 'a copied record is not ownership of the child');
  assert.throws(() => ownership.bind(fork, phone), error => error.code === 'companion/memory-context-stale');
  assert.equal(f.requests.length, 0);
});

for (const selected of [false, true]) {
  test(`phone memory is prepared before first-bound screen history (${selected ? 'selected' : 'empty'} cards)`, options, async t => {
    const httpFetch = globalThis.fetch;
    const f = await fixture(t);
    f.ctx.provide('connection', { admit: () => ({ peer: { principal: { kind: 'owner' } } }) });
    const routes = createCompanionRoutes({ ctx: f.ctx, promptContext: f.promptContext, store: f.store,
      send: (res, status, body) => {
        res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(body));
      } });
    const server = createServer((req, res) => routes.handle(req, res, new URL(req.url, 'http://local').pathname));
    server.listen(0, '127.0.0.1'); await once(server, 'listening');
    t.after(async () => {
      await routes.dispose(); server.closeAllConnections(); await new Promise(resolve => server.close(resolve));
    });
    const post = async (endpoint, body) => {
      const response = await httpFetch(`http://127.0.0.1:${server.address().port}/dsh-go/v1/companion/${endpoint}`, {
        method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body),
      });
      return { status: response.status, body: await response.json() };
    };
    const block = JSON.stringify({ type: 'companion_memory', version: 3, scope: 'real',
      items: selected ? [{ id: 'phone-card', kind: 'episode', layer: 'card', collection: 'our_story',
        text: 'PHONE_PREPARED_BEFORE_SCREEN' }] : [] });
    const prepare = (agent, requestId) => post('prompt-context', {
      v: 1, instanceId: f.promptContext.info(agent).instanceId, sessionId: agent.id, requestId, events: [],
      phoneMemory: { archiveId: 'first-screen-phone', controlRevision: 0, historyAfterSeq: 0, block },
    });
    const aside = agent => ({ ...line(agent.id, '刚才一起看到的结尾真意外。'), id: `screen::${randomUUID()}` });
    const dirty = aside(f.agent);
    assert.equal((await post('screen-lines', dirty)).status, 200);
    const refused = await prepare(f.agent, 'too-late');
    assert.equal(refused.status, 409, 'the old append-before-prepare order dirties the actual Session');
    assert.equal(refused.body.error.code, 'companion/memory-context-stale');
    assert.equal(f.requests.length, 0);

    const { agent } = await f.createAgent('PHONE_FIRST_SCREEN');
    const session = agent.session, requestId = 'first-real-user', item = aside(agent);
    const ready = await prepare(agent, requestId);
    assert.equal(ready.status, 200);
    assert.equal(ready.body.memoryMode, 'phone');
    assert.equal((await post('screen-lines', item)).body.status, 'appended');
    assert.equal((await post('screen-lines', item)).body.status, 'duplicate');
    const human = '  我也没想到会是那个结局。\n';
    agent.followup(f.engine.llm.createUserMessage({ source: { kind: 'user', rpcId: requestId },
      content: [{ type: 'text', text: human }] }));
    await agent.whenIdle();
    assert.equal(f.ctx.agents.get(agent.id), agent);
    assert.equal(agent.session, session, 'preparation, aside and user retain the same actual Session');
    assert.equal(f.requests.length, 1);
    assert.equal(f.requests[0].sessionId, agent.id);
    const outgoing = f.requests[0].body.messages;
    assert(JSON.stringify(outgoing).includes(item.text));
    assert(outgoing.some(message => message.role === 'user' && message.content.some(part => part.text === human)));
    const memoryBlocks = outgoing.flatMap(message => message.content).filter(part => part.type === 'text' && part.text === block);
    assert.equal(memoryBlocks.length, selected ? 1 : 0, 'screen turn/end must not consume the user phone lease');
    const [screen] = screenEvents(session);
    const user = session.snapshotEvents().find(event => event.type === 'user/message');
    assert.equal(screen.data.message.id, item.id);
    assert.equal(screen.data.saidAtUtc, item.saidAtUtc);
    assert(screen.seq < user.seq);
    assert.equal(user.data.source.rpcId, requestId);
    assert.deepEqual(user.data.content, [{ type: 'text', text: human }]);
  });
}

test('screen RPC requires the actual invocation owner, not wire provenance or absent context', options, async t => {
  const f = await rpcFixture(t), request = { kind: 'companion-screen-line', ...line(f.agent.id) };
  await assert.rejects(f.call({ ...request, principal: { kind: 'owner' } }, f.guest),
    error => error.code === 'remote-access/denied');
  await assert.rejects(f.controller.prompt(request, new AbortController().signal),
    error => error.code === 'remote-access/denied');
  assert.equal(f.resolutions.length, 0, 'owner refusal happens before resolving a Session');
  assert.equal(screenEvents(f.agent.session).length, 0);
  assert.deepEqual(f.prompts, []);
});

test('ordinary queue and steer prompts retain user identity, content and time zone', options, async t => {
  const f = await rpcFixture(t);
  for (const mode of ['queue', 'steer']) {
    const request = { sessionId: f.agent.id, requestId: `ordinary-${mode}`, mode,
      content: [{ type: 'text', text: '真实用户内容' }], clientTimeZone: 'Asia/Shanghai' };
    assert.deepEqual(await f.call(request, f.guest), { accepted: true });
    assert.deepEqual(f.prompts.at(-1), { request, source: { kind: 'user', rpcId: request.requestId,
      clientTimeZone: 'Asia/Shanghai', principal: f.guest.principal } });
  }
  assert.deepEqual(await f.call({ sessionId: f.agent.id, requestId: 'empty', mode: 'queue', content: [] }),
    { accepted: true });
  assert.equal(f.prompts.at(-1).source.kind, 'retry', '0.3 empty continuation remains an ordinary retry');
  assert.equal(f.prompts.length, 3);
  assert.equal(screenEvents(f.agent.session).length, 0);
});

test('screen RPC uses the existing Agent queue and drops a peer retired during resolution', options, async t => {
  const reached = Promise.withResolvers(), releaseResolve = Promise.withResolvers();
  let slowResolve = false;
  const f = await rpcFixture(t, { resolveAgent: async (_id, { agent }) => {
    if (slowResolve) { reached.resolve(); await releaseResolve.promise; }
    return { agent };
  } });
  t.after(releaseResolve.resolve);
  const release = Promise.withResolvers();
  t.after(release.resolve);
  const maintenance = f.agent.runMaintenance(() => release.promise);
  await f.call({ kind: 'companion-screen-line', ...line(f.agent.id) });
  assert.equal(screenEvents(f.agent.session).length, 0);
  release.resolve(); await maintenance; await f.agent.whenIdle();
  assert.equal(screenEvents(f.agent.session).length, 1);
  slowResolve = true;
  const pending = f.call({ kind: 'companion-screen-line', ...line(f.agent.id) });
  await reached.promise;
  await f.owner.dispose(); releaseResolve.resolve();
  await assert.rejects(pending, error => error.code === 'companion/screen-line-dropped');
  assert.equal(screenEvents(f.agent.session).length, 1);
  assert.deepEqual(f.prompts, []);
  assert.equal(f.requests.length, 0);
});

test('a connected peer can replay a screen line after its resolved Agent was replaced', options, async t => {
  const reached = Promise.withResolvers(), release = Promise.withResolvers();
  let held = false;
  const f = await rpcFixture(t, { resolveAgent: async (_id, { agent }) => {
    if (held) { reached.resolve(); await release.promise; }
    return { agent };
  } });
  t.after(release.resolve);
  const saved = line(f.agent.id), pending = line(f.agent.id);
  assert.equal((await f.screen.append(saved)).status, 'appended');
  await f.ctx.sessions.flush(f.agent.session);

  held = true;
  const receipt = f.call({ kind: 'companion-screen-line', ...pending });
  await reached.promise;
  await f.disposeAgent();
  const resumed = await f.ctx.agents.resume({ resumeSessionId: f.agent.id, agentOptions: f.route,
    setup: async agentCtx => { await f.ctx.agentPresets.mount(agentCtx, 'dsh-go-companion-full'); } });
  assert.notEqual(resumed.agent, f.agent);
  assert.equal(f.ctx.agents.get(pending.sessionId), resumed.agent);
  assert.equal(f.owner.signal.aborted, false);
  release.resolve();
  await assert.rejects(receipt, error => error.code === 'companion/screen-line-dropped');
  assert.deepEqual(screenEvents(f.agent.session).map(event => event.data.message.id), [saved.id]);
  assert.deepEqual(screenEvents(resumed.agent.session).map(event => event.data.message.id), [saved.id]);
  held = false;
  for (let i = 0; i < 2; i++) {
    assert.deepEqual(await f.call({ kind: 'companion-screen-line', ...pending }), { accepted: true });
  }
  assert.deepEqual(screenEvents(resumed.agent.session).map(event => event.data.message.id), [saved.id, pending.id]);
  assert.deepEqual(f.prompts, []);
  assert.equal(f.requests.length, 0);
});

test('screen line is ordinary durable assistant history without a new model call', options, async t => {
  const f = await fixture(t), item = line(f.agent.id);
  assert.equal((await f.screen.append(item)).status, 'appended');
  assert.equal(f.requests.length, 0);
  const [event] = screenEvents(f.agent.session);
  assert.equal(event.data.message.id, item.id);
  assert.equal(event.data.saidAtUtc, saidAtUtc);
  assert.deepEqual(event.data.message.source, { kind: 'model', ...item.source });
  assert.equal(event.surfaceOp, 'append');
  assert.equal((await f.screen.append(item)).status, 'duplicate');
  const replacement = createCompanionScreenLines({ ctx: f.ctx });
  t.after(() => replacement.dispose());
  assert.equal((await replacement.append(item)).status, 'duplicate', 'dedup survives bridge replacement');
  const reader = await f.ctx.sessionPersistence.open(f.agent.id, 'read');
  try {
    const read = await reader.read();
    const restored = restoredSession(f, reader, read);
    assert.equal(screenEvents(restored).length, 1, 'real JSONL reader accepts and restores the line');
    assert(restored.deriveMessages().some(message => message.id === item.id));
  } finally { await reader.close(); }
  await f.send(f.agent, '是啊！');
  assert.equal(f.requests.length, 1);
  assert(JSON.stringify(f.requests[0].body.messages).includes(item.text), 'next real model request sees the line');
  await f.ctx.sessions.flush(f.agent.session);
  const afterTurn = await f.ctx.sessionPersistence.open(f.agent.id, 'read');
  try {
    const read = await afterTurn.read();
    assert.equal(screenEvents(restoredSession(f, afterTurn, read)).length, 1, 'first normal system prompt also survives cold read');
  } finally { await afterTurn.close(); }
  await f.disposeAgent();
  const resumed = await f.ctx.agents.resume({ resumeSessionId: f.agent.id, agentOptions: f.route,
    setup: async agentCtx => { await f.ctx.agentPresets.mount(agentCtx, 'dsh-go-companion-full'); } });
  assert.notEqual(resumed.agent, f.agent);
  assert.equal((await replacement.append(item)).status, 'duplicate', 'cold Agent reconstructs dedup from stored history');
  assert.equal(screenEvents(resumed.agent.session).length, 1);
});

test('a repeated screen line reaches storage after its first checkpoint fails', options, async t => {
  const f = await fixture(t), saved = line(f.agent.id, '已经存好的那句。'), item = line(f.agent.id);
  assert.equal((await f.screen.append(saved)).status, 'appended');
  const root = join(f.home, 'sessions');
  const logs = (await readdir(root, { recursive: true })).filter(name => name.endsWith('.jsonl'));
  assert.equal(logs.length, 1);
  const log = join(root, logs[0]), held = log + '-held';
  await rename(log, held);
  try {
    // Only the temporary session log is unwritable. Keep its real owner and admission state live.
    await mkdir(log);
    assert.equal((await f.screen.append(item)).status, 'dropped');
    assert.equal(screenEvents(f.agent.session).length, 2);
    assert.equal((await f.screen.append(saved)).status, 'duplicate', 'the earlier line is already durable');
  } finally {
    await rmdir(log);
    await rename(held, log);
  }
  async function diskIds() {
    const reader = await f.ctx.sessionPersistence.open(f.agent.id, 'read');
    try {
      const log = await reader.read();
      return log.events.filter(event => event.type === 'assistant/message')
        .map(event => event.data.message.id);
    } finally { await reader.close(); }
  }
  assert.deepEqual(await diskIds(), [saved.id]);
  assert.equal((await f.screen.append(item)).status, 'duplicate');
  assert.deepEqual(await diskIds(), [saved.id, item.id], 'retrying the same ID must checkpoint the existing line');
  assert.equal(screenEvents(f.agent.session).length, 2);
  assert.equal(f.requests.length, 0);
});

test('screen detail survives JSONL and cold replay without changing the spoken words', options, async t => {
  const f = await rpcFixture(t);
  const item = { ...line(f.agent.id, '阿舟这回又卖关子！'), saw: '阿舟又把结局剪成悬念' };
  assert.deepEqual(await f.call({ kind: 'companion-screen-line', ...item }), { accepted: true });
  assert.equal(f.requests.length, 0);
  const [event] = screenEvents(f.agent.session);
  assert.equal(event.data.saw, item.saw);
  assert.deepEqual(event.data.message.content, [{ type: 'text', text: item.text }]);
  assert.equal((await f.screen.append({ ...item, saw: '重试不能改掉原来的细节' })).status, 'duplicate');
  assert.equal(screenEvents(f.agent.session)[0].data.saw, item.saw);
  const reader = await f.ctx.sessionPersistence.open(f.agent.id, 'read');
  try {
    const read = await reader.read();
    const restored = restoredSession(f, reader, read);
    assert.equal(screenEvents(restored)[0].data.saw, item.saw);
    assert.deepEqual(restored.deriveMessages().find(message => message.id === item.id).content,
      [{ type: 'text', text: item.text }]);
  } finally { await reader.close(); }
  await f.send(f.agent, '你说的是哪条视频？');
  assert.equal(f.requests.length, 1);
  assert(JSON.stringify(f.requests[0].body.messages).includes(item.saw), 'the actual provider receives the observed detail');
  assert.deepEqual(screenEvents(f.agent.session)[0].data.message.content, [{ type: 'text', text: item.text }]);
  assert.deepEqual(f.prompts, [], 'the screen RPC itself never entered ordinary prompt admission');
  await f.disposeAgent();
  const resumed = await f.ctx.agents.resume({ resumeSessionId: f.agent.id, agentOptions: f.route,
    setup: async agentCtx => { await f.ctx.agentPresets.mount(agentCtx, 'dsh-go-companion-full'); } });
  const replacement = createCompanionScreenLines({ ctx: f.ctx });
  t.after(() => replacement.dispose());
  assert.equal((await replacement.append(item)).status, 'duplicate');
  await f.send(resumed.agent, '结尾怎么剪的来着？');
  assert.equal(f.requests.length, 2);
  assert(JSON.stringify(f.requests[1].body.messages).includes(item.saw), 'cold Agent history still supplies the same detail');
  assert.deepEqual(screenEvents(resumed.agent.session)[0].data.message.content, [{ type: 'text', text: item.text }]);
});

test('an invisible legacy screen line leaves its stable id free for visible words', options, async t => {
  const f = await rpcFixture(t);
  const rows = [line(f.agent.id, '\u200b'), line(f.agent.id, '\u2060\u200d'),
    line(f.agent.id, '\ufe0f'), line(f.agent.id, '\u0007')];
  for (const item of rows) {
    assert.deepEqual(await f.call({ kind: 'companion-screen-line', ...item }), { accepted: true });
    assert.equal((await f.screen.append(item)).status, 'skipped');
  }
  assert.deepEqual(screenEvents(f.agent.session), []);
  await assert.rejects(f.screen.append({ ...rows[0], text: '  ' }), error => error.code === 'companion/invalid-request');
  for (const [index, item] of rows.entries()) {
    const visible = { ...item, text: ['鲸🐋进港', '👩‍🚀', '❤️', '文字\u2060仍在'][index] };
    assert.equal((await f.screen.append(visible)).status, 'appended');
    assert.equal((await f.screen.append(visible)).status, 'duplicate');
  }
  const reader = await f.ctx.sessionPersistence.open(f.agent.id, 'read');
  try {
    const read = await reader.read();
    const restored = restoredSession(f, reader, read);
    assert.deepEqual(screenEvents(restored).map(event => event.data.message.content[0].text),
      ['鲸🐋进港', '👩‍🚀', '❤️', '文字\u2060仍在']);
  } finally { await reader.close(); }
  assert.deepEqual(f.prompts, []);
  assert.equal(f.requests.length, 0);
});

test('legacy expression marks leave the screen id available after a Host restart', options, async t => {
  const f = await rpcFixture(t);
  const earlier = line(f.agent.id, '先前那句。');
  assert.equal((await f.screen.append(earlier)).status, 'appended');
  const pairs = [
    ['[动作:点头]', '那盏灯亮了。'],
    ['\u200b【表情：微笑】 [AcTiOn:wave]\ufe0f', '👩‍🚀'],
    ['[动[emotion:calm] 作:点头]', '【动作:挥手】门开了。'],
    ['[动\u0000作:点头]', '[未完的标签'],
    ['[action:' + 'a'.repeat(40) + ']', '[action:' + 'a'.repeat(41) + ']'],
  ].map(([marks, words]) => ({ item: line(f.agent.id, marks), words }));
  for (const { item } of pairs) {
    assert.deepEqual(await f.call({ kind: 'companion-screen-line', ...item }), { accepted: true });
    assert.equal((await f.screen.append(item)).status, 'skipped');
  }
  assert.deepEqual(screenEvents(f.agent.session).map(event => event.data.message.id), [earlier.id]);
  await f.disposeAgent();
  const { agent } = await f.ctx.agents.resume({ resumeSessionId: f.agent.id, agentOptions: f.route,
    setup: async agentCtx => { await f.ctx.agentPresets.mount(agentCtx, 'dsh-go-companion-full'); } });
  for (const { item, words } of pairs) {
    assert.equal((await f.screen.append({ ...item, text: words })).status, 'appended');
    assert.equal((await f.screen.append({ ...item, text: '另一句。' })).status, 'duplicate');
  }
  assert.deepEqual(screenEvents(agent.session).map(event => event.data.message.content[0].text),
    [earlier.text, ...pairs.map(pair => pair.words)]);
  assert.deepEqual(f.prompts, []);
  assert.equal(f.requests.length, 0);
});

test('HTTP screen detail accepts twenty Unicode scalars and rejects malformed values', options, async t => {
  const f = await fixture(t);
  const item = { ...line(f.agent.id), saw: '鲸'.repeat(19) + '🐋' };
  assert.equal((await f.screen.append(item)).status, 'appended');
  assert.equal(screenEvents(f.agent.session)[0].data.saw, item.saw);
  for (const saw of [null, 7, {}, '鲸'.repeat(20) + '🐋', 'bad\u0000detail', '\ud800']) {
    await assert.rejects(f.screen.append({ ...line(f.agent.id), saw }),
      error => error.code === 'companion/invalid-request');
  }
  assert.equal(screenEvents(f.agent.session).length, 1);
});

test('running turn finishes before queued lines, which retain time order', options, async t => {
  const reached = Promise.withResolvers(), release = Promise.withResolvers();
  const f = await fixture(t, { transport: async () => {
    reached.resolve(); await release.promise; return textResponse('正常回合的回答');
  } });
  t.after(release.resolve);
  const turn = f.send(f.agent, '先回答我');
  await reached.promise;
  const later = line(f.agent.id, '后一句', saidAtUtc + 1000), earlier = line(f.agent.id, '前一句');
  assert.equal((await f.screen.append(later)).status, 'queued');
  assert.equal((await f.screen.append(earlier)).status, 'queued');
  assert.equal((await f.screen.append(earlier)).status, 'duplicate');
  assert.equal(screenEvents(f.agent.session).length, 0);
  const appended = Promise.withResolvers();
  const off = f.ctx.on('session/event', (_session, event) => {
    if (event.type === 'assistant/message' && event.data.message.id === later.id) appended.resolve();
  });
  t.after(off);
  release.resolve(); await turn; await appended.promise; await f.agent.whenIdle();
  const events = f.agent.session.snapshotEvents(), screens = screenEvents(f.agent.session);
  assert.deepEqual(screens.map(event => event.data.message.id), [earlier.id, later.id]);
  assert(events.find(event => event.type === 'turn/end').seq < screens[0].seq);
  assert.equal(f.requests.length, 1, 'queue drain does not call a model');
});

test('maintenance and a new human wake cannot be interrupted by a screen append', options, async t => {
  const f = await fixture(t), release = Promise.withResolvers();
  t.after(release.resolve);
  const maintenance = f.agent.runMaintenance(() => release.promise);
  assert.equal(f.agent.status, 'idle', 'public idle includes maintenance');
  const item = line(f.agent.id);
  assert.equal((await f.screen.append(item)).status, 'queued');
  assert.equal(screenEvents(f.agent.session).length, 0);
  f.agent.followup(f.input('真实回应'));
  const appended = Promise.withResolvers();
  t.after(f.ctx.on('session/event', (_session, event) => {
    if (event.type === 'assistant/message' && event.data.message.id === item.id) appended.resolve();
  }));
  release.resolve(); await maintenance; await appended.promise; await f.agent.whenIdle();
  assert.equal(f.requests.length, 1);
  assert(JSON.stringify(f.requests[0].body.messages).includes(item.text), 'latched human wake sees the screen line');
  assert.equal(screenEvents(f.agent.session).length, 1);
  assert.equal(f.agent.phase.kind, 'idle');
});

test('Agent disposal drops a pending line and an aborted resolve does not enqueue', options, async t => {
  const f = await fixture(t), release = Promise.withResolvers();
  t.after(release.resolve);
  assert.equal((await f.screen.append(line(f.agent.id), () => false)).status, 'dropped');
  const maintenance = f.agent.runMaintenance(() => release.promise);
  assert.equal((await f.screen.append(line(f.agent.id))).status, 'queued');
  const retiring = f.disposeAgent();
  release.resolve(); await maintenance; await retiring;
  assert.equal(screenEvents(f.agent.session).length, 0);
});

test('the immediately queued human reply sees the screen line before its own model request', options, async t => {
  const reached = Promise.withResolvers(), release = Promise.withResolvers();
  const f = await fixture(t, { transport: async (_request, number) => {
    if (number === 1) { reached.resolve(); await release.promise; }
    return textResponse(`主机回答 ${number}`);
  } });
  t.after(release.resolve);
  const first = f.send(f.agent, '先做完正在做的事');
  await reached.promise;
  const item = line(f.agent.id, '这一集结尾还挺让人意外的。');
  assert.equal((await f.screen.append(item)).status, 'queued');
  f.agent.followup(f.input('是啊，我也没想到会这样。'));
  release.resolve(); await first; await f.agent.whenIdle();
  assert.equal(f.requests.length, 2);
  assert(JSON.stringify(f.requests[1].body.messages).includes(item.text));
  const events = f.agent.session.snapshotEvents(), [screen] = screenEvents(f.agent.session);
  const reply = events.find(event => event.type === 'user/message' &&
    event.data.content.some(block => block.text === '是啊，我也没想到会这样。'));
  assert(screen.seq < reply.seq, 'the source line precedes the reply in canonical history');
  await f.ctx.sessions.flush(f.agent.session);
  const reader = await f.ctx.sessionPersistence.open(f.agent.id, 'read');
  try { assert.equal((await reader.read()).events.filter(event => event.type === 'turn/end').length, 3); }
  finally { await reader.close(); }
});

test('a failed input restore keeps the real user claim through a fresh-process cold resume', options, async t => {
  const home = await mkdtemp(join(tmpdir(), 'screen-input-recovery-'));
  let f;
  t.after(async () => {
    try { await f?.dispose(); }
    finally { await rm(home, { recursive: true, force: true }); }
  });
  const child = await promisify(execFile)(process.execPath, ['--max-old-space-size=128',
    fileURLToPath(new URL('./fixtures/companion-screen-interrupted.mjs', import.meta.url)), home], {
    env: process.env, timeout: 10000, maxBuffer: 1024 * 1024,
  });
  const before = JSON.parse(child.stdout.trim());
  assert.deepEqual(before.claimed, [before.inputId]);
  assert.equal(before.screenEvents, 0); assert.equal(before.requests, 0);
  f = await createFixture({ home, keepHome: true, withRecall: false });
  await f.ctx.plugin(await f.engine.load('dsh-session-persistence-jsonl'), {
    root: join(home, 'sessions'), compression: 'none', listConcurrency: 1,
  }).await();
  const { agent } = await f.ctx.agents.resume({ resumeSessionId: before.sessionId, agentOptions: f.route,
    setup: async agentCtx => { await f.ctx.agentPresets.mount(agentCtx, 'dsh-go-companion-full'); } });
  assert.deepEqual(agent.inbox.nextTurn.map(message => message.id), [before.inputId]);
  assert.deepEqual(nativeClaim(agent), [], 'the core owner settles the successfully returned claim');
  const screen = createCompanionScreenLines({ ctx: f.ctx });
  t.after(() => screen.dispose());
  const recovered = line(agent.id, '恢复后追加的台词');
  assert.equal((await screen.append(recovered)).status, 'appended', 'a normal queued input does not block screen history');
  assert.deepEqual(agent.inbox.nextTurn.map(message => message.id), [before.inputId]);
  agent.wakeDriver(); await agent.whenIdle();
  assert.equal(f.requests.length, 1);
  assert.equal(agent.session.snapshotEvents().filter(event =>
    event.type === 'user/message' && event.data.id === before.inputId).length, 1);
  assert.deepEqual(nativeClaim(agent), []);
  assert(JSON.stringify(f.requests[0].body.messages).includes(recovered.text));
});

test('HTTP screen route uses owner admission and validates target before append', options, async t => {
  const httpFetch = globalThis.fetch;
  const f = await fixture(t);
  f.ctx.provide('connection', { admit: req => ({ peer: { principal: { kind: req.headers.authorization } } }) });
  const routes = createCompanionRoutes({ ctx: f.ctx, send: (res, status, body) => {
    res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(body));
  } });
  const server = createServer((req, res) => routes.handle(req, res, req.url));
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  t.after(async () => {
    await routes.dispose(); server.closeAllConnections(); await new Promise(resolve => server.close(resolve));
  });
  const post = (body, authorization = 'owner') => httpFetch(
    `http://127.0.0.1:${server.address().port}/dsh-go/v1/companion/screen-lines`, {
      method: 'POST', headers: { authorization, 'content-type': 'application/json' }, body: JSON.stringify(body),
    });
  const item = line(f.agent.id);
  assert.equal((await post(item, 'guest')).status, 403);
  assert.equal((await post({ ...item, id: 'foreign-message' })).status, 400);
  assert.equal((await post({ ...item, id: `screen:another-session:${randomUUID()}` })).status, 400);
  assert.equal((await post({ ...item, id: 'screen::not-a-uuid' })).status, 400);
  assert.equal(screenEvents(f.agent.session).length, 0);
  const response = await post(item);
  assert.equal(response.status, 200);
  assert.equal((await response.json()).status, 'appended');
  assert.equal(screenEvents(f.agent.session).length, 1);
});


test('a restored legacy direction accepts only its first visible words and keeps both journal entries', options, async t => {
  const f = await fixture(t);
  const marker = line(f.agent.id, '【动作:点头】'), seen = line(f.agent.id, '🚏');
  // The old phone wrote this before the bridge learned to reject bare directions.
  assert.equal((await f.agent.dshGoAppendScreenLine(marker)).status, 'appended');
  assert.equal((await f.screen.append(seen)).status, 'appended');
  await f.disposeAgent();
  const { agent } = await f.ctx.agents.resume({ resumeSessionId: marker.sessionId, agentOptions: f.route,
    setup: async ac => { await f.ctx.agentPresets.mount(ac, 'dsh-go-companion-full'); } });
  const words = '栈桥的灯变蓝了。', changed = '后来另外收到的字。';
  const corrected = { ...marker, text: words };
  assert.equal((await f.screen.append({ ...seen, text: changed })).status, 'duplicate');
  const results = await Promise.all([f.screen.append(corrected), f.screen.append({ ...marker, text: changed })]);
  assert.deepEqual(results.map(result => result.status).sort(), ['appended', 'duplicate']);
  assert.equal((await f.screen.append(corrected)).status, 'duplicate');
  const matching = screenEvents(agent.session).filter(event => event.data.message.id === marker.id);
  assert.deepEqual(matching.map(event => event.data.message.content[0].text), [marker.text, words]);
  await f.send(agent, '刚才说了什么？');
  const sent = JSON.stringify(f.requests.at(-1).body.messages);
  assert(sent.includes(words));
  assert(!sent.includes(marker.text));
  assert(!sent.includes(changed));
});

test('a queued legacy correction cannot restore a direction removed while it waited', options, async t => {
  const f = await fixture(t), marker = line(f.agent.id, '[表情:开心]');
  assert.equal((await f.agent.dshGoAppendScreenLine(marker)).status, 'appended');
  await f.disposeAgent();
  const { agent } = await f.ctx.agents.resume({ resumeSessionId: marker.sessionId, agentOptions: f.route,
    setup: async ac => { await f.ctx.agentPresets.mount(ac, 'dsh-go-companion-full'); } });
  const old = screenEvents(agent.session)[0], held = Promise.withResolvers(), release = Promise.withResolvers();
  const busy = agent.runMaintenance(async () => {
    held.resolve();
    await release.promise;
    agent.session.append('user/message', f.input('只保留新的上下文。'), {
      surfaceOp: { op: 'replace', startSeq: old.seq, endSeq: old.seq }, sourceEventSeqs: [old.seq],
    });
  });
  await held.promise;
  let receipt;
  try { receipt = await f.screen.append({ ...marker, text: '这段不应重新放进对话。' }); }
  finally { release.resolve(); await busy; }
  assert.equal(receipt.status, 'queued');
  await agent.whenIdle();
  assert.deepEqual(screenEvents(agent.session).map(event => event.data.message.content[0].text), [marker.text]);
});

test('a legacy direction removed from the active Host history stays removed', options, async t => {
  const f = await fixture(t), marker = line(f.agent.id, '[表情:开心]');
  assert.equal((await f.agent.dshGoAppendScreenLine(marker)).status, 'appended');
  const old = screenEvents(f.agent.session)[0];
  f.agent.session.append('user/message', f.input('只保留这段新上下文。'), {
    surfaceOp: { op: 'replace', startSeq: old.seq, endSeq: old.seq }, sourceEventSeqs: [old.seq],
  });
  await f.ctx.sessions.flush(f.agent.session);
  await f.disposeAgent();
  const { agent } = await f.ctx.agents.resume({ resumeSessionId: marker.sessionId, agentOptions: f.route,
    setup: async ac => { await f.ctx.agentPresets.mount(ac, 'dsh-go-companion-full'); } });
  const words = '不要重新放入旧上下文。';
  assert.equal((await f.screen.append({ ...marker, text: words })).status, 'duplicate');
  assert.deepEqual(screenEvents(agent.session).map(event => event.data.message.content[0].text), [marker.text]);
  await f.send(agent, '现在呢？');
  assert(!JSON.stringify(f.requests.at(-1).body.messages).includes(words));
});

for (const latestDetail of [true, false]) {
  test(`screen metadata belongs to the selected legacy or corrected message (new detail: ${latestDetail})`, options, async t => {
    const f = await fixture(t), old = { ...line(f.agent.id, '[动作:点头]'), saw: '旧窗台上的花。' };
    assert.equal((await f.agent.dshGoAppendScreenLine(old)).status, 'appended');
    await f.disposeAgent();
    const { agent } = await f.ctx.agents.resume({ resumeSessionId: old.sessionId, agentOptions: f.route,
      setup: async ac => { await f.ctx.agentPresets.mount(ac, 'dsh-go-companion-full'); } });
    const correction = { ...old, text: '港口的灯亮了。', saidAtUtc: old.saidAtUtc + 321 };
    if (latestDetail) correction.saw = '新港口的蓝灯。';
    else delete correction.saw;
    assert.equal((await f.screen.append(correction)).status, 'appended');
    const [marker, words] = screenEvents(agent.session).map(event => event.data.message);
    const select = messages => f.promptContext.forRequest(agent, { sessionId: agent.id, messages }).messages;
    const oldOnly = select([marker]), newOnly = select([words]);
    const oldText = JSON.stringify(oldOnly), newText = JSON.stringify(newOnly);
    assert(oldText.includes(old.saw));
    assert(oldText.includes(String(old.saidAtUtc)));
    assert(!oldText.includes(String(correction.saidAtUtc)));
    assert(!newText.includes(old.saw));
    assert.equal(newText.includes('新港口的蓝灯。'), latestDetail);
    assert.equal(newText.includes(String(correction.saidAtUtc)), latestDetail);
    assert.deepEqual(select([marker, words]), newOnly);
    assert.deepEqual(select(oldOnly), oldOnly);
    assert.deepEqual(select(newOnly), newOnly);

    const revised = screenEvents(agent.session)[1];
    agent.session.append('user/message', f.input('旧消息仍在，移出后来的消息。'), {
      surfaceOp: { op: 'replace', startSeq: revised.seq, endSeq: revised.seq }, sourceEventSeqs: [revised.seq],
    });
    await f.send(agent, '现在的上下文是什么？');
    const sent = JSON.stringify(f.requests.at(-1).body.messages);
    assert(sent.includes(old.text));
    assert(sent.includes(old.saw));
    assert(!sent.includes(correction.text));
    assert(!sent.includes('新港口的蓝灯。'));
  });
}

for (const cold of [false, true]) {
  test(`a model receives the displayed words of stored screen lines (cold=${cold})`, options, async t => {
    const literal = '普通回答里逐字引用【动作：抬头】。';
    const f = await fixture(t, { transport: () => textResponse(literal) });
    await f.send(f.agent, '请读出那串符号。');
    const first = { ...line(f.agent.id, '  船\0【动作：挥手】 桨划开了水。 '), saw: '渡船从岸边开走' };
    const second = line(f.agent.id, '巷[act【动作：轻笑】ion:smile]口的黄灯。');
    for (const item of [first, second]) assert.equal((await f.screen.append(item)).status, 'appended');
    let agent = f.agent;
    if (cold) {
      await f.disposeAgent();
      ({ agent } = await f.ctx.agents.resume({ resumeSessionId: first.sessionId, agentOptions: f.route,
        setup: async ctx => { await f.ctx.agentPresets.mount(ctx, 'dsh-go-companion-full'); } }));
    }
    const human = '我输入的【动作：挥手】是什么意思？';
    await f.send(agent, human);
    const outgoing = f.requests.at(-1).body.messages;
    const parts = role => outgoing.filter(message => message.role === role).flatMap(message => message.content.map(part => part.text));
    const spoken = parts('assistant');
    assert.deepEqual(screenEvents(agent.session).map(event => event.data.message.content[0].text), [first.text, second.text]);
    assert(spoken.includes(literal) && parts('user').includes(human));
    assert.equal(spoken.filter(text => text?.includes(first.saw)).length, 1);
    assert(spoken.includes('船桨划开了水。') && spoken.includes('巷口的黄灯。'));
    assert(!spoken.includes(first.text) && !spoken.includes(second.text));
  });
}
