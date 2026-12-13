import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fake_dsh.dart';

SessionSnapshotEvent snapshot(Map<String, Object?> values, int seq) => SessionSnapshotEvent(
  sessionId: 'S',
  header: SessionHeader.fromJson({'id': 'S', 'version': 4, 'createdAt': 1000}),
  cursor: seq,
  events: const [],
  hasMore: false,
  projections: SessionProjections(seq, values),
  assistantRevision: 0,
);

void main() {
  test('continuation is a non-negative sequence; missing old-Host values are null', () {
    expect(const SessionProjections(0, {'conversationContinuation': 0}).conversationContinuation, 0);
    expect(const SessionProjections(9, {'conversationContinuation': 8}).conversationContinuation, 8);
    for (final value in [null, -1, 1.5, '8', {'ending': 8}]) {
      expect(SessionProjections(9, {'conversationContinuation': value}).conversationContinuation, isNull);
    }
    expect(const SessionProjections(9, {}).conversationContinuation, isNull);
  });

  test('a follow baseline with an absent key or explicit null clears continuation', () {
    final transcript = ChatTranscript();
    transcript.apply(snapshot({'conversationContinuation': 7}, 7));
    expect(transcript.conversationContinuation, 7);
    transcript.apply(snapshot({}, 8));
    expect(transcript.conversationContinuation, isNull);
    transcript.apply(snapshot({'conversationContinuation': 9}, 9));
    transcript.apply(snapshot({'conversationContinuation': null}, 10));
    expect(transcript.conversationContinuation, isNull);
  });

  test('continue sends one empty queue prompt through the authenticated RPC envelope', () async {
    final host = await FakeDsh.start();
    addTearDown(host.close);
    host.handlers['session/prompt'] = (_) => {'ok': true, 'value': {'accepted': true}};
    final client = await DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token);
    addTearDown(client.close);
    await client.continueConversation('S');
    final envelope = host.rpcCalls.single;
    final request = ((envelope['payload'] as Map)['args'] as Map)['request'] as Map;
    expect(envelope['method'], 'session/prompt');
    expect(envelope['rpcId'], isA<String>());
    expect(request, {
      'requestId': isA<String>().having((value) => value.isNotEmpty, 'non-empty', isTrue),
      'sessionId': 'S',
      'mode': 'queue',
      'content': [],
    });
  });

  for (final code in ['gateway/bad-request', 'session/agent-busy', 'gateway/forbidden']) {
    test('continuation preserves $code without endpoint fallback or retry', () async {
      final host = await FakeDsh.start();
      addTearDown(host.close);
      host.handlers['session/prompt'] = (_) => {
        'ok': false,
        'error': {'code': code, 'message': 'controlled refusal', 'details': {'reason': 'test'}},
      };
      final client = await DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token);
      addTearDown(client.close);
      await expectLater(client.continueConversation('S'),
        throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', code)));
      expect(host.rpcCalls.map((call) => call['method']), ['session/prompt']);
    });
  }

  test('a child route cannot silently turn retry into an ordinary subagent prompt', () async {
    final host = await FakeDsh.start();
    addTearDown(host.close);
    host.handlers['session/prompt'] = (_) => {
      'ok': false,
      'error': {'code': 'session/agent-busy', 'message': 'subagent owned', 'details': {}},
    };
    final client = await DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token);
    addTearDown(client.close);
    client.routeSubagent(const SubagentAddress(
      parentSessionId: 'parent', childSessionId: 'child', mode: SubagentMode.continuable));
    await expectLater(client.continueConversation('child'),
      throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', 'session/agent-busy')));
    expect(host.rpcCalls.map((call) => call['method']), ['session/prompt']);
    final request = ((host.rpcCalls.single['payload'] as Map)['args'] as Map)['request'] as Map;
    expect(request['sessionId'], 'child');
    expect(request['content'], isEmpty);
  });
}
