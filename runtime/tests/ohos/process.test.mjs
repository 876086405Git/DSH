import { symlinkFixture } from './host-link-fixture.mjs';
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { VirtualSubprocessRuntime } from '../../ohos/process/runtime.mjs';

let base, work, temp, outside, runtime;
before(async () => {
  base = await fs.mkdtemp(join(tmpdir(), 'ohos-process-test-'));
  [work, temp, outside] = ['工作区', '临时', '外部'].map(name => join(base, name));
  await Promise.all([work, temp, outside].map(path => fs.mkdir(path)));
  runtime = new VirtualSubprocessRuntime({ workspaceRoots: [work], temporaryRoot: temp });
});
after(async () => {
  await runtime?.dispose();
  await fs.rm(base, { recursive: true, force: true });
});

function spawn(argv, extra = {}) {
  return runtime.spawn({ argv, cwd: work, stdio: { stdin: 'ignore', stdout: { maxBytes: 65536 }, stderr: { maxBytes: 65536 } }, graceMs: 200, ...extra });
}
async function run(argv, extra) {
  const handle = spawn(argv, extra);
  const outcome = await handle.done;
  return { ...outcome, stdout: handle.collected.stdout.readFrom(0).text, stderr: handle.collected.stderr.readFrom(0).text, handle };
}

test('原生全局构造器和子进程入口不由虚拟后端改写', async () => {
  const cp = await import('node:child_process');
  const original = cp.spawn;
  const constructors = [Request, Response, Headers, FormData];
  await run(['bash', '-c', 'true']);
  assert.equal(cp.spawn, original);
  assert.deepEqual([Request, Response, Headers, FormData], constructors);
});

test('真实中文文件、管道、重定向、变量和退出码', async () => {
  const result = await run(['bash', '-c', 'printf "甲\\n乙\\n" > "中文 文件.txt"; cat "中文 文件.txt" | grep 乙; echo err >&2; exit 7']);
  assert.equal(result.exitCode, 7);
  assert.equal(result.stdout, '乙\n');
  assert.equal(result.stderr, 'err\n');
  assert.equal(await fs.readFile(join(work, '中文 文件.txt'), 'utf8'), '甲\n乙\n');
});

test('sh -c 的 argv 不做第二次插值，stdin 是批量字节', async () => {
  const result = await run(['sh', '-c', 'printf "%s\\n" "$1"; cat', 'zero', '$(echo UNSAFE)'], {
    stdio: { stdin: { data: '输入中文\n' }, stdout: { maxBytes: 65536 }, stderr: { maxBytes: 65536 } },
  });
  assert.equal(result.exitCode, 0);
  assert.equal(result.stdout, '$(echo UNSAFE)\n输入中文\n');
});

test('环境复用原有 scrub 规则并保留显式值与删除标记', async () => {
  const names = ['OHOS_TEST_SECRET', 'DSH_TEST_ID', 'OHOS_TEST_NORMAL'];
  const prior = Object.fromEntries(names.map(name => [name, process.env[name]]));
  process.env.OHOS_TEST_SECRET = 'ambient-sensitive';
  process.env.DSH_TEST_ID = 'ambient-identity';
  process.env.OHOS_TEST_NORMAL = 'remove-me';
  try {
    const result = await run(['bash', '-c', 'printf "%s|%s|%s|%s" "$OHOS_TEST_SECRET" "$DSH_TEST_ID" "$OHOS_TEST_NORMAL" "$EXPLICIT_TOKEN"'], { env: { OHOS_TEST_NORMAL: undefined, EXPLICIT_TOKEN: 'explicit' } });
    assert.equal(result.stdout, '|||explicit');
  } finally {
    for (const name of names) if (prior[name] === undefined) delete process.env[name]; else process.env[name] = prior[name];
  }
});

test('直接和上级越界读写均拒绝；外部文件保持原内容', async () => {
  const secret = join(outside, 'secret');
  await fs.writeFile(secret, 'outside');
  for (const command of [`cat '${secret}'`, `printf changed > '${secret}'`, "printf changed > '../外部/secret'", 'printf fake > /not-mounted']) {
    const result = await run(['bash', '-c', command]);
    assert.notEqual(result.exitCode, 0, command);
    assert.match(result.stderr, /EACCES|denied|No such file/i);
  }
  assert.equal(await fs.readFile(secret, 'utf8'), 'outside');
});

test('预植符号链接越界不能读写，内部符号链接正常', async () => {
  await symlinkFixture(outside, join(work, 'escape'));
  await fs.writeFile(join(work, 'inside'), 'inside');
  await symlinkFixture('inside', join(work, 'safe-link'));
  const internal = await run(['bash', '-c', 'cat safe-link']);
  assert.equal(internal.stdout, 'inside');
  for (const command of ['cat escape/secret', 'echo changed > escape/secret', 'mkdir escape/new-dir']) {
    const result = await run(['bash', '-c', command]);
    assert.notEqual(result.exitCode, 0, command);
  }
  assert.equal(await fs.readFile(join(outside, 'secret'), 'utf8'), 'outside');
  assert.equal(await fs.stat(join(outside, 'new-dir')).then(() => true, () => false), false);
});

test('合法临时目录可写，未挂载的 /tmp 路径拒绝', async () => {
  const result = await run(['bash', '-c', 'echo temp > "$TMPDIR/file"; cat "$TMPDIR/file"']);
  assert.equal(result.stdout, 'temp\n');
  assert.equal(await fs.readFile(join(temp, 'file'), 'utf8'), 'temp\n');
  const denied = await run(['bash', '-c', 'echo bad > /tmp/unscoped-ohos-file']);
  assert.notEqual(denied.exitCode, 0);
});

test('已abort不运行，取消等待与等待退出分开', async () => {
  const signal = AbortSignal.abort();
  assert.throws(() => spawn(['bash', '-c', 'echo late > forbidden'], { signal }), /aborted before spawn/);
  for (const graceMs of [0, -1, Infinity, 2147483648]) assert.throws(() => spawn(['bash', '-c', 'true'], { graceMs }), /subprocess graceMs/);
  assert.equal(await fs.stat(join(work, 'forbidden')).then(() => true, () => false), false);
  const handle = spawn(['bash', '-c', 'sleep 30; echo late > forbidden']);
  assert.equal(await handle.waitForExit(AbortSignal.abort()), false);
  handle.terminate();
  assert.equal(await handle.waitForExit(), true);
  assert.equal((await handle.done).signal, 'SIGTERM');
});

test('运行中的worker在取消后退出，之后无排队写入', async () => {
  const controller = new AbortController();
  const handle = spawn(['bash', '-c', 'echo ready > ready; sleep 30; echo late > late'], { signal: controller.signal });
  const deadline = Date.now() + 5000;
  while (!await fs.stat(join(work, 'ready')).then(() => true, () => false)) {
    assert.ok(Date.now() < deadline, 'worker did not reach ready point');
    await new Promise(resolve => setTimeout(resolve, 20));
  }
  controller.abort();
  assert.equal((await handle.done).signal, 'SIGTERM');
  assert.equal(await handle.waitForExit(), true);
  await new Promise(resolve => setTimeout(resolve, 80));
  assert.equal(await fs.stat(join(work, 'late')).then(() => true, () => false), false);
});

test('原 OutputCollector 保留尾部、完整spill及独立偏移读取', async () => {
  const handle = spawn(['bash', '-c', 'printf 0123456789ABCDEFGHIJ'], {
    stdio: { stdin: 'ignore', stdout: { maxBytes: 8, spill: { maxBytes: 100 } }, stderr: { maxBytes: 8 } },
  });
  await handle.done;
  const first = handle.collected.stdout.readFrom(0);
  assert.equal(first.text, 'CDEFGHIJ');
  assert.equal(first.lossy, true);
  assert.equal(first.nextOffset, 20);
  assert.equal(await fs.readFile(first.spillPath, 'utf8'), '0123456789ABCDEFGHIJ');
  assert.deepEqual(handle.collected.stdout.readFrom(0), first);
  assert.equal(handle.collected.stdout.readFrom(17).text, 'HIJ');
});

test('超过spill cap不宣传不完整文件', async () => {
  const result = await run(['bash', '-c', 'printf 01234567890123456789'], {
    stdio: { stdin: 'ignore', stdout: { maxBytes: 4, spill: { maxBytes: 10 } }, stderr: { maxBytes: 8 } },
  });
  const read = result.handle.collected.stdout.readFrom(0);
  assert.equal(read.text, '6789');
  assert.equal(read.lossy, true);
  assert.equal(read.spillPath, undefined);
});

test('原始输出pipe延后消费时仍完整交付大于高水位的stdout与stderr', async () => {
  const out = '中'.repeat(200000), err = 'e'.repeat(200000);
  await fs.writeFile(join(work, 'large-out'), out);
  await fs.writeFile(join(work, 'large-err'), err);
  const handle = spawn(['bash', '-c', 'cat large-out; cat large-err >&2'], {
    stdio: { stdin: 'ignore', stdout: 'pipe', stderr: 'pipe' },
  });
  await new Promise(resolve => setTimeout(resolve, 300));
  const consume = async stream => {
    const chunks = [];
    for await (const chunk of stream) chunks.push(chunk);
    return Buffer.concat(chunks).toString('utf8');
  };
  const [stdout, stderr, outcome] = await Promise.all([consume(handle.stdout), consume(handle.stderr), handle.done]);
  assert.equal(outcome.exitCode, 0);
  assert.equal(stdout, out);
  assert.equal(stderr, err);
});

test('伪造绝对可执行文件路径不会按basename执行', async () => {
  for (const command of ['/unapproved/bash', './rg']) {
    const result = await run([command, '-c', 'echo wrong > alias-bypass']);
    assert.equal(result.exitCode, 127);
  }
  assert.equal(await fs.stat(join(work, 'alias-bypass')).then(() => true, () => false), false);
});

test('未知命令返回127与中文替代路径；不加载Python/SQLite/WASM', async () => {
  for (const command of ['apt-get', 'python', 'sqlite3']) {
    const direct = await run([command, '--help']);
    assert.equal(direct.exitCode, 127);
    assert.match(direct.stderr, /这个命令在鸿蒙本机不可用，可以连接电脑执行/);
    const shell = await run(['bash', '-c', `${command} --help`]);
    assert.equal(shell.exitCode, 127);
  }
  assert.ok(!runtime.capabilities.commands.includes('sqlite3'));
});

test('交互stdin/control显式拒绝，不假装是可用协议通道', async () => {
  for (const changes of [{ stdin: 'pipe' }, { control: 'pipe' }]) {
    const handle = spawn(['bash', '-c', 'cat'], { stdio: { stdin: 'ignore', stdout: 'pipe', stderr: 'pipe', ...changes } });
    await assert.rejects(handle.done, { code: 'ERR_OHOS_STREAM_UNAVAILABLE' });
    assert.equal(await handle.waitForExit(), true);
  }
});

test('DSH grep固定argv得到大小写敏感的NDJSON', async () => {
  await fs.writeFile(join(work, 'case.txt'), 'ABC\nabc\n中文abc\n');
  const result = await run(['rg', '--no-config', '--json', '--regexp=abc', '--', 'case.txt']);
  assert.equal(result.exitCode, 0, result.stderr);
  const matches = result.stdout.trim().split('\n').map(JSON.parse).filter(record => record.type === 'match');
  assert.deepEqual(matches.map(record => [record.data.path.text, record.data.line_number, record.data.lines.text]), [
    ['case.txt', 2, 'abc\n'], ['case.txt', 3, '中文abc\n'],
  ]);
  assert.equal((await run(['rg', '--no-config', '--json', '--regexp=not-found'])).exitCode, 1);
  const invalid = await run(['rg', '--no-config', '--json', '--regexp=[']);
  assert.equal(invalid.exitCode, 2);
  assert.match(invalid.stderr, /regex parse error/);
});

