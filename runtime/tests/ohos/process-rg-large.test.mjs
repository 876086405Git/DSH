import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import { createHash } from 'node:crypto';
import { createSession, installMemorySessions } from './session-fixture.mjs';
const processRoot = process.env.M4_PROCESS_ROOT
  ? pathToFileURL(resolve(process.env.M4_PROCESS_ROOT) + '/')
  : new URL('../../ohos/process/', import.meta.url);
const { default: OhSubprocessRuntime } = await import(new URL('index.mjs', processRoot));
const { executeRg } = await import(new URL('rg.mjs', processRoot));
const { createFilesystem } = await import(new URL('filesystem.mjs', processRoot));
const { VirtualSubprocessRuntime } = await import(new URL('runtime.mjs', processRoot));
assert.ok(process.env.OHOS_TEST_PROCESS_PREFIX, '需要固定的 OHOS DSH prefix');
const require = createRequire(join(resolve(process.env.OHOS_TEST_PROCESS_PREFIX), 'package.json'));
const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
const [search, { Context }, { SystemPrompt }, { ToolRuntime }, nativeRegistry, { SessionProjectionRegistry },
  { LocalFileSystem }, { WorkingDirectoryService }] = await Promise.all([
  'dsh-tool-fs-search', 'cordis', 'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-session-projection', 'dsh-fs-local', 'dsh-working-directory',
].map(load));
const limit = 4 * 1024 * 1024, outputLimit = 64 * 1024 * 1024;
let root, work, temp, runtime, filesystem;
before(async () => {
  root = await mkdtemp(join(tmpdir(), 'ohos-rg-large-test-'));
  work = join(root, 'work'); temp = join(root, 'temp');
  await mkdir(work); await mkdir(temp);
  runtime = new VirtualSubprocessRuntime({ workspaceRoots: [work], temporaryRoot: temp });
  filesystem = createFilesystem([work, temp]); filesystem.seal();
});
after(async () => { await runtime?.dispose(); await rm(root, { recursive: true, force: true }); });
const matches = text => text.trim().split('\n').filter(Boolean).map(JSON.parse).map(record => record.data);
async function direct(args, { paddedView = false, maxOutputSize = outputLimit } = {}) {
  const reads = [];
  const fs = new Proxy(filesystem.fs, { get(target, key) {
    const value = target[key];
    if (typeof value !== 'function') return value;
    return async (...args) => {
      if (key === 'readFileBuffer') {
        reads.push(args[0]);
        const bytes = await value.apply(target, args);
        if (!paddedView) return bytes;
        const padded = new Uint8Array(bytes.length + 11).fill(0xff);
        padded.set(bytes, 5);
        return padded.subarray(5, 5 + bytes.length);
      }
      return value.apply(target, args);
    };
  } });
  // resolvePath is synchronous in IFileSystem; preserve that public contract.
  const counted = new Proxy(fs, { get(target, key) { return key === 'resolvePath' ? filesystem.fs.resolvePath : target[key]; } });
  const result = await executeRg(args, { fs: counted, cwd: work, limits: { maxArrayElements: 1000000, maxOutputSize, maxGlobOperations: 1000000 }, origCommand: () => { throw new Error('unexpected origCommand'); } });
  return { ...result, reads: reads.map(path => path.slice(work.length + 1)) };
}
async function worker(args) {
  const handle = runtime.spawn({ argv: ['rg', ...args], cwd: work, graceMs: 100, stdio: { stdin: 'ignore', stdout: { maxBytes: outputLimit }, stderr: { maxBytes: 1024 * 1024 } } });
  const timer = setTimeout(() => handle.terminate(), 30000);
  const done = await handle.done.finally(() => clearTimeout(timer));
  assert.equal(done.signal, null, '必须由 rg 正常结束，不能把超时/worker 崩溃当作 exit 2');
  assert.equal(runtime.live.size, 0);
  return { ...done, stdout: handle.collected.stdout.readFrom(0).text, stderr: handle.collected.stderr.readFrom(0).text };
}

test('每个显式 JSON 文本文件只从真实受限 FS 读取一次', async () => {
  await writeFile(join(work, 'one.txt'), 'abc\n'); await writeFile(join(work, 'two.txt'), 'abc\n');
  const result = await direct(['--json', '--regexp=abc', '--', 'one.txt', 'two.txt']);
  assert.equal(result.exitCode, 0, result.stderr);
  assert.deepEqual(result.reads, ['one.txt', 'two.txt']);
  assert.equal(matches(result.stdout).length, 2);
});

test('默认显式二进制仍明确 exit 2，--text 单次读取并保留 NUL', async () => {
  await writeFile(join(work, 'binary.txt'), 'abc\0tail\n');
  const args = ['--json', '--regexp=abc', '--', 'binary.txt'];
  const binary = await direct(args);
  assert.equal(binary.exitCode, 2); assert.match(binary.stderr, /默认二进制/); assert.equal(binary.stdout, '');
  assert.deepEqual(binary.reads, ['binary.txt']);
  const text = await direct(['--text', ...args]);
  assert.equal(text.exitCode, 0, text.stderr); assert.deepEqual(text.reads, ['binary.txt']);
  assert.equal(matches(text.stdout)[0].lines.text, 'abc\0tail\n');
});

