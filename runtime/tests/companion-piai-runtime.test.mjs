// Actual 0.3 Cordis/Loader/LlmRuntime/PiAiAdapter + pi-ai 1.9.1 + loopback HTTP.
// Configured models, credentials, provider responses and explicit gates are fixtures.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { promisify } from 'node:util';
import { piAiCoreSourcePins } from './fixtures/companion-piai-core-pins.mjs';

const prefix = process.env.DSH_COMPANION_PIAI_PREFIX;
const integration = (name, run) => test(name, {
  skip: !prefix && 'Set DSH_COMPANION_PIAI_PREFIX to the verified core/companion 0.3 prefix',
  concurrency: false, timeout: 15000,
}, run);
const completed = Symbol.for('dsh-go.emptyResponseCompleted');
const provider = 'companion-piai-fixture', model = 'companion-piai-model';
const jpeg = Object.freeze({ mediaType: 'image/jpeg', width: 1, height: 1, data: '/9j/wAALCAABAAEBAREA/9k=' });
const jpeg2Bytes = Buffer.from(jpeg.data, 'base64'); jpeg2Bytes.writeUInt16BE(2, 7); jpeg2Bytes.writeUInt16BE(2, 9);
const jpeg2 = { ...jpeg, width: 2, height: 2, data: jpeg2Bytes.toString('base64') };
const user = text => ({ role: 'user', content: [{ type: 'text', text }] });
const frame = (value, title = value.type) => (title ? 'event: ' + title + '\n' : '') + 'data: ' + JSON.stringify(value) + '\n\n';
const wire = (api, events) => events.map(value => frame(value)).join('') + (api === 'openai-completions' ? 'data: [DONE]\n\n' : '');
const start = { type: 'message_start', message: { id: 'fixture-message', type: 'message', role: 'assistant', model,
  content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 0 } } };
const delta = { type: 'message_delta', delta: { stop_reason: 'end_turn', stop_sequence: null }, usage: { output_tokens: 0 } };
const stop = { type: 'message_stop' };
const anthropicEmpty = () => [structuredClone(start), structuredClone(delta), structuredClone(stop)];
function reply(api, text = 'VISIBLE_FIXTURE_REPLY') {
  if (api === 'anthropic-messages') return [start,
    { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } },
    { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text } },
    { type: 'content_block_stop', index: 0 }, { ...delta, usage: { output_tokens: 2 } }, stop];
  if (api === 'openai-completions') return [
    { id: 'fixture-chat', object: 'chat.completion.chunk', model, choices: [{ index: 0, delta: { role: 'assistant', content: text }, finish_reason: null }] },
    { id: 'fixture-chat', object: 'chat.completion.chunk', model, choices: [{ index: 0, delta: {}, finish_reason: 'stop' }], usage: { prompt_tokens: 1, completion_tokens: 2 } }];
  if (api === 'openai-responses') {
    const item = { type: 'message', id: 'fixture-output', role: 'assistant', status: 'completed',
      content: [{ type: 'output_text', text, annotations: [] }] };
    return [
      { type: 'response.created', response: { object: 'response', id: 'fixture-response', status: 'in_progress', output: [] } },
      { type: 'response.output_item.added', output_index: 0, item: { ...item, status: 'in_progress', content: [] } },
      { type: 'response.output_text.delta', item_id: item.id, output_index: 0, content_index: 0, delta: text },
      { type: 'response.output_item.done', output_index: 0, item },
      { type: 'response.completed', response: { object: 'response', id: 'fixture-response', status: 'completed', output: [item], usage: { input_tokens: 1, output_tokens: 2 } } }];
  }
  return [{ responseId: 'fixture-google', candidates: [{ index: 0, content: { role: 'model', parts: [{ text }] }, finishReason: 'STOP' }] }];
}

