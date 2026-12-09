import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/engine_control.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/engine/engine_screen.dart';
import 'package:dsh_app/ui/engine/file_sharing_settings.dart';
import 'package:dsh_app/ui/engine/root_maintenance_banner.dart';
import 'package:dsh_app/ui/safe_mode/engine_failure_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../safe_mode/support.dart';
import '../shell/golden_harness.dart';

const _channel = MethodChannel('dsh/runtime');
const _workspaceSwitch = ValueKey('saf-workspace-share');
const _rootSwitch = ValueKey('saf-root-maintenance');
const _openFilesTile = ValueKey('saf-open-documents-ui');
const _confirmRoot = ValueKey('root-maintenance-confirm');
const _banner = ValueKey('root-maintenance-banner');
const _bannerExit = ValueKey('root-maintenance-banner-exit');
const _mountGuide = ValueKey('file-sharing-mount-guide');

class _TestRuntime extends LocalRuntimeController {
  _TestRuntime({
    RuntimePhase phase = RuntimePhase.running,
    String? installedVersion,
    bool safShareAvailable = true,
    bool workspaceShareEnabled = false,
    bool rootMaintenanceEnabled = false,
    Map<String, Object?>? failure,
  }) : wire = {
         'phase': phase.name,
         'bundledVersion': 'test-runtime',
         if (installedVersion != null)
           'installedVersion': installedVersion
         else if (phase != RuntimePhase.notInstalled)
           'installedVersion': 'test-runtime',
         if (phase == RuntimePhase.running) 'baseUrl': 'http://127.0.0.1:3080',
         if (phase == RuntimePhase.running) 'token': 'synthetic-local-token',
         'safShareAvailable': safShareAvailable,
         'workspaceShareEnabled': workspaceShareEnabled,
         'rootMaintenanceEnabled': rootMaintenanceEnabled,
         'documentsAuthority': 'io.github.ccch1mneyyy.dsh_app.documents',
         'failure': ?failure,
       };

  final Map<String, Object?> wire;
  final calls = <String>[];
  bool finishStop = true;

  @override
  LocalRuntimeState build() => LocalRuntimeState(loaded: true, status: RuntimeStatus.fromMap(wire));

  void emit(Map<String, Object?> patch) {
    wire.addAll(patch);
    state = LocalRuntimeState(loaded: true, status: RuntimeStatus.fromMap(wire));
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    emit({'phase': finishStop ? 'installed' : 'stopping'});
  }

  @override
  Future<void> start() async {
    calls.add('start');
    emit({'phase': 'running'});
  }
}

class _ChannelFixture {
  _ChannelFixture(this.runtime);

  final _TestRuntime runtime;
  final calls = <(String, Map<Object?, Object?>?)>[];
  bool openDocumentsResult = true;
  Object? rootMaintenanceError;

