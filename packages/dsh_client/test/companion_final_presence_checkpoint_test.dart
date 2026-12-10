import 'dart:io';

import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  for (final longerFirst in [false, true]) {
    test('a cold final presence checkpoint keeps the longest matching measurement (longer first: $longerFirst)', () {
      final directory = Directory.systemTemp.createTempSync('companion-final-presence-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final start = DateTime.utc(2026, 11, 20, 23, 59).millisecondsSinceEpoch;
      final database = sqlite3.open(path);
      final owner = CompanionMemoryStore(database, nowMilliseconds: () => start);
      final role = owner.ensureCompanionCharacter(sourceKey: 'local:clock')['id'] as String;
      database.execute('PRAGMA busy_timeout=0');
      final writer = sqlite3.open(path);
      writer.execute('BEGIN IMMEDIATE');
      try {
        void submit(int time, {int shift = 0, int offset = 0}) {
          expect(
            () => owner.recordCompanionPresence(
              characterId: role,
              segmentId: 'session-one',
              startedAtMs: start + shift,
              elapsedMs: time,
              offsetMinutes: offset,
              finalCheckpoint: true,
            ),
            throwsA(isA<SqliteException>().having((error) => error.resultCode, 'resultCode', SqlError.SQLITE_BUSY)),
          );
        }
        submit(longerFirst ? 90000 : 60000);
        submit(500000, shift: 1);
        submit(500000, offset: 60);
        submit(longerFirst ? 60000 : 90000);
        submit(60000);
        expect(database.select('SELECT * FROM memory_affinity_presence'), isEmpty);
        owner.close();
      } finally {
        writer.execute('ROLLBACK');
        writer.close();
      }

      for (var pass = 0; pass < 2; pass++) {
        final cold = sqlite3.open(path);
        final recovered = CompanionMemoryStore(cold, nowMilliseconds: () => start + 2 * Duration.millisecondsPerDay);
        try {
          recovered.settleCompanionAffinity(nowMs: start + 2 * Duration.millisecondsPerDay, offsetMinutes: 0);
          final segment = cold.select('SELECT * FROM memory_affinity_presence').single;
          expect([segment['started_at_ms'], segment['offset_minutes'], segment['elapsed_ms']], [start, 0, 90000]);
          expect(
            {
              for (final row in cold.select('SELECT * FROM memory_affinity_days WHERE companionship_ms>0'))
                row['local_day']: row['companionship_ms'],
            },
            {'2026-11-20': 60000, '2026-11-21': 30000},
          );
        } finally {
          recovered.close();
        }
      }
    });
  }
  test('a longer measurement arriving during replay survives acknowledgement of the earlier length', () {
    final directory = Directory.systemTemp.createTempSync('replaying-presence-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final start = DateTime.utc(2026, 11, 13, 12).millisecondsSinceEpoch;
    final main = sqlite3.open(path);
    final first = CompanionMemoryStore(main, nowMilliseconds: () => start);
    final role = first.ensureCompanionCharacter(sourceKey: 'local:lighthouse')['id'] as String;
    final concurrent = sqlite3.open(path);
    final second = CompanionMemoryStore(concurrent, nowMilliseconds: () => start);
    main.execute('PRAGMA busy_timeout=0');
    concurrent.execute('PRAGMA busy_timeout=0');
    final failures = <int>[];
    void measure(CompanionMemoryStore owner, int elapsed) {
      try {
        owner.recordCompanionPresence(
          characterId: role, segmentId: 'midday', startedAtMs: start,
          elapsedMs: elapsed, offsetMinutes: 480, finalCheckpoint: true,
        );
      } on SqliteException catch (error) {
        failures.add(error.resultCode);
      }
    }

    concurrent.execute('BEGIN IMMEDIATE');
    measure(first, 41000);
    concurrent.execute('ROLLBACK');
    var entered = false;
    main.trace = SqliteTraceCallback((event) {
      if (!entered && event is SqliteTraceStatement &&
          (event.sql ?? '').contains('UPDATE memory_affinity_presence SET elapsed_ms')) {
        entered = true;
        measure(second, 83000);
      }
      return 0;
    }, row: false, profile: false);
    first.settleCompanionAffinity(nowMs: start + 100000, offsetMinutes: 480);
    main.trace = null;
    first.close();
    second.close();
    expect(entered, isTrue);
    expect(failures, [SqlError.SQLITE_BUSY, SqlError.SQLITE_BUSY]);

    final cold = sqlite3.open(path);
    final recovered = CompanionMemoryStore(cold, nowMilliseconds: () => start + 150000);
    addTearDown(recovered.close);
    recovered.settleCompanionAffinity(nowMs: start + 150000, offsetMinutes: 480);
    expect(cold.select('SELECT elapsed_ms FROM memory_affinity_presence').single['elapsed_ms'], 83000);
    expect(cold.select('SELECT companionship_ms FROM memory_affinity_days').single['companionship_ms'], 83000);
  });
}
