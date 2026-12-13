// Full pinned 0.3 Cordis, LlmRuntime, AgentRegistry and DeepSeekAdapter modules,
// actual fetch and loopback HTTP. Agent/coordinator, auth and Files-store peers
// are controlled. This is not a full AgentLoop, paid provider or upload test.
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { readFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';
import { createCompanionUsage } from '../bridge/dsh-go-bridge/lib/companion/usage.js';
import { createCompanionRoutes } from '../bridge/dsh-go-bridge/lib/companion/routes.js';
import { FULL_PRESET } from '../bridge/dsh-go-bridge/lib/companion/prompt-context.js';

const prefix = process.env.DSH_COMPANION_DEEPSEEK_PREFIX;
// Runtime pins identify the current complete core package followed by companion.
// Other packages retain their individually declared scope; this is not a full Host.
const integration = (name, run) => test(name, {
  skip: !prefix && 'Set DSH_COMPANION_DEEPSEEK_PREFIX to the verified 0.3 companion prefix',
  concurrency: false, timeout: 15000,
}, run);
const collect = stream => Array.fromAsync(stream);
const frame = (type, body = {}, event = type) => `${event ? `event: ${event}\n` : ''}data: ${JSON.stringify({ ...type ? { type } : {}, ...body })}\n\n`;
const startUsage = { input_tokens: 3, output_tokens: 0, cache_read_input_tokens: 2, custom: { preserved: true } };
const finalUsage = { output_tokens: 7, cache_read_input_tokens: 0 };
function sse({ empty = false, stop = 'end_turn', incomplete = false, open = false,
  start = startUsage, final = finalUsage } = {}) {
  return frame('message_start', { message: { usage: start } }) + (empty ? '' :
    frame('content_block_start', { index: 0, content_block: { type: 'text', text: '' } }) +
    frame('content_block_delta', { index: 0, delta: { type: 'text_delta', text: 'provider reply' } }) +
    (open ? '' : frame('content_block_stop', { index: 0 }))) +
    frame('message_delta', { delta: { stop_reason: stop, ...stop === 'refusal' ? { stop_details: { explanation: 'synthetic explanation' } } : {} },
      ...final === undefined ? {} : { usage: final } }) + (incomplete ? '' : frame('message_stop'));
}
const jpeg = { mediaType: 'image/jpeg', width: 1, height: 1, data: '/9j/wAALCAABAAEBAREA/9k=' };

async function fixture(t, options = {}) {
  const base = join(resolve(prefix), 'node_modules', '@deepseek-ai');
  const pins = JSON.parse(await readFile(new URL('../patches/pins.json', import.meta.url), 'utf8'));
  for (const pkg of ['dsh-llm', 'dsh-llm-deepseek']) {
    const relative = `node_modules/@deepseek-ai/${pkg}/lib/index.js`;
    assert.equal(JSON.parse(await readFile(join(base, pkg, 'package.json'), 'utf8')).version, '0.3.0-rc.1');
    assert.equal(createHash('sha256').update(await readFile(join(resolve(prefix), relative))).digest('hex'),
      pins.patches[`companion/${pkg}.diff`]['0.3.0-rc.1'][relative].after);
  }
  const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')).href);
  const [cordis, engine, data, projections, agents, provider] = await Promise.all([
    load('cordis'), load('dsh-llm'), load('dsh-session-data-persisted'),
    load('dsh-session-projection'), load('dsh-agent'), load('dsh-llm-deepseek'),
  ]);
  const ctx = new cordis.Context();
  t.after(() => ctx.fiber.dispose());
  for (const module of [data, projections, agents, engine]) await ctx.plugin(module.default);
  const requests = [], fetches = [], events = [], authCalls = [], extensionCalls = [], headerCalls = [], accepts = [];
  const server = createServer(async (req, res) => {
    const body = Buffer.concat(await Array.fromAsync(req)).toString();
    const entry = { path: req.url, headers: req.headers, raw: body, body: JSON.parse(body) };
    requests.push(entry);
    if (options.respond) return options.respond(entry, res, requests.length);
    res.writeHead(200, { 'content-type': 'text/event-stream' }); res.end(options.sse ?? sse(options.response));
  });
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  const origin = `http://127.0.0.1:${server.address().port}`;
  t.after(async () => { server.closeAllConnections(); await new Promise(done => server.close(done)); });
  const network = globalThis.fetch;
  globalThis.fetch = (input, init) => {
    assert.equal(new URL(input).origin, origin, 'model fetch stays on this numeric loopback peer');
    fetches.push({ input, init });
    if (options.syncFetchError) throw options.syncFetchError;
    return network(input, init);
  };
  t.after(() => { globalThis.fetch = network; });
  const config = { provider: 'companion-deepseek-test', model: 'controlled-model', maxTokens: 512 };
  const connection = provider.resolveAdapterOptions({
    baseURL: origin + '/anthropic', models: [{ id: config.model, inputModalities: options.vision ? ['text', 'image'] : ['text'], contextWindow: 8192,
      ...options.model }], thinking: 'disabled', maxTokens: 1024, defaultContextWindow: 8192,
    streamIdleTimeoutMs: 5000, retryPolicy: { mode: 'normal', maxRetries: 8 },
    filesApiTimeoutMs: 5000, fileUploadConcurrency: 2,
    maxRequestFilesBytes: 1024 * 1024, maxInlineRequestImageBytes: 1024 * 1024, maxImagesPerRequest: 10,
    imageOffloadByteQuantum: 65536, inlineImageOffloadByteQuantum: 65536, imageOffloadCountQuantum: 1,
  });
  const adapter = new provider.DeepSeekAdapter({ options: () => connection,
    resolveFiles: () => options.files ?? {}, resolveAttachments: () => options.attachments,
    async resolveAuth(...args) {
      authCalls.push(args); options.onAuth?.(); await options.authGate;
      return options.noCredential ? undefined : { headers: { authorization: 'synthetic-test-only' },
        credentialHeaders: ['authorization'], ...options.auth };
    },
    async prepareExtensions(...args) {
      extensionCalls.push(args); await options.extensionGate;
      return { fields: options.extensionFields ?? { companion_fixture: true }, accept: async () => { accepts.push(true); } };
    },
    resolveHeaders(identity) {
      headerCalls.push(identity); options.onHeaders?.();
      return { 'x-fixture-extension': 'ordinary-only' };
    },
    resolveUserId: () => 'synthetic-user',
  });
  const llm = ctx.get('llm'), registry = ctx.get('agents');
  const registration = llm.registerAdapter([config.provider], adapter), abort = new AbortController();
  const agent = { id: randomUUID(), ctx, model: { current: () => config }, session: { dshGoRecallHistory: false } };
  agent.session.id = agent.id;
  const detach = registry.enter(agent); t.after(detach);
  const user = text => engine.createUserMessage({ source: { kind: 'user' }, content: [{ type: 'text', text }] });
  const usage = createCompanionUsage({ instanceId: 'deepseek-fixture' });
  t.after(() => usage.dispose());
  let requestNumber = 0, requestId, phoneCurrent = true;
  const phone = {
    forRequest(_agent, request) { return options.phoneCopy ? { ...request } : request; },
    guardRequest() { if (!phoneCurrent) throw new engine.LlmError('phone retired', 'COMPANION_PHONE_MEMORY_STALE'); },
    observeUsageRequest(owner, request, observed) {
      assert.equal(owner, agent); return usage.open(agent, agent.id, [requestId], 1, request, observed);
    },
  };
  ctx.provide('dshGoCompanionContext', phone);
  const request = extra => Object.freeze({ ...config, signal: abort.signal, system: 'base instructions', messages: [user('user input')], ...extra });
  const observer = { guard() {}, observe: event => events.push(event), ...options.observer };
  return { ctx, engine, provider, llm, registry, agent, adapter, registration, abort, connection, config,
    origin, network, requests, fetches, events, authCalls, extensionCalls, headerCalls, accepts, observer, request, user,
    retirePhone() { phoneCurrent = false; },
    async auxiliary(extra = {}, suppliedObserver = observer) {
      const handle = await llm.prepareCompanionAuxiliaryCall(config, abort.signal, suppliedObserver);
      return collect(handle.stream({ system: 'auxiliary instructions', input: 'complete auxiliary input', ...extra }));
    },
    async run(extra = {}, recallOrigin) {
      requestId = `request-${++requestNumber}`;
      assert(usage.prepare(agent, { sessionId: agent.id, requestId, archiveId: 'archive', controlRevision: 0, historyAfterSeq: 0, preparedAt: 1 }));
      assert(usage.claim(agent, agent.id, requestId, 1));
      const input = engine.dshGoRecall.bindRequest(request({ sessionId: agent.id, ...extra }), recallOrigin);
      engine.markAgentLoopRequest(input);
      const chunks = await registry.withInitiator(agent, () => collect(llm.stream(input)));
      usage.end(agent, 1);
      return { chunks, snapshot: usage.snapshot({ instanceId: 'deepseek-fixture', sessionId: agent.id, requestId }) };
    },
  };
}

async function admit(f, { retirePermit } = {}) {
  let retired = false, queued = false;
  const permits = [], order = [];
  f.agent.session.dshGoRecallHistory = true;
  const coordinator = {
    guardSession() {
      if (queued && !retired) order.push('post-admit guard');
      if (retired) throw new f.engine.LlmError('retired', 'COMPANION_RECALL_RETIRED');
    },
    async prepare() { return { stamp: {}, section: undefined }; },
    async admit(input) {
      const permit = { input }; permits.push(permit);
      if (permits.length === retirePermit) {
        queued = true;
        // The first microtask precedes beforeFetch's await continuation; the
        // second follows it but precedes the provider's next continuation.
        queueMicrotask(() => queueMicrotask(() => { order.push('retire'); retired = true; }));
      }
      return permit;
    },
    guardTool() { this.guardSession(); },
  };
  f.ctx.provide('dshGoCompanionRecall', coordinator);
  f.engine.dshGoRecall.registerDriver(f.agent, f.ctx);
  const prepared = await f.engine.dshGoRecall.prepare(f.ctx, f.agent, { turn: 'turn', step: 'step' }, [f.user('start')], f.abort.signal);
  const origin = await f.engine.dshGoRecall.admitLoop(f.ctx, f.agent, prepared, f.abort.signal);
  return { origin, permits, order, retire() { retired = true; } };
}
const terminal = value => value.chunks.findLast(chunk => chunk.type === 'finish')?.reason;

integration('0.3 DeepSeek ordinary HTTP keeps extensions and exact cumulative raw usage', async t => {
  const f = await fixture(t), result = await f.run();
  assert.equal(terminal(result).kind, 'stop');
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
  assert.equal(f.requests[0].path, '/anthropic/v1/messages');
  assert.equal(f.requests[0].body.companion_fixture, true);
  assert.equal(f.requests[0].headers['x-fixture-extension'], 'ordinary-only');
  assert.equal(f.extensionCalls.length, 1); assert.equal(f.accepts.length, 1);
  assert.equal(f.authCalls[0][1], f.connection.baseURL);
  assert.equal(result.snapshot.physicalRequests, 1);
  const receipt = result.snapshot.receipts[0];
  assert.equal(receipt.complete, true); assert.equal(receipt.terminal, 'complete');
  assert.deepEqual(receipt.usage.start_usage, startUsage); assert.deepEqual(receipt.usage.final_usage, finalUsage);
  assert.equal(receipt.usage.input_uncached, null); assert.equal(receipt.usage.input_cache_read, 0);
  assert.equal(receipt.usage.output_tokens, 7);
});

integration('0.3 DeepSeek auxiliary bypasses both body and header extensions and records physical dispatch', async t => {
  const f = await fixture(t); let middleware = 0;
  f.ctx.on('llm/stream', () => { middleware++; throw new Error('unexpected ordinary middleware'); });
  await f.auxiliary();
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
  assert.equal(f.requests[0].body.companion_fixture, undefined);
  assert.equal(f.requests[0].headers['x-fixture-extension'], undefined);
  assert.equal(f.extensionCalls.length, 0); assert.equal(f.headerCalls.length, 0); assert.equal(middleware, 0);
  assert.deepEqual(f.events.map(event => event.type), ['dispatch', 'http', 'usage', 'stop', 'usage', 'complete']);
  assert.deepEqual(f.events.filter(event => event.type === 'usage').map(event => event.raw), [startUsage, finalUsage]);
});

integration('0.3 DeepSeek private auxiliary connection cannot issue a second physical POST', async t => {
  const f = await fixture(t), call = await f.adapter.prepareCompanionAuxiliaryCall(f.config.provider, f.config.model, f.abort.signal, f.observer);
  await collect(call.stream(f.request()));
  await assert.rejects(collect(call.stream(f.request())), { code: 'COMPANION_AUXILIARY_RETRY_DENIED' });
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
  assert.equal(f.events.filter(event => event.type === 'dispatch').length, 1);
});

integration('0.3 DeepSeek provider-payload budget and owner guard precede fetch', async t => {
  const budget = [], f = await fixture(t, { observer: { checkRequest(body, boundary) {
    budget.push({ body: JSON.parse(body), boundary }); return false;
  } } });
  await assert.rejects(f.auxiliary(), { code: 'COMPANION_LOOKUP_INPUT_LIMIT' });
  assert.equal(budget.length, 1); assert.equal(budget[0].boundary, 'provider-request');
  assert.equal(budget[0].body.messages[0].content[0].text, 'complete auxiliary input');
  assert.equal(f.fetches.length, 0); assert.equal(f.events.length, 0);
});

integration('0.3 DeepSeek synchronous fetch failure is an invocation without delivery proof', async t => {
  const f = await fixture(t, { syncFetchError: new Error('synthetic synchronous transport failure') });
  await assert.rejects(f.auxiliary(), { code: 'TRANSPORT' });
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 0);
  assert.equal(f.events.filter(event => event.type === 'dispatch').length, 1);
  assert.equal(f.events.some(event => event.type === 'complete'), false);
});

