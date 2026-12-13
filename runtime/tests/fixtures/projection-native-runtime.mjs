// Real 0.3 Agent/SessionData/SessionStore/projection and JSONL composition.
// Optional checkpoint cache uses the actual per-record JSON storage backend.
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
export function runtimeLoader(prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX) {
  assert.ok(prefix, 'Set DSH_TEST_PREFIX or DSH_PREFIX to an actual 0.3 runtime');
  return name => import(pathToFileURL(join(resolve(prefix), 'node_modules/@deepseek-ai', name, 'lib/index.js')));
}
export const load = name => runtimeLoader()(name);
let serial = 0;

export async function fixture(t, { plugins = [], cache = false, prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX } = {}) {
  const localLoad = runtimeLoader(prefix);
  const { Context } = await localLoad('cordis');
  const root = await mkdtemp(join(tmpdir(), 'projection-native-'));
  const active = new Set(), id = 'projection-native-' + ++serial;
  async function close() {
    try { for (const end of active) await end(); }
    finally { await rm(root, { recursive: true, force: true }); }
  }
  t?.after(close);
  async function open() {
    const ctx = new Context(), owners = new Set();
    async function end() {
      if (!active.delete(end)) return;
      try { for (const owner of owners) await owner.dispose(); }
      finally { await ctx.fiber.dispose(); }
    }
    active.add(end);
    async function mount(name, config) {
      const module = await localLoad(name);
      await ctx.plugin(module.default ?? module, config).await();
    }
    for (const name of ['dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
      'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-llm', 'dsh-agent']) {
      await mount(name);
    }
    await mount('dsh-session-persistence-jsonl', {
      root: join(root, 'sessions'), compression: 'none', listConcurrency: 1,
    });
    for (const plugin of plugins) {
      const [name, config] = typeof plugin === 'string' ? [plugin] : plugin;
      await mount(name, config);
    }
    if (cache) {
      await mount('dsh-storage');
      await mount('dsh-storage-json', { root: join(root, 'storage') });
      await mount('dsh-storage-domain', { backend: 'json' });
      await mount('dsh-session-projection-cache', { writeEveryEvents: 1000, writeIntervalMs: 60000 });
    }
    await mount('dsh-agent-loop', {});
    return { ctx, close: end,
      async create(sessionId = id, agentOptions) {
        const owner = await ctx.agents.create({ sessionId, meta: { cwd: root }, agentOptions });
        owners.add(owner);
        return owner;
      },
      async resume(sessionId = id) {
        const owner = await ctx.agents.resume({ resumeSessionId: sessionId });
        owners.add(owner);
        return owner;
      },
      async retire(owner) {
        if (!owners.delete(owner)) return;
        await owner.dispose();
      },
      async cold(sessionId = id) {
        return ctx.sessionData.open(sessionId, { mode: 'read' });
      },
    };
  }
  return { root, id, open, close,
    cacheFile: sessionId => join(root, 'storage/session_projcache/sessions', `${sessionId}.json`) };
}
