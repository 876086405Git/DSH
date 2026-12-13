// Checks the web viewer against the app, with small node stubs for display helpers:
//   - it opens a conversation file the app wrote (checksum, schema, pictures);
//   - its replay schedule equals the app's (app/test/replay/fixtures/timeline.json,
//     written by app/test/replay/replay_timeline_test.dart);
//   - it decrypts a hosted blob in the agreed format (DSG1 + IV + AES-GCM of gzip);
//   - broken or tampered input fails with the right short message.
// The opener check records async delivery at mount; it does not render a page.
//
//   node site/share/test/viewer_test.mjs

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { gzipSync } from 'node:zlib';
import { runInNewContext } from 'node:vm';

const here = dirname(fileURLToPath(import.meta.url));
await import(join(here, '..', 'viewer.js'));
const V = globalThis.DshgoViewer;
const fixture = JSON.parse(readFileSync(join(here, '..', '..', '..', 'app', 'test', 'replay', 'fixtures', 'timeline.json'), 'utf8'));

let passed = 0;
async function test(name, body) {
  await body();
  passed++;
  console.log('ok -', name);
}

await test('opens the file the app wrote', async () => {
  const { conversation, assets } = await V.openFile(fixture.file);
  assert.equal(conversation.title, '修复登录重复提交');
  assert.equal(conversation.model, 'deepseek-v4-pro');
  assert.equal(conversation.entries.length, 14);
  assert.deepEqual(conversation.entries.map((e) => e.type).slice(0, 4), ['turn', 'user', 'reply', 'tool']);
  const ids = Object.keys(assets);
  assert.equal(ids.length, 1);
  assert.ok(assets[ids[0]].startsWith('data:image/png;base64,'));
});

function mountNode(tag, text = '') {
  const n = {
    tagName: tag.toUpperCase(), children: [], ownText: text, attrs: {}, listeners: {}, dataset: {},
    style: { setProperty() {} },
    appendChild(child) { return this.insertBefore(child, null); },
    insertBefore(child, next) {
      if (child.parentNode) child.parentNode.removeChild(child);
      const at = this.children.indexOf(next);
      this.children.splice(at < 0 ? this.children.length : at, 0, child);
      child.parentNode = this;
      return child;
    },
    removeChild(child) { this.children.splice(this.children.indexOf(child), 1); child.parentNode = null; },
    replaceChild(child, old) { this.insertBefore(child, old); this.removeChild(old); },
    setAttribute(key, value) { this.attrs[key] = String(value); },
    addEventListener(type, listener) { this.listeners[type] = listener; },
    get childNodes() { return this.children; },
    get firstChild() { return this.children[0] || null; },
    get nextSibling() { return this.parentNode?.children[this.parentNode.children.indexOf(this) + 1] || null; },
    set textContent(value) { this.ownText = String(value); this.children = []; },
    get textContent() { return this.ownText + this.children.map((c) => c.textContent).join(''); },
  };
  n.classList = { add() {}, contains: (name) => (n.className || '').split(' ').includes(name) };
  return n;
}

await test('completed turns keep trailing commands visible in order', async () => {
  const node = mountNode;
  const context = {
    document: {
      documentElement: { scrollHeight: 0 },
      createElement: (tag) => node(tag), createElementNS: (_, tag) => node(tag),
      createTextNode: (text) => node('#text', text), addEventListener() {}, removeEventListener() {},
    },
    window: { addEventListener() {}, removeEventListener() {}, scrollTo() {} },
    setTimeout() {}, clearTimeout() {}, requestAnimationFrame() {}, cancelAnimationFrame() {},
  };
  // Use the actual public mount and its rows; the nodes do not model layout or animation.
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const viewer = context.window.DshgoViewer;
  const walk = (n) => [n, ...n.children.flatMap(walk)];
  function exercise(conv) {
    const host = node('div');
    const control = viewer.mount(host, conv, { download: false, autoplay: false });
    const list = walk(host).find((n) => n.className === 'dv-list');
    const commands = () => walk(list).filter((n) => n.className === 'dv-cmd').map((n) => n.textContent);
    const first = conv.entries.findIndex((e) => e.type === 'command');
    const beforeTime = viewer.timeline(conv.entries).beats[first].start - 1;
    control.seek(beforeTime);
    const before = commands();
    walk(host).find((n) => n.tagName === 'BUTTON' && n.textContent === '全文').listeners.click();
    const full = commands();
    const rows = list.children.map((n) => n.textContent);
    control.seek(beforeTime);
    const rewind = commands();
    const seek = walk(host).find((n) => n.className === 'dv-seek');
    seek.value = seek.max;
    seek.listeners.input();
    const atEnd = { time: control.time, rows: list.children.map((n) => n.textContent) };
    control.showAll();
    const again = commands();
    const duration = control.duration;
    control.destroy();
    return { before, full, rows, rewind, again, atEnd, duration };
  }
  const examples = [false, true].map((work) => viewer.readConversation(conversation({ entries: [
    { type: 'turn', t: 0, d: 1000, end: 'completed' },
    { type: 'user', t: 10, text: 'Hello' },
    ...(work ? [{ type: 'tool', t: 20, d: 50, name: 'bash', args: {}, summary: 'Check', status: 'ok' }] : []),
    { type: 'reply', t: 100, d: 300, text: 'Done' },
    { type: 'command', t: 1200, line: '/compact', ok: true, text: 'Compacted.' },
    { type: 'command', t: 1300, line: '/help', ok: true, text: 'Help.' },
  ] })));
  const { conversation: appConversation } = await V.openFile(fixture.file);
  const results = [...examples, appConversation].map(exercise);
  for (const result of results.slice(0, 2)) {
    assert.deepEqual(result.before, []);
    assert.deepEqual(result.full, ['/compact  Compacted.', '/help  Help.']);
    const answer = result.rows.findIndex((text) => text.startsWith('Done'));
    assert.ok(answer >= 0);
    assert.ok(result.rows.indexOf('/compact  Compacted.') > answer);
  }
  assert.equal(results[2].full.length, 1);
  assert.ok(results[2].full[0].startsWith('/compact'));
  for (const result of results) {
    assert.deepEqual(result.rewind, []);
    assert.deepEqual(result.again, result.full);
  }
  for (const result of results) {
    assert.deepEqual(result.atEnd, { time: result.duration, rows: result.rows });
  }
});

