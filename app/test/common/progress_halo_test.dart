import 'package:dsh_app/ui/common/progress_halo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

void main() {
  Widget halo(double? value, {bool still = false}) => testApp(
    Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: Center(
          child: ProgressHalo(value: value, builder: (context, shown, _) => Text(shown.toStringAsFixed(4))),
        ),
      ),
    ),
  );

  double shown(WidgetTester tester) => double.parse(
    tester.widget<Text>(find.descendant(of: find.byType(ProgressHalo), matching: find.byType(Text))).data!,
  );

  /// What the ring draws over [frames] frames of 16 ms.
  Future<List<double>> watch(WidgetTester tester, int frames) async {
    final seen = <double>[];
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      seen.add(shown(tester));
    }
    return seen;
  }

  testWidgets('starts where it is, then climbs to a new value over many frames without passing it', (tester) async {
    await tester.pumpWidget(halo(0.2));
    expect(shown(tester), 0.2);

    await tester.pumpWidget(halo(0.4));
    final seen = await watch(tester, 150);
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i], greaterThanOrEqualTo(seen[i - 1]));
    }
    expect(seen.every((v) => v <= 0.4), isTrue);
    // On its way for a good part of a second, not in one jump.
    expect(seen.where((v) => v > 0.2 && v < 0.4).length, greaterThan(20));
    expect(seen.last, 0.4);
  });

  testWidgets('a value that comes in steps keeps the ring moving between them', (tester) async {
    await tester.pumpWidget(halo(0.10));
    var value = 0.10;
    final seen = <double>[];
    // A step of 4 % every 640 ms, as an unpack reports by block.
    for (var step = 0; step < 8; step++) {
      value += 0.04;
      await tester.pumpWidget(halo(value));
      seen.addAll(await watch(tester, 40));
    }
    // Once it has the pace, hardly a frame stands still.
    final settled = seen.sublist(120);
    var still = 0;
    for (var i = 1; i < settled.length; i++) {
      if (settled[i] == settled[i - 1]) still++;
    }
    expect(still, lessThan(settled.length ~/ 10));
    expect(seen.every((v) => v <= value), isTrue);
  });

  testWidgets('goes back quickly when the value drops', (tester) async {
    await tester.pumpWidget(halo(0.6));
    await tester.pumpWidget(halo(0));
    await watch(tester, 40);
    expect(shown(tester), 0);
  });

  testWidgets('fills quickly at the end, then the light goes out and stops', (tester) async {
    await tester.pumpWidget(halo(0.5));
    await tester.pumpWidget(halo(1));
    await watch(tester, 50);
    expect(shown(tester), 1);
    // Past the ring of light: only the breathing is left.
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('under reduced motion it draws the value at once', (tester) async {
    await tester.pumpWidget(halo(0.2, still: true));
    await tester.pumpWidget(halo(0.7, still: true));
    expect(shown(tester), 0.7);
  });
}
