// Actual 0.3 controller module, Agent factory, SessionData, JSONL and prompt admission.
// Only model output and unused HTTP route registration are fixture boundaries.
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
const selection = { provider: 'input-receipts-fixture', model: 'deterministic' };
class LocalAdapter extends LlmAdapter {
  requests = [];
  async resolveModel(provider, id) { return { provider, id, name: id }; }
  async *stream(options) {
    this.requests.push(options);
    yield { type: 'block-start', index: 0, blockType: 'text' };
    yield { type: 'text-delta', index: 0, text: 'done' };
    yield { type: 'block-end', index: 0, block: { type: 'text', text: 'done' } };
    yield { type: 'finish', reason: { kind: 'stop' } };
  }
}
export const events = agent => agent.session.snapshotEvents();
export const userRequests = agent => events(agent).filter(e => e.type === 'user/message')
  .map(e => ({ id: e.data.id, requestId: e.data.source.rpcId, seq: e.seq }));
export const inserted = (agent, requestId) => events(agent).filter(e => e.type === 'agent/inbox/spliced')
  .flatMap(e => e.data.inserted).filter(message => message.source.rpcId === requestId);
let serial = 0;
export async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), 'input-receipts-'));
  const active = new Set();
  t.after(async () => {
    try { for (const close of active) await close(); }
    finally { await rm(root, { recursive: true, force: true }); }
  });
  const id = 'input-receipts-' + ++serial;
  // Append private exports to the full published module; never copy the receipt algorithm.
  await symlink(join(prefix, 'node_modules'), join(root, 'node_modules'), 'dir');
  const controllerFile = join(root, 'actual-api-session-controller.mjs');
  await writeFile(controllerFile,
    await readFile(join(prefix, 'node_modules/@deepseek-ai/dsh-api-session-controller/lib/index.js'), 'utf8')
    + '\nexport { SessionCommandController, ApiSessionAgentController };\n');
  const { SessionCommandController, ApiSessionAgentController } = await import(pathToFileURL(controllerFile));
  async function open({ create = true } = {}) {
    const ctx = new Context();
    async function close() {
      if (!active.delete(close)) return;
      await ctx.fiber.dispose();
    }
    active.add(close);
    async function mount(name, config) {
      const module = await load(name);
      await ctx.plugin(module.default ?? module, config).await();
    }
    for (const name of ['dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
      'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-llm', 'dsh-agent', 'dsh-commands']) {
      await mount(name);
    }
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
    const adapter = new LocalAdapter();
    ctx.llm.registerAdapter([selection.provider], adapter);
    const apiAgents = new ApiSessionAgentController(ctx);
    const controller = new SessionCommandController(ctx, apiAgents, root);
    await controller.initialize();
    const owner = create ? await ctx.agents.create({ sessionId: id, meta: { cwd: root }, agentOptions: selection }) : undefined;
    const submit = (requestId, { sessionId = id, text = requestId, mode = 'followup' } = {}) => controller.prompt({
      sessionId, requestId, mode, content: [{ type: 'text', text }],
    }, { kind: 'user', rpcId: requestId });
    return { ctx, controller, apiAgents, adapter, owner, agent: owner?.agent, submit, close,
      async seedCrash(sessionId, source) {
        const data = await ctx.sessionData.create(sessionId, { cwd: root }, { seed: events(source) });
        try { await data.flush(); } finally { await data.close(); }
      },
    };
  }
  return { root, id, open };
}