await test('replay prefixes retain code-point units for thinking and plain text', () => {
  const node = mountNode;
  const context = {
    document: {
      documentElement: { scrollHeight: 0 },
      createElement: (tag) => node(tag), createElementNS: (_, tag) => node(tag),
      createTextNode: (text) => node('#text', text), addEventListener() {}, removeEventListener() {},
    },
    window: { addEventListener() {}, removeEventListener() {}, scrollTo() {} }, clearTimeout() {},
  };
  // Public read/mount/seek with explicit code-point units, not grapheme clusters.
  // Nodes record rendered text; they do not model browser layout or frame timing.
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const viewer = context.window.DshgoViewer;
  const units = ['A', '😀', '\ud800', 'x', '\udc00', 'e', '\u0301', '👩', '\u200d', '💻', 'Z'];
  const shown = units.join('');
  const conv = viewer.readConversation(conversation({ entries: [
    { type: 'reply', t: 0, d: 1400, text: 'raw', plain: shown, think: shown },
  ] }));
  assert.equal(conv.entries[0].plain, shown);
  assert.equal(conv.entries[0].think, shown);
  const plan = JSON.parse(JSON.stringify(viewer.timeline(conv.entries)));
  // Three source code points and eleven thinking units determine the existing schedule.
  assert.deepEqual(plan, { beats: [{ start: 0, think: 1100, end: 1400 }], turnEnds: {}, duration: 1400 });
  const host = node('div');
  const control = viewer.mount(host, conv, { download: false, autoplay: false });
  const walk = (n) => [n, ...n.children.flatMap(walk)];
  const content = (name) => walk(host).find((n) => n.className === name)?.textContent || '';
  assert.equal(control.duration, 1400);
  for (const [start, span, name] of [[0, 1100, 'dv-think'], [1100, 300, 'dv-md']]) {
    for (let i = 0; i <= units.length; i++) {
      const fraction = i === 0 ? 0 : i === units.length ? 1 : (i + 0.5) / units.length;
      const time = start + span * fraction;
      control.seek(time);
      const expected = units.slice(0, i).join('');
      assert.equal(control.time, time);
      assert.equal(content(name), expected, `${name} at ${i} units`);
      if (name === 'dv-think') assert.equal(content('dv-detail'), expected);
    }
  }
  control.seek(550);
  assert.equal(content('dv-think'), units.slice(0, 5).join(''));
  assert.equal(content('dv-md'), '');
  control.showAll();
  assert.equal(content('dv-md'), shown);
  assert.equal(content('dv-think'), shown);
  control.destroy();
});

await test('replay schedule matches the app', async () => {
  const { conversation } = await V.openFile(fixture.file);
  const plan = V.timeline(conversation.entries);
  const want = fixture.timeline;
  assert.equal(plan.beats.length, want.beats.length);
  plan.beats.forEach((b, i) => {
    for (const [k, js] of [['start', 'start'], ['think', 'think'], ['end', 'end']]) {
      assert.ok(Math.abs(b[js] - want.beats[i][k]) < 1e-6, `beat ${i} ${k}: ${b[js]} vs ${want.beats[i][k]}`);
    }
  });
  assert.deepEqual(Object.keys(plan.turnEnds), Object.keys(want.turnEnds));
  for (const k of Object.keys(want.turnEnds)) assert.ok(Math.abs(plan.turnEnds[k] - want.turnEnds[k]) < 1e-6);
  assert.ok(Math.abs(plan.duration - want.duration) < 1e-6);
});

function viewerNode(tag, text = '') {
  const n = {
    tagName: tag.toUpperCase(), children: [], ownText: text, attrs: {}, listeners: {}, dataset: {},
    style: { setProperty() {} },
    appendChild(child) { return this.insertBefore(child, null); },
    insertBefore(child, next) {
      if (child.parentNode) child.parentNode.removeChild(child);
      const at = this.children.indexOf(next);
      this.children.splice(at < 0 ? this.children.length : at, 0, child);
      child.parentNode = this;
      return child;
    },
    removeChild(child) { this.children.splice(this.children.indexOf(child), 1); child.parentNode = null; },
    remove() { if (this.parentNode) this.parentNode.removeChild(this); },
    replaceChild(child, old) { this.insertBefore(child, old); this.removeChild(old); },
    setAttribute(key, value) { this.attrs[key] = String(value); },
    addEventListener(type, listener) { this.listeners[type] = listener; },
    click() { this.listeners.click({ target: this }); },
    focus(options) { viewerNode.activeElement = this; viewerNode.focusOptions = options; },
    get childNodes() { return this.children; },
    get firstChild() { return this.children[0] || null; },
    get nextSibling() { return this.parentNode?.children[this.parentNode.children.indexOf(this) + 1] || null; },
    set textContent(value) { this.ownText = String(value); this.children = []; },
    get textContent() { return this.ownText + this.children.map((c) => c.textContent).join(''); },
  };
  n.classList = {
    add() {}, contains: (name) => (n.className || '').split(' ').includes(name),
    toggle(name, force) { n.className = (n.className || '').split(' ').filter((c) => c !== name).concat(force ? [name] : []).join(' '); },
  };
  return n;
}

await test('initial autoplay respects full-text and pause choices', () => {
  function exercise(action) {
    const node = viewerNode;
    const timers = new Map(), frames = new Map();
    let nextId = 1, documentKeydown;
    const context = {
      document: {
        documentElement: { scrollHeight: 0 },
        createElement: (tag) => node(tag), createElementNS: (_, tag) => node(tag),
        createTextNode: (text) => node('#text', text), removeEventListener() {},
        addEventListener(type, listener) { if (type === 'keydown') documentKeydown = listener; },
      },
      window: { addEventListener() {}, removeEventListener() {}, scrollTo() {} },
      setTimeout: (fn) => { const id = nextId++; timers.set(id, fn); return id; },
      clearTimeout: (id) => timers.delete(id),
      requestAnimationFrame: (fn) => { const id = nextId++; frames.set(id, fn); return id; },
      cancelAnimationFrame: (id) => frames.delete(id),
    };
    // Real mount/click/key handlers; controlled order is not browser dispatch, elapsed time, or layout.
    runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
    const viewer = context.window.DshgoViewer;
    const conv = viewer.readConversation(conversation({ entries: [
      { type: 'turn', t: 0, d: 500, end: 'completed' },
      { type: 'user', t: 0, text: 'Hello' },
      { type: 'reply', t: 100, d: 400, text: 'Ready', think: action === 'disclosure' ? 'Check' : null },
    ] }));
    const host = node('div');
    const control = viewer.mount(host, conv, { download: false, autoplay: action !== 'disabled' });
    const walk = (n) => [n, ...n.children.flatMap(walk)];
    if (action === 'full' || action === 'disclosure') walk(host).find((n) => n.tagName === 'BUTTON' && n.textContent === '全文').click();
    if (action === 'paused') {
      const play = walk(host).find((n) => n.className === 'dv-key');
      play.click();
      play.click();
    }
    function space(target) {
      const event = new Event('keydown', { bubbles: true, cancelable: true });
      Object.defineProperties(event, { key: { value: ' ' }, target: { value: target } });
      return event;
    }
    let keyboard;
    if (action === 'disclosure') {
      const line = walk(host).find((n) => n.attrs.role === 'button' && n.listeners.keydown);
      const body = line.parentNode.children.find((n) => n.className === 'dv-body');
      assert.equal(control.time, control.duration);
      assert.equal(body.hidden, true);
      const event = space(line);
      line.listeners.keydown(event);
      documentKeydown(event); // Same native Event, in target-then-document bubbling order.
      keyboard = { hidden: body.hidden, prevented: event.defaultPrevented, time: control.time, frames: frames.size };
    }
    if (action === 'shortcut') {
      keyboard = [];
      for (let i = 0; i < 2; i++) {
        const event = space(host);
        documentKeydown(event);
        keyboard.push([event.defaultPrevented, frames.size]);
      }
    }
    const before = control.time;
    for (const [id, callback] of [...timers]) if (timers.delete(id)) callback();
    const result = { before, after: control.time, duration: control.duration, frames: frames.size, keyboard };
    control.destroy();
    return result;
  }
  const [full, paused, automatic, disabled, disclosure, shortcut] = ['full', 'paused', 'automatic', 'disabled', 'disclosure', 'shortcut'].map(exercise);
  assert.ok(full.duration > 0);
  assert.equal(full.before, full.duration);
  assert.equal(full.after, full.duration);
  assert.equal(full.frames, 0);
  assert.equal(paused.after, paused.before);
  assert.equal(paused.frames, 0);
  assert.equal(automatic.frames, 1);
  assert.equal(disabled.frames, 0);
  assert.deepEqual(shortcut.keyboard, [[true, 1], [true, 0]]);
  assert.deepEqual(disclosure.keyboard, { hidden: false, prevented: true, time: disclosure.duration, frames: 0 },
    'disclosure Space must not restart playback');
});

