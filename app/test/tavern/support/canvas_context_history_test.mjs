import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CANVAS_PAGE, 'utf8');
const tag = '<script nonce="n0nce">';
const script = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));

async function canvas(rows) {
  const messages = rows.map((row, id) => ({
    ref: { chatId: 'chat', nodeId: 'node-' + id }, messageId: id, role: 'assistant', ...row,
  }));
  const host = {
    setTimeout, clearTimeout, document: { getElementById: () => ({ addEventListener() {} }) },
    customElements: { get: () => true }, IntersectionObserver: class {},
    DshTavern: { postMessage(raw) {
      const { id, method } = JSON.parse(raw);
      if (method === 'snapshot') queueMicrotask(() => host.dsh.answer({
        id, ok: true, result: { messages: structuredClone(messages), lastSeq: 0, pathRevision: 'r' },
      }));
    } },
  };
  host.window = host;
  vm.createContext(host);
  vm.runInContext(script, host);
  await host.dsh.scripts.ready();
  return host;
}

test('reading one ST row keeps long bodies and swipe texts out of the JSON copy', async () => {
  const text = 'long-body-' + 'x'.repeat(4096);
  const rows = Array.from({ length: 20 }, (_, id) => ({
    name: 'reader', message: text + id, swipes: [{ text: text + id }, { text: text + 'alternative' }],
  }));
  const host = await canvas(rows);
  host.serializedBodies = 0;
  vm.runInContext(`
    const stringify = JSON.stringify;
    JSON.stringify = function (...args) {
      const json = stringify.apply(this, args);
      if (json && json.includes('long-body-')) serializedBodies++;
      return json;
    };
  `, host);
  const history = host.SillyTavern.getContext().chat;
  assert.equal(history.length, 20);
  assert.equal(history[19].mes, text + 19);
  assert.deepEqual(Array.from(history[19].swipes), [text + 19, text + 'alternative']);
  assert.equal(host.serializedBodies, 0);
});

test('separate reads have independent arrays, variables, swipe data and extras', async () => {
  const host = await canvas([{
    name: 'reader', message: 'first', extra: { nested: [1] },
    swipes: [{ text: 'first', data: { flags: [1] } }, { text: 'second', data: { flags: [2] } }],
  }]);
  const ctx = host.SillyTavern.getContext();
  const history = ctx.chat;
  const initial = JSON.stringify(history);
  history[0].mes = 'changed';
  history[0].swipes[0] = 'changed';
  history[0].variables[0].flags.push(3);
  history[0].extra.nested.length = 0;
  history.push({});
  assert.equal(JSON.stringify(ctx.chat), initial);
});

test('missing fields, explicit nulls and unusual swipe text retain their JSON shape and order', async () => {
  const host = await canvas([
    {},
    { name: null, message: null, swipes: [] },
    { message: '', swipes: [{}, { text: null }, { text: ['value'] }, { text: 0 }] },
  ]);
  const ctx = host.SillyTavern.getContext();
  const [missing, nullable, unusual] = ctx.chat;
  assert.deepEqual(Object.keys(missing), ['is_user', 'is_system', 'extra', 'swipe_id', 'variables']);
  assert.deepEqual(Object.keys(nullable), ['name', 'is_user', 'is_system', 'mes', 'extra', 'swipe_id', 'variables']);
  assert.equal(nullable.mes, null);
  assert.deepEqual(Object.keys(unusual), ['is_user', 'is_system', 'mes', 'extra', 'swipe_id', 'variables', 'swipes']);
  assert.equal(unusual.mes, '');
  assert.equal(JSON.stringify(unusual.swipes), '[null,null,["value"],0]');
  assert.ok(Object.hasOwn(unusual.swipes, 0));
  unusual.swipes[2].push('changed');
  assert.equal(JSON.stringify(ctx.chat[2].swipes[2]), '["value"]');
});
