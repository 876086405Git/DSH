// A first-party worktree policy reads Git layout after WorkingDirectory's active
// check. Retiring the real Agent during that finite I/O must not restore its cache.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const base = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')));
const { Context } = await load('cordis');
const { PersistedSessionDataService } = await load('dsh-session-data-persisted');
const { SessionProjectionRegistry } = await load('dsh-session-projection');
const { SessionStore } = await load('dsh-session-store');
const { AgentRegistry } = await load('dsh-agent');
const { AgentLoop } = await load('dsh-agent-loop');
const { SystemPrompt } = await load('dsh-system-prompt');
const { apply: applyPersistence } = await load('dsh-session-persistence-jsonl');
const { LocalFileSystem } = await load('dsh-fs-local');
const { WorkingDirectoryService } = await load('dsh-working-directory');
const { SandboxPolicyService } = await load('dsh-sandbox-policy');
const gitPolicy = await load('dsh-sandbox-policy-git');
const { LocalFileReferenceService } = await load('dsh-file-reference-local');

async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), 'file-reference-agent-'));
  const cwd = join(root, 'workspace');
  await mkdir(cwd);
  await writeFile(join(cwd, 'needle.txt'), 'fixture');
  const ctx = new Context(), plugins = [];
  t.after(async () => {
    for (const plugin of plugins.reverse()) await plugin.dispose();
    await ctx.fiber.dispose();
    await rm(root, { recursive: true, force: true });
  });
  const install = async (plugin, config) => {
    const fork = ctx.plugin(plugin, config);
    plugins.push(fork);
    await fork.await();
  };
  for (const plugin of [PersistedSessionDataService, SessionProjectionRegistry, SessionStore, AgentRegistry]) await install(plugin);
  await applyPersistence(ctx, { root: join(root, 'sessions'), compression: 'none', listConcurrency: 1 });
  await install(LocalFileSystem, { cwd });
  await install(WorkingDirectoryService, { defaultDirectory: cwd });
  await install(SandboxPolicyService);
  await install(SystemPrompt);
  // This idle lifecycle never asks a model or a tool to execute.
  ctx.provide('llm', { prepareCall() { throw Error('unexpected model execution'); } });
  ctx.provide('tools', {});
  await install(AgentLoop, { maxParallelToolCalls: 1 });
  // experimental-worktree installs this exact first-party policy in Service.init.
  await install(gitPolicy);
  await install(LocalFileReferenceService);
  const handle = await ctx.agents.create({ sessionId: 'file-reference-agent', meta: { cwd } });
  await ctx.sessionPersistence.flush();
  return { ctx, cwd, handle, service: ctx.fileReferences };
}

function pauseGitInspection(t, ctx) {
  const entered = Promise.withResolvers(), gate = Promise.withResolvers();
  // The barrier is bounded even if setup/disposal fails; finally releases it too.
  const timer = setTimeout(() => {
    const error = Error('Git inspection barrier exceeded 5000 ms');
    entered.reject(error); gate.reject(error);
  }, 5000);
  entered.promise.catch(() => {}); gate.promise.catch(() => {});
  const release = () => { clearTimeout(timer); gate.resolve(); };
  t.after(release);
  let armed = true;
  const original = ctx.fs.lstat;
  t.mock.method(ctx.fs, 'lstat', async function(path, ...args) {
    const result = await original.call(this, path, ...args);
    if (path === '.git' && armed) {
      armed = false; entered.resolve(); await gate.promise;
    }
    return result;
  });
  return { entered: entered.promise, release };
}

test('retired Agent cannot regain a file search after first-party Git inspection', { timeout: 20000 }, async t => {
  const f = await fixture(t), old = f.handle.agent;
  const caller = new AbortController();
  assert.equal((await f.service.list(old, 'needle', caller.signal))[0].path, 'needle.txt');
  const previous = f.service.searches.get(old).search;
  const barrier = pauseGitInspection(t, f.ctx);
  const listing = f.service.list(old, 'needle', caller.signal).then(
    value => ({ ok: true, paths: value.map(item => item.path) }),
    error => ({ ok: false, code: error.code, message: error.message }),
  );
  let replacement;
  try {
    await barrier.entered;
    await f.handle.dispose();
    assert.throws(() => old.ctx.fiber.assertActive(), { code: 'INACTIVE_EFFECT' });
    assert.equal(f.ctx.agents.get(old.id), undefined);
    assert.equal(f.service.searches.size, 0);
    assert.equal(previous.disposed, true);
    assert.equal(f.service.disposed, false);
    replacement = await f.ctx.agents.resume({ resumeSessionId: old.id });
    assert.notEqual(replacement.agent, old);
    assert.equal(f.ctx.agents.get(old.id), replacement.agent);
    assert.equal(f.ctx.workingDirectory.get(replacement.agent.session), f.cwd);
  } finally {
    barrier.release();
  }
  const result = await listing;
  const healthy = await f.service.list(replacement.agent, 'needle', caller.signal);
  assert.equal(caller.signal.aborted, false);
  assert.equal(healthy[0].path, 'needle.txt');
  assert.equal(f.service.searches.has(replacement.agent), true);
  t.diagnostic(JSON.stringify({ result, oldCache: f.service.searches.has(old),
    replacementCache: f.service.searches.has(replacement.agent), cacheSize: f.service.searches.size, barrierMaxMs: 5000 }));
  assert.equal(f.service.searches.has(old), false, 'agent/disposed already removed this exact Agent');
  assert.equal(result.ok, false);
  assert.equal(result.code, 'INACTIVE_EFFECT');
  assert.equal(f.service.searches.size, 1);
});