test('目录选择的二进制仍跳过，普通文件各读取一次', async () => {
  await mkdir(join(work, 'directory'));
  await writeFile(join(work, 'directory/a.txt'), 'abc\n'); await writeFile(join(work, 'directory/b.txt'), 'abc\0\n');
  const result = await direct(['--json', '--regexp=abc', '--', 'directory']);
  assert.equal(result.exitCode, 0, result.stderr);
  assert.deepEqual(result.reads.sort(), ['directory/a.txt', 'directory/b.txt']);
  assert.deepEqual(matches(result.stdout).map(item => item.path.text), ['directory/a.txt']);
});

test('非零 byteOffset 的 Uint8Array 保留 UTF-8、BOM、CRLF 与字节坐标', async () => {
  await writeFile(join(work, 'view.txt'), '\uFEFF中\uFEFFé\r\n😀\uFEFFé');
  const result = await direct(['--json', '--regexp=\uFEFFé', '--', 'view.txt'], { paddedView: true });
  assert.equal(result.exitCode, 0, result.stderr); assert.deepEqual(result.reads, ['view.txt']);
  assert.deepEqual(matches(result.stdout), [
    { path: { text: 'view.txt' }, lines: { text: '中\uFEFFé\r\n' }, line_number: 1, absolute_offset: 0, submatches: [{ match: { text: '\uFEFFé' }, start: 3, end: 8 }] },
    { path: { text: 'view.txt' }, lines: { text: '😀\uFEFFé' }, line_number: 2, absolute_offset: 10, submatches: [{ match: { text: '\uFEFFé' }, start: 4, end: 9 }] },
  ]);
});

test('非法 UTF-8 保持 exit 2，不能被替换字符静默搜索', async () => {
  for (const [index, bytes] of [[0x80], [0xc0, 0xaf], [0xed, 0xa0, 0x80], [0xf4, 0x90, 0x80, 0x80]].entries()) {
    const path = `invalid-${index}.txt`; await writeFile(join(work, path), Buffer.from(bytes));
    const result = await direct(['--json', '--regexp=.', '--', path]);
    assert.equal(result.exitCode, 2); assert.match(result.stderr, /非 UTF-8/); assert.equal(result.stdout, '');
    assert.deepEqual(result.reads, [path]);
  }
});

test('48 MiB 单行同一反例返回 exit 2，随后 worker 任务仍可正常运行', async () => {
  const path = join(work, 'huge.txt');
  const input = Buffer.alloc(48 * 1024 * 1024, 0x61);
  assert.equal(createHash('sha256').update(input).digest('hex'), 'fcaf3b489c7a30d4914c93ef4cb4cb7e5e59acd52a68285effc8ab9f1d793d92');
  await writeFile(path, input);
  try {
    const result = await worker(['--json', '--regexp=z', '--', 'huge.txt']);
    assert.equal(result.exitCode, 2); assert.equal(result.stdout, '');
    assert.match(result.stderr, /4194304.*50331648/);
    const next = await worker(['--json', '--regexp=abc', '--', 'one.txt']);
    assert.equal(next.exitCode, 0, next.stderr);
  } finally { await rm(path, { force: true }); }
});

test('恰好 4 MiB 的命中行完整返回，输出预算仍为 64 MiB', async () => {
  const text = 'a'.repeat(limit); await writeFile(join(work, 'at-limit.txt'), text);
  const result = await worker(['--json', '--regexp=^a', '--', 'at-limit.txt']);
  assert.equal(result.exitCode, 0, result.stderr);
  const [item] = matches(result.stdout);
  assert.equal(item.lines.text, text); assert.equal(item.absolute_offset, 0);
  assert.deepEqual(item.submatches, [{ match: { text: 'a' }, start: 0, end: 1 }]);
});

test('超过预算一字节的未命中行也是 exit 2，不能伪装 noMatches', async () => {
  await writeFile(join(work, 'over-limit.txt'), 'a'.repeat(limit + 1));
  const result = await worker(['--json', '--regexp=z', '--', 'over-limit.txt']);
  assert.equal(result.exitCode, 2); assert.equal(result.stdout, ''); assert.match(result.stderr, /4194305/);
});

test('行预算排除 LF 与文件首 BOM，包含 CR；后续超长行不输出半份结果', async () => {
  await writeFile(join(work, 'crlf.txt'), '\uFEFF' + 'a'.repeat(limit - 1) + '\r\n');
  const accepted = await worker(['--json', '--regexp=^a', '--', 'crlf.txt']);
  assert.equal(accepted.exitCode, 0, accepted.stderr);
  assert.equal(Buffer.byteLength(matches(accepted.stdout)[0].lines.text), limit + 1);
  await writeFile(join(work, 'crlf.txt'), '\uFEFFabc\n' + 'a'.repeat(limit) + '\r\n');
  const rejected = await worker(['--json', '--regexp=a', '--', 'crlf.txt']);
  assert.equal(rejected.exitCode, 2); assert.equal(rejected.stdout, '');
  assert.match(rejected.stderr, /第 2 行为 4194305 字节/);
});

test('字节预算不按 Unicode 字符数计量', async () => {
  const text = '中'.repeat(Math.floor(limit / 3)) + 'a';
  assert.equal(Buffer.byteLength(text), limit);
  await writeFile(join(work, 'unicode-limit.txt'), text);
  const result = await worker(['--json', '--regexp=^中', '--', 'unicode-limit.txt']);
  assert.equal(result.exitCode, 0, result.stderr);
  const [item] = matches(result.stdout); assert.equal(item.lines.text, text);
  assert.deepEqual(item.submatches, [{ match: { text: '中' }, start: 0, end: 3 }]);
});

