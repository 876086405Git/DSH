import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import { createSession, installMemorySessions } from './session-fixture.mjs';

const processRoot = process.env.M4_PROCESS_ROOT
  ? pathToFileURL(resolve(process.env.M4_PROCESS_ROOT) + '/')
  : new URL('../../ohos/process/', import.meta.url);
const [{ executeRg }, { createFilesystem }, { VirtualSubprocessRuntime }] = await Promise.all([
  'rg.mjs', 'filesystem.mjs', 'runtime.mjs',
].map(name => import(new URL(name, processRoot))));
const flags = ['--no-config', '--no-ignore', '--files', '--null', '--sort=path'];
const ordered = ['a/z.txt', 'a.txt', 'unicode/\uE000.txt', 'unicode/\u{10000}.txt', 'z.txt'];
let root, work, apiWork, temp, runtime, filesystem;
before(async () => {
  root = await mkdtemp(join(tmpdir(), 'ohos-rg-order-test-'));
  work = join(root, 'work'); apiWork = join(root, 'api'); temp = join(root, 'temp');
  await mkdir(join(work, 'a'), { recursive: true });
  await mkdir(join(work, 'unicode')); await mkdir(join(apiWork, 'a'), { recursive: true });
  await mkdir(temp);
  for (const name of ordered) await writeFile(join(work, name), 'entry\n');
  for (const name of ['a/z.txt', 'a.txt']) await writeFile(join(apiWork, name), 'entry\n');
  runtime = new VirtualSubprocessRuntime({ workspaceRoots: [work], temporaryRoot: temp });
  filesystem = createFilesystem([work, temp]); filesystem.seal();
});
after(async () => { await runtime?.dispose(); await rm(root, { recursive: true, force: true }); });

async function direct(args, limits = {}) {
  return executeRg(args, { fs: filesystem.fs, cwd: work,
    limits: { maxArrayElements: 1000000, maxGlobOperations: 1000000, maxOutputSize: 1024 * 1024, ...limits },
    origCommand: () => { throw new Error('unexpected origCommand'); } });
}
async function worker(args) {
  const handle = runtime.spawn({ argv: ['rg', ...args], cwd: work, graceMs: 100,
    stdio: { stdin: 'ignore', stdout: { maxBytes: 1024 * 1024 }, stderr: { maxBytes: 65536 } } });
  const timer = setTimeout(() => handle.terminate(), 30000);
  const done = await handle.done.finally(() => clearTimeout(timer));
  assert.equal(done.signal, null); assert.equal(runtime.live.size, 0);
  return { ...done, stdout: handle.collected.stdout.readFrom(0).text, stderr: handle.collected.stderr.readFrom(0).text };
}

test('path sort preserves directory traversal and operand order', async t => {
  const cases = [
    ['implicit cwd', [], ordered, 0],
    ['explicit dot', ['--', '.'], ordered.map(path => './' + path), 0],
    ['mixed operands', ['--', 'z.txt', 'a', 'a.txt'], ['z.txt', 'a/z.txt', 'a.txt'], 0],
    ['repeated roots', ['--', 'a', 'a', 'a/z.txt'], ['a/z.txt', 'a/z.txt', 'a/z.txt'], 0],
    ['UTF-8 names', ['--', 'unicode'], ordered.slice(2, 4), 0],
    ['explicit files bypass glob', ['--glob=!*.txt', '--', 'z.txt', 'a', 'a.txt'], ['z.txt', 'a.txt'], 0],
    ['missing root keeps peers', ['--', 'z.txt', 'missing', 'a'], ['z.txt', 'a/z.txt'], 2],
    ['missing root cannot select cwd', ['--', 'missing'], [], 2],
  ];
  for (const [name, args, expected, exitCode] of cases) {
    for (const run of [direct, worker]) await t.test(name + ' ' + run.name, async () => {
      const result = await run([...flags, ...args]);
      assert.equal(result.exitCode, exitCode, result.stderr);
      assert.equal(result.stdout, expected.join('\0') + (expected.length ? '\0' : ''));
      if (exitCode) assert.match(result.stderr, /missing/);
      else assert.equal(result.stderr, '');
    });
  }
});

test('path sort shares selection budgets across operands', async t => {
  for (const [name, args, limits, expected] of [
    ['candidate limit', ['a', 'z.txt'], { maxArrayElements: 1 }, 'a/z.txt\0'],
    ['traversal limit', ['a', 'unicode'], { maxGlobOperations: 3 }, 'a/z.txt\0'],
    ['failed operand budget', ['missing', 'z.txt'], { maxGlobOperations: 1 }, ''],
  ]) await t.test(name, async () => {
    const result = await direct([...flags, '--', ...args], limits);
    assert.equal(result.exitCode, 2);
    assert.equal(result.stdout, expected);
    assert.match(result.stderr, /上限.*结果不完整/);
    if (args[0] === 'missing') assert.match(result.stderr, /missing/);
  });
});

test('path sort determines the bounded public workspace search result', async t => {
  assert.ok(process.env.OHOS_TEST_PROCESS_PREFIX, '需要固定的 OHOS DSH prefix');
  const require = createRequire(join(resolve(process.env.OHOS_TEST_PROCESS_PREFIX), 'package.json'));
  const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
  const [{ Context }, { SystemPrompt }, { SessionProjectionRegistry }, { SandboxPolicyService },
    { SandboxedFileSystem }, { TypertRegistry }, { WorkspaceFiles }] = await Promise.all([
    'cordis', 'dsh-system-prompt', 'dsh-session-projection', 'dsh-sandbox-policy',
    'dsh-fs-sandbox', 'dsh-typert-registry', 'dsh-api-workspace-files',
  ].map(load));
  const { default: OhSubprocessRuntime } = await import(new URL('index.mjs', processRoot));
  const ctx = new Context(); t.after(() => ctx.fiber.dispose());
  await ctx.plugin(SystemPrompt, {}); await installMemorySessions(ctx, load);
  await ctx.plugin(SessionProjectionRegistry); await ctx.plugin(TypertRegistry);
  await ctx.plugin(SandboxPolicyService, { mode: 'read-only', workspaceRoot: apiWork });
  await ctx.plugin(SandboxedFileSystem, { cwd: apiWork });
  await ctx.plugin(OhSubprocessRuntime, { workspaceRoots: [apiWork], temporaryRoot: temp });
  await ctx.plugin(WorkspaceFiles, { search: { maxEntries: 1 } });
  const id = 'path-sort-public', session = await createSession(ctx, id, { cwd: apiWork });
  const scope = await ctx.typert.lookups.get('workspaceFileScope').resolve(id);
  assert.equal(scope.workspaceRoot, session.header.cwd);
  const result = await ctx.workspaceFiles.search(scope, {
    query: '.txt', excludedPaths: [], includeHidden: false, respectGitignore: false,
  }, new AbortController().signal);
  assert.deepEqual(result, {
    matches: [{ path: 'a/z.txt', type: 'file' }], truncated: false, incomplete: true,
  });
  assert.equal(ctx.subprocess.backend.live.size, 0);
});
