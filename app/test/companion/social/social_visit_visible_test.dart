import 'dart:convert';

import 'package:dsh_app/companion/social/diplomatic_runner.dart';
import 'package:dsh_app/companion/social/social_generation.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:flutter_test/flutter_test.dart';

const _base = SocialCard(fishId: 'ae01', fishName: '小芦', ownerAlias: '');
const _masked = 'twig@example.org。';
const _mail = {
  'reportForGuestOwner': ['我带去了麦茶。', '我带回一张书签。', '茶壶还暖着。'],
  'reportForHostOwner': ['我把茶壶放在檐下了。', '凉一点再喝。'],
};
Map<String, Object?> _scene({String guest = '麦茶还热着。', String gift = '书签'}) => {
  'guestGift': '麦茶',
  'hostGift': gift,
  'rounds': [
    {'guest': guest, 'host': '这张书签留给你。'},
  ],
};

SocialModel _script(List<Object> replies) {
  final sequence = replies.iterator;
  return ({required system, required input, required maxTokens, cancelled}) async {
    expect(sequence.moveNext(), isTrue, reason: 'unexpected extra request');
    return jsonEncode(sequence.current);
  };
}

Matcher get _privateText =>
    throwsA(isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.privateText));

void main() {
  const invisible = '\u2800\u200d\u034f\ufe0f';
  test('a blank utterance retries, while blank items beside readable notes are simply skipped', () async {
    const line = '⠃⠀⠓。👋！';
    const note = '门开着。我把鞋尖擦干了。';
    final runner = DiplomaticRunner(
      _script([
        _scene(guest: invisible),
        _scene(guest: line),
        {
          'reportForGuestOwner': [invisible, note],
          'reportForHostOwner': ['👋', invisible, '……'],
        },
      ]),
      () => 'zh',
    );
    final visit = await runner.run(guest: _base, host: _base, gift: VisitGift.tea);
    expect(visit.transcript.first.text, line);
    expect(visit.reportForGuestOwner, note);
    expect(visit.reportForHostOwner, '👋……');
  });

  test('a wholly invisible report uses just the closing-stage correction before returning visitFailed', () async {
    final blankReport = {
      ..._mail,
      'reportForHostOwner': [invisible],
    };
    final replies = [_scene(), blankReport, blankReport];
    final runner = DiplomaticRunner(({required system, required input, required maxTokens, cancelled}) async {
      return jsonEncode(replies.removeAt(0));
    }, () => 'zh');
    await expectLater(
      runner.run(guest: _base, host: _base, gift: VisitGift.tea),
      throwsA(isA<SocialException>().having((e) => e.failure, 'failure', SocialFailure.visitFailed)),
    );
    expect(replies, isEmpty);
  });

  for (final scene in [_scene(guest: _masked), _scene(gift: _masked)]) {
    test('rejects a masked-only ${scene['hostGift'] == _masked ? 'gift' : 'utterance'} before the postcard', () async {
      final runner = DiplomaticRunner(_script([scene]), () => 'zh_CN');
      await expectLater(runner.run(guest: _base, host: _base, gift: VisitGift.tea), _privateText);
    });
  }

  test('a masked-only sentence cannot fill a required slot on the postcard', () async {
    final runner = DiplomaticRunner(
      _script([
        _scene(),
        {
          ..._mail,
          'reportForHostOwner': ['$_masked$invisible', '凉一点再喝。'],
        },
      ]),
      () => 'zh_CN',
    );
    await expectLater(runner.run(guest: _base, host: _base, gift: VisitGift.tea), _privateText);
  });
}
