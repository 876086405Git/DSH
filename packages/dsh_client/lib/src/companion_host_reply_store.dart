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
    return _writeScreenReceipt(waitForLock: false, (journal) {
      journal.execute('BEGIN IMMEDIATE');
      _prepareOriginalReceiptOrder(journal);
      journal.execute('INSERT OR IGNORE INTO confirmed_host_replies VALUES(?,?,?,?,?,?,?,?,?)', [...saved, _screenUsageChecksum(saved)]);
      journal.execute('COMMIT');
    });
  }

  Row? _hostReplySource(MemoryRow current, Row receipt) {
    if (current['control_revision'] != receipt['control_revision']) return null;
    final id = "reply:${receipt['source_id']}:${receipt['request_id']}";
    // A forget within this turn can move the cutoff past its own input.
    return _db.select('''SELECT session_id, character_id FROM memory_messages
      WHERE id=? AND role='user' AND scope='real' AND source_rev=?
      AND NOT EXISTS(SELECT 1 FROM memory_messages WHERE id=?)
      AND NOT EXISTS(SELECT 1 FROM memory_deleted_messages WHERE id=?)''',
      [receipt['source_id'], receipt['source_rev'], id, id]).firstOrNull;
  }

  _ReplayedReceipt? _replayHostReply(MemoryRow current, Row row) {
    final reply = _journalReply(row, host: true);
    if (reply != null) {
      final (:input, :request, :control, :words, :at, :offset, rev: _) = reply;
      final id = 'reply:$input:$request';
      final source = _hostReplySource(current, row);
      if (source != null && _recoverableReply(reply)) {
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
      return (table: 'confirmed_host_replies', id: input, hostRequest: request, checksum: row['checksum']! as String);
    }
    return null;
  }
}
