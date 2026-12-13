import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { syncBuiltinESMExports } from 'node:module';
import { randomUUID, createHash } from 'node:crypto';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';
import { installMedia, Config, selectedRequest } from '../src/index.js';
import { runtimeSnapshot } from '../src/config.js';
import { createBudgetLedger } from '../src/budget-ledger.js';

// Real host services and disk recovery; the Agent and provider reply are controlled.
const enabled = Boolean(process.env.DSH_PREFIX);
const load = name => import(pathToFileURL(join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const sourceRealpath = fs.realpath;

async function fixture(t) {
  const { Context } = await load('cordis');
  const legacySession = (await load('dsh-session')).Session;
  const Session = legacySession ?? (await load('dsh-session-store')).Session;
  const directory = await fs.mkdtemp(join(tmpdir(), 'media-recovery-lifecycle-'));
  const workspace = join(directory, 'workspace'), home = join(directory, 'home');
  await fs.mkdir(workspace);
  const ctx = new Context();
  t.after(async () => {
    await ctx.fiber.dispose();
    await fs.rm(directory, { recursive: true, force: true });
  });
  if (!legacySession) await ctx.plugin((await load('dsh-session-data-persisted')).PersistedSessionDataService);
  for (const [pkg, name] of [
    ['dsh-session-projection', 'SessionProjectionRegistry'], ['dsh-agent', 'AgentRegistry'],
    ['dsh-jobs-local', 'LocalJobRegistry'], ['dsh-system-prompt', 'SystemPrompt'],
    ['dsh-tools', 'ToolsService'], ['dsh-fs-local', 'LocalFileSystem'],
  ]) await ctx.plugin((await load(pkg))[name]);
  await ctx.plugin((await load('dsh-working-directory')).WorkingDirectoryService, { defaultDirectory: workspace });
  await ctx.plugin((await load('dsh-sandbox-policy')).SandboxPolicyService, { mode: 'workspace-write', workspaceRoot: workspace });
  if (!legacySession) await ctx.plugin(await load('dsh-tool-registry-native'));
  ctx.jobs.attachController();
  let credentialResolutions = 0, queries = 0, creates = 0;
  ctx.provide('credentials', {
    describe: async () => ({ configured: true }),
    resolve: async () => { credentialResolutions++; return { value: 'synthetic-local-test-value' }; },
  });
  let ownerCtx, mediaCtx;
  const owner = ctx.plugin({ name: 'media-recovery-owner', inject: ['agents'], apply(c) { ownerCtx = c; } });
  await owner.await();
  const id = 'media-recovery-' + randomUUID();
  const session = legacySession ? Session.create(id)
    : Session.fromData(await ctx.sessionData.create(id), { mode: 'create' });
  const agent = { id, session, ctx: ownerCtx };
  if (legacySession) {
    const detach = ctx.agents.enter(agent, undefined);
    ownerCtx.effect(() => detach);
  } else await ownerCtx.agents.register(agent);
  const provider = ctx.plugin({ name: 'media-recovery-provider',
    inject: ['jobs', 'tools', 'credentials', 'systemPrompt', 'fs', 'workingDirectory', 'sandboxPolicy'],
    apply(c) { mediaCtx = c; },
  });
  await provider.await();
  const config = Config({ dshHome: home, services: [{
    id: 'video', enabled: true, keyRef: 'DSH_MEDIA_SLOT_1_API_KEY', provider: 'ark', profile: 'ark-video',
    baseUrl: 'https://ark.cn-beijing.volces.com', models: 'doubao-seedance-2-5-260628',
  }] });
  const installed = installMedia(mediaCtx, config, { engineOptions: {
    client: {
      async query(_request, taskId) { queries++; return { taskId, state: 'failed' }; },
      async create() { creates++; throw new Error('Recovery cannot create a provider task'); },
      async cancel() { throw new Error('No active provider work exists in this test'); },
    },
    async transport() { throw new Error('Network is disabled in this test'); },
  } });
  await installed.ready;
  const snapshot = runtimeSnapshot(config);
  const { request, keyRef } = selectedRequest({ prompt: 'recovery lifecycle test' }, snapshot, snapshot.services, 'generate_video');
  const rid = 'm_' + randomUUID();
  const stateDir = join(home, 'media', 'dsh-media');
  const ledger = createBudgetLedger(join(stateDir, 'budget'));
  const { record } = await ledger.reserve({ rid, estimateMicros: 1_000_000, payload: request, request: {
    sessionId: id, serviceId: request.service.id, modelId: request.model.id,
    profile: request.service.profile, region: 'configured-endpoint', baseUrl: request.service.baseUrl,
    keyRef, cwd: workspace, workspaceRoot: workspace,
    paramsHash: createHash('sha256').update(JSON.stringify(request)).digest('hex'),
  } });
  await ledger.beginSubmission(rid, record.identity);
  await ledger.markSubmitted(rid, record.identity, 'existing-local-task');
  const tool = () => (legacySession ? ctx.tools.definitions() : ctx.tools.getAll()).find(value => value.name === 'resume_media');
  const exec = { agent, callId: 'media-recovery-call', signal: new AbortController().signal };
  const events = [];
  ctx.jobs.events.subscribe({ owner: id }, event => events.push(event.type));
  return { ctx, provider, installed, mediaCtx, session, tool, exec, rid, events,
    indexPath: join(stateDir, 'works', record.outputDate, rid + '.json'),
    counts: () => ({ credentialResolutions, queries, creates }),
  };
}

for (const interruption of ['none', 'unload', 'refresh']) {
  test(`media recovery after index I/O: ${interruption}`, { skip: !enabled, timeout: 10000 }, async t => {
    const entered = Promise.withResolvers(), release = Promise.withResolvers();
    t.after(() => release.resolve());
    const f = await fixture(t);
    // Delay delivery of the real ENOENT after workspace authorization has finished.
    t.mock.method(fs, 'realpath', async (...args) => {
      try { return await sourceRealpath(...args); }
      catch (error) {
        if (args[0] === f.indexPath) { entered.resolve(error); await release.promise; }
        throw error;
      }
    });
    syncBuiltinESMExports();
    t.after(() => { t.mock.restoreAll(); syncBuiltinESMExports(); });
    const original = f.tool();
    const outcome = original.execute({ rid: f.rid }, f.exec)
      .then(value => ({ value }), error => ({ error }));
    assert.equal((await entered.promise).code, 'ENOENT');
    let disposing, disposed = false;
    if (interruption === 'unload') {
      disposing = f.provider.dispose().then(() => { disposed = true; });
      await new Promise(resolve => setImmediate(resolve));
      assert.equal(disposed, false, 'unload must drain the pending recovery');
      assert.equal(f.tool(), undefined);
    } else if (interruption === 'refresh') {
      f.mediaCtx.emit('loader/volatile-update', [['services']]);
      await f.installed.settled();
      assert.notEqual(f.tool(), original);
    }
    assert.equal(f.exec.signal.aborted, false);
    release.resolve();
    const result = await outcome;
    await disposing;
    if (interruption !== 'none') {
      assert.equal(result.error?.code, 'cancelled');
      assert.equal(result.value, undefined);
      assert.deepEqual(f.ctx.jobs.list(f.session.id), []);
      assert.deepEqual(f.events, []);
      assert.deepEqual(f.counts(), { credentialResolutions: 0, queries: 0, creates: 0 });
      if (interruption === 'unload') { assert.equal(disposed, true); return; }
      // Only the retired registration is cancelled; its replacement can recover.
      result.value = await f.tool().execute({ rid: f.rid }, f.exec);
    }
    assert.equal(result.value.meta.status, 'running');
    const jobs = f.ctx.jobs.list(f.session.id);
    assert.equal(jobs.length, 1);
    await f.ctx.jobs.wait(jobs[0].id, 1000, f.session.id);
    assert.equal(f.ctx.jobs.get(jobs[0].id, f.session.id).status, 'failed');
    assert.deepEqual(f.counts(), { credentialResolutions: 1, queries: 1, creates: 0 });
  });
}
