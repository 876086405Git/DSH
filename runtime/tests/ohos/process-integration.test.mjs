import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import OhSubprocessRuntime from '../../ohos/process/index.mjs';
import { createSession, installMemorySessions } from './session-fixture.mjs';

assert.ok(process.env.OHOS_TEST_PROCESS_PREFIX, '需指定已应用当前 OHOS 平台补丁的独立前缀');
const require = createRequire(join(resolve(process.env.OHOS_TEST_PROCESS_PREFIX), 'package.json'));
const load = name => import(pathToFileURL(require.resolve(name)));
const { Context } = await load('@deepseek-ai/cordis');
const { LocalBashExecutor } = await load('@deepseek-ai/dsh-bash-local');
const search = await load('@deepseek-ai/dsh-tool-fs-search');
const [{ SystemPrompt }, { ToolRuntime }, nativeRegistry, { SessionProjectionRegistry },
  { LocalFileSystem }, { WorkingDirectoryService }] = await Promise.all([
  'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-session-projection',
  'dsh-fs-local', 'dsh-working-directory',
].map(name => load('@deepseek-ai/' + name)));
let root, work, temp, ctx;
let searchSequence = 0;
async function searchAgent() {
  const id = `ohos-search-fixture-${++searchSequence}`;
  const session = await createSession(ctx, id, { cwd: work });
  session.append('turn/start', { turn: 1 });
  return { id, ctx, session, inject() {} };
}
async function grepResult(args, directory = work) {
  const agent = await searchAgent();
  await ctx.workingDirectory.set(agent, directory);
  const batch = await ctx.tools.execute({
    calls: [{ id: agent.id + '-grep', name: 'grep', arguments: JSON.stringify(args) }],
    agent, signal: new AbortController().signal,
  });
  return batch.results[0].result;
}
before(async () => {
  root = await mkdtemp(join(tmpdir(), 'ohos-service-test-'));
  work = join(root, '工作区'); temp = join(root, 'temp');
  await Promise.all([mkdir(work), mkdir(temp)]);
  ctx = new Context();
  await installMemorySessions(ctx, name => load('@deepseek-ai/' + name));
  await ctx.plugin(SystemPrompt, {});
  await ctx.plugin(ToolRuntime, {});
  await ctx.plugin(nativeRegistry);
  await ctx.plugin(SessionProjectionRegistry);
  await ctx.plugin(LocalFileSystem, { cwd: work });
  await ctx.plugin(WorkingDirectoryService, { defaultDirectory: work });
  await ctx.plugin(OhSubprocessRuntime, { workspaceRoots: [work], temporaryRoot: temp });
  await ctx.plugin(LocalBashExecutor, { cwd: work, timeoutMs: 15000, maxTimeoutMs: 30000, maxOutputBytes: 65536, maxSpillBytes: 1048576, graceMs: 200 });
  await ctx.plugin(search, { sampleOverCapGlobResults: false });
});
after(async () => {
  await ctx?.fiber.dispose();
  await rm(root, { recursive: true, force: true });
});

test('真实Cordis注册ctx.subprocess，原LocalBashExecutor执行并保留状态与输出', async () => {
  assert.equal(ctx.subprocess.capabilities.kind, 'virtual');
  const execution = await ctx.shell.execute(ctx.shell.resolve({ command: 'echo hello > 文件.txt; cat 文件.txt; exit 4' }));
  const result = await execution.result();
  assert.equal(result.exitCode, 4);
  assert.equal(result.stdout.text, 'hello\n');
  assert.equal(result.aborted, false);
  assert.equal(result.timedOut, false);
  assert.equal(execution.status, 'completed');
  assert.equal(await readFile(join(work, '文件.txt'), 'utf8'), 'hello\n');
});

