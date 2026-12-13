// Regression: a real Remote stream first reads after only the HMR plugin retires.
// The sole controlled subsystem is the interval clock; source modules are unmodified.
import test from 'node:test';
import assert from 'node:assert/strict';
import { fixture, until } from './client-hmr-fixture.mjs';

test('a stream admitted before HMR-only disposal must not recreate the poll timer on its first read', { timeout: 5000 }, async t => {
  const f = await fixture(t), live = await f.open();
  // Gateway prepares the real method while it is live, before its generator starts.
  const late = await f.prepare();
  const beforeDispose = f.intervals();
  await f.retireHmr();
  assert.equal(f.intervals(), 0, 'the normal HMR cleanup did retire its existing timer');
  await until(() => live.settled, 'active HMR stream survived plugin-only disposal');
  if (live.error) assert.ok(['gateway/cancelled', 'gateway/service-unavailable'].includes(live.error.code));
  const serviceRemoved = f.ctx.get('pluginEvents') === undefined;
  assert.equal(serviceRemoved, true);
  await assert.rejects(f.prepare(), { code: 'gateway/service-unavailable' });

  let lateResult, lateError, lateSettled = false;
  late.iterator.next().then(value => { lateResult = value; }, error => { lateError = error; })
    .finally(() => { lateSettled = true; });
  await until(() => lateSettled, 'captured HMR stream did not finish after plugin disposal');
  const afterLateDispatch = f.intervals();
  f.tick(5000);
  console.log(JSON.stringify({ scope: 'real Gateway Remote stream, HMR-only disposal, delayed first read; fake interval clock',
    beforeDispose, serviceRemoved, liveSettled: live.settled, lateDone: lateResult?.done,
    lateErrorCode: lateError?.code, lateErrorMessage: lateError?.message,
    afterLateDispatch, pollCallbacksAfterDispose: f.fired() }));
  assert.equal(afterLateDispatch, 0, 'late stream must not recreate a polling timer after plugin cleanup');
  assert.equal(f.fired(), 0, 'disposed HMR must not wake later');
  if (lateError) {
    // A captured method may reach Cordis's public inactive-context guard before yielding.
    assert.ok(['gateway/cancelled', 'gateway/service-unavailable', 'gateway/invocation-unavailable'].includes(lateError.code)
      || lateError.message === 'cannot get required service "clientModules" in inactive context',
      'late stream must end or explicitly report that its service context is unavailable');
  } else {
    assert.equal(lateResult.done, true, 'retired HMR must not emit a late baseline');
  }
  await live.close();
  await late.close();
  assert.equal(f.clients(), 0);
});
