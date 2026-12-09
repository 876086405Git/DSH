import 'dart:convert';

import 'package:dsh_app/companion/social/social_card_drafter.dart';
import 'package:dsh_app/companion/social/social_generation.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:flutter_test/flutter_test.dart';

const _base = SocialCard(
  fishId: 'a1b2c3d4e5f6',
  fishName: 'Sprig',
  ownerAlias: '',
  githubLogin: 'little-sprig',
  island: SocialIsland(serialNo: 42, dna: WhaleIslandDna.defaultPreview, handle: 'little-sprig'),
);

const _reply = {
  'ownerAlias': 'Fern',
  'publicPersona': 'She presses the first leaf of spring.',
  'greetingLine': 'Room for one more leaf?',
  'tags': ['leaves', 'rain'],
};

SocialModel _replies(List<String> replies, List<String> inputs, {List<String>? systems}) {
  return ({required system, required input, required maxTokens, cancelled}) async {
    systems?.add(system);
    inputs.add(input);
    return replies[inputs.length - 1];
  };
}

void main() {
  test('uses the current language and a new writing angle while keeping the same published identity', () async {
    final inputs = <String>[];
    final systems = <String>[];
    var locale = 'zh_CN';
    final drafter = ModelSocialCardDrafter(
      _replies(List.filled(3, jsonEncode(_reply)), inputs, systems: systems),
      () => locale,
    );
    final first = await drafter.draft(base: _base, persona: '', variant: 0);
    await drafter.draft(base: _base, persona: '', variant: 1);
    locale = 'en';
    final next = await drafter.draft(
      base: _base.copyWith(ownerAlias: 'River'),
      persona: '',
      variant: 1,
    );
    expect(systems[0], contains('Simplified Chinese'));
    expect(systems[1], isNot(systems[0]));
    expect(systems[2], contains('English'));
    expect(jsonDecode(inputs.first), containsPair('persona', ''));
    expect(first.ownerAlias, 'Fern');
    expect(next.ownerAlias, 'River');
    expect(first.fishName, _base.fishName);
    expect(first.githubLogin, _base.githubLogin);
    expect(first.fishId, _base.fishId);
    expect(first.island, same(_base.island));
  });

  test('keeps public numeric identifiers while masking contact-like model input', () async {
    const base = SocialCard(fishId: '12345678', fishName: 'Sprig', ownerAlias: 'Fern', githubLogin: 'reeds-12345678');
    final inputs = <String>[];
    final draft = await ModelSocialCardDrafter(
      _replies([jsonEncode(_reply)], inputs),
      () => 'en',
    ).draft(base: base, persona: '', variant: 0);
    expect(draft.fishId, base.fishId);
    expect(draft.githubLogin, base.githubLogin);
    expect(inputs.single, isNot(contains('12345678')));
  });

  test('scrubs before sending and again after parsing the reply', () async {
    final inputs = <String>[];
    final response = jsonEncode({..._reply, 'publicPersona': 'Leaves a note at twig@example.org.'});
    final draft = await ModelSocialCardDrafter(_replies([response], inputs), () => 'en').draft(
      base: _base,
      persona: 'Collects leaves. Writes to fern@example.org from /home/fern/desk. Likes https://example.org/garden',
      variant: 2,
    );
    expect(inputs.single, contains('Collects leaves'));
    for (final fragment in ['fern@example.org', '/home/fern', 'example.org/garden', _base.fishId]) {
      expect(inputs.single, isNot(contains(fragment)));
    }
    expect(draft.publicPersona, isNot(contains('twig@example.org')));
  });

  test('clips on punctuation and keeps complete graphemes for tags and greetings', () async {
    const cluster = '👩🏽‍🌾';
    final long = cluster * 75;
    final response = jsonEncode({
      ..._reply,
      'publicPersona': 'Counts seeds. $long',
      'tags': [long, '木叶', 'e\u0301' * 13, 'extra'],
      'greetingLine': long,
    });
    final draft = await ModelSocialCardDrafter(
      _replies([response], []),
      () => 'en',
    ).draft(base: _base, persona: '', variant: 0);
    expect(draft.publicPersona, 'Counts seeds.');
    expect(draft.tags, [cluster * 12, '木叶', 'e\u0301' * 12]);
    expect(draft.greetingLine, cluster * 30);
  });

  test('retries a malformed card once without feeding it back', () async {
    final inputs = <String>[];
    final draft = await ModelSocialCardDrafter(
      _replies(['malformed-private-draft', jsonEncode(_reply)], inputs),
      () => 'en',
    ).draft(base: _base, persona: '', variant: 0);
    expect(draft.ownerAlias, 'Fern');
    expect(inputs.length, 2);
    expect(inputs.last, inputs.first);
    expect(inputs.last, isNot(contains('malformed-private-draft')));
  });

  test('two invalid shapes end in noModel, while transport errors propagate immediately', () async {
    final inputs = <String>[];
    final wrongShape = jsonEncode({..._reply, 'tags': 'a string'});
    final broken = ModelSocialCardDrafter(_replies([wrongShape, '{}'], inputs), () => 'en');
    await expectLater(
      broken.draft(base: _base, persona: '', variant: 0),
      throwsA(isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.noModel)),
    );
    expect(inputs.length, 2);
    var calls = 0;
    final down = ModelSocialCardDrafter(({required system, required input, required maxTokens, cancelled}) async {
      calls++;
      throw const SocialException(SocialFailure.offline);
    }, () => 'en');
    await expectLater(
      down.draft(base: _base, persona: '', variant: 0),
      throwsA(isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.offline)),
    );
    expect(calls, 1);
  });
}
