// A custom launch screen's clip with sound: it is read on import (CustomLaunch.audio), kept with
// the user's switch (CustomLaunch.sound), and the player is opened at full volume only when both
// say so; the native side keeps it quiet with the ringer on silent or vibrate.

import 'dart:io';

import 'package:dsh_app/launch/custom_launch.dart';
import 'package:dsh_app/launch/launch_video.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  CustomLaunch clip({bool audio = true, bool sound = true}) => CustomLaunch(
    kind: LaunchMediaKind.video,
    path: '/clip.mp4',
    poster: '/poster.png',
    width: 90,
    height: 160,
    durationMs: 1000,
    audio: audio,
    sound: sound,
  );

  test('stored: whether it has sound and whether it plays; old entries had none and would play', () {
    final c = clip(sound: false);
    expect(CustomLaunch.fromJson(c.toJson()), c);
    expect(c.toJson(), containsPair('audio', true));
    expect(c.toJson(), containsPair('sound', false));
    final old = CustomLaunch.fromJson(clip().toJson()..remove('audio'))!;
    expect((old.audio, old.sound, old.hasSound), (false, true, false));
    expect(clip().copyWith(sound: false).sound, isFalse);
    // A picture never shows the switch.
    expect(
      const CustomLaunch(kind: LaunchMediaKind.image, path: '/p.png', width: 1, height: 1, audio: true).hasSound,
      isFalse,
    );
  });

  testWidgets('opened at full volume when it has sound and the switch is on, silent otherwise', (tester) async {
    final dir = Directory.systemTemp.createTempSync('dsh-launch-sound-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final poster = File('${dir.path}/poster.png')..writeAsBytesSync(_png);
    const channel = MethodChannel('dsh/launch_clip');
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    for (final (audio, sound, volume) in [(true, true, 1.0), (true, false, 0.0), (false, true, 0.0)]) {
      final opens = <Map<Object?, Object?>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') {
          opens.add(call.arguments as Map<Object?, Object?>);
          return {'texture': 7};
        }
        return null;
      });
      final media = (await tester.runAsync(() async {
        final opened = await LaunchClip.open(
          CustomLaunch(
            kind: LaunchMediaKind.video,
            path: '${dir.path}/clip.mp4',
            poster: poster.path,
            width: 90,
            height: 160,
            durationMs: 1000,
            audio: audio,
            sound: sound,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        return opened;
      }))!;
      expect(opens, hasLength(1));
      expect(opens.single['volume'], volume, reason: 'audio $audio, sound $sound');
      // Played once: never looping.
      expect(opens.single['loop'], isFalse);
      media.dispose();
    }
  });
}

/// A 1 × 1 PNG.
final _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, //
  0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0, //
  0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, //
  0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);
