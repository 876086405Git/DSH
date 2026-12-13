import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_invite_code.dart';
import 'package:dsh_app/companion/social/social_mail.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:dsh_remote/dsh_remote.dart' show NoiseIkSession, NoiseRole;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

void main() {
  late SocialIdentity guest, host;
  late SignedSocialCard guestCard, hostCard;
  late String id;

  setUpAll(() async {
    guest = await SocialIdentity.load(MemorySecretStore());
    host = await SocialIdentity.load(MemorySecretStore());
    Future<SignedSocialCard> card(SocialIdentity self, String name) => const SocialCardCodec().sign(
      SocialCard(fishId: self.fishId, fishName: name, ownerAlias: '屋主'),
      self,
      updatedAtMs: 321,
    );
    guestCard = await card(guest, '小鱼');
    hostCard = await card(host, '小鲸');
    id = randomSocialId();
  });

  Map<String, Object?> opening({bool emptyHanded = false}) => {
    'id': id,
    'startedAt': 123,
    'hostStamp': 321,
    'gift': emptyHanded ? 'none' : 'tea',
    'note': '请替我问候她。',
    'guestGift': emptyHanded ? '' : '桂花茶',
    'text': '我来听雨，顺便和你聊一会儿。',
  };

  Map<String, Object?> ending({int realCount = 4}) => {
    'id': id,
    'at': 456,
    'realCount': realCount,
    'guestGift': '桂花茶',
    'hostGift': '小贝壳',
    'transcript': [
      for (var i = 0; i < 4; i++) {'speaker': i.isEven ? 'guest' : 'host', 'text': '第${i + 1}句听雨的话。'},
    ],
    'reportForHostOwner': realCount == 4 ? null : '我来坐了一会儿，留下了茶。',
  };

  Uint8List seal(String kind, Map<String, Object?> body, {bool hostSends = false}) => sealSocialMail(
    self: hostSends ? host : guest,
    from: hostSends ? hostCard : guestCard,
    to: hostSends ? guestCard : hostCard,
    kind: kind,
    at: 123,
    body: body,
  );

  Uint8List unchecked(String kind, Map<String, Object?> body) => guest.withExchangeKey((key) {
    final session = NoiseIkSession(
      role: NoiseRole.initiator,
      localPrivateKey: key.privateKeyBase64Url,
      localPublicKey: key.publicKeyBase64Url,
      remotePublicKey: host.publicKey,
      prologue: utf8.encode('dsh.fish.mail.v1\n${host.fishId}'),
    );
    try {
      return session.writeHandshake(
        utf8.encode(jsonEncode({'v': 1, 'kind': kind, 'from': guestCard.json, 'at': 123, 'body': body})),
      );
    } finally {
      session.destroy();
    }
  });

  test('opening carries one public guest line and the canonical gift', () async {
    for (final emptyHanded in [false, true]) {
      final body = opening(emptyHanded: emptyHanded);
      final opened = await openSocialMail(host, seal('visit_open', body));
      expect(opened.kind, 'visit_open');
      expect(opened.body, body);
      expect(opened.from.canonical, guestCard.canonical);
    }
  });

  test('a decline contains only its visit identity and the first host turn', () async {
    final body = <String, Object?>{'id': id, 'turn': 1};
    final frame = seal('visit_decline', body, hostSends: true);
    final opened = await openSocialMail(guest, frame);
    expect(opened.kind, 'visit_decline');
    expect(opened.body, body);
    expect(opened.from.canonical, hostCard.canonical);
    expect(frame.length, lessThanOrEqualTo(maxSocialMailBytes));
  });

  test('the remaining three slots carry only their newly selected gift', () async {
    for (final turn in [1, 2, 3]) {
      final body = <String, Object?>{'id': id, 'turn': turn, 'text': '屋檐的雨点很轻。', 'giftName': turn == 1 ? '小贝壳' : null};
      final hostSends = turn.isOdd;
      final opened = await openSocialMail(hostSends ? guest : host, seal('visit_reply', body, hostSends: hostSends));
      expect(opened.body, body);
      expect(opened.from.canonical, hostSends ? hostCard.canonical : guestCard.canonical);
    }
  });

  test('runner character limits preserve combining characters without rewriting an accepted line', () async {
    final text = 'e\u0301' * 120;
    final body = {...opening(), 'text': text, 'guestGift': 'e\u0301' * 40};
    expect((await openSocialMail(host, seal('visit_open', body))).body['text'], text);
  });

  test('a terminal frame carries exactly four ordered lines and a real prefix length', () async {
    for (final realCount in [0, 1, 2, 3, 4]) {
      final body = ending(realCount: realCount);
      final opened = await openSocialMail(host, seal('visit_end', body));
      expect(opened.body, body);
    }
  });

  test('authenticated but invalid visit bodies are discarded in both directions', () async {
    final malformed = <(String, Map<String, Object?>)>[
      ('visit_open', {...opening(), 'extra': 'private'}),
      ('visit_open', {...opening()..remove('note'), 'extra': 'private'}),
      ('visit_open', {...opening(), 'id': 'not-a-session'}),
      ('visit_open', {...opening(), 'startedAt': -1}),
      ('visit_open', {...opening(), 'hostStamp': 1.5}),
      ('visit_open', {...opening(), 'gift': 'unknown'}),
      ('visit_open', {...opening(), 'text': ''}),
      ('visit_open', {...opening(), 'text': '鱼' * 121}),
      ('visit_open', {...opening(), 'note': '鱼' * 41}),
      ('visit_open', {...opening(), 'guestGift': ''}),
      ('visit_open', {...opening(emptyHanded: true), 'guestGift': '擅自带礼物'}),
      ('visit_open', {...opening(), 'text': '邮箱 river@example.org'}),
      ('visit_decline', {'id': id}),
      ('visit_decline', {'id': id, 'turn': 1.0}),
      ('visit_decline', {'id': id, 'turn': 3}),
      ('visit_decline', {'id': id, 'turn': 1, 'reason': 'private'}),
      ('visit_decline', {'id': 'not-a-session', 'turn': 1}),
      ('visit_reply', {'id': id, 'turn': 0, 'text': '重演开场', 'giftName': null}),
      ('visit_reply', {'id': id, 'turn': 4, 'text': '第五句', 'giftName': null}),
      ('visit_reply', {'id': id, 'turn': 1, 'text': '欢迎', 'giftName': null}),
      ('visit_reply', {'id': id, 'turn': 2, 'text': '谢谢', 'giftName': '改礼物'}),
      ('visit_reply', {'id': id, 'turn': 2, 'text': '谢谢', 'extra': 'private'}),
      ('visit_end', {...ending(), 'realCount': 5}),
      ('visit_end', {...ending()..remove('reportForHostOwner'), 'extra': 'private'}),
      ('visit_end', {...ending(), 'realCount': true}),
      ('visit_end', {...ending(), 'reportForHostOwner': '多余报告'}),
      ('visit_end', {...ending(realCount: 1), 'reportForHostOwner': null}),
      (
        'visit_end',
        {
          ...ending(),
          'transcript': [
            for (var i = 0; i < 5; i++) {'speaker': 'guest', 'text': '多说'},
          ],
        },
      ),
      (
        'visit_end',
        {
          ...ending(),
          'transcript': [
            for (var i = 0; i < 4; i++) {'speaker': 'host', 'text': '抢回合'},
          ],
        },
      ),
    ];
    for (final (kind, body) in malformed) {
      expect(() => seal(kind, body), throwsFormatException, reason: '$kind $body');
      await expectLater(openSocialMail(host, unchecked(kind, body)), throwsFormatException, reason: '$kind $body');
    }
  });

  test('a complete exchange fits both source frame and byte budgets with normal cards', () {
    final toHost = [
      seal('visit_open', opening()),
      seal('visit_reply', {'id': id, 'turn': 2, 'text': '下次再来。', 'giftName': null}),
      seal('visit_end', ending()),
    ];
    final toGuest = [
      for (final turn in [1, 3])
        seal('visit_reply', {
          'id': id,
          'turn': turn,
          'text': '欢迎你来。',
          'giftName': turn == 1 ? '小贝壳' : null,
        }, hostSends: true),
    ];
    for (final frames in [toHost, toGuest]) {
      expect(frames.length, lessThanOrEqualTo(8));
      expect(frames.fold(0, (sum, frame) => sum + frame.length), lessThanOrEqualTo(16 * 1024));
      expect(frames.every((frame) => frame.length <= maxSocialMailBytes), isTrue);
    }
  });

  test('ciphertext budgets include signed islands, full text fields and fallback compatibility', () async {
    final issuer = await SocialIdentity.load(MemorySecretStore());
    final codec = SocialCardCodec(islandPublicKey: issuer.signingKey);
    const dna = WhaleIslandDna.defaultPreview;
    final stamp = <String, dynamic>{
      'serialNo': 12345,
      'githubId': 12345678,
      'handle': 'a' * 39,
      'dna': dna.toJson(),
      'dnaHash': dna.dnaHash,
      'fishId': guest.fishId,
      'workerSignature': await issuer.sign(
        utf8.encode('dsh.island.v2\n12345\n12345678\n${dna.dnaHash}\n${guest.fishId}'),
      ),
    };
    final fullCard = await codec.sign(
      SocialCard(
        fishId: guest.fishId,
        fishName: '𠮷' * 24,
        ownerAlias: '𠮷' * 24,
        publicPersona: '𠮷' * 60,
        tags: List.filled(3, '𠮷' * 12),
        greetingLine: '𠮷' * 30,
        githubLogin: 'a' * 39,
      ),
      guest,
      updatedAtMs: 1796896800000,
      whaleIsland: stamp,
    );
    expect(fullCard.card.island, isNotNull);
    for (final (name, card, wide) in [('normal', guestCard, false), ('full-island', fullCard, true)]) {
      const at = 1796896800000;
      final line = wide ? '𠮷' * 120 : '一起坐在窗边听雨。';
      final gift = wide ? '𠮷' * 40 : '桂花茶';
      final open = {
        ...opening(),
        'startedAt': at,
        'hostStamp': at,
        'text': line,
        'note': wide ? '𠮷' * 40 : null,
        'guestGift': gift,
      };
      final end = {
        ...ending(),
        'at': at,
        'guestGift': gift,
        'hostGift': gift,
        'transcript': [
          for (var i = 0; i < 4; i++) {'speaker': i.isEven ? 'guest' : 'host', 'text': line},
        ],
      };
      final fallback = {...end, 'realCount': 3, 'reportForHostOwner': '苇' * 200};
      int bytes(String kind, Map<String, Object?> body) =>
          sealSocialMail(self: guest, from: card, to: hostCard, kind: kind, at: at, body: body).length;
      final sizes = <String, int>{
        'card': utf8.encode(card.canonical).length,
        'open': bytes('visit_open', open),
        'H0': bytes('visit_reply', {'id': id, 'turn': 1, 'text': line, 'giftName': gift}),
        'G1': bytes('visit_reply', {'id': id, 'turn': 2, 'text': line, 'giftName': null}),
        'H1': bytes('visit_reply', {'id': id, 'turn': 3, 'text': line, 'giftName': null}),
        'end4': bytes('visit_end', end),
        'endFallback': bytes('visit_end', fallback),
        'postcard': bytes('postcard', {...fallback}..remove('realCount')),
      };
      sizes['normalGuest'] = sizes['open']! + sizes['G1']! + sizes['end4']!;
      sizes['normalHost'] = sizes['H0']! + sizes['H1']!;
      sizes['fallback1'] = sizes['open']! + sizes['endFallback']! + sizes['postcard']!;
      sizes['fallback3'] = sizes['fallback1']! + sizes['G1']!;
      // Both directions use this same card shape; the keys do not change lengths.
      debugPrint('VISIT_BUDGET $name ${jsonEncode(sizes)}');
      expect(sizes['normalGuest'], lessThanOrEqualTo(16384));
      expect(sizes['normalHost'], lessThanOrEqualTo(16384));
      expect(sizes['fallback3'], lessThanOrEqualTo(16384));
    }
  });

  test('individual grapheme-limited turns can exceed the final envelope budget', () {
    final line = '👩‍👩‍👧‍👧' * 120;
    expect(seal('visit_open', {...opening(), 'text': line}).length, lessThanOrEqualTo(maxSocialMailBytes));
    final body = {
      ...ending(),
      'transcript': [
        for (var i = 0; i < 4; i++) {'speaker': i.isEven ? 'guest' : 'host', 'text': line},
      ],
    };
    expect(() => seal('visit_end', body), throwsFormatException);
  });

  test('a valid maximum-size card still needs space for its mail envelope', () async {
    const codec = SocialCardCodec();
    final base = SocialCard(fishId: guest.fishId, fishName: '小鱼', ownerAlias: '屋主', githubLogin: '');
    final minimal = await codec.sign(base, guest, updatedAtMs: 321);
    final card = await codec.sign(
      SocialCard(
        fishId: guest.fishId,
        fishName: '小鱼',
        ownerAlias: '屋主',
        githubLogin: 'a' * (8192 - utf8.encode(minimal.canonical).length),
      ),
      guest,
      updatedAtMs: 321,
    );
    expect(utf8.encode(card.canonical), hasLength(8192));
    expect(
      () => sealSocialMail(self: guest, from: card, to: hostCard, kind: 'card', at: 123, body: const {}),
      throwsFormatException,
    );
  });
}
