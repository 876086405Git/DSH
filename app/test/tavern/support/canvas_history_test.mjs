import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_HISTORY_PAGE, 'utf8');
const tag = '<script nonce="n0nce">';
const program = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));

class Element extends EventTarget {
  children = [];
  dataset = {};
  attrs = {};
  style = {};
  classes = new Set();
  classList = {
    contains: name => this.className === name || this.classes.has(name),
    toggle: (name, on) => on ? this.classes.add(name) : this.classes.delete(name),
  };
  setAttribute(k, v) { this.attrs[k] = v; }
  getAttribute(k) { return this.attrs[k]; }
  get firstElementChild() { return this.children[0]; }
  get firstChild() { return this.firstElementChild; }
  get lastElementChild() { return this.children.at(-1); }
  get nextElementSibling() { return this.parentNode.children[this.parentNode.children.indexOf(this) + 1]; }
  insertBefore(child, before) {
    child.remove();
    this.children.splice(before ? this.children.indexOf(before) : this.children.length, 0, child);
    child.parentNode = this;
  }
  appendChild(child) { this.insertBefore(child, null); }
  remove() {
    if (this.parentNode) this.parentNode.children.splice(this.parentNode.children.indexOf(this), 1);
    this.parentNode = null;
  }
  querySelectorAll(s) { return this.children.flatMap(c => [...(s === '.' + c.className ? [c] : []), ...c.querySelectorAll(s)]); }
  querySelector(s) { return this.querySelectorAll(s)[0]; }
}

function canvas({ estimatedRowHeight, clampPage = false } = {}) {
  const chat = new Element(), older = new Element(), sent = [];
  older.hidden = true;
  let measurements = 0, observer;
  const samples = new Map();
  // The fake layout gives every row its markup as a height, so edits and
  // prepends shift later rows. No browser-provided scroll anchoring is used.
  const height = row => {
    const actual = Number(row.querySelector('.mes_text').innerHTML);
    return row.classList.contains('dsh-off') && row.style.contentVisibility !== 'visible' && actual === estimatedRowHeight
      ? 160 : actual;
  };
  const buttonHeight = () => older.hidden ? 0 : 32;
  const inset = () => parseFloat(body.style.paddingTop) || 0;
  const top = row => inset() + buttonHeight() + chat.children.slice(0, chat.children.indexOf(row)).reduce((h, e) => h + height(e), 0);
  const body = { style: {}, get scrollHeight() { return inset() + buttonHeight() + chat.children.reduce((h, e) => h + height(e), 0); } };
  const document = {
    body, getElementById: id => id === 'chat' ? chat : id === 'dsh-older' ? older : null,
    createElement() {
      const e = new Element();
      e.getBoundingClientRect = () => {
        measurements++;
        const y = top(e) - w.scrollY;
        return { top: y, bottom: y + height(e), height: height(e) };
      };
      return e;
    },
  };
  const w = {
    document, innerHeight: 200, scrollY: 0, scrollX: 0, setTimeout, clearTimeout,
    scrollTo(x, y) { this.scrollY = Math.max(0, Math.min(typeof x === 'object' ? x.top : y, body.scrollHeight - this.innerHeight)); },
    customElements: { get: () => true },
    IntersectionObserver: class {
      constructor(callback) { observer = callback; }
      observe(row) { samples.set(row, (samples.get(row) ?? 0) + 1); } unobserve() {}
    },
    DshTavern: { postMessage: s => sent.push(JSON.parse(s)) },
  };
  if (clampPage) {
    // A fresh offscreen row has no remembered size. Removing the temporary
    // layout override reduces the scroll range before the next observation.
    let y = 0;
    Object.defineProperty(w, 'scrollY', {
      get() { y = Math.max(0, Math.min(y, body.scrollHeight - w.innerHeight)); return y; },
      set(value) { y = value; },
    });
  }
  w.window = w;
  vm.runInNewContext(program, w);
  return { w, chat, older, top, sent, measures: () => measurements, samples, observe: (target, isIntersecting) => observer([{ target, isIntersecting }]) };
}
const floors = (n, start = 0) => Array.from({ length: n }, (_, i) =>
  ({ node: 'floor-' + (start + i), mesid: start + i, html: String(40 + (i % 3) * 10) }));

