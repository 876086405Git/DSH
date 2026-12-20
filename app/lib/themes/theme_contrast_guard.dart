// WCAG 2.2 contrast guard for declarative ThemePacks (built-in, local, and plugin).
// Lives in themes/ (outside ui/) so state, mappers, and ThemeData builders can all share it.

import 'dart:math' as math;
import 'dart:ui' show Brightness, Color;

import 'accent.dart';
import 'oklch.dart';
import 'palette.dart';
import 'theme_pack.dart';

/// WCAG 1.4.3 minimum contrast ratio for normal body text.
const themeMinTextContrast = 4.5;

/// WCAG 1.4.11 minimum contrast ratio for UI components and graphical boundaries.
const themeMinUiContrast = 3.0;

const _lightMinSurfaceLuminance = 0.50;
const _darkMaxSurfaceLuminance = 0.15;

final _sanitizedCache = Expando<ThemePack>('sanitizedThemePack');

/// Alpha-blends [foregroundArgb] over opaque [backgroundArgb] (Porter-Duff src-over).
int flattenArgbOver(int foregroundArgb, int backgroundArgb) {
  final fa = (foregroundArgb >> 24) & 0xFF;
  if (fa == 0xFF) return foregroundArgb & 0xFFFFFFFF;
  final bg = backgroundArgb | 0xFF000000;
  if (fa == 0) return bg;
  final a = fa / 255.0;
  final inv = 1.0 - a;
  int ch(int shift) => (((foregroundArgb >> shift) & 0xFF) * a + ((bg >> shift) & 0xFF) * inv).round().clamp(0, 255);
  return (0xFF << 24) | (ch(16) << 16) | (ch(8) << 8) | ch(0);
}

