// Actual fixed notes runner, Domain/JSON/FS, LlmRuntime, PiAiAdapter and locked SDK.
// Provider configuration, task-agent ownership and loopback responses are controlled.
import assert from 'node:assert/strict';
import test from 'node:test';
import {createHash, randomUUID} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {createServer} from 'node:http';
import {join, resolve} from 'node:path';
import {mountPiAi, loadLlmPackage} from '../tools/llm-protocol-fixture.mjs';
import {fixture, proposal} from './fixtures/companion-notes-runner-fixture.mjs';

const prefix = resolve(process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX);
const lock = JSON.parse(await readFile(new URL('../locks/dsh-0.3.0-rc.2/package-lock.json', import.meta.url), 'utf8'));
const pins = JSON.parse(await readFile(new URL('../patches/pins.json', import.meta.url), 'utf8'));
for (const name of ['@deepseek-ai/dsh-llm', '@deepseek-ai/dsh-llm-pi-ai', '@earendil-works/pi-ai', '@anthropic-ai/sdk']) {
  assert.equal(JSON.parse(await readFile(join(prefix, 'node_modules', name, 'package.json'), 'utf8')).version,
    lock.packages['node_modules/' + name].version, name + ' must match the current runtime lock');
}
for (const patch of ['companion/dsh-llm.diff', 'companion/dsh-llm-pi-ai.diff', 'pi-ai.diff']) {
  for (const [relative, identity] of Object.entries(pins.patches[patch]['0.3.0-rc.2'])) {
    assert.equal(createHash('sha256').update(await readFile(join(prefix, relative))).digest('hex'),
      identity.after, 'complete active producer source: ' + relative);
  }
}

const provider = 'notes-piai-fixture', model = 'notes-piai-model';
const frame = event => `event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`;
const success = [
  {type: 'message_start', message: {id: 'synthetic-message', type: 'message', role: 'assistant', model,
    content: [], stop_reason: null, stop_sequence: null, usage: {input_tokens: 17, output_tokens: 0}}},
  {type: 'content_block_start', index: 0, content_block: {type: 'text', text: ''}},
  {type: 'content_block_delta', index: 0, delta: {type: 'text_delta', text: JSON.stringify(proposal)}},
  {type: 'content_block_stop', index: 0},
  {type: 'message_delta', delta: {stop_reason: 'end_turn', stop_sequence: null}, usage: {output_tokens: 13}},
  {type: 'message_stop'},
].map(frame).join('');

async function source(t, status, response) {
  const requests = [];
  const server = createServer(async (req, res) => {
    const chunks = []; for await (const chunk of req) chunks.push(chunk);
    requests.push({url: req.url, body: JSON.parse(Buffer.concat(chunks))});
    res.writeHead(status, {'content-type': status === 200 ? 'text/event-stream' : 'application/json'});
    res.end(response);
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(async () => {server.closeAllConnections(); await new Promise(resolve => server.close(resolve));});
  const origin = `http://127.0.0.1:${server.address().port}`, nativeFetch = globalThis.fetch;
  t.mock.method(globalThis, 'fetch', (input, init) => {
    assert.equal(new URL(input instanceof Request ? input.url : input).origin, origin);
    return nativeFetch(input, init);
  });
  const {Context} = await loadLlmPackage('@deepseek-ai/cordis');
  const ctx = new Context(); t.after(() => ctx.fiber.dispose());
  const key = 'DSH_NOTES_PIAI_SYNTHETIC_' + randomUUID().replaceAll('-', '_');
  process.env[key] = 'synthetic-notes-key'; t.after(() => {delete process.env[key];});
  await mountPiAi(ctx, {[provider]: {api: 'anthropic-messages', baseURL: origin, apiKeyEnv: key,
    models: [{id: model, input: ['text'], contextWindow: 64000, maxTokens: 4096}],
    streamIdleTimeoutMs: 5000,
    // This public profile makes SDK attempts bounded; runner wake is checked separately.
    retryPolicy: {mode: 'normal', maxRetries: 0}}});
  const f = await fixture(t, {selected: {provider, model}, llm: ctx.get('llm')});
  return {...f, requests, async run() {
    const runner = f.start(); await f.store.create(f.body); await runner.wake(f.body.taskId);
    return runner;
  }};
}

for (const [name, status, response, code] of [
  ['success', 200, success, null],
  ['rate limit', 429, JSON.stringify({type: 'error', error: {type: 'rate_limit_error', message: 'Synthetic rate limit'}}), 'RATE_LIMIT'],
  ['server error', 503, JSON.stringify({type: 'error', error: {type: 'overloaded_error', message: 'Synthetic service unavailable'}}), 'SERVER'],
]) test(`SOURCE_HTTP_IO fixed notes retain the real PiAi ${name} result code`, {concurrency: false, timeout: 15000}, async t => {
  const f = await source(t, status, response), runner = await f.run();
  const snapshot = f.store.snapshot(f.body.taskId), step = snapshot.steps.find(step => step.stepKey === 'model');
  const finish = step.result.observations.find(event => event.type === 'model-finish');
  assert.equal(f.requests.length, 1);
  assert.equal(f.requests[0].url.split('?')[0], '/v1/messages');
  assert.equal(f.requests[0].body.model, model);
  assert.equal(f.requests[0].body.messages.length, 1);
  assert.equal(f.requests[0].body.messages[0].role, 'user');
  assert(!Object.hasOwn(f.requests[0].body, 'tools'));
  assert.equal(finish.reason, code);
  assert.equal(snapshot.state, code === null ? 'done' : 'unknown');
  assert.equal(snapshot.waitReason, code === null ? null : 'model_result_incomplete');
  assert.equal(step.state, code === null ? 'done' : 'unknown');
  assert.equal(step.reason, code === null ? null : 'model_result_incomplete');
  assert.equal(finish.usage.complete, code === null);
  assert.equal(finish.usage.terminal, code === null ? 'complete' : 'provider_error');
  assert.equal(finish.usage.runtime_finish_kind, code === null ? 'stop' : 'error');
  assert.equal(finish.dispatched, null, 'generic adapter handoff is not physical request evidence');
  assert.equal(finish.httpStatus, null);
  assert.equal(finish.usage.output_tokens, null, 'normalized usage must not become provider raw usage');
  assert.equal(f.counters.links, code === null ? 1 : 0);
  assert.equal(snapshot.artifacts.length, code === null ? 1 : 0);
  await runner.wake(f.body.taskId);
  assert.equal(f.requests.length, 1, 'another runner wake must not issue another model attempt');
  assert.equal(f.counters.links, code === null ? 1 : 0);
});
