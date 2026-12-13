// Real 0.3 services and JSONL persistence; no model calls or replacement state folds.
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
if (!process.env.DSH_PREFIX) throw Error('Set DSH_PREFIX to an isolated 0.3 runtime prefix');
export const prefix = resolve(process.env.DSH_PREFIX);
export const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const { Context } = await load('cordis');
const { apply: persistence } = await load('dsh-session-persistence-jsonl');
const { assembleContextFor } = await load('dsh-agent');
let serial = 0;
export async function fixture(t, { attachments = false, cache = false } = {}) {
  const root = await mkdtemp(join(tmpdir(), 'dsh-plan-restore-'));
  const live = new Set();
  t.after(async () => {
    for (const close of live) await close();
    await rm(root, { recursive: true, force: true });
  });
  const id = 'plan-restore-' + ++serial;
  async function open(resume = false, { beforeAgent } = {}) {
    const ctx = new Context();
    const forks = [];
    let owner;
    async function close() {
      if (!live.delete(close)) return;
      try { if (owner) await owner.dispose(); }
      finally {
        for (const fork of forks.reverse()) await fork.dispose();
        await ctx.fiber.dispose();
      }
    }
    live.add(close);
    async function mount(name, config) {
      const module = await load(name);
      const fork = ctx.plugin(module.default ?? module, config);
      forks.push(fork); await fork.await();
    }
    for (const name of ['dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
      'dsh-agent', 'dsh-llm', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-system-prompt', 'dsh-commands']) {
      await mount(name);
    }
    await persistence(ctx, { root: join(root, 'sessions'), compression: 'none', listConcurrency: 1 });
    if (attachments) await mount('dsh-attachment-local', { dshHome: root });
    if (cache) {
      await mount('dsh-storage');
      await mount('dsh-storage-json', { root: join(root, 'cache') });
      await mount('dsh-storage-domain', { backend: 'json' });
      await mount('dsh-session-projection-cache', { writeEveryEvents: 1000, writeIntervalMs: 60000 });
    }
    await mount('dsh-agent-loop', {});
    await mount('dsh-plan-mode', { section: 'Plan fixture guidance.' });
    if (beforeAgent) await beforeAgent(ctx);
    owner = resume ? await ctx.agents.resume({ resumeSessionId: id }) : await ctx.agents.create({ sessionId: id });
    const agent = owner.agent;
    return { ctx, agent, close,
      command: (line, files = []) => ctx.commands.execute(agent, line, files, new AbortController().signal),
      flush: () => ctx.sessions.flush(agent.session),
      prompt: () => ctx.systemPrompt.assemble(assembleContextFor(agent)),
    };
  }
  return { open, id };
}
// Public events give the real turn-boundary projection an open turn without a model driver.
export function begin(f, active) {
  f.agent.session.append('plan/mode', { active });
  f.agent.session.append('turn/start', { turn: 1 });
}
export function end(f) { f.agent.session.append('turn/end', { turn: 1, reason: { kind: 'aborted' } }); }
export const modes = f => f.agent.session.snapshotEvents().filter(e => e.type === 'plan/mode');
export async function boundary(f, { aborted = false, rejected = false } = {}) {
  const abort = new AbortController();
  if (aborted) abort.abort();
  return f.ctx.waterfall('agent/pre-step', { agent: f.agent, signal: abort.signal, messages: [] },
    async () => rejected ? { kind: 'reject' } : { kind: 'enter', messages: [] });
}
