// Real pinned 0.3 LlmRuntime, Cordis and AgentRegistry. The adapter, Agent
// shape and recall coordinator are controlled peers: this is a package boundary
// test, not a full AgentLoop or physical-provider admission claim.
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_COMPANION_LLM_PREFIX;
const integration = (name, run) => test(name, {
  skip: !prefix && 'Set DSH_COMPANION_LLM_PREFIX to the verified 0.3 companion prefix',
  concurrency: false, timeout: 15000,
}, run);
const collect = stream => Array.fromAsync(stream);
const finish = { type: 'finish', reason: { kind: 'stop' } };
const textChunks = [{ type: 'text-delta', index: 0, text: 'provider result' }, finish];

async function fixture(t, options = {}) {
  const base = join(resolve(prefix), 'node_modules', '@deepseek-ai');
  const file = join(base, 'dsh-llm/lib/index.js');
  const [manifest, pins, source] = await Promise.all([
    readFile(join(base, 'dsh-llm/package.json'), 'utf8').then(JSON.parse),
    readFile(new URL('../patches/pins.json', import.meta.url), 'utf8').then(JSON.parse),
    readFile(file),
  ]);
  assert.equal(manifest.version, '0.3.0-rc.1');
  assert.equal(createHash('sha256').update(source).digest('hex'),
    pins.patches['companion/dsh-llm.diff']['0.3.0-rc.1']['node_modules/@deepseek-ai/dsh-llm/lib/index.js'].after);
  const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')).href);
  const [cordis, engine, data, projections, agents] = await Promise.all([
    load('cordis'), load('dsh-llm'), load('dsh-session-data-persisted'),
    load('dsh-session-projection'), load('dsh-agent'),
  ]);
  const ctx = new cordis.Context();
  t.after(() => ctx.fiber.dispose());
  for (const module of [data, projections, agents, engine]) await ctx.plugin(module.default);
  const llm = ctx.get('llm'), registry = ctx.get('agents');
  const calls = [], preparations = [], observations = [];
  const config = { provider: 'companion-llm-test', model: 'test-model', maxTokens: 4000 };
  const model = { provider: config.provider, id: config.model, name: 'Controlled model',
    inputModalities: options.modalities ?? ['text'], context: { contextWindow: 8192 } };
  const adapter = {
    dshGoRecallVersion: 1,
    providerInfo: id => ({ id, name: 'Controlled adapter' }),
    providerRetryPolicy: () => undefined,
    resolveModel: async () => model,
    async prepareCall(...args) {
      preparations.push(args);
      await options.prepareGate;
      return { model, stream: (request, image) => (async function* () {
        calls.push({ request, image });
        await options.onDispatch?.(request);
        yield* options.chunks ?? textChunks;
      })(), ...options.screenCall === undefined ? {} : { companionScreen: options.screenCall } };
    },
    ...options.adapter,
  };
  const registration = llm.registerAdapter([config.provider], adapter);
  const abort = new AbortController();
  const observer = { guard() {}, observe: value => observations.push(value), ...options.observer };
  const user = text => engine.createUserMessage({ source: { kind: 'user' }, content: [{ type: 'text', text }] });
  const request = extra => Object.freeze({ ...config, signal: abort.signal, system: 'base rules',
    messages: Object.freeze([user('user input')]), ...extra });
  return { ctx, engine, llm, registry, calls, preparations, observations, config, model,
    adapter, registration, abort, observer, user, request };
}

async function admitted(f) {
  let retired = false;
  const permits = [], checked = [];
  const agent = { id: randomUUID(), session: { dshGoRecallHistory: true } };
  agent.session.id = agent.id;
  const section = { name: 'dsh-go:confirmed-memory', text: 'confirmed literal {{memory}}', interpolate: false };
  const coordinator = {
    guardSession() { if (retired) throw new f.engine.LlmError('retired', 'COMPANION_RECALL_RETIRED'); },
    async prepare() { return { stamp: {}, section }; },
    async admit(input) { const permit = { input }; permits.push(permit); return permit; },
    guardTool(input) { this.guardSession(); checked.push(input.permit); },
    retireAgent() { retired = true; },
  };
  f.ctx.provide('dshGoCompanionRecall', coordinator);
  f.engine.dshGoRecall.registerDriver(agent, f.ctx);
  const prepared = await f.engine.dshGoRecall.prepare(f.ctx, agent,
    { turn: 'turn', step: 'step' }, [f.user('start')], f.abort.signal);
  const origin = await f.engine.dshGoRecall.admitLoop(f.ctx, agent, prepared, f.abort.signal);
  return { agent, section, prepared, origin, coordinator, permits, checked,
    retire() { retired = true; } };
}

