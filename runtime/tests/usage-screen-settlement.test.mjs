import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { request } from 'node:http';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';
import * as Bridge from '../bridge/dsh-go-bridge/lib/index.js';
import { createUsage } from '../bridge/dsh-go-bridge/lib/usage.js';

const prefix = process.env.DSH_PREFIX;
const options = { skip: !prefix && 'prepared S01/S02 0.3 runtime required', timeout: 15000 };

// Uses the same public boot/Agent/SessionData boundaries as companion-screen-lines.
// The real Bridge owns the observer. Only provider transport, controller lookup,
// permission selection and HTTP admission are controlled; no account is used.
async function fixture(t) {
  const base = resolve(prefix, 'node_modules/@deepseek-ai');
  const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')));
  const home = await mkdtemp(join(tmpdir(), 'dsh-usage-screen-'));
  const previousHome = process.env.DSH_HOME, originalFetch = globalThis.fetch;
  process.env.DSH_HOME = home;
  let ctx, responseKind = 'normal';
  const requests = [];
  t.after(async () => {
    try { await ctx?.fiber.dispose(); }
    finally {
      globalThis.fetch = originalFetch;
      if (previousHome === undefined) delete process.env.DSH_HOME;
      else process.env.DSH_HOME = previousHome;
      await rm(home, { recursive: true, force: true });
    }
  });
  globalThis.fetch = async (input, init = {}) => {
    const url = new URL(typeof input === 'string' || input instanceof URL ? input : input.url);
    assert.equal(url.href, 'https://screen-usage.invalid/anthropic/v1/messages');
    init.signal?.throwIfAborted();
    requests.push({ mode: responseKind, body: JSON.parse(init.body) });
    const usage = responseKind === 'missing' ? {} : {
      start: { input_tokens: 5, output_tokens: 0 },
      final: { output_tokens: responseKind === 'partial' ? 2 : 3 },
    };
    const events = [
      { type: 'message_start', message: { id: 'fixture-reply', type: 'message', role: 'assistant',
        model: 'fixture-model', content: [], ...(usage.start ? { usage: usage.start } : {}) } },
      { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } },
      { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: 'Actual loop reply.' } },
      { type: 'content_block_stop', index: 0 },
      { type: 'message_delta', delta: { stop_reason: 'end_turn' }, ...(usage.final ? { usage: usage.final } : {}) },
      ...(responseKind === 'partial' ? [] : [{ type: 'message_stop' }]),
    ];
    return new Response(events.map(event => `event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`).join(''),
      { headers: { 'content-type': 'text/event-stream' } });
  };
  const [boot, llm, deepseek] = await Promise.all(['dsh-app-boot', 'dsh-llm', 'dsh-llm-deepseek'].map(load));
  const entry = (id, name, config = {}) => ({ id, name: pathToFileURL(join(base, name, 'lib/index.js')).href, config });
  const main = join(home, 'fixture-main.json');
  await writeFile(main, JSON.stringify([
    entry('data', 'dsh-session-data-persisted'), entry('sessions', 'dsh-session-store'),
    entry('projections', 'dsh-session-projection'), entry('agents', 'dsh-agent'),
    entry('presets', 'dsh-agent-preset-registry', { default: 'dsh-go-companion-full' }),
    entry('prompt', 'dsh-system-prompt', { includeHarnessIdentity: true, includeRuntimeContext: true }),
    entry('llm', 'dsh-llm'), entry('tools', 'dsh-tools'), entry('native', 'dsh-tool-registry-native'),
    entry('loop', 'dsh-agent-loop'),
  ]));
  ctx = await boot.boot('dsh', main, [], host => {
    host.provide('profileContext', { dir: home, installAnchor: join(base, 'dsh-session/package.json') });
    host.provide('permissionPresets', { current: () => 'workspace-write' });
  });
  const route = { provider: 'fixture-provider', model: 'fixture-model', reasoningEffort: 'off', maxTokens: 128 };
  const providerOptions = deepseek.resolveAdapterOptions({
    baseURL: 'https://screen-usage.invalid/anthropic', thinking: 'disabled', maxTokens: 128,
    defaultContextWindow: 8192, models: [{ id: route.model, inputModalities: ['text'], contextWindow: 8192, maxTokens: 128 }],
    streamIdleTimeoutMs: 5000, retryPolicy: { mode: 'normal', maxRetries: 0,
      backoff: { initialDelayMs: 1, maxDelayMs: 1, jitterRatio: 0 } },
  });
  ctx.llm.registerAdapter([route.provider], new deepseek.DeepSeekAdapter({
    options: () => providerOptions,
    resolveAuth: async () => ({ headers: { authorization: 'Bearer synthetic-not-a-credential' } }),
    prepareExtensions: async () => ({ fields: {}, accept: async () => {} }),
    onExtensionsOmitted() {}, onExtensionsUnaccepted() {}, resolveUserId: () => 'fixture-user',
  }));
  ctx.provide('sessionController', { async resolveAgent(id) { return { agent: ctx.agents.get(id) }; } });
  await ctx.plugin(Bridge, { persist: false }).await();
  await ctx.plugin(await load('dsh-session-persistence-jsonl'), {
    root: join(home, 'sessions'), compression: 'none', listConcurrency: 1,
  }).await();
  await ctx.agentPresets.register({ id: 'dsh-go-companion-full', plugins: [{ id: 'companion-full-context',
    name: new URL('../bridge/dsh-go-bridge/lib/companion/full-context.js', import.meta.url).href }] });
  const { agent } = await ctx.agents.create({ sessionId: 'SCREEN_USAGE', agentOptions: route,
    meta: { cwd: home, agentPreset: 'dsh-go-companion-full' },
    setup: async agentCtx => { await ctx.agentPresets.mount(agentCtx, 'dsh-go-companion-full'); },
  });
  const { Peer } = await load('dsh-client-connection');
  const peer = new Peer(ctx, { principal: { kind: 'owner' } });
  const admit = req => req.headers.authorization === 'Bearer usage-fixture' ? { peer } : { rejection: 401 };
  ctx.provide('connection', { admit });
  ctx.on('webserver/authorize', req => admit(req).peer ? { kind: 'allow', peer } : { kind: 'deny', status: 401 });
  await ctx.plugin((await load('dsh-host-webserver')).default,
    { host: '127.0.0.1', port: 0, compression: 'none' }).await();
  return {
    ctx, agent, requests,
    async send(kind) {
      responseKind = kind;
      agent.followup(llm.createUserMessage({ source: { kind: 'user' }, content: [{ type: 'text', text: kind }] }));
      await agent.whenIdle();
    },
    pull: () => new Promise((resolveReply, reject) => {
      const req = request(new URL('/dsh-go/v1/usage/collect', ctx.webServer.getOrigin()), {
        method: 'POST', headers: { authorization: 'Bearer usage-fixture' },
      }, res => {
        let body = ''; res.setEncoding('utf8'); res.on('data', part => { body += part; });
        res.on('end', () => {
          try { assert.equal(res.statusCode, 200, body); resolveReply(JSON.parse(body)); }
          catch (error) { reject(error); }
        });
      });
      req.on('error', reject); req.end('on');
    }),
  };
}