test('原bash deadline负责超时分类，返回时worker已退出', async () => {
  const execution = await ctx.shell.execute(ctx.shell.resolve({ command: 'sleep 30; echo late > forbidden', timeoutMs: 120 }));
  const result = await execution.result();
  assert.equal(result.timedOut, true);
  assert.equal(result.aborted, false);
  assert.equal(result.exitCode, null);
  assert.equal(execution.status, 'killed');
  assert.equal(ctx.subprocess.backend.live.size, 0);
});

test('原bash caller取消与timeout分类不同', async () => {
  const controller = new AbortController();
  const execution = await ctx.shell.execute(ctx.shell.resolve({ command: 'sleep 30', signal: controller.signal }));
  controller.abort(new Error('cancel fixture'));
  const result = await execution.result();
  assert.equal(result.timedOut, false);
  assert.equal(result.aborted, true);
  assert.equal(result.exitCode, null);
});

test('锁定DSH真实buildGrepCommand/runRipgrep/parseGrepMatches通过虚拟rg', async () => {
  await writeFile(join(work, '搜索.txt'), 'ABC\nabc\n中文abc\n');
  const exec = { agent: await searchAgent(), signal: new AbortController().signal };
  const context = { subprocess: ctx.subprocess, workingDirectory: { ensure: async () => work } };
  const result = await search.runRipgrep(context, exec, 'grep', search.buildGrepCommand({ pattern: 'abc', path: '搜索.txt' }), 10000, 200, 1000);
  assert.deepEqual(search.parseGrepMatches(result.stdout), [
    { path: '搜索.txt', lineNumber: 2, line: 'abc' },
    { path: '搜索.txt', lineNumber: 3, line: '中文abc' },
  ]);
  assert.equal(result.exitCode, 0);
});

test('锁定DSH真实glob模板保留以短横开头的字面路径', async () => {
  await mkdir(join(work, '-leading'));
  await writeFile(join(work, '-leading', 'a.txt'), 'text');
  const context = { subprocess: ctx.subprocess, workingDirectory: { ensure: async () => work } };
  const result = await search.runRipgrep(context, { agent: await searchAgent(), signal: new AbortController().signal }, 'glob', search.buildGlobCommand({ pattern: '*.txt', path: '-leading' }), 10000, 200, 1000);
  assert.equal(result.exitCode, 0);
  const paths = result.stdout.trim().split('\n').map(path => search.toWorkdirRelative(path, work));
  assert.deepEqual(paths, ['-leading/a.txt']);
});

test('无效regex经DSH原错误分类成为SEARCH_INVALID_PATTERN', async () => {
  const result = await grepResult({ pattern: '[' });
  assert.equal(result.isError, true);
  assert.equal(result.error.info.code, 'SEARCH_INVALID_PATTERN');
});

test('真实DSH把缺失搜索路径作为SEARCH_FAILED，不能伪装noMatches', async () => {
  for (const path of ['missing.txt', 'missing/']) {
    const result = await grepResult({ pattern: 'abc', path });
    assert.equal(result.isError, true);
    assert.equal(result.error.info.code, 'SEARCH_FAILED');
    assert.match(JSON.stringify(result), /ENOENT|No such file/);
  }
});

test('真实DSH的合法零宽正则保留非空行与空行', async () => {
  await writeFile(join(work, 'zero-width.txt'), '😀中abc\n\nabc');
  const context = { subprocess: ctx.subprocess, workingDirectory: { ensure: async () => work } };
  for (const pattern of ['^', '$', '']) {
    const result = await search.runRipgrep(context, { agent: await searchAgent(), signal: new AbortController().signal }, 'grep', search.buildGrepCommand({ pattern, path: 'zero-width.txt' }), 10000, 200, 1000);
    assert.equal(result.exitCode, 0);
    assert.deepEqual(search.parseGrepMatches(result.stdout).map(match => [match.lineNumber, match.line]), [[1, '😀中abc'], [2, ''], [3, 'abc']]);
  }
});