integration('0.3 LLM preserves exact recall origin through image projection and replay filtering', async t => {
  const f = await fixture(t), a = await admitted(f);
  const image = f.engine.createUserMessage({ source: { kind: 'user' }, content: [
    { type: 'image', attachment: { attachmentId: `sha256:${'a'.repeat(64)}`, mediaType: 'image/png', bytes: 8, width: 1, height: 1 } },
  ] });
  const prior = f.engine.createAssistantMessage({ source: { provider: 'another-adapter', model: 'old', replayState: { secret: 'must-filter' } },
    content: [{ type: 'text', text: 'previous response' }] });
  const original = f.engine.dshGoRecall.bindRequest(f.request({ sessionId: a.agent.id,
    messages: Object.freeze([image, prior]) }), a.origin);
  const handle = await f.llm.prepareCall(f.config, f.abort.signal, undefined, a.origin);
  await collect(handle.stream(original));
  assert.equal(f.calls.length, 1);
  const projected = f.calls[0].request;
  assert.notEqual(projected, original);
  assert.match(JSON.stringify(projected.messages[0]), /image omitted because this model accepts text only/);
  assert.equal(projected.messages[1].source.replayState, undefined);
  assert.equal(prior.source.replayState.secret, 'must-filter');
  await f.engine.dshGoRecall.beforeFetch(projected);
  f.engine.dshGoRecall.guardFetch(projected);
  assert.equal(a.permits.length, 2);
  assert.equal(a.checked.at(-1), a.permits[1]);
  assert.throws(() => f.registry.withInitiator(a.agent,
    () => f.engine.dshGoRecall.guardLlm(f.ctx, { ...projected }, f.adapter)),
  { code: 'COMPANION_RECALL_AUXILIARY_BLOCKED' });
});

integration('0.3 LLM keeps assembly provenance and rejects complete-prompt loss', async t => {
  const f = await fixture(t), a = await admitted(f);
  const context = { agent: a.agent, scope: a.agent, signal: f.abort.signal };
  f.engine.dshGoRecall.assemblyContext(context, a.prepared);
  const section = f.engine.dshGoRecall.section(context);
  assert.equal(section.text, a.section.text);
  assert.equal(f.engine.dshGoRecall.section({ ...context }), undefined);
  f.engine.dshGoRecall.verifyAssembly(a.prepared, { sections: [section] });
  assert.throws(() => f.engine.dshGoRecall.verifyAssembly(a.prepared,
    { sections: [{ name: 'complete', text: 'override' }] }), { code: 'COMPANION_RECALL_ASSEMBLY_UNAVAILABLE' });
  assert.throws(() => f.engine.dshGoRecall.guardPreparation(f.ctx, f.config, a.origin), { code: 'COMPANION_RECALL_RETIRED' });
});

integration('0.3 LLM blocks auxiliary preparation by real initiator and tagged historical message identity', async t => {
  const f = await fixture(t), a = await admitted(f);
  await assert.rejects(f.registry.withInitiator(a.agent, () => f.llm.prepareCall(f.config, f.abort.signal)),
    { code: 'COMPANION_RECALL_AUXILIARY_BLOCKED' });
  const history = f.engine.dshGoRecall.tagHistory(a.agent.session, [f.user('historical protected input')]);
  assert.throws(() => f.llm.stream(f.request({ messages: history })), { code: 'COMPANION_RECALL_AUXILIARY_BLOCKED' });
  assert.equal(f.preparations.length, 0);
  assert.equal(f.calls.length, 0);
});

integration('0.3 LLM retirement while prepareCall awaits prevents later dispatch', async t => {
  const gate = Promise.withResolvers();
  const f = await fixture(t, { prepareGate: gate.promise }), a = await admitted(f);
  const preparing = f.llm.prepareCall(f.config, f.abort.signal, undefined, a.origin);
  a.retire(); gate.resolve();
  const handle = await preparing;
  const request = f.engine.dshGoRecall.bindRequest(f.request({ sessionId: a.agent.id }), a.origin);
  assert.throws(() => handle.stream(request), { code: 'COMPANION_RECALL_RETIRED' });
  assert.equal(f.calls.length, 0);
});

