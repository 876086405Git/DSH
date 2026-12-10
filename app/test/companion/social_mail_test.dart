import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_mail.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_remote/dsh_remote.dart' show NoiseIkSession, NoiseRole;
import 'package:flutter_test/flutter_test.dart';

void main() {
  late SocialIdentity guest, host;
  late SignedSocialCard guestCard, hostCard;
  late Map<String, Object?> pair;

  Future<SignedSocialCard> card(SocialIdentity self, String name) => const SocialCardCodec().sign(
    SocialCard(fishId: self.fishId, fishName: name, ownerAlias: ''),
    self,
    updatedAtMs: 321,
  );

  setUpAll(() async {
    guest = await SocialIdentity.load(MemorySecretStore());
    host = await SocialIdentity.load(MemorySecretStore());
    guestCard = await card(guest, '小鱼');
    hostCard = await card(host, '小鲸');
    pair = {'token': encodeSocialBase64(List<int>.generate(16, (i) => i))};
  });

  Uint8List seal(String kind, Map<String, Object?> body) =>
      sealSocialMail(self: guest, from: guestCard, to: hostCard, kind: kind, at: 123, body: body);

  Uint8List authenticatedFrame(String kind, Map<String, Object?> body, {SignedSocialCard? from}) =>
      guest.withExchangeKey((key) {
        final session = NoiseIkSession(
          role: NoiseRole.initiator,
          localPrivateKey: key.privateKeyBase64Url,
          localPublicKey: key.publicKeyBase64Url,
          remotePublicKey: host.publicKey,
          prologue: utf8.encode('dsh.fish.mail.v1\n${host.fishId}'),
        );
        try {
          return session.writeHandshake(
            utf8.encode(jsonEncode({'v': 1, 'kind': kind, 'at': 123, 'from': (from ?? guestCard).json, 'body': body})),
          );
        } finally {
          session.destroy();
        }
      });

  test('strangers can open a pair invitation addressed to them', () async {
    final frame = seal('pair', pair);
    final opened = await openSocialMail(host, frame);
    expect(opened.kind, 'pair');
    expect(opened.at, 123);
    expect(opened.body, pair);
    expect(opened.from.canonical, guestCard.canonical);
    expect(frame, isNot(seal('pair', pair)));
    await expectLater(openSocialMail(guest, frame), throwsFormatException);
    frame.last ^= 1;
    await expectLater(openSocialMail(host, frame), throwsFormatException);
  });

  test('an authenticated envelope must carry the card of its handshake sender', () async {
    for (final kind in ['pair', 'pair_ok', 'pair_no']) {
      final body = {...pair, if (kind == 'pair_no') 'reason': 'expired'};
      await expectLater(openSocialMail(host, authenticatedFrame(kind, body, from: hostCard)), throwsFormatException);
    }
  });

  test('pair_ok carries the invitation token from its authenticated sender', () async {
    final frame = sealSocialMail(self: host, from: hostCard, to: guestCard, kind: 'pair_ok', at: 456, body: pair);
    final reply = await openSocialMail(guest, frame);
    expect(reply.kind, 'pair_ok');
    expect(reply.body, pair);
    expect(reply.at, 456);
    expect(reply.from.canonical, hostCard.canonical);
    await expectLater(openSocialMail(host, frame), throwsFormatException);
  });

  for (final reason in ['expired', 'used', 'invalid']) {
    test('pair_no carries the invitation token and $reason refusal', () async {
      final body = {...pair, 'reason': reason};
      final frame = sealSocialMail(self: host, from: hostCard, to: guestCard, kind: 'pair_no', at: 456, body: body);
      final reply = await openSocialMail(guest, frame);
      expect(reply.kind, 'pair_no');
      expect(reply.body, body);
      expect(reply.from.canonical, hostCard.canonical);
    });
  }

  for (final kind in ['pair', 'pair_ok', 'pair_no']) {
    test('$kind requires a canonical 16-byte token in both encoding and decoding', () async {
      final valid = {...pair, if (kind == 'pair_no') 'reason': 'expired'};
      final malformed = <Map<String, Object?>>[
        {},
        {...valid, 'extra': true},
        for (final token in <Object?>[
          null,
          1,
          '',
          'abc',
          '${pair['token']}=',
          ' ${pair['token']}',
          encodeSocialBase64(List<int>.filled(15, 0)),
          encodeSocialBase64(List<int>.filled(17, 0)),
          'AAECAwQFBgcICQoLDA0ODx',
          '/////////////////////w',
        ])
          {...valid, 'token': token},
      ];
      for (final body in malformed) {
        expect(() => seal(kind, body), throwsFormatException);
        await expectLater(openSocialMail(host, authenticatedFrame(kind, body)), throwsFormatException);
      }
      final allBits = {...valid, 'token': encodeSocialBase64(List<int>.filled(16, 255))};
      expect((await openSocialMail(host, seal(kind, allBits))).body, allBits);
    });
  }

  test('legacy pair_ok without a token is rejected in both directions', () async {
    expect(() => seal('pair_ok', {}), throwsFormatException);
    await expectLater(openSocialMail(host, authenticatedFrame('pair_ok', {})), throwsFormatException);
  });

  test('pair_no rejects missing, mistyped and unknown refusal reasons', () async {
    final malformed = <Map<String, Object?>>[
      pair,
      for (final reason in <Object?>[null, 1, true, '', 'Expired', 'blocked', ' expired']) {...pair, 'reason': reason},
    ];
    for (final body in malformed) {
      expect(() => seal('pair_no', body), throwsFormatException);
      await expectLater(openSocialMail(host, authenticatedFrame('pair_no', body)), throwsFormatException);
    }
  });

  test('the 8 KiB limit applies after UTF-8 and Noise overhead', () async {
    final body = <String, Object?>{
      'reportForHostOwner': '',
      'guestGift': '茶',
      'hostGift': '贝壳',
      'transcript': [],
      'at': 123,
      'id': 'a',
    };
    final room = maxSocialMailBytes - seal('postcard', body).length;
    body['reportForHostOwner'] = 'a' * room;
    final frame = seal('postcard', body);
    expect(frame.length, maxSocialMailBytes);
    expect((await openSocialMail(host, frame)).body, body);
    body['reportForHostOwner'] = '${body['reportForHostOwner']}鱼';
    expect(() => seal('postcard', body), throwsFormatException);
    await expectLater(openSocialMail(host, Uint8List(8193)), throwsFormatException);
  });

  test('mail only carries fields supported for its kind', () async {
    expect((await openSocialMail(host, seal('card', {}))).kind, 'card');
    expect(() => seal('card', {'extra': 'private'}), throwsFormatException);
    await expectLater(openSocialMail(host, authenticatedFrame('card', {'extra': 'private'})), throwsFormatException);
    expect(() => seal('pair', {'token': 'abc'}), throwsFormatException);
    expect(() => seal('other', {}), throwsFormatException);
  });
}
