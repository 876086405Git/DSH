// Tests for CLI scan contract v1 on the Flutter side:
// - Stale-While-Revalidate (SWR) instant display + background refresh
// - Two-phase progressive probing (fast -> bounded concurrent per-backend)
// - Slow/failing probe isolation & legacy Host graceful degradation
// - Cooldown-gated auto-refresh vs explicit manual rescan
// - Claude needs-component fix, broken diagnostics, path/source/Off-PATH,
//   built-in custom CLI path override, WSL card + toggle + badges, and
//   DesktopFirstRun real progressive lighting without artificial delay.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/desktop/dsh_presence.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/ui/first_run.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_host_state.dart';
import 'package:dsh_app/state/agent_live_state.dart';
import 'package:dsh_app/state/attachments.dart' show DraftAttachment;
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/engine_settings_state.dart' show EngineSettings, EngineSettingsController, engineSettingsProvider;
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/model_channels_state.dart';
import 'package:dsh_app/state/sessions_state.dart' show sessionsProvider;
import 'package:dsh_app/state/settings_state.dart' show settingsProvider;
import 'package:dsh_app/ui/chat/agent_chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/remote/agent_scan_widgets.dart';
import 'package:dsh_app/ui/remote/agent_settings_page.dart';
import 'package:dsh_app/ui/remote/agent_sign_in_page.dart' show AgentRowSpinner;
import 'package:dsh_app/ui/remote/agents_page.dart';
import 'package:dsh_app/ui/shell/drawer/agent_session_list.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show FakeSessions, NoLocalEngine, TestSettings, testTheme;
import 'support.dart';

class _FakeScanCarrier extends DshCarrier {
  _FakeScanCarrier(this.handler);

  final Future<RpcResult> Function(String endpoint, Map<String, Object?> request) handler;
  final calls = <(String endpoint, Map<String, Object?> request)>[];

  @override
  String get kind => 'fake-scan-carrier';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    final request = Map<String, Object?>.of((args['request'] as Map?)?.cast<String, Object?>() ?? args);
    calls.add((endpoint, request));
    final reply = await handler(endpoint, request);
    if (endpoint == agentBackendsCallEndpoint) {
      return switch (reply) {
        RpcOk(:final value) => RpcOk({'ok': true, 'result': value}),
        RpcError(:final error) => RpcOk({
          'ok': false,
          'error': {
            'code': error.code.startsWith('agent-backends/')
                ? error.code.substring('agent-backends/'.length)
                : error.code,
            'message': error.message,
          },
        }),
      };
    }
    return reply;
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => Completer<DshMuxLink>().future;

  @override
  Future<void> close() async {}
}

HostConnection _fakeConnection(_FakeScanCarrier carrier) => HostConnection(
  client: DshClient.withCarrier(carrier),
  label: 'Test PC',
  isLocal: true,
  hasDsh: true,
);

const _testHost = HostRef.local;

class _FixedActiveHost extends ActiveHostController {
  @override
  HostRef build() => _testHost;
}

class _UnsupportedAgentHost extends AgentHostController {
  _UnsupportedAgentHost(super.host);

  @override
  AgentHostView build() => const AgentHostView(supported: false);
}

Widget _wrapApp(Widget home, List<Override> overrides) => ProviderScope(
  overrides: overrides,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: testTheme(Brightness.light),
    locale: AppLocale.zhCN,
    supportedLocales: AppLocale.supported,
    localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
    home: home,
  ),
);

List<Override> _baseOverrides(_FakeScanCarrier carrier, {DateTime Function()? clock}) => [
  activeHostProvider.overrideWith(_FixedActiveHost.new),
  activeConnectionProvider.overrideWith((ref) => AsyncValue.data(_fakeConnection(carrier))),
  agentHostProvider(_testHost).overrideWith(() => _UnsupportedAgentHost(_testHost)),
  modelChannelsProvider.overrideWith((ref) async => null),
  if (clock != null) agentScanClockProvider.overrideWithValue(clock),
];

