// Run the generated canvas with counted DOM operations. Resize is delivered
// separately, the way the browser reports it after layout.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const { page, drafts } = JSON.parse(readFileSync(process.env.DSH_CANVAS_STREAM, 'utf8'));

test('a growing card keeps its draft, follows only at the bottom, and releases it on cancel', () => {
  let writes = 0, cardWrites = 0, frames = 0, reads = 0, scrolls = 0, height = 600;
  let resize, watching = false, onscreenScroll;
  class Element {
    children = [];
    dataset = {};
    attrs = {};
    classList = { contains: (name) => this.className === name };
    addEventListener() {}
    appendChild(el) { el.parent = this; this.children.push(el); }
    remove() { this.parent.children.splice(this.parent.children.indexOf(this), 1); }
    setAttribute(key, value) { this.attrs[key] = value; }
    getAttribute(key) { return this.attrs[key]; }
    set innerHTML(value) {
      if (value) writes++;
      if (/<style\b/i.test(value)) cardWrites++;
    }
    querySelectorAll(s) {
      return this.children.flatMap((el) => [...(s === '.' + el.className ? [el] : []), ...el.querySelectorAll(s)]);
    }
    querySelector(s) { return this.querySelectorAll(s)[0]; }
  }
  const chat = new Element();
  const w = {
    setTimeout, clearTimeout, innerHeight: 600, scrollY: 0,
    // A card theme may set scroll-behavior: smooth. Only an explicit
    // instant request updates the viewport in the same turn.
    scrollTo(options) {
      scrolls++;
      if (options.behavior === 'instant') this.scrollY = Math.min(options.top, height - this.innerHeight);
    },
    addEventListener(name, fn) { if (name === 'scroll') onscreenScroll = fn; },
    removeEventListener(name, fn) { if (name === 'scroll' && fn === onscreenScroll) onscreenScroll = null; },
    ResizeObserver: class {
      constructor(fn) { resize = fn; }
      observe() { watching = true; }
      disconnect() { watching = false; }
    },
    IntersectionObserver: class {},
    customElements: { get: () => true },
    document: {
      getElementById: () => chat,
      createElement(tag) { if (tag === 'iframe') frames++; return new Element(); },
      body: { get scrollHeight() { reads++; return height; } },
    },
  };
  w.window = w;
  const script = page.match(/<script nonce="test">([\s\S]*)<\/script><\/body>/)[1];
  vm.runInNewContext(script, w);
  let last, calls = 0;
  for (const draft of drafts) {
    if (draft === last) continue; // ValueNotifier / TavernCanvasView forward changed previews.
    last = draft;
    calls++;
    w.dsh.stream('speaker', draft);
  }
  assert.deepEqual({ calls, cardWrites, writes, frames, reads, scrolls },
    { calls: 1, cardWrites: 0, writes: 0, frames: 0, reads: 1, scrolls: 0 });
  assert.equal(chat.children.length, 1);
  assert.equal(watching, true);
  height = 800;
  resize();
  assert.equal(scrolls, 1);
  assert.equal(w.scrollY, 200);
  height = 1100; // Layout grows before the scroll event from scrollTo is delivered.
  onscreenScroll();
  resize();
  assert.equal(w.scrollY, 500);
  assert.equal(scrolls, 2);
  w.scrollY = 120; // Reader moves while the last programmatic scroll event is pending.
  resize(); // Resize can also beat delivery of the reader's scroll event.
  onscreenScroll();
  w.dsh.stream('speaker', '<p>文字</p>');
  resize();
  assert.equal(scrolls, 2);
  assert.equal(writes, 1);
  w.scrollY = 490; // Manually returning within the bottom threshold resumes following.
  onscreenScroll();
  height = 1300;
  resize();
  assert.equal(w.scrollY, 700);
  assert.equal(scrolls, 3);
  w.dsh.stream('', null);
  assert.equal(chat.children.length, 0);
  assert.equal(watching, false);
  assert.equal(onscreenScroll, null);
});