await test('closed turn processes build on disclosure and preserve seek state', () => {
  for (const activation of ['click', 'Enter', ' ']) {
    const node = viewerNode, timers = new Map(), frames = new Map();
    let nextId = 1, documentKeydown;
    const context = {
      document: {
        documentElement: { scrollHeight: 0 },
        createElement: (tag) => node(tag), createElementNS: (_, tag) => node(tag),
        createTextNode: (text) => node('#text', text), removeEventListener() {},
        addEventListener(type, listener) { if (type === 'keydown') documentKeydown = listener; },
      },
      window: { addEventListener() {}, removeEventListener() {}, scrollTo() {} },
      setTimeout: (fn) => { const id = nextId++; timers.set(id, fn); return id; },
      clearTimeout: (id) => timers.delete(id),
      requestAnimationFrame: (fn) => { const id = nextId++; frames.set(id, fn); return id; },
      cancelAnimationFrame: (id) => frames.delete(id),
    };
    runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
    const viewer = context.window.DshgoViewer;
    const conv = viewer.readConversation(conversation({ v: 2, entries: [
      { type: 'turn', t: 0, d: 1000, end: 'completed' },
      { type: 'user', t: 0, text: 'Question' },
      { type: 'tool', t: 100, d: 100, name: 'bash', args: { command: 'printf ok' }, summary: 'printf ok', verb: 'Run', status: 'ok', result: 'ok' },
      { type: 'reply', t: 300, d: 400, text: 'Answer' },
    ] }));
    const host = node('div'), control = viewer.mount(host, conv, { download: false, autoplay: false });
    const walk = (n) => [n, ...n.children.flatMap(walk)];
    const list = walk(host).find((n) => n.className === 'dv-list');
    const bodyOf = (row) => row.children.find((n) => n.className === 'dv-body');
    function activate(line) {
      if (activation === 'click') { line.click(); return; }
      const event = new Event('keydown', { bubbles: true, cancelable: true });
      Object.defineProperties(event, { key: { value: activation }, target: { value: line } });
      line.listeners.keydown(event);
      documentKeydown(event); // Explicit target-then-document delivery of the same native Event.
      assert.equal(event.defaultPrevented, true);
    }
    control.showAll();
    assert.equal(list.children.length, 3);
    assert.equal(list.children[0].textContent, 'Question');
    assert.equal(list.children[2].textContent, 'Answer1 秒');
    const fold = list.children[1], line = fold.firstChild, body = bodyOf(fold);
    assert.equal(body.hidden, true);
    assert.equal(line.attrs['aria-expanded'], 'false');
    assert.equal(body.children.length, 0, 'closed processes have not built their child rows');
    line.focus();
    activate(line);
    assert.equal(list.children[1].firstChild, line, 'first disclosure keeps its focused title');
    assert.equal(viewerNode.activeElement, line);
    assert.equal(body.hidden, false);
    assert.equal(line.attrs['aria-expanded'], 'true');
    assert.equal(body.children.length, 1);
    const tool = body.firstChild;
    assert.equal(tool.textContent, 'Runprintf ok$ printf ok输出ok');
    tool.firstChild.click();
    assert.equal(bodyOf(tool).hidden, false);
    activate(line);
    assert.equal(body.hidden, true);
    assert.equal(line.attrs['aria-expanded'], 'false');
    activate(line);
    assert.equal(body.children.length, 1, 'reopening the same body does not append duplicates');
    assert.equal(bodyOf(body.firstChild).hidden, false);
    assert.equal(control.time, control.duration);
    control.seek(200);
    assert.equal(list.children.length, 2);
    assert.equal(bodyOf(list.children[1]).hidden, false);
    assert.equal(bodyOf(list.children[1]).textContent, '$ printf ok', 'running tools do not keep a completed result');
    control.showAll();
    const restored = bodyOf(list.children[1]);
    assert.equal(restored.hidden, false, 'an opened fold rebuilds its children immediately after seeking');
    assert.equal(restored.children.length, 1);
    assert.equal(bodyOf(restored.firstChild).hidden, false);
    assert.equal(restored.firstChild.textContent, 'Runprintf ok$ printf ok输出ok');
    assert.equal(control.time, control.duration);
    assert.equal(timers.size, 0);
    assert.equal(frames.size, 0);
    control.destroy();
  }
});

await test('todo dock keyboard activation stays on the disclosure', async () => {
  const { conversation, assets } = await V.openFile(fixture.file);
  assert.equal(conversation.entries.find((e) => e.type === 'todos').items.length, 2);
  const node = viewerNode, host = node('div'), frames = new Map();
  let nextId = 1, documentKeydown;
  const context = {
    document: {
      documentElement: { scrollHeight: 0 },
      createElement: (tag) => node(tag), createElementNS: (_, tag) => node(tag),
      createTextNode: (text) => node('#text', text), removeEventListener() {},
      addEventListener(type, listener) { if (type === 'keydown') documentKeydown = listener; },
      get activeElement() { return viewerNode.activeElement; },
    },
    window: { addEventListener() {}, removeEventListener() {}, scrollTo() {} }, clearTimeout() {},
    requestAnimationFrame: (fn) => { const id = nextId++; frames.set(id, fn); return id; },
    cancelAnimationFrame: (id) => frames.delete(id),
  };
  // Public App fixture/openFile/mount/seek; focus is recorded, not browser-dispatched.
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const control = context.window.DshgoViewer.mount(host, conversation, { assets, download: false, autoplay: false });
  control.seek(5000);
  const walk = (n) => [n, ...n.children.flatMap(walk)];
  const dock = walk(host).find((n) => n.className === 'dv-dock');
  const row = () => dock.firstChild;
  const snapshot = () => ({ expanded: row().attrs['aria-expanded'] ?? null,
    lists: dock.children.filter((n) => n.className === 'dv-todos').length, time: control.time, frames: frames.size });
  const initial = snapshot(), keyboard = [];
  row().focus();
  for (const key of ['Enter', ' ']) {
    const before = row(), event = new Event('keydown', { bubbles: true, cancelable: true });
    Object.defineProperties(event, { key: { value: key }, target: { value: before } });
    before.listeners.keydown?.(event);
    const locallyPrevented = event.defaultPrevented;
    documentKeydown(event); // Same native Event, explicit target-then-document order.
    keyboard.push({ key, ...snapshot(), locallyPrevented, prevented: event.defaultPrevented,
      focused: viewerNode.activeElement === row(), preventScroll: viewerNode.focusOptions?.preventScroll ?? null });
  }
  control.pause();
  const mouse = [];
  for (let i = 0; i < 2; i++) { row().click(); mouse.push(snapshot()); }
  control.destroy();
  assert.deepEqual(mouse.map((s) => s.lists), [1, 0], 'existing click path remains the positive control');
  assert.deepEqual(keyboard, ['Enter', ' '].map((key, i) => ({ key, expanded: String(i === 0), lists: i === 0 ? 1 : 0,
    time: 5000, frames: 0, locallyPrevented: true, prevented: true, focused: true, preventScroll: true })),
    'Enter opens and Space closes the current todo row without starting playback');
  assert.deepEqual(initial, { expanded: 'false', lists: 0, time: 5000, frames: 0 });
  assert.deepEqual(mouse.map((s) => s.expanded), ['true', 'false']);
});

