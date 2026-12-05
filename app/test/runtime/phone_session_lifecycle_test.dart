import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/dsh_client/test/support/companion_signal_host.dart';
import 'package:dsh_app/runtime/phone_session_lifecycle.dart';

void main() {
  test('reports current local turn starts and authoritative removals, including text-only turns', () async {
    final host = await CompanionSignalTestHost.start();
    addTearDown(host.close);
    final client = await host.connect();
    final signals = <(int, String, bool)>[];
    final close = observePhoneSessionLifecycle(client.mux, () async => 7, (launch, session, removed) async {
      signals.add((launch, session, removed));
    });
    addTearDown(close);
    await host.proof(client, session: 'chat', running: true);
    await host.proof(client, session: 'chat', running: true);
    await host.proof(client, session: 'chat');
    await host.proof(client, session: 'chat', running: true);
    final receipt = client.mux.hostEventReceipts.firstWhere((r) => r.event is SessionRemovedEvent);
    host.event({
      'type': 'emit',
      'event': 'api-session/removed',
      'args': ['chat'],
    });
    await receipt;
    await Future<void>.delayed(Duration.zero);
    expect(signals, [(7, 'chat', false), (7, 'chat', false), (7, 'chat', true)]);
  });

  for (final dropMux in [false, true]) {
    test('drops an earlier removal while the native generation is pending (dropMux=$dropMux)', () async {
      final host = await CompanionSignalTestHost.start();
      addTearDown(host.close);
      final client = await host.connect();
      final launch = Completer<int?>();
      final signals = <String>[];
      final close = observePhoneSessionLifecycle(client.mux, () => launch.future, (_, session, _) async {
        signals.add(session);
      });
      final receipt = client.mux.hostEventReceipts.firstWhere((r) => r.event is SessionRemovedEvent);
      host.event({
        'type': 'emit',
        'event': 'api-session/removed',
        'args': ['old'],
      });
      await receipt;
      if (dropMux) {
        await client.mux.close();
      } else {
        close();
      }
      launch.complete(19);
      await Future<void>.delayed(Duration.zero);
      expect(signals, isEmpty);
      if (dropMux) close();
    });
  }
}