test('真实DSH显式搜索文件不被gitignore、隐藏或负向glob伪装成零匹配', async () => {
  const directory = join(work, 'explicit-ignored');
  await mkdir(join(directory, '.git'), { recursive: true });
  await writeFile(join(directory, '.gitignore'), '*.txt\n');
  const context = { subprocess: ctx.subprocess, workingDirectory: { ensure: async () => directory } };
  for (const path of ['ignored.txt', '.hidden.txt']) {
    await writeFile(join(directory, path), 'abc\n');
    for (const include of [undefined, '!*.txt']) {
      const result = await search.runRipgrep(context, { agent: await searchAgent(), signal: new AbortController().signal }, 'grep', search.buildGrepCommand({ pattern: 'abc', path, include }), 10000, 200, 1000);
      assert.equal(result.exitCode, 0);
      assert.deepEqual(search.parseGrepMatches(result.stdout), [{ path, lineNumber: 1, line: 'abc' }]);
    }
  }
});

test('DSH原rawOutputMaxBytes上限不解析截断的半条JSON', async () => {
  const context = { subprocess: ctx.subprocess, workingDirectory: { ensure: async () => work } };
  await assert.rejects(search.runRipgrep(context, { agent: await searchAgent(), signal: new AbortController().signal }, 'grep', search.buildGrepCommand({ pattern: 'abc' }), 32, 200, 1000), { code: 'SEARCH_RAW_OUTPUT_OVERFLOW' });
});

test('PTY明确不可用，git解析到受限Worker而非系统可执行文件', async () => {
  await assert.rejects(ctx.subprocess.spawnTerminal({}), { code: 'ERR_OHOS_PTY_UNAVAILABLE' });
  assert.equal(await ctx.subprocess.resolveExecutable('git'), '/dsh-go/ohos/bin/git');
  assert.equal(await ctx.subprocess.resolveExecutable('bash'), '/dsh-go/ohos/bin/bash');
  assert.equal(ctx.subprocess.temporaryRoot, temp);
  assert.throws(() => { ctx.subprocess.temporaryRoot = '/tmp'; }, TypeError);
  const { getEventListeners } = await import('node:events');
  const prepared = ctx.subprocess.backend.prepared;
  const initialTickets = [...prepared.keys()];
  const terminal = new AbortController(), ordinary = new AbortController();
  try {
    const policy = { mode: 'workspace-write', workspaceRoot: work };
    const argv = ctx.subprocess.prepare(['/dsh-go/ohos/bin/bash'], policy, terminal.signal);
    const otherArgv = ctx.subprocess.prepare(['git', 'status'], policy, ordinary.signal);
    const otherTicket = prepared.get(otherArgv[1]);
    const otherListener = getEventListeners(ordinary.signal, 'abort')[0];
    assert.equal(prepared.size, initialTickets.length + 2);
    assert.equal(getEventListeners(terminal.signal, 'abort').length, 1);
    assert.equal(getEventListeners(ordinary.signal, 'abort').length, 1);
    await assert.rejects(ctx.subprocess.spawnTerminal({
      argv, cwd: work, rows: 24, cols: 80, terminalType: 'xterm-256color', graceMs: 200,
      signal: terminal.signal,
    }), { code: 'ERR_OHOS_PTY_UNAVAILABLE' });
    assert.equal(prepared.has(argv[1]), false, 'refused PTY must retire its prepared ticket');
    assert.equal(getEventListeners(terminal.signal, 'abort').length, 0);
    assert.equal(terminal.signal.aborted, false);
    assert.equal(prepared.size, initialTickets.length + 1);
    assert.equal(prepared.get(otherArgv[1]), otherTicket);
    assert.deepEqual(getEventListeners(ordinary.signal, 'abort'), [otherListener]);
    assert.equal(ordinary.signal.aborted, false);
    assert.equal(ctx.subprocess.backend.live.size, 0);
  } finally {
    terminal.abort(new Error('terminal ticket fixture cleanup'));
    ordinary.abort(new Error('ordinary ticket fixture cleanup'));
  }
  assert.deepEqual([...prepared.keys()], initialTickets);
  assert.equal(getEventListeners(terminal.signal, 'abort').length, 0);
  assert.equal(getEventListeners(ordinary.signal, 'abort').length, 0);
});

