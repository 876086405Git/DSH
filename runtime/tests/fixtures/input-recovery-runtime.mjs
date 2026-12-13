// Actual 0.3 Agent factory, SessionData, SessionStore, Loop and optional JSONL.
// Only the remote model response is deterministic; recovery and ownership run unchanged.
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const suppliedPrefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
assert(suppliedPrefix, 'Set DSH_TEST_PREFIX or DSH_PREFIX to the complete patched runtime');
const prefix = resolve(suppliedPrefix);
export const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const { Context } = await load('cordis');
const { LlmAdapter, createUserMessage } = await load('dsh-llm');
export const selection = { provider: 'input-recovery-fixture', model: 'deterministic' };
export const message = (id, content = [{ type: 'text', text: `Synthetic input ${id}` }]) => createUserMessage({
  id, content, source: { kind: 'user', rpcId: `request-${id}` },
});
export const events = agent => agent.session.snapshotEvents();
export const admitted = agent => events(agent).filter(event => event.type === 'user/message').map(event => event.data);
export const ids = messages => messages.map(value => value.id);
let serial = 0;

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

export async function fixture(t, { persisted = true } = {}) {
  const root = await mkdtemp(join(tmpdir(), 'input-recovery-runtime-'));
  const ctx = new Context();
  const owners = new Set();
  const cleanup = [];
  const id = `input-recovery-${++serial}`;
  t.after(async () => {
    try {
      for (const stop of cleanup.reverse()) await stop();
      for (const owner of owners) await owner.dispose();
      await ctx.fiber.dispose();
    } finally { await rm(root, { recursive: true, force: true }); }
  });
  async function mount(name, config) {
    const module = await load(name);
    await ctx.plugin(module.default ?? module, config).await();
  }
  for (const name of ['dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
    'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-llm', 'dsh-agent']) await mount(name);
  if (persisted) await mount('dsh-session-persistence-jsonl', { root: join(root, 'sessions'), compression: 'none', listConcurrency: 1 });
  const adapter = new LocalAdapter();
  ctx.llm.registerAdapter([selection.provider], adapter);
  await mount('dsh-agent-loop', {});
  const own = async pending => { const owner = await pending; owners.add(owner); return owner; };
  return { ctx, root, id, adapter, cleanup,
    create: (options = {}) => own(ctx.agents.create({ sessionId: id, agentOptions: selection, ...options })),
    resume: (sessionId = id, options = {}) => own(ctx.agents.resume({ resumeSessionId: sessionId, agentOptions: selection, ...options })),
    async retire(owner) { owners.delete(owner); await owner.dispose(); },
    async seed(sessionId, seed, meta = {}) {
      const data = await ctx.sessionData.create(sessionId, meta, { seed });
      try { await data.flush(); } finally { await data.close(); }
    },
    async storedEvents(sessionId = id) {
      assert(persisted, 'An independent durable reader requires JSONL');
      const readerCtx = new Context();
      try {
        const jsonl = await load('dsh-session-persistence-jsonl');
        await readerCtx.plugin(jsonl.default ?? jsonl, { root: join(root, 'sessions'), compression: 'none', listConcurrency: 1 }).await();
        const handle = await readerCtx.sessionPersistence.open(sessionId, 'read');
        try { return (await handle.read()).events; } finally { await handle.close(); }
      } finally { await readerCtx.fiber.dispose(); }
    },
  };
}

export async function interruptedSeed(f, id = f.id) {
  const owner = await f.create({ sessionId: `${id}-source` });
  const { agent } = owner;
  const input = message(`${id}-held`);
  agent.inbox.append('next-turn', input);
  agent.session.append('turn/start', { turn: 1 });
  assert.deepEqual(agent.inbox.claim('next-turn', 1), [input]);
  agent.session.append('turn/end', { turn: 1, reason: { kind: 'error', error: { code: 'UNKNOWN', message: 'Historical synthetic failure' } } });
  const seed = events(agent);
  await f.retire(owner);
  return { input, seed };
}
