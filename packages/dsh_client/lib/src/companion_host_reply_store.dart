part of 'companion_memory_store.dart';

extension CompanionHostReplyStore on CompanionMemoryStore {
  /// The Host committed this reply before the phone could write its original.
  bool deferConfirmedHostReply({
    required MemoryRow source,
    required String requestId,
    required int controlRevision,
    required String text,
    required DateTime saidAt,
  }) {
    try {
      _messageText(text);
    } on DshRemoteException {
      // The archive would refuse these words too; the queued write reports that.
      return false;
    }
    final saved = [archive['id'], source['id'], requestId, source['source_rev'], controlRevision,
      text, saidAt.millisecondsSinceEpoch, saidAt.timeZoneOffset.inMinutes];
    return _withScreenUsageJournal(create: true, (journal) {
      journal.execute('''CREATE TABLE IF NOT EXISTS confirmed_host_replies (
        archive_id TEXT NOT NULL, source_id TEXT NOT NULL, request_id TEXT NOT NULL, source_rev INTEGER NOT NULL,
        control_revision INTEGER NOT NULL, words TEXT NOT NULL, said_at INTEGER NOT NULL, offset_minutes INTEGER NOT NULL,
        checksum TEXT NOT NULL, PRIMARY KEY(archive_id, source_id, request_id)
      )''');
      journal.execute('INSERT OR IGNORE INTO confirmed_host_replies VALUES(?,?,?,?,?,?,?,?,?)', [...saved, _screenUsageChecksum(saved)]);
    });
  }

  void _recoverHostReplies() {
    _withScreenUsageJournal(create: false, (journal) {
      if (journal.select("SELECT 1 FROM sqlite_master WHERE type='table' AND name='confirmed_host_replies'").isEmpty) return;
      final current = archive;
      for (final row in journal.select('SELECT * FROM confirmed_host_replies WHERE archive_id=? ORDER BY rowid', [current['id']])) {
        final saved = [row['archive_id'], row['source_id'], row['request_id'], row['source_rev'],
          row['control_revision'], row['words'], row['said_at'], row['offset_minutes']];
        if (saved case [String _, final String input, final String request, final int rev, final int control,
            final String words, final int at, final int offset] when _screenUsageChecksum(saved) == row['checksum']) {
          final id = 'reply:$input:$request';
          final source = _db.select('''SELECT session_id, character_id FROM memory_messages
            WHERE id=? AND role='user' AND scope='real' AND source_rev=? AND first_seq>?
            AND NOT EXISTS(SELECT 1 FROM memory_messages WHERE id=?)
            AND NOT EXISTS(SELECT 1 FROM memory_deleted_messages WHERE id=?)''',
            [input, rev, current['history_after_seq'], id, id]).firstOrNull;
          if (source != null && current['control_revision'] == control) {
            try {
              submitMessage(
                id: id, sessionId: source['session_id']! as String, role: 'assistant', text: words,
                characterId: source['character_id'] as String?, saidAtUtc: at,
                offsetMinutes: offset, expectedControlRevision: control,
              );
            } on DshRemoteException catch (error) {
              // A newer control or an existing copy wins, including a race with another owner.
              if (error.code != 'companion/conflict' && error.code != 'companion/deleted-source') rethrow;
            }
          }
          journal.execute('DELETE FROM confirmed_host_replies WHERE archive_id=? AND source_id=? AND request_id=? AND checksum=?',
            [current['id'], input, request, row['checksum']]);
        }
      }
    });
  }
}