void main() {
  setUp(() {
    AppLocale.use(AppLocale.zhCN);
    SharedPreferences.setMockInitialValues({});
  });

  group('truncateCliPath', () {
    test('keeps short paths intact and middle-truncates long Windows/POSIX paths', () {
      expect(truncateCliPath('/usr/bin/claude'), '/usr/bin/claude');
      final win = truncateCliPath(r'C:\Users\devuser\AppData\Roaming\npm\claude.cmd', maxChars: 34);
      expect(win, contains('…'));
      expect(win, endsWith(r'npm\claude.cmd'));
      expect(win.length, lessThanOrEqualTo(34));
    });
  });

  group('AgentBackendsScanController', () {
    test('SWR hydrates cached snapshot immediately while refreshing in background', () async {
      final cached = AgentBackendsSnapshot(
        backends: const [
          AgentBackendInfo(
            id: 'claude',
            label: 'Claude Code',
            acp: false,
            installed: true,
            version: '2.0.0',
            status: 'ready',
            executablePath: '/opt/old/claude',
            source: 'npm',
          ),
        ],
        live: const [],
      );
      SharedPreferences.setMockInitialValues({
        AgentBackendsScanController.swrPrefsKey(_testHost): jsonEncode(cached.toSummaryJson()),
      });

      final hostGate = Completer<RpcResult>();
      final carrier = _FakeScanCarrier((endpoint, args) => hostGate.future);
      final container = ProviderContainer(overrides: _baseOverrides(carrier));
      addTearDown(container.dispose);

      // Keep provider alive and trigger lazy activation.
      final sub = container.listen(agentBackendsProvider, (_, _) {});
      addTearDown(sub.close);

      // Let SWR SharedPreferences hydration complete while Host call is pending.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final swrValue = container.read(agentBackendsProvider).value;
      expect(swrValue, isNotNull);
      expect(swrValue!.backends.single.version, '2.0.0');
      expect(container.read(agentBackendsScanProvider).fromCache, isTrue);
      expect(container.read(agentBackendsScanProvider).isRescanning, isTrue);

      // Now let the Host respond with updated version.
      hostGate.complete(
        const RpcOk({
          'backends': [
            {
              'id': 'claude',
              'label': 'Claude Code',
              'kind': 'native',
              'installed': true,
              'version': '2.1.50',
              'status': 'ready',
              'executablePath': '/opt/new/claude',
              'source': 'bun',
            },
          ],
          'live': <Object?>[],
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final liveValue = container.read(agentBackendsProvider).value;
      expect(liveValue!.backends.single.version, '2.1.50');
      expect(liveValue.backends.single.source, 'bun');
      expect(container.read(agentBackendsScanProvider).fromCache, isFalse);
      expect(container.read(agentBackendsScanProvider).isRescanning, isFalse);

      // Updated summary was persisted back to SharedPreferences.
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(AgentBackendsScanController.swrPrefsKey(_testHost));
      expect(saved, contains('2.1.50'));
    });

    test('two-phase scan settles fast backends immediately and isolates slow/failed probes', () async {
      final codexGate = Completer<RpcResult>();
      final carrier = _FakeScanCarrier((endpoint, args) async {
        final only = args['only'] as List<Object?>?;
        if (only == null) {
          expect(args['mode'], 'fast');
          return const RpcOk({
            'backends': [
              {
                'id': 'claude',
                'label': 'Claude Code',
                'kind': 'native',
                'installed': false,
                'status': 'checking',
                'cliFound': true,
                'executablePath': r'C:\npm\claude.cmd',
                'source': 'npm',
              },
              {
                'id': 'codex',
                'label': 'Codex',
                'kind': 'native',
                'installed': false,
                'status': 'checking',
                'cliFound': true,
                'executablePath': r'C:\tools\codex.exe',
                'source': 'path',
              },
              {
                'id': 'acp:gemini',
                'label': 'Gemini CLI',
                'kind': 'acp',
                'installed': false,
                'status': 'not-installed',
              },
            ],
            'live': <Object?>[],
          });
        }
        if (only.single == 'claude') {
          return const RpcOk({
            'backends': [
              {
                'id': 'claude',
                'label': 'Claude Code',
                'kind': 'native',
                'installed': true,
                'version': '2.1.34',
                'status': 'ready',
                'executablePath': r'C:\npm\claude.cmd',
                'source': 'npm',
              },
            ],
            'live': <Object?>[],
          });
        }
        if (only.single == 'codex') return codexGate.future;
        return const RpcOk({'backends': <Object?>[], 'live': <Object?>[]});
      });

      final container = ProviderContainer(overrides: _baseOverrides(carrier));
      addTearDown(container.dispose);
      final sub = container.listen(agentBackendsProvider, (_, _) {});
      addTearDown(sub.close);

      await Future<void>.delayed(const Duration(milliseconds: 30));
      // Claude already settled to ready while Codex is still checking; Gemini was NOT probed.
      final mid = container.read(agentBackendsProvider).value!;
      expect(mid.backends.firstWhere((b) => b.id == 'claude').isReady, isTrue);
      expect(mid.backends.firstWhere((b) => b.id == 'claude').version, '2.1.34');
      expect(mid.backends.firstWhere((b) => b.id == 'codex').isChecking, isTrue);
      expect(container.read(agentBackendsScanProvider).probingIds, {'codex'});
      expect(carrier.calls.where((c) => (c.$2['only'] as List?)?.contains('acp:gemini') == true), isEmpty);

      // Fail codex probe — must isolate into broken without dropping claude.
      codexGate.complete(const RpcError(DshRemoteException('agent-backends/timeout', 'probe timed out after 15s')));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final done = container.read(agentBackendsProvider).value!;
      expect(done.backends.firstWhere((b) => b.id == 'claude').isReady, isTrue);
      final codex = done.backends.firstWhere((b) => b.id == 'codex');
      expect(codex.isBroken, isTrue);
      expect(codex.diagnostic, contains('probe timed out'));
      expect(container.read(agentBackendsScanProvider).isRescanning, isFalse);
    });

    test('degrades cleanly on legacy Host without mode=fast or status field', () async {
      final carrier = _FakeScanCarrier((endpoint, args) async {
        if (args['mode'] == 'fast') {
          return const RpcError(DshRemoteException('agent-backends/bad-request', 'unknown param mode'));
        }
        return const RpcOk({
          'backends': [
            {'id': 'claude', 'label': 'Claude Code', 'kind': 'native', 'installed': true, 'version': '1.0.9'},
          ],
          'live': <Object?>[],
        });
      });

      final container = ProviderContainer(overrides: _baseOverrides(carrier));
      addTearDown(container.dispose);
      final sub = container.listen(agentBackendsProvider, (_, _) {});
      addTearDown(sub.close);

      await Future<void>.delayed(const Duration(milliseconds: 30));
      final snap = container.read(agentBackendsProvider).value!;
      expect(snap.backends.single.isReady, isTrue);
      expect(snap.backends.single.version, '1.0.9');
      // 1 failed fast attempt + 1 fallback full call; zero `only` calls.
      expect(carrier.calls.length, 2);
      expect(carrier.calls.last.$2.containsKey('mode'), isFalse);
    });

    test('cooldown gates maybeRefresh while rescan bypasses cooldown with refresh: true', () async {
      var now = DateTime(2026, 6, 1, 10, 0, 0);
      final carrier = _FakeScanCarrier(
        (endpoint, args) async => const RpcOk({
          'backends': [
            {'id': 'claude', 'label': 'Claude Code', 'kind': 'native', 'installed': true, 'status': 'ready'},
          ],
          'live': <Object?>[],
        }),
      );

      final container = ProviderContainer(overrides: _baseOverrides(carrier, clock: () => now));
      addTearDown(container.dispose);
      final sub = container.listen(agentBackendsProvider, (_, _) {});
      addTearDown(sub.close);

      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(carrier.calls.length, 1);

      // Within 30s cooldown: maybeRefresh is a no-op.
      now = now.add(const Duration(seconds: 15));
      await container.read(agentBackendsScanProvider.notifier).maybeRefresh();
      expect(carrier.calls.length, 1);

      // Past 30s cooldown: maybeRefresh fires with refresh: true.
      now = now.add(const Duration(seconds: 20));
      await container.read(agentBackendsScanProvider.notifier).maybeRefresh();
      expect(carrier.calls.length, 2);
      expect(carrier.calls.last.$2['refresh'], isTrue);

      // Immediately after (within cooldown): manual rescan bypasses cooldown.
      now = now.add(const Duration(seconds: 2));
      await container.read(agentBackendsScanProvider.notifier).rescan();
      expect(carrier.calls.length, 3);
      expect(carrier.calls.last.$2['refresh'], isTrue);
    });

    test('probes needs-component without version in Phase 2 and refreshes WSL + rebuilds wslMatches for all rows', () async {
      final claudeProbeGate = Completer<RpcResult>();
      final carrier = _FakeScanCarrier((endpoint, request) async {
        final only = request['only'] as List<Object?>?;
        if (only == null) {
          // Phase 1 fast: Claude missing SDK has no version yet; Codex not installed; WSL available & enabled with empty cache.
          return const RpcOk({
            'backends': [
              {
                'id': 'claude',
                'label': 'Claude Code',
                'kind': 'native',
                'installed': false,
                'status': 'needs-component',
                'cliFound': true,
                'install': {'version': '0.2.72'},
                'executablePath': r'C:\npm\claude.cmd',
                'source': 'npm',
              },
              {
                'id': 'codex',
                'label': 'Codex',
                'kind': 'native',
                'installed': false,
                'status': 'not-installed',
              },
            ],
            'live': <Object?>[],
            'wsl': {'available': true, 'enabled': true, 'distros': <Object?>[]},
          });
        }
        if (only.isEmpty && request['wsl'] == true) {
          // Dedicated Phase 2 WSL scan returns matches for both claude and native-uninstalled codex.
          return const RpcOk({
            'backends': <Object?>[],
            'live': <Object?>[],
            'wsl': {
              'available': true,
              'enabled': true,
              'distros': [
                {
                  'name': 'Ubuntu-24.04',
                  'state': 'running',
                  'clis': [
                    {
                      'backendId': 'claude',
                      'command': 'claude',
                      'executablePath': '/usr/local/bin/claude',
                      'version': '2.1.30',
                      'source': 'path',
                    },
                    {
                      'backendId': 'codex',
                      'command': 'codex',
                      'executablePath': '/usr/local/bin/codex',
                      'version': '0.177.4',
                      'source': 'npm',
                    },
                  ],
                },
              ],
            },
          });
        }
        if (only.length == 1 && only.single == 'claude') {
          expect(request['wsl'], isFalse);
          return claudeProbeGate.future;
        }
        return const RpcOk({'backends': <Object?>[], 'live': <Object?>[]});
      });

      final container = ProviderContainer(overrides: _baseOverrides(carrier));
      addTearDown(container.dispose);
      final sub = container.listen(agentBackendsProvider, (_, _) {});
      addTearDown(sub.close);

      await Future<void>.delayed(const Duration(milliseconds: 30));

      // Dedicated WSL probe ran immediately and populated wslMatches even on non-probed `codex`!
      final mid = container.read(agentBackendsProvider).value!;
      expect(mid.backends.firstWhere((b) => b.id == 'codex').wslMatches.single.distro, 'Ubuntu-24.04');
      expect(mid.backends.firstWhere((b) => b.id == 'claude').wslMatches.single.distro, 'Ubuntu-24.04');
      expect(
        carrier.calls.any((c) => (c.$2['only'] as List?)?.isEmpty == true && c.$2['wsl'] == true),
        isTrue,
      );

      // Now complete Claude's Phase 2 probe (which was called with wsl: false so item.wslMatches is empty):
      // version & hint populate AND previously discovered wslMatches stay intact.
      claudeProbeGate.complete(
        const RpcOk({
          'backends': [
            {
              'id': 'claude',
              'label': 'Claude Code',
              'kind': 'native',
              'installed': false,
              'status': 'needs-component',
              'cliFound': true,
              'version': '2.1.34',
              'hint': 'Install runtime SDK',
              'install': {'version': '0.2.72'},
              'executablePath': r'C:\npm\claude.cmd',
              'source': 'npm',
            },
          ],
          'live': <Object?>[],
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final done = container.read(agentBackendsProvider).value!;
      final claude = done.backends.firstWhere((b) => b.id == 'claude');
      expect(claude.version, '2.1.34');
      expect(claude.hint, 'Install runtime SDK');
      expect(claude.wslMatches.single.distro, 'Ubuntu-24.04');
      expect(done.backends.firstWhere((b) => b.id == 'codex').wslMatches.single.distro, 'Ubuntu-24.04');
      expect(container.read(agentBackendsScanProvider).isRescanning, isFalse);
    });

    test('runs Phase 2 WSL refresh even when no native CLI needs probing and on manual rescan', () async {
      final carrier = _FakeScanCarrier((endpoint, request) async {
        final only = request['only'] as List<Object?>?;
        if (only == null) {
          return const RpcOk({
            'backends': [
              {'id': 'claude', 'label': 'Claude Code', 'kind': 'native', 'installed': false, 'status': 'not-installed'},
            ],
            'live': <Object?>[],
            'wsl': {'available': true, 'enabled': true, 'distros': <Object?>[]},
          });
        }
        if (only.isEmpty && request['wsl'] == true) {
          return const RpcOk({
            'backends': <Object?>[],
            'live': <Object?>[],
            'wsl': {
              'available': true,
              'enabled': true,
              'distros': [
                {
                  'name': 'Ubuntu',
                  'state': 'running',
                  'clis': [
                    {
                      'backendId': 'claude',
                      'command': 'claude',
                      'executablePath': '/usr/bin/claude',
                      'version': '2.1.34',
                    },
                  ],
                },
              ],
            },
          });
        }
        return const RpcOk({'backends': <Object?>[], 'live': <Object?>[]});
      });

      final container = ProviderContainer(overrides: _baseOverrides(carrier));
      addTearDown(container.dispose);
      final sub = container.listen(agentBackendsProvider, (_, _) {});
      addTearDown(sub.close);

      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(container.read(agentBackendsProvider).value!.backends.single.wslMatches.single.distro, 'Ubuntu');

      // Manual rescan also refreshes WSL with refresh: true.
      await container.read(agentBackendsScanProvider.notifier).rescan();
      expect(
        carrier.calls.any(
          (c) => (c.$2['only'] as List?)?.isEmpty == true && c.$2['wsl'] == true && c.$2['refresh'] == true,
        ),
        isTrue,
      );
    });
  });

  group('Desktop Scan UI', () {
    testWidgets('AgentsPage shows Claude needs-component, broken diagnostic, path/Off-PATH, WSL card & rescan', (
      tester,
    ) async {
      useDesktop(tester, const Size(1180, 820));
      var scanWsl = true;
      final carrier = _FakeScanCarrier((endpoint, args) async {
        if (args['op'] == 'settings') {
          scanWsl = args['scanWsl'] as bool? ?? scanWsl;
          return RpcOk({'idleMinutes': 30, 'maxLive': 4, 'scanWsl': scanWsl});
        }
        return RpcOk({
          'backends': [
            {
              'id': 'claude',
              'label': 'Claude Code',
              'kind': 'native',
              'installed': false,
              'status': 'needs-component',
              'cliFound': true,
              'version': '2.1.34',
              'install': {'version': '0.2.72'},
              'executablePath': r'C:\Users\demo\AppData\Roaming\npm\claude.cmd',
              'source': 'npm',
              'offPath': true,
              'wslMatches': [
                {
                  'distro': 'Ubuntu-24.04',
                  'executablePath': '/usr/local/bin/claude',
                  'version': '2.1.30',
                  'source': 'path',
                  'state': 'running',
                },
              ],
            },
            {
              'id': 'codex',
              'label': 'Codex',
              'kind': 'native',
              'installed': false,
              'status': 'broken',
              'cliFound': true,
              'executablePath': r'C:\tools\codex.exe',
              'diagnostic': 'spawn EACCES',
            },
          ],
          'live': <Object?>[],
          'wsl': {
            'available': true,
            'enabled': scanWsl,
            'distros': scanWsl
                ? [
                    {
                      'name': 'Ubuntu-24.04',
                      'state': 'running',
                      'clis': [
                        {
                          'backendId': 'claude',
                          'command': 'claude',
                          'executablePath': '/usr/local/bin/claude',
                          'version': '2.1.30',
                        },
                      ],
                    },
                    {
                      'name': 'Debian',
                      'state': 'asleep',
                      'clis': [
                        {
                          'backendId': 'codex',
                          'command': 'codex',
                          'executablePath': '/usr/bin/codex',
                          'version': '0.177.4',
                        },
                      ],
                    },
                  ]
                : <Object?>[],
          },
        });
      });

      await tester.pumpWidget(_wrapApp(const AgentsPage(), _baseOverrides(carrier)));
      await tester.pumpAndSettle();

      // Claude needs-component bug fixed: shows version + needs-component + source + Off-PATH + Install button, NOT 未安装.
      expect(find.textContaining('2.1.34'), findsOneWidget);
      expect(find.textContaining('已找到 CLI · 需装组件'), findsOneWidget);
      expect(find.textContaining('npm'), findsWidgets);
      expect(find.textContaining('不在 PATH 中'), findsOneWidget);
      expect(find.text('WSL · Ubuntu-24.04'), findsOneWidget);
      expect(find.text('安装'), findsOneWidget);
      expect(find.text('未安装'), findsNothing);

      // Broken diagnostic shown directly.
      expect(find.textContaining('检测异常'), findsOneWidget);
      expect(find.textContaining('spawn EACCES'), findsOneWidget);

      // Scroll down to verify WSL card & toggle.
      final wslCard = find.byKey(const ValueKey('agents-wsl-card'));
      await tester.scrollUntilVisible(wslCard, 200);
      expect(find.text('WSL 环境'), findsOneWidget);
      expect(find.textContaining('不会自动唤醒'), findsOneWidget);
      expect(find.text('Ubuntu-24.04'), findsOneWidget);
      expect(find.text('运行中'), findsOneWidget);
      expect(find.text('Debian'), findsOneWidget);
      expect(find.text('休眠中 · 快照'), findsOneWidget);

      // Toggle WSL scan off -> calls op: settings { scanWsl: false }.
      await tester.tap(find.byKey(const ValueKey('agents-wsl-toggle')));
      await tester.pumpAndSettle();
      expect(carrier.calls.any((c) => c.$2['op'] == 'settings' && c.$2['scanWsl'] == false), isTrue);

      // Explicit rescan button calls list with refresh: true.
      final beforeRescan = carrier.calls.length;
      await tester.tap(find.byKey(const ValueKey('agents-rescan')));
      await tester.pumpAndSettle();
      expect(carrier.calls.length, greaterThan(beforeRescan));
      expect(carrier.calls.last.$2['refresh'], isTrue);
    });

    testWidgets('AgentSettingsPage supports custom CLI path override and reset', (tester) async {
      useDesktop(tester, const Size(1180, 820));
      String? overridePath;
      final carrier = _FakeScanCarrier((endpoint, args) async {
        if (args['op'] == 'backend-path-set') {
          overridePath = args['path'] as String?;
          return RpcOk({
            'backend': 'claude',
            'overridePath': overridePath,
            'item': {
              'id': 'claude',
              'label': 'Claude Code',
              'kind': 'native',
              'installed': overridePath != null,
              'status': overridePath != null ? 'ready' : 'needs-component',
              'cliFound': true,
              'version': '2.1.34',
              if (overridePath == null) 'install': {'version': '0.2.72'},
              'executablePath': overridePath ?? r'C:\npm\claude.cmd',
              'source': overridePath != null ? 'override' : 'npm',
              'overridePath': overridePath,
            },
          });
        }
        return const RpcOk({
          'backends': [
            {
              'id': 'claude',
              'label': 'Claude Code',
              'kind': 'native',
              'installed': false,
              'status': 'needs-component',
              'cliFound': true,
              'version': '2.1.34',
              'install': {'version': '0.2.72'},
              'executablePath': r'C:\npm\claude.cmd',
              'source': 'npm',
              'offPath': true,
            },
          ],
          'live': <Object?>[],
        });
      });

      await tester.pumpWidget(
        _wrapApp(const AgentSettingsPage(backendId: 'claude'), _baseOverrides(carrier)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('agent-install-component')), findsOneWidget);
      expect(find.textContaining('已找到 CLI · 需装组件'), findsOneWidget);
      expect(find.textContaining('不在 PATH 中'), findsWidgets);
      expect(find.byKey(const ValueKey('agent-settings-rescan')), findsOneWidget);

      // Open custom CLI path sheet, enter custom path, save and check.
      await tester.tap(find.byKey(const ValueKey('agent-custom-cli-path-row')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('custom-cli-path-input')), r'D:\bin\claude.exe');
      await tester.tap(find.byKey(const ValueKey('custom-cli-path-save')));
      await tester.pumpAndSettle();

      expect(
        carrier.calls.any(
          (c) => c.$2['op'] == 'backend-path-set' && c.$2['backend'] == 'claude' && c.$2['path'] == r'D:\bin\claude.exe',
        ),
        isTrue,
      );
      expect(find.textContaining('可用'), findsOneWidget);
      expect(find.text('自定义路径'), findsOneWidget);

      // Open again and reset to auto-detect.
      final customPathRow = find.byKey(const ValueKey('agent-custom-cli-path-row'));
      await tester.ensureVisible(customPathRow);
      await tester.pumpAndSettle();
      await tester.tap(customPathRow);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('custom-cli-path-reset')));
      await tester.pumpAndSettle();

      expect(
        carrier.calls.any(
          (c) => c.$2['op'] == 'backend-path-set' && c.$2['backend'] == 'claude' && c.$2['path'] == null,
        ),
        isTrue,
      );
    });

    testWidgets('DesktopFirstRun lights rows progressively in real time and exposes Rescan', (tester) async {
      useDesktop(tester, const Size(1180, 760));
      final claudeProbe = Completer<RpcResult>();
      final carrier = _FakeScanCarrier((endpoint, args) async {
        final only = args['only'] as List<Object?>?;
        if (only == null) {
          return const RpcOk({
            'backends': [
              {
                'id': 'codex',
                'label': 'Codex',
                'kind': 'native',
                'installed': true,
                'version': '0.177.4',
                'status': 'ready',
              },
              {
                'id': 'claude',
                'label': 'Claude Code',
                'kind': 'native',
                'installed': false,
                'status': 'checking',
                'cliFound': true,
                'executablePath': r'C:\npm\claude.cmd',
              },
            ],
            'live': <Object?>[],
          });
        }
        return claudeProbe.future;
      });

      await tester.pumpWidget(
        _wrapApp(
          DesktopFirstRun(onDone: () {}),
          [
            ..._baseOverrides(carrier),
            thisComputerProvider.overrideWith(
              () => FakeComputer(const ThisComputer(phase: ThisComputerPhase.ready)),
            ),
            dshPresenceProvider.overrideWith(
              () => FakeDsh(const DshPresence(installed: true, running: true, version: '2.0.0')),
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Codex is immediately visible (no fake 320ms stagger timer), while Claude is actively checking.
      expect(find.text('Codex'), findsOneWidget);
      expect(find.text('Claude Code'), findsOneWidget);
      expect(find.textContaining('正在检测…'), findsOneWidget);
      expect(find.byType(AgentRowSpinner), findsOneWidget);

      // Resolve Claude's probe -> immediately transitions to settled without waiting on any timer.
      claudeProbe.complete(
        const RpcOk({
          'backends': [
            {
              'id': 'claude',
              'label': 'Claude Code',
              'kind': 'native',
              'installed': true,
              'version': '2.1.34',
              'status': 'ready',
            },
          ],
          'live': <Object?>[],
        }),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('2.1.34'), findsOneWidget);
      expect(find.byType(AgentRowSpinner), findsNothing);

      // Rescan button in DesktopFirstRun triggers a fresh scan.
      final rescanButton = find.byKey(const ValueKey('first-run-rescan'));
      expect(rescanButton, findsOneWidget);
      final before = carrier.calls.length;
      await tester.tap(rescanButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(carrier.calls.length, greaterThan(before));
      expect(carrier.calls.any((c) => c.$2['refresh'] == true), isTrue);
    });

    testWidgets('stale Codex with status=broken prioritizes outdated status and shows Update action', (tester) async {
      useDesktop(tester, const Size(820, 760));
      final carrier = _FakeScanCarrier(
        (endpoint, request) async => const RpcOk({
          'backends': [
            {
              'id': 'codex',
              'label': 'Codex',
              'kind': 'native',
              'installed': false,
              'stale': true,
              'status': 'broken',
              'cliFound': true,
              'version': '0.10.0',
              'install': {'version': '0.177.4'},
              'executablePath': r'C:\tools\codex.exe',
              'diagnostic': 'Codex 0.10.0 is too old',
              'wslMatches': [
                {
                  'distro': 'Ubuntu-Very-Long-Custom-Enterprise-Distribution-Name-24.04',
                  'executablePath': '/usr/bin/codex',
                  'state': 'running',
                },
              ],
            },
          ],
          'live': <Object?>[],
        }),
      );

      // 1) AgentsPage: shows 版本过旧 + 更新 pill (NOT 检测异常) and elides long WSL badge without overflow.
      await tester.pumpWidget(_wrapApp(const AgentsPage(), _baseOverrides(carrier)));
      await tester.pumpAndSettle();
      expect(find.textContaining('版本过旧'), findsOneWidget);
      expect(find.textContaining('检测异常'), findsNothing);
      expect(find.byKey(const ValueKey('agent-update-codex')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2) AgentSettingsPage: shows 版本过旧 + 更新 card (NOT broken diagnostic card).
      await tester.pumpWidget(_wrapApp(const AgentSettingsPage(backendId: 'codex'), _baseOverrides(carrier)));
      await tester.pumpAndSettle();
      expect(find.textContaining('版本过旧'), findsOneWidget);
      expect(find.byKey(const ValueKey('agent-update-stale')), findsOneWidget);
      expect(find.byKey(const ValueKey('agent-broken-diagnostic')), findsNothing);
      expect(tester.takeException(), isNull);

      // 3) DesktopFirstRun: shows 版本过旧 + 更新 button.
      await tester.pumpWidget(
        KeyedSubtree(
          key: const ValueKey('stale-first-run'),
          child: _wrapApp(
            DesktopFirstRun(onDone: () {}),
            [
              ..._baseOverrides(carrier),
              thisComputerProvider.overrideWith(() => FakeComputer(const ThisComputer(phase: ThisComputerPhase.ready))),
              dshPresenceProvider.overrideWith(() => FakeDsh(const DshPresence(installed: true, running: true))),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('版本过旧'), findsOneWidget);
      expect(find.text('更新'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AgentsPage, AgentSettingsPage, and agentLiveProvider use direct local agent host while dsh web loads', (
      tester,
    ) async {
      final carrier = _FakeScanCarrier((endpoint, request) async {
        if (endpoint == agentBackendsCallEndpoint) {
          final only = request['only'];
          if (only is List && only.isEmpty) {
            return const RpcOk({
              'v': 1,
              'backends': <Object?>[],
              'live': [
                {'key': 'codex:1', 'backend': 'codex', 'status': 'idle', 'cwd': '/work', 'startedAt': 1},
              ],
            });
          }
          return const RpcOk({
            'v': 1,
            'backends': [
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
            ],
            'live': [
              {'key': 'codex:1', 'backend': 'codex', 'status': 'idle', 'cwd': '/work', 'startedAt': 1},
            ],
          });
        }
        return const RpcError(DshRemoteException('unsupported', 'unsupported'));
      });
      final direct = HostConnection(
        client: DshClient.withCarrier(carrier),
        label: 'Desk',
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        isLocal: false,
        hasDsh: false,
      );
      final overrides = <Override>[
        activeHostProvider.overrideWith(_FixedThisComputerHost.new),
        defaultHostProvider.overrideWithValue(HostRef.thisComputer),
        thisHostAgentsConnectionProvider.overrideWithValue(direct),
        // Simulate `dsh web` still booting indefinitely.
        activeConnectionProvider.overrideWith((ref) => const AsyncLoading()),
        agentHostProvider(HostRef.thisComputer).overrideWith(() => _UnsupportedAgentHost(HostRef.thisComputer)),
        modelChannelsProvider.overrideWith((ref) async => null),
      ];

      await tester.pumpWidget(_wrapApp(const AgentsPage(), overrides));
      await tester.pumpAndSettle();
      expect(find.text('Codex'), findsOneWidget);
      expect(find.textContaining('0.174.0'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final container = ProviderScope.containerOf(tester.element(find.byType(AgentsPage)));
      expect(container.read(agentBackendsConnectionProvider)?.isThisComputer, isTrue);
      final live = await container.read(agentLiveProvider.future);
      expect(live.map((s) => s.key), ['codex:1']);
      await container.read(agentBackendChoiceProvider.notifier).select('codex');
      expect(container.read(activeAgentBackendProvider), 'codex');

      await tester.pumpWidget(_wrapApp(const AgentSettingsPage(backendId: 'codex'), overrides));
      await tester.pumpAndSettle();
      expect(find.text('Codex'), findsAtLeastNWidgets(1));
      expect(find.textContaining('0.174.0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AgentsPage keeps native DSH row when activeConnection hasDsh is true despite direct wrapper hasDsh false', (
      tester,
    ) async {
      final carrier = _FakeScanCarrier((endpoint, request) async {
        if (endpoint == agentBackendsCallEndpoint) {
          return const RpcOk({
            'v': 1,
            'backends': [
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
                'id': 'acp:dsh',
                'label': 'DSH ACP Wrapper',
                'acp': true,
                'installed': true,
                'cliFound': true,
                'status': 'ready',
              },
            ],
            'live': <Object?>[],
          });
        }
        return const RpcError(DshRemoteException('unsupported', 'unsupported'));
      });
      final direct = HostConnection(
        client: DshClient.withCarrier(carrier),
        label: 'Desk',
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        isLocal: false,
        hasDsh: false,
      );
      final dshConnection = HostConnection(
        client: DshClient.withCarrier(carrier),
        label: 'Desk',
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        isLocal: false,
        hasDsh: true,
      );
      await tester.pumpWidget(
        _wrapApp(const AgentsPage(), [
          activeHostProvider.overrideWith(_FixedThisComputerHost.new),
          defaultHostProvider.overrideWithValue(HostRef.thisComputer),
          thisHostAgentsConnectionProvider.overrideWithValue(direct),
          activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(dshConnection)),
          agentBackendChoiceProvider.overrideWith(() => _FixedBackendChoice('codex')),
          agentHostProvider(HostRef.thisComputer).overrideWith(() => _UnsupportedAgentHost(HostRef.thisComputer)),
          modelChannelsProvider.overrideWith((ref) async => null),
        ]),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('agent-use-dsh')), findsOneWidget);
      expect(find.text('DSH ACP Wrapper'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AgentSessionDrawerList and AgentChatScreen stay online via direct local agent host while dsh web loads', (
      tester,
    ) async {
      final carrier = _FakeScanCarrier((endpoint, request) async {
        if (endpoint == agentBackendsCallEndpoint) {
          if (request['op'] == 'sessions') {
            return const RpcOk({
              'sessions': [
                {'id': 's1', 'title': 'Saved Codex Chat', 'cwd': '/work', 'updatedAt': 1700000000000},
              ],
            });
          }
          return const RpcOk({
            'v': 1,
            'backends': [
              {
                'id': 'codex',
                'label': 'Codex',
                'acp': false,
                'installed': true,
                'cliFound': true,
                'status': 'ready',
                'auth': 'ok',
              },
            ],
            'live': <Object?>[],
          });
        }
        return const RpcError(DshRemoteException('unsupported', 'unsupported'));
      });
      final direct = HostConnection(
        client: DshClient.withCarrier(carrier),
        label: 'Desk',
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        isLocal: false,
        hasDsh: false,
      );
      final chat = _RecordingAgentChat();
      final overrides = <Override>[
        activeHostProvider.overrideWith(_FixedThisComputerHost.new),
        defaultHostProvider.overrideWithValue(HostRef.thisComputer),
        thisHostAgentsConnectionProvider.overrideWithValue(direct),
        activeConnectionProvider.overrideWith((ref) => const AsyncLoading()),
        localConnectionProvider.overrideWith(NoLocalEngine.new),
        sessionsProvider.overrideWith(() => FakeSessions()),
        engineSettingsProvider.overrideWith(_NoEngineSettings.new),
        settingsProvider.overrideWith(() => TestSettings()),
        agentBackendChoiceProvider.overrideWith(() => _FixedBackendChoice('codex')),
        agentChatProvider.overrideWith(() => chat),
      ];

      await tester.pumpWidget(_wrapApp(AgentSessionDrawerList(onClose: () {}), overrides));
      await tester.pumpAndSettle();
      expect(find.text('Saved Codex Chat'), findsOneWidget);
      expect(carrier.calls.any((c) => c.$2['op'] == 'sessions'), isTrue);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(_wrapApp(const AgentChatScreen(), overrides));
      await tester.pumpAndSettle();
      final composer = tester.widget<Composer>(find.byType(Composer));
      expect(composer.connected, isTrue);
      await tester.enterText(find.byType(TextField), 'hello from direct host');
      await tester.pump();
      composer.onSend();
      await tester.pump();
      expect(chat.sent, ['hello from direct host']);
      expect(tester.takeException(), isNull);
    });
  });

  group('default startup agent', () {
    tearDown(AgentBackendChoiceController.resetPreload);

    test('preload resolves startup agent and last-used choice symmetrically on desktop and mobile', () async {
      for (final defaultHost in [HostRef.thisComputer, HostRef.local]) {
        final choiceKey = AgentBackendChoiceController.keyFor(defaultHost);
        final startupKey = StartupAgentController.keyFor(defaultHost);

        // Follow last used (default): uses agent_backend.<kind>.<id>.
        SharedPreferences.setMockInitialValues({choiceKey: 'codex'});
        await AgentBackendChoiceController.preload(defaultHost: defaultHost);
        var container = ProviderContainer(
          overrides: [
            defaultHostProvider.overrideWithValue(defaultHost),
            activeHostProvider.overrideWith(() => _ConstantActiveHost(defaultHost)),
          ],
        );
        expect(container.read(agentBackendChoiceProvider), 'codex');
        expect(container.read(activeAgentBackendProvider), 'codex', reason: 'no DSH flash while connecting');
        expect(container.read(startupAgentProvider), isNull);
        container.dispose();

        // Explicit DSH overrides last-used external agent.
        SharedPreferences.setMockInitialValues({startupKey: dshStartupAgentId, choiceKey: 'codex'});
        await AgentBackendChoiceController.preload(defaultHost: defaultHost);
        container = ProviderContainer(
          overrides: [
            defaultHostProvider.overrideWithValue(defaultHost),
            activeHostProvider.overrideWith(() => _ConstantActiveHost(defaultHost)),
          ],
        );
        expect(container.read(agentBackendChoiceProvider), isNull);
        expect(container.read(activeAgentBackendProvider), isNull);
        expect(container.read(startupAgentProvider), dshStartupAgentId);
        container.dispose();

        // Explicit external agent overrides unset/DSH and survives temporary select(null).
        SharedPreferences.setMockInitialValues({startupKey: 'acp:agy'});
        await AgentBackendChoiceController.preload(defaultHost: defaultHost);
        container = ProviderContainer(
          overrides: [
            defaultHostProvider.overrideWithValue(defaultHost),
            activeHostProvider.overrideWith(() => _ConstantActiveHost(defaultHost)),
          ],
        );
        expect(container.read(agentBackendChoiceProvider), 'acp:agy');
        expect(container.read(activeAgentBackendProvider), 'acp:agy');
        await container.read(agentBackendChoiceProvider.notifier).select(null);
        expect(container.read(agentBackendChoiceProvider), isNull);
        expect(container.read(startupAgentProvider), 'acp:agy');
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(startupKey), 'acp:agy');
        expect(prefs.getString(choiceKey), isNull);
        container.dispose();
      }
    });

    test('thisComputer derives native DSH and new-chat cwd without opening activeConnectionProvider', () async {
      var connectionOpened = false;
      final container = ProviderContainer(
        overrides: [
          defaultHostProvider.overrideWithValue(HostRef.thisComputer),
          activeHostProvider.overrideWith(_FixedThisComputerHost.new),
          dshPresenceProvider.overrideWith(() => _ConstantDshPresence(const DshPresence(installed: false))),
          activeConnectionProvider.overrideWith((ref) {
            connectionOpened = true;
            return const AsyncData<HostConnection?>(null);
          }),
        ],
      );
      addTearDown(container.dispose);

      await container.read(dshPresenceProvider.future);
      expect(container.read(activeHostHasNativeDshProvider), isFalse);
      expect(container.read(agentNewChatCwdProvider), isNull);
      expect(connectionOpened, isFalse);
      expect(container.exists(activeConnectionProvider), isFalse);
    });

    test('activeHostHasNativeDshProvider keeps native DSH true when lazily stopped on thisComputer', () async {
      final client = DshClient.withCarrier(_FakeScanCarrier((_, _) async => const RpcOk({})));
      addTearDown(client.close);
      final container = ProviderContainer(
        overrides: [
          activeHostProvider.overrideWith(() => _ConstantActiveHost(HostRef.thisComputer)),
          activeConnectionProvider.overrideWith(
            (_) => AsyncData(HostConnection(client: client, isLocal: false, kind: HostKind.computer, hasDsh: false)),
          ),
          dshPresenceProvider.overrideWith(() => _ConstantDshPresence(const DshPresence(installed: true, running: false))),
        ],
      );
      addTearDown(container.dispose);
      await container.read(dshPresenceProvider.future);
      expect(container.read(activeHostHasNativeDshProvider), isTrue);
    });

    test('switching from a fixed startup agent back to follow-last-used reopens the active engine', () async {
      const host = HostRef.thisComputer;
      SharedPreferences.setMockInitialValues({
        AgentBackendChoiceController.keyFor(host): 'claude',
        StartupAgentController.keyFor(host): 'codex',
      });
      await AgentBackendChoiceController.preload(defaultHost: host);
      final first = ProviderContainer(overrides: [activeHostProvider.overrideWith(() => _ConstantActiveHost(host))]);
      expect(first.read(agentBackendChoiceProvider), 'codex');
      await first.read(startupAgentProvider.notifier).set(null);
      first.dispose();

      await AgentBackendChoiceController.preload(defaultHost: host);
      final relaunched = ProviderContainer(
        overrides: [activeHostProvider.overrideWith(() => _ConstantActiveHost(host))],
      );
      addTearDown(relaunched.dispose);
      expect(relaunched.read(agentBackendChoiceProvider), 'codex');
    });

    testWidgets('StartupAgentRow opens picker and persists selection', (tester) async {
      SharedPreferences.setMockInitialValues({});
      AgentBackendChoiceController.resetPreload();
      final carrier = _FakeScanCarrier((endpoint, request) async {
        if (endpoint == agentBackendsCallEndpoint) {
          return const RpcOk({
            'v': 1,
            'backends': [
              {
                'id': 'acp:agy',
                'label': 'Antigravity',
                'acp': true,
                'installed': true,
                'cliFound': true,
                'version': '1.2.3',
                'status': 'ready',
              },
            ],
            'live': <Object?>[],
          });
        }
        return const RpcError(DshRemoteException('unsupported', 'unsupported'));
      });
      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(body: StartupAgentRow()),
          _baseOverrides(carrier),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('agents-startup')), findsOneWidget);
      expect(find.text('跟随上次'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('agents-startup')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('startup-agent-option-last')), findsOneWidget);
      expect(find.byKey(const ValueKey('startup-agent-option-dsh')), findsOneWidget);
      expect(find.byKey(const ValueKey('startup-agent-option-acp:agy')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('startup-agent-option-acp:agy')));
      await tester.pumpAndSettle();
      expect(find.text('Antigravity'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(StartupAgentController.keyFor(_testHost)), 'acp:agy');

      await tester.tap(find.byKey(const ValueKey('agents-startup')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('startup-agent-option-last')));
      await tester.pumpAndSettle();
      expect(find.text('跟随上次'), findsOneWidget);
      expect(prefs.getString(StartupAgentController.keyFor(_testHost)), isNull);
      expect(tester.takeException(), isNull);
    });
  });
}

class _ConstantActiveHost extends ActiveHostController {
  _ConstantActiveHost(this._host);
  final HostRef _host;

  @override
  HostRef build() => _host;
}

class _ConstantDshPresence extends DshPresenceController {
  _ConstantDshPresence(this._value);
  final DshPresence _value;

  @override
  Future<DshPresence?> build() async => _value;

  @override
  Future<void> start() async {}

  @override
  Future<void> install() async {}
}

class _FixedBackendChoice extends AgentBackendChoiceController {
  _FixedBackendChoice(this._backend);
  final String? _backend;

  @override
  String? build() => _backend;
}

class _NoEngineSettings extends EngineSettingsController {
  @override
  Future<EngineSettings?> build() async => null;
}

class _RecordingAgentChat extends AgentChatController {
  final sent = <String>[];

  @override
  AgentChatView build() {
    ref.keepAlive();
    return AgentChatView(backendId: 'codex', connected: true);
  }

  @override
  Future<bool> send(String text, {bool steer = false, List<DraftAttachment> images = const []}) async {
    sent.add(text);
    return true;
  }
}

class _FixedThisComputerHost extends ActiveHostController {
  @override
  HostRef build() => HostRef.thisComputer;
}
