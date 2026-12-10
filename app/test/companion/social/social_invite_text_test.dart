import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/social/social_invite_code.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final data = jsonDecode(File('test/fixtures/social/fish_card_v2.json').readAsStringSync()) as Map;
  final card = data['card'] as Map;
  final link =
      "https://go.chimneys.ai/f#v1.${card['fishId']}.${card['publicKey']}.${card['signingKey']}.AAAAAAAAAAAAAAAAAAAAAA";

  test('finds complete invitations in shared chat text', () {
    for (final text in [link, '结契码:$link', '来加我$link。', 'Meet me at $link.', '「$link」', '"$link"', '结契码：[$link]']) {
      expect(SocialInviteCode.fromText(text)?.fishId, card['fishId']);
    }
  });

  test('does not cut a different URL or a longer credential down to a valid invitation', () {
    for (final text in [
      '${link}A',
      '$link.extra',
      '[${link}A]',
      '[$link.extra]',
      'https://example.org/?next=$link',
      link.replaceFirst('/f#', '/f/extra#'),
      link.replaceFirst('go.chimneys.ai', 'go.chimneys.ai.example.org'),
    ]) {
      expect(SocialInviteCode.fromText(text), isNull);
    }
  });
}