await test('closing an image releases its document keyboard listener', async () => {
  const { conversation, assets } = await V.openFile(fixture.file);
  assert.equal(Object.keys(assets).length, 1);
  const node = viewerNode;
  const host = node('div');
  const walk = (n) => [n, ...n.children.flatMap(walk)];
  const keydown = new Set();
  const document = {
    documentElement: { scrollHeight: 0 }, body: host,
    createElement: (tag) => node(tag), createElementNS: (_, tag) => node(tag),
    createTextNode: (text) => node('#text', text),
    querySelector: (selector) => walk(host).find((n) => n.classList.contains(selector.slice(1))) || null,
    addEventListener(type, listener) { if (type === 'keydown') keydown.add(listener); },
    removeEventListener(type, listener) { if (type === 'keydown') keydown.delete(listener); },
  };
  const context = { document, window: { addEventListener() {}, removeEventListener() {}, scrollTo() {} }, clearTimeout() {} };
  // Real public mount and image handlers; nodes record removal/listeners, not layout or heap use.
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const control = context.window.DshgoViewer.mount(host, conversation, { assets, download: false, autoplay: false });
  control.showAll();
  const baseline = keydown.size;
  assert.equal(baseline, 1);
  const shot = walk(host).find((n) => n.tagName === 'BUTTON' && n.classList.contains('dv-shot'));
  assert.ok(shot);
  const afterClick = [];
  for (let i = 0; i < 3; i++) {
    const before = keydown.size;
    shot.click();
    assert.equal(keydown.size, before + 1);
    const box = document.querySelector('.dv-lightbox');
    assert.ok(box);
    box.click();
    assert.equal(document.querySelector('.dv-lightbox'), null);
    afterClick.push(keydown.size);
  }
  shot.click();
  for (const listener of [...keydown]) listener({ key: 'Escape', target: host });
  assert.equal(document.querySelector('.dv-lightbox'), null);
  assert.equal(keydown.size, baseline);
  // Destroy after a completed close; ownership of a still-open overlay is a separate concern.
  control.destroy();
  assert.equal(keydown.size, 0);
  assert.deepEqual(afterClick, [baseline, baseline, baseline]);
});

await test('destroying a viewer releases only its window scroll listener', () => {
  const node = viewerNode;
  let heightReads = 0, externalCalls = 0;
  const window = Object.assign(new EventTarget(), { scrollY: 0, innerHeight: 500, scrollTo() {} });
  window.addEventListener('scroll', () => { externalCalls++; });
  const context = {
    document: {
      documentElement: { get scrollHeight() { heightReads++; return 1000; } },
      createElement: (tag) => node(tag), createElementNS: (_, tag) => node(tag),
      createTextNode: (text) => node('#text', text), addEventListener() {}, removeEventListener() {},
    },
    window, clearTimeout() {},
  };
  // Public mount/destroy and native event dispatch; this records callbacks, not layout or heap use.
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const viewer = context.window.DshgoViewer;
  const conv = viewer.readConversation(conversation({ entries: [
    { type: 'reply', t: 0, d: 100, text: 'Ready' },
  ] }));
  const first = viewer.mount(node('div'), conv, { download: false, autoplay: false });
  const second = viewer.mount(node('div'), conv, { download: false, autoplay: false });
  function scrollReads() {
    heightReads = 0;
    window.dispatchEvent(new Event('scroll'));
    return heightReads;
  }
  assert.equal(scrollReads(), 2);
  assert.equal(externalCalls, 1);
  first.destroy();
  assert.equal(scrollReads(), 1, 'the other viewer still receives scroll events');
  assert.equal(externalCalls, 2);
  second.destroy();
  assert.equal(scrollReads(), 0, 'destroyed viewers receive no scroll callbacks');
  assert.equal(externalCalls, 3, 'the unrelated listener remains attached');
});

await test('a tampered file or picture is refused', async () => {
  const env = JSON.parse(fixture.file);
  const code = env.code;
  const flipped = code.slice(0, 10) + (code[10] === 'A' ? 'B' : 'A') + code.slice(11);
  await assert.rejects(V.openFile(JSON.stringify({ ...env, code: flipped })), /format/);
  const id = Object.keys(env.assets)[0];
  const swapped = { ...env, assets: { [id]: { ...env.assets[id], data: Buffer.from([1, 2, 3]).toString('base64') } } };
  const { assets } = await V.openFile(JSON.stringify(swapped));
  assert.deepEqual(assets, {});
  await assert.rejects(V.openFile('{"hello":1}'), /format/);
  // A reserved DEFLATE block type fails after the stream was constructed.
  await assert.rejects(V.decodeCode('Bw.AAAAAAAA'), (error) => {
    assert.equal(error.message, 'format');
    assert.equal(V.errorText(error), '这个文件不完整或已损坏');
    return true;
  });
});

async function encrypt(text, rawKey) {
  const key = await crypto.subtle.importKey('raw', rawKey, { name: 'AES-GCM' }, false, ['encrypt']);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, gzipSync(Buffer.from(text, 'utf8'))));
  const out = new Uint8Array(4 + 12 + ct.length);
  out.set([0x44, 0x53, 0x47, 0x31]);
  out.set(iv, 4);
  out.set(ct, 16);
  return out;
}

const b64url = (bytes) => Buffer.from(bytes).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

await test('unsupported raw decompression asks for a newer browser', async () => {
  const NativeDecompressionStream = globalThis.DecompressionStream;
  const raw = crypto.getRandomValues(new Uint8Array(32));
  const blob = await encrypt(fixture.file, raw);
  const browserError = (error) => {
    assert.equal(V.errorText(error), '这个浏览器打不开，换个新版浏览器试试');
    assert.equal(error.message, 'browser');
    return true;
  };
  try {
    globalThis.DecompressionStream = undefined;
    await assert.rejects(V.openFile(fixture.file), browserError);
    // Model an API that supports gzip/deflate but rejects deflate-raw.
    globalThis.DecompressionStream = class {
      constructor(format) {
        if (format === 'deflate-raw') throw new TypeError('Unsupported compression format');
        return new NativeDecompressionStream(format);
      }
    };
    assert.equal(await V.decryptHosted(blob.buffer, b64url(raw)), fixture.file);
    await assert.rejects(V.openFile(fixture.file), browserError);
  } finally {
    globalThis.DecompressionStream = NativeDecompressionStream;
  }
});

