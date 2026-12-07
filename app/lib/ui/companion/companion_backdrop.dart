// Companion room theming and customizable backdrop canvas: replaces the legacy
// hard-coded deep blue with adaptive OKLCH-derived glass surfaces, curated mood
// scenes, classic ocean atmosphere, and user-selected custom backdrop images.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../companion/companion_appearance.dart';
import '../theme/accent.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/surfaces.dart';

/// Resolves [CompanionAppearance.accent] into a concrete [AppAccent] in the UI
/// layer so `lib/companion/` stays decoupled from `lib/ui/`.
extension CompanionAppearanceAccentX on CompanionAppearance {
  AppAccent resolveAccent(AppAccent appAccent) => switch (accent) {
    CompanionAccentChoice.follow => appAccent,
    CompanionAccentChoice.mist => AppAccent.mist,
    CompanionAccentChoice.daiqing => AppAccent.daiqing,
    CompanionAccentChoice.dusk => AppAccent.dusk,
    CompanionAccentChoice.turquoise => AppAccent.turquoise,
    CompanionAccentChoice.amber => AppAccent.amber,
    CompanionAccentChoice.graphite => AppAccent.graphite,
    CompanionAccentChoice.custom => AppAccent.derive(AppAccent.hueColor(customHue % 360)),
  };
}

/// Cached companion themes keyed by visual parameters so 30fps reply streaming
/// never forces ThemeData churn down the subtree.
final _roomThemes = <(AppAccent, Brightness, bool, bool, CompanionBackdropKind, CompanionScenePreset), ThemeData>{};

/// Builds the [ThemeData] for 伙伴小屋 according to [appearance], the host app's
/// [appAccent], [blur], and [fluid] settings, and the device's [platformBrightness].
ThemeData companionRoomTheme({
  required CompanionAppearance appearance,
  required AppAccent appAccent,
  required Brightness platformBrightness,
  required bool blur,
  required bool fluid,
}) {
  final accent = appearance.resolveAccent(appAccent);
  final brightness = appearance.resolveBrightness(platformBrightness);
  final key = (accent, brightness, blur, fluid, appearance.backdrop, appearance.scene);
  if (_roomThemes.length > 16) _roomThemes.clear();
  return _roomThemes.putIfAbsent(key, () {
    final base = brightness == Brightness.dark
        ? buildDarkTheme(accent: accent, glassBlur: blur, fluid: fluid)
        : buildLightTheme(accent: accent, glassBlur: blur, fluid: fluid);
    return base.copyWith(
      extensions: [
        for (final extension in base.extensions.values)
          if (extension is DshSurfaces)
            companionRoomSurfaces(
              extension,
              brightness: brightness,
              water: appearance.backdrop == CompanionBackdropKind.water,
              scene: appearance.backdrop == CompanionBackdropKind.scene ? appearance.scene : null,
            )
          else
            extension,
      ],
    );
  });
}

