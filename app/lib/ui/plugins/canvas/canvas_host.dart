// Global runtime budget, watchdog, and circuit breaker for offline plugin canvases:
// - Hard singleton: at most 1 live canvas WebView across the entire App.
// - Off-screen / background auto-release after 15 s, immediate release on low memory.
// - 5 s ready timeout + 5 s heartbeat probe (2 missed pongs = 10 s hung JS watchdog).
// - Per-canvas 5-minute circuit breaker table triggering fallbackPanel degradation.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../plugins/native/native_state.dart' show nativeClockProvider;
import '../islands/island_platform.dart';

/// Timing defaults for the offline canvas runtime.
abstract final class CanvasTiming {
  static const readyTimeout = Duration(seconds: 5);
  static const heartbeatInterval = Duration(seconds: 5);
  static const maxMissedHeartbeats = 2;
  static const backgroundGrace = Duration(seconds: 15);
  static const circuitDuration = Duration(minutes: 5);
  static const defaultFaultThreshold = 2;
}

/// Why an active canvas lease was released by [CanvasHost].
enum CanvasReleaseReason {
  /// Displaced because another canvas was opened (hard singleton budget = 1).
  evicted,

  /// Displaced by the owning widget disposing or reloading cleanly.
  closed,

  /// Off-screen or app backgrounded past [CanvasTiming.backgroundGrace] (15 s).
  backgroundTimeout,

  /// Platform reported low memory (`TRIM_MEMORY_RUNNING_LOW` or worse).
  lowMemory,

  /// Shared WebView renderer crashed or was killed by the OS.
  rendererGone,

  /// Canvas never sent `ready` within [CanvasTiming.readyTimeout] (5 s).
  readyTimeout,

  /// Canvas failed to answer 2 consecutive 5 s heartbeat pings (10 s hang).
  watchdogTimeout,

  /// Canvas attempted a main-frame navigation outside its ephemeral origin.
  originEscape,
}

/// Fault categories tracked by the per-canvas circuit breaker.
enum CanvasFaultKind {
  /// 10 s hung main thread: trips the 5-minute circuit immediately.
  watchdogTimeout,

  /// Security escape attempt: trips the 5-minute circuit immediately.
  originEscape,

  /// Never reported `ready` in 5 s: trips after [CanvasHost.faultThreshold].
  readyTimeout,

  /// Asset load or bridge failure: trips after [CanvasHost.faultThreshold].
  loadError,

  /// OS killed shared WebView renderer: trips only if repeated.
  rendererGone,
}

/// Handle representing the single active canvas instance on [CanvasHost].
class CanvasLease {
  CanvasLease._({
    required this.package,
    required this.id,
    required this.key,
    required this.onRelease,
    required this.onPing,
  });

  final String package;
  final String id;
  final String key;
  final Future<void> Function(CanvasReleaseReason reason) onRelease;
  final void Function(int pingId) onPing;

  bool _released = false;
  bool _ready = false;
  bool _visible = true;

  bool get isReleased => _released;
  bool get isReady => _ready;
  bool get isVisible => _visible;
}

class _FaultHistory {
  final List<DateTime> times = [];
}

/// Manages the single live offline canvas slot, its watchdog timers, memory/background
/// release hooks, and per-canvas 5-minute circuit breaker table.
class CanvasHost extends ChangeNotifier {
  CanvasHost({
    IslandPlatform? platform,
    DateTime Function()? clock,
    this.readyTimeout = CanvasTiming.readyTimeout,
    this.heartbeatInterval = CanvasTiming.heartbeatInterval,
    this.maxMissedHeartbeats = CanvasTiming.maxMissedHeartbeats,
    this.backgroundGrace = CanvasTiming.backgroundGrace,
    this.circuitDuration = CanvasTiming.circuitDuration,
    this.faultThreshold = CanvasTiming.defaultFaultThreshold,
    bool observeLifecycle = true,
  }) : _platform = platform ?? IslandPlatform.instance,
       _clock = clock ?? DateTime.now {
    _events = _platform.events.listen(_onPlatformEvent);
    if (observeLifecycle) {
      _lifecycle = AppLifecycleListener(onHide: () => setBackground(true), onShow: () => setBackground(false));
    }
  }

