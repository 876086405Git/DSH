import 'package:clock/clock.dart';
import 'package:dsh_app/feel/feel.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('dsh/feel');
  late List<String> flutter;
  late List<String> native;

  setUp(() {
    flutter = [];
    native = [];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') flutter.add('${call.arguments}');
      return null;
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      native.add(switch (call.method) {
        'patterns' => 'patterns ${(call.arguments as Map).keys.join(',')}',
        _ => '${call.method} ${call.arguments}',
      });
      return call.method == 'probe' ? {'haptics': true, 'sounds': false} : null;
    });
  });

  tearDown(() {
    Feel.debugReset();
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(channel, null);
  });

  test("without dsh/feel each haptic is the nearest of Flutter's own, and there are no sounds", () async {
    Feel.debugReset();
    Feel.tick();
    Feel.tap();
    // Three beats: the strongest, once (the rhythm would need timers outliving the test).
    Feel.moment(Haptic.error, Cue.error);
    await pumpEventQueue();
    expect(flutter, [
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.heavyImpact',
    ]);
    expect(native, isEmpty);
  });

  test('dsh/feel gets every pattern at startup, then plays them by name', () async {
    SharedPreferences.setMockInitialValues({});
    Feel.debugReset();
    await Feel.load();
    Feel.toggle(true);
    Feel.toggle(false);
    await pumpEventQueue();
    expect(native, ['probe null', 'patterns ${Haptic.values.map((h) => h.name).join(',')}', 'haptic on', 'haptic off']);
  });

  test('a haptic and its sound together; nothing once turned off, nothing in the background', () async {
    Feel.debugReset(native: true);
    Feel.moment(Haptic.question, Cue.question);
    Feel.prefs.value = const FeelPrefs(haptics: false, sounds: false);
    Feel.moment(Haptic.approval, Cue.approval);
    Feel.prefs.value = const FeelPrefs();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(() => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    Feel.moment(Haptic.error, Cue.error);
    await pumpEventQueue();
    expect(native, ['haptic question', 'play question']);
  });

  test('the launch: its haptic, and its sound unless that is turned off', () async {
    Feel.debugReset(native: true);
    await Feel.launch();
    Feel.prefs.value = const FeelPrefs(launchSound: false);
    await Feel.launch();
    await Feel.launch(withHaptic: false);
    await pumpEventQueue();
    expect(native, ['haptic launch', 'play launch', 'haptic launch']);
  });

  test('a skipped launch: its sound stops, and one still waiting for its file never starts', () async {
    Feel.debugReset(native: true);
    final waiting = Feel.launch();
    Feel.hush(Cue.launch);
    await waiting;
    await Feel.launch(withHaptic: false);
    Feel.hush(Cue.launch);
    await pumpEventQueue();
    expect(native, ['haptic launch', 'stop launch', 'play launch', 'stop launch']);
  });

  test('a reply\'s texture: at most every streamGap, a paragraph sooner, nothing when off', () async {
    Feel.debugReset(native: true);
    var now = DateTime(2026);
    withClock(Clock(() => now), () {
      expect(Feel.textureDue, isTrue);
      Feel.stream();
      now = now.add(const Duration(milliseconds: 40));
      // Too soon for any beat: the caller needn't work out which.
      expect(Feel.textureDue, isFalse);
      Feel.stream(StreamBeat.code);
      now = now.add(const Duration(milliseconds: 10));
      expect(Feel.textureDue, isTrue);
      Feel.stream(StreamBeat.paragraph);
      now = now.add(Feel.streamGap);
      Feel.tool();
      now = now.add(Feel.streamGap);
      Feel.tool(ok: false);
      Feel.prefs.value = const FeelPrefs(streamHaptics: false);
      now = now.add(Feel.streamGap);
      expect(Feel.textureDue, isFalse);
      Feel.stream();
    });
    await pumpEventQueue();
    expect(native, ['haptic stream', 'haptic streamBreak', 'haptic toolStart', 'haptic toolFail']);
  });

  group('what a streaming reply added', () {
    test('words', () {
      expect(streamBeatOf('Hello there', 5), StreamBeat.words);
    });

    test('a new paragraph, also when its two line breaks come in two pieces', () {
      expect(streamBeatOf('One.\n\nTwo', 4), StreamBeat.paragraph);
      expect(streamBeatOf('One.\n\nTwo', 5), StreamBeat.paragraph);
    });

    test('a break already felt is not felt again', () {
      expect(streamBeatOf('One.\n\nTwo more', 9), StreamBeat.words);
    });

    test('a list item, a heading, a quote', () {
      expect(streamBeatOf('Steps:\n- first', 6), StreamBeat.paragraph);
      expect(streamBeatOf('Intro\n## Part', 5), StreamBeat.paragraph);
      expect(streamBeatOf('So\n> quoted', 2), StreamBeat.paragraph);
    });

    test('a heading or numbered item whose marker came a piece before its space', () {
      expect(streamBeatOf('Intro\n##', 5), StreamBeat.words);
      expect(streamBeatOf('Intro\n## Heading', 8), StreamBeat.paragraph);
      expect(streamBeatOf('Steps\n1.', 5), StreamBeat.words);
      expect(streamBeatOf('Steps\n1. Item', 8), StreamBeat.paragraph);
      // Felt once: the next piece is words again.
      expect(streamBeatOf('Intro\n## Heading more', 16), StreamBeat.words);
    });

    test('inside a code block crisp; its fences firmer', () {
      expect(streamBeatOf('Look:\n```dart\n', 6), StreamBeat.paragraph);
      expect(streamBeatOf('Look:\n```dart\nfinal a = 1;\n\nfinal b', 14), StreamBeat.code);
      expect(streamBeatOf('```\ncode\n```', 9), StreamBeat.paragraph);
      expect(streamBeatOf('```\ncode\n```\nafter', 13), StreamBeat.words);
    });
  });

  test('the grammar holds: beats in order, strengths in range, texture lighter than outcomes', () {
    for (final h in Haptic.values) {
      expect(h.beats, isNotEmpty, reason: h.name);
      for (var i = 0; i < h.beats.length; i++) {
        final b = h.beats[i];
        expect(b.intensity, inInclusiveRange(0, 1), reason: h.name);
        expect(b.sharpness, inInclusiveRange(0, 1), reason: h.name);
        if (i > 0) expect(b.at, greaterThan(h.beats[i - 1].at), reason: h.name);
      }
    }
    double strongest(Haptic h) => h.beats.map((b) => b.intensity).reduce((a, b) => a > b ? a : b);
    final texture = Haptic.values.where((h) => h.isTexture).map(strongest);
    final outcomes = [Haptic.success, Haptic.approval, Haptic.question, Haptic.error].map(strongest);
    expect(texture.reduce((a, b) => a > b ? a : b), lessThan(outcomes.reduce((a, b) => a < b ? a : b)));
  });
}
