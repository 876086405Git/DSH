import test from 'node:test';
import assert from 'node:assert/strict';
import fs, { mkdir, mkdtemp, readFile, readdir, realpath, rm } from 'node:fs/promises';
import { syncBuiltinESMExports } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Config, CREDENTIAL_SLOTS, runtimeSnapshot } from '../src/config.js';
import { admitGeneration, recoverAdmission } from '../src/budget.js';
import { createBudgetLedger } from '../src/budget-ledger.js';
import { apply, installMedia, selectedRequest } from '../src/index.js';
import { MediaError } from '../src/errors.js';

// Real ledger and plugin entry points; host services and directory sync errors
// are controlled. No provider or platform durability claim follows from this.
const marker = 'SYNTHETIC_DIRECTORY_SYNC_DETAIL';
const storageMessage = '主机存储无法完成媒体数据的可靠写入，请检查存储空间、权限与文件系统支持。';

function storageFailure(error) {
  assert.equal(error.code, 'storage');
  assert.ok(error instanceof MediaError);
  assert.equal(error.message, storageMessage);
  assert.equal(error.cause, undefined);
  assert.ok(!String(error.stack).includes(marker));
  return true;
}

function denyDirectorySync(t, directory, code) {
  const original = fs.open;
  let calls = 0;
  const injected = t.mock.method(fs, 'open', async function (path, ...args) {
    const handle = await original.call(this, path, ...args);
    if (path === directory) {
      assert.equal((await handle.stat()).isDirectory(), true);
      handle.sync = async () => {
        calls++;
        throw Object.assign(new Error(marker), { code });
      };
    }
    return handle;
  });
  syncBuiltinESMExports();
  return { count: () => calls,
    restore() { injected.mock.restore(); syncBuiltinESMExports(); },
  };
}

async function fixture(t, video = false) {
  const root = await realpath(await mkdtemp(join(tmpdir(), 'media-budget-diagnostics-')));
  const workspace = join(root, 'workspace');
  await mkdir(workspace);
  const home = join(root, 'home'), hostStateDir = join(home, 'media', 'dsh-media');
  const directory = join(hostStateDir, 'budget'), filename = join(directory, 'ledger-v1.json');
  const config = Config({ dshHome: home, services: [{
    id: 'diagnostic', enabled: true, keyRef: CREDENTIAL_SLOTS[0],
    ...(video ? { provider: 'ark', profile: 'ark-video', baseUrl: 'https://ark.cn-beijing.volces.com',
      models: 'doubao-seedance-2-5-260628' } : {}),
  }] });
  const snapshot = runtimeSnapshot(config), toolName = video ? 'generate_video' : 'generate_image';
  const { request, keyRef } = selectedRequest({ prompt: 'storage diagnostic' }, snapshot, snapshot.services, toolName);
  const counts = { approvals: 0, credentials: 0, creates: 0, network: 0 };
  const policy = { cwd: workspace, workspaceRoot: workspace, mode: 'workspace-write' };
  const approve = async () => { counts.approvals++; return 'allowed-once'; };
  const context = { signal: new AbortController().signal, hostStateDir, sessionId: 'diagnostic-session',
    keyRef, budget: snapshot.budget, approve, authorizeWorkspace: async () => policy };
  const registered = new Map(), disposers = [];
  let jobs = 0;
  const fiber = { assertActive() {} };
  const ctx = {
    fiber, effect(callback) { const dispose = callback(); disposers.push(dispose); return dispose; },
    on: () => () => {},
    jobs: { events: { subscribe: () => () => {} },
      start() { jobs++; throw new Error('Unexpected background job'); } },
    approval: { request: approve },
    credentials: {
      describe: async () => ({ configured: true }),
      resolve: async () => { counts.credentials++; return { value: 'synthetic-not-a-real-key' }; },
    },
    tools: { register(tool) { registered.set(tool.name, tool); return () => registered.delete(tool.name); } },
    systemPrompt: { section: () => () => {} },
    sandboxPolicy: { resolve: () => policy },
    workingDirectory: { ensure: async () => workspace, get: () => workspace },
    fs: { resolve: async path => ({ targetKey: await realpath(path) }),
      processPath: target => target.targetKey, processPathFromHostPath: path => path },
  };
  const exec = { agent: { session: { id: context.sessionId, header: { cwd: workspace } }, ctx: { fiber } },
    callId: 'diagnostic-call', signal: new AbortController().signal };
  t.after(async () => {
    for (const dispose of disposers.reverse()) await dispose();
    await rm(root, { recursive: true, force: true });
  });
  const ledger = createBudgetLedger(directory);
  return { config, ctx, exec, context, counts, directory, filename, registered, ledger, jobCount: () => jobs,
    async install() {
      const installed = installMedia(ctx, config, { engineOptions: {
        client: { async create() { counts.creates++; throw new Error('Unexpected provider create'); } },
        async transport() { counts.network++; throw new Error('Unexpected network request'); },
      } });
      await installed.ready;
      return installed;
    },
    async submitted() {
      const admission = await admitGeneration(request, context);
      await admission.begin();
      await admission.submitted('known-provider-task');
      return { admission, before: await readFile(filename), state: await ledger.snapshot() };
    },
  };
}

