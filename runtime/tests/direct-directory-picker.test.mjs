import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, rm, stat } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { createPaths } from '../direct/paths.mjs';
import { directRuntimeImports } from './fixtures/direct-runtime-imports.mjs';

assert.ok(process.env.DSH_PREFIX, 'DSH_PREFIX must name the complete runtime prefix');
const load = directRuntimeImports(resolve(process.env.DSH_PREFIX));
const { Context } = await load('cordis');
const { default: BrowseDirectoryPicker } = await load('dsh-host-directory-picker-browse');
const key = Symbol.for('dsh.go.direct');

async function fixture(t, direct) {
  const root = await mkdtemp(join(tmpdir(), 'direct-directory-picker-'));
  const paths = createPaths(join(root, 'rootfs'));
  const parent = paths.toHost('/root/workspace');
  await mkdir(parent, { recursive: true });
  const previous = globalThis[key];
  if (direct) globalThis[key] = paths;
  else delete globalThis[key];
  const ctx = new Context();
  t.after(async () => {
    try { await ctx.fiber.dispose(); }
    finally {
      if (previous === undefined) delete globalThis[key];
      else globalThis[key] = previous;
      await rm(root, { recursive: true, force: true });
    }
  });
  await ctx.plugin(BrowseDirectoryPicker, { maxEntries: 2 });
  return { parent, picker: ctx.directoryPicker };
}

test('Directory browser accepts App guest shortcuts and returned physical paths in Direct', async t => {
  const { parent, picker } = await fixture(t, true);
  for (const name of ['a', 'b', 'c']) await mkdir(join(parent, name));
  const capability = picker.capability();
  assert.equal(picker.capability(), capability);
  assert.equal(capability.kind, 'browse');
  const level = await capability.list('/root/workspace');
  assert.equal(level.path, parent);
  assert.deepEqual(level.entries.map(row => row.name), ['a', 'b']);
  assert.equal(level.truncated, true, 'the native maxEntries config remains effective');
  assert.equal((await capability.list(level.path)).path, parent);
  const created = await capability.createDirectory('/root/workspace', '资料 space');
  assert.equal(created, join(parent, '资料 space'));
  assert.equal((await stat(created)).isDirectory(), true);
  assert.equal((await capability.list(created)).path, created);
  await assert.rejects(capability.createDirectory(parent, '资料 space'), { code: 'directory-exists' });
  await assert.rejects(capability.list('relative'), { code: 'directory-unreadable' });
  const reason = new Error('caller left the directory browser');
  await assert.rejects(capability.list(parent, AbortSignal.abort(reason)), error => error === reason);
});

test('Directory browser without Direct retains native listing and creation', async t => {
  const { parent, picker } = await fixture(t, false);
  const capability = picker.capability();
  assert.equal(picker.capability(), capability);
  const created = await capability.createDirectory(parent, 'native');
  assert.equal(created, join(parent, 'native'));
  const level = await capability.list(parent);
  assert.deepEqual(level.entries.map(row => row.path), [created]);
  assert.equal(level.truncated, false);
});
