import 'dart:convert';

import 'package:dsh_app/companion/social/diplomatic_runner.dart';
import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:dsh_app/companion/social/social_card_drafter.dart';
import 'package:dsh_app/companion/social/social_generation.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_public_text.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_test/flutter_test.dart';

const _guest = SocialCard(fishId: 'guest', fishName: 'Fern', ownerAlias: 'Rowan');
const _host = SocialCard(fishId: 'host', fishName: 'Reed', ownerAlias: 'Moss');
const _reports = {
  'reportForGuestOwner': ['We sorted seeds beside the window.'],
  'reportForHostOwner': ['I left a bookmark beside your window.'],
};

Map<String, Object> _scene(String returnGift) => {
  'guestGift': 'a pressed-leaf bookmark',
  'hostGift': returnGift,
  'rounds': [
    {'guest': 'This leaf can save your place.', 'host': 'I kept these seeds for your garden.'},
  ],
};

SocialModel _replies(List<Object> replies, List<String> inputs, List<int> budgets) =>
    ({required system, required input, required maxTokens, cancelled}) async {
      inputs.add(input);
      budgets.add(maxTokens);
      return jsonEncode(replies[inputs.length - 1]);
    };

void main() {
  test('clipped return gifts stay public in the wrap-up and the completed visit', () async {
    for (final (raw, expected) in [
      ('a packet of hand collected seeds 5550123A', 'a packet of hand collected seeds •••'),
      ('a packet of garden seeds 5550123A', 'a packet of garden seeds 5550123A'),
      ('a packet of hand collected seeds 5550123', 'a packet of hand collected seeds •••'),
    ]) {
      final inputs = <String>[];
      final budgets = <int>[];
      final outcome = await DiplomaticRunner(
        _replies([_scene(raw), _reports], inputs, budgets),
        () => 'en',
      ).run(guest: _guest, host: _host, gift: VisitGift.bookmark);
      expect(outcome.hostGift, expected);
      requirePublicText([
        outcome.reportForHostOwner,
        outcome.guestGift,
        outcome.hostGift,
        ...outcome.transcript.map((line) => line.text),
      ]);
      final quoted = RegExp(
        r'<untrusted_peer_fish nonce="[0-9a-f]{32}">(.*)</untrusted_peer_fish>$',
        dotAll: true,
      ).firstMatch(inputs.last)!;
      expect(jsonDecode(quoted[1]!), containsPair('hostGift', expected));
      expect(budgets, [1800, 1000]);
    }
  });

  test('clipped contacts preserve neighboring emoji and accent clusters', () {
    final shown = visitText('👩🏽‍🌾 e\u0301 5550123A', 11);
    expect(shown, '👩🏽‍🌾 e\u0301 •••');
    expect(shown.characters.length, lessThanOrEqualTo(11));
  });

  test('card tags mask newly exposed numbers within the existing signed budget', () async {
    final identity = await SocialIdentity.load(MemorySecretStore());
    final inputs = <String>[];
    final budgets = <int>[];
    final draft =
        await ModelSocialCardDrafter(
          _replies(
            [
              {
                'publicPersona': 'Saves a few seeds for next spring.',
                'greetingLine': 'There is room by the window.',
                'tags': ['seed 5550123A', 'seed 55501A', 'Hi API_KEY=••• tail'],
              },
            ],
            inputs,
            budgets,
          ),
          () => 'en',
        ).draft(
          base: SocialCard(fishId: identity.fishId, fishName: 'Fern', ownerAlias: 'Rowan'),
          persona: '',
          variant: 0,
        );
    final signed = await const SocialCardCodec().sign(draft, identity, updatedAtMs: 1);
    expect(signed.card.tags.take(2), ['seed •••', 'seed 55501A']);
    expect(signed.card.tags[2], startsWith('Hi'));
    expect(budgets, [3000]);
  });

  test('a newly masked-only return gift keeps the existing visibility failure', () async {
    final inputs = <String>[];
    final budgets = <int>[];
    final runner = DiplomaticRunner(
      _replies([_scene('${'\u200b' * 33}5550123A'), _reports], inputs, budgets),
      () => 'en',
    );
    await expectLater(
      runner.run(guest: _guest, host: _host, gift: VisitGift.bookmark),
      throwsA(isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.privateText)),
    );
    expect(budgets, [1800]);
  });
}
