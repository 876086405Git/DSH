// A clip as the wallpaper, playing (lib/wallpaper/wallpaper_video.dart): one looping player at the
// wallpaper's volume, nothing on screen until its first frame is; it holds where it is while the
// app is behind and goes on in front; closed when nothing shows it. The backdrop lays its texture
// over the bake, and the bars' bands show it too.

import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/wallpaper/wallpaper_video.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('dsh/launch_clip');
  late List<String> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      calls.add(
        '${call.method}${call.method == 'open' ? ' loop=${args['loop']}' : ''}'
        '${args.containsKey('volume') ? ' volume=${args['volume']}' : ''}',
      );
      return call.method == 'open' ? {'texture': 9, 'rotation': 90} : null;
    });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
  );

  Future<void> showing(WidgetTester tester) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    channel.name,
    const StandardMethodCodec().encodeMethodCall(const MethodCall('showing', {'texture': 9})),
    (_) {},
  );

  testWidgets('loops at its volume, shows once a frame is up, pauses behind, closes when let go', (tester) async {
    final video = WallpaperVideo('/w.mp4')..volume = 0.3;
    await tester.pump();
    expect(calls, ['open loop=true volume=0.0', 'volume volume=0.3', 'play']);
    expect(video.texture, isNull, reason: 'no frame on it yet: the bake shows');
    await showing(tester);
    expect(video.texture, 9);
    expect(video.quarterTurns, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(calls.skip(3), ['pause', 'play']);

    video.volume = 0.3;
    video.volume = 1.4;
    await tester.pump();
    expect(calls.last, 'volume volume=1.0');
    video.dispose();
    await tester.pump();
    expect(calls.last, 'close');
  });

  testWidgets('the backdrop lays the texture over the bake, and the bars\' band shows it too', (tester) async {
    final video = WallpaperVideo('/w.mp4');
    addTearDown(video.dispose);
    await tester.pump();
    final picture = BackdropPicture(
      image: null,
      video: BackdropVideo(
        clip: video,
        size: const Size(1080, 1920),
        window: const Rect.fromLTRB(0, 0, 1, 1),
        veilTop: const Color(0xFFEFF2FA),
        veilBottom: const Color(0xFFE6EAF5),
        sigma: 4,
        tone: 0.2,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: AppBackdrop(
          picture: picture,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(height: 120, child: BackdropVeil(solidHeight: ValueNotifier(80))),
          ),
        ),
      ),
    );
    expect(find.byType(Texture), findsNothing);
    // Before the video texture is ready, the static poster veil backs the band.
    expect(find.descendant(of: find.byType(BackdropVeil), matching: find.byType(CustomPaint)), findsOneWidget);
    await showing(tester);
    await tester.pump();
    // The page's layer, and the band's.
    expect(find.byType(Texture), findsNWidgets(2));
    expect(tester.widget<Texture>(find.byType(Texture).first).textureId, 9);
    expect(find.byType(ImageFiltered), findsNWidgets(2), reason: 'blurred as the bake is');
    // The band's ShaderMask is sized to the cropped masked band (solid + feather + 2px cushion),
    // strictly smaller than the full viewport while keeping the anti-hairline cushion.
    final veilSize = tester.getSize(find.byType(BackdropVeil));
    final maskSize = tester.getSize(find.descendant(of: find.byType(BackdropVeil), matching: find.byType(ShaderMask)));
    expect(maskSize.width, veilSize.width);
    expect(maskSize.height, 80 + 14 + 2);
    expect(maskSize.height, lessThan(veilSize.height));
    // Once live video is playing at full fade, the static poster veil is omitted so it cannot bleed through the feather.
    expect(find.descendant(of: find.byType(BackdropVeil), matching: find.byType(CustomPaint)), findsNothing);
  });

  testWidgets('showing returned from open shows immediately, and early showing events are replayed', (tester) async {
    var nextId = 20;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      calls.add(call.method);
      if (call.method == 'open') {
        final id = nextId++;
        if (args['path'] == '/early.mp4') {
          // Simulate a native first-frame callback arriving before open() completes on Dart.
          await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(MethodCall('showing', {'texture': id})),
            (_) {},
          );
          return {'texture': id, 'rotation': 0, 'showing': false};
        }
        return {'texture': id, 'rotation': 180, 'showing': true};
      }
      return null;
    });

    final instant = WallpaperVideo('/instant.mp4');
    addTearDown(instant.dispose);
    await tester.pump();
    expect(instant.texture, 20, reason: 'showing: true in open reply surfaces immediately');
    expect(instant.quarterTurns, 2);

    final early = WallpaperVideo('/early.mp4');
    addTearDown(early.dispose);
    await tester.pump();
    expect(early.texture, 21, reason: 'buffered showing callback is replayed on listen()');
  });

  testWidgets('provider pauses and stays warm briefly across route changes, then closes after linger', (tester) async {
    final prevLinger = WallpaperVideo.linger;
    WallpaperVideo.linger = const Duration(seconds: 2);
    addTearDown(() => WallpaperVideo.linger = prevLinger);

    final container = ProviderContainer();
    addTearDown(container.dispose);

    final sub1 = container.listen(wallpaperVideoProvider('/warm.mp4'), (_, _) {});
    final first = sub1.read();
    await tester.pump();
    await showing(tester);
    expect(first.texture, 9);
    expect(calls.where((c) => c.startsWith('open')), hasLength(1));

    // Leaving the chat page pauses without closing the native player.
    sub1.close();
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls.last, 'pause');
    expect(calls.contains('close'), isFalse);

    // Returning within the linger window reuses the exact warm player and resumes immediately.
    final sub2 = container.listen(wallpaperVideoProvider('/warm.mp4'), (_, _) {});
    expect(sub2.read(), same(first));
    await tester.pump();
    expect(calls.last, 'play');
    expect(calls.where((c) => c.startsWith('open')), hasLength(1));

    // Leaving for longer than linger closes the native decoder cleanly.
    sub2.close();
    await tester.pump(const Duration(seconds: 3));
    expect(calls.last, 'close');
  });
}
