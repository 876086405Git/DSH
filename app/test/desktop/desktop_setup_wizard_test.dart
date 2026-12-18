import 'dart:async';

import 'package:dsh_app/desktop/dsh_presence.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/ui/desktop_layout_state.dart';
import 'package:dsh_app/desktop/ui/desktop_sidebar.dart';
import 'package:dsh_app/desktop/ui/first_run.dart';
import 'package:dsh_app/desktop/windows_firewall.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/update_state.dart';
import 'package:dsh_app/update/release.dart';
import 'package:dsh_app/update/version.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show testTheme;
import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('4-step setup wizard previews theme live, allows stepping back, and summarizes choices', (tester) async {
    useDesktop(tester, const Size(1180, 760));
    AppLocale.use(AppLocale.zhCN);
    var finished = false;
    final firewall = _FakeFirewallChannel();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...desktopOverrides(firstRunDone: false),
          windowsFirewallProvider.overrideWithValue(firewall),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            final mode = ref.watch(settingsProvider.select((s) => s.themeMode));
            return MaterialApp(
              theme: testTheme(Brightness.light),
              darkTheme: testTheme(Brightness.dark),
              themeMode: mode,
              locale: AppLocale.zhCN,
              supportedLocales: AppLocale.supported,
              localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
              home: Scaffold(body: DesktopFirstRun(onDone: () => finished = true)),
            );
          },
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }

    // Step 1: Agent scan + summary chips + step counter badge.
    expect(find.text('1 / 4'), findsOneWidget);
    expect(find.byKey(const ValueKey('first-run-rescan')), findsOneWidget);

    // Step 2: Live theme preview + habits toggles.
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    expect(find.byKey(const ValueKey('wizard-theme-dark')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('wizard-theme-dark')));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(tester.element(find.byType(DesktopFirstRun)));
    expect(container.read(settingsProvider).themeMode, ThemeMode.dark);

    // Step 3: Phone pairing + 3-step guide + Windows firewall card.
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('3 / 4'), findsOneWidget);
    expect(find.text('三步完成配对'), findsOneWidget);

    // Clicking Back returns cleanly to Step 2.
    await tester.tap(find.text('上一步'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);

    // Advance to Step 3 and Step 4 Ready receipt.
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    expect(find.text('4 / 4'), findsOneWidget);
    expect(find.text('本机 Agent'), findsOneWidget);
    expect(find.text('桌面偏好'), findsOneWidget);
    expect(find.text('手机配对'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '开始'));
    await tester.pumpAndSettle();
    expect(finished, isTrue);
  });

  testWidgets('DesktopSidebar shows update pill when desktop update is available and invokes onUpdate', (tester) async {
    useDesktop(tester, const Size(1180, 760));
    AppLocale.use(AppLocale.zhCN);
    var tapped = false;

    final state = AppUpdateState(
      loaded: true,
      installable: true,
      desktopInstaller: true,
      current: const AppVersion(2, 1, 1),
      check: UpdateCheckPhase.available,
      latest: ReleaseInfo(
        version: const AppVersion(2, 2, 0),
        tag: 'v2.2.0',
        apks: const {},
        desktopAsset: ReleaseAsset(
          name: 'dsh-go-windows-x64-2.2.0-setup.exe',
          url: Uri.parse('https://dl.chimneys.ai/download/2.2.0/dsh-go-windows-x64-2.2.0-setup.exe'),
        ),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...desktopOverrides(),
          appUpdateProvider.overrideWith(() => _FixedUpdate(state)),
        ],
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
          home: Scaffold(
            body: SizedBox(
              width: DesktopLayout.defaultWidth,
              child: DesktopSidebar(
                openWidth: DesktopLayout.defaultWidth,
                section: DesktopSection.chat,
                onSection: (_) {},
                onNewChat: () {},
                onChatShown: () {},
                onFeatures: () {},
                onSettings: () {},
                onManageWorkspaces: () {},
                onUpdate: () => tapped = true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final pill = find.byKey(const ValueKey('desktop-sidebar-update'));
    expect(pill, findsOneWidget);
    expect(find.text('发现新版本 2.2.0'), findsOneWidget);
    await tester.tap(pill);
    expect(tapped, isTrue);
  });

  testWidgets('Step 1 waits while activeConnection is loading instead of claiming DSH-only done', (tester) async {
    useDesktop(tester, const Size(1180, 760));
    AppLocale.use(AppLocale.zhCN);

    final conn = _fakeScanConnection();
    final connState = ValueNotifier<AsyncValue<HostConnection?>>(const AsyncLoading());
    addTearDown(connState.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeHostProvider.overrideWith(_FixedThisHost.new),
          thisComputerProvider.overrideWith(
            () => FakeComputer(ThisComputer(phase: ThisComputerPhase.ready, gateway: sampleGateway(devices: const []))),
          ),
          dshPresenceProvider.overrideWith(() => FakeDsh(const DshPresence(installed: true, running: true))),
          activeConnectionProvider.overrideWith((ref) {
            void listener() => ref.invalidateSelf();
            connState.addListener(listener);
            ref.onDispose(() => connState.removeListener(listener));
            return connState.value;
          }),
        ],
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
          home: Scaffold(body: DesktopFirstRun(onDone: () {})),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('正在查看…'), findsOneWidget);
    expect(find.text('找到的都能直接用，也能和手机上的一起干活'), findsNothing);
    expect(find.text('1 个已就绪'), findsNothing);
    final rescanWhileLoading = tester.widget<TextButton>(find.byKey(const ValueKey('first-run-rescan')));
    expect(rescanWhileLoading.onPressed, isNull);

    connState.value = AsyncData(conn);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('找到的都能直接用，也能和手机上的一起干活'), findsOneWidget);
    expect(find.text('DSH'), findsOneWidget);
    expect(find.text('Codex'), findsOneWidget);
    expect(find.text('Antigravity'), findsOneWidget);
    expect(find.text('Claude Code'), findsOneWidget);
    expect(find.text('3 个已就绪'), findsOneWidget);
  });

  testWidgets('Step 1 surfaces retryable error when activeConnection fails instead of DSH-only done', (tester) async {
    useDesktop(tester, const Size(1180, 760));
    AppLocale.use(AppLocale.zhCN);

    final conn = _fakeScanConnection();
    var failed = true;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeHostProvider.overrideWith(_FixedThisHost.new),
          thisComputerProvider.overrideWith(
            () => FakeComputer(ThisComputer(phase: ThisComputerPhase.ready, gateway: sampleGateway(devices: const []))),
          ),
          dshPresenceProvider.overrideWith(() => FakeDsh(const DshPresence(installed: true, running: true))),
          activeConnectionProvider.overrideWith(
            (ref) => failed
                ? AsyncError<HostConnection?>(StateError('connect failed'), StackTrace.empty)
                : AsyncData<HostConnection?>(conn),
          ),
        ],
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
          home: Scaffold(body: DesktopFirstRun(onDone: () {})),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('这台电脑的主机没能启动'), findsOneWidget);
    expect(find.text('找到的都能直接用，也能和手机上的一起干活'), findsNothing);
    expect(find.text('1 个已就绪'), findsNothing);
    expect(find.text('重试'), findsOneWidget);

    failed = false;
    await tester.tap(find.byKey(const ValueKey('first-run-rescan')));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('找到的都能直接用，也能和手机上的一起干活'), findsOneWidget);
    expect(find.text('Codex'), findsOneWidget);
    expect(find.text('Antigravity'), findsOneWidget);
    expect(find.text('Claude Code'), findsOneWidget);
  });

  testWidgets('Step 1 scans straight from direct local agent host even while activeConnection stays loading', (
    tester,
  ) async {
    useDesktop(tester, const Size(1180, 760));
    AppLocale.use(AppLocale.zhCN);

    final directHost = _fakeScanConnection();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeHostProvider.overrideWith(_FixedThisHost.new),
          defaultHostProvider.overrideWithValue(HostRef.thisComputer),
          thisHostAgentsConnectionProvider.overrideWithValue(directHost),
          thisComputerProvider.overrideWith(
            () => FakeComputer(ThisComputer(phase: ThisComputerPhase.ready, gateway: sampleGateway(devices: const []))),
          ),
          dshPresenceProvider.overrideWith(() => FakeDsh(const DshPresence(installed: true, running: true))),
          // Simulate slow `dsh web` that has not finished booting yet.
          activeConnectionProvider.overrideWith((ref) => const AsyncLoading()),
        ],
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
          home: Scaffold(body: DesktopFirstRun(onDone: () {})),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('找到的都能直接用，也能和手机上的一起干活'), findsOneWidget);
    expect(find.text('DSH'), findsOneWidget);
    expect(find.text('Codex'), findsOneWidget);
    expect(find.text('Antigravity'), findsOneWidget);
    expect(find.text('Claude Code'), findsOneWidget);
    expect(find.text('3 个已就绪'), findsOneWidget);
  });

  testWidgets('Step 1 shows loading instead of stale error when retrying activeConnection', (tester) async {
    useDesktop(tester, const Size(1180, 760));
    AppLocale.use(AppLocale.zhCN);

    final pending = Completer<HostConnection?>();
    var attempt = 0;
    final retryable = FutureProvider<HostConnection?>((ref) {
      attempt++;
      return attempt == 1
          ? Future<HostConnection?>.error(StateError('connect failed'), StackTrace.empty)
          : pending.future;
    }, retry: (_, _) => null);

    late ProviderContainer container;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeHostProvider.overrideWith(_FixedThisHost.new),
          thisComputerProvider.overrideWith(
            () => FakeComputer(ThisComputer(phase: ThisComputerPhase.ready, gateway: sampleGateway(devices: const []))),
          ),
          dshPresenceProvider.overrideWith(() => FakeDsh(const DshPresence(installed: true, running: true))),
          activeConnectionProvider.overrideWith((ref) => ref.watch(retryable)),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            container = ProviderScope.containerOf(context, listen: false);
            return MaterialApp(
              theme: testTheme(Brightness.light),
              locale: AppLocale.zhCN,
              supportedLocales: AppLocale.supported,
              localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
              home: Scaffold(body: DesktopFirstRun(onDone: () {})),
            );
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('这台电脑的主机没能启动'), findsOneWidget);

    // Invalidating a failed FutureProvider makes Riverpod 3 emit isLoading=true with hasError=true.
    container.invalidate(retryable);
    await tester.pump();
    expect(container.read(activeConnectionProvider).hasError, isTrue);
    expect(container.read(activeConnectionProvider).isLoading, isTrue);
    expect(find.text('正在查看…'), findsOneWidget);
    expect(find.text('这台电脑的主机没能启动'), findsNothing);
  });
}