test('rg的中文JSON使用UTF-8字节偏移并保留末行无LF', async () => {
  await fs.writeFile(join(work, 'json-offset.txt'), '第一行\n中文abc\r\n中文abc');
  const result = await run(['rg', '--no-config', '--json', '--regexp=abc', '--', 'json-offset.txt']);
  assert.equal(result.exitCode, 0, result.stderr);
  const records = result.stdout.trim().split('\n').map(JSON.parse);
  assert.deepEqual(records.map(({ data }) => [data.line_number, data.absolute_offset, data.lines.text, data.submatches[0].start, data.submatches[0].end]), [
    [2, 10, '中文abc\r\n', 6, 9], [3, 21, '中文abc', 6, 9],
  ]);
});

test('rg开头单一内联大小写标志不被默认case-sensitive吞掉', async () => {
  await fs.writeFile(join(work, 'inline-case.txt'), 'ABC\nabc\n');
  const result = await run(['rg', '--json', '--regexp=(?i)abc', '--', 'inline-case.txt']);
  assert.equal(result.exitCode, 0, result.stderr);
  assert.deepEqual(result.stdout.trim().split('\n').map(JSON.parse).map(record => record.data.line_number), [1, 2]);
});

test('rg零宽UTF-8匹配覆盖每个字节坐标、CRLF及无LF末行', async () => {
  const lines = ['😀中abc\r\n', '\n', '中abc'];
  await fs.writeFile(join(work, 'zero-byte.txt'), lines.join(''));
  for (const pattern of ['^', '$', '']) {
    const result = await run(['rg', '--json', `--regexp=${pattern}`, '--', 'zero-byte.txt']);
    assert.equal(result.exitCode, 0, result.stderr);
    const records = result.stdout.trim().split('\n').map(JSON.parse);
    assert.deepEqual(records.map(record => record.data.lines.text), lines);
    for (let index = 0; index < lines.length; index++) {
      const bytes = Buffer.byteLength(lines[index].replace(/\n$/, ''));
      const expected = pattern === '^' ? [0] : pattern === '$' ? (index === 2 ? [] : [bytes]) : Array.from({ length: bytes + (index === 2 ? 0 : 1) }, (_, index) => index);
      assert.deepEqual(records[index].data.submatches.map(match => match.start), expected);
      assert.ok(records[index].data.submatches.every(match => match.start === match.end && match.match.text === ''));
    }
  }
});

test('rg非JSON新语义和未实现的files复杂glob仍明确拒绝', async () => {
  for (const args of [
    ['--regexp=abc', '--glob=*.txt'],
    ['--regexp=\\w+', '--', 'case.txt'],
    ['--files', '--glob=**/*.txt', '--no-ignore', '--hidden'],
    ['--json', '--regexp=(?i:abc)', '--', 'case.txt'],
  ]) {
    const result = await run(['rg', ...args]);
    assert.equal(result.exitCode, 2);
    assert.match(result.stderr, /鸿蒙本机尚不支持.*可以连接电脑执行/);
    assert.equal(result.stdout, '');
  }
});

test('rg默认二进制搜索明确拒绝，显式--text仍可读NUL正文', async () => {
  await fs.writeFile(join(work, 'nul.txt'), 'abc\0tail\n');
  const args = ['--json', '--regexp=abc', '--', 'nul.txt'];
  assert.equal((await run(['rg', ...args])).exitCode, 2);
  const result = await run(['rg', '--text', ...args]);
  assert.equal(result.exitCode, 0, result.stderr);
  assert.equal(JSON.parse(result.stdout).data.lines.text, 'abc\0tail\n');
});

test('rg的--之后与选项同名的路径不改变解析模式', async () => {
  for (const path of ['--files', '-F']) {
    await fs.writeFile(join(work, path), 'abc\n');
    const result = await run(['rg', '--json', '--regexp=abc', '--', path]);
    assert.equal(result.exitCode, 0, result.stderr);
    assert.equal(JSON.parse(result.stdout).type, 'match');
    assert.equal(JSON.parse(result.stdout).data.lines.text, 'abc\n');
  }
});

test('DSH glob固定argv覆盖隐藏和忽略文件，按mtime排序，排除VCS', async () => {
  const dir = join(work, 'glob-fixture');
  await fs.mkdir(join(dir, '.git'), { recursive: true });
  await fs.writeFile(join(dir, '.git', 'secret.txt'), 'x');
  await fs.writeFile(join(dir, 'old.txt'), 'x');
  await fs.writeFile(join(dir, '.new.txt'), 'x');
  await fs.writeFile(join(dir, '.gitignore'), '*.txt\n');
  await fs.utimes(join(dir, 'old.txt'), 100, 100);
  await fs.utimes(join(dir, '.new.txt'), 200, 200);
  const result = await run(['rg', '--no-config', '--files', '--glob=*.txt', '--sort=modified', '--no-ignore', '--hidden', '--glob=!**/.git', '--glob=!**/.git/**', '--', 'glob-fixture']);
  assert.equal(result.exitCode, 0, result.stderr);
  assert.deepEqual(result.stdout.trim().split('\n'), ['glob-fixture/old.txt', 'glob-fixture/.new.txt']);
});

test('dispose取消运行与排队任务并等待全部线程退出', async () => {
  const separate = new VirtualSubprocessRuntime({ workspaceRoots: [work], temporaryRoot: temp });
  const spec = { argv: ['bash', '-c', 'sleep 30'], cwd: work, stdio: { stdin: 'ignore', stdout: { maxBytes: 8 }, stderr: { maxBytes: 8 } }, graceMs: 50 };
  const handles = [separate.spawn(spec), separate.spawn(spec)];
  await new Promise(resolve => setTimeout(resolve, 40));
  await separate.dispose();
  for (const handle of handles) {
    assert.equal(await handle.waitForExit(), true);
    assert.equal((await handle.done).signal, 'SIGTERM');
  }
  assert.equal(separate.live.size, 0);
});

test('physical rmdir removes empty directories and preserves nonempty contents', async t => {
  const directory = join(work, 'physical-removal');
  await fs.mkdir(join(directory, 'empty'), { recursive: true });
  await fs.mkdir(join(directory, 'blocked'));
  const keep = Buffer.from('KEEP\0BYTES\n');
  await fs.writeFile(join(directory, 'blocked', 'keep'), keep);
  await fs.writeFile(join(directory, 'removable.txt'), 'ordinary file\n');
  const exists = path => fs.lstat(path).then(() => true, error => {
    if (error.code === 'ENOENT') return false;
    throw error;
  });
  const state = async () => ({
    directoryExists: await exists(directory),
    emptyExists: await exists(join(directory, 'empty')),
    blockedExists: await exists(join(directory, 'blocked')),
    keep: await fs.readFile(join(directory, 'blocked', 'keep')).then(
      bytes => ({ bytes: bytes.length, hex: bytes.toString('hex') }),
      error => ({ errorCode: error.code, errorMessage: error.message }),
    ),
    removableExists: await exists(join(directory, 'removable.txt')),
  });
  const beforeState = await state();
  const observations = [];
  for (const command of ['rmdir empty', 'rmdir blocked', 'rm removable.txt']) {
    const result = await run(['bash', '-c', command], { cwd: directory });
    const waitForExit = await result.handle.waitForExit();
    observations.push({
      command, exitCode: result.exitCode, signal: result.signal,
      stdout: result.stdout, stderr: result.stderr, waitForExit,
      runtimeAfterExit: { live: runtime.live.size, prepared: runtime.prepared.size },
      state: await state(),
    });
  }
  const { createFilesystem } = await import('../../ohos/process/filesystem.mjs');
  const filesystem = createFilesystem([directory], { mode: 'workspace-write' });
  filesystem.seal();
  const nonrecursive = { rejected: false, closed: false };
  try {
    await filesystem.fs.rm(join(directory, 'blocked'), { recursive: false, force: false });
  } catch (error) {
    nonrecursive.rejected = true;
    nonrecursive.error = { code: error.code, message: error.message };
  } finally {
    filesystem.close();
    nonrecursive.closed = true;
  }
  nonrecursive.state = await state();
  t.diagnostic(JSON.stringify({ fixtureRoot: base, directory, beforeState, observations, nonrecursive }));
  for (const row of observations) {
    assert.equal(row.waitForExit, true, row.command);
    assert.deepEqual(row.runtimeAfterExit, { live: 0, prepared: 0 }, row.command);
    assert.equal(row.signal, null, row.command);
    assert.equal(row.state.directoryExists, true, row.command);
    assert.equal(row.state.blockedExists, true, row.command);
    assert.deepEqual(row.state.keep, { bytes: keep.length, hex: keep.toString('hex') }, row.command);
  }
  assert.equal(nonrecursive.rejected, true, 'nonrecursive removal must reject a nonempty directory');
  assert.equal(nonrecursive.closed, true);
  assert.equal(nonrecursive.state.directoryExists, true);
  assert.equal(nonrecursive.state.blockedExists, true);
  assert.deepEqual(nonrecursive.state.keep, { bytes: keep.length, hex: keep.toString('hex') });
  const [empty, blocked, file] = observations;
  assert.equal(empty.exitCode, 0, empty.stderr);
  assert.equal(empty.stdout, '');
  assert.equal(empty.stderr, '');
  assert.equal(empty.state.emptyExists, false);
  assert.equal(blocked.exitCode, 1);
  assert.equal(blocked.stdout, '');
  assert.match(blocked.stderr, /Directory not empty/);
  assert.equal(blocked.state.emptyExists, false);
  assert.equal(blocked.state.removableExists, true);
  assert.equal(file.exitCode, 0, file.stderr);
  assert.equal(file.stdout, '');
  assert.equal(file.stderr, '');
  assert.equal(file.state.emptyExists, false);
  assert.equal(file.state.removableExists, false);
});