async function fixture(t, api = 'anthropic-messages', options = {}) {
  const require = createRequire(join(resolve(prefix), 'package.json'));
  const modules = {};
  const load = async name => modules[name] ??= await import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
  const pins = JSON.parse(await readFile(new URL('../patches/pins.json', import.meta.url), 'utf8'));
  for (const [patch, relative] of [
    ['companion/dsh-llm.diff', 'node_modules/@deepseek-ai/dsh-llm/lib/index.js'],
    ['companion/dsh-llm-pi-ai.diff', 'node_modules/@deepseek-ai/dsh-llm-pi-ai/lib/index.js'],
  ]) assert.equal(createHash('sha256').update(await readFile(join(prefix, relative))).digest('hex'),
    pins.patches[patch]['0.3.0-rc.1'][relative].after, relative);
  for (const [relative, expected] of Object.entries(piAiCoreSourcePins)) {
    assert.equal(createHash('sha256').update(await readFile(join(prefix, 'node_modules/@earendil-works/pi-ai', relative))).digest('hex'),
      expected, 'fixed core SDK ' + relative);
  }
  assert.equal(JSON.parse(await readFile(join(prefix, 'node_modules/@deepseek-ai/dsh-llm-pi-ai/package.json'), 'utf8')).version, '0.3.0-rc.1');
  assert.equal(JSON.parse(await readFile(join(prefix, 'node_modules/@earendil-works/pi-ai/package.json'), 'utf8')).version, '1.9.1');
  const { Context } = await load('cordis'), ctx = new Context();
  const directory = await mkdtemp(join(tmpdir(), 'dsh-piai-runtime-'));
  const requests = [], fetches = [], receipts = [], credentialReads = [];
  let responseWire = wire(api, reply(api));
  const server = createServer(async (req, res) => {
    const raw = Buffer.concat(await Array.fromAsync(req)).toString();
    const request = { path: req.url, headers: req.headers, body: JSON.parse(raw), raw };
    requests.push(request);
    if (options.respond) return options.respond(request, res);
    res.writeHead(200, { 'content-type': 'text/event-stream' }); res.end(responseWire);
  });
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  t.after(async () => {
    await ctx.fiber.dispose();
    server.closeAllConnections(); await new Promise(done => server.close(done));
    await rm(directory, { recursive: true, force: true });
  });
  const origin = 'http://127.0.0.1:' + server.address().port;
  const nativeFetch = globalThis.fetch;
  t.mock.method(globalThis, 'fetch', (input, init) => {
    const url = new URL(input instanceof Request ? input.url : input);
    assert.equal(url.hostname, '127.0.0.1', 'no public provider request is allowed in this fixture');
    fetches.push({ url: url.href, redirect: init?.redirect });
    if (options.syncFetchError) throw new Error('synthetic synchronous fetch failure');
    return nativeFetch(input, init);
  });
  const mount = async (name, config, exported = 'default') => {
    const fiber = ctx.plugin((await load(name))[exported], config); await fiber.await(); return fiber;
  };
  await mount('dsh-llm', undefined, 'LlmRuntime');
  await mount('cordis-plugin-loader');
  await mount('dsh-credentials-local', { path: join(directory, 'credentials.yaml'), watch: false }, 'LocalCredentialProvider');
  const { credentialRef } = await load('dsh-credentials');
  const key = credentialRef('COMPANION_PIAI_' + randomUUID().replaceAll('-', '_'));
  await ctx.credentials.set(key, 'synthetic-companion-piai-key');
  const resolveCredential = ctx.credentials.resolve.bind(ctx.credentials);
  t.mock.method(ctx.credentials, 'resolve', async reference => {
    const resolved = await resolveCredential(reference);
    credentialReads.push(reference); options.authEntered?.resolve(); await options.authGate;
    return resolved; // Hold an actually resolved credential at the service-return boundary.
  });
  const profile = { api, baseURL: origin + '/v1', apiKeyEnv: key,
    models: [{ id: model, input: ['text', 'image'], contextWindow: 8192, maxTokens: 1024 }],
    streamIdleTimeoutMs: 5000, retryPolicy: { mode: 'normal', maxRetries: 3 }, ...options.profile };
  ctx.loader.builtins['companion-piai-fixture'] = await load('dsh-llm-pi-ai');
  const id = await ctx.loader.create({ id: 'companion-piai', name: 'cordis:companion-piai-fixture', config: { providers: { [provider]: profile } } });
  const entry = ctx.loader.resolve(id); await entry.fiber.await();
  const abort = new AbortController();
  const observer = { guard() { options.guard?.(); }, observe(event) { receipts.push(event); options.observe?.(event); },
    ...options.checkRequest ? { checkRequest: options.checkRequest } : {} };
  const config = { provider, model, maxTokens: 128 };
  return { ctx, entry, requests, fetches, receipts, credentialReads, abort, observer, config, key, profile, load,
    prepare: () => ctx.llm.prepareCompanionAuxiliaryCall(config, abort.signal, observer),
    ordinary: (messages = [user('Ordinary fixture input')], extra = {}) => Array.fromAsync(ctx.llm.stream({ provider, model, tools: [], messages, ...extra })),
    setWire(value) { responseWire = value; },
    async change(changes) {
      const uid = entry.fiber.uid;
      await entry.update({ config: { providers: { [provider]: { ...entry.options.config.providers[provider], ...changes } } } });
      assert.equal(entry.fiber.uid, uid, 'the real volatile profile update must retain the plugin fiber');
    },
  };
}