integration('0.3 DeepSeek retains missing-credential preflight', async t => {
  const f = await fixture(t, { noCredential: true });
  await assert.rejects(f.auxiliary(), { code: 'MISSING_CREDENTIAL' });
  assert.equal(f.fetches.length, 0); assert.equal(f.events.length, 0);
});

integration('0.3 DeepSeek auth revocation signal is live at the physical boundary', async t => {
  const revoked = new AbortController(); revoked.abort(new Error('synthetic credential revoked'));
  const f = await fixture(t, { auth: { revoked: revoked.signal } });
  await assert.rejects(f.auxiliary(), { code: 'TRANSPORT' });
  assert.equal(f.fetches.length, 0); assert.equal(f.events.length, 0);
});

integration('0.3 DeepSeek recall proof survives real LLM and provider dispatch', async t => {
  const f = await fixture(t), a = await admit(f), result = await f.run({}, a.origin);
  assert.equal(terminal(result).kind, 'stop'); assert.equal(a.permits.length, 2);
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
});

integration('0.3 DeepSeek final synchronous guard closes an actual queued-admission race', async t => {
  const f = await fixture(t), a = await admit(f, { retirePermit: 2 }), result = await f.run({}, a.origin);
  assert.equal(terminal(result).failure.code, 'COMPANION_RECALL_RETIRED');
  assert.deepEqual(a.order, ['post-admit guard', 'retire']);
  assert.equal(a.permits.length, 2); assert.equal(f.fetches.length, 0); assert.equal(f.requests.length, 0);
  assert.equal(result.snapshot.physicalRequests, 0);
});

