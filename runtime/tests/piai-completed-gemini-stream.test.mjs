import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
for (const [provider, api] of [['google', 'google-generative-ai'], ['google-vertex', 'google-vertex']]) {
  test(provider + ' keeps confirmed text when the next read loses its socket', { skip: !prefix, timeout: 30000 }, async t => {
    const { streamSimple } = await import(pathToFileURL(resolve(prefix,
      'node_modules/@earendil-works/pi-ai/dist/api/' + api + '.js')));
    let body, socket, graceful, lastRequest, status, contentType;
    let posts = 0;
    const server = createServer(async (req, res) => {
      const input = [];
      for await (const part of req) input.push(part);
      posts++;
      lastRequest = JSON.parse(Buffer.concat(input));
      socket = req.socket;
      res.writeHead(status, { 'content-type': contentType });
      if (graceful) res.end(body);
      else res.write(body);
    });
    server.listen(0, '127.0.0.1'); await once(server, 'listening');
    t.after(async () => { server.closeAllConnections(); await new Promise(done => server.close(done)); });
    const model = { id: 'gemini-2.5-flash', name: 'test', provider, api,
      baseUrl: 'http://127.0.0.1:' + server.address().port + '/v1', input: ['text'], contextWindow: 8192,
      maxTokens: 128, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } };
    const context = { messages: [{ role: 'user', content: 'What did we see?', timestamp: 1 }] };
    const word = 'A bird.';
    const spoken = { index: 0, content: { role: 'model', parts: [{ text: word }] } };
    const final = { ...spoken, finishReason: 'STOP' };
    const counts = (input, output) => ({ promptTokenCount: input, candidatesTokenCount: output,
      totalTokenCount: input + output });
    const packet = (candidates, usageMetadata, responseId = 'one') => ({ responseId, candidates, usageMetadata });
    const textParts = (parts) => packet([{ ...final, content: { role: 'model', parts } }], counts(11, 4));
    const all = packet([final], counts(11, 4));
    const open = packet([spoken]);
    const stop = packet([{ index: 0, finishReason: 'STOP' }], counts(11, 4));
    const late = packet([], counts(14, 6));
    for (const [name, frames, mode, reason, usage, transport = {}] of [
      ['normal end', [all], 'eof', 'stop', [11, 4]],
      ['one complete packet', [all], 'reset', 'stop', [11, 4]],
      ['ordinary text explicitly marked as not thinking', [textParts([{ text: word, thought: false }])], 'reset', 'stop', [11, 4]],
      ['implicit and explicit ordinary text', [textParts([{ text: 'A ' }, { text: 'bird.', thought: false }])], 'reset', 'stop', [11, 4]],
      ['real thought alongside ordinary text', [textParts([{ text: 'thinking', thought: true }, { text: word, thought: false }])], 'reset', 'error'],
      ['signed ordinary text', [textParts([{ text: word, thought: false, thoughtSignature: 'dGVzdA==' }])], 'reset', 'error'],
      ['separate stop', [open, stop], 'reset', 'stop', [11, 4]],
      ['no reported usage', [packet([final])], 'reset', 'stop'],
      ['later revised usage at normal end', [all, late], 'eof', 'stop', [14, 6]],
      ['later revised usage before socket loss', [all, late], 'reset', 'stop', [14, 6]],
      // The 3.6 SDK rejects an explicit API error before the public stream hook.
      ['post-stop error with counts', [all, { ...late, error: { code: 429, status: 'RESOURCE_EXHAUSTED' } }], 'reset', 'error', undefined,
        { observed: 1, errorMessage: /RESOURCE_EXHAUSTED/ }],
      ['post-stop packet with counts and another payload', [all, { ...late, extension: { text: 'next' } }], 'reset', 'error'],
      ['text without a finish', [open], 'reset', 'error'],
      ['empty stop', [packet([{ index: 0, finishReason: 'STOP' }])], 'reset', 'error'],
      ['second candidate', [packet([final, { ...final, index: 1 }])], 'reset', 'error'],
      ['source changes', [open, { ...stop, responseId: 'two' }], 'reset', 'error'],
      ['repeated stop', [all, stop], 'reset', 'error'],
      ['text follows stop', [all, open], 'reset', 'error'],
      ['safety termination', [packet([{ ...final, finishReason: 'SAFETY' }])], 'reset', 'error'],
      ['incomplete data follows stop', [all], 'partial', 'error'],
      ['complete comment after stop', [all], 'reset', 'stop', [11, 4], { tail: ': keepalive\n\n' }],
      ['unknown named event after stop', [all], 'reset', 'error', undefined, { tail: 'event: vendor\ndata: {}\n\n' }],
      ['comment with an unrecognized field after stop', [all], 'reset', 'error', undefined, { tail: ': keepalive\nid: ambiguous\n\n' }],
      ['incomplete UTF-8 after stop', [all], 'reset', 'error', undefined, { tail: Buffer.from([0xe2, 0x82]) }],
      ['unframed whitespace after stop', [all], 'reset', 'error', undefined, { tail: ' \n' }],
      ['non-200 success is outside the completion proof', [all], 'reset', 'error', undefined, { status: 201 }],
      ['non-SSE media type is outside the completion proof', [all], 'reset', 'error', undefined, { contentType: 'application/json' }],
      ['SSE media type permits case and charset', [all], 'reset', 'stop', [11, 4], { contentType: 'TEXT/EVENT-STREAM; charset=utf-8' }],
      ['caller cancels', [all], 'abort', 'aborted'],
    ]) await t.test(name, async () => {
      const before = posts;
      const controller = new AbortController();
      graceful = mode === 'eof';
      status = transport.status ?? 200;
      contentType = transport.contentType ?? 'text/event-stream';
      body = frames.map(event => 'data: ' + JSON.stringify(event) + '\n\n').join('');
      if (mode === 'partial') body += 'data: {"candidates":';
      if (transport.tail !== undefined) body = Buffer.concat([Buffer.from(body), Buffer.from(transport.tail)]);
      let observed = 0;
      const stream = streamSimple(model, context, { apiKey: 'fixture-credential', maxRetries: 0, signal: controller.signal,
        onProviderStreamEvent() {
          if (++observed !== frames.length || graceful) return;
          if (mode === 'abort') controller.abort();
          socket.destroy();
        },
      });
      const deltas = [];
      for await (const event of stream) if (event.type === 'text_delta') deltas.push(event.delta);
      const reply = await stream.result();
      assert.equal(posts, before + 1);
      assert.ok(lastRequest.contents.length);
      assert.equal(observed, transport.observed ?? frames.length);
      assert.equal(reply.stopReason, reason, reply.errorMessage);
      if (transport.errorMessage) assert.match(reply.errorMessage, transport.errorMessage);
      if (reason === 'stop') {
        assert.equal(deltas.join(''), word);
        assert.deepEqual(reply.content.map(part => part.text), [word]);
        if (usage) assert.deepEqual([reply.usage.input, reply.usage.output], usage);
      }
    });
  });
}