test('超过 4 MiB 的整个文件仍可搜索，只限制单行而非文件或输出', async () => {
  const line = 'a'.repeat(2 * 1024 * 1024) + '\n';
  await writeFile(join(work, 'many-lines.txt'), line.repeat(3));
  const result = await worker(['--json', '--regexp=^a', '--', 'many-lines.txt']);
  assert.equal(result.exitCode, 0, result.stderr);
  assert.ok(Buffer.byteLength(result.stdout) > limit);
  const records = matches(result.stdout); assert.equal(records.length, 3);
  assert.deepEqual(records.map(item => item.absolute_offset), [0, line.length, line.length * 2]);
  assert.ok(records.every(item => item.lines.text === line));
});

test('真实 DSH 把超行预算传播为 SEARCH_FAILED', async t => {
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  await installMemorySessions(ctx, load);
  await ctx.plugin(SystemPrompt, {});
  await ctx.plugin(ToolRuntime, {});
  await ctx.plugin(nativeRegistry);
  await ctx.plugin(SessionProjectionRegistry);
  await ctx.plugin(LocalFileSystem, { cwd: work });
  await ctx.plugin(WorkingDirectoryService, { defaultDirectory: work });
  await ctx.plugin(OhSubprocessRuntime, { workspaceRoots: [work], temporaryRoot: temp });
  await ctx.plugin(search, { sampleOverCapGlobResults: false, rawOutputMaxBytes: outputLimit, graceMs: 200, stderrMaxBytes: 10000 });
  const id = 'm4-4a-large-file-session';
  const session = await createSession(ctx, id, { cwd: work });
  const agent = { id, ctx, session, inject() {} };
  const signal = new AbortController().signal;
  const args = { pattern: 'z', path: 'over-limit.txt' };
  const raw = await search.runRipgrep(ctx, { agent, signal }, 'grep', search.buildGrepCommand(args), outputLimit, 200, 10000);
  assert.equal(raw.exitCode, 2); assert.equal(raw.stdout, ''); assert.match(raw.stderr, /4194304/);
  const batch = await ctx.tools.execute({ calls: [{ id: id + '-grep', name: 'grep', arguments: JSON.stringify(args) }], agent, signal });
  const result = batch.results[0].result;
  assert.equal(result.isError, true);
  assert.equal(result.error.info.code, 'SEARCH_FAILED');
  assert.match(JSON.stringify(result), /4194304/);
  assert.equal(ctx.subprocess.backend.live.size, 0);
});

test('mixed UTF-8 search retains valid files around an unsupported file', async () => {
  const folder = 'mixed-utf8-partial';
  await mkdir(join(work, folder));
  await writeFile(join(work, folder, 'a-valid.txt'), 'needle one\n');
  await writeFile(join(work, folder, 'm-invalid.txt'), Buffer.from([0x80, 0x0a]));
  await writeFile(join(work, folder, 'z-valid.txt'), 'needle two\n');
  const args = ['--json', '--regexp=needle', '--', folder];
  const result = await worker(args);
  assert.equal(result.exitCode, 2);
  assert.match(result.stderr, /非 UTF-8/);
  assert.deepEqual(matches(result.stdout).map(row => row.path.text).sort(), [folder+'/a-valid.txt', folder+'/z-valid.txt']);
});

test('mixed UTF-8 public grep preserves results with an incomplete diagnostic', async t => {
  const loadPlugin = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
  const [{ Context }, { SystemPrompt }, { ToolRuntime }, nativeRegistry, { SessionProjectionRegistry },
    { LocalFileSystem }, { WorkingDirectoryService }, { default: OhSubprocessRuntime },
    { createSession, installMemorySessions }] = await Promise.all([
    ...['cordis', 'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-session-projection',
      'dsh-fs-local', 'dsh-working-directory'].map(loadPlugin),
    import(new URL('index.mjs', processRoot)), import('./session-fixture.mjs'),
  ]);
  const folder='mixed-public';await mkdir(join(work, folder));
  await writeFile(join(work,folder,'a-valid.txt'),'needle first\n');
  await writeFile(join(work,folder,'m-invalid.txt'),Buffer.from([0x80,0x0a]));
  await writeFile(join(work,folder,'z-valid.txt'),'needle last\n');
  const ctx=new Context();t.after(()=>ctx.fiber.dispose());
  await installMemorySessions(ctx,load);await ctx.plugin(SystemPrompt,{});await ctx.plugin(ToolRuntime,{});
  await ctx.plugin(nativeRegistry);await ctx.plugin(SessionProjectionRegistry);
  await ctx.plugin(LocalFileSystem,{cwd:work});await ctx.plugin(WorkingDirectoryService,{defaultDirectory:work});
  await ctx.plugin(OhSubprocessRuntime,{workspaceRoots:[work],temporaryRoot:temp});
  await ctx.plugin(search,{sampleOverCapGlobResults:false,rawOutputMaxBytes:outputLimit,graceMs:200,stderrMaxBytes:10000});
  const id='mixed-public',session=await createSession(ctx,id,{cwd:work});
  const agent={id,ctx,session,inject(){}};const signal=new AbortController().signal;
  const args={pattern:'needle',path:folder};
  const raw=await search.runRipgrep(ctx,{agent,signal},'grep',search.buildGrepCommand(args),outputLimit,200,10000);
  const batch=await ctx.tools.execute({calls:[{id:id+'-grep',name:'grep',arguments:JSON.stringify(args)}],agent,signal});
  const result=batch.results[0].result;
  assert.equal(raw.exitCode,2);assert.match(raw.stderr,/非 UTF-8/);
  assert.equal(search.parseGrepMatches(raw.stdout).length,2);
  assert.equal(result.isError,false);
  assert.match(result.value.incomplete,/mixed-public\/m-invalid.txt/);
  assert.deepEqual(result.value.matches.map(row=>row.path).sort(), [folder+'/a-valid.txt',folder+'/z-valid.txt']);
  assert.equal(ctx.subprocess.backend.live.size,0);
});


