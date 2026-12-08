// Owner-run full pinned engine. The real adapter's fetch is intercepted only at
// the synthetic .invalid provider. This test never calls a live model service.
import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer, request } from 'node:http';
import { once } from 'node:events';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { createFixture, requestSystemText, textResponse } from './fixtures/companion-recall-engine.mjs';
import { piAiSse } from './fixtures/companion-auxiliary-source.mjs';
import { createUsage } from '../bridge/dsh-go-bridge/lib/usage.js';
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
  const http = (method, body, route = `${path}?sessionId=${agent.id}`) => new Promise((resolve, reject) => {
    const req = request({ host: '127.0.0.1', port: server.address().port, path: route,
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

for (const [name, before, kind, early] of [
  ['first frame', [], 'rate_limit_error', true],
  ['after a heartbeat', [{ type: 'ping' }], 'overloaded_error', true],
  ['after message start with no usage', [{ type: 'message_start', message: {} }], 'rate_limit_error', false],
  ['after an unknown frame', [{ type: 'provider_extension' }], 'overloaded_error', false],
  ['other provider error', [], 'api_error', false],
]) {
  integration(`maintenance receipt distinguishes an initial provider rejection: ${name}`, async t => {
    const frames = [...before, { type: 'error', error: { type: kind, message: 'synthetic rejection' } }];
    const f = await fixture(t, { transport: () => new Response(frames.map(frame =>
      `data: ${JSON.stringify(frame)}\n\n`).join(''), { headers: { 'content-type': 'text/event-stream' } }) });
    const result = await f.http('POST', { ...f.body, kind: 'consolidate' });
    const finish = result.body.at(-1);
    assert.equal(finish.httpStatus, 200);
    assert.equal(finish.terminal, 'provider_error');
    assert.equal(finish.error.code, kind === 'rate_limit_error' ? 'RATE_LIMIT' : 'SERVER');
    assert.equal(finish.usage.initial_provider_rejection, early ? kind : undefined);
    const replay = await f.http('GET', undefined, `${path}/requests/${f.body.requestId}?instanceId=${f.body.instanceId}`);
    assert.deepEqual(replay.body.finish.usage, finish.usage);
    assert.equal(f.requests.length, 1);
  });
}

for (const shape of ['delta', 'terminal', 'refusal', 'partial', 'split terminal', 'split stream', 'mixed terminal', 'conflicting summary']) {
  integration(`OpenAI Responses screen wording across ${shape} delivery`, async t => {
    const provider = 'COMPANION_RESPONSES', id = 'screen-model';
    const wording = JSON.stringify({ scene: 'reading', salience: 0.9, quip: '灯塔旁那艘小船，我也看见了。' });
    const part = { type: 'output_text', text: wording, annotations: [] };
    const item = { id: 'msg-screen', type: 'message', role: 'assistant', status: 'completed',
      content: shape === 'refusal' ? [{ type: 'refusal', refusal: 'No reading.' }] : [part] };
    const split = shape.startsWith('split') || shape === 'mixed terminal' || shape === 'conflicting summary';
    if (split) {
      const cut = wording.indexOf('小船');
      item.content = [{ ...part, text: wording.slice(0, cut) }, { ...part, text: wording.slice(cut) }];
      if (shape === 'mixed terminal') item.content[1] = { type: 'refusal', refusal: 'No reading.' };
    }
    const response = { id: 'resp-screen', object: 'response', model: id, status: 'completed', output: [item],
      usage: { input_tokens: 12, output_tokens: 8, total_tokens: 20 } };
    if (shape === 'conflicting summary') response.output_text = '另一段话';
    const events = [];
    if (shape === 'delta' || shape === 'split stream') {
      events.push({ type: 'response.output_item.added', output_index: 0, item: { ...item, status: 'in_progress', content: [] } },
        ...item.content.map((block, index) => ({ type: 'response.output_text.delta', output_index: 0,
          item_id: item.id, content_index: index, delta: block.text })),
        { type: 'response.output_item.done', output_index: 0, item });
    }
    if (shape === 'partial') events.push({ type: 'response.output_text.delta', output_index: 0, item_id: item.id,
      content_index: 0, delta: 'unmatched prefix' });
    events.push({ type: 'response.completed', response });

    const f = await fixture(t, {
      transport(req) {
        assert.match(req.url.pathname, /\/responses$/);
        return new Response(events.map(event => `data: ${JSON.stringify(event)}\n\n`).join(''),
          { headers: { 'content-type': 'text/event-stream' } });
      },
      async configureLlm({ ctx, engine, providerOptions }) {
        const { PiAiAdapter } = await engine.load('dsh-llm-pi-ai');
        const { streamSimple } = await import(pathToFileURL(join(process.env.DSH_PREFIX, 'node_modules',
          '@earendil-works/pi-ai/dist/api/openai-responses.js')).href);
        const model = { id, name: id, provider, api: 'openai-responses', baseUrl: providerOptions.baseURL,
          contextWindow: 8192, maxTokens: 128, input: ['text', 'image'], cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } };
        const profiles = new Map([[provider, { modelErrors: new Map(), configuredMaxTokens: new Map(), streamIdleTimeoutMs: 5000 }]]);
        const adapter = new PiAiAdapter({ profiles: () => profiles, resolveApiKey: async () => 'fixture' });
        adapter.snapshot = { profiles, models: { getModel: () => model, streamSimple } };
        ctx.llm.registerAdapter([provider], adapter);
      },
    });
    f.agent.model.select({ provider, model: id });
    const { input, ...common } = f.body;
    const r = await f.http('POST', { ...common, provider, model: id, kind: 'agent',
      messages: [{ role: 'user', content: '读到哪儿了？' }], tools: [] });
    assert.equal(f.requests.length, 1);
    const finish = r.body.at(-1);
    const messages = r.body.filter(event => event.type === 'message');
    if (shape === 'refusal' || shape === 'partial' || shape === 'mixed terminal' || shape === 'conflicting summary') {
      assert.equal(finish.error?.code, 'EMPTY_RESPONSE');
      assert.equal(messages.length, 0);
    } else {
      assert.equal(finish.terminal, 'complete');
      assert.deepEqual(messages.map(event => event.message.content), [[{ type: 'text', text: wording }]]);
      assert.equal(finish.usage.runtime_normalized_usage[0].outputTokens, 8);

      // Screen checks and photo descriptions collect text frames from the image route.
      const image = { mediaType: 'image/jpeg', width: 1, height: 1, data: '/9j/wAALCAABAAEBAREA/9k=' };
      const screen = await f.http('POST', { v: 1, instanceId: common.instanceId, requestId: 'image-check',
        kind: 'screen', provider, model: id, system: '描述这张图片。', input: '画面里有什么？',
        image, maxTokens: 128 }, `${path}/screen`);
      assert.equal(screen.status, 200);
      assert.equal(f.requests.length, 2);
      const parts = f.requests[1].body.input.flatMap(message => message.content);
      assert.equal(parts.find(part => part?.type === 'input_image')?.image_url, `data:image/jpeg;base64,${image.data}`);
      const last = screen.body.at(-1);
      assert.equal(last.terminal, 'complete');
      assert.equal(last.dispatched, true);
      assert.equal(last.usage.runtime_normalized_usage[0].outputTokens, 8);
      assert.equal(screen.body.filter(frame => frame.type === 'text').map(frame => frame.text).join(''), wording);
    }
  });
}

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
  const counts = { input_tokens: 4800, output_tokens: 21, total_tokens: 4821,
    input_tokens_details: { cached_tokens: 31 }, output_tokens_details: { reasoning_tokens: 11 } };
  const reported = { inputTokens: 4769, outputTokens: 21, totalTokens: 4821, cacheReadTokens: 31, reasoningTokens: 11 };
  const response = (type, id, usage, extra = {}) => frame('response.' + type, {
    object: 'response', id, status: type === 'created' ? 'in_progress' : type, output: [],
    ...(type === 'incomplete' ? { incomplete_details: { reason: 'max_output_tokens' } } : {}),
    ...(usage ? { usage } : {}), ...extra,
  });
  for (const [name, wire, code, observation] of [
    ['empty counted', response('completed', 'one', counts), 'EMPTY_RESPONSE', reported],
    ['truncated counted', response('incomplete', 'two', counts), 'SIWC_INCOMPLETE', reported],
    ['sparse correction', response('created', 'three', counts) + response('incomplete', 'three',
      { output_tokens: 0, total_tokens: 4800, output_tokens_details: { reasoning_tokens: 0 } }), 'SIWC_INCOMPLETE',
      { ...reported, outputTokens: 0, totalTokens: 4800, reasoningTokens: 0 }],
    ['separate identity', response('created', 'old', counts) + response('incomplete', 'other', { output_tokens: 7 }),
      'SIWC_INCOMPLETE', { outputTokens: 7 }],
    ['explicit zero', response('completed', 'four', { output_tokens: 0 }), 'EMPTY_RESPONSE', { outputTokens: 0 }],
    ['input only', response('incomplete', 'five', { input_tokens: 300 }), 'SIWC_INCOMPLETE', { inputTokens: 300 }],
    ['cache only', response('incomplete', 'six', { input_tokens_details: { cached_tokens: 15 } }),
      'SIWC_INCOMPLETE', { cacheReadTokens: 15 }],
    ['reasoning exceeds total', response('incomplete', 'usage-a', { total_tokens: 2,
      output_tokens_details: { reasoning_tokens: 9 } }), 'SIWC_INCOMPLETE', { reasoningTokens: 9 }],
    ['cached input exceeds total', response('incomplete', 'usage-b', { total_tokens: 2,
      input_tokens_details: { cached_tokens: 9 } }), 'SIWC_INCOMPLETE', { cacheReadTokens: 9 }],
    ['component sum exceeds total', response('incomplete', 'usage-c', { total_tokens: 10, output_tokens: 7,
      input_tokens_details: { cached_tokens: 9 } }), 'SIWC_INCOMPLETE', { cacheReadTokens: 9, outputTokens: 7 }],
    ['unusable cache split', response('incomplete', 'usage-d', { input_tokens: 146, output_tokens: 9,
      input_tokens_details: { cached_tokens: -3 } }), 'SIWC_INCOMPLETE', { outputTokens: 9 }],
    ...['broken', ['invalid']].map(details => [
      'malformed cache details replace the previous split ' + (Array.isArray(details) ? 'array' : 'string'),
      response('created', 'split', { input_tokens: 100, input_tokens_details: { cached_tokens: 4 } })
        + response('incomplete', 'split', { input_tokens: 120, input_tokens_details: details, output_tokens: 9 }),
      'SIWC_INCOMPLETE', { outputTokens: 9 },
    ]),
    ['sparse terminal after a malformed split',
      response('created', 'sparse', { input_tokens: 100, input_tokens_details: { cached_tokens: 4 } })
        + response('in_progress', 'sparse', { input_tokens: 120, input_tokens_details: 'invalid' })
        + response('incomplete', 'sparse', { output_tokens: 9 }),
      'SIWC_INCOMPLETE', { outputTokens: 9 }],
    ['corrected split after a malformed split',
      response('created', 'repair', { input_tokens: 100, input_tokens_details: { cached_tokens: 4, cache_write_tokens: 8 } })
        + response('in_progress', 'repair', { input_tokens: 120, input_tokens_details: 'invalid' })
        + response('incomplete', 'repair', { input_tokens_details: { cached_tokens: 2 }, output_tokens: 9 }),
      'SIWC_INCOMPLETE', { inputTokens: 118, cacheReadTokens: 2, outputTokens: 9 }],
    ['null later split keeps reported counters',
      response('created', 'missing', { input_tokens: 100, input_tokens_details: { cached_tokens: 4 } })
        + response('incomplete', 'missing', { input_tokens: 120, input_tokens_details: null, output_tokens: 9 }),
      'SIWC_INCOMPLETE', { inputTokens: 116, cacheReadTokens: 4, outputTokens: 9 }],
    ['empty without counts', response('completed', 'seven'), 'EMPTY_RESPONSE', null],
    ['truncated without counts', response('incomplete', 'eight'), 'SIWC_INCOMPLETE', null],
    ['invalid counters', response('incomplete', 'nine', { input_tokens: -1, output_tokens: '5', total_tokens: 3.5 }),
      'SIWC_INCOMPLETE', null],
    ['failed without terminal evidence', frame('response.failed', { error: { code: 'EMPTY_RESPONSE' }, usage: counts }),
      'EMPTY_RESPONSE', null],
    ['early end', response('created', 'ten', counts), 'STREAM_CLOSED', reported],
    ['early end without counts', response('created', 'unknown'), 'STREAM_CLOSED', null],
    ['early end after zero', response('in_progress', 'zero', { output_tokens: 0 }),
      'STREAM_CLOSED', { outputTokens: 0 }],
    ['early end after a different response', response('created', 'old', counts) + response('created', 'new'),
      'STREAM_CLOSED', null],
  ]) {
    await t.test(name, async () => {
      reply = events(wire);
      const before = calls.length;
      const result = await f.http('POST', { ...agent, requestId: 'usage-' + name.replaceAll(' ', '-') });
      const finish = result.body.at(-1);
      assert.equal(calls.length, before + 1);
      assert.equal(finish.complete, false);
      assert.equal(finish.dispatched, null);
      assert.equal(finish.error.code, code);
      assert.equal(finish.terminal, code === 'STREAM_CLOSED' ? 'incomplete' : 'provider_error');
      assert.equal(finish.emptyResponseCompleted, name.startsWith('empty ') || name === 'explicit zero' ? true : undefined);
      assert.equal(finish.usage.start_usage, null);
      assert.equal(finish.usage.final_usage, null);
      assert.equal(result.body.some(event => event.type === 'message'), false);
      const expected = observation === null ? [] : [observation];
      assert.deepEqual(result.body.filter(event => event.type === 'runtime-usage').map(event => event.usage), expected);
      assert.deepEqual(finish.usage.runtime_normalized_usage, expected);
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
  const { agent: ordinary } = await f.createAgent('SIWC_ORDINARY_USAGE', { options: { provider, model } });
  const ordinaryInstance = f.promptContext.info(ordinary).instanceId;
  const terminalFrame = (id, type, usage) => frame('response.' + type, { id, status: type, output: [],
    ...(type === 'incomplete' ? { incomplete_details: { reason: 'max_output_tokens' } } : {}),
    ...(usage ? { usage } : {}) });
  const bill = { input_tokens: 4800, output_tokens: 21, total_tokens: 4821,
    input_tokens_details: { cached_tokens: 31 }, output_tokens_details: { reasoning_tokens: 11 } };
  const normalized = { inputTokens: 4769, outputTokens: 21, totalTokens: 4821, cacheReadTokens: 31, reasoningTokens: 11 };
  const firstTerminal = terminalFrame('ordinary-1', 'completed', bill);
  for (const [name, stream, code, expected] of [
    ['empty', firstTerminal, 'EMPTY_RESPONSE', [normalized]],
    ['truncated', terminalFrame('ordinary-2', 'incomplete', bill), 'SIWC_INCOMPLETE', [normalized]],
    ['unreported', terminalFrame('ordinary-3', 'incomplete'), 'SIWC_INCOMPLETE', []],
    ['explicit zero', terminalFrame('ordinary-4', 'completed', { output_tokens: 0 }), 'EMPTY_RESPONSE', [{ outputTokens: 0 }]],
    ['duplicate terminal', firstTerminal + terminalFrame('ordinary-1', 'completed', { output_tokens: 999 }),
      'EMPTY_RESPONSE', [normalized]],
    ['early end', frame('response.created', { id: 'ordinary-5', status: 'in_progress', usage: bill }), 'STREAM_CLOSED', [normalized]],
    ['early end without counts', frame('response.created', { id: 'ordinary-6', status: 'in_progress' }), 'STREAM_CLOSED', []],
    ['early end after zero', frame('response.in_progress', { id: 'ordinary-7', status: 'in_progress', usage: { output_tokens: 0 } }),
      'STREAM_CLOSED', [{ outputTokens: 0 }]],
  ]) {
    await t.test('ordinary receipt ' + name, async () => {
      reply = events(stream);
      const before = calls.length, sessionId = ordinary.id, requestId = 'ordinary-' + name.replaceAll(' ', '-');
      const prepared = f.promptContext.prepare(ordinary, { v: 1, instanceId: ordinaryInstance, sessionId, requestId,
        events: [], phoneMemory: { archiveId: 'PHONE_ARCHIVE', controlRevision: 0, historyAfterSeq: 0,
          block: '{"type":"companion_memory","version":2,"scope":"real","items":[]}' } });
      assert.equal(prepared.chatUsage, true);
      ordinary.followup(f.engine.llm.createUserMessage({ source: { kind: 'user', rpcId: requestId },
        content: [{ type: 'text', text: 'Ordinary question' }] }));
      await ordinary.whenIdle();
      assert.equal(calls.length, before + 1);
      const query = new URLSearchParams({ instanceId: ordinaryInstance, sessionId, requestId });
      const response = await f.http('GET', undefined, '/dsh-go/v1/companion/usage?' + query);
      assert.equal(response.status, 200);
      const snapshot = response.body, [receipt] = snapshot.receipts;
      assert.equal(snapshot.receipts.length, 1);
      assert.equal(snapshot.physicalRequests, null);
      assert.equal(receipt.phase, 'finished');
      assert.equal(receipt.errorCode, code);
      assert.equal(receipt.complete, false);
      assert.equal(receipt.usage.start_usage, null);
      assert.equal(receipt.usage.final_usage, null);
      assert.deepEqual(receipt.usage.runtime_normalized_usage, expected);
      const transcript = ordinary.session.snapshotEvents(f.engine.session.SessionLogOffset(0));
      const attempt = transcript.findLast(e => e.type === 'assistant/attempt');
      assert.deepEqual(attempt.data.stream.map(event => event.chunk.type), ['finish']);
      assert.equal(attempt.data.stream[0].chunk.reason.failure.code, code);
    });
  }
  reply = res => { f.agent.model.select(f.route); events(empty)(res); };
  const changed = await f.http('POST', { ...agent, requestId: 'cancelled-selection' });
  assert.equal(changed.body.at(-1).terminal, 'cancelled');
  assert.equal(changed.body.at(-1).emptyResponseCompleted, undefined);
  f.agent.model.select({ provider, model });
  reply = res => { f.agent.dshGoDeleting = true; events(empty)(res); };
  const stale = await f.http('POST', { ...agent, requestId: 'owner-retired' });
  assert.equal(stale.body.at(-1).emptyResponseCompleted, undefined);
});

integration('full engine marks only a completed, content-free Anthropic Messages stream', async t => {
  const provider = 'auxiliary-anthropic', model = 'synthetic-messages';
  const frame = (type, body = {}, title = type) => `event: ${title}\ndata: ${JSON.stringify({ type, ...body })}\n\n`;
  const start = (content = []) => frame('message_start', { message: { type: 'message', id: 'msg_fixture',
    role: 'assistant', model, content, stop_reason: null, stop_sequence: null, usage: { input_tokens: 9, output_tokens: 0 } } });
  const delta = (stop_reason, usage) => frame('message_delta', { delta: { stop_reason, stop_sequence: null }, usage });
  const stop = frame('message_stop');
  const end = delta('end_turn', { output_tokens: 0 });
  const unknown = frame('content_block_start', { index: 0, content_block: { type: 'future_output', value: 'other' } })
    + frame('content_block_stop', { index: 0 });
  let wire, status = 200, contentType = 'text/event-stream';
  const posts = [];
  const peer = createServer(async (req, res) => {
    const bytes = [];
    for await (const part of req) bytes.push(part);
    posts.push({ path: new URL(req.url, 'http://localhost').pathname, body: JSON.parse(Buffer.concat(bytes)) });
    res.writeHead(status, contentType ? { 'content-type': contentType } : {});
    res.end(wire);
  });
  peer.listen(0, '127.0.0.1'); await once(peer, 'listening');
  t.after(async () => { peer.closeAllConnections(); await new Promise(done => peer.close(done)); });
  const origin = `http://127.0.0.1:${peer.address().port}`;
  const network = globalThis.fetch;
  const f = await fixture(t, { async configureLlm({ ctx, engine }) {
    const plugin = await engine.load('dsh-llm-pi-ai');
    ctx.provide('credentials', { resolve: async () => ({ value: 'local-test-credential' }) });
    plugin.apply(ctx, plugin.Config({ providers: { [provider]: { api: 'anthropic-messages', baseURL: origin,
      apiKeyEnv: 'FIXTURE_ANTHROPIC', models: [{ id: model, input: ['text'], contextWindow: 8192, maxTokens: 256 }] } } }));
  } });
  const fixtureFetch = globalThis.fetch;
  globalThis.fetch = (input, init) => {
    const url = new URL(typeof input === 'string' || input instanceof URL ? input : input.url);
    return (url.origin === origin ? network : fixtureFetch)(input, init);
  };
  f.agent.model.select({ provider, model });
  const { input, ...base } = f.body;
  const agent = { ...base, provider, model, kind: 'agent', messages: [{ role: 'user', content: input }], tools: [] };
  const marked = [];
  for (const [name, events, code] of [
    ['empty', start() + end + stop, 'EMPTY_RESPONSE'],
    ['nonzero usage', start() + frame('ping') + delta('end_turn', { output_tokens: 3 }) + stop, 'EMPTY_RESPONSE'],
    ['no final usage', start() + delta('end_turn') + stop, 'EMPTY_RESPONSE'],
    ['second message', start() + end + stop + start() + end + stop, 'EMPTY_RESPONSE'],
    ['content after stop', start() + end + stop + unknown, 'EMPTY_RESPONSE'],
    ['orphan delta', start() + frame('content_block_delta', { index: 0, delta: { type: 'text_delta', text: 'Book' } }) + end + stop, 'EMPTY_RESPONSE'],
    ['new SSE event with content', start() + frame('future_content', { text: 'Book' }) + end + stop, 'EMPTY_RESPONSE'],
    ['misnamed start', start().replace('event: message_start', 'event: content_block_stop') + end + stop, 'EMPTY_RESPONSE'],
    ['content labeled ping', start() + frame('content_block_start', { index: 0, content_block: { type: 'text', text: 'Book' } }, 'ping') + end + stop, 'EMPTY_RESPONSE'],
    ['hidden content after stop', start() + end + stop + frame('content_block_start', { index: 0, content_block: { type: 'text', text: 'Book' } }, 'ping'), 'EMPTY_RESPONSE'],
    ['initial text', start([{ type: 'text', text: 'The book is open.' }]) + end + stop, 'EMPTY_RESPONSE'],
    ['unknown block', start() + unknown + end + stop, 'EMPTY_RESPONSE'],
    ['missing message stop', start() + end, 'TRANSPORT'],
    ['missing end turn', start() + stop, 'TRANSPORT'],
    ['refusal', start() + delta('refusal') + stop, 'PI_AI_ERROR'],
  ]) {
    wire = events;
    const count = posts.length;
    const result = await f.http('POST', { ...agent, requestId: name.replaceAll(' ', '-') });
    assert.equal(result.status, 200, name);
    assert.equal(posts.length, count + 1, name);
    assert.equal(posts.at(-1).path, '/v1/messages', name);
    assert.equal(posts.at(-1).body.stream, true, name);
    const finish = result.body.at(-1);
    assert.equal(finish.type, 'finish', name);
    assert.equal(finish.terminal, 'provider_error', name);
    assert.equal(finish.error.code, code, name);
    assert.equal(finish.dispatched, null, name);
    if (finish.emptyResponseCompleted === true) marked.push(name);
  }
  assert.deepEqual(marked, ['empty', 'nonzero usage', 'no final usage']);
  const reject = kind => frame('error', { error: { type: kind, message: 'Synthetic provider message' } });
  for (const [name, httpStatus, events, expected] of [
    ['initial limit', 200, frame('error', { request_id: 'provider-id', error: { type: 'rate_limit_error', message: 'Busy' } }), 'rate_limit_error'],
    ['nullable request identifier', 200, frame('error', { request_id: null, error: { type: 'overloaded_error', message: 'Busy' } }), 'overloaded_error'],
    ['documented error detail', 200, frame('error', { error: { type: 'rate_limit_error', message: 'Rate limited',
      details: { error_code: 'enforced_spend_limit_reached' } } }), 'rate_limit_error'],
    ['detail with unrelated evidence', 200, frame('error', { error: { type: 'rate_limit_error', message: 'Busy',
      details: { error_code: 'enforced_spend_limit_reached', usage: { input_tokens: 1 } } } })],
    ['heartbeat then overload', 200, ': keepalive\n\n' + frame('ping') + frame('ping') + reject('overloaded_error'), 'overloaded_error'],
    ['started', 200, start() + reject('rate_limit_error')],
    ['unknown event', 200, frame('extension') + reject('overloaded_error')],
    ['unknown unnamed data', 200, 'data: {}\n\n' + reject('overloaded_error')],
    ['nonempty ping', 200, frame('ping', { text: 'part' }) + reject('rate_limit_error')],
    ['invalid ping', 200, 'event: ping\ndata: {\n\n' + reject('overloaded_error')],
    ['wrong ping envelope', 200, frame('content_block_delta', {}, 'ping') + reject('overloaded_error')],
    ['wrong error envelope', 200, frame('other', { error: { type: 'overloaded_error', message: 'Busy' } }, 'error')],
    ['error alongside output', 200, frame('error', { content: 'part', error: { type: 'overloaded_error', message: 'Busy' } })],
    ['unrecognized nested error evidence', 200, frame('error', { error: { type: 'rate_limit_error', message: 'Busy', usage: { input_tokens: 1 } } })],
    ['missing error message', 200, frame('error', { error: { type: 'rate_limit_error' } })],
    ['incomplete final block', 200, reject('rate_limit_error').trimEnd()],
    ['unterminated with single newline', 200, reject('overloaded_error').trimEnd() + '\n'],
    ['malformed error', 200, 'event: error\ndata: {\n\n'],
    ['message alone', 200, frame('error', { error: { type: 'api_error', message: 'overloaded_error' } })],
    ['wrong content type', 200, reject('rate_limit_error')],
    ['missing content type', 200, reject('overloaded_error')],
    ['different response status', 201, reject('rate_limit_error')],
    ['HTTP error response', 400, reject('overloaded_error')],
  ]) await t.test('Anthropic Messages provider rejection: ' + name, async () => {
    status = httpStatus;
    contentType = name === 'wrong content type' ? 'application/json'
      : name === 'missing content type' ? null : 'text/event-stream; charset=utf-8';
    wire = events;
    const requestId = 'maintenance-' + name.replaceAll(' ', '-');
    const count = posts.length;
    const result = await f.http('POST', { ...f.body, provider, model, requestId, kind: 'consolidate' });
    assert.equal(result.status, 200);
    const finish = result.body.at(-1);
    assert.equal(finish.complete, false);
    assert.notEqual(finish.dispatched, false);
    assert.equal(finish.usage.initial_provider_rejection, expected);
    if (expected) {
      assert.equal(finish.terminal, 'provider_error');
      assert.equal(finish.httpStatus, 200);
      assert.equal(finish.usage.http_status, 200);
    }
    assert.equal(finish.usage.input_uncached, null);
    assert.equal(finish.usage.output_tokens, null);
    const replay = await f.http('GET', undefined, `${path}/requests/${requestId}?instanceId=${f.body.instanceId}`);
    assert.equal(replay.status, 200);
    assert.deepEqual(replay.body.finish, finish);
    assert.equal(posts.length, count + 1);
  });
});

async function geminiStreamFixture(t, provider) {
  const model = 'gemini-2.5-flash';
  let chunks;
  const posts = [];
  const upstream = createServer(async (req, res) => {
    const bytes = [];
    for await (const part of req) bytes.push(part);
    posts.push({ path: new URL(req.url, 'http://localhost').pathname, body: JSON.parse(Buffer.concat(bytes)) });
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    for (const chunk of chunks) res.write('data: ' + JSON.stringify(chunk) + '\n\n');
    res.end();
  });
  upstream.listen(0, '127.0.0.1'); await once(upstream, 'listening');
  t.after(async () => { upstream.closeAllConnections(); await new Promise(done => upstream.close(done)); });
  const origin = `http://127.0.0.1:${upstream.address().port}`;
  const network = globalThis.fetch;
  const f = await fixture(t, { async configureLlm({ ctx, engine }) {
    const plugin = await engine.load('dsh-llm-pi-ai');
    ctx.provide('credentials', { resolve: async () => ({ value: 'local-test-credential' }) });
    plugin.apply(ctx, plugin.Config({ providers: { [provider]: { baseURL: origin + '/v1', apiKeyEnv: 'FIXTURE_GEMINI',
      models: [{ id: model, input: ['text'], contextWindow: 8192, maxTokens: 256 }] } } }));
  } });
  const fixtureFetch = globalThis.fetch;
  globalThis.fetch = (input, init) => {
    const url = new URL(typeof input === 'string' || input instanceof URL ? input : input.url);
    return (url.origin === origin ? network : fixtureFetch)(input, init);
  };
  f.agent.model.select({ provider, model });
  const { input, ...base } = f.body;
  const request = { ...base, provider, model, kind: 'agent', messages: [{ role: 'user', content: input }], tools: [] };
  return async (name, frames) => {
    chunks = frames;
    const count = posts.length;
    const requestId = name.replaceAll(' ', '-');
    const result = await f.http('POST', { ...request, requestId });
    assert.equal(result.status, 200, name);
    assert.equal(posts.length, count + 1, name);
    assert.match(posts.at(-1).path, /\/models\/gemini-2\.5-flash:streamGenerateContent$/, name);
    assert.ok(posts.at(-1).body.contents.length, name);
    return result.body.at(-1);
  };
}

integration('a single empty Gemini candidate paces the next screen observation', async t => {
  const send = await geminiStreamFixture(t, 'google');
  const packet = (candidates, extra = {}) => ({ candidates, ...extra });
  const candidate = (parts, finishReason = 'STOP') => ({ index: 0, content: { role: 'model', parts }, finishReason });
  const empty = packet([candidate([])]);
  const usage = { promptTokenCount: 9, candidatesTokenCount: 3, totalTokenCount: 12 };
  const marked = [];
  for (const [name, stream, terminal, code] of [
    ['empty', [empty], 'provider_error', 'EMPTY_RESPONSE'],
    ['reported usage', [packet([candidate([])], { usageMetadata: usage })], 'provider_error', 'EMPTY_RESPONSE'],
    ['open then stop', [packet([candidate([], null)]), empty], 'provider_error', 'EMPTY_RESPONSE'],
    ['final usage only', [empty, packet([], { usageMetadata: usage })], 'provider_error', 'EMPTY_RESPONSE'],
    ['switched response', [packet([candidate([], null)], { responseId: 'original' }),
      packet([candidate([])], { responseId: 'different' })], 'provider_error', 'EMPTY_RESPONSE'],
    ['blocked prompt', [packet([candidate([])], { promptFeedback: { blockReason: 'SAFETY' } })], 'provider_error', 'EMPTY_RESPONSE'],
    ['candidate blocked', [packet([{ ...candidate([]), safetyRatings: [{ category: 'HARM_CATEGORY_HARASSMENT', blocked: true }] }])], 'provider_error', 'EMPTY_RESPONSE'],
    ['chosen token', [packet([{ ...candidate([]), logprobsResult: { chosenCandidates: [
      { token: 'Book', tokenId: 100, logProbability: -0.1 }] } }])], 'provider_error', 'EMPTY_RESPONSE'],
    ['zero decoding steps', [packet([{ ...candidate([]), logprobsResult: { chosenCandidates: [], topCandidates: [] } }])], 'provider_error', 'EMPTY_RESPONSE'],
    ['average token score', [packet([{ ...candidate([]), avgLogprobs: -0.25 }])], 'provider_error', 'EMPTY_RESPONSE'],
    ['zero average with zero steps', [packet([{ ...candidate([]), avgLogprobs: 0,
      logprobsResult: { chosenCandidates: [], topCandidates: [] } }])], 'provider_error', 'EMPTY_RESPONSE'],
    ['score before stop', [packet([{ ...candidate([], null), avgLogprobs: -0.5 }]), empty], 'provider_error', 'EMPTY_RESPONSE'],
    ['text with a score', [packet([{ ...candidate([{ text: 'The page turned.' }]), avgLogprobs: -0.25 }])], 'complete', undefined],
    ['prior media', [packet([candidate([{ inlineData: { mimeType: 'audio/wav', data: 'AA==' } }], null)]), empty], 'provider_error', 'EMPTY_RESPONSE'],
    ['binary', [packet([candidate([{ inlineData: { mimeType: 'audio/wav', data: 'AA==' } }])])], 'provider_error', 'EMPTY_RESPONSE'],
    ['second candidate', [packet([candidate([]), { ...candidate([{ text: 'The page turned.' }]), index: 1 }])], 'provider_error', 'EMPTY_RESPONSE'],
    ['no content', [packet([{ index: 0, finishReason: 'STOP' }])], 'provider_error', 'EMPTY_RESPONSE'],
    ['duplicate stop', [empty, empty], 'provider_error', 'EMPTY_RESPONSE'],
    ['incomplete', [packet([candidate([], null)])], 'provider_error', 'TRANSPORT'],
    ['safety', [packet([candidate([], 'SAFETY')])], 'provider_error', 'PI_AI_ERROR'],
    ['output limit', [packet([candidate([], 'MAX_TOKENS')])], 'max_tokens', undefined],
    ['empty text part', [packet([candidate([{ text: '' }])])], 'complete', undefined],
    ['normal text', [packet([candidate([{ text: 'The page turned.' }])])], 'complete', undefined],
  ]) {
    const finish = await send(name, stream);
    assert.equal(finish.type, 'finish', name);
    assert.equal(finish.terminal, terminal, name);
    assert.equal(finish.error?.code, code, name);
    if (finish.emptyResponseCompleted === true) marked.push(name);
  }
  assert.deepEqual(marked, ['empty', 'reported usage', 'open then stop', 'final usage only', 'zero decoding steps']);
});

for (const provider of ['google', 'google-vertex']) {
  integration(provider + ' keeps counters from the same Gemini response', async t => {
    const send = await geminiStreamFixture(t, provider);
    const full = { promptTokenCount: 30, cachedContentTokenCount: 8, candidatesTokenCount: 7,
      thoughtsTokenCount: 2, totalTokenCount: 39 };
    const reported = { inputTokens: 22, cacheReadTokens: 8, cacheWriteTokens: 0, outputTokens: 9 };
    const cases = [
      ['repeated snapshot', full, full, reported, 39],
      ['split counts', { promptTokenCount: 30, cachedContentTokenCount: 8, candidatesTokenCount: 7 },
        { thoughtsTokenCount: 2, totalTokenCount: 39 }, reported, 39],
      ['output first', { candidatesTokenCount: 7, thoughtsTokenCount: 2, totalTokenCount: 39 },
        { promptTokenCount: 30, cachedContentTokenCount: 8 }, reported, 39],
      ['revised counts', full, { candidatesTokenCount: 5, cachedContentTokenCount: 4, totalTokenCount: 37 },
        { ...reported, inputTokens: 26, cacheReadTokens: 4, outputTokens: 7 }, 37],
      ['revised to zero', full, { candidatesTokenCount: 0, thoughtsTokenCount: 0, totalTokenCount: 30 },
        { ...reported, outputTokens: 0 }, 30],
      ['later null', full, { promptTokenCount: null, cachedContentTokenCount: null, thoughtsTokenCount: null },
        reported, 39],
      ['only cache observed', { cachedContentTokenCount: 8 }, {}, { cacheReadTokens: 8 }, 0],
      ['response identity changed', full, { candidatesTokenCount: 1 }, { outputTokens: 1 }, 0, 'two'],
      ['first observed zero', {}, { candidatesTokenCount: 0 }, { outputTokens: 0 }, 0],
      ['absent', undefined, {}, {}, 0],
    ];
    for (const [name, early, late, expected, total, lastId = 'one'] of cases) await t.test(name, async () => {
      const finish = await send(name, [
        { responseId: 'one', candidates: [{ index: 0, content: { role: 'model', parts: [{ text: 'A bird.' }] } }],
          usageMetadata: early },
        { responseId: lastId, candidates: [{ index: 0, finishReason: 'STOP' }], usageMetadata: late },
      ]);
      assert.equal(finish.terminal, 'complete');
      const [usage] = finish.usage.runtime_normalized_usage;
      assert.deepEqual(usage.reported, expected);
      assert.deepEqual([usage.inputTokens, usage.cacheReadTokens ?? 0, usage.outputTokens, usage.totalTokens],
        [expected.inputTokens ?? 0, expected.cacheReadTokens ?? 0, expected.outputTokens ?? 0, total]);
      assert.equal(finish.usage.output_tokens, null);
    });
  });
}

async function piAiScreenFixture(t, api) {
  let wire;
  const provider = 'compatible-screen', model = 'chosen-piai-model';
  const f = await fixture(t, {
    transport: () => new Response(wire, { headers: { 'content-type': 'text/event-stream' } }),
    async configureLlm({ ctx, engine, providerOptions }) {
      const plugin = await engine.load('dsh-llm-pi-ai');
      ctx.provide('credentials', { resolve: async () => ({ value: 'local-test-credential' }) });
      plugin.apply(ctx, plugin.Config({ providers: { [provider]: { api, baseURL: providerOptions.baseURL,
        apiKeyEnv: 'FIXTURE_SCREEN', models: [{ id: model, input: ['text', 'image'], contextWindow: 8192, maxTokens: 256 }] } } }));
    },
  });
  const image = { mediaType: 'image/jpeg', width: 1, height: 1, data: '/9j/wAALCAABAAEBAREA/9k=' };
  return async (name, rows, checkSaved = false) => {
    wire = rows.map(row => (api === 'anthropic-messages' ? 'event: ' + row.type + '\n' : '')
      + `data: ${JSON.stringify(row)}\n\n`).join('') + (api === 'openai-completions' ? 'data: [DONE]\n\n' : '');
    const before = f.requests.length;
    const result = await f.http('POST', { v: 1, instanceId: f.body.instanceId, requestId: name.replaceAll(' ', '-'),
      kind: 'screen', provider, model, system: 'Describe the picture.', input: 'What changed?', image, maxTokens: 128 }, path + '/screen');
    assert.equal(f.requests.length, before + 1);
    assert.equal(result.status, 200);
    if (checkSaved) {
      const saved = await f.http('GET', undefined, path + '/requests/' + name.replaceAll(' ', '-') + '?instanceId=' + f.body.instanceId);
      assert.equal(saved.status, 200);
      assert.deepEqual(saved.body.finish.usage.runtime_normalized_usage, result.body.at(-1).usage.runtime_normalized_usage);
    }
    return result.body;
  };
}

integration('OpenAI Completions receipts distinguish reported cache counts from missing details', async t => {
  const send = await piAiScreenFixture(t, 'openai-completions');
  const packet = { id: 'cache-details', object: 'chat.completion.chunk', created: 1, model: 'chosen-piai-model' };
  const bill = { prompt_tokens: 11, completion_tokens: 2, total_tokens: 13 };
  for (const [name, details, reported, split] of [
    ['omitted', {}, {}, 0],
    ['empty details', { prompt_tokens_details: {} }, {}, 0],
    ['explicit zero read', { prompt_tokens_details: { cached_tokens: 0 } }, { cacheReadTokens: 0 }, 0],
    ['explicit zero write', { prompt_tokens_details: { cache_write_tokens: 0 } }, { cacheWriteTokens: 0 }, 0],
    ['both zeros', { prompt_tokens_details: { cached_tokens: 0, cache_write_tokens: 0 } }, { cacheReadTokens: 0, cacheWriteTokens: 0 }, 1],
    ['two known fields', { prompt_tokens_details: { cached_tokens: 7, cache_write_tokens: 1 } }, { cacheReadTokens: 7, cacheWriteTokens: 1 }, 1],
    ['compatible read', { prompt_cache_hit_tokens: 7 }, { cacheReadTokens: 7 }, 0],
    ['compatible cached', { cached_tokens: 7 }, { cacheReadTokens: 7 }, 0],
  ]) await t.test(name, async () => {
    for (const mode of ['reply', 'empty', 'cut']) {
      const rows = [{ ...packet, choices: [{ index: 0, delta: mode === 'reply' ? { content: 'A bird.' } : {}, finish_reason: null }],
        usage: { ...bill, ...details } }];
      if (mode !== 'cut') rows.push({ ...packet, choices: [{ index: 0, delta: {}, finish_reason: 'stop' }] });
      const frames = await send('cache ' + mode + ' ' + name, rows, true);
      const finish = frames.at(-1), [usage] = finish.usage.runtime_normalized_usage;
      assert.equal(finish.terminal, mode === 'reply' ? 'complete' : 'provider_error');
      assert.deepEqual(frames.find(frame => frame.type === 'runtime-usage').usage, usage);
      assert.deepEqual(usage.reported, { inputTokens: 11 - (reported.cacheReadTokens ?? 0) - (reported.cacheWriteTokens ?? 0),
        outputTokens: 2, ...reported });
      const ledger = createUsage(() => Date.UTC(2026, 11, 7, 12));
      ledger.pull(true);
      ledger.observe({ type: 'assistant/message', data: { usage, interrupted: mode !== 'reply' } });
      const day = ledger.pull(true).days['2026-12-07'];
      assert.equal(day.values[mode === 'reply' ? 0 : 8], 11);
      assert.equal(day.values[7], mode === 'reply' ? split : 0);
    }
  });
  for (const [name, early, late, expected] of [
    ['separate cache observation', { prompt_tokens_details: { cached_tokens: 7 } }, { completion_tokens: 2 }, { cacheReadTokens: 7, outputTokens: 2 }],
    ['later explicit zero', { cached_tokens: 7 }, { prompt_tokens_details: { cached_tokens: 0 } }, { cacheReadTokens: 0 }],
    ['null preserves earlier write', { prompt_tokens_details: { cache_write_tokens: 3 } }, { prompt_tokens_details: { cache_write_tokens: null } }, { cacheWriteTokens: 3 }],
    ['no cache observation', {}, { completion_tokens: 2 }, { outputTokens: 2 }],
  ]) await t.test(name, async () => {
    const frames = await send(name, [early, late].map(usage => ({ ...packet, choices: [], usage })), true);
    const finish = frames.at(-1);
    assert.equal(finish.terminal, 'provider_error');
    assert.deepEqual(finish.usage.runtime_normalized_usage[0].reported, expected);
  });
});

for (const api of ['openai-completions', 'openai-responses']) {
  integration(api + ' preserves observed screen usage across nullable snapshots', async t => {
    const send = await piAiScreenFixture(t, api);
    const chat = api === 'openai-completions';
    const input = chat ? 'prompt_tokens' : 'input_tokens', output = chat ? 'completion_tokens' : 'output_tokens';
    const known = { [input]: 15, [output]: 7 };
    const cached = { ...known, [input + '_details']: { cached_tokens: 3 } };
    const cases = [
      ['same values', known, known, 15, 7],
      ['omitted counts', known, {}, 15, 7],
      ['nullable counts', known, { [input]: null, [output]: null }, 15, 7],
      ['null without previous counts', {}, { [input]: null, [output]: null }, undefined, undefined],
      ['explicit zeros', known, { [input]: 0, [output]: 0 }, 0, 0],
      ['invalid counts', known, { [input]: -3, [output]: -2 }, -1, -1],
      ['valid correction after invalid counts', { [input]: -3, [output]: -2 }, known, 15, 7],
      ['anonymous terminal without usage', known, undefined, chat ? 15 : undefined, chat ? 7 : undefined, 'terminal'],
      ['anonymous intermediate without usage', known, { [output]: null },
        chat ? 15 : undefined, chat ? 7 : undefined, 'intermediate'],
      ['named replacement without usage', known, undefined, undefined, undefined, 'replacement'],
      ['only replacement output', known, { [output]: 2 }, undefined, 2, 'replacement-middle'],
      ['return to first id with input', cached, { [input]: 13 }, 13, undefined, 'returning'],
      ['return to first id with output', cached, { [output]: 2 }, undefined, 2, 'returning'],
      ['all absent', undefined, undefined, undefined, undefined],
    ];
    for (const [name, early, late, expectedInput, expectedOutput, identity] of cases) await t.test(name, async () => {
      const rows = (await piAiSse(api).text()).split('\n').filter(line => line.startsWith('data: {'))
        .map(line => JSON.parse(line.slice(6)));
      (chat ? rows[0] : rows[0].response).usage = early;
      const final = chat ? rows.at(-1) : rows.at(-1).response;
      final.usage = late;
      if (identity === 'terminal') delete final.id;
      if (identity === 'replacement' || identity === 'replacement-middle') final.id = 'replacement';
      if (identity === 'replacement-middle' || identity === 'returning') {
        rows.splice(1, 0, chat ? { id: 'replacement', object: 'chat.completion.chunk', choices: [] }
          : { type: 'response.in_progress', response: { id: 'replacement', status: 'in_progress' } });
      }
      if (identity === 'intermediate') {
        rows.splice(1, 0, chat ? { object: 'chat.completion.chunk', choices: [] }
          : { type: 'response.in_progress', response: { status: 'in_progress' } });
      }
      const frames = await send(name, rows);
      assert.equal(frames.filter(frame => frame.type === 'text').map(frame => frame.text).join(''), 'PI_AI_SOURCE_REPLY');
      const finish = frames.at(-1);
      assert.equal(finish.terminal, 'complete');
      assert.equal(finish.usage.output_tokens, null);
      const [usage] = finish.usage.runtime_normalized_usage;
      assert.deepEqual([usage.reported.inputTokens, usage.reported.outputTokens], [expectedInput, expectedOutput]);
      if (identity === 'replacement' || identity === 'returning') {
        assert.deepEqual([usage.inputTokens, usage.cacheReadTokens ?? 0, usage.outputTokens],
          [expectedInput ?? 0, 0, expectedOutput ?? 0]);
      }
      const ledger = createUsage(() => Date.parse('2026-12-07T12:00:00Z'));
      ledger.pull(true);
      ledger.observe({ type: 'assistant/message', data: { usage } });
      const day = ledger.pull(true).days['2026-12-07'];
      assert.equal(day.values[0], Math.max(expectedInput ?? 0, 0));
      assert.equal(day.values[1], Math.max(expectedOutput ?? 0, 0));
      assert.equal(day.counts[expectedOutput === undefined ? 9 : expectedOutput < 0 ? 10 : expectedOutput === 0 ? 7 : 6], 1);
    });
  });
}

integration('interrupted OpenAI Responses screen calls retain observed usage without completing the answer', async t => {
  const send = await piAiScreenFixture(t, 'openai-responses');
  const frame = (phase, id, usage) => ({ type: 'response.' + phase, response: {
    id, status: phase === 'created' ? 'in_progress' : phase, usage,
    ...(phase === 'failed' ? { error: { code: 'server_error', message: 'Synthetic failure' } } : {}),
  } });
  const bill = { input_tokens: 18, input_tokens_details: { cached_tokens: 3 }, output_tokens: 7, total_tokens: 25 };
  const known = frame('created', 'a', bill), empty = frame('created', 'a');
  const reported = { inputTokens: 15, cacheReadTokens: 3, cacheWriteTokens: 0, outputTokens: 7 };
  for (const [name, rows, expected, total] of [
    ['EOF after counts', [known], reported, 25],
    ['provider failure after counts', [known, frame('failed', 'a')], reported, 25],
    ['counts first reported by failure', [empty, frame('failed', 'a', bill)], reported, 25],
    ['revised output before EOF', [known, frame('in_progress', 'a', { output_tokens: 0, total_tokens: 18 })],
      { ...reported, outputTokens: 0 }, 18],
    ['superseded response before failure', [known, frame('failed', 'b')], {}, 0],
    ['superseded response before EOF', [known, frame('in_progress', 'b', { output_tokens: 2 })],
      { outputTokens: 2 }, 0],
    ['failure without counts', [empty, frame('failed', 'a')], {}, 0],
    ['EOF without counts', [empty], {}, 0],
  ]) await t.test(name, async () => {
    const frames = await send(name, rows);
    const finish = frames.at(-1);
    assert.equal(finish.terminal, 'provider_error');
    assert.equal(finish.complete, false);
    assert.notEqual(finish.dispatched, false);
    assert.equal(frames.some(event => event.type === 'message'), false);
    assert.equal(finish.usage.output_tokens, null);
    const [usage] = finish.usage.runtime_normalized_usage;
    assert.deepEqual(usage.reported, expected);
    assert.deepEqual([usage.inputTokens, usage.cacheReadTokens ?? 0, usage.outputTokens, usage.totalTokens],
      [expected.inputTokens ?? 0, expected.cacheReadTokens ?? 0, expected.outputTokens ?? 0, total]);
    const ledger = createUsage(() => Date.parse('2026-12-07T12:00:00Z'));
    ledger.pull(true);
    ledger.observe({ type: 'assistant/attempt', data: { usage } });
    const { values } = ledger.pull(true).days['2026-12-07'];
    assert.deepEqual([values[0], values[1], values[8], values[9]],
      [0, 0, (expected.inputTokens ?? 0) + (expected.cacheReadTokens ?? 0), expected.outputTokens ?? 0]);
  });
});

integration('Anthropic screen replies retain previously observed input across nullable message deltas', async t => {
  const send = await piAiScreenFixture(t, 'anthropic-messages');
  const start = { input_tokens: 11, cache_read_input_tokens: 7, cache_creation_input_tokens: 3, output_tokens: 1 };
  const nullable = { input_tokens: null, cache_read_input_tokens: null, cache_creation_input_tokens: null };
  for (const [name, early, late, input, read, write, billed] of [
    ['omitted counters', start, {}, 11, 7, 3, 21],
    ['nullable counters', start, nullable, 11, 7, 3, 21],
    ['only cache reads revised', start, { ...nullable, cache_read_input_tokens: 9 }, 11, 9, 3, 23],
    ['cache writes revised to zero', start, { cache_creation_input_tokens: 0 }, 11, 7, 0, 18],
    ['explicit zeros', start, { input_tokens: 0, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 }, 0, 0, 0, 0],
    ['no previous cache counts', { input_tokens: 11, output_tokens: 1 }, nullable, 11, undefined, undefined, 11],
    ['nullable starting cache counts', { ...start, cache_read_input_tokens: null, cache_creation_input_tokens: null },
      nullable, 11, undefined, undefined, 11],
    ['invalid starting input', { ...start, input_tokens: null }, nullable, -1, 7, 3, 0],
    ['invalid cache count', start, { ...nullable, cache_read_input_tokens: -2 }, 11, -1, 3, 0],
  ]) await t.test(name, async () => {
    const frames = await send(name, [
      { type: 'message_start', message: { type: 'message', id: 'msg_bird', role: 'assistant', model: 'chosen-piai-model',
        content: [], stop_reason: null, stop_sequence: null, usage: early } },
      { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } },
      { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: 'A bird.' } },
      { type: 'content_block_stop', index: 0 },
      { type: 'message_delta', delta: { stop_reason: 'end_turn', stop_sequence: null }, usage: { ...late, output_tokens: 5 } },
      { type: 'message_stop' },
    ]);
    assert.equal(frames.filter(frame => frame.type === 'text').map(frame => frame.text).join(''), 'A bird.');
    const finish = frames.at(-1);
    assert.equal(finish.terminal, 'complete');
    const [usage] = finish.usage.runtime_normalized_usage;
    const ledger = createUsage(() => Date.parse('2026-12-07T12:00:00Z'));
    ledger.pull(true);
    ledger.observe({ type: 'assistant/message', data: { usage } });
    const day = ledger.pull(true).days['2026-12-07'];
    assert.deepEqual([day.values[0], day.values[1]], [billed, 5]);
    assert.deepEqual([usage.reported.inputTokens, usage.reported.cacheReadTokens,
      usage.reported.cacheWriteTokens, usage.reported.outputTokens], [input, read, write, 5]);
  });
});

integration('Anthropic screen wording survives an omitted opening usage object', async t => {
  const send = await piAiScreenFixture(t, 'anthropic-messages');
  const words = 'The harbor light is on.';
  for (const [name, opening, closing, stopped] of [
    ['no opening counts', undefined, { output_tokens: 5 }, true],
    ['null opening counts', null, { output_tokens: 0 }, true],
    ['no counts at either end', undefined, undefined, true],
    ['starting input only', { input_tokens: 8 }, undefined, true],
    ['cut before message stop', undefined, undefined, false],
  ]) await t.test(name, async () => {
    const frames = await send(name, [
      { type: 'message_start', message: { type: 'message', id: 'msg_harbor', role: 'assistant', model: 'chosen-piai-model',
        content: [], stop_reason: null, stop_sequence: null, ...(opening === undefined ? {} : { usage: opening }) } },
      { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } },
      { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: words } },
      { type: 'content_block_stop', index: 0 },
      { type: 'message_delta', delta: { stop_reason: 'end_turn', stop_sequence: null }, ...(closing && { usage: closing }) },
      ...(stopped ? [{ type: 'message_stop' }] : []),
    ]);
    const finish = frames.at(-1);
    if (!stopped) {
      assert.equal(finish.complete, false);
      assert.notEqual(finish.terminal, 'complete');
      return;
    }
    assert.equal(finish.terminal, 'complete');
    assert.equal(frames.filter(frame => frame.type === 'text').map(frame => frame.text).join(''), words);
    const reported = finish.usage.runtime_normalized_usage.at(-1).reported;
    assert.equal(reported.inputTokens, opening?.input_tokens);
    assert.equal(reported.outputTokens, closing?.output_tokens);
  });
});
