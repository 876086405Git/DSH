// Wallpaper surface harmonization: DshSurfaces.hasWallpaper, WallpaperBackdrop injection
// (with and without text guard, respecting theme-pack cardFill), translucent inline code /
// table headers / code wells / diff / image placeholders, soft card-embedded inputs,
// plugin code block DrawnCheck gating, and >= 4.5:1 contrast on light & dark wallpapers.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_plugin_controls.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_plugin_controls_state.dart';
import 'package:dsh_app/ui/chat/render/code_block.dart';
import 'package:dsh_app/ui/chat/render/diff_view.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/chat/tool_view.dart';
import 'package:dsh_app/ui/chat/widgets/approval_card.dart';
import 'package:dsh_app/ui/chat/widgets/question_card.dart';
import 'package:dsh_app/ui/chat/widgets/tool_images.dart';
import 'package:dsh_app/ui/common/fluid_bits.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/ui/wallpaper/wallpaper_backdrop.dart';
import 'package:dsh_app/wallpaper/custom_wallpaper.dart';
import 'package:dsh_app/wallpaper/wallpaper_look.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart' as shell;
import 'support.dart';
import 'wallpaper_contrast_test.dart' show bakeLands;

ThemeData _theme(Brightness brightness, {bool wallpaper = false, ThemePack? pack}) {
  final base = brightness == Brightness.dark ? buildDarkTheme(themePack: pack) : buildLightTheme(themePack: pack);
  return wallpaper ? wallpaperThemeFor(base) : base;
}

Widget _wrap(Widget child, {required ThemeData theme, bool fluid = false, bool disableAnimations = false}) {
  return ProviderScope(
    child: AppMotionScope(
      fluid: fluid,
      child: MaterialApp(
        theme: theme,
        themeAnimationDuration: Duration.zero,
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [
          L10n.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocale.supported,
        locale: AppLocale.zhCN,
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: disableAnimations),
          child: inner!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child),
        ),
      ),
    ),
  );
}

