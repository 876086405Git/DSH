part of 'companion_memory_store.dart';

const _settledDayColumns = [
  'offset_minutes',
  'companionship_ms',
  'chat_turns',
  'pet_count',
  'snack_count',
  'play_count',
  'confide_count',
  'answer_count',
  'followup_count',
];

bool _auxiliaryUnavailable(SqliteException error) =>
    const {SqlError.SQLITE_CANTOPEN, SqlError.SQLITE_READONLY, SqlError.SQLITE_FULL}.contains(error.resultCode);

extension _CompanionAffinitySettlement on CompanionMemoryStore {
  Database _openSettlementLease() => sqlite3.open('$_mainFile.presence-settle.sqlite');

  void _journalFinalPresence(Database journal, String role, String segment, int start, int elapsed, int offset) {
    final values = [_presenceArchiveId, role, segment, start, elapsed, offset];
    void saveCheckpoint() {
      journal.execute('''INSERT INTO checkpoints VALUES(?,?,?,?,?,?) ON CONFLICT(archive,character,segment)
        DO UPDATE SET elapsed=excluded.elapsed
        WHERE start=excluded.start AND offset=excluded.offset AND excluded.elapsed>elapsed''', values);
    }
    var saved = false;
    journal.execute('BEGIN IMMEDIATE');
    try {
      saveCheckpoint();
      saved = true;
      final epoch = _openScoringEpoch(journal, role);
      if (epoch != null) {
        journal.execute(
          '''INSERT INTO settling_finals
          SELECT ?,archive,character,segment,start,elapsed,offset FROM checkpoints
          WHERE archive=? AND character=? AND segment=? AND start=? AND elapsed>=? AND offset=?
          ON CONFLICT(epoch,character,segment) DO UPDATE SET elapsed=MAX(elapsed,excluded.elapsed)
          WHERE start=excluded.start AND offset=excluded.offset''',
          [epoch, ...values],
        );
      }
      journal.execute('COMMIT');
    } on SqliteException catch (error) {
      if (!saved || error.resultCode != SqlError.SQLITE_FULL) rethrow;
      // SQLite may have rolled the whole transaction back when the optional
      // score receipt ran out of space. Keep the physical measurement on its own.
      if (!journal.autocommit) journal.execute('ROLLBACK');
      saveCheckpoint();
    } finally {
      if (!journal.autocommit) journal.execute('ROLLBACK');
    }
  }

  String? _openScoringEpoch(Database journal, String role) {
    if (journal.select("SELECT 1 FROM sqlite_master WHERE name='settling'").isEmpty) return null;
    final active = journal.select('SELECT epoch,wal FROM settling WHERE archive=?', [_presenceArchiveId]);
    if (active.isEmpty) return null;
    final epoch = active.single['epoch'] as String;
    Database? lease;
    try {
      lease = _openSettlementLease();
      lease.execute('BEGIN IMMEDIATE');
      return null; // A leftover epoch alone cannot date a later receipt.
    } on SqliteException catch (error) {
      if (_auxiliaryUnavailable(error)) return null;
      if (error.resultCode != SqlError.SQLITE_BUSY && error.resultCode != SqlError.SQLITE_LOCKED) rethrow;
    } finally {
      lease?.close();
    }
    // A WAL reader can see the committed cutoff even while a different writer holds the primary file.
    if (active.single['wal'] == 1 &&
        _db.select("SELECT 1 FROM sqlite_master WHERE name='memory_affinity_settling'").isNotEmpty &&
        _db.select('SELECT 1 FROM memory_affinity_settling WHERE epoch=? AND character_id=?', [
          epoch,
          role,
        ]).isNotEmpty) {
      return null;
    }
    return epoch;
  }

