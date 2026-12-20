import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  group('GatewayRelayState', () {
    test('parses all statuses, optional fields, and falls back to off for unknown status', () {
      for (final status in GatewayRelayStatus.values) {
        final parsed = GatewayRelayState.fromJson({
          'enabled': true,
          'url': 'https://relay.example.com/sub',
          'hasToken': true,
          'status': status.name,
          'error': status == GatewayRelayStatus.error ? 'unauthorized' : null,
        });
        expect(parsed.enabled, isTrue);
        expect(parsed.url, 'https://relay.example.com/sub');
        expect(parsed.hasToken, isTrue);
        expect(parsed.status, status);
        expect(parsed.error, status == GatewayRelayStatus.error ? 'unauthorized' : isNull);
      }

      final fallback = GatewayRelayState.fromJson({'status': 'future-status'});
      expect(fallback.enabled, isFalse);
      expect(fallback.url, isNull);
      expect(fallback.hasToken, isFalse);
      expect(fallback.status, GatewayRelayStatus.off);
      expect(fallback.error, isNull);
    });

    test('implements value equality and participates in GatewayState equality', () {
      const a = GatewayRelayState(
        enabled: true,
        url: 'https://relay.example.com',
        hasToken: true,
        status: GatewayRelayStatus.connected,
      );
      const b = GatewayRelayState(
        enabled: true,
        url: 'https://relay.example.com',
        hasToken: true,
        status: GatewayRelayStatus.connected,
      );
      const different = GatewayRelayState(
        enabled: true,
        url: 'https://relay.example.com',
        hasToken: true,
        status: GatewayRelayStatus.error,
        error: 'unauthorized',
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(different)));

      final stateA = GatewayState(id: 'k1', name: 'Desk', relay: a);
      final stateB = GatewayState(id: 'k1', name: 'Desk', relay: b);
      final stateDiff = GatewayState(id: 'k1', name: 'Desk', relay: different);
      final stateLegacy = const GatewayState(id: 'k1', name: 'Desk');
      expect(stateA, equals(stateB));
      expect(stateA.hashCode, equals(stateB.hashCode));
      expect(stateA, isNot(equals(stateDiff)));
      expect(stateA, isNot(equals(stateLegacy)));
    });

    test('GatewayState.fromJson keeps relay null for older hosts and parses it when present', () {
      final legacy = GatewayState.fromJson({'id': 'k1', 'name': 'Desk', 'listening': true});
      expect(legacy.relay, isNull);

      final modern = GatewayState.fromJson({
        'id': 'k1',
        'name': 'Desk',
        'listening': true,
        'relay': {
          'enabled': true,
          'url': 'https://relay.example.com/gw',
          'hasToken': false,
          'status': 'connecting',
          'error': null,
        },
        'devices': [
          {'id': 'd1', 'name': 'Phone', 'platform': 'android', 'online': true, 'path': 'relay'},
        ],
      });
      expect(
        modern.relay,
        const GatewayRelayState(
          enabled: true,
          url: 'https://relay.example.com/gw',
          hasToken: false,
          status: GatewayRelayStatus.connecting,
        ),
      );
      expect(modern.devices.single.path, GatewayPath.relay);
    });
  });

  group('ComputerApi relay actions', () {
    test('gatewayRelay and gatewayDo(join) send expected JSON bodies', () async {
      final requests = <({String method, String path, Map<String, Object?>? body})>[];
      var returnEmptyOnNextPost = false;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final text = await utf8.decodeStream(request);
        final body = text.isEmpty ? null : (jsonDecode(text) as Map).cast<String, Object?>();
        requests.add((method: request.method, path: request.uri.path, body: body));

        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        if (request.method == 'POST' && returnEmptyOnNextPost) {
          returnEmptyOnNextPost = false;
          request.response.write(jsonEncode({'ok': true}));
        } else {
          request.response.write(
            jsonEncode({
              'id': 'host-1',
              'name': 'Desk',
              'listening': true,
              'relay': {
                'enabled': true,
                'url': 'https://relay.example.com',
                'hasToken': true,
                'status': 'connected',
                'error': null,
              },
            }),
          );
        }
        await request.response.close();
      });

      final connection = DshConnection(Uri(scheme: 'http', host: '127.0.0.1', port: server.port));
      addTearDown(connection.close);

      final configured = await connection.gatewayRelay(
        enabled: true,
        url: 'https://relay.example.com',
        token: 'secret-tok',
      );
      expect(configured.relay?.status, GatewayRelayStatus.connected);
      expect(requests.last.method, 'POST');
      expect(requests.last.path, '/dsh-go/v1/gateway');
      expect(requests.last.body, {
        'action': 'relay',
        'enabled': true,
        'url': 'https://relay.example.com',
        'token': 'secret-tok',
      });

      await connection.gatewayRelay(enabled: false);
      expect(requests.last.body, {'action': 'relay', 'enabled': false});
      expect(requests.last.body!.containsKey('token'), isFalse);
      expect(requests.last.body!.containsKey('url'), isFalse);

      await connection.gatewayRelay(clearToken: true, clearUrl: true);
      expect(requests.last.body, {'action': 'relay', 'url': null, 'token': null});

      returnEmptyOnNextPost = true;
      final refreshed = await connection.gatewayRelay(enabled: true);
      expect(refreshed.id, 'host-1');
      expect(requests[requests.length - 2].method, 'POST');
      expect(requests.last.method, 'GET');

      await connection.gatewayDo(
        'join',
        link: 'dshgo://pair?v=1&k=x&s=y&r=https%3A%2F%2Frelay.example.com',
        relayToken: 'tok-9',
      );
      expect(requests.last.body, {
        'action': 'join',
        'link': 'dshgo://pair?v=1&k=x&s=y&r=https%3A%2F%2Frelay.example.com',
        'relayToken': 'tok-9',
      });

      await connection.gatewayDo('join', link: 'dshgo://pair?v=1&k=x&s=y&a=10.0.0.1:47116');
      expect(requests.last.body, {'action': 'join', 'link': 'dshgo://pair?v=1&k=x&s=y&a=10.0.0.1:47116'});
      expect(requests.last.body!.containsKey('relayToken'), isFalse);
    });
  });
}
