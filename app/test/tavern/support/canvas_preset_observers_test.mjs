import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CANVAS_PAGE, 'utf8');
const tag = '<script nonce="n0nce">';
const source = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));
const turn = () => new Promise(resolve => setImmediate(resolve));

function resources(id, revision, libraryVersion) {
  const label = id + revision;
  return {
    preset: { ref: { kind: 'current' }, source: { loadedPresetId: id }, version: label, raw: { extensions: {label} } },
    presetLibrary: {version: libraryVersion, presets: ['A','B'].map(key => ({id: key,name: 'Preset ' + key}))},
    regex: { rules: [{ source: 'preset', effective: true, enabled: true, raw: {
      id: 'rule-' + label, scriptName: label, findRegex: '/sample/g', replaceString: label, placement: [2], markdownOnly: true,
    } }] },
    characterData: {data: {name: 'Character ' + label}},
  };
}

async function canvas() {
  const calls = [];
  const w = vm.createContext({
    document: {getElementById: () => ({addEventListener() {}})}, customElements: {get: () => true},
    IntersectionObserver: class {}, setTimeout, clearTimeout,
    DshTavern: {postMessage: raw => calls.push(JSON.parse(raw))},
  });
  w.window = w;
  vm.runInContext(source, w);
  const reads = () => calls.filter(c => c.method === 'readPreset');
  function finish(call, label) {
    w.dsh.answer({id: call.id, ok: true, result: {ref: call.params.ref, version: label, raw: {extensions: {label}}}});
  }
  const ready = w.dsh.scripts.ready();
  const snapshot = calls.find(c => c.method === 'snapshot');
  w.dsh.answer({id: snapshot.id, ok: true, result: {
    messages: [], variables: [], lastSeq: 0, pathRevision: 'same', resourceRefs: resources('A',1,'lib1'),
  }});
  await ready;
  for (const call of reads()) finish(call, 'stored-1');
  await turn();
  let seq = 0;
  function update(refs) {
    w.dsh.scripts.deliver({kind: 'cache', seq: ++seq, delta: {
      baseRevision: 'same', newRevision: 'same', resourceRefs: refs,
    }});
  }
  function view() {
    let stored;
    try { stored = w.getPreset('Preset B').extensions.label; } catch (e) { stored = e.code; }
    return {
      current: w.getPreset('in_use').extensions.label,
      character: w.getCurrentCharacterName(),
      rule: w.getTavernRegexes({type: 'preset'})[0].script_name,
      formatted: w.formatAsTavernRegexedString('sample','ai_output','display'),
      stored,
    };
  }
  const seen = [];
  for (const name of ['OAI_PRESET_CHANGED_AFTER', 'SETTINGS_UPDATED']) {
    w.eventOn(name, () => seen.push({name, ...view()}));
  }
  return { w, seen, update, view, reads, finish };
}

test('switching the current preset publishes its rules and cache revision before notifying scripts', async () => {
  const { seen, update, view, reads, finish } = await canvas();
  const at = reads().length;
  update(resources('B',2,'lib2'));
  const observation = {current:'B2', character:'Character B2', rule:'B2', formatted:'B2', stored:'busy'};
  assert.deepEqual(seen, ['OAI_PRESET_CHANGED_AFTER','SETTINGS_UPDATED'].map(name => ({name,...observation})));
  const reload = reads().slice(at);
  assert.deepEqual(reload.map(c => c.params.ref.presetId), ['A','B']);
  for (const c of reload) finish(c, 'stored-2');
  await turn();
  assert.deepEqual(view(), {...observation, stored:'stored-2'});
});

test('a settings update for the same preset uses its new rules and keeps a valid stored value', async () => {
  const { seen, update, view, reads } = await canvas();
  const at = reads().length;
  update(resources('A',2,'lib1'));
  const next = {current:'A2', character:'Character A2', rule:'A2', formatted:'A2', stored:'stored-1'};
  assert.deepEqual(seen, [{name:'SETTINGS_UPDATED',...next}]);
  assert.deepEqual(view(), next);
  update(resources('A',2,'lib1'));
  assert.equal(seen.length, 1);
  assert.equal(reads().length, at);
});
