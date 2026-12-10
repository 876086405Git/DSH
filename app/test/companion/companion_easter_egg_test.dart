import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_keeper.dart';
import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/easter_egg_state.dart';
import 'package:dsh_app/ui/companion/companion_page.dart';
import 'package:dsh_app/ui/companion/companion_stage.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';
import 'phone_keeper_fake.dart';

Future<void> _settle(WidgetTester tester, [int rounds = 6]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('companion greets with one-shot easter egg echo and lights cabin_confidant badge', (tester) async {
    AppLocale.use(AppLocale.zhCN);
    addTearDown(() => AppLocale.use(AppLocale.zhCN));
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final root = Directory.systemTemp.createTempSync('companion-easter-egg-test');
    addTearDown(() => root.deleteSync(recursive: true));
    Directory('${root.path}/pack/runtime').createSync(recursive: true);
    Directory('${root.path}/pack/character').createSync(recursive: true);
    File('${root.path}/pack/runtime/live2dcubismcore.min.js').writeAsStringSync('core');
    File('${root.path}/pack/character/index.json').writeAsStringSync('[]');
    File('${root.path}/pack/character/character.json').writeAsStringSync(jsonEncode({'name': '鲸鱼娘'}));

    final initialEgg = const EasterEggState(
      unlockedAtMs: 1796630400000,
      callsign: '274D',
      pendingCompanionEcho: true,
      badges: {EasterEggBadgeId.chimneyKnocker: 1796630400000},
    );
    SharedPreferences.setMockInitialValues({
      'companion_touch_hint_done': true,
      'companion_home_hint_done': true,
      easterEggStorageKey: jsonEncode(initialEgg.toJson()),
    });

    CompanionStageEvents? events;
    final container = ProviderContainer(
      overrides: [
        activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
        companionPhoneKeeperProvider.overrideWithValue((_) => FakePhoneKeeper()),
        easterEggClockProvider.overrideWithValue(() => DateTime(2026, 12, 7, 15, 0)),
      ],
    );
    addTearDown(container.dispose);

    Widget buildRoom() => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: withTestFonts(buildDarkTheme()),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        home: CompanionPage(
          storeOverride: CompanionPackStore(root),
          sections: true,
          stageBuilder: (_, e) {
            events = e;
            return const SizedBox.expand();
          },
        ),
      ),
    );

    await tester.pumpWidget(buildRoom());
    for (var i = 0; i < 60 && events == null; i++) {
      await _settle(tester);
    }
    events!.onReady();
    await _settle(tester, 8);

    // First visit after unlocking speaks the Easter Egg line and lights cabin_confidant.
    expect(find.text('刚才听见你在关于页敲了十下门……找到藏起来的船票啦？'), findsOneWidget);
    final afterFirst = container.read(easterEggProvider);
    expect(afterFirst.pendingCompanionEcho, isFalse);
    expect(afterFirst.hasBadge(EasterEggBadgeId.cabinConfidant), isTrue);

    // Second visit returns to normal time-of-day greeting instead of repeating the echo.
    events = null;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(buildRoom());
    for (var i = 0; i < 60 && events == null; i++) {
      await _settle(tester);
    }
    events!.onReady();
    await _settle(tester, 8);
    expect(find.text('刚才听见你在关于页敲了十下门……找到藏起来的船票啦？'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('companion greets with Stargazer thank-you line once after verifying GitHub Star', (tester) async {
    AppLocale.use(AppLocale.zhCN);
    addTearDown(() => AppLocale.use(AppLocale.zhCN));
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final root = Directory.systemTemp.createTempSync('companion-stargazer-test');
    addTearDown(() => root.deleteSync(recursive: true));
    Directory('${root.path}/pack/runtime').createSync(recursive: true);
    Directory('${root.path}/pack/character').createSync(recursive: true);
    File('${root.path}/pack/runtime/live2dcubismcore.min.js').writeAsStringSync('core');
    File('${root.path}/pack/character/index.json').writeAsStringSync('[]');
    File('${root.path}/pack/character/character.json').writeAsStringSync(jsonEncode({'name': '鲸鱼娘'}));

    const initialEgg = EasterEggState(
      stargazer: StargazerRecord(
        githubId: 4242,
        login: 'flyingfish_dev',
        starredAtMs: 1796083200000,
        verifiedAtMs: 1796630400000,
      ),
      pendingStargazerEcho: true,
      badges: {EasterEggBadgeId.stargazer: 1796083200000},
    );
    SharedPreferences.setMockInitialValues({
      'companion_touch_hint_done': true,
      'companion_home_hint_done': true,
      easterEggStorageKey: jsonEncode(initialEgg.toJson()),
    });

    CompanionStageEvents? events;
    final container = ProviderContainer(
      overrides: [
        activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
        companionPhoneKeeperProvider.overrideWithValue((_) => FakePhoneKeeper()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildDarkTheme()),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: CompanionPage(
            storeOverride: CompanionPackStore(root),
            sections: true,
            stageBuilder: (_, e) {
              events = e;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    for (var i = 0; i < 60 && events == null; i++) {
      await _settle(tester);
    }
    events!.onReady();
    await _settle(tester, 8);

    expect(find.text('哇，看到你给 DSH Go 点亮的那颗星星啦！有你在前面打光，深海一点都不黑了。'), findsOneWidget);
    expect(container.read(easterEggProvider).pendingStargazerEcho, isFalse);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('companion greets with Workshop creator milestone echo once', (tester) async {
    AppLocale.use(AppLocale.zhCN);
    addTearDown(() => AppLocale.use(AppLocale.zhCN));
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final root = Directory.systemTemp.createTempSync('companion-workshop-echo-test');
    addTearDown(() => root.deleteSync(recursive: true));
    Directory('${root.path}/pack/runtime').createSync(recursive: true);
    Directory('${root.path}/pack/character').createSync(recursive: true);
    File('${root.path}/pack/runtime/live2dcubismcore.min.js').writeAsStringSync('core');
    File('${root.path}/pack/character/index.json').writeAsStringSync('[]');
    File('${root.path}/pack/character/character.json').writeAsStringSync(jsonEncode({'name': '鲸鱼娘'}));

    const initialEgg = EasterEggState(
      badges: {EasterEggBadgeId.workshopCreator: 1796083200000},
      workshopLikeMilestone: 50,
      pendingWorkshopEcho: WorkshopMilestoneEcho(
        kind: WorkshopMilestoneKind.likes,
        milestone: 50,
        total: 53,
        topWorkTitle: '深蓝手稿',
      ),
    );
    SharedPreferences.setMockInitialValues({
      'companion_touch_hint_done': true,
      'companion_home_hint_done': true,
      easterEggStorageKey: jsonEncode(initialEgg.toJson()),
    });

    CompanionStageEvents? events;
    final container = ProviderContainer(
      overrides: [
        activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
        companionPhoneKeeperProvider.overrideWithValue((_) => FakePhoneKeeper()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildDarkTheme()),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: CompanionPage(
            storeOverride: CompanionPackStore(root),
            sections: true,
            stageBuilder: (_, e) {
              events = e;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    for (var i = 0; i < 60 && events == null; i++) {
      await _settle(tester);
    }
    events!.onReady();
    await _settle(tester, 8);

    expect(find.text('好消息呀！你的「深蓝手稿」已经收获 53 个喜欢啦，大家都挺喜欢的呢。'), findsOneWidget);
    expect(container.read(easterEggProvider).pendingWorkshopEcho, isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
