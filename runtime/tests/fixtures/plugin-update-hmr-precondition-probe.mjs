import assert from 'node:assert/strict';
import { openUpdateRuntime } from './plugin-update-runtime.mjs';

const scenario = process.env.SCENARIO ?? 'normal-update';
assert(['newer-update', 'removed', 'normal-update', 'explicit-replace'].includes(scenario));
const fixture = await openUpdateRuntime({ scenario, holdCheck: scenario !== 'explicit-replace' });
const { manager, name, origin } = fixture;
const result = { hmr: fixture.hmr !== undefined };
try {
  result.initial = await fixture.inventory();
  let filesAfterChange;
  if (scenario === 'explicit-replace') {
    result.removeInitial = await manager.removeBundle(name);
    assert.equal(fixture.activeVersion(), undefined);
    result.installNewer = await manager.installBundle(`${name}@3.0.0`, {
      registry: origin, enabled: true, saveExact: true,
    });
    result.afterNewer = await fixture.inventory();
    result.activeAfterNewer = fixture.activeVersion();
    assert.equal(result.activeAfterNewer, '3.0.0');
    result.removeNewer = await manager.removeBundle(name);
    assert.equal(fixture.activeVersion(), undefined);
    result.installOlder = await manager.installBundle(`${name}@2.0.0`, {
      registry: origin, enabled: true, saveExact: true,
    });
  } else {
    const update = fixture.track(manager.updateBundle(name, '2.0.0', { registry: origin }));
    await fixture.enterCheck(update);
    if (scenario === 'newer-update') {
      result.newerUpdate = await manager.updateBundle(name, '3.0.0', { registry: origin });
      result.afterNewer = await fixture.inventory();
      result.activeAfterNewer = fixture.activeVersion();
      filesAfterChange = await fixture.snapshotFiles();
    } else if (scenario === 'removed') {
      result.removal = await manager.removeBundle(name);
      result.afterRemoval = await fixture.inventory();
      result.activeAfterRemoval = fixture.activeVersion();
      filesAfterChange = await fixture.snapshotFiles();
    }
    fixture.releaseCheck();
    result.update = await update;
  }
  result.final = await fixture.inventory();
  result.finalActive = fixture.activeVersion();
  const finalFiles = await fixture.snapshotFiles();
  console.log(JSON.stringify({ scenario, requests: fixture.requests, lifecycle: fixture.lifecycle,
    warnings: fixture.warnings, operations: fixture.operationEvents, result }, null, 2));
  assert.deepEqual(fixture.warnings, [], 'the minimal real profile must have no activation warnings');
  if (scenario === 'newer-update' || scenario === 'removed') {
    if (scenario === 'newer-update') {
      assert.equal(result.newerUpdate.result.application, 'applied');
      assert.equal(result.afterNewer.version, '3.0.0');
      assert.equal(result.afterNewer.enabled, true);
      assert.equal(result.activeAfterNewer, '3.0.0');
      assert.equal(result.final.version, '3.0.0', 'stale update must not downgrade a newer success');
      assert.equal(result.final.enabled, true);
      assert.equal(result.finalActive, '3.0.0');
      assert.equal(result.update.result.error.code, 'operation-error');
      assert.match(result.update.result.error.diagnostic, /changed while checking the update from 1\.0\.0/);
    } else {
      assert.equal(result.removal.application, 'applied');
      assert.equal(result.afterRemoval, undefined);
      assert.equal(result.activeAfterRemoval, undefined);
      assert.equal(result.final, undefined, 'stale update must not reinstall a removed bundle');
      assert.equal(result.finalActive, undefined);
      assert.equal(result.update.result.error.code, 'not-removable');
    }
    assert.equal(result.update.step, 'remove');
    assert.equal(result.update.result.application, 'failed');
    assert.equal(result.update.result.changed, false);
    assert.equal(result.update.result.packageResult, undefined);
    assert.equal(result.update.restore, undefined);
    assert.equal(fixture.requests.includes('/tar/2.0.0'), false, 'stale target must not be installed');
    assert.deepEqual(finalFiles, filesAfterChange, 'stale update must not rewrite the new manifest or lock files');
  } else if (scenario === 'normal-update') {
    assert.equal(result.update.result.application, 'applied');
    assert.equal(result.final.version, '2.0.0');
    assert.equal(result.final.enabled, true);
    assert.equal(result.finalActive, '2.0.0');
  } else {
    for (const step of ['removeInitial', 'installNewer', 'removeNewer', 'installOlder']) {
      assert.equal(result[step].application, 'applied', step);
    }
    assert.equal(result.afterNewer.version, '3.0.0');
    assert.equal(result.final.version, '2.0.0');
    assert.equal(result.final.enabled, true);
    assert.equal(result.finalActive, '2.0.0');
  }
} finally {
  await fixture.dispose();
}
