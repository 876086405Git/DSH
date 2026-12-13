// Executed inside the generated override tree against the installed filesystem service.
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, readFile, writeFile, symlink, rm } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { Context } from '@deepseek-ai/cordis';
import { LocalFileSystem } from '@deepseek-ai/dsh-fs-local';
import { SystemPrompt } from '@deepseek-ai/dsh-system-prompt';
import { ToolRuntime } from '@deepseek-ai/dsh-tools';
import * as nativeTools from '@deepseek-ai/dsh-tool-registry-native';
import { ArraySessionData, SessionDataService } from '@deepseek-ai/dsh-session-data';
import { SessionStore } from '@deepseek-ai/dsh-session-store';
import { SessionProjectionRegistry } from '@deepseek-ai/dsh-session-projection';
import { checkSessionLog } from '@deepseek-ai/dsh-session';
import { WorkingDirectoryService } from '@deepseek-ai/dsh-working-directory';
import * as fileTools from '@deepseek-ai/dsh-tool-fs';
import * as editorTools from '@deepseek-ai/dsh-tool-str-replace-editor';
import Subprocess from './runtime/ohos/process/index.mjs';
import { guestFilePath } from './runtime/ios/guest/file-paths.mjs';
import { GuestPaths } from './runtime/ios/guest/paths.mjs';

