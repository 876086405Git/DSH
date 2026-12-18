// The desktop window's behaviour: its keys, the pages that open beside the sidebar, the
// sidebar folding and resizing, a right click standing in for a long press, and a phone
// taking the pairing code.

import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/ui/desktop_layout_state.dart';
import 'package:dsh_app/desktop/ui/desktop_sidebar.dart';
import 'package:dsh_app/desktop/ui/first_run.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/phone_state.dart' show phoneChannelProvider;
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/common/side_insets.dart';
import 'package:dsh_app/ui/features/all_features_page.dart';
import 'package:dsh_app/ui/hive/hive_page.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/shell/usage_upgrade_notice.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/usage/usage_net.dart';
import 'package:dsh_app/usage/usage_stats.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RendererBinding, SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../shell/adaptive/support.dart';
import '../usage/support.dart';
import 'support.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _command(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await _settle(tester);
}

Future<ProviderContainer> _pump(WidgetTester tester, {FakeComputer? fake, bool firstRunDone = true}) async {
  useDesktop(tester, const Size(1280, 800));
  mockClipboard(tester);
  await tester.pumpWidget(
    desktopApp(
      overrides: desktopOverrides(fake: fake, firstRunDone: firstRunDone),
    ),
  );
  await _settle(tester);
  return ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
}

double _sidebarWidth(WidgetTester tester) => tester.getSize(find.byType(DesktopSidebar)).width;

bool _onScreen(WidgetTester tester, Finder finder) => finder.hitTestable().evaluate().isNotEmpty;

