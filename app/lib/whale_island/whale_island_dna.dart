// Deterministic procedural DNA model for the 3D Whale Island diorama ("鲸屿").
//
// All nine trait enums, wire IDs, order, and JSON field names are kept
// byte-for-byte identical with `tooling/whale-island/src/dna.js` and
// `services/share-worker/src/whale-island-dna.ts`.

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

const int whaleIslandDnaSchemaVersion = 1;

// l10n:keep-begin Pure-Dart bilingual trait labels for DNA tags and non-UI callers.
enum WhaleIslandTheme {
  creamStudio('cream_studio', '奶油画室', 'Cream Studio', 0xFF2B221E, 0xFFF3E2C7, 0xFFD9A76A),
  midnightGalaxy('midnight_galaxy', '星空观测站', 'Midnight Galaxy', 0xFF0E162B, 0xFF1F2D54, 0xFFD6B56E),
  forestLetter('forest_letter', '林间书屋', 'Forest Letter', 0xFF14231C, 0xFF294335, 0xFFCFA764),
  sunsetAmber('sunset_amber', '落日琥珀馆', 'Sunset Amber', 0xFF2B1816, 0xFF6B3626, 0xFFF0A860),
  deepseaCabin('deepsea_cabin', '深海木舱', 'Deepsea Cabin', 0xFF0B1C2B, 0xFF16384E, 0xFF6CC7D9),
  sakuraLoft('sakura_loft', '樱雾茶寮', 'Sakura Loft', 0xFF2B1C26, 0xFF5A374C, 0xFFF2B3C6);

  const WhaleIslandTheme(
    this.wireId,
    this.labelZh,
    this.labelEn,
    this.backdropArgb,
    this.ambientArgb,
    this.metalArgb,
  );

  final String wireId;
  final String labelZh;
  final String labelEn;
  final int backdropArgb;
  final int ambientArgb;
  final int metalArgb;

  String label({required bool english}) => english ? labelEn : labelZh;

  static WhaleIslandTheme? fromWire(Object? raw) {
    if (raw is! String) return null;
    for (final v in values) {
      if (v.wireId == raw) return v;
    }
    return null;
  }
}

enum WhaleIslandLayout {
  classicStudio('classic_studio', '经典书房', 'Classic Studio'),
  windowDesk('window_desk', '临窗书桌', 'Window Desk'),
  cozyLoft('cozy_loft', '暖阁客厅', 'Cozy Loft'),
  collectorGallery('collector_gallery', '藏品画廊', 'Collector Gallery');

  const WhaleIslandLayout(this.wireId, this.labelZh, this.labelEn);

  final String wireId;
  final String labelZh;
  final String labelEn;

  String label({required bool english}) => english ? labelEn : labelZh;

  static WhaleIslandLayout? fromWire(Object? raw) {
    if (raw is! String) return null;
    for (final v in values) {
      if (v.wireId == raw) return v;
    }
    return null;
  }
}

enum WhaleIslandWindowStyle {
  archedFrench('arched_french', '法式拱窗', 'Arched French'),
  portholeBrass('porthole_brass', '黄铜舷窗', 'Brass Porthole'),
  bayLattice('bay_lattice', '格栅飘窗', 'Bay Lattice');

  const WhaleIslandWindowStyle(this.wireId, this.labelZh, this.labelEn);

  final String wireId;
  final String labelZh;
  final String labelEn;

  String label({required bool english}) => english ? labelEn : labelZh;

  static WhaleIslandWindowStyle? fromWire(Object? raw) {
    if (raw is! String) return null;
    for (final v in values) {
      if (v.wireId == raw) return v;
    }
    return null;
  }
}

