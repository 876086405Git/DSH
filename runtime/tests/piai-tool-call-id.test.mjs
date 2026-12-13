// Actual Cordis/Loader/LlmRuntime, SDK, BlockAssembler and a loopback HTTP peer.
// Full AgentLoop/JSONL materialization is outside this focused adapter regression.
import assert from 'node:assert/strict';
import test from 'node:test';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { mountPiAi, loadLlmPackage } from '../tools/llm-protocol-fixture.mjs';

const { Context } = await loadLlmPackage('@deepseek-ai/cordis');
const { BlockAssembler, createUserMessage, createToolResultMessage, freezeMessage } = await loadLlmPackage('@deepseek-ai/dsh-llm');
const route = { provider: 'tool-id-fixture', model: 'fixture-model' };
const declaration = { name: 'fixture_probe', description: 'Synthetic tool', parameters: { type: 'object', properties: {} } };
const chunk = (delta, finish_reason = null) => `data: ${JSON.stringify({ id: 'synthetic',
  object: 'chat.completion.chunk', created: 1, model: route.model,
  choices: [{ index: 0, delta, finish_reason }] })}\n\n`;

async function fixture(t) {
  const ctx = new Context(), responses = [], requests = [];
  t.after(() => ctx.fiber.dispose());
  const server = createServer(async (request, response) => {
    requests.push(JSON.parse(Buffer.concat(await Array.fromAsync(request)).toString()));
    const frames = responses.shift();
    if (!frames) { response.writeHead(500).end('Unexpected synthetic request'); return; }
    response.writeHead(200, { 'content-type': 'text/event-stream' });
    response.end(frames.join('') + 'data: [DONE]\n\n');
  });
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  t.after(async () => { server.closeAllConnections(); await new Promise(done => server.close(done)); });
  const key = 'DSH_TOOL_ID_FIXTURE', old = process.env[key]; process.env[key] = 'synthetic-key';
  t.after(() => { if (old === undefined) delete process.env[key]; else process.env[key] = old; });
  await mountPiAi(ctx, { [route.provider]: { api: 'openai-completions',
    baseURL: `http://127.0.0.1:${server.address().port}/v1`, apiKeyEnv: key,
    models: [{ id: route.model }], streamIdleTimeoutMs: 5000 } });
  return { requests, respond: frames => responses.push(frames), async stream(messages) {
    const assembler = new BlockAssembler();
    for await (const piece of ctx.llm.stream({ ...route, tools: [declaration], messages })) assembler.push(piece);
    return assembler.message(route);
  } };
}

for (const [name, fields, expected] of [
  ['empty id', { id: '' }, undefined],
  ['omitted id', {}, undefined],
  ['provider id', { id: 'provider-call-one' }, 'provider-call-one'],
]) test(`${name} yields a stable nonempty id in the serialized replay and tool result`, async t => {
  const f = await fixture(t);
  const user = createUserMessage({ source: { kind: 'user' }, content: [{ type: 'text', text: 'synthetic' }] });
  f.respond([chunk({ role: 'assistant', tool_calls: [{ index: 0, type: 'function', ...fields,
    function: { name: declaration.name, arguments: '{}' } }] }), chunk({}, 'tool_calls')]);
  const first = await f.stream([user]);
  const call = first.content.find(block => block.type === 'tool-call');
  assert(call?.id, 'the actual adapter finalizes the call identity before message validation');
  if (expected !== undefined) assert.equal(call.id, expected);
  const saved = freezeMessage(JSON.parse(JSON.stringify(first)));
  const result = createToolResultMessage({ callId: call.id, isError: false,
    content: [{ type: 'text', text: 'synthetic result' }] });
  f.respond([chunk({ role: 'assistant', content: 'follow-up' }), chunk({}, 'stop')]);
  const next = await f.stream([user, saved, result]);
  assert.equal(next.content[0].text, 'follow-up');
  assert.equal(f.requests[1].messages.find(message => message.tool_calls).tool_calls[0].id, call.id);
  assert.equal(f.requests[1].messages.find(message => message.role === 'tool').tool_call_id, call.id);
});

test('missing provider ids remain distinct when calls finish in the same millisecond', async t => {
  const f = await fixture(t), ids = [];
  const original = Date.now; Date.now = () => 1000; t.after(() => { Date.now = original; });
  for (let run = 0; run < 2; run++) {
    f.respond([chunk({ role: 'assistant', tool_calls: [{ index: 0, type: 'function',
      function: { name: declaration.name, arguments: '{}' } }] }), chunk({}, 'tool_calls')]);
    const message = await f.stream([createUserMessage({ source: { kind: 'user' }, content: [{ type: 'text', text: 'synthetic' }] })]);
    ids.push(message.content.find(block => block.type === 'tool-call').id);
  }
  assert(ids.every(Boolean));
  assert.equal(new Set(ids).size, 2);
});
