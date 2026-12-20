// A mouse wheel on a computer: each notch arrives as one jump of a hundred pixels, and a
// list that jumps reads as stutter. Here a notch is spread over the next frames, easing
// out, the way browsers scroll. It works on the events themselves, so every scrollable
// gets it, nested ones hand over at their ends as before, and Shift still turns it sideways.
//
// A touchpad already reports small steps (or a pan); those pass through untouched.

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';

class WheelGlide {
  WheelGlide({required this.send, void Function(FrameCallback tick)? schedule})
    : _schedule = schedule ?? ((tick) => SchedulerBinding.instance.scheduleFrameCallback(tick));

  /// Where the played-out steps go: the binding's own handling.
  final void Function(PointerEvent event) send;
  final void Function(FrameCallback tick) _schedule;

  /// A wheel's notch is 100 or more; anything finer is a touchpad or a precise wheel.
  static const _notch = 40.0;

  /// How fast what is left runs out: nine tenths of it in a sixth of a second.
  static const _tau = 0.07;

  /// More than this waiting means the wheel is spun: it catches up instead of lagging.
  static const _most = 1200.0;

  Offset _left = Offset.zero;
  PointerScrollEvent? _from;
  Duration? _at;
  bool _ticking = false;

  /// Takes a wheel's notch to play out; false for anything else, which goes on as it is.
  bool take(PointerEvent event) {
    if (event is! PointerScrollEvent || event.kind != PointerDeviceKind.mouse) return false;
    final delta = event.scrollDelta;
    if (delta.distance < _notch) return false;
    final from = _from;
    if (from != null &&
        (from.viewId != event.viewId ||
            from.device != event.device ||
            (from.position - event.position).distance > 80)) {
      _left = Offset.zero;
    }
    // Turned the other way: what was left of the old way is dropped.
    _left = Offset(
      _left.dx * delta.dx < 0 ? delta.dx : _left.dx + delta.dx,
      _left.dy * delta.dy < 0 ? delta.dy : _left.dy + delta.dy,
    );
    if (_left.distance > _most) _left = _left / _left.distance * _most;
    _from = event;
    if (!_ticking) {
      // The first part at once: the list answers on the frame of the turn.
      _step(1 / 60);
      _next();
    }
    return true;
  }

  void _next() {
    if (_left == Offset.zero) {
      _ticking = false;
      _at = null;
      return;
    }
    _ticking = true;
    _schedule(_tick);
  }

  void _tick(Duration now) {
    final last = _at;
    _at = now;
    final seconds = last == null ? 1 / 60 : (now - last).inMicroseconds / Duration.microsecondsPerSecond;
    _step(seconds.clamp(1 / 240, 1 / 20));
    _next();
  }

  void _step(double seconds) {
    final from = _from!;
    var step = _left * (1 - math.exp(-seconds / _tau));
    // The tail is given whole: no crawling over the last pixel.
    if ((_left - step).distance < 0.75) step = _left;
    _left -= step;
    send(
      PointerScrollEvent(
        viewId: from.viewId,
        timeStamp: from.timeStamp,
        kind: from.kind,
        device: from.device,
        position: from.position,
        scrollDelta: step,
        embedderId: from.embedderId,
      ),
    );
  }
}