for (const api of ['openai-completions', 'openai-responses', 'anthropic-messages']) {
  integration('0.3 ' + api + ' sends a copied transient JPEG through exactly one SDK fetch', async t => {
    const f = await fixture(t, api), call = await f.prepare(), image = { ...jpeg };
    assert.deepEqual(await f.ctx.llm.companionScreenCapability(provider, model, f.abort.signal), {
      physicalDispatch: 'fetch-invoked', rawUsage: 'unavailable', maxPhysicalRequests: 1,
      noTools: true, transientImage: 'jpeg-512-inline',
    });
    assert.equal(f.ctx.llm.companionAuxiliaryCapability(provider).physicalDispatch, 'unknown');
    const stream = call.stream({ system: 'Fixed screen instructions', input: 'SCREEN_ONLY_INPUT', screenImage: image });
    image.data = 'changed after preparing the stream';
    const chunks = await Array.fromAsync(stream);
    assert.equal(chunks.at(-1).reason.kind, 'stop');
    assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
    assert.equal(f.fetches[0].redirect, 'error');
    const body = f.requests[0].body;
    assert.equal(body.model, model); assert.equal(body.tools, undefined);
    assert.equal(f.requests[0].headers['x-deepseek-harness-session-id'], undefined);
    const transcript = api === 'openai-responses' ? body.input : body.messages;
    const users = transcript.filter(message => message.role === 'user');
    assert.equal(users.length, 1, 'only the one screen user message is sent');
    assert(transcript.every(message => ['user', 'system', 'developer'].includes(message.role)));
    if (api === 'anthropic-messages') {
      assert.equal(transcript.length, 1);
      assert.deepEqual(body.system.map(block => block.text), ['Fixed screen instructions']);
    } else {
      assert.equal(transcript.length, 2);
      assert.equal(transcript.find(message => message.role !== 'user').content, 'Fixed screen instructions');
    }
    const content = users[0].content;
    assert.equal(content.length, 2);
    assert.equal(content[0].type, api === 'openai-responses' ? 'input_text' : 'text');
    assert.equal(content[0].text, 'SCREEN_ONLY_INPUT', '0.3 text blocks must not be rewrapped as a nested text array');
    if (api === 'anthropic-messages') {
      assert.equal(content[1].type, 'image');
      assert.deepEqual(content[1].source, { type: 'base64', media_type: jpeg.mediaType, data: jpeg.data });
    } else if (api === 'openai-completions') {
      assert.equal(content[1].type, 'image_url');
      assert.equal(content[1].image_url.url, 'data:image/jpeg;base64,' + jpeg.data);
    } else {
      assert.equal(content[1].type, 'input_image');
      assert.equal(content[1].image_url, 'data:image/jpeg;base64,' + jpeg.data);
    }
    assert.deepEqual(f.receipts.map(event => event.type), ['dispatch', 'http']);
    assert.equal(f.receipts[0].boundary, 'fetch-invoked');
    assert.throws(() => call.stream({ system: 'Again', input: 'Again', screenImage: jpeg }), { code: 'INVALID_PREPARED_CALL' });
    assert.equal(f.abort.signal.aborted, false);
  });
}

integration('0.3 ordinary PiAI text keeps its public unknown-dispatch capability and no screen receipts', async t => {
  const f = await fixture(t), call = await f.prepare();
  const chunks = await Array.fromAsync(call.stream({ system: 'Fixed text instructions', input: 'TEXT_ONLY_INPUT' }));
  assert.equal(chunks.at(-1).reason.kind, 'stop');
  assert.equal(f.requests.length, 1); assert(!f.requests[0].raw.includes(jpeg.data));
  assert.deepEqual(f.receipts.map(event => event.type), ['handoff']);
  assert.equal(f.receipts[0].boundary, 'adapter-invoked');
});

for (const [name, profile, image] of [
  ['resolved raw-byte limit', { requestImageMaxBytes: 1 }, jpeg],
  ['total image budget allocation', { maxRequestImageBytes: 24, requestImageBudgetCount: 2 }, jpeg],
  ['pixel budget', { requestImagePixelBudget: 1 }, jpeg2],
  ['maximum dimension', { requestImageMaxDimension: 1 }, jpeg2],
  ['encoded dimensions', {}, { ...jpeg, width: 2 }],
  ['noncanonical base64', {}, { ...jpeg, data: jpeg.data + '=' }],
]) {
  integration('0.3 transient image rejects ' + name + ' before a physical request', async t => {
    const f = await fixture(t, 'anthropic-messages', { profile }), call = await f.prepare();
    await assert.rejects(Array.fromAsync(call.stream({ system: 'Fixed', input: 'Screen', screenImage: image })), { code: 'UNSUPPORTED_CONTENT' });
    assert.equal(f.fetches.length, 0); assert.equal(f.receipts.length, 0);
  });
}

for (const change of ['owner', 'profile', 'registration', 'unload', 'caller']) {
  integration('0.3 screen rechecks ' + change + ' after the real credential await', async t => {
    const entered = Promise.withResolvers(), release = Promise.withResolvers(); t.after(release.resolve);
    let current = true;
    const f = await fixture(t, 'anthropic-messages', { authEntered: entered, authGate: release.promise,
      guard() { if (!current) throw Object.assign(new Error('owner revision changed'), { code: 'FIXTURE_OWNER_CHANGED' }); } });
    const call = await f.prepare();
    const pending = Array.fromAsync(call.stream({ system: 'Fixed', input: 'Screen', screenImage: jpeg }));
    await entered.promise;
    assert.deepEqual(f.credentialReads, [f.key]); assert.equal(f.fetches.length, 0);
    if (change === 'owner') current = false;
    else if (change === 'profile') await f.change({ requestImageMaxBytes: 1 });
    else if (change === 'registration') await f.change({ retryPolicy: { mode: 'normal', maxRetries: 4 } });
    else if (change === 'unload') await f.entry.fiber.dispose();
    else f.abort.abort();
    release.resolve();
    await assert.rejects(pending, change === 'caller' ? { code: 'ABORTED' } :
      { code: change === 'owner' ? 'FIXTURE_OWNER_CHANGED' : 'COMPANION_AUXILIARY_STALE' });
    assert.equal(f.fetches.length, 0); assert.equal(f.receipts.length, 0);
  });
}

