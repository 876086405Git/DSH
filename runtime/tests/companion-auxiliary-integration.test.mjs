// Owner-run full pinned engine. The real adapter's fetch is intercepted only at
// the synthetic .invalid provider. This test never calls a live model service.
import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer, request } from 'node:http';
import { once } from 'node:events';
import { createFixture, requestSystemText, textResponse } from './fixtures/companion-recall-engine.mjs';
import { createCompanionRoutes } from '../bridge/dsh-go-bridge/lib/companion/routes.js';

const integration = (name, run) => test(name, {
  skip: !process.env.DSH_PREFIX && 'Set DSH_PREFIX to the actual runtime including companion-auxiliary-single-request.diff',
  concurrency: false, timeout: 15000,
}, run);
const path = '/dsh-go/v1/companion/auxiliary';

async function fixture(t, options) {
  const f = await createFixture(options);
  const { agent } = await f.createAgent('AUXILIARY_SESSION');
  f.ctx.provide('connection', { admit: () => ({ peer: { principal: { kind: 'owner' } } }) });
  const routes = createCompanionRoutes({ ctx: f.ctx, store: f.store, promptContext: f.promptContext,
    send(res, status, body) { res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(body)); } });
  const server = createServer((req, res) => { void routes.handle(req, res, new URL(req.url, 'http://local').pathname); });
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  t.after(async () => { routes.dispose(); server.closeAllConnections(); await new Promise(r => server.close(r)); await f.dispose(); });
  const http = (method, body) => new Promise((resolve, reject) => {
    const req = request({ host: '127.0.0.1', port: server.address().port, path: `${path}?sessionId=${agent.id}`,
      method, headers: { 'content-type': 'application/json' } }, res => {
      const chunks = []; res.on('data', chunk => chunks.push(chunk)); res.on('error', reject);
      res.on('end', () => { const value = Buffer.concat(chunks).toString(); resolve({ status: res.statusCode,
        body: res.headers['content-type'].startsWith('application/x-ndjson') ? value.trim().split('\n').map(JSON.parse) : JSON.parse(value) }); });
    });
    req.on('error', reject); req.end(body === undefined ? undefined : JSON.stringify(body));
  });
  const info = await http('GET');
  assert.equal(info.body.supported, true, 'the actual runtime/adapter must advertise the new physical hook');
  const body = { v: 1, instanceId: info.body.instanceId, requestId: 'AUXILIARY_REQUEST', sessionId: agent.id,
    provider: f.route.provider, model: f.route.model, kind: 'extract', system: 'Synthetic extraction instruction', input: 'AUXILIARY_SOURCE_ONLY', maxTokens: 128 };
  return { ...f, agent, http, body };
}

integration('full engine HTTP auxiliary uses selected model, emits physical/raw receipts, and leaves Session history unchanged', async t => {
  const f = await fixture(t);
  await f.send(f.agent, 'PREVIOUS_CONVERSATION_NOT_AUXILIARY_INPUT');
  const before = f.agent.session.snapshotEvents(f.engine.session.SessionLogOffset(0));
  const r = await f.http('POST', f.body);
  assert.equal(r.status, 200); assert.equal(f.requests.length, 2);
  const sent = f.requests.at(-1);
  assert.equal(sent.body.model, f.route.model); assert.equal(sent.sessionId, null);
  assert.deepEqual(sent.body.messages, [{ role: 'user', content: [{ type: 'text', text: 'AUXILIARY_SOURCE_ONLY' }] }]);
  assert.equal(sent.body.tools, undefined); assert.deepEqual(sent.body.thinking, { type: 'disabled' });
  assert.deepEqual(f.agent.session.snapshotEvents(f.engine.session.SessionLogOffset(0)), before);
  assert.equal(r.body.find(event => event.type === 'dispatch').boundary, 'fetch-invoked');
  const finish = r.body.at(-1); assert.equal(finish.dispatched, true); assert.equal(finish.terminal, 'complete');
  assert.deepEqual(finish.usage.start_usage, { input_tokens: 5, output_tokens: 0 });
  assert.deepEqual(finish.usage.final_usage, { output_tokens: 3 });
  assert.equal(finish.usage.input_uncached, null); assert.equal(finish.usage.output_tokens, 3);
});

