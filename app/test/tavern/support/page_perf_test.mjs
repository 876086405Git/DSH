// Runs the cards' pages' lightening helpers (tavern_page_perf.dart:
// dshOffscreen, dshCalm, dshPerf; tavern_page_perf_test.dart writes them to
// the file DSH_PAGE_SCRIPTS names) on a bare global with just enough of a
// page, and checks what they do.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const scripts = JSON.parse(readFileSync(process.env.DSH_PAGE_SCRIPTS, 'utf8'));

function page(extra = {}) {
  const window = { console, ...extra };
  window.window = window;
  vm.createContext(window);
  for (const code of Object.values(scripts)) vm.runInContext(code, window);
  return window;
}

/** An element as far as the helpers look: classes, its media, a style. */
function element(media = [], frames = []) {
  const classes = new Set();
  return {
    classList: {
      contains: (c) => classes.has(c),
      toggle: (c, on) => (on ? classes.add(c) : classes.delete(c)),
    },
    querySelectorAll: (query) => query === 'video,audio' ? media : frames,
    get off() {
      return classes.has('dsh-off');
    },
  };
}

function medium(playing) {
  return {
    paused: !playing,
    plays: 0,
    pause() {
      this.paused = true;
    },
    play() {
      this.paused = false;
      this.plays++;
      return Promise.resolve();
    },
  };
}

function observed() {
  const observers = [];
  class IntersectionObserver {
    constructor(callback, options) {
      this.callback = callback;
      this.options = options;
      this.targets = new Set();
      this.pending = [];
      observers.push(this);
    }
    observe(t) {
      this.targets.add(t);
    }
    unobserve(t) {
      this.targets.delete(t);
    }
    tell(target, isIntersecting) {
      this.callback([{ target, isIntersecting }]);
    }
    takeRecords() { return this.pending.splice(0); }
  }
  return { observers, IntersectionObserver };
}

test('dshOffscreen: one observer, a screen of margin; out of sight is off, the tail never', () => {
  const { observers, IntersectionObserver } = observed();
  const w = page({ IntersectionObserver });
  const sight = vm.runInContext('dshOffscreen()', w);
  assert.equal(observers.length, 1);
  assert.equal(observers[0].options.rootMargin, '100% 0px');
  const old = element();
  const tail = element();
  sight.watch(old, false);
  sight.watch(tail, true);
  // Not heard of yet: off, unless it is the tail.
  assert.equal(old.off, true);
  assert.equal(tail.off, false);
  assert.equal(observers[0].targets.size, 2);
  observers[0].tell(old, true);
  assert.equal(old.off, false);
  observers[0].tell(old, false);
  assert.equal(old.off, true);
  observers[0].tell(tail, false);
  assert.equal(tail.off, false);
  // No longer the tail (a newer message came): out of sight, it goes off.
  sight.watch(tail, false);
  assert.equal(tail.off, true);
  // Watched again, it is not observed twice; gone, it is not observed.
  sight.watch(old, false);
  assert.equal(observers[0].targets.size, 2);
  sight.unwatch(old);
  assert.equal(observers[0].targets.size, 1);
});

test('dshOffscreen: playing media pause out of sight and go on when back; paused ones stay', () => {
  const { observers, IntersectionObserver } = observed();
  const w = page({ IntersectionObserver });
  const sight = vm.runInContext('dshOffscreen()', w);
  const video = medium(true);
  const still = medium(false);
  const m = element([video, still]);
  sight.watch(m, false);
  observers[0].tell(m, true);
  assert.equal(video.paused, false);
  const plays = video.plays;
  observers[0].tell(m, false);
  assert.equal(video.paused, true);
  observers[0].tell(m, true);
  assert.equal(video.paused, false);
  assert.equal(video.plays, plays + 1);
  assert.equal(still.paused, true);
  assert.equal(still.plays, 0);
  observers[0].tell(m, false);
  sight.unwatch(m);
  observers[0].tell(m, true); // Already queued when the row was removed.
  assert.equal(video.paused, true);
  assert.equal(video.plays, plays + 1);

  // Repainting .mes_text can start watching the same owner again. Its old
  // notification is stale; another row's queued observation still applies.
  sight.watch(m, false);
  const neighbour = medium(true);
  const other = element([neighbour]);
  sight.watch(other, false);
  assert.equal(neighbour.paused, true);
  observers[0].pending.push({ target: m, isIntersecting: true }, { target: other, isIntersecting: true });
  sight.unwatch(m);
  sight.watch(m, false);
  observers[0].callback(observers[0].takeRecords());
  assert.equal(video.paused, true);
  assert.equal(neighbour.paused, false);
  observers[0].tell(m, true); // A fresh delivery for the rewatched owner.
  assert.equal(video.paused, false);
});

