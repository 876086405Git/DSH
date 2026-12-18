// Falsifiable widget & unit tests for desktop UX intuition fixes:
// - CJK IME composition safety across composer, desktopNewLine, MentionPicker, and DesktopShortcuts Esc
// - Mobile-only copy & feature isolation on desktop (tips, activity strip, Settings, Interface, Search, ChatHeader, PlusPanel, ReadAloud)
// - Right-click vs text-selection non-collision inside MessageSelection
// - Ctrl+K SessionSearchPage keyboard navigation (autofocus, ↑/↓, Enter, Esc + IME guard)
// - Alt+Left, kBackMouseButton, DesktopTitleBar double-click/tooltips, DesktopWindow live maximize query
// - DevicesPage Windows Firewall elevation UI (missing, blocked, allowed, null, cancelled, failed), inline rename IME Esc, PairCard copy feedback & expired hit-test guard

import 'dart:async';

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/ui/desktop_bits.dart';
import 'package:dsh_app/desktop/ui/desktop_shortcuts.dart';
import 'package:dsh_app/desktop/ui/desktop_title_bar.dart';
import 'package:dsh_app/desktop/ui/devices_page.dart';
import 'package:dsh_app/desktop/ui/right_click.dart';
import 'package:dsh_app/desktop/ui/window_controls.dart';
import 'package:dsh_app/desktop/window.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/mention_state.dart';
import 'package:dsh_app/state/session_search.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/activity_copy.dart';
import 'package:dsh_app/ui/chat/agent/agent_empty_state.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/ui/chat/mention/mention_controller.dart';
import 'package:dsh_app/ui/chat/mention/mention_text_controller.dart';
import 'package:dsh_app/ui/chat/widgets/assistant_message.dart';
import 'package:dsh_app/ui/chat/widgets/message_selection.dart';
import 'package:dsh_app/ui/chat/widgets/plus_panel.dart';
import 'package:dsh_app/ui/features/feature_catalog.dart';
import 'package:dsh_app/ui/settings/index/spots.dart';
import 'package:dsh_app/ui/settings/interface_page.dart';
import 'package:dsh_app/ui/settings/search/settings_search.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_app/ui/shell/session_search_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../search/support.dart';
import '../shell/adaptive/support.dart';
import '../shell/golden_harness.dart';
import 'support.dart';

