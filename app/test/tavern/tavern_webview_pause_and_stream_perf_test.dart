// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:dsh_app/tavern/tavern_canvas_audio.dart';
import 'package:dsh_app/tavern/tavern_canvas_calls.dart';
import 'package:dsh_app/tavern/tavern_card_scripts.dart';
import 'package:dsh_app/tavern/tavern_page_perf.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/tavern/tavern_script_host.dart';
import 'package:dsh_app/tavern/tavern_settings.dart';
import 'package:dsh_app/ui/chat/widgets/thinking_pill.dart';
import 'package:dsh_app/ui/plugins/islands/island_platform.dart';
import 'package:dsh_app/ui/tavern/tavern_canvas_view.dart';
import 'package:dsh_app/ui/tavern/tavern_chat_page.dart';
import 'package:dsh_app/ui/tavern/tavern_island.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../chat/support/harness.dart';
import '../support/test_fonts.dart';
import '../web/support/fake_webview.dart';

class _FixedSettings extends TavernSettingsController {
  _FixedSettings(this._value);
  final TavernSettings _value;

  @override
  TavernSettings build() => _value;
}

class _UnavailableWebViewPlatform extends WebViewPlatform {}

class _OrderedIslandPlatform extends FakeIslandPlatform {
  final log = <String>[];

  @override
  Future<void> pause(int webViewId) async {
    log.add('pause:$webViewId');
    await super.pause(webViewId);
  }

  @override
  Future<void> resume(int webViewId) async {
    log.add('resume:$webViewId');
    await super.resume(webViewId);
  }
}

class _OrderedWebViewPlatform extends FakeWebViewPlatform {
  _OrderedWebViewPlatform(this.log);
  final List<String> log;

  @override
  PlatformWebViewController createPlatformWebViewController(PlatformWebViewControllerCreationParams params) {
    final controller = _LoggingWebViewController(params, log);
    controllers.add(controller);
    return controller;
  }
}

class _LoggingWebViewController extends FakeWebViewController {
  _LoggingWebViewController(super.params, this.log);
  final List<String> log;
  Future<void> Function(String)? onRunJs;
  Future<Object> Function(String)? asyncResults;

  @override
  Future<void> runJavaScript(String javaScript) async {
    if (javaScript.contains('audioSuspend(true)')) {
      log.add('audioSuspend:true');
    } else if (javaScript.contains('audioSuspend(false)')) {
      log.add('audioSuspend:false');
    } else if (javaScript.contains('dsh.audioControl(')) {
      log.add('audioControl');
    }
    if (onRunJs != null) await onRunJs!(javaScript);
    await super.runJavaScript(javaScript);
  }

  @override
  Future<Object> runJavaScriptReturningResult(String javaScript) async {
    if (javaScript.contains('dsh.scripts.deliver(')) {
      log.add('deliver');
    } else if (javaScript.contains('dsh.setAudioState(')) {
      log.add('setAudioState');
    } else if (javaScript.contains('dsh.render(')) {
      log.add('render');
    }
    if (asyncResults != null) return asyncResults!(javaScript);
    return super.runJavaScriptReturningResult(javaScript);
  }
}

class _BurstStreamTavern extends PreviewTavern {
  _BurstStreamTavern() : super(tick: Duration.zero);

  final bodyController = StreamController<String>();
  final finishController = Completer<void>();

  @override
  Stream<TavernEvent> send(String chatId, String text) async* {
    TavernMessage? started;
    await for (final event in super.send(chatId, text)) {
      if (event is TavernTurnStarted) {
        started = event.message;
        yield event;
        yield TavernReasoningDelta(started.nodeId, 'step 1 ');
        yield TavernReasoningDelta(started.nodeId, 'step 2');
        await for (final chunk in bodyController.stream) {
          yield TavernTextDelta(started.nodeId, chunk);
        }
        await finishController.future;
      } else if (event is TavernTurnDone) {
        yield event;
      }
    }
  }
}