test('gzip list preserves Unicode filenames while binary output stays exact', async t => {
  const { createHash } = await import('node:crypto');
  const directory = join(work, 'gzip-list');
  await fs.mkdir(directory);
  const payload = Buffer.concat([
    Buffer.from([0, 1, 127, 128, 255]),
    Buffer.from('中文🙂\n'),
    Buffer.from([0, 254, 65]),
  ]);
  await fs.writeFile(join(directory, 'payload.bin'), payload);
  const hash = bytes => createHash('sha256').update(bytes).digest('hex');
  const snapshot = async name => {
    try {
      const bytes = await fs.readFile(join(directory, name));
      return { exists: true, bytes: bytes.length, hex: bytes.toString('hex'), sha256: hash(bytes) };
    } catch (error) {
      return { exists: false, errorCode: error.code, errorMessage: error.message };
    }
  };
  const commands = [
    "gzip -c payload.bin > '中文🙂.gz'",
    "gzip -l '中文🙂.gz'",
    "gunzip -l '中文🙂.gz'",
    "zcat -l '中文🙂.gz'",
    "gunzip -c '中文🙂.gz' > gunzip.bin",
    "zcat '中文🙂.gz' > zcat.bin",
  ];
  const observations = [];
  for (const command of commands) {
    const result = await run(['bash', '-c', command], { cwd: directory });
    const waitForExit = await result.handle.waitForExit();
    const stdout = result.handle.collected.stdout.snapshot();
    const stderr = result.handle.collected.stderr.snapshot();
    observations.push({
      command, exitCode: result.exitCode, signal: result.signal,
      stdout: result.stdout, stderr: result.stderr,
      stdoutHex: stdout.bytes.toString('hex'), stderrHex: stderr.bytes.toString('hex'),
      stdoutTotalBytes: stdout.totalBytes, stderrTotalBytes: stderr.totalBytes,
      waitForExit, runtimeAfterExit: { live: runtime.live.size, prepared: runtime.prepared.size },
      files: {
        input: await snapshot('payload.bin'), archive: await snapshot('中文🙂.gz'),
        gunzip: await snapshot('gunzip.bin'), zcat: await snapshot('zcat.bin'),
      },
    });
  }
  t.diagnostic(JSON.stringify({
    fixtureRoot: base, directory,
    input: { bytes: payload.length, hex: payload.toString('hex'), sha256: hash(payload) },
    observations,
  }));

  // Check the binary routes before the list-text assertions.
  for (const row of observations) {
    assert.equal(row.waitForExit, true, row.command);
    assert.deepEqual(row.runtimeAfterExit, { live: 0, prepared: 0 }, row.command);
    assert.equal(row.signal, null, row.command);
    assert.equal(row.files.input.hex, payload.toString('hex'), row.command);
  }
  for (const row of [observations[0], observations[4], observations[5]]) {
    assert.equal(row.exitCode, 0, `${row.command}: ${row.stderr}`);
    assert.equal(row.stdoutHex, '', row.command);
    assert.equal(row.stderrHex, '', row.command);
  }
  assert.equal(observations[0].files.archive.exists, true, 'compression must create the archive');
  const compressed = Buffer.from(observations[0].files.archive.hex, 'hex');
  assert(compressed.length > 18);
  assert.deepEqual([...compressed.subarray(0, 3)], [0x1f, 0x8b, 8]);
  assert.equal(compressed[3] & 8, 0, 'the fixture archive must not embed an original filename');
  for (const row of observations) {
    assert.equal(row.files.archive.hex, compressed.toString('hex'), row.command);
  }
  assert.equal(observations[4].files.gunzip.hex, payload.toString('hex'));
  assert.equal(observations[5].files.gunzip.hex, payload.toString('hex'));
  assert.equal(observations[5].files.zcat.hex, payload.toString('hex'));

  const name = '中文🙂\n', nameBytes = Buffer.from(name);
  for (const row of observations.slice(1, 4)) {
    assert.equal(row.exitCode, 0, `${row.command}: ${row.stderr}`);
    assert.equal(row.stderrHex, '', row.command);
    const bytes = Buffer.from(row.stdoutHex, 'hex');
    assert.deepEqual(bytes.subarray(-nameBytes.length), nameBytes, row.command);
    assert.equal(row.stdout.endsWith(name), true, row.command);
  }
});

test('chmod X respects directories and prior symbolic clauses', async t => {
  const { createHash } = await import('node:crypto');
  const directory = join(work, 'chmod-X');
  const entries = [
    { path: 'plain.txt', mode: 0o644, kind: 'file' },
    { path: 'directory', mode: 0o644, kind: 'directory' },
    { path: 'executable.txt', mode: 0o744, kind: 'file' },
    { path: 'add.txt', mode: 0o644, kind: 'file' },
    { path: 'remove.txt', mode: 0o744, kind: 'file' },
    { path: 'tree', mode: 0o755, kind: 'directory' },
    { path: 'tree/plain.txt', mode: 0o644, kind: 'file' },
    { path: 'tree/nested', mode: 0o644, kind: 'directory' },
  ];
  const inputBytes = new Map(entries.filter(entry => entry.kind === 'file').map(entry =>
    [entry.path, Buffer.from(`MODE\0${entry.path}\n`)]));
  const snapshot = async () => {
    const result = {};
    for (const entry of entries) {
      try {
        const path = join(directory, entry.path), stat = await fs.lstat(path);
        const row = {
          mode: stat.mode, permissions: stat.mode & 0o7777,
          octal: (stat.mode & 0o7777).toString(8).padStart(4, '0'),
          kind: stat.isDirectory() ? 'directory' : stat.isFile() ? 'file' : 'other',
          size: stat.size, dev: stat.dev, ino: stat.ino, nlink: stat.nlink,
        };
        if (stat.isFile()) {
          const bytes = await fs.readFile(path);
          row.content = { bytes: bytes.length, hex: bytes.toString('hex'),
            sha256: createHash('sha256').update(bytes).digest('hex') };
        }
        result[entry.path] = row;
      } catch (error) {
        result[entry.path] = { errorCode: error.code, errorMessage: error.message };
      }
    }
    return result;
  };
  try {
    await fs.mkdir(directory);
    for (const entry of entries.filter(entry => entry.kind === 'directory')) {
      await fs.mkdir(join(directory, entry.path), { recursive: true });
    }
    for (const [path, bytes] of inputBytes) await fs.writeFile(join(directory, path), bytes);
    for (const entry of entries) await fs.chmod(join(directory, entry.path), entry.mode);
    const initial = await snapshot(), observations = [];
    for (const command of [
      'chmod a+X plain.txt',
      'chmod a+X directory',
      'chmod a+X executable.txt',
      'chmod u+x,g+X add.txt',
      'chmod a-x,a+X remove.txt',
      'chmod -R a+X tree',
    ]) {
      const result = await run(['bash', '-c', command], { cwd: directory });
      const waitForExit = await result.handle.waitForExit();
      observations.push({
        command, exitCode: result.exitCode, signal: result.signal,
        stdout: result.stdout, stderr: result.stderr, waitForExit,
        runtimeAfterExit: { live: runtime.live.size, prepared: runtime.prepared.size },
        entries: await snapshot(),
      });
    }
    t.diagnostic(JSON.stringify({ fixtureRoot: base, directory, initial, observations }));

    for (const entry of entries) {
      assert.equal(initial[entry.path].permissions, entry.mode, `fixture mode: ${entry.path}`);
      assert.equal(initial[entry.path].kind, entry.kind, `fixture kind: ${entry.path}`);
    }
    for (const row of observations) {
      assert.equal(row.exitCode, 0, `${row.command}: ${row.stderr}`);
      assert.equal(row.signal, null, row.command);
      assert.equal(row.stdout, '', row.command);
      assert.equal(row.stderr, '', row.command);
      assert.equal(row.waitForExit, true, row.command);
      assert.deepEqual(row.runtimeAfterExit, { live: 0, prepared: 0 }, row.command);
      for (const [path, bytes] of inputBytes) {
        assert.equal(row.entries[path].content?.hex, bytes.toString('hex'), `${row.command}: ${path}`);
      }
    }
    assert.equal(observations[1].entries.directory.permissions, 0o755);
    assert.equal(observations[2].entries['executable.txt'].permissions, 0o755);
    assert.equal(observations[3].entries['add.txt'].permissions, 0o754);
    assert.equal(observations[5].entries.tree.permissions, 0o755);
    assert.equal(observations[5].entries['tree/nested'].permissions, 0o755);
    assert.equal(observations[0].entries['plain.txt'].permissions, 0o644);
    assert.equal(observations[4].entries['remove.txt'].permissions, 0o644);
    assert.equal(observations[5].entries['tree/plain.txt'].permissions, 0o644);
  } finally {
    await fs.rm(directory, { recursive: true, force: true });
    const removed = await fs.lstat(directory).then(() => false, error => error.code === 'ENOENT');
    t.diagnostic(JSON.stringify({ cleanupDirectory: directory, removed }));
  }
});

test('head and tail read explicit standard input operands as bytes', async t => {
  const { createHash } = await import('node:crypto');
  const directory = join(work, 'head-tail-stdin');
  const stdinText = '\0éA🙂\0';
  const stdinBytes = Buffer.from(stdinText, 'utf8');
  const fileBytes = new Map([
    ['-', Buffer.from([0x44, 0x00, 0xff, 0x80, 0x46, 0x0a, 0xfe])],
    ['中文.bin', Buffer.from([0x43, 0x00, 0xfd, 0x81, 0x4e, 0x0a, 0xfc])],
  ]);
  const describeBytes = bytes => ({
    bytes: bytes.length, hex: bytes.toString('hex'),
    sha256: createHash('sha256').update(bytes).digest('hex'),
  });
  const snapshotFiles = async () => {
    const result = {};
    for (const name of fileBytes.keys()) {
      try {
        const path = join(directory, name), stat = await fs.lstat(path);
        const bytes = await fs.readFile(path);
        result[name] = { mode: stat.mode, size: stat.size, dev: stat.dev,
          ino: stat.ino, nlink: stat.nlink, content: describeBytes(bytes) };
      } catch (error) {
        result[name] = { errorCode: error.code, errorMessage: error.message };
      }
    }
    return result;
  };
  const headBytes = bytes => bytes.subarray(0, 2);
  const tailBytes = bytes => bytes.subarray(-3);
  const header = name => Buffer.from(`==> ${name} <==\n`, 'utf8');
  const separator = Buffer.from('\n');
  const cases = [
    { command: 'head -c 2', expected: headBytes(stdinBytes), control: true },
    { command: 'head -c 2 ./-', expected: headBytes(fileBytes.get('-')), control: true },
    { command: 'head -c 2 -', expected: headBytes(stdinBytes) },
    { command: 'head -c 2 - 中文.bin', expected: Buffer.concat([
      header('standard input'), headBytes(stdinBytes), separator,
      header('中文.bin'), headBytes(fileBytes.get('中文.bin')),
    ]) },
    { command: 'tail -c 3', expected: tailBytes(stdinBytes), control: true },
    { command: 'tail -c 3 ./-', expected: tailBytes(fileBytes.get('-')), control: true },
    { command: 'tail -c 3 -', expected: tailBytes(stdinBytes) },
    { command: 'tail -c 3 中文.bin -', expected: Buffer.concat([
      header('中文.bin'), tailBytes(fileBytes.get('中文.bin')), separator,
      header('standard input'), tailBytes(stdinBytes),
    ]) },
  ];
  try {
    await fs.mkdir(directory);
    for (const [name, bytes] of fileBytes) await fs.writeFile(join(directory, name), bytes);
    const initialFiles = await snapshotFiles(), observations = [];
    for (const entry of cases) {
      const result = await run(['bash', '-c', entry.command], {
        cwd: directory,
        stdio: { stdin: { data: stdinText }, stdout: { maxBytes: 65536 }, stderr: { maxBytes: 65536 } },
      });
      const waitForExit = await result.handle.waitForExit();
      const stdout = result.handle.collected.stdout.snapshot();
      const stderr = result.handle.collected.stderr.snapshot();
      observations.push({
        command: entry.command, exitCode: result.exitCode, signal: result.signal,
        stdout: { ...describeBytes(stdout.bytes), totalBytes: stdout.totalBytes },
        stderr: { ...describeBytes(stderr.bytes), totalBytes: stderr.totalBytes, text: result.stderr },
        waitForExit, runtimeAfterExit: { live: runtime.live.size, prepared: runtime.prepared.size },
        files: await snapshotFiles(),
      });
    }
    t.diagnostic(JSON.stringify({ fixtureRoot: base, directory,
      stdinTransport: 'string encoded as UTF-8 by the existing batch interface',
      stdin: describeBytes(stdinBytes), initialFiles, observations }));

    for (const [name, bytes] of fileBytes) {
      assert.equal(initialFiles[name].content?.hex, bytes.toString('hex'), `fixture file: ${name}`);
    }
    for (const row of observations) {
      assert.equal(row.exitCode, 0, `${row.command}: ${row.stderr.text}`);
      assert.equal(row.signal, null, row.command);
      assert.equal(row.stderr.hex, '', row.command);
      assert.equal(row.stderr.totalBytes, 0, row.command);
      assert.equal(row.stdout.totalBytes, row.stdout.bytes, row.command);
      assert.equal(row.waitForExit, true, row.command);
      assert.deepEqual(row.runtimeAfterExit, { live: 0, prepared: 0 }, row.command);
      for (const [name, bytes] of fileBytes) {
        assert.equal(row.files[name].content?.hex, bytes.toString('hex'), `${row.command}: ${name}`);
      }
    }
    for (let i = 0; i < cases.length; i++) {
      if (cases[i].control) assert.equal(observations[i].stdout.hex, cases[i].expected.toString('hex'), cases[i].command);
    }
    for (let i = 0; i < cases.length; i++) {
      if (!cases[i].control) assert.equal(observations[i].stdout.hex, cases[i].expected.toString('hex'), cases[i].command);
    }
  } finally {
    await fs.rm(directory, { recursive: true, force: true });
    const removed = await fs.lstat(directory).then(() => false, error => error.code === 'ENOENT');
    t.diagnostic(JSON.stringify({ cleanupDirectory: directory, removed }));
  }
});

