import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdir, stat, symlink } from 'node:fs/promises';
import { join } from 'node:path';
import { directSessionHarness as harness, loadRuntimeModule } from './fixtures/direct-session-runtime.mjs';

async function storedSession({ ctx }, id, cwd) {
  const data = await ctx.sessionData.create(id, { cwd });
  await data.flush();
  await ctx.sessionPersistence.flush();
  await data.close();
  assert.ok((await ctx.sessionPersistence.list()).some(x => x.header.id === id));
}

async function legacyHeader(input) {
  await mkdir(input.paths.toHost(input.guest), { recursive: true });
  await storedSession(input, 'legacy-session', input.guest);
}

async function legacyRecord(input, { physical = false, initialized = true, missing = false } = {}) {
  if (missing) await storedSession(input, 'legacy-session', input.guest);
  else await legacyHeader(input);
  const { workspaceDomainSpec } = await loadRuntimeModule('dsh-workspace');
  const domain = await input.ctx.storageDomain.open(workspaceDomainSpec);
  const now = '2026-12-01T00:00:00.000Z';
  const record = {
    path: physical ? input.paths.toHost(input.guest) : input.guest,
    title: 'old title', sessionIds: ['legacy-session'], createdAt: now, updatedAt: now,
  };
  try {
    await domain.table('workspaces').put('legacy-workspace', record);
    await domain.global.set({ ...domain.global.get(), initialized,
      defaultWorkspaceId: 'legacy-workspace', workspaceIds: ['legacy-workspace'],
      pinnedSessionIds: ['legacy-session'], archivedSessionIds: [],
    });
  } finally { await domain.close(); }
  return record;
}

test('Workspace guest and physical spellings share a logical identity', async t => {
  const f = await harness(t);
  await mkdir(f.paths.toHost(f.guest), { recursive: true });
  const workspace = await f.ctx.workspaceRegistry.create(f.guest, 'project');
  assert.equal(workspace.path, f.guest);
  assert.equal((await f.ctx.workspaceRegistry.resolveByPath(f.guest)).id, workspace.id);
  assert.equal((await f.ctx.workspaceRegistry.create(f.paths.toHost(f.guest), 'ignored')).id, workspace.id);
  assert.equal(workspace.title, 'project');
  assert.equal(await workspace.status(), 'ok');
  await assert.rejects(f.ctx.workspaceRegistry.create('relative'), TypeError);
});

test('Workspace bootstrap indexes actual guest JSONL headers', async t => {
  const f = await harness(t, { seed: legacyHeader });
  const all = f.ctx.workspaceRegistry.list();
  assert.equal(all.length, 1);
  assert.equal(all[0].path, f.guest);
  assert.deepEqual([...all[0].sessionIds], ['legacy-session']);
  assert.equal(await all[0].status(), 'ok');
});

for (const physical of [false, true]) test(`Workspace preserves an old ${physical ? 'physical' : 'guest'} record without rewriting it`, async t => {
  const f = await harness(t, { seed: input => legacyRecord(input, { physical }) });
  const all = f.ctx.workspaceRegistry.list();
  assert.deepEqual(all.map(x => x.id), ['legacy-workspace']);
  assert.equal(all[0].path, f.guest);
  assert.equal(all[0].title, 'old title');
  assert.deepEqual([...all[0].sessionIds], ['legacy-session']);
  assert.deepEqual([...f.ctx.workspaceRegistry.pinnedSessionIds], ['legacy-session']);
  assert.equal(await all[0].status(), 'ok');
  assert.equal((await f.ctx.workspaceRegistry.resolveByPath(f.guest)).id, all[0].id);
  assert.equal((await f.ctx.workspaceRegistry.create(f.guest)).id, all[0].id);
  await f.workspaceFiber.dispose();
  const { workspaceDomainSpec } = await loadRuntimeModule('dsh-workspace');
  const domain = await f.ctx.storageDomain.open(workspaceDomainSpec);
  try { assert.deepEqual(domain.table('workspaces').get('legacy-workspace'), f.seeded); }
  finally { await domain.close(); }
});