integration('0.3 LLM final phone-memory copy uses real initiator and preserves usage observer failures', async t => {
  const f = await fixture(t), seen = [], guarded = [], failed = [];
  const agent = { id: randomUUID(), session: {} };
  const usage = { chunk() { throw new Error('accounting failed'); }, failed: () => failed.push(true), close() {} };
  const context = {
    forRequest(owner, request) { seen.push(owner); return Object.freeze({ ...request, system: `${request.system}\nPHONE_SELECTED` }); },
    guardRequest(owner, request) { guarded.push({ owner, request }); },
    observeUsageRequest(owner, request, raw) { assert.equal(owner, agent); assert.equal(raw, false); return usage; },
  };
  const remove = f.ctx.provide('dshGoCompanionContext', context);
  const original = f.engine.markAgentLoopRequest(f.request({ sessionId: agent.id }));
  const chunks = await f.registry.withInitiator(agent, () => collect(f.llm.stream(original)));
  assert.deepEqual(chunks, textChunks);
  assert.equal(original.system, 'base rules');
  assert.equal(f.calls[0].request.system, 'base rules\nPHONE_SELECTED');
  assert.deepEqual(seen, [agent]);
  f.engine.dshGoRecall.guardFetch(f.calls[0].request);
  assert.equal(guarded[0].owner, agent);
  assert.equal(f.engine.dshGoRecall.chatUsage(f.calls[0].request), usage);
  assert.equal(failed.length, textChunks.length);
  await f.registry.withInitiator(agent, () => collect(f.llm.stream(f.request())));
  assert.equal(f.calls[1].request.system, 'base rules', 'unmarked auxiliary request has no selected phone memory');
  await remove();
  f.ctx.provide('dshGoCompanionContext', { ...context });
  assert.throws(() => f.engine.dshGoRecall.guardFetch(f.calls[0].request), { code: 'COMPANION_PHONE_MEMORY_STALE' });
});

integration('0.3 LLM physical admission guard rejects retirement queued after admission', async t => {
  const f = await fixture(t), a = await admitted(f);
  const request = f.engine.dshGoRecall.bindRequest(f.request({ sessionId: a.agent.id }), a.origin);
  await f.engine.dshGoRecall.beforeFetch(request);
  f.engine.dshGoRecall.guardFetch(request); // establish that the valid request really is admitted
  await f.engine.dshGoRecall.beforeFetch(request);
  a.retire();
  assert.throws(() => f.engine.dshGoRecall.guardFetch(request), { code: 'COMPANION_RECALL_RETIRED' });
});

integration('0.3 auxiliary handle keeps its full input and 4000-token bound without using llm middleware', async t => {
  const budget = [], f = await fixture(t, { observer: { checkRequest: (body, at) => { budget.push({ body, at }); return true; } } });
  let middleware = 0;
  f.ctx.on('llm/stream', () => { middleware++; throw new Error('unexpected ordinary waterfall'); });
  const handle = await f.llm.prepareCompanionAuxiliaryCall(f.config, f.abort.signal, f.observer);
  assert.equal(handle.contextWindow, 8192);
  assert.equal(handle.capability.physicalDispatch, 'unknown');
  assert.equal(handle.capability.maxPhysicalRequests, null);
  await collect(handle.stream({ system: 'aux rules', input: 'complete input' }));
  assert.equal(f.calls[0].request.messages[0].content[0].text, 'complete input');
  assert.equal(f.calls[0].request.maxTokens, 4000);
  assert.equal(budget[0].at, 'adapter-input');
  assert.deepEqual(Object.keys(JSON.parse(budget[0].body)), ['system', 'messages']);
  assert.equal(f.observations[0].boundary, 'adapter-invoked');
  assert.equal(middleware, 0);
  assert.throws(() => handle.stream({ system: '', input: '' }), { code: 'INVALID_PREPARED_CALL' });
  await assert.rejects(f.llm.prepareCompanionAuxiliaryCall({ ...f.config, maxTokens: 4001 }, f.abort.signal, f.observer), { code: 'INVALID_PREPARED_CALL' });
});

