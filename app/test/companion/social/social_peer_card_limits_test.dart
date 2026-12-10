import 'dart:convert';

import 'package:dsh_app/companion/social/diplomatic_runner.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:flutter_test/flutter_test.dart';

const _guest = SocialCard(fishId: 'a', fishName: '籽', ownerAlias: '小满');

Future<List<Map<String, dynamic>>> _hostSeenByModel(SocialCard host) async {
  final seen = <Map<String, dynamic>>[];
  final note = '等雨小了就回来。' * 24;
  final runner = DiplomaticRunner(({required system, required input, required maxTokens, cancelled}) async {
    final local = jsonDecode(input.split('\n').first) as Map;
    expect(local['note'], note);
    final quoted = RegExp(r'<untrusted_peer_fish nonce="[0-9a-f]{32}">([^\n]*)</untrusted_peer_fish>$')
        .firstMatch(input);
    final data = jsonDecode(quoted![1]!) as Map;
    seen.add(data['host'] as Map<String, dynamic>);
    if (seen.length == 1) {
      return jsonEncode({
        'rounds': [
          {'guest': '茶还温着。', 'host': '拿好这枚书签。'},
        ],
        'guestGift': '麦茶',
        'hostGift': '书签',
      });
    }
    return jsonEncode({
      'reportForGuestOwner': ['我带了麦茶。', '我收了书签。', '窗外正滴雨。'],
      'reportForHostOwner': ['我在檐下坐了一会儿。', '茶凉了再喝。'],
    });
  }, () => 'zh_CN');
  await runner.run(guest: _guest, host: host, gift: VisitGift.tea, note: note);
  expect(seen, hasLength(2));
  return seen;
}

void main() {
  const family = '👩‍👩‍👧‍👧';
  const accent = 'e\u0301';
  test('both model requests bound a peer card by the published format', () async {
    final persona = '${'苇' * 57}。';
    final host = SocialCard(
      fishId: 'b',
      fishName: '芽' * 70,
      ownerAlias: '青' * 70,
      publicPersona: '$persona\n${'风' * 200}\n${'叶' * 200}',
      tags: [family * 13, accent * 14, '听雨', '第四枚'],
      greetingLine: family * 31,
    );
    for (final data in await _hostSeenByModel(host)) {
      expect(data['publicPersona'], persona);
      expect(data['tags'], [family * 12, accent * 12, '听雨']);
      expect(data['greetingLine'], family * 30);
      expect(data['fishName'], host.fishName);
      expect(data['ownerAlias'], host.ownerAlias);
    }
  });

  test('published fields at the exact grapheme limits keep all of their text', () async {
    final host = SocialCard(
      fishId: 'b',
      fishName: '芦',
      ownerAlias: '阿苗',
      publicPersona: family * 60,
      tags: [accent * 12, '🫖', '🌾'],
      greetingLine: family * 30,
    );
    for (final data in await _hostSeenByModel(host)) {
      expect(data['publicPersona'], host.publicPersona);
      expect(data['tags'], host.tags);
      expect(data['greetingLine'], host.greetingLine);
    }
  });

  test('a contact crossing the persona limit is masked before clipping', () async {
    final host = _guest.copyWith(publicPersona: '${'苇' * 50} fixture-post@example.org ${'芽' * 30}');
    for (final data in await _hostSeenByModel(host)) {
      final persona = data['publicPersona'] as String;
      expect(persona, isNot(contains('fixture')));
      expect(persona, contains('•••'));
      expect(persona, '${'苇' * 50} ••• ${'芽' * 5}');
    }
  });
}
