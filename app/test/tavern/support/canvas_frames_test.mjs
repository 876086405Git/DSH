// Run the generated canvas and its bridge. Each front end has a separate
// vm global; the fixture delivers DOMContentLoaded and pagehide explicitly.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CANVAS_FRAMES_PAGE, 'utf8');
const tag = '<script nonce="n0nce">';
const script = html.slice(html.lastIndexOf(tag) + tag.length, html.lastIndexOf('</script></body>'));
const turn = () => new Promise((resolve) => setTimeout(resolve, 0));

function canvas() {
  const messages = Array.from({ length: 5 }, (_, id) => ({
    ref: { chatId: 'chat', nodeId: 'node-' + id }, messageId: id,
    name: '角色', role: 'assistant', message: '正文' + id, data: { stat_data: { text: '楼' + id, flags: [id] } },
  }));
  const chat = { children: [], addEventListener() {}, querySelectorAll: () => [] };
  const host = {
    setTimeout, clearTimeout, addEventListener() {}, scrollTo() {},
    document: { body: {}, documentElement: {style: {getPropertyValue: () => ''}}, getElementById: () => chat, querySelectorAll: () => [] },
    IntersectionObserver: class {}, MutationObserver: class { observe() {} },
    customElements: { get: () => true },
    getComputedStyle: () => ({ getPropertyValue: () => '', fontSize: '16px', lineHeight: '24px', fontFamily: 'sans-serif' }),
    DshTavern: { postMessage(raw) {
      const call = JSON.parse(raw);
      if (call.type !== 'call') return;
      const result = call.method === 'snapshot' ? { lastSeq: 0, pathRevision: 'r1', messages,
        variables: ['global', 'character', 'chat'].map((scope) => ({
          target: { scope }, value: { stat_data: { [scope]: true, flags: [scope] } },
        })),
      } : {};
      queueMicrotask(() => host.dsh.answer({ id: call.id, ok: true, result }));
    } },
  };
  host.window = host;
  vm.runInNewContext(script, host);
  host.dsh.setPersonas({ list: [{ id: 'persona', name: '读者' }], current: 'persona' });
  host.dsh.render([]);
  return { host, messages };
}

function front(host, id, view = {}, rootStyle = {}) {
  const app = { textContent: '' }, spinner = { hidden: false };
  const doc = Object.assign(new EventTarget(), {
    readyState: 'loading', documentElement: { style: rootStyle },
    head: { insertBefore(node) { this.firstChild = node; } }, body: { scrollHeight: 64, getBoundingClientRect: () => ({ bottom: 64 }) },
    createElement: () => ({ownerDocument: doc}), querySelectorAll: () => [], getElementById: (key) => key === 'app' ? app : spinner,
  });
  const message = {
    isConnected: true, dataset: { node: 'node-' + id },
    classList: { contains: (key) => key === 'mes' }, getAttribute: () => String(id),
  };
  const frame = {
    ownerDocument: host.document, parentNode: message, isConnected: true,
    hasAttribute: (key) => key === 'data-dsh-message', dataset: { dshMessage: '0' }, style: {},
  };
  const events = new EventTarget();
  const child = { document: doc, frameElement: frame, parent: host, scrollY: 0, setTimeout,
    addEventListener: events.addEventListener.bind(events), ...view };
  child.window = child;
  vm.createContext(child);
  host.dsh.openFront(child);
  return { doc, events, child, frame, app, spinner };
}

