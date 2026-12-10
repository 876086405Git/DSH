import 'dart:convert';

import 'package:dsh_app/companion/social/social_card_drafter.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('repeated redraws vary the writing brief without requiring more owner information', () async {
    const base = SocialCard(fishId: 'a', fishName: '茶枝', ownerAlias: '阿青');
    final systems = <String>[];
    final inputs = <String>{};
    final drafter = ModelSocialCardDrafter(({required system, required input, required maxTokens, cancelled}) async {
      systems.add(system);
      inputs.add(input);
      return jsonEncode({
        'publicPersona': '捡来的茶梗总要在窗台上排一排。',
        'tags': ['茶叶'],
        'greetingLine': '杯底留了半口春天。',
      });
    }, () => 'zh_CN');
    for (var variant = 0; variant <= 30; variant++) {
      await drafter.draft(base: base, persona: '给茶叶分颜色。', variant: variant);
    }
    expect(inputs, hasLength(1));
    expect(systems[6], isNot(systems.first));
    // The serial keeps later passes distinct. The direction itself must vary across the first pass.
    final briefs = systems.map((system) => system.replaceFirst(RegExp(r'Variation \d+'), 'Variation'));
    expect(briefs.take(30).toSet(), hasLength(30));
    expect(systems[30], isNot(systems.first));
    for (var i = 1; i < systems.length; i++) {
      expect(systems[i], isNot(systems[i - 1]));
    }
  });
}
