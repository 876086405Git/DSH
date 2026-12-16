import 'package:dsh_app/ui/common/edge_fade.dart';
import 'package:dsh_app/ui/common/sliding_number.dart';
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

/// Whether each place is fading its edges.
Iterable<bool> fades(WidgetTester tester) => tester
    .widgetList<RollFade>(find.descendant(of: find.byType(SlidingNumber), matching: find.byType(RollFade)))
    .map((fade) => fade.active);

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
    // A rolling place fades its digits out past its edges rather than cutting them there.
    expect(fades(tester), contains(true));

    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('103'), findsOneWidget);
    expect(_shown(tester), '103');
    // At rest: no fade, no blur, no layers to pay for.
    expect(fades(tester), everyElement(isFalse));
    expect(
      tester
          .widgetList<ImageFiltered>(
            find.descendant(of: find.byType(SlidingNumber), matching: find.byType(ImageFiltered)),
          )
          .map((f) => f.enabled),
      everyElement(isFalse),
    );
    expect(
      tester.renderObjectList<RenderRollFade>(find.byType(RollFade)).map((r) => r.alwaysNeedsCompositing),
      everyElement(isFalse),
    );
    semantics.dispose();
  });

  testWidgets('a rolling place keeps its size: the fade is drawn past it, not laid out', (tester) async {
    await tester.pumpWidget(number(4));
    final rest = tester.getSize(find.byType(SlidingNumber));
    await tester.pumpWidget(number(7));
    await tester.pump(const Duration(milliseconds: 30));
    expect(tester.getSize(find.byType(SlidingNumber)), rest);
    await tester.pumpAndSettle();
  });

  testWidgets('under reduced motion the digits change in place', (tester) async {
    await tester.pumpWidget(number(5, still: true));
    await tester.pumpWidget(number(6, still: true));
    await tester.pump();
    expect(_shown(tester), '6');
  });
}