integration('0.3 DeepSeek resolves plugin headers before its final admission', async t => {
  let a; const f = await fixture(t, { onHeaders() { a.retire(); } }); a = await admit(f);
  const result = await f.run({}, a.origin);
  assert.equal(terminal(result).failure.code, 'COMPANION_RECALL_RETIRED');
  assert.equal(f.headerCalls.length, 1); assert.equal(a.permits.length, 1);
  assert.equal(f.fetches.length, 0); assert.equal(f.requests.length, 0);
});

integration('0.3 DeepSeek checks exact phone-context state after async auth preparation', async t => {
  const gate = Promise.withResolvers(), entered = Promise.withResolvers();
  const f = await fixture(t, { phoneCopy: true, authGate: gate.promise, onAuth() { entered.resolve(); } });
  const pending = f.run(); await entered.promise; f.retirePhone(); gate.resolve();
  const result = await pending;
  assert.equal(terminal(result).failure.code, 'COMPANION_PHONE_MEMORY_STALE');
  assert.equal(f.fetches.length, 0); assert.equal(f.requests.length, 0);
});

function imagePeers() {
  const data = Buffer.from(jpeg.data, 'base64'), ref = { attachmentId: 'sha256:' + '1'.repeat(64), name: 'fixture image',
    mediaType: 'image/jpeg', bytes: data.length, width: 1, height: 1 };
  const version = { attachment: ref, attachmentId: ref.attachmentId, variantId: 'fixture-variant', mediaType: 'image/jpeg',
    width: 1, height: 1, bytes: data.length, data, hasAlpha: false };
  const uploads = [], invalidations = [];
  return { ref, uploads, invalidations, attachments: { async readImageRequest() { return version; } },
    files: { async ensureUploaded(...args) { uploads.push(args); return { record: { fileId: `fixture-file-${uploads.length}` } }; },
      async invalidate(...args) { invalidations.push(args); } } };
}
const staleThenSuccess = (_request, response, number) => {
  response.writeHead(number === 1 ? 400 : 200, { 'content-type': number === 1 ? 'application/json' : 'text/event-stream' });
  response.end(number === 1 ? JSON.stringify({ error: { type: 'invalid_request_error', message: 'file id fixture-file-1 expired' } }) : sse());
};