await test('hosted links: fetch, decrypt with the key after #, open', async () => {
  const raw = crypto.getRandomValues(new Uint8Array(32));
  const blob = await encrypt(fixture.file, raw);
  assert.equal(await V.decryptHosted(blob.buffer, b64url(raw)), fixture.file);
  const seen = [];
  const fetchOk = async (url, init) => {
    seen.push([url, init.credentials]);
    return new Response(blob, { status: 200, headers: { 'Content-Type': 'application/octet-stream' } });
  };
  const opened = await V.openHosted('a1B2c3D4e5', b64url(raw), fetchOk);
  assert.deepEqual(seen, [['/api/v1/c/a1B2c3D4e5', 'omit']]);
  assert.equal(opened.conversation.entries.length, 14);
  assert.equal(opened.fileText, fixture.file);
  assert.equal(Object.keys(opened.assets).length, 1);
});

await test('hosted links: wrong key, missing blob, network, bad magic', async () => {
  const raw = crypto.getRandomValues(new Uint8Array(32));
  const blob = await encrypt(fixture.file, raw);
  const other = b64url(crypto.getRandomValues(new Uint8Array(32)));
  await assert.rejects(V.decryptHosted(blob.buffer, other), /key/);
  await assert.rejects(V.decryptHosted(blob.buffer, 'short'), /key|format/);
  const bad = blob.slice();
  bad[0] = 0x58;
  await assert.rejects(V.decryptHosted(bad.buffer, b64url(raw)), /format/);
  await assert.rejects(V.openHosted('a1B2c3D4e5', b64url(raw), async () => new Response(bad)), /format/);
  await assert.rejects(V.openHosted('a1B2c3D4e5', b64url(raw), async () => new Response('', { status: 404 })), /gone/);
  await assert.rejects(V.openHosted('a1B2c3D4e5', b64url(raw), async () => { throw new TypeError('offline'); }), /network/);
  assert.equal(V.errorText(new Error('gone')), '链接已过期或被删除');
  assert.equal(V.errorText(new Error('key')), '链接不完整');
});

await test('hosted links: body read failure is a network error', async () => {
  let pulls = 0;
  const body = new ReadableStream({
    pull(controller) {
      if (++pulls === 1) controller.enqueue(Uint8Array.of(0x44, 0x53, 0x47, 0x31));
      else controller.error(new TypeError('connection reset'));
    },
  }, { highWaterMark: 0 });
  await assert.rejects(V.openHosted('a1B2c3D4e5', b64url(new Uint8Array(32)), async () =>
    new Response(body, { status: 200 })), (error) => {
    assert.equal(V.errorText(error), '没能打开，检查网络后重试');
    assert.equal(error.message, 'network');
    return true;
  });
  assert.equal(pulls, 2);
});

await test('hosted links reject gzip output over the byte limit', async () => {
  const limit = 64 * 1024 * 1024;
  const envelope = JSON.parse(fixture.file);
  envelope.name = '中'.repeat(Math.floor(limit / 3) + 1);
  const text = JSON.stringify(envelope);
  assert.ok(text.length < limit);
  assert.ok(Buffer.byteLength(text, 'utf8') > limit);
  const raw = crypto.getRandomValues(new Uint8Array(32));
  const blob = await encrypt(text, raw);
  assert.ok(blob.length < 20 * 1024 * 1024);
  await assert.rejects(V.decryptHosted(blob.buffer, b64url(raw)), /format/);
});

await test('newer files ask for an update', async () => {
  const body = { v: 2, kind: 'conversation', schema: 2, title: 'x', start: '2026-10-24T00:00:00Z', entries: [] };
  await assert.rejects(Promise.resolve().then(() => V.readConversation(body)), /newer/);
  assert.equal(V.errorText(new Error('newer')), '需要更新 dsh-go 才能打开');
});


function conversation(overrides = {}) {
  return { v: 1, kind: 'conversation', schema: 1, title: 'Synthetic', start: '2026-10-24T00:00:00Z', entries: [], ...overrides };
}

await test('bounded conversation strings preserve Unicode pairs and their existing budgets', () => {
  for (const [field, max] of [['title', 120], ['model', 80], ['app', 40]]) {
    const split = 'a'.repeat(max - 2) + '😀x';
    const actual = V.readConversation(conversation({ [field]: '  ' + split + '  ' }))[field];
    assert.equal(actual, 'a'.repeat(max - 2) + '…', field);
    assert.ok(actual.isWellFormed(), field);
    assert.ok(actual.length <= max, field);
    assert.equal(V.readConversation(conversation({ [field]: 'a'.repeat(max - 2) + '😀' }))[field], 'a'.repeat(max - 2) + '😀');
    assert.equal(V.readConversation(conversation({ [field]: 'a'.repeat(max + 1) }))[field], 'a'.repeat(max - 1) + '…');
  }
  for (const [field, max] of [['text', 400000], ['source', 32]]) {
    const actual = V.readConversation(conversation({ entries: [{ type: 'user', [field]: 'a'.repeat(max - 1) + '😀x' }] })).entries[0][field];
    assert.equal(actual, 'a'.repeat(max - 1) + '…', field);
    assert.ok(actual.isWellFormed(), field);
    assert.ok(actual.length <= max + 1, field);
  }
  assert.equal(V.readConversation(conversation({ entries: [{ type: 'turn', end: 'a'.repeat(33) }] })).entries[0].end, 'a'.repeat(32) + '…');
});

await test('paragraph-ending backslashes remain literal while hard breaks still render', () => {
  function node(tag, text = '') {
    return {
      tag, children: [], ownText: text,
      appendChild(child) { this.children.push(child); return child; },
      set textContent(value) { this.ownText = value; this.children = []; },
      get textContent() { return this.ownText + this.children.map((c) => c.textContent).join(''); },
    };
  }
  const context = { document: { createElement: (tag) => node(tag), createTextNode: (text) => node('#text', text) } };
  // The public renderer runs unchanged; nodes record text and explicit line breaks.
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const cases = [
    { source: 'Path C:\\', blocks: [['p', 'Path C:\\', 0]] },
    { source: 'First line\nPath C:\\', blocks: [['p', 'First line\nPath C:\\', 0]] },
    { source: 'Path C:\\\n\nNext', blocks: [['p', 'Path C:\\', 0], ['p', 'Next', 0]] },
    { source: 'Path C:\\\n# Next', blocks: [['p', 'Path C:\\', 0], ['h1', 'Next', 0]] },
    { source: 'First\\\nNext', blocks: [['p', 'FirstNext', 1]] },
    { source: 'First  \nNext', blocks: [['p', 'FirstNext', 1]] },
    { source: 'First\nNext', blocks: [['p', 'First\nNext', 0]] },
  ];
  const actual = cases.map(({ source }) => {
    const reply = context.DshgoViewer.readConversation(conversation({ entries: [{ type: 'reply', text: source }] })).entries[0];
    assert.equal(reply.text, source);
    const parent = node('root');
    context.DshgoViewer.markdown(reply.text, parent);
    return parent.children.map((block) => [block.tag, block.textContent, block.children.filter((c) => c.tag === 'br').length]);
  });
  assert.deepEqual(actual, cases.map(({ blocks }) => blocks));
});