test('M4-1真实DSH include覆盖忽略文件和隐藏文件，保留被剪枝目录', async () => {
  const directory = join(work, 'm4-include');
  await mkdir(join(directory, '.git'), { recursive: true });
  await mkdir(join(directory, 'sub')); await mkdir(join(directory, 'ignored'));
  await writeFile(join(directory, '.gitignore'), '*.txt\nignored/\n');
  for (const path of ['a.txt', '.hidden.txt', 'sub/b.txt', 'ignored/c.txt', 'other.js']) await writeFile(join(directory, path), '中文 foo\n');
  const context = { subprocess: ctx.subprocess, workingDirectory: { ensure: async () => directory } };
  const result = await search.runRipgrep(context, { agent: await searchAgent(), signal: new AbortController().signal }, 'grep', search.buildGrepCommand({ pattern: '\\b(?:中文|foo)\\b', include: '**/*.txt' }), 10000, 200, 1000);
  assert.equal(result.exitCode, 0);
  assert.deepEqual(search.parseGrepMatches(result.stdout).map(match => match.path).sort(), ['.hidden.txt', 'a.txt', 'sub/b.txt']);
});

test('M4-1真实DSH显式文件优先于include，过滤后无文件不能伪装零匹配', async () => {
  const directory = join(work, 'm4-explicit'); await mkdir(directory);
  await writeFile(join(directory, 'a.txt'), '中文 ١٢\n');
  const context = { subprocess: ctx.subprocess, workingDirectory: { ensure: async () => directory } };
  const exec = { agent: await searchAgent(), signal: new AbortController().signal };
  const result = await search.runRipgrep(context, exec, 'grep', search.buildGrepCommand({ pattern: '\\w+\\s\\d+', path: 'a.txt', include: '*.js' }), 10000, 200, 1000);
  assert.deepEqual(search.parseGrepMatches(result.stdout), [{ path: 'a.txt', lineNumber: 1, line: '中文 ١٢' }]);
  const absent = await grepResult({ pattern: 'x', include: '*.absent' }, directory);
  assert.equal(absent.isError, true);
  assert.equal(absent.error.info.code, 'SEARCH_FAILED');
  assert.match(JSON.stringify(absent), /No files were searched/);
});

for (const [index, include, expected] of [
  [0, 'dir/?.txt', ['dir/a.txt', 'dir/z.txt']],
  [1, 'dir/???.txt', ['dir/abc.txt', 'dir/中.txt']],
  [2, 'dir/????.txt', ['dir/abcd.txt', 'dir/😀.txt']],
  [3, 'dir/[!a].txt', ['dir/z.txt']],
]) test(`M4-1真实DSH include按UTF-8字节匹配 ${include}`, async () => {
  const directory = join(work, 'm4-byte-' + index); await mkdir(join(directory, 'dir'), { recursive: true });
  for (const name of ['a', 'z', 'abc', 'abcd', '中', '😀']) await writeFile(join(directory, 'dir', name + '.txt'), 'needle\n');
  const context = { subprocess: ctx.subprocess, workingDirectory: { ensure: async () => directory } };
  const args = search.parseGrepArgs({ pattern: 'needle', include });
  const result = await search.runRipgrep(context, { agent: await searchAgent(), signal: new AbortController().signal }, 'grep', search.buildGrepCommand(args), 65536, 100, 10000);
  assert.equal(result.exitCode, 0);
  assert.deepEqual(search.parseGrepMatches(result.stdout).map(match => match.path).sort(), expected);
});
