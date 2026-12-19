// Issue #4053 regression tests:
// - settleAgentEvents compacts Claude assistant.delta on canonical assistant.message without assistant.attempt.end
// - AgentChatController keeps running + cancel target across mid-turn trimmed attach, feed reset, stale idle + live deltas,
//   and cached disposed -> wake/turn.start, while reliably settling back to idle on turn.end or explicit idle
// - AgentChatScreen + Composer show 「运行中」 and the Stop button whenever a turn streams, and tapping Stop cancels with target.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_transcript_cache.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/engine_settings_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/chat/agent_chat_screen.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_client/src/hive/node.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _FeedSocket extends StreamView<dynamic> implements WebSocket {
  _FeedSocket(_FakeFeedHost server) : this._(server, StreamController<dynamic>());
  _FeedSocket._(this.server, this.incoming) : super(incoming.stream);

  final _FakeFeedHost server;
  final StreamController<dynamic> incoming;
  HiveLink? link;

  void send(Object? message) {
    if (!incoming.isClosed) incoming.add(jsonEncode(message));
  }

  @override
  void add(dynamic data) {
    final decoded = jsonDecode(data as String);
    if (decoded is List<Object?>) {
      link?.receive(decoded);
      return;
    }
    final req = decoded as Map<String, Object?>;
    server.requests.add(req);
    final op = req['op'];
    void ok(Object? result) => send({'id': req['id'], 'ok': true, 'result': result});
    switch (op) {
      case 'link' when server.supportsLinks:
        ok({'v': 1, 'node': server.node.id});
        link = server.node.link(req['node']! as String, send);
      case 'link':
        send({
          'id': req['id'],
          'ok': false,
          'error': {'code': 'unknown-op', 'message': 'no links'},
        });
      case 'attach':
        final handler = server.onAttach;
        if (handler != null) {
          handler(req, this);
        } else {
          ok(server.attachView(feed: req['feed'] == true));
        }
      case 'open':
        ok(server.attachView(feed: req['feed'] == true));
      case 'cancel':
        server.cancelTargets.add(req['target']);
        ok({'outcome': 'confirmed', 'target': req['target'], 'stillQueued': <Object?>[]});
      case 'submit':
        ok({'accepted': true});
      default:
        ok(<String, Object?>{});
    }
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    link?.down();
    if (!incoming.isClosed) unawaited(incoming.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFeedHost {
  _FakeFeedHost({this.sessionId = 's1', this.supportsLinks = true, this.instanceId = 'inst-1'});

  final String sessionId;
  final bool supportsLinks;
  final String instanceId;
  final node = HiveNode('host-node');
  final requests = <Map<String, Object?>>[];
  final cancelTargets = <Object?>[];
  final legacyEvents = <Map<String, Object?>>[];
  void Function(Map<String, Object?> req, _FeedSocket socket)? onAttach;
  Map<String, Object?>? activeTurn;
  String status = 'idle';
  _FeedSocket? lastSocket;

  String get key => 'claude/$sessionId';

  Map<String, Object?> attachView({required bool feed}) => {
    'key': key,
    'backendId': 'claude',
    'sessionId': sessionId,
    'cwd': '/work',
    'status': status,
    'instanceId': instanceId,
    'activeTurn': activeTurn,
    'capabilities': {'permissions': true, 'queues': true},
    if (feed) 'feed': '${node.id}/s/$key' else 'events': List.of(legacyEvents),
  };

  void appendEvent(Map<String, Object?> event, [Map<String, Object?>? notes]) {
    legacyEvents.add(event);
    node.feed('s/$key').append(event, notes);
  }

  void appendHostState({Map<String, Object?>? turn}) {
    activeTurn = turn;
    node.feed('s/$key').append(
      {'type': 'host.state', 'instanceId': instanceId, 'activeTurn': turn, 'cost': null},
      {'k': 'host.state', 'x': 'host.state'},
    );
  }

  DshClient client() => DshClient(_FakeConn(this));
}

class _FakeConn extends DshConnection {
  _FakeConn(this.server) : super(Uri.parse('http://127.0.0.1:9'));
  final _FakeFeedHost server;

  @override
  Future<WebSocket> connectWebSocket(String path, {Duration? timeout}) async =>
      server.lastSocket = _FeedSocket(server);
}

class _FixedHost extends ActiveHostController {
  _FixedHost(this._host);
  final HostRef _host;
  @override
  HostRef build() => _host;
}

class _FixedChoice extends AgentBackendChoiceController {
  _FixedChoice(this._backend);
  final String _backend;
  @override
  String? build() => _backend;
}

class _NoEngineSettings extends EngineSettingsController {
  @override
  Future<EngineSettings?> build() async => null;
}

AgentTranscriptCache _memoryCache() => AgentTranscriptCache(root: () => Future.error('memory-only'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('settleAgentEvents drops Claude assistant.delta after canonical assistant.message', () {
    final settled = settleAgentEvents([
      {'type': 'turn.start', 'turn': 1, 'time': 1},
      {'type': 'assistant.attempt.start', 'attemptId': 'a1', 'turn': 1, 'step': 1},
      {
        'type': 'assistant.delta',
        'attemptId': 'a1',
        'delta': {'kind': 'reasoning', 'text': 'step 1'},
      },
      {
        'type': 'assistant.message',
        'attemptId': 'a1',
        'seq': 1,
        'canonical': true,
        'blocks': [
          {'type': 'reasoning', 'text': 'step 1'},
        ],
      },
      // Non-canonical subagent message must not drop an active main attempt's deltas.
      {'type': 'assistant.attempt.start', 'attemptId': 'a2', 'turn': 1, 'step': 2},
      {
        'type': 'assistant.delta',
        'attemptId': 'a2',
        'delta': {'kind': 'reasoning', 'text': 'live'},
      },
      {
        'type': 'assistant.message',
        'attemptId': 'a2',
        'parentCallId': 'sub-1',
        'canonical': false,
        'blocks': <Object?>[],
      },
    ]);

    expect(
      settled.where((e) => e['type'] == 'assistant.delta').map((e) => e['attemptId']).toList(),
      ['a2'],
    );
  });

  test('mid-turn trimmed attach and feed reset stay running, cancel with target, and settle on turn.end', () async {
    const hostRef = HostRef.ssh('pc-trim');
    SharedPreferences.setMockInitialValues({});

    final host = _FakeFeedHost(sessionId: 's-trim', instanceId: 'inst-trim')..status = 'running';
    // Feed was trimmed past turn.start: only settled between-step events and host.state remain.
    host.appendEvent({
      'type': 'assistant.message',
      'seq': 10,
      'attemptId': 'a1',
      'canonical': true,
      'blocks': [
        {'type': 'text', 'text': 'checking files'},
      ],
    });
    host.appendEvent({'type': 'tool.result', 'seq': 11, 'callId': 'c1', 'text': 'ok', 'isError': false});
    host.appendHostState(turn: {'turn': 1, 'turnToken': 42});

    final client = host.client();
    addTearDown(client.close);
    final cache = _memoryCache();
    addTearDown(cache.flush);
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(hostRef)),
        agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
        agentTranscriptCacheProvider.overrideWithValue(cache),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: 'pc-trim')),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(agentChatProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    await container.read(agentChatProvider.notifier).resume(
      const AgentSessionSummary(id: 's-trim', cwd: '/work', title: 'Trimmed'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));

    expect(container.read(agentChatProvider).running, isTrue);

    // Simulate a live feed reset (trim past floor) mid-turn: still running and cancel target intact.
    host.node.feed('s/${host.key}').restart('epoch-2', 50);
    host.appendEvent({'type': 'tool.result', 'seq': 51, 'callId': 'c2', 'text': 'edited', 'isError': false});
    host.appendHostState(turn: {'turn': 1, 'turnToken': 42});
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(container.read(agentChatProvider).running, isTrue);

    await container.read(agentChatProvider.notifier).stop();
    expect(host.cancelTargets, [
      {'instanceId': 'inst-trim', 'turnToken': 42},
    ]);

    // Turn ends cleanly -> converges back to idle and clears stopping.
    host.status = 'idle';
    host.appendEvent({
      'type': 'turn.end',
      'turn': 1,
      'time': 99,
      'reason': {'kind': 'interrupted'},
    });
    host.appendHostState(turn: null);
    await Future<void>.delayed(const Duration(milliseconds: 40));

    final settled = container.read(agentChatProvider);
    expect((settled.running, settled.stopping), (false, false));
  });

  test('out-of-order idle followed by live reasoning delta immediately flips running back to true', () async {
    const hostRef = HostRef.ssh('pc-ooo');
    SharedPreferences.setMockInitialValues({});

    final host = _FakeFeedHost(sessionId: 's-ooo', supportsLinks: false, instanceId: 'inst-ooo')
      ..status = 'running'
      ..activeTurn = {'turn': 1, 'turnToken': 7}
      ..legacyEvents.addAll([
        {'type': 'turn.start', 'turn': 1, 'origin': 'user', 'time': 1},
        {'type': 'session.status', 'status': 'idle'},
      ]);

    final client = host.client();
    addTearDown(client.close);
    final cache = _memoryCache();
    addTearDown(cache.flush);
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(hostRef)),
        agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
        agentTranscriptCacheProvider.overrideWithValue(cache),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: 'pc-ooo')),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(agentChatProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    await container.read(agentChatProvider.notifier).resume(
      const AgentSessionSummary(id: 's-ooo', cwd: '/work', title: 'Out of order'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    // Explicit trailing session.status: idle stays idle (no false running on e.g. systemError).
    expect(container.read(agentChatProvider).running, isFalse);

    // Live reasoning delta arrives -> immediately transitions to running (no coalesce delay).
    host.lastSocket!.send({
      'op': 'events',
      'key': host.key,
      'instanceId': 'inst-ooo',
      'activeTurn': {'turn': 1, 'turnToken': 7},
      'cost': null,
      'events': [
        {
          'type': 'assistant.delta',
          'attemptId': 'a-live',
          'index': 0,
          'time': 5,
          'delta': {'kind': 'reasoning', 'text': 'thinking'},
        },
      ],
    });
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(container.read(agentChatProvider).running, isTrue);

    await container.read(agentChatProvider.notifier).stop();
    expect(host.cancelTargets, [
      {'instanceId': 'inst-ooo', 'turnToken': 7},
    ]);
  });

  test('cached disposed transcript rests idle while asleep and enters running on wake turn.start', () async {
    const hostRef = HostRef.ssh('pc-disp');
    SharedPreferences.setMockInitialValues({
      'agent_session.ssh.pc-disp.claude': jsonEncode({'sessionId': 's-disp', 'cwd': '/work', 'title': 'Disposed'}),
    });

    final cache = _memoryCache();
    addTearDown(cache.flush);
    cache.write('ssh.pc-disp', 'claude/s-disp', [
      {'type': 'session.ready', 'sessionId': 's-disp', 'cwd': '/work'},
      {'type': 'session.status', 'status': 'disposed'},
    ]);

    final host = _FakeFeedHost(sessionId: 's-disp', supportsLinks: false, instanceId: 'inst-disp')
      ..onAttach = (req, s) {
        s.send({
          'id': req['id'],
          'ok': false,
          'error': {'code': 'not-live', 'message': 'closed'},
        });
      }
      ..legacyEvents.addAll([
        {'type': 'session.ready', 'sessionId': 's-disp', 'cwd': '/work'},
      ]);

    final client = host.client();
    addTearDown(client.close);
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(hostRef)),
        agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
        agentTranscriptCacheProvider.overrideWithValue(cache),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: 'pc-disp')),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(agentChatProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final asleepView = container.read(agentChatProvider);
    expect((asleepView.asleep, asleepView.transcript.status, asleepView.running), (true, 'idle', false));

    expect(await container.read(agentChatProvider.notifier).send('continue'), isTrue);
    host.lastSocket!.send({
      'op': 'events',
      'key': host.key,
      'instanceId': 'inst-disp',
      'activeTurn': {'turn': 1, 'turnToken': 3},
      'cost': null,
      'events': [
        {'type': 'turn.start', 'turn': 1, 'origin': 'user', 'time': 10},
      ],
    });
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(container.read(agentChatProvider).running, isTrue);
  });

  testWidgets('AgentChatScreen shows 运行中 and Stop button during streaming after trimmed attach and cancels on tap', (
    tester,
  ) async {
    usePhoneView(tester);
    const hostRef = HostRef.ssh('pc-ui');
    SharedPreferences.setMockInitialValues({
      'agent_session.ssh.pc-ui.claude': jsonEncode({'sessionId': 's-ui', 'cwd': '/work', 'title': 'Claude UI'}),
    });

    final host = _FakeFeedHost(sessionId: 's-ui', instanceId: 'inst-ui')..status = 'running';
    // Trimmed mid-turn feed (no turn.start), actively streaming reasoning + tool call.
    host.appendEvent({'type': 'assistant.attempt.start', 'attemptId': 'a1', 'turn': 1, 'step': 2, 'time': 2});
    host.appendEvent({
      'type': 'assistant.delta',
      'attemptId': 'a1',
      'index': 0,
      'time': 3,
      'delta': {'kind': 'reasoning', 'text': 'analyzing files'},
    });
    host.appendHostState(turn: {'turn': 1, 'turnToken': 19});

    final client = host.client();
    final cache = _memoryCache();

    await tester.pumpWidget(
      testApp(
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(hostRef)),
          agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
          agentTranscriptCacheProvider.overrideWithValue(cache),
          localConnectionProvider.overrideWith(NoLocalEngine.new),
          sessionsProvider.overrideWith(() => FakeSessions()),
          engineSettingsProvider.overrideWith(_NoEngineSettings.new),
          agentBackendsProvider.overrideWith((ref) async => null),
          settingsProvider.overrideWith(() => TestSettings()),
          activeConnectionProvider.overrideWithValue(
            AsyncData<HostConnection?>(HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: 'pc-ui')),
          ),
        ],
        const AgentChatScreen(),
      ),
    );
    await pumpFrames(tester);
    await tester.pump(const Duration(milliseconds: 100));
    await pumpFrames(tester);

    expect(find.text('运行中'), findsOneWidget);
    expect(find.byIcon(AppIcons.stopGenerating), findsOneWidget);

    await tester.tap(find.byIcon(AppIcons.stopGenerating));
    await pumpFrames(tester);
    expect(host.cancelTargets, [
      {'instanceId': 'inst-ui', 'turnToken': 19},
    ]);

    host.status = 'idle';
    host.appendEvent({
      'type': 'turn.end',
      'turn': 1,
      'time': 20,
      'reason': {'kind': 'interrupted'},
    });
    host.appendHostState(turn: null);
    await pumpFrames(tester);
    await tester.pump(const Duration(milliseconds: 100));
    await pumpFrames(tester);

    expect(find.text('运行中'), findsNothing);
    expect(find.byIcon(AppIcons.stopGenerating), findsNothing);
    expect(find.byIcon(AppIcons.send), findsOneWidget);

    // Unmount and drain timers inside FakeAsync so teardown never waits across zones.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    await cache.flush();
    await client.close();
  });
}