  final IslandPlatform _platform;
  final DateTime Function() _clock;
  final Duration readyTimeout;
  final Duration heartbeatInterval;
  final int maxMissedHeartbeats;
  final Duration backgroundGrace;
  final Duration circuitDuration;
  final int faultThreshold;

  CanvasLease? _active;
  Timer? _readyTimer;
  Timer? _heartbeatTimer;
  Timer? _backgroundTimer;
  int _pingId = 0;
  bool _awaitingPong = false;
  int _missedPongs = 0;
  bool _background = false;
  bool _disposed = false;

  final Map<String, DateTime> _circuitUntil = {};
  final Map<String, _FaultHistory> _faults = {};
  StreamSubscription<IslandPlatformEvent>? _events;
  AppLifecycleListener? _lifecycle;

  static String keyOf(String package, String id) => '$package/$id';

  CanvasLease? get active => _active;

  bool get isBackground => _background;

  /// Whether `(package, id)` is currently circuit-broken for [circuitDuration].
  bool isCircuitOpen(String package, String id) => circuitUntil(package, id) != null;

  /// Expiry timestamp of an open circuit for `(package, id)`, or null if closed.
  DateTime? circuitUntil(String package, String id) {
    final key = keyOf(package, id);
    final until = _circuitUntil[key];
    if (until == null) return null;
    if (!_clock().isBefore(until)) {
      _circuitUntil.remove(key);
      return null;
    }
    return until;
  }

  /// Resets the circuit breaker and fault history for `(package, id)`.
  void clearCircuit(String package, String id) {
    final key = keyOf(package, id);
    final removed = _circuitUntil.remove(key) != null;
    _faults.remove(key);
    if (removed) _notify();
  }

  /// Records a runtime fault; severe faults (`watchdogTimeout`, `originEscape`) trip
  /// the 5-minute circuit immediately while transient faults trip at [faultThreshold].
  bool recordFault(String package, String id, CanvasFaultKind kind) {
    final key = keyOf(package, id);
    final now = _clock();
    final immediate = kind == CanvasFaultKind.watchdogTimeout || kind == CanvasFaultKind.originEscape;
    if (immediate) {
      _circuitUntil[key] = now.add(circuitDuration);
      _faults.remove(key);
      _notify();
      return true;
    }
    final history = _faults.putIfAbsent(key, _FaultHistory.new);
    final cutoff = now.subtract(circuitDuration);
    history.times.removeWhere((t) => !t.isAfter(cutoff));
    history.times.add(now);
    if (history.times.length >= faultThreshold) {
      _circuitUntil[key] = now.add(circuitDuration);
      _faults.remove(key);
      _notify();
      return true;
    }
    return false;
  }

  /// Acquires the single active canvas slot, immediately evicting any prior active canvas.
  CanvasLease acquire({
    required String package,
    required String id,
    required Future<void> Function(CanvasReleaseReason reason) onRelease,
    required void Function(int pingId) onPing,
  }) {
    if (_active != null) {
      unawaited(_releaseActive(CanvasReleaseReason.evicted));
    }
    final lease = CanvasLease._(
      package: package,
      id: id,
      key: keyOf(package, id),
      onRelease: onRelease,
      onPing: onPing,
    );
    _active = lease;
    _pingId = 0;
    _awaitingPong = false;
    _missedPongs = 0;
    _cancelTimers();
    _readyTimer = Timer(readyTimeout, () => _onReadyTimeout(lease));
    if (_background) {
      _startBackgroundTimer(lease);
    }
    _notify();
    return lease;
  }

  /// Marks [lease] ready, cancelling the 5 s startup timer and arming the 5 s heartbeat watchdog.
  void markReady(CanvasLease lease) {
    if (!_isCurrent(lease) || lease._ready) return;
    lease._ready = true;
    _readyTimer?.cancel();
    _readyTimer = null;
    if (lease._visible && !_background) {
      _startHeartbeat(lease);
    }
    _notify();
  }

  /// Records a heartbeat reply from [lease], resetting missed-pong counters.
  void ackPong(CanvasLease lease, int pingId) {
    if (!_isCurrent(lease) || !_awaitingPong) return;
    if (pingId == _pingId || pingId == 0) {
      _awaitingPong = false;
      _missedPongs = 0;
    }
  }