test('the generated canvas can load on WebKit versions without regexp lookbehind', () => {
  // One unsupported regexp literal prevents even the first bridge call.
  assert.equal(/\(\?<[=!]/.test(script), false);
});

test('worldbook bindings keep their directory names on the host and its front ends', async () => {
  const { host } = canvas();
  await host.waitGlobalInitialized('Mvu');
  const { child } = front(host, 0);
  const apis = [host.TavernHelper, child.TavernHelper];
  const standalone = { kind: 'standalone', bookId: 'same-id' };
  const embedded = { kind: 'embedded', characterId: 'same-id' };
  const missing = { kind: 'standalone', bookId: 'removed' };
  let seq = 0;
  function deliver(books, bindings) {
    host.dsh.scripts.deliver({ kind: 'cache', seq: ++seq, delta: {
      baseRevision: 'r1', newRevision: 'r1', resourceRefs: { bookDirectory: { books }, bookBindings: bindings },
    } });
  }
  function expectBindings(global, primary, additional) {
    for (const api of apis) {
      assert.deepEqual(Array.from(api.getGlobalWorldbookNames()), global);
      const modern = api.getCharWorldbookNames('current');
      const legacy = api.getCharLorebooks({ name: 'host-character' });
      for (const names of [modern, legacy]) {
        assert.equal(names.primary, primary);
        assert.deepEqual(Array.from(names.additional), additional);
      }
      assert.equal(api.getCurrentCharPrimaryLorebook(), primary);
    }
  }
  expectBindings([], null, []);
  const all = { scope: 'global', additional: [embedded, missing, standalone] };
  const card = { scope: 'character', targetId: 'host-character', primary: standalone, additional: [embedded] };
  deliver([{ ref: standalone, name: '同名书' }, { ref: embedded, displayName: '同名书' }], [all, card]);
  expectBindings(['同名书', '同名书'], '同名书', ['同名书']);
  deliver([{ ref: standalone, name: '改名' }, { ref: embedded, displayName: '内嵌书' }], [all, card]);
  expectBindings(['内嵌书', '改名'], '改名', ['内嵌书']);
  deliver([], [all, card]);
  expectBindings([], null, []);
});

test('five independent front ends read and update their own floor after ready, a timer and a Promise', async () => {
  const { host, messages } = canvas();
  await host.waitGlobalInitialized('Mvu');
  const rows = messages.map((_, i) => front(host, i));
  const card = `
    const app=document.getElementById('app'), spinner=document.getElementById('loading');
    function draw(){
      const floor=getCurrentMessageId(), scope={type:'message',message_id:floor};
      app.textContent=[getIframeName(),TavernHelper.getVariables(scope).stat_data.text,
        Mvu.getMvuData(scope).stat_data.text,Mvu.getCurrentMvuData().stat_data.text].join('|');
      spinner.hidden=true;
    }
    document.addEventListener('DOMContentLoaded',()=>setTimeout(()=>Promise.resolve().then(draw),0));
    getContext().eventSource.on('st-changed',draw);
    TavernHelper.eventOn('changed',draw);
  `;
  for (const row of rows) {
    vm.runInContext(card, row.child);
    row.doc.dispatchEvent(new Event('DOMContentLoaded'));
  }
  await turn();
  function expected(id, text) { return ['TH-message--' + id + '--0', text, text, text].join('|'); }
  for (const [id, row] of rows.entries()) {
    assert.equal(row.app.textContent, expected(id, '楼' + id));
    assert.equal(row.spinner.hidden, true);
    assert.equal(row.frame.style.height, '64px');
    const w = row.child, combined = w.TavernHelper.getAllVariables();
    assert.deepEqual(JSON.parse(JSON.stringify(combined.stat_data)), {
      global: true, character: true, chat: true, text: '楼' + id, flags: [id],
    });
    combined.stat_data.text = 'local';
    assert.equal(w.getAllVariables().stat_data.text, '楼' + id);
    assert.equal(w.name1, '读者');
    assert.equal(w.name2, host.SillyTavern.name2);
    assert.equal(w.getContext(), w.SillyTavern.getContext());
    assert.equal(w.getContext().chat[id].mes, '正文' + id);
    assert.equal(w.getChatMessages(id)[0].message, '正文' + id);
  }
  rows[1].events.dispatchEvent(new Event('pagehide'));
  host.dsh.scripts.deliver({ kind: 'cache', seq: 1, delta: {
    baseRevision: 'r1', newRevision: 'r1', variables: messages.map((m) => ({
      target: { scope: 'message', messageRef: m.ref }, value: { stat_data: { text: '更新' + m.messageId } },
    })),
  } });
  await host.eventEmit('changed');
  await host.eventEmit('st-changed');
  for (const [id, row] of rows.entries()) {
    assert.equal(row.app.textContent, expected(id, (id === 1 ? '楼' : '更新') + id));
  }
});

test('two front ends can subscribe the same callback with different lifetimes', async () => {
  const { host } = canvas();
  const first = front(host, 0), second = front(host, 1);
  const seen = [], shared = word => seen.push(word);
  first.child.TavernHelper.eventOn('changed', shared);
  first.child.TavernHelper.eventOn('changed', shared);
  const once = second.child.getContext().eventSource.once('changed', shared);
  await host.eventEmit('changed', 'both');
  await host.eventEmit('changed', 'persistent');
  assert.deepEqual(seen, ['both', 'both', 'persistent']);

  second.child.eventOn('changed', shared);
  once.stop(); // The expired subscription cannot stop its replacement.
  first.events.dispatchEvent(new Event('pagehide'));
  await host.eventEmit('changed', 'second');
  assert.deepEqual(seen, ['both', 'both', 'persistent', 'second']);
});

test('removing and reordering a shared callback only changes its owning front end', async () => {
  const { host } = canvas();
  const a = front(host, 0).child, b = front(host, 1).child;
  const seen = [], fn = () => seen.push('shared');
  const emit = async name => { seen.length = 0; await host.eventEmit(name); return seen.slice(); };
  const handle = a.eventOn('one', fn);
  host.eventOn('one', () => seen.push('middle'));
  b.eventOn('one', fn);
  b.eventMakeFirst('one', fn);
  assert.deepEqual(await emit('one'), ['shared', 'shared', 'middle']);
  b.eventMakeLast('one', fn);
  assert.deepEqual(await emit('one'), ['shared', 'middle', 'shared']);
  a.getContext().eventSource.removeListener('one', fn);
  assert.deepEqual(await emit('one'), ['middle', 'shared']);
  a.eventOn('one', fn);
  handle.stop();
  assert.deepEqual(await emit('one'), ['middle', 'shared', 'shared']);
  const scoped = a.eventOn('two', fn);
  b.eventOn('two', fn);
  b.eventClearListener(fn);
  assert.deepEqual(await emit('one'), ['middle', 'shared']);
  assert.deepEqual(await emit('two'), ['shared']);
  scoped.stop(); // The caller need not be inside the registering frame.
  assert.deepEqual(await emit('two'), []);
});

test('growing front ends keep a bottom reader attached and leave a reader of earlier rows alone', async () => {
  const { host } = canvas();
  await host.waitGlobalInitialized('Mvu');
  host.innerHeight = 600;
  host.scrollY = 400;
  host.scrollTo = (x, y) => { const top = typeof x === 'object' ? x.top : y; host.scrollY = Math.max(0, top - host.innerHeight); };
  let resize;
  const { doc, frame } = front(host, 4, {
    ResizeObserver: class { constructor(callback) { resize = callback; } observe() {} },
    requestAnimationFrame: (fn) => fn(),
  });
  Object.defineProperty(host.document.body, 'scrollHeight', {
    get: () => 936 + (parseFloat(frame.style.height) || 64),
  });
  doc.dispatchEvent(new Event('DOMContentLoaded'));
  doc.body.scrollHeight = 640;
  resize();
  assert.equal(host.scrollY, 976);
  host.scrollY = 100;
  doc.body.scrollHeight = 840;
  resize();
  assert.equal(host.scrollY, 100);
});

test('an open card and a later card follow WebKit document text zoom', () => {
  const { host } = canvas();
  const root = host.document.documentElement;
  const property = '-webkit-text-size-adjust';
  let zoom = '130%', changed;
  root.style = {
    getPropertyValue: k => k === property ? zoom : '',
    getPropertyPriority: k => k === property ? 'important' : '',
  };
  host.MutationObserver = class {
    constructor(fn) { changed = fn; }
    observe() {}
  };
  const writes = [];
  const record = id => ({setProperty(k, value, priority) { writes.push([id, k, value, priority]); }});
  const a = front(host, 1, {}, record('a'));
  const live = [a.frame];
  host.document.getElementById('chat').querySelectorAll = () => live;
  zoom = '175%';
  changed();
  changed();
  live.push(front(host, 3, {}, record('b')).frame);
  zoom = '100%';
  changed();
  assert.deepEqual(writes, [
    ['a', property, '130%', 'important'], ['a', property, '175%', 'important'],
    ['b', property, '175%', 'important'], ['a', property, '100%', 'important'],
    ['b', property, '100%', 'important'],
  ]);
});

test('canvas body inherits the text adjustment set on the root', () => {
  const css = html.slice(html.indexOf('<style'), html.indexOf('</style>'));
  assert.match(css, /:root\s*\{[^}]*-webkit-text-size-adjust:\s*100%/);
  assert.doesNotMatch(css, /(?:^|\})\s*body\s*\{[^}]*-webkit-text-size-adjust:\s*100%/);
});

