// The shared vectors the JavaScript host is built and checked against
// (runtime/tests/fixtures/gateway/v1.json).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:dsh_remote/src/util/bytes.dart';
import 'package:test/test.dart';

String _hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  final file = File('../../runtime/tests/fixtures/gateway/v1.json');
  final v = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  final keys = v['staticKeys'] as Map, ephemeral = v['ephemeralPrivateKeys'] as Map;
  final prologue = utf8.encode((v['prologue'] as Map)['text'] as String);
  final initiator = keys['initiator'] as Map, responder = keys['responder'] as Map;

  NoiseIkSession me() => NoiseIkSession(
    role: NoiseRole.initiator,
    localPrivateKey: initiator['privateKey'] as String,
    localPublicKey: initiator['publicKey'] as String,
    remotePublicKey: responder['publicKey'] as String,
    prologue: prologue,
    ephemeralPrivateKey: fromBase64Url(ephemeral['initiator'] as String),
  );

  test('ids are the first sixteen hex digits of the key hash', () {
    final ids = v['ids'] as Map;
    expect(gatewayKeyHash(initiator['publicKey'] as String), ids['initiator']);
    expect(gatewayKeyHash(responder['publicKey'] as String), ids['responder']);
  });

  test('the handshake reproduces the vectors, error answers included', () {
    for (final h in v['handshakes'] as List) {
      final noise = me();
      final first = noise.writeHandshake(utf8.encode(h['hello'] as String));
      expect(toBase64Url(first), h['message1'], reason: h['name'] as String);
      expect(_hex(gatewayFrame(first)), h['framed1']);
      final payload = noise.readHandshake(fromBase64Url(h['message2'] as String));
      expect(utf8.decode(payload), h['reply']);
    }
  });

  test('transport messages go and come as recorded', () {
    final noise = me();
    final h = (v['handshakes'] as List).first as Map;
    noise.writeHandshake(utf8.encode(h['hello'] as String));
    noise.readHandshake(fromBase64Url(h['message2'] as String));
    for (final t in v['transport'] as List) {
      final plain = fromBase64Url(t['plaintext'] as String), cipher = fromBase64Url(t['ciphertext'] as String);
      if (t['sender'] == 'initiator') {
        final sealed = noise.encrypt(plain);
        expect(sealed, cipher, reason: t['name'] as String);
        expect(_hex(gatewayFrame(sealed)), t['framed']);
      } else {
        expect(noise.decrypt(cipher), plain, reason: t['name'] as String);
        final reader = GatewayFrameReader();
        expect(
          reader
              .add(
                Uint8List.fromList([
                  for (var i = 0; i < t['framed'].toString().length; i += 2)
                    int.parse(t['framed'].toString().substring(i, i + 2), radix: 16),
                ]),
              )
              .single,
          cipher,
        );
      }
    }
  });

  test('the link and the discovery messages', () {
    final link = v['link'] as Map, parsed = link['parsed'] as Map;
    final read = GatewayPairLink.tryParse(link['text'] as String)!;
    expect([read.key, read.secret, read.name, read.addresses], [parsed['k'], parsed['s'], parsed['n'], parsed['a']]);
    expect(read.toUri().toString(), isNotEmpty);
    final discovery = v['discovery'] as Map;
    expect(utf8.decode(gatewayFindRequest(responder['publicKey'] as String)), discovery['find']);
  });
}