/// WCAG 2.2 relative luminance on 8-bit sRGB channels (0.0..1.0).
double themeRelativeLuminance(int argb) {
  double ch(int shift) {
    final c = ((argb >> shift) & 0xFF) / 255.0;
    return c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * ch(16) + 0.7152 * ch(8) + 0.0722 * ch(0);
}

/// Exact WCAG 2.2 contrast ratio without rounding the threshold (4.499 never passes 4.5).
/// Translucent foregrounds are alpha-blended onto [backgroundArgb] first.
double themeContrastRatio(int foregroundArgb, int backgroundArgb) {
  final bg = backgroundArgb | 0xFF000000;
  final fg = flattenArgbOver(foregroundArgb, bg);
  final a = themeRelativeLuminance(fg);
  final b = themeRelativeLuminance(bg);
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

int _mixRgb(int fromArgb, int toRgb, double amount) {
  int ch(int shift) =>
      (((fromArgb >> shift) & 0xFF) * (1.0 - amount) + ((toRgb >> shift) & 0xFF) * amount).round().clamp(0, 255);
  return (0xFF << 24) | (ch(16) << 16) | (ch(8) << 8) | ch(0);
}

/// Adjusts [requestedArgb] until its contrast against [backgroundArgb] is at least [minRatio].
///
/// Already-passing colors are returned untouched. Otherwise:
/// 1. Searches OKLCH lightness (24 steps) preserving hue & chroma as far as sRGB gamut allows.
/// 2. Falls back to quantized sRGB search toward black/white (16 steps) so a solution always exists.
int ensureContrastArgb(
  int requestedArgb,
  int backgroundArgb, {
  double minRatio = themeMinTextContrast,
  bool? preferDark,
}) => ensureContrastAgainstAll(requestedArgb, [backgroundArgb], minRatio: minRatio, preferDark: preferDark);

/// Adjusts [requestedArgb] until its contrast against every background in [backgrounds]
/// reaches [minRatio]. Returns [requestedArgb] untouched when already compliant.
int ensureContrastAgainstAll(
  int requestedArgb,
  List<int> backgrounds, {
  double minRatio = themeMinTextContrast,
  bool? preferDark,
}) {
  if (backgrounds.isEmpty) return requestedArgb;
  final bgs = [for (final bg in backgrounds) bg | 0xFF000000];
  bool passesAll(int candidate) => bgs.every((bg) => themeContrastRatio(candidate, bg) >= minRatio);
  final opaque = requestedArgb | 0xFF000000;
  if (passesAll(opaque)) return requestedArgb;

  final origin = Oklch.fromColor(Color(opaque));
  final primaryBgLum = themeRelativeLuminance(bgs.first);
  final darkFirst = preferDark ?? (primaryBgLum >= 0.18);
  final directions = darkFirst ? const [0.0, 1.0] : const [1.0, 0.0];

  int? bestOklch;
  var bestDelta = double.infinity;
  for (final targetL in directions) {
    final pole = origin.copyWith(l: targetL).toColor().toARGB32();
    if (!passesAll(pole)) continue;
    var pass = targetL;
    var fail = origin.l;
    var passingArgb = pole;
    for (var step = 0; step < 24; step++) {
      final mid = (pass + fail) / 2.0;
      final candidate = origin.copyWith(l: mid).toColor().toARGB32();
      if (passesAll(candidate)) {
        pass = mid;
        passingArgb = candidate;
      } else {
        fail = mid;
      }
    }
    final delta = (pass - origin.l).abs();
    if (delta < bestDelta) {
      bestDelta = delta;
      bestOklch = passingArgb;
    }
  }
  if (bestOklch != null) return bestOklch;

  // Stage 2: sRGB monotone fallback toward black / white (16 steps, 8-bit verified).
  int? bestSrgb;
  var bestDist = 2.0;
  final poles = darkFirst ? const [0x000000, 0xFFFFFF] : const [0xFFFFFF, 0x000000];
  for (final pole in poles) {
    final poleArgb = 0xFF000000 | pole;
    if (!passesAll(poleArgb)) continue;
    var low = 0.0;
    var high = 1.0;
    var passingArgb = poleArgb;
    for (var step = 0; step < 16; step++) {
      final mid = (low + high) / 2.0;
      final candidate = _mixRgb(opaque, pole, mid);
      if (passesAll(candidate)) {
        high = mid;
        passingArgb = candidate;
      } else {
        low = mid;
      }
    }
    if (high < bestDist) {
      bestDist = high;
      bestSrgb = passingArgb;
    }
  }
  if (bestSrgb != null) return bestSrgb;

  // Contradictory light+dark backgrounds: guarantee contrast on the primary background first.
  if (bgs.length > 1) {
    return ensureContrastAgainstAll(requestedArgb, [bgs.first], minRatio: minRatio, preferDark: preferDark);
  }
  return themeContrastRatio(0xFF000000, bgs.first) >= themeContrastRatio(0xFFFFFFFF, bgs.first)
      ? 0xFF000000
      : 0xFFFFFFFF;
}

/// Ensures [surfaceArgb] matches the expected brightness polarity so a light theme
/// never paints an inverted dark backdrop (or vice versa).
int _guardSurfacePolarity(int surfaceArgb, {required bool isDark, required int fallbackArgb}) {
  final opaque = surfaceArgb | 0xFF000000;
  final lum = themeRelativeLuminance(opaque);
  if (!isDark && lum >= _lightMinSurfaceLuminance) return opaque;
  if (isDark && lum <= _darkMaxSurfaceLuminance) return opaque;

  final o = Oklch.fromColor(Color(opaque));
  final targetL = isDark ? 0.0 : 1.0;
  bool ok(int candidate) {
    final l = themeRelativeLuminance(candidate);
    return isDark ? l <= _darkMaxSurfaceLuminance : l >= _lightMinSurfaceLuminance;
  }

  final pole = o.copyWith(l: targetL).toColor().toARGB32();
  if (!ok(pole)) return fallbackArgb | 0xFF000000;
  var pass = targetL;
  var fail = o.l;
  var passingArgb = pole;
  for (var step = 0; step < 24; step++) {
    final mid = (pass + fail) / 2.0;
    final candidate = o.copyWith(l: mid).toColor().toARGB32();
    if (ok(candidate)) {
      pass = mid;
      passingArgb = candidate;
    } else {
      fail = mid;
    }
  }
  return passingArgb;
}

List<int> _unique(Iterable<int> values) {
  final seen = <int>{};
  return [
    for (final v in values)
      if (seen.add(v | 0xFF000000)) v | 0xFF000000,
  ];
}

int _guardAccentSeed(int seedArgb, {required bool isDark, required int surfaceArgb, required int onAccentArgb}) {
  final opaque = seedArgb | 0xFF000000;
  if (themeContrastRatio(opaque, surfaceArgb) >= themeMinUiContrast &&
      themeContrastRatio(onAccentArgb, opaque) >= themeMinTextContrast) {
    return opaque;
  }
  return AppAccent.guard(
    Oklch.fromColor(Color(opaque)),
    brightness: isDark ? Brightness.dark : Brightness.light,
    surface: Color(surfaceArgb | 0xFF000000),
    onAccent: Color(onAccentArgb | 0xFF000000),
  ).toARGB32();
}

ThemeColorOverrides _sanitizeModeOverrides(
  ThemeColorOverrides o, {
  required bool isDark,
  required NeutralTones neutrals,
  required AppAccent derived,
  required int seedArgb,
  required ThemeComponentSpec components,
}) {
  final baseSurface = (isDark ? neutrals.night : neutrals.mist).toARGB32();
  final baseTop = (isDark ? neutrals.nightTop : neutrals.mistTop).toARGB32();
  final baseBottom = (isDark ? neutrals.nightBottom : neutrals.mistBottom).toARGB32();
  final baseOnSurface = (isDark ? neutrals.paper : neutrals.ink).toARGB32();
  final baseOnSurfaceVariant = (isDark ? neutrals.paperMuted : neutrals.inkMuted).toARGB32();
  final baseTextTertiary = (isDark ? neutrals.paperFaint : neutrals.inkFaint).toARGB32();
  final baseOnPrimary = (isDark ? derived.onSeedDark : const Color(0xFFFFFFFF)).toARGB32();
  final basePrimaryContainer = (isDark ? derived.containerDark : derived.container).toARGB32();
  final baseOnPrimaryContainer = (isDark ? derived.onContainerDark : derived.onContainer).toARGB32();
  final baseUserBubble = (isDark ? derived.bubbleDark : derived.bubble).toARGB32();
  final baseOnUserBubble = baseOnSurface;
  final baseCodeWellBg = (isDark ? neutrals.codeWellDark : neutrals.codeWell).toARGB32();
  final baseCodeWellFg = baseOnSurface;

  final tokens = <String, int?>{
    for (final key in ThemeColorOverrides.tokenKeys) key: o[key],
  };

  // 1. Polarity guard for primary surfaces & backdrops.
  if (tokens['surface'] != null) {
    tokens['surface'] = _guardSurfacePolarity(tokens['surface']!, isDark: isDark, fallbackArgb: baseSurface);
  }
  if (tokens['backdropTop'] != null) {
    tokens['backdropTop'] = _guardSurfacePolarity(tokens['backdropTop']!, isDark: isDark, fallbackArgb: baseTop);
  }
  if (tokens['backdropBottom'] != null) {
    tokens['backdropBottom'] = _guardSurfacePolarity(
      tokens['backdropBottom']!,
      isDark: isDark,
      fallbackArgb: baseBottom,
    );
  }

  final effSurface = tokens['surface'] ?? baseSurface;
  final effTop = tokens['backdropTop'] ?? baseTop;
  final effBottom = tokens['backdropBottom'] ?? baseBottom;
  final effCard = tokens['cardFill'] != null ? flattenArgbOver(tokens['cardFill']!, effTop) : effSurface;
  final effChrome = tokens['chromeFill'] != null ? flattenArgbOver(tokens['chromeFill']!, effTop) : effSurface;
  final effSheet = tokens['sheetFill'] != null ? flattenArgbOver(tokens['sheetFill']!, effTop) : effSurface;

  final surfaceBgs = _unique([effSurface, effTop, effBottom, effCard]);
  final chromeBgs = _unique([effSurface, effTop, effBottom, effCard, effChrome, effSheet]);
  final cardBgs = _unique([effSurface, effCard]);

  // 2. Surface text tokens (4.5:1). Also guard unset defaults if custom surfaces broke them.
  final surfaceCustomized =
      tokens['surface'] != null ||
      tokens['backdropTop'] != null ||
      tokens['backdropBottom'] != null ||
      tokens['cardFill'] != null ||
      tokens['chromeFill'] != null ||
      tokens['sheetFill'] != null;

  if (tokens['onSurface'] != null) {
    tokens['onSurface'] = ensureContrastAgainstAll(
      tokens['onSurface']!,
      chromeBgs,
      minRatio: themeMinTextContrast,
      preferDark: !isDark,
    );
  } else if (surfaceCustomized && chromeBgs.any((bg) => themeContrastRatio(baseOnSurface, bg) < themeMinTextContrast)) {
    tokens['onSurface'] = ensureContrastAgainstAll(
      baseOnSurface,
      chromeBgs,
      minRatio: themeMinTextContrast,
      preferDark: !isDark,
    );
  }

  if (tokens['onSurfaceVariant'] != null) {
    tokens['onSurfaceVariant'] = ensureContrastAgainstAll(
      tokens['onSurfaceVariant']!,
      surfaceBgs,
      minRatio: themeMinTextContrast,
      preferDark: !isDark,
    );
  } else if (surfaceCustomized &&
      surfaceBgs.any((bg) => themeContrastRatio(baseOnSurfaceVariant, bg) < themeMinTextContrast)) {
    tokens['onSurfaceVariant'] = ensureContrastAgainstAll(
      baseOnSurfaceVariant,
      surfaceBgs,
      minRatio: themeMinTextContrast,
      preferDark: !isDark,
    );
  }

  if (tokens['textTertiary'] != null) {
    tokens['textTertiary'] = ensureContrastAgainstAll(
      tokens['textTertiary']!,
      cardBgs,
      minRatio: themeMinTextContrast,
      preferDark: !isDark,
    );
  } else if (surfaceCustomized &&
      cardBgs.any((bg) => themeContrastRatio(baseTextTertiary, bg) < themeMinTextContrast)) {
    tokens['textTertiary'] = ensureContrastAgainstAll(
      baseTextTertiary,
      cardBgs,
      minRatio: themeMinTextContrast,
      preferDark: !isDark,
    );
  }

  // 3. Primary & primaryContainer pairs (primary >= 3:1 on surface; on* >= 4.5:1 on container).
  if (tokens['primary'] != null) {
    tokens['primary'] = ensureContrastAgainstAll(
      tokens['primary']!,
      cardBgs,
      minRatio: themeMinUiContrast,
      preferDark: !isDark,
    );
  }
  final effPrimary = tokens['primary'] ?? seedArgb;
  if (tokens['onPrimary'] != null) {
    tokens['onPrimary'] = ensureContrastArgb(tokens['onPrimary']!, effPrimary, minRatio: themeMinTextContrast);
  } else if (tokens['primary'] != null && themeContrastRatio(baseOnPrimary, effPrimary) < themeMinTextContrast) {
    tokens['onPrimary'] = ensureContrastArgb(baseOnPrimary, effPrimary, minRatio: themeMinTextContrast);
  }

  final effPrimaryContainer = tokens['primaryContainer'] != null
      ? flattenArgbOver(tokens['primaryContainer']!, effSurface)
      : basePrimaryContainer;
  if (tokens['onPrimaryContainer'] != null) {
    tokens['onPrimaryContainer'] = ensureContrastArgb(
      tokens['onPrimaryContainer']!,
      effPrimaryContainer,
      minRatio: themeMinTextContrast,
    );
  } else if (tokens['primaryContainer'] != null &&
      themeContrastRatio(baseOnPrimaryContainer, effPrimaryContainer) < themeMinTextContrast) {
    tokens['onPrimaryContainer'] = ensureContrastArgb(
      baseOnPrimaryContainer,
      effPrimaryContainer,
      minRatio: themeMinTextContrast,
    );
  }

  // 4. User & assistant bubbles (4.5:1).
  final effUserBubble = tokens['userBubble'] != null
      ? flattenArgbOver(tokens['userBubble']!, effSurface)
      : baseUserBubble;
  if (tokens['onUserBubble'] != null) {
    tokens['onUserBubble'] = ensureContrastArgb(
      tokens['onUserBubble']!,
      effUserBubble,
      minRatio: themeMinTextContrast,
    );
  } else if (tokens['userBubble'] != null &&
      themeContrastRatio(baseOnUserBubble, effUserBubble) < themeMinTextContrast) {
    tokens['onUserBubble'] = ensureContrastArgb(baseOnUserBubble, effUserBubble, minRatio: themeMinTextContrast);
  }

  final effAssistantBubble = tokens['assistantBubble'] != null
      ? flattenArgbOver(tokens['assistantBubble']!, effSurface)
      : effSurface;
  final effOnSurface = tokens['onSurface'] ?? baseOnSurface;
  if (tokens['onAssistantBubble'] != null) {
    tokens['onAssistantBubble'] = ensureContrastArgb(
      tokens['onAssistantBubble']!,
      effAssistantBubble,
      minRatio: themeMinTextContrast,
    );
  } else if (tokens['assistantBubble'] != null &&
      themeContrastRatio(effOnSurface, effAssistantBubble) < themeMinTextContrast) {
    tokens['onAssistantBubble'] = ensureContrastArgb(
      effOnSurface,
      effAssistantBubble,
      minRatio: themeMinTextContrast,
    );
  }

  // 5. Code well, inline code, and syntax tokens (4.5:1 against their respective backgrounds).
  final effCodeWellBg = tokens['codeWellBg'] != null
      ? flattenArgbOver(tokens['codeWellBg']!, effSurface)
      : baseCodeWellBg;
  if (tokens['codeWellFg'] != null) {
    tokens['codeWellFg'] = ensureContrastArgb(tokens['codeWellFg']!, effCodeWellBg, minRatio: themeMinTextContrast);
  } else if (tokens['codeWellBg'] != null &&
      themeContrastRatio(baseCodeWellFg, effCodeWellBg) < themeMinTextContrast) {
    tokens['codeWellFg'] = ensureContrastArgb(baseCodeWellFg, effCodeWellBg, minRatio: themeMinTextContrast);
  }

  final effInlineCodeBg = tokens['inlineCodeBg'] != null
      ? flattenArgbOver(tokens['inlineCodeBg']!, effSurface)
      : effCodeWellBg;
  if (tokens['inlineCodeFg'] != null) {
    tokens['inlineCodeFg'] = ensureContrastArgb(
      tokens['inlineCodeFg']!,
      effInlineCodeBg,
      minRatio: themeMinTextContrast,
    );
  } else if (tokens['inlineCodeBg'] != null &&
      themeContrastRatio(effOnSurface, effInlineCodeBg) < themeMinTextContrast) {
    tokens['inlineCodeFg'] = ensureContrastArgb(effOnSurface, effInlineCodeBg, minRatio: themeMinTextContrast);
  }

  for (final syntaxKey in const [
    'syntaxKeyword',
    'syntaxString',
    'syntaxNumber',
    'syntaxComment',
    'syntaxFunction',
    'syntaxType',
  ]) {
    final value = tokens[syntaxKey];
    if (value != null) {
      tokens[syntaxKey] = ensureContrastArgb(value, effCodeWellBg, minRatio: themeMinTextContrast);
    }
  }

  // 6. Send button (UI >= 3:1 against composerFill/surface; label >= 4.5:1 on sendButton).
  final effComposerFill = tokens['composerFill'] != null
      ? flattenArgbOver(tokens['composerFill']!, effSurface)
      : effSurface;
  final sendButtonBgs = _unique([effComposerFill, effSurface]);
  if (tokens['sendButton'] != null) {
    tokens['sendButton'] = ensureContrastAgainstAll(
      tokens['sendButton']!,
      sendButtonBgs,
      minRatio: themeMinUiContrast,
      preferDark: !isDark,
    );
  }
  final effSendButton = tokens['sendButton'] ?? effPrimary;
  if (tokens['onSendButton'] != null) {
    tokens['onSendButton'] = ensureContrastArgb(
      tokens['onSendButton']!,
      effSendButton,
      minRatio: themeMinTextContrast,
    );
  } else if (tokens['sendButton'] != null && themeContrastRatio(baseOnPrimary, effSendButton) < themeMinTextContrast) {
    tokens['onSendButton'] = ensureContrastArgb(baseOnPrimary, effSendButton, minRatio: themeMinTextContrast);
  }

  // 7. Links, headings, and status text (4.5:1).
  final proseBgs = _unique([effSurface, effAssistantBubble, effCard]);
  for (final key in const ['link', 'heading']) {
    final value = tokens[key];
    if (value != null) {
      tokens[key] = ensureContrastAgainstAll(value, proseBgs, minRatio: themeMinTextContrast, preferDark: !isDark);
    }
  }
  for (final key in const ['success', 'warning', 'danger', 'info']) {
    final value = tokens[key];
    if (value != null) {
      tokens[key] = ensureContrastAgainstAll(value, cardBgs, minRatio: themeMinTextContrast, preferDark: !isDark);
    }
  }

  // 8. Non-text UI boundaries (3.0:1).
  if (tokens['outline'] != null) {
    tokens['outline'] = ensureContrastAgainstAll(
      tokens['outline']!,
      sendButtonBgs,
      minRatio: themeMinUiContrast,
      preferDark: !isDark,
    );
  }
  if (tokens['rule'] != null) {
    tokens['rule'] = ensureContrastArgb(tokens['rule']!, effSurface, minRatio: themeMinUiContrast, preferDark: !isDark);
  }
  if (tokens['composerBorder'] != null && components.composerStyle == ThemeComposerStyle.outlined) {
    tokens['composerBorder'] = ensureContrastArgb(
      tokens['composerBorder']!,
      effSurface,
      minRatio: themeMinUiContrast,
      preferDark: !isDark,
    );
  }

  // Preserve the exact instance when every token already met WCAG thresholds.
  var changed = false;
  for (final key in ThemeColorOverrides.tokenKeys) {
    if (tokens[key] != o[key]) {
      changed = true;
      break;
    }
  }
  if (!changed) return o;
  var rebuilt = o;
  for (final key in ThemeColorOverrides.tokenKeys) {
    if (tokens[key] != o[key]) {
      rebuilt = rebuilt.withToken(key, tokens[key]);
    }
  }
  return rebuilt;
}

/// Returns a WCAG-compliant copy of [pack] (4.5:1 text, 3:1 UI boundaries, polarity-safe surfaces).
///
/// Results are cached per [ThemePack] instance via [Expando]; packs whose tokens already
/// meet all thresholds are returned identically without allocation.
ThemePack sanitizeThemePackContrast(ThemePack pack) {
  final cached = _sanitizedCache[pack];
  if (cached != null) return cached;

  final p = pack.palette;
  final derived = AppAccent.derive(Color(p.seed), id: pack.id);
  final neutrals = NeutralTones.of(tintHue: p.tintHue ?? derived.tintHue, tintChroma: p.tintChroma);

  final lightSurface = p.light.surface != null
      ? _guardSurfacePolarity(p.light.surface!, isDark: false, fallbackArgb: neutrals.mist.toARGB32())
      : neutrals.mist.toARGB32();
  final darkSurface = p.dark.surface != null
      ? _guardSurfacePolarity(p.dark.surface!, isDark: true, fallbackArgb: neutrals.night.toARGB32())
      : neutrals.night.toARGB32();

  final safeSeed = _guardAccentSeed(
    p.seed,
    isDark: false,
    surfaceArgb: lightSurface,
    onAccentArgb: p.light.onPrimary ?? 0xFFFFFFFF,
  );
  final safeSeedDark = p.seedDark == null
      ? null
      : _guardAccentSeed(
          p.seedDark!,
          isDark: true,
          surfaceArgb: darkSurface,
          onAccentArgb: p.dark.onPrimary ?? derived.onSeedDark.toARGB32(),
        );

  final safeLight = _sanitizeModeOverrides(
    p.light,
    isDark: false,
    neutrals: neutrals,
    derived: derived,
    seedArgb: safeSeed,
    components: pack.components,
  );
  final safeDark = _sanitizeModeOverrides(
    p.dark,
    isDark: true,
    neutrals: neutrals,
    derived: derived,
    seedArgb: safeSeedDark ?? derived.seedDark.toARGB32(),
    components: pack.components,
  );

  final result = (safeSeed == p.seed && safeSeedDark == p.seedDark && identical(safeLight, p.light) && identical(safeDark, p.dark))
      ? pack
      : pack.copyWith(
          palette: p.copyWith(
            seed: safeSeed,
            seedDark: () => safeSeedDark,
            light: safeLight,
            dark: safeDark,
          ),
        );
  _sanitizedCache[pack] = result;
  if (!identical(result, pack)) {
    _sanitizedCache[result] = result;
  }
  return result;
}
