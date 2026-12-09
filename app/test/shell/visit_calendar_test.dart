import 'package:dsh_app/companion/social/social_types.dart';
import 'package:dsh_app/state/app_pulse_state.dart';
import 'package:dsh_app/state/visit_days_state.dart';
import 'package:dsh_app/ui/common/sliding_number.dart';
import 'package:dsh_app/ui/shell/drawer_pulse.dart';
import 'package:dsh_app/ui/shell/visit_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

final _today = DateTime(2026, 12, 9, 10);

Widget _app(Widget home) => testApp(
  home,
  overrides: [
    visitClockProvider.overrideWithValue(() => _today),
    appPulseProvider.overrideWith((ref) => Stream.value(const OceanPulse(online: 128, today: 902))),
  ],
);

/// The streak, this month and in all, as the sheet shows them.
List<int> _counts(WidgetTester tester) =>
    tester.widgetList<SlidingNumber>(find.byType(SlidingNumber)).map((n) => n.value).toList();

void main() {
  testWidgets('the first look today lights its bubble, and the counts roll on with it', (tester) async {
    final semantics = tester.ensureSemantics();
    SharedPreferences.setMockInitialValues({
      'visits.days': ['20261207', '20261208'],
    });
    await tester.pumpWidget(_app(const Scaffold(body: SingleChildScrollView(child: VisitCalendar()))));
    await tester.runAsync(pumpEventQueue);
    await tester.pump();
    await tester.pump();
    // Yesterday's counts while the sheet rises.
    expect(_counts(tester), [2, 2, 2]);
    expect(find.text('连续 3 天，鲸鱼记住你了'), findsNothing);

    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(_counts(tester), [3, 3, 3]);
    expect(find.text('连续 3 天，鲸鱼记住你了'), findsOneWidget);
    expect(find.bySemanticsLabel('12月9日，来过'), findsOneWidget);
    expect(find.text('此刻 128 人在线，今天 902 人来过'), findsOneWidget);
    await tester.runAsync(() async {
      expect((await SharedPreferences.getInstance()).getInt('visits.lit'), 20261209);
    });
    semantics.dispose();
  });

  testWidgets('opened again the same day, it is already lit', (tester) async {
    SharedPreferences.setMockInitialValues({
      'visits.days': ['20261208', '20261209'],
      'visits.lit': 20261209,
    });
    await tester.pumpWidget(_app(const Scaffold(body: SingleChildScrollView(child: VisitCalendar()))));
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    expect(_counts(tester), [2, 2, 2]);
    // No line for a second day.
    expect(find.byType(DecoratedBox).evaluate().where((e) => (e.widget as DecoratedBox).decoration is BoxDecoration && ((e.widget as DecoratedBox).decoration as BoxDecoration).borderRadius == BorderRadius.circular(999)), isEmpty);
  });

  testWidgets('the months go back as far as the first day kept, and no further than this one', (tester) async {
    final semantics = tester.ensureSemantics();
    SharedPreferences.setMockInitialValues({
      'visits.days': ['20261130', '20261209'],
      'visits.lit': 20261209,
    });
    await tester.pumpWidget(_app(const Scaffold(body: SingleChildScrollView(child: VisitCalendar()))));
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    bool enabled(String tip) => tester.widget<IconButton>(find.ancestor(of: find.byTooltip(tip), matching: find.byType(IconButton)).first).onPressed != null;
    expect(find.text('2026年12月'), findsOneWidget);
    expect(enabled('上个月'), isTrue);
    expect(enabled('下个月'), isFalse);

    await tester.tap(find.byTooltip('上个月'));
    await tester.pumpAndSettle();
    expect(find.text('2026年11月'), findsOneWidget);
    expect(find.bySemanticsLabel('11月30日，来过'), findsOneWidget);
    expect(enabled('上个月'), isFalse);
    expect(enabled('下个月'), isTrue);
    semantics.dispose();
  });

  testWidgets('the drawer\'s top line opens it, with a dot while today is still to light', (tester) async {
    SharedPreferences.setMockInitialValues({
      'visits.days': ['20261208'],
    });
    await tester.pumpWidget(_app(const Scaffold(body: Center(child: DrawerPulse()))));
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);

    await tester.tap(find.byType(DrawerPulse));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('来过的日子'), findsOneWidget);
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 0);
  });
}
