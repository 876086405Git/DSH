import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:dsh_remote/src/util/bytes.dart';
import 'package:test/test.dart';

import 'support/gateway_peer.dart';

const _fast = GatewayTimings(
  handshake: Duration(seconds: 2),
  pingAfter: Duration(milliseconds: 150),
  deadAfter: Duration(milliseconds: 150),
);

Future<(GatewaySession, GatewayPeer)> _connected({
  GatewayPeer? peer,
  GatewayTimings timings = const GatewayTimings(),
  String? pair,
}) async {
  final host = peer ?? GatewayPeer(pairSecret: 'secret');
  final (mine, theirs) = memoryChannels();
  host.attach(theirs);
  final session = await GatewaySession.connect(
    mine,
    identity: GatewayIdentity.generate(),
    hostKey: host.keys.publicKeyBase64Url,
    name: 'Phone',
    platform: 'android',
    pair: pair ?? 'secret',
    timings: timings,
  );
  return (session, host);
}

void main() {
  group('pair link', () {
    final key = X25519KeyPair.generate().publicKeyBase64Url;

    test('round trips with its addresses in order', () {
      final link = GatewayPairLink(
        key: key,
        secret: toBase64Url(randomBytes(16)),
        name: '书房 的电脑',
        addresses: const ['192.168.1.5:47116', '[fe80::1]:9000'],
      );
      final parsed = GatewayPairLink.tryParse(link.toUri().toString())!;
      expect(parsed.key, key);
      expect(parsed.secret, link.secret);
      expect(parsed.name, '书房 的电脑');
      expect(parsed.addresses, link.addresses);
    });

    test('refuses what is not a version 1 pair link', () {
      final s = toBase64Url(randomBytes(16));
      for (final text in [
        'https://pair?v=1&k=$key&s=$s',
        'dshgo://open/settings',
        'dshgo://pair?v=2&k=$key&s=$s',
        'dshgo://pair?v=1&k=short&s=$s',
        'dshgo://pair?v=1&k=$key',
        'not a link',
      ]) {
        expect(GatewayPairLink.tryParse(text), isNull, reason: text);
      }
    });

    test('drops addresses that are not ip:port', () {
      final s = toBase64Url(randomBytes(16));
      final link = GatewayPairLink.tryParse('dshgo://pair?v=1&k=$key&s=$s&a=1.2.3.4:5,junk,1.2.3.4:99999')!;
      expect(link.addresses, ['1.2.3.4:5']);
    });

    test('the key hash is sixteen hex digits of the key', () {
      final hash = gatewayKeyHash(key);
      expect(hash, matches(RegExp(r'^[0-9a-f]{16}$')));
      expect(utf8.decode(gatewayFindRequest(key)), '{"dshgo":1,"find":"$hash"}');
    });
  });

  group('handshake', () {
    test('learns the host and gives the secret and name', () async {
      final (session, host) = await _connected();
      expect(session.host.name, 'Desk');
      expect(session.host.token, 'tok-1');
      expect(session.host.platform, 'windows');
      expect(host.hello, containsPair('name', 'Phone'));
      expect(host.hello, containsPair('pair', 'secret'));
      await session.close();
    });

    test('a host known already needs no secret', () async {
      final mine = GatewayIdentity.generate();
      final host = GatewayPeer(knownDevices: {mine.publicKey});
      final (a, b) = memoryChannels();
      host.attach(b);
      final session = await GatewaySession.connect(
        a,
        identity: mine,
        hostKey: host.keys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
      );
      expect(host.hello!.containsKey('pair'), isFalse);
      await session.close();
    });

    for (final code in ['unknown', 'expired', 'version']) {
      test('the host says $code', () async {
        await expectLater(
          _connected(peer: GatewayPeer(error: code)),
          throwsA(isA<GatewayException>().having((e) => e.code, 'code', code)),
        );
      });
    }

    test('a host with another key does not answer', () async {
      final host = GatewayPeer();
      final (a, b) = memoryChannels();
      host.attach(b);
      await expectLater(
        GatewaySession.connect(
          a,
          identity: GatewayIdentity.generate(),
          hostKey: X25519KeyPair.generate().publicKeyBase64Url,
          name: 'Phone',
          platform: 'android',
        ),
        throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'closed')),
      );
    });

    test('silence ends in a timeout', () async {
      final (a, _) = memoryChannels();
      await expectLater(
        GatewaySession.connect(
          a,
          identity: GatewayIdentity.generate(),
          hostKey: X25519KeyPair.generate().publicKeyBase64Url,
          name: 'Phone',
          platform: 'android',
          timings: const GatewayTimings(handshake: Duration(milliseconds: 100)),
        ),
        throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'timeout')),
      );
    });
  });

  group('streams', () {
    test('open names the service, odd numbers, and data goes both ways', () async {
      final (session, host) = await _connected();
      final first = session.open('agents'), second = session.open('dsh');
      expect([first.id, second.id], [1, 3]);
      final open = await host.next(0, stream: 1);
      expect(open.json, {'service': 'agents'});

      await first.write(utf8.encode('hello'));
      expect(utf8.decode((await host.next(1, stream: 1)).content), 'hello');
      host.send(1, 1, utf8.encode('world'));
      final reading = StreamIterator(first.data);
      expect(await reading.moveNext(), isTrue);
      expect(utf8.decode(reading.current), 'world');

      first.end();
      await host.next(2, stream: 1);
      host.send(2, 1);
      await first.done;
      await session.close();
    });

    test('big writes are cut up and wait for credit', () async {
      final (session, host) = await _connected();
      final stream = session.open('agents');
      final wrote = stream.write(Uint8List(300 << 10));
      var finished = false;
      unawaited(wrote.then((_) => finished = true));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final got = host.received.where((f) => f.type == 1).fold<int>(0, (n, f) => n + f.content.length);
      expect(got, 256 << 10, reason: 'only the first window goes');
      expect(host.received.where((f) => f.type == 1).every((f) => f.content.length <= 16 << 10), isTrue);
      expect(finished, isFalse);
      host.sendCredit(1, 64 << 10);
      await wrote;
      await session.close();
    });

    test('a slow reader keeps its credit, a fast one gives it back', () async {
      final (session, host) = await _connected();
      final slow = session.open('agents'), fast = session.open('dsh');
      final slowIn = StreamController<Uint8List>();
      final subscription = slow.data.listen(slowIn.add)..pause();
      var fastBytes = 0;
      fast.data.listen((chunk) => fastBytes += chunk.length);
      for (var i = 0; i < 8; i++) {
        host.send(1, 1, Uint8List(16 << 10));
        host.send(1, 3, Uint8List(16 << 10));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(fastBytes, 128 << 10);
      final credit = host.received.where((f) => f.type == 4);
      expect(credit.every((f) => f.stream == 3), isTrue, reason: 'nothing is given back for the paused one');
      expect(credit.fold<int>(0, (n, f) => n + ByteData.sublistView(f.content).getUint32(0)), 128 << 10);
      subscription.resume();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(host.received.any((f) => f.type == 4 && f.stream == 1), isTrue);
      await session.close();
    });

    test('a stream the host opens arrives with its service', () async {
      final (session, host) = await _connected();
      final arrived = session.incoming.first;
      host.send(0, 2, utf8.encode('{"service":"hive"}'));
      final stream = await arrived;
      expect((stream.id, stream.service), (2, 'hive'));
      host.send(1, 2, utf8.encode('{"a":1}\n'));
      expect(utf8.decode(await stream.data.first), '{"a":1}\n');
      await session.close();
    });

    test('a reset ends one stream and not the others', () async {
      final (session, host) = await _connected();
      final a = session.open('agents'), b = session.open('dsh');
      host.send(3, 1, utf8.encode('gone'));
      await expectLater(a.done, throwsA(isA<GatewayException>().having((e) => e.message, 'message', 'gone')));
      await expectLater(a.write([1]), throwsA(isA<GatewayException>()));
      await b.write([1, 2]);
      expect((await host.next(1, stream: 3)).content, [1, 2]);
      await session.close();
    });

    test('cancelling the reader resets the stream', () async {
      final (session, host) = await _connected();
      final stream = session.open('agents');
      await stream.data.listen((_) {}).cancel();
      expect(utf8.decode((await host.next(3, stream: 1)).content), 'cancelled');
      await session.close();
    });
  });

  group('keeping alive', () {
    test('pings after quiet and goes on when answered', () async {
      final (session, host) = await _connected(timings: _fast);
      await host.next(5);
      await host.next(5);
      expect(session.closed, isFalse);
      await session.close();
    });

    test('gives up on a host that does not answer', () async {
      final peer = GatewayPeer(pairSecret: 'secret')..answerPings = false;
      final (session, _) = await _connected(peer: peer, timings: _fast);
      final stream = session.open('agents');
      await expectLater(session.done, throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'timeout')));
      await expectLater(stream.done, throwsA(isA<GatewayException>()));
    });

    test('the first thing it sends is a ping', () async {
      final (session, host) = await _connected();
      await host.next(5);
      await session.close();
    });

    test('answers the host ping', () async {
      final (session, host) = await _connected();
      host.send(5, 0);
      await host.next(6);
      await session.close();
    });

    test('a broken connection ends every stream', () async {
      final (session, host) = await _connected();
      final stream = session.open('agents');
      host.close();
      await expectLater(stream.done, throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'closed')));
      await expectLater(session.done, throwsA(isA<GatewayException>()));
    });
  });

  group('dialer', () {
    GatewayDialer dialer(GatewayPeer host, List<String> refuse, {GatewayFinder? finder}) => GatewayDialer(
      identity: GatewayIdentity.generate(),
      name: 'Phone',
      platform: 'android',
      connector: (address, port, _) async {
        if (refuse.contains('$address:$port')) throw const SocketException('refused');
        final (mine, theirs) = memoryChannels();
        host.attach(theirs);
        return mine;
      },
      finder: finder,
    );

    test('tries the addresses in turn', () async {
      final host = GatewayPeer(pairSecret: 's');
      String? used;
      final session = await dialer(host, ['10.0.0.1:1']).dial(
        GatewayTarget(key: host.keys.publicKeyBase64Url, addresses: ['10.0.0.1:1', '10.0.0.2:2']),
        pair: 's',
        onAddress: (address) => used = address,
      );
      expect(used, '10.0.0.2:2');
      await session.close();
    });

    test('an answer from the computer is final', () async {
      final host = GatewayPeer(error: 'expired');
      final tried = <String>[];
      final d = GatewayDialer(
        identity: GatewayIdentity.generate(),
        name: 'Phone',
        platform: 'android',
        connector: (address, port, _) async {
          tried.add('$address:$port');
          final (mine, theirs) = memoryChannels();
          host.attach(theirs);
          return mine;
        },
      );
      await expectLater(
        d.dial(GatewayTarget(key: host.keys.publicKeyBase64Url, addresses: ['10.0.0.1:1', '10.0.0.2:2'])),
        throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'expired')),
      );
      expect(tried, ['10.0.0.1:1']);
    });

    test('looks on the network when its addresses are stale', () async {
      final host = GatewayPeer(knownDevices: {});
      final d = dialer(host, ['10.0.0.1:1'], finder: (key) async => ['10.0.0.9:9']);
      final identity = d.identity;
      host.knownDevices.add(identity.publicKey);
      final session = await d.dial(GatewayTarget(key: host.keys.publicKeyBase64Url, addresses: ['10.0.0.1:1']));
      expect(session.host.id, 'desk-id');
      await session.close();
    });

    test('fails as unreachable when nothing answers', () async {
      final host = GatewayPeer();
      await expectLater(
        dialer(
          host,
          ['10.0.0.1:1'],
          finder: (_) async => const [],
        ).dial(GatewayTarget(key: host.keys.publicKeyBase64Url, addresses: ['10.0.0.1:1'])),
        throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'unreachable')),
      );
    });

    test('the network search hears the computer by its key hash', () async {
      final keys = X25519KeyPair.generate();
      final responder = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(responder.close);
      responder.listen((_) {
        for (var datagram = responder.receive(); datagram != null; datagram = responder.receive()) {
          final question = jsonDecode(utf8.decode(datagram.data)) as Map;
          final hash = gatewayKeyHash(keys.publicKeyBase64Url);
          // One that is not it, then the one that is.
          responder.send(
            utf8.encode('{"dshgo":1,"here":"0000000000000000","port":1}'),
            datagram.address,
            datagram.port,
          );
          if (question['find'] == hash) {
            responder.send(utf8.encode('{"dshgo":1,"here":"$hash","port":47116}'), datagram.address, datagram.port);
          }
        }
      });
      final found = await findOnLocalNetwork(
        keys.publicKeyBase64Url,
        wait: const Duration(milliseconds: 600),
        port: responder.port,
        to: InternetAddress.loopbackIPv4,
      );
      expect(found, ['127.0.0.1:47116']);
    });

    test('over a real socket on this machine', () async {
      final host = GatewayPeer(pairSecret: 's');
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((socket) => host.attach(SocketGatewayChannel(socket)));
      final session = await GatewayDialer(identity: GatewayIdentity.generate(), name: 'Phone', platform: 'android')
          .dial(
            GatewayTarget(key: host.keys.publicKeyBase64Url, addresses: ['127.0.0.1:${server.port}']),
            pair: 's',
          );
      final stream = session.open('agents');
      await stream.write(utf8.encode('ping'));
      expect(utf8.decode((await host.next(1, stream: 1)).content), 'ping');
      await session.close();
    });
  });
}