test('jQuery selectors and ready handlers stay in each real frame', { skip: !process.env.CHROME_BIN }, async () => {
  const { checkBrowser } = await import('./canvas_frames_browser.mjs');
  await checkBrowser(html, process.env.CHROME_BIN);
});

test('visible front ends subscribe with TavernHelper event names until their own page closes', async () => {
  const {host} = canvas();
  await host.waitGlobalInitialized('Mvu');
  const first = front(host, 1), second = front(host, 2);
  for (const row of [first, second]) {
    vm.runInContext(
      'window.seen=[];TavernHelper.eventOn(TavernHelper.tavern_events.MESSAGE_RECEIVED,id=>seen.push(id))',
      row.child,
    );
  }
  await host.eventEmit(host.tavern_events.MESSAGE_RECEIVED, 3);
  first.events.dispatchEvent(new Event('pagehide'));
  await host.eventEmit(host.tavern_events.MESSAGE_RECEIVED, 4);
  assert.deepEqual([...first.child.seen], [3]);
  assert.deepEqual([...second.child.seen], [3, 4]);
});

test('a message event calls each listener as its owner when it unregisters or emits again', async () => {
  const { host } = canvas();
  await host.waitGlobalInitialized('Mvu');
  const button = front(host, 1).child, other = front(host, 2).child;
  const hidden = { seen: 0 };
  hidden.window = hidden;
  vm.createContext(hidden);
  hidden.document = {
    createElement: () => ({}),
    head: { appendChild(script) { vm.runInContext(script.textContent, hidden); } },
  };
  host.document.createElement = () => ({
    dataset: {}, style: { setProperty() {} }, setAttribute() {}, contentWindow: hidden,
  });
  host.document.body.appendChild = el => { if (el.onload) queueMicrotask(() => el.onload()); };
  host.dsh.setScripts([{
    key: 'card', id: 'script', name: 'card', owner: { scope: 'character', id: 'c' },
    content: `
      function remove() { window.seen++; eventRemoveListener('changed', remove); }
      function clear() { window.seen++; eventClearListener(clear); }
      eventOn('changed', remove); eventOn('changed', clear); eventOn('again', clear);
    `,
  }]);
  await turn();
  const seen = [];
  host.eventOn('changed', function page() {
    seen.push('page');
    host.eventRemoveListener('changed', page);
    other.eventEmitAndWait('inner');
  });
  button.eventOn('inner', function nested() {
    seen.push('nested');
    button.eventRemoveListener('inner', nested);
  });
  other.eventOn('changed', () => seen.push('other'));
  await button.eventEmit('changed');
  await button.eventEmit('changed');
  await button.eventEmit('again');
  assert.equal(hidden.seen, 2);
  assert.deepEqual(seen, ['page', 'nested', 'other', 'other']);
});

