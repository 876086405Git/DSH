import 'dart:math';

import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('schemaVersion and all 9 enum wire lists match cross-end contract byte-for-byte', () {
    expect(whaleIslandDnaSchemaVersion, 1);
    expect(WhaleIslandTheme.values.map((e) => e.wireId).toList(), [
      'cream_studio',
      'midnight_galaxy',
      'forest_letter',
      'sunset_amber',
      'deepsea_cabin',
      'sakura_loft',
    ]);
    expect(WhaleIslandLayout.values.map((e) => e.wireId).toList(), [
      'classic_studio',
      'window_desk',
      'cozy_loft',
      'collector_gallery',
    ]);
    expect(WhaleIslandWindowStyle.values.map((e) => e.wireId).toList(), [
      'arched_french',
      'porthole_brass',
      'bay_lattice',
    ]);
    expect(WhaleIslandWhalePalette.values.map((e) => e.wireId).toList(), [
      'deepy_royal',
      'sakura_mochi',
      'matcha_mint',
      'taro_lavender',
      'honey_butter',
      'glacier_cyan',
      'midnight_ink',
      'peach_sunset',
    ]);
    expect(WhaleIslandWhaleAccessory.values.map((e) => e.wireId).toList(), [
      'starry_cap',
      'gold_crown',
      'beret_artist',
      'sprout_leaf',
      'sleep_mask',
    ]);
    expect(WhaleIslandAccentPalette.values.map((e) => e.wireId).toList(), [
      'terracotta_oat',
      'emerald_brass',
      'nordic_cobalt',
      'dusty_rose',
      'mustard_walnut',
      'sage_linen',
    ]);
    expect(WhaleIslandPlantStyle.values.map((e) => e.wireId).toList(), [
      'monstera',
      'fiddle_cactus',
      'olive_tree',
      'bonsai_pine',
    ]);
    expect(WhaleIslandHeroProp.values.map((e) => e.wireId).toList(), [
      'vinyl_turntable',
      'brass_telescope',
      'ship_bottle',
      'retro_arcade',
    ]);
    expect(WhaleIslandMood.values.map((e) => e.wireId).toList(), [
      'night',
      'sunset',
      'morning',
    ]);

    final totalCombinations =
        WhaleIslandTheme.values.length *
        WhaleIslandLayout.values.length *
        WhaleIslandWindowStyle.values.length *
        WhaleIslandWhalePalette.values.length *
        WhaleIslandWhaleAccessory.values.length *
        WhaleIslandAccentPalette.values.length *
        WhaleIslandPlantStyle.values.length *
        WhaleIslandHeroProp.values.length *
        WhaleIslandMood.values.length;
    expect(totalCombinations, 829440);
  });

  test('JSON round-trip preserves exact fields and rejects invalid versions or traits', () {
    const dna = WhaleIslandDna(
      theme: WhaleIslandTheme.sakuraLoft,
      layout: WhaleIslandLayout.cozyLoft,
      windowStyle: WhaleIslandWindowStyle.portholeBrass,
      whalePalette: WhaleIslandWhalePalette.sakuraMochi,
      whaleAccessory: WhaleIslandWhaleAccessory.goldCrown,
      accentPalette: WhaleIslandAccentPalette.dustyRose,
      plantStyle: WhaleIslandPlantStyle.bonsaiPine,
      heroProp: WhaleIslandHeroProp.shipBottle,
      defaultMood: WhaleIslandMood.sunset,
    );
    final json = dna.toJson();
    expect(json, {
      'schemaVersion': 1,
      'theme': 'sakura_loft',
      'layout': 'cozy_loft',
      'windowStyle': 'porthole_brass',
      'whalePalette': 'sakura_mochi',
      'whaleAccessory': 'gold_crown',
      'accentPalette': 'dusty_rose',
      'plantStyle': 'bonsai_pine',
      'heroProp': 'ship_bottle',
      'defaultMood': 'sunset',
    });
    expect(WhaleIslandDna.fromJson(json), dna);
    // Also parses nested dna payloads where schemaVersion is held by the envelope.
    final withoutVersion = Map<String, Object?>.from(json)..remove('schemaVersion');
    expect(WhaleIslandDna.fromJson(withoutVersion), dna);
    // Rejects unknown schemaVersion or unknown enum wire ID.
    expect(WhaleIslandDna.fromJson({...json, 'schemaVersion': 2}), isNull);
    expect(WhaleIslandDna.fromJson({...json, 'theme': 'neon_cyber'}), isNull);
    expect(WhaleIslandDna.fromJson({...json}..remove('heroProp')), isNull);
    expect(WhaleIslandDna.fromJson('not-a-map'), isNull);
  });

  test('deterministic local seed preview produces stable DNA and SHA-256 hash', () {
    final a = WhaleIslandDna.previewFor(githubId: 4242, login: 'flyingfish');
    final b = WhaleIslandDna.previewFor(githubId: 4242, login: 'renamed_handle');
    final c = WhaleIslandDna.previewFor(githubId: 9999, login: 'other');
    expect(a, b);
    expect(a.dnaHash, b.dnaHash);
    expect(a.dnaHash, hasLength(64));
    expect(a, isNot(c));

    // Unauthenticated preview returns flagship default.
    expect(WhaleIslandDna.previewFor(), WhaleIslandDna.defaultPreview);
    // Login-only seed is case-insensitive.
    expect(WhaleIslandDna.previewFor(login: 'Alice'), WhaleIslandDna.previewFor(login: ' alice '));
  });

  test('random roaming generator varies from current cabin and serial formatting pads to 5 digits', () {
    final rng = Random(7);
    final base = WhaleIslandDna.defaultPreview;
    final roamed = WhaleIslandDna.random(rng: rng, differentFrom: base);
    expect(roamed, isNot(base));
    expect(roamed.theme, isNot(base.theme));

    expect(formatWhaleIslandSerial(1), 'NO. 00001');
    expect(formatWhaleIslandSerial(42), 'NO. 00042');
    expect(formatWhaleIslandSerial(123456), 'NO. 123456');

    final zhTags = base.summaryTags(english: false);
    final enTags = base.summaryTags(english: true);
    expect(zhTags, hasLength(4));
    expect(enTags, hasLength(4));
    expect(zhTags, isNot(enTags));
  });
}