/// Refines [base] surfaces for floating controls, cards, and subpages inside
/// 伙伴小屋. Honors both dark and light modes and adapts cleanly to any accent.
DshSurfaces companionRoomSurfaces(
  DshSurfaces base, {
  required Brightness brightness,
  bool water = false,
  CompanionScenePreset? scene,
}) {
  final dark = brightness == Brightness.dark;
  const white = Color(0xFFFFFFFF);
  if (water) {
    // Refined deep midnight sea: desaturated and calm compared to the legacy blue.
    const deepTop = Color(0xFF0E253C);
    const deepBottom = Color(0xFF06111F);
    const smokeSea = Color(0xFF102840);
    const sheetSea = Color(0xFF0A1B2E);
    return base.copyWith(
      backdropTop: deepTop,
      backdropBottom: deepBottom,
      glowPrimary: const Color(0x303690C8),
      glowSecondary: const Color(0x203CA39A),
      chrome: base.chrome.copyWith(
        fill: smokeSea.withValues(alpha: 0.68),
        fallbackFill: smokeSea.withValues(alpha: 0.94),
        hairline: white.withValues(alpha: 0.12),
        rim: white.withValues(alpha: 0.22),
        blurSigma: 20,
        saturation: 1.25,
        shadows: const [
          BoxShadow(color: Color(0x33000814), blurRadius: 24, offset: Offset(0, 8)),
          BoxShadow(color: Color(0x1E000814), blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
      sheet: base.sheet.copyWith(
        fill: sheetSea.withValues(alpha: 0.88),
        fallbackFill: sheetSea,
        hairline: white.withValues(alpha: 0.11),
        rim: white.withValues(alpha: 0.18),
        blurSigma: 26,
        saturation: 1.25,
      ),
      card: base.card.copyWith(
        fill: white.withValues(alpha: 0.065),
        fallbackFill: const Color(0xFF10243A),
        hairline: white.withValues(alpha: 0.10),
        rim: white.withValues(alpha: 0.14),
      ),
      pill: base.pill.copyWith(
        fill: white.withValues(alpha: 0.08),
        fallbackFill: const Color(0xFF142B43),
        hairline: white.withValues(alpha: 0.11),
        rim: white.withValues(alpha: 0.16),
      ),
    );
  }

  final scenePalette = scene == null
      ? null
      : _paletteFor(
          appearance: CompanionAppearance(backdrop: CompanionBackdropKind.scene, scene: scene),
          surfaces: base,
          brightness: brightness,
        );

  final n = NeutralTones.forAccent(base.accent);
  if (dark) {
    return base.copyWith(
      backdropTop: scenePalette?.top,
      backdropBottom: scenePalette?.bottom,
      glowPrimary: scenePalette?.glowA,
      glowSecondary: scenePalette?.glowB,
      chrome: base.chrome.copyWith(
        fill: n.smoke.withValues(alpha: 0.68),
        fallbackFill: n.smoke.withValues(alpha: 0.94),
        hairline: white.withValues(alpha: 0.11),
        rim: white.withValues(alpha: 0.20),
        blurSigma: 20,
        saturation: 1.25,
        shadows: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.34), blurRadius: 24, offset: const Offset(0, 8)),
          BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 4, offset: const Offset(0, 1)),
        ],
      ),
      sheet: base.sheet.copyWith(
        fill: n.sheetDark.withValues(alpha: 0.88),
        fallbackFill: n.sheetDark,
        hairline: white.withValues(alpha: 0.10),
        rim: white.withValues(alpha: 0.16),
        blurSigma: 26,
      ),
      card: base.card.copyWith(
        fill: white.withValues(alpha: 0.065),
        fallbackFill: Color.lerp(n.nightTop, white, 0.08)!,
        hairline: white.withValues(alpha: 0.10),
        rim: white.withValues(alpha: 0.14),
      ),
      pill: base.pill.copyWith(
        fill: white.withValues(alpha: 0.08),
        fallbackFill: Color.lerp(n.nightTop, white, 0.10)!,
        hairline: white.withValues(alpha: 0.11),
        rim: white.withValues(alpha: 0.15),
      ),
    );
  }

  final ink = n.shadowInk;
  return base.copyWith(
    backdropTop: scenePalette?.top,
    backdropBottom: scenePalette?.bottom,
    glowPrimary: scenePalette?.glowA,
    glowSecondary: scenePalette?.glowB,
    chrome: base.chrome.copyWith(
      fill: white.withValues(alpha: 0.76),
      fallbackFill: n.mistLowest.withValues(alpha: 0.96),
      hairline: ink.withValues(alpha: 0.09),
      rim: white.withValues(alpha: 0.92),
      blurSigma: 20,
      saturation: 1.32,
      shadows: [
        BoxShadow(color: ink.withValues(alpha: 0.09), blurRadius: 24, offset: const Offset(0, 8)),
        BoxShadow(color: ink.withValues(alpha: 0.05), blurRadius: 4, offset: const Offset(0, 1)),
      ],
    ),
    sheet: base.sheet.copyWith(
      fill: n.mistLow.withValues(alpha: 0.88),
      fallbackFill: n.mistLow,
      hairline: ink.withValues(alpha: 0.08),
      rim: white.withValues(alpha: 0.94),
    ),
    card: base.card.copyWith(
      fill: white.withValues(alpha: 0.72),
      fallbackFill: white.withValues(alpha: 0.86),
      hairline: ink.withValues(alpha: 0.075),
      rim: white.withValues(alpha: 0.88),
    ),
    pill: base.pill.copyWith(
      fill: white.withValues(alpha: 0.66),
      fallbackFill: white.withValues(alpha: 0.82),
      hairline: ink.withValues(alpha: 0.08),
      rim: white.withValues(alpha: 0.88),
    ),
  );
}

