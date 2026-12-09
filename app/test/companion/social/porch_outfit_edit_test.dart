import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/ui/companion/social/porch_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../chat/support/harness.dart';
import 'social_fakes.dart';

void main() {
  Future<FakeSocialController> openWornPersona(WidgetTester tester) async {
    final social = FakeSocialController(sampleSocialState());
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: PorchPage(herName: '鲸鱼娘')),
        overrides: [
          companionSocialProvider.overrideWith(() => social),
          oceanPulseProvider.overrideWith((ref) => Stream.value(const OceanPulse(online: 3, today: 12))),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text(sampleMyCard.publicPersona).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).last, '晴天也听黑胶的慢热小鲸鱼。');
    return social;
  }

  Future<void> saveEdit(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, '好了').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('an edit to the worn outfit is published', (tester) async {
    final social = await openWornPersona(tester);
    await saveEdit(tester);
    expect(social.calls, contains('publish'));
  });

  testWidgets('a draft that arrives while the worn outfit is being edited is kept', (tester) async {
    final social = await openWornPersona(tester);
    await social.draftCard();
    await saveEdit(tester);
    expect(social.calls, isNot(contains('publish')));
    expect(social.calls, contains('draft'));
  });
}
