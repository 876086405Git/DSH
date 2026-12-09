import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CANVAS_PAGE, 'utf8');
const tag = '<script nonce="n0nce">';
const code = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));
const turn = () => new Promise(resolve => setImmediate(resolve));

function canvas() {
  const calls = [];
  const w = vm.createContext({
    document: { getElementById: () => ({ addEventListener() {} }) }, IntersectionObserver: class {},
    customElements: { get: () => true }, setTimeout, clearTimeout,
    DshTavern: { postMessage: json => calls.push(JSON.parse(json)) },
  });
  w.window = w;
  vm.runInContext(code, w);
  const messages = Array.from({ length: 8 }, (_, i) => ({
    ref: { chatId: 'chat', nodeId: 'n' + i }, messageId: i, swipes: [], data: {},
  }));
  let seq = 0;
  function answer(call, result) {
    w.dsh.answer({ id: call.id, ok: true, result });
  }
  function fail(call) {
    w.dsh.answer({ id: call.id, ok: false, error: { code: 'readFailed' } });
  }
  async function snapshot(version, ids) {
    const at = calls.length;
    if (seq) w.dsh.scripts.deliver({ kind: 'cache', seq, delta: {
      baseRevision: 'path-' + (seq-1), newRevision: 'path-' + seq, removedRefs: [messages.pop().ref],
    } });
    const ready = w.dsh.scripts.ready();
    const call = calls.slice(at).find(c => c.method === 'snapshot');
    assert.ok(call, 'expected a new snapshot');
    answer(call, {
      messages: messages.slice(), variables: [], pathRevision: 'path-' + seq, lastSeq: seq++,
      resourceRefs: { presetLibrary: { version, presets: ids.map(id => ({ id, name: 'name-' + id })) } },
    });
    await ready;
    return calls.slice(at).filter(c => c.method === 'readPreset');
  }
  function fill(call, text) {
    answer(call, { ref: call.params.ref, version: 'revision-' + text, raw: { extensions: { text } } });
  }
  return { w, calls, snapshot, fill, fail };
}

test('reloading the chat path reuses stored presets from the same library revision', async () => {
  const { w, snapshot, fill } = canvas();
  const ids = Array.from({ length: 40 }, (_, i) => 'p' + i);
  const first = await snapshot('library-1', ids);
  assert.equal(first.length, ids.length);
  for (const c of first) fill(c, c.params.ref.presetId);
  await turn();
  w.getPreset('name-p1').extensions.text = 'local edit';
  assert.equal(w.getPreset('name-p1').extensions.text, 'p1');
  assert.deepEqual(await snapshot('library-1', ids), []);
  const changed = await snapshot('library-2', ['p1', 'replacement']);
  assert.deepEqual(changed.map(c => c.params.ref.presetId), ['p1','replacement']);
  assert.throws(() => w.getPreset('name-p0'), { code: 'notFound' });
  assert.throws(() => w.getPreset('name-p1'), { code: 'busy' });
  for (const c of changed) fill(c, 'new-' + c.params.ref.presetId);
  await turn();
  assert.equal(w.getPreset('name-p1').extensions.text, 'new-p1');
});

test('a failed stored read retries the missing preset and keeps successful siblings', async () => {
  const { w, calls, snapshot, fill, fail } = canvas();
  const first = await snapshot('library-1', ['first','retry','last']);
  fill(first[0], 'one');
  fail(first[1]);
  fill(first[2], 'three');
  await turn();
  const at = calls.length;
  assert.throws(() => w.getPreset('name-retry'), { code: 'busy' });
  assert.throws(() => w.getPreset('name-retry'), { code: 'busy' });
  const retry = calls.slice(at).filter(c => c.method === 'readPreset');
  assert.deepEqual(retry.map(c => c.params.ref.presetId), ['retry']);
  assert.equal(w.getPreset('name-first').extensions.text, 'one');
  fill(retry[0], 'two');
  await turn();
  assert.equal(w.getPreset('name-retry').extensions.text, 'two');
});

test('a library without a revision continues to read stored values on a full reload', async () => {
  const { w, snapshot, fill } = canvas();
  for (const value of ['first', 'second']) {
    const reads = await snapshot(undefined, ['a']);
    assert.equal(reads.length, 1);
    fill(reads[0], value);
    await turn();
    assert.equal(w.getPreset('name-a').extensions.text, value);
  }
});

test('a late write reply is checked on the next reload without rereading other presets', async () => {
  const { w, calls, snapshot, fill } = canvas();
  for (const c of await snapshot('library-1', ['a','b'])) fill(c, 'first');
  await turn();

  const start = calls.length;
  const edit = w.replacePreset('name-a', { extensions: { text: 'my edit' } });
  const read = calls.slice(start).find(c => c.method === 'readPreset');
  assert.ok(read);
  fill(read, 'first');
  await turn();
  const write = calls.slice(start).find(c => c.method === 'replacePreset');
  assert.ok(write);

  for (const c of await snapshot('library-3', ['a','b'])) fill(c, 'newest');
  await turn();
  w.dsh.answer({ id: write.id, ok: true, result: {
    ref: write.params.ref, raw: write.params.raw, version: 'intermediate-write',
  } });
  await edit;
  const reconfirm = await snapshot('library-3', ['a','b']);
  assert.deepEqual(reconfirm.map(c => c.params.ref.presetId), ['a']);
  fill(reconfirm[0], 'newest');
  await turn();
  assert.equal(w.getPreset('name-a').extensions.text, 'newest');
  assert.equal(w.getPreset('name-b').extensions.text, 'newest');
});
