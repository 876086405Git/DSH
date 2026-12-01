import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
const options = { skip: !prefix && 'prepared DSH prefix required' };
const google = 'https://generativelanguage.googleapis.com/v1beta/openai/';
const other = 'https://example.invalid/v1';
const signature = 'first+/opaque==';
const tools = [{ name: 'lookup', description: 'Look up an item.', parameters: { type: 'object', properties: {} } }];
const messages = [
  { role: 'system', content: 'Use lookup.', toolsAdded: tools, timestamp: 0 },
  { role: 'user', content: 'Look up both items.', timestamp: 1 },
];

function response(chunks) {
  const events = chunks.map(choice => 'data: ' + JSON.stringify({ choices: [{ index: 0, ...choice }] }));
  return new Response([...events, 'data: [DONE]', ''].join('\n\n'), {
    headers: { 'content-type': 'text/event-stream' },
  });
}

async function roundTrip(source, destination, { wireSignature = signature, savedSignature } = {}) {
  const { stream } = await import(pathToFileURL(resolve(prefix, 'node_modules/@earendil-works/pi-ai/dist/api/openai-completions.js')));
  const model = {
    api: 'openai-completions', id: 'test-model', provider: 'custom', baseUrl: source,
    input: ['text'], contextWindow: 8192, maxTokens: 1024, reasoning: true,
    compat: { supportsStore: false },
    cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
  };
  const request = { apiKey: 'synthetic', maxRetries: 0 };
  const assistant = await stream(model, { messages }, {
    ...request,
    fetch: async () => response([
      { delta: { tool_calls: ['one', 'two'].map((id, index) => ({
        id, index, type: 'function', function: { name: 'lookup', arguments: '{}' },
      })) } },
      { delta: { tool_calls: [{ index: 0, extra_content: { google: { thought_signature: wireSignature } } }] } },
      { delta: { tool_calls: [
        { index: 0, extra_content: { google: { thought_signature: 'later-value' } } },
        { index: 1, extra_content: { google: { thought_signature: '' } } },
      ] } },
      { delta: {}, finish_reason: 'tool_calls' },
    ]),
  }).result();
  assert.equal(assistant.stopReason, 'toolUse');
  const history = JSON.parse(JSON.stringify(assistant));
  if (savedSignature !== undefined) history.content[0].thoughtSignature = savedSignature;
  const results = history.content.map(call => ({
    role: 'toolResult', toolCallId: call.id, toolName: call.name, isError: false,
    content: [{ type: 'text', text: 'Found.' }], timestamp: 2,
  }));
  let calls;
  const followup = await stream({ ...model, baseUrl: destination }, {
    messages: [...messages, history, ...results],
  }, {
    ...request,
    fetch: async (input, init) => {
      const body = JSON.parse(init?.body ?? await input.text());
      calls = body.messages.find(message => message.role === 'assistant').tool_calls;
      return response([{ delta: { content: 'Done.' }, finish_reason: 'stop' }]);
    },
  }).result();
  assert.equal(followup.stopReason, 'stop');
  return calls;
}

for (const [name, source, destination, signed] of [
  ['Google replays the signed call and leaves its parallel sibling unsigned', google, google, true],
  ['an unrelated endpoint does not replay a Google signature', google, other, false],
  ['a non-Google stream cannot supply a Google signature', other, google, false],
]) {
  test(name, options, async () => {
    const calls = await roundTrip(source, destination);
    assert.deepEqual(calls, ['one', 'two'].map(id => ({
      id, type: 'function', function: { name: 'lookup', arguments: '{}' },
      ...(signed && id === 'one' ? { extra_content: { google: { thought_signature: signature } } } : {}),
    })));
  });
}

test('a saved legacy encrypted reasoning detail stays out of Google tool signatures', options, async () => {
  const savedSignature = JSON.stringify({ type: 'reasoning.encrypted', id: 'old-id', data: 'old-data' });
  const calls = await roundTrip(other, google, { savedSignature });
  assert.ok(calls.every(call => call.extra_content === undefined));
});

test('Google tool signatures can carry opaque JSON strings', options, async () => {
  const wireSignature = '{"value": "opaque"}';
  const calls = await roundTrip(google, google, { wireSignature });
  assert.equal(calls[0].extra_content.google.thought_signature, wireSignature);
  assert.equal(calls[1].extra_content, undefined);
});
