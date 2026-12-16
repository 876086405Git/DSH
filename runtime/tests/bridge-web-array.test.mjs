// Production page registration with modeled Cordis/WebServer lifetimes.
// Missing APIs are controlled in a Node VM; this is not a WebView run.
import assert from 'node:assert/strict';
import test from 'node:test';
import vm from 'node:vm';
import { apply } from '../bridge/dsh-go-bridge/lib/index.js';

function page(t, { missing = true } = {}) {
  const taps = new Set(), stops = [];
  const ctx = {
    webServer: {
      tapIndex(transform) { taps.add(transform); return () => taps.delete(transform); },
      register() { return () => {}; }, registerUpgrade() { return () => {}; },
    },
    on() {}, provide() {}, get() {},
    inject(deps, callback) { if (deps.every(name => (ctx.get(name) ?? ctx[name]) !== undefined)) callback(ctx); },
    effect(start) { const stop = start(); if (typeof stop === 'function') stops.push(stop); },
  };
  const dispose = () => { while (stops.length) stops.pop()(); };
  t.after(dispose);
  apply(ctx, { persist: false, guardRoutes: false });
  const context = vm.createContext({ AbortController, AbortSignal });
  const run = source => vm.runInContext(source, context);
  if (missing) run(`delete Array.prototype.toSorted; delete Array.prototype.toReversed;
    delete Array.prototype[Symbol.unscopables].toSorted; delete Array.prototype[Symbol.unscopables].toReversed;`);
  const render = html => [...taps].reduce((value, transform) => transform(value), html);
  const inject = (tail = '') => {
    for (const match of render(`<head>${tail}</head>`).matchAll(/<script>([\s\S]*?)<\/script>/g)) run(match[1]);
  };
  return { run, inject, render, dispose };
}

test('served head provides array copies before model and session panel scripts', t => {
  const p = page(t);
  p.inject('<script>globalThis.models = [].toSorted(); globalThis.tails = [9, 4, 1].toReversed();</script>');
  assert.deepEqual(Array.from(p.run('models')), []);
  assert.deepEqual(Array.from(p.run('tails')), [1, 4, 9]);
});

test('sorting and reversing return new arrays without mutating frozen input or equal-ranked items', t => {
  const p = page(t); p.inject();
  p.run(`globalThis.input = Object.freeze([{ id: 'first', rank: 2 }, { id: 'account', rank: 0 }, { id: 'second', rank: 2 }]);
    globalThis.sorted = input.toSorted((a, b) => a.rank - b.rank);
    globalThis.reversed = input.toReversed();`);
  assert.deepEqual(Array.from(p.run('sorted.map(x => x.id)')), ['account', 'first', 'second']);
  assert.deepEqual(Array.from(p.run('reversed.map(x => x.id)')), ['second', 'account', 'first']);
  assert.deepEqual(Array.from(p.run('input.map(x => x.id)')), ['first', 'account', 'second']);
  assert.notStrictEqual(p.run('input'), p.run('sorted'));
  assert.notStrictEqual(p.run('input'), p.run('reversed'));
  assert.strictEqual(p.run('input[0]'), p.run('sorted[1]'));
});

test('copies read indexed values, make holes explicit, and ignore iterators and array species', t => {
  const p = page(t); p.inject();
  p.run(`class Input extends Array {
      static get [Symbol.species]() { throw new Error('species must not run'); }
      [Symbol.iterator]() { throw new Error('iterator must not run'); }
    }
    globalThis.input = new Input(3); input[1] = 'b'; input[2] = 'a';
    globalThis.sorted = input.toSorted(); globalThis.reversed = input.toReversed();`);
  assert.deepEqual(Array.from(p.run('sorted')), ['a', 'b', undefined]);
  assert.deepEqual(Array.from(p.run('reversed')), ['a', 'b', undefined]);
  for (const name of ['sorted', 'reversed']) {
    assert.equal(p.run(`Object.getPrototypeOf(${name}) === Array.prototype`), true);
    assert.equal(p.run(`Object.hasOwn(${name}, 2)`), true);
  }
  assert.equal(p.run('Object.hasOwn(input, 0)'), false);
});

