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
  const root = await fs.mkdtemp(join(tmpdir(), 'ohos-find-newer-'));
  const work = join(root, 'work'), temporaryRoot = join(root, 'temporary');
  let runtime;
  t.after(async () => {
    await runtime?.dispose();
    await fs.rm(root, { recursive: true, force: true });
  });
  await fs.mkdir(work); await fs.mkdir(temporaryRoot);
  runtime = new VirtualSubprocessRuntime({ workspaceRoots: [work], temporaryRoot });
  return { work, async run(command) {
    const handle = runtime.spawn({ argv: ['bash', '-c', command], cwd: work, graceMs: 100,
      stdio: { stdin: 'ignore', stdout: { maxBytes: 65536 }, stderr: { maxBytes: 65536 } } });
    const timer = setTimeout(() => handle.terminate(), 30000);
    const outcome = await handle.done.finally(() => clearTimeout(timer));
    assert.deepEqual(outcome, { exitCode: 0, signal: null });
    assert.equal(handle.collected.stderr.readFrom(0).text, '');
    assert.equal(await handle.waitForExit(), true);
    return handle.collected.stdout.readFrom(0).text;
  } };
}

async function fractionalOrder(earlier, later) {
  const [a, z] = await Promise.all([earlier, later].map(path => fs.stat(path)));
  assert.ok(a.mtimeMs < z.mtimeMs, 'fixture requires distinct fractional modification times');
  assert.equal(+a.mtime, +z.mtime, 'fixture requires both times to share one Date value');
}

test('find -newer keeps fractional timestamps and strictly excludes older or identical files', async t => {
  const { work, run } = await fixture(t);
  for (const [name, time] of [['a', 1700000000.0001], ['z', 1700000000.0003]]) {
    await fs.writeFile(join(work, name), 'entry\n');
    await fs.utimes(join(work, name), time, time);
  }
  await fractionalOrder(join(work, 'a'), join(work, 'z'));
  assert.equal(await run('find z -newer a -print'), 'z\n');
  assert.equal(await run('find a -newer z -print'), '');
  assert.equal(await run('find a -newer a -print'), '');
});

test('find conditionally prunes newer directories before visiting their children', async t => {
  const { work, run } = await fixture(t);
  await fs.writeFile(join(work, 'reference'), 'reference\n');
  await fs.mkdir(join(work, 'tree'));
  await fs.writeFile(join(work, 'tree/child'), 'child\n');
  for (const [name, time] of [['reference', 1700000000.0001], ['tree/child', 1700000000.0001], ['tree', 1700000000.0003]]) {
    await fs.utimes(join(work, name), time, time);
  }
  await fractionalOrder(join(work, 'reference'), join(work, 'tree'));
  assert.equal(await run('find tree -newer reference -prune -o -print'), '');
  assert.equal(await run('find tree -newer tree -prune -o -print'), 'tree\ntree/child\n');
});