integration('0.3 screen applies the input check at the real serialized SDK request boundary', async t => {
  const checks = [];
  const f = await fixture(t, 'anthropic-messages', { checkRequest(raw, boundary) {
    checks.push({ raw: JSON.parse(raw), boundary }); return false;
  } }), call = await f.prepare();
  const chunks = await Array.fromAsync(call.stream({ system: 'Fixed', input: 'Screen', screenImage: jpeg }));
  assert.equal(checks.length, 1); assert.equal(checks[0].boundary, 'provider-request');
  assert(JSON.stringify(checks[0].raw).includes(jpeg.data));
  assert.equal(chunks.at(-1).reason.kind, 'error');
  assert.equal(f.fetches.length, 0); assert.equal(f.receipts.length, 0);
});

integration('0.3 request-header contribution is still before the guarded physical fetch', async t => {
  let current = true;
  const seen = [];
  const f = await fixture(t, 'anthropic-messages', { guard() {
    if (!current) throw Object.assign(new Error('owner retired during request headers'), { code: 'FIXTURE_OWNER_CHANGED' });
  } }), call = await f.prepare();
  f.ctx.on('llm-pi-ai/request-headers', (request, headers, next) => {
    seen.push(request); headers.set('x-fixture-header', 'prepared'); current = false; return next();
  });
  await assert.rejects(Array.fromAsync(call.stream({ system: 'Fixed', input: 'Screen', screenImage: jpeg })),
    { code: 'FIXTURE_OWNER_CHANGED' });
  assert.deepEqual(seen, [{ provider, model, baseURL: f.profile.baseURL }]);
  assert.equal(f.fetches.length, 0); assert.equal(f.receipts.length, 0);
});

integration('0.3 screen rechecks owner after inspecting the serialized request body', async t => {
  let current = true;
  const f = await fixture(t, 'anthropic-messages', {
    guard() { if (!current) throw Object.assign(new Error('owner changed during body inspection'), { code: 'FIXTURE_OWNER_CHANGED' }); },
    checkRequest() { current = false; return true; },
  }), call = await f.prepare();
  await assert.rejects(Array.fromAsync(call.stream({ system: 'Fixed', input: 'Screen', screenImage: jpeg })),
    { code: 'FIXTURE_OWNER_CHANGED' });
  assert.equal(f.fetches.length, 0); assert.equal(f.receipts.length, 0);
});

integration('0.3 screen retains real HTTP headers receipt while refusing an owner retired before body completion', async t => {
  const headers = Promise.withResolvers(), release = Promise.withResolvers(); t.after(release.resolve);
  let current = true;
  const f = await fixture(t, 'anthropic-messages', {
    async respond(_request, res) {
      res.writeHead(200, { 'content-type': 'text/event-stream' }); res.flushHeaders();
      await release.promise; res.end(wire('anthropic-messages', reply('anthropic-messages')));
    },
    observe(event) { if (event.type === 'http') headers.resolve(); },
    guard() { if (!current) throw Object.assign(new Error('owner retired after HTTP headers'), { code: 'FIXTURE_OWNER_CHANGED' }); },
  }), call = await f.prepare();
  const pending = Array.fromAsync(call.stream({ system: 'Fixed', input: 'Screen', screenImage: jpeg }));
  await headers.promise; current = false; release.resolve();
  await assert.rejects(pending, { code: 'FIXTURE_OWNER_CHANGED' });
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
  assert.deepEqual(f.receipts.map(event => event.type), ['dispatch', 'http']);
  assert.equal(f.receipts[1].status, 200);
});

integration('0.3 screen still checks owner acceptance after the last terminal chunk', async t => {
  let current = true;
  const f = await fixture(t, 'anthropic-messages', { guard() {
    if (!current) throw Object.assign(new Error('owner retired after the terminal chunk'), { code: 'FIXTURE_OWNER_CHANGED' });
  } }), call = await f.prepare();
  const iterator = call.stream({ system: 'Fixed', input: 'Screen', screenImage: jpeg })[Symbol.asyncIterator]();
  while (true) {
    const item = await iterator.next(); assert.equal(item.done, false);
    if (item.value.type === 'finish') break;
  }
  current = false;
  await assert.rejects(iterator.next(), { code: 'FIXTURE_OWNER_CHANGED' });
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
});

integration('0.3 Anthropic receipt distinguishes the three wire streams the public SDK observer merged', async t => {
  const f = await fixture(t), opening = frame(start) + frame(delta);
  for (const [name, source, proved, code = 'EMPTY_RESPONSE'] of [
    ['clean', opening + frame(stop), true],
    ['unknown title', opening + frame({ type: 'fixture_opaque_output', output: 'opaque bytes' }) + frame(stop), false],
    ['title/payload mismatch', opening + frame(stop, 'message_delta'), false],
    ['clean ping', frame({ type: 'ping' }) + opening + frame(stop), true],
    ['ping with content', frame({ type: 'ping', text: 'hidden bytes' }) + opening + frame(stop), false],
    ['missing terminal', opening, false, 'TRANSPORT'],
  ]) {
    f.setWire(source); const before = f.requests.length;
    const chunks = await f.ordinary(), reason = chunks.at(-1).reason;
    assert.equal(reason.failure?.code, code, name);
    assert.equal(reason.failure?.[completed], proved ? true : undefined, name);
    assert.equal(f.requests.length, before + 1, name);
  }
});

