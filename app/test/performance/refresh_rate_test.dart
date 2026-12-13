import 'dart:async';
import 'dart:io' show Platform;

import 'package:dsh_app/performance/performance_state.dart';
import 'package:dsh_app/performance/refresh_rate.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_app/ui/common/streaming_cursor.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RefreshRateService.instance.resetForTest();
    RefreshRateService.operatingSystem = Platform.operatingSystem;
  });

  tearDown(() {
    RefreshRateService.instance.resetForTest();
    RefreshRateService.operatingSystem = Platform.operatingSystem;
  });

  Future<void> waitLoaded(ProviderContainer container) async {
    final notifier = container.read(performancePrefsProvider.notifier);
    await notifier.ready;
    for (var i = 0; i < 40; i++) {
      if (container.read(performancePrefsProvider).loaded) return;
      await Future<void>.delayed(Duration.zero);
    }
    fail('preferences did not finish loading');
  }

  test('the stored choice loads and saves', () async {
    SharedPreferences.setMockInitialValues({'performance.refresh_rate': 'system'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await waitLoaded(container);
    expect(container.read(performancePrefsProvider).refreshRate, RefreshRateMode.system);
    await container.read(performancePrefsProvider.notifier).setRefreshRate(RefreshRateMode.max);
    expect(container.read(performancePrefsProvider).refreshRate, RefreshRateMode.max);
    expect((await SharedPreferences.getInstance()).getString('performance.refresh_rate'), 'max');
  });

  test('the default is auto, and old installs read as auto', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await waitLoaded(container);
    expect(container.read(performancePrefsProvider).refreshRate, RefreshRateMode.auto);
  });

  test('mode changes reach the platform once', () async {
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(RefreshRateService.channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(RefreshRateService.channel, null));

    final service = RefreshRateService.instance;
    service.start();
    await service.setMode(RefreshRateMode.max);
    await service.setMode(RefreshRateMode.max); // same value: no second call
    await Future<void>.delayed(Duration.zero);

    final modes = calls
        .where((call) => call.method == 'setRefreshRateMode')
        .map((call) => (call.arguments as Map<Object?, Object?>)['mode'])
        .toList();
    expect(modes, ['auto', 'max']);
  });

  /// Every call on the channel, as `method` then its only argument.
  List<String> record() {
    final calls = <String>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(RefreshRateService.channel, (call) async {
      calls.add('${call.method} ${(call.arguments as Map<Object?, Object?>).values.single}');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(RefreshRateService.channel, null));
    return calls;
  }

  /// [count] frames [gap] apart, starting [gap] after [from]. Returns the last frame's time.
  Duration frames(int count, Duration gap, {Duration from = Duration.zero}) {
    var at = from;
    for (var i = 0; i < count; i++) {
      at += gap;
      RefreshRateService.instance.frameForTest(at);
    }
    return at;
  }

  /// [frames], each arriving [gap] later as on a device: the release is timed from
  /// the last frame's own time stamp.
  Future<Duration> play(WidgetTester tester, int count, Duration gap, {Duration from = Duration.zero}) async {
    var at = from;
    for (var i = 0; i < count; i++) {
      await tester.pump(gap);
      at += gap;
      RefreshRateService.instance.frameForTest(at);
    }
    return at;
  }

  const cadence = Duration(milliseconds: 8);
  const blink = Duration(milliseconds: 500);

  group('on Android', () {
    setUp(() => RefreshRateService.operatingSystem = 'android');

    const petIdle = Duration(milliseconds: 50); // 20 fps idle/sleeping pet

    testWidgets('a blinking cursor and a 20 fps idle pet never pin 120 Hz', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      var at = Duration.zero;
      for (var i = 0; i < 10; i++) {
        at = frames(1, blink, from: at);
        await tester.pump(blink);
      }
      for (var i = 0; i < 40; i++) {
        at = frames(1, petIdle, from: at);
        await tester.pump(petIdle);
      }
      expect(calls, ['setRefreshRateMode auto']);
    });

    testWidgets('motion cadence activates within a few frames and releases even while a cursor blinks or pet idles', (
      tester,
    ) async {
      final calls = record();
      RefreshRateService.instance.start();
      var at = frames(1, blink);
      at = frames(RefreshRateService.motionFrames - 1, cadence, from: at);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto']);
      at = frames(1, cadence, from: at);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true']);
      // Ongoing 500 ms blinks and 20 fps pet ticks must not hold 120 Hz up.
      for (var i = 0; i < 16; i++) {
        await tester.pump(petIdle);
        at = frames(1, petIdle, from: at);
      }
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true', 'setFrameActive false']);
      // A 30 Hz panel (~34 ms) still counts as motion.
      at = frames(RefreshRateService.motionFrames + 1, const Duration(milliseconds: 34), from: at + blink);
      await tester.pump();
      expect(calls.last, 'setFrameActive true');
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.last, 'setFrameActive false');
    });

    testWidgets('24 Hz and 30 Hz LTPO non-touch animations boost within 2 motion gaps', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      // 24 Hz (~42 ms) non-touch animation activates after motionFrames (= 2) gaps.
      var at = frames(1, blink);
      at = frames(1, const Duration(milliseconds: 42), from: at);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto']);
      at = frames(1, const Duration(milliseconds: 42), from: at);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true']);
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.last, 'setFrameActive false');

      // 30 Hz (~34 ms) non-touch animation also boosts within 2 motion gaps.
      calls.clear();
      at = frames(1, blink, from: at);
      at = frames(2, const Duration(milliseconds: 34), from: at);
      await tester.pump();
      expect(calls, ['setFrameActive true']);
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls, ['setFrameActive true', 'setFrameActive false']);
    });

    testWidgets('long motion says active once, with no renewals and no timer per frame', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      var timers = 0;
      final counted = Zone.current.fork(
        specification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            timers++;
            return parent.createTimer(zone, duration, callback);
          },
        ),
      );
      var at = Duration.zero;
      for (var i = 0; i < 1000; i++) {
        await tester.pump(cadence);
        at += cadence;
        counted.run(() => RefreshRateService.instance.frameForTest(at));
      }
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true']);
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.last, 'setFrameActive false');
      // 8 s of frames: about one timer per 700 ms, where it was one per frame.
      expect(timers, lessThan(20));
    });

    testWidgets('modes pass through and frames do nothing outside auto', (tester) async {
      final calls = record();
      final service = RefreshRateService.instance;
      service.start();
      await service.setMode(RefreshRateMode.max);
      frames(10, cadence);
      await service.setMode(RefreshRateMode.system);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setRefreshRateMode max', 'setRefreshRateMode system']);
    });

    testWidgets('passive-only tickers and passive wallpaper frames never activate 120 Hz', (tester) async {
      final calls = record();
      final service = RefreshRateService.instance..start();
      final handle = PassiveMotionHandle()..setActive(true);
      addTearDown(handle.dispose);
      expect(service.passiveTickerCount, 1);

      var at = Duration.zero;
      for (var i = 0; i < 12; i++) {
        at += cadence;
        service.frameForTest(at, activeTickers: 1, pointerMoved: false);
      }
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto']);

      // Passive frame mark (e.g. animated wallpaper at 30 fps) never activates 120 Hz alone.
      handle.setActive(false);
      for (var i = 0; i < 12; i++) {
        at += const Duration(milliseconds: 33);
        service.markPassiveFrame();
        service.frameForTest(at, activeTickers: 0, pointerMoved: false);
      }
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto']);

      // Real scroll/pointer motion or an additional active ticker still boosts 120 Hz cleanly.
      handle.setActive(true);
      for (var i = 0; i < RefreshRateService.motionFrames + 1; i++) {
        at += cadence;
        service.frameForTest(at, activeTickers: 2, pointerMoved: false);
      }
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true']);
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.last, 'setFrameActive false');

      at += blink;
      for (var i = 0; i < RefreshRateService.motionFrames + 1; i++) {
        at += cadence;
        service.frameForTest(at, activeTickers: 1, pointerMoved: true);
      }
      await tester.pump();
      expect(calls.last, 'setFrameActive true');
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.last, 'setFrameActive false');
    });

    testWidgets('StreamingCursor and StatusDot(busy) register passive handles gated by TickerMode', (tester) async {
      final service = RefreshRateService.instance;
      Widget tree({required bool tickerEnabled}) => MaterialApp(
        theme: buildLightTheme(),
        home: TickerMode(
          enabled: tickerEnabled,
          child: const Row(
            children: [
              StreamingCursor(),
              StatusDot(tone: StatusTone.busy),
            ],
          ),
        ),
      );
      await tester.pumpWidget(tree(tickerEnabled: true));
      expect(service.passiveTickerCount, 2);

      await tester.pumpWidget(tree(tickerEnabled: false));
      expect(service.passiveTickerCount, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(service.passiveTickerCount, 0);
    });
  });

  group('on HarmonyOS', () {
    setUp(() => RefreshRateService.operatingSystem = 'ohos');

    testWidgets('the mode reaches the platform: it is a real choice here', (tester) async {
      final calls = record();
      final service = RefreshRateService.instance;
      service.start();
      await service.setMode(RefreshRateMode.max);
      await service.setMode(RefreshRateMode.system);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setRefreshRateMode max', 'setRefreshRateMode system']);
    });

    testWidgets('a blinking cursor never starts it', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      var at = Duration.zero;
      for (var i = 0; i < 20; i++) {
        at = frames(1, blink, from: at);
        await tester.pump(blink);
      }
      expect(calls, ['setRefreshRateMode auto']);
    });

    testWidgets('a keystroke\'s couple of frames never start it', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      var at = Duration.zero;
      for (var i = 0; i < 20; i++) {
        at = frames(1, const Duration(milliseconds: 200), from: at);
        at = frames(RefreshRateService.motionFrames - 1, cadence, from: at);
      }
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto']);
    });

    testWidgets('frames at animation cadence start it within a few frames', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      var at = frames(1, blink);
      at = frames(RefreshRateService.motionFrames - 1, cadence, from: at);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto']);
      frames(1, cadence, from: at);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true']);
      await tester.pump(RefreshRateService.idleAfter);
    });

    testWidgets('a 30 Hz panel still counts as motion', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      frames(RefreshRateService.motionFrames + 1, const Duration(milliseconds: 34), from: blink);
      await tester.pump();
      expect(calls.last, 'setFrameActive true');
      await tester.pump(RefreshRateService.idleAfter);
    });

    testWidgets('it ends after the motion even with a cursor still blinking', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      var at = await play(tester, 10, cadence, from: blink);
      await tester.pump(blink);
      at = frames(1, blink, from: at);
      await tester.pump(const Duration(milliseconds: 199));
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true']);
      await tester.pump(const Duration(milliseconds: 1));
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true', 'setFrameActive false']);
      frames(1, blink, from: at);
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.length, 3);
    });

    testWidgets('one slow frame in a long motion doesn\'t release it', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      var at = await play(tester, 10, cadence, from: blink);
      at = await play(tester, 1, const Duration(milliseconds: 80), from: at);
      await play(tester, 10, cadence, from: at);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true']);
      await tester.pump(RefreshRateService.idleAfter);
    });

    testWidgets('motion renews about once a second, so the native side can stop without it', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      // 2.5 s of frames from the first active: renewed at 1 s and at 2 s.
      final at = await play(tester, RefreshRateService.motionFrames, cadence, from: blink);
      await play(tester, 2500 ~/ cadence.inMilliseconds, cadence, from: at);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true', 'setFrameActive true', 'setFrameActive true']);
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.last, 'setFrameActive false');
    });

    testWidgets('frames do nothing outside auto', (tester) async {
      final calls = record();
      final service = RefreshRateService.instance;
      service.start();
      await service.setMode(RefreshRateMode.max);
      frames(10, cadence, from: blink);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setRefreshRateMode max']);
    });

    testWidgets('leaving max for auto starts inactive, as the native side does', (tester) async {
      final calls = record();
      final service = RefreshRateService.instance;
      service.start();
      frames(10, cadence, from: blink);
      await service.setMode(RefreshRateMode.max);
      await service.setMode(RefreshRateMode.auto);
      await tester.pump();
      expect(calls, [
        'setRefreshRateMode auto',
        'setFrameActive true',
        'setRefreshRateMode max',
        'setRefreshRateMode auto',
      ]);
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.length, 4);
    });
  });

  group('frame cache', () {
    /// A channel that only records; the OS is the provider's, as the app reads it.
    (ProviderContainer, List<bool>) app(String os) {
      final sent = <bool>[];
      final container = ProviderContainer(
        overrides: [
          operatingSystemProvider.overrideWithValue(os),
          performanceChannelProvider.overrideWithValue(_RecordingChannel(sent)),
        ],
      );
      addTearDown(container.dispose);
      return (container, sent);
    }

    test('on HarmonyOS it defaults on and says nothing at startup', () async {
      final (container, sent) = app('ohos');
      await waitLoaded(container);
      expect(container.read(performancePrefsProvider).frameCache, isTrue);
      expect(sent, isEmpty);
    });

    test('on HarmonyOS a stored off applies at startup', () async {
      SharedPreferences.setMockInitialValues({'performance.frame_cache': false});
      final (container, sent) = app('ohos');
      await waitLoaded(container);
      expect(container.read(performancePrefsProvider).frameCache, isFalse);
      expect(sent, [false]);
    });

    test('on HarmonyOS a change is stored and applied', () async {
      final (container, sent) = app('ohos');
      await waitLoaded(container);
      final notifier = container.read(performancePrefsProvider.notifier);
      await notifier.setFrameCache(false);
      await notifier.setFrameCache(true);
      expect(sent, [false, true]);
      expect((await SharedPreferences.getInstance()).getBool('performance.frame_cache'), isTrue);
    });

    test('on HarmonyOS diagnostics say which way it was', () async {
      final holder = Provider<Map<String, Object?>>(performanceDiagnostics);
      final (container, _) = app('ohos');
      await waitLoaded(container);
      expect((container.read(holder)['preferences'] as Map)['frameCache'], isTrue);
    });

    test('on Android nothing reaches the channel and diagnostics keep their shape', () async {
      SharedPreferences.setMockInitialValues({'performance.frame_cache': false});
      final holder = Provider<Map<String, Object?>>(performanceDiagnostics);
      final (container, sent) = app('android');
      await waitLoaded(container);
      await container.read(performancePrefsProvider.notifier).setFrameCache(true);
      expect(sent, isEmpty);
      expect(container.read(holder)['preferences'], isNot(contains('frameCache')));
    });
  });
}

class _RecordingChannel extends PerformanceChannel {
  _RecordingChannel(this.sent);
  final List<bool> sent;

  @override
  Future<PerformanceSnapshot> snapshot() async => const PerformanceSnapshot(loaded: true);
  @override
  Stream<PerformanceSnapshot> get changes => const Stream.empty();
  @override
  Future<void> setFrameCache(bool enabled) async => sent.add(enabled);
}