test('join ignore-case preserves the original join field', async t => {
  const { createHash } = await import('node:crypto');
  const directory = join(work, 'join-ignore-case');
  const fileBytes = new Map([
    ['left', Buffer.from('ALPHA Left_左🙂\n', 'utf8')],
    ['right', Buffer.from('alpha Right_右é\n', 'utf8')],
    ['fields', Buffer.from('Left2 ALPHA 中文\n', 'utf8')],
    ['absent', Buffer.from('BETA Missing\n', 'utf8')],
  ]);
  const describeBytes = bytes => ({
    bytes: bytes.length, hex: bytes.toString('hex'),
    sha256: createHash('sha256').update(bytes).digest('hex'),
  });
  const snapshotFiles = async () => {
    const result = {};
    for (const name of fileBytes.keys()) {
      try {
        const path = join(directory, name), stat = await fs.lstat(path);
        result[name] = { mode: stat.mode, size: stat.size, dev: stat.dev,
          ino: stat.ino, nlink: stat.nlink, content: describeBytes(await fs.readFile(path)) };
      } catch (error) {
        result[name] = { errorCode: error.code, errorMessage: error.message };
      }
    }
    return result;
  };
  // Comparison may fold case; the output join field keeps its source spelling.
  const cases = [
    { command: 'join left right', expected: Buffer.from('', 'utf8'), control: true },
    { command: 'join -i right left', expected: Buffer.from('alpha Right_右é Left_左🙂\n', 'utf8'), control: true },
    { command: 'join -i left right', expected: Buffer.from('ALPHA Left_左🙂 Right_右é\n', 'utf8') },
    { command: 'join -i -1 2 -2 1 fields right', expected: Buffer.from('ALPHA Left2 中文 Right_右é\n', 'utf8') },
    { command: 'join -i -a 1 left absent', expected: Buffer.from('ALPHA Left_左🙂\n', 'utf8') },
    { command: 'join -i -a 2 absent left', expected: Buffer.from('ALPHA Left_左🙂\n', 'utf8') },
  ];
  try {
    await fs.mkdir(directory);
    for (const [name, bytes] of fileBytes) await fs.writeFile(join(directory, name), bytes);
    const initialFiles = await snapshotFiles(), observations = [];
    for (const entry of cases) {
      const result = await run(['bash', '-c', entry.command], {
        cwd: directory,
        stdio: { stdin: 'ignore', stdout: { maxBytes: 65536 }, stderr: { maxBytes: 65536 } },
      });
      const waitForExit = await result.handle.waitForExit();
      const stdout = result.handle.collected.stdout.snapshot();
      const stderr = result.handle.collected.stderr.snapshot();
      observations.push({
        command: entry.command, exitCode: result.exitCode, signal: result.signal,
        stdout: { ...describeBytes(stdout.bytes), totalBytes: stdout.totalBytes },
        stderr: { ...describeBytes(stderr.bytes), totalBytes: stderr.totalBytes, text: result.stderr },
        waitForExit, runtimeAfterExit: { live: runtime.live.size, prepared: runtime.prepared.size },
        files: await snapshotFiles(),
      });
    }
    t.diagnostic(JSON.stringify({ fixtureRoot: base, directory, stdin: 'ignore', initialFiles, observations }));

    for (const [name, bytes] of fileBytes) {
      assert.equal(initialFiles[name].content?.hex, bytes.toString('hex'), `fixture file: ${name}`);
    }
    for (const row of observations) {
      assert.equal(row.exitCode, 0, `${row.command}: ${row.stderr.text}`);
      assert.equal(row.signal, null, row.command);
      assert.equal(row.stderr.hex, '', row.command);
      assert.equal(row.stderr.totalBytes, 0, row.command);
      assert.equal(row.stdout.totalBytes, row.stdout.bytes, row.command);
      assert.equal(row.waitForExit, true, row.command);
      assert.deepEqual(row.runtimeAfterExit, { live: 0, prepared: 0 }, row.command);
      for (const [name, bytes] of fileBytes) {
        assert.equal(row.files[name].content?.hex, bytes.toString('hex'), `${row.command}: ${name}`);
      }
    }
    for (let i = 0; i < cases.length; i++) {
      if (cases[i].control) assert.equal(observations[i].stdout.hex, cases[i].expected.toString('hex'), cases[i].command);
    }
    for (let i = 0; i < cases.length; i++) {
      if (!cases[i].control) assert.equal(observations[i].stdout.hex, cases[i].expected.toString('hex'), cases[i].command);
    }
  } finally {
    await fs.rm(directory, { recursive: true, force: true });
    const removed = await fs.lstat(directory).then(() => false, error => error.code === 'ENOENT');
    t.diagnostic(JSON.stringify({ cleanupDirectory: directory, removed }));
  }
});

test('sort unique uses every selected string key', async t => {
  const { createHash } = await import('node:crypto');
  const directory = join(work, 'sort-unique-keys');
  const fileBytes = new Map([
    ['plain', Buffer.from('beta Other_异é\nalpha Same_同🙂\nalpha Same_同🙂\n', 'utf8')],
    ['multi', Buffer.from('A 1 A_左🙂\nA 2 B_右é\nA 1 Z_repeat\n', 'utf8')],
    ['big', Buffer.from('9007199254740992\n9007199254740993\n', 'utf8')],
    ['reverse-fields', Buffer.from('2 A Right_右é\n1 A Left_左🙂\n', 'utf8')],
    ['triple', Buffer.from('A 1 Y Right_右é\nA 1 X Left_左🙂\n', 'utf8')],
    ['numeric-key', Buffer.from('A 01 First_左🙂\nA 1 Second_右é\n', 'utf8')],
    ['leading', Buffer.from(' a x z\n a y z\n', 'utf8')],
  ]);
  const describeBytes = bytes => ({
    bytes: bytes.length, hex: bytes.toString('hex'),
    sha256: createHash('sha256').update(bytes).digest('hex'),
  });
  const snapshotFiles = async () => {
    const result = {};
    for (const name of fileBytes.keys()) {
      try {
        const path = join(directory, name), stat = await fs.lstat(path);
        result[name] = { mode: stat.mode, size: stat.size, dev: stat.dev,
          ino: stat.ino, nlink: stat.nlink, content: describeBytes(await fs.readFile(path)) };
      } catch (error) {
        result[name] = { errorCode: error.code, errorMessage: error.message };
      }
    }
    return result;
  };
  // Keep no-key and single-key behavior while comparing every explicit key.
  const cases = [
    { command: 'sort -u plain', expected: Buffer.from('alpha Same_同🙂\nbeta Other_异é\n', 'utf8'), control: true },
    { command: 'sort -u -k1,1 multi', expected: Buffer.from('A 1 A_左🙂\n', 'utf8'), control: true },
    { command: 'sort -n -u big', expected: Buffer.from('9007199254740992\n9007199254740993\n', 'utf8'), control: true },
    { command: 'sort -u -k1,1 -k2,2 multi', expected: Buffer.from('A 1 A_左🙂\nA 2 B_右é\n', 'utf8') },
    { command: 'sort -u -k2,2 -k1,1 reverse-fields', expected: Buffer.from('1 A Left_左🙂\n2 A Right_右é\n', 'utf8') },
    { command: 'sort -u -k1,1 -k2,2 -k3,3 triple', expected: Buffer.from('A 1 X Left_左🙂\nA 1 Y Right_右é\n', 'utf8') },
    { command: 'sort -u -k1,1 -k2,2n numeric-key', expected: Buffer.from('A 01 First_左🙂\n', 'utf8'), control: true },
    { command: 'sort -b -u -k1,1 -k3,3 leading', expected: Buffer.from(' a x z\n', 'utf8'), control: true },
  ];
  try {
    await fs.mkdir(directory);
    for (const [name, bytes] of fileBytes) await fs.writeFile(join(directory, name), bytes);
    const initialFiles = await snapshotFiles(), observations = [];
    for (const entry of cases) {
      const result = await run(['bash', '-c', entry.command], {
        cwd: directory,
        stdio: { stdin: 'ignore', stdout: { maxBytes: 65536 }, stderr: { maxBytes: 65536 } },
      });
      const waitForExit = await result.handle.waitForExit();
      const stdout = result.handle.collected.stdout.snapshot();
      const stderr = result.handle.collected.stderr.snapshot();
      observations.push({
        command: entry.command, exitCode: result.exitCode, signal: result.signal,
        stdout: { ...describeBytes(stdout.bytes), totalBytes: stdout.totalBytes },
        stderr: { ...describeBytes(stderr.bytes), totalBytes: stderr.totalBytes, text: result.stderr },
        waitForExit, runtimeAfterExit: { live: runtime.live.size, prepared: runtime.prepared.size },
        files: await snapshotFiles(),
      });
    }
    t.diagnostic(JSON.stringify({ fixtureRoot: base, directory, stdin: 'ignore', initialFiles, observations }));

    for (const [name, bytes] of fileBytes) {
      assert.equal(initialFiles[name].content?.hex, bytes.toString('hex'), `fixture file: ${name}`);
    }
    for (const row of observations) {
      assert.equal(row.exitCode, 0, `${row.command}: ${row.stderr.text}`);
      assert.equal(row.signal, null, row.command);
      assert.equal(row.stderr.hex, '', row.command);
      assert.equal(row.stderr.totalBytes, 0, row.command);
      assert.equal(row.stdout.totalBytes, row.stdout.bytes, row.command);
      assert.equal(row.waitForExit, true, row.command);
      assert.deepEqual(row.runtimeAfterExit, { live: 0, prepared: 0 }, row.command);
      for (const [name, bytes] of fileBytes) {
        assert.equal(row.files[name].content?.hex, bytes.toString('hex'), `${row.command}: ${name}`);
      }
    }
    for (let i = 0; i < cases.length; i++) {
      if (cases[i].control) assert.equal(observations[i].stdout.hex, cases[i].expected.toString('hex'), cases[i].command);
    }
    for (let i = 0; i < cases.length; i++) {
      if (!cases[i].control) assert.equal(observations[i].stdout.hex, cases[i].expected.toString('hex'), cases[i].command);
    }
  } finally {
    await fs.rm(directory, { recursive: true, force: true });
    const removed = await fs.lstat(directory).then(() => false, error => error.code === 'ENOENT');
    t.diagnostic(JSON.stringify({ cleanupDirectory: directory, removed }));
  }
});

