import 'dart:async';

import 'package:dsh_remote/src/protocol/control.dart';
import 'package:dsh_remote/src/transport/control_lease.dart';
import 'package:test/test.dart';

class _ManualTimer implements Timer {
  _ManualTimer(this.delay, this._callback);
  final Duration delay;
  final void Function() _callback;
  bool _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;

  @override
  void cancel() => _active = false;

  void fire() {
    if (!_active) return;
    _active = false;
    _callback();
  }
}

void main() {
  test('only a matching lease ack confirms and rotates a recovery ticket', () {
    final requests = <Map<String, Object?>>[];
    final lease = ControlLease('connection', 'initial', (payload) {
      requests.add(payload);
      return true;
    }, () => fail('unexpected expiry'));
    addTearDown(lease.stop);
    lease.start();
    expect(requests.single, {'connectionId': 'connection', 'requestId': '1', 'ticket': 'initial'});
    expect(lease.recoveryTicket, isNull);
    final ack = {...requests.single, 'ticket': 'confirmed', 'leaseMs': controlLeaseMs};
    expect(lease.acknowledge({...ack, 'connectionId': 'other'}), isFalse);
    expect(lease.acknowledge({...ack, 'requestId': 'other'}), isFalse);
    expect(lease.canDetach, isFalse);
    expect(lease.acknowledge(ack), isTrue);
    expect(lease.recoveryTicket, 'confirmed');
    expect(lease.acknowledge(ack), isFalse, reason: 'one ack cannot renew twice');
    lease.tick(force: true);
    expect(requests.last['ticket'], 'confirmed');
    expect(requests.last['requestId'], '2');
  });

  test('renewals are single-flight and wait for authenticated recovery Control', () {
    final requests = <Map<String, Object?>>[];
    var authenticated = true;
    final lease = ControlLease('connection', 'initial', (payload) {
      if (!authenticated) return false;
      requests.add(payload);
      return true;
    }, () => fail('unexpected expiry'));
    addTearDown(lease.stop);
    lease.start();
    final first = requests.single;
    lease.tick(force: true);
    lease.tick();
    expect(requests, hasLength(1), reason: 'no concurrent lease requests');
    expect(lease.acknowledge({...first, 'ticket': 'confirmed', 'leaseMs': controlLeaseMs}), isTrue);
    authenticated = false;
    lease.controlLost();
    lease.tick(force: true);
    expect(requests, hasLength(1), reason: 'hello.ack must arrive first');
    expect(lease.recoveryTicket, 'confirmed');
    authenticated = true;
    lease.tick(force: true);
    expect(requests, hasLength(2));
    expect(requests.last['ticket'], 'confirmed');
    expect(lease.acknowledge({...first, 'ticket': 'stale', 'leaseMs': controlLeaseMs}), isFalse);
    lease.stop();
    lease.tick(force: true);
    expect(requests, hasLength(2));
    expect(lease.isValid, isFalse);
    expect(lease.recoveryTicket, isNull);
  });

  test('schedules one-shot timers to exact renewal, ack-timeout, and expiry deadlines without 1Hz polling', () {
    var mono = 0;
    var wall = 1000000;
    var periodicTimers = 0;
    final timers = <_ManualTimer>[];
    final requests = <Map<String, Object?>>[];
    var expired = 0;

    runZoned(
      () {
        final lease = ControlLease(
          'connection',
          'initial',
          (payload) {
            requests.add(payload);
            return true;
          },
          () => expired++,
          monotonicMs: () => mono,
          wallClockMs: () => wall,
        );
        lease.start();
        expect(periodicTimers, 0);
        expect(requests, hasLength(1));
        expect(timers.single.delay, const Duration(milliseconds: 30000));

        // Ack after 100ms reschedules a single timer for the remaining 24.9s renew window.
        mono += 100;
        wall += 100;
        expect(lease.acknowledge({...requests.single, 'ticket': 't1', 'leaseMs': controlLeaseMs}), isTrue);
        expect(timers.first.isActive, isFalse);
        expect(timers.last.delay, const Duration(milliseconds: 24900));

        // Renewal fires at exact 25s without intermediate 1s ticks.
        mono += 24900;
        wall += 24900;
        timers.last.fire();
        expect(requests, hasLength(2));
        expect(timers.last.delay, const Duration(milliseconds: 30000));

        // Unacknowledged request retries after exact 30s ack timeout.
        mono += 30000;
        wall += 30000;
        timers.last.fire();
        expect(requests, hasLength(3));
        expect(timers.last.delay, const Duration(milliseconds: 30000));

        // Control loss parks until expiry deadline rather than spinning every 1ms/1s.
        lease.controlLost();
        expect(timers.last.delay, const Duration(milliseconds: controlLeaseMs - 55000));

        // Wall-clock advance across OS sleep (monotonic paused) expires immediately on check/wakeup.
        wall += controlLeaseMs;
        expect(lease.isValid, isFalse);
        expect(expired, 1);
        expect(timers.last.isActive, isFalse);
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          final timer = _ManualTimer(duration, callback);
          timers.add(timer);
          return timer;
        },
        createPeriodicTimer: (self, parent, zone, period, callback) {
          periodicTimers++;
          return parent.createPeriodicTimer(zone, period, callback);
        },
      ),
    );
  });

  test('monotonically expires on exact lease deadline when unrenewed', () {
    var mono = 0;
    var wall = 500000;
    final timers = <_ManualTimer>[];
    var expired = 0;

    runZoned(
      () {
        final lease = ControlLease(
          'connection',
          'initial',
          (_) => false,
          () => expired++,
          monotonicMs: () => mono,
          wallClockMs: () => wall,
        );
        lease.start();
        expect(timers.single.delay, const Duration(milliseconds: controlLeaseMs));
        mono += controlLeaseMs;
        wall += controlLeaseMs;
        timers.single.fire();
        expect(expired, 1);
        expect(lease.isValid, isFalse);
        expect(timers, hasLength(1), reason: 'no timer re-armed after expiry');
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          final timer = _ManualTimer(duration, callback);
          timers.add(timer);
          return timer;
        },
      ),
    );
  });
}
