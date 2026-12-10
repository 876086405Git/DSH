import 'dart:math' as math;

import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/ui/chat/chat_list.dart';
import 'package:dsh_app/ui/chat/run_info.dart';
import 'package:dsh_app/ui/chat/widgets/activity_strip.dart';
import 'package:dsh_app/ui/chat/widgets/live_clock.dart';
import 'package:dsh_app/ui/chat/widgets/thinking_pill.dart';
import 'package:dsh_app/ui/chat/widgets/tool_row.dart';
import 'package:dsh_app/ui/chat/tool_view.dart';
import 'package:dsh_app/ui/common/fluid_bits.dart';
import 'package:dsh_app/ui/common/text_scramble.dart';
import 'package:dsh_app/ui/common/text_shimmer.dart';
import 'package:dsh_app/ui/common/typing_indicator.dart';
import 'package:dsh_app/ui/companion/companion_chrome.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/sample_chat.dart';

Widget _motionApp(
  Widget home, {
  Brightness brightness = Brightness.light,
  bool fluid = false,
  bool textShimmer = false,
  bool textScramble = false,
  bool disableAnimations = false,
  bool wallpaper = false,
  List<Override> overrides = const [],
}) {
  ThemeData themed(Brightness b) {
    final base = testTheme(b);
    if (!wallpaper) return base;
    final surfaces = base.extension<DshSurfaces>()!.forWallpaper(b);
    return base.copyWith(extensions: [base.extension<DshColors>()!, surfaces, base.extension<DshThemeStyle>()!]);
  }

  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: themed(Brightness.light),
      darkTheme: themed(Brightness.dark),
      themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      themeAnimationDuration: Duration.zero,
      locale: const Locale('zh', 'CN'),
      supportedLocales: L10n.supportedLocales,
      localizationsDelegates: L10n.localizationsDelegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: disableAnimations),
        child: AppMotionScope(fluid: fluid, textShimmer: textShimmer, textScramble: textScramble, child: child!),
      ),
      home: home,
    ),
  );
}

Finder _maskOver(String text) => find.ancestor(of: find.text(text), matching: find.byType(ShaderMask));

Future<void> _advance(WidgetTester tester, Duration by) async {
  await tester.pump(by);
  await tester.pump();
}

Future<void> _noRespond(ApprovalRequest r, ApprovalDecision d) async {}

ScrollPosition _scrollPosition(WidgetTester tester) =>
    tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!.position;

