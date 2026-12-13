import 'dart:async';
import 'dart:io' show Platform;

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'performance_policy.dart';

/// Marks a low-priority ambient animation (breathing cursor/dot, slow idle sprite)
/// so [RefreshRateService] ignores frames driven exclusively by passive tickers.
class PassiveMotionHandle {
  bool _active = false;

  void setActive(bool active) {
    if (_active == active) return;
    _active = active;
    RefreshRateService.instance._adjustPassiveTickers(active ? 1 : -1);
  }

  void dispose() => setActive(false);
}

/// Tells the platform when the app wants the screen's fastest refresh rate.
///
/// [RefreshRateMode.auto]: while Flutter is producing frames at animation cadence
/// (scrolling, springs, streaming output) the window asks for the fastest mode at its
/// resolution; after [idleAfter] without motion frames it drops the preference and the
/// system decides again. Blinking cursors (500 ms) and slow idle sprites (20 fps / 50 ms)
/// do not start or hold up 120 Hz.
/// [RefreshRateMode.max] keeps it pinned; [RefreshRateMode.system] never declares one.
///
/// Some ROMs (HyperOS, OriginOS, ColorOS) cap third-party apps at 60 Hz unless the app
/// asks, and once it does they show the per-app refresh-rate switch as an in-app setting
/// — so the app has to offer the choice itself, including handing the decision back.
///
/// HarmonyOS has no such switch, and its native side times out without periodic renewal
/// ([renewEvery]), so motion frames renew there while Android only sends edges.
class RefreshRateService {
  RefreshRateService._();

  static final RefreshRateService instance = RefreshRateService._();

  /// The channel MainActivity already serves for the app.
  @visibleForTesting
  static MethodChannel channel = const MethodChannel('dsh/app');

  /// The OS by Dart's name for it, so a test can be on another one.
  @visibleForTesting
  static String operatingSystem = Platform.operatingSystem;

  /// How long after the last motion frame the preference is released.
  static const idleAfter = Duration(milliseconds: 700);

  /// Frames this close together are animating: ~22 fps (45 ms), so a 24 Hz/30 Hz
  /// LTPO panel (~41.7 ms / ~33.3 ms + jitter) still counts, while a 20 fps (50 ms)
  /// idle sprite and a half-second cursor blink never pin 120 Hz.
  static const motionGap = Duration(milliseconds: 45);

  /// This many consecutive gaps at [motionGap] or faster count as motion.
  static const motionFrames = 2;

  /// HarmonyOS: how often motion says so again. The native side stops by itself without it,
  /// so a UI thread that stops answering can't leave 120 running.
  static const renewEvery = Duration(seconds: 1);

  RefreshRateMode _mode = RefreshRateMode.auto;
  bool _active = false;
  bool _started = false;
  Timer? _idle;

  /// One timer per idle stretch, not one per frame: a held frame's time stamp, the
  /// clock's time for it, and the latest frame held since. On firing the timer
  /// waits out whatever is left after that latest frame.
  Duration _anchor = Duration.zero;
  DateTime _anchorAt = DateTime(0);
  Duration _heldAt = Duration.zero;
  Duration _lastFrame = Duration.zero;
  Duration _renewedAt = Duration.zero;
  int _motionRun = 0;
  int _passiveTickers = 0;
  bool _passiveFrame = false;
  bool _pointerMoved = false;
  int? _activeTickersOverride;

  RefreshRateMode get mode => _mode;

  @visibleForTesting
  int get passiveTickerCount => _passiveTickers;

