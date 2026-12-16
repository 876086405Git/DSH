import 'dart:convert';

import 'package:dsh_app/state/github_stars_state.dart';
import 'package:dsh_app/state/talk_backfill.dart';
import 'package:dsh_app/state/talk_days_state.dart';
import 'package:dsh_app/state/visit_days_state.dart';
import 'package:dsh_app/ui/common/edge_fade.dart';
import 'package:dsh_app/ui/common/sliding_number.dart';
import 'package:dsh_app/ui/shell/talk_heatmap.dart';
import 'package:dsh_app/ui/shell/visit_calendar.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

/// A Friday.
final _today = DateTime(2026, 12, 11, 10);

class _Stars extends GithubStars {
  @override
  int? build() => null;

  @override
  Future<void> refresh() async {}
}

class _NoBackfill extends TalkBackfill {
  _NoBackfill(super.ref);

  @override
  Future<void> run() async {}
}

/// A phone, tall enough for the whole sheet.
void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget _sheet() => testApp(
  const Scaffold(body: SingleChildScrollView(child: VisitCalendar())),
  overrides: [
    visitClockProvider.overrideWithValue(() => _today),
    githubStarsProvider.overrideWith(_Stars.new),
    talkBackfillProvider.overrideWith(_NoBackfill.new),
  ],
);

/// The count above the squares: the year's, or the picked day's.
int _shown(WidgetTester tester) => tester
    .widget<SlidingNumber>(find.descendant(of: find.byType(TalkHeatmap), matching: find.byType(SlidingNumber)))
    .value;

/// The saved record: turns by day (and nothing read back yet).
String _days(Map<String, int> days) => jsonEncode({'days': days, 'filled': <String>[]});

Map<String, Object?> _prompt(int seq, DateTime time, {String kind = 'user'}) => {
  'type': 'user/message',
  'seq': seq,
  'time': time.millisecondsSinceEpoch,
  'data': {
    'id': 'm$seq',
    'role': 'user',
    'content': <Object?>[],
    'source': {'kind': kind},
  },
};

