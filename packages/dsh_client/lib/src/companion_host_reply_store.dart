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
    final saved = [archiveId, source['id'], requestId, source['source_rev'], controlRevision,
      text, saidAt.millisecondsSinceEpoch, saidAt.timeZoneOffset.inMinutes];
    return _withScreenUsageJournal(create: true, waitForLock: false, (journal) {
      journal.execute('BEGIN IMMEDIATE');
      _prepareOriginalReceiptOrder(journal);
      journal.execute('INSERT OR IGNORE INTO confirmed_host_replies VALUES(?,?,?,?,?,?,?,?,?)', [...saved, _screenUsageChecksum(saved)]);
      journal.execute('COMMIT');
    });
  }

  void _replayHostReply(Database journal, MemoryRow current, Row row, bool deferLockedCleanup) {
    final saved = [row['archive_id'], row['source_id'], row['request_id'], row['source_rev'],
      row['control_revision'], row['words'], row['said_at'], row['offset_minutes']];
    if (saved case [String _, final String input, final String request, final int rev, final int control,
        final String words, final int at, final int offset] when _screenUsageChecksum(saved) == row['checksum']) {
      // A forget within this turn can move the history cutoff past its own input.
      final id = 'reply:$input:$request';
      final source = _db.select('''SELECT session_id, character_id FROM memory_messages
        WHERE id=? AND role='user' AND scope='real' AND source_rev=?
        AND NOT EXISTS(SELECT 1 FROM memory_messages WHERE id=?)
        AND NOT EXISTS(SELECT 1 FROM memory_deleted_messages WHERE id=?)''',
        [input, rev, id, id]).firstOrNull;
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
      _deleteReplayedReceipt(journal, deferLockedCleanup,
          (table: 'confirmed_host_replies', id: input, hostRequest: request, checksum: row['checksum']! as String));
    }
  }
}
