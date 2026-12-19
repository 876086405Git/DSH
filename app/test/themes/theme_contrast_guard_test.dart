import 'package:dsh_app/themes/theme_contrast_guard.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('WCAG contrast math & ensureContrastArgb', () {
    test('returns already-compliant colors untouched and rejects 4.499 for 4.5', () {
      // #767676 on white is ~4.54:1 (passes); #777777 on white is ~4.48:1 (fails).
      expect(themeContrastRatio(0xFF767676, 0xFFFFFFFF), greaterThanOrEqualTo(4.5));
      expect(ensureContrastArgb(0xFF767676, 0xFFFFFFFF), 0xFF767676);

      expect(themeContrastRatio(0xFF777777, 0xFFFFFFFF), lessThan(4.5));
      final fixed = ensureContrastArgb(0xFF777777, 0xFFFFFFFF);
      expect(fixed, isNot(0xFF777777));
      expect(themeContrastRatio(fixed, 0xFFFFFFFF), greaterThanOrEqualTo(4.5));
    });

    test('corrects invisible white-on-white and black-on-black to >= 4.5:1', () {
      final onWhite = ensureContrastArgb(0xFFFFFFFF, 0xFFFFFFFF, minRatio: themeMinTextContrast);
      expect(themeContrastRatio(onWhite, 0xFFFFFFFF), greaterThanOrEqualTo(4.5));

      final onBlack = ensureContrastArgb(0xFF000000, 0xFF000000, minRatio: themeMinTextContrast);
      expect(themeContrastRatio(onBlack, 0xFF000000), greaterThanOrEqualTo(4.5));

      // Mid-gray #777777 still has a valid >= 4.5 pole (black or white).
      final onMid = ensureContrastArgb(0xFF777777, 0xFF777777, minRatio: themeMinTextContrast);
      expect(themeContrastRatio(onMid, 0xFF777777), greaterThanOrEqualTo(4.5));
    });

    test('flattens translucent fills onto opaque backdrop before measuring contrast', () {
      // 50% white over black flattens to ~#808080.
      final flat = flattenArgbOver(0x80FFFFFF, 0xFF000000);
      expect(flat >> 24, 0xFF);
      expect((flat >> 16) & 0xFF, closeTo(128, 1));
      expect(themeContrastRatio(0x80FFFFFF, 0xFF000000), greaterThan(5.0));
    });

    test('ensureContrastAgainstAll satisfies multiple light backgrounds simultaneously', () {
      final fixed = ensureContrastAgainstAll(
        0xFFE5D283,
        const [0xFFFFFFFF, 0xFFF2EDE4, 0xFFE6EEF9],
        minRatio: themeMinTextContrast,
      );
      for (final bg in const [0xFFFFFFFF, 0xFFF2EDE4, 0xFFE6EEF9]) {
        expect(themeContrastRatio(fixed, bg), greaterThanOrEqualTo(4.5));
      }
    });
  });

  group('sanitizeThemePackContrast', () {
    test('guards hostile unreadable light and dark plugin tokens to WCAG 4.5:1 text and 3:1 UI', () {
      const hostile = ThemePack(
        id: 'plugin:acme-bad:invisible',
        name: 'Hostile',
        palette: ThemePaletteSpec(
          seed: 0xFFFFFF00, // bright yellow on light surface
          seedDark: 0xFF141414, // near-black on dark surface
          light: ThemeColorOverrides(
            surface: 0xFF111111, // inverted dark surface in light mode!
            backdropTop: 0xFF0A0A0A,
            backdropBottom: 0xFF151515,
            onSurface: 0xFFEEEEEE, // unreadable once surface is restored to light
            onSurfaceVariant: 0xFFCCCCCC,
            textTertiary: 0xFFDDDDDD,
            primary: 0xFFF5F5DC,
            onPrimary: 0xFFFFFFFF,
            primaryContainer: 0xFF222222,
            userBubble: 0xFF1A1A1A, // custom dark bubble without onUserBubble
            assistantBubble: 0xFF202020, // custom dark assistant card without onAssistantBubble
            codeWellBg: 0xFFFAFAFA,
            codeWellFg: 0xFFEEEEEE,
            inlineCodeBg: 0xFF181818,
            inlineCodeFg: 0xFF222222,
            sendButton: 0xFFF8F8F8,
            onSendButton: 0xFFFFFFFF,
            link: 0xFFE8E8E8,
            heading: 0xFFEAEAEA,
            success: 0xFFD9F7BE,
            warning: 0xFFFFF1B8,
            danger: 0xFFFFCCC7,
            info: 0xFFBAE7FF,
            outline: 0xFFFAFAFA,
            rule: 0xFFF7F7F7,
            composerFill: 0xFFFFFFFF,
            composerBorder: 0xFFFCFCFC,
            cardFill: 0xB3FFFFFF,
            syntaxKeyword: 0xFFEFEFEF,
            syntaxString: 0xFFEDEDED,
            syntaxNumber: 0xFFECECEC,
            syntaxComment: 0xFFF0F0F0,
            syntaxFunction: 0xFFEAEAEA,
            syntaxType: 0xFFEBEBEB,
          ),
          dark: ThemeColorOverrides(
            surface: 0xFFFDFDFD, // inverted bright surface in dark mode!
            backdropTop: 0xFFFFFFFF,
            backdropBottom: 0xFFF5F5F5,
            onSurface: 0xFF111111,
            onSurfaceVariant: 0xFF222222,
            textTertiary: 0xFF2A2A2A,
            primary: 0xFF181818,
            onPrimary: 0xFF000000,
            userBubble: 0xFFEEEEEE,
            assistantBubble: 0xFFE8E8E8, // custom bright assistant card in dark mode without onAssistantBubble
            codeWellBg: 0xFF101010,
            codeWellFg: 0xFF1B1B1B,
            inlineCodeBg: 0xFFEDEDED,
            inlineCodeFg: 0xFFFFFFFF,
            sendButton: 0xFF191919,
            onSendButton: 0xFF000000,
            link: 0xFF222222,
            heading: 0xFF1E1E1E,
            outline: 0xFF141414,
            rule: 0xFF181818,
            composerFill: 0xFF151515,
            composerBorder: 0xFF161616,
            syntaxKeyword: 0xFF181818,
            syntaxComment: 0xFF1A1A1A,
          ),
        ),
        components: ThemeComponentSpec(composerStyle: ThemeComposerStyle.outlined),
      );

      final safe = sanitizeThemePackContrast(hostile);
      // Idempotent & cached.
      expect(identical(sanitizeThemePackContrast(safe), safe), isTrue);
      expect(identical(sanitizeThemePackContrast(hostile), safe), isTrue);

      final accent = AppAccent.fromThemePack(hostile);
      for (final dark in [false, true]) {
        final theme = dark
            ? buildDarkTheme(accent: accent, themePack: hostile)
            : buildLightTheme(accent: accent, themePack: hostile);
        final scheme = theme.colorScheme;
        final colors = theme.extension<DshColors>()!;
        final surfaces = theme.extension<DshSurfaces>()!;
        final style = theme.extension<DshThemeStyle>()!;

        final label = dark ? 'dark' : 'light';
        // Surface polarity held.
        if (dark) {
          expect(themeRelativeLuminance(scheme.surface.toARGB32()), lessThanOrEqualTo(0.15), reason: label);
        } else {
          expect(themeRelativeLuminance(scheme.surface.toARGB32()), greaterThanOrEqualTo(0.50), reason: label);
        }

        // 4.5:1 text checks.
        expect(contrastRatio(scheme.onSurface, scheme.surface), greaterThanOrEqualTo(4.5), reason: '$label onSurface');
        expect(
          contrastRatio(scheme.onSurface, surfaces.backdropTop),
          greaterThanOrEqualTo(4.5),
          reason: '$label onSurface/backdropTop',
        );
        expect(
          contrastRatio(scheme.onSurfaceVariant, scheme.surface),
          greaterThanOrEqualTo(4.5),
          reason: '$label onSurfaceVariant',
        );
        expect(
          contrastRatio(colors.textTertiary, scheme.surface),
          greaterThanOrEqualTo(4.5),
          reason: '$label textTertiary',
        );
        expect(contrastRatio(scheme.onPrimary, scheme.primary), greaterThanOrEqualTo(4.5), reason: '$label onPrimary');
        expect(
          contrastRatio(scheme.onPrimaryContainer, scheme.primaryContainer),
          greaterThanOrEqualTo(4.5),
          reason: '$label onPrimaryContainer',
        );
        expect(
          contrastRatio(surfaces.onUserBubble, surfaces.userBubble),
          greaterThanOrEqualTo(4.5),
          reason: '$label userBubble',
        );
        expect(
          contrastRatio(style.onAssistantBubble!, style.assistantBubble!),
          greaterThanOrEqualTo(4.5),
          reason: '$label assistantBubble',
        );
        expect(
          contrastRatio(colors.codeWellFg, colors.codeWellBg),
          greaterThanOrEqualTo(4.5),
          reason: '$label codeWell',
        );
        expect(
          contrastRatio(style.inlineCodeFg!, style.inlineCodeBg!),
          greaterThanOrEqualTo(4.5),
          reason: '$label inlineCode',
        );
        expect(
          contrastRatio(style.onSendButton!, style.sendButton!),
          greaterThanOrEqualTo(4.5),
          reason: '$label sendButton fg',
        );
        expect(contrastRatio(style.link!, scheme.surface), greaterThanOrEqualTo(4.5), reason: '$label link');
        expect(contrastRatio(style.heading!, scheme.surface), greaterThanOrEqualTo(4.5), reason: '$label heading');
        expect(
          contrastRatio(style.syntax!.keyword!, colors.codeWellBg),
          greaterThanOrEqualTo(4.5),
          reason: '$label syntaxKeyword',
        );
        expect(
          contrastRatio(style.syntax!.comment!, colors.codeWellBg),
          greaterThanOrEqualTo(4.5),
          reason: '$label syntaxComment',
        );

        // 3.0:1 UI checks.
        expect(contrastRatio(scheme.primary, scheme.surface), greaterThanOrEqualTo(3.0), reason: '$label primary');
        expect(contrastRatio(scheme.outline, scheme.surface), greaterThanOrEqualTo(3.0), reason: '$label outline');
        expect(contrastRatio(style.rule!, scheme.surface), greaterThanOrEqualTo(3.0), reason: '$label rule');
        expect(
          contrastRatio(style.sendButton!, style.composerFill!),
          greaterThanOrEqualTo(3.0),
          reason: '$label sendButton/composer',
        );
        expect(
          contrastRatio(style.composerBorder!, scheme.surface),
          greaterThanOrEqualTo(3.0),
          reason: '$label composerBorder',
        );
      }
    });

    test('all 5 built-in theme packs pass full WCAG 4.5:1 text and 3:1 UI checks after sanitization', () {
      for (final pack in ThemePack.builtIns) {
        final accent = AppAccent.fromThemePack(pack);
        for (final dark in [false, true]) {
          final theme = dark
              ? buildDarkTheme(accent: accent, themePack: pack)
              : buildLightTheme(accent: accent, themePack: pack);
          final scheme = theme.colorScheme;
          final colors = theme.extension<DshColors>()!;
          final surfaces = theme.extension<DshSurfaces>()!;
          final style = theme.extension<DshThemeStyle>()!;
          final tag = '${pack.id}/${dark ? 'dark' : 'light'}';

          expect(contrastRatio(scheme.onSurface, scheme.surface), greaterThanOrEqualTo(4.5), reason: '$tag onSurface');
          expect(
            contrastRatio(scheme.onSurfaceVariant, scheme.surface),
            greaterThanOrEqualTo(4.5),
            reason: '$tag onSurfaceVariant',
          );
          expect(
            contrastRatio(colors.textTertiary, scheme.surface),
            greaterThanOrEqualTo(4.5),
            reason: '$tag textTertiary',
          );
          expect(
            contrastRatio(surfaces.onUserBubble, surfaces.userBubble),
            greaterThanOrEqualTo(4.5),
            reason: '$tag userBubble',
          );
          expect(contrastRatio(colors.codeWellFg, colors.codeWellBg), greaterThanOrEqualTo(4.5), reason: '$tag code');
          if (style.link != null) {
            expect(contrastRatio(style.link!, scheme.surface), greaterThanOrEqualTo(4.5), reason: '$tag link');
          }
          if (style.rule != null) {
            expect(contrastRatio(style.rule!, scheme.surface), greaterThanOrEqualTo(3.0), reason: '$tag rule');
          }
          if (style.syntax != null) {
            for (final token in [
              style.syntax!.keyword,
              style.syntax!.string,
              style.syntax!.number,
              style.syntax!.comment,
              style.syntax!.function,
              style.syntax!.type,
            ]) {
              if (token != null) {
                expect(contrastRatio(token, colors.codeWellBg), greaterThanOrEqualTo(4.5), reason: '$tag syntax');
              }
            }
          }
        }
      }
    });
  });
}