void main() {
  setUpAll(loadTestFonts);

  group('ThinkingLabel textShimmer gating', () {
    testWidgets('reuses TextShimmer(exclusive: true) and obeys AppMotion.textShimmer', (tester) async {
      await tester.pumpWidget(
        _motionApp(const Scaffold(body: Center(child: ThinkingLabel('思考中', active: true))), textShimmer: false),
      );
      final shimmerWidget = tester.widget<TextShimmer>(find.byType(TextShimmer));
      expect(shimmerWidget.exclusive, isTrue);
      expect(shimmerWidget.active, isTrue);

      await _advance(tester, const Duration(milliseconds: 700));
      expect(_maskOver('思考中'), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);

      // Turning on AppMotion.textShimmer starts sweep after lead.
      await tester.pumpWidget(
        _motionApp(const Scaffold(body: Center(child: ThinkingLabel('思考中', active: true))), textShimmer: true),
      );
      await _advance(tester, const Duration(milliseconds: 601));
      expect(_maskOver('思考中'), findsOneWidget);

      // Reduced motion overrides textShimmer and renders plain Text with zero masks.
      await tester.pumpWidget(
        _motionApp(
          const Scaffold(body: Center(child: ThinkingLabel('思考中', active: true))),
          textShimmer: true,
          disableAnimations: true,
        ),
      );
      await tester.pump();
      expect(_maskOver('思考中'), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('ActivityStrip title shimmer', () {
    final now = DateTime(2026, 10, 20, 15);
    setUp(() => runClock = () => now);
    tearDown(() => runClock = DateTime.now);

    testWidgets('shimmers only main title when running; detail, clock, and waiting stay static', (tester) async {
      final running = RunActivity(
        kind: ActivityKind.tool,
        title: '跑',
        detail: 'flutter test',
        detailIsCode: true,
        since: now.subtract(const Duration(seconds: 9)),
        turnStart: now.subtract(const Duration(seconds: 47)),
      );
      await tester.pumpWidget(
        _motionApp(
          Scaffold(
            body: Center(child: ActivityStrip(activity: running, speedLevel: 1, whale: false)),
          ),
          textShimmer: true,
        ),
      );
      await _advance(tester, const Duration(milliseconds: 601));
      expect(_maskOver('跑'), findsOneWidget);
      expect(find.ancestor(of: find.textContaining('flutter test'), matching: find.byType(ShaderMask)), findsNothing);
      expect(_maskOver('0:47'), findsNothing);

      // Waiting state does not shimmer.
      final waiting = RunActivity(
        kind: ActivityKind.approval,
        title: '等你确认',
        detail: '跑 flutter test',
        since: now.subtract(const Duration(seconds: 5)),
        turnStart: now.subtract(const Duration(seconds: 47)),
      );
      await tester.pumpWidget(
        _motionApp(
          Scaffold(
            body: Center(child: ActivityStrip(activity: waiting, speedLevel: 0, whale: false)),
          ),
          textShimmer: true,
        ),
      );
      await _advance(tester, const Duration(milliseconds: 700));
      expect(_maskOver('等你确认'), findsNothing);

      // Disabled textShimmer renders plain Text even when running.
      await tester.pumpWidget(
        _motionApp(
          Scaffold(
            body: Center(child: ActivityStrip(activity: running, speedLevel: 1, whale: false)),
          ),
          textShimmer: false,
        ),
      );
      await _advance(tester, const Duration(milliseconds: 700));
      expect(_maskOver('跑'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('ToolRow shimmer exclusivity & ToolDetail wallpaper softening', () {
    testWidgets('running ToolRow verb shimmers exclusively with ThinkingLabel; finished tool does not', (tester) async {
      final runningTool = tool('c-run', 'bash', {'command': 'flutter test'}, status: ToolStatus.running);
      final doneTool = tool('c-done', 'read', {'file_path': 'a.dart'}, status: ToolStatus.succeeded, result: 'ok');

      await tester.pumpWidget(
        _motionApp(
          Scaffold(
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ThinkingLabel('思考中', active: true),
                ToolRow(item: doneTool, onRespond: _noRespond),
              ],
            ),
          ),
          textShimmer: true,
        ),
      );
      await _advance(tester, const Duration(milliseconds: 601));
      expect(_maskOver('思考中'), findsOneWidget);
      expect(_maskOver('读取'), findsNothing);

      // Running tool starts 200ms later and takes exclusive shimmer ownership.
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpWidget(
        _motionApp(
          Scaffold(
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ThinkingLabel('思考中', active: true),
                ToolRow(item: runningTool, onRespond: _noRespond),
                ToolRow(item: doneTool, onRespond: _noRespond),
              ],
            ),
          ),
          textShimmer: true,
        ),
      );
      await _advance(tester, const Duration(milliseconds: 601));
      expect(_maskOver('运行'), findsOneWidget);
      expect(_maskOver('思考中'), findsNothing);
      expect(_maskOver('读取'), findsNothing);

      // When tool succeeds, shimmer stops on it immediately.
      final completed = tool(
        'c-run',
        'bash',
        {'command': 'flutter test'},
        status: ToolStatus.succeeded,
        result: 'pass',
      );
      await tester.pumpWidget(
        _motionApp(
          Scaffold(
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ThinkingLabel('思考中', active: true),
                ToolRow(item: completed, onRespond: _noRespond),
              ],
            ),
          ),
          textShimmer: true,
        ),
      );
      await tester.pump();
      expect(_maskOver('运行'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('ToolDetail softens well fill and border over wallpaper in light and dark themes', (tester) async {
      final view = ToolView.of(tool('c1', 'bash', {'command': 'echo hi'}, result: 'hi'));

      for (final brightness in Brightness.values) {
        // Without wallpaper: solid codeWellBg and codeWellBorder.
        await tester.pumpWidget(
          _motionApp(
            Scaffold(
              body: Center(child: ToolDetail(view: view)),
            ),
            brightness: brightness,
            wallpaper: false,
          ),
        );
        final plainCtx = tester.element(find.byType(ToolDetail));
        final plainDsh = DshColors.of(plainCtx);
        final plainBox = tester.widget<DecoratedBox>(
          find.descendant(of: find.byType(ToolDetail), matching: find.byType(DecoratedBox)).first,
        );
        final plainDec = plainBox.decoration as ShapeDecoration;
        expect(plainDec.color, plainDsh.codeWellBg);
        expect((plainDec.shape as RoundedSuperellipseBorder).side.color, plainDsh.codeWellBorder);

        // With wallpaper: softened 0.72 fill and 0.55 border.
        await tester.pumpWidget(
          _motionApp(
            Scaffold(
              body: Center(child: ToolDetail(view: view)),
            ),
            brightness: brightness,
            wallpaper: true,
          ),
        );
        final wpCtx = tester.element(find.byType(ToolDetail));
        final wpDsh = DshColors.of(wpCtx);
        final wpBox = tester.widget<DecoratedBox>(
          find.descendant(of: find.byType(ToolDetail), matching: find.byType(DecoratedBox)).first,
        );
        final wpDec = wpBox.decoration as ShapeDecoration;
        expect(wpDec.color, wpDsh.codeWellBg.withValues(alpha: 0.72));
        expect((wpDec.shape as RoundedSuperellipseBorder).side.color, wpDsh.codeWellBorder.withValues(alpha: 0.55));
        final divider = tester.widget<Divider>(
          find.descendant(of: find.byType(ToolDetail), matching: find.byType(Divider)).first,
        );
        expect(divider.color, wpDsh.codeWellBorder.withValues(alpha: 0.55));
      }
    });
  });

  group('CompanionNamePlate shimmer & scramble (CompanionSpeech untouched)', () {
    testWidgets('shimmers status only in thinking state and keeps AnimatedSwitcher when scramble is off', (
      tester,
    ) async {
      await tester.pumpWidget(
        _motionApp(
          const Scaffold(
            body: Center(
              child: CompanionNamePlate(name: '小鲸', activity: CompanionActivity.thinking),
            ),
          ),
          textShimmer: true,
          textScramble: false,
        ),
      );
      expect(
        find.descendant(of: find.byType(CompanionNamePlate), matching: find.byType(AnimatedSwitcher)),
        findsOneWidget,
      );
      expect(find.byType(TextScramble), findsNothing);
      await _advance(tester, const Duration(milliseconds: 601));
      expect(_maskOver('在想'), findsOneWidget);

      await tester.pumpWidget(
        _motionApp(
          const Scaffold(
            body: Center(
              child: CompanionNamePlate(name: '小鲸', activity: CompanionActivity.speaking),
            ),
          ),
          textShimmer: true,
          textScramble: false,
        ),
      );
      await tester.pump(const Duration(milliseconds: 700));
      expect(_maskOver('在说话'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('uses TextScramble with zero box jitter when enabled and hands off cleanly to thinking shimmer', (
      tester,
    ) async {
      await tester.pumpWidget(
        _motionApp(
          const Scaffold(
            body: Center(
              child: CompanionNamePlate(name: '小鲸', activity: CompanionActivity.idle),
            ),
          ),
          textShimmer: true,
          textScramble: true,
        ),
      );
      expect(find.byType(TextScramble), findsOneWidget);
      expect(
        find.descendant(of: find.byType(CompanionNamePlate), matching: find.byType(AnimatedSwitcher)),
        findsNothing,
      );

      // idle -> thinking: scrambles first without overlapping ShaderMask, keeping locked size.
      await tester.pumpWidget(
        _motionApp(
          const Scaffold(
            body: Center(
              child: CompanionNamePlate(name: '小鲸', activity: CompanionActivity.thinking),
            ),
          ),
          textShimmer: true,
          textScramble: true,
        ),
      );
      final sizeAtStart = tester.getSize(find.byType(TextScramble));
      expect(_maskOver('在想'), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getSize(find.byType(TextScramble)), sizeAtStart);
      expect(_maskOver('在想'), findsNothing);

      // After scramble settles (260ms), hands off to TextShimmer which sweeps after 600ms lead.
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(TextShimmer), findsOneWidget);
      await _advance(tester, const Duration(milliseconds: 601));
      expect(_maskOver('在想'), findsOneWidget);

      // thinking -> speaking: stops shimmer and scrambles into speaking status.
      await tester.pumpWidget(
        _motionApp(
          const Scaffold(
            body: Center(
              child: CompanionNamePlate(name: '小鲸', activity: CompanionActivity.speaking),
            ),
          ),
          textShimmer: true,
          textScramble: true,
        ),
      );
      expect(_maskOver('在说话'), findsNothing);
      expect(find.byType(TextScramble), findsOneWidget);
      expect(find.descendant(of: find.byType(TextScramble), matching: find.byType(Opacity)), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('在说话'), findsOneWidget);
      expect(find.descendant(of: find.byType(TextScramble), matching: find.byType(Opacity)), findsNothing);

      // Reduced motion disables both scramble and shimmer cleanly.
      await tester.pumpWidget(
        _motionApp(
          const Scaffold(
            body: Center(
              child: CompanionNamePlate(name: '小鲸', activity: CompanionActivity.thinking),
            ),
          ),
          textShimmer: true,
          textScramble: true,
          disableAnimations: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byType(TextScramble), findsNothing);
      expect(_maskOver('在想'), findsNothing);
      expect(find.text('在想'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('CompanionSpeech keeps TypingIndicator alone without TextShimmer', (tester) async {
      await tester.pumpWidget(
        _motionApp(
          const Scaffold(
            body: Center(child: CompanionSpeech(speakerName: '小鲸', thinking: true)),
          ),
          textShimmer: true,
          textScramble: true,
        ),
      );
      await _advance(tester, const Duration(milliseconds: 700));
      expect(find.byType(TypingIndicator), findsOneWidget);
      expect(find.byType(TextShimmer), findsNothing);
      expect(find.descendant(of: find.byType(CompanionSpeech), matching: find.byType(ShaderMask)), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('ChatList jump-to-bottom spring rise & RollingCount badges', () {
    ChatHarness makeHarness({List<ChatItem>? items, List<ApprovalRequest> approvals = const []}) => ChatHarness(
      session: 's1',
      states: {
        's1': ChatState(
          loading: false,
          approvals: approvals,
          items: items ?? [for (var i = 10; i < 50; i++) user(i, '第 $i 条消息\n第二行内容')],
        ),
      },
    );

    double jumpTranslateY(WidgetTester tester) {
      final transforms = find.ancestor(of: find.byIcon(AppIcons.scrollToBottom), matching: find.byType(Transform));
      for (final element in transforms.evaluate()) {
        final dy = (element.widget as Transform).transform.getTranslation().y;
        if (dy != 0) return dy;
      }
      return 0;
    }

    testWidgets('fluid tier springs jump button 10dp -> 0 with popCurve; standard & reduced stay at 0; physics safe', (
      tester,
    ) async {
      usePhoneView(tester);
      final harness = makeHarness();

      // Fluid tier: starts hidden at +10dp offset, rises on popCurve past 0 and settles at 0.
      await tester.pumpWidget(
        _motionApp(
          const Scaffold(body: ChatList(sessionId: 's1', topInset: 24, bottomInset: 6)),
          fluid: true,
          overrides: harness.overrides,
        ),
      );
      await pumpFrames(tester);

      // ChatList must never use BouncingScrollPhysics (OverscrollForwarder invariant).
      final physics = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).physics;
      expect(physics, isNot(isA<BouncingScrollPhysics>()));
      expect(jumpTranslateY(tester), closeTo(10.0, 0.01));

      final pos = _scrollPosition(tester);
      pos.jumpTo(pos.maxScrollExtent - 240);
      await tester.pump();

      var minY = 10.0;
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        minY = math.min(minY, jumpTranslateY(tester));
      }
      // popCurve overshoots past 1.0 slightly, lifting dy slightly above 0 before settling.
      expect(minY, lessThan(0));
      await pumpFrames(tester, 8);
      expect(jumpTranslateY(tester), closeTo(0.0, 0.05));

      // Standard tier: never applies the 10dp vertical fluid offset.
      final stdHarness = makeHarness();
      await tester.pumpWidget(
        _motionApp(
          const Scaffold(body: ChatList(sessionId: 's1', topInset: 24, bottomInset: 6)),
          fluid: false,
          overrides: stdHarness.overrides,
        ),
      );
      await pumpFrames(tester);
      expect(jumpTranslateY(tester), 0.0);
    });

    testWidgets('tracks unread _newCount with RollingCount (caps at 99+), ignores prepends, resets on jump', (
      tester,
    ) async {
      usePhoneView(tester);
      final initial = [for (var i = 10; i < 50; i++) user(i, '第 $i 条消息\n第二行内容')];
      final harness = makeHarness(items: initial);

      await tester.pumpWidget(
        _motionApp(
          const Scaffold(body: ChatList(sessionId: 's1', topInset: 24, bottomInset: 6)),
          fluid: true,
          overrides: harness.overrides,
        ),
      );
      await pumpFrames(tester);

      // Scroll away from bottom.
      final pos = _scrollPosition(tester);
      pos.jumpTo(pos.maxScrollExtent - 260);
      await pumpFrames(tester, 6);

      final chat = harness.controllers['s1']!;
      expect(find.byType(RollingCount), findsNothing);

      // Prepending older history at the top must not add unread count.
      final withOlder = [user(1, '更早的历史 1'), user(2, '更早的历史 2'), ...initial];
      chat.emit(ChatState(loading: false, items: withOlder));
      await pumpFrames(tester, 4);
      expect(find.byType(RollingCount), findsNothing);

      // 1 new trailing reply -> badge shows '1'.
      final oneNew = [...withOlder, assistant(50, '新回复 1', rowKey: 'm50.1', streaming: true)];
      chat.emit(ChatState(loading: false, running: true, items: oneNew));
      await pumpFrames(tester, 6);
      expect(find.byType(RollingCount), findsOneWidget);
      expect(find.text('1'), findsOneWidget);

      // More tokens on the same streaming reply (same rowKey) must not increment count.
      final sameGrowing = [...withOlder, assistant(50, '新回复 1 继续输出', rowKey: 'm50.1', streaming: true)];
      chat.emit(ChatState(loading: false, running: true, items: sameGrowing));
      await pumpFrames(tester, 4);
      expect(find.text('1'), findsOneWidget);

      // Second new reply -> rolls 1 -> 2 in fluid tier.
      final twoNew = [...sameGrowing, assistant(51, '新回复 2')];
      chat.emit(ChatState(loading: false, running: true, items: twoNew));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      // Mid-roll: RollingCount renders stacked translating old/new digit.
      expect(find.text('1'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      await pumpFrames(tester, 8);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('1'), findsNothing);

      // Adding 100 more messages caps badge at '99+'.
      final burst = [...twoNew, for (var i = 52; i < 152; i++) assistant(i, '批量消息 $i')];
      chat.emit(ChatState(loading: false, items: burst));
      await pumpFrames(tester, 8);
      expect(find.text('99+'), findsOneWidget);

      // Tapping jump button returns to bottom and clears unread badge.
      await tester.tap(find.byIcon(AppIcons.scrollToBottom));
      await pumpFrames(tester, 8);
      expect(find.text('99+'), findsNothing);
      expect(find.byType(RollingCount), findsNothing);
    });

    testWidgets('standard tier renders unread count statically without digit roll and resets when scrolled to bottom', (
      tester,
    ) async {
      usePhoneView(tester);
      final initial = [for (var i = 10; i < 50; i++) user(i, '第 $i 条消息\n第二行内容')];
      final harness = makeHarness(items: initial);

      await tester.pumpWidget(
        _motionApp(
          const Scaffold(body: ChatList(sessionId: 's1', topInset: 24, bottomInset: 6)),
          fluid: false,
          overrides: harness.overrides,
        ),
      );
      await pumpFrames(tester);

      final pos = _scrollPosition(tester);
      pos.jumpTo(pos.maxScrollExtent - 260);
      await pumpFrames(tester, 6);

      final chat = harness.controllers['s1']!;
      final oneNew = [...initial, assistant(50, '标准档回复 1')];
      chat.emit(ChatState(loading: false, items: oneNew));
      await pumpFrames(tester, 4);
      expect(find.text('1'), findsOneWidget);

      final twoNew = [...oneNew, assistant(51, '标准档回复 2')];
      chat.emit(ChatState(loading: false, items: twoNew));
      await tester.pump();
      await tester.pump();
      // Standard tier updates immediately without mid-roll stacked digits.
      expect(find.text('2'), findsOneWidget);
      expect(find.text('1'), findsNothing);

      // Scrolling back to bottom manually clears unread count.
      pos.jumpTo(pos.maxScrollExtent);
      await pumpFrames(tester, 6);
      expect(find.text('2'), findsNothing);
      expect(find.byType(RollingCount), findsNothing);
    });

    testWidgets('waiting approval pill uses RollingCount without breaking text or semantics', (tester) async {
      usePhoneView(tester);
      final semantics = tester.ensureSemantics();
      try {
        final a1 = ApprovalRequest(
          eventId: 'ap-1',
          sessionId: 's1',
          toolName: 'bash',
          callId: 'c1',
          reason: 'run tests',
        );
        final a2 = ApprovalRequest(
          eventId: 'ap-2',
          sessionId: 's1',
          toolName: 'bash',
          callId: 'c2',
          reason: 'run build',
        );
        final initial = [for (var i = 10; i < 50; i++) user(i, '第 $i 条消息\n第二行内容')];
        final harness = makeHarness(items: initial, approvals: [a1]);

        await tester.pumpWidget(
          _motionApp(
            const Scaffold(body: ChatList(sessionId: 's1', topInset: 24, bottomInset: 6)),
            fluid: true,
            overrides: harness.overrides,
          ),
        );
        await pumpFrames(tester);

        final pos = _scrollPosition(tester);
        pos.jumpTo(pos.maxScrollExtent - 260);
        await pumpFrames(tester, 6);

        expect(find.byType(RollingCount), findsOneWidget);
        expect(find.text('1 项待确认'), findsOneWidget);
        expect(find.bySemanticsLabel('1 项待确认，回到底部'), findsOneWidget);

        // Increase waiting count 1 -> 2: rolls and settles cleanly to '2 项待确认'.
        harness.controllers['s1']!.emit(ChatState(loading: false, items: initial, approvals: [a1, a2]));
        await pumpFrames(tester, 8);
        expect(find.text('2 项待确认'), findsOneWidget);
        expect(find.bySemanticsLabel('2 项待确认，回到底部'), findsOneWidget);
      } finally {
        semantics.dispose();
      }
    });
  });
}