void main() {
  group('DshSurfaces.hasWallpaper & wallpaperThemeFor', () {
    test('default surfaces keep hasWallpaper=false and equality / copyWith / lerp track it', () {
      final light = DshSurfaces.light(AppAccent.mist);
      final dark = DshSurfaces.dark(AppAccent.mist);
      expect(light.hasWallpaper, isFalse);
      expect(dark.hasWallpaper, isFalse);

      final lightCopy = light.copyWith(hasWallpaper: true);
      expect(lightCopy.hasWallpaper, isTrue);
      expect(lightCopy, isNot(equals(light)));
      expect(lightCopy.copyWith(hasWallpaper: false), equals(light));
      expect(lightCopy.copyWith(hasWallpaper: false).hashCode, equals(light.hashCode));

      expect(light.lerp(lightCopy, 0.25).hasWallpaper, isFalse);
      expect(light.lerp(lightCopy, 0.75).hasWallpaper, isTrue);
    });

    test('forWallpaper softens light and dark glass surfaces unless cardFill is preserved', () {
      const white = Color(0xFFFFFFFF);
      final ink = NeutralTones.forAccent(AppAccent.mist).shadowInk;

      final light = DshSurfaces.light(AppAccent.mist).forWallpaper(Brightness.light);
      expect(light.hasWallpaper, isTrue);
      expect(light.card.fill, white.withValues(alpha: 0.36));
      expect(light.card.fallbackFill, white.withValues(alpha: 0.44));
      expect(light.card.hairline, ink.withValues(alpha: 0.09));
      expect(light.card.rim, white.withValues(alpha: 0.55));
      expect(light.pill.fill, white.withValues(alpha: 0.34));
      expect(light.pill.fallbackFill, white.withValues(alpha: 0.42));

      final dark = DshSurfaces.dark(AppAccent.mist).forWallpaper(Brightness.dark);
      expect(dark.hasWallpaper, isTrue);
      expect(dark.card.fill, white.withValues(alpha: 0.06));
      expect(dark.card.fallbackFill, white.withValues(alpha: 0.07));
      expect(dark.card.hairline, white.withValues(alpha: 0.10));

      const pack = ThemePack(
        id: 'custom-card',
        name: 'Custom Card',
        palette: ThemePaletteSpec(light: ThemeColorOverrides(cardFill: 0xCCE8F0EA)),
      );
      final basePackTheme = buildLightTheme(themePack: pack);
      final baseCard = basePackTheme.extension<DshSurfaces>()!.card;
      final packWallpaper = wallpaperThemeFor(basePackTheme).extension<DshSurfaces>()!;
      expect(packWallpaper.hasWallpaper, isTrue);
      expect(packWallpaper.card, equals(baseCard));
    });

    for (final guard in [true, false]) {
      testWidgets('WallpaperBackdrop injects hasWallpaper=true when guard=$guard', (tester) async {
        final wp = fixtureWallpaper(brightFixture).copyWith(guard: guard);
        SharedPreferences.setMockInitialValues({CustomWallpaper.prefsKey: jsonOf(wp)});
        shell.usePhoneSurface(tester);
        late DshSurfaces seenSurfaces;
        late Color seenTertiary;
        final outer = buildLightTheme();
        await tester.pumpWidget(
          shell.goldenApp(
            brightness: Brightness.light,
            home: WallpaperBackdrop(
              child: Builder(
                builder: (context) {
                  seenSurfaces = DshSurfaces.of(context);
                  seenTertiary = DshColors.of(context).textTertiary;
                  return const SizedBox.expand(key: ValueKey('probe'));
                },
              ),
            ),
          ),
        );
        await bakeLands(tester, find.byKey(const ValueKey('probe')));
        expect(seenSurfaces.hasWallpaper, isTrue);
        expect(seenSurfaces.card.fill, const Color(0xFFFFFFFF).withValues(alpha: 0.36));
        if (guard) {
          expect(seenTertiary, isNot(equals(outer.extension<DshColors>()!.textTertiary)));
        } else {
          expect(seenTertiary, equals(outer.extension<DshColors>()!.textTertiary));
        }
      });
    }

    testWidgets('WallpaperBackdrop leaves theme untouched when wallpaper is off', (tester) async {
      final wp = fixtureWallpaper(brightFixture).copyWith(on: false);
      SharedPreferences.setMockInitialValues({CustomWallpaper.prefsKey: jsonOf(wp)});
      shell.usePhoneSurface(tester);
      late DshSurfaces seenSurfaces;
      await tester.pumpWidget(
        shell.goldenApp(
          brightness: Brightness.light,
          home: WallpaperBackdrop(
            child: Builder(
              builder: (context) {
                seenSurfaces = DshSurfaces.of(context);
                return const SizedBox.expand(key: ValueKey('probe'));
              },
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(seenSurfaces.hasWallpaper, isFalse);
      expect(seenSurfaces.card.fill, DshSurfaces.light(AppAccent.mist).card.fill);
    });
  });

  group('Markdown inline code & table header under wallpaper', () {
    for (final brightness in Brightness.values) {
      final dark = brightness == Brightness.dark;
      testWidgets('switches inline code and table header in ${brightness.name}', (tester) async {
        GptMarkdownThemeData? plainTheme;
        GptMarkdownThemeData? wpTheme;

        Future<GptMarkdownThemeData> capture(ThemeData theme) async {
          late GptMarkdownThemeData captured;
          await tester.pumpWidget(
            _wrap(const MarkdownBody(text: 'Use `code()` here\n\n| A | B |\n|---|---|\n| 1 | 2 |'), theme: theme),
          );
          await tester.pump();
          captured = GptMarkdownTheme.of(tester.element(find.byType(GptMarkdown).first));
          return captured;
        }

        final baseTheme = _theme(brightness);
        final dsh = baseTheme.extension<DshColors>()!;
        plainTheme = await capture(baseTheme);
        expect(plainTheme.inlineCode.backgroundColor, dsh.codeWellBg);
        expect(plainTheme.inlineCode.borderColor, dsh.codeWellBorder);
        expect(plainTheme.styleSheet.table?.headerBackground, dsh.codeWellHeader);

        final wallpapered = _theme(brightness, wallpaper: true);
        final colors = wallpapered.colorScheme;
        wpTheme = await capture(wallpapered);
        expect(
          wpTheme.inlineCode.backgroundColor,
          dark ? Colors.white.withValues(alpha: 0.07) : colors.onSurface.withValues(alpha: 0.065),
        );
        expect(
          wpTheme.inlineCode.borderColor,
          dark ? Colors.white.withValues(alpha: 0.10) : colors.onSurface.withValues(alpha: 0.10),
        );
        expect(wpTheme.inlineCode.borderWidth, 0.5);
        expect(wpTheme.styleSheet.table?.headerBackground, colors.onSurface.withValues(alpha: dark ? 0.10 : 0.08));
      });
    }

    testWidgets('preserves theme pack inlineCodeBg override on wallpaper', (tester) async {
      const pack = ThemePack(
        id: 'code-pack',
        name: 'Code Pack',
        palette: ThemePaletteSpec(light: ThemeColorOverrides(inlineCodeBg: 0xFFEDE2D4)),
      );
      await tester.pumpWidget(
        _wrap(
          const MarkdownBody(text: 'Use `token`', replyTypography: true),
          theme: _theme(Brightness.light, wallpaper: true, pack: pack),
        ),
      );
      await tester.pump();
      final mdTheme = GptMarkdownTheme.of(tester.element(find.byType(GptMarkdown).first));
      expect(mdTheme.inlineCode.backgroundColor, const Color(0xFFEDE2D4));
    });

    testWidgets('preserves opaque inline code background on unguarded wallpapers', (tester) async {
      for (final brightness in Brightness.values) {
        final base = brightness == Brightness.dark ? buildDarkTheme() : buildLightTheme();
        final unguarded = wallpaperThemeFor(base, guarded: false);
        final dsh = unguarded.extension<DshColors>()!;
        expect(unguarded.extension<DshSurfaces>()!.hasWallpaper, isTrue);
        expect(unguarded.extension<DshSurfaces>()!.wallpaperGuarded, isFalse);

        await tester.pumpWidget(_wrap(const MarkdownBody(text: 'Run `npm test`'), theme: unguarded));
        await tester.pump();
        final mdTheme = GptMarkdownTheme.of(tester.element(find.byType(GptMarkdown).first));
        expect(mdTheme.inlineCode.backgroundColor, dsh.codeWellBg);
        expect(mdTheme.inlineCode.borderColor, dsh.codeWellBorder);
      }
    });

    test('inline code and table header keep >= 4.5:1 contrast across all presets on light & dark wallpapers', () {
      for (final accent in AppAccent.presets) {
        for (final brightness in Brightness.values) {
          final dark = brightness == Brightness.dark;
          final look = WallpaperLook.forAccent(accent, brightness);
          final base = dark ? buildDarkTheme(accent: accent) : buildLightTheme(accent: accent);
          final theme = wallpaperThemeFor(look.guardTheme(base));
          final colors = theme.colorScheme;
          final dsh = theme.extension<DshColors>()!;

          // Worst-case baked wallpaper pixel channel matching look.bound.
          Color worstBg() {
            var lo = 0.0;
            var hi = 1.0;
            for (var i = 0; i < 30; i++) {
              final mid = (lo + hi) / 2;
              final c = Color.from(alpha: 1, red: mid, green: mid, blue: mid);
              final lum = WallpaperLook.liftOf(c, look.lift).computeLuminance();
              if (dark) {
                if (lum <= look.bound) {
                  lo = mid;
                } else {
                  hi = mid;
                }
              } else {
                if (lum >= look.bound) {
                  hi = mid;
                } else {
                  lo = mid;
                }
              }
            }
            final v = dark ? lo : hi;
            return Color.from(alpha: 1, red: v, green: v, blue: v);
          }

          final bg = worstBg();
          final inlineBg = Color.alphaBlend(
            dark ? Colors.white.withValues(alpha: 0.07) : colors.onSurface.withValues(alpha: 0.065),
            bg,
          );
          final headerBg = Color.alphaBlend(colors.onSurface.withValues(alpha: dark ? 0.10 : 0.08), bg);
          final codeBg = Color.alphaBlend(dsh.codeWellBg.withValues(alpha: 0.72), bg);

          expect(
            contrastRatio(dsh.codeWellFg, inlineBg),
            greaterThanOrEqualTo(4.5),
            reason: 'inline code ${accent.id}/${brightness.name}',
          );
          expect(
            contrastRatio(colors.onSurface, headerBg),
            greaterThanOrEqualTo(4.5),
            reason: 'table header ${accent.id}/${brightness.name}',
          );
          expect(
            contrastRatio(dsh.codeWellFg, codeBg),
            greaterThanOrEqualTo(4.5),
            reason: 'code block ${accent.id}/${brightness.name}',
          );
        }
      }
    });
  });

  group('Card-embedded inputs, code wells, approval well, and image placeholders', () {
    for (final brightness in Brightness.values) {
      final dark = brightness == Brightness.dark;
      testWidgets('embedded text fields soften only under wallpaper (${brightness.name})', (tester) async {
        const freeJson =
            '{"type":"stack","title":"选一个","children":['
            '{"type":"options","id":"pick","freetext":true,"options":[{"label":"A"}]}]}';
        const question = UserQuestionRequest(
          eventId: 'q1',
          sessionId: 's1',
          questions: [UserQuestion(id: 'q', question: '想先看哪块？')],
        );
        const pluginInput = DshUiInput(
          path: 'view.children[0]',
          kind: 'textField',
          label: '备注',
          value: null,
          placeholder: '输入内容',
          bind: 'data.note',
        );

        Future<(InputDecoration, InputDecoration, InputDecoration)> inspect(ThemeData theme) async {
          final draftController = PluginDraftController();
          addTearDown(draftController.dispose);
          await tester.pumpWidget(
            _wrap(
              Column(
                children: [
                  DshUiScope(
                    sessionId: 's1',
                    messageId: 'm1',
                    state: DshUiState.live,
                    onReply: (_) async => true,
                    child: const DshUiBlock(source: freeJson, closed: true),
                  ),
                  QuestionCard(request: question, onAnswer: (_, _) async {}),
                  PluginControlsScope(
                    controller: draftController,
                    child: const DshUiInputView(node: pluginInput),
                  ),
                ],
              ),
              theme: theme,
            ),
          );
          await tester.pump();
          final free = tester.widget<TextField>(find.byKey(const ValueKey('dsh-ui-freetext'))).decoration!;
          final qField = tester
              .widget<TextField>(find.descendant(of: find.byType(QuestionCard), matching: find.byType(TextField)))
              .decoration!;
          final pField = tester.widget<TextField>(find.byKey(const ValueKey('input:view.children[0]'))).decoration!;
          return (free, qField, pField);
        }

        final plainTheme = _theme(brightness);
        final (plainFree, plainQ, plainP) = await inspect(plainTheme);
        expect(plainFree.fillColor, isNull);
        expect(plainQ.fillColor, isNull);
        expect(plainP.fillColor, plainTheme.colorScheme.surface);

        final wpTheme = _theme(brightness, wallpaper: true);
        final colors = wpTheme.colorScheme;
        final expectedWell = dark
            ? Colors.white.withValues(alpha: 0.05)
            : NeutralTones.forAccent(AppAccent.mist).shadowInk.withValues(alpha: 0.04);
        final expectedEdge = colors.onSurface.withValues(alpha: dark ? 0.14 : 0.12);
        final (wpFree, wpQ, wpP) = await inspect(wpTheme);

        for (final (label, dec) in [('free', wpFree), ('question', wpQ), ('plugin', wpP)]) {
          expect(dec.fillColor, expectedWell, reason: '$label fill');
          final enabled = dec.enabledBorder! as OutlineInputBorder;
          expect(enabled.borderSide.color, expectedEdge, reason: '$label enabled border color');
          expect(enabled.borderSide.width, 0.8, reason: '$label enabled border width');
          final focused = dec.focusedBorder! as OutlineInputBorder;
          expect(focused.borderSide.color, colors.primary, reason: '$label focused border color');
          expect(focused.borderSide.width, 1.5, reason: '$label focused border width');
        }
      });

      testWidgets(
        'code block, diff view, approval well, and tool image strip soften under wallpaper (${brightness.name})',
        (tester) async {
          const approval = ApprovalRequest(eventId: 'a1', sessionId: 's1', toolName: 'bash', reason: 'run test');
          final toolView = ToolView.of(
            ToolChatItem(
              callId: 'c1',
              name: 'bash',
              arguments: jsonEncode({'command': 'flutter test'}),
              status: ToolStatus.running,
            ),
          );
          final refs = List.generate(
            4,
            (i) => ToolImageRef.attachment(
              ImageAttachment(attachmentId: 'id-$i', mediaType: 'image/png', name: 'img-$i.png'),
            ),
          );

          Future<void> pump(ThemeData theme) async {
            await tester.pumpWidget(
              _wrap(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const CodeBlock(code: 'final x = 1;', language: 'dart'),
                    const DiffView(diffText: '@@ -1 +1 @@\n-old\n+new'),
                    ApprovalCard(request: approval, view: toolView, onRespond: (_, _) async {}),
                    ToolImageStrip(images: refs),
                  ],
                ),
                theme: theme,
              ),
            );
            await tester.pump();
          }

          final plainTheme = _theme(brightness);
          final dsh = plainTheme.extension<DshColors>()!;
          await pump(plainTheme);
          final plainCodeBox =
              tester
                      .widget<DecoratedBox>(
                        find.descendant(of: find.byType(CodeBlock), matching: find.byType(DecoratedBox)).first,
                      )
                      .decoration
                  as ShapeDecoration;
          expect(plainCodeBox.color, dsh.codeWellBg);
          final plainDiffBox =
              tester
                      .widget<DecoratedBox>(
                        find.descendant(of: find.byType(DiffView), matching: find.byType(DecoratedBox)).first,
                      )
                      .decoration
                  as ShapeDecoration;
          expect(plainDiffBox.color, dsh.codeWellBg);

          final wpTheme = _theme(brightness, wallpaper: true);
          final wpColors = wpTheme.colorScheme;
          await pump(wpTheme);
          final wpCodeBox =
              tester
                      .widget<DecoratedBox>(
                        find.descendant(of: find.byType(CodeBlock), matching: find.byType(DecoratedBox)).first,
                      )
                      .decoration
                  as ShapeDecoration;
          expect(wpCodeBox.color, dsh.codeWellBg.withValues(alpha: 0.72));
          final wpDiffBox =
              tester
                      .widget<DecoratedBox>(
                        find.descendant(of: find.byType(DiffView), matching: find.byType(DecoratedBox)).first,
                      )
                      .decoration
                  as ShapeDecoration;
          expect(wpDiffBox.color, dsh.codeWellBg.withValues(alpha: 0.72));

          // ApprovalCard._CommandWell uses recessed well onSurface @ 0.045.
          final approvalWell = tester
              .widgetList<DecoratedBox>(
                find.descendant(of: find.byType(ApprovalCard), matching: find.byType(DecoratedBox)),
              )
              .where(
                (b) =>
                    b.decoration is ShapeDecoration &&
                    (b.decoration as ShapeDecoration).color == wpColors.onSurface.withValues(alpha: 0.045),
              );
          expect(approvalWell, isNotEmpty);

          // ToolImageStrip overflow badge uses translucent codeWellHeader.
          final stripWell = tester
              .widgetList<DecoratedBox>(
                find.descendant(of: find.byType(ToolImageStrip), matching: find.byType(DecoratedBox)),
              )
              .where(
                (b) =>
                    b.decoration is ShapeDecoration &&
                    (b.decoration as ShapeDecoration).color == dsh.codeWellHeader.withValues(alpha: 0.72),
              );
          expect(stripWell, isNotEmpty);
        },
      );
    }
  });

  group('Plugin code block DrawnCheck motion gating', () {
    const codeNode = DshUiControlDisplay(
      path: 'view.children[0]',
      kind: 'codeBlock',
      language: 'dart',
      text: 'print("ok");',
    );

    Future<void> pumpAndCopy(WidgetTester tester, {required bool fluid, bool disableAnimations = false}) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.pumpWidget(
        _wrap(
          const DshUiControlDisplayView(node: codeNode),
          theme: _theme(Brightness.light),
          fluid: fluid,
          disableAnimations: disableAnimations,
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('plugin-code-copy:view.children[0]')));
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('standard tier keeps AppIcons.done', (tester) async {
      await pumpAndCopy(tester, fluid: false);
      expect(find.byType(DrawnCheck), findsNothing);
      expect(find.byIcon(AppIcons.done), findsOneWidget);
    });

    testWidgets('fluid tier animates DrawnCheck', (tester) async {
      await pumpAndCopy(tester, fluid: true);
      expect(find.byType(DrawnCheck), findsOneWidget);
      expect(find.byIcon(AppIcons.done), findsNothing);
    });

    testWidgets('reduced motion suppresses DrawnCheck even in fluid tier', (tester) async {
      await pumpAndCopy(tester, fluid: true, disableAnimations: true);
      expect(find.byType(DrawnCheck), findsNothing);
      expect(find.byIcon(AppIcons.done), findsOneWidget);
    });
  });

  group('Rendered wallpaper surfaces contrast verification', () {
    const freeJson =
        '{"type":"stack","title":"先从哪块动起？","children":['
        '{"type":"options","id":"start","freetext":true,"freetextHint":"其他（自己填）",'
        '"options":[{"label":"界面细节与质感","description":"壁纸适配、卡片层次与动效打磨"},'
        '{"label":"代码与终端体验","description":"行内代码与代码块在壁纸上的融合"}]}]}';

    for (final (name, path, brightness) in [
      ('bright_light', brightFixture, Brightness.light),
      ('dark_dark', darkFixture, Brightness.dark),
    ]) {
      testWidgets('rendered $name composite keeps >= 4.5:1 contrast on cards and wells', (tester) async {
        final shotKey = GlobalKey();
        SharedPreferences.setMockInitialValues({
          CustomWallpaper.prefsKey: jsonOf(fixtureWallpaper(path, blur: 0, tone: 0)),
        });
        shell.usePhoneSurface(tester);
        const approval = ApprovalRequest(eventId: 'a1', sessionId: 's1', toolName: 'bash', reason: '验证壁纸表面对比度');
        final toolView = ToolView.of(
          ToolChatItem(
            callId: 'c1',
            name: 'bash',
            arguments: jsonEncode({'command': 'flutter test test/wallpaper/wallpaper_surfaces_test.dart'}),
            status: ToolStatus.running,
          ),
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: shotKey,
            child: shell.goldenApp(
              brightness: brightness,
              home: WallpaperBackdrop(
                child: Scaffold(
                  backgroundColor: Colors.transparent,
                  body: ListView(
                    key: const ValueKey('surface-showcase'),
                    padding: const EdgeInsets.fromLTRB(16, 48, 16, 32),
                    children: [
                      const MarkdownBody(text: '在壁纸上渲染 `DshSurfaces.hasWallpaper` 与 `codeWellBg` 行内代码，无生硬纯白块。'),
                      const SizedBox(height: 12),
                      DshUiScope(
                        sessionId: 's1',
                        messageId: 'm1',
                        state: DshUiState.live,
                        onReply: (_) async => true,
                        child: const DshUiBlock(source: freeJson, closed: true),
                      ),
                      const SizedBox(height: 12),
                      ApprovalCard(request: approval, view: toolView, onRespond: (_, _) async {}),
                      const SizedBox(height: 12),
                      const CodeBlock(code: 'final s = DshSurfaces.of(ctx);', language: 'dart'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await bakeLands(tester, find.byKey(const ValueKey('surface-showcase')));
        await tester.pump(const Duration(milliseconds: 300));

        final screen = (await tester.runAsync(() async {
          final boundary = shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          final dumpDir = Platform.environment['WALLPAPER_SURFACE_DUMP'];
          if (dumpDir != null && dumpDir.isNotEmpty) {
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            Directory(dumpDir).createSync(recursive: true);
            File('$dumpDir/wallpaper_surfaces_$name.png').writeAsBytesSync(png!.buffer.asUint8List());
          }
          final pixels = await Pixels.of(image);
          image.dispose();
          return pixels;
        }))!;

        final ctx = tester.element(find.byType(DshUiCard));
        final colors = Theme.of(ctx).colorScheme;
        final dsh = DshColors.of(ctx);
        Rect px(Rect r) => Rect.fromLTRB(r.left * 2, r.top * 2, r.right * 2, r.bottom * 2);

        // Card background strip inside the top card padding above the title text.
        final cardRect = tester.getRect(find.byType(DshUiCard));
        final titleRect = tester.getRect(find.text('先从哪块动起？'));
        final cardStrip = Rect.fromLTRB(cardRect.left + 20, cardRect.top + 4, cardRect.right - 20, titleRect.top - 2);
        expect(cardStrip.width, greaterThan(20), reason: 'card sample strip must be non-empty');
        expect(cardStrip.height, greaterThan(4), reason: 'card sample strip must be non-empty');
        expect(screen.worstContrast(colors.onSurface, px(cardStrip)), greaterThanOrEqualTo(4.5), reason: 'card title');

        // FreeTextField interior strip (right side away from hint text).
        final fieldRect = tester.getRect(find.byKey(const ValueKey('dsh-ui-freetext')));
        final fieldStrip = Rect.fromLTRB(
          fieldRect.right - 48,
          fieldRect.top + 10,
          fieldRect.right - 12,
          fieldRect.bottom - 10,
        );
        expect(screen.worstContrast(colors.onSurface, px(fieldStrip)), greaterThanOrEqualTo(4.5), reason: 'freetext');

        // CodeBlock interior strip (empty well to the right of the code line).
        final codeRect = tester.getRect(find.byType(CodeBlock));
        final codeStrip = Rect.fromLTRB(
          codeRect.right - 56,
          codeRect.bottom - 28,
          codeRect.right - 16,
          codeRect.bottom - 14,
        );
        expect(screen.worstContrast(dsh.codeWellFg, px(codeStrip)), greaterThanOrEqualTo(4.5), reason: 'code well');
      });
    }
  });
}