enum WhaleIslandWhalePalette {
  deepyRoyal('deepy_royal', '深海皇家蓝鲸', 'Deepy Royal', 0xFF3E6AE1, 0xFFF3F6FC),
  sakuraMochi('sakura_mochi', '樱花麻薯鲸', 'Sakura Mochi', 0xFFF2A7BE, 0xFFFFF6F8),
  matchaMint('matcha_mint', '抹茶薄荷鲸', 'Matcha Mint', 0xFF83BFA0, 0xFFF4FBF7),
  taroLavender('taro_lavender', '芋泥薰衣草鲸', 'Taro Lavender', 0xFFA896E6, 0xFFF7F4FF),
  honeyButter('honey_butter', '蜂蜜奶油鲸', 'Honey Butter', 0xFFEBC173, 0xFFFFFAF0),
  glacierCyan('glacier_cyan', '冰川晴蓝鲸', 'Glacier Cyan', 0xFF6BC4DB, 0xFFF2FBFE),
  midnightInk('midnight_ink', '星夜墨蓝鲸', 'Midnight Ink', 0xFF2D3C63, 0xFFECF1FA),
  peachSunset('peach_sunset', '白桃晚霞鲸', 'Peach Sunset', 0xFFF19D7E, 0xFFFFF6F2);

  const WhaleIslandWhalePalette(this.wireId, this.labelZh, this.labelEn, this.bodyArgb, this.bellyArgb);

  final String wireId;
  final String labelZh;
  final String labelEn;
  final int bodyArgb;
  final int bellyArgb;

  String label({required bool english}) => english ? labelEn : labelZh;

  static WhaleIslandWhalePalette? fromWire(Object? raw) {
    if (raw is! String) return null;
    for (final v in values) {
      if (v.wireId == raw) return v;
    }
    return null;
  }
}

enum WhaleIslandWhaleAccessory {
  starryCap('starry_cap', '星星睡帽', 'Starry Cap'),
  goldCrown('gold_crown', '鎏金小王冠', 'Gold Crown'),
  beretArtist('beret_artist', '画家贝雷帽', 'Artist Beret'),
  sproutLeaf('sprout_leaf', '嫩芽小叶', 'Sprout Leaf'),
  sleepMask('sleep_mask', '云朵眼罩', 'Sleep Mask');

  const WhaleIslandWhaleAccessory(this.wireId, this.labelZh, this.labelEn);

  final String wireId;
  final String labelZh;
  final String labelEn;

  String label({required bool english}) => english ? labelEn : labelZh;

  static WhaleIslandWhaleAccessory? fromWire(Object? raw) {
    if (raw is! String) return null;
    for (final v in values) {
      if (v.wireId == raw) return v;
    }
    return null;
  }
}

enum WhaleIslandAccentPalette {
  terracottaOat('terracotta_oat', '陶土燕麦', 'Terracotta Oat', 0xFFC96D4B),
  emeraldBrass('emerald_brass', '祖母绿黄铜', 'Emerald Brass', 0xFF2E8B6E),
  nordicCobalt('nordic_cobalt', '北欧钴蓝', 'Nordic Cobalt', 0xFF3E66B5),
  dustyRose('dusty_rose', '烟粉玫瑰', 'Dusty Rose', 0xFFC47A8A),
  mustardWalnut('mustard_walnut', '芥末胡桃', 'Mustard Walnut', 0xFFD19A36),
  sageLinen('sage_linen', '鼠尾草亚麻', 'Sage Linen', 0xFF7B9B82);

  const WhaleIslandAccentPalette(this.wireId, this.labelZh, this.labelEn, this.accentArgb);

  final String wireId;
  final String labelZh;
  final String labelEn;
  final int accentArgb;

  String label({required bool english}) => english ? labelEn : labelZh;

  static WhaleIslandAccentPalette? fromWire(Object? raw) {
    if (raw is! String) return null;
    for (final v in values) {
      if (v.wireId == raw) return v;
    }
    return null;
  }
}

