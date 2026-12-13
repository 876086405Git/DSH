import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

void main() {
  late _VoiceRpc host;
  late DshClient client;
  late List<DshTraceEntry> trace;
  setUp(() {
    host = _VoiceRpc();
    trace = [];
    client = DshClient.withCarrier(
      RemoteTunnelCarrier(
        hostId: 'voice',
        tracer: trace.add,
        open: (_) async => RemoteHostSession(rpc: host, capabilities: const ['harness.remote.transfer.v1']),
      ),
    );
    addTearDown(client.close);
  });

  test('short audio gets the Host inference deadline; a caller may shorten it', () async {
    expect((await client.transcribe(Uint8List(32))).text, 'hello');
    expect(host.calls.single, ('harness.remote.call', const Duration(minutes: 3)));
    expect(trace.map((entry) => entry.data), [
      {'endpoint': 'speech/transcribe'},
      {'endpoint': 'speech/transcribe'},
    ]);
    const limit = Duration(seconds: 10);
    await client.transcribe(Uint8List(32), timeout: limit);
    expect(host.calls.last.$2, lessThanOrEqualTo(limit));
  });

  test('transfer reserves upload time on top of inference time', () async {
    await client.transcribe(Uint8List(1600 * 1024));
    expect(host.calls.first.$1, 'harness.remote.transfer.open');
    final commit = host.calls.singleWhere((c) => c.$1 == 'harness.remote.transfer.commit');
    expect(commit.$2, greaterThan(const Duration(minutes: 3)));
    expect(commit.$2, lessThanOrEqualTo(const Duration(minutes: 4)));
  });

  test('explicit deadline bounds the whole audio transfer, not just commit', () async {
    const limit = Duration(seconds: 20);
    await client.transcribe(Uint8List(1600 * 1024), timeout: limit);
    final commit = host.calls.singleWhere((c) => c.$1 == 'harness.remote.transfer.commit');
    expect(commit.$2, lessThanOrEqualTo(host.calls.first.$2));
    expect(host.calls.first.$2, lessThanOrEqualTo(limit));
  });

  test('expired audio is not sent and the stream method cannot be called as unary', () async {
    await expectLater(
      client.transcribe(Uint8List(32), timeout: Duration.zero),
      throwsA(isA<DshTransportException>()),
    );
    await expectLater(
      client.rpc.call('speech/follow'),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'METHOD_NOT_ALLOWED')),
    );
    expect(host.calls, isEmpty);
  });
}

class _VoiceRpc implements RemoteRpcClient {
  final calls = <(String, Duration)>[];
  final _done = Completer<SecureChannelClosed>();

  @override
  Future<SecureChannelClosed> get done => _done.future;
  @override
  bool get isClosed => _done.isCompleted;

  @override
  Future<Object?> call(String method, Object? params, {Duration? timeout}) async {
    calls.add((method, timeout!));
    const response = {'ok': true, 'value': {'text': 'hello'}};
    if (method == 'harness.remote.call') return response;
    if (method == 'harness.remote.transfer.commit') return {'kind': 'inline', 'response': response};
    return null;
  }

  @override
  Future<void> close() async {
    if (!isClosed) _done.complete(const SecureChannelClosed('CLIENT_CLOSED', 'closed', retryable: false));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
