import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/companion/social/porch_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../chat/support/harness.dart';
import 'social_fakes.dart';

void main() {
  testWidgets('a visit waits for an approved card without losing its note', (tester) async {
    final social = FakeSocialController(sampleSocialState(published: false));
    final neighbor = sampleNeighbors.first;
    await tester.pumpWidget(
      testApp(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showVisitSendSheet(context, neighbor),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        overrides: [companionSocialProvider.overrideWith(() => social)],
      ),
    );
    final context = tester.element(find.byType(Scaffold));
    final container = ProviderScope.containerOf(context);
    final l10n = context.l10n;
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final hint = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.textContaining(l10n.porchPairNeedsCard),
    );
    expect(hint, findsOneWidget);
    const note = '替我问候一下邻居。';
    await tester.enterText(find.byType(TextField), note);
    final go = find.widgetWithText(FilledButton, l10n.porchVisitGo);
    expect(container.read(companionSocialProvider).draft, same(sampleMyCard));
    expect(tester.widget<FilledButton>(go).onPressed, isNull);
    expect(social.calls, isEmpty);

    await social.publishCard(sampleMyCard);
    await tester.pump();
    expect(hint, findsNothing);
    expect(tester.widget<FilledButton>(go).onPressed, isNotNull);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, note);
    await tester.ensureVisible(go);
    await tester.tap(go);
    await tester.pumpAndSettle();
    expect(social.calls, ['publish', 'visit ${neighbor.card.fishId} tea']);
    expect(find.byType(BottomSheet), findsNothing);
  });
}