test('offscreen front documents pause playing media, including a player that starts later', () => {
  const { observers, IntersectionObserver } = observed();
  const w = page({ IntersectionObserver });
  const sight = vm.runInContext('dshOffscreen()', w);
  const started = medium(true), late = medium(false), stopped = medium(false);
  let onPlay;
  const doc = {
    querySelectorAll: () => [started, late, stopped],
    addEventListener: (event, handler) => { if (event === 'play') onPlay = handler; },
  };
  const row = element([], [{ contentDocument: doc }, { contentDocument: null }]);
  sight.watch(row, true);
  sight.frontMedia(row, doc);
  sight.watch(row, false);
  assert.equal(started.paused, true);
  late.paused = false;
  onPlay({ target: Object.assign(late, { localName: 'audio' }) });
  assert.equal(late.paused, true);
  observers[0].tell(row, true);
  assert.deepEqual([started.plays, late.plays, stopped.plays], [1, 1, 0]);
  // A document finishing its load after the row went off screen is paused too.
  observers[0].tell(row, false);
  const alreadyPlaying = medium(true);
  sight.frontMedia(row, { ...doc, querySelectorAll: () => [alreadyPlaying] });
  assert.equal(alreadyPlaying.paused, true);
});

function style(values, priorities = {}) {
  return Object.defineProperties({ filter: '', backdropFilter: '', animationIterationCount: '', ...values }, {
    getPropertyPriority: { value: (name) => priorities[name] || '' },
    setProperty: { value(name, value, priority) {
      this[name.replace(/-([a-z])/g, (_, c) => c.toUpperCase())] = value;
      priorities[name] = priority;
    } },
  });
}