/// High-legibility glass for floating dialogue cards, composer, and invitation
/// cards over the live stage or custom wallpaper.
GlassStyle companionCardGlass(BuildContext context) {
  final theme = Theme.of(context);
  final surfaces = DshSurfaces.of(context);
  final dark = theme.brightness == Brightness.dark;
  final sheet = surfaces.glass(GlassTier.sheet);
  if (dark) {
    final base = Color.lerp(surfaces.backdropBottom, surfaces.chrome.fallbackFill, 0.55)!;
    return sheet.copyWith(
      fill: base.withValues(alpha: 0.78),
      fallbackFill: base.withValues(alpha: 0.95),
      hairline: Colors.white.withValues(alpha: 0.13),
      rim: Colors.white.withValues(alpha: 0.24),
      blurSigma: 24,
      saturation: 1.3,
      shadows: [
        BoxShadow(color: Colors.black.withValues(alpha: 0.32), blurRadius: 28, offset: const Offset(0, 10)),
        BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 5, offset: const Offset(0, 2)),
      ],
    );
  }
  return sheet.copyWith(
    fill: Colors.white.withValues(alpha: 0.82),
    fallbackFill: Colors.white.withValues(alpha: 0.96),
    hairline: theme.colorScheme.onSurface.withValues(alpha: 0.08),
    rim: Colors.white.withValues(alpha: 0.96),
    blurSigma: 24,
    saturation: 1.35,
    shadows: [
      BoxShadow(color: theme.colorScheme.shadow.withValues(alpha: 0.10), blurRadius: 24, offset: const Offset(0, 8)),
      BoxShadow(color: theme.colorScheme.shadow.withValues(alpha: 0.05), blurRadius: 4, offset: const Offset(0, 1)),
    ],
  );
}

/// Palette definition for each curated atmosphere backdrop.
class _ScenePalette {
  const _ScenePalette({
    required this.top,
    required this.mid,
    required this.bottom,
    required this.glowA,
    required this.glowB,
    required this.glowC,
    required this.mote,
    this.centerA = const Alignment(0.72, -0.78),
    this.centerB = const Alignment(-0.78, 0.58),
    this.centerC = const Alignment(0.10, -0.18),
  });

  final Color top;
  final Color mid;
  final Color bottom;
  final Color glowA;
  final Color glowB;
  final Color glowC;
  final Color mote;
  final Alignment centerA;
  final Alignment centerB;
  final Alignment centerC;

  static _ScenePalette lerp(_ScenePalette a, _ScenePalette b, double t) => _ScenePalette(
    top: Color.lerp(a.top, b.top, t)!,
    mid: Color.lerp(a.mid, b.mid, t)!,
    bottom: Color.lerp(a.bottom, b.bottom, t)!,
    glowA: Color.lerp(a.glowA, b.glowA, t)!,
    glowB: Color.lerp(a.glowB, b.glowB, t)!,
    glowC: Color.lerp(a.glowC, b.glowC, t)!,
    mote: Color.lerp(a.mote, b.mote, t)!,
    centerA: Alignment.lerp(a.centerA, b.centerA, t)!,
    centerB: Alignment.lerp(a.centerB, b.centerB, t)!,
    centerC: Alignment.lerp(a.centerC, b.centerC, t)!,
  );

  @override
  bool operator ==(Object other) =>
      other is _ScenePalette &&
      other.top == top &&
      other.mid == mid &&
      other.bottom == bottom &&
      other.glowA == glowA &&
      other.glowB == glowB &&
      other.glowC == glowC &&
      other.mote == mote &&
      other.centerA == centerA &&
      other.centerB == centerB &&
      other.centerC == centerC;

  @override
  int get hashCode => Object.hash(top, mid, bottom, glowA, glowB, glowC, mote, centerA, centerB, centerC);
}

