import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/cot_translation_state.dart';
import 'package:dsh_app/state/goal_dock_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/plugins/connectors_page.dart';
import 'package:dsh_app/ui/shell/auto_resume_banner.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/dock/support/goal_fakes.dart';
import '../chat/support/harness.dart';
import '../plugins/support/fake_plugin_host.dart';

class _Relay extends FakePluginCarrier {
  final streams = _Streams();

  @override
  String get kind => 'remote-relay';

  @override
  bool allowsEndpoint(String endpoint) => endpoint != 'connectorAccounts/watch';

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async => streams;
}

class _Streams extends FakeMuxLink {
  late DshMuxFrameHandler _frame;
  final ids = <String, String>{};

  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) {
    _frame = onFrame;
    super.start(onFrame: onFrame, onLost: onLost);
  }

  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) {
    ids[endpoint] = streamId;
    super.open(streamId, endpoint, payload);
  }

  void send(String endpoint, Object value) => _frame({'type': 'item', 'streamId': ids[endpoint]!, 'value': value});
  void finish(String endpoint) => _frame({'type': 'end', 'streamId': ids[endpoint]!});
}

void main() {
  setUpAll(loadTestFonts);
  late _Relay relay;
  late DshClient client;
  setUp(() {
    relay = _Relay();
    client = DshClient.withCarrier(relay);
  });
  tearDown(() => client.close());

  HostConnection host() => fakeHost(client, kind: HostKind.relay);

  Future<void> show(WidgetTester tester, Widget child) async {
    usePhoneView(tester);
    await tester.pumpWidget(
      testApp(Scaffold(body: child), overrides: [activeConnectionProvider.overrideWithValue(AsyncData(host()))]),
    );
    await pumpFrames(tester);
  }

  test('goal dock reads the activation for the revision shown in chat', () async {
    relay.handlers['goals/get'] = (_) => {
      'id': 'goal-1',
      'revision': 1,
      'phase': 'active',
      'objective': 'Review',
      'activation': 'disarmed',
    };
    final container = ProviderContainer(
      overrides: [
        activeConnectionProvider.overrideWithValue(AsyncData(host())),
        chatProvider.overrideWith2((id) => FakeChatController(id, ChatState(loading: false, goal: goalOf()))),
      ],
    );
    addTearDown(container.dispose);
    final goal = container.listen(goalDockProvider('s1'), (_, _) {});
    await pumpEventQueue();
    expect(relay.argsOf('goals/get').single, {'agentId': 's1'});
    expect(goal.read()?.canResume, isTrue);
  });

  testWidgets('connectors entry needs only the MCP stream; restart and probe use the listed name', (tester) async {
    await client.mux.ready();
    relay.handlers['mcpManager/restart'] = (_) => null;
    relay.handlers['mcpManager/probe'] = (_) => {
      'ok': true,
      'durationMs': 10,
      'closeConfirmed': true,
      'toolNames': ['draft_tool'],
      'truncated': false,
    };
    await show(tester, const ConnectorsEntry());
    expect(relay.streams.ids, isNot(contains('mcpManager/watch')));
    await tester.tap(find.text('连接器与 MCP'));
    await pumpFrames(tester);
    relay.streams.send('mcpManager/watch', [
      {
        'name': 'writer',
        'configured': true,
        'status': {'state': 'connected'},
      },
    ]);
    // Deliver the end of this finite snapshot in the widget test zone, not
    // a mux-closed error from the outer tearDown after the app is disposed.
    relay.streams.finish('mcpManager/watch');
    await pumpFrames(tester);
    expect(find.text('writer'), findsOneWidget);
    for (final label in ['重启', '测试连接']) {
      await tester.tap(find.byTooltip('更多操作'));
      await pumpFrames(tester);
      await tester.tap(find.text(label));
      await pumpFrames(tester);
    }
    expect(relay.argsOf('mcpManager/restart').single, {'name': 'writer'});
    expect(relay.argsOf('mcpManager/probe').single, {'name': 'writer'});
    expect(find.text('draft_tool'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('recovery banner sends one decision for an existing Remote connection', (tester) async {
    await client.mux.ready();
    relay.handlers['sessionAutoResume/decide'] = (_) => null;
    await show(tester, AutoResumeBanner(onOpen: (_) {}));
    relay.streams.send('sessionAutoResume/watch', {
      'previousRun': 'unsettled',
      'selectionLimit': 3,
      'items': [
        {'sessionId': 's1', 'status': 'awaiting-decision'},
      ],
      'earlierRuns': [],
    });
    await pumpFrames(tester);
    await tester.tap(find.text('全部接着做'));
    await pumpFrames(tester);
    expect(relay.argsOf('sessionAutoResume/decide').single, {
      'decision': {
        'resume': ['s1'],
        'dismiss': [],
      },
    });
  });

  test('translation probe distinguishes a disabled bundle from a failed request', () async {
    final container = ProviderContainer(overrides: [activeConnectionProvider.overrideWithValue(AsyncData(host()))]);
    addTearDown(container.dispose);
    Future<CotTranslationLimits?> probe(Object failure) {
      relay.handlers['cotTranslation/limits'] = (_) => throw failure;
      return container.refresh(cotTranslationProvider.future);
    }

    expect(await probe(const DshRemoteException('gateway/lookup-not-found', 'disabled')), isNull);
    expect(
      await probe(const DshRemoteException('METHOD_NOT_ALLOWED', 'old plugin', {
        'remote': true,
        'endpoint': 'cotTranslation/limits',
      })),
      isNull,
    );
    for (final error in const [
      DshRemoteException('METHOD_NOT_ALLOWED', 'wrong endpoint', {'remote': true, 'endpoint': 'other/limits'}),
      DshRemoteException('PERMISSION_DENIED', 'permission'),
      DshTransportException('offline'),
    ]) {
      await expectLater(probe(error), throwsA(same(error)));
    }
  });
}
