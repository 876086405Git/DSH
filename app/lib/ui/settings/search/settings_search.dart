// Settings search: one query against every page and row of the settings
// index and every 全部功能 card, in Chinese and English at once whatever the
// app's language, by title, synonyms (old names among them) and the way
// there.

import '../../../l10n/l10n.dart';
import '../../features/feature_catalog.dart' show FeatureItem, FeatureSection;
import '../index/spots.dart';

const _diacriticFold = <int, String>{
  0x00E0: 'a', 0x00E1: 'a', 0x00E2: 'a', 0x00E3: 'a', 0x00E4: 'a', 0x00E5: 'a', // àáâãäå
  0x00E7: 'c', // ç
  0x00E8: 'e', 0x00E9: 'e', 0x00EA: 'e', 0x00EB: 'e', // èéêë
  0x00EC: 'i', 0x00ED: 'i', 0x00EE: 'i', 0x00EF: 'i', // ìíîï
  0x00F1: 'n', // ñ
  0x00F2: 'o', 0x00F3: 'o', 0x00F4: 'o', 0x00F5: 'o', 0x00F6: 'o', // òóôõö
  0x00F9: 'u', 0x00FA: 'u', 0x00FB: 'u', 0x00FC: 'u', // ùúûü
  0x00FD: 'y', 0x00FF: 'y', // ýÿ
  0x0451: 'е', // Cyrillic ё -> е
};

/// Lower case, full-width forms folded to ASCII, Latin/Cyrillic diacritics
/// folded, no spaces: 「ＡＰＩ Key」 and 「apikey」, 「configuración」 and
/// 「configuracion」 read alike.
String normalizeQuery(String text) {
  final out = StringBuffer();
  for (final rune in text.runes) {
    var r = rune;
    if (r == 0x3000) continue; // ideographic space
    if (r >= 0x0300 && r <= 0x036F) continue; // combining diacritical marks
    if (r >= 0xFF01 && r <= 0xFF5E) r -= 0xFEE0;
    final c = String.fromCharCode(r);
    if (c.trim().isEmpty) continue;
    final lower = c.toLowerCase();
    if (lower.length == 1) {
      out.write(_diacriticFold[lower.codeUnitAt(0)] ?? lower);
    } else {
      out.write(lower);
    }
  }
  return out.toString();
}

/// How a query met an entry, best first.
enum SearchMatch {
  titleExact(100),
  titlePrefix(80),
  title(60),
  synonymExact(50),
  synonym(40),
  path(20);

  const SearchMatch(this.score);
  final int score;

  bool get bySynonym => this == synonymExact || this == synonym;
}

/// One result: a settings page or row, or a 全部功能 card.
class SearchHit {
  const SearchHit._({this.spot, this.feature, this.section, required this.match, required this.score, this.synonym});

  final SettingSpot? spot;
  final FeatureItem? feature;

  /// The 全部功能 group a [feature] sits in.
  final FeatureSection? section;
  final SearchMatch match;
  final int score;

  /// The synonym that matched, when the title didn't (shown after it).
  final String? synonym;

  bool get isFeature => feature != null;
}

/// The words an entry answers to in one language.
class _Words {
  _Words(String title, List<String> synonyms, String path)
    : title = normalizeQuery(title),
      synonyms = [for (final s in synonyms) (text: s.trim(), normalized: normalizeQuery(s))],
      path = normalizeQuery(path);

  final String title;
  final List<({String text, String normalized})> synonyms;
  final String path;
}

(SearchMatch, String?)? _best(String q, List<_Words> langs) {
  (SearchMatch, String?)? best;
  void take(SearchMatch m, [String? synonym]) {
    if (best == null || m.score > best!.$1.score) best = (m, synonym);
  }

  for (final w in langs) {
    final title = w.title;
    if (title == q) {
      take(SearchMatch.titleExact);
    } else if (title.startsWith(q)) {
      take(SearchMatch.titlePrefix);
    } else if (title.contains(q)) {
      take(SearchMatch.title);
    }
    for (final s in w.synonyms) {
      final n = s.normalized;
      if (n.isEmpty) continue;
      if (n == q) {
        take(SearchMatch.synonymExact, s.text);
      } else if (n.contains(q)) {
        take(SearchMatch.synonym, s.text);
      }
    }
    if (w.path.contains(q)) take(SearchMatch.path);
  }
  return best;
}

List<String> _split(String? list) => [
  for (final s in (list ?? '').split(','))
    if (s.trim().isNotEmpty) s.trim(),
];

/// At most this many results.
const searchLimit = 20;

/// The results for [query]: settings ([spots], pages and rows) and
/// 全部功能's cards ([features]), scored by how they matched plus how often
/// people come for them, best first, [searchLimit] at most. Matches in [zh]
/// and [en] alike. Without [androidFeatures], nothing that is Android's own
/// ([SettingsIndex.androidOnly]), nor a word for what is only there
/// ([SettingSpot.ohosKeywords]); with them, nothing that is HarmonyOS's own.
/// On [ios], Android's own that it has too stays ([SettingSpot.iosToo]) and
/// HarmonyOS's own stays out.
List<SearchHit> searchSettings(
  String query, {
  required Iterable<SettingSpot> spots,
  required List<FeatureSection> features,
  L10n? active,
  required L10n zh,
  required L10n en,
  bool androidFeatures = true,
  bool ios = false,
  bool desktop = false,
}) {
  if (normalizeQuery(query).isEmpty) return const [];
  return SettingsSearchIndex(
    spots: spots,
    features: features,
    active: active,
    zh: zh,
    en: en,
    androidFeatures: androidFeatures,
    ios: ios,
    desktop: desktop,
  ).search(query);
}

