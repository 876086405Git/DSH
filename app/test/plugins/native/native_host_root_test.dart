// NA v1.4 `hostRoot` on the app side: parsed via DshGoHostRootEffect as a
// closed set of ops with every other field dropped, `host-root` offered only
// to the phone's own engine while its Root is unlocked, and tap handoffs gated
// by user gesture, 3 s window, local Android unlock, declaration and stream.

import 'dart:convert';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/plugins/native/native_capabilities.dart';
import 'package:dsh_app/plugins/native/native_effects.dart';
import 'package:dsh_app/plugins/native/native_model.dart';
import 'package:dsh_app/plugins/native/native_platform.dart';
import 'package:dsh_app/plugins/native/native_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/plugins_state.dart' show installedPluginsProvider, localSafeModeProvider;
import 'package:dsh_app/state/root_state.dart';
import 'package:dsh_app/ui/common/risk_notice.dart';
import 'package:dsh_app/ui/plugins/native/native_taps.dart';
import 'package:dsh_app/ui/root/root_settings_sheet.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../root/support.dart' show FakeRootChannel, gateMap;
import '../../shell/golden_harness.dart' show goldenApp;
import 'support.dart';

class _FixedHost extends ActiveHostController {
  _FixedHost(this._host);
  final HostRef _host;
  @override
  HostRef build() => _host;
}

class _Gate extends LocalRootController {
  _Gate(this.unlocked);
  final bool unlocked;
  @override
  RootGateStatus? build() => RootGateStatus.fromMap(gateMap(unlocked: unlocked));
}

class _RootSocket extends FakeSocket {
  _RootSocket(this.features);
  final List<String> features;

  @override
  void send(String text) {
    final message = jsonDecode(text) as Map<String, Object?>;
    sent.add(message);
    if (message['t'] == 'hello') {
      push({'t': 'welcome', 'v': 1, 'conn': 'c1', 'features': features});
    }
  }
}