class _FakeFirewallChannel extends WindowsFirewallChannel {
  @override
  Future<WindowsFirewallResult> allowHost({String? program}) async => const WindowsFirewallResult.allowed();
}

class _FixedUpdate extends AppUpdateController {
  _FixedUpdate(this._state);
  final AppUpdateState _state;

  @override
  AppUpdateState build() => _state;
}

class _FixedThisHost extends ActiveHostController {
  @override
  HostRef build() => HostRef.thisComputer;
}

HostConnection _fakeScanConnection() => HostConnection(
  client: DshClient.withCarrier(_FakeWizardScanCarrier()),
  label: 'Test PC',
  isLocal: true,
  hasDsh: true,
);

class _FakeWizardScanCarrier extends DshCarrier {
  @override
  String get kind => 'fake-wizard-scan';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    if (endpoint == agentBackendsCallEndpoint) {
      return const RpcOk({
        'ok': true,
        'result': {
          'v': 1,
          'backends': [
            {
              'id': 'claude',
              'label': 'Claude Code',
              'acp': false,
              'installed': false,
              'cliFound': true,
              'status': 'needs-component',
              'version': '2.1.348',
              'install': {'kind': 'claude-sdk', 'version': '0.3.346'},
            },
            {
              'id': 'codex',
              'label': 'Codex',
              'acp': false,
              'installed': true,
              'cliFound': true,
              'status': 'ready',
              'auth': 'ok',
              'version': '0.174.0',
            },
            {
              'id': 'acp:agy',
              'label': 'Antigravity',
              'acp': true,
              'installed': true,
              'cliFound': true,
              'status': 'ready',
              'version': '1.6.0',
            },
            {
              'id': 'acp:dsh',
              'label': 'DSH',
              'acp': true,
              'installed': true,
              'cliFound': true,
              'status': 'ready',
              'version': '0.3.0-rc.2',
            },
          ],
          'live': <Object?>[],
        },
      });
    }
    return const RpcError(DshRemoteException('unsupported', 'unsupported'));
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => Completer<DshMuxLink>().future;

  @override
  Future<void> close() async {}
}