integration('0.3 DeepSeek ordinary Files retry has a separate permit and separate receipt per POST', async t => {
  const peers = imagePeers(), f = await fixture(t, { vision: true, ...peers, respond: staleThenSuccess }), a = await admit(f);
  const messages = [f.engine.createUserMessage({ source: { kind: 'user' }, content: [{ type: 'image', attachment: peers.ref }] })];
  const result = await f.run({ messages }, a.origin);
  assert.equal(terminal(result).kind, 'stop'); assert.equal(a.permits.length, 3);
  assert.equal(f.fetches.length, 2); assert.equal(f.requests.length, 2);
  assert.equal(peers.uploads.length, 2); assert.equal(peers.invalidations.length, 1);
  assert.deepEqual(f.requests.map(request => request.body.messages[0].content.find(block => block.type === 'image').source.file_id), ['fixture-file-1', 'fixture-file-2']);
  assert.equal(result.snapshot.physicalRequests, 2);
  assert.deepEqual(result.snapshot.receipts.map(receipt => [receipt.httpStatus, receipt.terminal]), [[400, 'http_error'], [200, 'complete']]);
});

integration('0.3 DeepSeek a retired retry permit cannot dispatch the second Files POST', async t => {
  const peers = imagePeers(), f = await fixture(t, { vision: true, ...peers, respond: staleThenSuccess }), a = await admit(f, { retirePermit: 3 });
  const messages = [f.engine.createUserMessage({ source: { kind: 'user' }, content: [{ type: 'image', attachment: peers.ref }] })];
  const result = await f.run({ messages }, a.origin);
  assert.equal(terminal(result).failure.code, 'COMPANION_RECALL_RETIRED');
  assert.equal(a.permits.length, 3); assert.equal(peers.invalidations.length, 1);
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
  assert.equal(result.snapshot.physicalRequests, 1);
});

