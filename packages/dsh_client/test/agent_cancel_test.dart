// AgentChannel.cancel reads the Host's cancellation receipt; no agent process.
// dart test test/agent_cancel_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

class _Socket extends StreamView<dynamic> implements WebSocket {
  _Socket() : this._(StreamController<dynamic>(sync: true));
  _Socket._(this.incoming) : super(incoming.stream);

  final StreamController<dynamic> incoming;
  final sent = <Map<String, Object?>>[];
  Object? receipt;

  @override
  void add(dynamic data) {
    final request = jsonDecode(data as String) as Map<String, Object?>;
    sent.add(request);
    incoming.add(jsonEncode({'id': request['id'], 'ok': true, 'result': receipt}));
  }

  @override
  Future<void> close([int? code, String? reason]) => incoming.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const turn = (instanceId: 'instance-a', turnToken: 7);

  Future<void> cancelWith(_Socket socket, Map<String, Object?> receipt) {
    socket.receipt = {'cancelId': 'c1', 'target': {'instanceId': 'instance-a', 'turnToken': 7}, ...receipt};
    final channel = AgentChannel(() async => socket);
    addTearDown(channel.dispose);
    return channel.cancel('codex/s1', turn: turn);
  }

  for (final outcome in ['confirmed', 'skipped']) {
    test('a $outcome receipt completes and the request names the observed turn', () async {
      final socket = _Socket();
      await cancelWith(socket, {'outcome': outcome});
      expect(socket.sent.single, containsPair('target', {'instanceId': 'instance-a', 'turnToken': 7}));
    });
  }

  test('an unknown receipt throws with the Host message', () async {
    await expectLater(
      cancelWith(_Socket(), {
        'outcome': 'unknown',
        'error': {'code': 'cancel-result-unknown', 'message': 'no receipt'},
      }),
      throwsA(
        isA<DshRemoteException>()
            .having((e) => e.code, 'code', 'agent-backends/cancel-result-unknown')
            .having((e) => e.message, 'message', 'no receipt'),
      ),
    );
  });

  test('a failed receipt throws', () async {
    await expectLater(
      cancelWith(_Socket(), {'outcome': 'failed', 'stillQueued': <String>[]}),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'agent-backends/cancel-failed')),
    );
  });
}
