// Actual Cordis/Loader/LlmRuntime, adapter, protocol SDK and loopback HTTP.
// Synthetic wire frames test evidence presence; no paid provider request.
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import test from 'node:test';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
const enabled = { skip: !prefix };
let sequence = 0;

async function fixture(t, api) {
  const { mountPiAi, loadLlmPackage } = await import('../tools/llm-protocol-fixture.mjs');
  const { Context } = await loadLlmPackage('@deepseek-ai/cordis');
  let wire = '', requests = 0;
  const server = createServer(async (request, response) => {
    const body = JSON.parse(Buffer.concat(await Array.fromAsync(request)).toString());
    assert(body.messages || body.input || body.contents, 'the real SDK serialized the request');
    requests++;
    response.writeHead(200, { 'content-type': 'text/event-stream' });
    response.end(wire);
  });
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  t.after(async () => { server.closeAllConnections(); await new Promise(resolve => server.close(resolve)); });
  const credential = `DSH_USAGE_EVIDENCE_FIXTURE_${++sequence}`;
  const previous = process.env[credential];
  process.env[credential] = 'synthetic-key';
  t.after(() => { if (previous === undefined) delete process.env[credential]; else process.env[credential] = previous; });
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  await mountPiAi(ctx, { 'usage-fixture': {
    api, baseURL: `http://127.0.0.1:${server.address().port}/v1`, apiKeyEnv: credential,
    models: [{ id: 'fixture-model', contextWindow: 64000, maxTokens: 512 }],
  } });
  return async (rows, finish = 'stop') => {
    wire = rows.map(row => `${row.type ? `event: ${row.type}\n` : ''}data: ${JSON.stringify(row)}\n\n`).join('') +
      (api === 'openai-completions' ? 'data: [DONE]\n\n' : '');
    const before = requests;
    const chunks = await Array.fromAsync(ctx.llm.stream({ provider: 'usage-fixture', model: 'fixture-model', tools: [],
      messages: [{ role: 'user', content: [{ type: 'text', text: 'Synthetic usage capture.' }] }] }));
    assert.equal(requests, before + 1);
    assert.equal(chunks.at(-1).reason.kind, finish, JSON.stringify(chunks.at(-1)));
    const usage = chunks.findLast(chunk => chunk.type === 'usage')?.usage;
    assert(usage, 'the actual adapter emitted terminal usage');
    return usage;
  };
}

function openAIFrames(chat, earlier, later, lastId) {
  if (chat) return [
    { id: 'same', model: 'fixture-model', choices: [{ index: 0, delta: { role: 'assistant', content: 'ok' }, finish_reason: null }], usage: earlier },
    { id: lastId, model: 'fixture-model', choices: [{ index: 0, delta: {}, finish_reason: 'stop' }], usage: later },
  ];
  const item = { type: 'message', id: 'message-one', role: 'assistant', status: 'completed',
    content: [{ type: 'output_text', text: 'ok', annotations: [] }] };
  return [
    { type: 'response.created', response: { object: 'response', id: 'same', status: 'in_progress', output: [], usage: earlier } },
    { type: 'response.output_item.added', output_index: 0, item: { ...item, status: 'in_progress', content: [] } },
    { type: 'response.output_text.delta', item_id: item.id, output_index: 0, content_index: 0, delta: 'ok' },
    { type: 'response.output_item.done', output_index: 0, item },
    { type: 'response.completed', response: { object: 'response', id: lastId, status: 'completed', output: [item], usage: later } },
  ];
}

for (const api of ['openai-completions', 'openai-responses']) {
  test(`${api} reports only cumulative counters actually observed for this response`, enabled, async t => {
    const run = await fixture(t, api), chat = api === 'openai-completions';
    const input = chat ? 'prompt_tokens' : 'input_tokens';
    const output = chat ? 'completion_tokens' : 'output_tokens';
    const details = `${input}_details`;
    const inputReport = value => chat ? { inputTokens: value } : { inputTokens: value, cacheReadTokens: 0, cacheWriteTokens: 0 };
    for (const [name, first, last, id, expected] of [
      ['absent counters', undefined, undefined, 'same', {}],
      ['observed zero input', { [input]: 0 }, undefined, 'same', inputReport(0)],
      ['observed zero output', { [output]: 0 }, undefined, 'same', { outputTokens: 0 }],
      ['sparse input then output', { [input]: 100 }, { [output]: 7 }, 'same', { ...inputReport(100), outputTokens: 7 }],
      ['sparse output then input', { [output]: 7 }, { [input]: 100 }, 'same', { ...inputReport(100), outputTokens: 7 }],
      ['null does not erase a count', { [input]: 100, [output]: 7 }, { [input]: null, [output]: 0 }, 'same', { ...inputReport(100), outputTokens: 0 }],
      ['a new response starts without prior evidence', { [input]: 100, [output]: 7 }, undefined, 'other', {}],
      ['invalid input remains invalid evidence', { [input]: -1 }, { [output]: 0 }, 'same', { ...inputReport(-1), outputTokens: 0 }],
      ['split cache details', { [input]: 100, [details]: { cached_tokens: 30 } },
        { [details]: { cache_write_tokens: 10 }, [output]: 7 }, 'same',
        { inputTokens: 60, cacheReadTokens: 30, cacheWriteTokens: 10, outputTokens: 7 }],
    ]) await t.test(name, async () => {
      const usage = await run(openAIFrames(chat, first, last, id));
      assert.deepEqual(usage.reported, expected);
      if (expected.inputTokens >= 0) assert.equal(usage.inputTokens, expected.inputTokens);
      if (expected.outputTokens >= 0) assert.equal(usage.outputTokens, expected.outputTokens);
    });
    if (chat) for (const [name, first, last, id, expected] of [
      ['anonymous non-usage terminator does not reset', { prompt_tokens: 100, completion_tokens: 7 }, undefined, undefined, { inputTokens: 100, outputTokens: 7 }],
      ['anonymous usage starts a separate snapshot', { prompt_tokens: 100 }, { completion_tokens: 7 }, undefined, { outputTokens: 7 }],
      ['cache count without a prompt count', undefined, { prompt_cache_hit_tokens: 30 }, 'same', { cacheReadTokens: 30 }],
      ['cache alias explicitly revises to zero', { prompt_tokens: 100, prompt_tokens_details: { cached_tokens: 30 } },
        { cached_tokens: 0 }, 'same', { inputTokens: 100, cacheReadTokens: 0 }],
    ]) await t.test(name, async () => {
      assert.deepEqual((await run(openAIFrames(true, first, last, id))).reported, expected);
    });
  });
}

