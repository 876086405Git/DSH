// Single-agent permission state: known/bypass helpers, asleep-chat pending mode
// applied on resume without mutating global defaults, open.mode on create/resume,
// setMode effective mode + syntheticBypass + error surfacing, and allowForSession.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_settings_state.dart';
import 'package:dsh_app/state/agent_transcript_cache.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _AgentSocket extends StreamView<dynamic> implements WebSocket {
  _AgentSocket(_FakeAgentServer host) : this._(host, StreamController<dynamic>());
  _AgentSocket._(this.host, this.incoming) : super(incoming.stream);

  final _FakeAgentServer host;
  final StreamController<dynamic> incoming;

  void push(Map<String, Object?> frame) {
    if (!incoming.isClosed) incoming.add(jsonEncode(frame));
  }

  @override
  void add(dynamic data) {
    final req = jsonDecode(data as String) as Map<String, Object?>;
    host.requests.add(req);
    final op = req['op'];
    if (op == 'link') {
      push({'id': req['id'], 'ok': false, 'error': {'code': 'unknown-op', 'message': 'no links'}});
      return;
    }
    final handler = host.handlers[op];
    if (handler != null) {
      handler(req, this);
    } else {
      push({'id': req['id'], 'ok': true, 'result': <String, Object?>{}});
    }
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    if (!incoming.isClosed) unawaited(incoming.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAgentServer {
  final requests = <Map<String, Object?>>[];
  final handlers = <String, void Function(Map<String, Object?> req, _AgentSocket socket)>{};
  _AgentSocket? lastSocket;

  DshClient client() => DshClient(_FakeAgentConn(this));
}

class _FakeAgentConn extends DshConnection {
  _FakeAgentConn(this.server) : super(Uri.parse('http://127.0.0.1:9'));
  final _FakeAgentServer server;

  @override
  Future<WebSocket> connectWebSocket(String path, {Duration? timeout}) async =>
      server.lastSocket = _AgentSocket(server);
}

class _FixedChoice extends AgentBackendChoiceController {
  _FixedChoice(this._backend);
  final String _backend;
  @override
  String? build() => _backend;
}

class _FixedHost extends ActiveHostController {
  _FixedHost(this._host);
  final HostRef _host;
  @override
  HostRef build() => _host;
}

class _StaticAsleepChat extends AgentChatController {
  String? pickedPending;

  @override
  AgentChatView build() => AgentChatView(
    backendId: 'claude',
    saved: (sessionId: 's-sleep', cwd: '/work', title: 'Asleep'),
  );

  @override
  void setPendingMode(String? mode) {
    pickedPending = mode;
    state = AgentChatView(
      backendId: 'claude',
      saved: state.saved,
      pendingMode: mode,
    );
  }
}

Map<String, Object?> _attachment(
  String backend,
  String sessionId, {
  String mode = 'default',
  bool syntheticBypass = false,
  List<Map<String, Object?>> events = const [],
}) => {
  'key': '$backend/$sessionId',
  'backendId': backend,
  'sessionId': sessionId,
  'cwd': '/work',
  'status': 'idle',
  'capabilities': {
    'permissions': true,
    'modes': {
      'current': mode,
      'options': [
        for (final m in agentKnownModes(backend)) {'id': m.id, 'label': m.label},
      ],
    },
    if (syntheticBypass) 'syntheticBypass': true,
  },
  'events': events,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('mode helpers cover dsh, codex, advertised modes, and bypass detection', () {
    expect(agentKnownModes('dsh').map((m) => m.id), ['default', 'bypassPermissions']);
    expect(agentKnownModes('acp:dsh').map((m) => m.id), ['default', 'bypassPermissions']);

    expect(agentModeIsBypass('bypassPermissions'), isTrue);
    expect(agentModeIsBypass('full-access'), isTrue);
    expect(agentModeIsBypass('danger-full-access'), isTrue);
    expect(agentModeIsBypass('default'), isFalse);
    expect(agentModeIsBypass('acceptEdits'), isFalse);
    expect(agentModeIsBypass(null), isFalse);

    expect(agentBypassModeFor('codex'), 'full-access');
    expect(agentBypassModeFor('claude'), 'bypassPermissions');
    expect(agentBypassModeFor('dsh'), 'bypassPermissions');
    expect(
      agentBypassModeFor('codex', const [
        AgentOption(id: 'auto', label: 'Auto'),
        AgentOption(id: 'danger-full-access', label: 'Full'),
      ]),
      'danger-full-access',
    );
  });

  test('asleep chat stores pending mode without mutating global defaults and applies it on resume', () async {
    const host = HostRef.ssh('pc-asleep');
    final tempDir = await Directory.systemTemp.createTemp('agent_perm_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    SharedPreferences.setMockInitialValues({
      'agent_defaults.ssh.pc-asleep.claude': jsonEncode({'mode': 'default'}),
      'agent_session.ssh.pc-asleep.claude': jsonEncode({'sessionId': 's-old', 'cwd': '/work', 'title': 'Old chat'}),
    });

    final cache = AgentTranscriptCache(root: () async => tempDir);
    cache.write('ssh.pc-asleep', 'claude/s-old', [
      {'type': 'session.ready', 'permissionMode': 'default'},
      {'type': 'user.message', 'id': 'u1', 'seq': 1, 'time': 1, 'source': 'user', 'text': 'hello', 'blocks': <Object?>[]},
    ]);

    final server = _FakeAgentServer();
    server.handlers['attach'] = (req, s) => s.push({
      'id': req['id'],
      'ok': false,
      'error': {'code': 'not-live', 'message': 'session closed'},
    });
    // Simulate an updated Host that honors `open.mode` and returns syntheticBypass.
    server.handlers['open'] = (req, s) => s.push({
      'id': req['id'],
      'ok': true,
      'result': _attachment(
        'claude',
        's-old',
        mode: (req['mode'] as String?) ?? 'default',
        syntheticBypass: req['mode'] == 'bypassPermissions',
      ),
    });
    server.handlers['submit'] = (req, s) => s.push({'id': req['id'], 'ok': true, 'result': {'accepted': true}});

    final client = server.client();
    addTearDown(client.close);

    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(host)),
        agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
        agentTranscriptCacheProvider.overrideWithValue(cache),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(
            HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: 'pc-asleep'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final chatSub = container.listen(agentChatProvider, (_, _) {});
    final defSub = container.listen(agentChatDefaultsProvider('claude'), (_, _) {});
    addTearDown(chatSub.close);
    addTearDown(defSub.close);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(container.read(agentChatProvider).asleep, isTrue);
    expect(container.read(agentChatDefaultsProvider('claude')).mode, 'default');

    // Setting pending mode on asleep chat updates controls without mutating global defaults.
    container.read(agentChatProvider.notifier).setPendingMode('bypassPermissions');

    final controls = container.read(agentChatControlsProvider);
    expect(controls.view.mode, 'bypassPermissions');
    expect(controls.view.capabilities.modes.map((m) => m.id), contains('bypassPermissions'));
    expect(container.read(agentChatDefaultsProvider('claude')).mode, 'default');

    // Sending a message wakes the conversation passing `mode: 'bypassPermissions'` in `open`.
    expect(await container.read(agentChatProvider.notifier).send('continue'), isTrue);

    final openReq = server.requests.singleWhere((r) => r['op'] == 'open');
    expect((openReq['target'] as Map)['kind'], 'resume');
    expect(openReq['mode'], 'bypassPermissions');
    // Host already applied open.mode -> no redundant `mode` op needed.
    expect(server.requests.where((r) => r['op'] == 'mode'), isEmpty);

    final view = container.read(agentChatProvider);
    expect((view.started, view.mode, view.syntheticBypass, view.isBypassMode), (true, 'bypassPermissions', true, true));
    expect(container.read(agentChatDefaultsProvider('claude')).mode, 'default');
  });

  test('asleep chat falls back to setMode on resume when an older Host ignores open.mode', () async {
    const host = HostRef.ssh('pc-asleep-old');
    final tempDir = await Directory.systemTemp.createTemp('agent_perm_old_');
    addTearDown(() => tempDir.delete(recursive: true));

    SharedPreferences.setMockInitialValues({
      'agent_defaults.ssh.pc-asleep-old.claude': jsonEncode({'mode': 'default'}),
      'agent_session.ssh.pc-asleep-old.claude': jsonEncode({'sessionId': 's-old2', 'cwd': '/work', 'title': 'Old'}),
    });

    final cache = AgentTranscriptCache(root: () async => tempDir);
    cache.write('ssh.pc-asleep-old', 'claude/s-old2', [
      {'type': 'session.ready', 'permissionMode': 'default'},
      {'type': 'user.message', 'id': 'u1', 'seq': 1, 'time': 1, 'source': 'user', 'text': 'hi', 'blocks': <Object?>[]},
    ]);

    final server = _FakeAgentServer();
    server.handlers['attach'] = (req, s) => s.push({
      'id': req['id'],
      'ok': false,
      'error': {'code': 'not-live', 'message': 'session closed'},
    });
    // Older Host ignores `req['mode']` and returns default.
    server.handlers['open'] = (req, s) => s.push({
      'id': req['id'],
      'ok': true,
      'result': _attachment('claude', 's-old2', mode: 'default'),
    });
    server.handlers['mode'] = (req, s) => s.push({'id': req['id'], 'ok': true, 'result': <String, Object?>{}});
    server.handlers['submit'] = (req, s) => s.push({'id': req['id'], 'ok': true, 'result': {'accepted': true}});

    final client = server.client();
    addTearDown(client.close);

    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(host)),
        agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
        agentTranscriptCacheProvider.overrideWithValue(cache),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(
            HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: 'pc-asleep-old'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final chatSub = container.listen(agentChatProvider, (_, _) {});
    addTearDown(chatSub.close);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(container.read(agentChatProvider).asleep, isTrue);
    container.read(agentChatProvider.notifier).setPendingMode('plan');
    expect(await container.read(agentChatProvider.notifier).send('continue'), isTrue);

    expect(server.requests.where((r) => r['op'] == 'mode').map((r) => r['mode']), ['plan']);
    expect(container.read(agentChatProvider).mode, 'plan');
  });

  testWidgets('pickAgentMode sets pendingMode on asleep chat without touching global defaults', (tester) async {
    const host = HostRef.ssh('pc-pick');
    SharedPreferences.setMockInitialValues({
      'agent_defaults.ssh.pc-pick.claude': jsonEncode({'mode': 'default'}),
    });
    final asleepChat = _StaticAsleepChat();
    late WidgetRef capturedRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(host)),
          agentChatProvider.overrideWith(() => asleepChat),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              capturedRef = ref;
              ref.watch(agentChatProvider);
              ref.watch(agentChatDefaultsProvider('claude'));
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(await pickAgentMode(capturedRef, 'bypassPermissions'), isNull);
    expect(asleepChat.pickedPending, 'bypassPermissions');
    expect(capturedRef.read(agentChatControlsProvider).view.mode, 'bypassPermissions');
    expect(capturedRef.read(agentChatDefaultsProvider('claude')).mode, 'default');
  });

  test('create passes default mode, setMode surfaces errors, and allowForSession switches to bypass with fallback', () async {
    const host = HostRef.ssh('pc-live');
    final tempDir = await Directory.systemTemp.createTemp('agent_perm_live_');
    addTearDown(() => tempDir.delete(recursive: true));

    SharedPreferences.setMockInitialValues({
      'agent_defaults.ssh.pc-live.claude': jsonEncode({'mode': 'acceptEdits'}),
    });

    final server = _FakeAgentServer();
    server.handlers['open'] = (req, s) => s.push({
      'id': req['id'],
      'ok': true,
      'result': _attachment('claude', 's1', mode: (req['mode'] as String?) ?? 'default'),
    });
    server.handlers['submit'] = (req, s) => s.push({'id': req['id'], 'ok': true, 'result': {'accepted': true}});

    var failNextMode = false;
    var settleOnBypass = true;
    server.handlers['mode'] = (req, s) {
      if (failNextMode) {
        s.push({'id': req['id'], 'ok': false, 'error': {'code': 'failed', 'message': 'root check refused'}});
        return;
      }
      final mode = req['mode']! as String;
      if (mode == 'bypassPermissions' && settleOnBypass) {
        s.push({
          'op': 'events',
          'key': 'claude/s1',
          'events': [
            {'type': 'permission.settled', 'requestId': 'p-new', 'outcome': 'allowed-once'},
          ],
        });
      }
      s.push({
        'id': req['id'],
        'ok': true,
        'result': settleOnBypass
            ? {'mode': mode, if (mode == 'bypassPermissions') 'synthetic': true}
            : <String, Object?>{},
      });
    };

    final client = server.client();
    addTearDown(client.close);

    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(host)),
        agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
        agentTranscriptCacheProvider.overrideWithValue(AgentTranscriptCache(root: () async => tempDir)),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: 'pc-live')),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(agentChatProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    // New chat passes saved default mode in `open`.
    expect(await container.read(agentChatProvider.notifier).send('hi'), isTrue);
    final openReq = server.requests.singleWhere((r) => r['op'] == 'open');
    expect((openReq['target'] as Map)['kind'], 'create');
    expect(openReq['mode'], 'acceptEdits');
    expect(container.read(agentChatProvider).mode, 'acceptEdits');

    // setMode failure surfaces user-facing error string and sets state.error without mutating mode.
    failNextMode = true;
    final err = await container.read(agentChatProvider.notifier).setMode('plan');
    expect(err, 'root check refused');
    expect(container.read(agentChatProvider).error, 'root check refused');
    expect(container.read(agentChatProvider).mode, 'acceptEdits');
    failNextMode = false;

    // Push a parked permission request, then call allowForSession on an updated Host (auto-settles).
    server.lastSocket!.push({
      'op': 'events',
      'key': 'claude/s1',
      'events': [
        {
          'type': 'permission.request',
          'request': {
            'requestId': 'p-new',
            'toolName': 'Bash',
            'options': [
              {'id': 'o1', 'kind': 'allow-once', 'label': 'Allow once'},
              {'id': 'o2', 'kind': 'reject', 'label': 'Reject'},
            ],
          },
        },
      ],
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final reqNew = container.read(agentChatProvider).approvals.single;
    expect(await container.read(agentChatProvider.notifier).allowForSession(reqNew), isNull);
    expect(
      (container.read(agentChatProvider).mode, container.read(agentChatProvider).syntheticBypass),
      ('bypassPermissions', true),
    );
    expect(server.requests.where((r) => r['op'] == 'permission'), isEmpty);

    // Older Host: setMode returns `{}` without settling -> allowForSession falls back to allow-once.
    settleOnBypass = false;
    server.lastSocket!.push({
      'op': 'events',
      'key': 'claude/s1',
      'events': [
        {
          'type': 'permission.request',
          'request': {
            'requestId': 'p-old',
            'toolName': 'Bash',
            'options': [
              {'id': 'o-once', 'kind': 'allow-once', 'label': 'Allow once'},
            ],
          },
        },
      ],
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final reqOld = container.read(agentChatProvider).approvals.single;
    expect(await container.read(agentChatProvider.notifier).allowForSession(reqOld), isNull);
    final permReqs = server.requests.where((r) => r['op'] == 'permission').toList();
    expect(permReqs, hasLength(1));
    expect((permReqs.single['requestId'], (permReqs.single['decision'] as Map)['kind']), ('p-old', 'allow-once'));
  });
}