integration('full engine selection change during credential await prevents the actual auxiliary POST', async t => {
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  t.after(() => release.resolve());
  const f = await fixture(t, { deepseekDependencies: { async resolveAuth() {
    entered.resolve(); await release.promise;
    return { headers: { authorization: 'Bearer synthetic-only' } };
  } } });
  const pending = f.http('POST', f.body); await entered.promise;
  f.agent.model.select({ provider: f.route.provider, model: 'OTHER_SELECTED_MODEL', reasoningEffort: 'off' });
  release.resolve(); const r = await pending;
  assert.equal(r.body.at(-1).dispatched, false); assert.equal(f.requests.length, 0);
});

integration('full engine followup sends the exact one-opportunity material without conversation history or tools', async t => {
  const line = JSON.stringify({ action: 'line', text: '周四的面试，今天想聊聊吗？' });
  const f = await fixture(t, { transport: () => textResponse(line) });
  await f.send(f.agent, 'HISTORY_NOT_IN_FOLLOWUP');
  const before = f.agent.session.snapshotEvents(f.engine.session.SessionLogOffset(0));
  const system = 'Synthetic fixed followup instruction. At most one question.';
  const input = JSON.stringify({ persona: { name: '小棠', style: '简短温和' },
    card: { text: '你打算周四去面试。' },
    invitation: { message_id: 'invitation', source_rev: 1, said_at_utc: '2026-11-18T02:00:00Z',
      offset_minutes: 480, quote: '周四打算去面试。周五你可以问问我。' },
    support: [], now_utc: '2026-11-20T02:00:00Z', offset_minutes: 480 });
  const result = await f.http('POST', { ...f.body, kind: 'followup', system, input });
  assert.equal(result.status, 200);
  assert.equal(f.requests.length, 2, 'one ordinary chat and one auxiliary request');
  const sent = f.requests.at(-1);
  assert.equal(sent.body.model, f.route.model);
  assert.equal(sent.body.max_tokens, 128);
  assert.equal(sent.sessionId, null);
  assert.equal(sent.body.tools, undefined);
  assert.equal(requestSystemText(sent), system);
  assert.deepEqual(sent.body.messages, [{ role: 'user', content: [{ type: 'text', text: input }] }]);
  assert(!sent.rawBody.includes('HISTORY_NOT_IN_FOLLOWUP'));
  assert.equal(result.body.filter(event => event.type === 'text').map(event => event.text).join(''), line);
  assert.equal(result.body.at(-1).terminal, 'complete');
  assert.equal(result.body.at(-1).dispatched, true);
  assert.equal(result.body.at(-1).usage.output_tokens, 3);
  assert.deepEqual(f.agent.session.snapshotEvents(f.engine.session.SessionLogOffset(0)), before);
});

integration('full engine HTTP 401 is one sent request, preserves unknown usage, and same request ID is not replayed', async t => {
  const f = await fixture(t, { transport: () => new Response(JSON.stringify({ error: { type: 'authentication_error', message: 'synthetic test failure' } }), { status: 401 }),
    deepseekOptions: { retryPolicy: { mode: 'normal', maxRetries: 8, backoff: { initialDelayMs: 1, maxDelayMs: 1, jitterRatio: 0 } } } });
  const r = await f.http('POST', f.body), finish = r.body.at(-1);
  assert.equal(f.requests.length, 1); assert.equal(finish.dispatched, true); assert.equal(finish.httpStatus, 401);
  assert.equal(finish.terminal, 'http_error'); assert.equal(finish.usage.input_uncached, null);
  assert.equal(finish.usage.final_usage, null); assert.equal((await f.http('POST', f.body)).status, 409);
  assert.equal(f.requests.length, 1);
});

