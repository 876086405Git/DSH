// Exercise the published providers; createPaths is the adapter shipped by dsh-Go.
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, symlink, rm, readFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';
import { createPaths } from '../direct/paths.mjs';
import { directRuntimeImports } from './fixtures/direct-runtime-imports.mjs';

assert.ok(process.env.DSH_PREFIX, 'DSH_PREFIX must name the complete runtime prefix');
const prefix = resolve(process.env.DSH_PREFIX);
const load = directRuntimeImports(prefix);
const { Context } = await load('cordis');
const { LocalFileSystem } = await load('dsh-fs-local');
const { LocalSubprocessRuntime } = await load('dsh-subprocess-local');
const { resolveDshHome, resolveAgentsHome } = await load('dsh-home-paths');
const { loadOverlayPatches } = await load('dsh-app-boot');
const { SandboxPolicyService } = await load('dsh-sandbox-policy');
const { workspaceWritableRoots, remoteSandboxPolicy } = await load('dsh-sandbox');
const { FileSystemSkillProvider } = await load('dsh-skill-filesystem');
const { WorkingDirectoryService } = await load('dsh-working-directory');
const sessionPlugins = await Promise.all([
  'dsh-session-store', 'dsh-session-data-persisted', 'dsh-session-projection',
].map(load));
const directKey = Symbol.for('dsh.go.direct');

async function harness(t, { direct = true, sessions = false, mounts = false } = {}) {
  const root = await mkdtemp(join(tmpdir(), 'direct-runtime-'));
  const rootfs = join(root, 'rootfs');
  const work = join(rootfs, 'work');
  const storage = join(root, 'mounted-storage');
  await Promise.all([mkdir(work, { recursive: true }), mkdir(storage), mkdir(join(rootfs, 'root/.l2s'), { recursive: true })]);
  // PhoneStorage.binds supplies both the friendly alias and an identity mount.
  const paths = createPaths(rootfs, mounts ? [{ guest: '/storage', host: storage }, { guest: storage, host: storage }] : []);
  const previous = globalThis[directKey];
  if (direct) globalThis[directKey] = paths;
  else delete globalThis[directKey];
  const ctx = new Context();
  const cleanup = [];
  t.after(async () => {
    try {
      for (const fn of cleanup.reverse()) await fn();
      await ctx.fiber.dispose();
    } finally {
      if (previous === undefined) delete globalThis[directKey];
      else globalThis[directKey] = previous;
      await rm(root, { recursive: true, force: true });
    }
  });
  await ctx.plugin(LocalFileSystem, { cwd: direct ? '/work' : work, diffBasisMaxBytes: 1048576 });
  if (sessions) for (const plugin of sessionPlugins) await ctx.plugin(plugin.default ?? plugin, {});
  async function session(cwd) {
    const data = await ctx.sessionData.create(`direct-${cleanup.length}`, { cwd });
    const value = ctx.sessions.prepare(data, { mode: 'create' });
    await data.flush();
    const detach = ctx.sessions.enter(value);
    ctx.sessions.announce(value);
    cleanup.push(async () => { detach(); await data.close(); });
    return value;
  }
  return { root, rootfs, work, storage, paths, ctx, cleanup, session };
}

test('without Direct the native file provider retains physical paths', async (t) => {
  const { ctx, work } = await harness(t, { direct: false });
  await writeFile(join(work, 'plain.txt'), 'ordinary');
  const target = await ctx.fs.resolve('plain.txt');
  assert.equal(ctx.fs.processPath(target), join(work, 'plain.txt'));
  assert.equal(await ctx.fs.readText(target), 'ordinary');
});

for (const spelling of ['guest', 'physical', 'relative']) test(`local file reads map ${spelling} paths`, async (t) => {
  const { ctx, work } = await harness(t);
  await writeFile(join(work, 'content.txt'), 'Direct 内容');
  const path = spelling === 'guest' ? '/work/content.txt' : spelling === 'physical' ? join(work, 'content.txt') : 'content.txt';
  const target = await ctx.fs.resolve(path);
  assert.equal(ctx.fs.processPath(target), join(work, 'content.txt'));
  assert.equal(await ctx.fs.readText(target), 'Direct 内容');
});

test('an explicit guest cwd is resolved before relative lookup', async (t) => {
  const { ctx, rootfs } = await harness(t);
  await mkdir(join(rootfs, 'project'));
  await writeFile(join(rootfs, 'project/a.txt'), 'project');
  const target = await ctx.fs.resolve('a.txt', { cwd: '/project' });
  assert.equal(ctx.fs.processPath(target), join(rootfs, 'project/a.txt'));
  assert.equal(await ctx.fs.readText(target), 'project');
});