integration('0.3 no-image auxiliary Agent retains only the verified empty completion receipt', async t => {
  const f = await fixture(t), opening = frame(start) + frame(delta);
  for (const [source, proved] of [
    [opening + frame(stop), true],
    [opening + frame({ type: 'fixture_opaque_output', output: 'opaque bytes' }) + frame(stop), false],
    [opening + frame(stop, 'message_delta'), false],
  ]) {
    f.setWire(source); const call = await f.prepare();
    assert.deepEqual(call.capability.agent, { v: 1, tools: 'return-only', streaming: true });
    const chunks = await Array.fromAsync(call.stream({ system: 'Agent fixture', messages: [user('Agent input')], tools: [] }));
    const failure = chunks.at(-1).reason.failure;
    assert.equal(failure.code, 'EMPTY_RESPONSE');
    assert.equal(failure[completed], proved ? true : undefined);
    assert.equal(call.agentMessage, undefined);
  }
  assert.equal(f.requests.length, 3); assert.equal(f.fetches.length, 3);
  assert.deepEqual(f.receipts.map(event => event.type), ['handoff', 'handoff', 'handoff']);
});

for (const api of ['openai-completions', 'openai-responses', 'anthropic-messages']) {
  integration('0.3 ' + api + ' rejects a redirect before a second physical screen request', async t => {
    const f = await fixture(t, api, { respond(request, res) {
      if (request.path !== '/redirect-success') {
        res.writeHead(307, { location: '/redirect-success' }); res.end(); return;
      }
      res.writeHead(200, { 'content-type': 'text/event-stream' }); res.end(wire(api, reply(api)));
    } }), call = await f.prepare();
    const chunks = await Array.fromAsync(call.stream({ system: 'Fixed', input: 'Screen', screenImage: jpeg }));
    assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
    assert.equal(chunks.at(-1).reason.kind, 'error');
    assert.deepEqual(f.receipts.map(event => event.type), ['dispatch']);
  });
}

integration('0.3 a synchronous fetch throw is still one physical invocation', async t => {
  const f = await fixture(t, 'anthropic-messages', { syncFetchError: true }), call = await f.prepare();
  const chunks = await Array.fromAsync(call.stream({ system: 'Fixed', input: 'Screen', screenImage: jpeg }));
  assert.equal(chunks.at(-1).reason.kind, 'error');
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 0);
  assert.deepEqual(f.receipts.map(event => event.type), ['dispatch']);
  assert.equal(f.receipts[0].boundary, 'fetch-invoked');
});

integration('0.3 Anthropic text arrives while the server still holds the stream open', async t => {
  const release = Promise.withResolvers(); t.after(release.resolve);
  let ended = false;
  const f = await fixture(t, 'anthropic-messages', { async respond(_request, res) {
    const events = reply('anthropic-messages', 'LIVE_BEFORE_EOF');
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    res.write(events.slice(0, 3).map(event => frame(event)).join(''));
    await release.promise; ended = true; res.end(events.slice(3).map(event => frame(event)).join(''));
  } });
  const iterator = f.ctx.llm.stream({ provider, model, tools: [], messages: [user('Live fixture')] })[Symbol.asyncIterator]();
  while (true) {
    const item = await iterator.next(); assert.equal(item.done, false);
    if (item.value.type === 'text-delta') {
      assert.equal(item.value.text, 'LIVE_BEFORE_EOF'); assert.equal(ended, false); break;
    }
  }
  release.resolve();
  const tail = [];
  for (let item = await iterator.next(); !item.done; item = await iterator.next()) tail.push(item.value);
  assert.equal(tail.at(-1).reason.kind, 'stop');
  assert.equal(f.requests.length, 1);
});

integration('0.3 returning early from an Anthropic consumer closes the real HTTP body', async t => {
  const release = Promise.withResolvers(), closed = Promise.withResolvers(); t.after(release.resolve);
  const f = await fixture(t, 'anthropic-messages', { async respond(_request, res) {
    res.on('close', closed.resolve);
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    res.write(reply('anthropic-messages').slice(0, 3).map(event => frame(event)).join(''));
    await release.promise; if (!res.destroyed) res.end();
  } });
  const iterator = f.ctx.llm.stream({ provider, model, tools: [], messages: [user('Return fixture')] })[Symbol.asyncIterator]();
  while (true) {
    const item = await iterator.next(); assert.equal(item.done, false);
    if (item.value.type === 'text-delta') break;
  }
  await iterator.return();
  await closed.promise;
  assert.equal(f.requests.length, 1); assert.equal(f.fetches.length, 1);
});

integration('0.3 aborting a screen request after HTTP headers closes the body and rejects acceptance', async t => {
  const release = Promise.withResolvers(), headers = Promise.withResolvers(), closed = Promise.withResolvers(); t.after(release.resolve);
  const f = await fixture(t, 'anthropic-messages', {
    async respond(_request, res) {
      res.on('close', closed.resolve);
      res.writeHead(200, { 'content-type': 'text/event-stream' }); res.flushHeaders();
      await release.promise; if (!res.destroyed) res.end();
    },
    observe(event) { if (event.type === 'http') headers.resolve(); },
  }), call = await f.prepare();
  const pending = Array.fromAsync(call.stream({ system: 'Fixed', input: 'Screen', screenImage: jpeg }));
  await headers.promise; f.abort.abort();
  await assert.rejects(pending, { code: 'ABORTED' }); await closed.promise;
  assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
  assert.deepEqual(f.receipts.map(event => event.type), ['dispatch', 'http']);
});

