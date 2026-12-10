import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const fixtures = JSON.parse(readFileSync(process.env.DSH_ISLAND_DOCUMENTS, 'utf8'));

test('empty cards report zero once and mark later changes with the same document id', () => {
  for (const fixture of fixtures) {
    const callbacks = [], reports = [], updates = [];
    let height = 0;
    const box = { getBoundingClientRect: () => ({ height }) };
    const w = {
      document: { getElementById: () => box, addEventListener(_, fn) { callbacks.push(fn); } },
      addEventListener(_, fn) { callbacks.push(fn); },
      setTimeout(fn) { callbacks.push(fn); },
      ResizeObserver: class { constructor(fn) { callbacks.push(fn); } observe() {} },
      TavernIsland: { postMessage(m) { reports.push(JSON.parse(m)); } },
      dshStoryUpdate: story => updates.push(story.latest),
    };
    w.window = w;
    const context = vm.createContext(w);
    const script = fixture.html.match(/<script nonce="n0nce">([\s\S]*?)<\/script>/)[1];
    vm.runInContext(script, context);
    assert.equal(reports.length, 0);
    for (const next of [0, 0, 36, 0]) {
      height = next;
      callbacks.forEach(fn => fn());
    }
    assert.deepEqual(reports, [0, 36, 0].map(h => ({ type: 'height', page: fixture.page, height: h })));
    for (const message of fixtures) vm.runInContext(message.update, context);
    assert.deepEqual(updates, [fixture.page]);
  }
});