  List<MemoryRow> _withAffinitySettlement(DateTime through, List<MemoryRow> Function(String?) settle) {
    _restoreFinalPresence();
    if (_mainFile.isEmpty) return settle(null);
    final day = through.toIso8601String().split('T').first;
    final due = _db
        .select(
          '''SELECT 1 FROM memory_affinity WHERE
      (settled_through_day IS NULL AND policy_started_day<=?1) OR settled_through_day<?1 LIMIT 1''',
          [day],
        )
        .isNotEmpty;
    final watching =
        _db.select("SELECT 1 FROM sqlite_master WHERE name='memory_affinity_settling'").isNotEmpty &&
        _db.select('SELECT 1 FROM memory_affinity_settling LIMIT 1').isNotEmpty;
    if (!due && !watching) return [];
    final wal = _db.select('PRAGMA main.journal_mode').single.values.single == 'wal';
    final holdPrimary = !wal && _db.select('PRAGMA main.locking_mode').single.values.single == 'normal';
    final epoch = _db.select('SELECT hex(randomblob(16)) AS epoch').single['epoch'] as String;
    Database? lease;
    try {
      final heldLease = lease = _openSettlementLease();
      _withPresenceJournal(create: true, (j) {
        j.execute(
          'CREATE TABLE IF NOT EXISTS settling (archive TEXT PRIMARY KEY,epoch TEXT NOT NULL,wal INTEGER NOT NULL)',
        );
        j.execute('''CREATE TABLE IF NOT EXISTS settling_finals (epoch TEXT,archive TEXT,character TEXT,segment TEXT,
          start INTEGER,elapsed INTEGER,offset INTEGER,PRIMARY KEY(epoch,character,segment))''');
        j.execute('BEGIN IMMEDIATE');
        try {
          heldLease.execute('BEGIN IMMEDIATE');
          j.execute('INSERT OR REPLACE INTO settling VALUES(?,?,?)', [_presenceArchiveId, epoch, wal ? 1 : 0]);
          j.execute('COMMIT');
        } finally {
          if (!j.autocommit) j.execute('ROLLBACK');
        }
      });
    } on SqliteException catch (error) {
      lease?.close();
      if (watching || !_auxiliaryUnavailable(error)) rethrow;
      // The primary can still settle already stored facts when an optional file cannot be created.
      return settle(null);
    }
    var published = true;
    void seal() {
      if (!published) return;
      _withPresenceJournal(
        (j) => j.execute('DELETE FROM settling WHERE archive=? AND epoch=?', [_presenceArchiveId, epoch]),
      );
      published = false;
    }

    try {
      if (watching) _finishAffinitySettlements(epoch);
      // Receipts written between the first drain and epoch publication have no scoring marker.
      _restoreFinalPresence();
      if (holdPrimary) {
        // In rollback mode an unrelated EXCLUSIVE transaction also makes the cutoff unreadable.
        // Keep this owner through the handoff so that a different writer cannot impersonate it.
        _db.execute('PRAGMA main.locking_mode=EXCLUSIVE');
      }
      final result = settle(epoch);
      seal();
      _restoreFinalPresence();
      _finishAffinitySettlements('');
      return [
        for (final row in result)
          {...companionAffinity(characterId: row['character_id'] as String)!, 'previous_tier': row['previous_tier']},
      ];
    } finally {
      try {
        seal();
      } finally {
        lease.close();
        if (holdPrimary) {
          _db.execute('PRAGMA main.locking_mode=NORMAL');
          _db.select('SELECT singleton FROM memory_archive');
        }
      }
    }
  }

