// Real Cordis, local FS and JSON task store; the execution owner must stay unused.
import assert from 'node:assert/strict';
import test from 'node:test';
import { cp, mkdir, mkdtemp, rm, stat, symlink } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { ownerPrerequisites, createReceiptTask } from '../fixtures/companion-receipts-engine.mjs';

test('receipt runner rejects a different real filesystem installed by its original provider', async t => {
  const prerequisite = await ownerPrerequisites();
  assert.equal(prerequisite.blocked, undefined, prerequisite.blocked);
  const fixtureHome = await mkdtemp(join(prerequisite.parent, 'receipt-fs-owner-'));
  const base = join(prerequisite.prefix, 'node_modules/@deepseek-ai');
  const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')).href);
  const [{ Context }, { LocalFileSystem }, { Storage }, { JsonStorageBackend }, { DomainFacility }] =
    await Promise.all(['cordis', 'dsh-fs-local', 'dsh-storage', 'dsh-storage-json', 'dsh-storage-domain'].map(load));
  const ctx = new Context(), replacementCtx = new Context();
  new Storage(ctx);
  const backend = new JsonStorageBackend(join(fixtureHome, 'storage'));
  const unregister = ctx.storage.backend.register('json', backend);
  const facility = new DomainFacility(ctx, { backend: 'json' });
  let store;
  t.after(async () => {
    await store?.close();
    await facility.closeAll();
    unregister();
    await backend.close();
    await Promise.all([ctx.fiber.dispose(), replacementCtx.fiber.dispose()]);
    await rm(fixtureHome, { recursive: true, force: true });
  });
  const config = { cwd: fixtureHome, diffBasisMaxBytes: 1048576 };
  new LocalFileSystem(ctx, config);
  const replacement = new LocalFileSystem(replacementCtx, config);
  await mkdir(join(fixtureHome, 'documents'));

  // Resolve the unchanged bridge's package imports against the verified prefix.
  const source = fileURLToPath(new URL('../../bridge/dsh-go-bridge/', import.meta.url));
  const staged = join(fixtureHome, 'fixture-bridge');
  await mkdir(staged);
  await cp(join(source, 'lib'), join(staged, 'lib'), { recursive: true });
  await cp(join(source, 'package.json'), join(staged, 'package.json'));
  await symlink(join(prerequisite.prefix, 'node_modules'), join(staged, 'node_modules'), 'dir');
  const bridge = name => import(pathToFileURL(join(staged, 'lib/companion', name)).href);
  const [{ openCompanionTaskStore }, { createReceiptsToSheetRunner }] =
    await Promise.all([bridge('task-store.js'), bridge('receipts-to-sheet.js')]);
  store = await openCompanionTaskStore({ facility, fs: ctx.get('fs') });
  const body = await createReceiptTask({ store, fixtureHome }, 'replaced-filesystem');
  let executions = 0;
  const runner = createReceiptsToSheetRunner({ ctx, store, execution: {
    async openExecution() {
      executions++;
      assert.fail('a receipt with a replaced filesystem cannot acquire an execution owner');
    },
  } });
  store.attachRunner(runner);

  // Use the providing fiber's public setter, without unloading the runner.
  ctx.set('fs', replacement);
  await runner.wake(body.taskId);

  const snapshot = store.snapshot(body.taskId);
  assert.equal(snapshot.state, 'failed');
  assert.equal(snapshot.waitReason, 'filesystem_owner_changed');
  assert.deepEqual(snapshot.steps, []);
  assert.deepEqual(snapshot.artifacts, []);
  assert.equal(store.read(body.taskId).execution, null);
  assert.equal(executions, 0);
  await assert.rejects(stat(join(fixtureHome, 'documents', body.args.outputName)), { code: 'ENOENT' });
});
