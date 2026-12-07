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
      return deferScreenUsage(archiveId: archiveId, requestId: requestId,
        provider: provider, model: model, usage: usage);
    }
    return _withScreenUsageJournal(create: true, waitForLock: false, (journal) {
      journal.execute('BEGIN IMMEDIATE');
      _prepareOriginalReceiptOrder(journal);
      final reply = [archiveId, requestId, source['id'], source['source_rev'], controlRevision, text,
        saidAt.millisecondsSinceEpoch, saidAt.timeZoneOffset.inMinutes];
      journal.execute('INSERT OR IGNORE INTO completed_chat_replies VALUES(?,?,?,?,?,?,?,?,?)',
        [...reply, _screenUsageChecksum(reply)]);
      // A downgraded reader consumes its familiar raw usage row. The two
      // records first become visible together, including after a process exit.
      _saveUsageReceipt(journal, 'receipts', reply.first! as String, requestId, provider, model, usage);
      journal.execute('COMMIT');
    });
  }

  _ReplayedReceipt? _replayCompletedChatReply(MemoryRow current, Row row, {required void Function(int) onMissingDispatch}) {
    final reply = _journalReply(row, host: false);
    if (reply != null) {
      final (input: source, :request, :rev, control: revision, :words, :at, :offset) = reply;
      // A forget within this turn can move the history cutoff past its own input.
      final id = 'reply:$source:$request';
      final input = _db.select('''SELECT m.session_id, m.character_id, r.sent_at_ms,
        COALESCE(r.uncertain_at_ms, r.reserved_at_ms) AS waiting_since FROM memory_messages m
        JOIN memory_requests r ON r.id=? AND r.category='chat'
          AND (r.sent_at_ms IS NOT NULL OR r.state='reserved' OR r.terminal='dispatch_unknown')
        WHERE m.id=? AND m.role='user' AND m.source_rev=?
        AND NOT EXISTS(SELECT 1 FROM memory_messages WHERE id=?)
        AND NOT EXISTS(SELECT 1 FROM memory_deleted_messages WHERE id=?)''',
        [request, source, rev, id, id]);
      if (input.isNotEmpty && current['control_revision'] == revision && _recoverableReply(reply)) {
        // An unresolved request can still acquire dispatch evidence after the original stream completes.
        if (input.single['sent_at_ms'] == null) {
          onMissingDispatch(input.single['waiting_since'] as int);
          return null;
        }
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
      return (table: 'completed_chat_replies', id: request, hostRequest: null, checksum: row['checksum']! as String);
    }
    return null;
  }
}