test('dshCalm: blur and backdrop blur go, other filters stay, endless animations play once', () => {
  const glass = style({ backdropFilter: 'blur(12px) saturate(1.4)', filter: 'blur(4px) brightness(1.2)' });
  const pulse = style({ animationIterationCount: 'infinite, 2' });
  const frame = style({ filter: 'blur(2px)' });
  const keep = style({ filter: 'drop-shadow(0 0 2px red)', animationIterationCount: '3' });
  const inline = style({ filter: 'blur(1px)' });
  let readsOfLocked = 0;
  const sheets = [
    { cssRules: [{ style: glass }, { cssRules: [{ style: pulse }] }, { cssRules: [{ style: frame }] }, { style: keep }] },
    {
      get cssRules() {
        readsOfLocked++;
        throw new Error('SecurityError');
      },
    },
  ];
  let scans = 0, receive, onLoad;
  const doc = {
    documentElement: {}, styleSheets: sheets,
    querySelectorAll() { scans++; return [{ style: inline }]; },
    addEventListener(name, fn) { if (name === 'load') onLoad = fn; },
  };
  const w = page({
    document: doc,
    MutationObserver: class { constructor(fn) { receive = fn; } observe() {} },
  });
  doc.defaultView = w;
  vm.runInContext('dshCalm()', w);
  assert.equal(glass.backdropFilter, 'none');
  assert.equal(glass.filter, 'brightness(1.2)');
  assert.equal(pulse.animationIterationCount, '1, 2');
  assert.equal(frame.filter, 'none');
  assert.deepEqual(keep, style({ filter: 'drop-shadow(0 0 2px red)', animationIterationCount: '3' }));
  assert.equal(inline.filter, 'none');
  let subtrees = 0;
  const el = (name, style, other = {}) => ({
    localName: name, style, nodeType: 1, isConnected: true, hasAttribute: () => !!style, ...other,
  });
  const historical = el('span', style({ filter: 'blur(8px)' }));
  for (let i = 0; i < 40; i++) {
    const newStyle = el('style', null, { sheet: { cssRules: [{ style: style({ animationIterationCount: 'infinite' }) }] } });
    const row = el('div', null, {
      firstElementChild: newStyle,
      querySelectorAll() { subtrees++; return [newStyle]; },
    });
    newStyle.parentElement = row;
    receive([{ type: 'childList', target: doc.documentElement, addedNodes: [row] },
      { type: 'childList', target: row, addedNodes: [newStyle] }]);
    assert.equal(newStyle.sheet.cssRules[0].style.animationIterationCount, '1');
  }
  receive([{ type: 'attributes', target: historical }]);
  assert.equal(historical.style.filter, 'none', 'an existing card can add a blur later');
  assert.equal(scans, 1);
  assert.equal(subtrees, 40);
  assert.equal(readsOfLocked, 1);
  // Newly loaded same-origin sheets and replaced style text are processed.
  const late = el('link', null, { sheet: { cssRules: [{ style: style({ filter: 'blur(8px)' }) }] } });
  onLoad({ target: late });
  assert.equal(late.sheet.cssRules[0].style.filter, 'none');
  const edited = el('style', null, { sheet: { cssRules: [{ style: style({ animationIterationCount: 'infinite' }) }] } });
  receive([{ type: 'characterData', target: { nodeType: 3, parentElement: edited }, addedNodes: [] }]);
  assert.equal(edited.sheet.cssRules[0].style.animationIterationCount, '1');
});

test('low power visits each document once and applies later changes to its own front end', () => {
  const observers = [], documents = [];
  class MutationObserver {
    constructor(fn) { this.receive = fn; }
    observe(root) { observers.push([root, this]); }
  }
  function cardDocument() {
    const rule = style({
      filter: 'blur(var(--radius))brightness(1.2) url("#blur(5)")', animationIterationCount: 'var(--infinite), infinite',
      color: 'red',
    }, { filter: 'important', 'animation-iteration-count': 'important' });
    const doc = {
      documentElement: {}, styleSheets: [{ cssRules: [{ style: rule }] }],
      scans: 0, querySelectorAll() { this.scans++; return []; }, addEventListener() {},
      defaultView: { MutationObserver },
    };
    documents.push(doc);
    return { doc, rule };
  }
  const { doc: parent } = cardDocument();
  const w = page({ document: parent, MutationObserver });
  const calm = vm.runInContext('dshCalm', w);
  calm();
  const children = [cardDocument(), cardDocument()];
  for (const { doc, rule } of children) {
    // A stream row may register its document before the front-end load hook.
    calm({ ownerDocument: doc });
    calm(doc);
    calm({ ownerDocument: doc });
    assert.equal(rule.filter, 'brightness(1.2) url("#blur(5)")');
    assert.equal(rule.animationIterationCount, 'var(--infinite), 1');
    assert.equal(rule.color, 'red');
    assert.equal(rule.getPropertyPriority('filter'), 'important');
    assert.equal(rule.getPropertyPriority('animation-iteration-count'), 'important');
  }
  assert.deepEqual(documents.map((doc) => doc.scans), [1, 1, 1]);
  assert.deepEqual(observers.map(([root]) => root), documents.map((doc) => doc.documentElement));
  const late = { localName: 'div', isConnected: true, hasAttribute: () => true,
    style: style({ backdropFilter: 'blur(20px)', filter: 'blur(4px)', animationIterationCount: 'infinite' }) };
  observers[2][1].receive([{ type: 'attributes', target: late }]);
  assert.deepEqual(late.style, style({ backdropFilter: 'none', filter: 'none', animationIterationCount: '1' }));
  assert.deepEqual(documents.map((doc) => doc.scans), [1, 1, 1]);
});