await test('paragraph spaces preserve hard-break ordering and long plain text', () => {
  const node = mountNode;
  const context = { document: { createElement: (tag) => node(tag), createTextNode: (text) => node('#text', text) } };
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const cases = [
    { source: 'A \nB', blocks: [['P', 'A \nB', 0]] },
    { source: 'A  \t\nB', blocks: [['P', 'A  \t\nB', 0]] },
    { source: 'A  \u00a0\nB', blocks: [['P', 'A  \u00a0\nB', 0]] },
    { source: 'A  \\\nB', blocks: [['P', 'AB', 1]] },
    { source: 'A \\\nB', blocks: [['P', 'A B', 1]] },
    { source: 'A\\  \nB', blocks: [['P', 'A\\B', 1]] },
    { source: 'A  \n# B', blocks: [['P', 'A', 0], ['H1', 'B', 0]] },
  ];
  const long = 'alpha' + ' '.repeat(16384) + 'x\nnext';
  cases.push({ source: long, blocks: [['P', long, 0]] });
  for (const { source, blocks } of cases) {
    const reply = context.DshgoViewer.readConversation(conversation({ entries: [{ type: 'reply', text: source }] })).entries[0];
    assert.equal(reply.text, source);
    const host = node('div');
    context.DshgoViewer.markdown(reply.text, host);
    assert.deepEqual(host.children.map((block) => [
      block.tagName, block.textContent, block.children.filter((child) => child.tagName === 'BR').length,
    ]), blocks);
  }
});

await test('markdown headings keep literal trailing hashes', () => {
  const node = mountNode;
  const context = { document: { createElement: (tag) => node(tag), createTextNode: (text) => node('#text', text) } };
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const cases = [
    { source: '# C#', tag: 'H1', text: 'C#' },
    { source: '## Release# \t', tag: 'H2', text: 'Release#' },
    { source: '### C# ###   ', tag: 'H3', text: 'C#' },
    { source: '# Plain ###', tag: 'H1', text: 'Plain' },
    { source: '# ###', tag: 'H1', text: '' },
    { source: '# Topic ### followed', tag: 'H1', text: 'Topic ### followed' },
    { source: '# **C#**', tag: 'H1', text: 'C#' },
  ];
  const actual = cases.map(({ source }) => {
    const reply = context.DshgoViewer.readConversation(conversation({ entries: [{ type: 'reply', text: source }] })).entries[0];
    assert.equal(reply.text, source);
    const host = node('div');
    context.DshgoViewer.markdown(reply.text, host);
    return host.children.map((block) => [block.tagName, block.textContent]);
  });
  const expected = cases.map(({ tag, text }) => [[tag, text]]);
  assert.deepEqual(actual, expected);
  // A long whitespace run inside a heading is parsed in one pass (no backtracking across it).
  const long = node('div');
  context.DshgoViewer.markdown('# ' + ' '.repeat(200000) + 'x', long);
  assert.deepEqual(long.children.map((block) => [block.tagName, block.textContent]), [['H1', 'x']]);
});

await test('table separators retain their grammar with long whitespace', () => {
  const node = mountNode;
  const context = { document: { createElement: (tag) => node(tag), createTextNode: (text) => node('#text', text) } };
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  function render(source) {
    const reply = context.DshgoViewer.readConversation(conversation({ entries: [{ type: 'reply', text: source }] })).entries[0];
    assert.equal(reply.text, source);
    const host = node('div');
    context.DshgoViewer.markdown(reply.text, host);
    return host;
  }
  const accepted = ['--', '|--', '--|', '|--|', ' :-- | --: | :---: ', '\t|\u00a0:--:\u2003|\ufeff'];
  const rejected = ['', '|', '||', '| -- || -- |', '| - |', '| : -- |', '| -- : |', '| -- x |', '| --\\|-- |', '| `--` |'];
  for (const [separators, count] of [[accepted, 1], [rejected, 0]]) {
    for (const separator of separators) {
      const host = render('| A | B |\n' + separator);
      const tables = host.children.filter((block) => block.tagName === 'TABLE');
      assert.equal(tables.length, count, JSON.stringify(separator));
      if (count) assert.deepEqual(tables[0].children[0].children[0].children.map((cell) => cell.textContent), ['A', 'B']);
    }
  }
  const header = '--' + ' '.repeat(16384) + 'x';
  const host = render('| 名称 |\n| ' + header + ' |\n| -- |');
  assert.deepEqual(host.children.map((block) => block.tagName), ['P', 'TABLE']);
  assert.equal(host.children[0].textContent, '| 名称 |');
  const table = host.children[1];
  assert.equal(table.children[0].children[0].children[0].textContent, header);
  assert.equal(table.children[1].children.length, 0);
});

await test('markdown preserves underscore boundaries and escaped table separators', () => {
  function node(tag, text = '') {
    return {
      tag, children: [], ownText: text,
      appendChild(child) { this.children.push(child); return child; },
      set textContent(value) { this.ownText = value; this.children = []; },
      get textContent() { return this.ownText + this.children.map((c) => c.textContent).join(''); },
    };
  }
  const context = { document: { createElement: (tag) => node(tag), createTextNode: (text) => node('#text', text) } };
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const walk = (n) => [n, ...n.children.flatMap(walk)];
  const cases = [
    { source: '_one_ (_two_) x_three_ *four* _five_', text: 'one (two) x_three_ four five', em: ['one', 'two', 'four', 'five'] },
    { source: 'a_x *y*_ **bold** _six_ \t_seven_.', text: 'a_x y_ bold six \tseven.', em: ['y', 'six', 'seven'] },
    { source: '(_**bold**_) and [_link_](https://example.test)', text: '(bold) and link', em: ['bold', 'link'] },
  ];
  const actual = cases.map(({ source }) => {
    const host = node('root');
    context.DshgoViewer.markdown(source, host);
    return { text: host.textContent, em: walk(host).filter((n) => n.tag === 'em').map((n) => n.textContent) };
  });
  assert.deepEqual(actual, cases.map(({ text, em }) => ({ text, em })));
  const host = node('root');
  context.DshgoViewer.markdown(String.raw`| A\|B | C |
| --- | --- |
| D\\|E | F |
| | G |`, host);
  assert.deepEqual(walk(host).filter((n) => n.tag === 'th' || n.tag === 'td').map((n) => n.textContent), [
    'A|B', 'C', String.raw`D\|E`, 'F', '', 'G',
  ]);
});

await test('export filename keeps complete Unicode pairs after existing cleaning', () => {
  // Expose the actual private function only in this VM, without a product API change.
  const source = readFileSync(join(here, '..', 'viewer.js'), 'utf8');
  const anchor = 'root.DshgoViewer = {';
  assert.equal(source.split(anchor).length, 2);
  const context = {};
  runInNewContext(source.replace(anchor, anchor + '\n fileNameForTest: fileName,'), context);
  const fileName = context.DshgoViewer.fileNameForTest;
  assert.equal(fileName('a'.repeat(39) + '😀x'), 'a'.repeat(39) + '.dshgo');
  assert.equal(fileName('a'.repeat(38) + '😀x'), 'a'.repeat(38) + '😀.dshgo');
  assert.equal(fileName('a'.repeat(41)), 'a'.repeat(40) + '.dshgo');
  assert.equal(fileName(' / ' + 'a'.repeat(39) + '😀x'), 'a'.repeat(39) + '.dshgo');
  assert.equal(fileName(' /:*?"<>| '), '对话.dshgo');
  assert.ok(fileName('a'.repeat(39) + '😀x').isWellFormed());
});

