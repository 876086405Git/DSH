// Production head injection with real abort events and controlled page timers.
// API availability is modeled; these tests do not run Chromium or a WebView.
import assert from 'node:assert/strict';
import test from 'node:test';
import vm from 'node:vm';
import { injectPromiseWithResolvers } from '../bridge/dsh-go-bridge/lib/web-promise.js';

function page({ missing = true, reason = true } = {}) {
  class PageSignal extends AbortSignal {}
  if (!reason) Object.setPrototypeOf(PageSignal.prototype, EventTarget.prototype);
  for (const name of reason ? ['aborted', 'reason'] : ['aborted']) {
    Object.defineProperty(PageSignal.prototype, name, Object.getOwnPropertyDescriptor(AbortSignal.prototype, name));
  }
  if (missing) {
    for (const name of ['timeout', 'any']) Object.defineProperty(PageSignal, name, { value: undefined, configurable: true });
    Object.defineProperty(PageSignal.prototype, 'throwIfAborted', { value: undefined, configurable: true });
  }
  class PageController extends AbortController {
    constructor() { super(); Object.setPrototypeOf(this.signal, PageSignal.prototype); }
  }
  const timers = [];
  const context = vm.createContext({ AbortSignal: PageSignal, AbortController: PageController, DOMException,
    setTimeout(callback, milliseconds) { timers.push({ callback, milliseconds }); return timers.length; },
  });
  const run = source => vm.runInContext(source, context);
  const inject = (tail = '') => {
    const html = injectPromiseWithResolvers(`<html><head>${tail}</head><body></body></html>`);
    for (const match of html.matchAll(/<script>([\s\S]*?)<\/script>/g)) run(match[1]);
  };
  return { Signal: PageSignal, Controller: PageController, timers, run, inject };
}

test('the served head supports the connection RPC completion check before client modules start', () => {
  const p = page();
  p.inject('<script>globalThis.connection = new AbortController(); connection.signal.throwIfAborted(); globalThis.ready = true;</script>');
  assert.equal(p.run('ready'), true);
  const reason = { connection: 'closed' };
  p.run('connection').abort(reason);
  assert.throws(() => p.run('connection.signal.throwIfAborted()'), actual => actual === reason);
});

test('the served head supports browser timeout signals combined with their owner signal', () => {
  const p = page();
  p.inject('<script>globalThis.owner = new AbortController(); globalThis.probe = AbortSignal.any([owner.signal, AbortSignal.timeout(3000)]); probe.throwIfAborted();</script>');
  const signal = p.run('probe');
  assert.equal(signal.aborted, false);
  assert.equal(p.timers.length, 1);
  assert.equal(p.timers[0].milliseconds, 3000);
  let events = 0;
  signal.addEventListener('abort', () => { events++; });
  p.timers.shift().callback();
  assert.equal(signal.aborted, true);
  assert.equal(signal.reason.name, 'TimeoutError');
  assert.ok(signal.reason instanceof DOMException);
  assert.throws(() => signal.throwIfAborted(), actual => actual === signal.reason);
  p.run('owner').abort('later owner stop');
  assert.equal(signal.reason.name, 'TimeoutError');
  assert.equal(events, 1);
});

test('an owner cancellation keeps its original reason when the timeout later expires', () => {
  const p = page();
  p.inject();
  const owner = new p.Controller();
  const timeout = p.Signal.timeout(3000);
  const combined = p.Signal.any([owner.signal, timeout]);
  const reason = { request: 'cancelled' };
  owner.abort(reason);
  p.timers.shift().callback();
  assert.equal(combined.reason, reason);
  assert.equal(timeout.reason.name, 'TimeoutError');
});

test('zero timeouts remain asynchronous and long timeouts do not overflow page timers', () => {
  const p = page();
  p.inject();
  const zero = p.Signal.timeout(0);
  assert.equal(zero.aborted, false);
  assert.equal(p.timers[0].milliseconds, 0);
  p.timers.shift().callback();
  assert.equal(zero.reason.name, 'TimeoutError');
  const long = p.Signal.timeout(2147483657);
  assert.equal(p.timers[0].milliseconds, 2147483647);
  p.timers.shift().callback();
  assert.equal(long.aborted, false);
  assert.equal(p.timers[0].milliseconds, 10);
  p.timers.shift().callback();
  assert.equal(long.reason.name, 'TimeoutError');
});

test('fallback methods preserve WebIDL conversion and receiver boundaries', () => {
  const p = page();
  p.inject();
  p.Signal.timeout('2.8');
  assert.equal(p.timers.shift().milliseconds, 2);
  p.Signal.timeout(-0.8);
  assert.equal(p.timers.shift().milliseconds, 0);
  for (const value of [undefined, NaN, Infinity, -Infinity, -1, Number.MAX_SAFE_INTEGER + 1, 1n, Symbol('delay')]) {
    assert.throws(() => p.Signal.timeout(value), error => error.name === 'TypeError');
  }
  assert.throws(() => p.Signal.timeout(), error => error.name === 'TypeError');
  for (const value of [null, {}, { aborted: false }, { aborted: true, reason: 'forged' }]) {
    assert.throws(() => p.Signal.prototype.throwIfAborted.call(value), error => error.name === 'TypeError');
  }
  for (const [target, name, length] of [[p.Signal, 'timeout', 1], [p.Signal.prototype, 'throwIfAborted', 0]]) {
    const descriptor = Object.getOwnPropertyDescriptor(target, name);
    assert.equal(descriptor.enumerable, true);
    assert.equal(descriptor.configurable, true);
    assert.equal(descriptor.writable, true);
    assert.equal(descriptor.value.name, name);
    assert.equal(descriptor.value.length, length);
    assert.equal(Object.hasOwn(descriptor.value, 'prototype'), false);
  }
  const legacy = page({ reason: false });
  legacy.inject();
  const controller = new legacy.Controller();
  assert.equal(controller.signal.throwIfAborted(), undefined);
  controller.abort();
  assert.throws(() => controller.signal.throwIfAborted(), error => error.name === 'AbortError');
});

test('signals without native reasons do not interrupt the existing page bootstrap', () => {
  // Chromium 97 has aborted but no reason attribute; 98 added reason.
  const p = page({ reason: false });
  const owner = new p.Controller();
  assert.equal('reason' in owner.signal, false);
  p.inject();
  assert.equal(typeof p.Signal.any, 'function');
  const combined = p.Signal.any([owner.signal]);
  assert.equal(combined.aborted, false);
  owner.abort();
  assert.equal(combined.aborted, true);
});

test('existing browser methods and repeated injections retain their identity', () => {
  const p = page({ missing: false });
  const nativeTimeout = p.Signal.timeout, nativeThrow = p.Signal.prototype.throwIfAborted;
  const staticBefore = Object.getOwnPropertyDescriptor(p.Signal, 'timeout');
  const prototypeBefore = Object.getOwnPropertyDescriptor(p.Signal.prototype, 'throwIfAborted');
  p.inject(); p.inject();
  assert.equal(p.Signal.timeout, nativeTimeout);
  assert.equal(p.Signal.prototype.throwIfAborted, nativeThrow);
  assert.deepEqual(Object.getOwnPropertyDescriptor(p.Signal, 'timeout'), staticBefore);
  assert.deepEqual(Object.getOwnPropertyDescriptor(p.Signal.prototype, 'throwIfAborted'), prototypeBefore);
  assert.equal(p.timers.length, 0);
});
