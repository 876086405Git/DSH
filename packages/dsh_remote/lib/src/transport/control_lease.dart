// SPDX-FileCopyrightText: 2026 DSH Remote contributors
// SPDX-License-Identifier: MIT
// Adapted from ds-harness-remote 77604776 packages/webrtc/src/control-lease.ts.

import 'dart:async';
import 'dart:math' as math;

import '../protocol/control.dart';
import '../util/bytes.dart';

/// Socket traffic does not renew authorization. Only a matching, timely ack
/// confirms the ticket. Both elapsed and wall time bound background suspension.
class ControlLease {
  ControlLease(
    this.connectionId,
    this._ticket,
    this._request,
    this._expired, {
    int Function()? monotonicMs,
    int Function()? wallClockMs,
  }) : _monotonicMs = monotonicMs,
       _wallClockMs = wallClockMs;

  static const int _renewIntervalMs = 25000;
  static const int _ackTimeoutMs = 30000;

  final String connectionId;
  final bool Function(JsonMap payload) _request;
  final void Function() _expired;
  final int Function()? _monotonicMs;
  final int Function()? _wallClockMs;
  final Stopwatch _clock = Stopwatch()..start();

  // start/ack set the deadline; stop/expiry retire it. A new tunnel creates a
  // new lease, never reuses this ticket or its request sequence.
  String _ticket;
  bool _active = false;
  bool _confirmed = false;
  bool _awaitingControl = false;
  int _sequence = 0;
  int _deadlineMono = 0;
  int _deadlineWall = 0;
  int? _lastRequest;
  ({String id, int mono, int wall})? _sent;
  Timer? _timer;

  int _monoNow() => _monotonicMs?.call() ?? _clock.elapsedMilliseconds;
  int _wallNow() => _wallClockMs?.call() ?? DateTime.now().millisecondsSinceEpoch;

  void start() {
    final mono = _monoNow();
    final wall = _wallNow();
    _active = true;
    _awaitingControl = false;
    _deadlineMono = mono + controlLeaseMs;
    _deadlineWall = wall + controlLeaseMs;
    tick(force: true);
  }

  bool get isValid {
    if (!_active) return false;
    if (_monoNow() >= _deadlineMono || _wallNow() >= _deadlineWall) {
      stop();
      _expired();
      return false;
    }
    return true;
  }

  bool get canDetach => _confirmed && isValid;
  String? get recoveryTicket => canDetach ? _ticket : null;

  /// Losing a socket retires its outstanding request, not the authorization
  /// deadline. Recovery hello must finish before another request can be sent.
  void controlLost() {
    _sent = null;
    _awaitingControl = true;
    _schedule();
  }

  void tick({bool force = false}) {
    if (!isValid) return;
    final mono = _monoNow();
    final wall = _wallNow();
    final sent = _sent;
    if (sent != null && mono - sent.mono < _ackTimeoutMs && wall - sent.wall < _ackTimeoutMs) {
      _schedule();
      return;
    }
    if (!force && (_awaitingControl || (_lastRequest != null && mono - _lastRequest! < _renewIntervalMs))) {
      _schedule();
      return;
    }
    final request = (id: '${++_sequence}', mono: mono, wall: wall);
    _sent = request;
    if (_request({'connectionId': connectionId, 'requestId': request.id, 'ticket': _ticket})) {
      _lastRequest = mono;
      _awaitingControl = false;
    } else {
      _sent = null;
      _awaitingControl = true;
    }
    _schedule();
  }

  /// Returns true only if this ack reauthorized this exact tunnel. Late acks
  /// cannot extend a lease from their arrival time.
  bool acknowledge(JsonMap ack) {
    if (!isValid || ack['connectionId'] != connectionId) return false;
    final sent = _sent;
    if (sent == null || sent.id != ack['requestId']) return false;
    if (_monoNow() - sent.mono >= _ackTimeoutMs || _wallNow() - sent.wall >= _ackTimeoutMs) {
      return false;
    }
    _sent = null;
    _awaitingControl = false;
    _ticket = ack['ticket']! as String;
    _confirmed = true;
    final leaseMs = ack['leaseMs']! as int;
    _deadlineMono = sent.mono + leaseMs;
    _deadlineWall = sent.wall + leaseMs;
    _schedule();
    return true;
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (!_active) return;
    final mono = _monoNow();
    final wall = _wallNow();
    var delayMs = math.min(_deadlineMono - mono, _deadlineWall - wall);
    final sent = _sent;
    if (sent != null) {
      final sentTimeoutMs = math.min((sent.mono + _ackTimeoutMs) - mono, (sent.wall + _ackTimeoutMs) - wall);
      final renewMs = _lastRequest == null ? 0 : (_lastRequest! + _renewIntervalMs) - mono;
      delayMs = math.min(delayMs, math.max(sentTimeoutMs, renewMs));
    } else if (!_awaitingControl) {
      final renewMs = _lastRequest == null ? 0 : (_lastRequest! + _renewIntervalMs) - mono;
      delayMs = math.min(delayMs, renewMs);
    }
    _timer = Timer(Duration(milliseconds: math.max(1, delayMs)), () {
      _timer = null;
      tick();
    });
  }

  void stop() {
    _active = false;
    _timer?.cancel();
    _timer = null;
    _sent = null;
  }
}
