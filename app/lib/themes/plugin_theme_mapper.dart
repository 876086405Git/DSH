// Maps declarative plugin theme contributions (`contributes.themes`) into
// zero-asset, WCAG-guarded [ThemePack] instances with strict `plugin:<pkg>:<id>` IDs,
// plus a bounded cold-start snapshot codec for SharedPreferences.

import 'dart:convert';

import 'package:dsh_client/dsh_client.dart' show DshGoThemeContribution;

import '../plugins/native/native_model.dart' show NativeTheme;
import 'theme_contrast_guard.dart';
import 'theme_pack.dart';

/// Reserved prefix isolating plugin themes from built-in and `user-` theme IDs.
const pluginThemePrefix = 'plugin:';

/// SharedPreferences key holding the last sanitized plugin theme snapshot for cold start.
const pluginThemeCacheKey = 'appearance.plugin_theme_cache';

/// Maximum UTF-8 byte budget for a persisted cold-start plugin theme snapshot.
const pluginThemeCacheMaxBytes = 6 * 1024;

/// Only translucent container fills allow `#AARRGGBB`; all other 45 keys must be opaque `#RRGGBB`.
const _alphaColorKeys = {'cardFill', 'chromeFill', 'sheetFill'};

final _hex6Pattern = RegExp(r'^#[0-9a-fA-F]{6}$');
final _hex8Pattern = RegExp(r'^#[0-9a-fA-F]{8}$');

bool isPluginThemeId(String? id) => id != null && id.startsWith(pluginThemePrefix);

/// Builds the globally unique theme pack ID `plugin:<package>:<id>`.
String pluginThemeIdFor(String package, String id) => '$pluginThemePrefix$package:$id';

/// Parses `plugin:<package>:<id>` into its parts, or null if malformed.
({String package, String id})? parsePluginThemeId(String? qualifiedId) {
  if (qualifiedId == null || !qualifiedId.startsWith(pluginThemePrefix)) return null;
  final rest = qualifiedId.substring(pluginThemePrefix.length);
  final split = rest.indexOf(':');
  if (split <= 0 || split >= rest.length - 1) return null;
  final package = rest.substring(0, split);
  final id = rest.substring(split + 1);
  if (id.contains(':')) return null;
  return (package: package, id: id);
}

int? _parseOpaqueHex(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (!_hex6Pattern.hasMatch(trimmed)) return null;
  return parseThemeHexColor(trimmed);
}

int? _parseTokenHex(String key, String raw) {
  final trimmed = raw.trim();
  if (_hex6Pattern.hasMatch(trimmed)) return parseThemeHexColor(trimmed);
  if (_alphaColorKeys.contains(key) && _hex8Pattern.hasMatch(trimmed)) {
    return parseThemeHexColor(trimmed);
  }
  return null;
}

ThemeColorOverrides _mergeColors(ThemeColorOverrides base, Map<String, String> overrides) {
  if (overrides.isEmpty) return base;
  var result = base;
  for (final entry in overrides.entries) {
    if (!ThemeColorOverrides.tokenKeys.contains(entry.key)) continue;
    final parsed = _parseTokenHex(entry.key, entry.value);
    if (parsed != null) {
      result = result.withToken(entry.key, parsed);
    }
  }
  return result;
}

T _enumOf<T extends Enum>(Object? raw, List<T> values, T fallback) =>
    raw is String ? (values.asNameMap()[raw] ?? fallback) : fallback;

double? _boundedDouble(Object? raw, double min, double max) {
  if (raw is! num || !raw.isFinite) return null;
  return raw.toDouble().clamp(min, max);
}

