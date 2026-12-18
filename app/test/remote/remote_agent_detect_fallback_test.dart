import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_host_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/model_channels_state.dart';
import 'package:dsh_app/ui/remote/agent_backend_section.dart';
import 'package:dsh_app/ui/remote/agent_custom_page.dart';
import 'package:dsh_app/ui/remote/agent_settings_page.dart';
import 'package:dsh_app/ui/remote/agents_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show testTheme;
import '../shell/golden_harness.dart' show usePhoneSurface;

class _FakeRemoteCarrier extends DshCarrier {
  _FakeRemoteCarrier(this.handler);

  final Future<RpcResult> Function(String endpoint, Map<String, Object?> request) handler;
  final calls = <(String endpoint, Map<String, Object?> request)>[];

  @override
  String get kind => 'fake-remote-ssh-carrier';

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

class _FixedActiveHost extends ActiveHostController {
  _FixedActiveHost(this.host);

  final HostRef host;

  @override
  HostRef build() => host;
}

class _SupportedOffAgentHost extends AgentHostController {
  _SupportedOffAgentHost(super.host);

  @override
  AgentHostView build() => const AgentHostView(supported: true, on: false);
}

class _UnsupportedAgentHost extends AgentHostController {
  _UnsupportedAgentHost(super.host);

  @override
  AgentHostView build() => const AgentHostView(supported: false);
}

HostConnection _sshConnection(_FakeRemoteCarrier carrier, HostRef host) => HostConnection(
  client: DshClient.withCarrier(carrier),
  label: 'Mac · SSH',
  isLocal: false,
  kind: host.kind,
  hostId: host.id,
  name: 'Mac',
  hasDsh: true,
);

List<Override> _overrides(_FakeRemoteCarrier carrier, HostRef host) => [
  activeHostProvider.overrideWith(() => _FixedActiveHost(host)),
  activeConnectionProvider.overrideWith((ref) => AsyncValue.data(_sshConnection(carrier, host))),
  agentHostProvider(host).overrideWith(() => _UnsupportedAgentHost(host)),
  modelChannelsProvider.overrideWith((ref) async => null),
];

Widget _app(Widget home, List<Override> overrides) => ProviderScope(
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

void main() {
  setUp(() {
    AppLocale.use(AppLocale.zhCN);
    SharedPreferences.setMockInitialValues({});
  });

  group('agentDetectErrorReason', () {
    test('preserves remote, HTTP, transport, and timeout diagnostics', () {
      final zh = lookupL10n(AppLocale.zhCN);
      expect(
        agentDetectErrorReason(zh, const DshRemoteException('agent-backends/http-500', 'zsh: node: command not found')),
        'zsh: node: command not found',
      );
      expect(
        agentDetectErrorReason(zh, const DshHttpException(502, 'Bad Gateway')),
        'HTTP 502: Bad Gateway',
      );
      expect(
        agentDetectErrorReason(zh, const DshTransportException('agent host: AgentHostException(oldNode): 20.11.0')),
        contains('20.11.0'),
      );
      expect(
        agentDetectErrorReason(zh, TimeoutException('45s elapsed')),
        contains('45s elapsed'),
      );
    });
  });

  testWidgets('AgentBackendSection shows specific failure reason and manual config recovers per SSH host', (
    tester,
  ) async {
    usePhoneSurface(tester);
    const macHost = HostRef.ssh('mac-1');
    const otherHost = HostRef.ssh('mac-2');
    final carrier = _FakeRemoteCarrier((endpoint, request) async {
      if (request['op'] == 'backend-path-set') {
        expect(request['backend'], 'codex');
        expect(request['path'], '/opt/homebrew/bin/codex');
        return const RpcOk({
          'backend': 'codex',
          'overridePath': '/opt/homebrew/bin/codex',
          'item': {
            'id': 'codex',
            'label': 'Codex',
            'kind': 'native',
            'installed': true,
            'version': '0.177.4',
            'status': 'ready',
            'executablePath': '/opt/homebrew/bin/codex',
            'overridePath': '/opt/homebrew/bin/codex',
            'source': 'override',
          },
        });
      }
      return const RpcError(DshRemoteException('agent-backends/http-500', 'zsh: node: command not found'));
    });

    await tester.pumpWidget(
      _app(
        const Scaffold(body: SingleChildScrollView(child: AgentBackendSection())),
        _overrides(carrier, macHost),
      ),
    );
    await tester.pumpAndSettle();

    // Detection failure shows specific error detail alongside direct manual config & custom agent actions.
    expect(find.byKey(const ValueKey('agent-detect-failed-tile')), findsOneWidget);
    expect(find.text('检测失败，点按重试'), findsOneWidget);
    expect(find.textContaining('zsh: node: command not found'), findsOneWidget);
    expect(find.byKey(const ValueKey('agent-detect-failed-manual-path')), findsOneWidget);
    expect(find.byKey(const ValueKey('agent-detect-failed-custom-agent')), findsOneWidget);
    expect(find.byKey(const ValueKey('agent-backend-manage-tile')), findsOneWidget);

    // Manually configure Codex's executable path on this SSH host.
    await tester.tap(find.byKey(const ValueKey('agent-detect-failed-manual-path')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('manual-agent-kind-codex')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('manual-agent-path-input')), '/opt/homebrew/bin/codex');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('manual-agent-path-save')));
    await tester.pumpAndSettle();

    // Even though full list still fails, Codex is immediately recovered and saved scoped to mac-1 only.
    expect(find.byKey(const ValueKey('agent-detect-failed-tile')), findsNothing);
    expect(find.text('Codex'), findsOneWidget);
    expect(find.textContaining('0.177.4'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    final savedMac1 = prefs.getString(AgentBackendsScanController.manualPathsPrefsKey(macHost));
    expect(savedMac1, isNotNull);
    expect(jsonDecode(savedMac1!), {'codex': '/opt/homebrew/bin/codex'});
    expect(prefs.getString(AgentBackendsScanController.manualPathsPrefsKey(otherHost)), isNull);
  });

  testWidgets('manual path config surfaces host errors without faking success', (tester) async {
    usePhoneSurface(tester);
    const macHost = HostRef.ssh('mac-fail');
    final carrier = _FakeRemoteCarrier((endpoint, request) async {
      if (request['op'] == 'backend-path-set') {
        return const RpcError(DshRemoteException('agent-backends/bad-request', 'executable not found: /bad/claude'));
      }
      return const RpcError(DshRemoteException('agent-backends/failed', 'probe exited 127'));
    });

    await tester.pumpWidget(
      _app(
        const Scaffold(body: SingleChildScrollView(child: AgentBackendSection())),
        _overrides(carrier, macHost),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('agent-detect-failed-manual-path')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('manual-agent-path-input')), '/bad/claude');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('manual-agent-path-save')));
    await tester.pumpAndSettle();

    // Sheet remains open with the real Host error, and nothing was persisted.
    expect(find.text('executable not found: /bad/claude'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AgentBackendsScanController.manualPathsPrefsKey(macHost)), isNull);
  });