Future<void> _settle(WidgetTester tester, [int frames = 30]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _command(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await _settle(tester);
}

class _FakeWindowControls implements WindowControls {
  int drags = 0;
  int maximizes = 0;
  int minimizes = 0;
  int closes = 0;
  final ValueNotifier<bool> _maximized = ValueNotifier(false);

  @override
  ValueListenable<bool> get maximized => _maximized;

  @override
  bool get drawsKeys => true;

  @override
  void startDragging() => drags++;

  @override
  void toggleMaximize() {
    maximizes++;
    _maximized.value = !_maximized.value;
  }

  @override
  void minimize() => minimizes++;

  @override
  void close() => closes++;
}

class _ScriptedFirewallComputer extends FakeComputer {
  _ScriptedFirewallComputer(super.initial, {required this.onAllow});

  final Future<WindowsFirewallResult> Function() onAllow;

  @override
  Future<WindowsFirewallResult> allowFirewall() async {
    calls.add('allowFirewall');
    final result = await onAllow();
    if (result.isAllowed) {
      final g = state.gateway!;
      state = ThisComputer(
        phase: ThisComputerPhase.ready,
        gateway: GatewayState(
          id: g.id,
          name: g.name,
          listening: g.listening,
          port: g.port,
          addresses: g.addresses,
          firewall: 'allowed',
          pairing: g.pairing,
          devices: g.devices,
        ),
      );
    }
    return result;
  }
}

class _ControlledPairComputer extends FakeComputer {
  _ControlledPairComputer(super.initial, {required this.onPair});

  final Future<void> Function(_ControlledPairComputer self) onPair;

  @override
  Future<void> pair() {
    calls.add('pair');
    return onPair(this);
  }
}

class _FakeMentionSource implements MentionSource {
  @override
  Future<List<SessionSummary>> allSessions() async => const [];

  @override
  Future<List<FileReferenceCandidate>> files(String sessionId, String query) async => const [
    FileReferenceCandidate(path: 'lib/main.dart', isDirectory: false),
  ];

  @override
  Future<List<SessionReferenceCandidate>> sessions(String sessionId, String query) async => const [];
}

void main() {
  setUpAll(loadDesktopFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });
  tearDown(thawClocks);

  group('IME & composer keyboard safety', () {
    testWidgets('global chat and section keys wait for the IME to finish', (tester) async {
      useDesktop(tester, const Size(1180, 760));
      final input = TextEditingController();
      addTearDown(input.dispose);
      final calls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DesktopShortcuts(
              onSearch: () {},
              onNewChat: () => calls.add('new'),
              onSection: (_) => calls.add('section'),
              onFold: () {},
              onSettings: () {},
              onBack: () {},
              child: TextField(controller: input),
            ),
          ),
        ),
      );
      await tester.showKeyboard(find.byType(TextField));
      input.value = const TextEditingValue(
        text: 'ni',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      );
      await tester.pump();
      Future<void> shortcuts() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }

      await shortcuts();
      expect(calls, isEmpty);
      input.clearComposing();
      await tester.pump();
      await shortcuts();
      expect(calls, ['new', 'section']);
    });

    testWidgets('desktopNewLine supports Shift+Enter and Shift+NumpadEnter while ignoring active IME composition', (
      tester,
    ) async {
      useDesktop(tester, const Size(900, 600));
      final input = TextEditingController(text: 'hello');
      final focus = FocusNode();
      addTearDown(input.dispose);
      addTearDown(focus.dispose);

      await tester.pumpWidget(
        testApp(
          Focus(
            onKeyEvent: desktopNewLine,
            child: Scaffold(
              body: TextField(controller: input, focusNode: focus, maxLines: 5),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();

      // Active Pinyin composition: Shift+Enter must NOT strip composing or inject a newline.
      input.value = const TextEditingValue(
        text: 'nihao',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(input.text, 'nihao');
      expect(input.value.composing, const TextRange(start: 0, end: 5));
      expect(focus.hasFocus, isTrue);

      // Committed text: Shift+Enter and Shift+NumpadEnter insert newlines cleanly without losing focus.
      input.value = const TextEditingValue(text: '你好', selection: TextSelection.collapsed(offset: 2));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(input.text, '你好\n\n');
      expect(focus.hasFocus, isTrue);
    });

    testWidgets('Composer on desktop never sends on Enter during IME composition and shows Send tooltip', (
      tester,
    ) async {
      useDesktop(tester, const Size(900, 600));
      var sends = 0;
      final input = TextEditingController(text: 'nihao');
      final focus = FocusNode();
      addTearDown(input.dispose);
      addTearDown(focus.dispose);

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Composer(
              controller: input,
              focusNode: focus,
              connected: true,
              running: false,
              hardwareEnterSends: true,
              onSend: () => sends++,
              onStop: () {},
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();
      expect(find.byTooltip('发送'), findsOneWidget);

      // Composing active: plain Enter and Ctrl+Enter must NOT send.
      input.value = const TextEditingValue(
        text: 'nihao',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(sends, 0);

      // Commit text: Enter sends once.
      input.value = const TextEditingValue(text: '你好', selection: TextSelection.collapsed(offset: 2));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(sends, 1);
    });

    test('MentionPickerController.handleKey leaves Enter, Esc and arrows alone during IME composition', () async {
      final input = MentionTextController();
      final picker = MentionPickerController(
        input: input,
        source: _FakeMentionSource.new,
        sessionId: () => 's1',
        localSessions: () async => const [],
        recents: MentionRecents(),
        debounce: Duration.zero,
      );
      addTearDown(() {
        picker.dispose();
        input.dispose();
      });

      input.value = const TextEditingValue(
        text: '@main',
        selection: TextSelection.collapsed(offset: 5),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(picker.isOpen, isTrue);
      expect(picker.highlightedItem?.label, 'main.dart');

      // Start IME composition at the end of `@main` -> keys must be ignored by MentionPicker.
      input.value = const TextEditingValue(
        text: '@main',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 1, end: 5),
      );
      final node = FocusNode();
      addTearDown(node.dispose);
      for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.escape, LogicalKeyboardKey.arrowDown]) {
        final result = picker.handleKey(
          node,
          KeyDownEvent(physicalKey: PhysicalKeyboardKey.enter, logicalKey: key, timeStamp: Duration.zero),
        );
        expect(result, KeyEventResult.ignored, reason: key.keyLabel);
      }
      expect(picker.isOpen, isTrue);
    });
  });

  group('Desktop mobile-copy & mobile-feature isolation', () {
    test('desktop empty-state tips, agent tips and activity tips never tell mouse users to long-press or swipe', () {
      final savedDesktop = debugDesktop;
      final savedLocale = AppLocale.current;
      debugDesktop = true;
      addTearDown(() {
        debugDesktop = savedDesktop;
        AppLocale.use(savedLocale);
      });

      int displayColumns(String text) {
        var cols = 0;
        for (final r in text.runes) {
          final wide =
              (r >= 0x2E80 && r <= 0xA4CF) ||
              (r >= 0xAC00 && r <= 0xD7A3) ||
              (r >= 0xF900 && r <= 0xFAFF) ||
              (r >= 0xFF00 && r <= 0xFF60);
          cols += wide ? 2 : 1;
        }
        return cols;
      }

      for (final (locale, forbidden, maxCols) in [
        (AppLocale.zhCN, ['长按', '向左滑', '左滑', '桌面图标', '双指缩放', '悬浮窗', '伙伴小屋', '语音通话'], 32),
        (AppLocale.en, ['Long-press', 'long-press', 'Hold ', 'Swipe left', 'app icon', 'pinch', 'voice call'], 36),
      ]) {
        AppLocale.use(locale);
        final l10n = lookupL10n(locale);
        final chatTips = defaultTips();
        final agentTips = AgentEmptyState.tips(l10n, 'claude');
        final activityTips = tipPhrasesFor('windows', desktop: true);

        expect(chatTips, isNotEmpty);
        expect(chatTips.any((t) => t.contains('Ctrl+K')), isTrue);
        expect(chatTips.any((t) => t.contains('Ctrl+/')), isTrue);
        expect(chatTips.any((t) => locale == AppLocale.zhCN ? t.contains('右键') : t.contains('Right-click')), isTrue);

        for (final tip in [...chatTips, ...agentTips, ...activityTips]) {
          for (final bad in forbidden) {
            expect(tip, isNot(contains(bad)), reason: '${locale.languageCode} tip "$tip" leaked "$bad"');
          }
        }
        expect(activityTips.toSet().length, activityTips.length);
        for (final tip in activityTips) {
          expect(displayColumns(tip), lessThanOrEqualTo(maxCols), reason: '${locale.languageCode} too wide: "$tip"');
        }
      }
    });

    testWidgets('SettingsScreen & InterfacePage on desktop hide mobile-only controls and expose close-to-tray', (
      tester,
    ) async {
      useDesktop(tester, const Size(1180, 760));
      DesktopWindow.instance.debugReset();
      addTearDown(DesktopWindow.instance.debugReset);

      await tester.pumpWidget(desktopApp(overrides: desktopOverrides()));
      await _settle(tester);

      // No Voice Call button in ChatHeader on desktop.
      expect(find.byKey(const ValueKey('chat-call')), findsNothing);

      // Open Settings via Ctrl+,.
      await _command(tester, LogicalKeyboardKey.comma);
      expect(find.byType(SettingsScreen), findsOneWidget);

      // Mobile-only rows are absent on desktop.
      expect(find.text('手机操控'), findsNothing);
      expect(find.text('系统操作'), findsNothing);
      expect(find.text('通知'), findsNothing);
      expect(find.text('语音输入'), findsNothing);
      expect(find.text('后台运行'), findsNothing);
      expect(find.text('系统权限'), findsNothing);
      expect(find.text('引擎'), findsNothing);

      // Close-to-tray switch is present and wired to DesktopWindow.instance.closeToTray.
      final scrollable = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
      final closeToTray = find.byKey(const ValueKey('settings-close-to-tray'));
      await tester.scrollUntilVisible(closeToTray, 250, scrollable: scrollable);
      await tester.ensureVisible(closeToTray);
      await _settle(tester, 5);
      await tester.drag(scrollable, const Offset(0, 180));
      await _settle(tester, 5);
      expect(find.text('关闭窗口时收进托盘'), findsOneWidget);
      expect(DesktopWindow.instance.closeToTray.value, isTrue);
      await tester.tap(closeToTray);
      await _settle(tester, 10);
      expect(DesktopWindow.instance.closeToTray.value, isFalse);

      // Open InterfacePage and check mobile-only rows are absent while desktop rows remain.
      await tester.scrollUntilVisible(find.text('界面'), -250, scrollable: scrollable);
      await tester.ensureVisible(find.text('界面'));
      await _settle(tester, 5);
      await tester.tap(find.text('界面'));
      await _settle(tester);
      expect(find.byType(InterfacePage), findsOneWidget);
      final ifaceScroll = find.descendant(of: find.byType(InterfacePage), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(find.text('界面音效'), 250, scrollable: ifaceScroll);
      expect(find.text('按 Enter 发送'), findsOneWidget);
      expect(find.text('声音'), findsOneWidget);
      expect(find.text('界面音效'), findsOneWidget);
      expect(find.textContaining('外接键盘'), findsNothing);
      expect(find.text('触觉反馈'), findsNothing);
      expect(find.text('手机版布局'), findsNothing);
      expect(find.text('快捷面板'), findsNothing);
      expect(find.textContaining('手机静音'), findsNothing);
    });

    test('SettingsSearchIndex with desktop: true omits mobile-only pages and spots', () {
      final index = SettingsSearchIndex(
        spots: SettingsIndex.spots,
        features: const <FeatureSection>[],
        zh: lookupL10n(AppLocale.zhCN),
        en: lookupL10n(AppLocale.en),
        androidFeatures: false,
        ios: false,
        desktop: true,
      );
      for (final query in ['手机操控', '后台运行', '灵动岛', '系统权限', '触觉反馈', '语音输入', '悬浮窗']) {
        expect(index.search(query), isEmpty, reason: 'desktop settings search should not match "$query"');
      }
      expect(index.search('深色'), isNotEmpty);
      expect(index.search('Enter'), isNotEmpty);
    });

    testWidgets('PlusPanel & AssistantMessage hide camera, voice call, and read-aloud on desktop', (tester) async {
      useDesktop(tester, const Size(900, 700));
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Column(
              children: [
                Builder(
                  builder: (context) => TextButton(
                    onPressed: () => unawaited(showPlusPanel(context, files: true, call: false)),
                    child: const Text('open-plus'),
                  ),
                ),
                AssistantMessage(
                  item: const AssistantChatItem(id: 'a1', text: 'Desktop reply text', reasoning: '', streaming: false),
                  showActions: true,
                ),
              ],
            ),
          ),
        ),
      );
      await _settle(tester, 10);
      expect(find.byKey(const ValueKey('reply-read-aloud')), findsNothing);

      await tester.tap(find.text('open-plus'));
      await _settle(tester);
      expect(find.text('相册'), findsOneWidget);
      expect(find.text('文件'), findsOneWidget);
      expect(find.text('拍照'), findsNothing);
      expect(find.text('语音通话'), findsNothing);
    });
  });

  group('Right-click & text selection on desktop', () {
    testWidgets('right-clicking unselected text in MessageSelection triggers onMore once without double-firing', (
      tester,
    ) async {
      useDesktop(tester, const Size(900, 600));
      var menuCalls = 0;
      var semanticsLongPressCalls = 0;

      await tester.pumpWidget(
        testApp(
          RightClickAsLongPress(
            child: Scaffold(
              body: Center(
                child: Semantics(
                  onLongPress: () => semanticsLongPressCalls++,
                  child: MessageSelection(
                    text: 'Hello desktop world',
                    onMore: () => menuCalls++,
                    child: const Padding(padding: EdgeInsets.all(12), child: Text('Hello desktop world')),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Hello desktop world'), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
      await tester.pump();

      expect(menuCalls, 1);
      expect(semanticsLongPressCalls, 0);
    });

    testWidgets('right-clicking selected text in MessageSelection keeps selection menu instead of firing onMore', (
      tester,
    ) async {
      useDesktop(tester, const Size(900, 600));
      var menuCalls = 0;

      await tester.pumpWidget(
        testApp(
          RightClickAsLongPress(
            child: Scaffold(
              body: Center(
                child: MessageSelection(
                  text: 'Selectable desktop text',
                  onMore: () => menuCalls++,
                  child: const Padding(padding: EdgeInsets.all(12), child: Text('Selectable desktop text')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Drag left mouse button across text to create a selection.
      final rect = tester.getRect(find.text('Selectable desktop text'));
      final drag = await tester.startGesture(rect.centerLeft + const Offset(4, 0), kind: PointerDeviceKind.mouse);
      await drag.moveTo(rect.centerRight - const Offset(4, 0));
      await drag.up();
      await tester.pump();

      // Right-click on the selected text: must NOT bypass SelectionArea via onMore.
      await tester.tapAt(rect.center, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(menuCalls, 0);
    });
  });

  group('Desktop search (Ctrl+K), shortcuts, title bar & back navigation', () {
    testWidgets('SessionSearchPage on desktop autofocuses, navigates with arrows, opens on Enter, and guards IME Esc', (
      tester,
    ) async {
      useDesktop(tester, const Size(1180, 760));
      final backend = FakeContentSearch(results: {'登录': (items: loginHits, hasMore: false)});
      String? picked;

      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          overrides: [
            sessionsProvider.overrideWith(() => SearchSessions(sampleSearchSessions(), sampleArchivedSessions())),
            sessionContentSearchProvider.overrideWithValue(backend),
            currentSessionProvider.overrideWith(() => FakeCurrentSession(null)),
          ],
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async => picked = await showSessionSearch(context),
                  child: const Text('open-search'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open-search'));
      await _settle(tester);
      expect(find.byType(SessionSearchPage), findsOneWidget);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode!.hasFocus, isTrue);

      // Type query -> first result is highlighted.
      await tester.enterText(find.byType(TextField), '登录');
      await tester.pump(SessionSearchController.debounce);
      await _settle(tester, 6);
      expect(find.byType(SearchResultTile), findsNWidgets(4));

      // Move down to the second result ('登录页加上记住密码', id 's2') and press Enter.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(tester);
      expect(picked, 's2');
      expect(find.byType(SessionSearchPage), findsNothing);

      // Reopen search: Esc while IME composing stays open; Esc after committing closes it.
      picked = null;
      await tester.tap(find.text('open-search'));
      await _settle(tester);
      final field2 = tester.widget<TextField>(find.byType(TextField));
      field2.controller!.value = const TextEditingValue(
        text: 'denglu',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 0, end: 6),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester, 10);
      expect(find.byType(SessionSearchPage), findsOneWidget);

      field2.controller!.value = const TextEditingValue(text: '登录', selection: TextSelection.collapsed(offset: 2));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      expect(find.byType(SessionSearchPage), findsNothing);
      expect(picked, isNull);
    });

    testWidgets('SessionSearchPage keeps visual highlight and Enter target synced when query changes after arrow navigation', (
      tester,
    ) async {
      useDesktop(tester, const Size(1180, 760));
      final backend = FakeContentSearch(results: {'登录': (items: loginHits, hasMore: false)});
      String? picked;

      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          overrides: [
            sessionsProvider.overrideWith(() => SearchSessions(sampleSearchSessions(), sampleArchivedSessions())),
            sessionContentSearchProvider.overrideWithValue(backend),
            currentSessionProvider.overrideWith(() => FakeCurrentSession(null)),
          ],
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async => picked = await showSessionSearch(context),
                  child: const Text('open-search'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open-search'));
      await _settle(tester);

      // Search '登录' and move highlight down to index 1 ('s2').
      await tester.enterText(find.byType(TextField), '登录');
      await tester.pump(SessionSearchController.debounce);
      await _settle(tester, 6);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      var tiles = tester.widgetList<SearchResultTile>(find.byType(SearchResultTile)).toList();
      expect(tiles.where((t) => t.highlighted).map((t) => t.result.session.sessionId).toList(), ['s2']);

      // Edit query to '加' -> produces new list [s2, s3, s4]; highlight must reset to index 0 ('s2'), not stale index 1 ('s3').
      await tester.enterText(find.byType(TextField), '加');
      await tester.pump(SessionSearchController.debounce);
      await _settle(tester, 6);
      tiles = tester.widgetList<SearchResultTile>(find.byType(SearchResultTile)).toList();
      expect(tiles.map((t) => t.result.session.sessionId).toList(), ['s2', 's3', 's4']);
      final highlightedIds = tiles.where((t) => t.highlighted).map((t) => t.result.session.sessionId).toList();
      expect(highlightedIds, ['s2']);

      // Pressing Enter opens the exact visually highlighted session.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(tester);
      expect(picked, highlightedIds.single);
    });

    testWidgets('Alt+Left and mouse side back button navigate back; Esc ignores active IME composition on subpage', (
      tester,
    ) async {
      useDesktop(tester, const Size(1280, 800));
      mockClipboard(tester);
      await tester.pumpWidget(desktopApp(overrides: desktopOverrides()));
      await _settle(tester);

      // Open Settings, navigate back with Alt+Left.
      await _command(tester, LogicalKeyboardKey.comma);
      expect(find.byType(SettingsScreen), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await _settle(tester);
      expect(find.byType(SettingsScreen), findsNothing);

      // Open Settings again, navigate back with mouse side back button (kBackMouseButton).
      await _command(tester, LogicalKeyboardKey.comma);
      expect(find.byType(SettingsScreen), findsOneWidget);
      await tester.tapAt(const Offset(640, 400), buttons: kBackMouseButton, kind: PointerDeviceKind.mouse);
      await _settle(tester);
      expect(find.byType(SettingsScreen), findsNothing);

      // Open Settings -> SettingsSearchPage: Esc while IME composing must NOT pop the page.
      await _command(tester, LogicalKeyboardKey.comma);
      await tester.tap(find.byKey(const ValueKey('settings-search')));
      await _settle(tester);
      final searchField = tester.widget<TextField>(find.byType(TextField).last);
      searchField.controller!.value = const TextEditingValue(
        text: 'shense',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 0, end: 6),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester, 10);
      expect(find.byKey(const ValueKey('settings-search-field')), findsOneWidget);

      // After composition ends, Esc pops SettingsSearchPage back to SettingsScreen.
      searchField.controller!.value = const TextEditingValue(text: '深色', selection: TextSelection.collapsed(offset: 2));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      expect(find.byKey(const ValueKey('settings-search-field')), findsNothing);
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testWidgets('DesktopTitleBar double-click toggles maximize and exposes tooltips', (tester) async {
      useDesktop(tester, const Size(1000, 600));
      final controls = _FakeWindowControls();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [windowControlsProvider.overrideWithValue(controls)],
          child: testApp(
            Scaffold(
              body: DesktopTitleBar(
                folded: false,
                onFold: () {},
                onSearch: () {},
                searchKeys: 'Ctrl K',
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byTooltip('最小化'), findsOneWidget);
      expect(find.byTooltip('最大化'), findsOneWidget);
      expect(find.byTooltip('关闭'), findsOneWidget);
      expect(find.byTooltip('搜索对话  Ctrl K'), findsOneWidget);

      // Double-click empty area of the title bar (between fold button and search pill).
      const emptyArea = Offset(140, 20);
      await tester.tapAt(emptyArea);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(emptyArea);
      await _settle(tester, 10);
      expect(controls.maximizes, 1);
      expect(find.byTooltip('还原'), findsOneWidget);
    });

    test('DesktopWindow.toggleMaximize queries live windowManager.isMaximized instead of stale cache', () async {
      const wmChannel = MethodChannel('window_manager');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      var nativeMaximized = true;
      messenger.setMockMethodCallHandler(wmChannel, (call) async {
        calls.add(call.method);
        if (call.method == 'isMaximized') return nativeMaximized;
        if (call.method == 'unmaximize') nativeMaximized = false;
        if (call.method == 'maximize') nativeMaximized = true;
        return null;
      });
      DesktopWindow.instance.debugReset();
      addTearDown(() {
        DesktopWindow.instance.debugReset();
        messenger.setMockMethodCallHandler(wmChannel, null);
      });

      // Cache says false, but Windows natively snapped/maximized the window -> must unmaximize!
      expect(DesktopWindow.instance.isMaximized.value, isFalse);
      DesktopWindow.instance.toggleMaximize();
      await pumpEventQueue();
      expect(calls, ['isMaximized', 'unmaximize']);
      expect(DesktopWindow.instance.isMaximized.value, isFalse);
    });
  });

  group('DevicesPage firewall wiring, inline rename & PairCard polish', () {
    Widget devicesHarness(FakeComputer fake) => ProviderScope(
      overrides: desktopOverrides(fake: fake),
      child: testApp(const DevicesPage()),
    );

    testWidgets('firewall notice is hidden when allowed or null', (tester) async {
      useDesktop(tester, const Size(1180, 760));
      for (final state in [null, 'allowed']) {
        final fake = FakeComputer(
          ThisComputer(
            phase: ThisComputerPhase.ready,
            gateway: sampleGateway(pairing: samplePairing(), firewall: state),
          ),
        );
        await tester.pumpWidget(devicesHarness(fake));
        await _settle(tester, 10);
        expect(find.byKey(const ValueKey('devices-firewall-notice')), findsNothing, reason: 'firewall=$state');
      }
    });

    testWidgets('firewall missing shows notice, elevates on click, and disappears when allowed', (tester) async {
      useDesktop(tester, const Size(1180, 760));
      final gate = Completer<WindowsFirewallResult>();
      final fake = _ScriptedFirewallComputer(
        ThisComputer(
          phase: ThisComputerPhase.ready,
          gateway: sampleGateway(pairing: samplePairing(), firewall: 'missing'),
        ),
        onAllow: () => gate.future,
      );

      await tester.pumpWidget(devicesHarness(fake));
      await _settle(tester, 10);
      expect(find.byKey(const ValueKey('devices-firewall-notice')), findsOneWidget);
      expect(find.text('允许局域网访问'), findsOneWidget);
      expect(find.text('允许通过防火墙'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('devices-firewall-allow')));
      await tester.pump();
      expect(fake.calls, ['allowFirewall']);
      expect(find.text('等待确认…'), findsOneWidget);

      gate.complete(const WindowsFirewallResult.allowed());
      await _settle(tester);
      expect(find.byKey(const ValueKey('devices-firewall-notice')).hitTestable(), findsNothing);
    });

    testWidgets('firewall blocked shows calm inline feedback on cancelled and failed outcomes', (tester) async {
      useDesktop(tester, const Size(1180, 760));
      var nextResult = const WindowsFirewallResult.cancelled();
      final fake = _ScriptedFirewallComputer(
        ThisComputer(
          phase: ThisComputerPhase.ready,
          gateway: sampleGateway(pairing: samplePairing(), firewall: 'blocked'),
        ),
        onAllow: () async => nextResult,
      );

      await tester.pumpWidget(devicesHarness(fake));
      await _settle(tester, 10);
      expect(find.text('Windows 防火墙正在阻止连接'), findsOneWidget);
      expect(find.text('修复防火墙规则'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('devices-firewall-allow')));
      await _settle(tester, 10);
      expect(find.byKey(const ValueKey('devices-firewall-feedback')), findsOneWidget);
      expect(find.textContaining('已取消确认'), findsOneWidget);

      nextResult = const WindowsFirewallResult(outcome: WindowsFirewallOutcome.failed, code: 'elevation_failed');
      await tester.tap(find.byKey(const ValueKey('devices-firewall-allow')));
      await _settle(tester, 10);
      expect(find.textContaining('没能添加防火墙规则'), findsOneWidget);
    });

    testWidgets('inline computer rename handles Enter to save and Esc (with IME guard) to cancel', (tester) async {
      useDesktop(tester, const Size(1180, 760));
      final fake = FakeComputer(
        ThisComputer(
          phase: ThisComputerPhase.ready,
          gateway: sampleGateway(pairing: samplePairing()),
        ),
      );
      await tester.pumpWidget(devicesHarness(fake));
      await _settle(tester, 10);

      // Click name -> enter edit mode -> type text -> IME composing Esc keeps editing -> committed Esc cancels.
      await tester.tap(find.text('书房电脑'));
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField));
      field.controller!.value = const TextEditingValue(
        text: 'bangongshi',
        selection: TextSelection.collapsed(offset: 10),
        composing: TextRange(start: 0, end: 10),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(TextField), findsOneWidget);

      field.controller!.value = const TextEditingValue(text: '临时改名', selection: TextSelection.collapsed(offset: 4));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(TextField), findsNothing);
      expect(find.text('书房电脑'), findsOneWidget);

      // Click again, type new name, submit with Enter -> saves new name.
      await tester.tap(find.text('书房电脑'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), '工作室电脑');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('工作室电脑'), findsOneWidget);
    });

    testWidgets('a gateway clearing an expired code still lets the user renew it', (tester) async {
      useDesktop(tester, const Size(1180, 760));
      final fake = FakeComputer(
        ThisComputer(
          phase: ThisComputerPhase.ready,
          gateway: sampleGateway(pairing: samplePairing()),
        ),
      );
      await tester.pumpWidget(devicesHarness(fake));
      await _settle(tester);
      await fake.cancelPairing();
      await _settle(tester);
      expect(find.text('已失效'), findsOneWidget);
      await tester.tap(find.text('换一个').hitTestable());
      await _settle(tester);
      expect(fake.calls, ['pair']);
      expect(find.byTooltip('复制链接').hitTestable(), findsOneWidget);
    });

    testWidgets('PairCard shows waiting during host restart and requests a fresh code once ready again', (
      tester,
    ) async {
      useDesktop(tester, const Size(1180, 760));
      final pendingPairs = <Completer<void>>[];
      final fake = _ControlledPairComputer(
        ThisComputer(phase: ThisComputerPhase.ready, gateway: sampleGateway(pairing: null), hostEpoch: 1),
        onPair: (self) async {
          final gate = Completer<void>();
          pendingPairs.add(gate);
          await gate.future;
          self.state = ThisComputer(
            phase: ThisComputerPhase.ready,
            gateway: sampleGateway(pairing: samplePairing(const Duration(minutes: 5))),
            hostEpoch: self.state.hostEpoch,
          );
        },
      );
      await tester.pumpWidget(devicesHarness(fake));
      await _settle(tester, 10);
      expect(fake.calls, ['pair']);
      pendingPairs.removeAt(0).complete();
      await _settle(tester);
      expect(find.byTooltip('复制链接').hitTestable(), findsOneWidget);

      // Host disconnects/restarts: must show waiting spinner, never expired icon or Renew button.
      fake.state = const ThisComputer();
      await _settle(tester);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byIcon(Icons.timer_off_outlined), findsNothing);
      expect(find.text('已失效'), findsNothing);
      expect(find.text('换一个'), findsNothing);

      // Host comes back ready with no pairing code yet: must request a fresh code and stay waiting until it arrives.
      fake.state = ThisComputer(phase: ThisComputerPhase.ready, gateway: sampleGateway(pairing: null), hostEpoch: 2);
      await _settle(tester, 10);
      expect(fake.calls, ['pair', 'pair']);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byIcon(Icons.timer_off_outlined), findsNothing);
      expect(find.text('已失效'), findsNothing);
      expect(find.text('换一个'), findsNothing);

      pendingPairs.removeAt(0).complete();
      await _settle(tester);
      expect(find.byTooltip('复制链接').hitTestable(), findsOneWidget);
    });

    testWidgets('PairCard shows copied confirmation badge and ignores hits when expired', (tester) async {
      useDesktop(tester, const Size(1180, 760));
      mockClipboard(tester);
      final fake = FakeComputer(
        ThisComputer(
          phase: ThisComputerPhase.ready,
          gateway: sampleGateway(pairing: samplePairing()),
        ),
      );
      await tester.pumpWidget(devicesHarness(fake));
      await _settle(tester, 10);

      await tester.tap(find.byTooltip('复制链接'));
      await _settle(tester, 10);
      expect(find.text('已复制'), findsOneWidget);

      // Expired pairing: copy link field must ignore pointer hits.
      final expiredFake = FakeComputer(
        ThisComputer(
          phase: ThisComputerPhase.ready,
          gateway: sampleGateway(pairing: samplePairing(const Duration(seconds: -5))),
        ),
      );
      await tester.pumpWidget(devicesHarness(expiredFake));
      await _settle(tester, 10);
      expect(find.byTooltip('复制链接').hitTestable(), findsNothing);
    });
  });
}