enum WhaleIslandPlantStyle {
  monstera('monstera', '龟背竹', 'Monstera'),
  fiddleCactus('fiddle_cactus', '琴叶榕仙人掌', 'Fiddle Cactus'),
  oliveTree('olive_tree', '橄榄盆栽', 'Olive Tree'),
  bonsaiPine('bonsai_pine', '松柏盆景', 'Bonsai Pine');

  const WhaleIslandPlantStyle(this.wireId, this.labelZh, this.labelEn);

  final String wireId;
  final String labelZh;
  final String labelEn;

  String label({required bool english}) => english ? labelEn : labelZh;

  static WhaleIslandPlantStyle? fromWire(Object? raw) {
    if (raw is! String) return null;
    for (final v in values) {
      if (v.wireId == raw) return v;
    }
    return null;
  }
}

enum WhaleIslandHeroProp {
  vinylTurntable('vinyl_turntable', '黑胶唱机', 'Vinyl Turntable'),
  brassTelescope('brass_telescope', '黄铜望远镜', 'Brass Telescope'),
  shipBottle('ship_bottle', '玻璃瓶帆船', 'Ship in a Bottle'),
  retroArcade('retro_arcade', '复古迷你街机', 'Retro Arcade');

  const WhaleIslandHeroProp(this.wireId, this.labelZh, this.labelEn);

  final String wireId;
  final String labelZh;
  final String labelEn;

  String label({required bool english}) => english ? labelEn : labelZh;

  static WhaleIslandHeroProp? fromWire(Object? raw) {
    if (raw is! String) return null;
    for (final v in values) {
      if (v.wireId == raw) return v;
    }
    return null;
  }
}

enum WhaleIslandMood {
  night('night', '深夜', 'Night'),
  sunset('sunset', '落日', 'Sunset'),
  morning('morning', '清晨', 'Morning');

  const WhaleIslandMood(this.wireId, this.labelZh, this.labelEn);

  final String wireId;
  final String labelZh;
  final String labelEn;

  String label({required bool english}) => english ? labelEn : labelZh;

  static WhaleIslandMood? fromWire(Object? raw) {
    if (raw is! String) return null;
    for (final v in values) {
      if (v.wireId == raw) return v;
    }
    return null;
  }
}
// l10n:keep-end

/// Formats a claimed sequential number as `NO. 00042` (widening naturally past 99999).
String formatWhaleIslandSerial(int serialNo) => 'NO. ${serialNo.toString().padLeft(5, '0')}';

/// Immutable 9-dimensional DNA specification of a Whale Island cabin.
class WhaleIslandDna {
  const WhaleIslandDna({
    this.schemaVersion = whaleIslandDnaSchemaVersion,
    required this.theme,
    required this.layout,
    required this.windowStyle,
    required this.whalePalette,
    required this.whaleAccessory,
    required this.accentPalette,
    required this.plantStyle,
    required this.heroProp,
    required this.defaultMood,
  });

  /// Flagship preview cabin shown before the person connects GitHub or claims.
  static const defaultPreview = WhaleIslandDna(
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

  final int schemaVersion;
  final WhaleIslandTheme theme;
  final WhaleIslandLayout layout;
  final WhaleIslandWindowStyle windowStyle;
  final WhaleIslandWhalePalette whalePalette;
  final WhaleIslandWhaleAccessory whaleAccessory;
  final WhaleIslandAccentPalette accentPalette;
  final WhaleIslandPlantStyle plantStyle;
  final WhaleIslandHeroProp heroProp;
  final WhaleIslandMood defaultMood;

  /// Canonical ordered tuple string used to derive [dnaHash].
  String get canonicalSpec => [
    'v$schemaVersion',
    theme.wireId,
    layout.wireId,
    windowStyle.wireId,
    whalePalette.wireId,
    whaleAccessory.wireId,
    accentPalette.wireId,
    plantStyle.wireId,
    heroProp.wireId,
    defaultMood.wireId,
  ].join('|');

  /// Deterministic SHA-256 fingerprint of this exact 9-trait combination.
  String get dnaHash => sha256.convert(utf8.encode(canonicalSpec)).toString();

  /// Concise four-trait summary for cards and HUD pills (Theme, Layout, Whale, Hero Prop).
  List<String> summaryTags({required bool english}) => [
    theme.label(english: english),
    layout.label(english: english),
    whalePalette.label(english: english),
    heroProp.label(english: english),
  ];

  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'theme': theme.wireId,
    'layout': layout.wireId,
    'windowStyle': windowStyle.wireId,
    'whalePalette': whalePalette.wireId,
    'whaleAccessory': whaleAccessory.wireId,
    'accentPalette': accentPalette.wireId,
    'plantStyle': plantStyle.wireId,
    'heroProp': heroProp.wireId,
    'defaultMood': defaultMood.wireId,
  };