test('dshPerf: frames, those over 50 ms, the longest, every 5 s; nothing for a span without frames', () => {
  let frame = null;
  let every = null;
  let now = 0;
  const posted = [];
  const w = page({
    performance: { now: () => now },
    requestAnimationFrame: (f) => {
      frame = f;
    },
    setInterval: (f, ms) => {
      every = { f, ms };
    },
  });
  vm.runInContext('dshPerf', w)(
    (o) => posted.push(JSON.parse(JSON.stringify(o))),
    () => ({ mes: 3 }),
  );
  assert.equal(every.ms, 5000);
  for (const t of [16, 32, 48, 130, 146, 2000, 2016]) frame(t);
  now = 5000;
  every.f();
  // 2000 after 146 is a pause, not a frame.
  assert.deepEqual(posted, [{ type: 'perf', span: 5000, frames: 5, long: 1, worst: 82, mes: 3 }]);
  now = 10000;
  every.f();
  assert.equal(posted.length, 1);
});

test('styles added or replaced after a draw keep their message root', () => {
  const w = page();
  const listeners = new Map();
  const chat = {
    addEventListener(type, listener, capture) {
      if (capture) listeners.set(type, listener);
    },
  };
  const report = (type, target) => listeners.get(type)?.({ target, currentTarget: chat });
  const row = {
    parentElement: chat,
    dataset: {},
    classList: { contains: (name) => name === 'mes' },
    querySelector: () => box,
  };
  const styles = [];
  const box = {
    parentElement: row, dataset: {},
    contains: (node) => styles.includes(node),
    querySelectorAll: () => styles,
  };
  const sheet = () => ({ cssRules: [{ selectorText: 'body .weather' }, { selectorText: '#chat .weather' }] });
  const style = () => ({ localName: 'style', parentElement: box, sheet: sheet() });
  const first = style();
  styles.push(first);
  // Page startup installs resource listeners before the initial draw.
  w.dshWatchStyles?.(chat);
  w.dshScope(row);
  const local = first.sheet.cssRules[0].selectorText;
  assert.notEqual(local, 'body .weather');

  first.sheet = sheet();
  report('load', first);
  assert.deepEqual(first.sheet.cssRules.map((r) => r.selectorText), [local, '#chat .weather']);

  const later = style();
  styles.push(later);
  report('error', later); // An imported resource can fail while the local rules exist.
  assert.deepEqual(later.sheet.cssRules.map((r) => r.selectorText), [local, '#chat .weather']);

  row.dataset.streaming = '1';
  later.sheet = sheet();
  report('load', later);
  assert.equal(later.sheet.cssRules[0].selectorText, 'body .weather');
});

test("dshScope: a page's html, body and :root styles stay in its message", () => {
  const w = page();
  const rule = (selectorText, inner) => ({ selectorText, ...(inner ? { cssRules: inner } : {}) });
  const rules = [
    rule('html, body'),
    rule('body'),
    rule('body.dark .card > p'),
    rule(':root'),
    rule('.tbody, #body, .x body-y'),
    { cssRules: [rule('body')] }, // an @media block
    rule('html body .card'),
    rule('html > body'),
    rule(':root body, body'),
    rule('body, dsh-letter::part(body)'),
    rule(':is(body) .x'),
  ];
  const box = {
    dataset: {},
    classList: { contains: (c) => c === 'mes_text' },
    querySelectorAll: () => [{ sheet: { cssRules: rules } }],
  };
  vm.runInContext('dshScope', w)(box);
  const at = `.mes_text[data-dsh-scope="${box.dataset.dshScope}"]`;
  assert.equal(rules[0].selectorText, `${at}, ${at}`);
  assert.equal(rules[1].selectorText, at);
  assert.equal(rules[2].selectorText, `${at}.dark .card > p`);
  assert.equal(rules[3].selectorText, at);
  assert.equal(rules[4].selectorText, '.tbody, #body, .x body-y'); // not the element names
  assert.equal(rules[5].cssRules[0].selectorText, at);
  // html body, html > body and :root body are one root here, not one inside another.
  assert.equal(rules[6].selectorText, `${at} .card`);
  assert.equal(rules[7].selectorText, at);
  assert.equal(rules[8].selectorText, `${at}, ${at}`);
  // A ::part() argument is a part's name, not the page's body.
  assert.equal(rules[9].selectorText, `${at}, dsh-letter::part(body)`);
  assert.equal(rules[10].selectorText, `:is(${at}) .x`);
  // A sheet already done is left as it is.
  vm.runInContext('dshScope', w)(box);
  assert.equal(rules[1].selectorText, at);
});

