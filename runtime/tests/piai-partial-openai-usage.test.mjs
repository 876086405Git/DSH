import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';
import { piAiSse } from './fixtures/companion-auxiliary-source.mjs';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
for (const api of ['openai-completions', 'openai-responses']) {
  test(api + ' keeps counters observed on previous frames of the same response', { skip: !prefix }, async t => {
    const { streamSimple } = await import(pathToFileURL(resolve(prefix,
      'node_modules/@earendil-works/pi-ai/dist/api/' + api + '.js')));
    const completions = api === 'openai-completions';
    const input = completions ? 'prompt_tokens' : 'input_tokens';
    const output = completions ? 'completion_tokens' : 'output_tokens';
    const details = input + '_details';
    const model = { id: 'chosen-piai-model', name: 'test', api, provider: 'test',
      baseUrl: 'https://synthetic.invalid/v1', input: ['text'], contextWindow: 64000, maxTokens: 16000,
      cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } };
    const context = { messages: [{ role: 'user', content: 'Which book?', timestamp: 1 }] };
    for (const [name, earlier, later, expected] of [
      ['input first', { [input]: 30000 }, { [output]: 2 }, [30000, 2, 0, 0]],
      ['output first', { [output]: 14000 }, { [input]: 5 }, [5, 14000, 0, 0]],
      ['revised output', { [output]: 7 }, { [output]: 9 }, [0, 9, 0, 0]],
      ['explicit zero', { [output]: 7 }, { [output]: 0 }, [0, 0, 0, 0]],
      ['split cache details', { [input]: 100, [details]: { cached_tokens: 30 } },
        { [details]: { cache_write_tokens: 10 }, [output]: 7 }, [60, 7, 30, 10]],
      ['later null input', { [input]: 30000 }, { [input]: null, [output]: 2 }, [30000, 2, 0, 0]],
      ['later null details', { [input]: 100, [details]: { cached_tokens: 30, cache_write_tokens: 10 } },
        { [details]: null, [output]: 7 }, [60, 7, 30, 10]],
      ['later null detail field', { [input]: 100, [details]: { cached_tokens: 30 } },
        { [details]: { cached_tokens: null }, [output]: 7 }, [70, 7, 30, 0]],
      ...(completions ? [
        ['cache alias changes', { [input]: 100, [details]: { cached_tokens: 30 } },
          { prompt_cache_hit_tokens: 10, [output]: 3 }, [90, 3, 10, 0]],
        ['cache alias zero', { [input]: 100, [details]: { cached_tokens: 30 } },
          { cached_tokens: 0, [output]: 3 }, [100, 3, 0, 0]],
      ] : []),
      ['all absent', undefined, undefined, [0, 0, 0, 0]],
    ]) await t.test(name, async () => {
      const rows = (await piAiSse(api).text()).split('\n').filter(line =>
        line.startsWith('data: {')).map(line => JSON.parse(line.slice(6)));
      const start = completions ? rows[0] : rows[0].response;
      const finish = completions ? rows.at(-1) : rows.at(-1).response;
      start.usage = earlier;
      finish.usage = later;
      const data = rows.map(row => 'data: ' + JSON.stringify(row) + '\n\n').join('') +
        (completions ? 'data: [DONE]\n\n' : '');
      const stream = streamSimple(model, context, {
        apiKey: 'synthetic', maxRetries: 0, fetch: async () =>
          new Response(data, { headers: { 'content-type': 'text/event-stream' } }),
      });
      const reply = await stream.result();
      assert.equal(reply.stopReason, 'stop', reply.errorMessage);
      assert.deepEqual([reply.usage.input, reply.usage.output, reply.usage.cacheRead, reply.usage.cacheWrite], expected);
    });
  });
}
