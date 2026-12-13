import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'background_session_read_test.dart' as wire;
import 'support/fake_dsh.dart';

Map<String, Object?> _ok(Object? value) => {'ok': true, 'value': value};
Map<String, Object?> _error(String code, [String endpoint = 'deviceHub/list']) => {
  'ok': false,
  'error': {
    'code': code,
    'message': 'refused',
    'details': {'endpoint': endpoint},
  },
};

Future<FakeDsh> _host() async {
  final host = await FakeDsh.start();
  addTearDown(host.close);
  return host;
}

Future<DshClient> _client(FakeDsh host) async {
  final client = await DshClient.connect(
    baseUri: host.baseUri,
    token: FakeDsh.token,
    startMux: false,
    muxOptions: const MuxOptions(readyTimeout: Duration(seconds: 2)),
  );
  addTearDown(client.close);
  return client;
}

void main() {
  test('authenticated list preserves provider rows, states and public fields', () async {
    final host = await _host();
    host.handlers['deviceHub/list'] = (args) {
      expect(args, isEmpty);
      return _ok({
        'hostId': 'host',
        'currentDeviceId': 'phone',
        'pollIntervalMs': 15000,
        'devices': [
          {
            'id': 'phone',
            'kind': 'plugin-kind',
            'secure': true,
            'model': 'Phone',
            'platform': 'Android',
            'platformVersion': '17',
            'browser': {'name': 'Chrome', 'version': '150'},
            'lastLoginAt': 1790000000000,
            'states': [
              {'source': 'dsh/admission', 'status': 'preparing'},
              {'source': 'dsh/gateway', 'status': 'live'},
              {'source': 'plugin/presence', 'status': 'busy', 'streamId': 'p1'},
            ],
            'attributes': {
              'plugin/data': [1, true, null],
            },
          },
          {
            'id': 'offline',
            'kind': 'unknown',
            'secure': false,
            'states': [
              {'source': 'dsh/gateway', 'status': 'disconnected'},
              {'source': 'plugin/presence', 'status': 'live', 'streamId': 'p2'},
            ],
          },
        ],
      });
    };
    final result = (await (await _client(host)).listDevices())!;
    expect((result.hostId, result.currentDeviceId, result.pollIntervalMs), ('host', 'phone', 15000));
    final phone = result.devices.first;
    expect((phone.id, phone.kind, phone.secure), ('phone', 'plugin-kind', true));
    expect((phone.model, phone.platform, phone.platformVersion), ('Phone', 'Android', '17'));
    expect((phone.browser!.name, phone.browser!.version), ('Chrome', '150'));
    expect(phone.lastLoginAt, 1790000000000);
    expect((phone.live, phone.admission), (true, 'preparing'));
    expect(phone.states.last.streamId, 'p1');
    expect(phone.attributes, {
      'plugin/data': [1, true, null],
    });
    final offline = result.devices.last;
    expect((offline.live, offline.admission, offline.lastLoginAt, offline.browser), (false, null, null, null));
  });

  for (final missing in ['http', 'gateway']) {
    test('old Host exact endpoint absence returns null: $missing', () async {
      final host = await _host();
      if (missing == 'gateway') {
        host.handlers['deviceHub/list'] = (_) => _error('gateway/invocation-unavailable');
      }
      expect(await (await _client(host)).listDevices(), isNull);
      expect(host.rpcCalls, hasLength(1));
    });
  }

  for (final failure in [
    ('device-hub/owner-required', 'deviceHub/list'),
    ('gateway/service-unavailable', 'deviceHub/list'),
    ('gateway/invocation-unavailable', 'other/list'),
  ]) {
    test('list does not hide ${failure.$1} at ${failure.$2}', () async {
      final host = await _host();
      host.handlers['deviceHub/list'] = (_) => _error(failure.$1, failure.$2);
      await expectLater(
        (await _client(host)).listDevices(),
        throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', failure.$1)),
      );
      expect(host.rpcCalls, hasLength(1));
    });
  }

  for (final status in [401, 403, 503]) {
    test('HTTP $status does not hide the device feature', () async {
      final server = await wire.host((request, body) async {
        expect(body['method'], 'deviceHub/list');
        request.response.statusCode = status;
        await request.response.close();
      });
      await expectLater(
        wire.client(server).listDevices(),
        throwsA(isA<DshHttpException>().having((error) => error.statusCode, 'status', status)),
      );
    });
  }

  test('a malformed list is a protocol error', () async {
    final host = await _host();
    host.handlers['deviceHub/list'] = (_) => _ok({'hostId': 'host', 'devices': [], 'pollIntervalMs': 'bad'});
    await expectLater((await _client(host)).listDevices(), throwsA(isA<DshProtocolException>()));
  });

  test('HTTP METHOD_NOT_ALLOWED stays visible even with remote-shaped details', () async {
    final host = await _host();
    host.handlers['deviceHub/list'] = (_) => {
      'ok': false,
      'error': {
        'code': 'METHOD_NOT_ALLOWED',
        'message': 'refused',
        'details': {'remote': true, 'endpoint': 'deviceHub/list'},
      },
    };
    await expectLater(
      (await _client(host)).listDevices(),
      throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', 'METHOD_NOT_ALLOWED')),
    );
    expect(host.rpcCalls, hasLength(1));
  });

  for (final status in ['completed', 'failed']) {
    test('logout keeps $status and each issuer result without replay', () async {
      final host = await _host();
      host.handlers['deviceHub/requestLogout'] = (args) {
        expect(args, {'deviceId': 'other-device'});
        return _ok({
          'status': status,
          'deviceId': 'other-device',
          'issuers': [
            {'issuer': 'one', 'state': status == 'completed' ? 'revoked' : 'partial', 'details': 3},
            {
              'issuer': 'two',
              'state': status == 'completed' ? 'revoked' : 'failed',
              'details': ['public', null],
            },
          ],
        });
      };
      final result = await (await _client(host)).requestDeviceLogout('other-device');
      expect(result.status, status);
      final (deviceId, issuers) = switch (result) {
        DeviceLogoutCompleted(:final deviceId, :final issuers) => (deviceId, issuers),
        DeviceLogoutFailed(:final deviceId, :final issuers) => (deviceId, issuers),
        _ => throw StateError('unexpected result'),
      };
      expect(deviceId, 'other-device');
      expect(issuers.first.state, status == 'completed' ? 'revoked' : 'partial');
      expect(issuers.last.state, status == 'completed' ? 'revoked' : 'failed');
      expect(issuers.first.details, 3);
      expect(issuers.last.details, ['public', null]);
      expect(host.rpcCalls, hasLength(1));
    });
  }

  for (final reason in ['not-found', 'in-progress', 'no-known-issuer', 'unsupported']) {
    test('logout exposes rejected $reason', () async {
      final host = await _host();
      host.handlers['deviceHub/requestLogout'] = (_) => _ok({'status': 'rejected', 'reason': reason});
      final result = await (await _client(host)).requestDeviceLogout('other-device');
      expect(result, isA<DeviceLogoutRejected>().having((value) => value.reason, 'reason', reason));
      expect(host.rpcCalls, hasLength(1));
    });
  }

  test('logout rejection is not retried through a different operation', () async {
    final host = await _host();
    host.handlers['deviceHub/requestLogout'] = (_) => _error('device-hub/current-device', 'deviceHub/requestLogout');
    await expectLater(
      (await _client(host)).requestDeviceLogout('self'),
      throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', 'device-hub/current-device')),
    );
    expect(host.rpcCalls, hasLength(1));
  });

  test('unknown logout status does not imply success', () async {
    final host = await _host();
    host.handlers['deviceHub/requestLogout'] = (_) => _ok({'status': 'new-status'});
    await expectLater((await _client(host)).requestDeviceLogout('other-device'), throwsA(isA<DshProtocolException>()));
  });

  test('presence receives changes and cancelling closes its logical stream', () async {
    final host = await _host();
    String? opened;
    host.onOpen = (socket, id, endpoint, payload) {
      expect(endpoint, 'deviceHub/presence');
      expect(payload, {'args': <String, Object?>{}});
      opened = id;
      socket.item(id, {'hostId': 'host', 'recognition': null});
      socket.item(id, {'hostId': 'host', 'recognition': 'browser-profile'});
    };
    final values = <DeviceHubPresence>[];
    final subscription = (await _client(host)).watchDevicePresence().listen(values.add);
    await wire.eventually(() => values.length == 2);
    expect(values.map((value) => value.hostId), ['host', 'host']);
    expect(values.map((value) => value.recognition), [null, 'browser-profile']);
    await subscription.cancel();
    await wire.eventually(
      () => host.sockets.single.received.any((frame) => frame['type'] == 'cancel' && frame['streamId'] == opened),
    );
  });

  test('absent presence stream reports the error without reopening', () async {
    final host = await _host();
    var opens = 0;
    host.onOpen = (socket, id, endpoint, payload) {
      opens++;
      socket.send({
        'type': 'error',
        'streamId': id,
        'error': {
          'code': 'gateway/invocation-unavailable',
          'message': 'absent',
          'details': {'endpoint': endpoint},
        },
      });
    };
    await expectLater(
      (await _client(host)).watchDevicePresence(),
      emitsInOrder([emitsError(isA<DshRemoteException>()), emitsDone]),
    );
    expect(opens, 1);
  });

  test('presence cancellation before its first frame finishes promptly', () async {
    final host = await _host();
    final opened = Completer<String>();
    host.onOpen = (_, id, endpoint, payload) => opened.complete(id);
    final subscription = (await _client(host)).watchDevicePresence().listen((_) {});
    final id = await opened.future.timeout(const Duration(seconds: 2));
    await subscription.cancel().timeout(const Duration(seconds: 2));
    await wire.eventually(
      () => host.sockets.single.received.any((frame) => frame['type'] == 'cancel' && frame['streamId'] == id),
    );
  });

  test('cancelling before ready never sends the queued presence open', () async {
    final host = await _host();
    final ready = Completer<void>();
    host.beforeEventsReady = () => ready.future;
    var presenceOpens = 0;
    host.onOpen = (_, id, endpoint, payload) => presenceOpens++;
    final client = await _client(host);
    final subscription = client.watchDevicePresence().listen((_) {});
    await wire.eventually(() => host.sockets.isNotEmpty && host.sockets.single.eventsStreamId != null);
    await subscription.cancel().timeout(const Duration(seconds: 2));
    ready.complete();
    await client.mux.ready(timeout: const Duration(seconds: 2));
    await pumpEventQueue();
    expect(presenceOpens, 0);
  });

  test('presence does not open a transport until it is listened to', () async {
    final host = await _host();
    final opened = Completer<String>();
    host.onOpen = (_, id, endpoint, payload) => opened.complete(id);
    final stream = (await _client(host)).watchDevicePresence();
    await pumpEventQueue();
    expect(host.sockets, isEmpty);
    final subscription = stream.listen((_) {});
    await opened.future.timeout(const Duration(seconds: 2));
    await subscription.cancel().timeout(const Duration(seconds: 2));
  });

  test('presence on a closed client emits the failure and terminates', () async {
    final host = await _host();
    final client = await _client(host);
    await client.close();
    await expectLater(client.watchDevicePresence(), emitsInOrder([emitsError(isA<DshClosedException>()), emitsDone]));
    expect(host.sockets, isEmpty);
  });

  test('malformed presence terminates and cancels its logical stream', () async {
    final host = await _host();
    String? opened;
    host.onOpen = (socket, id, endpoint, payload) {
      opened = id;
      socket.item(id, {'hostId': 1, 'recognition': null});
      socket.item(id, {'hostId': 'late', 'recognition': null});
    };
    await expectLater(
      (await _client(host)).watchDevicePresence(),
      emitsInOrder([emitsError(isA<DshProtocolException>()), emitsDone]),
    );
    await wire.eventually(
      () => host.sockets.single.received.any((frame) => frame['type'] == 'cancel' && frame['streamId'] == opened),
    );
  });

  test('paused presence cancels promptly and discards queued items', () async {
    final host = await _host();
    final opened = Completer<String>();
    host.onOpen = (_, id, endpoint, payload) => opened.complete(id);
    final values = <DeviceHubPresence>[];
    final subscription = (await _client(host)).watchDevicePresence().listen(values.add);
    final id = await opened.future.timeout(const Duration(seconds: 2));
    subscription.pause();
    host.sockets.single.item(id, {'hostId': 'queued', 'recognition': null});
    await pumpEventQueue();
    expect(values, isEmpty);
    await subscription.cancel().timeout(const Duration(seconds: 2));
    await wire.eventually(
      () => host.sockets.single.received.any((frame) => frame['type'] == 'cancel' && frame['streamId'] == id),
    );
    expect(values, isEmpty);
    expect(
      host.sockets.single.received.where((frame) => frame['type'] == 'cancel' && frame['streamId'] == id),
      hasLength(1),
    );
  });
}