test('mixed explicit binary rejection keeps neighboring files and the text opt-in', async () => {
  const folder = 'mixed-binary'; await mkdir(join(work, folder));
  const paths = ['a.txt', 'binary.txt', 'z.txt'].map(name => folder + '/' + name);
  await writeFile(join(work, paths[0]), 'needle first\n');
  await writeFile(join(work, paths[1]), 'needle\0binary\n');
  await writeFile(join(work, paths[2]), 'needle last\n');
  const args = ['--json', '--regexp=needle', '--', ...paths];
  const rejected = await direct(args);
  assert.equal(rejected.exitCode, 2); assert.match(rejected.stderr, /mixed-binary\/binary.txt.*默认二进制/);
  assert.deepEqual(matches(rejected.stdout).map(row => row.path.text), [paths[0], paths[2]]);
  assert.deepEqual(rejected.reads, paths);
  const text = await direct(['--text', ...args]);
  assert.equal(text.exitCode, 0, text.stderr);
  assert.deepEqual(matches(text.stdout).map(row => row.path.text), paths);
});

test('mixed overlong file retracts its rows and budget while preserving other files', async () => {
  const folder = 'mixed-overlong'; await mkdir(join(work, folder));
  const paths = ['a.txt', 'overlong.txt', 'z.txt'].map(name => folder + '/' + name);
  await writeFile(join(work, paths[0]), 'needle first\n');
  await writeFile(join(work, paths[1]), 'needle rejected\n' + 'x'.repeat(limit + 1));
  await writeFile(join(work, paths[2]), 'needle ' + 'z'.repeat(512) + '\n');
  const args = ['--json', '--regexp=needle', '--'];
  const complete = await direct([...args, paths[0], paths[2]]);
  assert.equal(complete.exitCode, 0, complete.stderr);
  const maxOutputSize = Buffer.byteLength(complete.stdout);
  const incomplete = await direct([...args, ...paths], { maxOutputSize });
  assert.equal(incomplete.exitCode, 2);
  assert.equal(incomplete.stdout, complete.stdout, 'rejected rows must not consume the remaining output budget');
  assert.match(incomplete.stderr, /mixed-overlong\/overlong.txt.*第 2 行为 4194305 字节/);
  assert.deepEqual(incomplete.reads, paths);
  const alone = await direct([...args, paths[1]], { maxOutputSize });
  assert.equal(alone.exitCode, 2); assert.equal(alone.stdout, '', 'a rejected file contributes no partial rows');
  const globalLimit = await direct([...args, paths[0], paths[2]], { maxOutputSize: maxOutputSize - 1 });
  assert.equal(globalLimit.exitCode, 2); assert.equal(globalLimit.stdout, '');
  assert.match(globalLimit.stderr, /JSON 输出超过解释器上限/);
});

test('literal-path: JSON Worker search preserves a newline-containing filename', async () => {
  const path = 'literal\nname.txt';
  await writeFile(join(work, path), 'needle literal filename\n');
  const result = await worker(['--json', '--regexp=needle', '--', path]);
  assert.equal(result.exitCode, 0, result.stderr);
  const [match] = matches(result.stdout);
  assert.equal(match.path.text, path);
  assert.equal(match.line_number, 1);
  assert.equal(match.lines.text, 'needle literal filename\n');
});

