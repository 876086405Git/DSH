import 'package:dsh_app/ui/onboarding/setup_progress.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

void main() {
  Widget figure(double value, {bool done = false, bool still = false}) => testApp(
    Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: Center(
          child: SetupFigure(value: value, done: done, check: const Icon(Icons.check)),
        ),
      ),
    ),
  );

  testWidgets('done: 100 first, then the check', (tester) async {
    await tester.pumpWidget(figure(0.9));
    await tester.pumpWidget(figure(0.996, done: true));
    expect(find.byIcon(Icons.check), findsNothing);

    await tester.pumpWidget(figure(1, done: true));
    expect(tester.widget<SetupPercent>(find.byType(SetupPercent)).value, 1);
    await tester.pump(SetupFigure.hold ~/ 2);
    expect(find.byIcon(Icons.check), findsNothing);

    await tester.pump(SetupFigure.hold);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.byType(SetupPercent), findsNothing);
  });

  testWidgets('already done when it comes up: the check at once', (tester) async {
    await tester.pumpWidget(figure(1, done: true));
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.byType(SetupPercent), findsNothing);
  });

  testWidgets('under reduced motion the check comes with the full ring', (tester) async {
    await tester.pumpWidget(figure(0.9, still: true));
    await tester.pumpWidget(figure(1, done: true, still: true));
    await tester.pump();
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.byType(SetupPercent), findsNothing);
  });
}
