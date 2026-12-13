import test from 'node:test';
import assert from 'node:assert/strict';
import { resolve, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { createRequire } from 'node:module';
import { installMedia, Config } from '../src/index.js';
import { MediaError } from '../src/errors.js';

// Actual host service lifecycle; the Agent and media producer are controlled.
const load = name => import(pathToFileURL(join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const enabled = Boolean(process.env.DSH_PREFIX);
const value = { meta: { rid: 'synthetic-lifecycle-result', status: 'done' }, text: 'synthetic completed video' };
async function fixture(t, generate = async () => value) {
  const { Context } = await load('cordis');
  const legacySession = (await load('dsh-session')).Session;
  const Session = legacySession ?? (await load('dsh-session-store')).Session;
  const ctx = new Context();
  const home = await mkdtemp(join(tmpdir(), 'media-owner-lifecycle-'));
  t.after(async () => { await ctx.fiber.dispose(); await rm(home, { recursive: true, force: true }); });
  if (!legacySession) await ctx.plugin((await load('dsh-session-data-persisted')).PersistedSessionDataService);
  for (const [pkg, name] of [
    ['dsh-session-projection', 'SessionProjectionRegistry'], ['dsh-agent', 'AgentRegistry'],
    ['dsh-jobs-local', 'LocalJobRegistry'], ['dsh-system-prompt', 'SystemPrompt'], ['dsh-tools', 'ToolsService'],
  ]) await ctx.plugin((await load(pkg))[name]);
  if (!legacySession) await ctx.plugin(await load('dsh-tool-registry-native'));
  ctx.jobs.attachController();
  ctx.provide('credentials', { describe: async () => ({ configured: true }) });
  let cache;
  const nativeSet = Map.prototype.set;
  // Observe the precise result map without substituting any Map behavior.
  t.mock.method(Map.prototype, 'set', function (key, entry) {
    if (entry?.session?.id?.startsWith('media-lifecycle-') && entry?.value?.meta) {
      if (cache) assert.equal(this, cache);
      cache = this;
    }
    return nativeSet.call(this, key, entry);
  });
  let mediaCtx;
  const provider = ctx.plugin({ name: 'synthetic-media-owner', inject: ['jobs', 'tools', 'credentials', 'systemPrompt'], apply(c) { mediaCtx = c; } });
  await provider.await();
  const installed = installMedia(mediaCtx, Config({ dshHome: home, services: [{
    id: 'video', enabled: true, keyRef: 'DSH_MEDIA_SLOT_1_API_KEY', provider: 'ark', profile: 'ark-video',
    baseUrl: 'https://ark.cn-beijing.volces.com', models: 'doubao-seedance-2-5-260628',
  }] }), { generate });
  await installed.ready;
  const definitions = () => legacySession ? ctx.tools.definitions() : ctx.tools.getAll();
  const tools = new Map(definitions().map(tool => [tool.name, tool]));
  async function owner(suffix) {
    let ownerCtx;
    const fiber = ctx.plugin({ name: `synthetic-agent-${suffix}`, inject: ['agents'], apply(c) { ownerCtx = c; } });
    await fiber.await();
    const id = `media-lifecycle-${suffix}`;
    const session = legacySession ? Session.create(id)
      : Session.fromData(await ctx.sessionData.create(id), { mode: 'create' });
    const agent = { id: session.id, session, ctx: ownerCtx };
    if (legacySession) {
      const detach = ctx.agents.enter(agent, undefined);
      ownerCtx.effect(() => detach);
    } else await ownerCtx.agents.register(agent);
    const exec = { agent, callId: `synthetic-call-${suffix}`, signal: new AbortController().signal };
    await tools.get('generate_video').execute({ prompt: 'synthetic video' }, exec);
    const job = ctx.jobs.list(session.id)[0];
    assert.ok(job);
    return { fiber, session, job, exec };
  }
  const read = owner => tools.get('get_media_result').execute({ job_id: owner.job.id }, owner.exec);
  const wait = owner => ctx.jobs.wait(owner.job.id, 1000, owner.session.id); // Immediate completion / watchdog only.
  return { ctx, provider, owner, read, wait, cache: () => cache, tools, definitions };
}

test('completed owner removal frees its media entry while another owner remains readable', { skip: !enabled }, async t => {
  const f = await fixture(t);
  const a = await f.owner('a'), b = await f.owner('b');
  await Promise.all([f.wait(a), f.wait(b)]);
  assert.deepEqual(await f.read(a), value);
  assert.equal(f.cache().size, 2);
  await a.fiber.dispose();
  assert.equal(f.ctx.jobs.list(a.session.id).length, 0);
  await assert.rejects(() => f.read(a));
  assert.equal(f.cache().has(a.job.id), false);
  assert.deepEqual(await f.read(b), value);
  assert.equal(f.cache().get(b.job.id).session, b.session);
  await b.fiber.dispose();
  assert.equal(f.cache().size, 0);
});

test('owner cancellation waits for producer before removed clears a late failed result', { skip: !enabled }, async t => {
  const cancelled = Promise.withResolvers(), release = Promise.withResolvers();
  t.after(() => release.resolve());
  const f = await fixture(t, async (_request, { signal }) => {
    await new Promise(resolve => { signal.addEventListener('abort', resolve, { once: true }); });
    cancelled.resolve();
    await release.promise;
    signal.throwIfAborted();
  });
  const a = await f.owner('cancelled');
  let finished = false;
  const disposing = a.fiber.dispose().then(() => { finished = true; });
  await cancelled.promise;
  assert.equal(finished, false);
  assert.equal(f.cache().has(a.job.id), true);
  release.resolve();
  await disposing;
  assert.equal(f.ctx.jobs.list(a.session.id).length, 0);
  await assert.rejects(() => f.read(a));
  assert.equal(f.cache().size, 0);
});

test('provider disposal drains a late producer and clears its cache even while jobs retain terminal records', { skip: !enabled }, async t => {
  const cancelled = Promise.withResolvers(), release = Promise.withResolvers();
  t.after(() => release.resolve());
  const f = await fixture(t, async (_request, { signal }) => {
    await new Promise(resolve => { signal.addEventListener('abort', resolve, { once: true }); });
    cancelled.resolve();
    await release.promise;
    signal.throwIfAborted();
  });
  const a = await f.owner('provider');
  let finished = false;
  const disposing = f.provider.dispose().then(() => { finished = true; });
  await cancelled.promise;
  assert.equal(finished, false);
  release.resolve();
  await disposing;
  await f.wait(a);
  assert.equal(f.ctx.jobs.list(a.session.id).length, 1);
  assert.equal(f.cache().size, 0);
  assert.equal(f.definitions().some(tool => tool.name === 'generate_video'), false);
  await a.fiber.dispose();
  assert.equal(f.cache().size, 0);
});

test('normal job kill keeps the failure card until explicit terminal removal', { skip: !enabled }, async t => {
  const f = await fixture(t, async (_request, { signal }) => {
    await new Promise(resolve => { signal.addEventListener('abort', resolve, { once: true }); });
    signal.throwIfAborted();
  });
  const a = await f.owner('kill');
  f.ctx.jobs.kill(a.job.id, a.session.id, 'ordinary synthetic user cancellation');
  await f.wait(a);
  assert.equal(f.ctx.jobs.get(a.job.id, a.session.id).status, 'killed');
  assert.equal((await f.read(a)).meta.status, 'failed');
  assert.equal(f.cache().has(a.job.id), true);
  f.ctx.jobs.remove(a.job.id, a.session.id);
  assert.equal(f.cache().size, 0);
  await assert.rejects(() => f.read(a));
});

test('selected execution host preserves session ownership of media results', { skip: !enabled }, async t => {
  const { HostUnsupportedError } = await load('dsh-tools');
  if (!HostUnsupportedError) return t.skip('This DSH version has no execution-host tool contract');
  const require = createRequire(pathToFileURL(join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai/dsh-tools/lib/index.js')));
  const { ToolExecutionPipeline, executeToolBatch } = await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-tools/pipeline')));
  const f = await fixture(t);
  const a = await f.owner('selected'), b = await f.owner('other');
  await Promise.all([f.wait(a), f.wait(b)]);
  // A registry's public binding represents the selection; no remote process runs.
  const tool = {
    ...f.tools.get('get_media_result'),
    resolveHost: () => ({ id: 'app-ssh-synthetic', cwd: '/synthetic/remote' }),
  };
  const pipeline = new ToolExecutionPipeline(f.ctx, {
    get: name => name === tool.name ? tool : undefined,
  });
  async function readAs(owner, jobId, callId) {
    const batch = await executeToolBatch({
      agent: owner.exec.agent, signal: owner.exec.signal,
      calls: [{ id: callId, name: 'get_media_result', arguments: JSON.stringify({ job_id: jobId }) }],
    }, pipeline);
    return batch.results[0].result;
  }
  const owned = await readAs(a, a.job.id, 'owned-result');
  const foreign = await readAs(b, a.job.id, 'foreign-result');
  assert.equal(owned.isError, false, JSON.stringify({ owned, foreign }));
  assert.deepEqual(owned.value, value);
  assert.deepEqual(owned.content, [{ type: 'text', text: value.text }]);
  assert.deepEqual(owned.meta, { 'dsh-go/media': value.meta });
  assert.equal(foreign.isError, true);
  assert.equal(foreign.error.message, new MediaError('permission').message);
  assert.equal(foreign.value, undefined);
  assert.equal(foreign.meta, undefined);
});