  testWidgets('AgentsPage and AgentSettingsPage show error detail and manual fallback entries on detection failure', (
    tester,
  ) async {
    usePhoneSurface(tester);
    const macHost = HostRef.ssh('mac-agents-page');
    final carrier = _FakeRemoteCarrier(
      (endpoint, request) async => throw const DshTransportException('agent host: AgentHostException(oldNode): 20.11.0'),
    );

    await tester.pumpWidget(_app(const AgentsPage(), _overrides(carrier, macHost)));
    await tester.pumpAndSettle();

    expect(find.text('检测失败，点按重试'), findsOneWidget);
    expect(find.textContaining('20.11.0'), findsOneWidget);
    expect(find.byKey(const ValueKey('agents-error-manual-path')), findsOneWidget);
    expect(find.byKey(const ValueKey('agents-error-custom-agent')), findsOneWidget);

    await tester.pumpWidget(_app(const AgentSettingsPage(backendId: 'claude'), _overrides(carrier, macHost)));
    await tester.pumpAndSettle();

    expect(find.textContaining('20.11.0'), findsOneWidget);
    expect(find.byKey(const ValueKey('agent-settings-error-manual-path')), findsOneWidget);
    expect(find.byKey(const ValueKey('agent-settings-error-custom-agent')), findsOneWidget);
  });

  testWidgets('adding a custom ACP agent from failure state recovers immediately with path and launch args', (
    tester,
  ) async {
    usePhoneSurface(tester);
    const macHost = HostRef.ssh('mac-custom-acp');
    final addedAgents = <Map<String, Object?>>[];
    final carrier = _FakeRemoteCarrier((endpoint, request) async {
      switch (request['op']) {
        case 'custom-agents':
          return RpcOk({'agents': addedAgents});
        case 'custom-agent-add':
          final agent = Map<String, Object?>.from(request['agent']! as Map);
          final created = {
            'id': 'acp:custom-mac-1',
            'label': agent['label'],
            'command': agent['command'],
            'args': agent['args'],
          };
          addedAgents.add(created);
          return RpcOk(created);
        default:
          return const RpcError(DshRemoteException('agent-backends/http-500', 'detection failed on remote host'));
      }
    });

    await tester.pumpWidget(_app(const AgentsPage(), _overrides(carrier, macHost)));
    await tester.pumpAndSettle();

    // Open Custom Agents directly from the failed-detection fallback card.
    await tester.tap(find.byKey(const ValueKey('agents-error-custom-agent')));
    await tester.pumpAndSettle();
    expect(find.byType(AgentCustomAgentsPage), findsOneWidget);

    await tester.tap(find.text('添加 Agent'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'My Mac ACP');
    await tester.enterText(fields.at(1), '/opt/homebrew/bin/my-agent --acp --stdio');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();

    // Custom agent was registered with absolute path + args and is visible immediately.
    expect(addedAgents.single['command'], '/opt/homebrew/bin/my-agent');
    expect(addedAgents.single['args'], ['--acp', '--stdio']);

    // Pop back to AgentsPage: the newly added custom agent is immediately usable instead of stuck on error.
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('My Mac ACP'), findsOneWidget);
    expect(find.text('检测失败，点按重试'), findsNothing);
  });

  testWidgets('AgentsPage on SSH host with agent-host off still surfaces detection error and manual fallback', (
    tester,
  ) async {
    usePhoneSurface(tester);
    const macHost = HostRef.ssh('mac-host-off');
    final carrier = _FakeRemoteCarrier(
      (endpoint, request) async => const RpcError(
        DshRemoteException('agent-backends/http-500', 'bridge probe failed on macOS'),
      ),
    );

    await tester.pumpWidget(
      _app(
        const AgentsPage(),
        [
          activeHostProvider.overrideWith(() => _FixedActiveHost(macHost)),
          activeConnectionProvider.overrideWith((ref) => AsyncValue.data(_sshConnection(carrier, macHost))),
          agentHostProvider(macHost).overrideWith(() => _SupportedOffAgentHost(macHost)),
          modelChannelsProvider.overrideWith((ref) async => null),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('检测失败，点按重试'), findsOneWidget);
    expect(find.textContaining('bridge probe failed on macOS'), findsOneWidget);
    expect(find.byKey(const ValueKey('agents-error-manual-path')), findsOneWidget);
    expect(find.byKey(const ValueKey('agents-error-custom-agent')), findsOneWidget);
  });
}