test('Workspace bootstrap reuses an existing physical record and its accounting', async t => {
  const f = await harness(t, { seed: input => legacyRecord(input, { physical: true, initialized: false }) });
  const all = f.ctx.workspaceRegistry.list();
  assert.deepEqual(all.map(x => x.id), ['legacy-workspace']);
  assert.deepEqual([...all[0].sessionIds], ['legacy-session']);
  assert.equal(all[0].path, f.guest);
  assert.equal((await f.ctx.workspaceRegistry.create(f.guest)).id, all[0].id);
});

test('Workspace attaches both header spellings and rejects a different directory', async t => {
  const f = await harness(t, { seed: legacyHeader });
  const workspace = f.ctx.workspaceRegistry.list()[0];
  await storedSession(f, 'physical-member', f.paths.toHost(f.guest));
  await workspace.attachSession('physical-member');
  await storedSession(f, 'guest-member', f.guest);
  await workspace.attachSession('guest-member');
  assert.deepEqual([...workspace.sessionIds], ['guest-member', 'physical-member', 'legacy-session']);
  const other = `${f.guest}-other`;
  await mkdir(f.paths.toHost(other), { recursive: true });
  await storedSession(f, 'different-project', other);
  await assert.rejects(workspace.attachSession('different-project'), /cwd resolves to/);
  assert.deepEqual([...workspace.sessionIds], ['guest-member', 'physical-member', 'legacy-session']);
});

test('Workspace first-use creation writes the Direct directory and remains idempotent', async t => {
  const f = await harness(t);
  const directory = `${f.guest}/new/project`;
  const workspace = await f.ctx.workspaceRegistry.initializeDefault(async () => directory);
  assert.equal(workspace.path, directory);
  assert.equal(workspace.title, 'project');
  assert.ok((await stat(f.paths.toHost(directory))).isDirectory());
  await assert.rejects(stat(f.guest), { code: 'ENOENT' });
  const again = await f.ctx.workspaceRegistry.initializeDefault(() => { throw new Error('must not run twice'); });
  assert.equal(again.id, workspace.id);
});

test('Workspace refuses outside symlinks before default mkdir and canonical creation', async t => {
  const f = await harness(t);
  const outside = join(f.root, 'outside');
  await mkdir(outside);
  await symlink(outside, join(f.rootfs, 'escape'));
  await assert.rejects(f.ctx.workspaceRegistry.initializeDefault(async () => join(f.rootfs, 'escape/new')), /compatible launch/);
  await assert.rejects(stat(join(outside, 'new')), { code: 'ENOENT' });
  await assert.rejects(f.ctx.workspaceRegistry.create(join(f.rootfs, 'escape')), /compatible launch/);
  assert.deepEqual(f.ctx.workspaceRegistry.list(), []);
});

test('Workspace keeps missing-directory accounting available to recover later', async t => {
  const f = await harness(t, { seed: input => legacyRecord(input, { missing: true }) });
  const workspace = f.ctx.workspaceRegistry.get('legacy-workspace');
  assert.deepEqual([...workspace.sessionIds], ['legacy-session']);
  assert.equal(await workspace.status(), 'missing-dir');
  await mkdir(f.paths.toHost(f.guest), { recursive: true });
  assert.equal(await workspace.status(), 'ok');
  assert.equal((await f.ctx.workspaceRegistry.resolveByPath(f.guest)).id, workspace.id);
});

test('Workspace without Direct retains native physical identities', async t => {
  const f = await harness(t, { direct: false });
  const directory = join(f.rootfs, 'native');
  await mkdir(directory);
  const workspace = await f.ctx.workspaceRegistry.create(directory);
  assert.equal(workspace.path, directory);
  assert.equal((await f.ctx.workspaceRegistry.resolveByPath(directory)).id, workspace.id);
  assert.equal(await workspace.status(), 'ok');
});