  /// Registers the frame listener and sends the initial mode. Safe to call twice.
  void start() {
    if (_started || _systemDecides) return;
    _started = true;
    // Widget tests have no platform side and must not leave timers behind; the mode is
    // still sent so a test can assert the channel traffic.
    if (!_testing) {
      WidgetsBinding.instance.addPersistentFrameCallback(_onFrame);
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointerEvent);
    }
    _sendMode();
  }

  void _onPointerEvent(PointerEvent event) {
    if (event is PointerDownEvent ||
        event is PointerMoveEvent ||
        event is PointerUpEvent ||
        event is PointerScrollEvent ||
        event is PointerPanZoomUpdateEvent) {
      _pointerMoved = true;
    }
  }

  void _adjustPassiveTickers(int delta) {
    _passiveTickers = (_passiveTickers + delta).clamp(0, 1 << 20);
  }

  /// Marks the upcoming frame as triggered by a passive source (e.g. a 30 fps
  /// animated wallpaper) so it alone does not raise 120 Hz.
  void markPassiveFrame() {
    _passiveFrame = true;
  }

  static bool get _testing => Platform.environment.containsKey('FLUTTER_TEST');

  /// HarmonyOS native voting requires periodic renewals while motion continues.
  static bool get _renews => operatingSystem == 'ohos';

  /// iOS paces frames itself (ProMotion); nothing to ask for.
  static bool get _systemDecides => operatingSystem == 'ios';

  /// Called by the settings row and by the stored preference after launch.
  Future<void> setMode(RefreshRateMode mode) async {
    if (_mode == mode || _systemDecides) return;
    _mode = mode;
    _idle?.cancel();
    _idle = null;
    if (mode != RefreshRateMode.auto) {
      _active = false;
      _motionRun = 0;
    }
    _sendMode();
  }

  void _onFrame(Duration timeStamp) {
    final passiveFrame = _passiveFrame;
    final pointerMoved = _pointerMoved;
    _passiveFrame = false;
    _pointerMoved = false;
    if (_mode != RefreshRateMode.auto) return;
    final activeTickers = _activeTickersOverride ?? SchedulerBinding.instance.transientCallbackCount;
    // Ignore frames driven solely by ambient breathers or 30 fps wallpapers so they
    // never start or hold 120 Hz, without resetting _motionRun between touch samples.
    if (!pointerMoved && activeTickers <= _passiveTickers && (_passiveTickers > 0 || passiveFrame)) {
      return;
    }
    _motionRun = timeStamp - _lastFrame <= motionGap ? _motionRun + 1 : 0;
    _lastFrame = timeStamp;
    if (_motionRun < motionFrames) return;
    _hold(timeStamp);
    if (_active && (!_renews || timeStamp - _renewedAt < renewEvery)) return;
    _active = true;
    _renewedAt = timeStamp;
    _sendActive(true);
  }

  /// Releases [idleAfter] after the frame at [timeStamp], unless a later one is held.
  void _hold(Duration timeStamp) {
    _heldAt = timeStamp;
    if (_idle != null) return;
    _anchor = timeStamp;
    _anchorAt = clock.now();
    _idle = Timer(idleAfter, _idleCheck);
  }

  /// Measured from now, so a timer that ran late doesn't add its delay.
  void _idleCheck() {
    final lastAt = _anchorAt.add(_heldAt - _anchor);
    final left = idleAfter - clock.now().difference(lastAt);
    if (left > Duration.zero) {
      _anchor = _heldAt;
      _anchorAt = lastAt;
      _idle = Timer(left, _idleCheck);
      return;
    }
    _idle = null;
    _release();
  }

  void _release() {
    if (!_active) return;
    _active = false;
    _sendActive(false);
  }

  void _sendMode() => _send('setRefreshRateMode', {'mode': _mode.name});

  void _sendActive(bool active) => _send('setFrameActive', {'active': active});

  void _send(String method, Map<String, Object?> arguments) {
    unawaited(channel.invokeMethod<void>(method, arguments).catchError((Object _) {}));
  }

  /// Test seam: a frame, since tests don't register the listener.
  @visibleForTesting
  void frameForTest(Duration timeStamp, {int? activeTickers, bool pointerMoved = false}) {
    _activeTickersOverride = activeTickers;
    if (pointerMoved) _pointerMoved = true;
    try {
      _onFrame(timeStamp);
    } finally {
      _activeTickersOverride = null;
    }
  }

  /// Test seam: forget the listener, the timer and the current mode.
  @visibleForTesting
  void resetForTest() {
    _idle?.cancel();
    _idle = null;
    _mode = RefreshRateMode.auto;
    _active = false;
    _started = false;
    _lastFrame = Duration.zero;
    _renewedAt = Duration.zero;
    _motionRun = 0;
    _passiveTickers = 0;
    _passiveFrame = false;
    _pointerMoved = false;
    _activeTickersOverride = null;
  }
}