  void _finishAffinitySettlements(String currentEpoch) {
    _withPresenceJournal((j) {
      final finals = j.select(
        '''SELECT * FROM settling_finals WHERE archive=?1 AND epoch!=?2
        ORDER BY character,(start + offset * 60000 + ?3) / ?3,start,segment''',
        [_presenceArchiveId, currentEpoch, Duration.millisecondsPerDay],
      );
      final byRole = <(String, String), List<MemoryRow>>{};
      for (final row in finals) {
        final role = row['character'] as String;
        (byRole[(row['epoch'] as String, role)] ??= []).add(row);
        if (companionCharacter(role) != null) {
          recordCompanionPresence(
            characterId: role,
            segmentId: row['segment'] as String,
            startedAtMs: row['start'] as int,
            elapsedMs: row['elapsed'] as int,
            offsetMinutes: row['offset'] as int,
          );
        }
      }
      if (_db.select("SELECT 1 FROM sqlite_master WHERE name='memory_affinity_settling'").isNotEmpty) {
        _transaction(() {
          // Removing the watch and applying its score in the same transaction also makes a cold retry idempotent.
          final watches = _db.select(
            'DELETE FROM memory_affinity_settling WHERE epoch!=? RETURNING epoch,character_id',
            [currentEpoch],
          );
          for (final watch in watches) {
            final epoch = watch['epoch'] as String, role = watch['character_id'] as String;
            final pending = byRole[(epoch, role)];
            if (pending != null) _replayAffinitySettlement(epoch, role, pending);
          }
          _db.execute('DELETE FROM memory_affinity_settlement_steps WHERE epoch!=?', [currentEpoch]);
        });
      }
      for (final row in finals) {
        j.execute('DELETE FROM settling_finals WHERE epoch=? AND character=? AND segment=? AND elapsed=?', [
          row['epoch'],
          row['character'],
          row['segment'],
          row['elapsed'],
        ]);
      }
    });
  }

  void _replayAffinitySettlement(String epoch, String role, List<MemoryRow> finals) {
    final steps = _db.select(
      'SELECT kind,data FROM memory_affinity_settlement_steps WHERE epoch=? AND character_id=? ORDER BY id',
      [epoch, role],
    );
    final lengths = <String, int>{};
    for (final row in finals) {
      final segment = row['segment'] as String;
      final current = _db.select(
        '''SELECT elapsed_ms FROM memory_affinity_presence
        WHERE character_id=? AND segment_id=? AND started_at_ms=? AND offset_minutes=?''',
        [role, segment, row['start'], row['offset']],
      );
      if (current.isNotEmpty) lengths[segment] = current.single['elapsed_ms'] as int;
    }
    final history = [
      for (final step in steps)
        (kind: step['kind'] as String, data: jsonDecode(step['data'] as String) as List<Object?>),
    ];
    // An older reader may already have restored a checkpoint before making later scores or a legacy import.
    for (final step in history.reversed.where((step) => step.kind == 'presence')) {
      final segment = step.data.first as String;
      if (lengths.containsKey(segment)) lengths[segment] = step.data[1] as int;
    }
    (int, int, int)? score;
    for (final step in history) {
      final data = step.data;
      switch (step.kind) {
        case 'presence':
          final segment = data.first as String;
          if (lengths.containsKey(segment)) lengths[segment] = data[2] as int;
        case 'seed':
          if (score != null) score = _affinityWithSeed(score, data[0] as int, data[1] as int);
        case 'day':
          score ??= (data[0] as int, data[1] as int, data[2] as int);
          final prior = data[5] as String?;
          final first = prior == null
              ? _memoryDayDate(data[3] as String)
              : _memoryDayDate(prior).add(const Duration(days: 1));
          final original = <String, Object?>{
            'score_milli': score.$1,
            'peak_milli': score.$2,
            'tier': score.$3,
            'policy_started_day': data[3],
            'first_met_ms': data[4],
          };
          final days = <String, MemoryRow>{};
          for (final raw in data[7] as List<Object?>) {
            final values = raw as List<Object?>;
            days[values.first as String] = {
              for (var i = 0; i < _settledDayColumns.length; i++) _settledDayColumns[i]: values[i + 1],
            };
          }
          for (final row in finals) {
            final previous = lengths[row['segment']];
            if (previous != null) _addMissingPresence(days, original, row, previous);
          }
          score = _scoreAffinityDays(original, days, first, _memoryDayDate(data[6] as String));
      }
    }
    if (score != null) {
      _db.execute(
        '''UPDATE memory_affinity SET score_milli=?1,peak_milli=?2,tier=?3,floor_milli=?4,row_rev=row_rev+1
        WHERE character_id=?5 AND (score_milli!=?1 OR peak_milli!=?2 OR tier!=?3)''',
        [score.$1, score.$2, score.$3, _affinityFloors[score.$3], role],
      );
    }
  }