integration('0.3 Anthropic evidence preserves CRLF, UTF-8 writes, repaired JSON and EOF tail frames', async t => {
  const opening = frame({ ...start, message: { ...start.message, id: 'fixture-帧' } }) + frame(delta);
  let responseWire;
  const f = await fixture(t, 'anthropic-messages', { async respond(_request, res) {
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    // Real HTTP writes split every byte. Network coalescing may combine reads;
    // this asserts the complete wire behavior, not a fabricated read boundary.
    for (const byte of Buffer.from(responseWire)) {
      if (res.destroyed) return;
      res.write(Buffer.from([byte])); await new Promise(resolve => setImmediate(resolve));
    }
    res.end();
  } });
  for (const [source, proved] of [
    [(opening + frame(stop)).replaceAll('\n', '\r\n').trimEnd(), true],
    [opening + frame(stop) + frame({ type: 'fixture_unknown', value: '尾帧' }).trimEnd(), false],
    [(frame(start).replace('fixture-message', 'fixture\\x') + frame(delta) + frame(stop)).trimEnd(), true],
  ]) {
    responseWire = source; const chunks = await f.ordinary(), failure = chunks.at(-1).reason.failure;
    assert.equal(failure.code, 'EMPTY_RESPONSE');
    assert.equal(failure[completed], proved ? true : undefined);
  }
  assert.equal(f.requests.length, 3);
});

integration('0.3 the public PiAiAdapter honors model catalog resize bounds with the real SDK', async t => {
  const f = await fixture(t), sdk = join(prefix, 'node_modules/@earendil-works/pi-ai');
  const { PiAiAdapter } = await f.load('dsh-llm-pi-ai');
  const { resolveRetryPolicy } = await f.load('dsh-llm');
  // The SDK exposes these paths for ESM import, not createRequire resolution.
  const { exports: paths } = JSON.parse(await readFile(join(sdk, 'package.json'), 'utf8'));
  const { createProvider } = await import(pathToFileURL(join(sdk, paths['./models'].import)));
  const { anthropicMessagesApi } = await import(pathToFileURL(join(sdk,
    paths['./api/*'].import.replace('*', 'anthropic-messages.lazy'))));
  // Catalog metadata enters through the exported adapter constructor. The
  // settings model schema does not expose arbitrary inputLimits overrides.
  for (const [resize, image, accepted] of [
    [{ maxWidth: 1, maxHeight: 4, maxBytes: 1024 }, jpeg2, false],
    [{ maxWidth: 4, maxHeight: 1, maxBytes: 1024 }, jpeg2, false],
    [{ maxWidth: 4, maxHeight: 4, maxBytes: 4 }, jpeg, false],
    [{ maxWidth: 4, maxHeight: 4, maxBytes: 1024 }, jpeg, true],
  ]) {
    const piProvider = createProvider({ id: provider, name: provider, api: anthropicMessagesApi(),
      auth: { apiKey: { name: 'fixture', async resolve({ credential }) {
        return { auth: { apiKey: credential.key }, source: 'fixture' };
      } } },
      models: [{ id: model, name: model, provider, api: 'anthropic-messages', baseUrl: f.profile.baseURL,
        input: ['text', 'image'], reasoning: false, contextWindow: 8192, maxTokens: 1024,
        cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 }, inputLimits: { images: { resize } } }],
    });
    const resolved = { provider, displayName: provider, piProvider, streamIdleTimeoutMs: 5000,
      maxRequestImageBytes: 20 * 1024 * 1024, maxRequestImages: 20, imageOffloadCountQuantum: 1,
      requestImageBudgetCount: 20, requestImagePixelBudget: 1024 * 1024,
      retryPolicy: resolveRetryPolicy(undefined, 'fixture'), modelErrors: new Map(), configuredMaxTokens: new Map() };
    const profiles = new Map([[provider, resolved]]);
    const adapter = new PiAiAdapter({ profiles: () => profiles,
      resolveApiKey: async () => (await f.ctx.credentials.resolve(f.key)).value,
      resolveAttachments() { throw new Error('transient pixels reached durable attachments'); },
    });
    const prepared = await adapter.prepareCall(provider, model, f.abort.signal);
    const stream = prepared.companionScreen.stream({ ...f.config, system: 'Catalog test',
      messages: [user('Catalog screen')], tools: [], signal: f.abort.signal }, image, f.observer);
    const before = f.fetches.length;
    if (accepted) assert.equal((await Array.fromAsync(stream)).at(-1).reason.kind, 'stop');
    else await assert.rejects(Array.fromAsync(stream), { code: 'UNSUPPORTED_CONTENT' });
    assert.equal(f.fetches.length, before + (accepted ? 1 : 0));
  }
  assert.equal(f.requests.length, 1);
});