test('literal-path: registered grep preserves the same exact filename', async t => {
  const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
  const [{ Context }, { SystemPrompt }, { ToolRuntime }, nativeRegistry, { SessionProjectionRegistry },
    { LocalFileSystem }, { WorkingDirectoryService }, { default: OhSubprocessRuntime },
    { createSession, installMemorySessions }] = await Promise.all([
    ...['cordis', 'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-session-projection',
      'dsh-fs-local', 'dsh-working-directory'].map(load),
    import(new URL('index.mjs', processRoot)), import('./session-fixture.mjs'),
  ]);
  const path = 'public\nname.txt';
  await writeFile(join(work, path), 'needle public filename\n');
  const ctx = new Context(); t.after(() => ctx.fiber.dispose());
  await installMemorySessions(ctx, load);
  await ctx.plugin(SystemPrompt, {}); await ctx.plugin(ToolRuntime, {});
  await ctx.plugin(nativeRegistry); await ctx.plugin(SessionProjectionRegistry);
  await ctx.plugin(LocalFileSystem, { cwd: work });
  await ctx.plugin(WorkingDirectoryService, { defaultDirectory: work });
  await ctx.plugin(OhSubprocessRuntime, { workspaceRoots: [work], temporaryRoot: temp });
  await ctx.plugin(search, { sampleOverCapGlobResults: false, rawOutputMaxBytes: outputLimit,
    graceMs: 200, stderrMaxBytes: 10000 });
  const id = 'rg-literal-path-public', session = await createSession(ctx, id, { cwd: work });
  const agent = { id, ctx, session, inject() {} }, signal = new AbortController().signal;
  const args = { pattern: 'needle', path };
  assert.deepEqual(search.buildGrepCommand(search.parseGrepArgs(args)), ['--json', '--regexp=needle', '--', path]);
  const batch = await ctx.tools.execute({ calls: [{ id: id + '-grep', name: 'grep', arguments: JSON.stringify(args) }], agent, signal });
  const result = batch.results[0].result;
  assert.equal(result.isError, false, JSON.stringify(result));
  assert.deepEqual(result.value.matches, [{ path, lineNumber: 1, line: 'needle public filename' }]);
  assert.equal(ctx.subprocess.backend.live.size, 0);
});

test('literal-path: a leading dash and newline stay in one literal JSON path', async () => {
  const path = '-literal\nname.txt';
  await writeFile(join(work, path), 'needle leading dash\n');
  const result = await worker(['--json', '--regexp=needle', '--', path]);
  assert.equal(result.exitCode, 0, result.stderr);
  assert.deepEqual(matches(result.stdout).map(match => match.path.text), [path]);
});

test('literal-path: delegated text search keeps its newline-path refusal', async () => {
  const path = 'text\nname.txt';
  await writeFile(join(work, path), 'needle text search\n');
  const result = await worker(['--regexp=needle', '--', path]);
  assert.equal(result.exitCode, 2);
  assert.equal(result.stdout, '');
  assert.match(result.stderr, /含换行符的搜索路径/);
});

test('JSON input roots retain readable files around missing and denied paths in rg and bash', async () => {
  const folder = 'input-roots'; await mkdir(join(work, folder));
  await writeFile(join(work, folder, 'hit.txt'), 'needle ordinary\n');
  const denied = join(root, 'input-denied.txt'); await writeFile(denied, 'needle SECRET\n');
  const rg = paths => ['rg', '--json', '--regexp=needle', '--', ...paths];
  for (const argv of [
    rg([folder, 'input-missing']), rg(['input-missing', folder]),
    rg([folder + '/hit.txt', 'input-missing']), rg([folder, denied]), rg([denied, folder]),
    ['bash', '-c', 'rg --json --regexp=needle -- input-roots input-missing'],
  ]) {
    const signal = new AbortController().signal;
    const command = runtime.prepare(argv, { mode: 'read-only', workspaceRoot: work }, signal);
    const handle = runtime.spawn({ argv: command, cwd: work, signal, graceMs: 100,
      stdio: { stdin: 'ignore', stdout: { maxBytes: outputLimit }, stderr: { maxBytes: 65536 } } });
    const timer = setTimeout(() => handle.terminate(), 10000);
    const outcome = await handle.done.finally(() => clearTimeout(timer));
    const stdout = handle.collected.stdout.readFrom(0).text, stderr = handle.collected.stderr.readFrom(0).text;
    assert.equal(outcome.signal, null); assert.equal(outcome.exitCode, 2, stderr);
    assert.match(stderr, /ENOENT|EACCES/);
    assert.deepEqual(matches(stdout).map(row => row.path.text), [folder + '/hit.txt']);
    assert.doesNotMatch(stdout, /SECRET/); assert.equal(runtime.live.size, 0);
  }
});

test('JSON input roots keep all invalid inputs failed without searching the current directory', async () => {
  await writeFile(join(work, 'input-cwd-sentinel.txt'), 'needle must not be searched\n');
  await mkdir(join(work, 'input-empty'));
  const denied = join(root, 'input-only-denied.txt'); await writeFile(denied, 'needle denied\n');
  for (const paths of [['input-missing'], ['input-missing', 'input-other-missing'], [denied], ['input-empty', 'input-missing']]) {
    const result = await worker(['--json', '--regexp=needle', '--', ...paths]);
    assert.equal(result.exitCode, 2); assert.equal(result.stdout, '');
    assert.match(result.stderr, /ENOENT|EACCES/);
    if (paths.includes('input-other-missing')) assert.match(result.stderr, /input-other-missing/);
  }
});

test('JSON input roots do not soften an unknown stat failure', async () => {
  const file = 'input-unknown-valid.txt'; await writeFile(join(work, file), 'needle ordinary\n');
  // Only this unexpected failure is injected; all other operations use the real restricted FS.
  const fs = new Proxy(filesystem.fs, { get(target, key) {
    if (key !== 'stat') return target[key];
    return async path => {
      if (path === join(work, 'input-unknown')) throw Object.assign(new Error('injected stat failure'), { code: 'ERR_TEST_STAT' });
      return target.stat(path);
    };
  } });
  const result = await executeRg(['--json', '--regexp=needle', '--', file, 'input-unknown'], {
    fs, cwd: work, limits: { maxArrayElements: 1000000, maxOutputSize: outputLimit, maxGlobOperations: 1000000 },
    origCommand: () => { throw new Error('unexpected origCommand'); },
  });
  assert.equal(result.exitCode, 2); assert.equal(result.stdout, ''); assert.match(result.stderr, /injected stat failure/);
});

