import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/social/diplomatic_runner.dart';
import 'package:dsh_app/companion/social/social_card_drafter.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:flutter_test/flutter_test.dart';

const _path = 'test/companion/social/fixtures/visit_cases.json';

SocialCard _card(Map<String, dynamic> data) => SocialCard(
  fishId: data['fishId'] as String,
  fishName: data['fishName'] as String,
  ownerAlias: data['ownerAlias'] as String,
  publicPersona: data['publicPersona'] as String,
  tags: (data['tags'] as List).cast<String>(),
  greetingLine: data['greetingLine'] as String,
);

void main() {
  final cases = (jsonDecode(File(_path).readAsStringSync()) as List).cast<Map<String, dynamic>>();
  for (final item in cases) {
    final locale = item['locale'] as String;
    final guest = _card(item['guest'] as Map<String, dynamic>);
    final host = _card(item['host'] as Map<String, dynamic>);
    final gift = VisitGift.values.byName(item['gift'] as String);
    final dialogue = item['dialogueReply'] as Map<String, dynamic>;
    final postcard = item['postcardReply'] as Map<String, dynamic>;

    test('replays the complete public visit: ${item['id']}', () async {
      final prompts = <String>[];
      final inputs = <String>[];
      final replies = [item['draftReply'], dialogue, postcard];
      Future<String> model({
        required String system,
        required String input,
        required int maxTokens,
        Future<void>? cancelled,
      }) async {
        prompts.add(system);
        inputs.add(input);
        return jsonEncode(replies[prompts.length - 1]);
      }

      final draft = await ModelSocialCardDrafter(
        model,
        () => locale,
      ).draft(base: guest, persona: item['ownerPersona'] as String, variant: 0);
      final visit = await DiplomaticRunner(
        model,
        () => locale,
      ).run(guest: draft, host: host, gift: gift, note: item['note'] as String?);
      expect(prompts, hasLength(3));
      // The fake supplies the prose. These assertions check what language the phone requested.
      final english = locale == 'en';
      expect(prompts.first, contains(english ? 'English' : 'Simplified Chinese'));
      for (final system in prompts.skip(1)) {
        expect(system, contains(english ? 'English' : '简体中文'));
      }
      if (item['id'] == 'long-persona') {
        expect(inputs.first, contains('Bobbin hems aprons'));
        expect(inputs.first, isNot(contains('END-OF-LONG-SKETCH')));
      }
      expect(draft.ownerAlias, isNotEmpty);
      expect(draft.tags, guest.tags);
      expect(visit.transcript.map((line) => line.text), [
        for (final pair in dialogue['rounds'] as List) ...[pair['guest'], pair['host']],
      ]);
      for (var i = 0; i < visit.transcript.length; i++) {
        expect(visit.transcript[i].speaker, i.isEven ? VisitSpeaker.guest : VisitSpeaker.host);
      }
      expect(visit.guestGift, gift == VisitGift.none ? (english ? 'Empty-handed' : '空手') : postcard['guestGift']);
      expect(visit.hostGift, postcard['hostGift']);
      final separator = english ? ' ' : '';
      expect(visit.reportForGuestOwner, (postcard['reportForGuestOwner'] as List).join(separator));
      expect(visit.reportForHostOwner, (postcard['reportForHostOwner'] as List).join(separator));
    });

    if (item['id'] == 'paper-emoji') {
      test('clips long lines between joined emoji', () async {
        const emoji = '👩🏽‍🌾';
        final replies = [
          {
            ...dialogue,
            'rounds': [
              {'guest': emoji * 121, 'host': '坐。'},
            ],
          },
          postcard,
        ].iterator;
        final runner = DiplomaticRunner(({required system, required input, required maxTokens, cancelled}) async {
          expect(replies.moveNext(), isTrue);
          return jsonEncode(replies.current);
        }, () => locale);
        final visit = await runner.run(guest: guest, host: host, gift: gift);
        expect(visit.transcript.first.text, emoji * 120);
      });
    }
  }
}