test('sort numeric order preserves adjacent large negative integers',async t=>{
 const {createHash}=await import('node:crypto');
 const pack=bytes=>({bytes:bytes.length,hex:bytes.toString('hex'),sha256:createHash('sha256').update(bytes).digest('hex')});
 const errorInfo=error=>({name:error?.name??'Error',code:error?.code??null,message:String(error?.message??error)});
 const inputs=[{name:'large.txt',hex:'2d393030373139393235343734303939330a2d393030373139393235343734303939320a'},{name:'small.txt',hex:'320a2d310a300a2d312e350a'}];
 const queries=[
  {id:"A",command:"sort -n large.txt",expected:"-9007199254740993\n-9007199254740992\n"},
  {id:"B",command:"sort -n small.txt",expected:"-1.5\n-1\n0\n2\n"},
  {id:"C",command:"sort large.txt",expected:"-9007199254740992\n-9007199254740993\n"},
 ];
 const report={kind:'sort-numeric-precision',status:'SETUP',phase:'setup',observations:[],
  node:{version:process.version,platform:process.platform,execArgv:[...process.execArgv],webAssembly:typeof globalThis.WebAssembly},
  ledger:{status:'NOT_OBSERVED',reason:'This leaf records live and prepared counters without sampling a ledger.'}};
 let owned,primaryFailure;
 const snapshot=async()=>Promise.all(inputs.map(async input=>{
  const path=join(owned,input.name),stat=await fs.lstat(path,{bigint:true}),content=await fs.readFile(path);
  return {name:input.name,regularFile:stat.isFile(),mode:stat.mode.toString(),permissions:(stat.mode&0o7777n).toString(8),
   size:stat.size.toString(),dev:stat.dev.toString(),ino:stat.ino.toString(),nlink:stat.nlink.toString(),
   uid:stat.uid.toString(),gid:stat.gid.toString(),mtimeNs:stat.mtimeNs.toString(),ctimeNs:stat.ctimeNs.toString(),content:pack(content)};
 }));
 const collect=collector=>{
  const retained=collector.snapshot(),range=collector.readFrom(0);
  return {raw:pack(retained.bytes),totalBytes:retained.totalBytes,
   readFrom0:{text:range.text,nextOffset:range.nextOffset,lossy:range.lossy,spillPath:range.spillPath??null}};
 };
 t.after(async()=>{
  let cleanupFailure;
  try{
   if(owned){
    await fs.rm(owned,{recursive:true,force:true});
    let absent=false;
    try{await fs.lstat(owned);}catch(error){if(error?.code==='ENOENT')absent=true;else throw error;}
    assert.equal(absent,true,'owned directory removed');
    report.cleanup={owned,removed:absent,live:runtime.live.size,prepared:runtime.prepared.size};
   }else report.cleanup={owned:null,removed:null};
   if(!primaryFailure)report.status='PASS_SCOPED';
  }catch(error){cleanupFailure=error;report.cleanupError=errorInfo(error);report.status='CLEANUP_ERROR';}
  t.diagnostic(JSON.stringify(report));
  if(cleanupFailure&&!primaryFailure)throw cleanupFailure;
 });
 try{
  owned=await fs.mkdtemp(join(work,'sort-numeric-'));report.owned=owned;
  for(const input of inputs){const path=join(owned,input.name);await fs.writeFile(path,Buffer.from(input.hex,'hex'));await fs.chmod(path,0o644);}
  report.initial=await snapshot();
  report.phase='collect';report.status='COLLECTING';
  for(const query of queries){
   const argv=['bash','-c',query.command],row={id:query.id,argv,cwd:owned,expected:pack(Buffer.from(query.expected,'utf8')),
    startedUTC:new Date().toISOString(),result:null,waitForExit:null,executionError:null,stdout:null,stderr:null};
   report.observations.push(row);
   const started=performance.now();let handle;
   try{
    handle=spawn(argv,{cwd:owned,env:{LC_ALL:'C.UTF-8',LANG:'C.UTF-8'}});
    row.result=await handle.done;row.waitForExit=await handle.waitForExit();
   }catch(error){row.executionError=errorInfo(error);}
   if(handle){
    try{row.stdout=collect(handle.collected.stdout);row.stderr=collect(handle.collected.stderr);}
    catch(error){row.collectorError=errorInfo(error);}
   }
   row.finishedUTC=new Date().toISOString();row.durationMs=performance.now()-started;
   row.files=await snapshot();row.live=runtime.live.size;row.prepared=runtime.prepared.size;
  }
  report.phase='execution-guards';
  assert.equal(report.observations.length,3,'three commands collected before output assertions');
  for(const row of report.observations){
   assert.equal(row.executionError,null,`${row.id} execution completed`);assert.equal(row.collectorError,undefined,`${row.id} collectors available`);
   assert.equal(row.result.exitCode,0,`${row.id} exit`);assert.equal(row.result.signal,null,`${row.id} signal`);assert.equal(row.waitForExit,true,`${row.id} worker exit`);
   for(const channel of ['stdout','stderr']){
    const output=row[channel];assert.equal(output.raw.bytes,output.totalBytes,`${row.id} ${channel} fully retained`);
    assert.equal(output.readFrom0.nextOffset,output.totalBytes,`${row.id} ${channel} full range`);
    assert.equal(output.readFrom0.lossy,false,`${row.id} ${channel} range not lossy`);
   }
   assert.deepEqual(row.stderr.raw,pack(Buffer.alloc(0)),`${row.id} stderr`);
  }
  report.phase='controls';
  for(const id of ['B','C']){
   const row=report.observations.find(item=>item.id===id);assert.deepEqual(row.stdout.raw,row.expected,`${id} control bytes`);
  }
  report.phase='invariants';
  for(let i=0;i<inputs.length;i++){
   assert.equal(report.initial[i].regularFile,true,'ordinary fixture file');assert.equal(report.initial[i].permissions,'644','fixture mode');
   assert.deepEqual(report.initial[i].content,pack(Buffer.from(inputs[i].hex,'hex')),'exact fixture bytes');
  }
  for(const row of report.observations){
   assert.deepEqual(row.files,report.initial,`${row.id} file content and metadata unchanged`);
   assert.equal(row.live,0,`${row.id} live handles`);assert.equal(row.prepared,0,`${row.id} prepared tickets`);
  }
  report.phase='target';
  const target=report.observations[0];assert.deepEqual(target.stdout.raw,target.expected,'adjacent large negative integers retain exact numeric order');
  report.phase='complete';report.status='ASSERTIONS_PASSED';
 }catch(error){primaryFailure=error;report.status='FAILED';report.failure={phase:report.phase,...errorInfo(error)};throw error;}
});

test('tr literal sets translate Unicode codepoints and pad SET2',async t=>{
 const {createHash}=await import('node:crypto');
 const pack=bytes=>({bytes:bytes.length,hex:bytes.toString('hex'),sha256:createHash('sha256').update(bytes).digest('hex')});
 const errorInfo=error=>({name:error?.name??'Error',code:error?.code??null,message:String(error?.message??error)});
 const inputs=[{name:'input.txt',hex:'61f09f9982620a'}];
 const queries=[
  {"id":"A","command":"tr 'a🙂b' '🙂X' < input.txt","expected":"🙂XX\n"},
  {"id":"B","command":"tr 'ab' 'xy' < input.txt","expected":"x🙂y\n"},
  {"id":"C","command":"tr -d '🙂' < input.txt","expected":"ab\n"},
 ];
 const report={kind:'tr-literal-codepoints',status:'SETUP',phase:'setup',observations:[],
  node:{version:process.version,platform:process.platform,execArgv:[...process.execArgv],webAssembly:typeof globalThis.WebAssembly},
  ledger:{status:'NOT_OBSERVED',reason:'This leaf records live and prepared counters without sampling a ledger.'}};
 let owned,primaryFailure;
 const snapshot=async()=>Promise.all(inputs.map(async input=>{
  const path=join(owned,input.name),stat=await fs.lstat(path,{bigint:true}),content=await fs.readFile(path);
  return {name:input.name,regularFile:stat.isFile(),mode:stat.mode.toString(),permissions:(stat.mode&0o7777n).toString(8),
   size:stat.size.toString(),dev:stat.dev.toString(),ino:stat.ino.toString(),nlink:stat.nlink.toString(),
   uid:stat.uid.toString(),gid:stat.gid.toString(),mtimeNs:stat.mtimeNs.toString(),ctimeNs:stat.ctimeNs.toString(),content:pack(content)};
 }));
 const collect=collector=>{
  const retained=collector.snapshot(),range=collector.readFrom(0);
  return {raw:pack(retained.bytes),totalBytes:retained.totalBytes,
   readFrom0:{text:range.text,nextOffset:range.nextOffset,lossy:range.lossy,spillPath:range.spillPath??null}};
 };
 t.after(async()=>{
  let cleanupFailure;
  try{
   if(owned){
    await fs.rm(owned,{recursive:true,force:true});
    let absent=false;
    try{await fs.lstat(owned);}catch(error){if(error?.code==='ENOENT')absent=true;else throw error;}
    assert.equal(absent,true,'owned directory removed');
    report.cleanup={owned,removed:absent,live:runtime.live.size,prepared:runtime.prepared.size};
   }else report.cleanup={owned:null,removed:null};
   if(!primaryFailure)report.status='PASS_SCOPED';
  }catch(error){cleanupFailure=error;report.cleanupError=errorInfo(error);report.status='CLEANUP_ERROR';}
  t.diagnostic(JSON.stringify(report));
  if(cleanupFailure&&!primaryFailure)throw cleanupFailure;
 });
 try{
  owned=await fs.mkdtemp(join(work,'tr-codepoints-'));report.owned=owned;
  for(const input of inputs){const path=join(owned,input.name);await fs.writeFile(path,Buffer.from(input.hex,'hex'));await fs.chmod(path,0o644);}
  report.initial=await snapshot();
  report.phase='collect';report.status='COLLECTING';
  for(const query of queries){
   const argv=['bash','-c',query.command],row={id:query.id,argv,cwd:owned,expected:pack(Buffer.from(query.expected,'utf8')),
    startedUTC:new Date().toISOString(),result:null,waitForExit:null,executionError:null,stdout:null,stderr:null};
   report.observations.push(row);
   const started=performance.now();let handle;
   try{
    handle=spawn(argv,{cwd:owned});
    row.result=await handle.done;row.waitForExit=await handle.waitForExit();
   }catch(error){row.executionError=errorInfo(error);}
   if(handle){
    try{row.stdout=collect(handle.collected.stdout);row.stderr=collect(handle.collected.stderr);}
    catch(error){row.collectorError=errorInfo(error);}
   }
   row.finishedUTC=new Date().toISOString();row.durationMs=performance.now()-started;
   row.files=await snapshot();row.live=runtime.live.size;row.prepared=runtime.prepared.size;
  }
  report.phase='execution-guards';
  assert.equal(report.observations.length,3,'three commands collected before output assertions');
  for(const row of report.observations){
   assert.equal(row.executionError,null,`${row.id} execution completed`);assert.equal(row.collectorError,undefined,`${row.id} collectors available`);
   assert.equal(row.result.exitCode,0,`${row.id} exit`);assert.equal(row.result.signal,null,`${row.id} signal`);assert.equal(row.waitForExit,true,`${row.id} worker exit`);
   for(const channel of ['stdout','stderr']){
    const output=row[channel];assert.equal(output.raw.bytes,output.totalBytes,`${row.id} ${channel} fully retained`);
    assert.equal(output.readFrom0.nextOffset,output.totalBytes,`${row.id} ${channel} full range`);
    assert.equal(output.readFrom0.lossy,false,`${row.id} ${channel} range not lossy`);
   }
   assert.deepEqual(row.stderr.raw,pack(Buffer.alloc(0)),`${row.id} stderr`);
  }
  report.phase='controls';
  for(const id of ['B','C']){
   const row=report.observations.find(item=>item.id===id);assert.deepEqual(row.stdout.raw,row.expected,`${id} control bytes`);
  }
  report.phase='invariants';
  for(let i=0;i<inputs.length;i++){
   assert.equal(report.initial[i].regularFile,true,'ordinary fixture file');assert.equal(report.initial[i].permissions,'644','fixture mode');
   assert.deepEqual(report.initial[i].content,pack(Buffer.from(inputs[i].hex,'hex')),'exact fixture bytes');
  }
  for(const row of report.observations){
   assert.deepEqual(row.files,report.initial,`${row.id} file content and metadata unchanged`);
   assert.equal(row.live,0,`${row.id} live handles`);assert.equal(row.prepared,0,`${row.id} prepared tickets`);
  }
  report.phase='target';
  const target=report.observations[0];assert.deepEqual(target.stdout.raw,target.expected,'literal SET1 and SET2 use codepoints and repeat the final SET2 character');
  report.phase='complete';report.status='ASSERTIONS_PASSED';
 }catch(error){primaryFailure=error;report.status='FAILED';report.failure={phase:report.phase,...errorInfo(error)};throw error;}
});

