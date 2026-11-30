// A clip as the wallpaper, playing (lib/wallpaper/wallpaper_video.dart): one looping player at the
// wallpaper's volume, nothing on screen until its first frame is; it holds where it is while the
// app is behind and goes on in front; closed when nothing shows it. The backdrop lays its texture
// over the bake, and the bars' bands show it too.

import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/wallpaper/wallpaper_video.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
    await showing(tester);
    await tester.pump();
    // The page's layer, and the band's.
    expect(find.byType(Texture), findsNWidgets(2));
    expect(tester.widget<Texture>(find.byType(Texture).first).textureId, 9);
    expect(find.byType(ImageFiltered), findsNWidgets(2), reason: 'blurred as the bake is');
  });
}