test('filesystem delegation preserves guest aliases, no-follow and cancellation', async t => {
  const base = await mkdtemp(join(tmpdir(), 'ios-guest-files-'));
  const workspaceRoot = join(base, 'work');
  const temporaryRoot = join(base, 'guest-temp');
  const ctx = new Context();
  const owner = Symbol.for('dsh.go.ios.guest.owner');
  t.after(async () => {
    delete globalThis[owner];
    try { await ctx.fiber.dispose(); }
    finally { await rm(base, { recursive: true, force: true }); }
  });
  await Promise.all([mkdir(workspaceRoot), mkdir(temporaryRoot)]);
  await writeFile(join(workspaceRoot, 'input.txt'), 'workspace content');
  await writeFile(join(temporaryRoot, 'temp.txt'), 'temporary content');
  await symlink(join(base, 'outside'), join(workspaceRoot, 'outside-link'));
  await writeFile(join(base, 'outside'), 'outside content');
  let mappings = 0;
  globalThis[owner] = {
    filePath(path, options, subprocess, flags) {
      mappings++;
      return guestFilePath(path, options, subprocess, flags, temporaryRoot);
    },
  };
  await ctx.plugin(LocalFileSystem, { cwd: workspaceRoot });
  const options = { iosGuestWorkspaceRoot: workspaceRoot };
  const workspace = await ctx.fs.resolve('/workspace/input.txt', options);
  assert.equal(String(workspace.targetKey), join(workspaceRoot, 'input.txt'));
  assert.equal(await ctx.fs.readText(workspace), 'workspace content');
  const temporary = await ctx.fs.resolve('/tmp/temp.txt', options);
  assert.equal(String(temporary.targetKey), join(temporaryRoot, 'temp.txt'));
  const relative = await ctx.fs.resolve('input.txt', { ...options, cwd: workspaceRoot });
  assert.equal(String(relative.targetKey), String(workspace.targetKey));
  const ordinary = await ctx.fs.resolve(join(workspaceRoot, 'input.txt'));
  assert.equal(String(ordinary.targetKey), String(workspace.targetKey));
  assert.equal((await ctx.fs.lstat('/workspace/outside-link', options)).type, 'symlink');
  await assert.rejects(ctx.fs.resolve('/workspace/outside-link', options), { code: 'FS_SANDBOX_DENIED' });
  const signal = AbortSignal.abort();
  const before = mappings;
  await assert.rejects(ctx.fs.resolve('/workspace/outside-link', { ...options, signal }), { code: 'FS_ABORTED' });
  await assert.rejects(ctx.fs.lstat('/workspace/outside-link', options, signal), { code: 'FS_ABORTED' });
  assert.equal(mappings, before, 'cancelled calls must not resolve guest paths');

  // Exercise the public tool with its real Session and working-directory options.
  // The installed subprocess owns host-path recognition, including roots below
  // /tmp on Linux; guest temp remains a separate mount.
  const processTemp = join(base, 'process-temp');
  await mkdir(processTemp);
  await ctx.plugin(Subprocess, { workspaceRoots: [workspaceRoot], temporaryRoot: processTemp });
  await ctx.plugin(SystemPrompt, {});
  await ctx.plugin(ToolRuntime);
  await ctx.plugin(nativeTools);
  class MemorySessionDataService extends SessionDataService {
    async createData(header, options) {
      return new ArraySessionData(checkSessionLog(
        header.id, header, options.seed, options.inheritedEventCount, 'snapshot',
      ), this);
    }
  }
  await ctx.plugin(MemorySessionDataService);
  await ctx.plugin(SessionStore);
  await ctx.plugin(SessionProjectionRegistry);
  await ctx.plugin(WorkingDirectoryService, { defaultDirectory: workspaceRoot });
  await ctx.plugin(fileTools, { readImage: false, write: false, edit: false, applyPatch: false });
  const data = await ctx.sessionData.create('ios-guest-file-paths', { cwd: workspaceRoot });
  const session = ctx.sessions.prepare(data, { mode: 'create' });
  await data.flush();
  const detach = ctx.sessions.enter(session);
  ctx.effect(() => async () => {
    try { await data.close(); }
    finally { detach(); }
  });
  ctx.sessions.announce(session);
  session.append('turn/start', { turn: 1 });
  const agent = { id: session.header.id, session, ctx, inject() {} };

  const { AgentRegistry } = await import('@deepseek-ai/dsh-agent');
  const presentTools = await import('@deepseek-ai/dsh-tool-present');
  await ctx.plugin(AgentRegistry);
  await ctx.agents.register(agent);
  await ctx.plugin(presentTools, { maxFiles: 8 });
  const present = async (id, path) => {
    const batch = await ctx.tools.execute({ agent, signal: new AbortController().signal,
      calls: [{ id: `present-${id}`, name: 'present', arguments: JSON.stringify({ files: [{ path }] }) }] });
    return batch.results[0].result;
  };
  const presentedHost = await present('host', join(workspaceRoot, 'input.txt'));
  const presentedGuest = await present('guest', '/workspace/input.txt');
  assert.equal(presentedHost.isError, false, JSON.stringify(presentedHost));
  assert.equal(presentedGuest.isError, false, JSON.stringify(presentedGuest));
  assert.deepEqual(presentedGuest.value, presentedHost.value);
  const presentedLink = await present('symlink', '/workspace/outside-link');
  assert.equal(presentedLink.error.info.code, 'FS_NOT_REGULAR_FILE');
  const presentedEscape = await present('escape', '/workspace/../outside');
  assert.equal(presentedEscape.error.info.code, 'FS_SANDBOX_DENIED');
  const deliveries = (await session.readEvents()).filter(event => event.type === 'deliverables/presented');
  assert.equal(deliveries.length, 2, 'rejected paths must not publish deliverables');
  assert.ok(deliveries.every(event => event.data.files[0].path === join(workspaceRoot, 'input.txt')));

  const filename = 'literal %23# line\n中文.txt';
  await writeFile(join(workspaceRoot, filename), 'workspace literal');
  await writeFile(join(temporaryRoot, filename), 'temporary literal');
  const cases = [
    [filename, 'workspace literal'],
    [join(workspaceRoot, filename), 'workspace literal'],
    ['/workspace/' + filename, 'workspace literal'],
    ['/./workspace/' + filename, 'workspace literal'],
    ['//./workspace/' + filename, 'workspace literal'],
    ['/./tmp/' + filename, 'temporary literal'],
    // With Linux's real /tmp host root, this must stay a host path rather than
    // being remapped below temporaryRoot. Other hosts retain their native path.
    ['/./' + join(workspaceRoot, filename).slice(1), 'workspace literal'],
  ];
  const results = [];
  for (const [index, [file_path, expected]] of cases.entries()) {
    const batch = await ctx.tools.execute({ agent, signal: new AbortController().signal,
      calls: [{ id: `file-alias-${index}`, name: 'read', arguments: JSON.stringify({ file_path }) }] });
    results.push({ file_path, expected, result: batch.results[0].result });
  }
  t.diagnostic(JSON.stringify(results.map(({ file_path, result }) => ({
    file_path, isError: result.isError, error: result.error, path: result.value?.path,
    lines: result.value?.lines,
  }))));
  for (const { file_path, expected, result } of results) {
    assert.equal(result.isError, false, JSON.stringify({ file_path, result }));
    assert.equal(result.value.lines[0].text, expected);
  }
  const paths = new GuestPaths({ workspaceRoot, temporaryRoot });
  assert.equal(paths.toHost('/./workspace/' + filename), join(workspaceRoot, filename));
  assert.equal(paths.toHost('//./tmp/' + filename), join(temporaryRoot, filename));
  for (const path of ['/./workspace/../outside', '//./tmp/../outside', '/./workspace/outside-link']) {
    await assert.rejects(ctx.fs.resolve(path, options), { code: 'FS_SANDBOX_DENIED' });
  }
  assert.equal((await ctx.fs.lstat('/./workspace/outside-link', options)).type, 'symlink');

  await ctx.plugin(editorTools, {});
  const editor = async (id, args, withAgent = true) => {
    const batch = await ctx.tools.execute({ ...withAgent ? { agent } : {}, signal: new AbortController().signal,
      calls: [{ id: `editor-${id}`, name: 'str_replace_editor', arguments: JSON.stringify(args) }] });
    return batch.results[0].result;
  };
  const view = await editor('view', { command: 'view', path: '/workspace/input.txt' });
  assert.equal(view.isError, false, JSON.stringify(view));
  assert.ok(view.value.includes('workspace content'));
  for (const [id, args] of [
    ['create', { command: 'create', path: '/workspace/editor.txt', file_text: 'alpha\n' }],
    ['replace', { command: 'str_replace', path: '/./workspace/editor.txt', old_str: 'alpha', new_str: 'beta' }],
    ['insert', { command: 'insert', path: '//./workspace/editor.txt', insert_line: 1, new_str: 'gamma' }],
  ]) {
    const result = await editor(id, args);
    assert.equal(result.isError, false, JSON.stringify({ id, result }));
  }
  assert.equal(await readFile(join(workspaceRoot, 'editor.txt'), 'utf8'), 'beta\ngamma\n');
  const denied = await editor('outside', { command: 'view', path: '/workspace/outside-link' });
  assert.equal(denied.error.info.code, 'FS_SANDBOX_DENIED');
  assert.equal(await readFile(join(base, 'outside'), 'utf8'), 'outside content');
  const ordinaryEditor = await editor('ordinary', { command: 'view', path: join(workspaceRoot, 'editor.txt') }, false);
  assert.equal(ordinaryEditor.isError, false, JSON.stringify(ordinaryEditor));
  // Current Sessions may rely on WorkingDirectory's default without header.cwd.
  const defaultData = await ctx.sessionData.create('ios-guest-default-directory', {});
  const defaultSession = ctx.sessions.prepare(defaultData, { mode: 'create' });
  await defaultData.flush();
  const detachDefault = ctx.sessions.enter(defaultSession);
  ctx.effect(() => async () => {
    try { await defaultData.close(); }
    finally { detachDefault(); }
  });
  ctx.sessions.announce(defaultSession);
  defaultSession.append('turn/start', { turn: 1 });
  const defaultAgent = { id: defaultSession.header.id, session: defaultSession, ctx, inject() {} };
  const defaultRead = await ctx.tools.execute({ agent: defaultAgent, signal: new AbortController().signal,
    calls: [{ id: 'file-default-root', name: 'read', arguments: JSON.stringify({ file_path: join(workspaceRoot, filename) }) }] });
  assert.equal(defaultRead.results[0].result.isError, false, JSON.stringify(defaultRead.results[0].result));
  assert.equal(defaultRead.results[0].result.value.lines[0].text, 'workspace literal');
  assert.equal(ctx.subprocess.backend.prepared.size, 0);
  assert.equal(ctx.subprocess.backend.live.size, 0);
});
