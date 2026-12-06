import 'package:dsh_app/ui/features/schedule_editor/schedule_draft.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 1);
  for (final (zone, utcHour) in [('Europe/Berlin', 7), ('America/New_York', 13), ('UTC', 9)]) {
    test('one-shot preview and reopened time agree at the end of the date picker in $zone', () {
      final draft = ScheduleDraft.initial(
        timeZone: zone,
        now: now,
      ).copyWith(kind: RepeatKind.once, date: DateTime.utc(2031, 7, 1), hour: 9, minute: 0);
      final instant = DateTime.utc(2031, 7, 1, utcHour);
      expect(draft.toTiming()!.toChange(), {
        'kind': 'at',
        'at': {'date': '2031-07-01', 'time': '09:00:00', 'time_zone': zone},
      });
      expect(draft.validate(now), isNull);
      expect(draft.nextRuns(now), [instant]);

      final task = ScheduleTask.fromJson({
        'id': 'schedule-1',
        'sessionId': 'session-1',
        'kind': 'at',
        'status': 'active',
        'scheduledAt': instant.toIso8601String(),
      })!;
      final reopened = ScheduleDraft.fromTask(task, deviceZone: zone, now: now);
      expect((reopened.date, reopened.hour, reopened.minute), (draft.date, 9, 0));
    });
  }

  test('annual cron preview retains summer time across its search horizon', () {
    final draft = ScheduleDraft.initial(
      timeZone: 'Europe/Berlin',
      now: now,
    ).copyWith(kind: RepeatKind.cron, expression: '0 9 1 7 *');
    expect(draft.nextRuns(now, count: 8), [for (var year = 2027; year <= 2034; year++) DateTime.utc(year, 7, 1, 7)]);
  });
}
