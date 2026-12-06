part of 'companion_memory_store.dart';

extension CompanionChatReplyStore on CompanionMemoryStore {
  /// The stream finished while the archive was locked. Keep only the reply
  /// already supplied to this turn, with the original source and control.
  bool deferCompletedChatReply({
    required MemoryRow source,
    required String requestId,
    required int controlRevision,
    required String text,
    required DateTime saidAt,
    required String provider,
    required String model,
    required Map<String, Object?> usage,
  }) {
    try {
      _messageText(text);
    } on DshRemoteException {
      return deferScreenUsage(archiveId: archive['id']! as String, requestId: requestId,
        provider: provider, model: model, usage: usage);
    }
    return _withScreenUsageJournal(create: true, (journal) {
      journal.execute('BEGIN IMMEDIATE');
      journal.execute('''CREATE TABLE IF NOT EXISTS completed_chat_replies (
        archive_id TEXT NOT NULL, request_id TEXT NOT NULL, source_id TEXT NOT NULL, source_rev INTEGER NOT NULL,
        control_revision INTEGER NOT NULL, words TEXT NOT NULL, said_at INTEGER NOT NULL, offset_minutes INTEGER NOT NULL,
        checksum TEXT NOT NULL, PRIMARY KEY(archive_id, request_id)
      )''');
      final reply = [archive['id'], requestId, source['id'], source['source_rev'], controlRevision, text,
        saidAt.millisecondsSinceEpoch, saidAt.timeZoneOffset.inMinutes];
      journal.execute('INSERT OR IGNORE INTO completed_chat_replies VALUES(?,?,?,?,?,?,?,?,?)',
        [...reply, _screenUsageChecksum(reply)]);
      // A downgraded reader consumes its familiar raw usage row. The two
      // records first become visible together, including after a process exit.
      _saveUsageReceipt(journal, 'receipts', reply.first! as String, requestId, provider, model, usage);
      journal.execute('COMMIT');
    });
  }

  void _retryCompletedChatReplies() {
    _withScreenUsageJournal(create: false, (journal) {
      if (journal.select("SELECT 1 FROM sqlite_master WHERE type='table' AND name='completed_chat_replies'").isEmpty) return;
      final current = archive;
      for (final row in journal.select('SELECT * FROM completed_chat_replies WHERE archive_id=? ORDER BY rowid', [current['id']])) {
        final binding = [row['archive_id'], row['request_id'], row['source_id'], row['source_rev'],
          row['control_revision'], row['words'], row['said_at'], row['offset_minutes']];
        if (binding case [String _, final String request, final String source, int _, final int revision,
            final String words, final int at, final int offset] when _screenUsageChecksum(binding) == row['checksum']) {
          final id = 'reply:$source:$request';
          final input = _db.select('''SELECT m.session_id, m.character_id FROM memory_messages m
            JOIN memory_requests r ON r.id=? AND r.category='chat' AND r.sent_at_ms IS NOT NULL
            WHERE m.id=? AND m.role='user' AND m.source_rev=? AND m.first_seq>?
            AND NOT EXISTS(SELECT 1 FROM memory_messages WHERE id=?)
            AND NOT EXISTS(SELECT 1 FROM memory_deleted_messages WHERE id=?)''',
            [request, source, row['source_rev'], current['history_after_seq'], id, id]);
          if (input.isNotEmpty && current['control_revision'] == revision) {
            try {
              submitMessage(id: id, sessionId: input.single['session_id']! as String, role: 'assistant', text: words,
                characterId: input.single['character_id'] as String?, saidAtUtc: at,
                offsetMinutes: offset, expectedControlRevision: revision);
            } on DshRemoteException catch (error) {
              if (error.code != 'companion/deleted-source' && error.code != 'companion/invalid-request' &&
                  !(error.code == 'companion/conflict' && !hasControlRevision(revision))) {
                rethrow;
              }
            }
          }
          journal.execute('DELETE FROM completed_chat_replies WHERE archive_id=? AND request_id=? AND checksum=?',
            [current['id'], request, row['checksum']]);
        }
      }
    });
  }
}
