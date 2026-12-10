import 'dart:async';

import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/ui/companion/social/porch_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../chat/support/harness.dart';
import 'social_fakes.dart';

/// The store is busy the first time she confirms a pairing.
class _BusyOnce extends FakeSocialController {
  _BusyOnce() : super(sampleSocialState());

  var failed = false;

  @override
  Future<SocialPendingPair> acceptInvite(String text) async {
    if (!failed) {
      failed = true;
      throw StateError('database is locked');
    }
    return super.acceptInvite(text);
  }
}

Future<void> _openIncoming(WidgetTester tester, FakeSocialController social) async {
  await tester.pumpWidget(
    testApp(
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showIncomingInviteSheet(context, 'https://go.dshtui.com/p#invite'),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      overrides: [companionSocialProvider.overrideWith(() => social)],
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('rescanning a saved neighbor waits for their answer instead of showing them as paired', (tester) async {
    final stranger = sampleStrangers.first;
    final social = FakeSocialController(
      CompanionSocialState(
        ready: true,
        card: sampleMyCard,
        neighbors: [...sampleNeighbors, SocialNeighbor(card: stranger, pairedAt: DateTime(2026, 12, 1))],
      ),
    );
    await _openIncoming(tester, social);
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('waiting')), findsOneWidget);
    expect(find.byKey(const ValueKey('paired')), findsNothing);

    social.refuse(stranger.fishId, SocialFailure.inviteUsed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('refused')), findsOneWidget);
  });

  testWidgets('a store error on confirming a pairing leaves the sheet ready to try again', (tester) async {
    final social = _BusyOnce();
    await tester.pumpWidget(
      testApp(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showIncomingInviteSheet(context, 'https://go.dshtui.com/p#invite'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        overrides: [companionSocialProvider.overrideWith(() => social)],
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    FilledButton confirm() => tester.widget<FilledButton>(find.byType(FilledButton));
    // The raw error goes on up (the app's error handler has it); catch it here.
    Object? raised;
    await runZonedGuarded(() async {
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
    }, (error, _) => raised = error);
    await tester.pumpAndSettle();
    expect(raised, isStateError);
    expect(confirm().onPressed, isNotNull, reason: 'the error clears busy');

    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500)); // It waits with a spinner.
    expect(find.byKey(const ValueKey('waiting')), findsOneWidget, reason: 'the second try went out');
  });
}