await test('thinking preview keeps complete Unicode pairs and the full body', () => {
  const source = readFileSync(join(here, '..', 'viewer.js'), 'utf8');
  const anchor = '  function mount(host, conv, opts) {';
  assert.equal(source.split(anchor).length, 2);
  function node() {
    return { children: [], style: {}, setAttribute() {}, addEventListener() {},
      appendChild(child) { this.children.push(child); return child; } };
  }
  const context = { document: { documentElement: {}, createElement: node, createElementNS: node } };
  // Enter the real nested renderer in this VM without mounting the replay controls.
  runInNewContext(source.replace(anchor, anchor + '\n var openKeys = {}; return thinkRow("preview", opts.text, false, 0);'), context);
  for (const [text, expected] of [
    ['a'.repeat(161), 'a'.repeat(160)],
    ['a'.repeat(158) + '😀x', 'a'.repeat(158) + '😀'],
    ['a'.repeat(159) + '😀x', 'a'.repeat(159)],
  ]) {
    const thought = context.DshgoViewer.readConversation(conversation({ entries: [{ type: 'reply', think: text }] })).entries[0].think;
    const row = context.DshgoViewer.mount(null, null, { text: thought });
    const preview = row.children[0].children.find((child) => child.className === 'dv-detail').textContent;
    assert.equal(preview, expected);
    assert.ok(preview.isWellFormed());
    assert.ok(preview.length <= 160);
    assert.equal(row.children[1].children[0].textContent, text);
  }
});

await test('only the latest file selection may deliver a result', async () => {
  const source = readFileSync(join(here, '..', 'viewer.js'), 'utf8');
  const mount = '  function mount(host, conv, opts) {';
  const end = "    document.addEventListener('drop', drop);\n  }";
  assert.equal(source.split(mount).length, 2);
  assert.equal(source.split(end).length, 2);
  // Keep the real take/openFile; only expose its promise and record mount's inputs.
  const bridged = source
    .replace(mount, mount + '\n    host.mounts.push({ conv: conv, assets: opts.assets, fileText: opts.fileText }); return;')
    .replace(end, "    document.addEventListener('drop', drop);\n    return take;\n  }");
  const code = JSON.parse(fixture.file).code;
  const results = [];
  for (const [lateText, tooLarge] of [[code, false], ['{"hello":1}', true], [code, true]]) {
    const nodes = [], titles = [], detached = [];
    const node = () => ({ appendChild() {}, addEventListener() {} });
    const document = {
      createElement() { const n = node(); nodes.push(n); return n; },
      addEventListener() {},
      removeEventListener(type) { detached.push(type); },
      set title(value) { titles.push(value); },
    };
    const context = { document, Blob, DecompressionStream, TextDecoder, crypto, atob, btoa };
    runInNewContext(bridged, context);
    const host = { ...node(), mounts: [] };
    const take = context.DshgoViewer.opener(host);
    const error = nodes.find((n) => n.className === 'dv-error');
    let release;
    const old = take({ size: code.length, text: () => new Promise((resolve) => { release = resolve; }) });
    await take({ size: tooLarge ? 32 * 1024 * 1024 + 1 : fixture.file.length, text: async () => fixture.file });
    release(lateText);
    await old; // Observe the old completion, not just the instant B finishes.
    results.push({
      mounts: host.mounts.map(({ conv, assets, fileText }) => ({
        title: conv.title, entries: conv.entries.length, images: Object.keys(assets).length, latestText: fileText === fixture.file,
      })),
      titles, detached, error: error.hidden ? null : error.textContent,
    });
  }
  assert.deepEqual(results, [
    {
      mounts: [{ title: '修复登录重复提交', entries: 14, images: 1, latestText: true }],
      titles: ['修复登录重复提交 · dsh-go'], detached: ['dragenter', 'dragover', 'dragleave', 'drop'], error: null,
    },
    { mounts: [], titles: [], detached: [], error: '文件太大' },
    { mounts: [], titles: [], detached: [], error: '文件太大' },
  ]);
});

await test('fenced code highlights only registered languages and tokens', () => {
  function element(tag, text = '') {
    const children = [];
    return {
      tag, children, className: '',
      appendChild(child) { children.push(child); return child; },
      addEventListener() {},
      set textContent(value) { text = String(value); children.length = 0; },
      get textContent() { return text + children.map((child) => child.textContent).join(''); },
    };
  }
  const context = {
    document: {
      createElement: (tag) => element(tag),
      createTextNode: (text) => element('#text', text),
    },
  };
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const code = 'constructor toString __proto__ hasOwnProperty valueOf ordinary const true 42';
  const languages = ['unknown-language', 'constructor', '__proto__', 'toString', 'js', 'javascript'];
  const actual = languages.map((language) => {
    const host = element('div');
    context.DshgoViewer.markdown('```' + language + '\n' + code + '\n```', host);
    const rendered = host.children[0].children[1].children[0];
    assert.equal(rendered.tag, 'code');
    assert.equal(rendered.textContent, code);
    return { language, tokens: rendered.children.filter((child) => child.className).map((child) => [child.textContent, child.className]) };
  });
  const known = [['const', 'dv-k'], ['true', 'dv-n'], ['42', 'dv-n']];
  assert.deepEqual(actual, [
    { language: 'unknown-language', tokens: [] },
    { language: 'constructor', tokens: [] },
    { language: '__proto__', tokens: [] },
    { language: 'toString', tokens: [] },
    { language: 'js', tokens: known },
    { language: 'javascript', tokens: known },
  ]);
});

await test('code fences close only with the same marker and sufficient length', () => {
  function node(tag, text = '') {
    return {
      tag, children: [], ownText: text,
      appendChild(child) { this.children.push(child); return child; },
      addEventListener() {},
      set textContent(value) { this.ownText = value; this.children = []; },
      get textContent() { return this.ownText + this.children.map((c) => c.textContent).join(''); },
    };
  }
  const context = { document: { createElement: (tag) => node(tag), createTextNode: (text) => node('#text', text) } };
  // Real markdown/codeBlock run unchanged; nodes record text and block membership, not layout.
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const cases = [
    { lines: ['```text', 'alpha', '```', 'outside'], language: 'text', body: 'alpha' },
    { lines: ['~~~text', 'alpha', '~~~~~', 'outside'], language: 'text', body: 'alpha' },
    {
      lines: ['````markdown', '```js', "console.log('hi');", '```', '````', 'outside'],
      language: 'markdown', body: "```js\nconsole.log('hi');\n```",
    },
    { lines: ['```text', 'before', '```~~~', 'after', '```', 'outside'], language: 'text', body: 'before\n```~~~\nafter' },
  ];
  const actual = cases.map(({ lines }) => {
    const parent = node('root');
    context.DshgoViewer.markdown(lines.join('\n'), parent);
    return parent.children.map((child) => child.className === 'dv-code'
      ? { kind: 'code', language: child.children[0].children[0].textContent, text: child.children[1].children[0].textContent }
      : { kind: child.tag, text: child.textContent });
  });
  assert.deepEqual(actual, cases.map(({ language, body }) => [
    { kind: 'code', language, text: body }, { kind: 'p', text: 'outside' },
  ]));
});