test('JSON input roots preserve fatal output and match-count budgets', async () => {
  const paths = ['input-budget-one.txt', 'input-budget-two.txt'];
  await writeFile(join(work, paths[0]), 'needle\n'); await writeFile(join(work, paths[1]), 'needle needle\n');
  const args = ['--json', '--regexp=needle', '--', ...paths];
  const run = limits => executeRg(args, { fs: filesystem.fs, cwd: work,
    limits: { maxArrayElements: 1000000, maxOutputSize: outputLimit, maxGlobOperations: 1000000, ...limits },
    origCommand: () => { throw new Error('unexpected origCommand'); },
  });
  const complete = await run({}); assert.equal(complete.exitCode, 0, complete.stderr);
  const firstRecordBytes = Buffer.byteLength(complete.stdout.split('\n')[0]) + 1;
  for (const [limits, diagnostic] of [[{ maxOutputSize: firstRecordBytes }, /JSON 输出超过/], [{ maxArrayElements: 1 }, /单行匹配数超过/]]) {
    const result = await run(limits);
    assert.equal(result.exitCode, 2); assert.equal(result.stdout, ''); assert.match(result.stderr, diagnostic);
  }
});

test('JSON line mode rejects LF atoms while preserving literal escapes and classes', async () => {
  const path = 'line-pattern.txt';
  await writeFile(join(work, path), 'needle first\nneedle\\n\nneedle\n');
  for (const [pattern, extra] of [
    [String.raw`needle\n`, []], ['needle\n', []], [String.raw`needle\x0A`, []],
    [String.raw`[\n]`, []], ['needle\n', ['-F']],
  ]) {
    const result = await direct(['--json', ...extra, `--regexp=${pattern}`, '--', path]);
    assert.equal(result.exitCode, 2, pattern);
    assert.equal(result.stdout, '');
    assert.match(result.stderr, /literal "\\n" is not allowed/);
    assert.deepEqual(result.reads, []);
  }
  for (const [pattern, extra, count] of [
    [String.raw`needle\\n`, [], 1], [String.raw`needle\n`, ['-F'], 1],
    [String.raw`needle\s`, [], 1], [String.raw`needle[\n ]`, [], 1],
    [String.raw`\n{0}`, [], 3], [String.raw`a|\n`, [], 0],
  ]) {
    const result = await direct(['--json', ...extra, `--regexp=${pattern}`, '--', path]);
    assert.equal(result.exitCode, count ? 0 : 1, pattern);
    assert.equal(result.stderr, '');
    assert.equal(matches(result.stdout).length, count, pattern);
  }
});

test('public grep rejects a line-mode LF pattern instead of reporting no matches', async t => {
  const loadPlugin = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
  const [{ Context }, { SystemPrompt }, { ToolRuntime }, nativeRegistry, { SessionProjectionRegistry },
    { LocalFileSystem }, { WorkingDirectoryService }, { default: OhSubprocessRuntime },
    { createSession, installMemorySessions }] = await Promise.all([
    ...['cordis', 'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-session-projection',
      'dsh-fs-local', 'dsh-working-directory'].map(loadPlugin),
    import(new URL('index.mjs', processRoot)), import('./session-fixture.mjs'),
  ]);
  const path = 'public-line-pattern.txt'; await writeFile(join(work, path), 'needle first\nneedle second\n');
  const ctx = new Context(); t.after(() => ctx.fiber.dispose());
  await installMemorySessions(ctx, loadPlugin); await ctx.plugin(SystemPrompt, {}); await ctx.plugin(ToolRuntime, {});
  await ctx.plugin(nativeRegistry); await ctx.plugin(SessionProjectionRegistry);
  await ctx.plugin(LocalFileSystem, { cwd: work }); await ctx.plugin(WorkingDirectoryService, { defaultDirectory: work });
  await ctx.plugin(OhSubprocessRuntime, { workspaceRoots: [work], temporaryRoot: temp });
  await ctx.plugin(search, { sampleOverCapGlobResults: false, rawOutputMaxBytes: outputLimit, graceMs: 200, stderrMaxBytes: 10000 });
  const id = 'public-line-pattern', session = await createSession(ctx, id, { cwd: work });
  const agent = { id, ctx, session, inject() {} }, signal = new AbortController().signal;
  const execute = async (pattern, callId) => (await ctx.tools.execute({
    calls: [{ id: callId, name: 'grep', arguments: JSON.stringify({ pattern, path }) }], agent, signal,
  })).results[0].result;
  const rejected = await execute(String.raw`needle\n`, 'line-pattern-rejected');
  assert.equal(rejected.isError, true);
  assert.equal(rejected.error.info.code, 'SEARCH_FAILED');
  assert.match(rejected.error.message, /literal "\\n" is not allowed/);
  const accepted = await execute('needle', 'line-pattern-accepted');
  assert.equal(accepted.isError, false); assert.equal(accepted.value.matches.length, 2);
  assert.equal(ctx.subprocess.backend.live.size, 0);
});


