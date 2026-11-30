import 'package:clock/clock.dart';
import 'package:dsh_app/feel/feel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
      native.add('${call.method} ${call.arguments}');
      return null;
    });
  });

  tearDown(() {
    Feel.debugReset();
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(channel, null);
  });

  test("without dsh/feel the haptics are Flutter's own and there are no sounds", () async {
    Feel.debugReset();
    Feel.tick();
    Feel.tap();
    Feel.error();
    Feel.cue(Cue.done);
    await pumpEventQueue();
    expect(flutter, [
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.heavyImpact',
    ]);
    expect(native, isEmpty);
  });

  test('dsh/feel plays each kind by name, and nothing once turned off', () async {
    Feel.debugReset(native: true);
    Feel.toggle(true);
    Feel.warning();
    Feel.cue(Cue.micOn);
    Feel.prefs.value = const FeelPrefs(haptics: false, sounds: false);
    Feel.press();
    Feel.cue(Cue.send);
    await pumpEventQueue();
    expect(native, ['haptic on', 'haptic warning', 'play mic_on']);
    expect(flutter, isEmpty);
  });

  test('a streaming reply ticks at most every streamGap', () async {
    Feel.debugReset(native: true);
    var now = DateTime(2026);
    withClock(Clock(() => now), () {
      Feel.stream();
      now = now.add(const Duration(milliseconds: 40));
      Feel.stream();
      now = now.add(Feel.streamGap);
      Feel.stream();
      Feel.prefs.value = const FeelPrefs(streamHaptics: false);
      now = now.add(Feel.streamGap);
      Feel.stream();
    });
    await pumpEventQueue();
    expect(native, ['haptic stream', 'haptic stream']);
  });
}
