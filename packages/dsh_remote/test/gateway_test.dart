import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

import 'support/fake_remote.dart';
import 'support/fake_rtc.dart';

const _primary = 'https://accounts.example:9443';
const _a = 'https://alpha.example.net:8443';
const _b = 'https://beta.example.org:7443';
const _mux = MuxOptions(readyTimeout: Duration(seconds: 4), retryCaps: [Duration(milliseconds: 30)]);

Map<String, Object?> _shared(String origin) => {
  'lane': 'standard',
  'gatewayId': 'opaque / id',
  'apiBaseUrl': origin,
  'deviceWsUrl': '${origin.replaceFirst('http', 'ws')}/ws/v1/connect',
};

// Capture destinations at the actual HTTP / WS boundary, then use separate
// loopback listeners instead of relying on DNS or trusted test certificates.
class _Wire implements HttpClient {
  _Wire(this.ports);
  final Map<String, int> ports;
  final http = HttpClient();
  final requests = <Uri>[];
  final sockets = <Uri>[];
  final leaseAck = Completer<void>();
  bool failFirstGateway = false;
  Uri? deniedSocket;

  Iterable<Uri> get turns => requests.where((u) => u.path == '/api/v1/turn/credentials');
  Iterable<Uri> get discoveries => requests.where((u) => u.path.startsWith('/api/v1/routing/'));

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    requests.add(url);
    return http.openUrl(method, url.replace(scheme: 'http', host: '127.0.0.1', port: ports[url.authority]!));
  }

  Future<WebSocket> connect(Uri url, Duration timeout) async {
    sockets.add(url);
    if (deniedSocket != null) return WebSocket.connect(deniedSocket.toString());
    if (failFirstGateway && url.authority == Uri.parse(_a).authority) throw const SocketException('unreachable');
    final local = url.replace(scheme: 'ws', host: '127.0.0.1', port: ports[url.authority]!);
    return FakeControlSocket(await WebSocket.connect(local.toString()).timeout(timeout));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('connectHost gateway selection', () {
    late FakeRemoteServer server;
    late FakeRemoteHost host;
    late RemoteHost target;
    late MemorySecretStore secrets;
    late RemoteAccount account;
    late _Wire wire;
    late String assigned;

    RemoteAccount openAccount() => RemoteAccount(
      secrets: secrets,
      serverUrl: _primary,
      httpClient: wire,
      socketConnector: wire.connect,
      controlTracer: (direction, frame) {
        if (frame['type'] == 'connection.lease.ack' && !wire.leaseAck.isCompleted) wire.leaseAck.complete();
      },
    );

    Future<DshClient> connect([RemoteHost? other]) => account.connectHost(other ?? target, muxOptions: _mux);

    Future<FakeRtcNetwork> enableRtc() async {
      final network = FakeRtcNetwork();
      server.webrtc = true;
      server.iceServers = [
        {'urls': ['stun:stun.example:3478', 'turn:turn.example:3478']},
      ];
      await host.goOffline();
      host.webrtc = true;
      host.rtcNetwork = network;
      await host.goOnline();
      account.peerConnector = network.connector;
      return network;
    }

    void expectRoutes(List<String> sockets, List<String> turns) {
      expect(wire.sockets, [for (final url in sockets) Uri.parse('${url.replaceFirst('http', 'ws')}/ws/v1/connect')]);
      expect(wire.turns.map((u) => u.origin), turns);
      expect(wire.turns.map((u) => u.queryParameters['connection_id']), server.turnRequests);
      expect(wire.requests.where((u) => !wire.turns.contains(u)).map((u) => u.origin), everyElement(_primary));
    }

    setUp(() async {
      server = await FakeRemoteServer.start();
      server.controlResume = true;
      assigned = _a;
      server.gatewayForHost = (_) => _shared(assigned);
      final first = await server.listenGateway();
      final second = await server.listenGateway();
      wire = _Wire({
        Uri.parse(_primary).authority: server.url.port,
        Uri.parse(_a).authority: first.port,
        Uri.parse(_b).authority: second.port,
      });
      host = await FakeRemoteHost.start(server);
      host.handlers['session/list'] = (_) => {
        'ok': true,
        'value': {'items': <Object?>[]},
      };
      secrets = MemorySecretStore();
      account = openAccount();
      addTearDown(() async {
        await account.close();
        wire.http.close(force: true);
        await host.close();
        await first.close(force: true);
        await second.close(force: true);
        await server.close();
        expect(server.protocolErrors, isEmpty);
      });
      await account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
      target = (await account.listHosts()).single;
    });

    test('a denied Control upgrade does not refresh credentials or retry another gateway', () async {
      final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxy.close(force: true));
      proxy.listen((request) {
        request.response.statusCode = HttpStatus.forbidden;
        unawaited(request.response.close());
      });
      wire.deniedSocket = Uri.parse('ws://127.0.0.1:${proxy.port}/ws/v1/connect');
      await expectLater(
        connect(),
        throwsA(isA<RemoteConnectException>().having((e) => e.code, 'code', 'PERMISSION_DENIED')),
      );
      expect(server.refreshCount, 0);
      expect(wire.discoveries, hasLength(1));
      expectRoutes([_a], []);
    });

    test('an active leased LAN channel migrates once without learning a direct cooldown', () async {
      final network = await enableRtc();
      final client = await connect();
      final initial = client.remoteCarrier!.session!;
      final generation = client.mux.generation;
      final me = (await account.currentUser())!.deviceId;
      await wire.leaseAck.future.timeout(const Duration(seconds: 3));
      expect(server.links.values.single.leases, contains(me));
      expect(initial.networkDiagnostics!.gatewayLane, RemoteGatewayLane.other);
      final recovered = client.remoteCarrier!.states.firstWhere(
        (s) => s.isConnected && client.mux.generation != generation,
      );
      assigned = _b;
      server.expireAccessTokens(deviceId: me);
      await server.dropControl(me, code: 1013, reason: 'rediscover gateway');
      final current = await recovered.timeout(const Duration(seconds: 5));
      expect(current.transport, 'lan');
      expect(network.clients, hasLength(2));
      expect(network.clients.first.closed, isTrue);
      expect(initial.isClosed, isTrue);
      expect(host.handshakes.toSet(), hasLength(2));
      expect(server.refreshCount, 1);
      expect(server.clientHellos, hasLength(2));
      for (final hello in server.clientHellos) {
        expect(hello, isNot(contains('recoveryTickets')));
        expect(hello['capabilities'], contains('gateway.discovery.v1'));
      }
      expect(wire.discoveries, hasLength(2));
      expectRoutes([_a, _b], [_a, _b]);
      expect(await client.listSessions(), isEmpty);
    });

    for (final handshake in [false, true]) {
      test('one cold open evicts a stale gateway on ${handshake ? 'Noise' : 'dial'} failure without 1013', () async {
        await connect();
        await account.close();
        account = openAccount();
        wire.sockets.clear();
        wire.requests.clear();
        assigned = _b;
        server.dropNextHandshake = handshake;
        wire.failFirstGateway = !handshake;
        final client = await connect();
        expect(await client.listSessions(), isEmpty);
        expect(wire.discoveries, hasLength(1));
        expectRoutes([_a, _b], []);
        await connect();
        expect(wire.discoveries, hasLength(1));
        expectRoutes([_a, _b, _b], []);
      });
    }

    test('direct, TURN and relay fallback stay on the same discovered gateway', () async {
      final network = await enableRtc();
      network.outcome = FakeRtcOutcome.fail;
      final client = await connect();
      expect(client.remoteCarrier!.state!.transport, 'relay');
      expect(network.policies, [RemoteIceTransportPolicy.all, RemoteIceTransportPolicy.relay]);
      expect(server.turnRequests.toSet(), hasLength(2));
      expect(wire.discoveries, hasLength(1));
      expectRoutes([_a, _a], [_a, _a]);
    });

    test('cold hits do not renew the original five-minute TTL; targets have separate keys', () async {
      await connect();
      final key = secrets.values.keys.singleWhere((k) => k.contains('.gateway.'));
      final entry = jsonDecode(secrets.values[key]!) as Map<String, Object?>;
      entry['savedAt'] = DateTime.now().subtract(const Duration(minutes: 4)).millisecondsSinceEpoch;
      final previous = secrets.values[key] = jsonEncode(entry);
      assigned = _b;
      final other = await FakeRemoteHost.start(server);
      addTearDown(other.close);
      await connect((await account.listHosts()).singleWhere((h) => h.id == other.deviceId));
      await connect();
      expect(secrets.values[key], previous);
      entry['savedAt'] = DateTime.now().subtract(const Duration(minutes: 5)).millisecondsSinceEpoch;
      secrets.values[key] = jsonEncode(entry);
      await connect();
      expectRoutes([_a, _b, _a, _b], []);
      expect(wire.discoveries.map((u) => u.pathSegments.last), [target.id, other.deviceId, target.id]);
    });

    test('a delayed dial failure cannot erase a newer cold connection’s route', () async {
      await connect();
      await account.close();
      final dialing = Completer<void>();
      final release = Completer<void>();
      final older = RemoteAccount(
        secrets: secrets,
        serverUrl: _primary,
        httpClient: wire,
        socketConnector: (url, timeout) async {
          dialing.complete();
          await release.future;
          throw const SocketException('retired dial');
        },
      );
      addTearDown(older.close);
      final failedOpen = expectLater(older.connectHost(target), throwsA(isA<RemoteConnectException>()));
      await dialing.future.timeout(const Duration(seconds: 3));
      final failedAttempt = older.activeClient!.remoteCarrier!.failures.first;

      final key = secrets.values.keys.singleWhere((k) => k.contains('.gateway.'));
      secrets.values.remove(key);
      assigned = _b;
      account = openAccount();
      await connect();
      release.complete();
      await failedAttempt.timeout(const Duration(seconds: 3));
      await older.close();
      await failedOpen;
      await connect();
      expect(wire.discoveries, hasLength(2));
      expectRoutes([_a, _b, _b], []);
    });

    test('neither another account nor a rotated client inherits a previous route', () async {
      await connect();
      final device = (await account.currentUser())!.deviceId;
      await account.close();
      final key = secrets.values.keys.singleWhere((k) => k.endsWith('.credentials'));
      final credentials = jsonDecode(secrets.values[key]!) as Map<String, Object?>;
      credentials['account'] = 'another@example.test';
      secrets.values[key] = jsonEncode(credentials);
      account = openAccount();
      assigned = _b;
      await connect();
      await account.close();

      server.devices[device]!.revoked = true;
      account = openAccount();
      final rotated = await account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
      expect(rotated.deviceId, isNot(device));
      await connect();
      expect(wire.discoveries, hasLength(3));
      expectRoutes([_a, _b, _b], []);
    });

    test('cached gateway refusal is terminal and never triggers fallback or rediscovery', () async {
      await connect();
      wire.requests.clear();
      server.rejectHelloWith = 'MEMBERSHIP_REQUIRED';
      await expectLater(
        connect(),
        throwsA(isA<RemoteConnectException>().having((e) => e.code, 'code', 'MEMBERSHIP_REQUIRED')),
      );
      expect(wire.discoveries, isEmpty);
      expectRoutes([_a, _a], []);
    });
  });

  group('Host gateway REST compatibility', () {
    late HttpServer server;
    late _Wire wire;
    late String text;
    late int status;
    final paths = <String>[];

    RemoteServerApi api(String base) {
      wire.ports[Uri.parse(base).authority] = server.port;
      return RemoteServerApi(base, httpClient: wire);
    }

    Future<Uri> discover(String base, Object? body) {
      text = jsonEncode(body);
      return api(base).discoverHostGateway('device', 'target/host');
    }

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      wire = _Wire({});
      paths.clear();
      status = 200;
      server.listen((request) async {
        paths.add(request.uri.path);
        expect(request.headers.value(HttpHeaders.authorizationHeader), 'Bearer device');
        if (status == 302) request.response.headers.set(HttpHeaders.locationHeader, '/redirected');
        request.response.statusCode = status;
        request.response.write(text);
        await request.response.close();
      });
    });

    tearDown(() async {
      wire.http.close(force: true);
      await server.close(force: true);
    });

    test('server-selected endpoints conform to the upstream 7487b22b gateway vectors', () async {
      final fixture = File('test/fixtures/protocol-v1/account/gateway-discovery.json');
      final vectors = jsonDecode(await fixture.readAsString()) as List<Object?>;
      for (final vector in vectors.cast<Map<String, Object?>>()) {
        final origin = vector['origin'] as String?;
        final result = discover(vector['server']! as String, vector['route']);
        await expectLater(
          result,
          origin == null
              ? throwsA(isA<RemoteApiException>().having((e) => e.code, 'code', 'INVALID_MESSAGE'))
              : completion(Uri.parse(origin)),
          reason: vector['name']! as String,
        );
      }
      expect(paths, everyElement('/api/v1/routing/hosts/target%2Fhost'));
    });

    test('only same-origin legacy routes may omit WS, including on hosted deployments', () async {
      const pro = 'https://test-pro.r2049.cn';
      expect(await discover(pro, {'lane': 'standard'}), Uri.parse(pro));
      expect(await discover(_primary, {'lane': 'standard', 'apiBaseUrl': _primary}), Uri.parse(_primary));
      expect(await discover(pro, _shared(_a)), Uri.parse(_a));
      final shared = _shared(_a);
      for (final body in <Map<String, Object?>>[
        {...shared, 'gatewayId': null},
        {...shared, 'gatewayId': '  '},
        {...shared, 'deviceWsUrl': 'wss://alpha.example.net:8443/ws/v1/connect?'},
        {'lane': 'standard', 'deviceWsUrl': null},
        {'lane': 'standard', 'apiBaseUrl': null},
        {'lane': 'standard', 'gatewayId': 'node'},
        {'lane': 'standard', 'gatewayId': 'node', 'apiBaseUrl': _primary},
        _shared('https://alpha.example.net:65536'),
        _shared('$_a/'),
      ]) {
        await expectLater(
          discover(_primary, body),
          throwsA(isA<RemoteApiException>().having((e) => e.code, 'code', 'INVALID_MESSAGE')),
        );
      }
    });

    test('only legacy discovery 404s fall back; redirects, target and service errors propagate', () async {
      final client = api(_primary);
      Future<Uri> getRoute() => client.discoverHostGateway('device', 'target');
      status = 404;
      for (final body in [
        '',
        'Not found',
        for (final code in ['NOT_FOUND', 'METHOD_NOT_FOUND', 'REQUEST_FAILED', 'INVALID_MESSAGE'])
          jsonEncode({'error': {'code': code}}),
      ]) {
        text = body;
        expect(await getRoute(), Uri.parse(_primary));
      }
      text = '';
      await expectLater(
        client.device('device', 'target'),
        throwsA(isA<RemoteApiException>().having((e) => e.code, 'code', 'DEVICE_NOT_FOUND')),
      );
      for (final (http, code) in [
        (404, 'DEVICE_NOT_FOUND'),
        (409, 'HOST_OFFLINE'),
        (403, 'MEMBERSHIP_REQUIRED'),
        (503, 'SERVICE_UNAVAILABLE'),
      ]) {
        status = http;
        text = jsonEncode({'error': {'code': code}});
        await expectLater(
          getRoute(),
          throwsA(
            isA<RemoteApiException>()
                .having((e) => e.code, 'code', code)
                .having((e) => e.retryable, 'retryable', http == 503),
          ),
        );
      }
      status = 302;
      text = '';
      await expectLater(getRoute(), throwsA(isA<RemoteApiException>()));
      await expectLater(
        client.turnCredentials('device', 'link', gateway: Uri.parse(_primary)),
        throwsA(isA<RemoteApiException>()),
      );
      expect(paths, isNot(contains('/redirected')));
    });
  });
}