test('open frames keep their theme stylesheet until its inherited appearance changes', () => {
  const { host } = canvas();
  const chat = host.document.getElementById('chat');
  const frames = [], styles = [];
  let resize, rootStyle, writes = 0;
  host.innerHeight = 800;
  host.addEventListener = (name, fn) => { if (name === 'resize') resize = fn; };
  host.MutationObserver = class {
    constructor(callback) { this.callback = callback; }
    observe(target) { if (target === host.document.documentElement) rootStyle = this.callback; }
  };
  chat.querySelectorAll = (selector) => selector === 'iframe[data-dsh-message]' ? frames : [];
  const accents = new Map();
  host.getComputedStyle = (frame) => ({
    getPropertyValue: (key) => key === '--dsh-accent' ? accents.get(frame) || 'black' : '',
    fontSize: '16px', lineHeight: '24px', fontFamily: 'sans-serif',
  });
  for (let i = 0; i < 8; i++) {
    const { frame, doc } = front(host, i);
    frames.push(frame);
    const style = doc.head.firstChild;
    styles.push(style);
    let css = style.textContent;
    assert.match(css, /--dsh-vh:8px/);
    Object.defineProperty(style, 'textContent', {
      get: () => css,
      set(value) { writes++; css = value; },
    });
  }

  for (let i = 0; i < 100; i++) resize();
  for (let i = 0; i < 20; i++) rootStyle();
  assert.equal(writes, 0);
  accents.set(frames[2], 'red');
  rootStyle();
  assert.equal(writes, 1);
  assert.match(styles[2].textContent, /--dsh-accent:red/);
  assert.match(styles[3].textContent, /--dsh-accent:black/);

  host.innerHeight = 650;
  resize();
  rootStyle();
  assert.equal(writes, 9);
  for (const style of styles) assert.match(style.textContent, /--dsh-vh:6.5px/);
});