integration('full engine permits a selected pi-ai route and returns unknown physical dispatch without raw-usage fabrication', async t => {
  const calls = [];
  let terminal;
  const provider = 'AUXILIARY_PIAI', modelId = 'AUXILIARY_PIAI_MODEL';
  const f = await fixture(t, { async configureLlm({ ctx, engine }) {
    const { PiAiAdapter } = await engine.load('dsh-llm-pi-ai');
    const model = { id: modelId, name: 'Synthetic pi-ai', provider, get api() { return terminal?.api ?? 'openai-completions'; },
      baseUrl: 'https://synthetic-piai.invalid/v1', input: ['text'], contextWindow: 8192 };
    const profiles = new Map([[provider, { modelErrors: new Map(), configuredMaxTokens: new Map(), streamIdleTimeoutMs: 5000 }]]);
    const adapter = new PiAiAdapter({ profiles: () => profiles, resolveApiKey: async () => 'synthetic-test-only' });
    adapter.snapshot = { profiles, models: { getModel: () => model,
      streamSimple(actualModel, context, options) {
        calls.push({ model: actualModel, context, options });
        return (async function* () {
          if (terminal) {
            for (const event of terminal.events) await options.onProviderStreamEvent(event, actualModel);
            yield { type: 'done', message: { provider, model: modelId, api: model.api, content: [], ...terminal.message,
              usage: { input: 0, output: 0, totalTokens: 0, cacheRead: 0, cacheWrite: 0 } } };
            return;
          }
          yield { type: 'text_delta', contentIndex: 0, delta: '{"items":[]}' };
          yield { type: 'done', message: { model: modelId, provider, api: model.api,
            content: [{ type: 'text', text: '{"items":[]}' }], stopReason: 'stop',
            usage: { input: 4, output: 2, totalTokens: 6, cacheRead: 0, cacheWrite: 0 } } };
        })();
      },
    } };
    ctx.llm.registerAdapter([provider], adapter);
  } });
  f.agent.model.select({ provider, model: modelId });
  const info = await f.http('GET');
  assert.equal(info.body.supported, true); assert.equal(info.body.capability.maxPhysicalRequests, null);
  const before = f.agent.session.snapshotEvents(f.engine.session.SessionLogOffset(0));
  const r = await f.http('POST', { ...f.body, provider, model: modelId });
  assert.equal(calls.length, 1); assert.equal(calls[0].options.maxRetries, 0); assert.equal(f.requests.length, 0);
  assert.equal(calls[0].context.tools, undefined); assert.equal(calls[0].options.sessionId, undefined);
  assert.deepEqual(f.agent.session.snapshotEvents(f.engine.session.SessionLogOffset(0)), before);
  const finish = r.body.at(-1);
  assert.equal(finish.dispatched, null); assert.equal(finish.terminal, 'complete');
  assert.equal(finish.usage.start_usage, null); assert.equal(finish.usage.final_usage, null);
  assert.equal(finish.usage.runtime_normalized_usage[0].outputTokens, 2);

  const { input, ...base } = f.body;
  const role = { delta: { role: 'assistant' }, finish_reason: null };
  const stop = { delta: {}, finish_reason: 'stop' };
  const stopped = { stopReason: 'stop', rawStopReason: 'stop' };
  const chunk = choice => ({ id: 'chat-blank', object: 'chat.completion.chunk', model: modelId, choices: [{ index: 0, ...choice }] });
  const response = (status, output = []) => ({ type: 'response.' + status, response: { id: 'resp-blank', object: 'response', status, output } });
  const created = { type: 'response.created', response: { id: 'resp-blank', object: 'response', status: 'in_progress', output: [] } };
  const completed = { stopReason: 'stop', rawStopReason: 'completed' };
  for (const [name, events, message, proved, api = 'openai-completions'] of [
    ['explicit stop', [role, stop].map(chunk), stopped, true],
    ['refusal', [role, { delta: { refusal: 'Declined' }, finish_reason: null }, stop].map(chunk), stopped, false],
    ['audio', [role, { delta: { audio: { data: 'AA==' } }, finish_reason: null }, stop].map(chunk), stopped, false],
    ['inferred stop', [chunk(role)], { stopReason: 'stop' }, false],
    ['length', [role, { delta: {}, finish_reason: 'length' }].map(chunk), { stopReason: 'length', rawStopReason: 'length' }, false],
    ['empty response snapshot', [created, response('completed')], completed, true, 'openai-responses'],
    ['standalone empty response snapshot', [response('completed')], completed, true, 'openai-responses'],
    ['text beside an empty snapshot', [{ type: 'response.completed', response: {
      ...response('completed').response, output_text: 'Text supplied by the gateway.' } }], completed, false, 'openai-responses'],
    ['reversed response sequence', [{ ...created, sequence_number: 3 }, { ...response('completed'), sequence_number: 2 }],
      completed, false, 'openai-responses'],
    ['ordered response sequence', [{ ...created, sequence_number: 3 }, { ...response('completed'), sequence_number: 4 }],
      completed, true, 'openai-responses'],
    ['conflicting response identity', [{ ...created, response: { ...created.response, id: 'resp-other' } },
      response('completed')], completed, false, 'openai-responses'],
    ['blank response identity', [{ type: 'response.completed', response: { ...response('completed').response, id: '   ' } }],
      completed, false, 'openai-responses'],
    ['missing output snapshot', [{ type: 'response.completed', response: { id: 'resp-blank', object: 'response', status: 'completed' } }],
      completed, false, 'openai-responses'],
    ['text only in the final snapshot', [created, response('completed', [{ type: 'message', role: 'assistant',
      content: [{ type: 'output_text', text: 'A line in the final snapshot.' }] }])], completed, false, 'openai-responses'],
    ['earlier response output', [created, { type: 'response.output_text.delta', delta: 'A line already arrived.' },
      response('completed')], completed, false, 'openai-responses'],
  ]) {
    await t.test(`empty Agent completion with ${name}`, async () => {
      terminal = { events, message, api };
      const before = calls.length;
      const result = await f.http('POST', { ...base, provider, model: modelId, kind: 'agent',
        requestId: `pi-empty-${name.replace(' ', '-')}`, messages: [{ role: 'user', content: input }], tools: [] });
      assert.equal(result.status, 200);
      assert.equal(calls.length, before + 1);
      const last = result.body.at(-1);
      assert.equal(last.complete, false);
      assert.equal(last.dispatched, null);
      assert.equal(last.usage.final_usage, null);
      assert.equal(last.terminal, name === 'length' ? 'max_tokens' : 'provider_error');
      assert.equal(last.error?.code, name === 'length' ? undefined : 'EMPTY_RESPONSE');
      assert.equal(last.emptyResponseCompleted, proved ? true : undefined);
    });
  }
});