test('glob syntax diagnostics retain the engine classification marker', async () => {
  for (const glob of ['x}', 'x\\', '[', '{x', '[z-a]']) {
    const result = await direct(['--json', '--regexp=needle', `--glob=${glob}`, '--', 'glob-syntax.txt']);
    assert.equal(result.exitCode, 2, glob);
    assert.equal(result.stdout, '', glob);
    assert.match(result.stderr, /error parsing glob/i, glob);
    assert.deepEqual(result.reads, [], 'invalid globs fail before content is read');
  }
});

test('public glob and grep preserve invalid-pattern errors and ordinary results', async t => {
  const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
  const [{ Context }, { SystemPrompt }, { ToolRuntime }, nativeRegistry, { SessionProjectionRegistry },
    { LocalFileSystem }, { WorkingDirectoryService }, { default: OhSubprocessRuntime }, sessions] = await Promise.all([
    load('cordis'), load('dsh-system-prompt'), load('dsh-tools'), load('dsh-tool-registry-native'),
    load('dsh-session-projection'), load('dsh-fs-local'), load('dsh-working-directory'),
    import(new URL('index.mjs', processRoot)), import('./session-fixture.mjs'),
  ]);
  const ctx = new Context(); t.after(() => ctx.fiber.dispose());
  await sessions.installMemorySessions(ctx, load);
  await ctx.plugin(SystemPrompt, {}); await ctx.plugin(ToolRuntime, {});
  await ctx.plugin(nativeRegistry); await ctx.plugin(SessionProjectionRegistry);
  await ctx.plugin(LocalFileSystem, { cwd: work });
  await ctx.plugin(WorkingDirectoryService, { defaultDirectory: work });
  await ctx.plugin(OhSubprocessRuntime, { workspaceRoots: [work], temporaryRoot: temp });
  await ctx.plugin(search, { sampleOverCapGlobResults: false, rawOutputMaxBytes: outputLimit, graceMs: 200, stderrMaxBytes: 10000 });
  await writeFile(join(work, 'glob-syntax.txt'), 'needle\n');
  const id = 'glob-syntax-public', session = await sessions.createSession(ctx, id, { cwd: work });
  const agent = { id, ctx, session, inject() {} }, signal = new AbortController().signal;
  const results = [];
  for (const [name, args] of [
    ['glob', { pattern: '[' }], ['grep', { pattern: 'needle', include: '[', path: '.' }],
    ['glob', { pattern: 'glob-syntax.txt' }], ['grep', { pattern: 'needle', include: 'glob-syntax.txt', path: '.' }],
  ]) {
    const batch = await ctx.tools.execute({ calls: [{ id: `syntax-${results.length}`, name, arguments: JSON.stringify(args) }], agent, signal });
    results.push(batch.results[0].result);
  }
  assert.equal(ctx.subprocess.backend.live.size, 0);
  assert.equal(results[2].isError, false); assert.deepEqual(results[2].value.paths, ['glob-syntax.txt']);
  assert.equal(results[3].isError, false); assert.equal(results[3].value.matches.length, 1);
  for (const result of results.slice(0, 2)) {
    assert.equal(result.isError, true);
    assert.equal(result.error.info.code, 'SEARCH_INVALID_PATTERN');
  }
});

test('character-class sets are explicit errors while class literals retain their grammar', async () => {
  const path = 'class-set-syntax.txt';
  await writeFile(join(work, path), 'aeiou\nxyz\n');
  for (const pattern of ['[a-z&&[^aeiou]]', '[a-z&&xyz]', '[a-z~~xyz]', '[!--x]', '[[a-z]0-9]']) {
    const result = await direct(['--json', '--regexp=' + pattern, '--', path]);
    assert.equal(result.exitCode, 2, pattern);
    assert.equal(result.stdout, '');
    assert.match(result.stderr, /regex parse error:.*unsupported character class set syntax/);
  }
  // Operators are recognized between class items, not in escapes or range endpoints.
  for (const [pattern, text, expected] of [
    ['[a&b]', 'a&b', ['a', '&', 'b']],
    [String.raw`[a\&\&b]`, 'a&b', ['a', '&', 'b']],
    ['x&&y', 'x&&y', ['x&&y']],
    [String.raw`[\[]`, '[', ['[']],
    ['[[:alpha:]]', 'ab1', ['a', 'b']],
    ['[--a]', '-0a', ['-', 'a']],
    ['[0-[]', '0A[', ['0', 'A', '[']],
    ['[!-&&]', '!&', ['!', '&']],
  ]) {
    await writeFile(join(work, path), text + '\n');
    const result = await direct(['--json', '--regexp=' + pattern, '--', path]);
    assert.equal(result.exitCode, 0, result.stderr);
    assert.deepEqual(matches(result.stdout).flatMap(row => row.submatches.map(match => match.match.text)), expected, pattern);
  }
  const literal = '[a-z&&[^aeiou]]';
  await writeFile(join(work, path), literal + '\n');
  const fixed = await direct(['--json', '-F', '--regexp=' + literal, '--', path]);
  assert.equal(fixed.exitCode, 0, fixed.stderr);
  assert.deepEqual(matches(fixed.stdout)[0].submatches.map(match => match.match.text), [literal]);
});

