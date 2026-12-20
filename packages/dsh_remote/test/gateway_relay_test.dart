import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashes;
import 'package:dsh_remote/dsh_remote.dart';
import 'package:dsh_remote/src/util/bytes.dart';
import 'package:test/test.dart';

import 'support/gateway_peer.dart';

/// Minimal loopback `dsh-go-relay/1` dial server for integration tests.
class _LoopbackRelay {
  _LoopbackRelay._(this._server, {required this.basePath});

  final HttpServer _server;
  final String basePath;
  final List<({Uri uri, Map<String, Object?> dial})> seenDials = [];
  String? requiredToken;
  GatewayPeer? peer;
  String? errorCode;
  String? errorMessage;
  bool closeBeforeReady = false;
  bool sendBinaryBeforeReady = false;
  bool stallBeforeReady = false;
  bool injectTextAfterReady = false;

  String get url => 'http://127.0.0.1:${_server.port}$basePath';

  static Future<_LoopbackRelay> start({String basePath = ''}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final relay = _LoopbackRelay._(server, basePath: basePath);
    server.listen(relay._handle);
    return relay;
  }

  Future<void> _handle(HttpRequest request) async {
    final expectedPath = '$basePath/v1/dial';
    if (request.uri.path != expectedPath || !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final ws = await WebSocketTransformer.upgrade(request);
    if (closeBeforeReady) {
      await ws.close(4004, 'closed early');
      return;
    }
    if (sendBinaryBeforeReady) {
      ws.add(Uint8List.fromList([1, 2, 3]));
      return;
    }

    late final StreamSubscription<Object?> sub;
    final bridged = StreamController<List<int>>();
    var isReady = false;

    sub = ws.listen(
      (Object? event) {
        if (!isReady) {
          if (event is! String) return;
          final dial = (jsonDecode(event) as Map).cast<String, Object?>();
          seenDials.add((uri: request.uri, dial: dial));
          if (stallBeforeReady) return;
          if (requiredToken != null && dial['auth'] != requiredToken) {
            ws.add(jsonEncode({'type': 'error', 'code': 'unauthorized', 'message': 'invalid relay token'}));
            unawaited(ws.close(4001, 'unauthorized'));
            return;
          }
          if (errorCode != null) {
            ws.add(jsonEncode({'type': 'error', 'code': errorCode, 'message': errorMessage ?? errorCode}));
            unawaited(ws.close(4004, errorCode));
            return;
          }
          final host = peer;
          if (host == null) {
            ws.add(jsonEncode({'type': 'error', 'code': 'host-offline', 'message': 'host is offline'}));
            unawaited(ws.close(4004, 'host-offline'));
            return;
          }
          isReady = true;
          ws.add(jsonEncode({'type': 'ready', 'streamId': 'stream-1'}));
          if (injectTextAfterReady) {
            ws.add(jsonEncode({'type': 'notice', 'info': 'ignore-me'}));
          }
          host.attach(_BridgedServerChannel(ws, bridged.stream, sub));
          return;
        }
        if (event is List<int> && !bridged.isClosed) {
          bridged.add(Uint8List.fromList(event));
        }
      },
      onDone: () {
        if (!bridged.isClosed) unawaited(bridged.close());
      },
      onError: (_) {
        if (!bridged.isClosed) unawaited(bridged.close());
      },
    );
  }

  Future<void> close() => _server.close(force: true);
}

class _BridgedServerChannel implements GatewayByteChannel {
  _BridgedServerChannel(this._ws, this.input, this._sub);

  final WebSocket _ws;
  @override
  final Stream<List<int>> input;
  final StreamSubscription<Object?> _sub;

  @override
  void write(List<int> bytes) {
    if (_ws.readyState == WebSocket.open) _ws.add(Uint8List.fromList(bytes));
  }

  @override
  Future<void> close() async {
    await _sub.cancel();
    await _ws.close(WebSocketStatus.normalClosure);
  }

