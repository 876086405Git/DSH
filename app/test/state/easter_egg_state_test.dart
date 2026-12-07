import 'dart:convert';

import 'package:dsh_app/state/easter_egg_state.dart';
import 'package:dsh_app/whale_island/whale_island_client.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('10-knock unlock sets callsign, chimney badge, and one-shot companion echo', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(easterEggProvider.notifier);
    await notifier.ready;

    final daytime = DateTime(2026, 12, 7, 14, 30);
    final result = notifier.unlockFromKnocks(now: daytime);
    expect(result.newlyUnlocked, isTrue);
    expect(result.newBadges, [EasterEggBadgeId.chimneyKnocker]);

    final state = container.read(easterEggProvider);
    expect(state.isUnlocked, isTrue);
    expect(state.callsign, hasLength(4));
    expect(state.pendingCompanionEcho, isTrue);
    expect(state.unlockedBadgeWireIds, ['chimney_knocker']);

    // Consuming companion echo happens once and lights cabin_confidant.
    expect(notifier.takeCompanionEcho(now: daytime), isTrue);
    expect(notifier.takeCompanionEcho(now: daytime), isFalse);
    expect(container.read(easterEggProvider).hasBadge(EasterEggBadgeId.cabinConfidant), isTrue);
    expect(container.read(easterEggProvider).pendingCompanionEcho, isFalse);

    // Persists cleanly across a fresh container (with deterministic daytime clock).
    await Future<void>.delayed(Duration.zero);
    final nextContainer = ProviderContainer(
      overrides: [easterEggClockProvider.overrideWithValue(() => daytime)],
    );
    addTearDown(nextContainer.dispose);
    await nextContainer.read(easterEggProvider.notifier).ready;
    final restored = nextContainer.read(easterEggProvider);
    expect(restored.isUnlocked, isTrue);
    expect(restored.callsign, state.callsign);
    expect(restored.pendingCompanionEcho, isFalse);
    expect(restored.unlockedBadgeWireIds, ['chimney_knocker', 'cabin_confidant']);
  });

  test('night watch window and pre-unlock chimneys.ai visit credit badges accurately', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(easterEggProvider.notifier);
    await notifier.ready;

    // Tapping chimneys.ai before finding the secret door remembers the visit without unlocking early.
    expect(notifier.markHorizonVisited(now: DateTime(2026, 12, 7, 1, 15)), isFalse);
    expect(container.read(easterEggProvider).isUnlocked, isFalse);

    // Unlocking during 00:00–04:59 lights chimney_knocker + night_watch + horizon_voyager together.
    final lateNight = DateTime(2026, 12, 7, 2, 10);
    final res = notifier.unlockFromKnocks(now: lateNight);
    expect(
      res.newBadges,
      containsAll([
        EasterEggBadgeId.chimneyKnocker,
        EasterEggBadgeId.nightWatch,
        EasterEggBadgeId.horizonVoyager,
      ]),
    );
  });

  test('corrupt persisted JSON falls back safely to locked empty state', () async {
    SharedPreferences.setMockInitialValues({easterEggStorageKey: '{not-valid-json'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(easterEggProvider.notifier).ready;
    expect(container.read(easterEggProvider).isUnlocked, isFalse);
    expect(container.read(easterEggProvider).unlockedCount, 0);
  });

  test('verified Stargazer medal engraves GitHub handle, persists, and triggers one-shot companion echo', () async {
    final now = DateTime.utc(2026, 12, 7, 10, 0);
    final starredAt = DateTime.utc(2026, 11, 20, 8, 30).millisecondsSinceEpoch;
    final container = ProviderContainer(
      overrides: [easterEggClockProvider.overrideWithValue(() => now)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(easterEggProvider.notifier);
    await notifier.ready;

    expect(
      notifier.recordVerifiedStargazer(githubId: 7788, login: 'star-captain', starredAtMs: starredAt, now: now),
      isTrue,
    );
    final state = container.read(easterEggProvider);
    expect(state.isStargazer, isTrue);
    expect(state.stargazer!.login, 'star-captain');
    expect(state.stargazer!.starredAtMs, starredAt);
    expect(state.hasBadge(EasterEggBadgeId.stargazer), isTrue);
    expect(state.pendingStargazerEcho, isTrue);

    expect(notifier.takeStargazerEcho(now: now), isTrue);
    expect(notifier.takeStargazerEcho(now: now), isFalse);

    await Future<void>.delayed(Duration.zero);
    final next = ProviderContainer(
      overrides: [easterEggClockProvider.overrideWithValue(() => now)],
    );
    addTearDown(next.dispose);
    await next.read(easterEggProvider.notifier).ready;
    final restored = next.read(easterEggProvider);
    expect(restored.isStargazer, isTrue);
    expect(restored.stargazer!.login, 'star-captain');
    expect(restored.stargazer!.starredAtMs, starredAt);
    expect(restored.pendingStargazerEcho, isFalse);
  });

  test('StargazerRecord keeps backward compatibility with legacy JSON and persists Whale Island claim', () async {
    final now = DateTime.utc(2026, 12, 7, 10, 0);
    // Legacy v1 persisted JSON with no serialNo / islandDna / dnaHash fields.
    SharedPreferences.setMockInitialValues({
      easterEggStorageKey: jsonEncode({
        'stargazer': {
          'githubId': 7788,
          'login': 'legacy_star',
          'starredAtMs': DateTime.utc(2026, 11, 1).millisecondsSinceEpoch,
          'verifiedAtMs': DateTime.utc(2026, 11, 2).millisecondsSinceEpoch,
        },
        'badges': {'stargazer': DateTime.utc(2026, 11, 1).millisecondsSinceEpoch},
      }),
    });

    final container = ProviderContainer(
      overrides: [easterEggClockProvider.overrideWithValue(() => now)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(easterEggProvider.notifier);
    await notifier.ready;

    final legacy = container.read(easterEggProvider).stargazer!;
    expect(legacy.githubId, 7788);
    expect(legacy.serialNo, isNull);
    expect(legacy.islandDna, isNull);
    expect(legacy.hasClaimedIsland, isFalse);
    expect(legacy.effectiveDna, WhaleIslandDna.previewFor(githubId: 7788, login: 'legacy_star'));

    const claimedDna = WhaleIslandDna(
      theme: WhaleIslandTheme.deepseaCabin,
      layout: WhaleIslandLayout.collectorGallery,
      windowStyle: WhaleIslandWindowStyle.portholeBrass,
      whalePalette: WhaleIslandWhalePalette.glacierCyan,
      whaleAccessory: WhaleIslandWhaleAccessory.goldCrown,
      accentPalette: WhaleIslandAccentPalette.nordicCobalt,
      plantStyle: WhaleIslandPlantStyle.monstera,
      heroProp: WhaleIslandHeroProp.shipBottle,
      defaultMood: WhaleIslandMood.night,
    );
    notifier.recordWhaleIslandClaim(
      const WhaleIslandClaimResult(
        serialNo: 42,
        githubId: 7788,
        handle: 'renamed_star',
        dna: claimedDna,
        dnaHash: 'authoritative_hash_42',
        claimedAt: '2026-12-07T09:00:00Z',
        totalClaimed: 120,
      ),
      now: now,
    );

    await Future<void>.delayed(Duration.zero);
    final reloaded = ProviderContainer(
      overrides: [easterEggClockProvider.overrideWithValue(() => now)],
    );
    addTearDown(reloaded.dispose);
    await reloaded.read(easterEggProvider.notifier).ready;

    final restored = reloaded.read(easterEggProvider).stargazer!;
    expect(restored.login, 'renamed_star');
    expect(restored.serialNo, 42);
    expect(restored.islandDna, claimedDna);
    expect(restored.dnaHash, 'authoritative_hash_42');
    expect(restored.hasClaimedIsland, isTrue);
    expect(restored.effectiveDna, claimedDna);
    expect(restored.effectiveDnaHash, 'authoritative_hash_42');
  });
}