integration('0.3 auxiliary budget and synchronous owner guard reject before adapter handoff', async t => {
  const f = await fixture(t, { observer: { checkRequest: () => false } });
  const handle = await f.llm.prepareCompanionAuxiliaryCall(f.config, f.abort.signal, f.observer);
  assert.throws(() => handle.stream({ system: 'rules', input: 'too big' }), { code: 'COMPANION_LOOKUP_INPUT_LIMIT' });
  await assert.rejects(f.llm.prepareCompanionAuxiliaryCall(f.config, f.abort.signal,
    { ...f.observer, guard: async () => {} }), { code: 'INVALID_PREPARED_CALL' });
  assert.equal(f.calls.length, 0);
  assert.equal(f.observations.length, 0);
});

integration('0.3 auxiliary preparation rejects same-adapter route replacement during await', async t => {
  const gate = Promise.withResolvers(), f = await fixture(t, { prepareGate: gate.promise });
  const prepared = f.llm.prepareCompanionAuxiliaryCall(f.config, f.abort.signal, f.observer);
  f.registration.replace([f.config.provider]); gate.resolve();
  await assert.rejects(prepared, { code: 'COMPANION_AUXILIARY_STALE' });
  assert.equal(f.calls.length, 0);
});

integration('0.3 auxiliary Agent result exposes complete provider tool calls without executing them', async t => {
  const chunks = [{ type: 'tool-call-delta', index: 0, id: 'actual-call', name: 'return_only', argumentsDelta: '{"value":1}' },
    { type: 'finish', reason: { kind: 'tool-calls' } }];
  const f = await fixture(t, { chunks });
  const handle = await f.llm.prepareCompanionAuxiliaryCall(f.config, f.abort.signal, f.observer);
  const input = { system: 'agent rules', messages: [f.user('return a call')], tools: [{ name: 'return_only', description: 'return only', parameters: { type: 'object' } }] };
  assert.equal(handle.agentMessage, undefined);
  await collect(handle.stream(input));
  assert.equal(handle.agentMessage.content[0].id, 'actual-call');
  assert.equal(handle.agentMessage.content[0].arguments, '{"value":1}');
  assert.equal(handle.agentMessage.source.provider, f.config.provider);
  assert.notEqual(f.calls[0].request.messages, input.messages);
  assert(Object.isFrozen(f.calls[0].request.messages));
});

for (const [name, chunks, code] of [
  ['missing terminal', [{ type: 'text-delta', index: 0, text: 'unfinished' }], undefined],
  ['synthetic fallback tool id', [{ type: 'block-start', index: 0, blockType: 'tool-call' }, { type: 'finish', reason: { kind: 'tool-calls' } }], 'INVALID_AGENT_RESPONSE'],
  ['non-object tool arguments', [{ type: 'tool-call-delta', index: 0, id: 'call', name: 'tool', argumentsDelta: '[]' }, { type: 'finish', reason: { kind: 'tool-calls' } }], 'INVALID_AGENT_RESPONSE'],
]) integration(`0.3 auxiliary Agent does not publish an executable message for ${name}`, async t => {
  const f = await fixture(t, { chunks });
  const handle = await f.llm.prepareCompanionAuxiliaryCall(f.config, f.abort.signal, f.observer);
  const stream = handle.stream({ system: '', messages: [f.user('test')], tools: [] });
  if (code) await assert.rejects(collect(stream), { code });
  else await collect(stream);
  assert.equal(handle.agentMessage, undefined);
});

integration('0.3 auxiliary screen capability requires an image-capable dedicated adapter entry', async t => {
  const seen = [], screenCall = {
    capability: { transientImage: 'jpeg-512-inline', physicalDispatch: 'unknown' },
    stream(request, image, observer) { seen.push({ request, image, observer }); return (async function* () { yield* textChunks; })(); },
  };
  const f = await fixture(t, { modalities: ['text', 'image'], adapter: { dshGoCompanionScreenImage: true }, screenCall });
  assert.deepEqual(await f.llm.companionScreenCapability(f.config.provider, f.config.model, f.abort.signal), screenCall.capability);
  const handle = await f.llm.prepareCompanionAuxiliaryCall(f.config, f.abort.signal, f.observer);
  const pixels = { data: 'controlled-pixels', mediaType: 'image/jpeg' };
  await collect(handle.stream({ system: 'screen', input: 'inspect', screenImage: pixels }));
  assert.equal(f.calls.length, 0);
  assert.equal(seen.length, 1);
  assert.notEqual(seen[0].image, pixels);
  assert(Object.isFrozen(seen[0].image));
  assert.equal(typeof seen[0].observer.guard, 'function');
});