integration('full engine distinguishes a completed empty SIWC Agent response from an uncertain stream', async t => {
  const prefix = process.env.DSH_TEST_PREFIX;
  let registerSiwcProvider;
  try {
    process.env.DSH_TEST_PREFIX = process.env.DSH_PREFIX;
    ({ registerSiwcProvider } = await import('../../app/assets/engine/auth/siwc/provider.mjs'));
  } finally {
    if (prefix === undefined) delete process.env.DSH_TEST_PREFIX;
    else process.env.DSH_TEST_PREFIX = prefix;
  }
  const provider = 'openai-siwc', model = 'siwc-test';
  const frame = (type, response) => `data: ${JSON.stringify({ type, response })}\n\n`;
  const empty = frame('response.completed', { status: 'completed', output: [] });
  const calls = [];
  let reply;
  const upstream = createServer(async (req, res) => {
    if (req.url === '/v1/models') {
      res.end(JSON.stringify({ models: [{ slug: model, visibility: 'list', input_modalities: ['text'] }] }));
      return;
    }
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    calls.push(JSON.parse(Buffer.concat(chunks).toString()));
    await reply(res);
  });
  upstream.listen(0, '127.0.0.1'); await once(upstream, 'listening');
  t.after(async () => { upstream.closeAllConnections(); await new Promise(done => upstream.close(done)); });
  const sendUpstream = globalThis.fetch;
  const f = await fixture(t, { configureLlm({ ctx }) {
    registerSiwcProvider({ llm: ctx.llm, oauth: { status: () => ({ signedIn: true }),
      token: async () => 'test-token', replayScope: () => 'test-account' },
      fetch: (url, init) => sendUpstream(`http://127.0.0.1:${upstream.address().port}${new URL(url).pathname}`, init) });
  } });
  f.agent.model.select({ provider, model });
  const { input, ...base } = f.body;
  const agent = { ...base, provider, model, kind: 'agent', messages: [{ role: 'user', content: input }], tools: [] };
  const events = data => res => { res.writeHead(200, { 'content-type': 'text/event-stream' }); res.end(data); };
  for (const [name, respond, code, terminal, proved] of [
    ['empty', events(empty), 'EMPTY_RESPONSE', 'provider_error', true],
    ['empty-output-no-status', events(frame('response.completed', { output: [] })), 'EMPTY_RESPONSE', 'provider_error', true],
    ['missing-body', res => { res.writeHead(204); res.end(); }, 'MALFORMED_RESPONSE', 'provider_error', false],
    ['early-eof', events(frame('response.created', { id: 'resp_1' })), 'STREAM_CLOSED', 'incomplete', false],
    ['unknown-output', events(frame('response.completed', { status: 'completed' })), 'EMPTY_RESPONSE', 'provider_error', false],
    ['unstreamed-output', events(frame('response.completed', { status: 'completed', output: [
      { type: 'message', role: 'assistant', content: [{ type: 'output_text', text: 'terminal only' }] },
    ] })), 'EMPTY_RESPONSE', 'provider_error', false],
    ['upstream-error', events(frame('response.failed', { error: { code: 'EMPTY_RESPONSE' } })), 'EMPTY_RESPONSE', 'provider_error', false],
  ]) {
    await t.test(name, async () => {
      reply = respond;
      const before = calls.length;
      const response = await f.http('POST', { ...agent, requestId: name });
      const finish = response.body.at(-1);
      assert.equal(calls.length, before + 1);
      assert.equal(calls.at(-1).model, model);
      assert.equal(finish.terminal, terminal);
      assert.deepEqual(finish.error, { code });
      assert.equal(finish.complete, false);
      assert.equal(finish.dispatched, null);
      assert.equal(finish.stopReason, null);
      assert.equal(finish.usage.start_usage, null);
      assert.equal(finish.usage.final_usage, null);
      assert.deepEqual(finish.usage.runtime_normalized_usage, []);
      assert.equal(Object.hasOwn(finish.usage, 'emptyResponseCompleted'), false);
      assert.equal(finish.emptyResponseCompleted, proved ? true : undefined);
    });
  }
  reply = events(empty);
  const extraction = await f.http('POST', { ...f.body, provider, model, requestId: 'non-agent' });
  assert.deepEqual(extraction.body.at(-1).error, { code: 'EMPTY_RESPONSE' });
  assert.equal(extraction.body.at(-1).emptyResponseCompleted, undefined);
  await f.send(f.agent, 'ordinary empty response');
  const transcript = f.agent.session.snapshotEvents(f.engine.session.SessionLogOffset(0));
  const error = { code: 'EMPTY_RESPONSE', message: 'OpenAI completed without any output.' };
  assert.deepEqual(transcript.find(e => e.type === 'turn/end').data.reason, { kind: 'error', error });
  assert.deepEqual(transcript.find(e => e.type === 'assistant/attempt').data.stream.map(e => e.chunk),
    [{ type: 'finish', reason: { kind: 'error', failure: error } }]);
  reply = res => { f.agent.model.select(f.route); events(empty)(res); };
  const changed = await f.http('POST', { ...agent, requestId: 'cancelled-selection' });
  assert.equal(changed.body.at(-1).terminal, 'cancelled');
  assert.equal(changed.body.at(-1).emptyResponseCompleted, undefined);
  f.agent.model.select({ provider, model });
  reply = res => { f.agent.dshGoDeleting = true; events(empty)(res); };
  const stale = await f.http('POST', { ...agent, requestId: 'owner-retired' });
  assert.equal(stale.body.at(-1).emptyResponseCompleted, undefined);
});