function messagesFrames(first, later) {
  return [
    { type: 'message_start', message: { id: 'messages-one', type: 'message', model: 'fixture-model', role: 'assistant', content: [], usage: first } },
    { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } },
    { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: 'ok' } },
    { type: 'content_block_stop', index: 0 },
    { type: 'message_delta', delta: { stop_reason: 'end_turn', stop_sequence: null }, usage: later },
    { type: 'message_stop' },
  ];
}

test('Anthropic Messages preserves independent zero, cache and sparse delta evidence', enabled, async t => {
  const run = await fixture(t, 'anthropic-messages');
  for (const [name, first, later, expected] of [
    ['missing opening usage remains a valid stream', undefined, { input_tokens: 5, output_tokens: 0 }, { inputTokens: 5, outputTokens: 0 }],
    ['opening running zero is not output evidence', { input_tokens: 5, output_tokens: 0 }, undefined, { inputTokens: 5 }],
    ['delta cache does not require input', { input_tokens: 5 }, { cache_read_input_tokens: 30, cache_creation_input_tokens: 0, output_tokens: 7 },
      { inputTokens: 5, cacheReadTokens: 30, cacheWriteTokens: 0, outputTokens: 7 }],
    ['delta zero revises input independently', { input_tokens: 5, cache_read_input_tokens: 30 }, { input_tokens: 0, output_tokens: 0 },
      { inputTokens: 0, cacheReadTokens: 30, outputTokens: 0 }],
    ['cache zero and null input retain the earlier count', { input_tokens: 5, cache_read_input_tokens: 30 }, { input_tokens: null, cache_read_input_tokens: 0, output_tokens: 7 },
      { inputTokens: 5, cacheReadTokens: 0, outputTokens: 7 }],
  ]) await t.test(name, async () => {
    assert.deepEqual((await run(messagesFrames(first, later))).reported, expected);
  });
});

test('Gemini usage uses response snapshots and preserves omitted versus zero counters', enabled, async t => {
  const run = await fixture(t, 'google-generative-ai');
  for (const [name, first, later, lastId, expected] of [
    ['prompt precedes output and cache', { promptTokenCount: 100 }, { cachedContentTokenCount: 30, candidatesTokenCount: 5, thoughtsTokenCount: 2 }, 'same',
      { inputTokens: 70, cacheReadTokens: 30, cacheWriteTokens: 0, outputTokens: 7 }],
    ['output remains when later metadata omits it', { candidatesTokenCount: 5, thoughtsTokenCount: 2 }, { promptTokenCount: 100 }, 'same',
      { inputTokens: 100, cacheWriteTokens: 0, outputTokens: 7 }],
    ['explicit zero corrects previous output', { candidatesTokenCount: 5, thoughtsTokenCount: 2 }, { candidatesTokenCount: 0, thoughtsTokenCount: 0 }, 'same', { outputTokens: 0 }],
    ['null leaves observed counters intact', { promptTokenCount: 100, cachedContentTokenCount: 30 }, { promptTokenCount: null, cachedContentTokenCount: null }, 'same',
      { inputTokens: 70, cacheReadTokens: 30, cacheWriteTokens: 0 }],
    ['changed response identity has no prior evidence', { promptTokenCount: 100, candidatesTokenCount: 5 }, undefined, 'other', {}],
    ['cache alone remains independently reported', undefined, { cachedContentTokenCount: 0 }, 'same', { cacheReadTokens: 0 }],
    ['cache greater than prompt is invalid input evidence', { promptTokenCount: 5 }, { cachedContentTokenCount: 30 }, 'same',
      { inputTokens: -1, cacheReadTokens: 30, cacheWriteTokens: 0 }],
  ]) await t.test(name, async () => {
    const rows = [
      { responseId: 'same', candidates: [{ index: 0, content: { role: 'model', parts: [{ text: 'ok' }] } }], usageMetadata: first },
      { responseId: lastId, candidates: [{ index: 0, finishReason: 'STOP' }], usageMetadata: later },
    ];
    assert.deepEqual((await run(rows)).reported, expected);
  });
});