integration('0.3 DeepSeek transient JPEG stays inline without attachment or Files access', async t => {
  const f = await fixture(t, { vision: true, attachments: { readImageRequest() { throw new Error('durable attachment access'); } },
    files: { ensureUploaded() { throw new Error('Files upload'); } } });
  await f.auxiliary({ screenImage: jpeg });
  const content = f.requests[0].body.messages[0].content;
  const images = content.filter(block => block.type === 'image');
  assert.equal(images.length, 1); assert.equal(images[0].source.type, 'base64');
  assert.equal(images[0].source.data, jpeg.data); assert.equal(images[0].source.media_type, 'image/jpeg');
  assert.equal(content[0].text, 'complete auxiliary input');
  assert.equal(f.requests[0].headers['anthropic-beta'], undefined);
});

integration('0.3 DeepSeek transient image honors the model byte target before POST', async t => {
  const f = await fixture(t, { vision: true, model: { imageTargetBytes: 4 } });
  assert.equal(f.connection.models[0].imageTargetBytes, 4);
  assert.throws(() => f.provider.resolveAdapterOptions({ models: [{ id: 'obsolete-config', inputModalities: ['image'], imageMaxBytes: 4 }] }),
    /replace model imageMaxBytes with imageTargetBytes/);
  await assert.rejects(f.auxiliary({ screenImage: jpeg }), { code: 'UNSUPPORTED_CONTENT' });
  assert.equal(f.authCalls.length, 0); assert.equal(f.fetches.length, 0);
});

