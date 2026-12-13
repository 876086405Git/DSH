// Real Registry, ReactLoop, SessionController and its command/Agent controllers.
// Plain-text admission uses the real attachment/file-binding methods; only the
// unused upload HTTP route is inert. No model request or whole-Web claim.
import assert from 'node:assert/strict';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';

if (!process.env.DSH_PREFIX) throw Error('Set DSH_PREFIX to a patched rc.1 prefix');
const base = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
const url = (name, file = 'lib/index.js') => pathToFileURL(join(base, name, file));
const { boot } = await import(url('dsh-app-boot'));
const { LlmAdapter } = await import(url('dsh-llm'));
const { SessionController } = await import(url('dsh-api-session-controller'));
const { ApiSessionAgentController } = await import(url('dsh-api-session-controller', 'lib/types/agent.js'));
const { SessionCommandController } = await import(url('dsh-api-session-controller', 'lib/types/commands.js'));

async function fixture(t, broken = false) {
  const root = await mkdtemp(join(tmpdir(), 'preset-select-turn-'));
  let ctx;
  t.after(async () => { await ctx?.fiber.dispose(); await rm(root, { recursive: true, force: true }); });
  const main = join(root, 'main.json');
  await writeFile(main, JSON.stringify([
    'dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
    'dsh-agent', 'dsh-agent-preset-registry', 'dsh-system-prompt', 'dsh-llm',
    'dsh-tools', 'dsh-tool-registry-native', 'dsh-agent-loop', 'dsh-commands',
    'dsh-attachment', 'dsh-client-file-upload',
  ].map(name => ({ id: name, name: url(name).href }))));
  ctx = await boot('dsh', main, [], scope => {
    scope.provide('profileContext', { dir: root, home: root,
      installAnchor: join(base, 'dsh-session/package.json') });
    scope.provide('connection', { fetch: { register: () => () => {} } });
  });
  let modelRequests = 0;
  ctx.llm.registerAdapter(['unused'], new class extends LlmAdapter {
    stream() { modelRequests++; throw Error('The pre-step refusal must prevent model execution'); }
  }());
  const presets = ctx.agentPresets;
  await presets.register({ id: 'first', plugins: [] });
  let plugins = [];
  if (broken) {
    const file = join(root, 'broken.mjs');
    await writeFile(file, 'export function apply() { throw new Error("finite preset activation failure"); }\n');
    plugins = [{ id: 'broken', name: pathToFileURL(file).href }];
  }
  await presets.register({ id: 'second', plugins });
  const { agent } = await ctx.agents.create({ sessionId: 'blank-selection',
    agentOptions: { provider: 'unused', model: 'unused' },
    meta: { cwd: root, agentPreset: 'first' },
    setup: async scope => { await presets.mount(scope, 'first'); },
  });
  const controller = new SessionController(ctx, {});
  controller.agents = new ApiSessionAgentController(ctx);
  controller.commands = new SessionCommandController(ctx, controller.agents, root);
  await controller.commands.initialize();
  const starts = [];
  ctx.on('session/event', (session, event) => {
    if (session === agent.session && event.type === 'turn/start') starts.push({
      seq: event.seq, preset: presets.composedPreset(agent.ctx),
      recorded: presets.presetForSession(session),
    });
  });
  // Reject at the public pre-step boundary after the real driver opened the
  // turn. The oracle is the preset at turn/start, before any model operation.
  let preSteps = 0;
  const errors = [];
  ctx.on('agent/pre-step', () => { preSteps++; return { kind: 'reject' }; });
  ctx.on('agent/error', ({ error }) => errors.push(String(error)));
  let request = 0;
  const prompt = () => controller.prompt({ sessionId: agent.id, requestId: `prompt-${++request}`,
    mode: 'queue', content: [{ type: 'text', text: 'A finite first prompt.' }],
  }, new AbortController().signal);
  const assertFinished = () => {
    assert.equal(preSteps, 1, 'the real driver reaches the bounded pre-step refusal');
    assert.equal(modelRequests, 0);
    assert.deepEqual(errors, []);
    assert.equal(agent.status, 'idle');
  };
  return { ctx, presets, agent, starts, prompt, assertFinished };
}

test('a concurrent first prompt starts under the selected preset', { timeout: 10000 }, async t => {
  const f = await fixture(t);
  const selecting = f.presets.select(f.agent, 'second');
  const prompting = f.prompt();
  assert.equal(await selecting, 'second');
  assert.deepEqual(await prompting, { accepted: true });
  await f.agent.whenIdle();
  const selected = f.agent.session.snapshotEvents().filter(event => event.type === 'agent-preset/selected');
  t.diagnostic(JSON.stringify({ starts: f.starts, selected: selected.map(event => ({ seq: event.seq, ...event.data })) }));
  assert.equal(f.starts.length, 1);
  assert.equal(f.starts[0].preset, 'second');
  assert.equal(f.starts[0].recorded, 'second');
  assert(selected[0].seq < f.starts[0].seq, 'committed selection precedes the first turn');
  f.assertFinished();
});

test('a finite activation rejection keeps its error and wakes the queued input under the old preset', { timeout: 10000 }, async t => {
  const f = await fixture(t, true);
  const selecting = f.presets.select(f.agent, 'second');
  const rejected = assert.rejects(selecting, error => error.code === 'agent-preset/invalid'
    && /finite preset activation failure/.test(error.details.reason));
  const prompting = f.prompt();
  await rejected;
  assert.deepEqual(await prompting, { accepted: true });
  await f.agent.whenIdle();
  t.diagnostic(JSON.stringify({ starts: f.starts, preset: f.presets.composedPreset(f.agent.ctx) }));
  assert.equal(f.starts.length, 1);
  assert.equal(f.starts[0].preset, 'first');
  assert.equal(f.presets.composedPreset(f.agent.ctx), 'first');
  assert(!f.agent.session.snapshotEvents().some(event => event.type === 'agent-preset/selected'));
  f.assertFinished();
});

test('a settled blank selection works and a started session keeps the locked refusal', { timeout: 10000 }, async t => {
  const f = await fixture(t);
  assert.equal(await f.presets.select(f.agent, 'second'), 'second');
  const seq = f.agent.session.seq;
  assert.equal(await f.presets.select(f.agent, 'second'), 'second');
  assert.equal(f.agent.session.seq, seq, 'same generation remains a no-op');
  await f.prompt();
  await f.agent.whenIdle();
  await assert.rejects(f.presets.select(f.agent, 'first'), error => error.code === 'agent-preset/locked');
  assert.equal(f.presets.composedPreset(f.agent.ctx), 'second');
  assert.equal(f.starts[0].preset, 'second');
  f.assertFinished();
});
