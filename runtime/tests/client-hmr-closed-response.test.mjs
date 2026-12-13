// 0.3 removed SSE/Connection-wait responses. Exercise the replacement Remote
// generator's cancellation and teardown; these checks also pass without a patch.
import test from 'node:test';
import assert from 'node:assert/strict';
import { fixture } from './support/client-hmr-fixture.mjs';

test('a follow cancelled before iteration produces no baseline or retained subscriber', { timeout: 5000 }, async t => {
  const f = await fixture(t), controller = new AbortController();
  const stream = f.service.follow(controller.signal);
  const reason = new Error('cancelled before first read');
  controller.abort(reason);
  await assert.rejects(stream.next(), error => error === reason);
  await f.change();
  f.ctx.clientModules.rebuilt(f.id);
  assert.equal((await stream.next()).done, true);
});

test('a live follow receives rebuild and graph increments, then cancellation ends an idle read', { timeout: 5000 }, async t => {
  const f = await fixture(t), live = await f.open();
  const before = live.baseline.graph.rev;
  await f.change();
  f.ctx.clientModules.rebuilt(f.id);
  const fresh = f.ctx.clientModules.graph().rev;
  assert.notEqual(fresh, before);
  const rebuilt = await live.stream.next(), graph = await live.stream.next();
  assert.equal(rebuilt.value.type, 'rebuilt');
  assert.equal(rebuilt.value.id, f.id);
  assert.equal(graph.value.type, 'graph');
  assert.equal(graph.value.graph.rev, fresh);
  const waiting = live.stream.next();
  live.abort();
  assert.equal((await waiting).done, true);
  await f.change();
  f.ctx.clientModules.rebuilt(f.id);
  assert.equal((await live.stream.next()).done, true);
});

test('HMR-only disposal completes a pending follow while the registry remains usable', { timeout: 5000 }, async t => {
  const f = await fixture(t), live = await f.open();
  const waiting = live.stream.next();
  await f.disposeHmr();
  assert.equal((await waiting).done, true);
  assert.equal(f.ctx.get('pluginEvents'), undefined);
  await f.change();
  f.ctx.clientModules.rebuilt(f.id);
  assert.equal((await live.stream.next()).done, true);
});
