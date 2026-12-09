import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_REGEX_UPDATE_PAGE, 'utf8');
const script = html.slice(html.indexOf('>', html.lastIndexOf('<script nonce=')) + 1, html.lastIndexOf('</script></body>'));
const rule = id => ({ id, scriptName: id, placement: [2], findRegex: '/story/g', replaceString: id });

async function canvas() {
  const lists = { A: [rule('body')], B: [rule('heading'), rule('status')] };
  const revisions = { A: 1, B: 1 };
  let selected = 'A', seq = 0;
  const version = () => selected + '-' + revisions[selected];
  const resources = () => ({
    preset: { ref: { kind: 'current' }, source: { kind: 'current', loadedPresetId: selected }, version: version() },
    regex: { rules: lists[selected].map(raw => ({ source: 'preset', raw, enabled: true, effective: true })) },
  });
  const chat = { children: [], addEventListener() {} };
  const w = {
    setTimeout, clearTimeout, IntersectionObserver: class {}, customElements: { get: () => true },
    document: { getElementById: () => chat }, addEventListener() {},
    DshTavern: { postMessage(raw) {
      const { type, id, method, params } = JSON.parse(raw);
      if (type !== 'call') return;
      const answer = (ok, value) => {
        const copy = structuredClone(value);
        queueMicrotask(() => w.dsh.answer({ id, ok, [ok ? 'result' : 'error']: copy }));
      };
      if (method === 'snapshot') {
        answer(true, { pathRevision: 'r', lastSeq: seq, resourceRefs: resources() });
        return;
      }
      assert.deepEqual(params.target, { kind: 'preset', preset: { kind: 'current' } });
      if (method === 'readTavernRegexesForWrite') {
        answer(true, { version: version(), items: lists[selected].map(raw => ({ raw })) });
        return;
      }
      assert.equal(method, 'replaceTavernRegexes');
      if (params.expectedVersion !== version()) {
        answer(false, { code: 'revisionConflict', message: 'The current preset changed.', committed: false });
        return;
      }
      lists[selected] = params.items.map(item => item.raw);
      revisions[selected]++;
      answer(true, { version: version() });
    } },
  };
  w.window = w;
  vm.createContext(w);
  vm.runInContext(script, w);
  await w.dsh.scripts.ready();
  function publish() {
    w.dsh.scripts.deliver({ kind: 'cache', seq: ++seq, delta: {
      baseRevision: 'r', newRevision: 'r', resourceRefs: resources(),
    } });
  }
  return { w, lists, select(id, notify) { selected = id; if (notify) publish(); },
    append(id) { lists[selected].push(rule(id)); revisions[selected]++; publish(); } };
}

function editLater(w) {
  let resume;
  const paused = new Promise(resolve => { resume = resolve; });
  const result = w.updateTavernRegexesWith(async list => {
    assert.deepEqual(Array.from(list, r => r.id), ['body']);
    await paused;
    list[0].replace_string = 'edited body';
  }, { type: 'preset' });
  return { resume, result };
}

for (const notify of [false, true]) {
  test('a pending regex edit keeps the newly selected preset intact (notified: ' + notify + ')', async () => {
    const { w, lists, select } = await canvas();
    const edit = editLater(w);
    select('B', notify);
    edit.resume();
    await assert.rejects(edit.result, { code: 'revisionConflict' });
    assert.deepEqual(lists.A, [rule('body')]);
    assert.deepEqual(lists.B, [rule('heading'), rule('status')]);
  });
}

test('a concurrent edit of the same working preset keeps its new rule', async () => {
  const { w, lists, append } = await canvas();
  const edit = editLater(w);
  append('footer');
  edit.resume();
  await assert.rejects(edit.result, { code: 'revisionConflict' });
  assert.deepEqual(lists.A, [rule('body'), rule('footer')]);
});

test('an uncontended updater can edit its input in place', async () => {
  const { w, lists } = await canvas();
  const edit = editLater(w);
  edit.resume();
  const kept = await edit.result;
  assert.equal(kept[0].replace_string, 'edited body');
  assert.equal(lists.A[0].replaceString, 'edited body');
  assert.deepEqual(lists.B, [rule('heading'), rule('status')]);
});

test('an update started by a preset-change listener never copies the previous preset into the new one', async () => {
  const { w, lists, select } = await canvas();
  let result;
  w.eventOn('OAI_PRESET_CHANGED_AFTER', () => {
    result = w.updateTavernRegexesWith(list => list, { type: 'preset' }).catch(error => {
      assert.equal(error.code, 'revisionConflict');
    });
  });
  select('B', true);
  assert.ok(result);
  await result;
  assert.deepEqual(lists.B.map(raw => raw.id), ['heading', 'status']);
});

test('an explicit replacement still writes the current preset', async () => {
  const { w, lists, select } = await canvas();
  select('B', true);
  await w.replaceTavernRegexes([{ id: 'new', script_name: 'New', find_regex: '/line/g' }], { type: 'preset' });
  assert.deepEqual(lists.B.map(raw => raw.id), ['new']);
  assert.deepEqual(lists.A, [rule('body')]);
});