/// Converts a plugin's [DshGoThemeContribution] into a zero-asset [ThemePack].
///
/// - Enforces `plugin:<package>:<id>` namespace so plugins can never shadow built-in or user packs.
/// - Inherits visual palette/surfaces/shapes/structural components when `extends` names a built-in pack,
///   while stripping any copy, avatars, or image assets to prevent UI spoofing.
/// - Runs [sanitizeThemePackContrast] by default so unreadable colors are auto-corrected.
ThemePack mapPluginThemeToPack({
  required String package,
  required DshGoThemeContribution contribution,
  String? pluginTitle,
  bool sanitize = true,
}) {
  final base = ThemePack.builtInById(contribution.extendsTheme);
  final basePalette = base?.palette ?? const ThemePaletteSpec();
  final baseSurfaces = (base?.surfaces ?? const ThemeSurfaceSpec()).copyWith(backdropImage: () => null);
  final baseShapes = base?.shapes ?? const ThemeShapeSpec();
  final baseComponents = (base?.components ?? const ThemeComponentSpec()).copyWith(
    userLabel: () => null,
    assistantLabel: () => null,
    assistantAvatar: () => null,
    userAvatar: () => null,
    composerHint: () => null,
  );
  // Built-in typography uses only built-in roles (system/serif/mono), zero custom font assets.
  final baseTypography = base?.typography ?? const ThemeTypographySpec();

  final palette = ThemePaletteSpec(
    seed: _parseOpaqueHex(contribution.seed) ?? basePalette.seed,
    seedDark: _parseOpaqueHex(contribution.seedDark) ?? basePalette.seedDark,
    tintHue: contribution.tintHue?.clamp(0.0, 360.0) ?? basePalette.tintHue,
    tintChroma: contribution.tintChroma?.clamp(0.0, 2.0) ?? basePalette.tintChroma,
    glowOpacity: contribution.glowOpacity?.clamp(0.0, 1.0) ?? basePalette.glowOpacity,
    light: _mergeColors(basePalette.light, contribution.light),
    dark: _mergeColors(basePalette.dark, contribution.dark),
  );

  final surfaceMap = contribution.surface;
  final surfaces = surfaceMap == null
      ? baseSurfaces
      : baseSurfaces.copyWith(
          preset: _enumOf(surfaceMap['preset'], ThemeSurfacePreset.values, baseSurfaces.preset),
          pattern: _enumOf(surfaceMap['pattern'], ThemeBackdropPattern.values, baseSurfaces.pattern),
          patternOpacity: _boundedDouble(surfaceMap['patternOpacity'], 0.0, 0.15) ?? baseSurfaces.patternOpacity,
          backdropGradient: _enumOf(
            surfaceMap['backdropGradient'],
            ThemeBackdropGradient.values,
            baseSurfaces.backdropGradient,
          ),
          glowLayout: _enumOf(surfaceMap['glowLayout'], ThemeGlowLayout.values, baseSurfaces.glowLayout),
          backdropImage: () => null,
        );

  final bubbleMap = contribution.bubble;
  final shapes = bubbleMap == null
      ? baseShapes
      : baseShapes.copyWith(
          cornerStyle: _enumOf(bubbleMap['cornerStyle'], ThemeCornerStyle.values, baseShapes.cornerStyle),
          bubbleCorners: _enumOf(bubbleMap['bubbleCorners'], ThemeBubbleCorners.values, baseShapes.bubbleCorners),
          bubbleRadius: bubbleMap.containsKey('corners')
              ? () => _boundedDouble(bubbleMap['corners'], 0.0, 36.0) ?? baseShapes.bubbleRadius
              : null,
        );

  final components = bubbleMap == null
      ? baseComponents
      : baseComponents.copyWith(
          userBubbleStyle: _enumOf(bubbleMap['userStyle'], ThemeUserBubbleStyle.values, baseComponents.userBubbleStyle),
          assistantStyle: _enumOf(bubbleMap['assistantStyle'], ThemeAssistantStyle.values, baseComponents.assistantStyle),
          headerStyle: _enumOf(bubbleMap['headerStyle'], ThemeHeaderStyle.values, baseComponents.headerStyle),
          composerStyle: _enumOf(bubbleMap['composerStyle'], ThemeComposerStyle.values, baseComponents.composerStyle),
          sendButtonStyle: _enumOf(
            bubbleMap['sendButtonStyle'],
            ThemeSendButtonStyle.values,
            baseComponents.sendButtonStyle,
          ),
          sendButtonShape: _enumOf(
            bubbleMap['sendButtonShape'],
            ThemeSendButtonShape.values,
            baseComponents.sendButtonShape,
          ),
          codeBlockStyle: _enumOf(bubbleMap['codeBlockStyle'], ThemeCodeBlockStyle.values, baseComponents.codeBlockStyle),
          turnDivider: _enumOf(bubbleMap['turnDivider'], ThemeTurnDivider.values, baseComponents.turnDivider),
          userLabel: () => null,
          assistantLabel: () => null,
          assistantAvatar: () => null,
          userAvatar: () => null,
          composerHint: () => null,
        );

  final pack = ThemePack(
    id: pluginThemeIdFor(package, contribution.id),
    name: contribution.label,
    description: contribution.description ?? '',
    author: (pluginTitle != null && pluginTitle.trim().isNotEmpty) ? pluginTitle.trim() : package,
    palette: palette,
    surfaces: surfaces,
    typography: baseTypography,
    shapes: shapes,
    components: components,
    emptyState: const ThemeEmptyStateSpec(),
  );
  return sanitize ? sanitizeThemePackContrast(pack) : pack;
}

