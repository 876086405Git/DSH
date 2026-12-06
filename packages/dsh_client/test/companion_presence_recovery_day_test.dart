import 'dart:io';

import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  for (final sample in [
    (
      name: 'cross midnight',
      early: (at: DateTime.utc(2026, 12, 1, 23, 59, 20), offset: 0, elapsed: 60000),
      late: (at: DateTime.utc(2026, 12, 2, 8, 30), offset: 0, elapsed: 90000),
      days: [
        ['2026-12-01', 40000, 0],
        ['2026-12-02', 110000, 0],
      ],
    ),
    (
      name: 'earlier local day has later UTC start',
      early: (at: DateTime.utc(2026, 12, 2, 11, 59, 20), offset: -720, elapsed: 60000),
      late: (at: DateTime.utc(2026, 12, 1, 18, 30), offset: 840, elapsed: 90000),
      days: [
        ['2026-12-01', 40000, -720],
        ['2026-12-02', 110000, -720],
      ],
    ),
    (
      name: 'same day keeps the earlier physical offset',
      early: (at: DateTime.utc(2026, 12, 31, 22), offset: 840, elapsed: 90000),
      late: (at: DateTime.utc(2027, 1, 1, 13), offset: -660, elapsed: 120000),
      days: [
        ['2027-01-01', 210000, 840],
      ],
    ),
    (
      name: 'a local date before the Unix epoch',
      early: (at: DateTime.utc(1970, 1, 1, 0, 30), offset: -60, elapsed: 17000),
      late: (at: DateTime.utc(1970, 1, 1, 0, 10), offset: 60, elapsed: 21000),
      days: [
        ['1969-12-31', 17000, -60],
        ['1970-01-01', 21000, 60],
      ],
    ),
  ]) {
    for (final olderKeyFirst in [false, true]) {
      test('a cold presence replay handles ${sample.name} (older key first: $olderKeyFirst)', () {
        final directory = Directory.systemTemp.createTempSync('presence-recovery-day-');
        addTearDown(() => directory.deleteSync(recursive: true));
        final now = sample.early.at.add(const Duration(days: 3)).millisecondsSinceEpoch;
        final early = (
          segment: olderKeyFirst ? 'a' : 'z',
          start: sample.early.at.millisecondsSinceEpoch,
          offset: sample.early.offset,
          elapsed: sample.early.elapsed,
        );
        final late = (
          segment: olderKeyFirst ? 'z' : 'a',
          start: sample.late.at.millisecondsSinceEpoch,
          offset: sample.late.offset,
          elapsed: sample.late.elapsed,
        );

        Map<String, Object?> observe({required bool locked}) {
          final path = '${directory.path}/${locked ? 'locked' : 'direct'}.sqlite';
          final owner = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => now);
          final role = owner.ensureCompanionCharacter(sourceKey: 'local:day-order')['id'] as String;
          expect(owner.companionAffinity(characterId: role), isNull);
          final blocker = sqlite3.open(path);
          if (locked) blocker.execute('BEGIN IMMEDIATE');
          for (final segment in locked ? [late, early] : [early, late]) {
            void checkpoint() => owner.recordCompanionPresence(
              characterId: role,
              segmentId: segment.segment,
              startedAtMs: segment.start,
              elapsedMs: segment.elapsed,
              offsetMinutes: segment.offset,
              finalCheckpoint: true,
            );
            if (locked) {
              expect(
                checkpoint,
                throwsA(isA<SqliteException>().having((e) => e.resultCode, 'busy', SqlError.SQLITE_BUSY)),
              );
            } else {
              checkpoint();
            }
          }
          owner.close();
          if (locked) blocker.execute('ROLLBACK');
          blocker.close();

          Map<String, Object?> cold() {
            final db = sqlite3.open(path);
            final reader = CompanionMemoryStore(db, nowMilliseconds: () => now);
            try {
              reader.settleCompanionAffinity(nowMs: now, offsetMinutes: 480);
              final affinity = reader.companionAffinity(characterId: role)!;
              return {
                for (final name in [
                  'policy_started_day',
                  'first_active_day',
                  'first_met_ms',
                  'settled_through_day',
                  'score_milli',
                  'peak_milli',
                ])
                  name: affinity[name],
                'days': [
                  for (final row in db.select(
                    'SELECT local_day,companionship_ms,offset_minutes FROM memory_affinity_days '
                    'WHERE character_id=? ORDER BY local_day',
                    [role],
                  ))
                    row.values.toList(),
                ],
              };
            } finally {
              reader.close();
            }
          }

          final result = cold();
          expect(cold(), result);
          return result;
        }

        final direct = observe(locked: false);
        expect(direct['policy_started_day'], sample.days.first.first);
        expect(direct['days'], sample.days);
        expect(observe(locked: true), direct);
      });
    }
  }
}