test('twenty two-block floors retain measured height and bound active frame owners', () => {
  const { observers, IntersectionObserver } = observed();
  const ticks = [], events = new Set();
  let timers = 0, listeners = 0, built = 0, peak = 0;
  const w = page({
    IntersectionObserver, innerHeight: 640,
    requestAnimationFrame: (f) => ticks.push(f),
    addEventListener: (name, fn) => events.add(fn),
    removeEventListener: (name, fn) => events.delete(fn),
    document: { createElement: () => ({
      style: {}, isConnected: true,
      getBoundingClientRect() {
        const height = this.firstElementChild ? this.firstElementChild.height : parseFloat(this.style.height);
        return { top: this.top, bottom: this.top + height, height };
      },
      appendChild(frame) { this.firstElementChild = frame; frame.parent = this; },
    }) },
  });
  const sight = vm.runInContext('dshOffscreen()', w);
  const slots = [];
  const floors = Array.from({ length: 20 }, () => element());
  for (const floor of floors) {
    sight.watch(floor, false);
    for (let k = 0; k < 2; k++) {
      sight.front(floor, { after(slot) { slot.top = slots.length * 160; slots.push(slot); } }, () => {
        built++; timers++; listeners++; peak = Math.max(peak, timers);
        return {
          height: k === 0 ? 278 : 199, style: {},
          _dshRelease() { listeners--; },
          remove() {
            if (this.parent) { timers--; this.parent.firstElementChild = null; this.parent = null; }
          },
        };
      });
    }
  }
  const update = (group) => {
    observers[1].callback(slots.map((target, i) => ({ target, isIntersecting: group.includes(i) })));
    while (ticks.length) ticks.shift()();
  };
  assert.equal(built, 0);
  update([0, 1, 2, 3]);
  assert.equal(timers, 4);
  update([34, 35, 36, 37, 38, 39]);
  assert.equal(listeners, 6);
  assert.equal(slots[0].style.height, '278px');
  assert.equal(slots[1].style.height, '199px');
  update([0, 1]);
  assert.equal(slots[0].firstElementChild.style.height, '278px');
  assert.equal(timers, 2);
  // A card can dismiss its own frame. Its parent-side subscriptions must
  // still be released when the slot leaves, and it can be opened again.
  slots[0].firstElementChild.remove();
  update([1]);
  assert.equal(listeners, 1);
  update([0, 1]);
  assert.equal(timers, 2);
  update(slots.map((_, i) => i));
  assert.equal(timers, 8);
  assert.equal(events.size, 1);
  // Rankings can change while every short placeholder is still intersecting.
  slots.forEach((slot) => { slot.top -= 5000; });
  for (const scroll of events) scroll();
  while (ticks.length) ticks.shift()();
  assert.equal(slots[0].firstElementChild, null);
  assert.equal(peak, 8);
  for (const floor of floors) sight.unwatch(floor);
  while (ticks.length) ticks.shift()();
  assert.equal(timers, 0);
  assert.equal(listeners, 0);
  assert.equal(events.size, 0);
  assert.equal(observers[1].targets.size, 0);
  // An intersection queued before a removal cannot resurrect its frame.
  update([0]);
  assert.equal(timers, 0);
});
