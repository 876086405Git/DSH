import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_HEIGHT_PAGE, 'utf8');
const script = html.match(/<script nonce="n0nce">([\s\S]*?)<\/script>/)[1];

test('an empty island reports its first height once after its reporter runs, then reports changes', () => {
  const sent = [], callbacks = [];
  let height = 0;
  const box = { getBoundingClientRect: () => ({ height }) };
  const w = {
    document: { getElementById: () => box, addEventListener(_, fn) { callbacks.push(fn); } },
    addEventListener(_, fn) { callbacks.push(fn); },
    setTimeout(fn) { callbacks.push(fn); },
    TavernIsland: { postMessage: m => sent.push(m) },
    ResizeObserver: class { constructor(fn) { callbacks.push(fn); } observe() {} },
  };
  w.window = w;
  vm.runInNewContext(script, w);
  assert.deepEqual(sent, []);
  callbacks.forEach(fn => fn());
  assert.deepEqual(sent.map(m => JSON.parse(m).height), [0]);
  height = 36;
  callbacks.forEach(fn => fn());
  height = 0;
  callbacks.forEach(fn => fn());
  assert.deepEqual(sent.map(m => JSON.parse(m).height), [0, 36, 0]);
});