test('seq leaves ranges empty when they oppose the increment direction',async t=>{
 const {createHash}=await import('node:crypto');
 const pack=bytes=>({bytes:bytes.length,hex:bytes.toString('hex'),sha256:createHash('sha256').update(bytes).digest('hex')});
 const errorInfo=error=>({name:error?.name??'Error',code:error?.code??null,message:String(error?.message??error)});
 const queries=[
  {"id":"A","command":"seq 1.00000000001 1","expected":""},
  {"id":"B","command":"seq 1 -1 1.00000000001","expected":""},
  {"id":"C","command":"seq 1 0.5 2","expected":"1.0\n1.5\n2.0\n"},
  {"id":"D","command":"seq 2 -1 0","expected":"2\n1\n0\n"}
 ];
 const report={kind:'seq-empty-direction',status:'SETUP',phase:'setup',observations:[],
  node:{version:process.version,platform:process.platform,execArgv:[...process.execArgv],webAssembly:typeof globalThis.WebAssembly},
  ledger:{status:'NOT_OBSERVED',reason:'This leaf records live and prepared counters without sampling a ledger.'}};
 let owned,primaryFailure;
 const collect=collector=>{
  const retained=collector.snapshot(),range=collector.readFrom(0);
  return {raw:pack(retained.bytes),totalBytes:retained.totalBytes,
   readFrom0:{text:range.text,nextOffset:range.nextOffset,lossy:range.lossy,spillPath:range.spillPath??null}};
 };
 const cleanupOwned=async()=>{
  if(report.cleanup?.removed===true)return;
  if(!owned){report.cleanup={owned:null,removed:null};return;}
  await fs.rm(owned,{recursive:true,force:true});
  let removed=false;
  try{await fs.lstat(owned);}catch(error){if(error?.code==='ENOENT')removed=true;else throw error;}
  report.cleanup={owned,removed,live:runtime.live.size,prepared:runtime.prepared.size};
  assert.equal(removed,true,'owned directory removed');
 };
 t.after(async()=>{
  let cleanupFailure;
  try{
   await cleanupOwned();
   if(!primaryFailure)report.status='PASS_SCOPED';
  }catch(error){cleanupFailure=error;report.cleanupError=errorInfo(error);report.status='CLEANUP_ERROR';}
  t.diagnostic(JSON.stringify(report));
  if(cleanupFailure&&!primaryFailure)throw cleanupFailure;
 });
 try{
  owned=await fs.mkdtemp(join(work,'seq-direction-'));report.owned=owned;
  report.initial={entries:await fs.readdir(owned),live:runtime.live.size,prepared:runtime.prepared.size};
  report.phase='collect';report.status='COLLECTING';
  for(const query of queries){
   const argv=['bash','-c',query.command],row={id:query.id,argv,cwd:owned,
    expected:pack(Buffer.from(query.expected,'utf8')),startedUTC:new Date().toISOString(),
    result:null,waitForExit:null,executionError:null,stdout:null,stderr:null,entries:null,directoryError:null};
   report.observations.push(row);
   const started=performance.now();let handle;
   try{
    handle=spawn(argv,{cwd:owned});
    row.result=await handle.done;
    row.waitForExit=await handle.waitForExit();
   }catch(error){row.executionError=errorInfo(error);}
   if(handle){
    try{row.stdout=collect(handle.collected.stdout);row.stderr=collect(handle.collected.stderr);}
    catch(error){row.collectorError=errorInfo(error);}
   }
   row.finishedUTC=new Date().toISOString();row.durationMs=performance.now()-started;
   try{row.entries=await fs.readdir(owned);}catch(error){row.directoryError=errorInfo(error);}
   row.live=runtime.live.size;row.prepared=runtime.prepared.size;
  }
  report.phase='execution-guards';
  assert.equal(report.observations.length,4,'four commands collected before output assertions');
  for(const row of report.observations){
   assert.equal(row.executionError,null,`${row.id} execution completed`);
   assert.equal(row.collectorError,undefined,`${row.id} collectors available`);
   assert.equal(row.directoryError,null,`${row.id} directory observation available`);
   assert.equal(row.result.exitCode,0,`${row.id} exit`);
   assert.equal(row.result.signal,null,`${row.id} signal`);
   assert.equal(row.waitForExit,true,`${row.id} worker exit`);
   for(const channel of ['stdout','stderr']){
    const output=row[channel];
    assert.equal(output.raw.bytes,output.totalBytes,`${row.id} ${channel} fully retained`);
    assert.equal(output.readFrom0.nextOffset,output.totalBytes,`${row.id} ${channel} full range`);
    assert.equal(output.readFrom0.lossy,false,`${row.id} ${channel} range not lossy`);
   }
   assert.deepEqual(row.stderr.raw,pack(Buffer.alloc(0)),`${row.id} stderr`);
  }
  report.phase='controls';
  for(const id of ['C','D']){
   const row=report.observations.find(item=>item.id===id);
   assert.deepEqual(row.stdout.raw,row.expected,`${id} control bytes`);
  }
  report.phase='invariants';
  assert.deepEqual(report.initial.entries,[],'owned directory initially empty');
  assert.equal(report.initial.live,0,'no initial live worker');
  assert.equal(report.initial.prepared,0,'no initial prepared request');
  for(const row of report.observations){
   assert.deepEqual(row.entries,[],`${row.id} directory remains empty`);
   assert.equal(row.live,0,`${row.id} no live worker`);
   assert.equal(row.prepared,0,`${row.id} no prepared request`);
  }
  report.phase='cleanup-before-targets';
  await cleanupOwned();
  assert.equal(report.cleanup.live,0,'no live worker after cleanup');
  assert.equal(report.cleanup.prepared,0,'no prepared request after cleanup');
  report.phase='targets';
  for(const id of ['A','B']){
   const row=report.observations.find(item=>item.id===id);
   assert.deepEqual(row.stdout.raw,row.expected,`${id} direction-opposed range is empty`);
  }
  report.phase='complete';report.status='ASSERTIONS_PASSED';
 }catch(error){primaryFailure=error;report.status='FAILED';report.failure={phase:report.phase,...errorInfo(error)};throw error;}
});

test('seq-scientific-precision',async t=>{
 const {createHash}=await import('node:crypto');
 const pack=bytes=>({bytes:bytes.length,hex:bytes.toString('hex'),sha256:createHash('sha256').update(bytes).digest('hex')});
 const errorInfo=error=>({name:error?.name??'Error',code:error?.code??null,message:String(error?.message??error)});
 const queries=[
  {"id":"A","command":"seq 0.000000125 0.000000125 0.000000375","expected":"0.000000125\n0.000000250\n0.000000375\n"},
  {"id":"B","command":"seq 1 0.5 2","expected":"1.0\n1.5\n2.0\n"},
  {"id":"C","command":"seq -1e-101 -1 -1e-101","expected":"-1e-101\n"}
 ];
 const report={kind:'seq-scientific-precision',status:'SETUP',phase:'setup',observations:[],
  node:{version:process.version,platform:process.platform,execArgv:[...process.execArgv],webAssembly:typeof globalThis.WebAssembly},
  ledger:{status:'NOT_OBSERVED',reason:'This leaf records live and prepared counters without sampling a ledger.'}};
 let owned,primaryFailure;
 const collect=collector=>{
  const retained=collector.snapshot(),range=collector.readFrom(0);
  return {raw:pack(retained.bytes),totalBytes:retained.totalBytes,
   readFrom0:{text:range.text,nextOffset:range.nextOffset,lossy:range.lossy,spillPath:range.spillPath??null}};
 };
 const cleanupOwned=async()=>{
  if(report.cleanup?.removed===true)return;
  if(!owned){report.cleanup={owned:null,removed:null};return;}
  await fs.rm(owned,{recursive:true,force:true});
  let removed=false;
  try{await fs.lstat(owned);}catch(error){if(error?.code==='ENOENT')removed=true;else throw error;}
  report.cleanup={owned,removed,live:runtime.live.size,prepared:runtime.prepared.size};
  assert.equal(removed,true,'owned directory removed');
 };
 t.after(async()=>{
  let cleanupFailure;
  try{
   await cleanupOwned();
   if(!primaryFailure)report.status='PASS_SCOPED';
  }catch(error){cleanupFailure=error;report.cleanupError=errorInfo(error);report.status='CLEANUP_ERROR';}
  t.diagnostic(JSON.stringify(report));
  if(cleanupFailure&&!primaryFailure)throw cleanupFailure;
 });
 try{
  owned=await fs.mkdtemp(join(work,'seq-precision-'));report.owned=owned;
  report.initial={entries:await fs.readdir(owned),live:runtime.live.size,prepared:runtime.prepared.size};
  report.phase='collect';report.status='COLLECTING';
  for(const query of queries){
   const argv=['bash','-c',query.command],row={id:query.id,argv,cwd:owned,
    expected:pack(Buffer.from(query.expected,'utf8')),startedUTC:new Date().toISOString(),
    result:null,waitForExit:null,executionError:null,stdout:null,stderr:null,entries:null,directoryError:null};
   report.observations.push(row);
   const started=performance.now();let handle;
   try{
    handle=spawn(argv,{cwd:owned});
    row.result=await handle.done;
    row.waitForExit=await handle.waitForExit();
   }catch(error){row.executionError=errorInfo(error);}
   if(handle){
    try{row.stdout=collect(handle.collected.stdout);row.stderr=collect(handle.collected.stderr);}
    catch(error){row.collectorError=errorInfo(error);}
   }
   row.finishedUTC=new Date().toISOString();row.durationMs=performance.now()-started;
   try{row.entries=await fs.readdir(owned);}catch(error){row.directoryError=errorInfo(error);}
   row.live=runtime.live.size;row.prepared=runtime.prepared.size;
  }
  report.phase='execution-guards';
  assert.equal(report.observations.length,3,'three commands collected before output assertions');
  for(const row of report.observations){
   assert.equal(row.executionError,null,`${row.id} execution completed`);
   assert.equal(row.collectorError,undefined,`${row.id} collectors available`);
   assert.equal(row.directoryError,null,`${row.id} directory observation available`);
   assert.equal(row.result.exitCode,0,`${row.id} exit`);
   assert.equal(row.result.signal,null,`${row.id} signal`);
   assert.equal(row.waitForExit,true,`${row.id} worker exit`);
   for(const channel of ['stdout','stderr']){
    const output=row[channel];
    assert.equal(output.raw.bytes,output.totalBytes,`${row.id} ${channel} fully retained`);
    assert.equal(output.readFrom0.nextOffset,output.totalBytes,`${row.id} ${channel} full range`);
    assert.equal(output.readFrom0.lossy,false,`${row.id} ${channel} range not lossy`);
   }
   assert.deepEqual(row.stderr.raw,pack(Buffer.alloc(0)),`${row.id} stderr`);
  }
  report.phase='controls';
  for(const id of ['B']){
   const row=report.observations.find(item=>item.id===id);
   assert.deepEqual(row.stdout.raw,row.expected,`${id} control bytes`);
  }
  report.phase='invariants';
  assert.deepEqual(report.initial.entries,[],'owned directory initially empty');
  assert.equal(report.initial.live,0,'no initial live worker');
  assert.equal(report.initial.prepared,0,'no initial prepared request');
  for(const row of report.observations){
   assert.deepEqual(row.entries,[],`${row.id} directory remains empty`);
   assert.equal(row.live,0,`${row.id} no live worker`);
   assert.equal(row.prepared,0,`${row.id} no prepared request`);
  }
  report.phase='cleanup-before-targets';
  await cleanupOwned();
  assert.equal(report.cleanup.live,0,'no live worker after cleanup');
  assert.equal(report.cleanup.prepared,0,'no prepared request after cleanup');
  report.phase='targets';
  for(const id of ['A','C']){
   const row=report.observations.find(item=>item.id===id);
   assert.deepEqual(row.stdout.raw,row.expected,`${id} scientific precision bytes`);
  }
  report.phase='complete';report.status='ASSERTIONS_PASSED';
 }catch(error){primaryFailure=error;report.status='FAILED';report.failure={phase:report.phase,...errorInfo(error)};throw error;}
});