integration('0.3 DeepSeek transient image rejects dimensions that disagree with an otherwise accepted JPEG', async t => {
  const f = await fixture(t, { vision: true });
  await f.auxiliary({ screenImage: jpeg });
  assert.equal(f.authCalls.length, 1); assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
  await assert.rejects(f.auxiliary({ screenImage: { ...jpeg, width: 2 } }), { code: 'UNSUPPORTED_CONTENT' });
  assert.equal(f.authCalls.length, 1); assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
});

integration('0.3 DeepSeek auxiliary Files rejection cannot enter the ordinary retry path', async t => {
  const peers = imagePeers(), f = await fixture(t, { vision: true, ...peers, respond: staleThenSuccess });
  const call = await f.llm.prepareCompanionAuxiliaryCall(f.config, f.abort.signal, f.observer);
  const messages = [f.engine.createUserMessage({ source: { kind: 'user' }, content: [{ type: 'image', attachment: peers.ref }] })];
  await assert.rejects(collect(call.stream({ system: 'auxiliary rules', messages, tools: [] })), { code: 'INVALID_REQUEST' });
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
  assert.equal(peers.uploads.length, 1); assert.equal(peers.invalidations.length, 0);
});

integration('0.3 DeepSeek auxiliary owner can revoke during auth before physical invocation', async t => {
  let retired = false;
  const f = await fixture(t, { onAuth() { retired = true; }, observer: { guard() {
    if (retired) throw new f.engine.LlmError('synthetic owner retired', 'COMPANION_AUXILIARY_STALE');
  } } });
  await assert.rejects(f.auxiliary(), { code: 'COMPANION_AUXILIARY_STALE' });
  assert.equal(f.authCalls.length, 1); assert.equal(f.fetches.length, 0); assert.equal(f.requests.length, 0);
  assert.equal(f.events.length, 0);
});

integration('0.3 DeepSeek cancellation after HTTP acceptance closes its physical receipt', async t => {
  const accepted = Promise.withResolvers();
  const f = await fixture(t, { respond(_request, response) {
    response.writeHead(200, { 'content-type': 'text/event-stream' });
    response.write(frame('message_start', { message: { usage: startUsage } })); accepted.resolve();
  } });
  const pending = f.run(); await accepted.promise; f.abort.abort();
  const result = await pending;
  assert.equal(terminal(result).kind, 'aborted'); assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
  assert.equal(result.snapshot.receipts[0].terminal, 'cancelled');
  assert.equal(result.snapshot.receipts[0].complete, false);
});

integration('0.3 DeepSeek ordinary CONTENT_REFUSED retains provider explanation and raw completion receipt', async t => {
  const f = await fixture(t, { response: { empty: true, stop: 'refusal' } }), result = await f.run();
  assert.equal(terminal(result).failure.code, 'CONTENT_REFUSED');
  assert.match(terminal(result).failure.message, /synthetic explanation/);
  const receipt = result.snapshot.receipts[0];
  assert.equal(receipt.complete, true); assert.equal(receipt.terminal, 'refusal');
  assert.equal(receipt.errorCode, 'CONTENT_REFUSED'); assert.deepEqual(receipt.usage.final_usage, finalUsage);
});

integration('0.3 DeepSeek a refusal with an open block is not a proven complete transport', async t => {
  const f = await fixture(t, { response: { stop: 'refusal', open: true } });
  await assert.rejects(f.auxiliary(), { code: 'CONTENT_REFUSED' });
  assert.equal(f.events.some(event => event.type === 'complete'), false);
});

integration('0.3 DeepSeek truncated SSE preserves observed usage without completion', async t => {
  const f = await fixture(t, { response: { incomplete: true } }), result = await f.run();
  assert.equal(terminal(result).failure.code, 'STREAM_CLOSED');
  const receipt = result.snapshot.receipts[0];
  assert.equal(receipt.complete, false); assert.equal(receipt.terminal, 'incomplete');
  assert.deepEqual(receipt.usage.final_usage, finalUsage);
});