test('startup reports directory durability failure before registering media tools', async t => {
  const f = await fixture(t), fault = denyDirectorySync(t, f.directory, 'EPERM');
  try { await assert.rejects(apply(f.ctx, f.config), storageFailure); }
  finally { fault.restore(); }
  assert.equal(fault.count(), 1);
  assert.equal(f.registered.size, 0);
  assert.deepEqual(f.counts, { approvals: 0, credentials: 0, creates: 0, network: 0 });
  assert.deepEqual(await readdir(f.directory), []);
});

test('generation reports storage failure before approval, credentials or provider submission', async t => {
  const f = await fixture(t);
  await f.install();
  const tool = f.registered.get('generate_image');
  assert.ok(tool);
  const fault = denyDirectorySync(t, f.directory, 'EIO');
  try { await assert.rejects(tool.execute({ prompt: 'storage diagnostic' }, f.exec), storageFailure); }
  finally { fault.restore(); }
  assert.equal(fault.count(), 1);
  assert.deepEqual(f.counts, { approvals: 0, credentials: 0, creates: 0, network: 0 });
  assert.deepEqual(await readdir(f.directory), []);
});

test('recovery lookup reports storage failure and preserves the submitted hold', async t => {
  const f = await fixture(t, true), saved = await f.submitted();
  assert.equal(saved.state.requests[0].state, 'submitted');
  const fault = denyDirectorySync(t, f.directory, 'EPERM');
  try { await assert.rejects(recoverAdmission(saved.admission.rid, f.context), storageFailure); }
  finally { fault.restore(); }
  assert.equal(fault.count(), 1);
  assert.deepEqual(await readFile(f.filename), saved.before);
  assert.deepEqual(await f.ledger.snapshot(), saved.state);
  assert.deepEqual(f.counts, { approvals: 1, credentials: 0, creates: 0, network: 0 });
});

test('recovery settlement reports storage failure without releasing or settling the submitted hold', async t => {
  const f = await fixture(t, true), saved = await f.submitted();
  const recovery = await recoverAdmission(saved.admission.rid, f.context);
  assert.equal(recovery.providerTaskId, 'known-provider-task');
  const fault = denyDirectorySync(t, f.directory, 'EIO');
  try { await assert.rejects(recovery.admission.settle(), storageFailure); }
  finally { fault.restore(); }
  assert.equal(fault.count(), 1);
  assert.deepEqual(await readFile(f.filename), saved.before);
  assert.deepEqual(await f.ledger.snapshot(), saved.state);
  assert.equal(saved.state.requests[0].state, 'submitted');
  assert.equal(saved.state.requests[0].estimateMicros, f.context.budget.unknownHoldMicros);
  assert.deepEqual(f.counts, { approvals: 1, credentials: 0, creates: 0, network: 0 });
});

test('recovery cancelled during directory I/O keeps cancellation instead of a budget diagnosis', async t => {
  const f = await fixture(t, true), saved = await f.submitted();
  const installed = await f.install(), tool = f.registered.get('resume_media');
  assert.ok(tool);
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  const original = fs.open;
  let paused = false, disposed = false, disposing;
  const delayed = t.mock.method(fs, 'open', async function (path, ...args) {
    const handle = await original.call(this, path, ...args);
    if (path === f.directory && !paused) {
      assert.equal((await handle.stat()).isDirectory(), true);
      paused = true;
      entered.resolve();
      await release.promise;
    }
    return handle;
  });
  syncBuiltinESMExports();
  let outcome;
  try {
    const execution = tool.execute({ rid: saved.admission.rid }, f.exec)
      .then(value => ({ value }), error => ({ error }));
    await entered.promise;
    disposing = installed.dispose().then(() => { disposed = true; });
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(disposed, false);
    assert.equal(f.registered.has('resume_media'), false);
    release.resolve();
    outcome = await execution;
    await disposing;
  } finally {
    release.resolve();
    delayed.mock.restore();
    syncBuiltinESMExports();
    await disposing;
  }
  assert.equal(outcome.value, undefined);
  assert.equal(outcome.error?.code, 'cancelled');
  assert.ok(outcome.error instanceof MediaError);
  assert.equal(f.jobCount(), 0);
  assert.deepEqual(f.counts, { approvals: 1, credentials: 0, creates: 0, network: 0 });
  assert.deepEqual(await readFile(f.filename), saved.before);
  assert.deepEqual(await f.ledger.snapshot(), saved.state);
});
