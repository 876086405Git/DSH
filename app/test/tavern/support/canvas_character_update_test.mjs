import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CHARACTER_UPDATE_PAGE, 'utf8');
const script = html.slice(html.indexOf('>', html.lastIndexOf('<script nonce=')) + 1, html.lastIndexOf('</script></body>'));

function canvas() {
  let data = { name: 'Innkeeper', description: 'Original', creator: 'First', first_mes: 'Hello', extensions: {},
    personality: 'Patient' };
  let version = 1, sequence = 0, preset = 'A';
  const writes = [];
  const chat = { children: [], addEventListener() {} };
  const resources = () => ({
    characterData: { data: structuredClone(data), version: 'v' + version },
    preset: { ref: { kind: 'current' }, source: { loadedPresetId: preset }, version: preset },
  });
  const w = {
    setTimeout, clearTimeout, IntersectionObserver: class {}, customElements: { get: () => true },
    document: { getElementById: () => chat }, addEventListener() {},
    DshTavern: { postMessage(raw) {
      const { type, method, params, id } = JSON.parse(raw);
      if (type !== 'call') return;
      function answer(ok, value) {
        queueMicrotask(() => w.dsh.answer({ id, ok, [ok ? 'result' : 'error']: value }));
      }
      if (method === 'snapshot') {
        answer(true, { pathRevision: 'r', lastSeq: sequence, resourceRefs: resources() });
        return;
      }
      assert.equal(method, 'replaceCharacterData');
      assert.equal(params.characterId, 'keeper');
      writes.push(params);
      if (params.expectedVersion != null && params.expectedVersion !== 'v' + version) {
        answer(false, { code: 'revisionConflict', message: 'Character changed.', committed: false });
        return;
      }
      data = params.data;
      version++;
      answer(true, { id: 'keeper', name: data.name });
    } },
  };
  w.window = w;
  vm.createContext(w);
  vm.runInContext(script, w);
  return {
    w, writes, read: () => structuredClone(data),
    change(notify, nextPreset = preset, description = 'Saved elsewhere') {
      data = { ...data, description };
      version++;
      preset = nextPreset;
      if (notify) w.dsh.scripts.deliver({ kind: 'cache', seq: ++sequence, delta: {
        baseRevision: 'r', newRevision: 'r', resourceRefs: resources(),
      } });
    },
  };
}

for (const notify of [true, false]) {
  test('a suspended card edit preserves another saved description (delivery: ' + notify + ')', async () => {
    const { w, read, change, writes } = canvas();
    await w.dsh.scripts.ready();
    let enter, resume;
    const entered = new Promise(resolve => { enter = resolve; });
    const paused = new Promise(resolve => { resume = resolve; });
    let count = 0;
    const edit = w.updateCharacterWith('keeper', async card => {
      ++count;
      assert.equal(card.description, 'Original');
      enter();
      await paused;
      card.creator = 'Second';
    });
    await entered;
    change(notify);
    resume();
    await assert.rejects(edit, { code: 'revisionConflict', committed: false });
    assert.equal(count, 1);
    assert.equal(read().description, 'Saved elsewhere');
    assert.equal(read().creator, 'First');
    assert.ok(writes.length <= 1);
  });
}

test('an updater started by a preset-change listener reads the delivered card', async () => {
  const { w, read, change } = canvas();
  await w.dsh.scripts.ready();
  let edit;
  w.eventOn('OAI_PRESET_CHANGED_AFTER', () => {
    edit = w.updateCharacterWith('current', card => {
      card.creator = card.description;
    });
  });
  change(true, 'B');
  assert.ok(edit);
  await edit;
  assert.equal(read().creator, 'Saved elsewhere');
  assert.equal(read().description, 'Saved elsewhere');
});

test('two held resource changes give each listener the card from its own notification', async () => {
  const { w, read, change } = canvas();
  const seen = [], edits = [];
  w.eventOn('OAI_PRESET_CHANGED_AFTER', () => {
    edits.push(w.updateCharacterWith('keeper', card => {
      seen.push(card.description);
      card.creator = card.description;
    }));
  });
  const ready = w.dsh.scripts.ready();
  change(true, 'B', 'First change');
  change(true, 'C', 'Second change');
  await ready;
  const settled = await Promise.allSettled(edits);
  assert.deepEqual(seen, ['First change', 'Second change']);
  assert.deepEqual(settled.map(x => x.status), ['rejected', 'fulfilled']);
  assert.equal(settled[0].reason.code, 'revisionConflict');
  assert.equal(read().creator, 'Second change');
  assert.equal(read().description, 'Second change');
});

test('an early updater reads the versioned card before its first write', async () => {
  const { w, read, change, writes } = canvas();
  change(false);
  await w.updateCharacterWith('Innkeeper', card => ({ ...card, creator: card.description }));
  assert.equal(read().creator, 'Saved elsewhere');
  assert.equal(read().description, 'Saved elsewhere');
  assert.equal(writes.length, 1);
  assert.equal(writes[0].expectedVersion, 'v2');
});

test('uncontended edits can mutate or replace their view and retain unexposed card fields', async () => {
  for (const replacement of [false, true]) {
    const { w, read, writes } = canvas();
    await w.dsh.scripts.ready();
    const updated = await w.updateCharacterWith('keeper', card => {
      if (replacement) return { ...card, creator: 'Second' };
      card.creator = 'Second';
    });
    assert.equal(updated.creator, 'Second');
    assert.equal(read().creator, 'Second');
    assert.equal(read().personality, 'Patient');
    assert.equal(writes.length, 1);
    assert.equal(writes[0].expectedVersion, 'v1');
  }
});

test('an explicit character replacement still saves against the latest delivered version', async () => {
  const { w, read, change, writes } = canvas();
  await w.dsh.scripts.ready();
  change(true);
  await w.replaceCharacter('keeper', { creator: 'Second' });
  assert.equal(read().creator, 'Second');
  assert.equal(read().description, 'Saved elsewhere');
  assert.equal(writes[0].expectedVersion, 'v2');
});
