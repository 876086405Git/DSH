// Actual 0.3 Remote service, registry and file changes. No SSE fallback exists.
import test from 'node:test';
import assert from 'node:assert/strict';
import { fixture } from './support/client-hmr-fixture.mjs';

test('an empty-subscriber minute has no timer wakes; the first baseline includes offline changes', { timeout: 5000 }, async t => {
  const f = await fixture(t), before = f.ctx.clientModules.graph().rev;
  await f.change();
  f.tick(60_000);
  t.diagnostic(JSON.stringify({ idleMinutePollCallbacks: f.fired(), intervals: f.intervals() }));
  assert.equal(f.fired(), 0);
  assert.equal(f.intervals(), 0);
  const live = await f.open();
  const fresh = f.ctx.clientModules.graph().rev;
  assert.notEqual(fresh, before);
  assert.equal(live.baseline.graph.rev, fresh);
  assert.equal(f.intervals(), 1);
  // No pre-baseline rebuild may be replayed after the newer baseline.
  const pending = live.stream.next();
  await f.change();
  f.tick(500);
  const next = f.ctx.clientModules.graph().rev;
  assert.notEqual(next, fresh);
  const rebuilt = await pending, graph = await live.stream.next();
  assert.equal(rebuilt.value.type, 'rebuilt');
  assert.equal(rebuilt.value.rev, f.ctx.clientModules.graph().entries[0].rev);
  assert.equal(graph.value.type, 'graph');
  assert.equal(graph.value.graph.rev, next);
  live.abort();
  assert.equal((await live.stream.next()).done, true);
});

test('two followers share one poller; last abort stops it even while the generator is paused', { timeout: 5000 }, async t => {
  const f = await fixture(t), first = await f.open(), second = await f.open();
  assert.equal(f.intervals(), 1);
  first.abort();
  f.tick(1000);
  assert.equal(f.fired(), 2);
  await f.change();
  f.tick(500);
  const rebuilt = await second.stream.next(), graph = await second.stream.next();
  assert.equal(rebuilt.value.type, 'rebuilt');
  assert.equal(graph.value.type, 'graph');
  assert.equal(graph.value.graph.rev, f.ctx.clientModules.graph().rev);
  second.abort();
  const stoppedAt = f.fired(), oldRev = f.ctx.clientModules.graph().rev;
  await f.change();
  f.tick(60_000);
  t.diagnostic(JSON.stringify({ callbacksAfterLastAbort: f.fired() - stoppedAt, intervals: f.intervals() }));
  assert.equal(f.fired(), stoppedAt, 'abort must not wait for the paused generator finally block');
  assert.equal(f.intervals(), 0);
  const again = await f.open();
  assert.notEqual(again.baseline.graph.rev, oldRev);
  assert.equal(again.baseline.graph.rev, f.ctx.clientModules.graph().rev);
  assert.equal(f.intervals(), 1);
  await again.stream.return();
  assert.equal(f.intervals(), 0, 'normal iterator return also stops polling');
  assert.equal((await first.stream.next()).done, true);
  assert.equal((await second.stream.next()).done, true);
});

test('HMR-only disposal retires the poller and an already-created lazy follow cannot restart it', { timeout: 5000 }, async t => {
  const f = await fixture(t), live = await f.open();
  const late = f.service.follow(new AbortController().signal);
  const waiting = live.stream.next();
  assert.equal(f.intervals(), 1);
  await f.disposeHmr();
  assert.equal((await waiting).done, true);
  assert.equal(f.intervals(), 0);
  const createdAt = f.created();
  await assert.rejects(late.next(), error =>
    error.code === 'INACTIVE_EFFECT' || /inactive context/.test(error.message));
  assert.equal(f.created(), createdAt, 'late iteration must not allocate a new interval');
  const stoppedAt = f.fired();
  f.tick(60_000);
  t.diagnostic(JSON.stringify({ callbacksAfterDispose: f.fired() - stoppedAt, intervals: f.intervals() }));
  assert.equal(f.fired(), stoppedAt);
  assert.equal(f.intervals(), 0);
});