test('lstat maps its cwd but does not follow the final symlink', async (t) => {
  const { ctx, work } = await harness(t);
  await writeFile(join(work, 'target'), 'target');
  await symlink('target', join(work, 'link'));
  assert.equal((await ctx.fs.lstat('link', { cwd: '/work' })).type, 'symlink');
  assert.equal((await ctx.fs.lstat('/work/target')).type, 'file');
});

test('native resolution keeps physical link/.. traversal', async (t) => {
  const { ctx, work } = await harness(t);
  await mkdir(join(work, 'actual/sub'), { recursive: true });
  await symlink('actual/sub', join(work, 'link'));
  await writeFile(join(work, 'actual/result'), 'physical parent');
  const target = await ctx.fs.resolve('/work/link/../result');
  assert.equal(ctx.fs.processPath(target), join(work, 'actual/result'));
  assert.equal(await ctx.fs.readText(target), 'physical parent');
});

for (const missing of [false, true]) test(`outside symlink target is refused before ${missing ? 'creation' : 'reading'}`, async (t) => {
  const { ctx, root, work } = await harness(t);
  const outside = join(root, 'outside');
  await mkdir(outside);
  await writeFile(join(outside, 'existing'), 'outside data');
  await symlink(outside, join(work, 'escape'));
  await assert.rejects(ctx.fs.resolve(`/work/escape/${missing ? 'new' : 'existing'}`), (error) => error.code === 'FS_IO_ERROR' && /compatible launch/.test(error.message));
  assert.equal(await readFile(join(outside, 'existing'), 'utf8'), 'outside data');
});

test('direct and aliased L2S file targets request compatible launch', async (t) => {
  const { ctx, rootfs, work } = await harness(t);
  await writeFile(join(rootfs, 'root/.l2s/target'), 'not a native path');
  await symlink(join(rootfs, 'root/.l2s'), join(work, 'l2s'));
  for (const path of ['/root/.l2s/target', '/work/l2s/target']) {
    await assert.rejects(ctx.fs.resolve(path), (error) => error.code === 'FS_IO_ERROR' && /compatible launch/.test(error.message));
  }
});

test('mounted storage reads use the selected execution world', async (t) => {
  const { ctx, storage } = await harness(t, { mounts: true });
  await writeFile(join(storage, 'mount.txt'), 'mounted');
  const target = await ctx.fs.resolve('/storage/mount.txt');
  assert.equal(ctx.fs.processPath(target), join(storage, 'mount.txt'));
  assert.equal(await ctx.fs.readText(target), 'mounted');
});

test('a physical mounted path remains readable after being returned by the file provider', async (t) => {
  const { ctx, storage } = await harness(t, { mounts: true });
  await writeFile(join(storage, 'again.txt'), 'mount roundtrip');
  const first = await ctx.fs.resolve('/storage/again.txt');
  const again = await ctx.fs.resolve(ctx.fs.processPath(first));
  assert.equal(ctx.fs.processPath(again), join(storage, 'again.txt'));
  assert.equal(await ctx.fs.readText(again), 'mount roundtrip');
});

test('session directory preparation preserves physical traversal and refuses escapes', async (t) => {
  const { paths, root, work } = await harness(t);
  await mkdir(join(work, 'actual/sub'), { recursive: true });
  await symlink('actual/sub', join(work, 'link'));
  assert.equal(await paths.prepareDirectory('/work/link/../new/child'), join(work, 'actual/new/child'));
  await assert.rejects(paths.prepareDirectory('/work/missing/../new'), /parent traversal/);
  await symlink(root, join(work, 'escape'));
  await assert.rejects(paths.prepareDirectory('/work/escape/new'), /compatible launch/);
  await assert.rejects(paths.prepareDirectory('/root/.l2s/new'), /compatible launch/);
});

test('configured homes map before any profile plugin is loaded', async (t) => {
  const { rootfs, work } = await harness(t);
  assert.equal(resolveDshHome('/root/.dsh'), join(rootfs, 'root/.dsh'));
  assert.equal(resolveAgentsHome('/root/.agents'), join(rootfs, 'root/.agents'));
  assert.equal(resolveDshHome(work), work);
});