void main() {
  group('the year', () {
    test('is a column a week, the week\'s first day on top, today at the foot of the last', () {
      final monday = HeatYear(_today, firstDayOfWeek: 1);
      expect(monday.weeks, 53);
      expect(monday.today, 52 * 7 + 4);
      expect(monday.start, DateTime(2025, 12, 8));
      expect(monday.dayAt(monday.today), DateTime(2026, 12, 11));

      final sunday = HeatYear(_today, firstDayOfWeek: 0);
      expect(sunday.today, 52 * 7 + 5);
      expect(sunday.start, DateTime(2025, 12, 7));
    });

    test('shades against the busier days, so one long day doesn\'t wash out the rest', () {
      expect(heatCap(const []), 4);
      expect(heatCap(const [1, 2, 3]), 4);
      expect(heatCap([for (var n = 1; n <= 100; n++) n]), 90);
      expect([for (final n in [0, 1, 2, 4, 9]) heatShade(n, 4)], [0, 1, 2, 4, 4]);
      expect([for (final n in [1, 10, 11, 30, 400]) heatShade(n, 40)], [1, 1, 2, 3, 4]);
    });
  });

  group('reading a chat back', () {
    final from = DateTime(2025, 12, 8);
    final to = DateTime(2026, 12, 1);

    test('counts only the person\'s own prompts, by day, before counting began', () {
      final turns = <int, int>{};
      final page = [
        _prompt(9, DateTime(2026, 12, 2)), // Counted as it was sent.
        _prompt(8, DateTime(2026, 11, 20, 23)),
        _prompt(7, DateTime(2026, 11, 20, 9), kind: 'runtime-context'),
        _prompt(6, DateTime(2026, 11, 20, 8)),
        _prompt(5, DateTime(2026, 11, 3)),
      ].map(SessionLogEvent.fromJson);
      expect(countOwnPrompts(page, from, to, turns), isTrue);
      expect(turns, {20261120: 2, 20261103: 1});
    });

    test('stops where a fork\'s copied history begins, or the year does', () {
      final forked = <int, int>{};
      expect(
        countOwnPrompts(
          [
            _prompt(4, DateTime(2026, 11, 20)),
            {'type': 'session/end-seed', 'seq': 3, 'time': DateTime(2026, 11, 19).millisecondsSinceEpoch, 'data': {}},
            _prompt(2, DateTime(2026, 11, 1)),
          ].map(SessionLogEvent.fromJson),
          from,
          to,
          forked,
        ),
        isFalse,
      );
      expect(forked, {20261120: 1});

      final old = <int, int>{};
      expect(
        countOwnPrompts([_prompt(2, DateTime(2026, 1, 5)), _prompt(1, DateTime(2025, 11, 30))].map(SessionLogEvent.fromJson), from, to, old),
        isFalse,
      );
      expect(old, {20260105: 1});
    });
  });

  group('the turns kept', () {
    ProviderContainer container() {
      final container = ProviderContainer(overrides: [visitClockProvider.overrideWithValue(() => _today)]);
      addTearDown(container.dispose);
      return container;
    }

    test('count today, including turns sent before they were loaded', () async {
      SharedPreferences.setMockInitialValues({
        'talk.days': _days({'20261210': 3}),
      });
      final c = container();
      c.read(talkDaysProvider.notifier).count();
      await c.read(talkDaysProvider.notifier).ready;
      c.read(talkDaysProvider.notifier).count();
      expect(c.read(talkDaysProvider).days, {20261210: 3, 20261211: 2});
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString('talk.days')!), {
        'days': {'20261210': 3, '20261211': 2},
        'filled': <String>[],
      });
      expect(prefs.getInt('talk.since'), isNotNull);
    });

    test('show turns read back as they come, keep them once a source is done, and drop what didn\'t finish', () async {
      SharedPreferences.setMockInitialValues({
        'talk.days': _days({'20261210': 3}),
      });
      final c = container();
      final talk = c.read(talkDaysProvider.notifier);
      await talk.ready;
      talk.filling = true;
      talk.fill('tavern', {20261001: 4}, done: true);
      expect(c.read(talkDaysProvider).days, {20261210: 3, 20261001: 4});
      talk.fill('host:local:local', {20261210: 2});
      expect(c.read(talkDaysProvider).days, {20261210: 5, 20261001: 4});
      talk.filling = false;
      expect(c.read(talkDaysProvider).days, {20261210: 3, 20261001: 4});
      expect(talk.filled('tavern'), isTrue);
      expect(talk.filled('host:local:local'), isFalse);
      // A source is read back once.
      talk.fill('tavern', {20261001: 4}, done: true);
      expect(c.read(talkDaysProvider).days[20261001], 4);
      // The turns and their source's being done, saved together.
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString('talk.days')!), {
        'days': {'20261210': 3, '20261001': 4},
        'filled': ['tavern'],
      });
    });
  });

  group('the heatmap', () {
    testWidgets('shows the year\'s turns, and a day\'s when its square is tapped', (tester) async {
      SharedPreferences.setMockInitialValues({
        'talk.days': _days({'20261211': 6, '20261210': 12, '20250101': 99}),
        'talk.seen': '20261211:6',
      });
      _phone(tester);
      await tester.pumpWidget(_sheet());
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      // Older than the year: not in it.
      expect(_shown(tester), 18);
      expect(find.text('最多的一天聊了 12 轮'), findsOneWidget);

      final grid = tester.getRect(
        find.descendant(of: find.byType(TalkHeatmap), matching: find.byType(CustomPaint)).last,
      );
      final pitch = (grid.width - 8 + 3) / 53;
      Offset square(int col, int row) => grid.topLeft + Offset(4 + col * pitch + pitch / 2 - 1.5, 4 + row * pitch + pitch / 2 - 1.5);

      await tester.tapAt(square(52, 3)); // Thursday, yesterday.
      await tester.pumpAndSettle();
      expect(_shown(tester), 12);
      expect(find.textContaining('12月10日'), findsOneWidget);

      await tester.tapAt(square(52, 3)); // Again: back to the year.
      await tester.pumpAndSettle();
      expect(_shown(tester), 18);
      expect(find.text('过去一年的对话'), findsOneWidget);
    });

    testWidgets('holds the count until today\'s square deepens, then rolls on and remembers', (tester) async {
      SharedPreferences.setMockInitialValues({
        'talk.days': _days({'20261211': 9, '20261210': 4}),
        'talk.seen': '20261211:2',
      });
      _phone(tester);
      await tester.pumpWidget(_sheet());
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      await tester.pump();
      expect(_shown(tester), 6);

      await tester.pumpAndSettle();
      expect(_shown(tester), 13);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('talk.seen'), '20261211:9');
    });

    testWidgets('invites a first turn when there are none', (tester) async {
      SharedPreferences.setMockInitialValues({});
      _phone(tester);
      await tester.pumpWidget(_sheet());
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(_shown(tester), 0);
      expect(find.text('聊一轮，今天这格就会亮起来'), findsOneWidget);
    });

    testWidgets('isolates heatmap painter in RepaintBoundary and fades reversed scroll via EdgeFadeMask', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'talk.days': _days({'20261211': 4}),
        'talk.seen': '20261211:4',
      });
      _phone(tester);
      await tester.pumpWidget(_sheet());
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      final heatPaint = find.descendant(of: find.byType(TalkHeatmap), matching: find.byType(CustomPaint)).last;
      final boundary = find.ancestor(of: heatPaint, matching: find.byType(RepaintBoundary));
      expect(boundary, findsWidgets);

      final maskFinder = find.descendant(of: find.byType(TalkHeatmap), matching: find.byType(EdgeFadeMask));
      expect(maskFinder, findsOneWidget);
      final mask = tester.renderObject<RenderHorizontalEdgeFade>(maskFinder);
      // Opens at today (right edge): left edge fades past weeks, right edge is flush (0).
      expect(mask.start, greaterThan(0));
      expect(mask.end, 0);

      // Drag right to scroll into older weeks (revealing right edge fade too).
      await tester.drag(find.descendant(of: find.byType(TalkHeatmap), matching: find.byType(SingleChildScrollView)), const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(mask.end, greaterThan(0));
    });
  });
}
