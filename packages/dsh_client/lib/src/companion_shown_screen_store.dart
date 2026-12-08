part of 'companion_memory_store.dart';

final _screenTextContent = RegExp(r'[^\s\p{Cc}\p{Default_Ignorable_Code_Point}]', unicode: true);

/// Joiners and variation selectors remain part of a word or emoji. A whole
/// line made only of spacing and invisible controls has no screen speech.
bool companionScreenHasText(String text) => _screenTextContent.hasMatch(text);

/// A complete action or expression in the stored or displayed reply.
final companionReplyMark = RegExp(r'[\[【]\s*(表情|动作|emotion|action)\s*[:：]\s*([^\]】\n]{1,40}?)\s*[\]】]', caseSensitive: false);
final _markAndSpace = RegExp('${companionReplyMark.pattern}[ \\t]*', caseSensitive: false);

/// Removes complete marks and their following horizontal space. A streaming
/// caller can still hold back the incomplete mark at the end.
String companionStripReplyMarks(String text) => text.replaceAll(_markAndSpace, '');

// Unicode mode matches an isolated UTF-16 surrogate and preserves a valid pair.
final _unpairedSurrogate = RegExp(r'[\uD800-\uDFFF]', unicode: true);

// Repeat checks, presentation, storage and her history use the same screen
// line: marks and NUL go, again until nothing changes, so a mark that only
// forms once an inner one is gone goes too, and a second pass changes nothing.
String companionScreenLineWords(String text) => _screenLineWords(text);

String _screenLineWords(String text, [List<int>? originalUnits]) {
  var words = text.replaceAll(_unpairedSurrogate, '\uFFFD');
  for (;;) {
    final stripped = companionStripReplyMarks(words);
    final trimmed = stripped.trim();
    final next = trimmed.replaceAll('\u0000', '');
    if (next == words) return companionScreenHasText(next) ? next : '';
    if (originalUnits != null) {
      _omitScreenUnits(words, _markAndSpace, originalUnits);
      final left = stripped.length - stripped.trimLeft().length;
      originalUnits.removeRange(left + trimmed.length, originalUnits.length);
      originalUnits.removeRange(0, left);
      _omitScreenUnits(trimmed, '\u0000', originalUnits);
    }
    words = next;
  }
}

// Keep the original UTF-16 position of each surviving unit, including both
// halves of a non-BMP character. Later passes can expose a nested mark.
void _omitScreenUnits(String text, Pattern omitted, List<int> units) {
  var from = 0, kept = 0;
  for (final match in omitted.allMatches(text)) {
    final end = kept + match.start - from;
    units.setRange(kept, end, units, from);
    kept = end;
    from = match.end;
  }
  final end = kept + text.length - from;
  units.setRange(kept, end, units, from);
  units.length = end;
}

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

  bool deferShownScreenOriginal(
    CompanionShownScreenLine line, {int? displayGrant, bool retryAfterIsolation = false}
  ) =>
      _writeScreenReceipt((journal) {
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
  }, retryAfterIsolation: retryAfterIsolation);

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

  _ReplayedReceipt? _replayShownScreenLine(MemoryRow current, Row row) {
    final receipt = _journalShownLine(row);
    if (receipt != null && receipt.line.history.id == current['id']) {
      try {
        saveShownScreenOriginal(receipt.line, displayGrant: receipt.grant);
      } on DshRemoteException catch (error) {
        // A control, correction, or tombstone committed since display wins.
        if (error.code != 'companion/conflict' && error.code != 'companion/deleted-source' &&
            error.code != 'companion/invalid-request') {
          rethrow;
        }
      }
      return (table: 'shown_screen_lines', id: receipt.line.id, hostRequest: null, checksum: row['checksum']! as String);
    }
    return null;
  }
}
