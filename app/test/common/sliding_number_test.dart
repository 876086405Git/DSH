import 'package:dsh_app/companion/social/social_types.dart';
import 'package:dsh_app/state/app_pulse_state.dart';
import 'package:dsh_app/ui/common/sliding_number.dart';
import 'package:dsh_app/ui/shell/brand_mark.dart';
import 'package:dsh_app/ui/shell/drawer_pulse.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

/// The digits at rest, left to right: one glyph sits on the line in each place
/// (the place's width comes from a hidden 0 beside it).
String _shown(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.descendant(of: find.byType(SlidingNumber), matching: find.byType(FractionalTranslation)),
        matching: find.byType(Text),
      ),
    )
    .map((text) => text.data)
    .join();

void main() {
  Widget number(int value, {bool still = false}) => testApp(
    Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: Center(child: SlidingNumber(value, style: const TextStyle(fontSize: 20))),
      ),
    ),
  );

  testWidgets('rolls each place to the new number and reads as one number', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(number(98));
    expect(find.bySemanticsLabel('98'), findsOneWidget);

    await tester.pumpWidget(number(103));
    await tester.pump(const Duration(milliseconds: 40));
    // On the way: some place is between two digits.
    final rolling = tester.widgetList<FractionalTranslation>(
      find.descendant(of: find.byType(SlidingNumber), matching: find.byType(FractionalTranslation)),
    );
    expect(rolling.any((t) => t.translation.dy != 0 && t.translation.dy.abs() != 1), isTrue);

    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('103'), findsOneWidget);
    expect(_shown(tester), '103');
    semantics.dispose();
  });

  testWidgets('under reduced motion the digits change in place', (tester) async {
    await tester.pumpWidget(number(5, still: true));
    await tester.pumpWidget(number(6, still: true));
    await tester.pump();
    expect(_shown(tester), '6');
  });

  group('the drawer\'s top line', () {
    testWidgets('is the wordmark until a count arrives', (tester) async {
      await tester.pumpWidget(
        testApp(
          const Center(child: DrawerPulse()),
          overrides: [appPulseProvider.overrideWith((ref) => const Stream<OceanPulse>.empty())],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('DSH'), findsOneWidget);
      expect(find.byType(SlidingNumber), findsNothing);
    });

    testWidgets('then the whale and how many are online', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        testApp(
          const Center(child: DrawerPulse()),
          overrides: [
            appPulseProvider.overrideWith((ref) => Stream.value(const OceanPulse(online: 128, today: 902))),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('DSH'), findsNothing);
      expect(find.byType(BrandMark), findsOneWidget);
      expect(find.text('人在线'), findsOneWidget);
      expect(find.bySemanticsLabel('此刻 128 人在线，今天 902 人来过\n来过的日子'), findsOneWidget);
      semantics.dispose();
    });
  });
}