/// Convenience mapper for a [NativeTheme] emitted by [nativeThemesProvider].
ThemePack themePackFromNativeTheme(NativeTheme theme, {bool sanitize = true}) => mapPluginThemeToPack(
  package: theme.package,
  contribution: theme.contribution,
  pluginTitle: theme.pluginTitle,
  sanitize: sanitize,
);

/// Encodes a sanitized plugin [ThemePack] into a compact cold-start JSON snapshot.
/// Returns null if [pack] is not a plugin theme or exceeds [pluginThemeCacheMaxBytes].
String? encodePluginThemeSnapshot(ThemePack pack) {
  if (!isPluginThemeId(pack.id)) return null;
  final safe = sanitizeThemePackContrast(pack);
  final json = <String, Object?>{
    'v': 1,
    'id': safe.id,
    'name': safe.name,
    if (safe.description.isNotEmpty) 'description': safe.description,
    if (safe.author != null && safe.author!.isNotEmpty) 'author': safe.author,
    'palette': safe.palette.toJson(),
    'surfaces': safe.surfaces.copyWith(backdropImage: () => null).toJson(),
    if (safe.typography.toJson().isNotEmpty && safe.typography.referencedFontFiles.isEmpty)
      'typography': safe.typography.toJson(),
    if (safe.shapes.toJson().isNotEmpty) 'shapes': safe.shapes.toJson(),
    if (safe.components.toJson().isNotEmpty)
      'components': safe.components
          .copyWith(
            userLabel: () => null,
            assistantLabel: () => null,
            assistantAvatar: () => null,
            userAvatar: () => null,
            composerHint: () => null,
          )
          .toJson(),
  };
  final encoded = jsonEncode(json);
  if (utf8.encode(encoded).length > pluginThemeCacheMaxBytes) return null;
  return encoded;
}

/// Restores a cold-start plugin theme snapshot for [expectedId], returning null if
/// missing, mismatched, malformed, oversized, or containing disallowed asset references.
ThemePack? decodePluginThemeSnapshot(String? raw, {required String expectedId}) {
  if (raw == null || raw.isEmpty || !isPluginThemeId(expectedId)) return null;
  if (utf8.encode(raw).length > pluginThemeCacheMaxBytes) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    if (decoded['v'] != 1) return null;
    final id = decoded['id'];
    final name = decoded['name'];
    if (id != expectedId || name is! String || name.trim().isEmpty) return null;
    final palette = ThemePaletteSpec.parse(decoded['palette']);
    final surfaces = ThemeSurfaceSpec.parse(decoded['surfaces']).copyWith(backdropImage: () => null);
    final typography = ThemeTypographySpec.parse(decoded['typography']);
    if (typography.referencedFontFiles.isNotEmpty) return null;
    final shapes = ThemeShapeSpec.parse(decoded['shapes']);
    final components = ThemeComponentSpec.parse(decoded['components']).copyWith(
      userLabel: () => null,
      assistantLabel: () => null,
      assistantAvatar: () => null,
      userAvatar: () => null,
      composerHint: () => null,
    );
    final description = decoded['description'] is String ? decoded['description'] as String : '';
    final author = decoded['author'] is String && (decoded['author'] as String).trim().isNotEmpty
        ? (decoded['author'] as String).trim()
        : null;
    return sanitizeThemePackContrast(
      ThemePack(
        id: id as String,
        name: name,
        description: description,
        author: author,
        palette: palette,
        surfaces: surfaces,
        typography: typography,
        shapes: shapes,
        components: components,
        emptyState: const ThemeEmptyStateSpec(),
      ),
    );
  } catch (_) {
    return null;
  }
}
