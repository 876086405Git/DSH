import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/src/carrier/tunnel_carrier.dart';
import 'package:dsh_remote/src/channel/rpc_client.dart';
import 'package:dsh_remote/src/channel/secure_channel.dart';
import 'package:test/test.dart';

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

void main() {
  test('a remote Host allowlist refusal makes the device list unavailable', () async {
    final host = _Rpc({});
    final client = DshClient.withCarrier(_carrier(host));
    addTearDown(client.close);
    expect(await client.listDevices(), isNull);
    expect(host.calls, hasLength(1));
    expect(host.calls.single.$1, 'harness.remote.call');
    expect(host.calls.single.$2['endpoint'], 'deviceHub/list');
  });

  test('a carrier allowlist refusal makes the device list unavailable without opening a session', () async {
    final host = _Rpc({'deviceHub/list'});
    var opens = 0;
    final carrier = _NoDevicesCarrier((_) async {
      opens++;
      return RemoteHostSession(rpc: host, capabilities: const [], harnessVersion: '0.3.0-alpha.1');
    });
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    addTearDown(host.close);
    expect(await client.listDevices(), isNull);
    expect(opens, 0);
    expect(host.calls, isEmpty);
  });

  test('an allowing remote Host returns its public device directory', () async {
    final host = _Rpc({'deviceHub/list'});
    final client = DshClient.withCarrier(_carrier(host));
    addTearDown(client.close);
    final list = await client.listDevices();
    expect(list, isNotNull);
    expect(list!.hostId, 'host');
    expect(list.currentDeviceId, 'phone');
    expect(list.pollIntervalMs, 15000);
    expect(list.devices, isEmpty);
    expect(host.calls, hasLength(1));
  });

  for (final code in ['FORBIDDEN', 'RPC_TIMEOUT', 'gateway/service-unavailable']) {
    test('remote list keeps $code visible', () async {
      final host = _Rpc({'deviceHub/list'}, listFailure: code);
      final client = DshClient.withCarrier(_carrier(host));
      addTearDown(client.close);
      await expectLater(
        client.listDevices(),
        throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', code)),
      );
      expect(host.calls, hasLength(1));
    });
  }

  for (final (endpoint, args) in [
    ('deviceHub/list', <String, Object?>{}),
    ('deviceHub/requestLogout', <String, Object?>{'deviceId': 'target'}),
  ]) {
    test('$endpoint reaches the Host with its original arguments', () async {
      final host = _Rpc({endpoint});
      await DshRpc(_carrier(host)).call(endpoint, args);
      expect(host.calls, hasLength(1));
      expect(host.calls.single.$1, 'harness.remote.call');
      expect(host.calls.single.$2, {
        'endpoint': endpoint,
        'payload': {'args': args},
      });
    });
  }

  test('presence open and cancel use the existing remote stream protocol', () async {
    final host = _Rpc({'deviceHub/presence'});
    final link = await _carrier(host).openLink(const MuxOptions());
    final frames = <Map<String, Object?>>[];
    link.start(onFrame: frames.add, onLost: (_, _) {});
    link.open('presence', 'deviceHub/presence', {'args': <String, Object?>{}});
    await pumpEventQueue();
    expect(host.calls, hasLength(1));
    expect(host.calls.single.$1, 'harness.remote.stream.open');
    expect(host.calls.single.$2, {
      'streamId': 'presence',
      'endpoint': 'deviceHub/presence',
      'payload': {'args': <String, Object?>{}},
    });
    expect(frames, isEmpty);
    link.cancel('presence');
    await pumpEventQueue();
    expect(host.calls, hasLength(2));
    expect(host.calls.last.$1, 'harness.remote.stream.close');
    expect(host.calls.last.$2, {'streamId': 'presence'});
    await link.close(1000, 'test finished');
  });

  for (final transfer in [false, true]) {
    test('oversized logout keeps its outcome without replay: transfer=$transfer', () async {
      final host = _Rpc({'deviceHub/requestLogout'}, oversizedLogout: true);
      final client = DshClient.withCarrier(_carrier(host, transfer: transfer));
      addTearDown(client.close);
      await expectLater(
        client.requestDeviceLogout('target'),
        throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', 'RESPONSE_TOO_LARGE')),
      );
      expect(host.logoutCalls, 1);
      expect(host.calls.map((call) => call.$1), ['harness.remote.call']);
    });
  }

  test('Host allowlist refusal stays visible without a retry', () async {
    final host = _Rpc({});
    await expectLater(
      DshRpc(_carrier(host)).call('deviceHub/requestLogout', {'deviceId': 'target'}),
      throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', 'METHOD_NOT_ALLOWED')),
    );
    expect(host.calls, hasLength(1));
  });
}

class _NoDevicesCarrier extends RemoteTunnelCarrier {
  _NoDevicesCarrier(RemoteSessionOpener open) : super(hostId: 'host', open: open);

  @override
  bool allowsEndpoint(String endpoint) => !endpoint.startsWith('deviceHub/') && super.allowsEndpoint(endpoint);
}

class _Rpc implements RemoteRpcClient {
  _Rpc(this.allowed, {this.oversizedLogout = false, this.listFailure});
  final Set<String> allowed;
  final bool oversizedLogout;
  final String? listFailure;
  var logoutCalls = 0;
  final _transferBytes = <int>[];
  final calls = <(String, Map<String, Object?>)>[];
  final _done = Completer<SecureChannelClosed>();
  final _events = StreamController<RemoteEvent>.broadcast();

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
    if (method == 'harness.remote.stream.close') return null;
    if (method == 'harness.remote.transfer.open' || method == 'harness.remote.transfer.close') return null;
    if (method == 'harness.remote.transfer.chunk') {
      _transferBytes.addAll(base64Decode(request['data']! as String));
      return null;
    }
    if (method == 'harness.remote.transfer.commit') {
      final transferred = jsonDecode(utf8.decode(_transferBytes)) as Map;
      expect(transferred['endpoint'], 'deviceHub/requestLogout');
      expect(transferred['payload'], {
        'args': {'deviceId': 'target'},
      });
      logoutCalls++;
      return {
        'kind': 'inline',
        'response': {
          'ok': true,
          'value': {'status': 'completed', 'deviceId': 'target', 'issuers': <Object?>[]},
        },
      };
    }
    if (!allowed.contains(request['endpoint'])) {
      throw const RemoteRpcException('METHOD_NOT_ALLOWED', 'This Host does not expose the endpoint.');
    }
    if (request['endpoint'] == 'deviceHub/list') {
      final failure = listFailure;
      if (failure != null) throw RemoteRpcException(failure, 'Device list request failed.');
      return {
        'ok': true,
        'value': {'hostId': 'host', 'currentDeviceId': 'phone', 'pollIntervalMs': 15000, 'devices': <Object?>[]},
      };
    }
    if (oversizedLogout && method == 'harness.remote.call' && request['endpoint'] == 'deviceHub/requestLogout') {
      logoutCalls++;
      throw const RemoteRpcException('RESPONSE_TOO_LARGE', 'The response was too large after execution.');
    }
    return {'ok': true, 'value': <String, Object?>{}};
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
