import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_OWNER_PAGE, 'utf8');
const tag = '<script nonce="n0nce">';
const code = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));
const turn = () => new Promise(resolve => setImmediate(resolve));

function page(weak) {
  const effects = [], calls = [];
  const refs = [];
  const w = { effects, setTimeout, clearTimeout, scrollTo() {}, customElements: { get: () => true },
    IntersectionObserver: class { observe() {} unobserve() {} },
    DshTavern: { postMessage(s) { calls.push(JSON.parse(s)); } } };
  w.WeakRef = weak ? class {
    constructor(row) { refs.push(row.dataset.node); this.ref = new WeakRef(row); }
    deref() { return this.ref.deref(); }
  } : undefined;
  w.window = w;
  const context = vm.createContext(w);

  class Element {
    constructor(tag) { this.tag = tag; }
    attrs = {}; dataset = {}; children = [];
    classList = { contains: s => s === this.className, toggle() {} };
    get firstChild() { return this.children[0]; }
    get firstElementChild() { return this.firstChild; }
    get lastElementChild() { return this.children.at(-1); }
    get nextElementSibling() { const c = this.parentNode?.children ?? []; return c[c.indexOf(this) + 1]; }
    get isConnected() { return this === chat || !!this.parentNode?.isConnected; }
    get attributes() { return Object.entries(this.attrs).map(([name, value]) => ({ name, value })); }
    setAttribute(k, v) { this.attrs[k] = v; }
    getAttribute(k) { return this.attrs[k] ?? null; }
    hasAttribute(k) { return k in this.attrs; }
    addEventListener() {}
    insertBefore(e, at) {
      e.remove();
      this.children.splice(at ? this.children.indexOf(at) : this.children.length, 0, e);
      e.parentNode = this;
    }
    appendChild(e) { this.insertBefore(e, null); }
    remove() {
      if (this.parentNode) this.parentNode.children.splice(this.parentNode.children.indexOf(this), 1);
      this.parentNode = null;
    }
    replaceChild(n, old) {
      this.insertBefore(n, old);
      old.remove();
      if (n.tag !== 'script' || !n.isConnected) return;
      vm.runInContext(n.text, context);
    }
    set innerHTML(markup) {
      for (const child of [...this.children]) child.remove();
      this.markup = markup;
      if (!markup.includes('<script')) return;
      for (const match of markup.matchAll(/<script>(.*?)<\/script>/g)) {
        const script = new Element('script');
        script.text = match[1];
        this.appendChild(script);
      }
    }
    get innerHTML() { return this.markup; }
    querySelectorAll(s) {
      return this.children.flatMap(c => [...(s === c.tag || s === '.' + c.className ? [c] : []), ...c.querySelectorAll(s)]);
    }
    querySelector(s) { return this.querySelectorAll(s)[0]; }
  }
  const chat = new Element('div');
  w.document = { body: { scrollHeight: 0 }, getElementById: id => id === 'chat' ? chat : null,
    querySelectorAll: () => [], createElement: tag => new Element(tag) };
  vm.runInContext(code, context);
  return { w, refs, effects, calls, chat };
}

const script = '<script>effects.push({read:()=>getCurrentMessageId(), stack:new Error().stack})</script>';
const path = Array.from({ length: 510 }, (_, i) => ({ ref: { chatId: 'chat', nodeId: 'n' + i }, messageId: i }));
for (const weak of [true, false]) {
  test('delayed message getters and script owners across redraws, WeakRef ' + weak, async () => {
    const { w, refs, effects, calls, chat } = page(weak);
    const entries = path.map((floor, i) => ({
      node: floor.ref.nodeId, mesid: i, name: 'C', html: i === 250 ? script.repeat(3) : '',
    }));
    w.dsh.render(entries);
    w.dsh.answer({ id: calls.find(c => c.method === 'snapshot').id, ok: true, result: { messages: path, variables: [] } });
    await turn();
    assert.equal(effects.length, 3);
    const first = effects[0].read;
    const oldRow = chat.children[250];
    assert.equal(first(), 250);
    for (let i = 0; i < 30; i++) {
      await w.renderOneMessage(250);
      await turn();
    }
    const current = effects.at(-1).read;
    w.event = { target: chat.children[30] };
    assert.throws(first, /not called from a message/);
    assert.equal(current(), 250);
    w.event = null;
    chat.appendChild(oldRow); // A card kept and redisplayed an obsolete node.
    assert.throws(first, /not called from a message/);
    oldRow.remove();
    const owners = new Set(effects.map(e => /dsh-mes-(\d+)\.js/.exec(e.stack)[1]));
    assert.equal(owners.size, 31);
    assert.equal(refs.length, weak ? 31 : 0);
    // The card detached the current instance before the host could see it.
    const replaced = chat.children[250];
    replaced.remove();
    w.dsh.render(entries);
    await turn();
    const replacement = effects.at(-1).read;
    chat.appendChild(replaced);
    assert.throws(current, /not called from a message/);
    assert.equal(replacement(), 250);
    // A later reconciliation must keep the adopted instance, even if the
    // stale duplicate is last among the children when the host indexes them.
    w.dsh.render(entries);
    await turn();
    assert.throws(current, /not called from a message/);
    assert.equal(replacement(), 250);
    w.dsh.render([]);
    await turn();
    assert.throws(current, /not called from a message/);
  });
}

for (const weak of [true, false]) {
  test('a retired row cannot add a delayed listener as a page listener, WeakRef ' + weak, async () => {
    const { w, effects, calls, chat } = page(weak);
    const entries = [{ node: 'n0', mesid: 0, name: 'C',
      html: '<script>effects.push((add, name) => add("probe", () => effects.push(name)))</script>' }];
    w.dsh.render(entries);
    w.dsh.answer({ id: calls.find(c => c.method === 'snapshot').id, ok: true, result: {
      messages: path.slice(0, 1), variables: [],
    } });
    await turn();
    const registerOld = effects.pop();
    const oldRow = chat.firstElementChild;
    oldRow.remove();
    w.dsh.render(entries);
    await turn();
    const registerCurrent = effects.pop();
    chat.appendChild(oldRow);

    const global = w.eventOn('probe', () => effects.push('page'));
    registerCurrent(w.eventOn, 'current');
    for (const add of [w.eventOn, w.eventOnce, w.eventMakeFirst, w.eventMakeLast]) {
      registerOld(add, 'retired');
    }
    await w.eventEmit('probe');
    assert.deepEqual(effects, ['page', 'current']);
    global.stop();
    assert.doesNotThrow(() => registerOld(w.eventOn, 'retired').stop());
  });
}
