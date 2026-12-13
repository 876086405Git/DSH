// Run the shipped standalone daemon outside node_modules, including its real worker and env.files.
// DSH_PREFIX selects registry dependencies; DSH_EXEC_HOST_DAEMON optionally selects a before/after artifact.
// Only filesystem error injection is synthetic; every request, worker, publication and disk assertion is real.
import assert from 'node:assert/strict';
import { copyFile, mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { after, before, test } from 'node:test';

const require = createRequire(join(resolve(process.env.DSH_PREFIX ?? process.env.DSH_TEST_PREFIX ?? process.cwd()), 'package.json'));
const load = name => import(pathToFileURL(require.resolve(name)));
const [{ Context }, { default: Registry }, { default: Subprocess }, { default: Sandbox }, { default: Policy }, { z }] = await Promise.all([
  load('@deepseek-ai/cordis'), load('@deepseek-ai/dsh-exec-host'), load('@deepseek-ai/dsh-subprocess-local'),
  load('@deepseek-ai/dsh-sandbox-local'), load('@deepseek-ai/dsh-sandbox-policy'), load('zod'),
]);
let root, ctx, host;
const stopped = [];

before(async () => {
  root = await mkdtemp(join(tmpdir(), 'dsh-exec-files-'));
  const daemon = join(root, 'daemon.mjs');
  await copyFile(process.env.DSH_EXEC_HOST_DAEMON ?? require.resolve('@deepseek-ai/dsh-exec-host/daemon.js'), daemon);
  ctx = new Context();
  await ctx.plugin(Subprocess);
  await ctx.plugin(Sandbox, {});
  await ctx.plugin(Policy, { mode: 'danger-full-access' });
  await ctx.plugin(Registry, {
    maxFrameBytes: 65536, maxMessageBytes: 1024 * 1024, maxPending: 4,
    cancelGraceMs: 10_000, killGraceMs: 1000, connectTimeoutMs: 10_000,
  });
  host = ctx.execHosts.handle('standalone-files');
  ctx.execHosts.register({ handle: host, displayName: 'Standalone files' }, {
    async open() {
      const child = ctx.subprocess.spawn({
        argv: [process.execPath, daemon, 'serve', '--stdio'], cwd: root, graceMs: 1000,
        stdio: { stdin: 'pipe', stdout: 'pipe', stderr: { maxBytes: 4096 } },
      });
      const ended = child.done.then(outcome => new Error(`daemon exited ${outcome.exitCode}: ${child.collected.stderr?.readFrom(0).text ?? ''}`));
      stopped.push(ended);
      return {
        input: child.stdout, output: child.stdin, security: { kind: 'authenticated-transport' }, ended,
        close: () => { child.terminate(); },
      };
    },
  });
});

after(async () => {
  await ctx?.fiber.dispose();
  await Promise.all(stopped);
  if (root) await rm(root, { recursive: true, force: true });
});

function run(fn, args, result = z.unknown(), options = {}) {
  return ctx.execHosts.define(fn, { result })(host, args, { signal: new AbortController().signal, ...options });
}
const hunk = (oldLines, newLines) => ({ lineNumber: 1, oldLines, newLines, isEndOfFile: false });

for (const operation of ['edit', 'patch', 'move', 'movePatch']) {
  test(`env.files ${operation} preserves BOM and long-first-line CRLF`, async () => {
    const source = join(root, `${operation}.txt`), destination = join(root, `${operation}-moved.txt`);
    const initial = '\ufeff' + 'x'.repeat(5000) + '\r\nold\r\n中文🙂\r\n';
    await writeFile(source, initial);
    const value = await run(async ({ source, destination, operation, hunks }, env) => {
      const from = await env.files.resolve(source), to = await env.files.resolve(destination);
      const expected = { version: (await env.files.stat(from)).version };
      if (operation === 'edit') await env.files.editText(from, { oldString: 'old', newString: 'new', replaceAll: false }, expected);
      else if (operation === 'patch') await env.files.patchText(from, hunks, expected);
      else await env.files.moveFile(from, to, {
        expectedSource: expected, expectedDestination: { kind: 'createIfAbsent' },
        ...(operation === 'movePatch' ? { hunks } : {}),
      });
      return { sourceExists: await env.files.stat(from) !== undefined };
    }, { source, destination, operation, hunks: [hunk(['old'], ['new'])] }, z.object({ sourceExists: z.boolean() }));
    const moving = operation.startsWith('move');
    assert.equal(value.sourceExists, !moving);
    assert.deepEqual(await readFile(moving ? destination : source), Buffer.from(operation === 'move' ? initial : initial.replace('old', 'new')));
  });
}

test('env.files preserves a second FEFF as logical content', async () => {
  const file = join(root, 'second-bom.txt');
  await writeFile(file, '\ufeff\ufeffold\r\n');
  await run(async (file, env) => {
    const target = await env.files.resolve(file);
    await env.files.editText(target, { oldString: 'old', newString: 'new', replaceAll: true });
  }, file);
  assert.deepEqual(await readFile(file), Buffer.from('\ufeff\ufeffnew\r\n'));
});

for (const kind of ['create', 'replace']) test(`env.files ${kind} accepts a valid 255-byte basename`, async () => {
  const file = join(root, (kind === 'create' ? 'a' : 'b').repeat(255));
  if (kind === 'replace') await writeFile(file, 'old');
  await run(async ({ file, kind }, env) => {
    const target = await env.files.resolve(file);
    const expected = kind === 'create' ? { kind: 'createIfAbsent' } : { kind: 'replaceIfVersion', version: (await env.files.stat(target)).version };
    await env.files.writeText(target, 'new', expected);
  }, { file, kind });
  assert.equal(await readFile(file, 'utf8'), 'new');
  assert.deepEqual((await readdir(root)).filter(name => name.endsWith('.tmpdir')), []);
});

for (const code of ['EACCES', 'EPERM', 'EXDEV', 'ENOTSUP', 'EMLINK']) test(`env.files creates bytes after ${code} link refusal`, async () => {
  const file = join(root, `${code}.bin`);
  await run(async ({ file, code }, env) => {
    const target = await env.files.resolve(file), link = env.fs.link;
    env.fs.link = async () => { throw Object.assign(new Error('injected link refusal'), { code }); };
    try { await env.files.writeBytes(target, new Uint8Array([0, 1, 2, 255]), { kind: 'createIfAbsent' }); }
    finally { env.fs.link = link; }
  }, { file, code });
  assert.deepEqual(await readFile(file), Buffer.from([0, 1, 2, 255]));
  assert.deepEqual((await readdir(root)).filter(name => name.endsWith('.tmpdir')), []);
});

test('env.files exclusive fallback preserves a competing creator', async () => {
  const file = join(root, 'competitor.txt');
  const failure = await run(async (file, env) => {
    const target = await env.files.resolve(file), link = env.fs.link;
    env.fs.link = async () => {
      await env.fs.writeFile(file, 'competitor', { flag: 'wx' });
      throw Object.assign(new Error('injected link refusal'), { code: 'EPERM' });
    };
    try { await env.files.writeText(target, 'ours', { kind: 'createIfAbsent' }); return null; }
    catch (error) { return error.code; }
    finally { env.fs.link = link; }
  }, file, z.string().nullable());
  assert.equal(failure, 'FS_NOT_OBSERVED');
  assert.equal(await readFile(file, 'utf8'), 'competitor');
});

test('env.files does not turn an unrelated link I/O failure into creation', async () => {
  const file = join(root, 'io-error.txt');
  const failure = await run(async (file, env) => {
    const target = await env.files.resolve(file), link = env.fs.link;
    env.fs.link = async () => { throw Object.assign(new Error('injected I/O failure'), { code: 'EIO' }); };
    try { await env.files.writeText(target, 'ours', { kind: 'createIfAbsent' }); return null; }
    catch (error) { return error.code; }
    finally { env.fs.link = link; }
  }, file, z.string().nullable());
  assert.equal(failure, 'FS_IO_ERROR');
  await assert.rejects(readFile(file), { code: 'ENOENT' });
});

test('env.files keeps an asynchronous exclusive-open sandbox refusal typed', async () => {
  const file = join(root, 'denied-open.txt');
  const failure = await run(async (file, env) => {
    const target = await env.files.resolve(file), link = env.fs.link, open = env.fs.open;
    env.fs.link = async () => { throw Object.assign(new Error('injected link refusal'), { code: 'EPERM' }); };
    env.fs.open = async (path, ...args) => {
      if (path === file) throw Object.assign(new Error('injected sandbox refusal'), { code: 'SANDBOX_DENIED' });
      return open(path, ...args);
    };
    try { await env.files.writeText(target, 'ours', { kind: 'createIfAbsent' }); return null; }
    catch (error) { return { code: error.code, message: error.message }; }
    finally { env.fs.link = link; env.fs.open = open; }
  }, file, z.object({ code: z.string(), message: z.string() }).nullable());
  assert.equal(failure?.code, 'FS_SANDBOX_DENIED');
  assert.match(failure.message, /injected sandbox refusal/);
  await assert.rejects(readFile(file), { code: 'ENOENT' });
});

test('env.files still enforces the real daemon read-only fence', async () => {
  const file = join(root, 'readonly.txt');
  const failure = await run(async (file, env) => {
    try { await env.files.writeText(await env.files.resolve(file), 'no'); return null; }
    catch (error) { return error.code; }
  }, file, z.string().nullable(), { sandbox: { mode: 'read-only', workspaceRoot: root, additionalWritableRoots: [] } });
  assert.equal(failure, 'FS_SANDBOX_DENIED');
  await assert.rejects(readFile(file), { code: 'ENOENT' });
});

test('env.files applies equal-width hunks without copying unchanged rows', async () => {
  const file = join(root, 'hunks.txt'), rows = Array.from({ length: 10_000 }, (_, i) => `row-${i}`);
  await writeFile(file, rows.join('\n') + '\n');
  const hunks = Array.from({ length: 1000 }, (_, i) => hunk([`row-${i * 10}`], [`new-${i * 10}`]));
  const value = await run(async ({ file, hunks, rows }, env) => {
    const target = await env.files.resolve(file);
    // env.fs returns worker-realm arrays; VM globals would instrument the wrong Array prototype.
    const proto = Object.getPrototypeOf(await env.fs.readdir(env.cwd)), slice = proto.slice;
    let copiedRows = 0;
    proto.slice = function (...args) {
      const result = slice.apply(this, args);
      if (this.length >= rows) copiedRows += result.length;
      return result;
    };
    try { await env.files.patchText(target, hunks); }
    finally { proto.slice = slice; }
    return { copiedRows };
  }, { file, hunks, rows: rows.length }, z.object({ copiedRows: z.number() }));
  for (let i = 0; i < 1000; i++) rows[i * 10] = `new-${i * 10}`;
  assert.equal(await readFile(file, 'utf8'), rows.join('\n') + '\n');
  assert.equal(value.copiedRows, 0, JSON.stringify(value));
});

test('env.files keeps unequal-width patch semantics', async () => {
  const file = join(root, 'unequal.txt');
  await writeFile(file, 'alpha\nbeta\ngamma\n');
  await run(async ({ file, hunks }, env) => env.files.patchText(await env.files.resolve(file), hunks), {
    file, hunks: [hunk(['beta'], ['one', 'two'])],
  });
  assert.equal(await readFile(file, 'utf8'), 'alpha\none\ntwo\ngamma\n');
});
