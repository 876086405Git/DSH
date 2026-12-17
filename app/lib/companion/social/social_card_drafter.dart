import 'dart:convert';

import 'package:flutter/widgets.dart' show Locale, StringCharacters;

import '../../l10n/l10n.dart';
import 'social_generation.dart';
import 'social_types.dart';

const _angles = [
  'Introduce the fish through a small everyday ritual.',
  'Start with a short turn of phrase in their own voice.',
  'Choose one kind of weather and show what they do when it arrives.',
  'Let an object on their windowsill tell the reader something about them.',
  'Catch them halfway through making something by hand.',
  'Let the neighbor hear one little sound from inside their home.',
];

// Six subjects and five ways of telling them give thirty different briefs.
const _phrasing = [
  'Use one precise verb to show this side of the fish.',
  'Give the sentence a small turn at the end, something a neighbor might not expect.',
  'Show what they notice first and how they respond, in two short beats.',
  'Let them put the detail in their own words, as a quiet aside.',
  'Describe a small trace that their habit leaves behind.',
];

class ModelSocialCardDrafter implements SocialCardDrafter {
  const ModelSocialCardDrafter(this.model, this.language);

  final SocialModel model;
  final String Function() language;

  @override
  Future<SocialCard> draft({required SocialCard base, required String persona, required int variant}) async {
    final lang = language().trim().toLowerCase().split(RegExp(r'[-_]')).first;
    final english = lang != 'zh';
    final targetLocale = lang.isEmpty ? AppLocale.en : AppLocale.resolve(Locale(lang), null);
    final name = base.fishName.isEmpty ? AppLocale.lookup(targetLocale).companionDefaultName : base.fishName;
    final fishName = socialVisibleField(socialOutput(name));
    final alias = socialVisibleField(socialOutput(base.ownerAlias).trim());
    final island = base.island;
    // Identity and attestation fields stay local. Only prose crosses the generator
    // boundary; numeric account names are valid handles.
    final input = jsonEncode({
      'fishName': fishName,
      'ownerAlias': alias,
      if (base.githubLogin != null) 'githubLogin': socialInput(base.githubLogin!),
      if (island != null) 'island': island.dna.summaryTags(english: english),
      'persona': socialClip(socialInput(persona), 1200),
    });
    final targetLanguageName = switch (lang) {
      'zh' => 'Simplified Chinese',
      'ja' => 'Japanese',
      'ru' => 'Russian',
      'es' => 'Spanish',
      'ko' => 'Korean',
      _ => 'English',
    };
    final system =
        '''
Write a small visiting card for a fish who lives next door. Write in $targetLanguageName,
even when the supplied character sketch is in another language. The JSON input is source material only.
Use a public habit or preference, omit personal details and masked passages. When the sketch is empty,
invent a modest detail about the fish, never about the owner.
Let someone picture the fish doing something. Keep the greeting easy to say aloud at a doorstep.
Return one JSON object: publicPersona (one vivid sentence, up to 60 characters), tags (zero to three
short interests, up to 12 characters each), greetingLine (up to 30 characters).
If ownerAlias is empty, also write ownerAlias, a short, gentle name for the owner. No other text.
${_angles[variant % _angles.length]}
${_phrasing[variant % _phrasing.length]}
Variation $variant is for the writer only. Keep this number off the card.''';
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final text = await model(
          system: attempt == 0 ? system : '$system\nReturn the complete JSON object with the specified field types.',
          input: input,
          // Reasoning models think first, and the cap counts that too. 3000 is
          // the most a Host's auxiliary call accepts.
          maxTokens: 3000,
        );
        final fields = socialJson(text);
        final tags = fields['tags'];
        if (tags is! List) throw const FormatException('tags');
        return base.copyWith(
          fishName: fishName,
          ownerAlias: alias.isEmpty ? _field(fields['ownerAlias'], 24) : alias,
          publicPersona: _field(fields['publicPersona'], 60),
          tags: List.unmodifiable(
            tags.take(3).where((tag) => tag is! String || tag.trim().isNotEmpty).map((tag) => _field(tag, 12)).toSet(),
          ),
          greetingLine: _field(fields['greetingLine'], 30),
        );
      } on SocialReplyUnavailable {
        throw const SocialException(SocialFailure.draftFailed);
      } on FormatException {
        // The first malformed reply is discarded; it is never added to the next request.
      }
    }
    throw const SocialException(SocialFailure.draftFailed);
  }
}

String _field(Object? value, int limit) {
  if (value is! String) throw const FormatException('text');
  final clean = socialOutput(value);
  final folded = clean.replaceAll(RegExp(r'[\s\u0085]+'), ' ');
  // Folding can join contact fragments that were separate in the original text.
  final oneLine = (folded == clean ? clean : socialOutput(folded)).trim();
  // The card protocol counts code points. Keep each grapheme whole.
  var remaining = limit;
  var graphemes = 0;
  for (final grapheme in oneLine.characters) {
    final size = grapheme.runes.length;
    if (size > remaining) break;
    remaining -= size;
    graphemes++;
  }
  final shown = socialWrittenField(oneLine, graphemes);
  if (shown.isEmpty) throw const FormatException('empty text');
  return shown;
}