  /// Updates whether [lease] is currently visible on screen. Hidden canvases pause
  /// heartbeats and auto-release after [backgroundGrace] (15 s).
  void setVisible(CanvasLease lease, bool visible) {
    if (!_isCurrent(lease) || lease._visible == visible) return;
    lease._visible = visible;
    _syncRunningState(lease);
  }

  /// Updates app foreground/background state (driven by [AppLifecycleListener] or tests).
  void setBackground(bool background) {
    if (_background == background) return;
    _background = background;
    final lease = _active;
    if (lease != null) _syncRunningState(lease);
    _notify();
  }

  /// Voluntarily releases [lease] (widget dispose or reload).
  Future<void> release(CanvasLease lease, {CanvasReleaseReason reason = CanvasReleaseReason.closed}) async {
    if (!_isCurrent(lease)) return;
    await _releaseActive(reason);
  }

  void _syncRunningState(CanvasLease lease) {
    final activeVisible = lease._visible && !_background;
    if (activeVisible) {
      _backgroundTimer?.cancel();
      _backgroundTimer = null;
      if (lease._ready && _heartbeatTimer == null) {
        _startHeartbeat(lease);
      }
    } else {
      _heartbeatTimer?.cancel();
      _heartbeatTimer = null;
      _awaitingPong = false;
      _missedPongs = 0;
      _startBackgroundTimer(lease);
    }
  }

  void _startBackgroundTimer(CanvasLease lease) {
    _backgroundTimer?.cancel();
    _backgroundTimer = Timer(backgroundGrace, () {
      if (!_isCurrent(lease)) return;
      if (!lease._visible || _background) {
        unawaited(_releaseActive(CanvasReleaseReason.backgroundTimeout));
      }
    });
  }

  void _startHeartbeat(CanvasLease lease) {
    _heartbeatTimer?.cancel();
    _awaitingPong = false;
    _missedPongs = 0;
    _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) => _onHeartbeatTick(lease));
  }

  void _onHeartbeatTick(CanvasLease lease) {
    if (!_isCurrent(lease) || !lease._ready || !lease._visible || _background) return;
    if (_awaitingPong) {
      _missedPongs++;
      if (_missedPongs >= maxMissedHeartbeats) {
        recordFault(lease.package, lease.id, CanvasFaultKind.watchdogTimeout);
        unawaited(_releaseActive(CanvasReleaseReason.watchdogTimeout));
        return;
      }
    }
    _pingId++;
    _awaitingPong = true;
    lease.onPing(_pingId);
  }

  void _onReadyTimeout(CanvasLease lease) {
    if (!_isCurrent(lease) || lease._ready) return;
    recordFault(lease.package, lease.id, CanvasFaultKind.readyTimeout);
    unawaited(_releaseActive(CanvasReleaseReason.readyTimeout));
  }

  void _onPlatformEvent(IslandPlatformEvent event) {
    if (_disposed) return;
    switch (event) {
      case IslandTrimMemory(:final low):
        if (low && _active != null) {
          unawaited(_releaseActive(CanvasReleaseReason.lowMemory));
        }
      case IslandRendererGone():
        final current = _active;
        if (current != null) {
          recordFault(current.package, current.id, CanvasFaultKind.rendererGone);
          unawaited(_releaseActive(CanvasReleaseReason.rendererGone));
        }
    }
  }

  Future<void> _releaseActive(CanvasReleaseReason reason) async {
    final lease = _active;
    if (lease == null) return;
    _active = null;
    lease._released = true;
    _cancelTimers();
    _notify();
    await lease.onRelease(reason);
  }

  bool _isCurrent(CanvasLease lease) => !_disposed && identical(_active, lease) && !lease._released;

  void _cancelTimers() {
    _readyTimer?.cancel();
    _readyTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _backgroundTimer?.cancel();
    _backgroundTimer = null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimers();
    _lifecycle?.dispose();
    _lifecycle = null;
    unawaited(_events?.cancel());
    _events = null;
    final active = _active;
    _active = null;
    if (active != null) {
      active._released = true;
      unawaited(active.onRelease(CanvasReleaseReason.closed));
    }
    super.dispose();
  }
}

/// Global singleton [CanvasHost] shared across all canvas placements.
final canvasHostProvider = Provider<CanvasHost>((ref) {
  final host = CanvasHost(clock: ref.watch(nativeClockProvider));
  ref.onDispose(host.dispose);
  return host;
});
