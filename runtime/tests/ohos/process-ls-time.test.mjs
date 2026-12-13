import test from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const processRoot = process.env.M4_PROCESS_ROOT
  ? pathToFileURL(resolve(process.env.M4_PROCESS_ROOT) + '/')
  : new URL('../../ohos/process/', import.meta.url);
const { VirtualSubprocessRuntime } = await import(new URL('runtime.mjs', processRoot));

async function fixture(t, equalTimes = false) {
  const root = await fs.mkdtemp(join(tmpdir(), 'ohos-ls-time-'));
  const work = join(root, 'work'), temporaryRoot = join(root, 'temporary');
  let runtime;
  t.after(async () => {
    await runtime?.dispose();
    await fs.rm(root, { recursive: true, force: true });
  });
  await fs.mkdir(work); await fs.mkdir(temporaryRoot);
  for (const [name, time] of [['a', 1700000000.0001], ['z', equalTimes ? 1700000000.0001 : 1700000000.0003]]) {
    await fs.writeFile(join(work, name), name === 'a' ? 'a' : 'zz');
    await fs.utimes(join(work, name), time, time);
  }
  const [early, late] = await Promise.all(['a', 'z'].map(name => fs.stat(join(work, name))));
  assert.equal(+early.mtime, +late.mtime, 'fixture requires both times to share one Date value');
  if (equalTimes) assert.equal(early.mtimeMs, late.mtimeMs);
  else assert.ok(early.mtimeMs < late.mtimeMs, 'fixture requires distinct fractional modification times');
  runtime = new VirtualSubprocessRuntime({ workspaceRoots: [work], temporaryRoot });
  return async command => {
    const handle = runtime.spawn({ argv: ['bash', '-c', command], cwd: work, graceMs: 100,
      stdio: { stdin: 'ignore', stdout: { maxBytes: 65536 }, stderr: { maxBytes: 65536 } } });
    const timer = setTimeout(() => handle.terminate(), 30000);
    const outcome = await handle.done.finally(() => clearTimeout(timer));
    assert.deepEqual(outcome, { exitCode: 0, signal: null });
    assert.equal(handle.collected.stderr.readFrom(0).text, '');
    assert.equal(await handle.waitForExit(), true);
    return handle.collected.stdout.readFrom(0).text;
  };
}

test('ls -t keeps fractional modification order for directories and explicit files', async t => {
  const run = await fixture(t);
  for (const input of ['.', 'a z']) {
    assert.equal(await run(`ls -1t -- ${input}`), 'z\na\n', input);
    assert.equal(await run(`ls -1rt -- ${input}`), 'a\nz\n', input);
  }
});

test('ls time ties retain name order and size sorting remains independent', async t => {
  const run = await fixture(t, true);
  assert.equal(await run('ls -1t -- .'), 'a\nz\n');
  assert.equal(await run('ls -1rt -- .'), 'z\na\n');
  assert.equal(await run('ls -1S -- .'), 'z\na\n');
});