test('basename and dirname preserve root path operands',async t=>{
 const {createHash}=await import('node:crypto');
 const pack=bytes=>({bytes:bytes.length,hex:bytes.toString('hex'),sha256:createHash('sha256').update(bytes).digest('hex')});
 const errorInfo=error=>({name:error?.name??'Error',code:error?.code??null,message:String(error?.message??error)});
 const queries=[
  {"id":"A","command":"basename /","expected":"/\n"},
  {"id":"B","command":"dirname /","expected":"/\n"},
  {"id":"C","command":"basename ///","expected":"/\n"},
  {"id":"D","command":"dirname ///","expected":"/\n"},
  {"id":"E","command":"basename /work/file.txt/","expected":"file.txt\n"},
  {"id":"F","command":"dirname /work/file.txt/","expected":"/work\n"},
  {"id":"G","command":"basename ''","expected":"\n"},
  {"id":"H","command":"dirname ''","expected":".\n"}
 ];
 const report={kind:'path-root-components',status:'SETUP',phase:'setup',observations:[],
  node:{version:process.version,platform:process.platform,execArgv:[...process.execArgv],webAssembly:typeof globalThis.WebAssembly},
  ledger:{status:'NOT_OBSERVED',reason:'This leaf records live and prepared counters without sampling a ledger.'}};
 let owned,primaryFailure;
 const collect=collector=>{
  const retained=collector.snapshot(),range=collector.readFrom(0);
  return {raw:pack(retained.bytes),totalBytes:retained.totalBytes,
   readFrom0:{text:range.text,nextOffset:range.nextOffset,lossy:range.lossy,spillPath:range.spillPath??null}};
 };
 const cleanupOwned=async()=>{
  if(report.cleanup?.removed===true)return;
  if(!owned){report.cleanup={owned:null,removed:null};return;}
  await fs.rm(owned,{recursive:true,force:true});
  let removed=false;
  try{await fs.lstat(owned);}catch(error){if(error?.code==='ENOENT')removed=true;else throw error;}
  report.cleanup={owned,removed,live:runtime.live.size,prepared:runtime.prepared.size};
  assert.equal(removed,true,'owned directory removed');
 };
 t.after(async()=>{
  let cleanupFailure;
  try{
   await cleanupOwned();
   if(!primaryFailure)report.status='PASS_SCOPED';
  }catch(error){cleanupFailure=error;report.cleanupError=errorInfo(error);report.status='CLEANUP_ERROR';}
  t.diagnostic(JSON.stringify(report));
  if(cleanupFailure&&!primaryFailure)throw cleanupFailure;
 });
 try{
  owned=await fs.mkdtemp(join(work,'path-root-components-'));report.owned=owned;
  report.initial={entries:await fs.readdir(owned),live:runtime.live.size,prepared:runtime.prepared.size};
  report.phase='collect';report.status='COLLECTING';
  for(const query of queries){
   const argv=['bash','-c',query.command],row={id:query.id,argv,cwd:owned,
    expected:pack(Buffer.from(query.expected,'utf8')),startedUTC:new Date().toISOString(),
    result:null,waitForExit:null,executionError:null,stdout:null,stderr:null,entries:null,directoryError:null};
   report.observations.push(row);
   const started=performance.now();let handle;
   try{
    handle=spawn(argv,{cwd:owned});
    row.result=await handle.done;
    row.waitForExit=await handle.waitForExit();
   }catch(error){row.executionError=errorInfo(error);}
   if(handle){
    try{row.stdout=collect(handle.collected.stdout);row.stderr=collect(handle.collected.stderr);}
    catch(error){row.collectorError=errorInfo(error);}
   }
   row.finishedUTC=new Date().toISOString();row.durationMs=performance.now()-started;
   try{row.entries=await fs.readdir(owned);}catch(error){row.directoryError=errorInfo(error);}
   row.live=runtime.live.size;row.prepared=runtime.prepared.size;
  }
  report.phase='execution-guards';
  assert.equal(report.observations.length,8,'eight commands collected before output assertions');
  for(const row of report.observations){
   assert.equal(row.executionError,null,`${row.id} execution completed`);
   assert.equal(row.collectorError,undefined,`${row.id} collectors available`);
   assert.equal(row.directoryError,null,`${row.id} directory observation available`);
   assert.equal(row.result.exitCode,0,`${row.id} exit`);
   assert.equal(row.result.signal,null,`${row.id} signal`);
   assert.equal(row.waitForExit,true,`${row.id} worker exit`);
   for(const channel of ['stdout','stderr']){
    const output=row[channel];
    assert.equal(output.raw.bytes,output.totalBytes,`${row.id} ${channel} fully retained`);
    assert.equal(output.readFrom0.nextOffset,output.totalBytes,`${row.id} ${channel} full range`);
    assert.equal(output.readFrom0.lossy,false,`${row.id} ${channel} range not lossy`);
   }
   assert.deepEqual(row.stderr.raw,pack(Buffer.alloc(0)),`${row.id} stderr`);
  }
  report.phase='controls';
  for(const id of ['E','F','G','H']){
   const row=report.observations.find(item=>item.id===id);
   assert.deepEqual(row.stdout.raw,row.expected,`${id} control bytes`);
  }
  report.phase='invariants';
  assert.deepEqual(report.initial.entries,[],'owned directory initially empty');
  assert.equal(report.initial.live,0,'no initial live worker');
  assert.equal(report.initial.prepared,0,'no initial prepared request');
  for(const row of report.observations){
   assert.deepEqual(row.entries,[],`${row.id} directory remains empty`);
   assert.equal(row.live,0,`${row.id} no live worker`);
   assert.equal(row.prepared,0,`${row.id} no prepared request`);
  }
  report.phase='cleanup-before-targets';
  await cleanupOwned();
  assert.equal(report.cleanup.live,0,'no live worker after cleanup');
  assert.equal(report.cleanup.prepared,0,'no prepared request after cleanup');
  report.phase='targets';
  for(const id of ['A','B','C','D']){
   const row=report.observations.find(item=>item.id===id);
   assert.deepEqual(row.stdout.raw,row.expected,`${id} root component bytes`);
  }
  report.phase='complete';report.status='ASSERTIONS_PASSED';
 }catch(error){primaryFailure=error;report.status='FAILED';report.failure={phase:report.phase,...errorInfo(error)};throw error;}
});

