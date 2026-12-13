// ```dsh-app mini apps: routing from Markdown, the streaming card, the
// fallbacks (interrupted, too large, no WebView), the sandboxed document and
// navigation policy, console signals, the live-app budget (by memory), and a
// running card on a fake WebView (reveal, height, errors and "ask AI to fix",
// going quiet off screen, a WebView without a console as on HarmonyOS).
//
// The quiet shim itself is JavaScript: here only its text and when it is
// called. What it does to timers, frames and media is for a device (or a JS
// engine) to show.

// The platform interface is what webview_flutter itself builds on; the app
// only depends on webview_flutter.
// ignore_for_file: depend_on_referenced_packages

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_block.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_budget.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_document.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_frame.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_page.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_session.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_model.dart' show dshAppSummaryOf, dshUiPlainText;
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_reply.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_scope.dart';
import 'package:dsh_app/ui/chat/render/code_block.dart';
import 'package:dsh_app/ui/chat/render/html_block.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/state/chat_state.dart' show ChatState, chatProvider;
import 'package:dsh_app/ui/plugins/islands/island_platform.dart';
import 'package:dsh_client/dsh_client.dart' show AssistantChatItem;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewWidget;
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../../plugins/islands/support/fakes.dart';
import '../support/harness.dart';

/// An app no other test runs (cards remember their height per source).
const _noConsole = '<title>没有控制台</title><main>写在这里</main>';

const snake = '''<!doctype html>
<html lang="zh"><head><title>贪吃蛇</title>
<style>canvas{display:block;margin:0 auto}</style></head>
<body><h1>不是标题</h1><canvas id="c" width="300" height="300"></canvas>
<script>const c = document.getElementById("c");</script></body></html>''';

/// A WebView platform whose controllers take HTML and report console lines
/// ([console] false: no console callback, as where a fork lacks it).
class AppWebPlatform extends FakeWebViewPlatform {
  AppWebPlatform({this.console = true});

  final bool console;
  final apps = <AppWebController>[];

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(PlatformNavigationDelegateCreationParams params) =>
      AppNavigationDelegate(params);

  @override
  PlatformWebViewController createPlatformWebViewController(PlatformWebViewControllerCreationParams params) {
    final controller = AppWebController(params, withConsole: console);
    apps.add(controller);
    controllers.add(controller);
    return controller;
  }
}

class AppNavigationDelegate extends FakeNavigationDelegate {
  AppNavigationDelegate(super.params);

  PageEventCallback? onPageStarted;

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async => this.onPageStarted = onPageStarted;
}

class AppWebController extends FakeWebViewController {
  AppWebController(super.params, {this.withConsole = true});

  final bool withConsole;

  final html = <String>[];
  String? baseUrl;
  void Function(JavaScriptConsoleMessage message)? console;
  Future<void> Function(JavaScriptAlertDialogRequest request)? alert;

  @override
  Future<void> setOnJavaScriptAlertDialog(Future<void> Function(JavaScriptAlertDialogRequest request) onAlert) async =>
      alert = onAlert;

  /// A document starts in the main frame.
  void started(String url) => (delegate! as AppNavigationDelegate).onPageStarted!(url);

  /// The document finished loading.
  void finished() => delegate!.onPageFinished!(baseUrl!);

  /// What the page was told about being hidden, in order.
  List<bool> get quiet => [
    for (final s in scripts)
      if (s.startsWith('window.__dshApp')) s.contains('quiet(true)'),
  ];

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    this.html.add(html);
    this.baseUrl = baseUrl;
  }

  @override
  Future<void> setOnConsoleMessage(void Function(JavaScriptConsoleMessage consoleMessage) onConsoleMessage) async {
    if (!withConsole) throw UnimplementedError('setOnConsoleMessage');
    console = onConsoleMessage;
  }

  @override
  Future<void> enableZoom(bool enabled) async {}

  @override
  Future<void> setOverScrollMode(WebViewOverScrollMode mode) async {}

  String get nonce => RegExp('\u2063dshapp:([a-z0-9]+):').firstMatch(html.last)!.group(1)!;

  /// The reporter in the page says [kind] [value].
  void say(String kind, Object value) =>
      console!(JavaScriptConsoleMessage(level: JavaScriptLogLevel.debug, message: '\u2063dshapp:$nonce:$kind:$value'));

  void error(String message) => console!(JavaScriptConsoleMessage(level: JavaScriptLogLevel.error, message: message));
}

Widget page(Widget child, {Brightness brightness = Brightness.light, List<Override> overrides = const []}) => testApp(
  Scaffold(
    body: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 56, 16, 40), child: child),
  ),
  brightness: brightness,
  overrides: overrides,
);

/// A frame to start what changed, then time for it to finish.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Widget scoped(Widget child, {List<String>? sent, DshUiState state = DshUiState.live}) => DshUiScope(
  sessionId: 's1',
  messageId: 'a1',
  state: state,
  onAskResend: (text) async {
    sent?.add(text);
    return true;
  },
  child: child,
);

