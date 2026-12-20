// A wheel's notch is played out over frames; a touchpad's small steps pass through.
import 'package:dsh_app/desktop/wheel_glide.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<double> sent;
  late List<FrameCallback> frames;
  late WheelGlide glide;
  var now = Duration.zero;

  setUp(() {
    sent = [];
    frames = [];
    now = Duration.zero;
    glide = WheelGlide(send: (event) => sent.add((event as PointerScrollEvent).scrollDelta.dy), schedule: frames.add);
  });

  PointerScrollEvent wheel(double dy, {PointerDeviceKind kind = PointerDeviceKind.mouse}) =>
      PointerScrollEvent(kind: kind, scrollDelta: Offset(0, dy));

  void run([int count = 200]) {
    for (var i = 0; i < count && frames.isNotEmpty; i++) {
      now += const Duration(microseconds: 16667);
      frames.removeAt(0)(now);
    }
  }

  test('a notch arrives whole, in steps that only get smaller, the first on the frame of the turn', () {
    expect(glide.take(wheel(100)), isTrue);
    expect(sent, hasLength(1), reason: 'at once');
    run();
    expect(sent.reduce((a, b) => a + b), closeTo(100, 1e-6));
    expect(sent.length, inInclusiveRange(8, 24), reason: 'about a fifth of a second at 60 Hz');
    for (var i = 2; i < sent.length - 1; i++) {
      expect(sent[i], lessThanOrEqualTo(sent[i - 1] + 1e-9));
    }
    expect(frames, isEmpty, reason: 'nothing keeps ticking once it is given');
  });

  test('notches add up, and a turn the other way drops what was left', () {
    glide
      ..take(wheel(100))
      ..take(wheel(100));
    run();
    expect(sent.reduce((a, b) => a + b), closeTo(200, 1e-6));

    sent.clear();
    glide.take(wheel(100));
    run(2);
    glide.take(wheel(-100));
    final up = sent.reduce((a, b) => a + b);
    sent.clear();
    run();
    expect(sent.every((step) => step < 0), isTrue);
    expect(sent.reduce((a, b) => a + b) + up, lessThan(up), reason: 'ends above where it turned');
  });

  test('another pane, mouse or view never inherits a wheel tail', () {
    for (final event in const [
      PointerScrollEvent(position: Offset(500, 0), scrollDelta: Offset(0, 100)),
      PointerScrollEvent(device: 5, scrollDelta: Offset(0, 100)),
      PointerScrollEvent(viewId: 7, scrollDelta: Offset(0, 100)),
    ]) {
      glide.take(wheel(300));
      sent.clear();
      glide.take(event);
      run();
      expect(sent.reduce((a, b) => a + b), closeTo(100, 1e-6));
    }
  });

  test('a touchpad, a precise wheel and other events are left as they are', () {
    expect(glide.take(wheel(6)), isFalse);
    expect(glide.take(wheel(100, kind: PointerDeviceKind.trackpad)), isFalse);
    expect(glide.take(const PointerHoverEvent()), isFalse);
    expect(sent, isEmpty);
    expect(frames, isEmpty);
  });
}
