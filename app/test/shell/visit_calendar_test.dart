import 'package:dsh_app/state/github_stars_state.dart';
import 'package:dsh_app/state/talk_backfill.dart';
import 'package:dsh_app/state/visit_days_state.dart';
import 'package:dsh_app/ui/common/sliding_number.dart';
import 'package:dsh_app/ui/shell/brand_mark.dart';
import 'package:dsh_app/ui/shell/drawer_top_line.dart';
import 'package:dsh_app/ui/shell/talk_heatmap.dart';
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
    githubStarsProvider.overrideWith(_Stars.new),
    talkBackfillProvider.overrideWith(_NoBackfill.new),
  ],
);

/// Nothing to read back: no host or app folder here.
class _NoBackfill extends TalkBackfill {
  _NoBackfill(super.ref);

  @override
  Future<void> run() async {}
}

class _Stars extends GithubStars {
  @override
  int? build() => 41355;

  @override
  Future<void> refresh() async {}
}

/// The streak, this month and in all, as the sheet shows them (not the
/// year's turns under the month).
List<int> _counts(WidgetTester tester) => [
  for (final number in find.byType(SlidingNumber).evaluate())
    if (number.findAncestorWidgetOfExactType<TalkHeatmap>() == null) (number.widget as SlidingNumber).value,
];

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
    expect(find.text('41,355 人在 GitHub 点了 Star'), findsOneWidget);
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

  group('the drawer\'s top line', () {
    int topDays(WidgetTester tester) => tester
        .widget<SlidingNumber>(find.descendant(of: find.byType(DrawerTopLine), matching: find.byType(SlidingNumber)))
        .value;

    testWidgets('is the wordmark before the first bubble is lit', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(_app(const Center(child: DrawerTopLine())));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(find.text('DSH'), findsOneWidget);
      expect(find.byType(SlidingNumber), findsNothing);
    });

    testWidgets('then the whale and how many days you have come by', (tester) async {
      final semantics = tester.ensureSemantics();
      SharedPreferences.setMockInitialValues({
        'visits.days': ['20261201', '20261208', '20261209'],
        'visits.lit': 20261209,
      });
      await tester.pumpWidget(_app(const Center(child: DrawerTopLine())));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(find.text('DSH'), findsNothing);
      expect(find.byType(BrandMark), findsOneWidget);
      expect(find.text('来过'), findsOneWidget);
      expect(topDays(tester), 3);
      expect(find.bySemanticsLabel('来过 3 天\n来过的日子'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('opens the calendar, with a dot while today is still to light, and counts today once it is', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'visits.days': ['20261208'],
      });
      await tester.pumpWidget(_app(const Scaffold(body: Center(child: DrawerTopLine()))));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
      expect(topDays(tester), 1);

      await tester.tap(find.byType(DrawerTopLine));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('来过的日子'), findsOneWidget);
      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 0);
      expect(topDays(tester), 2);
    });
  });
}
