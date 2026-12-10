// Goldens of the two surfaces a stargazer actually looks at: the shareable
// collector poster (claimed and preview) and the 360° stage chrome (loading and
// claimed). Regenerate with
// `flutter test --update-goldens test/whale_island/whale_island_golden_test.dart`.

import 'dart:convert';
import 'dart:typed_data';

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

/// A 2×2 PNG, so the poster's artwork plate draws real pixels instead of the
/// bundled cover (assets do not resolve under `flutter test`).
final _snapshotPng = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQV'
    'R4nGPQsIqpSHBjWNWTIKNiAwAcEgPvsWvWGwAAAABJRU5ErkJggg==',
  ),
);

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

Future<void> _pumpPoster(WidgetTester tester, WhaleIslandPosterData data) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(390 * 2, 620 * 2);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: withTestFonts(buildDarkTheme()),
      locale: AppLocale.zhCN,
      supportedLocales: AppLocale.supported,
      localizationsDelegates: L10n.localizationsDelegates,
      home: Scaffold(
        backgroundColor: const Color(0xFF0B1020),
        body: Center(
          child: Padding(padding: const EdgeInsets.all(18), child: WhaleIslandCollectorPoster(data: data)),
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

  testWidgets('collector poster, claimed', (tester) async {
    await _pumpPoster(
      tester,
      WhaleIslandPosterData(
        dna: _dna,
        starLit: true,
        serialNo: 1,
        githubId: 268149062,
        handle: 'ccch1mneyyy',
        daysTogether: 39,
        starredAtMs: DateTime.utc(2026, 10, 30, 8).millisecondsSinceEpoch,
        snapshotBytes: _snapshotPng,
      ),
    );
    await expectLater(
      find.byKey(const ValueKey('whale-island-collector-poster')),
      matchesGoldenFile('goldens/poster_claimed.png'),
    );
  });

  testWidgets('collector poster, preview', (tester) async {
    await _pumpPoster(
      tester,
      const WhaleIslandPosterData(dna: WhaleIslandDna.defaultPreview, starLit: false, daysTogether: 1),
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