test('generic copies normalize length once and read reversing getters from the end', t => {
  const p = page(t); p.inject();
  p.run(`globalThis.reads = []; globalThis.input = {
    get length() { reads.push('length'); return '2.9'; },
    get 0() { reads.push(0); return 'b'; }, get 1() { reads.push(1); return 'a'; },
  }; globalThis.reversed = Array.prototype.toReversed.call(input);`);
  assert.deepEqual(Array.from(p.run('reversed')), ['a', 'b']);
  assert.deepEqual(Array.from(p.run('reads')), ['length', 1, 0]);
  p.run('reads.length = 0; globalThis.sorted = Array.prototype.toSorted.call(input)');
  assert.deepEqual(Array.from(p.run('sorted')), ['a', 'b']);
  assert.deepEqual(Array.from(p.run('reads')), ['length', 0, 1]);
  assert.deepEqual(Array.from(p.run('Array.prototype.toReversed.call("abc")')), ['c', 'b', 'a']);
  for (const name of ['toSorted', 'toReversed']) {
    for (const length of ['undefined', 'NaN', '-1', '-Infinity']) {
      assert.deepEqual(Array.from(p.run(`Array.prototype.${name}.call({ length: ${length} })`)), []);
    }
    for (const length of ['1n', 'Symbol("length")']) {
      assert.throws(() => p.run(`Array.prototype.${name}.call({ length: ${length} })`), error => error.name === 'TypeError');
    }
    assert.throws(() => p.run(`Array.prototype.${name}.call({ length: Infinity })`), error => error.name === 'RangeError');
  }
});

test('fallbacks preserve receiver, comparator and builtin method boundaries', t => {
  const p = page(t); p.inject();
  for (const [name, length] of [['toSorted', 1], ['toReversed', 0]]) {
    const descriptor = p.run(`Object.getOwnPropertyDescriptor(Array.prototype, '${name}')`);
    assert.equal(descriptor.configurable, true);
    assert.equal(descriptor.writable, true);
    assert.equal(descriptor.enumerable, false);
    assert.equal(descriptor.value.name, name);
    assert.equal(descriptor.value.length, length);
    assert.equal(Object.hasOwn(descriptor.value, 'prototype'), false);
    assert.equal(p.run(`Array.prototype[Symbol.unscopables]['${name}']`), true);
    for (const receiver of ['null', 'undefined']) {
      assert.throws(() => p.run(`Array.prototype.${name}.call(${receiver})`), error => error.name === 'TypeError');
    }
  }
  p.run('globalThis.lengthReads = 0; globalThis.invalid = { get length() { lengthReads++; return 0; } }');
  assert.throws(() => p.run('Array.prototype.toSorted.call(invalid, 1)'), error => error.name === 'TypeError');
  assert.equal(p.run('lengthReads'), 0);
  assert.throws(() => p.run('[1, 2].toSorted(() => { throw new Error("comparison failed"); })'), /comparison failed/);
  assert.deepEqual(Array.from(p.run(`(() => {
    const toSorted = 'outer sort', toReversed = 'outer reverse';
    with ([]) return [toSorted, toReversed];
  })()`)), ['outer sort', 'outer reverse']);
  p.run(`globalThis.receiverTypes = [];
    Object.defineProperty(Number.prototype, 'length', { get() {
      'use strict'; receiverTypes.push(typeof this); return 0;
    }});
    Array.prototype.toSorted.call(1); Array.prototype.toReversed.call(1);`);
  assert.deepEqual(Array.from(p.run('receiverTypes')), ['object', 'object']);
});

test('existing methods and repeated injections keep their original identity and descriptors', t => {
  const p = page(t, { missing: false });
  const before = p.run('Object.getOwnPropertyDescriptors(Array.prototype)');
  p.inject(); p.inject();
  const after = p.run('Object.getOwnPropertyDescriptors(Array.prototype)');
  for (const name of ['toSorted', 'toReversed']) assert.deepEqual(after[name], before[name]);
  p.run('delete Array.prototype.toSorted');
  p.inject();
  assert.equal(p.run('typeof [].toSorted'), 'function');
  assert.deepEqual(p.run('Object.getOwnPropertyDescriptor(Array.prototype, "toReversed")'), before.toReversed);
});

test('disposing the bridge removes its page transforms', t => {
  const p = page(t), html = '<html><head></head><body>content</body></html>';
  assert.notEqual(p.render(html), html);
  p.dispose();
  assert.equal(p.render(html), html);
});
