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
  'reportForGuestOwner': ['We sorted garden labels by the window.'],
  'reportForHostOwner': ['I left a bookmark beside your window.'],
};

Map<String, Object> _scene(String returnGift) => {
  'guestGift': 'a pressed-leaf bookmark',
  'hostGift': returnGift,
  'rounds': [
    {'guest': 'This leaf can save your place.', 'host': 'I made a marker for your seedlings.'},
  ],
};

SocialModel _replies(List<Object> replies, List<String> inputs, List<int> budgets) =>
    ({required system, required input, required maxTokens, cancelled}) async {
      inputs.add(input);
      budgets.add(maxTokens);
      return jsonEncode(replies[inputs.length - 1]);
    };

void main() {
  test('clipped credential-shaped gift labels stay public through the wrap-up', () async {
    for (final (raw, lead, unchanged) in [
      ('cardboard plant tag AKIAABCDEFGHIJKLMNOPQ', 'cardboard plant tag', false),
      ('cardboard plant tag ASIAABCDEFGHIJKLMNOPQ', 'cardboard plant tag', false),
      ('a wooden marker LTAI${'a' * 21}', 'a wooden marker', false),
      ('Tag AKID${'A' * 37}', 'Tag', false),
      ('cardboard plant tag AKIAABCDEFGHIJKLMNOPa', 'cardboard plant tag', false),
      ('a wooden marker LTAI${'a' * 20}_', 'a wooden marker', false),
      ('cardboard plant tag AKIAABCDEFGHIJKLMNOP', 'cardboard plant tag', false),
      ('plant tag AKIAABCDEFGHIJKLMNOPQ', 'plant tag', true),
    ]) {
      final inputs = <String>[];
      final budgets = <int>[];
      final outcome = await DiplomaticRunner(
        _replies([_scene(raw), _reports], inputs, budgets),
        () => 'en',
      ).run(guest: _guest, host: _host, gift: VisitGift.bookmark);
      expect(outcome.hostGift, startsWith(lead));
      expect(outcome.hostGift.characters.length, lessThanOrEqualTo(40));
      if (unchanged) expect(outcome.hostGift, raw);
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
      expect(jsonDecode(quoted[1]!), containsPair('hostGift', outcome.hostGift));
      expect(budgets, [1800, 1000]);
    }
  });

  test('credential and phone clipping keep their shared field public and bounded', () {
    for (final (raw, limit) in [('Tea 5550123 AKIAABCDEFGHIJKLMNOPQ', 28), ('Tea AKIAABCDEFGHIJKLMNOP 5550123A', 19)]) {
      final shown = visitText(raw, limit);
      expect(shown, startsWith('Tea'));
      expect(shown.characters.length, lessThanOrEqualTo(limit));
      requirePublicText([shown]);
    }
  });

  test('a clipped card credential keeps its accent cluster within the signed budget', () async {
    final identity = await SocialIdentity.load(MemorySecretStore());
    final inputs = <String>[];
    final budgets = <int>[];
    final draft =
        await ModelSocialCardDrafter(
          _replies(
            [
              {
                'publicPersona': 'Keeps a few seedlings on the windowsill.',
                'greetingLine': 'Hi e\u0301 LTAI${'a' * 21}',
                'tags': ['gardening'],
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
    expect(signed.card.greetingLine, startsWith('Hi e\u0301'));
    expect(signed.card.greetingLine.runes.length, lessThanOrEqualTo(30));
    requirePublicText(socialCardText(signed.card));
    expect(budgets, [3000]);
  });

  test('an invisible return gift with only a new credential mask fails before the wrap-up', () async {
    final inputs = <String>[];
    final budgets = <int>[];
    final runner = DiplomaticRunner(
      _replies([_scene('${'\u200b' * 20}AKIAABCDEFGHIJKLMNOPQ'), _reports], inputs, budgets),
      () => 'en',
    );
    await expectLater(
      runner.run(guest: _guest, host: _host, gift: VisitGift.bookmark),
      throwsA(isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.privateText)),
    );
    expect(budgets, [1800]);
  });
}