for (const api of ['openai-completions', 'openai-responses', 'google-generative-ai']) {
  integration('0.3 ' + api + ' marks only an explicitly empty raw completion', async t => {
    const f = await fixture(t, api);
    let clean, unknown;
    if (api === 'openai-completions') {
      clean = [{ id: 'fixture-chat', model, choices: [{ index: 0, delta: { role: 'assistant' }, finish_reason: null }] },
        { id: 'fixture-chat', model, choices: [{ index: 0, delta: {}, finish_reason: 'stop' }] }];
      unknown = [clean[0], { id: 'fixture-chat', model, choices: [{ index: 0, delta: { audio: { data: 'AA==' } }, finish_reason: null }] }, clean[1]];
    } else if (api === 'openai-responses') {
      clean = [{ type: 'response.completed', response: { object: 'response', id: 'fixture-response', status: 'completed', output: [] } }];
      unknown = [{ ...clean[0], response: { ...clean[0].response, output: [{ type: 'image_generation_call', result: 'AA==' }] } }];
    } else {
      clean = [{ responseId: 'fixture-google', candidates: [{ index: 0, content: { role: 'model', parts: [] }, finishReason: 'STOP' }] }];
      unknown = [{ responseId: 'fixture-google', candidates: [{ index: 0, content: { role: 'model', parts: [
        { inlineData: { mimeType: 'audio/wav', data: 'AA==' } }] }, finishReason: 'STOP' }] }];
    }
    f.setWire(wire(api, clean));
    const chunks = await f.ordinary(), reason = chunks.at(-1).reason;
    assert.equal(reason.failure?.code, 'EMPTY_RESPONSE');
    assert.equal(reason.failure?.[completed], true);
    f.setWire(wire(api, unknown));
    const opaque = await f.ordinary();
    assert.equal(opaque.at(-1).reason.failure?.[completed], undefined);
    assert.equal(f.requests.length, 2);
  });
}

for (const api of ['openai-completions', 'openai-responses', 'anthropic-messages']) {
  for (const status of [401, 429]) {
    integration('0.3 ' + api + ' keeps HTTP ' + status + ' facts through the real response callback', async t => {
      const f = await fixture(t, api, { respond(_request, res) {
        res.writeHead(status, { 'content-type': 'application/json', 'request-id': 'fixture-http-id',
          'retry-after-ms': '1250', 'retry-after': '9' });
        res.end(JSON.stringify({ error: { type: status === 401 ? 'authentication_error' : 'rate_limit_error',
          message: 'synthetic provider rejection' } }));
      } }), call = await f.prepare();
      const chunks = await Array.fromAsync(call.stream({ system: 'Fixed', input: 'Screen', screenImage: jpeg }));
      const failure = chunks.at(-1).reason.failure;
      assert.equal(failure.code, status === 401 ? 'AUTH' : 'RATE_LIMIT');
      assert.equal(failure.status, status);
      assert.equal(failure.providerRetryAfterMs, 1250);
      assert.equal(failure.requestId, 'fixture-http-id');
      assert.equal(failure[completed], undefined);
      assert.equal(f.fetches.length, 1); assert.equal(f.requests.length, 1);
      assert.deepEqual(f.receipts.map(event => event.type), ['dispatch', 'http']);
      assert.equal(f.receipts[1].status, status);
    });
  }
}

integration('0.3 HTTP 200 truncation keeps only the request identifier from response facts', async t => {
  const f = await fixture(t, 'anthropic-messages', { respond(_request, res) {
    res.writeHead(200, { 'content-type': 'text/event-stream', 'request-id': 'fixture-cut-id', 'retry-after-ms': '1250' });
    res.end(frame(start) + frame(delta));
  } });
  const chunks = await f.ordinary(), failure = chunks.at(-1).reason.failure;
  assert.equal(failure.code, 'TRANSPORT');
  assert.equal(failure.requestId, 'fixture-cut-id');
  assert.equal(failure.status, undefined);
  assert.equal(failure.providerRetryAfterMs, undefined);
  assert.equal(failure[completed], undefined);
  assert.equal(f.requests.length, 1);
});

