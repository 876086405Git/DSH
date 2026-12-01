// 启动画面: the overlay sampled frame by frame. Its first frame must be the system picture
// (same square, same pixels' place), it follows Android 12+'s measured splash before the
// splash fades, it plays only after the hand-over, and it plays the whale through before it goes
// — unless tapped away, or with 减少动画, when it goes the moment the app is ready.

import 'dart:ui' as ui;

import 'package:dsh_app/feel/feel.dart';
import 'package:dsh_app/launch/launch_state.dart';
import 'package:dsh_app/launch/whale_motion.dart';
import 'package:dsh_app/ui/launch/launch_overlay.dart';
import 'package:dsh_app/ui/launch/whale_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

final _icon = find.byKey(LaunchMark.iconKey);

/// How much of the icon shows (none when the system's picture had none).
double _iconOpacity(WidgetTester tester) =>
    tester.widget<Opacity>(find.ancestor(of: _icon, matching: find.byType(Opacity)).first).opacity;

/// Where the system centres a 320 px icon on the 780 × 1688 px phone: (230, 684) px.
const _systemRect = Rect.fromLTWH(115, 342, 160, 160);

final _total = WhaleMotion.total.inMilliseconds;

/// Lets a test end mid-launch: tapped away, and nothing is left waiting.
Future<void> _finish(WidgetTester tester, LaunchController c) async {
  c
    ..skip()
    ..ready();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  late ui.Image icon;
  late FakeLaunchChannel channel;

  setUp(() => channel = FakeLaunchChannel());

  Future<LaunchController> start(
    WidgetTester tester, {
    int sdk = 35,
    bool systemSplash = true,
    bool dark = false,
    bool reduceMotion = false,
    bool motionAfterReady = false,
    bool coldEngine = false,
  }) async {
    usePhone(tester);
    icon = (await tester.runAsync(() => flatImage(320, 320, const Color(0xFF4F68B7))))!;
    final controller = LaunchController(
      snapshot: snapshotFor(
        icon: icon,
        sdk: sdk,
        systemSplash: systemSplash,
        dark: dark,
        motionAfterReady: motionAfterReady,
        coldEngine: coldEngine,
      ),
      channel: channel,
    );
    await tester.pumpWidget(launchApp(controller, reduceMotion: reduceMotion));
    return controller;
  }

  group('first frame', () {
    testWidgets('is the system splash: 160 square on whole pixels at the centre', (tester) async {
      final c = await start(tester);
      expect(rectOf(tester, _icon), _systemRect);
      // Whole physical pixels: the icon's pixels land 1:1 on the screen's.
      expect(_systemRect.left * 2 % 1, 0);
      expect(_systemRect.top * 2 % 1, 0);
      expect(whaleCanvas, findsNothing);
      expect(c.phase, LaunchPhase.cover);
      expect(channel.marks, ['firstFrame']);
      await _finish(tester, c);
    });

    testWidgets('lays the flat page colour on Android 12+, the gradient before', (tester) async {
      final c = await start(tester);
      final flat = tester.widget<ColoredBox>(
        find.descendant(of: find.byType(LaunchBackground), matching: find.byType(ColoredBox)),
      );
      expect(flat.color, const Color(0xFFEBF1FE));
      await _finish(tester, c);
    });

    testWidgets('Android 8–11: gradient, and the motion starts at once', (tester) async {
      final c = await start(tester, sdk: 30, systemSplash: false);
      final box = tester.widget<DecoratedBox>(
        find.descendant(of: find.byType(LaunchBackground), matching: find.byType(DecoratedBox)),
      );
      final gradient = (box.decoration as BoxDecoration).gradient! as LinearGradient;
      expect(gradient.colors, const [Color(0xFFEBF1FE), Color(0xFFF6F7FC)]);
      expect(rectOf(tester, _icon), _systemRect);
      await tester.pump();
      expect(c.phase, LaunchPhase.playing);
      // The whale takes over from the system's icon, in its square.
      expect(_icon, findsNothing);
      expect(whaleOf(tester).cover, _systemRect);
      expect(whaleOf(tester).scene.icon, icon);
      await tester.pump(const Duration(milliseconds: 640));
      expect(whaleMs(tester), closeTo(640, 1));
      await _finish(tester, c);
    });

    testWidgets('HarmonyOS: the still picture holds until the app is ready, then the motion plays', (tester) async {
      // A cold start of the in-process engine, as every HarmonyOS cold start is.
      final c = await start(tester, sdk: 26, systemSplash: false, motionAfterReady: true, coldEngine: true);
      await tester.pump(const Duration(milliseconds: 500));
      expect(c.phase, LaunchPhase.cover);
      expect(rectOf(tester, _icon), _systemRect);
      c.ready();
      await tester.pump();
      expect(c.phase, LaunchPhase.playing);
      await tester.pump(const Duration(milliseconds: 640));
      expect(whaleMs(tester), closeTo(640, 1));
      c.engineReady();
      await tester.pump();
      // The engine answering is only noted: the motion plays on.
      expect(c.phase, LaunchPhase.playing);
      expect(channel.marks, contains('engine'));
      await _finish(tester, c);
    });

    testWidgets('HarmonyOS: an app not ready in 1.2 s gets the motion anyway', (tester) async {
      final c = await start(tester, sdk: 26, systemSplash: false, motionAfterReady: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1100));
      expect(c.phase, LaunchPhase.cover);
      await tester.pump(const Duration(milliseconds: 150));
      expect(c.phase, LaunchPhase.playing);
      await _finish(tester, c);
    });

    testWidgets('built anew after the motion started (HarmonyOS): it still plays', (tester) async {
      final c = await start(tester, sdk: 26, systemSplash: false);
      await tester.pump();
      expect(c.phase, LaunchPhase.playing);
      // A parent of another type remounts the layer, as MaterialApp's Theme / AnimatedTheme swap did.
      await tester.pumpWidget(KeyedSubtree(key: UniqueKey(), child: launchApp(c)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 640));
      expect(whaleMs(tester), closeTo(640, 1));
      await _finish(tester, c);
    });

    testWidgets('dark: the night page colour and the dark whale', (tester) async {
      final c = await start(tester, dark: true, sdk: 30, systemSplash: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(c.phase, LaunchPhase.playing);
      expect(whaleOf(tester).scene.dark, isTrue);
      expect(whaleOf(tester).scene.colours, same(WhaleColours.dark));
      await _finish(tester, c);
    });
  });

  group('hand-over (Android 12+)', () {
    testWidgets('holds still until the splash is handed over', (tester) async {
      final c = await start(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(c.phase, LaunchPhase.cover);
      expect(rectOf(tester, _icon), _systemRect);
      expect(channel.calls, isNot(contains('reveal')));
      await _finish(tester, c);
    });

    testWidgets('follows the measured splash before it fades, then plays there', (tester) async {
      final c = await start(tester);
      // A vendor's splash: a little higher and smaller than AOSP's.
      const vendor = Rect.fromLTWH(125, 300, 140, 140);
      final handing = c.handOver(vendor);
      await tester.pump();
      // Redrawn on the measurement while the splash is still on top.
      expect(rectOf(tester, _icon), vendor);
      expect(channel.calls, isNot(contains('reveal')));
      await tester.pump();
      await tester.pump();
      await handing;
      expect(channel.calls, contains('reveal'));
      expect(c.phase, LaunchPhase.playing);
      await tester.pump();
      expect(whaleOf(tester).cover, vendor);
      await _finish(tester, c);
    });

    testWidgets('a splash exactly where the first frame drew it: no redraw, no fade, plays at once', (tester) async {
      final c = await start(tester);
      await c.handOver(_systemRect, removed: true);
      expect(c.phase, LaunchPhase.playing);
      expect(channel.calls, isNot(contains('reveal')));
      await tester.pump();
      expect(whaleOf(tester).cover, _systemRect);
      await tester.pump(const Duration(milliseconds: 640));
      expect(whaleMs(tester), closeTo(640, 1));
      await _finish(tester, c);
    });

    testWidgets('a splash measured without an icon: the page alone, then the mark comes in by itself', (tester) async {
      final c = await start(tester);
      final handing = c.handOver(null);
      await tester.pump();
      expect(_iconOpacity(tester), 0);
      await tester.pump();
      await tester.pump();
      await handing;
      expect(c.phase, LaunchPhase.playing);
      await tester.pump();
      // No plate to dissolve: the whale's scene has no system icon.
      expect(whaleOf(tester).scene.icon, isNull);
      await _finish(tester, c);
    });

    testWidgets('a system that never hands over: plays after 700 ms anyway', (tester) async {
      final c = await start(tester);
      await tester.pump(const Duration(milliseconds: 690));
      expect(c.phase, LaunchPhase.cover);
      await tester.pump(const Duration(milliseconds: 20));
      expect(c.phase, LaunchPhase.playing);
      await _finish(tester, c);
    });
  });

  group('after the hand-over', () {
    Future<LaunchController> played(WidgetTester tester, {bool dark = false}) async {
      final c = await start(tester, dark: dark);
      final handing = c.handOver(_systemRect);
      await tester.pump();
      await tester.pump();
      await tester.pump();
      await handing;
      await tester.pump();
      return c;
    }

    testWidgets('ready mid-motion: the whale plays to its end, then the layer goes', (tester) async {
      final c = await played(tester);
      await tester.pump(const Duration(milliseconds: 200));
      c.ready();
      await tester.pump();
      expect(c.phase, LaunchPhase.playing);
      expect(channel.marks, containsAllInOrder(['firstFrame', 'handedOver', 'ready']));
      await tester.pump(Duration(milliseconds: _total - 300));
      expect(c.phase, LaunchPhase.playing);
      expect(whaleMs(tester), closeTo(_total - 100, 20));
      await tester.pump(const Duration(milliseconds: 150));
      expect(c.phase, LaunchPhase.leaving);
      // The home under it already takes taps.
      final ignore = tester.widget<IgnorePointer>(
        find.descendant(of: find.byType(LaunchOverlay), matching: find.byType(IgnorePointer)).first,
      );
      expect(ignore.ignoring, isTrue);
      await tester.pump(const Duration(milliseconds: 320));
      expect(c.phase, LaunchPhase.gone);
      expect(channel.calls, contains('done'));
      await tester.pump();
      expect(whaleCanvas, findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('a tap leaves at once, mid-motion, and lets taps through while fading', (tester) async {
      final c = await played(tester);
      await tester.pump(const Duration(milliseconds: 1200));
      await tester.tap(find.byKey(LaunchOverlay.skipKey));
      await tester.pump();
      expect(c.phase, LaunchPhase.leaving);
      final fade = tester.widget<FadeTransition>(
        find.descendant(of: find.byType(LaunchOverlay), matching: find.byType(FadeTransition)).first,
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(fade.opacity.value, inExclusiveRange(0, 1));
      // The whale holds where it was while the layer fades.
      expect(whaleMs(tester), closeTo(1200, 20));
      c.ready();
      await tester.pump(const Duration(milliseconds: 160));
      expect(c.phase, LaunchPhase.gone);
    });

    testWidgets('its sound goes with it when it is tapped away mid-motion, and is played once', (tester) async {
      const feel = MethodChannel('dsh/feel');
      final felt = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(feel, (call) async {
        felt.add('${call.method} ${call.arguments}');
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(feel, null);
        Feel.debugReset();
      });
      Feel.debugReset(native: true);
      final c = await played(tester);
      // Remounted mid-motion: the picture plays on, the haptic and sound don't start again.
      await tester.pumpWidget(KeyedSubtree(key: UniqueKey(), child: launchApp(c)));
      await tester.pump(const Duration(milliseconds: 200));
      c.skip();
      await tester.pump();
      expect(c.phase, LaunchPhase.leaving);
      expect(felt, ['haptic launch', 'play launch', 'stop launch']);
      await _finish(tester, c);
    });

    testWidgets('ready, and the splash never handed over: it plays after 700 ms, then its whole round', (tester) async {
      final c = await start(tester);
      await tester.pump(const Duration(milliseconds: 100));
      c.ready();
      await tester.pump(const Duration(milliseconds: 590));
      expect(c.phase, LaunchPhase.cover);
      await tester.pump(const Duration(milliseconds: 20));
      expect(c.phase, LaunchPhase.playing);
      await tester.pump(Duration(milliseconds: _total + 20));
      expect(c.phase, LaunchPhase.leaving);
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pump();
      expect(c.phase, LaunchPhase.gone);
      expect(channel.calls, contains('done'));
    });

    testWidgets('ready before the hand-over: the splash still fades first, then the whole motion', (tester) async {
      final c = await start(tester);
      c.ready();
      await tester.pump();
      expect(c.phase, LaunchPhase.cover);
      final handing = c.handOver(_systemRect);
      await tester.pump();
      await tester.pump();
      await tester.pump();
      await handing;
      expect(channel.calls, contains('reveal'));
      expect(c.phase, LaunchPhase.playing);
      await tester.pump();
      await tester.pump(Duration(milliseconds: _total + 20));
      expect(c.phase, LaunchPhase.leaving);
      await tester.pump(const Duration(milliseconds: 320));
      expect(c.phase, LaunchPhase.gone);
    });
  });

  testWidgets('减少动画: the icon stays still and the layer is gone the moment the app is ready', (tester) async {
    final c = await start(tester, sdk: 30, systemSplash: false, reduceMotion: true);
    await tester.pump();
    expect(c.phase, LaunchPhase.playing);
    await tester.pump(const Duration(milliseconds: 800));
    expect(rectOf(tester, _icon), _systemRect);
    expect(whaleCanvas, findsNothing);
    c.ready();
    await tester.pump();
    expect(c.phase, LaunchPhase.gone);
  });

  testWidgets('the app under it is laid out but not painted until the layer leaves; it says so', (tester) async {
    final c = await start(tester, sdk: 30, systemSplash: false);
    await tester.pump();
    expect(c.phase, LaunchPhase.playing);
    LaunchController.active.value = c;
    addTearDown(() => LaunchController.active.value = null);
    final covered = <bool>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: LaunchUnder(
          child: Builder(
            builder: (context) {
              covered.add(LaunchUnder.covers(context));
              // Still ticking (a TickerMode off would stop its providers too).
              expect(TickerMode.valuesOf(context).enabled, isTrue);
              return const Text('app');
            },
          ),
        ),
      ),
    );
    expect(find.text('app'), findsNothing);
    expect(find.text('app', skipOffstage: false), findsOneWidget);
    expect(covered.last, isTrue);
    c.skip();
    await tester.pump();
    expect(c.phase, LaunchPhase.leaving);
    expect(find.text('app'), findsOneWidget);
    expect(covered.last, isFalse);
  });

  testWidgets('the home under it is built all along and keeps its state', (tester) async {
    final c = await start(tester, sdk: 30, systemSplash: false);
    expect(find.text('home', skipOffstage: false), findsOneWidget);
    await tester.pump();
    c.ready();
    await tester.pump(Duration(milliseconds: _total + 400));
    await tester.pump();
    expect(find.text('home'), findsOneWidget);
  });
}