test('history requests are explicit, single-flight, and stop at the oldest page', () => {
  const { w, chat, older, sent, top, measures } = canvas();
  const path = floors(527);
  w.dsh.render(path.slice(-60));
  w.dsh.setOlder(true);
  let requests = 0;
  for (let n = 60; n < path.length; n += 60) {
    w.scrollY = 42;
    const anchor = chat.firstChild, before = top(anchor) - w.scrollY, reads = measures();
    older.dispatchEvent(new Event('click'));
    older.dispatchEvent(new Event('click'));
    assert.equal(sent.filter(x => x.type === 'older').length, ++requests);
    w.dsh.render(path.slice(-Math.min(path.length, n + 60)));
    w.dsh.setOlder(n + 60 < path.length, 0, true);
    assert.ok(chat.children.includes(anchor));
    assert.equal(top(anchor) - w.scrollY, before);
    assert.ok(measures() - reads <= 28, 'anchor geometry grows logarithmically with loaded floors');
  }
  assert.equal(chat.children.length, 527);
  assert.ok(older.hidden);
  older.dispatchEvent(new Event('click'));
  assert.equal(sent.filter(x => x.type === 'older').length, 8);
  assert.deepEqual(chat.children.map(e => e.dataset.node), path.map(e => e.node));
});

test('a stored reply does not pull a reader near the end of the draft to the bottom', () => {
  const { w } = canvas({ clampPage: true });
  const path = floors(12);
  w.dsh.render(path);
  const start = w.scrollY;
  w.dsh.stream('speaker', '50');
  assert.equal(w.scrollY, start);
  w.dsh.stream('speaker', '900');
  w.scrollTo(0, start + 850);
  w.dsh.render([...path, { node: 'reply', mesid: 12, html: '1100' }]);
  assert.equal(w.scrollY, start + 850);
});

test('changing an earlier height, replacing the viewed floor, switching branch and following bottom', () => {
  const { w, chat, top, measures } = canvas();
  const path = floors(517);
  w.dsh.render(path);
  const row = chat.children[200];
  w.scrollY = top(row) + 14;
  const before = measures();
  const edited = path.map((e, i) => i === 19 ? { ...e, html: '8000' } : e);
  w.dsh.render(edited);
  assert.equal(top(row) - w.scrollY, -14);
  const swipe = edited.map((e, i) => i === 200 ? { ...e, node: 'alternate', html: '95' } : e);
  w.dsh.render(swipe);
  assert.equal(top(chat.children[200]) - w.scrollY, -14);
  const branch = [...swipe.slice(0, 140), ...floors(300, 600)];
  w.dsh.render(branch);
  assert.equal(top(chat.children[200]) - w.scrollY, -14);
  assert.ok(measures() - before < 45);
  w.scrollTo(0, Infinity);
  w.dsh.render([...branch, ...floors(1, 999)]);
  assert.equal(w.scrollY + w.innerHeight, w.document.body.scrollHeight);
});

test('a swipe from deep inside a tall card to a short alternate keeps that alternate in view', () => {
  const { w, chat, top } = canvas();
  const path = floors(520);
  path[240] = { ...path[240], html: '12000' };
  w.dsh.render(path);
  w.scrollY = top(chat.children[240]) + 8200;
  const next = path.slice();
  next[240] = { ...path[240], node: 'short-alternate', html: '72' };
  w.dsh.render(next);
  const newTop = top(chat.children[240]) - w.scrollY;
  assert.ok(newTop >= 0 && newTop < w.innerHeight, String(newTop));
});

test('a changed floor keeps readable content below the overlaid header', () => {
  for (const [inset, offset, newHeight, expected] of [
    [72, -8200, 60, 72], [72, -45, 100, 72], [72, -45, 117, 72],
    [72, -45, 118, -45], [72, -8200, 10000, -8200], [0, -8200, 60, 0],
  ]) {
    const { w, chat, top } = canvas({ clampPage: true });
    const rows = floors(90);
    rows[40] = { ...rows[40], html: '12000' };
    w.dsh.setOlder(true, inset);
    w.dsh.render(rows);
    w.scrollY = top(chat.children[40]) - offset;
    const alternate = [...rows];
    alternate[40] = { ...rows[40], node: 'changed', html: String(newHeight) };
    w.dsh.render(alternate);
    const rect = chat.children[40].getBoundingClientRect();
    assert.equal(rect.top, expected);
    assert.ok(rect.bottom > inset);
  }
});

test('a floor covered by the header cannot claim the visible reader anchor', () => {
  const { w, chat, top } = canvas();
  const rows = floors(90);
  rows[39] = { ...rows[39], html: '100' };
  rows[40] = { ...rows[40], html: '600' };
  w.dsh.setOlder(true, 72);
  w.dsh.render(rows);
  w.scrollY = top(chat.children[40]) - 40;
  assert.equal(chat.children[39].getBoundingClientRect().bottom, 40);
  const changed = [...rows];
  changed[39] = { ...rows[39], html: '400' };
  w.dsh.render(changed);
  assert.equal(chat.children[40].getBoundingClientRect().top, 40);
});

test('a tall replacement uses its laid-out height before restoring a deep reading offset', () => {
  const { w, chat, top } = canvas({ estimatedRowHeight: 10000 });
  const path = floors(520);
  path[200] = { ...path[200], html: '12000' };
  w.dsh.render(path);
  w.scrollY = top(chat.children[200]) + 8200;
  const edited = path.slice();
  edited[200] = { ...path[200], html: '10000' };
  w.dsh.render(edited);
  assert.equal(top(chat.children[200]) - w.scrollY, -8200);
  assert.notEqual(chat.children[200].style.contentVisibility, 'visible');
});

