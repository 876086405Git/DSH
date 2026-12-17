import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/ui/pair_card.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show testTheme;
import 'support.dart';

class _FakeAgentServer {
  _FakeAgentServer._(this._server);

  final HttpServer _server;
  WebSocket? socket;
  final connected = Completer<void>();

  static Future<_FakeAgentServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = _FakeAgentServer._(server);
    unawaited(fake._serve());
    return fake;
  }

  int get port => _server.port;

  Future<void> _serve() async {
    await for (final request in _server) {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final ws = await WebSocketTransformer.upgrade(request);
        socket = ws;
        ws.add(jsonEncode({'op': 'ready', 'v': 1}));
        ws.listen((raw) {
          final msg = jsonDecode(raw as String) as Map<String, Object?>;
          final id = msg['id'];
          final op = msg['op'];
          if (op == 'open' || op == 'attach') {
            ws.add(
              jsonEncode({
                'id': id,
                'ok': true,
                'result': {
                  'key': 'codex/s1',
                  'backendId': 'codex',
                  'sessionId': 's1',
                  'cwd': '/work',
                  'status': 'running',
                  'title': 'Bench',
                  'turn': {'instanceId': 'i1', 'turnToken': 1},
                  'capabilities': <String, Object?>{},
                  'events': [
                    {'type': 'turn.start', 'turn': 1, 'time': 1000},
                    {'type': 'assistant.attempt.start', 'attemptId': 'a1', 'time': 1001},
                  ],
                },
              }),
            );
          } else {
            ws.add(jsonEncode({'id': id, 'ok': true, 'result': <String, Object?>{}}));
          }
        });
        if (!connected.isCompleted) connected.complete();
      } else {
        request.response.statusCode = 404;
        await request.response.close();
      }
    }
  }

  void pushEvents(List<Map<String, Object?>> events) {
    socket!.add(
      jsonEncode({
        'op': 'events',
        'key': 'codex/s1',
        'events': events,
        'turn': {'instanceId': 'i1', 'turnToken': 1},
        'reset': false,
      }),
    );
  }

  Future<void> close() async {
    await socket?.close();
    await _server.close(force: true);
  }
}

void main() {
  test('ThisComputer implements value equality with GatewayState', () {
    final g1 = sampleGateway(pairing: samplePairing());
    final g2 = sampleGateway(pairing: samplePairing());
    expect(ThisComputer(phase: ThisComputerPhase.ready, gateway: g1), ThisComputer(phase: ThisComputerPhase.ready, gateway: g2));
    expect(
      ThisComputer(phase: ThisComputerPhase.ready, gateway: g1).hashCode,
      ThisComputer(phase: ThisComputerPhase.ready, gateway: g2).hashCode,
    );
    expect(
      ThisComputer(phase: ThisComputerPhase.ready, gateway: g1),
      isNot(ThisComputer(phase: ThisComputerPhase.starting, gateway: g2)),
    );
  });

  test('AgentChatController coalesces burst assistant.delta pushes and flushes immediately on turn end', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousHttpOverrides);
    SharedPreferences.setMockInitialValues({});
    final server = await _FakeAgentServer.start();
    final hostConn = DshConnection(Uri(scheme: 'http', host: '127.0.0.1', port: server.port));
    final client = DshClient(hostConn)..agentHost = () async => hostConn;

    final container = ProviderContainer(
      overrides: [
        defaultHostProvider.overrideWithValue(HostRef.thisComputer),
        activeAgentBackendProvider.overrideWithValue('codex'),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: client, isLocal: false, kind: HostKind.computer)),
        ),
      ],
    );
    addTearDown(() async {
      await server.close();
      container.dispose();
      await client.close();
    });

    var emissions = 0;
    container.listen(agentChatProvider, (_, _) => emissions++);

    // Attach to codex/s1 via resume().
    final notifier = container.read(agentChatProvider.notifier);
    await notifier.resume(
      const AgentSessionSummary(id: 's1', cwd: '/work', title: 'Bench'),
    );
    await server.connected.future;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final baselineEmissions = emissions;

    // Push 60 streaming delta frames in one burst.
    for (var i = 0; i < 60; i++) {
      server.pushEvents([
        {
          'type': 'assistant.delta',
          'attemptId': 'a1',
          'delta': {'kind': 'text', 'text': 'x'},
          'time': 1010 + i,
        },
      ]);
    }
    // Wait for all 60 frames to arrive over loopback WebSocket and flush.
    for (var i = 0; i < 100; i++) {
      final text = container.read(agentChatProvider).items.whereType<AssistantChatItem>().single.text;
      if (text.length == 60) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    final burstEmissions = emissions - baselineEmissions;
    expect(burstEmissions, lessThan(20), reason: '60 delta frames must coalesce instead of 60 rebuilds');
    final streamed = container.read(agentChatProvider).items.whereType<AssistantChatItem>().single;
    expect(streamed.text.length, 60);

    // Terminal events flush immediately without waiting for the coalesce window.
    final beforeEnd = emissions;
    server.pushEvents([
      {
        'type': 'assistant.message',
        'attemptId': 'a1',
        'seq': 1,
        'blocks': [
          {'type': 'text', 'text': 'final answer'},
        ],
        'time': 2000,
      },
      {'type': 'turn.end', 'turn': 1, 'time': 2001},
    ]);
    for (var i = 0; i < 50 && container.read(agentChatProvider).running; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(emissions, greaterThan(beforeEnd));
    final settled = container.read(agentChatProvider);
    expect(settled.running, isFalse);
    expect(settled.items.whereType<AssistantChatItem>().single.text, 'final answer');
  });

  testWidgets('PairCard pauses its 1s countdown timer while offstage via TickerMode', (tester) async {
    var now = desktopNow;
    pairClock = () => now;
    addTearDown(() => pairClock = DateTime.now);
    final enabled = ValueNotifier<bool>(false);
    addTearDown(enabled.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: desktopOverrides(),
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: enabled,
              builder: (_, on, _) => TickerMode(enabled: on, child: const PairCard()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('4:32'), findsOneWidget);

    // Advance virtual time while offstage: countdown must not tick or schedule rebuilds.
    now = now.add(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    expect(find.textContaining('4:32'), findsOneWidget);

    // Bring onstage: timer resumes and updates countdown on the next 1s tick.
    enabled.value = true;
    await tester.pump();
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('4:26'), findsOneWidget);
  });
}
