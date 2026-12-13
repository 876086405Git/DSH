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

async function fixture(t) {
  const root = await fs.mkdtemp(join(tmpdir(), 'ohos-test-time-'));
  const work = join(root, 'work'), temporaryRoot = join(root, 'temporary');
  let runtime;
  t.after(async () => {
    await runtime?.dispose();
    await fs.rm(root, { recursive: true, force: true });
  });
  await fs.mkdir(work); await fs.mkdir(temporaryRoot);
  for (const [name, time] of [['a', 1700000000.0001], ['z', 1700000000.0003]]) {
    await fs.writeFile(join(work, name), 'entry\n');
    await fs.utimes(join(work, name), time, time);
  }
  const [a, z] = await Promise.all(['a', 'z'].map(name => fs.stat(join(work, name))));
  assert.ok(a.mtimeMs < z.mtimeMs, 'fixture requires distinct fractional modification times');
  assert.equal(+a.mtime, +z.mtime, 'fixture requires both times to share one Date value');
  runtime = new VirtualSubprocessRuntime({ workspaceRoots: [work], temporaryRoot });
  return async (command, exitCode) => {
    const handle = runtime.spawn({ argv: ['bash', '-c', command], cwd: work, graceMs: 100,
      stdio: { stdin: 'ignore', stdout: { maxBytes: 65536 }, stderr: { maxBytes: 65536 } } });
    const timer = setTimeout(() => handle.terminate(), 30000);
    const outcome = await handle.done.finally(() => clearTimeout(timer));
    assert.equal(await handle.waitForExit(), true, command);
    assert.equal(handle.collected.stdout.readFrom(0).text, '', command);
    assert.equal(handle.collected.stderr.readFrom(0).text, '', command);
    assert.deepEqual(outcome, { exitCode, signal: null }, command);
  };
}

test('test -nt compares fractional modification times', async t => {
  const run = await fixture(t);
  await run('test z -nt a', 0);
});

test('[ -ot ] compares fractional modification times', async t => {
  const run = await fixture(t);
  await run('[ a -ot z ]', 0);
});

test('[[ -nt ]] compares fractional modification times', async t => {
  const run = await fixture(t);
  await run('[[ z -nt a ]]', 0);
});

test('file predicates retain strictness, missing-file rules and identity checks', async t => {
  const run = await fixture(t);
  for (const [command, exitCode] of [
    ['test a -nt z', 1],
    ['test z -nt z', 1],
    ['test z -nt missing', 0],
    ['test missing -nt z', 1],
    ['test missing -ot a', 0],
    ['test a -ot missing', 1],
    ['test a -ef a', 0],
    ['test a -ef z', 1],
  ]) await run(command, exitCode);
});
