import test from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs/promises';
import { openSync, closeSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import { randomUUID } from 'node:crypto';
import { createSession, installMemorySessions } from './session-fixture.mjs';

const processRoot = process.env.M4_PROCESS_ROOT
  ? pathToFileURL(resolve(process.env.M4_PROCESS_ROOT) + '/')
  : new URL('../../ohos/process/', import.meta.url);
const [{ executeRg }, { createFilesystem }, { VirtualSubprocessRuntime }] = await Promise.all([
  'rg.mjs', 'filesystem.mjs', 'runtime.mjs',
].map(name => import(new URL(name, processRoot))));
const flags = ['--no-config', '--no-ignore', '--files', '--null', '--sort=modified'];

async function fixture(t) {
  const root = await fs.mkdtemp(join(tmpdir(), 'ohos-rg-modified-'));
  const work = join(root, 'work'), temporaryRoot = join(root, 'temporary'), cleanups = [];
  t.after(async () => {
    for (const cleanup of cleanups.reverse()) await cleanup();
    await fs.rm(root, { recursive: true, force: true });
  });
  await fs.mkdir(work); await fs.mkdir(temporaryRoot);
  for (const [name, time] of [['z.txt', 1700000000.0001], ['a.txt', 1700000000.0003]]) {
    await fs.writeFile(join(work, name), 'entry\n');
    await fs.utimes(join(work, name), time, time);
  }
  const [early, late] = await Promise.all(['z.txt', 'a.txt'].map(name => fs.stat(join(work, name))));
  assert.ok(early.mtimeMs < late.mtimeMs, 'fixture requires distinct fractional modification times');
  assert.equal(+early.mtime, +late.mtime, 'fixture requires both times to share one Date value');
  return { work, temporaryRoot, cleanups };
}

async function listing(filesystem, cwd) {
  return executeRg(flags, { fs: filesystem.fs, cwd,
    limits: { maxArrayElements: 1000000, maxGlobOperations: 1000000, maxOutputSize: 65536 },
    origCommand: () => { throw new Error('unexpected origCommand'); } });
}

test('modified sort keeps fractional timestamps through the physical filesystem and Worker', async t => {
  const f = await fixture(t);
  const filesystem = createFilesystem([f.work, f.temporaryRoot]); filesystem.seal();
  f.cleanups.push(() => filesystem.close());
  const runtime = new VirtualSubprocessRuntime({ workspaceRoots: [f.work], temporaryRoot: f.temporaryRoot });
  f.cleanups.push(() => runtime.dispose());
  await t.test('physical filesystem', async () => {
    const result = await listing(filesystem, f.work);
    assert.equal(result.exitCode, 0, result.stderr);
    assert.equal(result.stdout, 'z.txt\0a.txt\0'); assert.equal(result.stderr, '');
  });
  await t.test('actual Worker', async () => {
    const handle = runtime.spawn({ argv: ['rg', ...flags], cwd: f.work, graceMs: 100,
      stdio: { stdin: 'ignore', stdout: { maxBytes: 65536 }, stderr: { maxBytes: 65536 } } });
    const timer = setTimeout(() => handle.terminate(), 30000);
    const outcome = await handle.done.finally(() => clearTimeout(timer));
    assert.deepEqual(outcome, { exitCode: 0, signal: null });
    assert.equal(handle.collected.stdout.readFrom(0).text, 'z.txt\0a.txt\0');
    assert.equal(handle.collected.stderr.readFrom(0).text, '');
    assert.equal(runtime.live.size, 0);
  });
});

test('public glob uses fractional modification order for its bounded page', async t => {
  const f = await fixture(t);
  assert.ok(process.env.OHOS_TEST_PROCESS_PREFIX, 'Use a pinned OHOS DSH prefix');
  const require = createRequire(join(resolve(process.env.OHOS_TEST_PROCESS_PREFIX), 'package.json'));
  const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
  const [{ Context }, { SystemPrompt }, { ToolRuntime }, nativeRegistry, { SessionProjectionRegistry },
    { LocalFileSystem }, { WorkingDirectoryService }, search] = await Promise.all([
    'cordis', 'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-session-projection',
    'dsh-fs-local', 'dsh-working-directory', 'dsh-tool-fs-search',
  ].map(load));
  const { default: OhSubprocessRuntime } = await import(new URL('index.mjs', processRoot));
  const ctx = new Context(); f.cleanups.push(() => ctx.fiber.dispose());
  await installMemorySessions(ctx, load); await ctx.plugin(SystemPrompt, {});
  await ctx.plugin(ToolRuntime, {}); await ctx.plugin(nativeRegistry);
  await ctx.plugin(SessionProjectionRegistry); await ctx.plugin(LocalFileSystem, { cwd: f.work });
  await ctx.plugin(WorkingDirectoryService, { defaultDirectory: f.work });
  await ctx.plugin(OhSubprocessRuntime, { workspaceRoots: [f.work], temporaryRoot: f.temporaryRoot });
  await ctx.plugin(search, { sampleOverCapGlobResults: false, globMaxResults: 1 });
  const id = 'modified-sort-public', session = await createSession(ctx, id, { cwd: f.work });
  const agent = { id, ctx, session, inject() {} }, signal = new AbortController().signal;
  const batch = await ctx.tools.execute({ calls: [{ id: id + '-glob', name: 'glob',
    arguments: JSON.stringify({ pattern: '*.txt' }) }], agent, signal });
  const result = batch.results[0].result;
  assert.equal(result.isError, false, JSON.stringify(result));
  assert.deepEqual(result.value.paths, ['z.txt', 'a.txt']);
  assert.match(result.content[0].text, /^z\.txt\n\n\(Showing 1 of 2 paths/);
  assert.equal(ctx.subprocess.backend.live.size, 0);
});

test('modified sort keeps the native directory lease timestamp precision', async t => {
  const f = await fixture(t);
  const require = createRequire(import.meta.url);
  const publisher = require(process.env.OHOS_GRANT_PUBLISHER);
  const binding = require(process.env.OHOS_GRANT_ADDON);
  const { createGrantAuthority } = await import(new URL('files/authority.mjs', processRoot));
  const authority = createGrantAuthority({ hostLibrary: process.env.OHOS_GRANT_HOST, binding });
  const uuid = randomUUID(), id = 'trusted:' + uuid, mountPoint = '/workspaces/' + uuid;
  const fd = openSync(f.work, 'r');
  try { publisher.workspaceGrant('publish', id, 1, fd, false); } finally { closeSync(fd); }
  let job, filesystem;
  f.cleanups.push(() => {
    filesystem?.close(); if (job) assert.equal(job.retire(), true);
    assert.equal(publisher.workspaceGrant('status', id, 1).leases, 0);
    publisher.workspaceGrant('retire', id, 1); assert.equal(authority.close(), true);
  });
  job = authority.issue([{ id, generation: 1, mountPoint, writable: false }], { workspaceRoot: mountPoint, readOnly: true });
  filesystem = createFilesystem([f.temporaryRoot], { mode: 'read-only' }, { grantMounts: job.mounts, binding });
  filesystem.seal();
  const result = await listing(filesystem, mountPoint);
  assert.equal(result.exitCode, 0, result.stderr);
  assert.equal(result.stdout, 'z.txt\0a.txt\0'); assert.equal(result.stderr, '');
});
