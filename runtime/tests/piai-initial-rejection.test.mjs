// Actual pi-ai 1.9.1 Anthropic decoder + SDK and public Harness adapter.
// The fetch transport returns synthetic SSE; no external provider is called.
import assert from 'node:assert/strict';
import test from 'node:test';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { mountPiAi, loadLlmPackage } from '../tools/llm-protocol-fixture.mjs';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
if (!prefix) throw Error('Set DSH_TEST_PREFIX or DSH_PREFIX to the prepared 0.3 prefix');
const { stream } = await import(pathToFileURL(resolve(prefix,
  'node_modules/@earendil-works/pi-ai/dist/api/anthropic-messages.js')));
const receipt = Symbol.for('dsh-go.initialAnthropicRejection');
const model = { id: 'fixture-model', name: 'Fixture model', api: 'anthropic-messages',
  provider: 'rejection-fixture', baseUrl: 'https://synthetic.invalid', reasoning: false,
  input: ['text'], contextWindow: 64000, maxTokens: 512,
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } };
const rejection = (kind = 'overloaded_error', extra = {}) => ({ type: 'error',
  error: { type: kind, message: 'synthetic refusal' }, ...extra });
const frame = (name, body, end = '\n\n') => `${name === null ? '' : `event: ${name}\n`}data: ${typeof body === 'string' ? body : JSON.stringify(body)}${end}`;
const start = frame('message_start', { type: 'message_start', message: {
  id: 'm1', role: 'assistant', model: model.id, content: [], usage: { input_tokens: 1, output_tokens: 0 },
} });

async function run(wire, { status = 200, contentType = 'text/event-stream', split = false } = {}) {
  let requests = 0;
  const message = await stream(model, { messages: [{ role: 'user', content: 'synthetic', timestamp: 0 }] }, {
    apiKey: 'synthetic-key', maxRetries: 0,
    fetch: async () => {
      requests++;
      const bytes = new TextEncoder().encode(wire);
      const body = split ? new ReadableStream({ start(controller) {
        for (const byte of bytes) controller.enqueue(Uint8Array.of(byte));
        controller.close();
      } }) : bytes;
      return new Response(body, { status, headers: { 'content-type': contentType } });
    },
  }).result();
  assert.equal(requests, 1);
  assert.equal(message.stopReason, 'error');
  return message[receipt];
}

for (const kind of ['rate_limit_error', 'overloaded_error']) {
  test(`complete initial named ${kind} records provider receipt`, async () => {
    assert.equal(await run(frame('error', rejection(kind))), kind);
  });
}
test('strict pings and split CRLF preserve the initial ordering window', async () => {
  const wire = (frame('ping', { type: 'ping' }) + frame('ping', { type: 'ping' }) +
    frame('error', rejection('overloaded_error', { request_id: 'synthetic-request' }))).replaceAll('\n', '\r\n');
  assert.equal(await run(wire, { split: true, contentType: 'Text/Event-Stream; charset=utf-8' }), 'overloaded_error');
});
test('the documented error-code-only details and null request id are accepted', async () => {
  assert.equal(await run(frame('error', { ...rejection('rate_limit_error', { request_id: null }),
    error: { type: 'rate_limit_error', message: 'synthetic refusal', details: { error_code: 'synthetic-code' } },
  })), 'rate_limit_error');
});

for (const [name, wire, options] of [
  ['missing blank-line dispatch boundary', frame('error', rejection(), '\n')],
  ['missing final newline', frame('error', rejection(), '')],
  ['HTTP error is not the initial SSE receipt', frame('error', rejection()), { status: 429 }],
  ['wrong response MIME', frame('error', rejection()), { contentType: 'application/json' }],
  ['unnamed error before the named error', frame(null, rejection()) + frame('error', rejection())],
  ['unknown event before error', frame('other', {}) + frame('error', rejection())],
  ['message already began', start + frame('error', rejection())],
  ['ping with extra field', frame('ping', { type: 'ping', note: true }) + frame('error', rejection())],
  ['ping with mismatched body type', frame('ping', { type: 'other' }) + frame('error', rejection())],
  ['repaired error JSON is not strict evidence', frame('error', '{"type":"error","error":{"type":"overloaded_error","message":"x"},}')],
  ['other error class', frame('error', rejection('invalid_request_error'))],
  ['unknown top-level error field', frame('error', rejection('overloaded_error', { extra: 1 }))],
  ['nonstring request id', frame('error', rejection('overloaded_error', { request_id: 12 }))],
  ['nonstring provider error message', frame('error', { type: 'error', error: { type: 'overloaded_error', message: 4 } })],
  ['extra error field', frame('error', { type: 'error', error: { type: 'overloaded_error', message: 'x', code: 2 } })],
  ['extra details field', frame('error', { type: 'error', error: { type: 'overloaded_error', message: 'x', details: { error_code: 'x', other: 1 } } })],
]) test(`initial receipt excludes ${name}`, async () => {
  assert.equal(await run(wire, options), undefined);
});

test('actual LlmRuntime finish failure carries the in-memory receipt', async t => {
  const { Context } = await loadLlmPackage('@deepseek-ai/cordis');
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  const key = 'DSH_INITIAL_REJECTION_FIXTURE';
  const oldKey = process.env[key]; process.env[key] = 'synthetic-key';
  t.after(() => { if (oldKey === undefined) delete process.env[key]; else process.env[key] = oldKey; });
  await mountPiAi(ctx, { [model.provider]: { api: model.api, baseURL: model.baseUrl, apiKeyEnv: key,
    models: [{ id: model.id }], retryPolicy: { mode: 'normal', maxRetries: 0 } } });
  const fetch = globalThis.fetch;
  t.after(() => { globalThis.fetch = fetch; });
  globalThis.fetch = async () => new Response(frame('error', rejection()), {
    headers: { 'content-type': 'text/event-stream' },
  });
  const chunks = await Array.fromAsync(ctx.llm.stream({ provider: model.provider, model: model.id,
    messages: [{ role: 'user', content: [{ type: 'text', text: 'synthetic' }] }], tools: [] }));
  assert.equal(chunks.at(-1).reason.kind, 'error');
  assert.equal(chunks.at(-1).reason.failure[receipt], 'overloaded_error');
  assert.equal(JSON.stringify(chunks.at(-1)).includes('initialAnthropicRejection'), false,
    'the bridge evidence is not exposed as a new wire field');
});
