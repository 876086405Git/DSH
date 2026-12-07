import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/secret_store.dart' show MemorySecretStore;
import 'package:dsh_app/state/easter_egg_state.dart';
import 'package:dsh_app/state/star_prompt.dart';
import 'package:dsh_app/state/stargazer_verify_state.dart';
import 'package:dsh_app/state/update_state.dart';
import 'package:dsh_app/state/workshop_account_state.dart';
import 'package:dsh_app/ui/settings/about_page.dart';
import 'package:dsh_app/ui/settings/settings_widgets.dart';
import 'package:dsh_app/ui/settings/stargazer_plaque.dart' show WhaleIslandSettingsBanner;
import 'package:dsh_app/ui/star/star_prompt_dialog.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/update/version.dart';
import 'package:dsh_app/whale_island/whale_island_client.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:dsh_app/ui/whale_island/whale_island_stage_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

class _FixedUpdate extends AppUpdateController {
  @override
  AppUpdateState build() => const AppUpdateState(current: AppVersion(1, 0, 2, build: 42));
}

class _StarStore implements StarPromptStore {
  final writes = <StarPromptRecord>[];

  @override
  Future<StarPromptRecord?> read() async => const StarPromptRecord();

  @override
  Future<void> write(StarPromptRecord record) async => writes.add(record);
}

const _profiles = [
  ('about-author-website', 'https://chimneys.ai'),
  ('about-author-bilibili', 'https://b23.tv/9WBns6Y'),
  ('about-author-x', 'https://x.com/cccch1mneyyyy'),
  ('about-author-github', 'https://github.com/ccch1mneyyy'),
];

