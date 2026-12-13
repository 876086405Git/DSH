// Independent real services share JSONL and per-record storage; no copied projection folds.
import assert from 'node:assert/strict';
import { mkdtemp, readFile, writeFile, symlink, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
assert.ok(process.env.DSH_PREFIX, 'DSH_PREFIX must name an isolated 0.3 runtime');
const prefix = resolve(process.env.DSH_PREFIX);
export const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const { Context } = await load('cordis');
export const gate = () => {
  let release;
  const promise = new Promise(resolve => { release = resolve; });
  return { promise, release };
};
let serial = 0;
export async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), 'title-projection-'));
  const active = new Set();
  t.after(async () => {
    try { for (const close of active) await close(); }
    finally { await rm(root, { recursive: true, force: true }); }
  });
  const id = 'title-projection-' + ++serial;
  // Export the full published controller's private class, without recreating its algorithm.
  await symlink(join(prefix, 'node_modules'), join(root, 'node_modules'), 'dir');
  const controllerFile = join(root, 'actual-api-session-controller.mjs');
  await writeFile(controllerFile,
    await readFile(join(prefix, 'node_modules/@deepseek-ai/dsh-api-session-controller/lib/index.js'), 'utf8')
    + '\nexport { ApiSessionList };\n');
  const { ApiSessionList } = await import(pathToFileURL(controllerFile));
  async function open() {
    const ctx = new Context();
    const owners = new Set();
    async function close() {
      if (!active.delete(close)) return;
      try { for (const owner of owners) await owner.dispose(); }
      finally { await ctx.fiber.dispose(); }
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
    await mount('dsh-session-query', { preparedSessionCacheSize: 2 });
    await mount('dsh-session-title', { fallbackMaxWords: 12, fallbackMaxBytes: 80, maxTitleBytes: 120 });
    await mount('dsh-storage');
    await mount('dsh-storage-json', { root: join(root, 'storage') });
    await mount('dsh-storage-domain', { backend: 'json' });
    await mount('dsh-session-projection-cache', { writeEveryEvents: 1000, writeIntervalMs: 60000 });
    await mount('dsh-attachment-local', { dshHome: root });
    await mount('dsh-agent-loop', {});
    const list = new ApiSessionList(ctx, 10);
    await list.initialize();
    return { ctx, list, close,
      async create(sessionId = id) {
        const owner = await ctx.agents.create({ sessionId, meta: { cwd: root } });
        owners.add(owner);
        return owner;
      },
      async resume(sessionId = id) {
        const owner = await ctx.agents.resume({ resumeSessionId: sessionId });
        owners.add(owner);
        return owner;
      },
      async title(session, title, { checkpoint = true } = {}) {
        ctx.sessionTitle.rename(session, title);
        await ctx.sessions.flush(session);
        if (checkpoint) await ctx.sessionProjectionCache.write(session);
      },
    };
  }
  return { root, id, open, cacheFile: sessionId => join(root, 'storage/session_projcache/sessions', `${sessionId}.json`) };
}
export const titleOf = row => row.projections?.values.title;