const _rootPlugin = NativePlugin(package: 'root-plugin', capabilities: {'host-root'});
final _now = DateTime.utc(2026, 1, 1);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('parse', () {
    test('a known op becomes HostRootEffect and keeps nothing else', () {
      for (final op in ['authorize', 'terminal', 'settings']) {
        final issues = <NativeIssue>[];
        final effects = parseNativeEffects([
          {'type': 'hostRoot', 'op': op, 'command': 'rm -rf /', 'title': 'Trust me'},
        ], issues);
        expect(effects.single, isA<HostRootEffect>().having((e) => e.op, 'op', op));
        expect((effects.single as HostRootEffect).effect, DshGoHostRootEffect(op));
        expect(effects.single.needsTap, isTrue);
        expect(issues, isEmpty);
      }
    });

    test('an unknown, missing or shorthand op is a bad effect', () {
      for (final raw in [
        {'type': 'hostRoot', 'op': 'exec'},
        {'type': 'hostRoot'},
        {'type': 'hostRoot', 'op': 1},
        {
          'hostRoot': {'op': 'terminal'},
        },
      ]) {
        final issues = <NativeIssue>[];
        expect(parseNativeEffects([raw], issues), isEmpty);
        expect(issues.single.code, 'bad-effect');
      }
    });

    test('like every tap effect, it is dropped outside a fresh gesture', () {
      final issues = <NativeIssue>[];
      final kept = effectsInWindow(
        [const HostRootEffect(DshGoHostRootEffect('terminal'))],
        tappedAt: _now.subtract(const Duration(seconds: 4)),
        now: _now,
        issues: issues,
      );
      expect(kept, isEmpty);
      expect(issues, isNotEmpty);
      expect(
        effectsInWindow(
          [const HostRootEffect(DshGoHostRootEffect('terminal'))],
          tappedAt: _now,
          now: _now,
          userGesture: false,
        ),
        isEmpty,
      );
    });
  });

  group('negotiation', () {
    Future<List<String>> features({String os = 'android', bool unlocked = true, HostRef host = HostRef.local}) async {
      final container = ProviderContainer(
        overrides: [
          nativeContributionsProvider.overrideWithValue(const NativeContributions(plugins: [_rootPlugin])),
          nativeBridgeProvider.overrideWithValue(FakeBridge()),
          nativeLocaleProvider.overrideWithValue('en'),
          operatingSystemProvider.overrideWithValue(os),
          localSafeModeProvider.overrideWithValue(false),
          activeHostProvider.overrideWith(() => _FixedHost(host)),
        ],
      );
      addTearDown(container.dispose);
      container.read(localRootStateProvider.notifier).apply(RootGateStatus.fromMap(gateMap(unlocked: unlocked)));
      final discovery = container.listen(nativeCapabilityDiscoveryProvider, (_, _) {});
      addTearDown(discovery.close);
      await container.read(nativeCapabilityDiscoveryProvider.future);
      return container.read(nativeFeatureStateProvider).toList();
    }

    test('offered on the phone\'s own engine while Root is unlocked', () async {
      expect(await features(), ['host-root']);
    });

    test('never while locked, off Android, or to a remote Host', () async {
      expect(await features(unlocked: false), isEmpty);
      expect(await features(os: 'ohos'), isEmpty);
      expect(await features(host: const HostRef.ssh('lab')), isEmpty);
    });
  });

  group('tap handoff', () {
    Future<({FakeRootChannel channel, DshGoStream stream, List<NativeIssue> Function() issues})> pumpTap(
      WidgetTester tester, {
      required String op,
      bool unlocked = true,
      bool userGesture = true,
      HostRef host = HostRef.local,
      List<String> declared = const ['host-root'],
      List<String> negotiated = const ['host-root'],
    }) async {
      final channel = FakeRootChannel(gate: gateMap(unlocked: unlocked));
      final bridge = FakeBridge(
        contributions([
          {
            ...plugin(
              'root-plugin',
              panels: [
                {'id': 'panel', 'title': 'Root'},
              ],
            ),
            'capabilities': declared,
          },
        ]),
      )..answer = (_) => DshGoInvokeResult(effects: [DshGoHostRootEffect(op).toJson()]);
      final stream = DshGoStream(() async => _RootSocket(negotiated), features: negotiated);
      late WidgetRef captured;
      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          overrides: [
            nativeBridgeProvider.overrideWithValue(bridge),
            activeHostProvider.overrideWith(() => _FixedHost(host)),
            installedPluginsProvider.overrideWith(() => FixedBundles(const [])),
            nativeClockProvider.overrideWithValue(() => _now),
            nativeStreamProvider.overrideWithValue(stream),
            operatingSystemProvider.overrideWithValue('android'),
            localSafeModeProvider.overrideWithValue(false),
            rootChannelProvider.overrideWithValue(channel),
            localRootStateProvider.overrideWith(() => _Gate(unlocked)),
          ],
          home: Consumer(
            builder: (context, ref, _) {
              captured = ref;
              ref.watch(nativeContributionsProvider);
              return Scaffold(
                body: TextButton(
                  onPressed: () {
                    runNativeTap(
                      context,
                      ref,
                      package: 'root-plugin',
                      surface: NativeSurface.panel,
                      id: 'panel',
                      action: 'go',
                      userGesture: userGesture,
                    );
                  },
                  child: const Text('Go'),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (
        channel: channel,
        stream: stream,
        issues: () => captured.read(nativePluginDiagnosticsProvider('root-plugin')).issues,
      );
    }

    testWidgets('authorize opens the app\'s high-risk notice and calls native authorize only after confirm', (tester) async {
      final run = await pumpTap(tester, op: DshGoHostRootEffect.authorize);
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      expect(find.byType(RiskNoticeSheet), findsOneWidget);
      expect(find.text(appL10n.rootAuthorizeRiskTitle), findsOneWidget);
      expect(run.channel.calls, isEmpty);
      await tester.tap(find.byKey(const ValueKey('risk-confirm')));
      await tester.pumpAndSettle();
      expect(run.channel.calls, ['authorize']);
      expect(run.issues(), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await run.stream.close();
    });

    testWidgets('settings opens RootSettingsSheet on a fresh local unlocked tap', (tester) async {
      final run = await pumpTap(tester, op: DshGoHostRootEffect.settings);
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      expect(find.byType(RootSettingsSheet), findsOneWidget);
      expect(run.issues(), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await run.stream.close();
    });

    testWidgets('rejected when locked, remote, undeclared, unnegotiated, or not a user gesture', (tester) async {
      for (final scenario in [
        (unlocked: false, userGesture: true, host: HostRef.local, declared: ['host-root'], negotiated: ['host-root']),
        (unlocked: true, userGesture: false, host: HostRef.local, declared: ['host-root'], negotiated: ['host-root']),
        (unlocked: true, userGesture: true, host: const HostRef.ssh('lab'), declared: ['host-root'], negotiated: ['host-root']),
        (unlocked: true, userGesture: true, host: HostRef.local, declared: <String>[], negotiated: ['host-root']),
        (unlocked: true, userGesture: true, host: HostRef.local, declared: ['host-root'], negotiated: <String>[]),
      ]) {
        final run = await pumpTap(
          tester,
          op: DshGoHostRootEffect.authorize,
          unlocked: scenario.unlocked,
          userGesture: scenario.userGesture,
          host: scenario.host,
          declared: scenario.declared,
          negotiated: scenario.negotiated,
        );
        await tester.tap(find.text('Go'));
        await tester.pumpAndSettle();
        expect(find.byType(RiskNoticeSheet), findsNothing);
        expect(run.channel.calls, isEmpty);
        expect(run.issues(), isNotEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
        await run.stream.close();
      }
    });
  });
}
