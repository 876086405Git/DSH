import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  group('RemoteAccountState models', () {
    test('parses full JSON payload, all statuses, optional fields, and unknown status fallback', () {
      const pairingMs = 1786000123000;
      const oauthMs = 1786000456000;

      for (final status in RemoteAccountStatus.values) {
        final state = RemoteAccountState.fromJson({
          'v': 1,
          'serverUrl': 'https://dsh.r2049.cn',
          'signedIn': true,
          'account': 'alice@example.test',
          'provider': 'github',
          'hostOnly': false,
          'hostDeviceId': 'host-dev-1',
          'hostIdentityKey': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          'gatewayId': 'gw-1',
          'status': status.name,
          'error': status == RemoteAccountStatus.error ? 'AUTH_INVALID' : null,
          'pairing': {
            'sessionId': 'pair-1',
            'qrText': 'https://dsh.r2049.cn/pair#v1.ticket',
            'fingerprint': '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
            'status': 'claimed',
            'mobileName': 'Pixel 9',
            'expiresAt': pairingMs,
          },
          'oauth': {
            'providerId': 'github',
            'loginUrl': 'https://dsh.r2049.cn/app/qr/qr-1',
            'expiresAt': oauthMs,
          },
          'hosts': [
            {
              'id': 'host-2',
              'name': 'Workstation',
              'platform': 'linux',
              'online': true,
              'identityKey': 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB',
              'fingerprint': 'ABCD EF01 2345',
              'harnessVersion': '0.2.3',
              'connected': true,
            },
            {
              'id': 'host-3',
              'name': 'Agents Box',
              'platform': 'darwin',
              'online': true,
              'identityKey': 'CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC',
              'fingerprint': '1122 3344 5566',
              'harnessVersion': null,
              'connected': false,
            },
          ],
          'connectedHostId': 'host-2',
          'connectedHostIds': ['host-2'],
        });

        expect(state.serverUrl, 'https://dsh.r2049.cn');
        expect(state.signedIn, isTrue);
        expect(state.account, 'alice@example.test');
        expect(state.provider, 'github');
        expect(state.hostOnly, isFalse);
        expect(state.hostDeviceId, 'host-dev-1');
        expect(state.hostIdentityKey, 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA');
        expect(state.gatewayId, 'gw-1');
        expect(state.status, status);
        expect(state.error, status == RemoteAccountStatus.error ? 'AUTH_INVALID' : isNull);
        expect(
          state.pairing,
          RemoteAccountPairing(
            sessionId: 'pair-1',
            qrText: 'https://dsh.r2049.cn/pair#v1.ticket',
            fingerprint: '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
            status: 'claimed',
            mobileName: 'Pixel 9',
            expiresAt: DateTime.fromMillisecondsSinceEpoch(pairingMs),
          ),
        );
        expect(
          state.oauth,
          RemoteAccountOAuth(
            providerId: 'github',
            loginUrl: 'https://dsh.r2049.cn/app/qr/qr-1',
            expiresAt: DateTime.fromMillisecondsSinceEpoch(oauthMs),
          ),
        );
        expect(state.hosts, hasLength(2));
        expect(state.hosts.first.harnessVersion, '0.2.3');
        expect(state.hosts.first.connected, isTrue);
        expect(state.hosts.last.harnessVersion, isNull);
        expect(state.hosts.last.connected, isFalse);
        expect(state.connectedHostId, 'host-2');
        expect(state.connectedHostIds, ['host-2']);
      }

      final fallback = RemoteAccountState.fromJson({'status': 'future-status'});
      expect(fallback.serverUrl, '');
      expect(fallback.signedIn, isFalse);
      expect(fallback.hostOnly, isFalse);
      expect(fallback.status, RemoteAccountStatus.off);
      expect(fallback.pairing, isNull);
      expect(fallback.oauth, isNull);
      expect(fallback.hosts, isEmpty);
      expect(fallback.connectedHostId, isNull);
      expect(fallback.connectedHostIds, isEmpty);

      final multiOnly = RemoteAccountState.fromJson({
        'connectedHostIds': ['host-a', 'host-b'],
      });
      expect(multiOnly.connectedHostIds, ['host-a', 'host-b']);
      expect(multiOnly.connectedHostId, 'host-a');
    });

    test('implements value equality and hashCode across all models', () {
      final t1 = DateTime.fromMillisecondsSinceEpoch(1786000123000);
      final t2 = DateTime.fromMillisecondsSinceEpoch(1786000456000);

      const p1 = RemoteAccountProvider(id: 'github', displayName: 'GitHub', supportsQrLogin: true);
      const p2 = RemoteAccountProvider(id: 'github', displayName: 'GitHub', supportsQrLogin: true);
      const pDiff = RemoteAccountProvider(id: 'github', displayName: 'GitHub', supportsQrLogin: false);
      expect(p1, equals(p2));
      expect(p1.hashCode, equals(p2.hashCode));
      expect(p1, isNot(equals(pDiff)));

      final pair1 = RemoteAccountPairing(
        sessionId: 's1',
        qrText: 'qr',
        fingerprint: 'fp',
        status: 'pending',
        mobileName: 'Phone',
        expiresAt: t1,
      );
      final pair2 = RemoteAccountPairing(
        sessionId: 's1',
        qrText: 'qr',
        fingerprint: 'fp',
        status: 'pending',
        mobileName: 'Phone',
        expiresAt: t1,
      );
      final pairDiff = RemoteAccountPairing(
        sessionId: 's1',
        qrText: 'qr',
        fingerprint: 'fp',
        status: 'claimed',
        mobileName: 'Phone',
        expiresAt: t1,
      );
      expect(pair1, equals(pair2));
      expect(pair1.hashCode, equals(pair2.hashCode));
      expect(pair1, isNot(equals(pairDiff)));

      final oauth1 = RemoteAccountOAuth(providerId: 'github', loginUrl: 'https://example.test/qr', expiresAt: t2);
      final oauth2 = RemoteAccountOAuth(providerId: 'github', loginUrl: 'https://example.test/qr', expiresAt: t2);
      final oauthDiff = RemoteAccountOAuth(providerId: 'google', loginUrl: 'https://example.test/qr', expiresAt: t2);
      expect(oauth1, equals(oauth2));
      expect(oauth1.hashCode, equals(oauth2.hashCode));
      expect(oauth1, isNot(equals(oauthDiff)));

      const host1 = RemoteAccountHost(
        id: 'h1',
        name: 'Desk',
        platform: 'win32',
        online: true,
        identityKey: 'key1',
        fingerprint: 'AAAA BBBB CCCC',
        harnessVersion: '0.2.3',
        connected: true,
      );
      const host2 = RemoteAccountHost(
        id: 'h1',
        name: 'Desk',
        platform: 'win32',
        online: true,
        identityKey: 'key1',
        fingerprint: 'AAAA BBBB CCCC',
        harnessVersion: '0.2.3',
        connected: true,
      );
      const hostDiff = RemoteAccountHost(
        id: 'h1',
        name: 'Desk',
        platform: 'win32',
        online: false,
        identityKey: 'key1',
        fingerprint: 'AAAA BBBB CCCC',
        harnessVersion: '0.2.3',
        connected: true,
      );
      expect(host1, equals(host2));
      expect(host1.hashCode, equals(host2.hashCode));
      expect(host1, isNot(equals(hostDiff)));

      RemoteAccountState make({
        RemoteAccountStatus status = RemoteAccountStatus.connected,
        List<String> connectedHostIds = const ['h1'],
      }) => RemoteAccountState(
        serverUrl: 'https://dsh.r2049.cn',
        signedIn: true,
        account: 'alice@example.test',
        provider: 'password',
        hostOnly: false,
        hostDeviceId: 'dev-1',
        hostIdentityKey: 'id-key',
        gatewayId: 'gw-1',
        status: status,
        pairing: pair1,
        oauth: oauth1,
        hosts: const [host1],
        connectedHostId: connectedHostIds.firstOrNull,
        connectedHostIds: connectedHostIds,
      );

      final s1 = make();
      final s2 = make();
      expect(s1, equals(s2));
      expect(s1.hashCode, equals(s2.hashCode));
      expect(s1, isNot(equals(make(status: RemoteAccountStatus.connecting))));
      expect(s1, isNot(equals(make(connectedHostIds: const ['h1', 'h2']))));

      expect(RemotePasswordSignedIn(s1), equals(RemotePasswordSignedIn(s2)));
      expect(RemotePasswordSignedIn(s1).hashCode, equals(RemotePasswordSignedIn(s2).hashCode));
      expect(const RemotePasswordNeeds2fa('tok-1', 'Enter TOTP'), equals(const RemotePasswordNeeds2fa('tok-1', 'Enter TOTP')));
      expect(const RemotePasswordNeeds2fa('tok-1', 'Enter TOTP').hashCode,
          equals(const RemotePasswordNeeds2fa('tok-1', 'Enter TOTP').hashCode));
      expect(const RemotePasswordNeeds2fa('tok-1', 'Enter TOTP'), isNot(equals(const RemotePasswordNeeds2fa('tok-2', 'Enter TOTP'))));
    });
  });

  group('RemoteAccountApi HTTP & SSE', () {
    test('remoteAccountState, remoteAccountProviders, remoteAccountDo and loginPassword', () async {
      final requests = <({String method, String path, Map<String, Object?>? body, String? cookie})>[];
      var nextLoginNeeds2fa = false;
      var nextStatus = 200;
      Map<String, Object?>? nextBody;

      Map<String, Object?> stateJson({
        bool signedIn = true,
        String status = 'connected',
        List<String> connectedHostIds = const [],
      }) => {
        'v': 1,
        'serverUrl': 'https://dsh.r2049.cn',
        'signedIn': signedIn,
        'account': signedIn ? 'alice@example.test' : null,
        'provider': signedIn ? 'password' : null,
        'hostOnly': false,
        'hostDeviceId': signedIn ? 'host-self' : null,
        'hostIdentityKey': signedIn ? 'KEY_SELF' : null,
        'gatewayId': 'gw-self',
        'status': status,
        'error': null,
        'pairing': null,
        'oauth': null,
        'hosts': [
          {
            'id': 'host-peer',
            'name': 'Lab',
            'platform': 'linux',
            'online': true,
            'identityKey': 'KEY_PEER',
            'fingerprint': '1234 5678 9ABC',
            'harnessVersion': null,
            'connected': connectedHostIds.contains('host-peer'),
          },
        ],
        'connectedHostId': connectedHostIds.firstOrNull,
        'connectedHostIds': connectedHostIds,
      };

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final text = await utf8.decodeStream(request);
        final body = text.isEmpty ? null : (jsonDecode(text) as Map).cast<String, Object?>();
        requests.add((
          method: request.method,
          path: request.uri.path,
          body: body,
          cookie: request.headers.value(HttpHeaders.cookieHeader),
        ));

        final statusCode = nextStatus;
        final overrideBody = nextBody;
        nextStatus = 200;
        nextBody = null;

        request.response.statusCode = statusCode;
        request.response.headers.contentType = ContentType.json;
        if (overrideBody != null) {
          request.response.write(jsonEncode(overrideBody));
        } else if (request.method == 'GET') {
          request.response.write(jsonEncode(stateJson()));
        } else {
          switch (body?['action']) {
            case 'providers':
              request.response.write(
                jsonEncode({
                  'providers': [
                    {'id': 'github', 'displayName': 'GitHub', 'supportsQrLogin': true},
                    {'id': 'google', 'displayName': 'Google', 'supportsQrLogin': false},
                  ],
                  'supportsPairing': true,
                }),
              );
            case 'login-password':
              if (nextLoginNeeds2fa) {
                nextLoginNeeds2fa = false;
                request.response.write(
                  jsonEncode({'needs2fa': true, 'challengeToken': 'chal-42', 'message': 'Enter 6-digit code'}),
                );
              } else {
                request.response.write(jsonEncode(stateJson()));
              }
            case 'connect-host':
              request.response.write(jsonEncode(stateJson(connectedHostIds: [body!['hostId']! as String])));
            case 'disconnect-host':
              request.response.write(jsonEncode(stateJson(connectedHostIds: const [])));
            default:
              request.response.write(jsonEncode(stateJson()));
          }
        }
        await request.response.close();
      });

      final connection = DshConnection(
        Uri(scheme: 'http', host: '127.0.0.1', port: server.port),
        cookie: DshCookie(name: 'dsh-go-agents-auth', value: 'tok', authority: '127.0.0.1:${server.port}'),
      );
      addTearDown(connection.close);

      final initial = await connection.remoteAccountState();
      expect(initial.signedIn, isTrue);
      expect(initial.gatewayId, 'gw-self');
      expect(requests.last.method, 'GET');
      expect(requests.last.path, '/dsh-go/v1/remote-account');
      expect(requests.last.cookie, 'dsh-go-agents-auth=tok');

      final providers = await connection.remoteAccountProviders(serverUrl: 'https://remote.example.test');
      expect(providers.supportsPairing, isTrue);
      expect(providers.providers, const [
        RemoteAccountProvider(id: 'github', displayName: 'GitHub', supportsQrLogin: true),
        RemoteAccountProvider(id: 'google', displayName: 'Google', supportsQrLogin: false),
      ]);
      expect(requests.last.body, {'action': 'providers', 'serverUrl': 'https://remote.example.test'});

      await connection.remoteAccountProviders();
      expect(requests.last.body, {'action': 'providers'});
      expect(requests.last.body!.containsKey('serverUrl'), isFalse);

      final connected = await connection.remoteAccountDo('connect-host', params: {'hostId': 'host-peer'});
      expect(connected.connectedHostId, 'host-peer');
      expect(connected.connectedHostIds, ['host-peer']);
      expect(connected.hosts.single.connected, isTrue);
      expect(requests.last.body, {'action': 'connect-host', 'hostId': 'host-peer'});

      // Action parameter always wins over any colliding entry in params.
      await connection.remoteAccountDo('disconnect-host', params: {'action': 'other', 'hostId': 'host-peer'});
      expect(requests.last.body, {'action': 'disconnect-host', 'hostId': 'host-peer'});

      final signedIn = await connection.remoteAccountLoginPassword('alice@example.test', 'secret');
      expect(signedIn, isA<RemotePasswordSignedIn>());
      expect((signedIn as RemotePasswordSignedIn).state.account, 'alice@example.test');
      expect(requests.last.body, {'action': 'login-password', 'email': 'alice@example.test', 'password': 'secret'});

      nextLoginNeeds2fa = true;
      final twoFa = await connection.remoteAccountLoginPassword(
        'alice@example.test',
        'secret',
        serverUrl: 'https://dsh.r2049.cn',
      );
      expect(twoFa, const RemotePasswordNeeds2fa('chal-42', 'Enter 6-digit code'));
      expect(requests.last.body, {
        'action': 'login-password',
        'email': 'alice@example.test',
        'password': 'secret',
        'serverUrl': 'https://dsh.r2049.cn',
      });

      // Missing challengeToken on needs2fa fails with protocol error.
      nextBody = {'needs2fa': true, 'message': 'broken'};
      await expectLater(
        connection.remoteAccountLoginPassword('alice@example.test', 'secret'),
        throwsA(isA<DshProtocolException>()),
      );

      // Non-200 surfaces server error message in DshHttpException.
      nextStatus = 401;
      nextBody = {
        'error': {'code': 'AUTH_INVALID', 'message': 'bad credentials'},
      };
      await expectLater(
        connection.remoteAccountState(),
        throwsA(
          isA<DshHttpException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.message, 'message', 'bad credentials'),
        ),
      );
    });

    test('watchRemoteAccount streams SSE states, skips heartbeats, and cancels cleanly', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final seenHeaders = <String, String?>{};
      Uri? seenUri;
      final pushThird = Completer<void>();
      final thirdSent = Completer<void>();

      server.listen((request) async {
        seenUri = request.uri;
        seenHeaders['accept'] = request.headers.value(HttpHeaders.acceptHeader);
        seenHeaders['accept-encoding'] = request.headers.value(HttpHeaders.acceptEncodingHeader);
        seenHeaders['cookie'] = request.headers.value(HttpHeaders.cookieHeader);
        seenHeaders['host'] = request.headers.value(HttpHeaders.hostHeader);

        final res = request.response;
        res.statusCode = 200;
        res.headers.set(HttpHeaders.contentTypeHeader, 'text/event-stream; charset=utf-8');
        res.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        res.bufferOutput = false;
        res.write('data: ${jsonEncode({'v': 1, 'serverUrl': 'https://dsh.r2049.cn', 'status': 'connecting'})}\n\n');
        await res.flush();
        res.write(': heartbeat\n\n');
        await res.flush();
        // Multi-line SSE data payload split across two data: lines.
        res.write('event: state\ndata: {"v":1,"serverUrl":"https://dsh.r2049.cn",\n');
        res.write('data: "signedIn":true,"account":"bob@example.test","status":"connected","connectedHostIds":["h1"]}\n\n');
        await res.flush();
        await pushThird.future;
        try {
          res.write('data: ${jsonEncode({'v': 1, 'status': 'error', 'error': 'late'})}\n\n');
          await res.flush();
        } on Object {
          // Client already closed the SSE socket on cancel.
        } finally {
          await res.close().catchError((Object _) {});
          if (!thirdSent.isCompleted) thirdSent.complete();
        }
      });

      final connection = DshConnection(
        Uri(scheme: 'http', host: '127.0.0.1', port: server.port),
        hostHeader: '127.0.0.1:${server.port}',
        cookie: DshCookie(name: 'dsh-go-agents-auth', value: 'sse-tok', authority: '127.0.0.1:${server.port}'),
      );
      addTearDown(connection.close);

      final received = <RemoteAccountState>[];
      final errors = <Object>[];
      final twoSeen = Completer<void>();
      final sub = connection.watchRemoteAccount().listen((state) {
        received.add(state);
        if (received.length == 2 && !twoSeen.isCompleted) twoSeen.complete();
      }, onError: errors.add);

      await twoSeen.future.timeout(const Duration(seconds: 5));
      expect(seenUri?.path, '/dsh-go/v1/remote-account');
      expect(seenUri?.queryParameters, {'watch': '1'});
      expect(seenHeaders['accept'], 'text/event-stream');
      expect(seenHeaders['accept-encoding'], 'identity');
      expect(seenHeaders['cookie'], 'dsh-go-agents-auth=sse-tok');
      expect(seenHeaders['host'], '127.0.0.1:${server.port}');

      expect(received, hasLength(2));
      expect(received[0].status, RemoteAccountStatus.connecting);
      expect(received[0].signedIn, isFalse);
      expect(received[1].status, RemoteAccountStatus.connected);
      expect(received[1].signedIn, isTrue);
      expect(received[1].account, 'bob@example.test');
      expect(received[1].connectedHostId, 'h1');
      expect(received[1].connectedHostIds, ['h1']);

      await sub.cancel();
      pushThird.complete();
      await thirdSent.future.timeout(const Duration(seconds: 3));
      expect(received, hasLength(2));
      expect(errors, isEmpty);
    });

    test('watchRemoteAccount emits DshHttpException on non-200 status', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.statusCode = 403;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'error': {'code': 'forbidden', 'message': 'token rejected'}}));
        await request.response.close();
      });

      final connection = DshConnection(Uri(scheme: 'http', host: '127.0.0.1', port: server.port));
      addTearDown(connection.close);

      await expectLater(
        connection.watchRemoteAccount().drain<void>(),
        throwsA(
          isA<DshHttpException>()
              .having((e) => e.statusCode, 'statusCode', 403)
              .having((e) => e.message, 'message', 'token rejected'),
        ),
      );
    });
  });
}