  @override
  void destroy() {
    unawaited(_sub.cancel());
    unawaited(_ws.close(WebSocketStatus.goingAway));
  }
}

void main() {
  group('gatewayRelayKeyHash', () {
    test('computes 43-char unpadded base64url SHA-256 distinct from 16-hex gatewayKeyHash', () {
      const pubKey = 'OS0XSjizsb6vrx_oJIcIQcX6UxvG6v22QCwSRmRIjBw';
      final raw = fromBase64Url(pubKey);
      expect(raw.length, 32);

      final expected = toBase64Url(hashes.sha256.convert(raw).bytes);
      final actual = gatewayRelayKeyHash(pubKey);
      expect(actual, expected);
      expect(actual, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
      expect(actual, isNot(equals(gatewayKeyHash(pubKey))));
    });

    test('rejects invalid or non-32-byte public keys', () {
      expect(() => gatewayRelayKeyHash('not!base64'), throwsArgumentError);
      expect(() => gatewayRelayKeyHash(toBase64Url(Uint8List(16))), throwsArgumentError);
      expect(() => gatewayRelayKeyHash(''), throwsArgumentError);
    });
  });

  group('normalizeGatewayRelayUrl', () {
    test('normalizes https/wss and strips trailing slashes while preserving subpaths', () {
      expect(normalizeGatewayRelayUrl('https://relay.example.com'), 'https://relay.example.com');
      expect(normalizeGatewayRelayUrl('  https://relay.example.com///  '), 'https://relay.example.com');
      expect(normalizeGatewayRelayUrl('wss://relay.example.com/relay/'), 'https://relay.example.com/relay');
      expect(normalizeGatewayRelayUrl('wss://relay.example.com:443/a/b/'), 'https://relay.example.com/a/b');
      expect(normalizeGatewayRelayUrl('https://relay.example.com:8443/sub/'), 'https://relay.example.com:8443/sub');
    });

    test('allows http/ws only for loopback and private hosts', () {
      for (final (input, expected) in [
        ('http://127.0.0.1:8787/', 'http://127.0.0.1:8787'),
        ('ws://127.0.0.1:8787/relay/', 'http://127.0.0.1:8787/relay'),
        ('ws://localhost:80/sub', 'http://localhost/sub'),
        ('http://192.168.1.10:8787/gw/', 'http://192.168.1.10:8787/gw'),
        ('http://10.0.0.5:8787', 'http://10.0.0.5:8787'),
        ('http://172.16.0.1:8787', 'http://172.16.0.1:8787'),
        ('http://100.64.0.1:8787', 'http://100.64.0.1:8787'),
        ('http://[::1]:8787/relay/', 'http://[::1]:8787/relay'),
        ('ws://[fd00::1]:8787/r/', 'http://[fd00::1]:8787/r'),
        ('http://desk.local:8787', 'http://desk.local:8787'),
      ]) {
        expect(normalizeGatewayRelayUrl(input), expected, reason: input);
      }
    });

    test('rejects insecure public hosts, userInfo, query, fragment, missing or bad schemes', () {
      for (final invalid in [
        '',
        '   ',
        'relay.example.com',
        'ftp://relay.example.com',
        'http://relay.example.com',
        'ws://relay.example.com/relay',
        'http://8.8.8.8:8787',
        'http://[::ffff:127.0.0.1]:8787',
        'https://user:pass@relay.example.com',
        'https://@relay.example.com',
        'https://relay.example.com?token=1',
        'https://relay.example.com?',
        'https://relay.example.com#frag',
        'https://relay.example.com#',
        'https://relay.example.com:0',
        'https://relay.example.com/a\nb',
        'https://relay.example.com/\x00',
      ]) {
        expect(() => normalizeGatewayRelayUrl(invalid), throwsArgumentError, reason: invalid);
      }
    });
  });

  group('GatewayPairLink with relay', () {
    final key = X25519KeyPair.generate().publicKeyBase64Url;
    final secret = toBase64Url(randomBytes(16));

    test('round-trips LAN-only, relay-only, and LAN+relay with subpath', () {
      final lanOnly = GatewayPairLink(key: key, secret: secret, name: 'Desk', addresses: const ['192.168.1.5:47116']);
      final lanUri = lanOnly.toUri();
      expect(lanUri.queryParameters.containsKey('r'), isFalse);
      expect(lanUri.queryParameters['a'], '192.168.1.5:47116');
      final lanParsed = GatewayPairLink.tryParse(lanUri.toString())!;
      expect(lanParsed.addresses, ['192.168.1.5:47116']);
      expect(lanParsed.relay, isNull);

      final relayOnly = GatewayPairLink(
        key: key,
        secret: secret,
        name: 'Office',
        relay: 'wss://relay.example.com/sub/',
      );
      final relayUri = relayOnly.toUri();
      expect(relayUri.queryParameters.containsKey('a'), isFalse);
      expect(relayUri.queryParameters['r'], 'https://relay.example.com/sub');
      final relayParsed = GatewayPairLink.tryParse(relayUri.toString())!;
      expect(relayParsed.addresses, isEmpty);
      expect(relayParsed.relay, 'https://relay.example.com/sub');

      final both = GatewayPairLink(
        key: key,
        secret: secret,
        name: 'Home',
        addresses: const ['10.0.0.2:47116'],
        relay: 'https://relay.example.com/gw',
      );
      final bothParsed = GatewayPairLink.tryParse(both.toUri().toString())!;
      expect(bothParsed.addresses, ['10.0.0.2:47116']);
      expect(bothParsed.relay, 'https://relay.example.com/gw');
    });

    test('rejects invalid relay parameter or links with neither addresses nor relay', () {
      for (final bad in [
        'dshgo://pair?v=1&k=$key&s=$secret',
        'dshgo://pair?v=1&k=$key&s=$secret&a=junk',
        'dshgo://pair?v=1&k=$key&s=$secret&a=10.0.0.1:47116&r=',
        'dshgo://pair?v=1&k=$key&s=$secret&a=10.0.0.1:47116&r=http%3A%2F%2Frelay.example.com',
        'dshgo://pair?v=1&k=$key&s=$secret&a=10.0.0.1:47116&r=not-a-url',
        'dshgo://pair?v=1&k=$key&s=$secret&r=https%3A%2F%2Frelay.example.com%3Fq%3D1',
      ]) {
        expect(GatewayPairLink.tryParse(bad), isNull, reason: bad);
      }
    });
  });

  group('RelayGatewayChannel over loopback WebSocket relay', () {
    test('completes dial handshake, Noise IK session, and bidirectional stream mux over subpath relay', () async {
      final relay = await _LoopbackRelay.start(basePath: '/sub/relay');
      addTearDown(relay.close);

      final host = GatewayPeer(pairSecret: 'pair-sec');
      relay
        ..peer = host
        ..requiredToken = 'tok-123'
        ..injectTextAfterReady = true;

      final hostKey = host.keys.publicKeyBase64Url;
      final expectedHash = gatewayRelayKeyHash(hostKey);

      final channel = await connectRelayGatewayChannel(relay.url, hostKey, auth: 'tok-123');
      expect(channel.streamId, 'stream-1');
      expect(relay.seenDials.single.uri.path, '/sub/relay/v1/dial');
      expect(relay.seenDials.single.uri.queryParameters, {'id': expectedHash});
      expect(relay.seenDials.single.dial, {'type': 'dial', 'v': 1, 'target': expectedHash, 'auth': 'tok-123'});

      final session = await GatewaySession.connect(
        channel,
        identity: GatewayIdentity.generate(),
        hostKey: hostKey,
        name: 'Phone',
        platform: 'android',
        pair: 'pair-sec',
      );
      expect(session.host.name, 'Desk');
      expect(session.host.token, 'tok-1');

      final stream = session.open('agents');
      await stream.write(utf8.encode('hello-via-relay'));
      expect(utf8.decode((await host.next(1, stream: 1)).content), 'hello-via-relay');

      host.send(1, 1, utf8.encode('reply-via-relay'));
      expect(utf8.decode(await stream.data.first), 'reply-via-relay');

      final incomingFuture = session.incoming.first;
      host.send(0, 2, utf8.encode('{"service":"hive"}'));
      final hive = await incomingFuture;
      expect((hive.id, hive.service), (2, 'hive'));

      await session.close();
    });

    test('chunks binary writes larger than 64 KiB cleanly over the relay', () async {
      final received = <int>[];
      final done = Completer<void>();
      final big = Uint8List.fromList(List<int>.generate(150 << 10, (i) => i & 0xff));

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final frameSizes = <int>[];
      server.listen((request) async {
        final ws = await WebSocketTransformer.upgrade(request);
        var ready = false;
        ws.listen((Object? event) {
          if (!ready && event is String) {
            ready = true;
            ws.add(jsonEncode({'type': 'ready', 'streamId': 'chunk-1'}));
            return;
          }
          if (ready && event is List<int>) {
            frameSizes.add(event.length);
            received.addAll(event);
            if (received.length >= big.length && !done.isCompleted) done.complete();
          }
        });
      });

      final channel = await connectRelayGatewayChannel(
        'http://127.0.0.1:${server.port}',
        X25519KeyPair.generate().publicKeyBase64Url,
      );
      channel.write(big);
      await done.future.timeout(const Duration(seconds: 5));
      expect(received, big);
      expect(frameSizes.length, 3);
      expect(frameSizes.every((size) => size <= (64 << 10)), isTrue);
      await channel.close();
    });

    test('omits auth field when null or empty', () async {
      final relay = await _LoopbackRelay.start();
      addTearDown(relay.close);
      final host = GatewayPeer(pairSecret: 's');
      relay.peer = host;

      final channel = await connectRelayGatewayChannel(relay.url, host.keys.publicKeyBase64Url, auth: '');
      expect(relay.seenDials.single.dial.containsKey('auth'), isFalse);
      await channel.close();
    });

    test('maps relay error frames and premature close to expected GatewayException codes', () async {
      final relay = await _LoopbackRelay.start();
      addTearDown(relay.close);
      final hostKey = X25519KeyPair.generate().publicKeyBase64Url;

      for (final (serverCode, expectedCode) in [
        ('host-offline', 'unreachable'),
        ('offline', 'unreachable'),
        ('unreachable', 'unreachable'),
        ('unauthorized', 'relay-auth'),
        ('relay-auth', 'relay-auth'),
        ('busy', 'busy'),
        ('rate-limit', 'busy'),
        ('timeout', 'unreachable'),
        ('bad-request', 'relay-error'),
        ('invalid-target', 'relay-error'),
        ('unknown', 'relay-error'),
        ('expired', 'relay-error'),
        ('version', 'relay-error'),
      ]) {
        relay
          ..errorCode = serverCode
          ..errorMessage = 'msg-$serverCode'
          ..closeBeforeReady = false
          ..sendBinaryBeforeReady = false
          ..stallBeforeReady = false;
        await expectLater(
          connectRelayGatewayChannel(relay.url, hostKey),
          throwsA(
            isA<GatewayException>()
                .having((e) => e.code, 'code', expectedCode)
                .having((e) => e.message, 'message', 'msg-$serverCode'),
          ),
          reason: serverCode,
        );
      }

      relay
        ..errorCode = null
        ..closeBeforeReady = true;
      await expectLater(
        connectRelayGatewayChannel(relay.url, hostKey),
        throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'unreachable')),
      );

      relay
        ..closeBeforeReady = false
        ..sendBinaryBeforeReady = true;
      await expectLater(
        connectRelayGatewayChannel(relay.url, hostKey),
        throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'unreachable')),
      );

      relay
        ..sendBinaryBeforeReady = false
        ..stallBeforeReady = true;
      await expectLater(
        connectRelayGatewayChannel(relay.url, hostKey, timeout: const Duration(milliseconds: 120)),
        throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'unreachable')),
      );
    });
  });

  group('GatewayDialer LAN + Relay orchestration', () {
    test('dials relay directly when target has no LAN addresses', () async {
      final relay = await _LoopbackRelay.start(basePath: '/gw');
      addTearDown(relay.close);
      final host = GatewayPeer(pairSecret: 's');
      relay.peer = host;

      var lanCalled = false;
      var finderCalled = false;
      String? usedAddress;
      GatewayPath? usedPath;

      final dialer = GatewayDialer(
        identity: GatewayIdentity.generate(),
        name: 'Phone',
        platform: 'android',
        connector: (h, p, t) async {
          lanCalled = true;
          throw const SocketException('should not run');
        },
        finder: (_) async {
          finderCalled = true;
          return const [];
        },
      );

      final session = await dialer.dial(
        GatewayTarget(key: host.keys.publicKeyBase64Url, relay: relay.url),
        pair: 's',
        onAddress: (a) => usedAddress = a,
        onPath: (p) => usedPath = p,
      );
      expect(lanCalled, isFalse);
      expect(finderCalled, isFalse);
      expect(usedAddress, isNull);
      expect(usedPath, GatewayPath.relay);
      await session.close();
    });

    test('prefers LAN and skips relay when LAN succeeds within head start', () async {
      final identity = GatewayIdentity.generate();
      final host = GatewayPeer(knownDevices: {identity.publicKey});
      var relayCalled = false;
      String? usedAddress;
      GatewayPath? usedPath;

      final dialer = GatewayDialer(
        identity: identity,
        name: 'Phone',
        platform: 'android',
        lanHeadStart: const Duration(milliseconds: 500),
        connector: (address, port, timeout) async {
          final (mine, theirs) = memoryChannels();
          host.attach(theirs);
          return mine;
        },
        relayConnector: (url, key, {auth, required timeout}) async {
          relayCalled = true;
          throw const GatewayException('unreachable', 'should not run');
        },
      );

      final session = await dialer.dial(
        GatewayTarget(
          key: host.keys.publicKeyBase64Url,
          addresses: const ['10.0.0.2:47116'],
          relay: 'https://relay.example.com',
        ),
        onAddress: (a) => usedAddress = a,
        onPath: (p) => usedPath = p,
      );
      expect(relayCalled, isFalse);
      expect(usedAddress, '10.0.0.2:47116');
      expect(usedPath, GatewayPath.lan);
      await session.close();
    });

    test('falls back to relay immediately when LAN fails before head start', () async {
      final identity = GatewayIdentity.generate();
      final host = GatewayPeer(knownDevices: {identity.publicKey});
      GatewayPath? usedPath;
      String? seenAuth;

      final dialer = GatewayDialer(
        identity: identity,
        name: 'Phone',
        platform: 'android',
        lanHeadStart: const Duration(seconds: 5),
        connector: (_, _, _) async => throw const SocketException('refused'),
        finder: (_) async => const [],
        relayConnector: (url, key, {auth, required timeout}) async {
          seenAuth = auth;
          final (mine, theirs) = memoryChannels();
          host.attach(theirs);
          return mine;
        },
      );

      final watch = Stopwatch()..start();
      final session = await dialer.dial(
        GatewayTarget(
          key: host.keys.publicKeyBase64Url,
          addresses: const ['10.0.0.2:47116'],
          relay: 'https://relay.example.com',
          relayToken: 'rtok',
        ),
        onPath: (p) => usedPath = p,
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(seenAuth, 'rtok');
      expect(usedPath, GatewayPath.relay);
      await session.close();
    });

    test('starts relay after lanHeadStart when LAN stalls and cleans up late LAN channel', () async {
      final identity = GatewayIdentity.generate();
      final host = GatewayPeer(knownDevices: {identity.publicKey});
      final lanGate = Completer<void>();
      var lateLanDestroyed = false;
      final paths = <GatewayPath>[];

      final dialer = GatewayDialer(
        identity: identity,
        name: 'Phone',
        platform: 'android',
        lanHeadStart: const Duration(milliseconds: 60),
        connector: (_, _, _) async {
          await lanGate.future;
          return _TrackingChannel(onDestroy: () => lateLanDestroyed = true);
        },
        finder: (_) async => const [],
        relayConnector: (url, key, {auth, required timeout}) async {
          final (mine, theirs) = memoryChannels();
          host.attach(theirs);
          return mine;
        },
      );

      final session = await dialer.dial(
        GatewayTarget(
          key: host.keys.publicKeyBase64Url,
          addresses: const ['10.0.0.9:47116'],
          relay: 'https://relay.example.com',
        ),
        onPath: paths.add,
      );
      expect(paths, [GatewayPath.relay]);

      lanGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(lateLanDestroyed, isTrue);
      expect(paths, [GatewayPath.relay]);
      await session.close();
    });

    test('never races one-time pair secret across LAN and Relay', () async {
      final events = <String>[];
      final host = GatewayPeer(pairSecret: 'one-time-secret');
      GatewayPath? usedPath;

      final dialer = GatewayDialer(
        identity: GatewayIdentity.generate(),
        name: 'Phone',
        platform: 'android',
        lanHeadStart: const Duration(milliseconds: 20),
        connector: (_, _, _) async {
          events.add('lan-start');
          await Future<void>.delayed(const Duration(milliseconds: 80));
          events.add('lan-fail');
          throw const SocketException('unreachable');
        },
        relayConnector: (url, key, {auth, required timeout}) async {
          events.add('relay-start');
          final (mine, theirs) = memoryChannels();
          host.attach(theirs);
          return mine;
        },
      );

      final session = await dialer.dial(
        GatewayTarget(
          key: host.keys.publicKeyBase64Url,
          addresses: const ['10.0.0.5:47116'],
          relay: 'https://relay.example.com',
        ),
        pair: 'one-time-secret',
        onPath: (p) => usedPath = p,
      );
      expect(events, ['lan-start', 'lan-fail', 'relay-start']);
      expect(usedPath, GatewayPath.relay);
      await session.close();
    });

    test('pair on LAN succeeding slower than lanHeadStart still never touches relay', () async {
      final host = GatewayPeer(pairSecret: 'one-time-secret');
      var relayCalled = false;
      GatewayPath? usedPath;

      final dialer = GatewayDialer(
        identity: GatewayIdentity.generate(),
        name: 'Phone',
        platform: 'android',
        lanHeadStart: const Duration(milliseconds: 20),
        connector: (_, _, _) async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
          final (mine, theirs) = memoryChannels();
          host.attach(theirs);
          return mine;
        },
        relayConnector: (url, key, {auth, required timeout}) async {
          relayCalled = true;
          throw const GatewayException('unreachable', 'should not run');
        },
      );

      final session = await dialer.dial(
        GatewayTarget(
          key: host.keys.publicKeyBase64Url,
          addresses: const ['10.0.0.5:47116'],
          relay: 'https://relay.example.com',
        ),
        pair: 'one-time-secret',
        onPath: (p) => usedPath = p,
      );
      expect(relayCalled, isFalse);
      expect(usedPath, GatewayPath.lan);
      await session.close();
    });

    test('propagates relay-auth instead of masking as unreachable when LAN also fails', () async {
      final dialer = GatewayDialer(
        identity: GatewayIdentity.generate(),
        name: 'Phone',
        platform: 'android',
        lanHeadStart: const Duration(milliseconds: 20),
        connector: (_, _, _) async => throw const SocketException('refused'),
        finder: (_) async => const [],
        relayConnector: (url, key, {auth, required timeout}) async =>
            throw const GatewayException('relay-auth', 'missing token'),
      );

      await expectLater(
        dialer.dial(
          GatewayTarget(
            key: X25519KeyPair.generate().publicKeyBase64Url,
            addresses: const ['10.0.0.5:47116'],
            relay: 'https://relay.example.com',
          ),
        ),
        throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'relay-auth')),
      );

      // Also verify pair != null path propagates relay-auth.
      await expectLater(
        dialer.dial(
          GatewayTarget(
            key: X25519KeyPair.generate().publicKeyBase64Url,
            addresses: const ['10.0.0.5:47116'],
            relay: 'https://relay.example.com',
          ),
          pair: 'sec',
        ),
        throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'relay-auth')),
      );
    });

    test('does not fail LAN when relay fails with relay-auth first during race', () async {
      final identity = GatewayIdentity.generate();
      final host = GatewayPeer(knownDevices: {identity.publicKey});
      GatewayPath? usedPath;

      final dialer = GatewayDialer(
        identity: identity,
        name: 'Phone',
        platform: 'android',
        lanHeadStart: const Duration(milliseconds: 20),
        connector: (_, _, _) async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          final (mine, theirs) = memoryChannels();
          host.attach(theirs);
          return mine;
        },
        finder: (_) async => const [],
        relayConnector: (url, key, {auth, required timeout}) async =>
            throw const GatewayException('relay-auth', 'wrong token'),
      );

      final session = await dialer.dial(
        GatewayTarget(
          key: host.keys.publicKeyBase64Url,
          addresses: const ['10.0.0.5:47116'],
          relay: 'https://relay.example.com',
        ),
        onPath: (p) => usedPath = p,
      );
      expect(usedPath, GatewayPath.lan);
      await session.close();
    });

    test('propagates busy and maps host-offline to unreachable when LAN and relay both fail', () async {
      final busyDialer = GatewayDialer(
        identity: GatewayIdentity.generate(),
        name: 'Phone',
        platform: 'android',
        lanHeadStart: const Duration(milliseconds: 20),
        connector: (_, _, _) async => throw const SocketException('refused'),
        finder: (_) async => const [],
        relayConnector: (url, key, {auth, required timeout}) async =>
            throw const GatewayException('busy', 'host is busy'),
      );
      await expectLater(
        busyDialer.dial(
          GatewayTarget(
            key: X25519KeyPair.generate().publicKeyBase64Url,
            addresses: const ['10.0.0.5:47116'],
            relay: 'https://relay.example.com',
          ),
        ),
        throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'busy')),
      );

      final relay = await _LoopbackRelay.start();
      addTearDown(relay.close);
      final offlineDialer = GatewayDialer(
        identity: GatewayIdentity.generate(),
        name: 'Phone',
        platform: 'android',
        lanHeadStart: const Duration(milliseconds: 20),
        connector: (_, _, _) async => throw const SocketException('refused'),
        finder: (_) async => const [],
      );
      await expectLater(
        offlineDialer.dial(
          GatewayTarget(
            key: X25519KeyPair.generate().publicKeyBase64Url,
            addresses: const ['10.0.0.5:47116'],
            relay: relay.url,
          ),
        ),
        throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'unreachable')),
      );
    });

    test('destroys losing mid-handshake channel without sending a second PING when relay wins', () async {
      final identity = GatewayIdentity.generate();
      final host = _ReplacingGatewayHost(knownDevices: {identity.publicKey});
      final lanReplyGate = Completer<void>();
      final lanEnteredHandshake = Completer<void>();
      var lanDestroyed = false;
      GatewayPath? usedPath;

      final dialer = GatewayDialer(
        identity: identity,
        name: 'Phone',
        platform: 'android',
        lanHeadStart: const Duration(milliseconds: 50),
        connector: (_, _, _) async {
          final (mine, theirs) = _monitoredChannels(onClientDestroy: () => lanDestroyed = true);
          host.attach(
            theirs,
            label: 'lan',
            delayReplyUntil: lanReplyGate.future,
            onHelloReceived: lanEnteredHandshake.complete,
          );
          return mine;
        },
        finder: (_) async => const [],
        relayConnector: (url, key, {auth, required timeout}) async {
          final (mine, theirs) = _monitoredChannels();
          host.attach(theirs, label: 'relay');
          return mine;
        },
      );

      final sessionFuture = dialer.dial(
        GatewayTarget(
          key: host.keys.publicKeyBase64Url,
          addresses: const ['10.0.0.5:47116'],
          relay: 'https://relay.example.com',
        ),
        onPath: (p) => usedPath = p,
      );

      await lanEnteredHandshake.future.timeout(const Duration(seconds: 2));
      final session = await sessionFuture;
      expect(usedPath, GatewayPath.relay);
      // Losing LAN channel must be destroyed immediately on Relay commit, before lanReplyGate opens.
      expect(lanDestroyed, isTrue);

      lanReplyGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(host.pingsReceived, 1);
      expect(host.replacements, 0);
      expect(session.closed, isFalse);

      final stream = session.open('agents');
      await stream.write(utf8.encode('hello-after-race'));
      expect(utf8.decode((await host.nextData(stream: 1)).content), 'hello-after-race');
      host.sendToAdopted(1, 1, utf8.encode('alive'));
      expect(utf8.decode(await stream.data.first), 'alive');
      await session.close();
    });

    test('same-tick overlapping LAN and Relay handshake replies emit only one PING', () async {
      final identity = GatewayIdentity.generate();
      final host = _ReplacingGatewayHost(knownDevices: {identity.publicKey});
      final releaseBoth = Completer<void>();
      final lanHello = Completer<void>();
      final relayHello = Completer<void>();
      var lanDestroyed = false;
      var relayDestroyed = false;
      final paths = <GatewayPath>[];

      final dialer = GatewayDialer(
        identity: identity,
        name: 'Phone',
        platform: 'android',
        lanHeadStart: const Duration(milliseconds: 20),
        connector: (_, _, _) async {
          final (mine, theirs) = _monitoredChannels(onClientDestroy: () => lanDestroyed = true);
          host.attach(theirs, label: 'lan', delayReplyUntil: releaseBoth.future, onHelloReceived: lanHello.complete);
          return mine;
        },
        finder: (_) async => const [],
        relayConnector: (url, key, {auth, required timeout}) async {
          final (mine, theirs) = _monitoredChannels(onClientDestroy: () => relayDestroyed = true);
          host.attach(
            theirs,
            label: 'relay',
            delayReplyUntil: releaseBoth.future,
            onHelloReceived: relayHello.complete,
          );
          return mine;
        },
      );

      final sessionFuture = dialer.dial(
        GatewayTarget(
          key: host.keys.publicKeyBase64Url,
          addresses: const ['10.0.0.5:47116'],
          relay: 'https://relay.example.com',
        ),
        onPath: paths.add,
      );

      await Future.wait([lanHello.future, relayHello.future]).timeout(const Duration(seconds: 2));
      // Release both handshake replies in the exact same turn.
      releaseBoth.complete();

      final session = await sessionFuture;
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(paths, hasLength(1));
      expect(lanDestroyed || relayDestroyed, isTrue);
      expect(lanDestroyed && relayDestroyed, isFalse);
      expect(host.pingsReceived, 1);
      expect(host.replacements, 0);
      expect(session.closed, isFalse);

      final stream = session.open('agents');
      await stream.write(utf8.encode('single-winner'));
      expect(utf8.decode((await host.nextData(stream: 1)).content), 'single-winner');
      await session.close();
    });

    test('spoofed relay error code "unknown" never produces GatewayException("unknown") or aborts LAN race', () async {
      final relay = await _LoopbackRelay.start();
      addTearDown(relay.close);
      relay
        ..errorCode = 'unknown'
        ..errorMessage = 'spoofed unknown';

      final identity = GatewayIdentity.generate();
      final host = GatewayPeer(knownDevices: {identity.publicKey});
      GatewayPath? usedPath;

      // During a LAN+Relay race, spoofed "unknown" from the untrusted relay must not abort LAN.
      final racingDialer = GatewayDialer(
        identity: identity,
        name: 'Phone',
        platform: 'android',
        lanHeadStart: const Duration(milliseconds: 20),
        connector: (_, _, _) async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          final (mine, theirs) = memoryChannels();
          host.attach(theirs);
          return mine;
        },
        finder: (_) async => const [],
      );
      final session = await racingDialer.dial(
        GatewayTarget(
          key: host.keys.publicKeyBase64Url,
          addresses: const ['10.0.0.5:47116'],
          relay: relay.url,
        ),
        onPath: (p) => usedPath = p,
      );
      expect(usedPath, GatewayPath.lan);
      await session.close();

      // Even on relay-only dial, spoofed "unknown" must never surface as GatewayException('unknown').
      final relayOnlyDialer = GatewayDialer(
        identity: identity,
        name: 'Phone',
        platform: 'android',
        connector: (_, _, _) async => throw const SocketException('refused'),
        finder: (_) async => const [],
      );
      await expectLater(
        relayOnlyDialer.dial(
          GatewayTarget(key: host.keys.publicKeyBase64Url, relay: relay.url),
        ),
        throwsA(isA<GatewayException>().having((e) => e.code, 'code', isNot('unknown'))),
      );
    });
  });
}

