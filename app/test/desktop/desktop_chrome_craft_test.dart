// Desktop chrome craftsmanship: unclipped 256px DrawerFilterBar in zh/en,
// stuck DSH skeleton recovery on live startup / stale workspaces / hasDsh transitions,
// DesktopTitleBar Windows 11 close hover/press + search pill + double-click maximize,
// and DesktopSidebar dividers + refined DesktopAgentSwitcher in open (256px) and folded (68px) states.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/desktop/ui/desktop_bits.dart';
import 'package:dsh_app/desktop/ui/desktop_layout_state.dart';
import 'package:dsh_app/desktop/ui/desktop_sidebar.dart';
import 'package:dsh_app/desktop/ui/desktop_title_bar.dart';
import 'package:dsh_app/desktop/ui/window_controls.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_known_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../shell/adaptive/support.dart' show freezeClocks, thawClocks;
import 'support.dart';

class _RecordingWindow implements WindowControls {
  @override
  final ValueNotifier<bool> maximized = ValueNotifier(false);

  @override
  bool get drawsKeys => true;

  final calls = <String>[];

  @override
  void minimize() => calls.add('minimize');

  @override
  void toggleMaximize() {
    calls.add('toggleMaximize');
    maximized.value = !maximized.value;
  }

  @override
  void close() => calls.add('close');

  @override
  void startDragging() => calls.add('startDragging');
}

class _MutableConnection extends Notifier<AsyncValue<HostConnection?>> {
  _MutableConnection(this.initial);

  final AsyncValue<HostConnection?> initial;

  @override
  AsyncValue<HostConnection?> build() => initial;

  void set(AsyncValue<HostConnection?> next) => state = next;
}

class _FixedComputerHost extends ActiveHostController {
  @override
  HostRef build() => HostRef.thisComputer;
}

class _FakeSessionHostCarrier extends DshCarrier {
  _FakeSessionHostCarrier({
    required this.onListSessions,
    this.failWorkspaces = false,
  });

  final Future<List<Map<String, Object?>>> Function() onListSessions;
  final bool failWorkspaces;
  int listCalls = 0;

  @override
  String get kind => 'fake-session-host';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    if (endpoint == 'session/list') {
      listCalls++;
      final items = await onListSessions();
      return RpcOk({'items': items});
    }
    return const RpcOk({});
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async => _FakeMuxLink(failWorkspaces: failWorkspaces);

  @override
  Future<void> close() async {}
}

class _FakeMuxLink implements DshMuxLink {
  _FakeMuxLink({this.failWorkspaces = false});

  final bool failWorkspaces;
  DshMuxFrameHandler? _onFrame;
  bool _closed = false;

  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) => _onFrame = onFrame;

  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) {
    if (endpoint == r'$events') {
      scheduleMicrotask(() {
        if (_closed) return;
        _onFrame?.call({
          'type': 'item',
          'streamId': streamId,
          'value': {'type': 'ready', 'clientId': 'test-client'},
        });
      });
    } else if (endpoint == 'workspace/follow' && failWorkspaces) {
      scheduleMicrotask(() {
        if (_closed) return;
        _onFrame?.call({
          'type': 'error',
          'streamId': streamId,
          'error': {'code': 'workspace/unavailable', 'message': 'unavailable'},
        });
      });
    }
  }

  @override
  void sendItem(String streamId, Object? value) {}

  @override
  void endUplink(String streamId) {}

  @override
  void cancel(String streamId) {}

  @override
  Future<void> close(int code, String reason) async {
    _closed = true;
  }
}

Future<void> _settle(WidgetTester tester, [int frames = 25]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<ui.Color> _centerPixelOf(CustomPainter painter, Size size) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Offset.zero & size);
  painter.paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.round(), size.height.round());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  final x = size.width ~/ 2;
  final y = size.height ~/ 2;
  final offset = (y * size.width.round() + x) * 4;
  final data = bytes!.buffer.asUint8List();
  return ui.Color.fromARGB(data[offset + 3], data[offset], data[offset + 1], data[offset + 2]);
}

