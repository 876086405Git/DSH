// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/plugins/native/native_capabilities.dart';
import 'package:dsh_app/plugins/native/native_model.dart';
import 'package:dsh_app/plugins/native/native_state.dart';
import 'package:dsh_app/plugins/seams/seams.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/plugins_state.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:dsh_app/ui/features/feature_catalog.dart';
import 'package:dsh_app/ui/plugins/canvas/canvas_host.dart';
import 'package:dsh_app/ui/plugins/canvas/canvas_protocol.dart';
import 'package:dsh_app/ui/plugins/canvas/canvas_view.dart';
import 'package:dsh_app/ui/plugins/islands/island_platform.dart';
import 'package:dsh_app/ui/plugins/native/chat_plugins_sheet.dart';
import 'package:dsh_app/ui/plugins/native/native_plugin_section.dart';
import 'package:dsh_app/ui/plugins/native/native_taps.dart';
import 'package:dsh_app/ui/plugins/seats/session_plugins_tab.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../../../chat/support/harness.dart';
import '../../../plugins/islands/support/fakes.dart';
import '../../../plugins/native/support.dart';

class _CanvasFakeWebViewPlatform extends FakeWebViewPlatform {
  final canvasControllers = <_CanvasFakeWebViewController>[];

  @override
  PlatformWebViewController createPlatformWebViewController(PlatformWebViewControllerCreationParams params) {
    final c = _CanvasFakeWebViewController(params);
    canvasControllers.add(c);
    controllers.add(c);
    return c;
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(PlatformNavigationDelegateCreationParams params) =>
      _CanvasFakeNavigationDelegate(params);
}

class _CanvasFakeNavigationDelegate extends FakeNavigationDelegate {
  _CanvasFakeNavigationDelegate(super.params);

  PageEventCallback? onPageStarted;

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async => this.onPageStarted = onPageStarted;
}

class _CanvasFakeWebViewController extends FakeWebViewController {
  _CanvasFakeWebViewController(super.params) : webViewIdentifier = _nextId++;

  static int _nextId = 100;
  final int webViewIdentifier;

  _CanvasFakeNavigationDelegate? get canvasDelegate => delegate as _CanvasFakeNavigationDelegate?;

  void postCanvas(Map<String, Object?> payload) {
    channels[canvasJsChannel]!.onMessageReceived(JavaScriptMessage(message: jsonEncode(payload)));
  }
}

class _SilentIslandPlatform extends IslandPlatform {
  final _events = StreamController<IslandPlatformEvent>.broadcast();
  final pausedIds = <int>[];
  final resumedIds = <int>[];
  void emit(IslandPlatformEvent event) => _events.add(event);
  @override
  Stream<IslandPlatformEvent> get events => _events.stream;
  @override
  Future<int?> appPss() async => null;
  @override
  Future<bool> attach(int webViewId, {required bool dark, required int textZoom}) async => true;
  @override
  Future<void> destroy(int webViewId) async {}
  @override
  Future<IslandDevice> device() async => IslandDevice.unknown;
  @override
  Future<void> pause(int webViewId) async => pausedIds.add(webViewId);
  @override
  Future<void> resume(int webViewId) async => resumedIds.add(webViewId);
  @override
  Future<void> setDark(int webViewId, bool dark) async {}
  @override
  Future<void> setTextZoom(int webViewId, int percent) async {}
}

class _MutableHost extends ActiveHostController {
  _MutableHost(this._host);
  HostRef _host;
  @override
  HostRef build() => _host;
  void setHost(HostRef next) => state = _host = next;
}

FakeBridge _canvasBridge({
  String pkg = 'viz',
  String canvasId = 'board',
  String? fallbackPanel = 'fallback',
  List<String> placement = const ['session.tab', 'features', 'chat.panel', 'plugin'],
  bool live = false,
}) {
  final html = Uint8List.fromList(utf8.encode('<!doctype html><html><head></head><body>Canvas</body></html>'));
  final bridge = FakeBridge(
    DshGoContributions.fromJson({
      'v': 1,
      'bridge': '0.5.0',
      'rev': 'rc1',
      'limits': {},
      'plugins': [
        {
          'pkg': pkg,
          'version': '1.0.0',
          'title': 'Viz',
          'capabilities': ['canvas'],
          'state': 'ok',
          'native': true,
          'contributes': {
            'composer.actions': const [],
            'message.actions': const [],
            'composer.strip': const [],
            'panels': [
              if (fallbackPanel != null)
                {'id': fallbackPanel, 'title': 'Fallback Panel', 'ready': true, 'live': false, 'placement': ['plugin']},
            ],
            'canvases': [
              {
                'id': canvasId,
                'title': 'Data Board',
                'entry': 'index.html',
                'placement': placement,
                'presentation': 'page',
                'fallbackPanel': fallbackPanel,
                'live': live,
                'ready': true,
              },
            ],
          },
          'issues': const [],
        },
      ],
    }),
  );
  bridge.canvasManifests['$pkg/$canvasId'] = DshGoCanvasManifest(
    pkg: pkg,
    id: canvasId,
    entry: 'index.html',
    files: [DshGoCanvasFile(path: 'index.html', bytes: html.length, mediaType: 'text/html; charset=utf-8')],
    totalBytes: html.length,
  );
  bridge.canvasAssets['$pkg/$canvasId/index.html'] = DshGoBinary(html, 'text/html; charset=utf-8');
  if (fallbackPanel != null) {
    bridge.views['$pkg/$fallbackPanel'] = DshGoView(
      pkg: pkg,
      id: fallbackPanel,
      title: 'Fallback Panel',
      view: const {'type': 'metric', 'label': 'FallbackMetric', 'value': 'OK'},
      data: const {},
      rev: 'r1',
    );
  }
  return bridge;
}

NativeCanvas _canvas({String? fallbackPanel = 'fallback', bool live = false}) => NativeCanvas(
  package: 'viz',
  id: 'board',
  title: 'Data Board',
  placement: const {'session.tab', 'features', 'chat.panel', 'plugin'},
  fallbackPanel: fallbackPanel,
  live: live,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);

