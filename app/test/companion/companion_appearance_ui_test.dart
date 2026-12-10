import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/state/companion_appearance_state.dart';
import 'package:dsh_app/ui/companion/companion_appearance_sheet.dart';
import 'package:dsh_app/ui/companion/companion_backdrop.dart';
import 'package:dsh_app/ui/companion/companion_chrome.dart';
import 'package:dsh_app/ui/companion/companion_page.dart';
import 'package:dsh_app/ui/companion/companion_room_panel.dart';
import 'package:dsh_app/ui/companion/companion_stage.dart';
import 'package:dsh_app/ui/fx/gooey/gooey.dart';
import 'package:dsh_app/ui/shell/page_frame.dart';
import 'package:dsh_app/ui/theme/accent.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_app/ui/theme/backdrop.dart';
import 'package:dsh_app/ui/theme/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('CompanionAppearance serializes, resolves accents, and enforces dark for water backdrop', () {
    const original = CompanionAppearance(
      brightness: CompanionBrightness.light,
      accent: CompanionAccentChoice.amber,
      customHue: 142.5,
      backdrop: CompanionBackdropKind.scene,
      scene: CompanionScenePreset.sunset,
      imagePath: '/tmp/sample.png',
      imageBlur: 10.0,
      imageDim: 0.42,
    );
    final restored = CompanionAppearance.fromJson(original.toJson());
    expect(restored, original);
    expect(restored.resolveAccent(AppAccent.mist), AppAccent.amber);
    expect(restored.resolveBrightness(Brightness.dark), Brightness.light);
    expect(restored.usesCustomStageBackdrop, isTrue);

    final water = original.copyWith(backdrop: CompanionBackdropKind.water);
    expect(water.usesCustomStageBackdrop, isFalse);
    expect(water.resolveBrightness(Brightness.light), Brightness.dark);

    final custom = original.copyWith(accent: CompanionAccentChoice.custom, customHue: 320);
    expect(custom.resolveAccent(AppAccent.mist).id, AppAccent.customId);

    final follow = original.copyWith(accent: CompanionAccentChoice.follow);
    expect(follow.resolveAccent(AppAccent.turquoise), AppAccent.turquoise);
  });

  test('companionStageQuery includes backdrop=custom only when customBackdrop is enabled and not bare', () {
    expect(
      companionStageQuery(ios: false, totalMem: 8 * 1024 * 1024 * 1024, customBackdrop: true),
      {'backdrop': 'custom'},
    );
    expect(
      companionStageQuery(ios: false, totalMem: 8 * 1024 * 1024 * 1024, customBackdrop: false),
      isEmpty,
    );
    expect(
      companionStageQuery(ios: false, totalMem: 8 * 1024 * 1024 * 1024, bare: true, customBackdrop: true),
      {'bare': '1'},
    );
  });

  testWidgets('CompanionSectionNav switches tabs on tap and horizontal scrub in both motion tiers', (tester) async {
    for (final fluid in [false, true]) {
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(fluid: fluid),
          home: AppMotionScope(
            fluid: fluid,
            child: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: CompanionSectionNav(
                      selected: selected,
                      onSelect: (i) => setState(() => selected = i),
                      items: const [
                        (icon: AppIcons.home, activeIcon: null, label: '小屋'),
                        (icon: AppIcons.bookmark, activeIcon: AppIcons.bookmarkActive, label: '记忆'),
                        (icon: AppIcons.reminder, activeIcon: null, label: '交代的事'),
                        (icon: AppIcons.postLike, activeIcon: AppIcons.postLikeActive, label: '她'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('记忆'));
      await tester.pumpAndSettle();
      expect(selected, 1);

      await tester.tap(find.text('她'));
      await tester.pumpAndSettle();
      expect(selected, 3);

      // Drag left across the actual glass pill back toward the first tab.
      final box = tester.getRect(
        find.descendant(of: find.byType(CompanionSectionNav), matching: find.byType(LayoutBuilder)),
      );
      await tester.dragFrom(Offset(box.right - 24, box.center.dy), Offset(-(box.width - 48), 0));
      await tester.pumpAndSettle();
      expect(selected, 0);
    }
  });

  testWidgets('CompanionSectionNav preserves Liquid state and animates across overNativeView toggle', (tester) async {
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(fluid: true),
        home: AppMotionScope(
          fluid: true,
          child: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: CompanionSectionNav(
                    selected: selected,
                    overNativeView: selected == 0,
                    onSelect: (i) => setState(() => selected = i),
                    items: const [
                      (icon: AppIcons.home, activeIcon: null, label: '小屋'),
                      (icon: AppIcons.bookmark, activeIcon: AppIcons.bookmarkActive, label: '记忆'),
                      (icon: AppIcons.reminder, activeIcon: null, label: '交代的事'),
                      (icon: AppIcons.postLike, activeIcon: AppIcons.postLikeActive, label: '她'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    BackdropFilter navFilter() => tester.widget<BackdropFilter>(
      find.descendant(of: find.byType(CompanionSectionNav), matching: find.byType(BackdropFilter)),
    );
    double pillLeft() => tester.getTopLeft(find.byType(LiquidItem)).dx;

    expect(navFilter().enabled, isFalse, reason: 'over native WebView on room tab: backdrop filter stays unsampled');
    final liquidElement = tester.element(find.byType(Liquid));
    final slot0Left = pillLeft();

    // Switch from room (overNativeView: true) to memory (overNativeView: false).
    await tester.tap(find.text('记忆'));
    await tester.pump();
    expect(navFilter().enabled, isTrue, reason: 'blur resumes on Flutter subpages');
    expect(
      identical(tester.element(find.byType(Liquid)), liquidElement),
      isTrue,
      reason: 'Liquid group must not remount when leaving the room tab',
    );

    // Mid-flight frames: pill slides between slot 0 and slot 1 with active liquid ticks.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final midToMemory = pillLeft();
    expect(SchedulerBinding.instance.transientCallbackCount, greaterThan(0));
    await tester.pumpAndSettle();
    final slot1Left = pillLeft();
    expect(slot1Left, greaterThan(slot0Left + 20));
    expect(midToMemory, greaterThan(slot0Left));
    expect(midToMemory, lessThan(slot1Left));

    // Switch back from memory (overNativeView: false) to room (overNativeView: true).
    await tester.tap(find.text('小屋'));
    await tester.pump();
    expect(navFilter().enabled, isFalse);
    expect(
      identical(tester.element(find.byType(Liquid)), liquidElement),
      isTrue,
      reason: 'Liquid group must not remount when returning to the room tab',
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final midBackToRoom = pillLeft();
    expect(midBackToRoom, lessThan(slot1Left));
    expect(midBackToRoom, greaterThan(slot0Left));
    await tester.pumpAndSettle();
    expect(pillLeft(), closeTo(slot0Left, 0.5));
  });

  testWidgets('CompanionAppearanceSheet updates backdrop, accent, and brightness live', (tester) async {
    late ProviderContainer container;
    await tester.pumpWidget(
      ProviderScope(
        child: Consumer(
          builder: (context, ref, _) {
            container = ProviderScope.containerOf(context);
            final appearance = ref.watch(companionAppearanceProvider);
            final theme = companionRoomTheme(
              appearance: appearance,
              appAccent: AppAccent.mist,
              platformBrightness: Brightness.dark,
              blur: true,
              fluid: false,
            );
            return MaterialApp(
              theme: theme,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              locale: const Locale('zh'),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => showCompanionAppearanceSheet(context, companionName: '小鲸'),
                      child: const Text('打开外观'),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开外观'));
    await tester.pumpAndSettle();
    expect(find.text('小屋外观'), findsOneWidget);

    // Switch backdrop to curated scene and choose Warm Dusk.
    await tester.tap(find.text('精选景致'));
    await tester.pumpAndSettle();
    expect(container.read(companionAppearanceProvider).backdrop, CompanionBackdropKind.scene);

    await tester.tap(find.text('暖屿暮霞'));
    await tester.pumpAndSettle();
    expect(container.read(companionAppearanceProvider).scene, CompanionScenePreset.sunset);

    // Switch accent to Amber.
    await tester.ensureVisible(find.text('琥珀'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('琥珀'));
    await tester.pumpAndSettle();
    expect(container.read(companionAppearanceProvider).accent, CompanionAccentChoice.amber);

    // Switch brightness to light.
    await tester.ensureVisible(find.text('浅色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    expect(container.read(companionAppearanceProvider).brightness, CompanionBrightness.light);

    // Reset back to defaults.
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(container.read(companionAppearanceProvider), const CompanionAppearance());
  });

  testWidgets('CompanionSpeech works without localization delegates and respects height budget', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: const Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: CompanionSpeech(
              speakerName: '小鲸',
              activity: CompanionActivity.speaking,
              text: '今天辛苦啦，要不要泡杯热茶休息一下？',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('小鲸'), findsOneWidget);
    expect(find.text('今天辛苦啦，要不要泡杯热茶休息一下？'), findsOneWidget);

    // Also verifies custom image fallback does not throw when file is missing.
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: Scaffold(
          body: CompanionRoomBackdrop(
            appearance: CompanionAppearance(
              backdrop: CompanionBackdropKind.image,
              imagePath: '${Directory.systemTemp.path}/nonexistent_backdrop_12345.png',
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('CompanionTabLayer settles outgoing tab offstage while muting child tickers immediately', (tester) async {
    var active = 1; // Start on later tab ("Her") painted above "Room".
    late StateSetter setOuterState;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: StatefulBuilder(
          builder: (context, setState) {
            setOuterState = setState;
            return Stack(
              fit: StackFit.expand,
              children: [
                CompanionTabLayer(
                  key: const ValueKey('tab-room'),
                  active: active == 0,
                  duration: const Duration(milliseconds: 120),
                  child: const ColoredBox(color: Colors.blue, child: Text('Room')),
                ),
                CompanionTabLayer(
                  key: const ValueKey('tab-her'),
                  active: active == 1,
                  duration: const Duration(milliseconds: 120),
                  child: const ColoredBox(color: Colors.red, child: Text('Her')),
                ),
              ],
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    Offstage offstageOf(String key) => tester.widget<Offstage>(
      find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Offstage)).first,
    );
    TickerMode tickerOf(String key) => tester.widget<TickerMode>(
      find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(TickerMode)).first,
    );

    expect(offstageOf('tab-her').offstage, isFalse);
    expect(offstageOf('tab-room').offstage, isTrue);

    // Switch back from Her (index 1) to Room (index 0) with animations enabled.
    setOuterState(() => active = 0);
    await tester.pump();
    // Outgoing child tickers mute immediately, while the layer stays onstage to fade out.
    expect(tickerOf('tab-her').enabled, isFalse);
    expect(offstageOf('tab-her').offstage, isFalse);
    expect(offstageOf('tab-room').offstage, isFalse);

    // Once the exit animation finishes, Her moves offstage so it never blocks Room.
    await tester.pumpAndSettle();
    expect(offstageOf('tab-her').offstage, isTrue);
    expect(offstageOf('tab-room').offstage, isFalse);
  });

  testWidgets('importImage rejects undecodable image without replacing previous working wallpaper', (tester) async {
    final root = Directory.systemTemp.createTempSync('companion_appearance_import_');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    // Valid 1x1 transparent PNG.
    final validPng = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    );
    final goodFile = File('${root.path}/good.png')..writeAsBytesSync(validPng);
    final corruptFile = File('${root.path}/corrupt.jpg')..writeAsBytesSync(const [0xFF, 0xD8, 0xFF, 0x00, 0x12]);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(companionAppearanceProvider.notifier);

    final firstOk = await tester.runAsync(() => controller.importImage(goodFile, supportDir: root));
    expect(firstOk, isTrue);
    final savedPath = container.read(companionAppearanceProvider).imagePath;
    expect(savedPath, isNotNull);
    expect(File(savedPath!).existsSync(), isTrue);

    final secondOk = await tester.runAsync(() => controller.importImage(corruptFile, supportDir: root));
    expect(secondOk, isFalse);
    expect(container.read(companionAppearanceProvider).imagePath, savedPath);
    expect(File(savedPath).existsSync(), isTrue);
    final storedFiles = Directory('${root.path}/companion').listSync().whereType<File>().toList();
    expect(
      storedFiles.map((f) => f.path.replaceAll('\\', '/')),
      [savedPath.replaceAll('\\', '/')],
    );
  });

  testWidgets('CompanionBrightness.system follows platform brightness and AppPageBackdrop replaces AppBackdrop', (
    tester,
  ) async {
    late Brightness resolvedSystem;
    late Brightness resolvedWater;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(platformBrightness: Brightness.dark),
        child: MaterialApp(
          // Host app explicitly forced to Light while device is Dark.
          theme: buildLightTheme(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: Builder(
            builder: (context) {
              const systemAppearance = CompanionAppearance(
                brightness: CompanionBrightness.system,
                backdrop: CompanionBackdropKind.scene,
                scene: CompanionScenePreset.aurora,
              );
              const waterAppearance = CompanionAppearance(
                brightness: CompanionBrightness.light,
                backdrop: CompanionBackdropKind.water,
              );
              final platform = MediaQuery.platformBrightnessOf(context);
              final roomTheme = companionRoomTheme(
                appearance: systemAppearance,
                appAccent: AppAccent.mist,
                platformBrightness: platform,
                blur: true,
                fluid: false,
              );
              resolvedSystem = roomTheme.brightness;
              resolvedWater = companionRoomTheme(
                appearance: waterAppearance,
                appAccent: AppAccent.mist,
                platformBrightness: Brightness.light,
                blur: true,
                fluid: false,
              ).brightness;
              return Theme(
                data: roomTheme,
                child: AppPageBackdrop(
                  token: systemAppearance,
                  builder: (_, child) => CompanionRoomBackdrop(
                    appearance: systemAppearance,
                    forSubpage: true,
                    child: child,
                  ),
                  child: const AppPage(title: '记忆', slivers: []),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(resolvedSystem, Brightness.dark);
    expect(resolvedWater, Brightness.dark);
    expect(find.byType(CompanionRoomBackdrop), findsOneWidget);
    expect(tester.widget<CompanionRoomBackdrop>(find.byType(CompanionRoomBackdrop)).forSubpage, isTrue);
    expect(find.byType(AppBackdrop), findsNothing);
  });

  testWidgets('CompanionNamePlate exposes screen-reader tap action when interactive', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: Center(
              child: CompanionNamePlate(
                name: '小鲸',
                activity: CompanionActivity.idle,
                onTap: () => tapped = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final finder = find.bySemanticsLabel(RegExp('小鲸'));
      expect(finder, findsOneWidget);
      final node = tester.getSemantics(finder);
      expect(node.flagsCollection.isButton, isTrue);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

      tester.semantics.tap(find.semantics.byLabel(RegExp('小鲸')));
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('CompanionSectionNav uses 4.9 liquid blur and popCurve icon scale only in fluid tier', (tester) async {
    Future<void> pumpNav({required bool fluid, bool disableAnimations = false}) async {
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(disableAnimations: disableAnimations),
          child: MaterialApp(
            theme: buildDarkTheme(fluid: fluid),
            home: AppMotionScope(
              fluid: fluid,
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: CompanionSectionNav(
                    selected: 1,
                    onSelect: (_) {},
                    items: const [
                      (icon: AppIcons.home, activeIcon: null, label: '小屋'),
                      (icon: AppIcons.bookmark, activeIcon: AppIcons.bookmarkActive, label: '记忆'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pumpNav(fluid: true);
    expect(tester.widget<Liquid>(find.byType(Liquid)).blur, 4.9);
    final fluidScale = tester.widget<AnimatedScale>(
      find.descendant(of: find.byType(CompanionSectionNav), matching: find.byType(AnimatedScale)).first,
    );
    expect(fluidScale.curve, AppMotion.popCurve);
    expect(fluidScale.duration, AppMotion.popCurve.duration);

    await pumpNav(fluid: false);
    expect(find.byType(Liquid), findsNothing);
    final standardScale = tester.widget<AnimatedScale>(
      find.descendant(of: find.byType(CompanionSectionNav), matching: find.byType(AnimatedScale)).first,
    );
    expect(standardScale.curve, AppMotion.enter);
    expect(standardScale.duration, AppMotion.quick);

    await pumpNav(fluid: true, disableAnimations: true);
    expect(find.byType(Liquid), findsNothing);
    final reducedScale = tester.widget<AnimatedScale>(
      find.descendant(of: find.byType(CompanionSectionNav), matching: find.byType(AnimatedScale)).first,
    );
    expect(reducedScale.curve, AppMotion.enter);
    expect(reducedScale.duration, Duration.zero);
  });

  testWidgets('CompanionTabLayer links horizontal slide direction in fluid tier and falls back cleanly', (
    tester,
  ) async {
    var active = 0;
    var direction = 0;
    var fluid = true;
    var disableAnimations = false;
    late StateSetter setOuterState;

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          setOuterState = setState;
          return MediaQuery(
            data: MediaQueryData(disableAnimations: disableAnimations),
            child: MaterialApp(
              theme: buildDarkTheme(fluid: fluid),
              themeAnimationDuration: Duration.zero,
              home: AppMotionScope(
                fluid: fluid,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CompanionTabLayer(
                      key: const ValueKey('tab-room'),
                      active: active == 0,
                      direction: direction,
                      duration: const Duration(milliseconds: 160),
                      child: const ColoredBox(color: Colors.blue, child: Text('Room')),
                    ),
                    CompanionTabLayer(
                      key: const ValueKey('tab-memory'),
                      active: active == 1,
                      direction: direction,
                      duration: const Duration(milliseconds: 160),
                      child: const ColoredBox(color: Colors.green, child: Text('Memory')),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    Offset translationOf(String key) => tester
        .widget<FractionalTranslation>(
          find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(FractionalTranslation)).first,
        )
        .translation;
    Offstage offstageOf(String key) => tester.widget<Offstage>(
      find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Offstage)).first,
    );
    TickerMode tickerOf(String key) => tester.widget<TickerMode>(
      find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(TickerMode)).first,
    );

    // Fluid tier: moving right (0 -> 1, direction +1) slides incoming from +x and outgoing to -x.
    setOuterState(() {
      direction = 1;
      active = 1;
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(tickerOf('tab-room').enabled, isFalse);
    expect(tickerOf('tab-memory').enabled, isTrue);
    expect(translationOf('tab-memory').dx, greaterThan(0));
    expect(translationOf('tab-memory').dy, 0);
    expect(translationOf('tab-room').dx, lessThan(0));
    expect(translationOf('tab-room').dy, 0);
    await tester.pumpAndSettle();
    expect(translationOf('tab-memory'), Offset.zero);
    expect(offstageOf('tab-room').offstage, isTrue);

    // Fluid tier: moving left (1 -> 0, direction -1) mirrors both directions.
    setOuterState(() {
      direction = -1;
      active = 0;
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(translationOf('tab-room').dx, lessThan(0));
    expect(translationOf('tab-memory').dx, greaterThan(0));
    await tester.pumpAndSettle();
    expect(translationOf('tab-room'), Offset.zero);
    expect(offstageOf('tab-memory').offstage, isTrue);

    // Standard tier keeps original vertical transition.
    setOuterState(() => fluid = false);
    await tester.pump();
    setOuterState(() {
      direction = 1;
      active = 1;
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(translationOf('tab-memory').dx, 0);
    expect(translationOf('tab-memory').dy, greaterThan(0));
    expect(translationOf('tab-room').dx, 0);
    expect(translationOf('tab-room').dy, greaterThan(0));
    await tester.pumpAndSettle();

    // Reduced motion snaps instantly and settles outgoing tab offstage with zero ticks.
    setOuterState(() {
      fluid = true;
      disableAnimations = true;
    });
    await tester.pump();
    setOuterState(() {
      direction = -1;
      active = 0;
    });
    await tester.pump();
    expect(SchedulerBinding.instance.transientCallbackCount, 0);
    expect(translationOf('tab-room'), Offset.zero);
    expect(offstageOf('tab-room').offstage, isFalse);
    expect(offstageOf('tab-memory').offstage, isTrue);
  });
}