test('a recycled frame drops its pending global waits while the host and live frame still receive the value', async () => {
  const { host } = canvas();
  const result = (promise) => promise.then((value) => ['ok', value], (error) => ['error', error.code]);
  const name = 'LaterFrontConfig';
  const hostWait = result(host.waitGlobalInitialized(name));
  const live = front(host, 0);
  const liveWait = result(live.child.waitGlobalInitialized(name));
  const retired = [];
  for (let i = 0; i < 40; i++) {
    const { child, events } = front(host, i);
    retired.push(result(child.waitGlobalInitialized(name)));
    retired.push(result(child.TavernHelper.waitGlobalInitialized(name)));
    retired.push(result(child.dsh.scripts.waitGlobalInitialized(name)));
    events.dispatchEvent(new Event('pagehide'));
  }
  host.initializeGlobal(name, 42);
  assert.deepEqual(await hostWait, ['ok', 42]);
  assert.deepEqual(await liveWait, ['ok', 42]);
  assert.deepEqual(await Promise.all(retired), Array.from({ length: 120 }, () => ['error', 'noContext']));
});

test('replacing a script under the same key cancels only that instance’s global waits', async () => {
  const { host } = canvas();
  const children = [];
  host.document.createElement = (tag) => {
    if (tag !== 'iframe') return { style: { setProperty() {} }, querySelectorAll: () => [] };
    const child = { document: { createElement: () => ({}), head: { appendChild() {} } } };
    child.window = child;
    vm.createContext(child);
    children.push(child);
    return { contentWindow: child, dataset: {}, style: {}, setAttribute() {}, remove() {} };
  };
  host.document.body.appendChild = (node) => { if (node.contentWindow) node.onload(); };
  const script = (content) => ({
    key: 'card/theme', id: 'theme', name: 'Theme', owner: { kind: 'character', scriptId: 'theme' },
    content, buttonList: [],
  });
  host.dsh.setScripts([script('first')]);
  await turn();
  assert.equal(children.length, 1);
  const watch = (child, n, name) => vm.runInContext(
    `Promise.all([waitGlobalInitialized, TavernHelper.waitGlobalInitialized, dsh.scripts.waitGlobalInitialized]
      .map((wait) => Promise.resolve(${JSON.stringify(name)}).then(wait).then(v => v, error => error.code)))`,
    child, { filename: 'dsh-script-' + n + '.js' },
  );
  children[0].TavernHelper.cardProperty = 7;
  assert.equal(host.TavernHelper.cardProperty, 7);
  host.dsh.scripts.anotherProperty = 8;
  assert.equal(children[0].dsh.scripts.anotherProperty, 8);
  const old = watch(children[0], 0, 'LaterScriptConfig');
  await turn();
  host.dsh.setScripts([script('second')]);
  await turn();
  assert.equal(children.length, 2);
  const next = watch(children[1], 1, 'LaterScriptConfig');
  host.initializeGlobal('LaterScriptConfig', 'fresh');
  assert.deepEqual(Array.from(await old), ['noContext', 'noContext', 'noContext']);
  assert.deepEqual(Array.from(await next), ['fresh', 'fresh', 'fresh']);
  assert.deepEqual(Array.from(await watch(children[0], 0, 'LaterScriptConfig')), ['noContext', 'noContext', 'noContext']);
});

