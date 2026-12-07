import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const fixture = JSON.parse(readFileSync(process.env.DSH_CANVAS_DELTA, 'utf8'));

class Element {
  children = [];
  moves = 0;
  dataset = {};
  attrs = new Map();
  classList = { contains: (s) => this.className === s, toggle() {} };
  addEventListener() {}
  setAttribute(key, value) { this.attrs.set(key, value); }
  getAttribute(key) { return this.attrs.get(key); }
  get parentNode() { return this.parent; }
  replaceChild(fresh, old) {
    this.insertBefore(fresh, old);
    old.remove();
  }
  get firstElementChild() { return this.children[0]; }
  get firstChild() { return this.firstElementChild; }
  get lastElementChild() { return this.children.at(-1); }
  get nextElementSibling() { return this.parent.children[this.parent.children.indexOf(this) + 1]; }
  appendChild(el) { this.insertBefore(el, null); }
  insertBefore(el, before) {
    if (el.parent) el.moves++;
    el.remove();
    el.parent = this;
    this.children.splice(before ? this.children.indexOf(before) : this.children.length, 0, el);
  }
  remove() {
    if (this.parent) this.parent.children.splice(this.parent.children.indexOf(this), 1);
    this.parent = null;
  }
  querySelectorAll(selector) {
    return this.children.flatMap((el) => [
      ...(selector === '.' + el.className ? [el] : []), ...el.querySelectorAll(selector),
    ]);
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0]; }
}

function canvas() {
  const chat = new Element();
  const observed = new Set();
  const document = { body: {}, createElement: () => new Element(), getElementById: () => chat };
  const w = {
    document, setTimeout, clearTimeout, scrollTo() {},
    customElements: { get: () => true },
    IntersectionObserver: class {
      observe(row) { observed.add(row); }
      unobserve(row) { observed.delete(row); }
    },
    DshTavern: { postMessage() {} },
  };
  w.window = w;
  const script = fixture.page.match(/<script nonce="test">([\s\S]*)<\/script><\/body>/)[1];
  vm.runInNewContext(script, w);
  return { chat, observed, render: w.dsh.render, redraw: w.renderOneMessage };
}

test('full draw, append, reorder, edit, remove, empty and new path', () => {
  const { chat, render } = canvas();
  let retained;
  fixture.updates.forEach((update, i) => {
    render(update);
    const expected = fixture.expected[i];
    assert.deepEqual(chat.children.map((m) => [m.dataset.node, m.getAttribute('mesid'),
      m.getAttribute('ch_name'), m.querySelector('.mes_text').innerHTML]),
      expected.map((e) => [e.node, String(e.mesid), e.name, e.html]));
    if (i === 0) retained = chat.children[2];
    if (i >= 1 && i <= 3) assert.equal(chat.children.find((m) => m.dataset.node === 'node-13'), retained);
  });
});

test('removing or replacing an earlier row never detaches its surviving neighbours', () => {
  const { chat, observed, render } = canvas();
  const initial = fixture.expected[0];
  render(initial);
  const [, second, third] = chat.children;
  render({ length: 2, changes: [[0, 1, 0], [1, 2, 1]] });
  assert.deepEqual(chat.children.map((m) => m.moves), [0, 0]);
  assert.equal(chat.children[0], second);
  assert.equal(chat.children[1], third);

  render({ length: 2, changes: [[0, { ...initial[1], mesid: 0, html: '<p>Edited</p>' }]] });
  assert.notEqual(chat.children[0], second);
  assert.equal(chat.children[1], third);
  assert.equal(third.moves, 0);
  assert.deepEqual(observed, new Set(chat.children));
});


test('redrawing a renumbered tail row stops at its current source entry', async () => {
  const { chat, render, redraw } = canvas();
  let reads = 0;
  const rows = Array.from({ length: 500 }, (_, i) => ({
    node: 'n' + i, mesid: i, html: '<p>Floor ' + i + '</p>', name: 'Reader',
  }));
  const path = new Proxy(rows, {
    get(entries, key, target) {
      if (typeof key === 'string' && /^\d+$/.test(key)) reads++;
      return Reflect.get(entries, key, target);
    },
  });
  render(path);
  chat.lastElementChild.setAttribute('mesid', '900');
  reads = 0;
  for (let i = 0; i < 12; i++) {
    chat.lastElementChild.querySelector('.mes_text').innerHTML = 'temporary';
    await redraw(900);
    assert.equal(chat.lastElementChild.querySelector('.mes_text').innerHTML, rows.at(-1).html);
  }
  assert.ok(reads <= 24, 'redraw read ' + reads + ' source entries');
});

test('redrawing uses the displayed node after a replacement or an ambiguous input', async () => {
  const { chat, render, redraw } = canvas();
  const row = (node, mesid, html) => ({ node, mesid, html, name: '' });
  render([row('a', 10, '<p>A</p>'), row('b', 20, '<p>B</p>')]);
  chat.children[0].dataset.node = 'b';
  await redraw(10);
  assert.equal(chat.children[0].querySelector('.mes_text').innerHTML, '<p>B</p>');
  render([]);
  render([row('a', 0, '<p>first</p>'), row('a', 1, '<p>last</p>')]);
  await redraw(0);
  assert.equal(chat.children[0].querySelector('.mes_text').innerHTML, '<p>last</p>');
});


test('redrawing picks the last matching source even when it changes after render', async () => {
  const { chat, render, redraw } = canvas();
  const rows = [
    { node: 'a', mesid: 0, html: '<p>A</p>' },
    { node: 'b', mesid: 1, html: '<p>B</p>' },
    { node: 'c', mesid: 2, html: '<p>C</p>' },
  ];
  render(rows);
  rows[1] = { ...rows[1], node: 'a' };
  await redraw(0);
  assert.equal(chat.firstChild.querySelector('.mes_text').innerHTML, rows[1].html);
  rows[2].node = 'a';
  await redraw(0);
  assert.equal(chat.firstChild.querySelector('.mes_text').innerHTML, rows[2].html);
});