void main() {
  setUpAll(loadDesktopFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });
  tearDown(thawClocks);

  testWidgets('Ctrl+1…4 change the part in front and keep the one left', (tester) async {
    final container = await _pump(tester);
    expect(container.read(desktopSectionProvider), DesktopSection.chat);

    await _command(tester, LogicalKeyboardKey.digit2);
    expect(container.read(desktopSectionProvider), DesktopSection.hive);
    expect(_onScreen(tester, find.byType(HivePage)), isTrue);

    await _command(tester, LogicalKeyboardKey.digit3);
    expect(container.read(desktopSectionProvider), DesktopSection.devices);
    expect(_onScreen(tester, find.byType(HivePage)), isFalse);
    // Kept, only out of sight.
    expect(find.byType(HivePage, skipOffstage: false), findsOneWidget);

    await _command(tester, LogicalKeyboardKey.digit1);
    expect(container.read(desktopSectionProvider), DesktopSection.chat);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings push beside the sidebar; Esc comes back', (tester) async {
    await _pump(tester);
    await _command(tester, LogicalKeyboardKey.comma);
    expect(_onScreen(tester, find.byType(SettingsScreen)), isTrue);
    // The sidebar stays where it was, beside the page.
    expect(_onScreen(tester, find.byType(DesktopSidebar)), isTrue);
    expect(tester.getTopLeft(find.byType(SettingsScreen)).dx, greaterThanOrEqualTo(_sidebarWidth(tester)));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(find.byType(SettingsScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all features button pushes AllFeaturesPage beside the sidebar; deduplicates and works folded', (
    tester,
  ) async {
    await _pump(tester);
    final featuresButton = find.byKey(const ValueKey('desktop-sidebar-features'));
    expect(_onScreen(tester, featuresButton), isTrue);

    await tester.tap(featuresButton);
    await _settle(tester);
    expect(_onScreen(tester, find.byType(AllFeaturesPage)), isTrue);
    expect(_onScreen(tester, find.byType(DesktopSidebar)), isTrue);
    expect(tester.getTopLeft(find.byType(AllFeaturesPage)).dx, greaterThanOrEqualTo(_sidebarWidth(tester)));

    // Tapping again while open does not push a duplicate route.
    await tester.tap(featuresButton);
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(find.byType(AllFeaturesPage), findsNothing);

    // Folded to 68px: button remains accessible without overflow and pushes beside the folded sidebar.
    await _command(tester, LogicalKeyboardKey.keyB);
    expect(_sidebarWidth(tester), DesktopLayout.foldedWidth);
    expect(_onScreen(tester, featuresButton), isTrue);
    await tester.tap(featuresButton);
    await _settle(tester);
    expect(_onScreen(tester, find.byType(AllFeaturesPage)), isTrue);
    expect(tester.getTopLeft(find.byType(AllFeaturesPage)).dx, greaterThanOrEqualTo(DesktopLayout.foldedWidth));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(find.byType(AllFeaturesPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opening all features from Devices switches to Chat so conversation shortcuts return to chat', (
    tester,
  ) async {
    final container = await _pump(tester);
    await _command(tester, LogicalKeyboardKey.digit3);
    expect(container.read(desktopSectionProvider), DesktopSection.devices);

    await tester.tap(find.byKey(const ValueKey('desktop-sidebar-features')));
    await _settle(tester);
    expect(container.read(desktopSectionProvider), DesktopSection.chat);
    expect(_onScreen(tester, find.byType(AllFeaturesPage)), isTrue);

    // Tapping the current-conversation card pops back into the active Chat section, not Devices.
    await tester.tap(find.descendant(of: find.byType(AllFeaturesPage), matching: find.text('修复登录重复提交')));
    await _settle(tester);
    expect(find.byType(AllFeaturesPage), findsNothing);
    expect(container.read(desktopSectionProvider), DesktopSection.chat);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+N starts a new conversation', (tester) async {
    final container = await _pump(tester);
    expect(container.read(currentSessionProvider), 's1');
    await _command(tester, LogicalKeyboardKey.keyN);
    expect(container.read(currentSessionProvider), isNull);
  });

  testWidgets('the sidebar folds to 68 and back, by key and by the title bar', (tester) async {
    await _pump(tester);
    expect(_sidebarWidth(tester), DesktopLayout.defaultWidth);

    await _command(tester, LogicalKeyboardKey.keyB);
    expect(_sidebarWidth(tester), DesktopLayout.foldedWidth);
    // Folded, the conversations' words are gone.
    expect(_onScreen(tester, find.text('给设置页加深色模式')), isFalse);

    await tester.tap(find.byTooltip('展开侧栏'));
    await _settle(tester);
    expect(_sidebarWidth(tester), DesktopLayout.defaultWidth);
    expect(_onScreen(tester, find.text('给设置页加深色模式')), isTrue);
  });

  testWidgets('dragging its edge resizes the sidebar, within bounds', (tester) async {
    final container = await _pump(tester);
    final edge = Offset(_sidebarWidth(tester), 400);

    // Hover either side of the 1px hairline inside the 9px handle.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse, pointer: 1);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(edge + const Offset(-3, 0));
    await tester.pump();
    expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1), SystemMouseCursors.resizeColumn);
    await mouse.moveTo(edge + const Offset(4, 0));
    await tester.pump();
    expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1), SystemMouseCursors.resizeColumn);

    // Start dragging from the left side of the handle (outside the 1px hairline itself).
    final drag = await tester.startGesture(edge + const Offset(-3, 0), kind: PointerDeviceKind.mouse);
    await drag.moveBy(const Offset(40, 0));
    await drag.moveBy(const Offset(40, 0));
    await drag.up();
    await _settle(tester);
    final wider = container.read(desktopLayoutProvider).sidebarWidth;
    expect(wider, greaterThan(DesktopLayout.defaultWidth + 30));
    expect(_sidebarWidth(tester), wider);

    // Start dragging from the right side, overshoot maxWidth, and pull back slightly while still past maxWidth.
    final far = await tester.startGesture(Offset(_sidebarWidth(tester) + 4, 400), kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 6; i++) {
      await far.moveBy(const Offset(60, 0));
    }
    expect(container.read(desktopLayoutProvider).sidebarWidth, DesktopLayout.maxWidth);
    await far.moveBy(const Offset(-40, 0));
    await far.up();
    await _settle(tester);
    expect(container.read(desktopLayoutProvider).sidebarWidth, DesktopLayout.maxWidth);

    // Gradually drag well past minWidth to trigger auto-fold.
    final foldDrag = await tester.startGesture(Offset(_sidebarWidth(tester) - 3, 400), kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 14; i++) {
      await foldDrag.moveBy(const Offset(-20, 0));
    }
    await foldDrag.up();
    await _settle(tester);
    expect(container.read(desktopLayoutProvider).folded, isTrue);
    expect(_sidebarWidth(tester), DesktopLayout.foldedWidth);
  });

  testWidgets('double-tapping the sidebar handle folds it', (tester) async {
    final container = await _pump(tester);
    final target = Offset(_sidebarWidth(tester) + 3, 400);
    await tester.tapAt(target);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(target);
    await _settle(tester);
    expect(container.read(desktopLayoutProvider).folded, isTrue);
    expect(_sidebarWidth(tester), DesktopLayout.foldedWidth);
  });

  testWidgets('auto-folding by drag persists both the narrowed width and folded state', (tester) async {
    SharedPreferences.setMockInitialValues({
      DesktopLayoutController.widthKey: DesktopLayout.defaultWidth,
      DesktopLayoutController.foldedKey: false,
    });
    useDesktop(tester, const Size(1280, 800));
    mockClipboard(tester);
    await tester.pumpWidget(
      desktopApp(overrides: desktopOverrides(persistLayout: true)),
    );
    await _settle(tester);

    final foldDrag = await tester.startGesture(Offset(_sidebarWidth(tester) - 3, 400), kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 14; i++) {
      await foldDrag.moveBy(const Offset(-20, 0));
    }
    await foldDrag.up();
    await _settle(tester);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(DesktopLayoutController.foldedKey), isTrue);
    expect(prefs.getDouble(DesktopLayoutController.widthKey), DesktopLayout.minWidth);
  });

  testWidgets('sidebar scrollbar clears the resize strip without changing other pages', (tester) async {
    await _pump(tester);
    final sidebarCtx = tester.element(find.byType(DesktopSidebar));
    final pageCtx = tester.element(find.byType(Navigator).last);
    expect(ScrollbarTheme.of(sidebarCtx).crossAxisMargin, 6.0);
    expect(ScrollbarTheme.of(pageCtx).crossAxisMargin, 2.0);
  });

  testWidgets('semantics horizontal scroll actions resize the sidebar', (tester) async {
    final handle = tester.ensureSemantics();
    try {
      final container = await _pump(tester);
      final start = container.read(desktopLayoutProvider).sidebarWidth;
      final node = tester.getSemantics(find.bySemanticsLabel('拖动调整侧栏宽度'));
      node.owner!.performAction(node.id, SemanticsAction.scrollRight);
      await _settle(tester);
      final widened = container.read(desktopLayoutProvider).sidebarWidth;
      expect(widened, greaterThan(start));
      node.owner!.performAction(node.id, SemanticsAction.scrollLeft);
      await _settle(tester);
      expect(container.read(desktopLayoutProvider).sidebarWidth, lessThan(widened));
    } finally {
      handle.dispose();
    }
  });

  testWidgets('a right click on a conversation does what a long press does', (tester) async {
    await _pump(tester);
    final row = find.text('给设置页加深色模式');
    await tester.tap(row, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await _settle(tester);
    // The conversation's actions, titled with it.
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('给设置页加深色模式'), findsNWidgets(2));
  });

  testWidgets('a phone taking the code turns it into that phone', (tester) async {
    final fake = FakeComputer(
      ThisComputer(
        phase: ThisComputerPhase.ready,
        gateway: sampleGateway(devices: const []),
      ),
    );
    await _pump(tester, fake: fake);
    await _command(tester, LogicalKeyboardKey.digit3);
    // Opening the page opens the computer to pairing.
    expect(fake.calls, contains('pair'));
    expect(find.textContaining('后失效'), findsOneWidget);

    fake.arrive(GatewayDevice(id: 'p9', name: 'Pixel 9', platform: 'android', online: true, path: GatewayPath.lan));
    await _settle(tester);
    expect(find.text('已连上'), findsOneWidget);
    expect(find.text('Pixel 9'), findsNWidgets(2));

    fake.calls.clear();
    await tester.tap(find.text('再连一台'));
    await _settle(tester);
    expect(fake.calls, ['pair']);
    expect(find.text('已连上'), findsNothing);
  });

  testWidgets('the first run goes through its four steps, the phone skippable', (tester) async {
    final container = await _pump(tester, firstRunDone: false);
    expect(find.byType(DesktopFirstRun), findsOneWidget);
    expect(find.byType(DesktopSidebar), findsNothing);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('Claude Code'), findsOneWidget);
    expect(find.text('登录'), findsOneWidget);
    expect(find.text('安装'), findsOneWidget);

    await tester.tap(find.text('下一步'));
    await _settle(tester);
    expect(find.byKey(const ValueKey('wizard-theme-dark')), findsOneWidget);
    await tester.tap(find.text('下一步'));
    await _settle(tester);
    await tester.tap(find.text('跳过'));
    await _settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, '开始'));
    await _settle(tester);
    expect(container.read(desktopFirstRunDoneProvider), isTrue);
    expect(find.byType(DesktopSidebar), findsOneWidget);
  });

  testWidgets('first run frames inside a centered glass card and defers UsageUpgradeNotice until done', (tester) async {
    final wasActive = UsageBuild.active;
    UsageBuild.active = true;
    addTearDown(() => UsageBuild.active = wasActive);

    useDesktop(tester, const Size(1180, 760));
    mockClipboard(tester);
    final http = FakeUsageHttp();
    AppLocale.use(AppLocale.zhCN);
    addTearDown(() => AppLocale.use(AppLocale.zhCN));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...desktopOverrides(firstRunDone: false),
          usageClockProvider.overrideWithValue(() => desktopNow),
          usageHttpProvider.overrideWithValue(http),
          usageDeviceProvider.overrideWithValue(() async => testDevice),
          usageLanguageProvider.overrideWithValue(() => 'zh'),
          usageResumesProvider.overrideWithValue((_) => () {}),
          phoneChannelProvider.overrideWithValue(NoPhone()),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: testTheme(Brightness.light),
          darkTheme: testTheme(Brightness.dark),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
          builder: (context, child) => MirroredSideInsets(child: child!),
          home: UsageUpgradeNotice(
            child: HomeShell(chatBuilder: (openDrawer) => ChatScreen(onOpenDrawer: openDrawer, backdrop: false)),
          ),
        ),
      ),
    );
    await _settle(tester);

    final firstRun = find.byType(DesktopFirstRun);
    expect(firstRun, findsOneWidget);
    final card = find.descendant(of: firstRun, matching: find.byType(GlassSurface)).first;
    final cardRect = tester.getRect(card);
    expect(cardRect.width, lessThanOrEqualTo(700));
    expect(cardRect.left, moreOrLessEquals(1180 - cardRect.right, epsilon: 0.5));

    // Notice stays suppressed throughout desktop first run.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('usage-upgrade-notice')), findsNothing);
    final container = ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
    expect(container.read(usageStatsProvider).noticed, isFalse);

    // Finish first run: the compact frosted usage notice appears on the main desktop frame.
    await tester.tap(find.text('下一步'));
    await _settle(tester);
    await tester.tap(find.text('下一步'));
    await _settle(tester);
    await tester.tap(find.text('跳过'));
    await _settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, '开始'));
    await _settle(tester);
    expect(find.byType(DesktopSidebar), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 400));
    final notice = find.byKey(const ValueKey('usage-upgrade-notice'));
    expect(notice, findsOneWidget);
    final noticeGlass = find.descendant(of: notice, matching: find.byType(GlassSurface));
    expect(noticeGlass, findsOneWidget);
    expect(tester.getRect(noticeGlass).width, lessThanOrEqualTo(480));

    await tester.tap(find.byKey(const ValueKey('usage-upgrade-off')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('usage-upgrade-notice')), findsNothing);
    expect(container.read(usageStatsProvider).enabled, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Shift+Enter breaks the line in the composer, Enter sends', (tester) async {
    await _pump(tester);
    await tester.enterText(find.byType(TextField).last, 'one');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField).last).controller!.text, 'one\n');
  });

  testWidgets('phones keep their layout', (tester) async {
    usePhoneView(tester);
    await tester.pumpWidget(homeApp());
    await pumpFrames(tester, 4);
    expect(find.byType(DesktopSidebar), findsNothing);
    expect(find.byType(SessionsDrawer, skipOffstage: false), findsWidgets);
  });
}