for (const [label, wire, expected, initial] of [
  ['named initial', frame('ping') + frame('error', { error: { type: 'rate_limit_error', message: 'synthetic rejected' } }), 'RATE_LIMIT', true],
  ['unnamed initial', frame(undefined, { error: { type: 'overloaded_error', message: 'synthetic rejected' } }), 'SERVER', true],
  ['after message start', frame('message_start', { message: { usage: startUsage } }) + frame('error', { error: { type: 'overloaded_error', message: 'synthetic rejected' } }), 'SERVER', false],
  ['mismatched event', frame('error', { error: { type: 'rate_limit_error', message: 'synthetic rejected' } }, 'ping'), 'MALFORMED_RESPONSE', false],
]) integration(`0.3 DeepSeek initial-rejection observer distinguishes ${label}`, async t => {
  const f = await fixture(t, { sse: wire });
  await assert.rejects(f.auxiliary(), { code: expected });
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
  assert.equal(f.events.some(event => event.type === 'initial_provider_rejection'), initial);
  assert.equal(f.events.some(event => event.type === 'complete'), false);
});

async function bridge(t, f) {
  f.ctx.provide('connection', { admit: () => ({ peer: { principal: { kind: 'owner' } } }) });
  f.ctx.provide('sessionController', { resolveAgent: async () => ({ agent: f.agent }) });
  f.ctx.provide('agentPresets', { presetForSession: () => FULL_PRESET });
  const route = createCompanionRoutes({ ctx: f.ctx, store: {}, send(res, status, body) {
    res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(body));
  } });
  const server = createServer((req, res) => { void route.handle(req, res, new URL(req.url, 'http://local').pathname); });
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  t.after(async () => { route.dispose(); server.closeAllConnections(); await new Promise(done => server.close(done)); });
  const origin = `http://127.0.0.1:${server.address().port}`;
  return async (path, body) => {
    const response = await f.network(origin + '/dsh-go/v1/companion' + path, {
      method: body ? 'POST' : 'GET', headers: { 'content-type': 'application/json' }, ...body ? { body: JSON.stringify(body) } : {},
    });
    assert.equal(response.status, 200);
    const text = await response.text();
    return response.headers.get('content-type').startsWith('application/x-ndjson') ? text.trim().split('\n').map(JSON.parse) : JSON.parse(text);
  };
}

integration('0.3 DeepSeek actual auxiliary HTTP bridge accepts complete CONTENT_REFUSED evidence', async t => {
  const f = await fixture(t, { response: { empty: true, stop: 'refusal' } }), http = await bridge(t, f);
  const info = await http(`/auxiliary?sessionId=${f.agent.id}`);
  const events = await http('/auxiliary', { v: 1, instanceId: info.instanceId, sessionId: f.agent.id, requestId: 'refused-proposal',
    provider: f.config.provider, model: f.config.model, kind: 'extract', system: 'extract rules', input: 'source input', maxTokens: 512 });
  const finish = events.at(-1);
  assert.equal(finish.type, 'finish'); assert.equal(finish.dispatched, true); assert.equal(finish.complete, true);
  assert.equal(finish.terminal, 'refusal'); assert.equal(finish.error.code, 'CONTENT_REFUSED');
  assert.equal(f.requests.length, 1);
});

integration('0.3 DeepSeek actual lookup answer HTTP bridge classifies CONTENT_REFUSED', async t => {
  const f = await fixture(t, { response: { empty: true, stop: 'refusal' } }), http = await bridge(t, f);
  const info = await http(`/lookup?sessionId=${f.agent.id}`);
  const events = await http('/lookup', { v: 1, instanceId: info.instanceId, sessionId: f.agent.id, requestId: 'refused-answer',
    taskId: 'task', taskRev: 1, deadlineAtMs: Date.now() + 60000, provider: f.config.provider, model: f.config.model, kind: 'answer',
    task: { placeName: 'Test museum', city: null, localDate: '2026-12-11', zoneId: 'Asia/Singapore', question: 'Is it open?' },
    payload: { sources: [{ fetchRequestId: 'fetched-page', url: 'https://museum.invalid/notice', title: 'Fixture notice', content: 'Synthetic public notice.', fetchedAtMs: Date.now() }] } });
  const finish = events.at(-1);
  assert.equal(finish.type, 'finish'); assert.equal(finish.dispatched, true); assert.equal(finish.complete, true);
  assert.equal(finish.terminal, 'refusal'); assert.equal(finish.error.code, 'CONTENT_REFUSED');
  assert.equal(f.requests.length, 1);
});