_ScenePalette _paletteFor({
  required CompanionAppearance appearance,
  required DshSurfaces surfaces,
  required Brightness brightness,
}) {
  final dark = brightness == Brightness.dark;
  if (appearance.backdrop == CompanionBackdropKind.water) {
    return const _ScenePalette(
      top: Color(0xFF153B5E),
      mid: Color(0xFF0C223B),
      bottom: Color(0xFF06111F),
      glowA: Color(0x524BB2DE),
      glowB: Color(0x363BB5A5),
      glowC: Color(0x2282D2F5),
      mote: Color(0x30C8EDFF),
      centerA: Alignment(0.0, -0.92),
      centerB: Alignment(-0.75, 0.65),
      centerC: Alignment(0.55, -0.25),
    );
  }
  if (appearance.backdrop == CompanionBackdropKind.scene) {
    return switch (appearance.scene) {
      CompanionScenePreset.aurora => dark
          ? const _ScenePalette(
              top: Color(0xFF0D1729),
              mid: Color(0xFF0E1D2F),
              bottom: Color(0xFF090F1A),
              glowA: Color(0x5239B5A8),
              glowB: Color(0x456C78E8),
              glowC: Color(0x2856D6C4),
              mote: Color(0x36CCFBF1),
              centerA: Alignment(-0.52, -0.78),
              centerB: Alignment(0.72, 0.28),
              centerC: Alignment(0.15, -0.45),
            )
          : const _ScenePalette(
              top: Color(0xFFEAF3F8),
              mid: Color(0xFFE7F0F5),
              bottom: Color(0xFFE2EBF4),
              glowA: Color(0x557AD4C9),
              glowB: Color(0x489BA8F2),
              glowC: Color(0x30AEEAE1),
              mote: Color(0x36FFFFFF),
              centerA: Alignment(-0.52, -0.78),
              centerB: Alignment(0.72, 0.28),
              centerC: Alignment(0.15, -0.45),
            ),
      CompanionScenePreset.sunset => dark
          ? const _ScenePalette(
              top: Color(0xFF231826),
              mid: Color(0xFF1A141D),
              bottom: Color(0xFF100D14),
              glowA: Color(0x58E58F6B),
              glowB: Color(0x40A46C9B),
              glowC: Color(0x30F2B986),
              mote: Color(0x34FFE2C8),
              centerA: Alignment(0.45, -0.76),
              centerB: Alignment(-0.70, 0.56),
              centerC: Alignment(-0.10, -0.25),
            )
          : const _ScenePalette(
              top: Color(0xFFFAF1EA),
              mid: Color(0xFFF6ECE8),
              bottom: Color(0xFFF0E7EB),
              glowA: Color(0x5CF2B892),
              glowB: Color(0x46D7A6C4),
              glowC: Color(0x38F8D7B0),
              mote: Color(0x40FFFFFF),
              centerA: Alignment(0.45, -0.76),
              centerB: Alignment(-0.70, 0.56),
              centerC: Alignment(-0.10, -0.25),
            ),
      CompanionScenePreset.forest => dark
          ? const _ScenePalette(
              top: Color(0xFF101F1C),
              mid: Color(0xFF0D1818),
              bottom: Color(0xFF081011),
              glowA: Color(0x4A58A68F),
              glowB: Color(0x366D9AC2),
              glowC: Color(0x289AD1B8),
              mote: Color(0x32D6F5E8),
              centerA: Alignment(-0.32, -0.82),
              centerB: Alignment(0.76, 0.50),
              centerC: Alignment(0.28, -0.24),
            )
          : const _ScenePalette(
              top: Color(0xFFEDF5F1),
              mid: Color(0xFFEAF2EF),
              bottom: Color(0xFFE4ECEB),
              glowA: Color(0x5293CDB9),
              glowB: Color(0x409EC1DB),
              glowC: Color(0x30BCE6D5),
              mote: Color(0x42FFFFFF),
              centerA: Alignment(-0.32, -0.82),
              centerB: Alignment(0.76, 0.50),
              centerC: Alignment(0.28, -0.24),
            ),
      CompanionScenePreset.sakura => dark
          ? const _ScenePalette(
              top: Color(0xFF1F1727),
              mid: Color(0xFF161321),
              bottom: Color(0xFF0E0D17),
              glowA: Color(0x52E699B8),
              glowB: Color(0x428A88DC),
              glowC: Color(0x2CF6C4D8),
              mote: Color(0x38FFE0EE),
              centerA: Alignment(0.58, -0.74),
              centerB: Alignment(-0.66, 0.52),
              centerC: Alignment(-0.08, -0.30),
            )
          : const _ScenePalette(
              top: Color(0xFFFAF0F4),
              mid: Color(0xFFF5EEF6),
              bottom: Color(0xFFEEEAF4),
              glowA: Color(0x5CF2B8CF),
              glowB: Color(0x44B5B3EA),
              glowC: Color(0x36FAD6E4),
              mote: Color(0x46FFFFFF),
              centerA: Alignment(0.58, -0.74),
              centerB: Alignment(-0.66, 0.52),
              centerC: Alignment(-0.08, -0.30),
            ),
    };
  }

  // Ambient glow derived cleanly from the active OKLCH theme accent.
  final top = surfaces.backdropTop;
  final bottom = surfaces.backdropBottom;
  final mid = Color.lerp(top, bottom, 0.48)!;
  final accentColor = dark ? surfaces.accent.seedDark : surfaces.accent.seed;
  return _ScenePalette(
    top: top,
    mid: mid,
    bottom: bottom,
    glowA: surfaces.glowPrimary.withValues(alpha: dark ? 0.34 : 0.48),
    glowB: surfaces.glowSecondary.withValues(alpha: dark ? 0.28 : 0.42),
    glowC: accentColor.withValues(alpha: dark ? 0.14 : 0.16),
    mote: (dark ? Colors.white : accentColor).withValues(alpha: dark ? 0.18 : 0.12),
  );
}