void main() {
  setUpAll(() async {
    final fontDir = Platform.environment['DSH_TEST_FONT_DIR'];
    if (fontDir != null && Directory(fontDir).existsSync()) {
      await loadDesktopFonts();
    }
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });

  tearDown(thawClocks);

  for (final locale in const [AppLocale.zhCN, AppLocale.en]) {
    testWidgets('all 4 DrawerFilterBar chips fit inside 256px DesktopSidebar without clipping (${locale.languageCode})', (
      tester,
    ) async {
      useDesktop(tester, const Size(1180, 760));
      mockClipboard(tester);
      await tester.pumpWidget(
        desktopApp(
          locale: locale,
          overrides: desktopOverrides(
            layout: const DesktopLayout(loaded: true, sidebarWidth: 256),
          ),
        ),
      );
      await _settle(tester);

      final sidebarRect = tester.getRect(find.byType(DesktopSidebar));
      expect(sidebarRect.width, closeTo(256.0, 0.5));

      Rect? previous;
      for (final filter in DrawerFilter.values) {
        final chipFinder = find.byKey(ValueKey('drawer-filter-${filter.name}'));
        expect(chipFinder, findsOneWidget, reason: 'chip ${filter.name} must exist in ${locale.languageCode}');
        final chipRect = tester.getRect(chipFinder);
        expect(
          chipRect.left,
          greaterThanOrEqualTo(sidebarRect.left),
          reason: '${filter.name} left edge must stay inside sidebar',
        );
        expect(
          chipRect.right,
          lessThanOrEqualTo(sidebarRect.right),
          reason: '${filter.name} right edge (${chipRect.right}) must not clip past 256px sidebar (${sidebarRect.right})',
        );
        if (previous != null) {
          expect(chipRect.left, greaterThan(previous.right), reason: 'chips must not overlap');
        }
        previous = chipRect;
      }

      // Clicking the last chip (unread / 未读) selects it cleanly.
      final container = ProviderScope.containerOf(tester.element(find.byType(DesktopSidebar)));
      await tester.tap(find.byKey(const ValueKey('drawer-filter-unread')));
      await _settle(tester, 8);
      expect(container.read(drawerFilterProvider), DrawerFilter.unread);
      expect(tester.takeException(), isNull);
    });
  }

  group('DrawerSessionList skeleton settlement', () {
    Widget harness({
      required List<Override> overrides,
    }) {
      return ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
          home: Scaffold(
            body: SizedBox(
              width: 256,
              height: 600,
              child: DrawerSessionList(onClose: () {}),
            ),
          ),
        ),
      );
    }

    testWidgets('settles promptly from skeleton to empty state on an empty connected DSH host even without workspace baseline', (
      tester,
    ) async {
      useDesktop(tester, const Size(1180, 760));
      final listCompleter = Completer<List<Map<String, Object?>>>();
      final carrier = _FakeSessionHostCarrier(onListSessions: () => listCompleter.future);
      final client = DshClient.withCarrier(carrier);
      addTearDown(client.close);
      final conn = HostConnection(
        client: client,
        isLocal: false,
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        hasDsh: true,
      );
      final connProvider = NotifierProvider<_MutableConnection, AsyncValue<HostConnection?>>(
        () => _MutableConnection(AsyncData(conn)),
      );

      await tester.pumpWidget(
        harness(
          overrides: [
            activeHostProvider.overrideWith(_FixedComputerHost.new),
            activeConnectionProvider.overrideWith((ref) => ref.watch(connProvider)),
            hostLinkStatusProvider(HostRef.thisComputer).overrideWith(
              (ref) => Stream.value(const HostLinkStatus(HostLinkPhase.connected)),
            ),
          ],
        ),
      );
      await _settle(tester, 6);

      // While session/list is in flight, the skeleton placeholder is visible.
      expect(find.bySemanticsLabel('正在加载对话'), findsOneWidget);

      // Host confirms 0 conversations (and workspace/follow still has no baseline).
      listCompleter.complete(const []);
      await _settle(tester, 15);

      expect(find.bySemanticsLabel('正在加载对话'), findsNothing);
      expect(find.text('还没有对话'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('self-heals stale selected workspace and settles empty host to empty state', (tester) async {
      useDesktop(tester, const Size(1180, 760));
      SharedPreferences.setMockInitialValues({
        WorkspacePrefsController.keyFor(HostRef.thisComputer): '{"selected":"ws-deleted"}',
      });
      final carrier = _FakeSessionHostCarrier(
        onListSessions: () async => const [],
        failWorkspaces: true,
      );
      final client = DshClient.withCarrier(carrier);
      addTearDown(client.close);
      final conn = HostConnection(
        client: client,
        isLocal: false,
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        hasDsh: true,
      );

      await tester.pumpWidget(
        harness(
          overrides: [
            activeHostProvider.overrideWith(_FixedComputerHost.new),
            activeConnectionProvider.overrideWithValue(AsyncData(conn)),
            hostLinkStatusProvider(HostRef.thisComputer).overrideWith(
              (ref) => Stream.value(const HostLinkStatus(HostLinkPhase.connected)),
            ),
          ],
        ),
      );
      await _settle(tester, 20);

      final container = ProviderScope.containerOf(tester.element(find.byType(DrawerSessionList)));
      expect(container.read(workspacePrefsProvider).selected, isNull);
      expect(find.bySemanticsLabel('正在加载对话'), findsNothing);
      expect(find.text('还没有对话'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('transitions cleanly from agents-only (hasDsh=false) to live DSH (hasDsh=true) without stuck skeleton', (
      tester,
    ) async {
      useDesktop(tester, const Size(1180, 760));
      final agentsCarrier = _FakeSessionHostCarrier(onListSessions: () async => const []);
      final agentsClient = DshClient.withCarrier(agentsCarrier);
      final dshCarrier = _FakeSessionHostCarrier(onListSessions: () async => const []);
      final dshClient = DshClient.withCarrier(dshCarrier);
      addTearDown(() async {
        await agentsClient.close();
        await dshClient.close();
      });

      final agentsConn = HostConnection(
        client: agentsClient,
        isLocal: false,
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        hasDsh: false,
      );
      final dshConn = HostConnection(
        client: dshClient,
        isLocal: false,
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        hasDsh: true,
      );
      final connProvider = NotifierProvider<_MutableConnection, AsyncValue<HostConnection?>>(
        () => _MutableConnection(AsyncData(agentsConn)),
      );

      await tester.pumpWidget(
        harness(
          overrides: [
            activeHostProvider.overrideWith(_FixedComputerHost.new),
            activeConnectionProvider.overrideWith((ref) => ref.watch(connProvider)),
            hostLinkStatusProvider(HostRef.thisComputer).overrideWith(
              (ref) => Stream.value(const HostLinkStatus(HostLinkPhase.connected)),
            ),
          ],
        ),
      );
      await _settle(tester, 15);

      // Agents-only host must never query DSH session/list and must not show skeleton.
      expect(agentsCarrier.listCalls, 0);
      expect(find.bySemanticsLabel('正在加载对话'), findsNothing);
      expect(find.text('启动 DSH 后，对话会列在这里'), findsOneWidget);

      // Upgrading to a live DSH client on the same HostRef settles cleanly to empty state.
      final container = ProviderScope.containerOf(tester.element(find.byType(DrawerSessionList)));
      container.read(connProvider.notifier).set(AsyncData(dshConn));
      await _settle(tester, 20);

      expect(dshCarrier.listCalls, greaterThanOrEqualTo(1));
      expect(find.bySemanticsLabel('正在加载对话'), findsNothing);
      expect(find.text('还没有对话'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('DesktopTitleBar close hover/press uses Windows 11 red + white icon, search pill has hairline, double-click maximizes', (
    tester,
  ) async {
    useDesktop(tester, const Size(1180, 760));
    final window = _RecordingWindow();
    addTearDown(window.maximized.dispose);
    var searchTapped = 0;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [windowControlsProvider.overrideWithValue(window)],
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
          home: Scaffold(
            body: DesktopTitleBar(
              folded: false,
              onFold: () {},
              onSearch: () => searchTapped++,
              searchKeys: 'Ctrl K',
            ),
          ),
        ),
      ),
    );
    await _settle(tester, 10);

    // Search pill: 0.5px hairline border, hover border, click cursor.
    final searchHover = tester.widget<DesktopHover>(find.byKey(const ValueKey('desktop-title-search')));
    expect(searchHover.border?.width, 0.5);
    expect(searchHover.hoverBorder, isNotNull);
    expect(searchHover.cursor, SystemMouseCursors.click);
    await tester.tap(find.byKey(const ValueKey('desktop-title-search')));
    await tester.pump();
    expect(searchTapped, 1);

    // Close button hover -> #E81123 fill + pure white glyph.
    final closeFinder = find.byKey(const ValueKey('desktop-window-close'));
    final closeCenter = tester.getCenter(closeFinder);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    await mouse.moveTo(closeCenter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));

    Color buttonFill(Finder button) {
      final box = tester.widget<DecoratedBox>(
        find.descendant(of: button, matching: find.byType(DecoratedBox)).first,
      );
      return (box.decoration as BoxDecoration).color!;
    }

    expect(buttonFill(closeFinder), const Color(0xFFE81123));

    final hoveredPaint = tester.widget<CustomPaint>(
      find.descendant(of: closeFinder, matching: find.byType(CustomPaint)).first,
    );
    final hoverPixel = await tester.runAsync(() => _centerPixelOf(hoveredPaint.painter!, const Size(46, 40)));
    expect(hoverPixel, Colors.white);

    // Close button pressed -> #C42B1C fill + pure white glyph.
    await mouse.down(closeCenter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));

    expect(buttonFill(closeFinder), const Color(0xFFC42B1C));
    final pressedPaint = tester.widget<CustomPaint>(
      find.descendant(of: closeFinder, matching: find.byType(CustomPaint)).first,
    );
    final pressedPixel = await tester.runAsync(() => _centerPixelOf(pressedPaint.painter!, const Size(46, 40)));
    expect(pressedPixel, Colors.white);
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 160));
    expect(window.calls, contains('close'));

    // Minimize hover -> neutral translucent fill (never red).
    final minFinder = find.byKey(const ValueKey('desktop-window-minimize'));
    await mouse.moveTo(tester.getCenter(minFinder));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    final minColor = buttonFill(minFinder);
    expect(minColor.a, greaterThan(0));
    expect(minColor, isNot(const Color(0xFFE81123)));

    // Double-clicking the empty draggable title-bar area toggles maximize/restore.
    final dragArea = find.byKey(const ValueKey('desktop-title-drag-area'));
    final emptyPoint = Offset(160, tester.getCenter(dragArea).dy);
    await tester.tapAt(emptyPoint);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(emptyPoint);
    await tester.pump(const Duration(milliseconds: 300));
    expect(window.maximized.value, isTrue);

    await tester.tapAt(emptyPoint);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(emptyPoint);
    await tester.pump(const Duration(milliseconds: 300));
    expect(window.maximized.value, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DesktopSidebar dividers and refined agent switcher render cleanly in open (256px) and folded (68px) states', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      useDesktop(tester, const Size(1180, 760));
      mockClipboard(tester);
      await tester.pumpWidget(
        desktopApp(
          brightness: brightness,
          overrides: desktopOverrides(
            layout: const DesktopLayout(loaded: true, sidebarWidth: 256),
            knownAgents: const [
              KnownAgent(id: 'claude', label: 'Claude Code'),
              KnownAgent(id: 'codex', label: 'Codex'),
              KnownAgent(id: 'acp:agy', label: 'Antigravity'),
            ],
          ),
        ),
      );
      await _settle(tester);

      // Open 256px: all three 0.5px dividers present.
      for (final key in const [
        ValueKey('desktop-sidebar-nav-divider'),
        ValueKey('desktop-sidebar-switcher-divider'),
        ValueKey('desktop-sidebar-footer-divider'),
      ]) {
        final divider = find.byKey(key);
        expect(divider, findsOneWidget, reason: '$key must render in ${brightness.name}');
        expect(tester.getSize(divider).height, closeTo(0.5, 0.01));
      }

      // Unselected agent pills carry crisp 0.5px hairline borders + hover borders.
      final claudeHover = tester.widget<DesktopHover>(
        find.descendant(
          of: find.byKey(const ValueKey('desktop-agent-pill-claude')),
          matching: find.byType(DesktopHover),
        ),
      );
      expect(claudeHover.border?.width, 0.5);
      expect(claudeHover.hoverBorder?.width, 0.5);
      expect(claudeHover.cursor, SystemMouseCursors.click);

      // Fold to 68px and verify zero overflow + cleanly constrained dividers.
      final container = ProviderScope.containerOf(tester.element(find.byType(DesktopSidebar)));
      await container.read(desktopLayoutProvider.notifier).setFolded(true);
      await _settle(tester, 35);

      final foldedRect = tester.getRect(find.byType(DesktopSidebar));
      expect(foldedRect.width, closeTo(68.0, 0.5));
      for (final key in const [
        ValueKey('desktop-sidebar-nav-divider'),
        ValueKey('desktop-sidebar-footer-divider'),
      ]) {
        final rect = tester.getRect(find.byKey(key));
        expect(rect.right, lessThanOrEqualTo(foldedRect.right));
      }

      // Unfold back to 256px cleanly.
      await container.read(desktopLayoutProvider.notifier).setFolded(false);
      await _settle(tester, 35);
      expect(tester.getRect(find.byType(DesktopSidebar)).width, closeTo(256.0, 0.5));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('DesktopSidebar features key aligns beside settings at 256px and stacks above settings at 68px', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      useDesktop(tester, const Size(1180, 760));
      mockClipboard(tester);
      await tester.pumpWidget(
        desktopApp(
          brightness: brightness,
          overrides: desktopOverrides(
            layout: const DesktopLayout(loaded: true, sidebarWidth: 256),
          ),
        ),
      );
      await _settle(tester);

      final sidebarFinder = find.byType(DesktopSidebar);
      final featuresFinder = find.byKey(const ValueKey('desktop-sidebar-features'));
      final settingsFinder = find.descendant(of: sidebarFinder, matching: find.byIcon(AppIcons.settings));
      expect(featuresFinder, findsOneWidget);
      expect(settingsFinder, findsOneWidget);

      final openSidebar = tester.getRect(sidebarFinder);
      final openFeatures = tester.getRect(featuresFinder);
      final openSettings = tester.getRect(settingsFinder);
      expect(openSidebar.width, closeTo(256.0, 0.5));
      expect(openFeatures.left, greaterThanOrEqualTo(openSidebar.left));
      expect(openFeatures.right, lessThan(openSettings.left));
      expect(openFeatures.bottom, lessThanOrEqualTo(openSidebar.bottom));
      expect(openFeatures.center.dy, closeTo(openSettings.center.dy, 0.5));

      // Fold to 68px: features stacks cleanly above settings on the icon axis with zero overflow.
      final container = ProviderScope.containerOf(tester.element(sidebarFinder));
      await container.read(desktopLayoutProvider.notifier).setFolded(true);
      await _settle(tester, 35);

      final foldedSidebar = tester.getRect(sidebarFinder);
      final foldedFeatures = tester.getRect(featuresFinder);
      final foldedSettings = tester.getRect(settingsFinder);
      expect(foldedSidebar.width, closeTo(68.0, 0.5));
      expect(foldedFeatures.left, greaterThanOrEqualTo(foldedSidebar.left));
      expect(foldedFeatures.right, lessThanOrEqualTo(foldedSidebar.right));
      expect(foldedFeatures.bottom, lessThan(foldedSettings.top));
      expect(foldedSettings.bottom, lessThanOrEqualTo(foldedSidebar.bottom));
      expect(foldedFeatures.center.dx, closeTo(foldedSettings.center.dx, 0.5));
      expect(foldedFeatures.center.dx, closeTo(foldedSidebar.left + DesktopSidebar.iconCentre, 0.5));

      // Unfold back to 256px without any layout exceptions during transition.
      await container.read(desktopLayoutProvider.notifier).setFolded(false);
      await _settle(tester, 35);
      expect(tester.getRect(sidebarFinder).width, closeTo(256.0, 0.5));
      expect(tester.takeException(), isNull);
    }
  });
}
