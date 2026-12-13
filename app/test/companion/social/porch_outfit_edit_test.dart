import 'dart:async';

import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/ui/companion/social/porch_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../chat/support/harness.dart';
import 'social_fakes.dart';

void main() {
  Future<FakeSocialController> openWornField(
    WidgetTester tester, {
    String? fieldText,
    String input = '晴天也听黑胶的慢热小鲸鱼。',
  }) async {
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
    final field = find.text(fieldText ?? sampleMyCard.publicPersona).first;
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).last, input);
    return social;
  }

  Future<void> saveEdit(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, '好了').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('an edit to the worn outfit is published', (tester) async {
    final social = await openWornField(tester);
    await saveEdit(tester);
    expect(social.calls, contains('publish'));
  });

  testWidgets('a draft that arrives while the worn outfit is being edited is kept', (tester) async {
    final social = await openWornField(tester);
    await social.draftCard();
    await saveEdit(tester);
    expect(social.calls, isNot(contains('publish')));
    expect(social.calls, contains('draft'));
  });

  testWidgets('editing outfit tags preserves whole graphemes within the card budget', (tester) async {
    final social = await openWornField(
      tester,
      fieldText: sampleMyCard.tags.first,
      input: 'coffeeandmilk gardeners👩🏽‍🌾 jazz',
    );
    await saveEdit(tester);
    expect(social.calls, contains('publish'));
    expect(social.state.card!.tags, ['coffeeandmil', 'gardeners', 'jazz']);
  });

  testWidgets('a second line edited while the first is still going out keeps the first', (tester) async {
    final social = await openWornField(tester, input: '晴天也听黑胶的慢热小鲸鱼。');
    final held = social.publishGate = Completer<void>();
    await saveEdit(tester);
    expect(find.text('晴天也听黑胶的慢热小鲸鱼。'), findsOneWidget);

    await tester.tap(find.text('“${sampleMyCard.greetingLine}”'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).last, '进来坐。');
    await saveEdit(tester);
    held.complete();
    await tester.pump();

    expect(social.state.card!.publicPersona, '晴天也听黑胶的慢热小鲸鱼。');
    expect(social.state.card!.greetingLine, '进来坐。');
  });

  testWidgets('an edit that fails to go out stays for the next try', (tester) async {
    final social = await openWornField(tester, input: '晴天也听黑胶的慢热小鲸鱼。');
    social.publishFailure = const SocialException(SocialFailure.offline);
    await saveEdit(tester);
    expect(social.state.card!.publicPersona, sampleMyCard.publicPersona);
    expect(find.text('晴天也听黑胶的慢热小鲸鱼。'), findsOneWidget);

    await tester.tap(find.text('“${sampleMyCard.greetingLine}”'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).last, '进来坐。');
    await saveEdit(tester);
    expect(social.state.card!.publicPersona, '晴天也听黑胶的慢热小鲸鱼。');
    expect(social.state.card!.greetingLine, '进来坐。');
  });

  testWidgets('a rejected edit is dropped so the next edit can go out', (tester) async {
    final social = await openWornField(tester, input: '晴天也听黑胶的慢热小鲸鱼。');
    social.publishFailure = const SocialException(SocialFailure.privateText);
    await saveEdit(tester);
    expect(find.text('晴天也听黑胶的慢热小鲸鱼。'), findsNothing);

    await tester.tap(find.text('“${sampleMyCard.greetingLine}”'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).last, '进来坐。');
    await saveEdit(tester);
    expect(social.state.card!.publicPersona, sampleMyCard.publicPersona);
    expect(social.state.card!.greetingLine, '进来坐。');
  });

  testWidgets('a name the card cannot carry stays in the editor, counted as the card counts', (tester) async {
    final social = await openWornField(tester, fieldText: sampleMyCard.fishName, input: '👍🏽' * 13);
    await tester.pump();
    expect(find.text('26/24'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '好了').last);
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    expect(social.calls, isNot(contains('publish')));

    await tester.enterText(find.byType(TextField).last, '👍🏽' * 12);
    await tester.pump();
    expect(find.text('24/24'), findsOneWidget);
    await saveEdit(tester);
    expect(social.state.card!.fishName, '👍🏽' * 12);
  });

  testWidgets('a rejected edit gives back the offline edit before it', (tester) async {
    final social = await openWornField(tester, input: '晴天也听黑胶的慢热小鲸鱼。');
    social.publishFailure = const SocialException(SocialFailure.offline);
    await saveEdit(tester);

    await tester.tap(find.text('“${sampleMyCard.greetingLine}”'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).last, 'alice@example.org');
    social.publishFailure = const SocialException(SocialFailure.privateText);
    await saveEdit(tester);
    expect(find.text('晴天也听黑胶的慢热小鲸鱼。'), findsOneWidget);

    await tester.tap(find.text('“${sampleMyCard.greetingLine}”'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).last, '进来坐。');
    await saveEdit(tester);
    expect(social.state.card!.publicPersona, '晴天也听黑胶的慢热小鲸鱼。');
    expect(social.state.card!.greetingLine, '进来坐。');
  });

  testWidgets('two queued edits that are both rejected leave the worn card', (tester) async {
    final social = await openWornField(tester, input: 'alice@example.org');
    social.publishRejects = (card) => card.publicPersona.contains('@');
    final held = social.publishGate = Completer<void>();
    await saveEdit(tester);

    await tester.tap(find.text('“${sampleMyCard.greetingLine}”'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).last, '进来坐。');
    await saveEdit(tester);
    held.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('alice@example.org'), findsNothing);
    expect(find.text(sampleMyCard.publicPersona), findsOneWidget);
  });

  testWidgets('an offline edit outlasts two queued edits that are rejected', (tester) async {
    final social = await openWornField(tester, input: '晴天也听黑胶的慢热小鲸鱼。');
    social.publishFailure = const SocialException(SocialFailure.offline);
    await saveEdit(tester);

    social.publishRejects = (card) => card.greetingLine.contains('@');
    final held = social.publishGate = Completer<void>();
    for (final greeting in ['alice@example.org', 'alice@example.org 进来坐']) {
      await tester.tap(find.textContaining(greeting == 'alice@example.org' ? sampleMyCard.greetingLine : 'alice@'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.enterText(find.byType(TextField).last, greeting);
      await saveEdit(tester);
    }
    held.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('晴天也听黑胶的慢热小鲸鱼。'), findsOneWidget);
    expect(find.textContaining('alice@'), findsNothing);
  });

  testWidgets('wearing a new outfit drops an edit that never went out', (tester) async {
    final social = await openWornField(tester, input: '晴天也听黑胶的慢热小鲸鱼。');
    social.publishFailure = const SocialException(SocialFailure.offline);
    await saveEdit(tester);
    await social.draftCard();
    await tester.pump(const Duration(milliseconds: 500));
    final wear = find.text('就穿这件出门');
    await tester.ensureVisible(wear);
    await tester.tap(wear);
    await tester.pump(const Duration(milliseconds: 500));
    expect(social.calls.where((c) => c == 'publish'), hasLength(2));
    expect(find.text('晴天也听黑胶的慢热小鲸鱼。'), findsNothing);
  });

  testWidgets('her own card offers a way back in once the line about her is cleared', (tester) async {
    final social = await openWornField(tester, input: '');
    await saveEdit(tester);
    expect(social.state.card!.publicPersona, isEmpty);
    await tester.tap(find.text('一句话介绍'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('a private tag is not clipped into something that passes as public', (tester) async {
    final social = await openWornField(tester, fieldText: sampleMyCard.tags.first, input: 'alice@example.org jazz');
    await saveEdit(tester);
    expect(social.state.card!.tags, ['alice@example.org', 'jazz']);
  });
}
