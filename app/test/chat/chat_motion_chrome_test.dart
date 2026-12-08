import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/composer_quote.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/agents/header_agents.dart';
import 'package:dsh_app/ui/chat/chat_header.dart';
import 'package:dsh_app/ui/chat/chat_list.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/model_sheet.dart';
import 'package:dsh_app/ui/common/expandable_toolbar.dart';
import 'package:dsh_app/ui/common/progressive_blur.dart';
import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_app/ui/common/text_scramble.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';
import 'support/sample_chat.dart';

Widget _motionApp(
  Widget child, {
  bool fluid = false,
  bool progressiveBlur = false,
  bool textScramble = false,
  bool dynamicToolbar = false,
  bool disableAnimations = false,
  List<Override> overrides = const [],
}) {
  return testApp(
    Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: disableAnimations),
        child: AppMotionScope(
          fluid: fluid,
          progressiveBlur: progressiveBlur,
          textScramble: textScramble,
          dynamicToolbar: dynamicToolbar,
          child: child,
        ),
      ),
    ),
    overrides: overrides,
  );
}

ChatState _longConversation({bool running = false}) => ChatState(
  title: '渐进模糊动效验证',
  loading: false,
  running: running,
  model: testCatalog.defaultSelection,
  items: [
    for (var i = 0; i < 18; i++) ...[
      user(i * 2 + 1, '第 ${i + 1} 轮问题：两个约束别忘了，顶栏与底栏滑过时不要出现硬分界线。'),
      assistant(
        i * 2 + 2,
        '收到，第 ${i + 1} 轮回答已核对：\n\n'
        '```dart\n'
        'TopFade(height: top + barHeight + 14, feather: 28, progressiveBlur: true);\n'
        'BackdropVeil(solidHeight: _veilHeight, feather: feather);\n'
        '```',
      ),
    ],
  ],
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('TopFade progressive blur', () {
    testWidgets('scrolledUnder == 0 mounts zero TopFade or BackdropFilter; > 0 mounts progressive blur', (
      tester,
    ) async {
      usePhoneView(tester);
      final scrolled = ValueNotifier<double>(0);
      addTearDown(scrolled.dispose);
      final harness = ChatHarness(session: 's1');

      await tester.pumpWidget(
        _motionApp(
          Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ChatHeader(
                title: '测试标题',
                status: const HeaderStatus(StatusTone.ok, '本机'),
                scrolledUnder: scrolled,
              ),
            ),
          ),
          progressiveBlur: true,
          overrides: harness.overrides,
        ),
      );
      await tester.pump();

      expect(find.byType(TopFade), findsNothing);
      expect(find.byType(ProgressiveBlur), findsNothing);

      scrolled.value = 1.0;
      await tester.pump();

      final topFadeFinder = find.byType(TopFade);
      expect(topFadeFinder, findsOneWidget);
      final topFade = tester.widget<TopFade>(topFadeFinder);
      expect(topFade.feather, 56);
      final blurFinder = find.byKey(const ValueKey('chat-top-progressive-blur'));
      expect(blurFinder, findsOneWidget);
      expect(find.ancestor(of: blurFinder, matching: find.byType(Opacity)), findsNothing);
      expect(find.descendant(of: blurFinder, matching: find.byType(BackdropFilter)), findsNWidgets(7));
      // Top progressive blur outer edge must end cleanly at TopFade's exact bottom edge.
      expect(tester.getRect(blurFinder).bottom, closeTo(tester.getRect(topFadeFinder).bottom, 0.5));
    });

    testWidgets('degrades to zero BackdropFilter when progressiveBlur is off or reduced motion is on', (tester) async {
      usePhoneView(tester);
      final scrolled = ValueNotifier<double>(1.0);
      addTearDown(scrolled.dispose);
      final harness = ChatHarness(session: 's1');

      for (final (progressiveBlur, disableAnimations) in [(false, false), (true, true)]) {
        await tester.pumpWidget(
          _motionApp(
            Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: ChatHeader(
                  title: '测试标题',
                  status: const HeaderStatus(StatusTone.ok, '本机'),
                  scrolledUnder: scrolled,
                ),
              ),
            ),
            progressiveBlur: progressiveBlur,
            disableAnimations: disableAnimations,
            overrides: harness.overrides,
          ),
        );
        await tester.pump();

        final topFadeFinder = find.byType(TopFade);
        expect(topFadeFinder, findsOneWidget);
        expect(find.descendant(of: topFadeFinder, matching: find.byType(BackdropFilter)), findsNothing);
      }
    });
  });

  group('Bottom BackdropVeil progressive blur', () {
    testWidgets('empty chat mounts zero ProgressiveBlur; scrolling up activates bottom progressive blur', (
      tester,
    ) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final emptyHarness = ChatHarness();
      await tester.pumpWidget(_motionApp(const ChatScreen(), progressiveBlur: true, overrides: emptyHarness.overrides));
      await pumpFrames(tester);

      final emptyBottomVeil = find.byWidgetPredicate((w) => w is BackdropVeil && !w.fromTop);
      final emptyBottomBlur = find.byKey(const ValueKey('chat-bottom-progressive-blur'));
      expect(emptyBottomVeil, findsOneWidget);
      expect(tester.widget<BackdropVeil>(emptyBottomVeil).feather, 20);
      expect(emptyBottomBlur, findsNothing);
      expect(find.byType(ProgressiveBlur), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      final chatHarness = ChatHarness(session: 's1', states: {'s1': _longConversation()});
      await tester.pumpWidget(_motionApp(const ChatScreen(), progressiveBlur: true, overrides: chatHarness.overrides));
      await pumpFrames(tester, 10);

      // Pinned to bottom: header fade is active (scrolledUnder > 0), bottom blur has no overflow yet.
      final bottomVeil = find.byWidgetPredicate((w) => w is BackdropVeil && !w.fromTop);
      final bottomBlur = find.byKey(const ValueKey('chat-bottom-progressive-blur'));
      expect(bottomVeil, findsOneWidget);
      expect(tester.widget<BackdropVeil>(bottomVeil).feather, 20);
      expect(bottomBlur, findsNothing);

      // Scroll up so messages slide under the composer area (extentAfter > 0).
      await tester.drag(find.byType(ChatList), const Offset(0, 320));
      await pumpFrames(tester, 4);

      expect(tester.widget<BackdropVeil>(bottomVeil).feather, 44);
      expect(bottomBlur, findsOneWidget);
      expect(find.descendant(of: bottomBlur, matching: find.byType(BackdropFilter)), findsNWidgets(7));
      // Bottom progressive blur top edge must align 1:1 with BackdropVeil's outer feather edge.
      final veil = tester.widget<BackdropVeil>(bottomVeil);
      final veilBox = tester.getRect(bottomVeil);
      final veilOuterTop = veilBox.bottom - (veil.solidHeight.value + veil.feather);
      expect(tester.getRect(bottomBlur).top, closeTo(veilOuterTop, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('reduced motion disables bottom progressive blur filters even when scrolled', (tester) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final chatHarness = ChatHarness(session: 's1', states: {'s1': _longConversation()});
      await tester.pumpWidget(
        _motionApp(
          const ChatScreen(),
          progressiveBlur: true,
          disableAnimations: true,
          overrides: chatHarness.overrides,
        ),
      );
      await pumpFrames(tester, 8);
      await tester.drag(find.byType(ChatList), const Offset(0, 320));
      await pumpFrames(tester, 4);

      final bottomBlur = find.byKey(const ValueKey('chat-bottom-progressive-blur'));
      expect(bottomBlur, findsOneWidget);
      expect(find.descendant(of: bottomBlur, matching: find.byType(BackdropFilter)), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('TextScramble opt-in chrome', () {
    testWidgets('ChatHeader uses HeaderTitleText when off and zero-jitter TextScramble when on', (tester) async {
      usePhoneView(tester);
      final harness = ChatHarness(session: 's1');
      final title = ValueNotifier<String>('新对话');
      final status = ValueNotifier<HeaderStatus>(const HeaderStatus(StatusTone.busy, '正在连接'));
      addTearDown(() {
        title.dispose();
        status.dispose();
      });

      Widget buildHeader({required bool scramble}) => _motionApp(
        Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: ValueListenableBuilder<String>(
              valueListenable: title,
              builder: (_, currentTitle, _) => ValueListenableBuilder<HeaderStatus>(
                valueListenable: status,
                builder: (_, currentStatus, _) => ChatHeader(title: currentTitle, status: currentStatus),
              ),
            ),
          ),
        ),
        textScramble: scramble,
        overrides: harness.overrides,
      );

      await tester.pumpWidget(buildHeader(scramble: false));
      await tester.pump();
      expect(find.byType(HeaderTitleText), findsOneWidget);
      expect(find.byType(TextScramble), findsNothing);

      await tester.pumpWidget(buildHeader(scramble: true));
      await tester.pump();
      expect(find.byType(HeaderTitleText), findsNothing);
      expect(find.byType(TextScramble), findsNWidgets(2));

      title.value = '修复登录重复提交';
      status.value = const HeaderStatus(StatusTone.ok, '本机');
      await tester.pump();

      final titleBoxDuring = tester.getSize(find.byType(TextScramble).first);
      await tester.pump(const Duration(milliseconds: 70));
      expect(tester.getSize(find.byType(TextScramble).first), titleBoxDuring);

      await tester.pump(const Duration(milliseconds: 260));
      expect(find.text('修复登录重复提交'), findsOneWidget);
      expect(find.text('本机'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ComposerModelPill and ModelChip scramble without jitter or overflow on model switch', (tester) async {
      usePhoneView(tester);
      final harness = ChatHarness(session: 's1');
      final selection = ValueNotifier<ModelSelection>(testCatalog.defaultSelection!);
      addTearDown(selection.dispose);

      await tester.pumpWidget(
        _motionApp(
          Scaffold(
            body: ValueListenableBuilder<ModelSelection>(
              valueListenable: selection,
              builder: (_, sel, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ComposerModelPill(selection: sel, onSelected: (_) {}),
                  const SizedBox(height: 12),
                  ModelChip(selection: sel, onSelected: (_) {}),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: 110,
                    child: ModelChip(selection: sel, onSelected: (_) {}),
                  ),
                ],
              ),
            ),
          ),
          textScramble: true,
          overrides: harness.overrides,
        ),
      );
      await pumpFrames(tester);

      expect(find.descendant(of: find.byType(ComposerModelPill), matching: find.byType(TextScramble)), findsOneWidget);
      expect(find.descendant(of: find.byType(ModelChip), matching: find.byType(TextScramble)), findsWidgets);

      selection.value = const ModelSelection(
        provider: 'deepseek-official',
        model: 'deepseek-flash',
        reasoningEffort: 'low',
      );
      await tester.pump();
      final pillScramble = find.descendant(of: find.byType(ComposerModelPill), matching: find.byType(TextScramble));
      final lockedSize = tester.getSize(pillScramble);

      await tester.pump(const Duration(milliseconds: 70));
      expect(tester.getSize(pillScramble), lockedSize);

      await tester.pump(const Duration(milliseconds: 280));
      expect(find.text('V41 Flash 低'), findsOneWidget);
      expect(find.text('V41 Flash'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('Send-options ExpandableToolbar', () {
    Future<ChatHarness> pumpRunningChat(WidgetTester tester, {required bool dynamicToolbar}) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final harness = ChatHarness(
        session: 'A',
        states: {
          'A': const ChatState(loading: false, running: true),
          'B': const ChatState(loading: false, running: true),
        },
      );
      await tester.pumpWidget(
        _motionApp(const ChatScreen(), dynamicToolbar: dynamicToolbar, overrides: harness.overrides),
      );
      await pumpFrames(tester);
      await tester.enterText(find.byType(TextField), '先停一下');
      await pumpFrames(tester, 2);
      return harness;
    }

    testWidgets('dynamicToolbar on: expands inline toolbar above composer and sends chosen mode', (tester) async {
      final harness = await pumpRunningChat(tester, dynamicToolbar: true);

      await tester.longPress(find.byIcon(AppIcons.send));
      await pumpFrames(tester, 5);

      expect(find.byType(ExpandableToolbar), findsOneWidget);
      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsOneWidget);
      // No modal bottom sheet title bar.
      expect(find.text('发送方式'), findsNothing);
      expect(find.text('插话'), findsOneWidget);
      expect(find.text('中断并发送'), findsOneWidget);
      expect(find.text('排队'), findsOneWidget);

      final toolbarRect = tester.getRect(find.byKey(const ValueKey('send-mode-toolbar')));
      final composerRect = tester.getRect(find.byType(Composer));
      expect(toolbarRect.bottom, lessThanOrEqualTo(composerRect.top));

      await tester.tap(find.text('中断并发送'));
      await pumpFrames(tester, 5);

      expect(harness.controllers['A']!.sent, ['先停一下']);
      expect(harness.controllers['A']!.sentModes, [SendMode.interrupt]);
      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('dynamicToolbar on: dismisses on tap outside and on Escape without stopping turn', (tester) async {
      final harness = await pumpRunningChat(tester, dynamicToolbar: true);

      // Tap outside dismisses.
      await tester.longPress(find.byIcon(AppIcons.send));
      await pumpFrames(tester, 5);
      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsOneWidget);

      await tester.tapAt(const Offset(120, 140));
      await pumpFrames(tester, 5);
      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsNothing);

      // Escape key dismisses without stopping the running turn.
      await tester.longPress(find.byIcon(AppIcons.send));
      await pumpFrames(tester, 5);
      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await pumpFrames(tester, 5);
      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsNothing);
      expect(harness.controllers['A']!.cancels, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('dynamicToolbar on: stale quote or session switch never sends stale draft', (tester) async {
      final harness = await pumpRunningChat(tester, dynamicToolbar: true);
      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));

      await tester.longPress(find.byIcon(AppIcons.send));
      await pumpFrames(tester, 5);
      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsOneWidget);

      // Quote added after opening the toolbar: tapping Queue must not send.
      container.read(composerQuoteProvider.notifier).set('A', '新增引文');
      await tester.pump();
      await tester.tap(find.text('排队'));
      await pumpFrames(tester, 5);
      expect(harness.controllers['A']!.sent, isEmpty);
      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsNothing);

      // Session switch automatically closes the toolbar.
      await tester.longPress(find.byIcon(AppIcons.send));
      await pumpFrames(tester, 5);
      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsOneWidget);

      container.read(currentSessionProvider.notifier).select('B');
      await pumpFrames(tester, 5);
      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsNothing);
      expect(harness.controllers['B']!.sent, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('dynamicToolbar off: falls back to original showAppSheet', (tester) async {
      final harness = await pumpRunningChat(tester, dynamicToolbar: false);

      await tester.longPress(find.byIcon(AppIcons.send));
      await pumpFrames(tester, 4);

      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsNothing);
      expect(find.text('发送方式'), findsOneWidget);

      await tester.tap(find.text('排队'));
      await pumpFrames(tester, 4);
      expect(harness.controllers['A']!.sent, ['先停一下']);
      expect(harness.controllers['A']!.sentModes, [SendMode.queue]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('send-mode toolbar exposes screen-reader tap actions', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final harness = await pumpRunningChat(tester, dynamicToolbar: true);

        await tester.longPress(find.byIcon(AppIcons.send));
        await pumpFrames(tester, 4);

        final steerSemantics = find.semantics.byLabel('插话');
        expect(steerSemantics, findsOneWidget);
        final steerNode = tester.getSemantics(find.byKey(const ValueKey('send-mode-steer')));
        expect(steerNode.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        tester.semantics.tap(steerSemantics);
        await pumpFrames(tester, 4);

        expect(harness.controllers['A']!.sent, ['先停一下']);
        expect(harness.controllers['A']!.sentModes, [SendMode.steer]);
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('Escape while composer is focused closes send menu without arming double-Escape stop', (tester) async {
      final harness = await pumpRunningChat(tester, dynamicToolbar: true);
      await tester.tap(find.byType(TextField));
      await pumpFrames(tester, 2);

      await tester.longPress(find.byIcon(AppIcons.send));
      await pumpFrames(tester, 4);
      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsOneWidget);

      // First Escape closes the send menu and must be consumed before Composer's double-Escape stop.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await pumpFrames(tester, 3);
      expect(find.byKey(const ValueKey('send-mode-toolbar')), findsNothing);
      expect(harness.controllers['A']!.cancels, 0);

      // Second Escape within 250ms only arms the stop shortcut; it must NOT stop the running turn.
      await tester.pump(const Duration(milliseconds: 250));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await pumpFrames(tester, 2);
      expect(harness.controllers['A']!.cancels, 0);

      // A third Escape within 250ms of the second press now triggers the normal double-Escape stop.
      await tester.pump(const Duration(milliseconds: 250));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await pumpFrames(tester, 2);
      expect(harness.controllers['A']!.cancels, 1);
    });
  });

  testWidgets('light-theme progressive blur + expandable toolbar preview renders cleanly', (tester) async {
    await loadTestFonts();
    mockClipboard(tester);
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(820 * 2, 868 * 2);
    tester.view.padding = const FakeViewPadding(top: 0, bottom: 0);
    tester.view.viewPadding = const FakeViewPadding(top: 0, bottom: 0);
    addTearDown(tester.view.reset);

    final captureKey = GlobalKey();
    final leftHarness = ChatHarness(session: 's1', states: {'s1': _longConversation()});
    final rightHarness = ChatHarness(session: 's2', states: {'s2': _longConversation(running: true)});

    Widget phoneFrame(ChatHarness harness) => SizedBox(
      width: 390,
      height: 844,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            devicePixelRatio: 2,
            padding: EdgeInsets.only(top: 28, bottom: 16),
            viewPadding: EdgeInsets.only(top: 28, bottom: 16),
          ),
          child: _motionApp(
            const ChatScreen(),
            fluid: true,
            progressiveBlur: true,
            dynamicToolbar: true,
            overrides: harness.overrides,
          ),
        ),
      ),
    );

    await tester.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: ColoredBox(
            color: const Color(0xFFE8EEF5),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 16,
                children: [phoneFrame(leftHarness), phoneFrame(rightHarness)],
              ),
            ),
          ),
        ),
      ),
    );
    await pumpFrames(tester, 10);

    // Scroll both panes up so Chinese text ("两个约束别忘了…") passes directly
    // through the top progressive blur zone and a code block passes through the
    // bottom progressive blur zone above the composer.
    final lists = find.byType(ChatList);
    await tester.drag(lists.at(0), const Offset(0, 272));
    await tester.drag(lists.at(1), const Offset(0, 220));
    await pumpFrames(tester, 4);

    // Expand the inline send-options ExpandableToolbar on the right phone frame.
    final rightField = find.byType(TextField).at(1);
    await tester.enterText(rightField, '先停一下，把渐进模糊边界一起核对');
    await pumpFrames(tester, 3);
    await tester.longPress(find.byIcon(AppIcons.send).last);
    await pumpFrames(tester, 6);

    expect(find.byKey(const ValueKey('send-mode-toolbar')), findsOneWidget);
    expect(find.byType(ProgressiveBlur), findsNWidgets(4));
    expect(tester.takeException(), isNull);

    final outPath = Platform.environment['DSH_CHROME_PREVIEW_OUT'];
    if (outPath != null && outPath.isNotEmpty) {
      await tester.runAsync(() async {
        final image = await captureImage(tester.element(find.byKey(captureKey)));
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(outPath);
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }
  });
}