test('editing worldbook entries preserves both book shapes without copying discarded entries', async () => {
  for (const embedded of [false, true]) {
    const { host } = canvas();
    const ref = embedded ? { kind: 'embedded', characterId: 'reader' } : { kind: 'standalone', bookId: 'room' };
    const entry = { content: 'original', extensions: { note: 'kept' }, custom: { rating: 7 } };
    const book = {
      name: 'setting', extensions: { shelf: ['one'] },
      entries: embedded ? [{ ...entry, id: 4, keys: ['inn'] }] : { '4': { ...entry, uid: 4, key: ['inn'] } },
    };
    const before = JSON.stringify(book);
    let copies = 0, writes = 0;
    host.JSON = { parse: JSON.parse, stringify(value, ...args) {
      if (value === book) copies++;
      return JSON.stringify(value, ...args);
    } };
    const ordinary = host.DshTavern.postMessage;
    host.DshTavern.postMessage = (raw) => {
      const call = JSON.parse(raw);
      let result;
      if (call.method === 'resolveBook') result = ref;
      else if (call.method === 'readBook') result = { book, ref, version: 'v4' };
      else if (call.method === 'replaceBook') {
        writes++;
        assert.deepEqual(call.params.ref, ref);
        assert.equal(call.params.expectedVersion, 'v4');
        const next = call.params.book, saved = embedded ? next.entries[0] : next.entries['4'];
        assert.equal(Array.isArray(next.entries), embedded);
        assert.equal(saved.content, 'revised');
        assert.deepEqual(saved.custom, entry.custom);
        assert.equal(saved.extensions.note, entry.extensions.note);
        assert.deepEqual(next.extensions, book.extensions);
        result = { book: next, ref, version: 'v5' };
      } else return ordinary(raw);
      queueMicrotask(() => host.dsh.answer({ id: call.id, ok: true, result }));
    };

    const updated = await host.updateWorldbookWith('setting', entries => { entries[0].content = 'revised'; });
    assert.equal(updated[0].content, 'revised');
    assert.equal(JSON.stringify(book), before);
    assert.equal(writes, 1);
    assert.equal(copies, 0, 'the read snapshot was serialized before sending its replacement');
  }
});
