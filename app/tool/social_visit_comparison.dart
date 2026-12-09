// Manual comparison for the writing evaluator. Both versions use the app's
// runner for validation, the wrap-up prompt and the final postcard.
import 'dart:convert';
import 'dart:math';

import 'package:dsh_app/companion/social/diplomatic_runner.dart' show visitText;
import 'package:dsh_app/companion/social/social_generation.dart';
import 'package:dsh_app/companion/social/social_models.dart';

Future<({VisitOutcome whole, VisitOutcome turns})> compareVisitWriting({
  required VisitGift gift,
  required Future<VisitOutcome> Function(SocialModel) visit,
  required SocialModel ask,
  required void Function(String) phase,
}) async {
  String? firstInput;
  phase('整段');
  final whole = await visit(({required system, required input, required maxTokens, cancelled}) {
    firstInput ??= input;
    return ask(system: system, input: input, maxTokens: maxTokens, cancelled: cancelled);
  });
  final count = whole.transcript.length ~/ 2;
  // Keep the same scene, including the randomly sampled gift ideas. Require
  // the complete production envelope before adding quoted previous turns.
  final envelope = RegExp(r'^([^\n]*)\n<untrusted_peer_fish nonce="[0-9a-f]{32}">([^\n]*)</untrusted_peer_fish>$');
  final scene = envelope.firstMatch(firstInput!);
  if (scene == null) throw StateError('串门请求格式已变化，请更新对照工具。');
  final peer = socialJson(scene[2]!);
  final random = Random.secure();
  phase('逐轮');
  final turns = await visit(({required system, required input, required maxTokens, cancelled}) async {
    final quotedScene = socialJson(envelope.firstMatch(input)![2]!);
    if (quotedScene.containsKey('rounds')) {
      // The production runner has accepted all pairs and asks for its postcard.
      return ask(system: system, input: input, maxTokens: maxTokens, cancelled: cancelled);
    }
    final rounds = <Map<String, String>>[];
    final gifts = <String, String>{};
    for (var turn = 1; turn <= count; turn++) {
      final nonce = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      final quoted = jsonEncode({...peer, ...gifts, 'rounds': rounds})
          .replaceAll('<', r'\u003c')
          .replaceAll('>', r'\u003e');
      final reply = await ask(
        system:
            '$system\nFor this version, write only pair $turn of $count. '
            'Return the two short labels guestGift and hostGift with the first pair (guestGift is empty if arriving empty-handed). '
            'Keep these names for later pairs. Continue from the quoted pairs. Return just one pair in rounds.',
        input: '${scene[1]}\n<untrusted_peer_fish nonce="$nonce">$quoted</untrusted_peer_fish>',
        maxTokens: maxTokens,
        cancelled: cancelled,
      );
      final result = socialJson(reply);
      final parsed = result['rounds'];
      if (parsed is! List || parsed.length != 1) throw const FormatException('Expected one pair');
      final pair = parsed.single;
      if (pair is! Map) throw const FormatException('Expected guest and host text');
      rounds.add({
        for (final speaker in ['guest', 'host']) speaker: visitText(pair[speaker], 120),
      });
      if (turn == 1) {
        gifts['guestGift'] = gift == VisitGift.none ? '' : visitText(result['guestGift'], 40);
        gifts['hostGift'] = visitText(result['hostGift'], 40);
      }
    }
    return jsonEncode({...gifts, 'rounds': rounds});
  });
  return (whole: whole, turns: turns);
}