void main() {
  setUpAll(loadTestFonts);
  tearDown(() => debugDshAppWebView = null);

  group('source', () {
    test('title: <title>, else the first heading outside scripts, as plain text', () {
      expect(dshAppTitle(snake), '贪吃蛇');
      expect(dshAppTitle('<script>x.innerHTML="<h1>no</h1>"</script><h2>Tip &amp; <b>split</b></h2>'), 'Tip & split');
      expect(dshAppTitle('<div>nothing</div>'), isNull);
      // Streaming: a title not closed yet is no title.
      expect(dshAppTitle('<!doctype html><title>贪吃'), isNull);
      expect(dshAppTitle('<title>${'长' * 80}</title>')!.length, 48);
    });

    test('lines and size cap', () {
      expect(dshAppLines(''), 0);
      expect(dshAppLines('a\nb\nc\n'), 3);
      final limit = DshAppLimits.maxBytes;
      expect(dshAppTooLarge('a' * limit), isFalse);
      expect(dshAppTooLarge('a' * (limit + 1)), isTrue);
      // UTF-8 bytes, not characters.
      expect(dshAppTooLarge('汉' * (limit ~/ 3 + 1)), isTrue);
      expect(dshAppKilobytes('a' * (130 * 1024)), 130);
    });

    test('the document: policy and reporter before anything the app wrote', () {
      const look = DshAppLook(dark: true, vars: {'--dsh-accent': '#123456'});
      final doc = dshAppDocument(snake, look: look, nonce: 'n0nce');
      expect(doc, startsWith('<!doctype html><meta charset="utf-8">'));
      final policy = doc.indexOf('Content-Security-Policy');
      expect(policy, greaterThan(0));
      expect(policy, lessThan(doc.indexOf('<html lang="zh">')));
      expect(doc.indexOf('\u2063dshapp:n0nce:'), lessThan(doc.indexOf('<script>const c')));
      expect(doc, contains('color-scheme:dark'));
      expect(doc, contains('--dsh-accent:#123456;'));
      expect(doc, contains('name="viewport"'));
      // Plain http (the on-device engine, SSH forwards) is out; forms post
      // nowhere; no iframe from another origin.
      expect(dshAppContentPolicy, isNot(contains('http:')));
      expect(dshAppContentPolicy, contains("form-action 'none'"));
      expect(dshAppContentPolicy, contains("frame-src 'self' data: blob:"));
      // A fragment gets a doctype; an app's own viewport is kept as the only one.
      final fragment = dshAppDocument(
        '<meta name="viewport" content="width=device-width"><p>hi</p>',
        look: look,
        nonce: 'x',
      );
      expect(fragment, startsWith('<!doctype html>'));
      expect('name="viewport"'.allMatches(fragment), hasLength(1));
    });

    test('the quiet shim: before the app, on the browser\'s own functions, told hidden or shown', () {
      const look = DshAppLook(dark: false, vars: {});
      final doc = dshAppDocument(snake, look: look, nonce: 'n');
      final shim = doc.indexOf('__dshApp');
      expect(shim, greaterThan(doc.indexOf('Content-Security-Policy')));
      expect(shim, lessThan(doc.indexOf('<html lang="zh">')));
      // The reporter keeps the browser's frames for itself, taken before the shim wraps them.
      expect(doc.indexOf('raf=requestAnimationFrame.bind(window)'), lessThan(doc.indexOf('W.requestAnimationFrame=')));
      for (final wrapped in [
        'W.setTimeout=',
        'W.setInterval=',
        'W.clearTimeout=W.clearInterval=',
        'W.cancelAnimationFrame=',
      ]) {
        expect(doc, contains(wrapped));
      }
      expect(doc, contains('defineProperty(D,"hidden"'));
      expect(doc, contains('defineProperty(D,"visibilityState"'));
      expect(doc, contains('"visibilitychange"'));
      expect(doc, contains('var Q=false,'));
      expect(dshAppDocument(snake, look: look, nonce: 'n', hidden: true), contains('var Q=true,'));
      expect(dshAppQuietScript(true), 'window.__dshApp&&window.__dshApp.quiet(true);');
      expect(dshAppQuietScript(false), 'window.__dshApp&&window.__dshApp.quiet(false);');
    });

    test('nothing the model wrote comes before the policy', () {
      const look = DshAppLook(dark: false, vars: {});
      const sneaky = '<!--><script>window.x=1</script>--><!doctype html><p>hi</p>';
      final doc = dshAppDocument(sneaky, look: look, nonce: 'n');
      final prelude = dshAppDocument('', look: look, nonce: 'n');
      expect(doc, startsWith(prelude));
      expect(doc.indexOf('Content-Security-Policy'), lessThan(doc.indexOf('<!-->')));
      expect(doc.indexOf('<script>window.x'), greaterThan(prelude.length - 1));
    });

    test('half-written and hostile HTML is read in linear time', () {
      const look = DshAppLook(dark: false, vars: {});
      final inputs = [
        '${'<!--x-->' * 40}<p>',
        '<title${' <title' * 20000}',
        '<h1${'<h1' * 20000}',
        '<script${'<script' * 20000}',
        '<title>${'<' * 60000}</title>',
        '<meta name' * 20000,
        '<title>${'&#x' * 20000}</title>',
      ];
      final clock = Stopwatch()..start();
      for (final input in inputs) {
        dshAppTitle(input);
        dshAppDocument(input, look: look, nonce: 'n');
      }
      expect(clock.elapsedMilliseconds, lessThan(1000));
    });

    test('copied text: an app is its title line, in a quote too; an unclosed title is no title', () {
      final untitled = dshAppSummaryOf('<p>x</p>');
      expect(dshAppSummaryOf('<title>番茄钟</title><p>x</p>'), contains('番茄钟'));
      expect(dshAppSummaryOf('<title>Demo\n<p>${'很长的正文' * 50}</p>'), untitled);
      const quoted =
          '> 看这个：\n'
          '> ```dsh-app\n'
          '> <title>番茄钟</title>\n'
          '>\n'
          '> <main>25:00</main>\n'
          '> ```\n'
          '> 好用吗？\n'
          '\n'
          '正文';
      expect(dshUiPlainText(quoted).split('\n'), [
        '> 看这个：',
        '> ${dshAppSummaryOf('<title>番茄钟</title>\n\n<main>25:00</main>')}',
        '> 好用吗？',
        '',
        '正文',
      ]);
      // Nested, and a quote that ends before the fence closes.
      expect(
        dshUiPlainText('> > ```dsh-app\n> > <title>A</title>\n> > ```'),
        '> > ${dshAppSummaryOf('<title>A</title>')}',
      );
      expect(dshUiPlainText('> ```dsh-app\n> <title>B</title>\n后文'), '> ${dshAppSummaryOf('<title>B</title>')}\n后文');
    });

    test('console signals: only this load counts', () {
      expect(dshAppSignal('hello', 'abc'), isNull);
      expect((dshAppSignal('\u2063dshapp:abc:h:312', 'abc')! as DshAppHeight).height, 312);
      expect(dshAppSignal('\u2063dshapp:abc:p:1', 'abc'), isA<DshAppPainted>());
      expect((dshAppSignal('\u2063dshapp:abc:e:boom (line 3)', 'abc')! as DshAppError).message, 'boom (line 3)');
      expect(dshAppSignal('\u2063dshapp:old:p:1', 'abc'), isA<DshAppStale>());
      expect(dshAppSignal('\u2063dshapp:abc:h:NaN', 'abc'), isA<DshAppStale>());
      expect(dshAppIgnoredConsole('Failed to load resource: net::ERR_NAME_NOT_RESOLVED'), isTrue);
    });

    test('navigation: the app stays put, the web opens outside, the rest is blocked', () {
      final origin = dshAppOrigin(snake);
      expect(origin.host, endsWith('.app.dsh-go.invalid'));
      expect(dshAppOrigin(snake), origin);
      expect(dshAppOrigin('$snake '), isNot(origin));
      String at(String path) => origin.replace(path: path).toString();
      expect(dshAppNavigation(origin, origin.toString()), DshAppNavigation.stay);
      expect(dshAppNavigation(origin, '$origin#top'), DshAppNavigation.stay);
      // A main-frame load other than the app's own address would replace it
      // (Android and HarmonyOS load an allowed one again by URL).
      expect(dshAppNavigation(origin, 'about:blank'), DshAppNavigation.block);
      expect(dshAppNavigation(origin, 'about:srcdoc'), DshAppNavigation.block);
      expect(dshAppNavigation(origin, '$origin?page=2'), DshAppNavigation.block);
      expect(dshAppNavigation(origin, 'about:blank', isMainFrame: false), DshAppNavigation.stay);
      expect(dshAppNavigation(origin, at('/page2.html')), DshAppNavigation.block);
      expect(dshAppNavigation(origin, 'https://example.com/a'), DshAppNavigation.external);
      // Only public https: no plain http, nothing on this phone or the LAN.
      expect(dshAppNavigation(origin, 'http://example.com/a'), DshAppNavigation.block);
      for (final host in [
        '127.0.0.1:3080',
        'localhost',
        'a.localhost',
        '10.0.0.2',
        '192.168.1.1',
        '172.20.1.1',
        '169.254.1.1',
        '[::1]',
        '[fd00::1]',
        '[fe80::1]',
        'printer.local',
        'intranet',
      ]) {
        expect(dshAppNavigation(origin, 'https://$host/'), DshAppNavigation.block, reason: host);
      }
      expect(dshAppNavigation(origin, 'https://8.8.8.8/'), DshAppNavigation.external);
      // A root dot changes nothing: `localhost.` is localhost.
      expect(dshAppNavigation(origin, 'https://localhost./'), DshAppNavigation.block);
      expect(dshAppNavigation(origin, 'https://printer.local./'), DshAppNavigation.block);
      expect(dshAppNavigation(origin, 'https://example.com./'), DshAppNavigation.external);
      expect(dshAppNavigation(origin, 'https://user:pw@example.com/'), DshAppNavigation.block);
      expect(dshAppNavigation(origin, 'intent://scan#Intent;scheme=zxing;end'), DshAppNavigation.block);
      expect(dshAppNavigation(origin, 'javascript:alert(1)'), DshAppNavigation.block);
      expect(dshAppNavigation(origin, 'file:///data/data/x'), DshAppNavigation.block);
      expect(dshAppNavigation(origin, 'weixin://dl/scan'), DshAppNavigation.block);
      expect(dshAppNavigation(origin, 'https://example.com/', isMainFrame: false), DshAppNavigation.stay);
      // Documents in the main frame: the app's own (as a platform reports it)
      // stays; a web page from elsewhere means the app left.
      expect(dshAppLeftOrigin(origin, origin.toString()), isFalse);
      expect(dshAppLeftOrigin(origin, 'about:blank'), isFalse);
      expect(dshAppLeftOrigin(origin, 'data:text/html,x'), isFalse);
      expect(dshAppLeftOrigin(origin, 'http://127.0.0.1:3080/api'), isTrue);
      expect(dshAppLeftOrigin(origin, 'https://example.com/'), isTrue);
    });
  });

  group('budget', () {
    DshAppSlot slot(int id, {bool visible = false, bool pinned = false, required int used}) =>
        DshAppSlot(id: id, visible: visible, pinned: pinned, used: used);

    test('evictions: off screen first, then least recently used; on screen only for a tap; pinned never', () {
      expect(dshAppEvictions([slot(1, used: 1)], 2, user: false), isEmpty);
      final live = [slot(1, visible: true, used: 1), slot(2, used: 3)];
      expect(dshAppEvictions(live, 2, user: false), [2]);
      final onScreen = [slot(1, visible: true, used: 5), slot(2, visible: true, used: 2)];
      expect(dshAppEvictions(onScreen, 2, user: false), isNull);
      expect(dshAppEvictions(onScreen, 2, user: true), [2]);
      expect(dshAppEvictions([slot(1, pinned: true, used: 1), slot(2, visible: true, used: 2)], 2, user: true), [2]);
      expect(dshAppEvictions([slot(1, pinned: true, used: 1)], 1, user: true), isNull);
    });

    test('tickets: closes the one that ranks lowest, frees on release, tells the waiting', () async {
      final budget = DshAppBudget();
      final evicted = <String>[];
      var told = 0;
      budget.addListener(() => told++);
      final a = budget.request(onEvict: () => evicted.add('a'))!..visible = false;
      final b = budget.request(onEvict: () => evicted.add('b'))!;
      expect(budget.request(onEvict: () {}, evict: false), isNull);
      final c = budget.request(onEvict: () => evicted.add('c'))!;
      expect(evicted, ['a']);
      expect(a.released, isTrue);
      expect(budget.liveCount, 2);
      b.pinned = true;
      // On screen and the person asked: c goes, the pinned one stays.
      budget.request(onEvict: () {}, user: true);
      expect(evicted, ['a', 'c']);
      b.release();
      await Future<void>.delayed(Duration.zero);
      expect(told, 1);
      expect(c.released, isTrue);
    });

    test('by memory: the islands\' classes; nothing starts until the phone answers', () async {
      const gb = 1 << 30;
      Future<DshAppBudget> sized(IslandDevice device) async {
        final budget = DshAppBudget.forDevice(FakeIslandPlatform(deviceInfo: device));
        expect(budget.ready, isFalse);
        expect(budget.max, 1);
        await Future<void>.delayed(Duration.zero);
        expect(budget.ready, isTrue);
        return budget;
      }

      expect((await sized(const IslandDevice(totalMem: 0))).max, 1);
      expect((await sized(const IslandDevice(totalMem: 4 * gb))).max, 1);
      expect((await sized(IslandDevice(totalMem: (5.6 * gb).round()))).max, 2, reason: 'a "6 GB" phone');
      expect((await sized(IslandDevice(totalMem: (11.2 * gb).round()))).max, 3);
      expect((await sized(const IslandDevice(totalMem: 16 * gb, lowRam: true))).max, 1);
    });

    test('memory running low: apps off screen close, on screen and full screen stay', () async {
      final islands = FakeIslandPlatform(deviceInfo: const IslandDevice(totalMem: 16 << 30));
      final budget = DshAppBudget.forDevice(islands);
      await Future<void>.delayed(Duration.zero);
      final evicted = <String>[];
      final off = budget.request(onEvict: () => evicted.add('off'))!..visible = false;
      budget.request(onEvict: () => evicted.add('on'))!.visible = true;
      budget.request(onEvict: () => evicted.add('full'))!
        ..visible = false
        ..pinned = true;
      islands.emit(const IslandTrimMemory(5));
      await Future<void>.delayed(Duration.zero);
      expect(evicted, isEmpty);
      islands.emit(const IslandTrimMemory(15));
      await Future<void>.delayed(Duration.zero);
      expect(evicted, ['off']);
      expect(off.released, isTrue);
      expect(budget.liveCount, 2);
      budget.dispose();
    });
  });

  group('cards', () {
    testWidgets('Markdown: dsh-app runs as an app; without a WebView html stays plain code', (tester) async {
      debugDshAppWebView = false;
      await tester.pumpWidget(
        page(const MarkdownBody(text: '前言\n\n```dsh-app\n<title>计时器</title>\n<p>hi</p>\n```\n', selectable: false)),
      );
      await tester.pump();
      expect(find.byType(DshUiAppBlock), findsOneWidget);
      expect(find.text('这台设备不能运行小应用，下面是它的源码'), findsOneWidget);
      await tester.pumpWidget(page(const MarkdownBody(text: '```html\n<p>hi</p>\n```\n', selectable: false)));
      await tester.pump();
      expect(find.byType(DshUiAppBlock), findsNothing);
      expect(find.byType(CodeBlock), findsOneWidget);
      expect(find.text('预览'), findsNothing);
    });

    testWidgets('html: a fragment is code with 预览, and only once written', (tester) async {
      debugDshAppWebView = true;
      await tester.pumpWidget(page(const HtmlFenceBlock(code: '<button>好</button>', closed: false)));
      await tester.pump();
      expect(find.byType(CodeBlock), findsOneWidget);
      expect(find.text('预览'), findsNothing);
      await tester.pumpWidget(page(const HtmlFenceBlock(code: '<button>好</button>', closed: true)));
      await tester.pump();
      expect(find.byType(CodeBlock), findsOneWidget);
      expect(find.text('预览'), findsOneWidget);
      expect(isHtmlPage('<button>好</button>'), isFalse);
      expect(isHtmlPage(snake), isTrue);
    });

    testWidgets('streaming: the name, lines written, a skeleton, no code', (tester) async {
      await tester.pumpWidget(
        page(
          const DshUiAppBlock(source: '<!doctype html>\n<title>贪吃蛇</title>\n<style>', streaming: true, closed: false),
        ),
      );
      await tester.pump();
      expect(find.text('贪吃蛇'), findsOneWidget);
      expect(find.textContaining('正在编写'), findsOneWidget);
      expect(find.textContaining('3 行'), findsOneWidget);
      expect(find.byType(DshAppGhost), findsOneWidget);
      expect(find.byType(CodeBlock), findsNothing);
      // No title yet: the generic name.
      await tester.pumpWidget(page(const DshUiAppBlock(source: '<div', streaming: true, closed: false)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('小应用'), findsOneWidget);
    });

    testWidgets('interrupted, too large, no WebView: a note and the source', (tester) async {
      await tester.pumpWidget(page(const DshUiAppBlock(source: '<title>半截</title><div', closed: false)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('小应用没有写完'), findsOneWidget);
      expect(find.byType(CodeBlock), findsOneWidget);

      debugDshAppWebView = true;
      final big = '<title>大</title>${'a' * (130 * 1024)}';
      await tester.pumpWidget(page(DshUiAppBlock(source: big)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('小应用有 131 KB，超过上限 128 KB，没有运行'), findsOneWidget);
      expect(find.byType(CodeBlock), findsNothing);
      expect(find.text('源码'), findsOneWidget);

      debugDshAppWebView = false;
      await tester.pumpWidget(page(const DshUiAppBlock(source: snake)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('这台设备不能运行小应用，下面是它的源码'), findsOneWidget);
      expect(find.byType(CodeBlock), findsOneWidget);
    });

    group('running', () {
      late AppWebPlatform web;

      setUp(() {
        debugDshAppWebView = true;
        web = AppWebPlatform();
        WebViewPlatform.instance = web;
        DshAppBudget.instance = DshAppBudget();
      });

      testWidgets('loads the sandboxed document, reveals on paint, takes the content height', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake))));
        await tester.pump();
        await tester.pump();
        final app = web.apps.single;
        expect(app.html.single, contains('Content-Security-Policy'));
        expect(app.html.single, contains('<canvas id="c"'));
        expect(app.baseUrl, dshAppOrigin(snake).toString());
        expect(find.byType(DshAppGhost), findsOneWidget);
        expect(tester.getSize(find.byKey(fakeWebViewKey)).height, DshAppLimits.maxHeight);

        app
          ..say('h', 312)
          ..say('p', 1);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(DshAppGhost), findsNothing);
        expect(tester.getSize(find.byKey(fakeWebViewKey)).height, 312);

        // Taller than the card allows: clamped (the page scrolls inside).
        app.say('h', 2000);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.getSize(find.byKey(fakeWebViewKey)).height, DshAppLimits.maxHeight);

        // A line of an earlier document is ignored.
        app.console!(
          const JavaScriptConsoleMessage(level: JavaScriptLogLevel.debug, message: '\u2063dshapp:old:h:200'),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.getSize(find.byKey(fakeWebViewKey)).height, DshAppLimits.maxHeight);
      });

      testWidgets('errors: a quiet pill, the list, and ask AI to fix', (tester) async {
        usePhoneView(tester);
        final sent = <String>[];
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake), sent: sent)));
        await tester.pump();
        await tester.pump();
        final app = web.apps.single;
        app
          ..say('p', 1)
          ..error('Failed to load resource: net::ERR_NAME_NOT_RESOLVED')
          ..error('Uncaught ReferenceError: score is not defined')
          ..say('e', 'Failed to load script https://cdn.example.com/x.js');
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('2 个错误'), findsOneWidget);
        expect(find.text('让 AI 修复'), findsNothing);

        await tester.tap(find.text('2 个错误'));
        await settle(tester);
        expect(find.textContaining('score is not defined'), findsOneWidget);
        await tester.tap(find.text('让 AI 修复'));
        await settle(tester);
        expect(sent, hasLength(1));
        expect(sent.single, contains('贪吃蛇'));
        expect(sent.single, contains('- Uncaught ReferenceError: score is not defined'));
        expect(sent.single, contains('cdn.example.com'));
        expect(find.text('让 AI 修复'), findsNothing);

        // A reload starts clean.
        await tester.tap(find.byTooltip('重新运行'));
        await settle(tester);
        expect(app.html, hasLength(2));
        expect(find.text('2 个错误'), findsNothing);
      });

      testWidgets('html: a whole page runs once written; code and back drop and remake the WebView', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(HtmlFenceBlock(code: snake, closed: false))));
        await tester.pump();
        expect(find.byType(CodeBlock), findsOneWidget);
        expect(web.apps, isEmpty);

        // Written in full: the page takes the code's place and runs.
        await tester.pumpWidget(page(scoped(const HtmlFenceBlock(code: snake, closed: true))));
        await settle(tester);
        expect(find.byType(CodeBlock), findsNothing);
        expect(find.text('贪吃蛇'), findsOneWidget);
        expect(web.apps, hasLength(1));
        expect(find.byKey(fakeWebViewKey), findsOneWidget);

        // 源码 shows the code in place, and the WebView is gone at once.
        await tester.tap(find.byTooltip('源码'));
        await tester.pump();
        expect(find.byKey(fakeWebViewKey), findsNothing);
        await settle(tester);
        expect(find.byType(CodeBlock), findsOneWidget);
        await tester.tap(find.text('预览'));
        await settle(tester);
        expect(find.byType(CodeBlock), findsNothing);
        expect(web.apps, hasLength(2));
      });

      testWidgets('a card the list is dragged past waits; it starts once the list settles', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(
          page(
            scoped(
              const Column(
                children: [
                  SizedBox(height: 2400),
                  DshUiAppBlock(source: snake),
                  SizedBox(height: 1200),
                ],
              ),
            ),
          ),
        );
        await settle(tester);
        expect(web.apps, isEmpty);

        // A finger still on the list brings the card into view: nothing starts.
        final gesture = await tester.startGesture(const Offset(200, 600));
        for (var i = 0; i < 12; i++) {
          await gesture.moveBy(const Offset(0, -150));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(tester.getTopLeft(find.byType(DshUiAppBlock)).dy, lessThan(844));
        expect(web.apps, isEmpty);

        // Let go and come to rest: now it runs.
        await gesture.up();
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        await tester.pump();
        expect(web.apps, hasLength(1));
      });

      testWidgets('html: asking AI to fix asks for the whole HTML', (tester) async {
        usePhoneView(tester);
        final sent = <String>[];
        await tester.pumpWidget(page(scoped(const HtmlFenceBlock(code: snake, closed: true), sent: sent)));
        await settle(tester);
        web.apps.single
          ..say('p', 1)
          ..say('e', 'boom');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('1 个错误'));
        await settle(tester);
        await tester.tap(find.text('让 AI 修复'));
        await settle(tester);
        expect(sent.single, contains('网页「贪吃蛇」'));
        expect(sent.single, contains('完整的 HTML'));
        expect(sent.single, isNot(contains('dsh-app')));
      });

      testWidgets('no fix while the reply can’t be answered', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake), state: DshUiState.running)));
        await tester.pump();
        await tester.pump();
        web.apps.single
          ..say('p', 1)
          ..say('e', 'boom');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('1 个错误'));
        await settle(tester);
        expect(find.text('boom'), findsOneWidget);
        expect(find.text('让 AI 修复'), findsNothing);
      });

      testWidgets('links: the app stays; the web asks once, only after a touch; the rest goes nowhere', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake))));
        await tester.pump();
        await tester.pump();
        final app = web.apps.single..say('p', 1);
        await tester.pump(const Duration(milliseconds: 400));
        final origin = dshAppOrigin(snake);
        expect(await app.navigate('$origin#top'), NavigationDecision.navigate);
        expect(await app.navigate('intent://x#Intent;end'), NavigationDecision.prevent);
        // No touch: a page navigating on a timer asks nothing.
        expect(await app.navigate('https://example.com/docs'), NavigationDecision.prevent);
        await settle(tester);
        expect(find.byType(AlertDialog), findsNothing);

        await tester.tap(find.byKey(fakeWebViewKey));
        expect(await app.navigate('http://example.com/'), NavigationDecision.prevent);
        expect(await app.navigate('https://127.0.0.1:3080/'), NavigationDecision.prevent);
        await settle(tester);
        expect(find.byType(AlertDialog), findsNothing);
        expect(await app.navigate('https://example.com/docs'), NavigationDecision.prevent);
        await settle(tester);
        expect(find.text('在浏览器打开 example.com？'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await settle(tester);
        expect(find.byType(AlertDialog), findsNothing);

        // Declined once: not asked again until the app reloads.
        await tester.tap(find.byKey(fakeWebViewKey));
        await app.navigate('https://example.com/other');
        await settle(tester);
        expect(find.byType(AlertDialog), findsNothing);
      });

      testWidgets('a document from elsewhere brings the app back; again at once, it stops', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake))));
        await tester.pump();
        await tester.pump();
        final app = web.apps.single..say('p', 1);
        await settle(tester);
        app.started(dshAppOrigin(snake).toString());
        expect(app.html, hasLength(1));
        app.started('http://127.0.0.1:3080/api/sessions');
        await settle(tester);
        expect(app.html, hasLength(2));
        expect(app.html.last, contains('Content-Security-Policy'));
        expect(find.text('1 个错误'), findsOneWidget);
        app.started('http://127.0.0.1:3080/api/sessions');
        await settle(tester);
        expect(app.html, hasLength(3));
        expect(app.html.last, '<!doctype html>');
      });

      testWidgets('a page that loops alerts is muted and kept waiting', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake))));
        await tester.pump();
        await tester.pump();
        final app = web.apps.single..say('p', 1);
        await settle(tester);
        const request = JavaScriptAlertDialogRequest(message: '你赢了', url: '');
        var first = false;
        unawaited(app.alert!(request).then((_) => first = true));
        await settle(tester);
        expect(find.text('你赢了'), findsOneWidget);
        await tester.tap(find.text('好'));
        await settle(tester);
        expect(first, isTrue);
        var second = false;
        unawaited(app.alert!(request).then((_) => second = true));
        await settle(tester);
        expect(find.byType(AlertDialog), findsNothing);
        expect(second, isFalse);
        await tester.pump(DshAppTiming.mutedAnswer);
        expect(second, isTrue);
      });

      testWidgets('a page that outgrows the card takes vertical drags, and gives them back', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake))));
        await tester.pump();
        await tester.pump();
        final app = web.apps.single
          ..say('h', 480)
          ..say('p', 1);
        await settle(tester);
        bool vertical() =>
            tester.widget<WebViewWidget>(find.byType(WebViewWidget)).platform.params.gestureRecognizers.any((f) {
              // Factory.type is the declared type: build one to see.
              final recognizer = f.constructor();
              recognizer.dispose();
              return recognizer is VerticalDragGestureRecognizer;
            });
        expect(vertical(), isFalse);
        app.say('h', 540);
        await settle(tester);
        expect(tester.getSize(find.byKey(fakeWebViewKey)).height, DshAppLimits.maxHeight);
        expect(vertical(), isTrue);
        app.say('h', 300);
        await settle(tester);
        expect(vertical(), isFalse);
      });

      testWidgets('outside a chat message it runs only on a tap', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(const DshUiAppBlock(source: snake)));
        await tester.pump();
        await tester.pump();
        expect(web.apps, isEmpty);
        expect(find.text('点按运行'), findsOneWidget);
        await tester.tap(find.text('点按运行'));
        await settle(tester);
        expect(web.apps, hasLength(1));
      });

      testWidgets('full screen takes the same WebView and gives it back', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake))));
        await tester.pump();
        await tester.pump();
        web.apps.single
          ..say('p', 1)
          ..say('e', 'boom');
        await settle(tester);
        await tester.tap(find.byTooltip('全屏'));
        await settle(tester);
        await settle(tester);
        expect(find.byType(DshAppPage), findsOneWidget);
        expect(web.apps, hasLength(1));
        expect(find.byKey(fakeWebViewKey), findsOneWidget);
        expect(find.text('正在全屏运行', skipOffstage: false), findsOneWidget);
        // The page offers the fix too.
        await tester.tap(find.text('1 个错误'));
        await settle(tester);
        expect(find.text('让 AI 修复'), findsOneWidget);

        await tester.tap(find.byTooltip('关闭'));
        await settle(tester);
        await settle(tester);
        expect(find.byType(DshAppPage), findsNothing);
        expect(find.text('正在全屏运行'), findsNothing);
        expect(find.byKey(fakeWebViewKey), findsOneWidget);
        expect(web.apps, hasLength(1));
      });

      testWidgets('full screen opened mid-reply: the fix turns on once the reply is done', (tester) async {
        usePhoneView(tester);
        ChatState chat({required bool running}) => ChatState(
          loading: false,
          running: running,
          items: [AssistantChatItem(id: 'a1', seq: 1, text: '```dsh-app', reasoning: '')],
        );
        final controller = FakeChatController('s1', chat(running: true));
        final sent = <String>[];
        await tester.pumpWidget(
          page(
            scoped(
              const DshUiAppBlock(source: snake),
              sent: sent,
              state: DshUiState.running,
            ),
            overrides: [chatProvider.overrideWith2((_) => controller)],
          ),
        );
        ProviderScope.containerOf(tester.element(find.byType(DshUiAppBlock))).read(chatProvider('s1'));
        await tester.pump();
        await tester.pump();
        web.apps.single
          ..say('p', 1)
          ..say('e', 'boom');
        await settle(tester);
        await tester.tap(find.byTooltip('全屏'));
        await settle(tester);
        await settle(tester);
        await tester.tap(find.text('1 个错误'));
        await settle(tester);
        expect(find.text('boom'), findsOneWidget);
        expect(find.text('让 AI 修复'), findsNothing);
        controller.emit(chat(running: false));
        await settle(tester);
        await tester.tap(find.text('让 AI 修复'));
        await settle(tester);
        expect(sent, hasLength(1));
        expect(sent.single, contains('- boom'));
      });

      testWidgets('a theme change restyles the page in place', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake))));
        await tester.pump();
        await tester.pump();
        final app = web.apps.single..say('p', 1);
        await settle(tester);
        expect(app.html.single, contains('color-scheme:light'));
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake)), brightness: Brightness.dark));
        await settle(tester);
        await settle(tester);
        expect(app.html, hasLength(1));
        expect(app.scripts.last, contains('color-scheme:dark'));
      });

      testWidgets('off screen the page goes quiet; back on screen it wakes; a new document starts so', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(
          page(
            scoped(
              const Column(
                children: [
                  DshUiAppBlock(source: snake),
                  SizedBox(height: 1500),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        final app = web.apps.single..say('p', 1);
        await settle(tester);
        expect(app.quiet, isEmpty);
        final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
        position.jumpTo(1200);
        await settle(tester);
        expect(app.quiet, [true]);
        // Reloaded while hidden: the document itself starts quiet.
        app.finished();
        expect(app.quiet, [true, true]);
        position.jumpTo(0);
        await settle(tester);
        expect(app.quiet, [true, true, false]);
        await tester.tap(find.byTooltip('重新运行'));
        await settle(tester);
        expect(app.html.last, contains('var Q=false,'));
      });

      testWidgets('the App in the background: quiet at once, without a frame; back, awake once', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake))));
        await tester.pump();
        await tester.pump();
        final app = web.apps.single..say('p', 1);
        await settle(tester);
        expect(app.quiet, isEmpty);
        // No frame is pumped in between: in the background none would come.
        for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        expect(app.quiet, [true]);
        for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        expect(app.quiet, [true, false]);
        await settle(tester);
        expect(app.quiet, [true, false]);
      });

      testWidgets('backgrounded between the full-screen tap and the page: paused, then woken by the page', (
        tester,
      ) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake))));
        await tester.pump();
        await tester.pump();
        final app = web.apps.single..say('p', 1);
        await settle(tester);
        await tester.tap(find.byTooltip('全屏'));
        // The page takes over after the next frame; none comes in the background.
        for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        expect(app.quiet, [true]);
        for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        expect(app.quiet, [true]);
        await settle(tester);
        await settle(tester);
        expect(find.byType(DshAppPage), findsOneWidget);
        expect(app.quiet, [true, false]);
      });

      testWidgets('under another page the app goes quiet', (tester) async {
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake))));
        await tester.pump();
        await tester.pump();
        final app = web.apps.single..say('p', 1);
        await settle(tester);
        unawaited(
          Navigator.of(tester.element(find.byType(DshUiAppBlock)))
              .push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('别的页')))),
        );
        await settle(tester);
        await settle(tester);
        expect(app.quiet, [true]);
        Navigator.of(tester.element(find.text('别的页'))).pop();
        await settle(tester);
        await settle(tester);
        expect(app.quiet, [true, false]);
      });

      testWidgets('no console (a WebView fork without it): revealed after load, the cap\'s height, scrolls inside', (
        tester,
      ) async {
        WebViewPlatform.instance = web = AppWebPlatform(console: false);
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: _noConsole))));
        await tester.pump();
        await tester.pump();
        final app = web.apps.single;
        expect(app.console, isNull);
        expect(app.html.single, contains('Content-Security-Policy'));
        expect(find.byType(DshAppGhost), findsOneWidget);
        app.finished();
        await tester.pump(DshAppTiming.revealAfterLoad);
        await settle(tester);
        expect(find.byType(DshAppGhost), findsNothing);
        expect(tester.getSize(find.byKey(fakeWebViewKey)).height, DshAppLimits.maxHeight);
        expect(
          tester.widget<WebViewWidget>(find.byType(WebViewWidget)).platform.params.gestureRecognizers.any((f) {
            final recognizer = f.constructor();
            recognizer.dispose();
            return recognizer is VerticalDragGestureRecognizer;
          }),
          isTrue,
        );
        expect(find.textContaining('个错误'), findsNothing);
      });

      testWidgets('waits for the phone\'s size, then starts by itself', (tester) async {
        final islands = _SlowIslands();
        DshAppBudget.instance = DshAppBudget.forDevice(islands);
        usePhoneView(tester);
        await tester.pumpWidget(page(scoped(const DshUiAppBlock(source: snake))));
        await tester.pump();
        await tester.pump();
        expect(web.apps, isEmpty);
        expect(find.byType(DshAppGhost), findsOneWidget);
        expect(find.text('点按运行'), findsNothing);
        islands.answer.complete(const IslandDevice(totalMem: 8 << 30));
        await settle(tester);
        expect(web.apps, hasLength(1));
        expect(DshAppBudget.instance.max, 2);
      });

      testWidgets('at most two run; the third waits for a tap and takes the oldest place', (tester) async {
        usePhoneView(tester);
        String app(int i) => '<title>应用 $i</title><p>$i</p>';
        await tester.pumpWidget(
          page(
            scoped(
              Column(
                children: [
                  for (var i = 1; i <= 3; i++) ...[const SizedBox(height: 8), DshUiAppBlock(source: app(i))],
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(web.apps, hasLength(2));
        expect(find.text('点按运行'), findsOneWidget);

        await tester.tap(find.text('点按运行'));
        await settle(tester);
        expect(web.apps, hasLength(3));
        expect(web.apps[2].html.single, contains('<p>3</p>'));
        // The first (least recently started) made room.
        expect(find.text('点按运行'), findsOneWidget);
        expect(DshAppBudget.instance.liveCount, 2);
      });
    });
  });
}

/// A phone that answers when the test says.
class _SlowIslands extends FakeIslandPlatform {
  final answer = Completer<IslandDevice>();

  @override
  Future<IslandDevice> device() => answer.future;
}
