// Actual Schedule, UserQuestions, Agent, SessionData and JSONL; no copied task state machine.
import assert from 'node:assert/strict';
import { mkdtemp, readFile, writeFile, symlink, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
assert.ok(process.env.DSH_PREFIX, 'DSH_PREFIX must name an isolated 0.3 runtime');
const prefix = resolve(process.env.DSH_PREFIX);
export const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const { Context } = await load('cordis');
const { LlmAdapter } = await load('dsh-llm');
export const { UserQuestionError } = await load('dsh-user-questions');
export const gate = () => {
  let release; const promise = new Promise(resolve => { release = resolve; }); return { promise, release };
};
export const signal = () => new AbortController().signal;
export const required = error => error.code === 'schedule-authorization-required';
export const grant = request => ({ answers: [{ id: request.questions[0].id, selected: ['授权 / Authorize'] }] });
export const details = request => JSON.parse(request.questions[0].question.split('\n\n').at(-1));
const selection = { provider: 'schedule-fixture', model: 'deterministic' };
class LocalAdapter extends LlmAdapter {
  async resolveModel(provider, id) { return { provider, id, name: id }; }
  async *stream() {
    yield { type: 'block-start', index: 0, blockType: 'text' };
    yield { type: 'text-delta', index: 0, text: 'done' };
    yield { type: 'block-end', index: 0, block: { type: 'text', text: 'done' } };
    yield { type: 'finish', reason: { kind: 'stop' } };
  }
}
let serial = 0;
export async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), 'schedule-native-'));
  const ctx = new Context();
  let owner;
  t.after(async () => {
    try { await owner?.dispose(); await ctx.fiber.dispose(); }
    finally { await rm(root, { recursive: true, force: true }); }
  });
  const id = 'schedule-native-' + ++serial;
  async function mount(name, config) {
    const module = await load(name), fork = ctx.plugin(module.default ?? module, config);
    await fork.await(); return fork;
  }
  for (const name of ['dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
    'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-llm', 'dsh-agent', 'dsh-commands']) await mount(name);
  await mount('dsh-session-persistence-jsonl', { root: join(root, 'sessions'), compression: 'none', listConcurrency: 1 });
  await mount('dsh-attachment-local', { dshHome: root });
  ctx.provide('connection', { fetch: { register: () => () => {} } });
  await mount('dsh-client-file-upload');
  await mount('dsh-agent-default-model', selection);
  await mount('dsh-session-query', { preparedSessionCacheSize: 2 });
  await mount('dsh-storage');
  await mount('dsh-storage-json', { root: join(root, 'storage') });
  await mount('dsh-storage-domain', { backend: 'json' });
  await mount('dsh-workspace', { indexConcurrency: 1 });
  await mount('dsh-agent-loop', {});
  await mount('dsh-user-questions');
  ctx.llm.registerAdapter([selection.provider], new LocalAdapter());
  // Expose full published controllers; the embedding only binds their public methods to a service key.
  await symlink(join(prefix, 'node_modules'), join(root, 'node_modules'), 'dir');
  const controllerFile = join(root, 'actual-api-session-controller.mjs');
  await writeFile(controllerFile,
    await readFile(join(prefix, 'node_modules/@deepseek-ai/dsh-api-session-controller/lib/index.js'), 'utf8')
    + '\nexport { ApiSessionAgentController, SessionCommandController };\n');
  const { ApiSessionAgentController, SessionCommandController } = await import(pathToFileURL(controllerFile));
  let controller, providerClosed = false;
  const provider = ctx.plugin({
    name: 'schedule-controller-fixture',
    inject: ['agentDefaultModel', 'agents', 'attachments', 'fileUploads', 'llm', 'sessions', 'sessionProjections', 'sessionQuery', 'workspaceRegistry'],
    async apply(child) {
    const agents = new ApiSessionAgentController(child), commands = new SessionCommandController(child, agents, root);
    await commands.initialize();
    controller = { resolveAgent: id => agents.resolveAgent(id), create: request => commands.create(request) };
    child.provide('sessionController', controller);
    child.effect(() => () => { providerClosed = true; });
    },
  });
  await provider.await();
  const scheduleFork = await mount('dsh-schedule', { deliveryHistoryDays: 7, deliveryHistoryRecords: 20, newSessionIntervalSeconds: 60 });
  owner = await ctx.agents.create({ sessionId: id, meta: { cwd: root }, agentOptions: selection });
  const f = { root, id, ctx, owner, agent: owner.agent, schedule: ctx.schedule, scheduleFork, provider, controller,
    providerClosed: () => providerClosed,
    request: () => ({ title: 'Synthetic task', prompt: 'SCHEDULE_NATIVE_PROBE',
      timing: { kind: 'after', after_seconds: 86400 }, target: { kind: 'session', sessionId: id } }),
    async stored() { return [...(await ctx.schedule.getDomain()).table('tasks').entries()].map(([, value]) => value); },
    question(answer) { return ctx.on('user-questions/request', answer); },
    async seed() {
      const entry = await ctx.schedule.remoteCreate(f.request(), signal());
      await ctx.schedule.notifications; await f.agent.whenIdle();
      await ctx.sessions.flush(f.agent.session);
      return entry;
    },
  };
  return f;
}