  late IslandPlatform savedIslandPlatform;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    savedIslandPlatform = IslandPlatform.instance;
    IslandPlatform.instance = _SilentIslandPlatform();
    debugNativeCanvasWebView = null;
    debugCanvasRpcNonce = null;
  });

  tearDown(() {
    IslandPlatform.instance = savedIslandPlatform;
    debugNativeCanvasWebView = null;
    debugCanvasRpcNonce = null;
  });

  List<Override> placementOverrides(FakeBridge bridge) => [
    ...nativeOverrides(bridge),
    seatInventoryProvider.overrideWithValue(SeatInventory.empty),
    dshFeaturesAvailableProvider.overrideWithValue(true),
  ];

  group('NativeCanvasView security & fallback', () {
    testWidgets('blocks invoke without real pointer gesture, allows within 1500ms pointer window', (tester) async {
      usePhoneView(tester);
      final web = _CanvasFakeWebViewPlatform();
      WebViewPlatform.instance = web;
      debugNativeCanvasWebView = true;

      var now = DateTime(2026, 6, 1, 12, 0, 0);
      const nonce = 'test-rpc-nonce-123';
      debugCanvasRpcNonce = () => nonce;
      final bridge = _canvasBridge();
      final host = CanvasHost(platform: IslandPlatform.instance, clock: () => now, observeLifecycle: false);
      addTearDown(host.dispose);

      await tester.pumpWidget(
        testApp(
          Scaffold(body: NativeCanvasView(canvas: _canvas(), sessionId: 's1')),
          overrides: [
            ...nativeOverrides(bridge),
            nativeClockProvider.overrideWithValue(() => now),
            canvasHostProvider.overrideWithValue(host),
          ],
        ),
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await pumpFrames(tester, 4);

      expect(web.canvasControllers, hasLength(1));
      final ctrl = web.canvasControllers.single;
      expect(ctrl.loads, hasLength(1));
      expect(ctrl.loads.single.host, '127.0.0.1');

      // 1. Canvas sends ready -> receives init with theme tokens.
      ctrl.postCanvas({'nonce': nonce, 'seq': 1, 't': 'ready'});
      await pumpFrames(tester, 4);
      expect(ctrl.scripts.any((s) => s.contains('"t":"init"')), isTrue);

      // 2. Canvas posts invoke WITHOUT any real pointer tap -> MUST be blocked.
      ctrl.postCanvas({'nonce': nonce, 'seq': 2, 't': 'invoke', 'reqId': 'req-no-tap', 'actionId': 'delete_all'});
      await pumpFrames(tester, 4);
      expect(bridge.invocations, isEmpty);
      expect(
        ctrl.scripts.any((s) => s.contains('"reqId":"req-no-tap"') && s.contains('"error":"gesture-required"')),
        isTrue,
      );

      // 3. Real pointer down on the canvas surface + invoke within 1500 ms -> allowed!
      await tester.tap(find.byKey(const ValueKey('canvas-listener|viz|board')));
      await pumpFrames(tester, 2);
      now = now.add(const Duration(milliseconds: 400));
      ctrl.postCanvas({
        'nonce': nonce,
        'seq': 3,
        't': 'invoke',
        'reqId': 'req-tapped',
        'actionId': 'refresh_chart',
        'payload': {'range': '7d'},
      });
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await pumpFrames(tester, 4);
      expect(bridge.invocations, hasLength(1));
      expect(bridge.invocations.single.surface, 'canvas');
      expect(bridge.invocations.single.id, 'board');
      expect(bridge.invocations.single.action, 'refresh_chart');
      expect(bridge.invocations.single.userGesture, isTrue);
      expect(
        ctrl.scripts.any((s) => s.contains('"reqId":"req-tapped"') && s.contains('"ok":true')),
        isTrue,
      );

      // 4. Stale pointer (> 1500 ms later) -> blocked again!
      now = now.add(const Duration(milliseconds: 2000));
      ctrl.postCanvas({'nonce': nonce, 'seq': 4, 't': 'invoke', 'reqId': 'req-stale', 'actionId': 'sneak'});
      await pumpFrames(tester, 4);
      expect(bridge.invocations, hasLength(1));
      expect(
        ctrl.scripts.any((s) => s.contains('"reqId":"req-stale"') && s.contains('"error":"gesture-required"')),
        isTrue,
      );

      // 5. External https link with fresh real pointer opens openConfirmedLink dialog.
      await tester.tap(find.byKey(const ValueKey('canvas-listener|viz|board')));
      await pumpFrames(tester, 2);
      ctrl.postCanvas({'nonce': nonce, 'seq': 5, 't': 'openLink', 'url': 'https://example.com/docs'});
      await pumpFrames(tester, 4);
      expect(find.textContaining('example.com'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await pumpFrames(tester, 4);

      // Tear down widget cleanly so periodic heartbeat timers close before invariant check.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    });

    testWidgets('blocks external/bridge navigation and trips circuit on origin escape', (tester) async {
      usePhoneView(tester);
      final web = _CanvasFakeWebViewPlatform();
      WebViewPlatform.instance = web;
      debugNativeCanvasWebView = true;

      final bridge = _canvasBridge();
      final host = CanvasHost(platform: IslandPlatform.instance, observeLifecycle: false);
      addTearDown(host.dispose);

      await tester.pumpWidget(
        testApp(
          Scaffold(body: NativeCanvasView(canvas: _canvas(), sessionId: 's1')),
          overrides: [...nativeOverrides(bridge), canvasHostProvider.overrideWithValue(host)],
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await pumpFrames(tester, 4);

      final ctrl = web.canvasControllers.single;
      // Same ephemeral entry URL allowed; secondary `.html`/`.htm`, bridge and external blocked.
      final entryUrl = ctrl.loads.single;
      expect(await ctrl.navigate(entryUrl.toString()), NavigationDecision.navigate);
      expect(await ctrl.navigate('$entryUrl#tab'), NavigationDecision.navigate);
      final secondaryHtml = entryUrl.replace(pathSegments: [entryUrl.pathSegments.first, 'other.html']);
      final secondaryHtm = entryUrl.replace(pathSegments: [entryUrl.pathSegments.first, 'sub', 'page2.htm']);
      expect(await ctrl.navigate(secondaryHtml.toString()), NavigationDecision.prevent);
      expect(await ctrl.navigate(secondaryHtm.toString()), NavigationDecision.prevent);
      expect(await ctrl.navigate('http://127.0.0.1:4000/dsh-go/v1/contributions'), NavigationDecision.prevent);
      expect(await ctrl.navigate('https://example.com/phish'), NavigationDecision.prevent);

      // Main-frame origin escape via onPageStarted trips 5-minute circuit breaker.
      ctrl.canvasDelegate!.onPageStarted?.call('https://evil.example/escaped');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await pumpFrames(tester, 4);

      expect(host.isCircuitOpen('viz', 'board'), isTrue);
      expect(find.byKey(const ValueKey('canvas-circuit|viz|board')), findsOneWidget);
    });

    testWidgets('handles background quiet/pause, rejected invoke reply, host reload, backend scope, and rendererGone fault', (
      tester,
    ) async {
      usePhoneView(tester);
      final web = _CanvasFakeWebViewPlatform();
      WebViewPlatform.instance = web;
      debugNativeCanvasWebView = true;

      final platform = IslandPlatform.instance as _SilentIslandPlatform;
      var now = DateTime(2026, 6, 1, 12, 0, 0);
      const nonce = 'nonce-p2-2';
      debugCanvasRpcNonce = () => nonce;
      final bridge = _canvasBridge();
      // Separate platform for CanvasHost so WebViewGuard.onGone drives rendererGone directly.
      final hostPlatform = _SilentIslandPlatform();
      final host = CanvasHost(
        platform: hostPlatform,
        clock: () => now,
        faultThreshold: 1,
        observeLifecycle: false,
      );
      addTearDown(host.dispose);
      final hostCtrl = _MutableHost(HostRef.local);

      await tester.pumpWidget(
        testApp(
          Scaffold(body: NativeCanvasView(canvas: _canvas(), sessionId: 'ext:claude:s1', backend: 'claude')),
          overrides: [
            nativeBridgeProvider.overrideWithValue(bridge),
            installedPluginsProvider.overrideWith(() => FixedBundles(const [])),
            uiOverridesProvider.overrideWithValue(UiOverrides(host: HostRef.local, config: const UiConfig())),
            activeHostProvider.overrideWith(() => hostCtrl),
            nativeClockProvider.overrideWithValue(() => now),
            canvasHostProvider.overrideWithValue(host),
          ],
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await pumpFrames(tester, 4);

      final ctrl = web.canvasControllers.single;
      ctrl.postCanvas({'nonce': nonce, 'seq': 1, 't': 'ready'});
      await pumpFrames(tester, 4);
      expect(ctrl.scripts.any((s) => s.contains('"backend":"claude"')), isTrue);

      // 1. Background grace period sends quiet(hidden:true) & pauses WebView; resume restores both.
      host.setBackground(true);
      await pumpFrames(tester, 4);
      expect(ctrl.scripts.any((s) => s.contains('"t":"quiet"') && s.contains('"hidden":true')), isTrue);
      expect(platform.pausedIds, [ctrl.webViewIdentifier]);
      host.setBackground(false);
      await pumpFrames(tester, 4);
      expect(ctrl.scripts.any((s) => s.contains('"t":"quiet"') && s.contains('"hidden":false')), isTrue);
      expect(platform.resumedIds, [ctrl.webViewIdentifier]);

      // 2. Rejected invoke (rate-limited on 5th call) still replies `invoke.result` so JS Promise never leaks.
      await tester.tap(find.byKey(const ValueKey('canvas-listener|viz|board')));
      await pumpFrames(tester, 2);
      for (var i = 0; i < CanvasLimits.maxInvokesPerWindow; i++) {
        ctrl.postCanvas({'nonce': nonce, 'seq': 2 + i, 't': 'invoke', 'reqId': 'r$i', 'actionId': 'act'});
      }
      ctrl.postCanvas({
        'nonce': nonce,
        'seq': 2 + CanvasLimits.maxInvokesPerWindow,
        't': 'invoke',
        'reqId': 'r-limited',
        'actionId': 'act',
      });
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await pumpFrames(tester, 4);
      expect(
        ctrl.scripts.any((s) => s.contains('"reqId":"r-limited"') && s.contains('"error":"rate-limited"')),
        isTrue,
      );

      // 3. Switching activeHostProvider triggers a fresh reload (_start()).
      hostCtrl.setHost(const HostRef.ssh('h2'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await pumpFrames(tester, 4);
      expect(web.canvasControllers, hasLength(2));

      // 4. WebViewGuard.onGone records CanvasFaultKind.rendererGone and trips circuit (faultThreshold=1).
      platform.emit(IslandRendererGone(webViewId: web.canvasControllers.last.webViewIdentifier, crashed: true));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await pumpFrames(tester, 4);
      expect(host.isCircuitOpen('viz', 'board'), isTrue);
      expect(find.byKey(const ValueKey('canvas-circuit|viz|board')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    });

    testWidgets('degrades seamlessly to fallbackPanel when platform has no WebView', (tester) async {
      usePhoneView(tester);
      debugNativeCanvasWebView = false;
      final bridge = _canvasBridge();

      await tester.pumpWidget(
        testApp(
          Scaffold(body: NativeCanvasView(canvas: _canvas(), sessionId: 's1')),
          overrides: nativeOverrides(bridge),
        ),
      );
      await pumpFrames(tester, 6);

      expect(find.byKey(const ValueKey('canvas-fallback|viz|board')), findsOneWidget);
      expect(find.text('FallbackMetric'), findsOneWidget);
    });

    testWidgets('shows unavailable notice when no WebView and no fallbackPanel', (tester) async {
      usePhoneView(tester);
      debugNativeCanvasWebView = false;
      final bridge = _canvasBridge(fallbackPanel: null);

      await tester.pumpWidget(
        testApp(
          Scaffold(body: NativeCanvasView(canvas: _canvas(fallbackPanel: null), sessionId: 's1')),
          overrides: nativeOverrides(bridge),
        ),
      );
      await pumpFrames(tester, 6);

      expect(find.text('此平台暂不支持插件画布'), findsOneWidget);
    });
  });

  group('Canvas placements & default opener', () {
    test('wires default nativeCanvasOpenerProvider and all placement providers', () async {
      debugNativeCanvasWebView = false;
      final bridge = _canvasBridge();
      final container = ProviderContainer(
        overrides: [...placementOverrides(bridge), nativeLocaleProvider.overrideWithValue('zh-CN')],
      );
      addTearDown(container.dispose);

      // 1. Default opener is wired (non-null).
      expect(container.read(nativeCanvasOpenerProvider), isNotNull);

      final rawSub = container.listen(nativeRawContributionsProvider, (_, _) {});
      addTearDown(rawSub.close);
      await container.read(nativeRawContributionsProvider.future);

      // 2. placement: "chat.panel" lights up chatPluginsHaveContentProvider & chatNativeCanvasesProvider.
      expect(container.read(chatNativeCanvasesProvider).map((c) => c.id), ['board']);
      expect(container.read(chatPluginsHaveContentProvider('s1')), isTrue);

      // 3. placement: "session.tab" lights up sessionPluginPlanProvider.
      final sessionPlan = container.read(sessionPluginPlanProvider('s1'));
      expect(sessionPlan.isEmpty, isFalse);
      expect(sessionPlan.visible.any((i) => i.occupant.cell == 'dsh-go-canvas:board'), isTrue);

      // 4. placement: "features" appears in featureSectionsProvider.
      final features = container.read(featureSectionsProvider);
      final pluginItems = features.expand((s) => s.items).where((i) => i.id == 'plugin-canvas:viz#board');
      expect(pluginItems, hasLength(1));
    });

    testWidgets('mounts canvases in plugin detail, chat sheet, and session tab', (tester) async {
      usePhoneView(tester);
      debugNativeCanvasWebView = false;
      final bridge = _canvasBridge();

      // 1. placement: "plugin" mounts NativeCanvasEntryCard inside NativePluginPanels.
      await tester.pumpWidget(
        testApp(
          const Scaffold(body: SingleChildScrollView(child: NativePluginPanels(package: 'viz'))),
          overrides: placementOverrides(bridge),
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('plugin-page-canvas|viz|board')), findsOneWidget);
      expect(find.text('Data Board'), findsOneWidget);

      // 2. ChatPluginsSheet renders the canvas entry card.
      await tester.pumpWidget(
        testApp(
          const Scaffold(body: ChatPluginsSheet(sessionId: 's1')),
          overrides: placementOverrides(bridge),
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('chat-plugins-canvas|viz|board')), findsOneWidget);

      // 3. SessionPluginsTab renders the session.tab canvas (and degrades to fallbackPanel without WebView).
      await tester.pumpWidget(
        testApp(
          const Scaffold(body: SessionPluginsTab(sessionId: 's1')),
          overrides: placementOverrides(bridge),
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('session-canvas|viz|board')), findsOneWidget);
      expect(find.text('FallbackMetric'), findsOneWidget);
    });
  });
}
