import 'dart:convert';

import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/state/community_state.dart';
import 'package:dsh_app/ui/chat/widgets/image_actions.dart';
import 'package:dsh_app/ui/common/fluid_bits.dart';
import 'package:dsh_app/ui/community/community_widgets.dart';
import 'package:dsh_app/ui/plugins/plugin_widgets.dart';
import 'package:dsh_app/ui/settings/appearance/theme_studio_controls.dart';
import 'package:dsh_app/ui/shell/page_frame.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_app/ui/theme/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

Widget _app({required bool fluid, bool disableAnimations = false, required Widget child}) => ProviderScope(
  child: MediaQuery(
    data: MediaQueryData(disableAnimations: disableAnimations),
    child: MaterialApp(
      theme: buildDarkTheme(fluid: fluid),
      themeAnimationDuration: Duration.zero,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: const Locale('zh'),
      home: AppMotionScope(
        fluid: fluid,
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  ),
);

double _scaleOf(WidgetTester tester, Finder bounceFinder) {
  final transform = tester.widget<Transform>(
    find.descendant(of: bounceFinder, matching: find.byType(Transform)).first,
  );
  return transform.transform.storage[0];
}

class _StatefulProbe extends StatefulWidget {
  const _StatefulProbe({super.key});

  @override
  State<_StatefulProbe> createState() => _StatefulProbeState();
}

class _StatefulProbeState extends State<_StatefulProbe> {
  final Object token = Object();

  @override
  Widget build(BuildContext context) => const Icon(AppIcons.bookmark, size: 18);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.setData' ? null : null,
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dsh/media'),
      null,
    );
  });

  group('BounceToggleIcon', () {
    testWidgets('bounces 1.0 -> 1.14 -> 1.0 on false -> true in fluid tier and ignores initial active', (
      tester,
    ) async {
      var active = true;
      late StateSetter setOuterState;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            setOuterState = setState;
            return _app(
              fluid: true,
              child: BounceToggleIcon(active: active, child: const Icon(AppIcons.postLikeActive, size: 18)),
            );
          },
        ),
      );
      final finder = find.byType(BounceToggleIcon);

      // Initial mount with active: true does not bounce.
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      expect(_scaleOf(tester, finder), closeTo(1.0, 1e-6));

      // Turning off does not bounce.
      setOuterState(() => active = false);
      await tester.pump();
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      expect(_scaleOf(tester, finder), closeTo(1.0, 1e-6));

      // Turning on triggers the spring pop peaking around 1.14 and settling within 280ms.
      setOuterState(() => active = true);
      await tester.pump();
      expect(SchedulerBinding.instance.transientCallbackCount, greaterThan(0));

      var peak = 1.0;
      for (var ms = 0; ms < 280; ms += 16) {
        await tester.pump(const Duration(milliseconds: 16));
        final scale = _scaleOf(tester, finder);
        if (scale > peak) peak = scale;
      }
      expect(peak, greaterThan(1.12));
      expect(peak, lessThanOrEqualTo(1.145));
      await tester.pump(const Duration(milliseconds: 20));
      expect(_scaleOf(tester, finder), closeTo(1.0, 0.005));
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
    });

    testWidgets('stays motionless on standard tier and reduced motion, preserving child state across tier flips', (
      tester,
    ) async {
      var active = false;
      var fluid = false;
      var disableAnimations = false;
      late StateSetter setOuterState;
      final probeKey = GlobalKey<_StatefulProbeState>();

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            setOuterState = setState;
            return _app(
              fluid: fluid,
              disableAnimations: disableAnimations,
              child: BounceToggleIcon(
                active: active,
                child: _StatefulProbe(key: probeKey),
              ),
            );
          },
        ),
      );
      final finder = find.byType(BounceToggleIcon);
      final initialToken = probeKey.currentState!.token;

      // Standard tier: false -> true ticks nothing.
      setOuterState(() => active = true);
      await tester.pump();
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      expect(_scaleOf(tester, finder), closeTo(1.0, 1e-6));

      // Flipping to fluid + reduced motion keeps child state and ticks nothing.
      setOuterState(() {
        active = false;
        fluid = true;
        disableAnimations = true;
      });
      await tester.pump();
      expect(identical(probeKey.currentState!.token, initialToken), isTrue);

      setOuterState(() => active = true);
      await tester.pump();
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      expect(_scaleOf(tester, finder), closeTo(1.0, 1e-6));
      expect(identical(probeKey.currentState!.token, initialToken), isTrue);
    });
  });

  group('DrawnCheck and copy/save feedback', () {
    testWidgets('PluginLogBox animates collapse arrow and shows DrawnCheck only in fluid tier with clean dispose', (
      tester,
    ) async {
      for (final fluid in [true, false]) {
        await tester.pumpWidget(_app(fluid: fluid, child: const PluginLogBox(text: 'install log line')));
        await tester.pumpAndSettle();

        final arrowBefore = tester.widget<AnimatedRotation>(find.byType(AnimatedRotation));
        expect(arrowBefore.turns, 0);
        expect(arrowBefore.duration, AppMotion.collapse);
        expect(arrowBefore.curve, AppMotion.collapseCurve);

        // Expand log box.
        await tester.tap(find.byType(TextButton));
        await tester.pumpAndSettle();
        expect(tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns, 0.5);

        // Tap copy.
        await tester.tap(find.byIcon(AppIcons.copy));
        await tester.pump();
        if (fluid) {
          expect(find.byType(DrawnCheck), findsOneWidget);
        } else {
          expect(find.byType(DrawnCheck), findsNothing);
          expect(find.byIcon(AppIcons.done), findsOneWidget);
        }

        // Unmount while the 1600ms reset timer is still pending to verify dispose cancels it.
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('PluginCommandBox shows DrawnCheck in fluid tier and resets cleanly after timeout', (tester) async {
      await tester.pumpWidget(_app(fluid: true, child: const PluginCommandBox(command: 'dsh plugin add foo')));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(AppIcons.copy));
      await tester.pump();
      expect(find.byType(DrawnCheck), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 1700));
      expect(find.byType(DrawnCheck), findsNothing);
      expect(find.byIcon(AppIcons.copy), findsOneWidget);
    });

    testWidgets('CommunityGroupSheet uses DrawnCheck in fluid tier and AppIcons.done in standard tier', (tester) async {
      const group = CommunityGroup(kind: 'qq', title: '测试群', copy: '123456');

      await tester.pumpWidget(_app(fluid: true, child: const CommunityGroupSheet(group: group)));
      await tester.tap(find.byKey(const ValueKey('group-copy')));
      await tester.pump();
      expect(find.byType(DrawnCheck), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1700));

      await tester.pumpWidget(_app(fluid: false, child: const CommunityGroupSheet(group: group)));
      await tester.tap(find.byKey(const ValueKey('group-copy')));
      await tester.pump();
      expect(find.byType(DrawnCheck), findsNothing);
      expect(find.byIcon(AppIcons.done), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1700));
    });

    testWidgets('GallerySaveButton draws check in fluid tier and uses GlassIconButton tick in standard tier', (
      tester,
    ) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dsh/media'),
        (call) async => 'Pictures/DSH Go/sample.png',
      );

      for (final fluid in [true, false]) {
        await tester.pumpWidget(
          _app(
            fluid: fluid,
            child: GallerySaveButton(load: () async => _png, name: 'sample.png'),
          ),
        );
        expect(find.byType(GlassIconButton), findsOneWidget);

        await tester.tap(find.byType(GallerySaveButton));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        if (fluid) {
          expect(find.byType(DrawnCheck), findsOneWidget);
        } else {
          expect(find.byType(DrawnCheck), findsNothing);
          expect(find.byIcon(AppIcons.done), findsOneWidget);
        }

        await tester.pump(const Duration(milliseconds: 1700));
        expect(find.byType(GlassIconButton), findsOneWidget);
      }
    });
  });

  testWidgets('StudioGroup collapse arrow rotates smoothly and snaps under reduced motion', (tester) async {
    var open = false;
    var reduced = false;
    late StateSetter setOuterState;

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          setOuterState = setState;
          return _app(
            fluid: true,
            disableAnimations: reduced,
            child: StudioGroup(
              id: 'test',
              title: '分组',
              basics: const [Text('基础')],
              more: const [Text('高级')],
              open: open,
              onToggle: () => setState(() => open = !open),
            ),
          );
        },
      ),
    );

    final closed = tester.widget<AnimatedRotation>(find.byType(AnimatedRotation));
    expect(closed.turns, 0);
    expect(closed.duration, AppMotion.collapse);
    expect(closed.curve, AppMotion.collapseCurve);

    await tester.tap(find.byKey(const ValueKey('theme-studio-more-test')));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns, 0.5);

    setOuterState(() => reduced = true);
    await tester.pump();
    expect(tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).duration, Duration.zero);
  });
}
