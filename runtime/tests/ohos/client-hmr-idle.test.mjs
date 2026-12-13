// Actual pinned HMR, ClientModuleRegistry and Gateway with real files and Remote streams.
// Only the interval clock is controlled; no product branch or FS implementation is replaced.
import test from 'node:test';
import assert from 'node:assert/strict';
import { fixture, until } from './client-hmr-fixture.mjs';

test('1202 HMR: an empty-client minute has no timer wakes; first stream catches offline changes before its baseline', { timeout: 5000 }, async t => {
  const f = await fixture(t);
  const before = f.ctx.clientModules.graph().rev;
  await f.change();
  f.tick(60_000);
  assert.equal(f.fired(), 0, 'no browser subscribes, so there must be no periodic bundle polling');
  assert.equal(f.intervals(), 0);
  const live = await f.open();
  const fresh = f.ctx.clientModules.graph().rev;
  assert.notEqual(fresh, before, 'the first connection must reconcile offline writes');
  assert.equal(live.frames[0].graph.rev, fresh);
  assert.equal(f.intervals(), 1);
  await f.change();
  f.tick(500);
  const next = f.ctx.clientModules.graph().rev;
  assert.notEqual(next, fresh);
  await until(() => live.frames.some(frame => frame.type === 'rebuilt'), 'connected rebuild event missing');
  await live.close();
});

test('1202 HMR: two clients share one poller, last close pauses it and reconnect refreshes the graph', { timeout: 5000 }, async t => {
  const f = await fixture(t), first = await f.open(), second = await f.open();
  assert.equal(f.intervals(), 1);
  await first.close();
  f.tick(1000);
  assert.equal(f.fired(), 2, 'remaining client retains the original 500 ms cadence');
  await f.change(); f.tick(500);
  await until(() => second.frames.some(frame => frame.type === 'rebuilt'), 'remaining client lost HMR');
  await second.close();
  assert.equal(f.clients(), 0, 'both Remote streams and Peers were released');
  const closedAt = f.fired(), oldRev = f.ctx.clientModules.graph().rev;
  await f.change();
  f.tick(60_000);
  assert.equal(f.fired(), closedAt, 'last client close must stop periodic work');
  assert.equal(f.intervals(), 0);
  const again = await f.open();
  assert.notEqual(again.frames[0].graph.rev, oldRev);
  assert.equal(f.intervals(), 1);
  await f.dispose();
  const disposedAt = f.fired();
  f.tick(60_000);
  assert.equal(f.fired(), disposedAt);
  assert.equal(f.intervals(), 0, 'plugin disposal must retire the interval');
});