test('actual screen mirrors do not add engine settlements; normal, missing and partial model calls do', options, async t => {
  const f = await fixture(t), events = [];
  f.ctx.on('session/event', (session, event) => {
    if (session === f.agent.session && event.type.startsWith('assistant/')) events.push(event);
  });
  const day = snapshot => Object.values(snapshot.days)[0];
  assert.equal(day(await f.pull()).counts[0], 0);
  const screen = f.ctx.get('dshGoCompanionScreenLines');
  for (const owner of [f.agent.id, '']) {
    const item = { sessionId: f.agent.id, id: `screen:${owner}:${randomUUID()}`,
      text: 'Previously displayed words.', saidAtUtc: Date.UTC(2026, 11, 1, 10),
      source: { provider: 'screen-provider', model: 'screen-model' } };
    assert.equal((await screen.append(item)).status, 'appended');
    assert.equal(events.at(-1).data.message.id, item.id);
    assert.equal(events.at(-1).data.saidAtUtc, item.saidAtUtc);
    assert.equal((await screen.append(item)).status, 'duplicate');
  }
  assert.equal(f.requests.length, 0);
  assert.equal(events.length, 2);
  const afterMirrors = day(await f.pull());
  await f.send('normal'); await f.send('missing'); await f.send('partial');
  const afterCalls = day(await f.pull());
  assert.equal(f.requests.length, 3);
  assert.deepEqual(events.slice(2).map(event => event.type),
    ['assistant/message', 'assistant/message', 'assistant/attempt']);
  assert(events.slice(2).every(event => !event.data.message?.id.startsWith('screen:')));
  console.log('screen usage observation ' + JSON.stringify({ afterMirrors, afterCalls, modelRequests: f.requests.length }));
  assert.equal(afterMirrors.counts[0], 0, 'saving screen words did not make a model request');
  assert.equal(afterCalls.counts[0], 3);
  assert.deepEqual(afterCalls.counts.slice(1, 6), [1, 0, 1, 1, 0]);
  assert.deepEqual(afterCalls.counts.slice(6, 11), [1, 0, 1, 1, 0]);
  assert.deepEqual(afterCalls.values.slice(0, 2), [5, 3]);
  assert.deepEqual(afterCalls.values.slice(8), [5, 2]);
});

test('ordinary sparse and legacy settlements keep missing, partial and explicit-zero classification', () => {
  const usage = createUsage(); usage.pull(true);
  usage.observe({ type: 'assistant/message', data: { message: { id: 'ordinary' }, stream: [] } });
  usage.observe({ type: 'assistant/attempt', data: { stream: [] } });
  usage.observe({ type: 'assistant/message', data: { usage: { inputTokens: 0, outputTokens: 0 } } });
  usage.observe({ type: 'assistant/message', data: { interrupted: true, usage: { inputTokens: 7, outputTokens: 2 } } });
  usage.observe({ type: 'assistant/message', data: { usage: { reported: { inputTokens: 0, outputTokens: 0 } } } });
  const row = Object.values(usage.pull(true).days)[0];
  assert.equal(row.counts[0], 5);
  assert.deepEqual(row.counts.slice(1, 6), [0, 1, 1, 3, 0]);
  assert.deepEqual(row.counts.slice(6, 11), [0, 1, 1, 3, 0]);
  assert.deepEqual(row.values.slice(0, 2), [0, 0]);
  assert.deepEqual(row.values.slice(8), [7, 2]);
});