/// Renders the customizable backdrop of 伙伴小屋 behind the Live2D stage,
/// welcome screen, and subpages. Smoothly animates between palettes.
class CompanionRoomBackdrop extends StatelessWidget {
  const CompanionRoomBackdrop({
    super.key,
    required this.appearance,
    this.child,
    this.forSubpage = false,
  });

  final CompanionAppearance appearance;
  final Widget? child;

  /// Subpages (Memory / Errands / Her) add a gentle veil over custom images so
  /// dense lists stay effortless to read while keeping the room's atmosphere.
  final bool forSubpage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaces = DshSurfaces.of(context);
    final brightness = theme.brightness;
    final dark = brightness == Brightness.dark;
    final palette = _paletteFor(appearance: appearance, surfaces: surfaces, brightness: brightness);
    final hasImage = appearance.backdrop == CompanionBackdropKind.image && appearance.hasImage;
    final imageFile = hasImage ? File(appearance.imagePath!) : null;
    final duration = AppMotion.of(context, AppMotion.emphasized);
    final subpageVeil = forSubpage
        ? IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: (dark ? surfaces.backdropBottom : surfaces.backdropTop).withValues(alpha: dark ? 0.24 : 0.18),
              ),
            ),
          )
        : null;

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: TweenAnimationBuilder<_ScenePalette>(
            tween: _ScenePaletteTween(end: palette),
            duration: duration,
            curve: AppMotion.std,
            builder: (context, current, _) => CustomPaint(
              painter: _AtmospherePainter(palette: current, dark: dark),
              size: Size.infinite,
            ),
          ),
        ),
        if (imageFile != null)
          Positioned.fill(
            child: _BackdropImageLayer(
              file: imageFile,
              blur: forSubpage ? math.max(appearance.imageBlur, 12.0) : appearance.imageBlur,
              dim: forSubpage ? math.max(appearance.imageDim, 0.42) : appearance.imageDim,
              dark: dark,
              scrimTint: dark ? surfaces.backdropBottom : surfaces.backdropTop,
              fallback: subpageVeil,
            ),
          )
        else if (subpageVeil != null)
          Positioned.fill(child: subpageVeil),
        ?child,
      ],
    );
  }
}

class _BackdropImageLayer extends StatelessWidget {
  const _BackdropImageLayer({
    required this.file,
    required this.blur,
    required this.dim,
    required this.dark,
    required this.scrimTint,
    this.fallback,
  });

  final File file;
  final double blur;
  final double dim;
  final bool dark;
  final Color scrimTint;
  final Widget? fallback;

  @override
  Widget build(BuildContext context) {
    final decodeWidth = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(360, 1600);
    final applyBlur = blur > 0.2;
    return RepaintBoundary(
      child: Image.file(
        file,
        fit: BoxFit.cover,
        cacheWidth: decodeWidth,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (frame == null && !wasSynchronouslyLoaded) return fallback ?? const SizedBox.shrink();
          Widget photo = child;
          if (applyBlur) {
            photo = ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur, tileMode: TileMode.clamp),
              child: Transform.scale(scale: 1.06, child: photo),
            );
          }
          return ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                photo,
                // Gentle top/bottom readability vignette combined with user scrim.
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        scrimTint.withValues(alpha: (dim + (dark ? 0.14 : 0.08)).clamp(0.0, 0.86)),
                        scrimTint.withValues(alpha: dim.clamp(0.0, 0.80)),
                        scrimTint.withValues(alpha: (dim + (dark ? 0.22 : 0.12)).clamp(0.0, 0.90)),
                      ],
                      stops: const [0.0, 0.48, 1.0],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
        errorBuilder: (_, _, _) => fallback ?? const SizedBox.shrink(),
      ),
    );
  }
}

