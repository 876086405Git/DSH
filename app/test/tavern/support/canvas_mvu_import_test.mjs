import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const enabledPage = readFileSync(process.env.DSH_MVU_IMPORT_PAGE, 'utf8');
const disabledPage = readFileSync(process.env.DSH_MVU_IMPORT_OFF_PAGE, 'utf8');
const identity = JSON.parse(process.env.DSH_MVU_IMPORT_IDENTITY);
const turn = () => new Promise(resolve => setImmediate(resolve));

// The generated parent creates the hidden script and its actual module source.
// Only DOM loading and native replies are controlled; Node parses and executes
// that source as a module. No dependency is fetched or substituted by this test.
async function run(source, enabled = true) {
  const html = enabled ? enabledPage : disabledPage;
  const tag = '<script nonce="n0nce">';
  const code = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));
  const sent = [], modules = [], sources = [], child = {};
  child.window = child;
  const context = vm.createContext(child);
  child.document = { createElement: () => ({}), head: {
    appendChild(script) {
      sources.push(script.textContent);
      const module = new vm.SourceTextModule(script.textContent, { context });
      modules.push(module.link(specifier => {
        assert.fail('Unexpected external dependency: ' + specifier);
      }).then(() => module.evaluate()).then(() => null, error => error));
    },
  } };
  class Element {
    constructor(tag) { this.tag = tag; }
    children = []; dataset = {}; attrs = {}; style = { setProperty() {} }; className = '';
    classList = { contains: () => false, toggle() {} };
    get firstChild() { return this.children[0]; }
    get firstElementChild() { return this.firstChild; }
    get lastElementChild() { return this.children.at(-1); }
    get isConnected() { return this === body || !!this.parentNode?.isConnected; }
    setAttribute(k, v) { this.attrs[k] = String(v); }
    getAttribute(k) { return this.attrs[k] ?? null; }
    hasAttribute(k) { return k in this.attrs; }
    addEventListener() {}
    appendChild(e) {
      e.remove(); this.children.push(e); e.parentNode = this;
      if (e.onload) queueMicrotask(() => e.onload());
      return e;
    }
    insertBefore(e) { return this.appendChild(e); }
    remove() {
      const children = this.parentNode?.children;
      if (children) children.splice(children.indexOf(this), 1);
      this.parentNode = null;
    }
    querySelectorAll() { return []; }
    querySelector() { return null; }
  }
  const body = new Element('body'), chat = new Element('div'); body.appendChild(chat);
  const document = { body, documentElement: new Element('html'),
    getElementById: id => id === 'chat' ? chat : null, querySelectorAll: () => [],
    createElement(tag) {
      const element = new Element(tag);
      if (tag === 'iframe') element.contentWindow = child;
      return element;
    } };
  const w = { document, setTimeout, clearTimeout, scrollY: 0, innerHeight: 640,
    addEventListener() {}, removeEventListener() {}, scrollTo() {}, requestAnimationFrame() {},
    customElements: { get: () => true },
    IntersectionObserver: class { observe() {} unobserve() {} takeRecords() { return []; } },
    MutationObserver: class { observe() {} disconnect() {} },
    DshTavern: { postMessage(raw) {
      const call = JSON.parse(raw); sent.push(call);
      if (call.type !== 'call') return;
      let result;
      if (call.method === 'snapshot') result = { messages: [], variables: [], lastSeq: 0 };
      else if (call.method === 'setMvuEnabled') {
        assert.equal(enabled, true); assert.deepEqual(call.params, { enabled: true });
        result = { issues: [] };
      } else if (call.method === 'getVariables') {
        assert.deepEqual(call.params.target, { scope: 'script', scriptOwner: identity.owner });
        result = { target: call.params.target, value: {}, version: '0' };
      } else assert.fail('Unexpected bridge call: ' + call.method);
      queueMicrotask(() => w.dsh.answer({ id: call.id, ok: true, result }));
    } },
  };
  w.window = w; vm.runInNewContext(code, w);
  await w.dsh.scripts.ready(); w.dsh.render([]);
  w.dsh.setScripts([{ ...identity, name: 'MVU import', buttonList: [], content: source }]);
  await turn(); await turn();
  assert.equal(modules.length, 1, 'the production hidden-script path must execute');
  const [error] = await Promise.all(modules);
  assert.equal(error, null, error?.stack);
  assert.equal(sent.filter(x => x.method === 'getVariables').length, 1);
  assert.equal(sent.filter(x => x.method === 'setMvuEnabled').length, enabled ? 1 : 0);
  return { value: child.result, source: sources[0] };
}

test('an import example in a line comment leaves the following declaration executable', async () => {
  for (const newline of ['\n', '\r\n']) {
    const source = [
      '// 旧写法 import "https://example.invalid/MagVarUpdate.js"',
      'const ready = 17;',
      'window.result = ready;',
    ].join(newline);
    assert.equal((await run(source)).value, 17);
  }
});

test('a built-in side-effect import without a semicolon still runs the next line', async () => {
  const result = await run('import "https://example.invalid/MagVarUpdate.js"\n' +
    'window.result = Mvu.getMvuVariable({stat_data:{count:17}}, "count");');
  assert.equal(result.value, 17);
});

test('a built-in side-effect import with a semicolon remains valid on the same line', async () => {
  const result = await run('import "https://example.invalid/MagVarUpdate.js"; ' +
    'window.result = Mvu.getMvuVariable({stat_data:{count:17}}, "count");');
  assert.equal(result.value, 17);
});

test('disabled MVU leaves the script and its comment unchanged', async () => {
  const source = '// 旧写法 import "https://example.invalid/MagVarUpdate.js"\n' +
    'const ready = 17;\nwindow.result = ready;';
  const result = await run(source, false);
  assert.equal(result.value, 17);
  assert.ok(result.source.startsWith(source + '\n//# sourceURL=dsh-script-'));
});