(GatewayByteChannel, GatewayByteChannel) _monitoredChannels({void Function()? onClientDestroy}) {
  final toHost = StreamController<List<int>>();
  final toClient = StreamController<List<int>>();
  return (_MonitoredChannel(toClient, toHost, onDestroy: onClientDestroy), _MonitoredChannel(toHost, toClient));
}

class _MonitoredChannel implements GatewayByteChannel {
  _MonitoredChannel(this._in, this._out, {this.onDestroy});

  final StreamController<List<int>> _in;
  final StreamController<List<int>> _out;
  final void Function()? onDestroy;
  bool _closed = false;

  @override
  Stream<List<int>> get input => _in.stream;

  @override
  void write(List<int> bytes) {
    if (!_closed && !_out.isClosed) _out.add(Uint8List.fromList(bytes));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_out.isClosed) await _out.close();
  }

  @override
  void destroy() {
    if (_closed) return;
    _closed = true;
    onDestroy?.call();
    if (!_in.isClosed) unawaited(_in.close());
    if (!_out.isClosed) unawaited(_out.close());
  }
}

/// Multi-connection host double mirroring `host-gateway`'s `#adopt` semantics:
/// adopts on first decrypted PING and closes any previously adopted connection as replaced.
class _ReplacingGatewayHost {
  _ReplacingGatewayHost({required this.knownDevices}) : keys = X25519KeyPair.generate();

