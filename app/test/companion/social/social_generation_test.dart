import 'dart:convert';

import 'package:dsh_app/companion/social/diplomatic_runner.dart';
import 'package:dsh_app/companion/social/social_card_drafter.dart';
import 'package:dsh_app/companion/social/social_generation.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const base = SocialCard(fishId: 'a', fishName: '小芦', ownerAlias: '');
  const response = {
    'ownerAlias': '秋',
    'publicPersona': '收集茶籽。',
    'tags': ['茶'],
    'greetingLine': '进来喝杯茶。',
    'guestGift': '茶',
    'hostGift': '贝壳',
    'rounds': [
      {'guest': '带了一杯茶。', 'host': '坐下喝。'},
    ],
    'reportForGuestOwner': ['我坐在窗边。'],
    'reportForHostOwner': ['我听了一会叶响。'],
  };
  for (final (name, wrap, attempts) in <(String, String Function(String), int)>[
    ('bare JSON', (s) => ' \t$s\n', 1),
    ('uppercase fence with CRLF', (s) => '```JSON \r\n$s\r\n```', 1),
    ('unlabelled fence', (s) => '```\n$s\n```', 1),
    ('BOM inside a complete fence', (s) => '```json\n\ufeff$s\n```', 1),
    ('indented closing fence', (s) => '  ```json\n$s\n \t```', 1),
    ('blank lines and Unicode whitespace after the opening LF', (s) => '```json\n\n\u00a0\u2003\u2028\n$s\n```', 1),
    ('bad closing fence after blank lines', (s) => '```json\n\n$s\nX```', 2),
    ('explanation before a fence', (s) => 'Here it is.\n```json\n$s\n```', 1),
    ('explanation after a fence', (s) => '```json\n$s\n```\nAll done.', 1),
    ('explanations around a fence', (s) => 'Here it is.\n```json\n$s\n```\nAll done.', 1),
    ('inline code before a fence', (s) => 'Here is the `JSON`:\n```json\n$s\n```', 1),
    ('inline code after a fence', (s) => '```json\n$s\n```\nThe `JSON` is ready.', 1),
    ('double backticks before a fence', (s) => 'Here is the ``JSON``:\n```json\n$s\n```', 1),
    ('double backticks after a fence', (s) => '```json\n$s\n```\nThe ``JSON`` is ready.', 1),
    ('leading thought with its own JSON example', (s) => '<think>{"draft":"discard me"}</think>\n$s', 1),
    (
      'leading thought before an explained fence',
      (s) => '<think>Choose a detail.</think>\nHere it is.\n```json\n$s\n```',
      1,
    ),
    ('uppercase thought tags', (s) => '<THINK>Choose a detail.</THINK>\n$s', 1),
    ('two JSON objects', (s) => '$s\n$s', 2),
    ('two fenced objects', (s) => '```json\n$s\n```\n```json\n$s\n```', 2),
  ]) {
    test('both generators handle $name with the expected calls', () async {
      final requests = <int>[];
      final seen = <int>{};
      Future<String> model({
        required String system,
        required String input,
        required int maxTokens,
        Future<void>? cancelled,
      }) async {
        requests.add(maxTokens);
        final json = jsonEncode(response);
        return seen.add(maxTokens) ? wrap(json) : json;
      }

      final card = await ModelSocialCardDrafter(model, () => 'zh').draft(base: base, persona: '', variant: 0);
      final visit = await DiplomaticRunner(model, () => 'zh').run(guest: card, host: base, gift: VisitGift.tea);
      expect(card.greetingLine, response['greetingLine']);
      expect(visit.transcript.map((line) => line.text), ['带了一杯茶。', '坐下喝。']);
      expect(visit.reportForGuestOwner, '我坐在窗边。');
      expect(visit.reportForHostOwner, '我听了一会叶响。');
      expect(requests, [
        for (final limit in [3000, 1800, 1000]) ...List.filled(attempts, limit),
      ]);
    });
  }

  test('answer wrappers leave JSON string contents intact', () {
    const fields = {'text': 'The sign says <think>tea</think> and ```.'};
    final encoded = jsonEncode(fields);
    for (final reply in [
      encoded,
      '```json\n$encoded\n```',
      'Here it is.\n```json\n$encoded\n```\nAll done.',
      'Here is the `JSON`:\n```json\n$encoded\n```\nThe ``text`` is ready.',
    ]) {
      expect(socialJson(reply), fields);
    }
  });

  test('inline prose keeps fence and JSON rejection boundaries', () {
    final encoded = jsonEncode(response);
    for (final (name, reply) in [
      ('four opening backticks', '````json\n$encoded\n```'),
      ('five opening backticks', '`````json\n$encoded\n```'),
      ('four closing backticks', '```json\n$encoded\n````'),
      ('five closing backticks', '```json\n$encoded\n`````'),
      ('text fence before JSON', '```\nA short explanation.\n```\n```json\n$encoded\n```'),
      ('text fence after JSON', '```json\n$encoded\n```\n```\nA short explanation.\n```'),
      ('second object after a fence', 'Here is `JSON`:\n```json\n$encoded\n```\n$encoded'),
      ('unfenced object with prose', 'Here is `JSON`:\n$encoded'),
      ('array container', 'Here is ``JSON``:\n```json\n[$encoded]\n```'),
      ('truncated object', 'Here is `JSON`:\n```json\n${encoded.substring(0, encoded.length - 1)}\n```'),
      ('unclosed thought', '<think>Considering `JSON`.\n```json\n$encoded\n```'),
    ]) {
      expect(() => socialJson(reply), throwsFormatException, reason: name);
    }
  });

  test('does not recover an answer from thoughts, containers, or incomplete JSON', () {
    final encoded = jsonEncode(response);
    for (final reply in [
      '<think>$encoded</think>',
      '<think>$encoded',
      '<think>\n```json\n$encoded\n```',
      'Some thoughts: <think>\n```json\n$encoded\n```',
      '[$encoded]',
      '```json\n[$encoded]\n```',
      'Here it is.\n```json\n${encoded.substring(0, encoded.length - 1)}\n```',
      'Here it is.\n```json\n$encoded\n```\n$encoded',
      '$encoded\n```json\n$encoded\n```',
      'Here it is.\n```json\n$encoded\n```\n{"unfinished":',
    ]) {
      expect(() => socialJson(reply), throwsFormatException);
    }
  });

  test('redacts international contacts, credentials, URLs and file paths on both crossings', () {
    for (final raw in [
      '拾光@example.org',
      'reed@例子.test',
      '+86 138-0013-8000',
      'Bearer abcd12345678',
      '/storage/emulated/0/studio/diary.txt',
      r'C:\Users\Fern\diary.txt',
      '"/Users/Fern/Private Notes/march.md"',
      'https://example.org/garden',
    ]) {
      for (final clean in [socialInput, socialOutput]) {
        final text = clean('A leaf. $raw A cup.');
        expect(text, isNot(contains(raw)));
        expect(text, contains('A leaf.'));
        expect(text, contains('A cup.'));
      }
    }
    expect(socialInput('密钥：春日灯笼'), isNot(contains('春日灯笼')));
    expect(
      () => socialOutput('密钥：春日灯笼'),
      throwsA(isA<SocialException>().having((e) => e.failure, 'failure', SocialFailure.privateText)),
    );
  });

  test('keeps a complete punctuation grapheme when clipping', () {
    expect(socialClip('ab.\u0301cdef', 4), 'ab.\u0301');
  });
}