test('a branch change aligns overlapping windows before selecting the replacement floor', () => {
  const { w, chat, top } = canvas();
  const path = floors(200);
  w.dsh.render(path.slice(140));
  w.scrollY = top(chat.children[13]) + 10;
  const branch = [...path.slice(120, 150), ...floors(30, 900)];
  w.dsh.render(branch);
  // The first ten shared rows moved from [0,10) to [20,30). The former
  // row at index 13 corresponds to the new row at index 33.
  assert.equal(top(chat.children[33]) - w.scrollY, -10);
});

test('earlier history clears the measured header inset and keeps a near-bottom reading anchor', () => {
  const { w, chat, older, sent, top } = canvas();
  const path = floors(120);
  w.dsh.setOlder(true, 72);
  assert.equal(w.document.body.style.paddingTop, '72px');
  w.dsh.render(path.slice(60));
  w.scrollY -= 45;
  const anchor = chat.children.find(row => row.getBoundingClientRect().bottom > 0);
  const offset = top(anchor) - w.scrollY;
  older.dispatchEvent(new Event('click'));
  w.dsh.setOlder(true, 80); // Insets may change during the cursor read.
  assert.equal(older.disabled, true);
  older.dispatchEvent(new Event('click'));
  assert.equal(sent.filter(e => e.type === 'older').length, 1);
  w.dsh.render(path);
  w.dsh.setOlder(false, 80, true);
  assert.equal(top(anchor) - w.scrollY, offset);
  assert.equal(older.disabled, false);
});

test('a fresh anchor keeps its real layout until observation can take over', () => {
  for (const editedHeight of [10022, 422]) {
    const { w, chat, samples, observe } = canvas({ estimatedRowHeight: editedHeight, clampPage: true });
    w.innerHeight = 915;
    const path = [648, 12022, 400, 600, 700, 800, 966].map((h, i) => ({
      node: 'n' + i, mesid: i, html: String(h),
    }));
    w.dsh.render(path);
    const retired = chat.children[1];
    observe(retired, true);
    w.scrollTo(0, 8848);
    assert.equal(retired.getBoundingClientRect().top, -8200);
    const edited = path.map((e, i) => i === 1 ? { ...e, html: String(editedHeight) } : e);
    w.dsh.render(edited);
    const row = chat.children[1];
    assert.equal(w.scrollY, editedHeight === 10022 ? 8848 : 648);
    assert.equal(row.getBoundingClientRect().height, editedHeight);
    assert.equal(row.getBoundingClientRect().top, editedHeight === 10022 ? -8200 : 0);
    assert.equal(row.classList.contains('dsh-off'), false);
    assert.notEqual(row.style.contentVisibility, 'visible');
    assert.equal(chat.children[0].classList.contains('dsh-off'), true);

    const voice = { paused: false, pauses: 0, resumes: 0,
      pause() { this.paused = true; this.pauses++; },
      play() { this.paused = false; this.resumes++; return Promise.resolve(); },
    };
    const queries = row.querySelectorAll.bind(row);
    row.querySelectorAll = selector => selector === 'video,audio' ? [voice] : queries(selector);
    observe(retired, false); // An unobserved old element may still have a queued entry.
    assert.equal(retired.classList.contains('dsh-off'), false);
    const requests = samples.get(row);
    observe(row, false); // Captured before the replacement was brought on screen.
    assert.equal(row.classList.contains('dsh-off'), false);
    assert.equal(voice.pauses, 0);
    assert.equal(samples.get(row), requests + 1);
    const from = w.scrollY;
    w.scrollTo(0, from + 120);
    assert.equal(w.scrollY - from, 120);
    if (editedHeight === 10022) observe(row, true); // The short case leaves before the fresh sample.
    w.scrollTo(0, Infinity);
    observe(row, false);
    assert.equal(row.classList.contains('dsh-off'), true);
    assert.equal(voice.pauses, 1);
    w.scrollTo(0, 648);
    observe(row, true);
    assert.equal(voice.resumes, 1);
  }
});

test('a surviving reading row keeps its offset while the loaded window shifts', () => {
  const { w, chat, observe } = canvas({ clampPage: true });
  const path = floors(200, 1).map(e => ({ ...e, html: '282' }));
  w.dsh.render(path.slice(140, 200));
  const row = chat.children.find(r => r.dataset.node === 'floor-153');
  observe(row, true);
  w.scrollY += row.getBoundingClientRect().top + 10;
  w.dsh.render(path.slice(120, 180));
  assert.equal(chat.children[32], row);
  assert.equal(row.getBoundingClientRect().top, -10);
  assert.notEqual(row.style.contentVisibility, 'visible');
});
