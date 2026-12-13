import 'dart:async';

import 'package:dsh_app/state/auto_resume_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/ui/shell/auto_resume_banner.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import '../plugins/support/fake_plugin_host.dart';

SessionAutoResumeView _view({
  int limit = 8,
  List<(String, String)> items = const [],
  List<SessionAutoResumeEarlierRun> earlier = const [],
}) => SessionAutoResumeView(
  previousRun: 'run-2',
  selectionLimit: limit,
  items: [for (final (id, status) in items) SessionAutoResumeItem(sessionId: id, status: status)],
  earlierRuns: earlier,
);

void main() {
  late FakePluginCarrier carrier;
  late DshClient client;
  late StreamController<SessionAutoResumeView?> views;

  setUp(() {
    carrier = FakePluginCarrier()..handlers['sessionAutoResume/decide'] = (_) => null;
    client = DshClient.withCarrier(carrier);
    views = StreamController<SessionAutoResumeView?>.broadcast();
  });
  tearDown(() async {
    await views.close();
    await client.close();
  });

  Future<void> pump(WidgetTester tester, SessionAutoResumeView view) async {
    await tester.pumpWidget(
      testApp(
        Scaffold(body: AutoResumeBanner(onOpen: (_) {})),
        overrides: [
          activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeHost(client))),
          sessionAutoResumeProvider.overrideWith((ref) => views.stream),
        ],
      ),
    );
    views.add(view);
    await pumpFrames(tester);
  }

  List<Map<String, Object?>> decisions() => [
    for (final args in carrier.argsOf('sessionAutoResume/decide')) args['decision']! as Map<String, Object?>,
  ];

  testWidgets('says nothing when the restart left nothing', (tester) async {
    await pump(tester, _view());
    expect(find.text('全部接着做'), findsNothing);
    expect(find.text('知道了'), findsNothing);
  });

  testWidgets('picks the waiting sessions up at once, within the Host limit', (tester) async {
    await pump(
      tester,
      _view(
        limit: 2,
        items: [('a', autoResumeAwaiting), ('b', autoResumeAwaiting), ('c', autoResumeAwaiting), ('d', 'resumed')],
      ),
    );
    expect(find.text('主机重启过，3 个会话停在了半路'), findsOneWidget);
    await tester.tap(find.text('全部接着做'));
    await pumpFrames(tester);
    expect(decisions(), [
      {
        'resume': ['a', 'b'],
        'dismiss': <String>[],
      },
    ]);
  });

  testWidgets('clears what settled and acknowledges the earlier runs', (tester) async {
    await pump(
      tester,
      _view(
        items: [('a', 'resumed'), ('b', 'failed')],
        earlier: [
          SessionAutoResumeEarlierRun(
            runId: 'run-1',
            startedAt: DateTime(2026),
            items: const [SessionAutoResumeItem(sessionId: 'z', status: 'resumed')],
          ),
        ],
      ),
    );
    expect(find.text('重启后的恢复完成了'), findsOneWidget);
    expect(find.text('2 个接着做了，1 个没能恢复'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await pumpFrames(tester);
    expect(decisions(), [
      {
        'resume': <String>[],
        'dismiss': ['a', 'b'],
        'acknowledge': ['run-1'],
      },
    ]);
  });

  testWidgets('a decision that does not go through is said once and not sent again', (tester) async {
    carrier.handlers['sessionAutoResume/decide'] = (_) => throw const DshRemoteException('session/busy', 'busy');
    await pump(tester, _view(items: [('a', autoResumeAwaiting)]));
    await tester.tap(find.text('全部接着做'));
    await pumpFrames(tester);
    expect(find.text('没发出去，请再试一次'), findsOneWidget);
    expect(decisions(), hasLength(1));
    await tester.pump(const Duration(seconds: 5));
  });

  test('follows the connection\'s link rather than dialing one', () async {
    final container = ProviderContainer(
      overrides: [activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeHost(client)))],
    );
    addTearDown(container.dispose);
    container.listen(sessionAutoResumeProvider, (_, _) {});
    await pumpEventQueue();
    expect(carrier.link, isNull);
    await client.mux.ready();
    await pumpEventQueue();
    expect(carrier.link, isNotNull);
  });
}