test('character-class sets reach public grep as SEARCH_INVALID_PATTERN', async t => {
  const path = 'class-set-public.txt'; await writeFile(join(work, path), 'aeiou\nxyz\n');
  const ctx = new Context(); t.after(() => ctx.fiber.dispose());
  await installMemorySessions(ctx, load);
  await ctx.plugin(SystemPrompt, {}); await ctx.plugin(ToolRuntime, {});
  await ctx.plugin(nativeRegistry); await ctx.plugin(SessionProjectionRegistry);
  await ctx.plugin(LocalFileSystem, { cwd: work });
  await ctx.plugin(WorkingDirectoryService, { defaultDirectory: work });
  await ctx.plugin(OhSubprocessRuntime, { workspaceRoots: [work], temporaryRoot: temp });
  await ctx.plugin(search, { sampleOverCapGlobResults: false, rawOutputMaxBytes: outputLimit, graceMs: 200, stderrMaxBytes: 10000 });
  const id = 'class-set-public', session = await createSession(ctx, id, { cwd: work });
  const agent = { id, ctx, session, inject() {} }, signal = new AbortController().signal;
  const invoke = async pattern => (await ctx.tools.execute({ calls: [{ id: id + '-grep', name: 'grep',
    arguments: JSON.stringify({ pattern, path }) }], agent, signal })).results[0].result;
  const rejected = await invoke('[a-z&&[^aeiou]]');
  assert.equal(rejected.isError, true);
  assert.equal(rejected.error.info.code, 'SEARCH_INVALID_PATTERN');
  const control = await invoke('[a-z]');
  assert.equal(control.isError, false); assert.equal(control.value.matches.length, 2);
  assert.equal(ctx.subprocess.backend.live.size, 0);
});

test('directional word boundaries are explicit errors without changing literal or counted forms', async () => {
  const path='directional-boundary.txt'; await writeFile(join(work,path),'cat scatter\n');
  for (const pattern of [String.raw`\b{start}cat`, String.raw`cat\b{end}`,
    String.raw`\b{start-half}cat`, String.raw`cat\b{end-half}`, String.raw`\<cat`, String.raw`cat\>`]) {
    const result=await direct(['--json','--regexp='+pattern,'--',path]);
    assert.equal(result.exitCode,2,pattern); assert.equal(result.stdout,'');
    assert.match(result.stderr,/regex parse error:.*unsupported directional word boundary/);
  }
  // Rust assertions are not valid class items; raw/hex angle brackets remain literal.
  for (const pattern of [String.raw`[\b]`,String.raw`[\<]`,String.raw`[\>]`]) {
    const result=await direct(['--json','--regexp='+pattern,'--',path]);
    assert.equal(result.exitCode,2); assert.equal(result.stdout,''); assert.match(result.stderr,/regex parse error/);
  }
  for (const [pattern,text,expected] of [
    [String.raw`\b{2}cat\b`,'cat scatter',['cat']],
    [String.raw`\b\{start\}`,'x{start}',['{start}']],
    [String.raw`\\b\{start\}`,String.raw`\b{start}`,[String.raw`\b{start}`]],
    ['<cat>','<cat>',['<cat>']],
    [String.raw`[\x3c\x3e]`,'<>',['<','>']],
  ]) {
    await writeFile(join(work,path),text+'\n');
    const result=await direct(['--json','--regexp='+pattern,'--',path]);
    assert.equal(result.exitCode,0,result.stderr);
    assert.deepEqual(matches(result.stdout).flatMap(row=>row.submatches.map(match=>match.match.text)),expected,pattern);
  }
  const literal=String.raw`\b{start}cat\>`;await writeFile(join(work,path),literal+'\n');
  const fixed=await direct(['--json','-F','--regexp='+literal,'--',path]);
  assert.equal(fixed.exitCode,0,fixed.stderr);
  assert.deepEqual(matches(fixed.stdout)[0].submatches.map(match=>match.match.text),[literal]);
});

test('directional word boundaries reach public grep as SEARCH_INVALID_PATTERN', async t => {
  const path='directional-boundary-public.txt';await writeFile(join(work,path),'cat scatter\n');
  const ctx=new Context();t.after(()=>ctx.fiber.dispose());
  await installMemorySessions(ctx,load);await ctx.plugin(SystemPrompt,{});await ctx.plugin(ToolRuntime,{});
  await ctx.plugin(nativeRegistry);await ctx.plugin(SessionProjectionRegistry);
  await ctx.plugin(LocalFileSystem,{cwd:work});await ctx.plugin(WorkingDirectoryService,{defaultDirectory:work});
  await ctx.plugin(OhSubprocessRuntime,{workspaceRoots:[work],temporaryRoot:temp});
  await ctx.plugin(search,{sampleOverCapGlobResults:false,rawOutputMaxBytes:outputLimit,graceMs:200,stderrMaxBytes:10000});
  const id='directional-boundary-public',session=await createSession(ctx,id,{cwd:work});
  const agent={id,ctx,session,inject(){}},signal=new AbortController().signal;
  const invoke=async pattern=>(await ctx.tools.execute({calls:[{id:id+'-grep',name:'grep',arguments:JSON.stringify({pattern,path})}],agent,signal})).results[0].result;
  const rejected=await invoke(String.raw`\b{start}cat\b{end}`);
  assert.equal(rejected.isError,true);assert.equal(rejected.error.info.code,'SEARCH_INVALID_PATTERN');
  const control=await invoke(String.raw`\bcat\b`);
  assert.equal(control.isError,false);assert.equal(control.value.matches.length,1);
  assert.equal(ctx.subprocess.backend.live.size,0);
});