test('overlay plugin rows map absolute paths and preserve assertion names', async (t) => {
  const { rootfs } = await harness(t);
  const overlay = join(rootfs, 'overlay.yml');
  await writeFile(overlay, JSON.stringify([
    { id: 'assert', name: '/literal/assertion' },
    { insert: [
      { id: 'absolute', name: '/opt/dsh-plugin/index.mjs' },
      { id: 'relative', name: './relative.mjs' },
      { id: 'package', name: '@example/plugin' },
      { id: 'nested', group: true, config: [{ id: 'child', name: '/opt/child.mjs' }] },
    ] },
  ]));
  const parsed = loadOverlayPatches('dsh', overlay);
  assert.equal(parsed[0].name, '/literal/assertion');
  assert.equal(parsed[1].insert[0].name, pathToFileURL(join(rootfs, 'opt/dsh-plugin/index.mjs')).href);
  assert.equal(parsed[1].insert[1].name, pathToFileURL(join(rootfs, 'relative.mjs')).href);
  assert.equal(parsed[1].insert[2].name, '@example/plugin');
  assert.equal(parsed[1].insert[3].config[0].name, pathToFileURL(join(rootfs, 'opt/child.mjs')).href);
});

test('local working directory changes map while remote host cwd stays literal', async (t) => {
  const { ctx, rootfs, session } = await harness(t, { sessions: true });
  await ctx.plugin(WorkingDirectoryService, { defaultDirectory: '/work' });
  const value = await session('/work');
  assert.equal(ctx.workingDirectory.get(value), join(rootfs, 'work'));
  value.append('workspace-root/change', { cwd: '/next', host: { id: 'remote-linux', cwd: '/remote/project' } });
  assert.equal(ctx.workingDirectory.get(value), join(rootfs, 'next'));
  assert.deepEqual(ctx.workingDirectory.host(value), { id: 'remote-linux', cwd: '/remote/project' });
  assert.equal(value.header.cwd, '/work');
});

test('sandbox roots follow Direct local paths with and without a Session', async (t) => {
  const { ctx, rootfs, session } = await harness(t, { sessions: true });
  await ctx.plugin(SandboxPolicyService, { workspaceRoot: '/work', mode: 'workspace-write', additionalWritableRoots: [] });
  assert.equal(ctx.sandboxPolicy.resolve().workspaceRoot, join(rootfs, 'work'));
  const value = await session('/other');
  assert.equal(ctx.sandboxPolicy.resolve({ session: value }).workspaceRoot, join(rootfs, 'other'));
  assert.deepEqual(workspaceWritableRoots(ctx.sandboxPolicy.resolve()), [join(rootfs, 'work')]);
  assert.deepEqual(workspaceWritableRoots(ctx.sandboxPolicy.resolve({ mode: 'read-only' })), []);
});

test('additional local writable roots use Direct paths and retain native symlink refusal', async (t) => {
  const { ctx, rootfs, work, session } = await harness(t, { sessions: true });
  await mkdir(join(rootfs, 'extra'));
  await ctx.plugin(SandboxPolicyService, { workspaceRoot: '/work', mode: 'workspace-write', additionalWritableRoots: ['/extra'] });
  const value = await session('/work');
  const roots = workspaceWritableRoots(ctx.sandboxPolicy.resolve({ session: value }));
  assert.deepEqual(roots, [work, join(rootfs, 'extra')]);
  await symlink('extra', join(rootfs, 'extra-link'));
  const release = ctx.sandboxPolicy.registerWritableRoot(value, '/extra-link');
  try {
    assert.throws(() => workspaceWritableRoots(ctx.sandboxPolicy.resolve({ session: value })), (error) => error.code === 'SANDBOX_INVALID_ROOT' && /symlinked grants/.test(error.message));
  } finally { release(); }
});

test('remote sandbox policies keep their selected host directory', async (t) => {
  await harness(t);
  const policy = await remoteSandboxPolicy({ mode: 'workspace-write', workspaceRoot: '/local', additionalWritableRoots: ['/local-extra'] }, '/remote/project');
  assert.equal(policy.workspaceRoot, '/remote/project');
  assert.equal(policy.additionalWritableRoots, undefined);
});

test('subprocess lookup accepts a guest executable and a native PATH candidate', async (t) => {
  const { ctx, rootfs } = await harness(t);
  await mkdir(join(rootfs, 'usr/bin'), { recursive: true });
  const executable = join(rootfs, 'usr/bin/direct-fixture');
  await writeFile(executable, '#!/bin/sh\nexit 0\n', { mode: 0o755 });
  await ctx.plugin(LocalSubprocessRuntime);
  assert.equal(await ctx.subprocess.resolveExecutable('/usr/bin/direct-fixture', {}), executable);
  assert.equal(await ctx.subprocess.resolveExecutable('direct-fixture', { PATH: join(rootfs, 'usr/bin') }), executable);
  await assert.rejects(ctx.subprocess.resolveExecutable('./direct-fixture', {}), /relative path/);
});