await test('code fence indentation agrees in rendering and streaming repair', () => {
  const node = mountNode;
  const context = { document: { createElement: (tag) => node(tag), createTextNode: (text) => node('#text', text) } };
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const cases = [
    { open: '', close: '   ', marker: '````', closes: true },
    { open: '\t', close: '\t', marker: '````', closes: true },
    { open: '\t', close: ' \t', marker: '````', closes: true },
    { open: '\t', close: '    ', marker: '~~~~', closes: true },
    { open: '', close: '    ', marker: '````', closes: false },
    { open: '   ', close: '    ', marker: '````', closes: false },
    { open: '', close: '\t', marker: '~~~~', closes: false },
  ];
  for (const { open, close, marker, closes } of cases) {
    const first = open + marker + 'markdown', candidate = close + marker;
    const body = closes ? 'value **' : candidate + '\nvalue **';
    const source = [first, body, closes ? candidate : marker, 'outside'].join('\n');
    const reply = context.DshgoViewer.readConversation(conversation({ entries: [{ type: 'reply', text: source }] })).entries[0];
    assert.equal(reply.text, source);
    const host = node('div');
    context.DshgoViewer.markdown(reply.text, host);
    assert.deepEqual(host.children.map((block) => block.className === 'dv-code'
      ? ['code', block.children[0].children[0].textContent, block.children[1].children[0].textContent]
      : [block.tagName, block.textContent]), [['code', 'markdown', body], ['P', 'outside']]);
    const prefix = [first, candidate, 'value **'].join('\n');
    assert.equal(context.DshgoViewer.repairStream(prefix), closes ? prefix + '**' : prefix);
  }
});

await test('streaming repair treats fences the way the renderer does', () => {
  // A shorter fence inside a longer one is code, so its text is left alone.
  assert.equal(V.repairStream('````text\n```\nvalue **'), '````text\n```\nvalue **');
  assert.equal(V.repairStream('```text\n~~~\nvalue **'), '```text\n~~~\nvalue **');
  // Once the block is closed, an unfinished bold run outside it is completed.
  assert.equal(V.repairStream('````text\n```\n````\nvalue **'), '````text\n```\n````\nvalue ****');
});

await test('markdown starts a sibling list when its ordered kind changes', () => {
  const node = mountNode;
  const context = { document: { createElement: (tag) => node(tag), createTextNode: (text) => node('#text', text) } };
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const isList = (n) => n.tagName === 'OL' || n.tagName === 'UL';
  const shape = (list) => [
    list.tagName, list.tagName === 'OL' ? (list.start ?? 1) : null,
    list.children.map((li) => [li.textContent, ...li.children.filter(isList).map(shape)]),
  ];
  const cases = [
    { source: '1. 打开设置\n2. 保存\n- 提示', lists: [
      ['OL', 1, [['打开设置'], ['保存']]], ['UL', null, [['提示']]],
    ] },
    { source: '- 提示\n3. 第三步\n4. 第四步', lists: [
      ['UL', null, [['提示']]], ['OL', 3, [['第三步'], ['第四步']]],
    ] },
    { source: '1. 主项\n   - 子提示\n   2. 子步骤\n2. 下一项', lists: [
      ['OL', 1, [['主项子提示子步骤', ['UL', null, [['子提示']]], ['OL', 2, [['子步骤']]]], ['下一项']]],
    ] },
    { source: '1. 一\n2. 二', lists: [['OL', 1, [['一'], ['二']]]] },
    { source: '- 概览\n0. 准备\n1. 运行', lists: [['UL', null, [['概览']]], ['OL', 0, [['准备'], ['运行']]]] },
    { source: '- 一\n- 二', lists: [['UL', null, [['一'], ['二']]]] },
  ];
  const actual = cases.map(({ source }) => {
    const reply = context.DshgoViewer.readConversation(conversation({ entries: [{ type: 'reply', text: source }] })).entries[0];
    assert.equal(reply.text, source);
    const host = node('div');
    context.DshgoViewer.markdown(reply.text, host);
    return host.children.map(shape);
  });
  const expected = cases.map(({ lists }) => lists);
  assert.deepEqual(actual.slice(3), expected.slice(3));
  assert.deepEqual(actual, expected);
});

await test('inline code at the start of a line does not open a fence', () => {
  const node = mountNode;
  const context = { document: { createElement: (tag) => node(tag), createTextNode: (text) => node('#text', text) } };
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  function render(source) {
    const reply = context.DshgoViewer.readConversation(conversation({ entries: [{ type: 'reply', text: source }] })).entries[0];
    assert.equal(reply.text, source);
    const host = node('div');
    context.DshgoViewer.markdown(reply.text, host);
    return host.children.map((block) => block.className === 'dv-code'
      ? ['code', block.children[0].children[0].textContent, block.children[1].children[0].textContent]
      : [block.tagName, block.textContent, block.children.filter((n) => n.tagName === 'CODE').map((n) => n.textContent)]);
  }
  for (const [open, close] of [['```text', '```'], ['~~~text`info', '~~~']]) {
    assert.deepEqual(render([open, 'alpha', close, '', 'outside'].join('\n')),
      [['code', 'text', 'alpha'], ['P', 'outside', []]]);
    const prefix = open + '\nvalue **';
    assert.equal(context.DshgoViewer.repairStream(prefix), prefix);
  }
  for (const [indent, marker, code] of [['', '```', 'example'], ['', '````', '**literal**'], ['   ', '```', 'example'], ['\t', '```', 'example']]) {
    const first = indent + marker + code + marker;
    assert.deepEqual(render(first + '\n\noutside'), [['P', indent + code, [code]], ['P', 'outside', []]]);
    const prefix = first + '\n\nvalue **';
    assert.equal(context.DshgoViewer.repairStream(prefix), prefix + '**');
  }
});

await test('table separators are consumed with or without edge pipes', () => {
  const node = mountNode;
  const context = { document: { createElement: (tag) => node(tag), createTextNode: (text) => node('#text', text) } };
  runInNewContext(readFileSync(join(here, '..', 'viewer.js'), 'utf8'), context);
  const rows = (section) => section.children.map((row) => row.children.map((cell) => cell.textContent));
  for (const separator of ['| -- | -- |', '-- | --', '-- | -- |', '| -- | --']) {
    const source = ['| A | B |', separator, '| a | b |', 'after'].join('\n');
    const reply = context.DshgoViewer.readConversation(conversation({ entries: [{ type: 'reply', text: source }] })).entries[0];
    assert.equal(reply.text, source);
    const host = node('div');
    context.DshgoViewer.markdown(reply.text, host);
    assert.deepEqual(host.children.map((block) => block.tagName === 'TABLE'
      ? ['TABLE', rows(block.children[0]), rows(block.children[1])]
      : [block.tagName, block.textContent]), [['TABLE', [['A', 'B']], [['a', 'b']]], ['P', 'after']]);
  }
});

console.log(`${passed} passed`);
