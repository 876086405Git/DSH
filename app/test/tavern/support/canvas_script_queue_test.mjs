import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_QUEUE_PAGE, 'utf8');
const tag = '<script nonce="n0nce">';
const code = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));
const turn = () => new Promise(resolve => setImmediate(resolve));

test('redrawing only a message body drops its detached pending scripts and releases the next floor', async () => {
  const replacements = [], active = [], effects = [], calls = [];
  const w = { effects, setTimeout, clearTimeout, scrollTo() {}, customElements: { get: () => true },
    IntersectionObserver: class { observe() {} unobserve() {} takeRecords() { return []; } },
    DshTavern: { postMessage(s) { calls.push(JSON.parse(s)); } } };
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
    contains(child) {
      for (let node = child; node; node = node.parentNode) if (node === this) return true;
      return false;
    }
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
      if (n.tag !== 'script') return;
      replacements.push(n.getAttribute('src') || 'inline');
      // An unconnected script starts no resource load.
      if (!n.isConnected) return;
      if (n.hasAttribute('src')) active.push(n);
      else vm.runInContext(n.text, context);
    }
    set innerHTML(markup) {
      for (const child of [...this.children]) child.remove();
      this.markup = markup;
      if (!markup.includes('<script')) return;
      const wrapper = new Element('section'), script = new Element('script');
      const src = /src="([^"]+)"/.exec(markup);
      if (src) script.setAttribute('src', src[1]);
      else script.text = markup.match(/<script>(.*?)<\/script>/)[1];
      wrapper.appendChild(script);
      this.appendChild(wrapper);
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
  const entries = [
    '<section><script src="first.js"></script></section>',
    '<section><script src="replaced.js"></script></section>',
    '<script>effects.push("next")</script>',
    '<p>Replacement text</p>',
  ].map((html, mesid) => ({ node: 'floor-' + mesid, name: 'C', mesid, html }));
  w.dsh.render(entries);
  w.dsh.answer({ id: calls.find(c => c.method === 'snapshot').id, ok: true, result: {
    messages: entries.map(e => ({ ref: { chatId: 'chat', nodeId: e.node }, messageId: e.mesid })), variables: [],
  } });
  await turn();
  assert.deepEqual(replacements, ['first.js']);
  const target = w.retrieveDisplayedMessage(1);
  const old = target.querySelector('script');
  await w.renderOneMessage(3, target);
  assert.ok(target.isConnected && old.parentNode && !old.isConnected);
  active[0].onload();
  await turn();
  assert.deepEqual(effects, ['next']);
  assert.deepEqual(replacements, ['first.js', 'inline']);
});