const _desktopHiddenPages = <SettingsPageId>{
  SettingsPageId.phone,
  SettingsPageId.phoneAppRules,
  SettingsPageId.phoneAlwaysAllow,
  SettingsPageId.phoneAndroidShell,
  SettingsPageId.phoneDnd,
  SettingsPageId.phoneSkills,
  SettingsPageId.phoneUnlocks,
  SettingsPageId.systemActions,
  SettingsPageId.linuxEnvironment,
  SettingsPageId.notifications,
  SettingsPageId.voice,
  SettingsPageId.voiceReading,
  SettingsPageId.background,
  SettingsPageId.systemAccess,
  SettingsPageId.engine,
};

bool _hiddenOnDesktop(SettingSpot spot) {
  if (_desktopHiddenPages.contains(spot.page)) return true;
  if (spot.opens case final opens? when _desktopHiddenPages.contains(opens)) return true;
  return spot.id == Spots.phoneFiles.id ||
      spot.id == Spots.permissionPhoneConfirm.id ||
      spot.id == Spots.webPhoneLayout.id ||
      spot.id == Spots.feelHaptics.id ||
      spot.id == Spots.feelStreamHaptics.id ||
      spot.id == Spots.quickPanel.id ||
      spot.id == Spots.petOutsideApp.id ||
      spot.id == Spots.petDisplayWhen.id ||
      spot.id == Spots.petOverlayFade.id ||
      spot.id == Spots.petOverlayShows.id ||
      spot.id == Spots.petOverlayFraming.id;
}

/// Resolved, normalized words for one catalog and platform. The page keeps
/// this until its plugin settings or feature catalog changes, so typing only
/// normalizes the query, not every title, synonym and path again.
class SettingsSearchIndex {
  SettingsSearchIndex({
    required Iterable<SettingSpot> spots,
    required List<FeatureSection> features,
    L10n? active,
    required L10n zh,
    required L10n en,
    bool androidFeatures = true,
    bool ios = false,
    bool desktop = false,
  }) {
    final harmony = !desktop && !androidFeatures && !ios;
    final catalogs = <L10n>[
      if (active != null && active.localeName != zh.localeName && active.localeName != en.localeName) active,
      zh,
      en,
    ];
    for (final spot in spots) {
      if (desktop && _hiddenOnDesktop(spot)) continue;
      if (!desktop && !androidFeatures && SettingsIndex.androidOnly(spot) && !(ios && spot.iosToo)) continue;
      if ((desktop || androidFeatures || ios) && spot.ohosOnly) continue;
      if (ios && spot.iosLacks) continue;
      _spots.add((
        spot: spot,
        langs: [
          for (final l in catalogs)
            _Words(spot.titleOn(harmony: harmony)(l), [
              ..._split((harmony ? spot.ohosKeywords ?? spot.keywords : spot.keywords)?.call(l)),
              ?spot.altTitle?.call(l),
            ], SettingsIndex.path(spot, l).join(' ')),
        ],
      ));
    }
    for (final section in features) {
      for (final item in section.items) {
        // Cards that open a settings page are found as that page.
        if (SettingsIndex.linkIds.contains(item.id)) continue;
        _features.add((
          item: item,
          section: section,
          langs: [
            for (final l in catalogs) _Words(item.titleIn(l), const [], section.titleIn(l)),
          ],
        ));
      }
    }
  }

  final _spots = <({SettingSpot spot, List<_Words> langs})>[];
  final _features = <({FeatureItem item, FeatureSection section, List<_Words> langs})>[];

  List<SearchHit> search(String query) {
    final q = normalizeQuery(query);
    if (q.isEmpty) return const [];
    final hits = <SearchHit>[];
    for (final entry in _spots) {
      final best = _best(q, entry.langs);
      if (best == null) continue;
      hits.add(
        SearchHit._(
          spot: entry.spot,
          match: best.$1,
          score: best.$1.score + entry.spot.freq.bonus,
          synonym: best.$1.bySynonym ? best.$2 : null,
        ),
      );
    }
    for (final entry in _features) {
      final best = _best(q, entry.langs);
      if (best == null) continue;
      hits.add(SearchHit._(feature: entry.item, section: entry.section, match: best.$1, score: best.$1.score));
    }
    // Stable: a tie keeps the index's order (pages before rows, the hub first).
    final order = {for (final (i, h) in hits.indexed) h: i};
    hits.sort((a, b) => b.score != a.score ? b.score.compareTo(a.score) : order[a]!.compareTo(order[b]!));
    return hits.take(searchLimit).toList();
  }
}