void main() {
  late List<Uri> opened;
  late _StarStore store;
  late Future<bool> Function(Uri) opener;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    opened = [];
    store = _StarStore();
    opener = (uri) async {
      opened.add(uri);
      return true;
    };
  });

  tearDown(() => AppLocale.use(AppLocale.zhCN));

  Future<void> pump(
    WidgetTester tester, {
    Locale locale = AppLocale.zhCN,
    Brightness brightness = Brightness.light,
    double scale = 1,
  }) async {
    AppLocale.use(locale);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appUpdateProvider.overrideWith(_FixedUpdate.new),
          starLinkOpenerProvider.overrideWithValue((uri) => opener(uri)),
          starPromptStoreProvider.overrideWithValue(store),
          starPromptGateProvider.overrideWithValue(false),
        ],
        child: MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          darkTheme: withTestFonts(buildDarkTheme()),
          themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
          locale: locale,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const AboutPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> scrollIntoView(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(finder, 250, scrollable: find.byType(Scrollable).first);
    }
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final row = find.byKey(ValueKey(key));
    await scrollIntoView(tester, row);
    await tester.tap(row);
    await tester.pumpAndSettle();
  }

  for (final locale in AppLocale.supported) {
    for (final brightness in Brightness.values) {
      testWidgets('author profiles fit 360dp at 1.3x in $locale $brightness', (tester) async {
        await pump(tester, locale: locale, brightness: brightness, scale: 1.3);
        final english = locale == AppLocale.en;
        expect(find.text('1.0.2 (42)'), findsOneWidget);
        expect(find.byKey(const ValueKey('settings-star')), findsOneWidget);

        final authorHeading = find.text(english ? 'Original author of DSH Go' : 'DSH Go 原作者');
        await scrollIntoView(tester, authorHeading);
        expect(authorHeading, findsOneWidget);
        expect(find.text('ccch1mneyyy'), findsOneWidget);
        expect(find.text('chimneys.ai'), findsOneWidget);
        expect(find.text('ccchimneyyy'), findsOneWidget);
        expect(find.text('@cccch1mneyyyy'), findsOneWidget);
        expect(find.text('@ccch1mneyyy'), findsOneWidget);
        expect(find.text(english ? 'Personal website' : '个人网站'), findsOneWidget);
        expect(find.text(english ? 'Bilibili profile' : 'B站主页'), findsOneWidget);
        expect(find.text(english ? 'X profile' : 'X 主页'), findsOneWidget);
        expect(find.text(english ? 'GitHub profile' : 'GitHub 主页'), findsOneWidget);

        for (final (key, _) in _profiles) {
          final row = find.byKey(ValueKey(key));
          await scrollIntoView(tester, row);
          expect(tester.getSize(row).height, greaterThanOrEqualTo(64));
          expect(tester.widget<SettingsTile>(row).onTap, isNotNull);
          expect(tester.takeException(), isNull, reason: 'No overflow at $key');
        }
        final disclaimer = find.text(
          english ? 'Built on DeepSeek Harness · Unofficial DeepSeek app' : '基于 DeepSeek Harness 构建 · 非 DeepSeek 官方应用',
        );
        await scrollIntoView(tester, disclaimer);
        expect(disclaimer.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('each profile opens its exact personal URL without finishing the star prompt', (tester) async {
    await pump(tester);
    for (final (key, _) in _profiles) {
      await tap(tester, key);
    }
    expect(opened.map((uri) => uri.toString()), _profiles.map((profile) => profile.$2));
    expect(store.writes, isEmpty);
  });

  testWidgets('the separate project star still opens the repository', (tester) async {
    await pump(tester);
    await tap(tester, 'settings-star');
    expect(opened.map((uri) => uri.toString()), ['https://github.com/ccch1mneyyy/dsh-go']);
    expect(store.writes.last.finished, isTrue);
  });

  testWidgets('no browser copies the original B23 URL and reports it', (tester) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    opener = (_) async => false;
    await pump(tester);
    await tap(tester, 'about-author-bilibili');
    expect(clipboard, 'https://b23.tv/9WBns6Y');
    expect(find.text('没能打开浏览器，网址已复制'), findsOneWidget);
    expect(store.writes, isEmpty);
  });

  testWidgets('browser and clipboard exceptions report failure without claiming a copy', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') throw PlatformException(code: 'no-clipboard');
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    opener = (_) async => throw PlatformException(code: 'no-browser');
    await pump(tester, locale: AppLocale.en);
    await tap(tester, 'about-author-x');
    expect(find.text(lookupL10n(AppLocale.en).stateBrowserOpenFailed), findsOneWidget);
    expect(find.text(lookupL10n(AppLocale.en).shellBrowserUrlCopied), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profiles are announced as actionable links', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await pump(tester, locale: AppLocale.en);
      for (final (key, _) in _profiles) {
        final row = find.byKey(ValueKey(key));
        await scrollIntoView(tester, row);
        final node = tester.getSemantics(row);
        expect(node.flagsCollection.isLink, isTrue);
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      }
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('knocking author row 10 times unlocks boarding pass, cabinet, and horizon badge', (tester) async {
    await pump(tester, scale: 1.3);
    final authorRow = find.byKey(const ValueKey('about-author-name'));
    await scrollIntoView(tester, authorRow);

    // First 3 knocks stay stealthy; 4th knock shows countdown hint, then times out cleanly.
    for (var i = 0; i < 4; i++) {
      await tester.tap(authorRow);
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(find.text('再敲 6 下'), findsOneWidget);
    await tester.pump(easterEggKnockWindow + const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(find.text('再敲 6 下'), findsNothing);
    expect(find.byKey(const ValueKey('easter-egg-ticket-dialog')), findsNothing);

    // Ten rapid knocks open the Deep-Sea Boarding Pass dialog.
    for (var i = 0; i < easterEggRequiredKnocks; i++) {
      await tester.tap(authorRow);
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('easter-egg-ticket-dialog')), findsOneWidget);
    expect(find.text('你敲开了烟囱底下的暗门'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Transition from boarding pass to frosted-glass keepsake cabinet.
    await tester.tap(find.byKey(const ValueKey('easter-egg-open-cabinet')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('easter-egg-cabinet-sheet')), findsOneWidget);
    expect(find.text('敲烟囱的人'), findsOneWidget);
    expect(find.text('远海造访者'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Close sheet; author row now wears the keepsake pill and opens cabinet in 1 tap.
    Navigator.of(tester.element(find.byKey(const ValueKey('easter-egg-cabinet-sheet')))).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('author-keepsake-pill')), findsOneWidget);

    // Visiting chimneys.ai lights up the Horizon Voyager keepsake badge.
    await tap(tester, 'about-author-website');
    expect(opened.last.toString(), 'https://chimneys.ai');
    await tester.ensureVisible(authorRow);
    await tester.tap(authorRow);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('easter-egg-cabinet-sheet')), findsOneWidget);
    expect(find.text('造访过 chimneys.ai 海岸，或连接过远方主机'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Stargazer verification handles 404 then 204 and permanently engraves @login & serial on Whale Island card', (
    tester,
  ) async {
    var repoStarred = false;
    final secretStore = MemorySecretStore();
    await secretStore.write(
      workshopAccountKey,
      '{"token":"gho_valid_zero_scope_token","id":4242,"login":"flyingfish_dev"}',
    );
    AppLocale.use(AppLocale.zhCN);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 840);
    addTearDown(tester.view.reset);

    const claimedDna = WhaleIslandDna(
      theme: WhaleIslandTheme.midnightGalaxy,
      layout: WhaleIslandLayout.classicStudio,
      windowStyle: WhaleIslandWindowStyle.archedFrench,
      whalePalette: WhaleIslandWhalePalette.deepyRoyal,
      whaleAccessory: WhaleIslandWhaleAccessory.starryCap,
      accentPalette: WhaleIslandAccentPalette.emeraldBrass,
      plantStyle: WhaleIslandPlantStyle.monstera,
      heroProp: WhaleIslandHeroProp.vinylTurntable,
      defaultMood: WhaleIslandMood.night,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appUpdateProvider.overrideWith(_FixedUpdate.new),
          starLinkOpenerProvider.overrideWithValue((uri) => opener(uri)),
          starPromptStoreProvider.overrideWithValue(store),
          starPromptGateProvider.overrideWithValue(false),
          workshopAccountStoreProvider.overrideWithValue(secretStore),
          whaleIslandStageBuilderProvider.overrideWithValue((_, _, events) => _ReadyFakeStage(events: events)),
          stargazerRepoCheckProvider.overrideWithValue(
            (_, _) async => (
              starred: repoStarred,
              starredAtMs: repoStarred ? DateTime.utc(2026, 12, 1, 8).millisecondsSinceEpoch : null,
            ),
          ),
          whaleIslandClaimProvider.overrideWithValue(
            (_, _) async => const WhaleIslandClaimResult(
              serialNo: 42,
              githubId: 4242,
              handle: 'flyingfish_dev',
              dna: claimedDna,
              dnaHash: 'hash_42',
              claimedAt: '2026-12-01T08:00:00Z',
              totalClaimed: 42,
            ),
          ),
        ],
        child: MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          darkTheme: withTestFonts(buildDarkTheme()),
          themeMode: ThemeMode.dark,
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: const AboutPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Unlit Whale Island miniature card sits at the top of AboutPage; tap to open 360° stage.
    expect(find.text('你的专属鲸屿 · 待点亮'), findsOneWidget);
    expect(find.text('NO. ?????'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('stargazer-plaque-card')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('whale-island-stage-sheet')), findsOneWidget);
    expect(find.textContaining('@flyingfish_dev'), findsOneWidget);

    // 1st check returns 404 (not starred yet) -> honest prompt, no island claimed.
    await tester.tap(find.byKey(const ValueKey('stargazer-verify-primary')));
    await tester.pumpAndSettle();
    expect(find.textContaining('还没在仓库看到你的星星'), findsOneWidget);
    expect(find.byKey(const ValueKey('stargazer-certificate-plate')), findsNothing);

    // User stars the repo, then taps "点好啦，再验一次" -> 204 verifies & claims NO. 00042!
    repoStarred = true;
    await tester.tap(find.byKey(const ValueKey('stargazer-verify-primary')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stargazer-certificate-plate')), findsOneWidget);
    expect(find.text('NO. 00042'), findsOneWidget);
    expect(store.writes.last.finished, isTrue);

    // Close stage -> AboutPage shows claimed Whale Island card & quiet engraving!
    await tester.tap(find.byKey(const ValueKey('whale-island-stage-close')));
    await tester.pumpAndSettle();
    expect(find.text('进入 360° 鲸屿'), findsOneWidget);
    expect(find.text('NO. 00042'), findsOneWidget);
    expect(find.text('第 42 号鲸屿'), findsNothing);
    expect(find.text('第 42 号鲸屿 · 暖灯与小鲸鱼正在等你'), findsOneWidget);
    expect(find.byKey(const ValueKey('stargazer-plaque-engraving')), findsOneWidget);
    expect(find.textContaining('@flyingfish_dev · ID #4242 · 2026.12.01'), findsOneWidget);
    expect(find.byKey(const ValueKey('whale-island-scarcity-badge')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AboutPage card shows pre-rendered 3D cover and early-bird scarcity badge when stats load', (
    tester,
  ) async {
    AppLocale.use(AppLocale.zhCN);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 840);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appUpdateProvider.overrideWith(_FixedUpdate.new),
          starLinkOpenerProvider.overrideWithValue((uri) => opener(uri)),
          starPromptStoreProvider.overrideWithValue(store),
          starPromptGateProvider.overrideWithValue(false),
          whaleIslandTotalClaimedProvider.overrideWith((_) async => 42),
        ],
        child: MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          darkTheme: withTestFonts(buildDarkTheme()),
          themeMode: ThemeMode.light,
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: const AboutPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('whale-island-cover-image')), findsOneWidget);
    expect(find.byKey(const ValueKey('whale-island-scarcity-badge')), findsOneWidget);
    expect(find.text('42 位观星者已入驻 · 下一顺号 NO. 00043'), findsOneWidget);
    expect(find.byKey(const ValueKey('whale-island-card-star-cta')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('WhaleIslandSettingsBanner renders unlit and lit states and opens 360° stage', (tester) async {
    AppLocale.use(AppLocale.zhCN);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        whaleIslandStageBuilderProvider.overrideWithValue((_, _, events) => _ReadyFakeStage(events: events)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: const Scaffold(body: SingleChildScrollView(child: WhaleIslandSettingsBanner())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('settings-whale-island-banner')), findsOneWidget);
    expect(find.text('鲸屿 · 专属 3D 小屋'), findsOneWidget);
    expect(find.text('免费漫游 · 点 Star 领专属'), findsOneWidget);

    // Tapping banner opens the 360° stage directly.
    await tester.tap(find.byKey(const ValueKey('settings-whale-island-banner')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('whale-island-stage-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('whale-island-stage-close')));
    await tester.pumpAndSettle();

    // Claiming an island updates the banner copy and serial pill.
    container.read(easterEggProvider.notifier).recordWhaleIslandClaim(
      const WhaleIslandClaimResult(
        serialNo: 42,
        githubId: 4242,
        handle: 'flyingfish_dev',
        dna: WhaleIslandDna.defaultPreview,
        dnaHash: 'hash_42',
        claimedAt: '2026-12-01T08:00:00Z',
        totalClaimed: 42,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('第 42 号鲸屿 · 进入 360° 盒庭'), findsOneWidget);
    expect(find.text('#42'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('StarPromptDialog embeds Whale Island preview card and opens 360° stage on tap', (tester) async {
    AppLocale.use(AppLocale.zhCN);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.reset);

    StarPromptChoice? result;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          whaleIslandStageBuilderProvider.overrideWithValue((_, _, events) => _ReadyFakeStage(events: events)),
        ],
        child: MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async {
                    result = await showDialog<StarPromptChoice>(
                      context: context,
                      builder: (_) => const StarPromptDialog(hours: 0),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('star-whale-island-preview')), findsOneWidget);
    expect(find.byKey(const ValueKey('star-whale-island-preview-btn')), findsOneWidget);
    expect(find.text('点亮 Star，领走你的全球唯一 3D 小屋'), findsOneWidget);
    expect(find.text('先逛 3D 小屋'), findsOneWidget);

    // Tapping the invite preview card opens the 360° stage above the dialog.
    await tester.tap(find.byKey(const ValueKey('star-whale-island-preview')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('whale-island-stage-sheet')), findsOneWidget);

    // Closing the stage returns to the StarPromptDialog intact.
    await tester.tap(find.byKey(const ValueKey('whale-island-stage-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('star-go')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('star-go')));
    await tester.pumpAndSettle();
    expect(result, StarPromptChoice.star);
    expect(tester.takeException(), isNull);
  });
}

class _ReadyFakeStage extends StatefulWidget {
  const _ReadyFakeStage({required this.events});

  final WhaleIslandStageEvents events;

  @override
  State<_ReadyFakeStage> createState() => _ReadyFakeStageState();
}

class _ReadyFakeStageState extends State<_ReadyFakeStage> {
  @override
  void initState() {
    super.initState();
    scheduleMicrotask(widget.events.onReady);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
