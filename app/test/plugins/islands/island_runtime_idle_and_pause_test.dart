// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/plugins/seams/seat_models.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/plugins/islands/islands.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'support/fakes.dart' as island_fakes;
import '../../web/support/fake_webview.dart' as web_fakes;

class _GatedAttachPlatform extends island_fakes.FakeIslandPlatform {
  final attachGate = Completer<void>();

  @override
  Future<bool> attach(int webViewId, {required bool dark, required int textZoom}) async {
    calls.add('attach-start $webViewId');
    await attachGate.future;
    calls.add('attach-end $webViewId');
    return true;
  }
}

class _IdWebViewPlatform extends web_fakes.FakeWebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(PlatformWebViewControllerCreationParams params) {
    final c = _IdController(params);
    controllers.add(c);
    return c;
  }
}

class _IdController extends web_fakes.FakeWebViewController {
  _IdController(super.params);

  @override
  Future<void> setOnPlatformPermissionRequest(
    void Function(PlatformWebViewPermissionRequest request) onPermissionRequest,
  ) async {}
}

class _UnavailableWebViewPlatform extends WebViewPlatform {}

void main() {
  group('IslandHost & IslandHandle pause lifecycle', () {
    testWidgets('detachView pauses immediately during hiddenGrace and attachView/setVisible resumes', (tester) async {
      final previousWeb = WebViewPlatform.instance;
      final web = _IdWebViewPlatform();
      WebViewPlatform.instance = web;
      addTearDown(() => WebViewPlatform.instance = previousWeb ?? _UnavailableWebViewPlatform());

      final platform = island_fakes.FakeIslandPlatform();
      final host = IslandHost(platform: platform, assets: island_fakes.TestIslandAssets());
      await tester.pump();

      final spec = IslandSpec(
        host: HostRef.local,
        slot: 'settings.section',
        form: IslandForm.page,
        cell: 'models',
      );
      final handle = await host.acquire(
        spec,
        url: Uri.parse('http://127.0.0.1:3080/?token=t'),
        theme: IslandTheme.fromTheme(ThemeData.light()),
      );
      expect(handle, isNotNull);
      expect(handle!.paused, isFalse);

      // Closing the view drops views to 0 and immediately pauses during hiddenGrace.
      host.detachView(handle);
      await tester.pump();
      expect(handle.views, 0);
      expect(handle.visible, isFalse);
      expect(handle.paused, isTrue);
      expect(platform.calls.where((c) => c == 'pause'), hasLength(1));

      // Re-acquiring while still warm resumes cleanly.
      final warm = await host.acquire(
        spec,
        url: Uri.parse('http://127.0.0.1:3080/?token=t'),
        theme: IslandTheme.fromTheme(ThemeData.light()),
      );
      expect(warm, same(handle));
      await tester.pump();
      expect(handle.paused, isFalse);
      expect(platform.calls.where((c) => c == 'resume'), hasLength(1));
      host.dispose();
      await tester.pump();
    });

    testWidgets('IslandHandle replays _wantPaused after _platform.attach completes', (tester) async {
      final previousWeb = WebViewPlatform.instance;
      final web = _IdWebViewPlatform();
      WebViewPlatform.instance = web;
      addTearDown(() => WebViewPlatform.instance = previousWeb ?? _UnavailableWebViewPlatform());

      final platform = _GatedAttachPlatform();
      final assets = island_fakes.TestIslandAssets();
      final book = await assets.recipes;
      final spec = IslandSpec(host: HostRef.local, slot: 'main', form: IslandForm.page, cell: 'demo');
      final handle = IslandHandle(
        spec: spec,
        url: Uri.parse('http://127.0.0.1:3080/?token=t'),
        target: const {},
        recipe: book.recipeFor('main'),
        book: book,
        assets: assets,
        platform: platform,
        theme: IslandTheme.fromTheme(ThemeData.light()),
      );
      addTearDown(handle.close);

      final starting = handle.start();
      await tester.pump();
      // Pause requested while attach is still pending: queued, not sent before attach completes.
      await handle.pause();
      expect(handle.paused, isFalse);
      expect(platform.calls.contains('pause'), isFalse);

      platform.attachGate.complete();
      await starting;
      expect(handle.paused, isTrue);
      expect(
        platform.calls,
        containsAllInOrder(['attach-start ${handle.webViewId}', 'attach-end ${handle.webViewId}', 'pause']),
      );
      await handle.close();
      await tester.pump();
    });
  });

  group('island.js zero idle polling, storage hooks, and scoped MutationObserver (under Node)', () {
    test('uses Storage.prototype hooks + storage event, bounded overlay hit window, and ignores hidden SPA noise', () async {
      final dir = Directory.systemTemp.createTempSync('dsh-island-perf-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final runner = File('${dir.path}/check.mjs')
        ..writeAsStringSync(r'''
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

const islandSource = fs.readFileSync(process.env.ISLAND_JS, 'utf8');

let now = 1000;
let seq = 0;
const timers = new Map();
const intervals = new Map();
const setTimeoutV = (fn, ms) => { const id = ++seq; timers.set(id, { at: now + Math.max(0, +ms || 0), fn, id }); return id; };
const setIntervalV = (fn, ms) => { const id = ++seq; intervals.set(id, { at: now + Math.max(1, +ms || 1), every: Math.max(1, +ms || 1), fn, id }); return id; };
const clearTimer = (id) => { timers.delete(id); intervals.delete(id); };

async function settle() {
  for (let i = 0; i < 4; i++) await new Promise((r) => setImmediate(r));
}
async function advance(ms) {
  const limit = now + ms;
  await settle();
  for (;;) {
    let next = null;
    for (const t of timers.values()) if (!next || t.at < next.at) next = t;
    for (const t of intervals.values()) if (!next || t.at < next.at) next = t;
    if (!next || next.at > limit) break;
    now = Math.max(now, next.at);
    if (next.every) next.at = now + next.every;
    else timers.delete(next.id);
    next.fn();
    await settle();
  }
  now = limit;
}

class El {
  constructor(tag, attrs = {}) {
    this.nodeType = 1;
    this.tagName = tag.toUpperCase();
    this.attrs = { ...attrs };
    this.kids = [];
    this.parentElement = null;
    this.box = { left: 10, top: 20, width: 100, height: 40 };
    this.rectReads = 0;
    this.style = { setProperty() {}, removeProperty() {} };
  }
  get children() { return this.kids.slice(); }
  get firstElementChild() { return this.kids[0] || null; }
  get nextElementSibling() { const p = this.parentElement; return p ? p.kids[p.kids.indexOf(this) + 1] || null : null; }
  get isConnected() { let e = this; while (e.parentElement) e = e.parentElement; return e === html; }
  get textContent() { return ''; }
  getAttribute(n) { return n in this.attrs ? String(this.attrs[n]) : null; }
  setAttribute(n, v) { this.attrs[n] = String(v); }
  hasAttribute(n) { return n in this.attrs; }
  removeAttribute(n) { delete this.attrs[n]; }
  toggleAttribute(n, f) { const on = f === undefined ? !(n in this.attrs) : !!f; if (on) this.attrs[n] = ''; else delete this.attrs[n]; return on; }
  append(...els) { for (const e of els) { e.parentElement = this; this.kids.push(e); } return this; }
  appendChild(e) { this.append(e); return e; }
  contains(o) { for (let e = o; e; e = e.parentElement) if (e === this) return true; return false; }
  descendants() { const a = []; const w = (e) => { for (const k of e.kids) { a.push(k); w(k); } }; w(this); return a; }
  matches(sel) {
    return sel.split(',').some((p) => {
      const m = /^\[([\w-]+)(?:(~?)="([^"]*)")?\]$/.exec(p.trim());
      if (!m) return false;
      const v = this.getAttribute(m[1]);
      if (v === null) return false;
      if (m[3] === undefined) return true;
      return m[2] === '~' ? v.split(/\s+/).includes(m[3]) : v === m[3];
    });
  }
  closest(sel) { for (let e = this; e; e = e.parentElement) if (e.matches(sel)) return e; return null; }
  querySelectorAll(sel) { return this.descendants().filter((e) => e.matches(sel)); }
  querySelector(sel) { return this.querySelectorAll(sel)[0] || null; }
  getBoundingClientRect() { this.rectReads++; return { ...this.box, right: this.box.left + this.box.width, bottom: this.box.top + this.box.height }; }
}

const html = new El('html');
const head = new El('head');
const body = new El('body');
const spaRoot = new El('div', { id: 'root' });
const hiddenChat = new El('div');
spaRoot.append(hiddenChat);
const sidebar = new El('aside', { 'data-slot': 'sidebar' });
const overlayHost = new El('div');
const overlaySlot = new El('div', { 'data-slot': 'shell.overlay' });
overlaySlot.display = 'contents';
const widget = new El('div');
overlaySlot.append(widget);
overlayHost.append(overlaySlot);
body.append(spaRoot, sidebar, overlayHost);
html.append(head, body);

class FakeStorage {
  constructor() { this._m = new Map(); }
  getItem(k) { return this._m.has(k) ? this._m.get(k) : null; }
  setItem(k, v) { this._m.set(k, String(v)); }
  removeItem(k) { this._m.delete(k); }
  clear() { this._m.clear(); }
}
const localStorage = new FakeStorage();
const sessionStorage = new FakeStorage();
localStorage.setItem('dsh.sessions.current', JSON.stringify({ sessionId: 's1' }));

const messages = [];
const windowHandlers = {};
const docHandlers = {};
let moCallback = null;

const document = {
  documentElement: html,
  head,
  body,
  querySelector: (sel) => html.querySelector(sel),
  querySelectorAll: (sel) => html.querySelectorAll(sel),
  getElementById: (id) => html.descendants().find((e) => e.attrs.id === id) || null,
  createElement: (t) => new El(t),
  addEventListener: (t, fn) => { (docHandlers[t] = docHandlers[t] || []).push(fn); },
};
const window = {
  localStorage,
  sessionStorage,
  Storage: FakeStorage,
  DshGoIsland: { postMessage: (raw) => messages.push(JSON.parse(raw)) },
  __dshGoBridge: {
    filter: () => true,
    occupants: () => [{ package: 'pkg', cell: 'ov', active: true, masked: false }],
  },
  addEventListener: (t, fn) => { (windowHandlers[t] = windowHandlers[t] || []).push(fn); },
  innerWidth: 360,
  innerHeight: 760,
  devicePixelRatio: 2,
};

const ctx = vm.createContext({
  window,
  document,
  Storage: FakeStorage,
  localStorage,
  sessionStorage,
  location: { href: 'http://127.0.0.1:3080/?token=t', origin: 'http://127.0.0.1:3080' },
  getComputedStyle: (el) => ({ display: el.display || 'block', visibility: 'visible', pointerEvents: 'auto', transform: 'none', filter: 'none', contain: 'none', perspective: 'none', willChange: 'auto', backdropFilter: 'none', overflowY: 'visible', paddingBottom: '0px' }),
  requestAnimationFrame: (fn) => setTimeoutV(fn, 16),
  setTimeout: setTimeoutV,
  clearTimeout: clearTimer,
  setInterval: setIntervalV,
  clearInterval: clearTimer,
  MutationObserver: class { constructor(cb) { moCallback = cb; } observe() {} disconnect() {} },
  Date: { now: () => now },
  URL,
});

new vm.Script(islandSource).runInContext(ctx);
window.__dshGoIsland.init({
  slot: 'shell.overlay',
  cell: 'ov',
  package: 'pkg',
  mode: 'overlay',
  stretch: 'none',
  load: 1,
  target: {},
});

// After initial bounded hit window (600ms) expires, ZERO intervals remain active!
await advance(2000);
assert.equal(messages.some((m) => m.t === 'ready'), true);
assert.equal(intervals.size, 0, 'no permanent polling intervals should remain when idle');

// 1) localStorage.setItem immediately reports {t: 'session'} without polling.
localStorage.setItem('dsh.sessions.current', JSON.stringify({ sessionId: 's2' }));
assert.deepEqual(messages.filter((m) => m.t === 'session').map((m) => m.id), ['s2']);

// 2) Cross-document storage event also reports {t: 'session'}.
FakeStorage.prototype.setItem.call(localStorage, 'dsh.sessions.current', JSON.stringify({ sessionId: 's3' }));
// Also verify explicit window storage event handler works when storage changed externally.
localStorage._m.set('dsh.sessions.current', JSON.stringify({ sessionId: 's4' }));
for (const fn of windowHandlers.storage || []) fn({ key: 'dsh.sessions.current' });
assert.deepEqual(messages.filter((m) => m.t === 'session').map((m) => m.id), ['s2', 's3', 's4']);

// 3) Hidden DSH Web SPA mutations outside overlay/portals trigger ZERO rect reads / hit reports.
const readsBefore = widget.rectReads;
const hitsBefore = messages.filter((m) => m.t === 'hit').length;
moCallback([{ type: 'childList', target: hiddenChat, addedNodes: [new El('p')] }]);
await advance(500);
assert.equal(widget.rectReads, readsBefore, 'hidden SPA mutations must not force layout/rect scans');
assert.equal(messages.filter((m) => m.t === 'hit').length, hitsBefore);
assert.equal(intervals.size, 0);

// 4) Transition inside overlay starts a bounded hit window, tracks moved rects, then stops cleanly.
for (const fn of docHandlers.transitionrun || []) fn({ target: widget });
assert.equal(intervals.size, 1);
widget.box = { left: 40, top: 80, width: 120, height: 50 };
await advance(300);
assert.equal(messages.filter((m) => m.t === 'hit').length, hitsBefore + 1);
await advance(4000);
assert.equal(intervals.size, 0, 'bounded transition window must stop once expired');
''');
      final result = await Process.run(
        'node',
        [runner.path],
        environment: {'ISLAND_JS': File('assets/islands/island.js').absolute.path},
      );
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    });
  });
}
