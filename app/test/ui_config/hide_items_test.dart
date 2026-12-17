// Every ui.json `hide` item wired into the chat UI: turnFooter, tokenCount,
// reasoningDetails (including the streaming typing-indicator fallback),
// activityStrip, whaleTail (activity strip + empty state), todoPill, goalBar.

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/goal_dock_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/run_pulse.dart';
import 'package:dsh_app/themes/theme_pack.dart';
import 'package:dsh_app/ui/theme/theme_style.dart';
import 'package:dsh_app/ui/chat/chat_list.dart';
import 'package:dsh_app/ui/chat/dock/chat_dock.dart';
import 'package:dsh_app/ui/chat/dock/dock_pill.dart';
import 'package:dsh_app/ui/chat/dock/goal_bar.dart';
import 'package:dsh_app/ui/chat/dock/todo_bar.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/ui/chat/run_info.dart';
import 'package:dsh_app/ui/chat/widgets/activity_strip.dart';
import 'package:dsh_app/ui/chat/widgets/assistant_message.dart';
import 'package:dsh_app/ui/chat/widgets/live_clock.dart';
import 'package:dsh_app/ui/chat/widgets/thinking_pill.dart';
import 'package:dsh_app/ui/chat/widgets/turn_footnote.dart';
import 'package:dsh_app/ui/chat/widgets/whale_tail.dart';
import 'package:dsh_app/ui/common/typing_indicator.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/dock/support/dock_harness.dart';
import '../chat/dock/support/goal_fakes.dart';
import '../chat/support/harness.dart';
import '../chat/support/run_info_fixture.dart';
import 'support.dart';

class _FixedPulse extends RunPulse {
  _FixedPulse(this._tps);

  final double _tps;

  @override
  double get tokensPerSecond => _tps;
}

Override _hideOverride(List<UiHideItem> items) => uiOverridesProvider.overrideWithValue(
  UiOverrides(
    host: HostRef.local,
    config: UiConfig(hide: items),
  ),
);