  static WhaleIslandDna? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final versionRaw = raw['schemaVersion'];
    if (versionRaw != null && versionRaw != whaleIslandDnaSchemaVersion) return null;
    final theme = WhaleIslandTheme.fromWire(raw['theme']);
    final layout = WhaleIslandLayout.fromWire(raw['layout']);
    final windowStyle = WhaleIslandWindowStyle.fromWire(raw['windowStyle']);
    final whalePalette = WhaleIslandWhalePalette.fromWire(raw['whalePalette']);
    final whaleAccessory = WhaleIslandWhaleAccessory.fromWire(raw['whaleAccessory']);
    final accentPalette = WhaleIslandAccentPalette.fromWire(raw['accentPalette']);
    final plantStyle = WhaleIslandPlantStyle.fromWire(raw['plantStyle']);
    final heroProp = WhaleIslandHeroProp.fromWire(raw['heroProp']);
    final defaultMood = WhaleIslandMood.fromWire(raw['defaultMood']);
    if (theme == null ||
        layout == null ||
        windowStyle == null ||
        whalePalette == null ||
        whaleAccessory == null ||
        accentPalette == null ||
        plantStyle == null ||
        heroProp == null ||
        defaultMood == null) {
      return null;
    }
    return WhaleIslandDna(
      theme: theme,
      layout: layout,
      windowStyle: windowStyle,
      whalePalette: whalePalette,
      whaleAccessory: whaleAccessory,
      accentPalette: accentPalette,
      plantStyle: plantStyle,
      heroProp: heroProp,
      defaultMood: defaultMood,
    );
  }

  /// Deterministically maps an arbitrary seed string onto a valid DNA cabin via SHA-256.
  static WhaleIslandDna fromSeed(String seed) {
    final digest = sha256.convert(utf8.encode('dsh-whale-island-v1:$seed')).bytes;
    int slot(int index, int modulo) {
      final offset = index * 2;
      final value = (digest[offset] << 8) | digest[offset + 1];
      return value % modulo;
    }

    return WhaleIslandDna(
      theme: WhaleIslandTheme.values[slot(0, WhaleIslandTheme.values.length)],
      layout: WhaleIslandLayout.values[slot(1, WhaleIslandLayout.values.length)],
      windowStyle: WhaleIslandWindowStyle.values[slot(2, WhaleIslandWindowStyle.values.length)],
      whalePalette: WhaleIslandWhalePalette.values[slot(3, WhaleIslandWhalePalette.values.length)],
      whaleAccessory: WhaleIslandWhaleAccessory.values[slot(4, WhaleIslandWhaleAccessory.values.length)],
      accentPalette: WhaleIslandAccentPalette.values[slot(5, WhaleIslandAccentPalette.values.length)],
      plantStyle: WhaleIslandPlantStyle.values[slot(6, WhaleIslandPlantStyle.values.length)],
      heroProp: WhaleIslandHeroProp.values[slot(7, WhaleIslandHeroProp.values.length)],
      defaultMood: WhaleIslandMood.values[slot(8, WhaleIslandMood.values.length)],
    );
  }

  /// Consistent offline preview cabin for a person before server claim locks authoritative DNA.
  static WhaleIslandDna previewFor({int? githubId, String? login}) {
    if (githubId != null && githubId > 0) return fromSeed('gh:$githubId');
    final trimmed = login?.trim().toLowerCase();
    if (trimmed != null && trimmed.isNotEmpty) return fromSeed('login:$trimmed');
    return defaultPreview;
  }

  /// Generates a random valid cabin for temporary roaming preview.
  static WhaleIslandDna random({Random? rng, WhaleIslandDna? differentFrom}) {
    final random = rng ?? Random();
    for (var attempt = 0; attempt < 6; attempt++) {
      final candidate = WhaleIslandDna(
        theme: WhaleIslandTheme.values[random.nextInt(WhaleIslandTheme.values.length)],
        layout: WhaleIslandLayout.values[random.nextInt(WhaleIslandLayout.values.length)],
        windowStyle: WhaleIslandWindowStyle.values[random.nextInt(WhaleIslandWindowStyle.values.length)],
        whalePalette: WhaleIslandWhalePalette.values[random.nextInt(WhaleIslandWhalePalette.values.length)],
        whaleAccessory: WhaleIslandWhaleAccessory.values[random.nextInt(WhaleIslandWhaleAccessory.values.length)],
        accentPalette: WhaleIslandAccentPalette.values[random.nextInt(WhaleIslandAccentPalette.values.length)],
        plantStyle: WhaleIslandPlantStyle.values[random.nextInt(WhaleIslandPlantStyle.values.length)],
        heroProp: WhaleIslandHeroProp.values[random.nextInt(WhaleIslandHeroProp.values.length)],
        defaultMood: WhaleIslandMood.values[random.nextInt(WhaleIslandMood.values.length)],
      );
      if (differentFrom == null ||
          (candidate.theme != differentFrom.theme && candidate.whalePalette != differentFrom.whalePalette)) {
        return candidate;
      }
    }
    return WhaleIslandDna(
      theme: WhaleIslandTheme.values[(differentFrom!.theme.index + 1) % WhaleIslandTheme.values.length],
      layout: WhaleIslandLayout.values[(differentFrom.layout.index + 1) % WhaleIslandLayout.values.length],
      windowStyle: WhaleIslandWindowStyle.values[random.nextInt(WhaleIslandWindowStyle.values.length)],
      whalePalette: WhaleIslandWhalePalette.values[
          (differentFrom.whalePalette.index + 1) % WhaleIslandWhalePalette.values.length],
      whaleAccessory: WhaleIslandWhaleAccessory.values[random.nextInt(WhaleIslandWhaleAccessory.values.length)],
      accentPalette: WhaleIslandAccentPalette.values[random.nextInt(WhaleIslandAccentPalette.values.length)],
      plantStyle: WhaleIslandPlantStyle.values[random.nextInt(WhaleIslandPlantStyle.values.length)],
      heroProp: WhaleIslandHeroProp.values[random.nextInt(WhaleIslandHeroProp.values.length)],
      defaultMood: WhaleIslandMood.values[random.nextInt(WhaleIslandMood.values.length)],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WhaleIslandDna &&
      other.schemaVersion == schemaVersion &&
      other.theme == theme &&
      other.layout == layout &&
      other.windowStyle == windowStyle &&
      other.whalePalette == whalePalette &&
      other.whaleAccessory == whaleAccessory &&
      other.accentPalette == accentPalette &&
      other.plantStyle == plantStyle &&
      other.heroProp == heroProp &&
      other.defaultMood == defaultMood;

  @override
  int get hashCode => Object.hash(
    schemaVersion,
    theme,
    layout,
    windowStyle,
    whalePalette,
    whaleAccessory,
    accentPalette,
    plantStyle,
    heroProp,
    defaultMood,
  );
}
