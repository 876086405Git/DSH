// A real local subprocess settles while its job remains queryable; forced GC runs only in this isolated fixture.
import assert from 'node:assert/strict';
import { resolve, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { setImmediate as nextTurn } from 'node:timers/promises';

const prefix = resolve(process.env.DSH_PREFIX);
const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const [{ Context }, { LocalJobRegistry }, { LocalSubprocessRuntime }] = await Promise.all([
  load('cordis'), load('dsh-jobs-local'), load('dsh-subprocess-local'),
]);
const ctx = new Context();
try {
  await ctx.plugin(LocalJobRegistry);
  await ctx.plugin(LocalSubprocessRuntime);
  ctx.jobs.attachController('producer-gc');
  async function completeNativeProducer() {
    const child = ctx.subprocess.spawn({
      argv: [process.execPath, '-e', 'process.stdout.write(JSON.stringify({pid:process.pid,marker:"native-producer"}))'],
      cwd: process.cwd(), env: {}, graceMs: 1000,
      stdio: { stdin: 'ignore', stdout: { maxBytes: 64000 }, stderr: 'ignore' },
    });
    const hooks = {
      cancel() { child.terminate(); },
      done: child.done.then(outcome => {
        assert.equal(outcome.exitCode, 0);
        return { status: 'completed', result: { retained: 'job-result' } };
      }),
    };
    const weak = new WeakRef(hooks);
    const id = ctx.jobs.start({
      kind: 'native', label: 'Actual Node producer',
      output: [{ channel: 'stdout', read: offset => child.collected.stdout.readFrom(offset) }],
      run: () => hooks,
    });
    assert.equal((await ctx.jobs.wait(id, 5000)).status, 'completed');
    return { weak, id };
  }
  const { weak, id } = await completeNativeProducer();
  for (let round = 0; round < 8; round++) {
    await nextTurn();
    globalThis.gc();
  }
  await nextTurn();
  const producerRetained = weak.deref() !== undefined;
  const read = ctx.jobs.read(id);
  const native = JSON.parse(read.chunks.map(chunk => chunk.text).join(''));
  assert.equal(native.marker, 'native-producer');
  assert(Number.isSafeInteger(native.pid) && native.pid > 0);
  assert.deepEqual(read.result, { retained: 'job-result' });
  assert.equal(ctx.jobs.get(id).status, 'completed');
  assert.equal(ctx.jobs.read(id).result, undefined);
  assert.equal(ctx.jobs.kill(id), 'already-finished');
  console.log(JSON.stringify({ producerRetained, nativePid: native.pid, status: read.job.status, result: read.result }));
  assert.equal(producerRetained, false, 'settled job metadata must not retain the native producer hooks');
} finally {
  await ctx.fiber.dispose();
}