test('tac preserves terminators for file and batch stdin records',async t=>{
 const {createHash}=await import('node:crypto');
 const pack=bytes=>({bytes:bytes.length,hex:bytes.toString('hex'),sha256:createHash('sha256').update(bytes).digest('hex')});
 const errorInfo=error=>({name:error?.name??'Error',code:error?.code??null,message:String(error?.message??error)});
 const inputFiles=[{"name":"input-multi.txt","data":"a\nb"},{"name":"input-single.txt","data":"a"},{"name":"input-terminated.txt","data":"a\nb\n"},{"name":"input-empty.txt","data":""}];
 const queries=[{"id":"A","command":"tac input-multi.txt","file":"input-multi.txt","expected":"ba\n"},{"id":"B","command":"tac","stdin":"a\nb","expected":"ba\n"},{"id":"C","command":"tac input-single.txt","file":"input-single.txt","expected":"a"},{"id":"D","command":"tac","stdin":"a","expected":"a"},{"id":"E","command":"tac input-terminated.txt","file":"input-terminated.txt","expected":"b\na\n"},{"id":"F","command":"tac","stdin":"a\nb\n","expected":"b\na\n"},{"id":"G","command":"tac input-empty.txt","file":"input-empty.txt","expected":""},{"id":"H","command":"tac","stdin":"","expected":""}];
 const expectedFiles=Object.fromEntries(inputFiles.map(file=>[file.name,pack(Buffer.from(file.data,'utf8'))]));
 const expectedEntries=inputFiles.map(file=>file.name).sort();
 const report={kind:'tac-record-terminators',status:'SETUP',phase:'setup',observations:[],expectedFiles,
  node:{version:process.version,platform:process.platform,execArgv:[...process.execArgv],webAssembly:typeof globalThis.WebAssembly},
  ledger:{status:'NOT_OBSERVED',reason:'This leaf records live and prepared counters without sampling a ledger.'}};
 let owned,primaryFailure;
 const collect=collector=>{
  const retained=collector.snapshot(),range=collector.readFrom(0);
  return {raw:pack(retained.bytes),totalBytes:retained.totalBytes,
   readFrom0:{text:range.text,nextOffset:range.nextOffset,lossy:range.lossy,spillPath:range.spillPath??null}};
 };
 const snapshotFiles=async()=>{
  const snapshot={entries:null,directoryError:null,files:{},fileErrors:{}};
  try{snapshot.entries=(await fs.readdir(owned)).sort();}catch(error){snapshot.directoryError=errorInfo(error);}
  for(const file of inputFiles){
   try{snapshot.files[file.name]=pack(await fs.readFile(join(owned,file.name)));}
   catch(error){snapshot.fileErrors[file.name]=errorInfo(error);}
  }
  return snapshot;
 };
 const cleanupOwned=async()=>{
  if(report.cleanup?.removed===true)return;
  if(!owned){report.cleanup={owned:null,removed:null};return;}
  await fs.rm(owned,{recursive:true,force:true});
  let removed=false;
  try{await fs.lstat(owned);}catch(error){if(error?.code==='ENOENT')removed=true;else throw error;}
  report.cleanup={owned,removed,live:runtime.live.size,prepared:runtime.prepared.size};
  assert.equal(removed,true,'owned directory removed');
 };
 t.after(async()=>{
  let cleanupFailure;
  try{
   await cleanupOwned();
   if(!primaryFailure)report.status='PASS_SCOPED';
  }catch(error){cleanupFailure=error;report.cleanupError=errorInfo(error);report.status='CLEANUP_ERROR';}
  t.diagnostic(JSON.stringify(report));
  if(cleanupFailure&&!primaryFailure)throw cleanupFailure;
 });
 try{
  owned=await fs.mkdtemp(join(work,'tac-record-terminators-'));report.owned=owned;
  for(const file of inputFiles)await fs.writeFile(join(owned,file.name),file.data,'utf8');
  report.initial={...(await snapshotFiles()),live:runtime.live.size,prepared:runtime.prepared.size};
  report.phase='collect';report.status='COLLECTING';
  for(const query of queries){
   const hasStdin=Object.hasOwn(query,'stdin');
   const argv=['bash','-c',query.command],row={id:query.id,argv,cwd:owned,
    input:hasStdin?{mode:'batch',data:query.stdin,raw:pack(Buffer.from(query.stdin,'utf8'))}:{mode:'ignore',file:query.file},
    expected:pack(Buffer.from(query.expected,'utf8')),startedUTC:new Date().toISOString(),
    result:null,waitForExit:null,executionError:null,stdout:null,stderr:null,entries:null,directoryError:null,files:null,fileErrors:null};
   report.observations.push(row);
   const started=performance.now();let handle;
   try{
    handle=spawn(argv,hasStdin?{cwd:owned,stdio:{stdin:{data:query.stdin},stdout:{maxBytes:65536},stderr:{maxBytes:65536}}}:{cwd:owned});
    row.result=await handle.done;
    row.waitForExit=await handle.waitForExit();
   }catch(error){row.executionError=errorInfo(error);}
   if(handle){
    try{row.stdout=collect(handle.collected.stdout);row.stderr=collect(handle.collected.stderr);}
    catch(error){row.collectorError=errorInfo(error);}
   }
   row.finishedUTC=new Date().toISOString();row.durationMs=performance.now()-started;
   Object.assign(row,await snapshotFiles());
   row.live=runtime.live.size;row.prepared=runtime.prepared.size;
  }
  report.phase='execution-guards';
  assert.equal(report.observations.length,8,'eight commands collected before output assertions');
  assert.equal(report.initial.directoryError,null,'initial directory observation available');
  assert.deepEqual(report.initial.fileErrors,{},'all initial file observations available');
  for(const row of report.observations){
   assert.equal(row.executionError,null,`${row.id} execution completed`);
   assert.equal(row.collectorError,undefined,`${row.id} collectors available`);
   assert.equal(row.directoryError,null,`${row.id} directory observation available`);
   assert.deepEqual(row.fileErrors,{},`${row.id} all file observations available`);
   assert.equal(row.result.exitCode,0,`${row.id} exit`);
   assert.equal(row.result.signal,null,`${row.id} signal`);
   assert.equal(row.waitForExit,true,`${row.id} worker exit`);
   for(const channel of ['stdout','stderr']){
    const output=row[channel];
    assert.equal(output.raw.bytes,output.totalBytes,`${row.id} ${channel} fully retained`);
    assert.equal(output.readFrom0.nextOffset,output.totalBytes,`${row.id} ${channel} full range`);
    assert.equal(output.readFrom0.lossy,false,`${row.id} ${channel} range not lossy`);
   }
   assert.deepEqual(row.stderr.raw,pack(Buffer.alloc(0)),`${row.id} stderr`);
  }
  report.phase='controls';
  for(const id of ['E','F','G','H']){
   const row=report.observations.find(item=>item.id===id);
   assert.deepEqual(row.stdout.raw,row.expected,`${id} control bytes`);
  }
  report.phase='invariants';
  assert.deepEqual(report.initial.entries,expectedEntries,'owned directory contains exactly four input files');
  assert.deepEqual(report.initial.files,expectedFiles,'initial file bytes match literal inputs');
  assert.equal(report.initial.live,0,'no initial live worker');
  assert.equal(report.initial.prepared,0,'no initial prepared request');
  for(const row of report.observations){
   assert.deepEqual(row.entries,expectedEntries,`${row.id} directory entries unchanged`);
   assert.deepEqual(row.files,report.initial.files,`${row.id} all input bytes unchanged`);
   assert.equal(row.live,0,`${row.id} no live worker`);
   assert.equal(row.prepared,0,`${row.id} no prepared request`);
  }
  report.phase='cleanup-before-targets';
  await cleanupOwned();
  assert.equal(report.cleanup.live,0,'no live worker after cleanup');
  assert.equal(report.cleanup.prepared,0,'no prepared request after cleanup');
  report.phase='targets';
  for(const id of ['A','B','C','D']){
   const row=report.observations.find(item=>item.id===id);
   assert.deepEqual(row.stdout.raw,row.expected,`${id} record terminator bytes`);
  }
  report.phase='complete';report.status='ASSERTIONS_PASSED';
 }catch(error){primaryFailure=error;report.status='FAILED';report.failure={phase:report.phase,...errorInfo(error)};throw error;}
});

test('expr consumes complete OR chains while retaining the first true value',async t=>{
 const {createHash}=await import('node:crypto');
 const pack=bytes=>({bytes:bytes.length,hex:bytes.toString('hex'),sha256:createHash('sha256').update(bytes).digest('hex')});
 const errorInfo=error=>({name:error?.name??'Error',code:error?.code??null,message:String(error?.message??error)});
 const queries=[{"id":"A","role":"target","command":"expr 1 '|' 0 '|' 0","expected":{"stdout":"1\n","stderr":"","exitCode":0}},{"id":"B","role":"target","command":"expr 0 '|' 2 '|' 0 '|' 3","expected":{"stdout":"2\n","stderr":"","exitCode":0}},{"id":"C","role":"control","command":"expr 1 '|' 0","expected":{"stdout":"1\n","stderr":"","exitCode":0}},{"id":"D","role":"control","command":"expr 0 '|' 0 '|' 0","expected":{"stdout":"0\n","stderr":"","exitCode":1}},{"id":"E","role":"control","command":"expr 1 '|' 0 '|' '('","expected":{"stdout":"","stderr":"expr: syntax error\n","exitCode":2}}];
 const report={kind:'expr-or-chain-consumption',status:'SETUP',phase:'setup',observations:[],
  node:{version:process.version,platform:process.platform,execArgv:[...process.execArgv],webAssembly:typeof globalThis.WebAssembly},
  ledger:{status:'NOT_OBSERVED',reason:'This leaf records live and prepared counters without sampling a ledger.'}};
 let owned,primaryFailure;
 const collect=collector=>{
  const retained=collector.snapshot(),range=collector.readFrom(0);
  return {raw:pack(retained.bytes),totalBytes:retained.totalBytes,
   readFrom0:{text:range.text,nextOffset:range.nextOffset,lossy:range.lossy,spillPath:range.spillPath??null}};
 };
 const snapshot=async()=>{
  const result={entries:null,directoryError:null,live:runtime.live.size,prepared:runtime.prepared.size};
  try{result.entries=(await fs.readdir(owned)).sort();}catch(error){result.directoryError=errorInfo(error);}
  return result;
 };
 const cleanupOwned=async()=>{
  if(report.cleanup?.removed===true)return;
  if(!owned){report.cleanup={owned:null,removed:null};return;}
  await fs.rm(owned,{recursive:true,force:true});
  let removed=false;
  try{await fs.lstat(owned);}catch(error){if(error?.code==='ENOENT')removed=true;else throw error;}
  report.cleanup={owned,removed,live:runtime.live.size,prepared:runtime.prepared.size};
  assert.equal(removed,true,'owned directory removed');
 };
 t.after(async()=>{
  let cleanupFailure;
  try{await cleanupOwned();if(!primaryFailure)report.status='PASS_SCOPED';}
  catch(error){cleanupFailure=error;report.cleanupError=errorInfo(error);report.status='CLEANUP_ERROR';}
  t.diagnostic(JSON.stringify(report));
  if(cleanupFailure&&!primaryFailure)throw cleanupFailure;
 });
 try{
  owned=await fs.mkdtemp(join(work,'expr-or-chain-consumption-'));report.owned=owned;
  report.initial=await snapshot();
  report.phase='collect';report.status='COLLECTING';
  for(const query of queries){
   const argv=['bash','-c',query.command],row={id:query.id,role:query.role,argv,cwd:owned,
    expected:{stdout:pack(Buffer.from(query.expected.stdout,'utf8')),stderr:pack(Buffer.from(query.expected.stderr,'utf8')),exitCode:query.expected.exitCode},
    startedUTC:new Date().toISOString(),result:null,waitForExit:null,executionError:null,stdout:null,stderr:null};
   report.observations.push(row);
   const started=performance.now();let handle;
   try{handle=spawn(argv,{cwd:owned});row.result=await handle.done;row.waitForExit=await handle.waitForExit();}
   catch(error){row.executionError=errorInfo(error);}
   if(handle){
    try{row.stdout=collect(handle.collected.stdout);row.stderr=collect(handle.collected.stderr);}
    catch(error){row.collectorError=errorInfo(error);}
   }
   row.finishedUTC=new Date().toISOString();row.durationMs=performance.now()-started;
   Object.assign(row,await snapshot());
  }
  report.phase='execution-guards';
  assert.equal(report.observations.length,5,'five commands collected before result assertions');
  assert.equal(report.initial.directoryError,null,'initial directory observation available');
  for(const row of report.observations){
   assert.equal(row.executionError,null,`${row.id} execution completed`);
   assert.equal(row.collectorError,undefined,`${row.id} collectors available`);
   assert.equal(row.directoryError,null,`${row.id} directory observation available`);
   assert.equal(row.result.signal,null,`${row.id} signal`);
   assert.equal(row.waitForExit,true,`${row.id} worker exit`);
   for(const channel of ['stdout','stderr']){
    const output=row[channel];
    assert.equal(output.raw.bytes,output.totalBytes,`${row.id} ${channel} fully retained`);
    assert.equal(output.readFrom0.nextOffset,output.totalBytes,`${row.id} ${channel} full range`);
    assert.equal(output.readFrom0.lossy,false,`${row.id} ${channel} range not lossy`);
   }
  }
  const checkResult=(id,role)=>{
   const row=report.observations.find(item=>item.id===id);
   assert.equal(row.result.exitCode,row.expected.exitCode,`${id} ${role} exit`);
   assert.deepEqual(row.stdout.raw,row.expected.stdout,`${id} ${role} stdout bytes`);
   assert.deepEqual(row.stderr.raw,row.expected.stderr,`${id} ${role} stderr bytes`);
  };
  report.phase='controls';
  for(const id of ['C','D','E'])checkResult(id,'control');
  report.phase='invariants';
  assert.deepEqual(report.initial.entries,[],'initial directory empty');
  assert.equal(report.initial.live,0,'no initial live worker');
  assert.equal(report.initial.prepared,0,'no initial prepared request');
  for(const row of report.observations){
   assert.deepEqual(row.entries,[],`${row.id} directory remains empty`);
   assert.equal(row.live,0,`${row.id} no live worker`);
   assert.equal(row.prepared,0,`${row.id} no prepared request`);
  }
  report.phase='cleanup-before-targets';
  await cleanupOwned();
  assert.equal(report.cleanup.live,0,'no live worker after cleanup');
  assert.equal(report.cleanup.prepared,0,'no prepared request after cleanup');
  report.phase='targets';
  for(const id of ['A','B'])checkResult(id,'target');
  report.phase='complete';report.status='ASSERTIONS_PASSED';
 }catch(error){primaryFailure=error;report.status='FAILED';report.failure={phase:report.phase,...errorInfo(error)};throw error;}
});