  Future<Object?> handle(MethodCall call) async {
    final args = (call.arguments as Map?)?.cast<Object?, Object?>();
    calls.add((call.method, args));
    switch (call.method) {
      case 'setWorkspaceShare':
        final enabled = args?['enabled'] == true;
        runtime.calls.add('setWorkspaceShare:$enabled');
        runtime.emit({'workspaceShareEnabled': enabled});
        return null;
      case 'setRootMaintenance':
        final enabled = args?['enabled'] == true;
        runtime.calls.add('setRootMaintenance:$enabled');
        if (rootMaintenanceError case final error?) throw error;
        runtime.emit({'rootMaintenanceEnabled': enabled});
        return null;
      case 'openDocumentsUi':
        runtime.calls.add('openDocumentsUi:${args?['scope']}');
        return openDocumentsResult;
      default:
        throw MissingPluginException();
    }
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null),
  );

  Future<_ChannelFixture> pumpWidget(
    WidgetTester tester,
    Widget home, {
    _TestRuntime? runtime,
    String os = 'android',
  }) async {
    final rt = runtime ?? _TestRuntime();
    final fixture = _ChannelFixture(rt);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      fixture.handle,
    );
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: Scaffold(body: SingleChildScrollView(child: home)),
        brightness: Brightness.light,
        overrides: [
          operatingSystemProvider.overrideWithValue(os),
          localRuntimeProvider.overrideWith(() => rt),
          runtimeBridgeProvider.overrideWithValue(FakeBridge()),
          localRuntimeLogsProvider.overrideWithBuild((ref, notifier) => const []),
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
        ],
      ),
    );
    await tester.pumpAndSettle();
    return fixture;
  }

  test('RuntimeStatus parses SAF fields and defaults safely to false', () {
    const empty = RuntimeStatus.unknown();
    expect(empty.safShareAvailable, isFalse);
    expect(empty.workspaceShareEnabled, isFalse);
    expect(empty.rootMaintenanceEnabled, isFalse);
    expect(empty.documentsAuthority, isNull);

    final parsed = RuntimeStatus.fromMap({
      'phase': 'installed',
      'safShareAvailable': true,
      'workspaceShareEnabled': true,
      'rootMaintenanceEnabled': true,
      'documentsAuthority': 'io.github.ccch1mneyyy.dsh_app.test.documents',
    });
    expect(parsed.safShareAvailable, isTrue);
    expect(parsed.workspaceShareEnabled, isTrue);
    expect(parsed.rootMaintenanceEnabled, isTrue);
    expect(parsed.documentsAuthority, 'io.github.ccch1mneyyy.dsh_app.test.documents');
  });

  test('EngineControl blocks auto-start, ensureStarted, and restart during root maintenance', () async {
    final rt = _TestRuntime(phase: RuntimePhase.installed, rootMaintenanceEnabled: true);
    final container = ProviderContainer(
      overrides: [
        localRuntimeProvider.overrideWith(() => rt),
        runtimeBridgeProvider.overrideWithValue(FakeBridge()),
      ],
    );
    addTearDown(container.dispose);

    expect(EngineControl.shouldAutoStart(rt.build().status), isFalse);
    expect(EngineControl.startsAtLaunch(rt.build().status), isFalse);

    await EngineControl.ensureStarted(container);
    expect(await EngineControl.restart(container), isFalse);
    expect(rt.calls, isEmpty);
  });

  testWidgets('workspace share toggles live while engine is running without stopping it', (tester) async {
    final fixture = await pumpWidget(tester, const FileSharingSettings());
    expect(find.byKey(_workspaceSwitch), findsOneWidget);

    await tester.tap(find.byKey(_workspaceSwitch));
    await tester.pumpAndSettle();

    expect(fixture.runtime.calls, ['setWorkspaceShare:true']);
    expect(fixture.runtime.wire['workspaceShareEnabled'], isTrue);
    expect(fixture.runtime.wire['phase'], 'running');
  });

  testWidgets('enabling root maintenance confirms, stops engine first, then enables and locks startup', (tester) async {
    final fixture = await pumpWidget(
      tester,
      const Column(children: [RootMaintenanceBanner(), FileSharingSettings()]),
    );
    expect(find.byKey(_banner), findsNothing);

    await tester.tap(find.byKey(_rootSwitch));
    await tester.pumpAndSettle();
    expect(find.byKey(_confirmRoot), findsOneWidget);

    await tester.tap(find.byKey(_confirmRoot));
    await tester.pumpAndSettle();

    expect(fixture.runtime.calls, ['stop', 'setRootMaintenance:true']);
    expect(fixture.runtime.wire['phase'], 'installed');
    expect(fixture.runtime.wire['rootMaintenanceEnabled'], isTrue);
    expect(find.byKey(_banner), findsOneWidget);
  });

  testWidgets('banner exit button disables root maintenance and restarts engine', (tester) async {
    final fixture = await pumpWidget(
      tester,
      const RootMaintenanceBanner(),
      runtime: _TestRuntime(phase: RuntimePhase.installed, rootMaintenanceEnabled: true),
    );
    expect(find.byKey(_banner), findsOneWidget);

    await tester.tap(find.byKey(_bannerExit));
    await tester.pumpAndSettle();

    expect(fixture.runtime.calls, ['setRootMaintenance:false', 'start']);
    expect(fixture.runtime.wire['rootMaintenanceEnabled'], isFalse);
    expect(fixture.runtime.wire['phase'], 'running');
    expect(find.byKey(_banner), findsNothing);
  });

  testWidgets('openDocumentsUi falls back to manual mount guide dialog on ROMs without DocumentsUI', (tester) async {
    final fixture = await pumpWidget(
      tester,
      const FileSharingSettings(),
      runtime: _TestRuntime(workspaceShareEnabled: true),
    );
    fixture.openDocumentsResult = false;

    await tester.tap(find.byKey(_openFilesTile));
    await tester.pumpAndSettle();

    expect(fixture.runtime.calls, ['openDocumentsUi:workspace']);
    expect(find.byKey(_mountGuide), findsOneWidget);
    expect(find.text(appL10n.fileSharingMountGuideTitle), findsOneWidget);
    expect(find.textContaining('Material Files'), findsOneWidget);
  });

  testWidgets('EngineFailureCard offers direct root maintenance rescue entry on launch failure', (tester) async {
    final failure = {
      'kind': 'launchFailed',
      'summary': 'libc.so.6: cannot open shared object file',
      'at': DateTime.now().millisecondsSinceEpoch,
    };
    final fixture = await pumpWidget(
      tester,
      const EngineFailureCard(),
      runtime: _TestRuntime(phase: RuntimePhase.error, failure: failure),
    );

    final action = find.text(appL10n.fileSharingFailureAction);
    expect(action, findsOneWidget);

    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.byKey(_confirmRoot), findsOneWidget);

    await tester.tap(find.byKey(_confirmRoot));
    await tester.pumpAndSettle();
    expect(fixture.runtime.calls, ['setRootMaintenance:true']);
    expect(fixture.runtime.wire['rootMaintenanceEnabled'], isTrue);
  });

  testWidgets('FileSharingSettings stays hidden on HarmonyOS, iOS, or hosts without SAF capability', (tester) async {
    await pumpWidget(tester, const FileSharingSettings(), os: 'ohos');
    expect(find.byKey(_workspaceSwitch), findsNothing);

    await pumpWidget(tester, const FileSharingSettings(), os: 'ios');
    expect(find.byKey(_workspaceSwitch), findsNothing);

    await pumpWidget(
      tester,
      const FileSharingSettings(),
      runtime: _TestRuntime(safShareAvailable: false),
    );
    expect(find.byKey(_workspaceSwitch), findsNothing);
  });

  testWidgets('FileSharingSettings stays visible before runtime upgrade when an older rootfs is installed', (
    tester,
  ) async {
    await pumpWidget(
      tester,
      const FileSharingSettings(),
      runtime: _TestRuntime(phase: RuntimePhase.notInstalled, installedVersion: 'r1'),
    );
    expect(find.byKey(_workspaceSwitch), findsOneWidget);
    expect(find.byKey(_rootSwitch), findsOneWidget);
  });

  testWidgets('EngineControl.setWorkspaceRecovery rejects while root maintenance is active', (tester) async {
    final rt = _TestRuntime(phase: RuntimePhase.installed, rootMaintenanceEnabled: true);
    final fixture = await pumpWidget(tester, const SizedBox.shrink(), runtime: rt);
    final container = ProviderScope.containerOf(tester.element(find.byType(SizedBox)));

    await expectLater(
      () => EngineControl.setWorkspaceRecovery(container, enabled: true),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'root_maintenance_active')),
    );
    expect(fixture.calls, isEmpty);
    expect(rt.calls, isEmpty);
  });

  testWidgets('EngineActions disables start button and shows locked detail while root maintenance is active', (
    tester,
  ) async {
    final rt = _TestRuntime(phase: RuntimePhase.installed, rootMaintenanceEnabled: true);
    await pumpWidget(tester, const EngineActions(phase: RuntimePhase.installed), runtime: rt);

    expect(engineDetail(rt.build().status), appL10n.fileSharingEngineLocked);
    await tester.tap(find.text(appL10n.phoneEngineStart));
    await tester.pumpAndSettle();
    expect(rt.calls, isEmpty);
  });
}
