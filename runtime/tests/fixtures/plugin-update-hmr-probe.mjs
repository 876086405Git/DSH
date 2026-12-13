import assert from 'node:assert/strict';
import { openUpdateRuntime } from './plugin-update-runtime.mjs';

const scenario = process.env.SCENARIO ?? 'disable-during-check';
assert(['disable-during-check', 'enable-during-check', 'enabled-control', 'disabled-control', 'restore-disabled'].includes(scenario));
const initialEnabled = !['disabled-control', 'enable-during-check'].includes(scenario);
const fixture = await openUpdateRuntime({ scenario, initialEnabled });
const { manager, name, origin } = fixture;
const result = { hmr: fixture.hmr !== undefined };
try {
  result.initial = await fixture.inventory();
  result.initialActive = fixture.activeVersion();
  const update = fixture.track(manager.updateBundle(name, '2.0.0', { registry: origin }));
  await fixture.enterCheck(update);
  if (['disable-during-check', 'enable-during-check', 'restore-disabled'].includes(scenario)) {
    const enabled = scenario === 'enable-during-check';
    result.toggle = await manager.setBundleEnabled(name, enabled);
    result.afterToggle = await fixture.inventory();
    result.activeAfterToggle = fixture.activeVersion();
    assert.equal(result.toggle.application, 'applied');
    assert.equal(result.activeAfterToggle, enabled ? '1.0.0' : undefined,
      'explicit selection change must affect the actual Loader entry');
  }
  fixture.releaseCheck();
  result.update = await update;
  result.final = await fixture.inventory();
  result.finalActive = fixture.activeVersion();
  console.log(JSON.stringify({ scenario, requests: fixture.requests, lifecycle: fixture.lifecycle,
    warnings: fixture.warnings, operations: fixture.operationEvents, result }, null, 2));
  assert.equal(result.update.result.application, scenario === 'restore-disabled' ? 'failed' : 'applied');
  if (scenario === 'restore-disabled') assert.equal(result.update.restore.application, 'applied');
  const version = scenario === 'restore-disabled' ? '1.0.0' : '2.0.0';
  const enabled = !['disable-during-check', 'restore-disabled', 'disabled-control'].includes(scenario);
  assert.equal(result.final.version, version);
  assert.equal(result.final.enabled, enabled);
  assert.equal(result.finalActive, enabled ? version : undefined,
    'live plugin state must agree with the preserved bundle selection and installed version');
  if (enabled) assert(fixture.lifecycle.some(row => row.event === 'start' && row.version === version));
  if (scenario !== 'restore-disabled') assert.deepEqual(fixture.warnings, []);
} finally {
  await fixture.dispose();
}
