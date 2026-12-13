// Actual 0.3 title executor and BasicCompactionEngine, with real Cordis,
// Session/Store/Data/Projections, token meter and LlmRuntime. Only the model
// adapter and Agent shape are controlled. This invokes the summarization hook,
// not the automatic pressure/replacement transaction or a physical provider.
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import fs from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';
import test from 'node:test';

const prefix = process.env.DSH_COMPANION_AUX_GATES_PREFIX;
const integration = (name, run) => test(name, {
  skip: !prefix && 'Set DSH_COMPANION_AUX_GATES_PREFIX to the verified 0.3 companion prefix',
  concurrency: false, timeout: 15000,
}, run);

async function fixture(t) {
  const base = join(resolve(prefix), 'node_modules', '@deepseek-ai');
  const pins = JSON.parse(await fs.readFile(new URL('../patches/pins.json', import.meta.url), 'utf8'));
  for (const name of ['dsh-llm', 'dsh-session', 'dsh-session-store', 'dsh-session-data-persisted',
    'dsh-compaction-basic', 'dsh-session-title-llm']) {
    assert.equal(JSON.parse(await fs.readFile(join(base, name, 'package.json'), 'utf8')).version, '0.3.0-rc.1');
    const bytes = await fs.readFile(join(base, name, 'lib/index.js'));
    assert.equal(createHash('sha256').update(bytes).digest('hex'),
      pins.patches[`companion/${name}.diff`]['0.3.0-rc.1'][`node_modules/@deepseek-ai/${name}/lib/index.js`].after);
  }
  const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')).href);
  const [cordis, llm, store, titles] = await Promise.all([
    load('cordis'), load('dsh-llm'), load('dsh-session-store'), load('dsh-session-title-llm'),
  ]);
  const home = await fs.mkdtemp(join(tmpdir(), 'companion-aux-gates-')), oldHome = process.env.DSH_HOME;
  process.env.DSH_HOME = home;
  const ctx = new cordis.Context();
  t.after(async () => {
    await ctx.fiber.dispose();
    if (oldHome === undefined) delete process.env.DSH_HOME; else process.env.DSH_HOME = oldHome;
    await fs.rm(home, { recursive: true, force: true });
  });
  for (const name of ['dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
    'dsh-agent', 'dsh-llm', 'dsh-token-meter', 'dsh-compaction-basic']) {
    const module = await load(name);
    await ctx.plugin(module.default, name === 'dsh-compaction-basic' ? { auto: false, maxTokens: 4000 } : {});
  }
  const preparedCalls = [], dispatched = [], route = { provider: 'aux-gates-test', model: 'fixture-model' };
  const model = { provider: route.provider, id: route.model, name: 'Controlled auxiliary model',
    inputModalities: ['text'], context: { contextWindow: 8192 } };
  ctx.llm.registerAdapter([route.provider], {
    providerInfo: id => ({ id, name: 'Controlled auxiliary adapter' }), providerRetryPolicy: () => undefined,
    resolveModel: async () => model,
    async prepareCall(config) {
      preparedCalls.push(config);
      return { model, stream: options => (async function* () {
        dispatched.push(options);
        yield { type: 'text-delta', index: 0, text: 'completed auxiliary output' };
        yield { type: 'finish', reason: { kind: 'stop' } };
      })() };
    },
  });
  const session = store.Session.fromData(await ctx.sessionData.create(randomUUID(), {}, {}), { mode: 'create' });
  ctx.sessions.enter(session); ctx.sessions.announce(session);
  const user = text => llm.createUserMessage({ source: { kind: 'user' }, content: [{ type: 'text', text }] });
  const event = session.append('user/message', user('ordinary source message'), { surfaceOp: 'append' });
  const signal = new AbortController().signal;
  const agent = { id: session.id, session, options: route, ctx };
  const titleConfig = titles.resolveSessionTitleLlmConfig({ maxInputBytes: 4096, maxOutputTokens: 100, timeoutMs: 5000 });
  const title = () => titles.executeSessionTitleLlm(ctx, titleConfig, { session, route, signal }, 'controlled-title-provider', {
    system: 'Produce a title', input: 'ordinary source message', messageSeqs: [event.seq], selectReasoningEffort: () => undefined,
  });
  // The independent prefix is intentional: a Session-owned quarantine must
  // block summarization even when its freshly rebuilt Messages have no tags.
  const input = { messages: [user('detached replay prefix')] };
  const summarize = () => ctx.compaction.summarize(input, agent, signal);
  const history = () => store.appendPluginRecord(session, 'plugin:dsh-go/companion-recall', { v: 1 });
  async function marker() {
    const directory = join(home, 'companion/recall-sessions'); await fs.mkdir(directory, { recursive: true });
    await fs.writeFile(join(directory, `${createHash('sha256').update(session.id).digest('hex')}.json`), '{}');
  }
  return { ctx, session, title, summarize, history, marker, preparedCalls, dispatched, titles };
}

