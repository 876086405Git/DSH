import test from 'node:test';
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
const options = { skip: !prefix && 'prepared DSH prefix required' };
const text = '{"scene":"reading","quip":"汉🚲灯"}';
const model = {
  id: 'reader', name: 'Reader', api: 'anthropic-messages', provider: 'custom-fixture',
  baseUrl: 'https://model.invalid', input: ['text'], reasoning: false, contextWindow: 8192, maxTokens: 256,
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
};

function responseBytes(eol, finished = true) {
  const events = [
    { type: 'message_start', message: { id: 'm', type: 'message', role: 'assistant', model: model.id,
      content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 9, output_tokens: 0 } } },
    { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } },
    { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text } },
    { type: 'content_block_stop', index: 0 },
    ...(finished ? [
      { type: 'message_delta', delta: { stop_reason: 'end_turn', stop_sequence: null }, usage: { output_tokens: 5 } },
      { type: 'message_stop' },
    ] : []),
  ];
  return Buffer.from(events.map(event =>
    ['event: ' + event.type, 'data: ' + JSON.stringify(event), '', ''].join(eol)).join(''));
}

async function read(body, cuts = []) {
  const { streamSimple } = await import(pathToFileURL(resolve(prefix,
    'node_modules/@earendil-works/pi-ai/dist/api/anthropic-messages.js')));
  let requests = 0;
  const message = await streamSimple(model, { messages: [{ role: 'user', content: '读书', timestamp: 0 }] }, {
    apiKey: 'offline', maxRetries: 0, fetch: async () => {
      requests++;
      const stream = new ReadableStream({ start(controller) {
        let from = 0;
        for (const end of [...cuts, body.length]) {
          controller.enqueue(body.subarray(from, end));
          from = end;
        }
        controller.close();
      } });
      return new Response(stream, { headers: { 'content-type': 'text/event-stream' } });
    },
  }).result();
  assert.equal(requests, 1);
  return { stop: message.stopReason, text: message.content.filter(block => block.type === 'text')
    .map(block => block.text).join(''), input: message.usage.input, output: message.usage.output };
}

test('Anthropic keeps the same message and usage across a split CRLF or UTF-8 character', options, async () => {
  const bytes = responseBytes('\r\n');
  const expected = { stop: 'stop', text, input: 9, output: 5 };
  assert.deepEqual(await read(bytes), expected);
  assert.deepEqual(await read(bytes, [bytes.indexOf('🚲') + 1]), expected);
  assert.deepEqual(await read(bytes, [bytes.indexOf('\r\n') + 1]), expected);
});

test('Anthropic accepts CR-only endings and preserves an unfinished stream', options, async () => {
  const cr = responseBytes('\r');
  assert.deepEqual(await read(cr, [cr.indexOf('\r') + 1, cr.length - 1]), { stop: 'stop', text, input: 9, output: 5 });
  const cut = responseBytes('\r\n', false);
  const unfinished = await read(cut);
  assert.equal(unfinished.stop, 'error');
  assert.equal(unfinished.input, 9);
  assert.deepEqual(await read(cut, [cut.indexOf('\r\n') + 1]), unfinished);
});