class _ScenePaletteTween extends Tween<_ScenePalette> {
  _ScenePaletteTween({required super.end});

  @override
  _ScenePalette lerp(double t) => _ScenePalette.lerp(begin ?? end!, end!, t);
}

/// Paints layered atmosphere gradients, soft light halos, and subtle ambient
/// stardust motes (static coordinates, zero animation overhead).
class _AtmospherePainter extends CustomPainter {
  const _AtmospherePainter({required this.palette, required this.dark});

  final _ScenePalette palette;
  final bool dark;

  // Deterministic softly scattered light specks (normalized x, y, radius, alpha).
  static const _motes = [
    (0.14, 0.16, 1.4, 0.45),
    (0.32, 0.11, 0.9, 0.35),
    (0.76, 0.14, 1.6, 0.50),
    (0.86, 0.27, 1.1, 0.40),
    (0.22, 0.36, 1.0, 0.32),
    (0.62, 0.31, 1.8, 0.38),
    (0.46, 0.22, 0.8, 0.30),
    (0.11, 0.58, 1.3, 0.35),
    (0.84, 0.52, 1.2, 0.42),
    (0.71, 0.68, 0.9, 0.28),
    (0.28, 0.72, 1.5, 0.34),
    (0.54, 0.47, 1.0, 0.26),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final longest = math.max(size.width, size.height);

    // Base multi-stop depth gradient.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [palette.top, palette.mid, palette.bottom],
          stops: const [0.0, 0.46, 1.0],
        ).createShader(rect),
    );

    void orb(Alignment at, double radius, Color color) {
      if (color.a == 0) return;
      final center = at.alongSize(size);
      final bounds = Rect.fromCircle(center: center, radius: radius);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [color, color.withValues(alpha: color.a * 0.35), color.withValues(alpha: 0)],
            stops: const [0.0, 0.52, 1.0],
          ).createShader(bounds),
      );
    }

    orb(palette.centerA, longest * 0.68, palette.glowA);
    orb(palette.centerB, longest * 0.62, palette.glowB);
    orb(palette.centerC, longest * 0.44, palette.glowC);

    // Delicate ambient light specks that give the glass behind them subtle depth.
    if (palette.mote.a > 0) {
      final paint = Paint()..style = PaintingStyle.fill;
      for (final (nx, ny, r, a) in _motes) {
        paint.color = palette.mote.withValues(alpha: (palette.mote.a * a).clamp(0.0, 1.0));
        canvas.drawCircle(Offset(size.width * nx, size.height * ny), r, paint);
      }
    }

    // Soft framing vignette at the top and bottom edges for chrome contrast.
    if (dark) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x2A000000), Color(0x00000000), Color(0x38000000)],
            stops: [0.0, 0.48, 1.0],
          ).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(_AtmospherePainter old) => old.palette != palette || old.dark != dark;
}

/// Compact swatch preview of a [CompanionAppearance] backdrop (used in the
/// appearance picker's scene cards and live room thumbnail).
class CompanionBackdropSwatch extends StatelessWidget {
  const CompanionBackdropSwatch({super.key, required this.appearance, this.child});

  final CompanionAppearance appearance;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaces = DshSurfaces.of(context);
    final palette = _paletteFor(appearance: appearance, surfaces: surfaces, brightness: theme.brightness);
    final hasImage = appearance.backdrop == CompanionBackdropKind.image && appearance.hasImage;
    final file = hasImage ? File(appearance.imagePath!) : null;

    return Stack(
      fit: StackFit.expand,
      children: [
        CustomPaint(painter: _AtmospherePainter(palette: palette, dark: theme.brightness == Brightness.dark)),
        if (file != null)
          _BackdropImageLayer(
            file: file,
            blur: appearance.imageBlur * 0.4,
            dim: appearance.imageDim,
            dark: theme.brightness == Brightness.dark,
            scrimTint: theme.brightness == Brightness.dark ? surfaces.backdropBottom : surfaces.backdropTop,
          ),
        ?child,
      ],
    );
  }
}
