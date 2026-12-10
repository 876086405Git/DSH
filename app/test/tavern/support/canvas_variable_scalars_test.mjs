import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CANVAS_PAGE, 'utf8');
const script = html.slice(html.indexOf('>', html.lastIndexOf('<script nonce=')) + 1, html.lastIndexOf('</script></body>'));

async function canvas() {
  let finish;
  const writes = [];
  const chat = { children: [], addEventListener() {} };
  const w = {
    setTimeout, clearTimeout, addEventListener() {}, document: { getElementById: () => chat },
    customElements: { get: () => true }, IntersectionObserver: class {},
    DshTavern: { postMessage(text) {
      const { type, method, params, id } = JSON.parse(text);
      if (type !== 'call') return;
      const answer = (ok, value) => vm.runInContext('dsh.answer(' + JSON.stringify({
        id, ok, [ok ? 'result' : 'error']: value,
      }) + ')', w);
      if (method === 'snapshot') {
        queueMicrotask(() => answer(true, { pathRevision: 'r', variables: [
          { target: { scope: 'chat' }, version: 'v1', value: { kept: 'original' } },
        ] }));
        return;
      }
      assert.equal(method, 'replaceVariables');
      writes.push(params);
      finish = ok => answer(ok, ok ? { target: params.target, version: 'v2', value: params.value } :
        { code: 'revisionConflict', message: 'Changed.', committed: false });
    } },
  };
  w.window = w;
  vm.createContext(w);
  vm.runInContext(script, w);
  await w.dsh.scripts.ready();
  // Count page-side JSON operations on individual values, excluding the bridge envelope.
  vm.runInContext(
    'const encode=JSON.stringify,decode=JSON.parse;this.count={enc:0,dec:0};' +
    'function scalar(v){return v===null||["number","string","boolean"].includes(typeof v);}' +
    'JSON.stringify=function(v,...args){if(scalar(v))count.enc++;return encode.call(this,v,...args);};' +
    'JSON.parse=function(s,...args){const v=decode.call(this,s,...args);if(scalar(v))count.dec++;return v;};', w);
  return { w, writes, finish: ok => finish(ok) };
}

const plain = value => JSON.parse(JSON.stringify(value));

for (const method of ['insertVariables', 'insertOrAssignVariables']) {
  test(method + ' copies a flat set of script values without a JSON round trip per field', async () => {
    const { w, writes, finish } = await canvas();
    const values = Array.from({ length: 500 }, (_, i) => [i, '酒馆🏮' + i, i % 2 === 0, null][i % 4]);
    const fields = Object.fromEntries(values.map((v, i) => ['key' + i, v]));
    const options = ['moon', { color: 'blue' }];
    const edit = w[method]({ ...fields, options }, { type: 'chat' });
    options[1].color = 'red';
    const expected = { kept: 'original', ...fields, options: ['moon', { color: 'blue' }] };
    assert.deepEqual(writes.map(x => x.value), [expected]);
    assert.deepEqual(plain(w.getVariables({ type: 'chat' })), expected);
    finish(true);
    assert.deepEqual(plain(await edit), expected);
    assert.ok(w.count.enc < 10 && w.count.dec < 10,
      'single-value encodes: ' + w.count.enc + ', decodes: ' + w.count.dec);
  });
}

test('script input keeps JSON number and nested object semantics after a refused write', async () => {
  const { w, writes, finish } = await canvas();
  const input = { zero: -0, negative: -2.5, nan: NaN, plus: Infinity, minus: -Infinity, empty: '',
    off: false, none: null, skipped: undefined, boxed: new Number(7), tuple: [null, 2, { key: '雨' }] };
  const edit = w.insertOrAssignVariables(input, { type: 'chat' });
  const expected = { kept: 'original', ...plain(input) };
  assert.deepEqual(writes[0].value, expected);
  assert.deepEqual(plain(w.getVariables({ type: 'chat' })), expected);
  assert.equal(Object.is(w.getVariables({ type: 'chat' }).zero, -0), false);
  finish(false);
  await assert.rejects(edit, { code: 'revisionConflict' });
  assert.deepEqual(plain(w.getVariables({ type: 'chat' })), { kept: 'original' });
});

test('an unrepresentable script value fails before a native write', async () => {
  for (const value of [BigInt(3), Symbol('x'), () => 1]) {
    const { w, writes } = await canvas();
    await assert.rejects(w.insertOrAssignVariables({ value }, { type: 'chat' }));
    assert.equal(writes.length, 0);
    assert.deepEqual(plain(w.getVariables({ type: 'chat' })), { kept: 'original' });
  }
});
