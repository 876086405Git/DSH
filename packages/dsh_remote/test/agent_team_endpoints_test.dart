import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/src/carrier/tunnel_carrier.dart';
import 'package:dsh_remote/src/channel/rpc_client.dart';
import 'package:dsh_remote/src/channel/secure_channel.dart';
import 'package:test/test.dart';

const _endpoint = 'agentTeams/setEnabled';
const _args = {'agentId': 'root-session', 'enabled': true};

RemoteTunnelCarrier _carrier(_Rpc host, {bool transfer = false}) {
  final carrier = RemoteTunnelCarrier(
    hostId: 'host',
    open: (_) async => RemoteHostSession(
      rpc: host,
      capabilities: [if (transfer) 'harness.remote.transfer.v1'],
      harnessVersion: '0.3.0-alpha.1',
    ),
  );
  addTearDown(carrier.close);
  return carrier;
}

DshClient _client(_Rpc host, {bool transfer = false}) {
  final client = DshClient.withCarrier(_carrier(host, transfer: transfer));
  addTearDown(client.close);
  return client;
}

void main() {
  test('the Team toggle reaches an allowing Host with its original arguments', () async {
    final host = _Rpc();
    final result = await DshRpc(_carrier(host)).callResult(_endpoint, _args);
    expect(result, isA<RpcOk>().having((result) => result.value, 'value', isNull));
    expect(host.calls, hasLength(1));
    expect(host.calls.single.$1, 'harness.remote.call');
    expect(host.calls.single.$2, {
      'endpoint': _endpoint,
      'payload': {'args': _args},
    });
    expect(host.executions, 1);
  });

  test('an external Host allowlist refusal returns null without replay', () async {
    final host = _Rpc(allowed: false);
    expect(await _client(host).setAgentTeamEnabled('root-session', true), isNull);
    expect(host.calls.map((call) => call.$1), ['harness.remote.call']);
    expect(host.executions, 0);
  });

  test('an old local carrier refusal returns null without opening a session', () async {
    var opens = 0;
    final carrier = _NoTeamCarrier((_) async {
      opens++;
      throw StateError('a refused endpoint must not open the channel');
    });
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    expect(await client.setAgentTeamEnabled('root-session', false), isNull);
    expect(opens, 0);
  });

  test('keeps the official descendant refusal through the tunnel', () async {
    final host = _Rpc(
      response: {
        'ok': false,
        'error': {
          'code': 'gateway/internal',
          'message': 'change Team mode from the root Session',
          'details': <String, Object?>{},
        },
      },
    );
    final result = await _client(host).setAgentTeamEnabled('child-session', true);
    expect(result, isA<RpcError>());
    final error = (result! as RpcError).error;
    expect((error.code, error.message), ('gateway/internal', 'change Team mode from the root Session'));
    expect(error.details, isEmpty);
    expect(host.executions, 1);
    expect(host.calls, hasLength(1));
  });

  for (final code in ['FORBIDDEN', 'RPC_TIMEOUT', 'gateway/service-unavailable']) {
    test('a Host $code keeps its original refusal', () async {
      final failure = RemoteRpcException(code, 'original refusal', details: {'reason': 'host-decision'});
      final host = _Rpc(failure: failure);
      final result = await _client(host).setAgentTeamEnabled('root-session', false);
      expect(result, isA<RpcError>());
      final error = (result! as RpcError).error;
      expect((error.code, error.message), (code, 'original refusal'));
      expect(error.details, {'reason': 'host-decision', 'remote': true});
      expect(host.calls.map((call) => call.$1), ['harness.remote.call']);
      expect(host.executions, 1);
    });
  }

  for (final code in ['RPC_TIMEOUT', 'TRANSPORT_CLOSED']) {
    test('a local $code still throws and never replays the toggle', () async {
      final failure = RemoteRpcException(code, 'outcome unknown', isLocal: true);
      final host = _Rpc(failure: failure);
      await expectLater(
        _client(host).setAgentTeamEnabled('root-session', false),
        throwsA(isA<DshTransportException>().having((error) => error.cause, 'cause', same(failure))),
      );
      expect(host.calls.map((call) => call.$1), ['harness.remote.call']);
      expect(host.executions, 1);
    });
  }

  for (final transfer in [false, true]) {
    test('an oversized toggle outcome is not replayed: transfer=$transfer', () async {
      final host = _Rpc(failure: const RemoteRpcException('RESPONSE_TOO_LARGE', 'response too large after execution'));
      final result = await _client(host, transfer: transfer).setAgentTeamEnabled('root-session', true);
      expect(
        {
          'result': switch (result) {
            RpcError(:final error) => error.code,
            RpcOk() => 'ok',
            null => 'unavailable',
          },
          'executions': host.executions,
          'methods': host.calls.map((call) => call.$1).toList(),
        },
        {
          'result': 'RESPONSE_TOO_LARGE',
          'executions': 1,
          'methods': ['harness.remote.call'],
        },
      );
    });
  }
}

class _NoTeamCarrier extends RemoteTunnelCarrier {
  _NoTeamCarrier(RemoteSessionOpener open) : super(hostId: 'host', open: open);

  @override
  bool allowsEndpoint(String endpoint) => endpoint != _endpoint && super.allowsEndpoint(endpoint);
}

class _Rpc implements RemoteRpcClient {
  _Rpc({this.allowed = true, this.response = const {'ok': true}, this.failure});

  final bool allowed;
  final Object? response;
  final RemoteRpcException? failure;
  final calls = <(String, Map<String, Object?>)>[];
  final _transferBytes = <int>[];
  final _done = Completer<SecureChannelClosed>();
  final _events = StreamController<RemoteEvent>.broadcast();
  var executions = 0;

  @override
  Future<SecureChannelClosed> get done => _done.future;
  @override
  Stream<RemoteEvent> get events => _events.stream;
  @override
  bool get isClosed => _done.isCompleted;

  @override
  Future<Object?> call(String method, Object? params, {Duration? timeout}) async {
    final request = params! as Map<String, Object?>;
    calls.add((method, request));
    if (method == 'harness.remote.transfer.open' || method == 'harness.remote.transfer.close') return null;
    if (method == 'harness.remote.transfer.chunk') {
      _transferBytes.addAll(base64Decode(request['data']! as String));
      return null;
    }
    if (method == 'harness.remote.transfer.commit') {
      expect(jsonDecode(utf8.decode(_transferBytes)), {
        'endpoint': _endpoint,
        'payload': {'args': _args},
      });
      executions++;
      return {'kind': 'inline', 'response': response};
    }
    expect(method, 'harness.remote.call');
    expect(request['endpoint'], _endpoint);
    if (!allowed) throw const RemoteRpcException('METHOD_NOT_ALLOWED', 'This Host does not expose the endpoint.');
    executions++;
    if (failure case final error?) throw error;
    return response;
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _done.complete(const SecureChannelClosed('CLIENT_CLOSED', 'test finished', retryable: false));
    await _events.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