integration('0.3 title generation records ordinary calls and rejects protected history before preparation', async t => {
  const f = await fixture(t), result = await f.title();
  assert.equal(result.blocks[0].text, 'completed auxiliary output');
  assert.equal(f.preparedCalls.length, 1); assert.equal(f.dispatched.length, 1);
  const requests = (await f.session.readEvents()).filter(event => event.type === 'session/title-llm-request');
  assert.equal(requests.length, 1); assert.equal(requests[0].data.maxTokens, 100);
  assert.equal(f.dispatched[0].purpose, 'session-title');
  f.history(); const seq = f.session.seq;
  await assert.rejects(f.title(), { code: 'COMPANION_RECALL_AUXILIARY_BLOCKED' });
  assert.equal(f.preparedCalls.length, 1); assert.equal(f.dispatched.length, 1); assert.equal(f.session.seq, seq);
});

integration('0.3 title generation also rejects marker-only protection before any new durable request', async t => {
  const f = await fixture(t);
  assert.equal((await f.title()).blocks[0].text, 'completed auxiliary output');
  assert.equal(f.session.dshGoRecallHistory, false);
  await f.marker(); const seq = f.session.seq;
  await assert.rejects(f.title(), { code: 'COMPANION_RECALL_AUXILIARY_BLOCKED' });
  assert.equal(f.preparedCalls.length, 1); assert.equal(f.dispatched.length, 1); assert.equal(f.session.seq, seq);
});

integration('0.3 actual compaction summarizer blocks protected Sessions even for detached replay Messages', async t => {
  const f = await fixture(t), result = await f.summarize();
  assert.equal(result.summary[0].text, 'completed auxiliary output'); assert.equal(result.llmStreamCall, true);
  assert.equal(f.preparedCalls.length, 1); assert.equal(f.dispatched.length, 1);
  assert.equal(f.dispatched[0].purpose, 'compaction'); assert.equal(f.dispatched[0].maxTokens, 4000);
  f.history();
  await assert.rejects(f.summarize(), { code: 'COMPANION_RECALL_AUXILIARY_BLOCKED' });
  assert.equal(f.preparedCalls.length, 1); assert.equal(f.dispatched.length, 1);
});

integration('0.3 actual compaction summarizer rejects marker-only protection', async t => {
  const f = await fixture(t);
  assert.equal((await f.summarize()).summary[0].text, 'completed auxiliary output');
  assert.equal(f.session.dshGoRecallHistory, false); await f.marker();
  await assert.rejects(f.summarize(), { code: 'COMPANION_RECALL_AUXILIARY_BLOCKED' });
  assert.equal(f.preparedCalls.length, 1); assert.equal(f.dispatched.length, 1);
});

integration('0.3 compaction quarantine is checked after the actual answered-route projection await', async t => {
  const f = await fixture(t);
  assert.equal((await f.summarize()).summary[0].text, 'completed auxiliary output');
  const pending = f.summarize(); f.history();
  await assert.rejects(pending, { code: 'COMPANION_RECALL_AUXILIARY_BLOCKED' });
  assert.equal(f.preparedCalls.length, 1); assert.equal(f.dispatched.length, 1);
});
