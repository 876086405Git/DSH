import 'dart:async';

import 'package:dsh_app/ui/plugins/canvas/canvas_host.dart';
import 'package:dsh_app/ui/plugins/islands/island_platform.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestIslandPlatform extends IslandPlatform {
  final _events = StreamController<IslandPlatformEvent>.broadcast();

  void emit(IslandPlatformEvent event) => _events.add(event);

  Future<void> close() => _events.close();

  @override
  Stream<IslandPlatformEvent> get events => _events.stream;

  @override
  Future<int?> appPss() async => null;

  @override
  Future<bool> attach(int webViewId, {required bool dark, required int textZoom}) async => true;

  @override
  Future<void> destroy(int webViewId) async {}

  @override
  Future<IslandDevice> device() async => IslandDevice.unknown;

  @override
  Future<void> pause(int webViewId) async {}

  @override
  Future<void> resume(int webViewId) async {}

  @override
  Future<void> setDark(int webViewId, bool dark) async {}

  @override
  Future<void> setTextZoom(int webViewId, int percent) async {}
}

void main() {
  group('CanvasHost', () {
    test('enforces global single active canvas lease by evicting prior instance', () async {
      final platform = _TestIslandPlatform();
      final host = CanvasHost(platform: platform, observeLifecycle: false);
      addTearDown(() async {
        host.dispose();
        await platform.close();
      });

      final reasonsA = <CanvasReleaseReason>[];
      final leaseA = host.acquire(
        package: 'pkg-a',
        id: 'c1',
        onRelease: (r) async => reasonsA.add(r),
        onPing: (_) {},
      );
      expect(host.active, leaseA);

      final leaseB = host.acquire(
        package: 'pkg-b',
        id: 'c2',
        onRelease: (_) async {},
        onPing: (_) {},
      );
      expect(host.active, leaseB);
      expect(leaseA.isReleased, isTrue);
      expect(reasonsA, [CanvasReleaseReason.evicted]);
    });

    test('heartbeat watchdog trips 5-minute circuit breaker after 2 missed pongs', () async {
      var now = DateTime(2026, 6, 1, 10, 0, 0);
      final platform = _TestIslandPlatform();
      final host = CanvasHost(
        platform: platform,
        clock: () => now,
        readyTimeout: const Duration(milliseconds: 200),
        heartbeatInterval: const Duration(milliseconds: 25),
        maxMissedHeartbeats: 2,
        circuitDuration: const Duration(minutes: 5),
        observeLifecycle: false,
      );
      addTearDown(() async {
        host.dispose();
        await platform.close();
      });

      final pings = <int>[];
      final released = Completer<CanvasReleaseReason>();
      final lease = host.acquire(
        package: 'hung-pkg',
        id: 'board',
        onRelease: (r) async {
          if (!released.isCompleted) released.complete(r);
        },
        onPing: pings.add,
      );
      host.markReady(lease);

      // Let 1 ping fire and answer it: must remain healthy.
      await Future<void>.delayed(const Duration(milliseconds: 35));
      expect(pings, isNotEmpty);
      host.ackPong(lease, pings.last);
      expect(host.isCircuitOpen('hung-pkg', 'board'), isFalse);

      // Stop answering pings: after 2 missed heartbeats, watchdog kills & trips 5-min circuit.
      final reason = await released.future.timeout(const Duration(seconds: 2));
      expect(reason, CanvasReleaseReason.watchdogTimeout);
      expect(host.isCircuitOpen('hung-pkg', 'board'), isTrue);

      // 4 minutes later: still open.
      now = now.add(const Duration(minutes: 4));
      expect(host.isCircuitOpen('hung-pkg', 'board'), isTrue);

      // Past 5 minutes: circuit closes automatically.
      now = now.add(const Duration(minutes: 2));
      expect(host.isCircuitOpen('hung-pkg', 'board'), isFalse);
    });

    test('ready timeout releases and trips circuit after faultThreshold failures', () async {
      final platform = _TestIslandPlatform();
      final host = CanvasHost(
        platform: platform,
        readyTimeout: const Duration(milliseconds: 20),
        faultThreshold: 2,
        observeLifecycle: false,
      );
      addTearDown(() async {
        host.dispose();
        await platform.close();
      });

      final first = Completer<CanvasReleaseReason>();
      host.acquire(
        package: 'slow',
        id: 'c1',
        onRelease: (r) async => first.complete(r),
        onPing: (_) {},
      );
      expect(await first.future.timeout(const Duration(seconds: 1)), CanvasReleaseReason.readyTimeout);
      expect(host.isCircuitOpen('slow', 'c1'), isFalse);

      final second = Completer<CanvasReleaseReason>();
      host.acquire(
        package: 'slow',
        id: 'c1',
        onRelease: (r) async => second.complete(r),
        onPing: (_) {},
      );
      expect(await second.future.timeout(const Duration(seconds: 1)), CanvasReleaseReason.readyTimeout);
      expect(host.isCircuitOpen('slow', 'c1'), isTrue);
    });

    test('releases off-screen canvas after backgroundGrace and immediately on low memory', () async {
      final platform = _TestIslandPlatform();
      final host = CanvasHost(
        platform: platform,
        readyTimeout: const Duration(seconds: 5),
        backgroundGrace: const Duration(milliseconds: 30),
        observeLifecycle: false,
      );
      addTearDown(() async {
        host.dispose();
        await platform.close();
      });

      final bgReleased = Completer<CanvasReleaseReason>();
      final lease1 = host.acquire(
        package: 'p',
        id: 'bg',
        onRelease: (r) async => bgReleased.complete(r),
        onPing: (_) {},
      );
      host.markReady(lease1);
      host.setVisible(lease1, false);
      expect(await bgReleased.future.timeout(const Duration(seconds: 1)), CanvasReleaseReason.backgroundTimeout);

      final memReleased = Completer<CanvasReleaseReason>();
      final lease2 = host.acquire(
        package: 'p',
        id: 'mem',
        onRelease: (r) async => memReleased.complete(r),
        onPing: (_) {},
      );
      host.markReady(lease2);
      platform.emit(const IslandTrimMemory(10));
      expect(await memReleased.future.timeout(const Duration(seconds: 1)), CanvasReleaseReason.lowMemory);
    });
  });
}
