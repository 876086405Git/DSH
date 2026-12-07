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
  classes = new Set();
  classList = {
    contains: s => this.className === s || this.classes.has(s),
    toggle: (s, on) => on ? this.classes.add(s) : this.classes.delete(s),
  };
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
  get parentNode() { return this.parent; }
  get lastElementChild() { return this.children.at(-1); }
  get nextElementSibling() { return this.parent.children[this.parent.children.indexOf(this) + 1]; }
  appendChild(el) { this.insertBefore(el, null); }
  replaceChild(fresh, old) { this.insertBefore(fresh, old); old.remove(); }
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

function canvas({ rowHeight = 50, initialHeights = {}, unpainted } = {}) {
  const chat = new Element();
  const observed = new Set(), samples = new Map();
  const posted = [], events = new EventTarget(), timers = new Map();
  let layouts = 0, nextTimer = 0;
  const heights = new Map(), observers = new Set(), frontFrames = [];
  const query = chat.querySelectorAll.bind(chat);
  chat.querySelectorAll = selector => selector === 'iframe[data-dsh-message]' ? frontFrames : query(selector);
  const height = el => {
    if (el.dataset.node !== unpainted?.node) return heights.get(el) ?? initialHeights[el.dataset.node] ?? rowHeight;
    return el.classList.contains('dsh-off') && el.style.contentVisibility !== 'visible' ? 160 : unpainted.height;
  };
  const start = i => chat.children.slice(0, i).reduce((y, row) => y + height(row), 0);
  const body = { get scrollHeight() { return start(chat.children.length); } };
  const document = {
    body, getElementById: () => chat, createElement() {
      const el = new Element();
      el.style = {};
      el.getBoundingClientRect = () => {
        layouts++;
        const top = start(chat.children.indexOf(el)) - w.scrollY, size = height(el);
        return { top, bottom: top + size, height: size };
      };
      return el;
    },
  };
  const w = {
    document, innerHeight: 200, scrollY: 0,
    MutationObserver: class { observe() {} },
    getComputedStyle: () => ({ getPropertyValue: () => '' }),
    ResizeObserver: class {
      constructor(callback) { this.callback = callback; }
      targets = new Set();
      observe(row) { this.targets.add(row); observers.add(this); }
      disconnect() { observers.delete(this); }
    },
    addEventListener: events.addEventListener.bind(events),
    removeEventListener: events.removeEventListener.bind(events),
    setTimeout(fn) { timers.set(++nextTimer, fn); return nextTimer; },
    clearTimeout(id) { timers.delete(id); },
    scrollTo({ top }) { w.scrollY = Math.max(0, Math.min(top, body.scrollHeight - w.innerHeight)); },
    customElements: { get: () => true },
    IntersectionObserver: class {
      constructor(fn) { this.fn = fn; }
      observe(row) { samples.set(row, this.fn); observed.add(row); }
      unobserve(row) { observed.delete(row); }
    },
    DshTavern: { postMessage(raw) { posted.push(JSON.parse(raw)); } },
  };
  if (unpainted) {
    let y = 0;
    Object.defineProperty(w, 'scrollY', {
      get() { y = Math.max(0, Math.min(y, body.scrollHeight - w.innerHeight)); return y; },
      set(value) { y = value; },
    });
  }
  function notifySize(row) {
    for (const o of [...observers]) if (o.targets.has(row) || o.targets.has(chat)) o.callback();
  }
  w.window = w;
  const script = fixture.page.match(/<script nonce="test">([\s\S]*)<\/script><\/body>/)[1];
  vm.runInNewContext(script, w);
  return {
    chat, observed, render: w.dsh.render, redraw: w.renderOneMessage, posted, events, w,
    get layouts() { return layouts; },
    intersect(row, seen) { samples.get(row)([{ target: row, isIntersecting: seen }]); },
    get waiting() { return observers.size; },
    queuedHeight() { return [...observers][0].callback; },
    resize(row, height) { heights.set(row, height); notifySize(row); },
    openFront(row) {
      const frame = { ownerDocument: document, parentNode: row, isConnected: true, hasAttribute: () => true };
      const style = {};
      Object.defineProperty(style, 'height', {
        get: () => height(row) + 'px',
        set: value => heights.set(row, parseInt(value, 10)),
      });
      frame.style = style;
      const doc = Object.assign(new EventTarget(), {
        body: { scrollHeight: height(row), getBoundingClientRect: () => ({ bottom: doc.body.scrollHeight }) },
        head: { insertBefore() {} }, createElement: () => ({}), querySelectorAll: () => [],
      });
      const inner = Object.assign(new EventTarget(), {
        document: doc, frameElement: frame, scrollY: 0, requestAnimationFrame: fn => fn(),
      });
      frame.contentDocument = doc;
      frame.contentWindow = inner;
      frontFrames.push(frame);
      w.dsh.openFront(inner);
      const resize = size => {
        const y = w.scrollY;
        doc.body.scrollHeight = size;
        inner.dispatchEvent(new Event('load')); // Runs the embedded document's real fit().
        if (w.scrollY !== y) events.dispatchEvent(new Event('scroll'));
        notifySize(row);
      };
      resize.input = name => inner.dispatchEvent(new Event(name));
      resize.close = () => {
        frontFrames.splice(frontFrames.indexOf(frame), 1);
        frame.isConnected = false;
        inner.dispatchEvent(new Event('pagehide'));
      };
      return resize;
    },
    flush() { const work = [...timers.values()]; timers.clear(); work.forEach(f => f()); },
  };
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

test('a replacement renderer restores the measured floor and offset after a scroll burst', () => {
  const list = Array.from({ length: 500 }, (_, i) => ({ ...fixture.expected[0][0], node: 'r' + i, mesid: i }));
  const old = canvas();
  old.render(list);
  assert.equal(old.w.scrollY, 24800); // An ordinary first draw still opens at the bottom.
  const before = old.layouts;
  for (let i = 0; i < 100; i++) {
    old.w.scrollY = 834 + i;
    old.events.dispatchEvent(new Event('scroll'));
  }
  old.flush();
  const reports = old.posted.filter(e => e.type === 'reading');
  assert.equal(reports.length, 1, 'coalesce 100 scroll positions into one bridge message');
  assert.equal(reports[0].node, 'r18');
  assert.equal(reports[0].top, -33);
  assert.ok(old.layouts - before <= 12, 'only probe the top visible floor');
  const fresh = canvas();
  fresh.render([{ ...list[0], node: 'new' }, ...list], reports[0]);
  assert.equal(fresh.posted.filter(e => e.type === 'reading').at(-1).top, -33);
  assert.equal(fresh.w.scrollY, 983, 'retain the floor when the prefix changes height');
  const missing = canvas();
  missing.render(list.slice(100), reports[0]);
  assert.equal(missing.w.scrollY, 19800);
  assert.equal(missing.posted.filter(e => e.type === 'reading').at(-1).node, null);

  old.w.scrollTo({ top: 99999 }); old.events.dispatchEvent(new Event('scroll')); old.flush();
  assert.equal(old.posted.filter(e => e.type === 'reading').at(-1).node, null);
  old.events.dispatchEvent(new Event('scroll')); old.flush();
  assert.equal(old.posted.filter(e => e.type === 'reading').length, 2);
  old.w.scrollY = 499; old.events.dispatchEvent(new Event('scroll'));
  old.events.dispatchEvent(new Event('pagehide')); old.flush();
  assert.equal(old.posted.filter(e => e.type === 'reading').length, 2);
});

test('a late height restores a deep card once unless the reader moves on', () => {
  const rows = Array.from({ length: 100 }, (_, i) => ({ ...fixture.expected[0][0], node: 'r' + i, mesid: i }));
  for (const cancel of [null, 'wheel', 'scroll', 'pagehide']) {
    const c = canvas();
    c.render(rows, { node: 'r30', top: -420 });
    assert.equal(c.w.scrollY, 1500);
    assert.equal(c.waiting, 1);
    const target = c.chat.children[30];
    c.resize(target, 150);
    assert.equal(c.w.scrollY, 1500);
    const queued = c.queuedHeight();
    if (cancel) {
      c.w.scrollY = 77;
      c.events.dispatchEvent(new Event(cancel));
    }
    c.resize(target, 930);
    queued(); // An already queued observer callback can outlive its listener.
    assert.equal(c.w.scrollY, cancel ? 77 : 1920);
    assert.equal(c.waiting, 0);
    c.w.scrollY = 100;
    c.resize(target, 1500);
    assert.equal(c.w.scrollY, 100);
  }
});

test('the restored row retains real layout until normal offscreen recycling resumes', () => {
  const c = canvas({ rowHeight: 1000, unpainted: { node: 'r1', height: 10000 } });
  c.w.innerHeight = 600;
  const rows = Array.from({ length: 4 }, (_, i) => ({ ...fixture.expected[0][0], node: 'r' + i, mesid: i }));
  c.render(rows, { node: 'r1', top: -7400 });
  const target = c.chat.children[1];
  assert.equal(c.w.scrollY, 8400);
  assert.equal(target.getBoundingClientRect().height, 10000);
  assert.equal(target.getBoundingClientRect().top, -7400);
  c.intersect(target, false); // Queued before the restore.
  assert.equal(target.classList.contains('dsh-off'), false);
  c.intersect(target, true);
  c.w.scrollTo({ top: Infinity });
  c.intersect(target, false);
  assert.equal(target.classList.contains('dsh-off'), true);
  assert.equal(target.getBoundingClientRect().height, 160);
});


test('a clamped restore follows growth below an unchanged floor', () => {
  const c = canvas({ initialHeights: { r0: 1000, r1: 250, r2: 160 } });
  c.w.innerHeight = 653;
  const rows = ['r0', 'r1', 'r2'].map((node, mesid) => ({ ...fixture.expected[0][0], node, mesid }));
  c.render(rows, { node: 'r1', top: -20 });
  const [, target, next] = c.chat.children;
  assert.equal(target.getBoundingClientRect().top, 243);
  assert.equal(c.waiting, 1);
  c.resize(next, 450);
  assert.equal(target.getBoundingClientRect().top, -20);
  assert.equal(c.waiting, 1, 'still inside the bottom-follow threshold for the next delayed resize');
  c.resize(next, 900);
  assert.equal(target.getBoundingClientRect().top, -20);
  assert.equal(c.w.scrollY, 1020);
  assert.equal(c.waiting, 0);
});

test('a front growing in stages does not take the reading position back to the bottom', () => {
  for (const userInput of [false, true]) {
    const c = canvas({ initialHeights: { r0: 1000, r1: 180, r2: 160 } });
    c.w.innerHeight = 600;
    const rows = ['r0', 'r1', 'r2'].map((node, mesid) => ({ ...fixture.expected[0][0], node, mesid }));
    c.render(rows, { node: 'r1', top: -800 });
    const target = c.chat.children[1], resizeFront = c.openFront(target);
    const pendingY = c.w.scrollY;
    resizeFront(450);
    assert.equal(c.w.scrollY, pendingY, 'an intermediate frame fit is not a reader scroll');
    assert.equal(c.waiting, 1);
    if (userInput) {
      c.events.dispatchEvent(new Event('wheel'));
      c.w.scrollTo({ top: 43 });
      c.events.dispatchEvent(new Event('scroll'));
    }
    resizeFront(1600);
    assert.equal(c.w.scrollY, userInput ? 43 : 1800);
    assert.equal(c.waiting, 0);
  }
});


test('redrawing the same floor hands the pending restore to its replacement', async () => {
  const c = canvas({ initialHeights: { r0: 1000, r1: 180, r2: 160 } });
  c.w.innerHeight = 600;
  const rows = ['r0', 'r1', 'r2'].map((node, mesid) => ({ ...fixture.expected[0][0], node, mesid }));
  c.render(rows, { node: 'r1', top: -800 });
  const old = c.chat.children[1], late = c.queuedHeight();
  await c.w.renderOneMessage(1);
  const fresh = c.chat.children[1];
  assert.notEqual(fresh, old);
  c.resize(fresh, 1600);
  late();
  assert.equal(c.waiting, 0);
  assert.equal(fresh.getBoundingClientRect().top, -800);
});

test('input in a mounted or newly opened front takes over pending reading recovery', () => {
  const rows = ['r0', 'r1', 'r2'].map((node, mesid) => ({ ...fixture.expected[0][0], node, mesid }));
  for (const existing of [false, true]) for (const input of ['wheel', 'touchstart', 'pointerdown', 'keydown']) {
    const c = canvas({ initialHeights: { r0: 1000, r1: 180, r2: 160 } });
    c.w.innerHeight = 600;
    c.render(rows);
    const row = c.chat.children[1];
    let front = existing ? c.openFront(row) : null;
    c.render(rows, { node: 'r1', top: -800 });
    if (!front) front = c.openFront(row);
    assert.equal(c.waiting, 1);
    front.input(input);
    assert.equal(c.waiting, 0, input + ' in a separate browsing context');
    c.w.scrollTo({ top: 43 });
    front(1600);
    assert.equal(c.w.scrollY, 43);
  }
});

test('retired front input leaves the current restore with its live browsing context', () => {
  const rows = ['r0', 'r1', 'r2'].map((node, mesid) => ({ ...fixture.expected[0][0], node, mesid }));
  const c = canvas({ initialHeights: { r0: 1000, r1: 180, r2: 160 } });
  c.w.innerHeight = 600;
  c.render(rows, { node: 'r1', top: -800 });
  const row = c.chat.children[1], retired = c.openFront(row), current = c.openFront(row);
  retired.close();
  retired.input('wheel');
  assert.equal(c.waiting, 1);
  current.input('keydown');
  assert.equal(c.waiting, 0);
});

test('display reconciliation transfers the pending offset only to the same node', () => {
  const rows = ['r0', 'r1', 'r2'].map((node, mesid) => ({ ...fixture.expected[0][0], node, mesid }));
  for (const keep of [true, false]) {
    const c = canvas({ initialHeights: { r0: 1000, r1: 180, r2: 160 } });
    c.w.innerHeight = 600;
    c.render(rows, { node: 'r1', top: -800 });
    const old = c.chat.children[1], late = c.queuedHeight();
    c.render([rows[0], { ...rows[1], node: keep ? 'r1' : 'other', html: '<p>display changed</p>' }, rows[2]]);
    const fresh = c.chat.children[1];
    assert.notEqual(old, fresh);
    assert.equal(c.waiting, keep ? 1 : 0);
    c.resize(fresh, 1600);
    late();
    assert.equal(c.waiting, 0);
    if (keep) assert.equal(fresh.getBoundingClientRect().top, -800);
  }
});