test('custom and bundled skills are discovered and loaded from Direct roots', async (t) => {
  const { ctx, rootfs, cleanup } = await harness(t);
  for (const [directory, name] of [['custom', 'custom-direct'], ['bundled', 'bundled-direct']]) {
    const path = join(rootfs, directory, name);
    await mkdir(path, { recursive: true });
    await writeFile(join(path, 'SKILL.md'), `---\nname: ${name}\ndescription: Direct fixture\n---\nBody ${name}\n`);
  }
  const abort = new AbortController();
  const provider = new FileSystemSkillProvider(ctx, { signal: abort.signal, invalidate() {} }, {
    includeDefaultRoots: false, customSkillDirs: ['/custom'], bundledSkillDir: '/bundled', watch: false,
    dshHome: '/root/.dsh', agentsHome: '/root/.agents',
  });
  cleanup.push(async () => { abort.abort(); await provider.dispose(); });
  const result = await provider.list({ cwd: '/work' });
  const candidates = Array.isArray(result) ? result : result.candidates;
  assert.deepEqual(candidates.map((item) => item.name).sort(), ['bundled-direct', 'custom-direct']);
  for (const candidate of candidates) {
    const skill = await provider.get(candidate, {});
    assert.match(skill.content, new RegExp(`Body ${candidate.name}`));
    assert.ok(skill.path.startsWith(rootfs + '/'));
  }
});

test('project skill discovery starts in the Direct project checkout', async (t) => {
  const { ctx, rootfs, work, cleanup } = await harness(t);
  await mkdir(join(work, '.git'));
  await mkdir(join(work, '.dsh/skills/project-direct'), { recursive: true });
  await writeFile(join(work, '.dsh/skills/project-direct/SKILL.md'), '---\nname: project-direct\ndescription: Project fixture\n---\nLocal project body\n');
  const abort = new AbortController();
  const provider = new FileSystemSkillProvider(ctx, { signal: abort.signal, invalidate() {} }, {
    includeDefaultRoots: true, watch: false, dshHome: '/root/.dsh', agentsHome: '/root/.agents',
  });
  cleanup.push(async () => { abort.abort(); await provider.dispose(); });
  const result = await provider.list({ cwd: '/work' });
  const candidates = Array.isArray(result) ? result : result.candidates;
  const candidate = candidates.find((item) => item.name === 'project-direct');
  assert.ok(candidate, 'project skill must be discovered');
  assert.ok(candidate.locator.path.startsWith(rootfs + '/'));
  assert.match((await provider.get(candidate, {})).content, /Local project body/);
});

test('skill home configuration expands tilde before Direct path mapping', async (t) => {
  const { ctx, rootfs } = await harness(t);
  const previousHome = process.env.HOME;
  // DirectLaunch already maps HOME into the physical rootfs.
  process.env.HOME = join(rootfs, 'root');
  try {
    for (const [home, name] of [['chosen-dsh', 'dsh-home-skill'], ['chosen-agents', 'agents-home-skill']]) {
      const directory = join(rootfs, 'root', home, 'skills', name);
      await mkdir(directory, { recursive: true });
      await writeFile(join(directory, 'SKILL.md'), `---\nname: ${name}\ndescription: Home fixture\n---\n${name} body\n`);
    }
    const skills = await load('dsh-skill');
    await ctx.plugin(skills.default ?? skills);
    const filesystem = await load('dsh-skill-filesystem');
    await ctx.plugin(filesystem.default ?? filesystem, {
      dshHome: '~/chosen-dsh', agentsHome: '~/chosen-agents', includeDefaultRoots: true, watch: false,
    });
    assert.deepEqual((await ctx.skills.list()).map(skill => skill.name).sort(), ['agents-home-skill', 'dsh-home-skill']);
    assert.match((await ctx.skills.get('dsh-home-skill')).content, /dsh-home-skill body/);
    assert.match((await ctx.skills.get('agents-home-skill')).content, /agents-home-skill body/);
  } finally {
    if (previousHome === undefined) delete process.env.HOME;
    else process.env.HOME = previousHome;
  }
});