  void _addMissingPresence(Map<String, MemoryRow> days, MemoryRow original, MemoryRow row, int previous) {
    final start = row['start'] as int, offset = row['offset'] as int;
    var cursor = start + previous;
    final end = start + (row['elapsed'] as int);
    while (cursor < end) {
      final key = _memoryLocalDay(cursor, offset);
      final boundary = _memoryDayDate(key).add(const Duration(days: 1)).millisecondsSinceEpoch - offset * 60000;
      final stop = math.min(end, boundary);
      final facts = days[key] ??= {for (final name in _settledDayColumns) name: 0, 'offset_minutes': offset};
      facts['companionship_ms'] = (facts['companionship_ms'] as int) + stop - cursor;
      final met = original['first_met_ms'] as int?;
      if (met == null || cursor < met) original['first_met_ms'] = cursor;
      cursor = stop;
    }
  }
}

final _affinitySettlementReceipts =
    '''
CREATE TABLE IF NOT EXISTS memory_affinity_settling (
  character_id TEXT PRIMARY KEY REFERENCES memory_characters(id) ON DELETE CASCADE, epoch TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS memory_affinity_settlement_steps (
  id INTEGER PRIMARY KEY, epoch TEXT, character_id TEXT, kind TEXT, data TEXT);
CREATE INDEX IF NOT EXISTS memory_affinity_settlement_role ON memory_affinity_settlement_steps(epoch, character_id,id);
CREATE TRIGGER IF NOT EXISTS memory_affinity_settlement_day AFTER UPDATE OF settled_through_day ON memory_affinity
WHEN OLD.settled_through_day IS NOT NEW.settled_through_day AND EXISTS
 (SELECT 1 FROM memory_affinity_settling WHERE character_id=NEW.character_id)
BEGIN INSERT INTO memory_affinity_settlement_steps(epoch,character_id,kind,data)
 SELECT epoch, NEW.character_id,'day',json_array(OLD.score_milli,OLD.peak_milli,OLD.tier,OLD.policy_started_day,
   OLD.first_met_ms,OLD.settled_through_day,NEW.settled_through_day,
   json((SELECT json_group_array(json_array(local_day,${_settledDayColumns.join(',')}))
     FROM memory_affinity_days WHERE character_id=NEW.character_id
       AND local_day>=date(COALESCE(OLD.settled_through_day,OLD.policy_started_day),'-14 days')
       AND local_day<=NEW.settled_through_day)))
 FROM memory_affinity_settling WHERE character_id=NEW.character_id; END;
CREATE TRIGGER IF NOT EXISTS memory_affinity_settlement_seed AFTER UPDATE OF score_milli ON memory_affinity
WHEN OLD.settled_through_day IS NEW.settled_through_day AND EXISTS
 (SELECT 1 FROM memory_affinity_settling WHERE character_id=NEW.character_id)
BEGIN INSERT INTO memory_affinity_settlement_steps(epoch,character_id,kind,data)
 SELECT epoch, NEW.character_id,'seed',(SELECT json_array(new_seed_milli-old_seed_milli,new_seed_milli)
  FROM memory_affinity_legacy_sources ORDER BY rowid DESC LIMIT 1)
 FROM memory_affinity_settling WHERE character_id=NEW.character_id; END;
CREATE TRIGGER IF NOT EXISTS memory_affinity_settlement_presence AFTER UPDATE OF elapsed_ms ON memory_affinity_presence
WHEN NEW.elapsed_ms!=OLD.elapsed_ms AND EXISTS(SELECT 1 FROM memory_affinity_settling WHERE character_id=NEW.character_id)
BEGIN INSERT INTO memory_affinity_settlement_steps(epoch,character_id,kind,data)
 SELECT epoch, NEW.character_id,'presence',json_array(NEW.segment_id,OLD.elapsed_ms,NEW.elapsed_ms)
 FROM memory_affinity_settling WHERE character_id=NEW.character_id; END;
''';