void main() {
  setUpAll(() async {
    await loadTestFonts();
    await WhaleSprites.load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    runClock = () => dockNow;
  });

  tearDown(() {
    runClock = DateTime.now;
  });

  group('turnFooter & tokenCount', () {
    test('TurnFootnote.variants omits token count and speed when showTokens is false', () {
      final trace = runInfoState(finished: true).turns.single;
      expect(TurnFootnote.variants(trace).first, '1 分 23 秒 · 5 步 · 80.1K tokens · 117 tokens/秒');
      final withoutTokens = TurnFootnote.variants(trace, showTokens: false);
      expect(withoutTokens.first, '1 分 23 秒 · 5 步');
      for (final variant in withoutTokens) {
        expect(variant, isNot(contains('tokens')));
      }
      final noted = TurnFootnote.variants(trace, note: '自定义备注', showTokens: false);
      expect(noted.first, '1 分 23 秒 · 5 步 · 自定义备注');
      expect(noted.skip(1).toList(), withoutTokens);
    });

    testWidgets('ChatList hides TurnFootnote for turnFooter and omits tokens for tokenCount (live)', (tester) async {
      usePhoneView(tester);
      // Wide viewport so ReplyActionRow's trailing TurnFootnote has room for its full tokens variant.
      tester.view.physicalSize = const Size(1600, 1688);
      final source = FakeUiSource()..push(const UiConfigAbsent());
      final harness = ChatHarness(session: 's1', states: {'s1': runInfoState(finished: true)});
      await tester.pumpWidget(
        testApp(
          const Scaffold(body: ChatList(sessionId: 's1', topInset: 0, bottomInset: 0)),
          overrides: [...harness.overrides, ...sourceOverrides({HostRef.local: source})],
        ),
      );
      await pumpFrames(tester, 8);

      expect(find.byType(TurnFootnote), findsOneWidget);
      expect(tester.widget<TurnFootnote>(find.byType(TurnFootnote)).showTokens, isTrue);
      expect(find.textContaining('80.1K tokens'), findsOneWidget);

      // Hide tokenCount: footnote stays, token figures and speed disappear.
      source.text('{"version": 1, "hide": ["tokenCount"]}');
      await pumpFrames(tester, 6);
      expect(find.byType(TurnFootnote), findsOneWidget);
      expect(tester.widget<TurnFootnote>(find.byType(TurnFootnote)).showTokens, isFalse);
      expect(find.textContaining('tokens'), findsNothing);
      expect(find.textContaining('1 分 23 秒'), findsOneWidget);

      // Hide turnFooter: entire footnote disappears.
      source.text('{"version": 1, "hide": ["turnFooter"]}');
      await pumpFrames(tester, 6);
      expect(find.byType(TurnFootnote), findsNothing);
    });
  });

  group('activityStrip, whaleTail & tokenCount on ActivityStripSlot', () {
    testWidgets('activityStrip hides the strip and folds it to 0 height', (tester) async {
      usePhoneView(tester);
      final source = FakeUiSource()..push(const UiConfigAbsent());
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ActivityStripSlot(sessionId: 's1'),
            ),
          ),
          overrides: [
            runActivityProvider('s1').overrideWithValue(dockStrip()),
            runPulseProvider('s1').overrideWithValue(_FixedPulse(42)),
            ...sourceOverrides({HostRef.local: source}),
          ],
        ),
      );
      await pumpFrames(tester, 8);
      expect(find.byType(ActivityStrip), findsOneWidget);
      expect(tester.getSize(find.byType(ActivityStripSlot)).height, greaterThan(0));

      source.text('{"version": 1, "hide": ["activityStrip"]}');
      await pumpFrames(tester, 10);
      expect(find.byType(ActivityStrip), findsNothing);
      expect(tester.getSize(find.byType(ActivityStripSlot)).height, 0);
    });

    testWidgets('whaleTail hides the whale on ActivityStripSlot while keeping the strip', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ActivityStripSlot(sessionId: 's1'),
            ),
          ),
          overrides: [
            runActivityProvider('s1').overrideWithValue(dockStrip()),
            runPulseProvider('s1').overrideWithValue(_FixedPulse(42)),
            _hideOverride(const [UiHideItem.whaleTail]),
          ],
        ),
      );
      await pumpFrames(tester, 8);
      expect(find.byType(ActivityStrip), findsOneWidget);
      expect(find.byType(WhaleTail), findsNothing);
    });

    testWidgets('tokenCount omits token speed from ActivityStripSlot long-press stats', (tester) async {
      usePhoneView(tester);
      Future<void> pumpStrip({required bool hideTokens}) async {
        await tester.pumpWidget(
          testApp(
            const Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: ActivityStripSlot(sessionId: 's1'),
              ),
            ),
            overrides: [
              runActivityProvider('s1').overrideWithValue(dockStrip()),
              runPulseProvider('s1').overrideWithValue(_FixedPulse(42)),
              _hideOverride(hideTokens ? const [UiHideItem.tokenCount] : const []),
            ],
          ),
        );
        await pumpFrames(tester, 6);
      }

      // Visible by default: long-press includes tokens/s.
      await pumpStrip(hideTokens: false);
      await tester.longPress(find.byType(ActivityStrip));
      await pumpFrames(tester, 4);
      expect(find.textContaining('42 tokens/秒'), findsOneWidget);
      // Let the 4s stats timer expire cleanly before replacing widget tree.
      await tester.pump(ActivityStrip.statsFor + const Duration(milliseconds: 50));

      // Hidden: long-press shows current step duration, without tokens/s.
      await pumpStrip(hideTokens: true);
      await tester.longPress(find.byType(ActivityStrip));
      await pumpFrames(tester, 4);
      expect(find.textContaining('这一步 0:09'), findsOneWidget);
      expect(find.textContaining('tokens'), findsNothing);
      await tester.pump(ActivityStrip.statsFor + const Duration(milliseconds: 50));
    });
  });

  group('whaleTail on ChatEmptyState', () {
    testWidgets('hides the whale hero when whaleTail is hidden', (tester) async {
      usePhoneView(tester);
      final source = FakeUiSource()..push(const UiConfigAbsent());
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Center(
              child: ChatEmptyState(
                connected: true,
                now: DateTime(2026, 10, 23, 15, 20),
                tipStart: 0,
                onSuggestion: (_) {},
              ),
            ),
          ),
          overrides: sourceOverrides({HostRef.local: source}),
        ),
      );
      await pumpFrames(tester, 8);
      expect(find.byType(WhaleTail), findsOneWidget);

      source.text('{"version": 1, "hide": ["whaleTail"]}');
      await pumpFrames(tester, 6);
      expect(find.byType(WhaleTail), findsNothing);
      expect(find.text('下午好'), findsOneWidget);
    });

    testWidgets('hides WhaleTail on badge heroStyle while keeping explicit glyph heroes', (tester) async {
      usePhoneView(tester);
      final source = FakeUiSource()..push(const UiConfigAbsent());
      final badgeTheme = ThemeData.light().copyWith(
        extensions: [
          ...testTheme(Brightness.light).extensions.values,
          const DshThemeStyle(pack: ThemePack.amberCafe),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: sourceOverrides({HostRef.local: source}),
          child: MaterialApp(
            theme: badgeTheme,
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: Center(
                child: ChatEmptyState(
                  connected: true,
                  now: DateTime(2026, 10, 23, 15, 20),
                  tipStart: 0,
                  onSuggestion: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await pumpFrames(tester, 8);
      expect(find.byType(WhaleTail), findsOneWidget);

      source.text('{"version": 1, "hide": ["whaleTail"]}');
      await pumpFrames(tester, 6);
      expect(find.byType(WhaleTail), findsNothing);

      final glyphTheme = ThemeData.light().copyWith(
        extensions: [
          ...testTheme(Brightness.light).extensions.values,
          const DshThemeStyle(pack: ThemePack.terminalNoir),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: sourceOverrides({HostRef.local: source}),
          child: MaterialApp(
            theme: glyphTheme,
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: Center(
                child: ChatEmptyState(
                  connected: true,
                  now: DateTime(2026, 10, 23, 15, 20),
                  tipStart: 0,
                  onSuggestion: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.text('>_'), findsOneWidget);
    });
  });

  group('todoPill & goalBar', () {
    testWidgets('todoPill hides TodoBar and folds TodoDockSlot to 0 height', (tester) async {
      usePhoneView(tester);
      final source = FakeUiSource()..push(const UiConfigAbsent());
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: TodoDockSlot(sessionId: 's1'),
            ),
          ),
          overrides: [
            chatProvider.overrideWith2(
              (id) => FakeChatController(id, const ChatState(loading: false, running: true, todos: todosRunning)),
            ),
            ...sourceOverrides({HostRef.local: source}),
          ],
        ),
      );
      await pumpFrames(tester, 8);
      expect(find.byType(TodoBar), findsOneWidget);
      expect(tester.getSize(find.byType(DockSlot)).height, greaterThan(0));

      source.text('{"version": 1, "hide": ["todoPill"]}');
      await pumpFrames(tester, 10);
      expect(find.byType(TodoBar), findsNothing);
      expect(tester.getSize(find.byType(DockSlot)).height, 0);
    });

    testWidgets('goalBar hides GoalBar and folds GoalDockSlot to 0 height', (tester) async {
      usePhoneView(tester);
      final source = FakeUiSource()..push(const UiConfigAbsent());
      final backend = FakeGoalBackend(canRead: false);
      addTearDown(backend.close);
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: GoalDockSlot(sessionId: 's1'),
            ),
          ),
          overrides: [
            goalBackendProvider.overrideWithValue(backend),
            activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
            chatProvider.overrideWith2(
              (id) => FakeChatController(id, ChatState(loading: false, running: true, goal: goalOf())),
            ),
            ...sourceOverrides({HostRef.local: source}),
          ],
        ),
      );
      await pumpFrames(tester, 8);
      expect(find.byType(GoalBar), findsOneWidget);
      expect(tester.getSize(find.byType(DockSlot)).height, greaterThan(0));

      source.text('{"version": 1, "hide": ["goalBar"]}');
      await pumpFrames(tester, 10);
      expect(find.byType(GoalBar), findsNothing);
      expect(tester.getSize(find.byType(DockSlot)).height, 0);
      // Provider stays watched so an open goal confirmation dialog does not throw on a disposed notifier.
      final container = ProviderScope.containerOf(tester.element(find.byType(GoalDockSlot)));
      expect(container.exists(goalDockProvider('s1')), isTrue);
    });
  });

  group('reasoningDetails', () {
    testWidgets('hides ThinkingPill on a finished reply and reacts live', (tester) async {
      usePhoneView(tester);
      final source = FakeUiSource()..push(const UiConfigAbsent());
      const reply = AssistantChatItem(id: 'a1', seq: 1, text: '最终答案。', reasoning: '先想一想步骤。');
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: AssistantMessage(item: reply),
            ),
          ),
          overrides: sourceOverrides({HostRef.local: source}),
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.byType(ThinkingPill), findsOneWidget);
      expect(find.textContaining('最终答案'), findsOneWidget);

      source.text('{"version": 1, "hide": ["reasoningDetails"]}');
      await pumpFrames(tester, 6);
      expect(find.byType(ThinkingPill), findsNothing);
      expect(find.textContaining('最终答案'), findsOneWidget);
    });

    testWidgets('streaming with reasoning only falls back to TypingIndicator when hidden', (tester) async {
      usePhoneView(tester);
      final source = FakeUiSource()..push(const UiConfigAbsent());
      const thinkingOnly = AssistantChatItem(
        id: 'd1',
        text: '',
        reasoning: '正在深度推理...',
        streaming: true,
      );
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: AssistantMessage(item: thinkingOnly),
            ),
          ),
          overrides: sourceOverrides({HostRef.local: source}),
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.byType(ThinkingPill), findsOneWidget);
      expect(find.byType(TypingIndicator), findsNothing);

      // Hide reasoningDetails while still thinking: dots appear instead of blank space.
      source.text('{"version": 1, "hide": ["reasoningDetails"]}');
      await pumpFrames(tester, 6);
      expect(find.byType(ThinkingPill), findsNothing);
      expect(find.byType(TypingIndicator), findsOneWidget);
    });

    testWidgets('standalone AssistantMessage without ProviderScope does not crash', (tester) async {
      const reply = AssistantChatItem(id: 'a2', seq: 2, text: '独立回复', reasoning: '独立思考');
      await tester.pumpWidget(
        MaterialApp(
          theme: testTheme(Brightness.light),
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: AssistantMessage(item: reply)),
        ),
      );
      await pumpFrames(tester, 4);
      expect(find.byType(ThinkingPill), findsOneWidget);
      expect(find.textContaining('独立回复'), findsOneWidget);
    });
  });
}
