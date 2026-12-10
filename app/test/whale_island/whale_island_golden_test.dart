// Goldens of the two surfaces a stargazer actually looks at: the shareable
// card (claimed, claimed on night paper in English, and preview) and the 360°
// stage chrome (loading, claimed and unclaimed). Regenerate with
// `flutter test --update-goldens test/whale_island/whale_island_golden_test.dart`.

import 'dart:io';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/easter_egg_state.dart';
import 'package:dsh_app/state/star_prompt.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/ui/whale_island/whale_island_poster.dart';
import 'package:dsh_app/ui/whale_island/whale_island_stage_sheet.dart';
import 'package:dsh_app/whale_island/whale_island_client.dart'
    show WhaleIslandClaimResult, whaleIslandTotalClaimedProvider;
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

/// The bundled cut-out of a sunset room, standing in for the live shot the
/// stage takes (assets do not resolve under `flutter test`, files do).
final _cutout = File('assets/whale_island/cutouts/sunset_amber.webp').readAsBytesSync();

const _dna = WhaleIslandDna(
  theme: WhaleIslandTheme.sunsetAmber,
  layout: WhaleIslandLayout.collectorGallery,
  windowStyle: WhaleIslandWindowStyle.archedFrench,
  whalePalette: WhaleIslandWhalePalette.honeyButter,
  whaleAccessory: WhaleIslandWhaleAccessory.starryCap,
  accentPalette: WhaleIslandAccentPalette.terracottaOat,
  plantStyle: WhaleIslandPlantStyle.monstera,
  heroProp: WhaleIslandHeroProp.vinylTurntable,
  defaultMood: WhaleIslandMood.night,
);

class _FakeStarStore implements StarPromptStore {
  @override
  Future<StarPromptRecord?> read() async => const StarPromptRecord();

  @override
  Future<void> write(StarPromptRecord record) async {}
}

/// Stage that reports ready at once, so the chrome draws over a bare canvas.
class _ReadyStage extends StatefulWidget {
  const _ReadyStage({required this.events});

  final WhaleIslandStageEvents events;

  @override
  State<_ReadyStage> createState() => _ReadyStageState();
}

class _ReadyStageState extends State<_ReadyStage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.events.onReady());
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

Future<void> _pumpPoster(
  WidgetTester tester,
  WhaleIslandPosterData data, {
  WhaleIslandTheme? paper,
  Locale locale = AppLocale.zhCN,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(390 * 2, 560 * 2);
  addTearDown(tester.view.reset);
  AppLocale.use(locale);

  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: withTestFonts(buildDarkTheme()),
      locale: locale,
      supportedLocales: AppLocale.supported,
      localizationsDelegates: L10n.localizationsDelegates,
      home: Scaffold(
        backgroundColor: const Color(0xFF0B1020),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: WhaleIslandCollectorPoster(data: data, paper: paper),
          ),
        ),
      ),
    ),
  );
  // The snapshot decodes off the frame clock.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => AppLocale.use(AppLocale.zhCN));

  final claimedData = WhaleIslandPosterData(
    dna: _dna,
    starLit: true,
    serialNo: 1,
    githubId: 268149062,
    handle: 'ccch1mneyyy',
    daysTogether: 39,
    starredAtMs: DateTime.utc(2026, 10, 30, 8).millisecondsSinceEpoch,
    mood: WhaleIslandMood.sunset,
    snapshotBytes: _cutout,
  );

  testWidgets('collector poster, claimed', (tester) async {
    await _pumpPoster(tester, claimedData);
    await expectLater(
      find.byKey(const ValueKey('whale-island-collector-poster')),
      matchesGoldenFile('goldens/poster_claimed.png'),
    );
  });

  testWidgets('collector poster, claimed, on night paper in English', (tester) async {
    await _pumpPoster(tester, claimedData, paper: WhaleIslandTheme.midnightGalaxy, locale: AppLocale.en);
    await expectLater(
      find.byKey(const ValueKey('whale-island-collector-poster')),
      matchesGoldenFile('goldens/poster_claimed_night_en.png'),
    );
  });

  testWidgets('collector poster, preview', (tester) async {
    await _pumpPoster(
      tester,
      WhaleIslandPosterData(
        dna: WhaleIslandDna.defaultPreview,
        starLit: false,
        mood: WhaleIslandMood.night,
        snapshotBytes: File('assets/whale_island/cutouts/midnight_galaxy.webp').readAsBytesSync(),
      ),
    );
    await expectLater(
      find.byKey(const ValueKey('whale-island-collector-poster')),
      matchesGoldenFile('goldens/poster_preview.png'),
    );
  });

  for (final claimed in [true, false]) {
    testWidgets('360° stage chrome, ${claimed ? 'claimed' : 'unclaimed'}', (tester) async {
      final container = ProviderContainer(
        overrides: [
          starPromptStoreProvider.overrideWithValue(_FakeStarStore()),
          starPromptGateProvider.overrideWithValue(false),
          whaleIslandTotalClaimedProvider.overrideWith((_) async => 128),
          easterEggClockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 8, 12)),
        ],
      );
      addTearDown(container.dispose);
      await container.read(easterEggProvider.notifier).ready;
      if (claimed) {
        container
            .read(easterEggProvider.notifier)
            .recordWhaleIslandClaim(
              const WhaleIslandClaimResult(
                serialNo: 1,
                githubId: 268149062,
                handle: 'ccch1mneyyy',
                dna: _dna,
                dnaHash: 'golden_hash_1',
                claimedAt: '2026-10-30T08:00:00Z',
                totalClaimed: 128,
              ),
            );
      }

      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.padding = const FakeViewPadding(top: 48 * 2, bottom: 24 * 2);
      tester.view.viewPadding = const FakeViewPadding(top: 48 * 2, bottom: 24 * 2);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: withTestFonts(buildDarkTheme()),
            locale: AppLocale.zhCN,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: L10n.localizationsDelegates,
            home: WhaleIslandStageSheet(
              controller: WhaleIslandStageController(),
              stageBuilder: (_, _, events) => _ReadyStage(events: events),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await expectLater(
        find.byKey(const ValueKey('whale-island-stage-sheet')),
        matchesGoldenFile('goldens/stage_${claimed ? 'claimed' : 'unclaimed'}.png'),
      );
    });
  }

  testWidgets('360° stage, still building the room', (tester) async {
    final container = ProviderContainer(
      overrides: [
        starPromptStoreProvider.overrideWithValue(_FakeStarStore()),
        starPromptGateProvider.overrideWithValue(false),
        whaleIslandTotalClaimedProvider.overrideWith((_) async => 128),
        easterEggClockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 8, 12)),
      ],
    );
    addTearDown(container.dispose);
    await container.read(easterEggProvider.notifier).ready;

    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.padding = const FakeViewPadding(top: 48 * 2, bottom: 24 * 2);
    tester.view.viewPadding = const FakeViewPadding(top: 48 * 2, bottom: 24 * 2);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: withTestFonts(buildDarkTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: WhaleIslandStageSheet(
            controller: WhaleIslandStageController(),
            // Never reports ready, so the stage stays on its loading view.
            stageBuilder: (_, _, _) => const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const ValueKey('whale-island-stage-loading')), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey('whale-island-stage-sheet')),
      matchesGoldenFile('goldens/stage_loading.png'),
    );
  });
}
