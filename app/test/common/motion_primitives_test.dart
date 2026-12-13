import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dsh_app/ui/common/expandable_toolbar.dart';
import 'package:dsh_app/ui/common/fluid_bits.dart';
import 'package:dsh_app/ui/common/progressive_blur.dart';
import 'package:dsh_app/ui/common/text_scramble.dart';
import 'package:dsh_app/ui/common/text_shimmer.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _harness({
  required Widget child,
  bool fluid = true,
  bool progressiveBlur = false,
  bool textShimmer = false,
  bool textScramble = false,
  bool dynamicToolbar = false,
  bool glassBlur = true,
  bool disableAnimations = false,
  bool highContrast = false,
}) => MaterialApp(
  theme: buildLightTheme(glassBlur: glassBlur),
  themeAnimationDuration: Duration.zero,
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: disableAnimations, highContrast: highContrast),
    child: AppMotionScope(
      fluid: fluid,
      progressiveBlur: progressiveBlur,
      textShimmer: textShimmer,
      textScramble: textScramble,
      dynamicToolbar: dynamicToolbar,
      child: inner!,
    ),
  ),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  group('AppMotionScope defaults', () {
    testWidgets('returns false without AppMotionScope in tree', (tester) async {
      late bool blur;
      late bool shimmer;
      late bool scramble;
      late bool toolbar;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              blur = AppMotion.progressiveBlur(context);
              shimmer = AppMotion.textShimmer(context);
              scramble = AppMotion.textScramble(context);
              toolbar = AppMotion.dynamicToolbar(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(blur, isFalse);
      expect(shimmer, isFalse);
      expect(scramble, isFalse);
      expect(toolbar, isFalse);
    });
  });

  group('ProgressiveBlur & BackdropVeil / TopFade', () {
    testWidgets('mounts stepped BackdropFilters directly without ShaderMask saveLayer isolation', (tester) async {
      await tester.pumpWidget(
        _harness(
          progressiveBlur: true,
          child: const SizedBox(
            width: 300,
            height: 200,
            child: ProgressiveBlur(
              direction: AxisDirection.up,
              height: 48,
              layers: 4,
              child: ColoredBox(color: Colors.white),
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNWidgets(4));
      expect(find.byType(ShaderMask), findsNothing);
    });

    testWidgets('actually blurs sharp backdrop stripes inside the progressive band', (tester) async {
      final shotKey = GlobalKey();
      Widget stripeScene({required bool blurOn}) => _harness(
        progressiveBlur: true,
        child: RepaintBoundary(
          key: shotKey,
          child: SizedBox(
            width: 120,
            height: 120,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < 12; i++)
                      Expanded(
                        child: ColoredBox(
                          color: i.isEven ? Colors.black : Colors.white,
                          child: const SizedBox.expand(),
                        ),
                      ),
                  ],
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: ProgressiveBlur(direction: AxisDirection.up, height: 60, maxSigma: 8, enabled: blurOn),
                ),
              ],
            ),
          ),
        ),
      );

      Future<(int, int, int)> samplePixels(bool blurOn) async {
        await tester.pumpWidget(stripeScene(blurOn: blurOn));
        await tester.pump();
        final boundary = shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        return (await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
            // Sample just inside black stripe #6 (x = width/2 + 2) right next to white stripe #5:
            // inner edge (y=6, strongest blur) and outer clear edge (y=56, should stay near-sharp).
            final x = (image.width ~/ 2) + 2;
            final innerIdx = (6 * image.width + x) * 4;
            final outerIdx = (56 * image.width + x) * 4;
            return (bytes.getUint8(innerIdx), bytes.getUint8(outerIdx), bytes.getUint8(innerIdx + 3));
          } finally {
            image.dispose();
          }
        }))!;
      }

      final (sharpInner, sharpOuter, sharpAlpha) = await samplePixels(false);
      final (blurredInner, blurredOuter, blurredAlpha) = await samplePixels(true);
      expect(sharpAlpha, 255, reason: 'backdrop stripe must paint opaque pixels');
      expect(blurredAlpha, 255);
      expect(sharpInner, 0, reason: 'disabled blur leaves black stripe pure black');
      expect(sharpOuter, 0);
      expect(blurredInner, greaterThan(20), reason: 'inner progressive edge must strongly soften backdrop pixels');
      expect(blurredInner, lessThan(235));
      expect(
        blurredOuter,
        lessThan(18),
        reason: 'outer progressive edge must ease in softly from near-zero without an abrupt blur cliff',
      );
      expect(blurredInner, greaterThan(blurredOuter + 15));
      expect(ProgressiveBlur.layerSigma(0, 7, 8), lessThan(0.15));
    });

    testWidgets('degrades to zero BackdropFilter across all gate conditions', (tester) async {
      Future<void> expectZeroBlur({
        bool enabled = true,
        bool scopeFlag = true,
        bool glassBlur = true,
        bool disableAnimations = false,
        bool highContrast = false,
      }) async {
        await tester.pumpWidget(
          _harness(
            progressiveBlur: scopeFlag,
            glassBlur: glassBlur,
            disableAnimations: disableAnimations,
            highContrast: highContrast,
            child: SizedBox(
              width: 300,
              height: 200,
              child: ProgressiveBlur(
                direction: AxisDirection.down,
                height: 48,
                enabled: enabled,
                child: const Text('passthrough'),
              ),
            ),
          ),
        );
        expect(find.text('passthrough'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
      }

      await expectZeroBlur(enabled: false);
      await expectZeroBlur(scopeFlag: false);
      await expectZeroBlur(glassBlur: false);
      await expectZeroBlur(disableAnimations: true);
      await expectZeroBlur(highContrast: true);
    });

    testWidgets('TopFade and BackdropVeil forward progressiveBlur cleanly', (tester) async {
      final solid = ValueNotifier<double>(40);
      addTearDown(solid.dispose);

      await tester.pumpWidget(
        _harness(
          progressiveBlur: true,
          child: SizedBox(
            width: 320,
            height: 300,
            child: Stack(
              children: [
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: TopFade(height: 72, feather: 28, progressiveBlur: true),
                ),
                Positioned.fill(child: BackdropVeil(solidHeight: solid, feather: 32, progressiveBlur: true)),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(ProgressiveBlur), findsNWidgets(2));
      expect(find.byType(BackdropFilter), findsNWidgets(ProgressiveBlur.maxFallbackLayers * 2));

      // Default progressiveBlur: false keeps zero BackdropFilter.
      await tester.pumpWidget(
        _harness(
          progressiveBlur: true,
          child: SizedBox(
            width: 320,
            height: 300,
            child: Stack(
              children: [
                const Positioned(top: 0, left: 0, right: 0, child: TopFade(height: 72)),
                Positioned.fill(child: BackdropVeil(solidHeight: solid)),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('ProgressiveBlur caps Skia fallback layers and clips occludedEdge', (tester) async {
      await tester.pumpWidget(
        _harness(
          progressiveBlur: true,
          child: const SizedBox(
            width: 240,
            height: 120,
            child: ProgressiveBlur(
              height: 120,
              direction: AxisDirection.down,
              maxSigma: 12,
              layers: 12,
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNWidgets(ProgressiveBlur.maxFallbackLayers));

      await tester.pumpWidget(
        _harness(
          progressiveBlur: true,
          child: const SizedBox(
            width: 240,
            height: 120,
            child: ProgressiveBlur(
              height: 120,
              direction: AxisDirection.down,
              maxSigma: 12,
              layers: 12,
              occludedEdge: 40,
            ),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNWidgets(ProgressiveBlur.maxFallbackLayers));
      final clipped = tester.widgetList<ClipRect>(find.byType(ClipRect)).where((w) => w.clipper != null).toList();
      expect(clipped, hasLength(1));
      expect(clipped.single.clipper!.getClip(const Size(240, 120)), const Rect.fromLTRB(0, 0, 240, 80));
      expect(tester.takeException(), isNull);
    });

    testWidgets('BackdropVeil featherListenable repaints without rebuilding BackdropVeil', (tester) async {
      final solid = ValueNotifier<double>(40);
      final progress = ValueNotifier<double>(0);
      addTearDown(solid.dispose);
      addTearDown(progress.dispose);

      var builds = 0;
      final previous = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        previous?.call(element, builtOnce);
        if (element.widget is BackdropVeil) builds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = previous);

      await tester.pumpWidget(
        _harness(
          progressiveBlur: false,
          child: SizedBox(
            width: 320,
            height: 200,
            child: BackdropVeil(
              solidHeight: solid,
              feather: 36,
              featherListenable: BackdropVeil.lerpFeather(progress, 24, 36),
            ),
          ),
        ),
      );
      builds = 0;
      for (final v in const [0.25, 0.5, 0.75, 1.0]) {
        progress.value = v;
        await tester.pump();
      }
      expect(builds, 0, reason: 'dynamic feather updates repaint CustomPainter directly');
    });

    testWidgets('BackdropVeil progressiveBlur updates occludedEdge dynamically when solidHeight changes', (
      tester,
    ) async {
      final solid = ValueNotifier<double>(0);
      addTearDown(solid.dispose);

      await tester.pumpWidget(
        _harness(
          progressiveBlur: true,
          child: SizedBox(
            width: 320,
            height: 200,
            child: BackdropVeil(solidHeight: solid, feather: 14, progressiveBlur: true),
          ),
        ),
      );
      ProgressiveBlur blur() => tester.widget<ProgressiveBlur>(find.byType(ProgressiveBlur));
      expect(blur().occludedEdge, 0.0);
      expect(blur().height, 14.0);

      solid.value = 60.0;
      await tester.pump();
      expect(blur().occludedEdge, 5.0);
      expect(blur().height, 20.0);

      solid.value = 0.0;
      await tester.pump();
      expect(blur().occludedEdge, 0.0);
      expect(blur().height, 14.0);
    });

    testWidgets('BackdropVeil leaves zero 1px seam at fractional feather boundary over a wallpaper image', (
      tester,
    ) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      // Mid-tone grey wallpaper background where a 1px dark seam stands out clearly.
      canvas.drawRect(const Rect.fromLTWH(0, 0, 120, 300), Paint()..color = const Color(0xFF90949C));
      final picture = recorder.endRecording();
      final image = await tester.runAsync(() => picture.toImage(120, 300));
      picture.dispose();
      addTearDown(() => image?.dispose());

      final solid = ValueNotifier<double>(64.37);
      addTearDown(solid.dispose);
      final boundaryKey = GlobalKey();

      await tester.pumpWidget(
        _harness(
          child: Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: SizedBox(
                width: 120,
                height: 300,
                child: AppBackdrop(
                  picture: BackdropPicture(image: image),
                  child: BackdropVeil(solidHeight: solid, feather: 20),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final bytes = await tester.runAsync(() async {
        final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final snap = await boundary.toImage(pixelRatio: 2.625);
        try {
          return (await snap.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        } finally {
          snap.dispose();
        }
      });
      final w = (120 * 2.625).round();
      final h = (300 * 2.625).round();
      // Sample center column across the entire height, especially around rect.top = 300 - 84.37 = 215.63dp (~566px).
      final x = w ~/ 2;
      int maxDelta = 0;
      for (var y = 1; y < h - 1; y++) {
        final i = (y * w + x) * 4;
        final dr = (bytes!.getUint8(i) - 0x90).abs();
        final dg = (bytes.getUint8(i + 1) - 0x94).abs();
        final db = (bytes.getUint8(i + 2) - 0x9C).abs();
        maxDelta = math.max(maxDelta, math.max(dr, math.max(dg, db)));
      }
      expect(maxDelta, lessThanOrEqualTo(1));
    });
  });

  group('TextShimmer', () {
    testWidgets('returns plain Text when inactive or gated off', (tester) async {
      await tester.pumpWidget(_harness(textShimmer: false, child: const TextShimmer('正在思考', active: true)));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('正在思考'), findsOneWidget);
      expect(find.byType(ShaderMask), findsNothing);

      await tester.pumpWidget(_harness(textShimmer: true, child: const TextShimmer('已完成', active: false)));
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(ShaderMask), findsNothing);
    });

    testWidgets('sweeps after lead, stops between periods, and enforces exclusive ownership', (tester) async {
      await tester.pumpWidget(
        _harness(
          textShimmer: true,
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextShimmer(
                '思考一',
                exclusive: true,
                lead: Duration(milliseconds: 200),
                sweep: Duration(milliseconds: 400),
                period: Duration(milliseconds: 1000),
              ),
              TextShimmer(
                '思考二',
                exclusive: true,
                lead: Duration(milliseconds: 300),
                sweep: Duration(milliseconds: 400),
                period: Duration(milliseconds: 1000),
              ),
            ],
          ),
        ),
      );

      // Before lead: idle, zero ShaderMask.
      expect(find.byType(ShaderMask), findsNothing);

      // First starts at 200ms.
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(ShaderMask), findsOneWidget);

      // Second takes over at 300ms: still only 1 ShaderMask on screen.
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ShaderMask), findsOneWidget);

      // After second sweep finishes (300 + 400 = 700ms): idle again, zero ShaderMask.
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.byType(ShaderMask), findsNothing);

      // Dispose cleanly cancels timers.
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('TextScramble', () {
    test('scrambleTextFrame preserves scripts, punctuation, and resolves cleanly', () {
      const sample = '修复 API-42 · 登录！';
      final mid = scrambleTextFrame(sample, 0.25, random: math.Random(7));
      final sampleRunes = sample.runes.toList();
      final midRunes = mid.runes.toList();
      expect(midRunes.length, sampleRunes.length);
      // Spaces and punctuation remain identical.
      for (var i = 0; i < sampleRunes.length; i++) {
        final ch = String.fromCharCode(sampleRunes[i]);
        if (ch == ' ' || ch == '-' || ch == '·' || ch == '！') {
          expect(String.fromCharCode(midRunes[i]), ch);
        }
      }
      // Resolved prefix stays exact, and progress 1.0 returns target verbatim.
      expect(mid.startsWith('修复 '), isTrue);
      expect(scrambleTextFrame(sample, 1.0, random: math.Random(7)), sample);
    });

    testWidgets('degrades to FluidTextSwap when disabled', (tester) async {
      await tester.pumpWidget(_harness(textScramble: false, child: const TextScramble('新对话')));
      expect(find.byType(FluidTextSwap), findsOneWidget);
      expect(find.text('新对话'), findsOneWidget);
    });

    testWidgets('locks bounding box size with zero jitter and settles cleanly when enabled', (tester) async {
      await tester.pumpWidget(
        _harness(textScramble: true, child: const TextScramble('新对话', key: ValueKey('scramble'))),
      );
      expect(find.text('新对话'), findsOneWidget);

      // Switch to new title -> scramble runs with locked final box size.
      await tester.pumpWidget(
        _harness(textScramble: true, child: const TextScramble('修复登录按钮重复提交', key: ValueKey('scramble'))),
      );
      final midSize = tester.getSize(find.byKey(const ValueKey('scramble')));
      // Mid-scramble uses dual-layer Stack with hidden final Text.
      expect(
        find.descendant(of: find.byKey(const ValueKey('scramble')), matching: find.byType(Opacity)),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 100));
      final duringSize = tester.getSize(find.byKey(const ValueKey('scramble')));
      expect(duringSize, midSize);

      // Settles past duration (220ms) to final plain Text with exact same size.
      await tester.pump(const Duration(milliseconds: 220));
      final finalSize = tester.getSize(find.byKey(const ValueKey('scramble')));
      expect(finalSize, midSize);
      expect(find.text('修复登录按钮重复提交'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('scramble')), matching: find.byType(Opacity)), findsNothing);
    });
  });

  group('DynamicToolbar, ExpandableToolbar & glassSelectionToolbar', () {
    testWidgets('DynamicToolbar springs in when enabled and passes through when disabled', (tester) async {
      await tester.pumpWidget(
        _harness(dynamicToolbar: false, child: const DynamicToolbar(child: Text('toolbar-item'))),
      );
      expect(find.text('toolbar-item'), findsOneWidget);
      expect(find.byType(Opacity), findsNothing);

      await tester.pumpWidget(
        _harness(dynamicToolbar: true, child: const DynamicToolbar(child: Text('toolbar-animated'))),
      );
      await tester.pump(const Duration(milliseconds: 40));
      final opacity = tester.widget<Opacity>(find.byType(Opacity));
      expect(opacity.opacity, inInclusiveRange(0.0, 1.0));
      await tester.pumpAndSettle();
      expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1.0);
    });

    testWidgets('ExpandableToolbar expands, dismisses on outside tap and Escape, and degrades cleanly', (tester) async {
      var dismissed = 0;
      Widget buildScene({required bool expanded, required bool dynamicMotion}) => _harness(
        dynamicToolbar: dynamicMotion,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              key: const ValueKey('outside-target'),
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: const SizedBox(width: 100, height: 40),
            ),
            ExpandableToolbar(
              expanded: expanded,
              onDismiss: () => dismissed++,
              panel: const Text('quick-actions'),
              bar: const Text('anchor-bar'),
            ),
          ],
        ),
      );

      // Collapsed: panel is absent, no GlassSurface.
      await tester.pumpWidget(buildScene(expanded: false, dynamicMotion: true));
      expect(find.text('anchor-bar'), findsOneWidget);
      expect(find.text('quick-actions'), findsNothing);
      expect(find.byType(GlassSurface), findsNothing);

      // Expand with spring motion.
      await tester.pumpWidget(buildScene(expanded: true, dynamicMotion: true));
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('quick-actions'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byType(GlassSurface), findsOneWidget);

      // Outside tap triggers onDismiss.
      await tester.tap(find.byKey(const ValueKey('outside-target')));
      await tester.pump();
      expect(dismissed, 1);

      // Escape key triggers onDismiss.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(dismissed, 2);

      // Collapse removes panel cleanly after exit animation.
      await tester.pumpWidget(buildScene(expanded: false, dynamicMotion: true));
      await tester.pumpAndSettle();
      expect(find.text('quick-actions'), findsNothing);
      expect(find.byType(GlassSurface), findsNothing);

      // Degraded mode (dynamicToolbar: false) snaps open and closed immediately.
      await tester.pumpWidget(buildScene(expanded: true, dynamicMotion: false));
      expect(find.text('quick-actions'), findsOneWidget);
      await tester.pumpWidget(buildScene(expanded: false, dynamicMotion: false));
      expect(find.text('quick-actions'), findsNothing);
    });

    testWidgets('glassSelectionToolbar uses DynamicToolbar only when enabled', (tester) async {
      Widget buildSelection(bool dynamicMotion) => _harness(
        dynamicToolbar: dynamicMotion,
        child: Builder(
          builder: (context) => glassSelectionToolbar(
            context,
            const TextSelectionToolbarAnchors(primaryAnchor: Offset(160, 120)),
            [ContextMenuButtonItem(label: '复制', onPressed: () {})],
          ),
        ),
      );

      await tester.pumpWidget(buildSelection(false));
      expect(find.byType(DynamicToolbar), findsNothing);
      expect(find.text('复制'), findsOneWidget);

      await tester.pumpWidget(buildSelection(true));
      expect(find.byType(DynamicToolbar), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget);
    });
  });
}
