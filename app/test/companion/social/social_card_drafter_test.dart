import 'dart:convert';
import 'dart:ui' as ui;

import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:dsh_app/companion/social/social_card_drafter.dart';
import 'package:dsh_app/companion/social/social_generation.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:dsh_app/remote/secret_store.dart';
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

const _invalidUtf16Cards = [
  r'{"ownerAlias":"Fern","publicPersona":"Keeps a tea tin.","tags":["tea"],'
      r'"greetingLine":"REJECTED_UTF16\ud800"}',
  r'{"ownerAlias":"Fern","publicPersona":"Keeps a tea tin.","tags":["","bad\udc00","rain"],'
      r'"greetingLine":"Tea is warm."}',
];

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
      _replies(List.filled(3, jsonEncode({..._reply, 'fishName': 'Model rename'})), inputs, systems: systems),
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
    expect(next.fishName, _base.fishName);
    expect(first.githubLogin, _base.githubLogin);
    expect(first.fishId, _base.fishId);
    expect(first.island, same(_base.island));
  });

  for (final (locale, name) in [('zh_CN', '她'), ('en', 'her')]) {
    test('uses the localized default name for an unnamed card in $locale', () async {
      final inputs = <String>[];
      final draft =
          await ModelSocialCardDrafter(
            _replies([
              jsonEncode({..._reply, 'fishName': 'Model rename'}),
            ], inputs),
            () => locale,
          ).draft(
            base: _base.copyWith(fishName: ''),
            persona: '',
            variant: 0,
          );
      expect(inputs, hasLength(1));
      expect((jsonDecode(inputs.single)['fishName'], draft.fishName), (name, name));
    });
  }

  test('blank optional tags do not discard a complete card or pull in later tags', () async {
    for (final (tags, expected) in const [
      (['', 'tea'], ['tea']),
      (['  ', '\t\n', '\r', 'rain'], <String>[]),
      (['', ' tea ', '🌾', 'rain'], ['tea', '🌾']),
    ]) {
      final inputs = <String>[];
      final response = jsonEncode({..._reply, 'tags': tags});
      final draft = await ModelSocialCardDrafter(
        _replies([response, response], inputs),
        () => 'en',
      ).draft(base: _base, persona: '', variant: 0);
      expect(draft.tags, expected);
      expect(draft.publicPersona, _reply['publicPersona']);
      expect(draft.greetingLine, _reply['greetingLine']);
      expect(inputs, hasLength(1));
    }
  });

  test('draft interests keep their first occurrence after cleaning and clipping', () async {
    for (final (tags, expected) in const [
      ([' tea ', 'tea', 'rain', 'unused'], ['tea', 'rain']),
      (['coffee roasting', 'coffee roasters', 'rain', 'unused'], ['coffee roast', 'rain']),
      (['paper\nboats', 'paper boats', 'rain'], ['paper boats', 'rain']),
      (['caf\u00e9', 'cafe\u0301', 'caf\u00e9'], ['caf\u00e9', 'cafe\u0301']),
    ]) {
      final inputs = <String>[];
      final response = jsonEncode({..._reply, 'tags': tags});
      final draft = await ModelSocialCardDrafter(
        _replies([response], inputs),
        () => 'en',
      ).draft(base: _base, persona: '', variant: 0);
      expect(draft.tags, expected);
      expect(inputs, hasLength(1));
    }
  });

  test('blank tags do not hide a non-string tag in the same reply', () async {
    final inputs = <String>[];
    final draft = await ModelSocialCardDrafter(
      _replies([
        jsonEncode({
          ..._reply,
          'tags': ['', null],
        }),
        jsonEncode(_reply),
      ], inputs),
      () => 'en',
    ).draft(base: _base, persona: '', variant: 0);
    expect(draft.tags, _reply['tags']);
    expect(inputs, hasLength(2));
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

  test('folds next-line separators before a draft becomes a signed public card', () async {
    final identity = await SocialIdentity.load(MemorySecretStore());
    final base = SocialCard(fishId: identity.fishId, fishName: 'Sprig', ownerAlias: '');
    final inputs = <String>[];
    final response = jsonEncode({
      'ownerAlias': 'Tea\u0085Friend',
      'publicPersona': 'She folds\u0085paper boats.',
      'tags': ['paper\u0085boats'],
      'greetingLine': 'Come\u0085in.',
    });
    final draft = await ModelSocialCardDrafter(
      _replies([response], inputs),
      () => 'en',
    ).draft(base: base, persona: '', variant: 0);
    final signed = await const SocialCardCodec().sign(draft, identity, updatedAtMs: 1);

    expect(
      [signed.card.ownerAlias, signed.card.publicPersona, ...signed.card.tags, signed.card.greetingLine],
      ['Tea Friend', 'She folds paper boats.', 'paper boats', 'Come in.'],
    );
    expect(inputs, hasLength(1));
  });

  test('keeps whole graphemes within signed card budgets and still clips on punctuation', () async {
    const cluster = '👩🏽‍🌾';
    final long = cluster * 75;
    final identity = await SocialIdentity.load(MemorySecretStore());
    final base = SocialCard(fishId: identity.fishId, fishName: 'Sprig', ownerAlias: '');
    for (final (persona, expected) in [('Counts seeds. $long', 'Counts seeds.'), (long, cluster * 15)]) {
      final response = jsonEncode({
        ..._reply,
        'ownerAlias': long,
        'publicPersona': persona,
        'tags': [long, '木叶', 'e\u0301' * 13, 'extra'],
        'greetingLine': long,
      });
      final draft = await ModelSocialCardDrafter(
        _replies([response], []),
        () => 'en',
      ).draft(base: base, persona: '', variant: 0);
      final signed = await const SocialCardCodec().sign(draft, identity, updatedAtMs: 1);
      expect(signed.card.ownerAlias, cluster * 6);
      expect(signed.card.publicPersona, expected);
      expect(signed.card.tags, [cluster * 3, '木叶', 'e\u0301' * 6]);
      expect(signed.card.greetingLine, cluster * 7);
    }
  });

  test('ordinary accented and emoji interests can be signed without normalizing their text', () async {
    final identity = await SocialIdentity.load(MemorySecretStore());
    final base = SocialCard(fishId: identity.fishId, fishName: 'Sprig', ownerAlias: '');
    for (final (tag, expected) in [
      ('caf\u00e9 au lait', 'caf\u00e9 au lait'),
      ('cafe\u0301 au lait', 'cafe\u0301 au lai'),
      ('gardener 👩🏽‍🌾', 'gardener'),
    ]) {
      final inputs = <String>[];
      final response = jsonEncode({
        ..._reply,
        'tags': [tag],
        'greetingLine': 'Tea. Come in.',
      });
      final draft = await ModelSocialCardDrafter(
        _replies([response], inputs),
        () => 'en',
      ).draft(base: base, persona: '', variant: 0);
      final signed = await const SocialCardCodec().sign(draft, identity, updatedAtMs: 1);
      expect(signed.card.tags, [expected]);
      expect(signed.card.greetingLine, 'Tea. Come in.');
      expect(inputs, hasLength(1));
    }
  });

  test('a first grapheme beyond the card budget follows the existing empty-field retry', () async {
    final inputs = <String>[];
    final tooWide = 'e${'\u0301' * 12}';
    final draft = await ModelSocialCardDrafter(
      _replies([
        jsonEncode({
          ..._reply,
          'tags': ['$tooWide tea'],
        }),
        jsonEncode(_reply),
      ], inputs),
      () => 'en',
    ).draft(base: _base, persona: '', variant: 0);
    expect(draft.tags, _reply['tags']);
    expect(inputs, hasLength(2));
    expect(inputs.last, inputs.first);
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

  test('model text repairs lone surrogates without another call and preserves valid Unicode', () async {
    const greeting = 'Cafe\u0301 tea 👩🏽‍🌾';
    final valid = jsonEncode({
      ..._reply,
      'greetingLine': greeting,
      'tags': ['', 'tea', '🌾', 'unused'],
    });
    for (final (response, expectedGreeting, expectedTags) in [
      (_invalidUtf16Cards[0], 'REJECTED_UTF16\uFFFD', ['tea']),
      (_invalidUtf16Cards[1], 'Tea is warm.', ['bad\uFFFD', 'rain']),
      (valid, greeting, ['tea', '🌾']),
    ]) {
      final inputs = <String>[];
      final draft = await ModelSocialCardDrafter(
        _replies([response], inputs),
        () => 'en',
      ).draft(base: _base, persona: '', variant: 0);
      expect(inputs, hasLength(1));
      expect(draft.greetingLine, expectedGreeting);
      expect(draft.tags, expectedTags);
      for (final text in [draft.greetingLine, ...draft.tags]) {
        final paragraph = (ui.ParagraphBuilder(ui.ParagraphStyle())..addText(text)).build();
        paragraph.dispose();
      }
    }
  });

  test('clipped malformed suffixes and unselected tags do not discard a usable card', () async {
    const response =
        r'{"ownerAlias":"Fern","publicPersona":"Keeps tea.",'
        r'"greetingLine":"Tea is warm. Take a seat by the window.\ud800",'
        r'"tags":["","tea","rain","\udc00"]}';
    final inputs = <String>[];
    final draft = await ModelSocialCardDrafter(
      _replies([response], inputs),
      () => 'en',
    ).draft(base: _base, persona: '', variant: 0);
    expect(inputs, hasLength(1));
    expect(draft.greetingLine, 'Tea is warm.');
    expect(draft.tags, ['tea', 'rain']);
  });

  test('two invalid shapes end in draftFailed, while transport errors propagate immediately', () async {
    final inputs = <String>[];
    final wrongShape = jsonEncode({..._reply, 'tags': 'a string'});
    final broken = ModelSocialCardDrafter(_replies([wrongShape, '{}'], inputs), () => 'en');
    await expectLater(
      broken.draft(base: _base, persona: '', variant: 0),
      throwsA(isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.draftFailed)),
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

  test('asks for the active non-Chinese language and falls back cleanly without Chinese default name', () async {
    for (final (code, expectedName) in const [
      ('ja', 'Japanese'),
      ('ru', 'Russian'),
      ('es', 'Spanish'),
      ('ko', 'Korean'),
    ]) {
      final systems = <String>[];
      final draft = await ModelSocialCardDrafter(({required system, required input, required maxTokens, cancelled}) async {
        systems.add(system);
        return jsonEncode(_reply);
      }, () => code).draft(base: const SocialCard(fishId: 'fish-1', fishName: '', ownerAlias: 'Fern'), persona: '', variant: 0);
      expect(systems.single, contains('Write in $expectedName,'), reason: code);
      expect(draft.fishName, isNotEmpty, reason: code);
    }
  });
}
