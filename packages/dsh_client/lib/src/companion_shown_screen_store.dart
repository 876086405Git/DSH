part of 'companion_memory_store.dart';

/// Everything captured by the phone when the display acknowledged this line.
typedef CompanionShownScreenLine = ({
  ({String id, int cutoff}) history, String id, String sessionId, String? characterId, String? hostKey,
  String words, int saidAtUtc, int offsetMinutes, String? saw, String? appLabel,
});

extension CompanionShownScreenStore on CompanionMemoryStore {
  void _initializeShownScreenPermission() {
    _db.execute('''CREATE TABLE IF NOT EXISTS memory_shown_screen_permission (
      singleton INTEGER PRIMARY KEY CHECK(singleton=1), generation INTEGER NOT NULL,
      ordinary_cursor INTEGER
    );
    INSERT OR IGNORE INTO memory_shown_screen_permission(singleton,generation,ordinary_cursor) VALUES(1,0,NULL);
    CREATE TRIGGER IF NOT EXISTS memory_shown_screen_cursor
    AFTER UPDATE OF cursor_seq ON memory_archive
    WHEN NEW.cursor_seq=OLD.cursor_seq OR NEW.cursor_seq IS NOT
      (SELECT ordinary_cursor FROM memory_shown_screen_permission WHERE singleton=1)
    BEGIN
      UPDATE memory_shown_screen_permission SET generation=generation+1,ordinary_cursor=NULL WHERE singleton=1;
    END''');
  }

  int _readShownScreenGrant() => _db.select(
    'SELECT generation FROM memory_shown_screen_permission WHERE singleton=1',
  ).single['generation'] as int;

  /// Capture at display and retain through every retry. Each opt-out retires
  /// older grants, including while the separate receipt file is locked.
  int get shownScreenMemoryGrant {
    if (!screenMemoryEnabled) {
      return -1;
    }
    try {
      _lastShownScreenGrant = _readShownScreenGrant();
    } on SqliteException catch (error) {
      if (error.resultCode != SqlError.SQLITE_BUSY && error.resultCode != SqlError.SQLITE_LOCKED) {
        rethrow;
      }
      // A stale grant can only exclude a line. The write checks it again.
    }
    return _lastShownScreenGrant;
  }

  MemoryRow saveShownScreenOriginal(CompanionShownScreenLine line, {int? displayGrant}) => submitMessage(
    id: line.id, sessionId: line.sessionId, characterId: line.characterId, sourceHostKey: line.hostKey,
    expectedScreenHistory: line.history, shownScreenGrant: displayGrant ?? shownScreenMemoryGrant,
    role: 'assistant', text: line.words, saidAtUtc: line.saidAtUtc,
    offsetMinutes: line.offsetMinutes, screenSaw: line.saw, screenAppLabel: line.appLabel,
  );

  bool deferShownScreenOriginal(CompanionShownScreenLine line, {int? displayGrant}) => _withScreenUsageJournal(create: true, (journal) {
    journal.execute('BEGIN IMMEDIATE');
    _prepareOriginalReceiptOrder(journal);
    final fields = [line.history.id, line.id, line.history.cutoff, line.sessionId, line.characterId,
      line.hostKey, line.words, line.saidAtUtc, line.offsetMinutes, line.saw, line.appLabel];
    final grant = displayGrant ?? shownScreenMemoryGrant;
    // Existing readers leave an unfamiliar digest for the next version.
    final checksum = 'v2:$grant:${_screenUsageChecksum([...fields, grant])}';
    journal.execute('INSERT OR IGNORE INTO shown_screen_lines VALUES(?,?,?,?,?,?,?,?,?,?,?,?)',
      [...fields, checksum]);
    journal.execute('COMMIT');
  });

  bool discardShownScreenReceipt({required String archiveId, required String sourceId}) =>
      _withScreenUsageJournal(create: false, ifMissing: true, onFailure: (error) {
        if (error.resultCode != SqlError.SQLITE_BUSY &&
            error.resultCode != SqlError.SQLITE_LOCKED &&
            error.resultCode != SqlError.SQLITE_FULL) {
          throw error;
        }
      }, (journal) {
        // The original is already in the archive. Retry only the redundant copy
        // on another flush when a different connection owns the journal.
        journal.execute('PRAGMA busy_timeout=0');
        if (journal.select("SELECT 1 FROM sqlite_master WHERE type='table' AND name='shown_screen_lines'").isEmpty) return;
        journal.execute('PRAGMA secure_delete=ON');
        journal.execute('DELETE FROM shown_screen_lines WHERE archive_id=? AND source_id=?', [archiveId, sourceId]);
      });

  void _replayShownScreenLine(Database journal, MemoryRow current, Row row, bool deferLockedCleanup) {
    final archiveId = current['id']! as String;
    final fields = [row['archive_id'], row['source_id'], row['cutoff'], row['session_id'], row['character_id'],
      row['host_key'], row['words'], row['said_at'], row['offset_minutes'], row['saw'], row['app_label']];
    final checksum = row['checksum'];
    if (fields case [String _, final String id, final int cutoff, final String session, final String? role,
        final String? host, final String words, final int at, final int offset, final String? saw,
        final String? label] when id.startsWith('screen:') && checksum is String) {
      final parts = checksum.split(':');
      final grant = parts.length == 3 && parts.first == 'v2' ? int.tryParse(parts[1]) : null;
      if (grant == null) {
        // A legacy receipt proves what was shown, not whether the person
        // allowed long-term memory at display or kept that permission.
        if (checksum != _screenUsageChecksum(fields)) {
          return;
        }
      } else if (checksum != 'v2:$grant:${_screenUsageChecksum([...fields, grant])}') {
        return;
      }
      try {
        saveShownScreenOriginal((history: (id: archiveId, cutoff: cutoff), id: id, sessionId: session,
          characterId: role, hostKey: host, words: words, saidAtUtc: at, offsetMinutes: offset, saw: saw, appLabel: label),
            displayGrant: grant ?? -1);
      } on DshRemoteException catch (error) {
        // A control, correction, or tombstone committed since display wins.
        if (error.code != 'companion/conflict' && error.code != 'companion/deleted-source' &&
            error.code != 'companion/invalid-request') {
          rethrow;
        }
      }
      _deleteReplayedReceipt(journal, deferLockedCleanup,
          (table: 'shown_screen_lines', id: id, hostRequest: null, checksum: row['checksum']! as String));
    }
  }
}
