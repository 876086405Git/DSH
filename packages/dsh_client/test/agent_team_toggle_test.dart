import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'background_session_read_test.dart' as wire;
import 'support/fake_dsh.dart';

const _endpoint = 'agentTeams/setEnabled';
const _root = 'root-session';

Future<DshClient> _client(FakeDsh host) async {
  final client = await DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token, startMux: false);
  addTearDown(client.close);
  return client;
}

void main() {
  late FakeDsh host;
  setUp(() async => host = await FakeDsh.start());
  tearDown(() async => host.close());

  for (final enabled in [true, false]) {
    test('root mode $enabled sends agentId and preserves void success', () async {
      host.handlers[_endpoint] = (args) {
        expect(args, {'agentId': _root, 'enabled': enabled});
        return {'ok': true};
      };
      final result = await (await _client(host)).setAgentTeamEnabled(_root, enabled);
      expect(result, isA<RpcOk>().having((result) => result.value, 'value', isNull));
      expect(host.rpcCalls.map((call) => call['method']), [_endpoint]);
    });
  }

  test('preserves the official descendant refusal without inventing a success', () async {
    host.handlers[_endpoint] = (args) {
      expect(args, {'agentId': 'child-session', 'enabled': true});
      return {
        'ok': false,
        'error': {
          'code': 'gateway/internal',
          'message': 'change Team mode from the root Session',
          'details': <String, Object?>{},
        },
      };
    };
    final result = await (await _client(host)).setAgentTeamEnabled('child-session', true);
    expect(result, isA<RpcError>());
    final error = (result! as RpcError).error;
    expect(error.code, 'gateway/internal');
    expect(error.message, 'change Team mode from the root Session');
    expect(error.details, isEmpty);
    expect(host.rpcCalls, hasLength(1));
  });

  for (final missing in ['http', 'gateway']) {
    test('an old Host exact endpoint absence returns null: $missing', () async {
      if (missing == 'gateway') {
        host.handlers[_endpoint] = (_) => {
          'ok': false,
          'error': {
            'code': 'gateway/invocation-unavailable',
            'message': 'unavailable',
            'details': {'endpoint': _endpoint},
          },
        };
      }
      expect(await (await _client(host)).setAgentTeamEnabled(_root, true), isNull);
      expect(host.rpcCalls, hasLength(1));
    });
  }

  for (final (code, details) in [
    ('remote-access/denied', <String, Object?>{'action': _endpoint, 'reason': 'policy'}),
    ('gateway/service-unavailable', <String, Object?>{'endpoint': _endpoint}),
    ('gateway/invocation-unavailable', <String, Object?>{'endpoint': 'other/method'}),
    ('METHOD_NOT_ALLOWED', <String, Object?>{'remote': true, 'endpoint': _endpoint}),
  ]) {
    test('keeps HTTP Remote refusal $code and its details', () async {
      host.handlers[_endpoint] = (_) => {
        'ok': false,
        'error': {'code': code, 'message': 'original refusal', 'details': details},
      };
      final result = await (await _client(host)).setAgentTeamEnabled(_root, false);
      expect(result, isA<RpcError>());
      final error = (result! as RpcError).error;
      expect((error.code, error.message), (code, 'original refusal'));
      expect(error.details, details);
      expect(host.rpcCalls, hasLength(1));
    });
  }

  for (final status in [401, 403, 503]) {
    test('HTTP $status still throws', () async {
      var calls = 0;
      final server = await wire.host((request, body) async {
        calls++;
        expect(body['method'], _endpoint);
        request.response.statusCode = status;
        await request.response.close();
      });
      await expectLater(
        wire.client(server).setAgentTeamEnabled(_root, true),
        throwsA(isA<DshHttpException>().having((error) => error.statusCode, 'status', status)),
      );
      expect(calls, 1);
    });
  }

  test('a local deadline remains a transport failure and does not replay', () async {
    var calls = 0;
    final received = Completer<void>();
    final server = await wire.host((request, body) async {
      calls++;
      expect(body['method'], _endpoint);
      received.complete();
      // Leave the response open: the request arrived, but its outcome is unknown.
    });
    final check = expectLater(
      wire.client(server, timeout: const Duration(milliseconds: 100)).setAgentTeamEnabled(_root, false),
      throwsA(isA<DshTransportException>()),
    );
    await received.future;
    await check;
    expect(calls, 1);
  });

  test('a malformed response remains a protocol failure', () async {
    host.handlers[_endpoint] = (_) => {'ok': 'not-a-boolean'};
    await expectLater((await _client(host)).setAgentTeamEnabled(_root, true), throwsA(isA<DshProtocolException>()));
    expect(host.rpcCalls, hasLength(1));
  });
}