  final X25519KeyPair keys;
  final Set<String> knownDevices;
  int pingsReceived = 0;
  int replacements = 0;
  ({GatewayByteChannel channel, NoiseIkSession noise, String label})? _adopted;
  final _dataFrames = <PeerFrame>[];
  final _dataController = StreamController<PeerFrame>.broadcast();

  Future<PeerFrame> nextData({required int stream}) async {
    for (final frame in _dataFrames) {
      if (frame.stream == stream) {
        _dataFrames.remove(frame);
        return frame;
      }
    }
    return _dataController.stream.firstWhere((f) => f.stream == stream).then((frame) {
      _dataFrames.remove(frame);
      return frame;
    });
  }

  void sendToAdopted(int type, int stream, [List<int> content = const []]) {
    final active = _adopted!;
    final plain = Uint8List(5 + content.length);
    plain[0] = type;
    ByteData.sublistView(plain).setUint32(1, stream);
    plain.setRange(5, plain.length, content);
    active.channel.write(gatewayFrame(active.noise.encrypt(plain)));
  }

  void attach(
    GatewayByteChannel channel, {
    required String label,
    Future<void>? delayReplyUntil,
    void Function()? onHelloReceived,
  }) {
    final reader = GatewayFrameReader();
    NoiseIkSession? noise;
    var adopted = false;

    channel.input.listen((chunk) {
      for (final message in reader.add(chunk)) {
        if (noise == null) {
          final prologue = utf8.encode('dsh-go-gateway/1');
          final opened = NoiseIkSession.openFirstMessage(recipient: keys, prologue: prologue, message: message);
          final sender = toBase64Url(opened.senderPublicKey);
          final session = NoiseIkSession(
            role: NoiseRole.responder,
            localPrivateKey: keys.privateKeyBase64Url,
            localPublicKey: keys.publicKeyBase64Url,
            remotePublicKey: sender,
            prologue: prologue,
          );
          session.readHandshake(message);
          final reply = gatewayFrame(
            session.writeHandshake(
              utf8.encode(
                jsonEncode(
                  knownDevices.contains(sender)
                      ? {
                          'v': 1,
                          'name': 'Desk',
                          'id': 'desk-id',
                          'platform': 'windows',
                          'version': '2.0.0',
                          'token': 'tok-1',
                        }
                      : {'v': 1, 'error': 'unknown'},
                ),
              ),
            ),
          );
          noise = session;
          onHelloReceived?.call();
          if (delayReplyUntil != null) {
            unawaited(delayReplyUntil.then((_) => channel.write(reply)));
          } else {
            channel.write(reply);
          }
          continue;
        }

        final plain = noise!.decrypt(message);
        final type = plain[0];
        final stream = ByteData.sublistView(plain).getUint32(1);
        final content = Uint8List.sublistView(plain, 5);
        if (type == 5) {
          pingsReceived++;
          if (!adopted) {
            adopted = true;
            final previous = _adopted;
            if (previous != null) {
              replacements++;
              previous.channel.destroy();
            }
            _adopted = (channel: channel, noise: noise!, label: label);
          }
          final pong = Uint8List(5)..[0] = 6;
          channel.write(gatewayFrame(noise!.encrypt(pong)));
        } else if (type == 1) {
          final frame = PeerFrame(type, stream, content);
          _dataFrames.add(frame);
          _dataController.add(frame);
        }
      }
    });
  }
}

class _TrackingChannel implements GatewayByteChannel {
  _TrackingChannel({required this.onDestroy});

  final void Function() onDestroy;
  final _in = StreamController<List<int>>();

  @override
  Stream<List<int>> get input => _in.stream;

  @override
  void write(List<int> bytes) {}

  @override
  Future<void> close() async {
    onDestroy();
    if (!_in.isClosed) await _in.close();
  }

  @override
  void destroy() {
    onDestroy();
    if (!_in.isClosed) unawaited(_in.close());
  }
}
