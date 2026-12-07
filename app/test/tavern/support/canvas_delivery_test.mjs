import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CANVAS_PAGE, 'utf8');
const tag = '<script nonce="n0nce">';
const script = html.slice(html.lastIndexOf(tag)+tag.length, html.lastIndexOf('</script></body>'));
const [old, current] = JSON.parse(readFileSync(process.env.DSH_DELIVERIES, 'utf8'));

test('a command queued by the replaced document cannot run a listener in this document', async () => {
  const calls = [], messages = [];
  const w = { setTimeout, clearTimeout, customElements: { get: () => true }, IntersectionObserver: class {},
    document: { getElementById: () => ({ addEventListener() {} }) },
    DshTavern: { postMessage: raw => messages.push(JSON.parse(raw)) },
  };
  w.window = w;
  vm.createContext(w);
  vm.runInContext(script, w);
  w.eventOn('MESSAGE_RECEIVED', value => calls.push(value));
  const rejected = vm.runInContext(old, w);
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(calls, []);
  assert.equal(messages.some(m => m.type === 'ack' && m.eventId === 'event-6'), false);
  assert.equal(rejected, false);
  assert.equal(vm.runInContext(current, w), true);
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(calls, [7]);
  assert.deepEqual(messages.filter(m => m.type === 'ack').map(m => [m.eventId, m.page]), [['event-7', 7]]);
});

test('a queued command reports absence before the replacement page has installed its bridge', () => {
  const blank = {}; blank.window = blank;
  assert.equal(vm.runInNewContext(old, blank), false);
});