integration('0.3 ordinary Anthropic replay retains signed thinking only with the original prefix', async t => {
  const f = await fixture(t, 'anthropic-messages', { profile: { cacheRetention: 'none', compat: { forceAdaptiveThinking: true } } });
  const { BlockAssembler, createUserMessage } = await f.load('dsh-llm');
  const human = text => createUserMessage({ source: { kind: 'user' }, content: [{ type: 'text', text }] });
  const assemble = async messages => {
    const chunks = await f.ordinary(messages, { system: 'Stable system', tools: [] });
    const assembler = new BlockAssembler();
    for (const chunk of chunks) assembler.push(chunk);
    assert.equal(assembler.finish.kind, 'stop');
    return JSON.parse(JSON.stringify(assembler.message({ provider, model, replayState: assembler.replayState })));
  };
  const blocks = [
    { type: 'thinking', thinking: 'Fixture thinking', signature: 'fixture-signed' },
    { type: 'redacted_thinking', data: 'fixture-redacted' },
    { type: 'text', text: 'Visible first response' },
  ];
  f.setWire(wire('anthropic-messages', [start,
    ...blocks.flatMap((content_block, index) => [
      { type: 'content_block_start', index, content_block }, { type: 'content_block_stop', index }]),
    delta, stop]));
  const first = await assemble([human('Original question')]);
  assert.match(first.source.replayState.response.prefixDigest, /^[0-9a-f]{64}$/);
  f.setWire(wire('anthropic-messages', reply('anthropic-messages')));
  await assemble([human('Original question'), first, human('Continue')]);
  let sent = JSON.stringify(f.requests[1].body.messages);
  assert(sent.includes('"signature":"fixture-signed"'));
  assert(sent.includes('fixture-redacted'));
  await assemble([human('Rewritten question'), first, human('Continue')]);
  sent = JSON.stringify(f.requests[2].body.messages);
  assert(!sent.includes('fixture-signed')); assert(!sent.includes('fixture-redacted'));
  assert(sent.includes('Visible first response'));
  const legacy = structuredClone(first); delete legacy.source.replayState.response.prefixDigest;
  await assemble([human('Original question'), legacy, human('Continue')]);
  sent = JSON.stringify(f.requests[3].body.messages);
  assert(!sent.includes('fixture-signed')); assert(sent.includes('Visible first response'));
  assert.equal(f.requests.length, 4);
});

for (const screenClean of [true, false]) {
  integration('0.3 concurrent Anthropic calls isolate ' + (screenClean ? 'clean screen' : 'opaque screen') + ' evidence and dispatch', async t => {
    const both = Promise.withResolvers(), parked = new Map();
    const f = await fixture(t, 'anthropic-messages', { respond(request, res) {
      const tag = request.body.messages[0].content[0].text;
      assert(['CLEAN_CONCURRENT', 'OPAQUE_CONCURRENT'].includes(tag));
      assert(!parked.has(tag));
      res.writeHead(200, { 'content-type': 'text/event-stream', 'request-id': tag });
      res.flushHeaders(); parked.set(tag, res);
      if (parked.size === 2) both.resolve();
    } }), call = await f.prepare();
    const screenTag = screenClean ? 'CLEAN_CONCURRENT' : 'OPAQUE_CONCURRENT';
    const ordinaryTag = screenClean ? 'OPAQUE_CONCURRENT' : 'CLEAN_CONCURRENT';
    const ordinary = f.ordinary([user(ordinaryTag)]);
    const screen = Array.fromAsync(call.stream({ system: 'Concurrent screen fixture', input: screenTag, screenImage: jpeg }));
    await both.promise;
    assert.equal(f.requests.length, 2, 'both actual HTTP requests must be outstanding together');
    const opening = frame(start) + frame(delta);
    parked.get('OPAQUE_CONCURRENT').end(opening + frame({ type: 'fixture_opaque_output', value: 'opaque' }) + frame(stop));
    const opaqueChunks = await (screenClean ? ordinary : screen);
    assert.equal(opaqueChunks.at(-1).reason.failure.code, 'EMPTY_RESPONSE');
    assert.equal(opaqueChunks.at(-1).reason.failure[completed], undefined);
    // Complete the clean request only after the other request consumed its unknown frame.
    parked.get('CLEAN_CONCURRENT').end(opening + frame(stop));
    const cleanChunks = await (screenClean ? screen : ordinary);
    assert.equal(cleanChunks.at(-1).reason.failure.code, 'EMPTY_RESPONSE');
    assert.equal(cleanChunks.at(-1).reason.failure[completed], true);
    assert.deepEqual(f.receipts.map(event => event.type), ['dispatch', 'http']);
    assert.equal(f.fetches.length, 2);
    assert.equal(f.fetches.filter(event => event.redirect === 'error').length, 1);
    assert.equal(f.fetches.filter(event => event.redirect === undefined).length, 1);
  });
}

integration('0.3 ordinary Anthropic calls retain one federation token exchange across two messages', async () => {
  const { stdout } = await promisify(execFile)(process.execPath, [
    '--max-old-space-size=128',
    fileURLToPath(new URL('./fixtures/companion-piai-federation.mjs', import.meta.url)),
    resolve(prefix), '1',
  ], { env: { PATH: process.env.PATH ?? '',
    ...process.env.NODE_V8_COVERAGE ? { NODE_V8_COVERAGE: process.env.NODE_V8_COVERAGE } : {},
  }, timeout: 12000, maxBuffer: 1024 * 1024 });
  const result = JSON.parse(stdout);
  assert.equal(result.status, 'PASS');
  assert.equal(result.observedExchanges, 1);
  assert.equal(result.observedMessages, 2);
  assert.equal(result.nonLoopbackAttempts, 0);
  const pins = JSON.parse(await readFile(new URL('../patches/pins.json', import.meta.url), 'utf8'));
  const adapter = 'node_modules/@deepseek-ai/dsh-llm-pi-ai/lib/index.js';
  assert.equal(result.sourceHashes[adapter], pins.patches['companion/dsh-llm-pi-ai.diff']['0.3.0-rc.1'][adapter].after);
  assert.equal(result.sourceHashes['node_modules/@earendil-works/pi-ai/dist/api/anthropic-messages.js'],
    piAiCoreSourcePins['dist/api/anthropic-messages.js']);
});
