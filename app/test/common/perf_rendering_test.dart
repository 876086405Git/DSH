import 'package:dsh_app/companion/companion_appearance.dart';
import 'package:dsh_app/ui/common/edge_fade.dart';
import 'package:dsh_app/ui/common/scroll_edge_fade.dart';
import 'package:dsh_app/ui/common/status_chip.dart';
import 'package:dsh_app/ui/companion/companion_backdrop.dart';
import 'package:dsh_app/ui/theme/backdrop_frame.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/wallpaper/clip_texture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeClipTexture extends ChangeNotifier implements ClipTexture {
  @override
  int? texture = 1;

  @override
  int quarterTurns = 0;
}

void main() {
  group('ScrollEdgeFade zero-layer vertical mask', () {
    testWidgets('content that fits allocates zero compositing layer', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 400,
              child: ScrollEdgeFade(
                child: ListView(children: const [SizedBox(height: 120, child: Text('fits'))]),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final render = tester.renderObject<RenderHorizontalEdgeFade>(find.byType(EdgeFadeMask));
      expect(render.axis, Axis.vertical);
      expect(render.start, 0);
      expect(render.end, 0);
      expect(render.alwaysNeedsCompositing, isFalse);
      expect(find.byType(ShaderMask), findsNothing);
    });

    testWidgets('overflowing list fades only edges with offscreen content', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 200,
              child: ScrollEdgeFade(
                child: ListView.builder(
                  controller: controller,
                  itemCount: 20,
                  itemBuilder: (_, i) => SizedBox(height: 40, child: Text('item $i')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final render = tester.renderObject<RenderHorizontalEdgeFade>(find.byType(EdgeFadeMask));
      expect(render.start, 0);
      expect(render.end, greaterThan(0));
      expect(render.alwaysNeedsCompositing, isTrue);

      controller.jumpTo(120);
      await tester.pump();
      expect(render.start, greaterThan(0));
      expect(render.end, greaterThan(0));

      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump();
      expect(render.start, greaterThan(0));
      expect(render.end, 0);
    });
  });

  group('StatusDot / AnimatedStatusDot lazy animation controller', () {
    testWidgets('non-busy tones do not create a pulse ticker; busy creates, disposes, and recreates cleanly', (
      tester,
    ) async {
      final tone = ValueNotifier(StatusTone.ok);
      addTearDown(tone.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: ValueListenableBuilder<StatusTone>(
              valueListenable: tone,
              builder: (_, value, _) => Column(
                children: [
                  StatusDot(tone: value),
                  AnimatedStatusDot(tone: value),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final dotFades = find.descendant(of: find.byType(StatusDot), matching: find.byType(FadeTransition));
      expect(dotFades, findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Switching to busy lazily starts the breathing FadeTransition.
      tone.value = StatusTone.busy;
      await tester.pump();
      expect(dotFades, findsNWidgets(2));
      expect(tester.binding.hasScheduledFrame, isTrue);
      final before = [for (final w in tester.widgetList<FadeTransition>(dotFades)) w.opacity];

      // Leaving busy stops the pulse ticker (no scheduled frames) while preserving animation reuse.
      tone.value = StatusTone.warn;
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Returning to busy reuses the exact same Animation instances.
      tone.value = StatusTone.busy;
      await tester.pump();
      final after = [for (final w in tester.widgetList<FadeTransition>(dotFades)) w.opacity];
      expect(after, pairwiseCompare(before, identical, 'reuses pulse animation'));
      expect(tester.takeException(), isNull);
    });
  });

  group('BackdropVeil video band cropped blur', () {
    testWidgets('clips video texture to band + 3*sigma before applying ImageFiltered blur', (tester) async {
      final clip = _FakeClipTexture();
      addTearDown(clip.dispose);
      const area = Size(400, 800);
      const sigma = 10.0;
      const bandHeight = 60.0;
      const feather = 14.0;
      final video = BackdropVideo(
        clip: clip,
        size: const Size(1080, 1920),
        window: const Rect.fromLTWH(0, 0, 1, 1),
        veilTop: const Color(0xFFF0F4F8),
        veilBottom: const Color(0xFFE0E8F0),
        sigma: sigma,
        tone: 0.3,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: SizedBox(
            width: area.width,
            height: area.height,
            child: AppBackdrop(
              picture: BackdropPicture(image: null, video: video),
              child: BackdropFrame(
                origin: const Offset(20, 40),
                area: area,
                child: SizedBox(
                  width: 360,
                  height: 700,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [BackdropVeil.top(height: bandHeight, feather: feather)],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final bandFilter = find.descendant(of: find.byType(BackdropVeil), matching: find.byType(ImageFiltered));
      expect(bandFilter, findsOneWidget);
      final filteredSize = tester.getSize(bandFilter);
      // bandInArea is [40..114] vertically; inflated by 3*sigma (30) -> [10..144] = 134 dp tall,
      // well below the full 800 dp screen height.
      expect(filteredSize.height, closeTo(bandHeight + feather + 2 * 3 * sigma, 0.5));
      expect(filteredSize.height, lessThan(area.height / 2));
      expect(tester.takeException(), isNull);
    });
  });

  group('CompanionRoomBackdrop custom photo blur', () {
    testWidgets('applies photo ImageFiltered even when glass blur is disabled and highContrast is on', (tester) async {
      final baseTheme = buildLightTheme();
      final noGlassSurfaces = baseTheme.extension<DshSurfaces>()!.copyWith(blurEnabled: false);
      final noGlassTheme = baseTheme.copyWith(
        extensions: [
          for (final ext in baseTheme.extensions.values) ext is DshSurfaces ? noGlassSurfaces : ext,
        ],
      );

      Future<Widget> buildPhotoFrame(double blur, {int? frame = 0}) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: noGlassTheme,
            home: MediaQuery(
              data: const MediaQueryData(size: Size(360, 640), highContrast: true),
              child: CompanionRoomBackdrop(
                appearance: CompanionAppearance(
                  backdrop: CompanionBackdropKind.image,
                  imagePath: '/virtual/room-photo.png',
                  imageBlur: blur,
                ),
              ),
            ),
          ),
        );
        final imageWidget = tester.widget<Image>(
          find.descendant(of: find.byType(CompanionRoomBackdrop), matching: find.byType(Image)),
        );
        final ctx = tester.element(find.descendant(of: find.byType(CompanionRoomBackdrop), matching: find.byType(Image)));
        return imageWidget.frameBuilder!(ctx, const SizedBox.shrink(), frame, false);
      }

      // First-frame guard: frame == null returns fallback without rendering scrim/blur over empty image.
      final pending = await buildPhotoFrame(18, frame: null);
      await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: pending));
      expect(find.byType(ImageFiltered), findsNothing);

      // Blur == 0 -> no ImageFiltered.
      final sharp = await buildPhotoFrame(0);
      await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: sharp));
      expect(find.byType(ImageFiltered), findsNothing);

      // Blur == 18 -> applies ImageFiltered even though glass blur is off and highContrast is on.
      final blurred = await buildPhotoFrame(18);
      await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: blurred));
      expect(
        find.byType(ImageFiltered),
        findsOneWidget,
        reason: 'independent photo blur slider must keep working when glass blur is off or highContrast is on',
      );
      expect(tester.takeException(), isNull);
    });
  });
}