void main() {
  group('TavernHtmlIsland native WebView pause', () {
    testWidgets('pauses on app hide and route cover, resumes on return', (tester) async {
      final previousWeb = WebViewPlatform.instance;
      final previousIslands = IslandPlatform.instance;
      final web = FakeWebViewPlatform();
      final islands = FakeIslandPlatform();
      WebViewPlatform.instance = web;
      IslandPlatform.instance = islands;
      addTearDown(() {
        WebViewPlatform.instance = previousWeb ?? _UnavailableWebViewPlatform();
        IslandPlatform.instance = previousIslands;
      });

      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [tavernSettingsProvider.overrideWith(() => _FixedSettings(const TavernSettings(loaded: true)))],
          child: MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: TavernHtmlIsland(html: '<p>Island</p>')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      final id = web.controller.webViewIdentifier;
      expect(islands.paused, isEmpty);

      // Covering route pauses the WebView.
      unawaited(navKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Cover')))));
      await tester.pumpAndSettle();
      expect(islands.paused, [id]);

      // Popping resumes the WebView.
      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(islands.resumed, [id]);

      // Backgrounding pauses, foregrounding resumes (via inactive per Flutter's lifecycle state machine).
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(islands.paused, [id, id]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(islands.resumed, [id, id]);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });
  });

  group('TavernCanvasView gated WebView pause', () {
    testWidgets('noScripts pauses immediately after audioSuspend(true) on hide/cover', (tester) async {
      final previousWeb = WebViewPlatform.instance;
      final previousIslands = IslandPlatform.instance;
      final islands = _OrderedIslandPlatform();
      final web = _OrderedWebViewPlatform(islands.log);
      WebViewPlatform.instance = web;
      IslandPlatform.instance = islands;
      addTearDown(() {
        WebViewPlatform.instance = previousWeb ?? _UnavailableWebViewPlatform();
        IslandPlatform.instance = previousIslands;
      });
      SharedPreferences.setMockInitialValues({});
      final stream = ValueNotifier<(String, String)?>(('Char', '<p>streaming</p>'));
      addTearDown(stream.dispose);

      await tester.pumpWidget(
        testApp(
          Scaffold(body: TavernCanvasView(entries: const [], streaming: stream, onMenu: (_) {})),
          overrides: [
            tavernProvider.overrideWith((_) => PreviewTavern(tick: Duration.zero)),
            tavernSettingsProvider.overrideWith(
              () => _FixedSettings(const TavernSettings(loaded: true, islandNoScripts: true)),
            ),
            tavernSPresetRuntimeProvider.overrideWith((_) async => ''),
            tavernCanvasLibrariesProvider.overrideWith((_) async => const []),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final controller = web.controller;
      controller.results = (_) => true;
      controller.post('DshTavern', jsonEncode({'type': 'ready', 'page': 1}));
      await tester.pumpAndSettle();

      islands.log.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pumpAndSettle();

      // Even with active streaming text, noScripts pauses immediately after audioSuspend(true).
      expect(islands.log, ['audioSuspend:true', 'pause:${controller.webViewIdentifier}']);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(islands.resumed, [controller.webViewIdentifier]);
      expect(islands.log.last, 'audioSuspend:false');

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('defers pause while delivery/ack/spreset/streaming is active and resumes before new delivery', (
      tester,
    ) async {
      final previousWeb = WebViewPlatform.instance;
      final previousIslands = IslandPlatform.instance;
      final islands = _OrderedIslandPlatform();
      final web = _OrderedWebViewPlatform(islands.log);
      WebViewPlatform.instance = web;
      IslandPlatform.instance = islands;
      addTearDown(() {
        WebViewPlatform.instance = previousWeb ?? _UnavailableWebViewPlatform();
        IslandPlatform.instance = previousIslands;
      });
      SharedPreferences.setMockInitialValues({});

      final tavern = PreviewTavern(tick: Duration.zero);
      final pages = TavernScriptPages();
      final calls = TavernCanvasCalls(
        tavern.scripts,
        chatId: 'chat-1',
        characterId: () => null,
        pages: pages,
      );
      final stream = ValueNotifier<(String, String)?>(('Char', '<p>thinking</p>'));
      try {
        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: TavernCanvasView(entries: const [], streaming: stream, onMenu: (_) {}, calls: calls),
            ),
            overrides: [
              tavernProvider.overrideWith((_) => tavern),
              tavernSettingsProvider.overrideWith(() => _FixedSettings(const TavernSettings(loaded: true))),
              tavernSPresetRuntimeProvider.overrideWith((_) async => ''),
              tavernCanvasLibrariesProvider.overrideWith((_) async => const []),
              tavernChatScriptsProvider(('chat-1', null)).overrideWith(
                (_) => Stream.value(TavernChatScripts(chatId: 'chat-1', characterId: null, scripts: const [])),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        final controller = web.controller;
        controller.results = (_) => true;
        controller.post('DshTavern', jsonEncode({'type': 'ready', 'page': 1}));
        await tester.pumpAndSettle();

        // Hide while streaming: audio suspends immediately, but WebView stays unpaused.
        islands.log.clear();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pumpAndSettle();
        expect(islands.log, ['audioSuspend:true']);
        expect(islands.paused, isEmpty);

        // Streaming finishes -> pauses immediately.
        stream.value = null;
        await tester.pumpAndSettle();
        expect(islands.paused, [controller.webViewIdentifier]);

        // New lifecycle delivery arrives while hidden & paused: resumes BEFORE dsh.deliver, stays awake until ack.
        islands.log.clear();
        final delivered = await calls.deliver!({'kind': 'lifecycle', 'eventId': 'ev-1', 'name': 'MESSAGE_RECEIVED'});
        expect(delivered, isTrue);
        await tester.pumpAndSettle();
        expect(islands.log, ['resume:${controller.webViewIdentifier}', 'deliver']);
        expect(islands.paused, hasLength(1), reason: 'must remain unpaused while ack ev-1 is pending');

        // Page sends ack -> settles and re-pauses.
        controller.post('DshTavern', jsonEncode({'type': 'ack', 'page': 1, 'eventId': 'ev-1', 'status': 'completed'}));
        await tester.pumpAndSettle();
        expect(islands.paused, [controller.webViewIdentifier, controller.webViewIdentifier]);

        // Hung/cancelled delivery with no JS ack stays awake briefly, then expires after grace so pause is not blocked forever.
        islands.log.clear();
        final hung = await calls.deliver!({'kind': 'lifecycle', 'eventId': 'ev-hung', 'name': 'MESSAGE_RECEIVED'});
        expect(hung, isTrue);
        await tester.pump(const Duration(seconds: 10));
        expect(islands.paused, hasLength(2), reason: 'must stay awake during pending grace');
        await tester.pump(const Duration(seconds: 60));
        await tester.pumpAndSettle();
        expect(islands.paused, hasLength(3), reason: 'must expire unanswered pending ack and re-pause');

        // Foreground streaming produces zero pause/resume/audioSuspend churn.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        islands.log.clear();
        for (var i = 0; i < 20; i++) {
          stream.value = ('Char', '<p>chunk $i</p>');
          await tester.pump(const Duration(milliseconds: 10));
        }
        stream.value = null;
        await tester.pump(const Duration(milliseconds: 60));
        expect(islands.log, isEmpty);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      } finally {
        calls.close();
        stream.dispose();
      }
    });

    testWidgets('noScripts defers pause while initial render is in flight', (tester) async {
      final previousWeb = WebViewPlatform.instance;
      final previousIslands = IslandPlatform.instance;
      final islands = _OrderedIslandPlatform();
      final web = _OrderedWebViewPlatform(islands.log);
      WebViewPlatform.instance = web;
      IslandPlatform.instance = islands;
      addTearDown(() {
        WebViewPlatform.instance = previousWeb ?? _UnavailableWebViewPlatform();
        IslandPlatform.instance = previousIslands;
      });
      SharedPreferences.setMockInitialValues({});
      final stream = ValueNotifier<(String, String)?>(null);
      addTearDown(stream.dispose);

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: TavernCanvasView(
              entries: const [
                TavernCanvasEntry(mesid: 0, nodeId: 'n1', name: 'Char', html: '<p>Hi</p>'),
              ],
              streaming: stream,
              onMenu: (_) {},
            ),
          ),
          overrides: [
            tavernProvider.overrideWith((_) => PreviewTavern(tick: Duration.zero)),
            tavernSettingsProvider.overrideWith(
              () => _FixedSettings(const TavernSettings(loaded: true, islandNoScripts: true)),
            ),
            tavernSPresetRuntimeProvider.overrideWith((_) async => ''),
            tavernCanvasLibrariesProvider.overrideWith((_) async => const []),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final controller = web.controller as _LoggingWebViewController;
      final renderGate = Completer<Object>();
      controller.asyncResults = (js) => js.contains('dsh.render(') ? renderGate.future : Future.value(true);

      // Trigger ready -> _startPage starts async _render; hide while _render is in flight.
      islands.log.clear();
      controller.post('DshTavern', jsonEncode({'type': 'ready', 'page': 1}));
      await tester.pump();
      await tester.pump();
      expect(islands.log, contains('render'));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      await tester.pump();
      expect(islands.paused, isEmpty, reason: 'must not pause WebView mid-render even when noScripts is true');

      renderGate.complete(true);
      await tester.pumpAndSettle();
      expect(islands.paused, [controller.webViewIdentifier]);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('audio panel commands and failed restores stay awake mid-call and re-pause when covered', (
      tester,
    ) async {
      final previousWeb = WebViewPlatform.instance;
      final previousIslands = IslandPlatform.instance;
      final islands = _OrderedIslandPlatform();
      final web = _OrderedWebViewPlatform(islands.log);
      WebViewPlatform.instance = web;
      IslandPlatform.instance = islands;
      addTearDown(() {
        WebViewPlatform.instance = previousWeb ?? _UnavailableWebViewPlatform();
        IslandPlatform.instance = previousIslands;
      });
      SharedPreferences.setMockInitialValues({});
      final tavern = PreviewTavern(tick: Duration.zero);
      final calls = TavernCanvasCalls(tavern.scripts, chatId: 'audio-chat', characterId: () => null);
      final stream = ValueNotifier<(String, String)?>(null);
      final navKey = GlobalKey<NavigatorState>();
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tavernProvider.overrideWith((_) => tavern),
              tavernSettingsProvider.overrideWith(
                () => _FixedSettings(const TavernSettings(loaded: true, islandNoScripts: true)),
              ),
              tavernSPresetRuntimeProvider.overrideWith((_) async => ''),
              tavernCanvasLibrariesProvider.overrideWith((_) async => const []),
            ],
            child: MaterialApp(
              navigatorKey: navKey,
              theme: withTestFonts(buildLightTheme()),
              locale: const Locale('zh', 'CN'),
              supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: Scaffold(
                body: TavernCanvasView(entries: const [], streaming: stream, onMenu: (_) {}, calls: calls),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final controller = web.controller as _LoggingWebViewController;
        controller.results = (_) => true;
        controller.post('DshTavern', jsonEncode({'type': 'ready', 'page': 1}));
        await tester.pumpAndSettle();

        // Covering route suspends audio and pauses the WebView while app remains foregrounded.
        islands.log.clear();
        unawaited(navKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Cover')))));
        await tester.pumpAndSettle();
        expect(islands.log, ['audioSuspend:true', 'pause:${controller.webViewIdentifier}']);

        final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
        final audio = container.read(tavernCanvasAudioProvider('audio-chat').notifier);

        // _sendAudio while covered & foregrounded: resumes, unsuspends audio, holds off pause mid-call, then re-pauses.
        final audioGate = Completer<void>();
        controller.onRunJs = (js) => js.contains('dsh.audioControl(') ? audioGate.future : Future.value();
        islands.log.clear();
        final toggleFuture = audio.toggle('bgm');
        await tester.pump();
        await tester.pump();
        expect(islands.log, ['resume:${controller.webViewIdentifier}', 'audioSuspend:false', 'audioControl']);
        expect(islands.paused, hasLength(1), reason: 'must not re-pause while audioControl JS is in flight');

        audioGate.complete();
        await toggleFuture;
        await tester.pumpAndSettle();
        expect(islands.log, [
          'resume:${controller.webViewIdentifier}',
          'audioSuspend:false',
          'audioControl',
          'audioSuspend:true',
          'pause:${controller.webViewIdentifier}',
        ]);
        controller.onRunJs = null;

        // Failed _restorePanelAudio while covered must STILL re-pause in finally.
        controller.results = (js) => !js.contains('dsh.setAudioState(');
        islands.log.clear();
        final reported = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = reported.add;
        try {
          Future<void> tempSender(Map<String, Object?> _) async {}
          audio.attach(tempSender);
          audio.detach(tempSender);
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = prevOnError;
        }
        expect(reported, hasLength(1));
        expect(reported.single.exception, isA<StateError>());
        expect(islands.log, [
          'resume:${controller.webViewIdentifier}',
          'setAudioState',
          'pause:${controller.webViewIdentifier}',
        ]);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      } finally {
        calls.close();
        stream.dispose();
      }
    });
  });

  group('Native Tavern streaming ThinkingPill isolation', () {
    testWidgets('ThinkingPill keeps stable meta instance and does not rebuild on body token deltas', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final tavern = _BurstStreamTavern();
      addTearDown(() async {
        if (!tavern.bodyController.isClosed) await tavern.bodyController.close();
        if (!tavern.finishController.isCompleted) tavern.finishController.complete();
      });
      final chat = (await tester.runAsync(() => tavern.createChat('sample-innkeeper')))!;
      tester.view.physicalSize = const Size(390, 844) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [tavernProvider.overrideWith((ref) => tavern)],
          child: MaterialApp(
            theme: withTestFonts(buildLightTheme()),
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: TavernChatPage(chatId: chat),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'hi');
      await tester.pump();
      await tester.tap(find.byIcon(AppIcons.send));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      final pillFinder = find.byType(ThinkingPill);
      expect(pillFinder, findsOneWidget);
      final duringThinking = tester.widget<ThinkingPill>(pillFinder);
      expect(duringThinking.active, isTrue);
      final metaInstance = duringThinking.meta;
      expect(metaInstance, isNotNull);

      // First body token immediately switches ThinkingPill active -> false with the exact same meta widget.
      tavern.bodyController.add('First ');
      await tester.pump();
      final afterFirstBody = tester.widget<ThinkingPill>(pillFinder);
      expect(afterFirstBody.active, isFalse);
      expect(identical(afterFirstBody.meta, metaInstance), isTrue);

      // Track element rebuilds of ThinkingPill across 20 subsequent body tokens.
      final pillElement = tester.element(pillFinder);
      final widgetBeforeBurst = pillElement.widget;
      for (var i = 0; i < 20; i++) {
        tavern.bodyController.add('tok$i ');
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pump(const Duration(milliseconds: 80));
      expect(identical(tester.element(pillFinder).widget, widgetBeforeBurst), isTrue);

      await tavern.bodyController.close();
      tavern.finishController.complete();
      await tester.pumpAndSettle();
    });
  });

  group('Canvas dsh.stream + dshCalm fast-path (under Node)', () {
    test('skips querySelectorAll scans on plain streaming HTML while sanitizing styled HTML', () async {
      final page = tavernCanvasDocument(
        text: const Color(0xff112233),
        accent: const Color(0xff445566),
        muted: const Color(0xff778899),
        quote: const Color(0xffaa5500),
        emphasis: const Color(0xff556677),
        userTint: const Color(0x22445566),
        fontSize: 15,
        lineHeight: 1.6,
        nonce: 'n0nce',
        lowPower: true,
      );
      final dir = Directory.systemTemp.createTempSync('dsh-calm-stream-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final canvasFile = File('${dir.path}/canvas.html')..writeAsStringSync(page);
      final scriptFile = File('${dir.path}/test.mjs')
        ..writeAsStringSync(r'''
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

const calmJs = process.env.CALM_JS;
const canvasHtml = fs.readFileSync(process.env.CANVAS_HTML_PATH, 'utf8');
assert.ok(canvasHtml.includes('_dshCalmSkip'), 'dsh.stream must coordinate _dshCalmSkip');
const match = /var plain=!(\/[^\n]+\/i)\.test\(html\);/.exec(canvasHtml);
assert.ok(match, 'dsh.stream plain token regex must be emitted intact');
const tokenRe = vm.runInNewContext(match[1]);
assert.equal(tokenRe.test('<p>Hello <b>world</b></p>'), false);
assert.equal(tokenRe.test('<style>.x{}</style>'), true);
assert.equal(tokenRe.test('<link rel="stylesheet" href="a.css">'), true);
assert.equal(tokenRe.test('<div style="color:red">hi</div>'), true);
assert.equal(tokenRe.test('<div class="x">blur(4px)</div>'), true);
assert.equal(tokenRe.test('<div class="x">backdrop-filter</div>'), true);
assert.equal(tokenRe.test('<div class="x">infinite</div>'), true);

let observerCallback = null;
let qsaCalls = 0;
function makeStyle(initial = {}) {
  const s = { filter: '', backdropFilter: '', webkitBackdropFilter: '', animationIterationCount: '', ...initial };
  s.getPropertyPriority = () => '';
  s.setProperty = (k, v) => { s[k.replace(/-([a-z])/g, (_, c) => c.toUpperCase())] = v; };
  return s;
}
function makeNode(localName, styleVals = null) {
  const kids = [];
  const node = {
    nodeType: 1,
    localName,
    isConnected: true,
    parentElement: null,
    style: styleVals ? makeStyle(styleVals) : makeStyle(),
    hasAttribute: (a) => a === 'style' && styleVals != null,
    get firstElementChild() { return kids[0] || null; },
    querySelectorAll() { qsaCalls++; return kids; },
    kids,
  };
  return node;
}

const doc = {
  documentElement: {},
  styleSheets: [],
  querySelectorAll: () => [],
  addEventListener: () => {},
  defaultView: {
    MutationObserver: class {
      constructor(cb) { observerCallback = cb; }
      observe() {}
    },
  },
};
const w = { console };
w.window = w;
vm.createContext(w);
vm.runInContext(calmJs, w);
w.dshCalm(doc);

// Plain streaming preview sets _dshCalmSkip = true -> 0 querySelectorAll scans.
const mesText = makeNode('div');
const p1 = makeNode('p');
p1.kids.push(makeNode('span'));
mesText._dshCalmSkip = true;
observerCallback([{ type: 'childList', target: mesText, addedNodes: [p1] }]);
assert.equal(qsaCalls, 0);

// Styled streaming preview sets _dshCalmSkip = false -> scans and strips blur/backdrop/infinite.
const bad = makeNode('div', { backdropFilter: 'blur(8px)', filter: 'blur(4px)', animationIterationCount: 'infinite' });
const wrapper = makeNode('div');
wrapper.kids.push(bad);
mesText._dshCalmSkip = false;
observerCallback([{ type: 'childList', target: mesText, addedNodes: [wrapper] }]);
assert.equal(qsaCalls, 1);
assert.equal(bad.style.backdropFilter, 'none');
assert.equal(bad.style.filter, 'none');
assert.equal(bad.style.animationIterationCount, '1');

// lifecycle() and invoke() must have .catch fallbacks posting failed ack/invoked.
assert.ok(canvasHtml.includes("post({type:'ack',eventId:d.eventId,status:'failed'"), 'lifecycle .catch ack fallback missing');
assert.ok(canvasHtml.includes(".catch(function(e){\n      answer({status:'failed',message:String(e&&e.message||e),issues:[]});\n    });"), 'invoke .catch fallback missing');
''');
      final result = await Process.run(
        'node',
        [scriptFile.path],
        environment: {'CALM_JS': tavernCalmJs, 'CANVAS_HTML_PATH': canvasFile.path},
      );
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    });
  });
}
