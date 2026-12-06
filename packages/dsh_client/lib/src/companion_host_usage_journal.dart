part of 'companion_memory_store.dart';

/// The bridge may retire after a successful GET. Keep the returned observation
/// on this phone until the original delivery can accept it.
extension CompanionHostUsageJournal on CompanionMemoryStore {
  bool deferHostChatUsage({
    required String archiveId,
    required String deliveryId,
    required Map<String, Object?> snapshot,
    int? observedAtMs,
    MemoryRow? delivery,
  }) {
    final observed = _checkedNow(observedAtMs);
    final incoming = CompanionChatUsageSnapshot.fromJson(snapshot);
    final original = delivery ?? _hostDeliveryRow(deliveryId);
    if (original['id'] != deliveryId || original['archive_id'] != archiveId) throw _conflict;
    _checkHostUsageBinding(original, incoming);
    final raw = _canonicalJson({
      ..._hostUsageCoverage(incoming),
      'receipts': [for (final receipt in incoming.receipts) _hostReceiptData(receipt)],
    });
    final checksum = _screenUsageChecksum([archiveId, deliveryId, raw, observed]);
    return _withHostUsageJournal(create: true, (journal) {
      journal.execute('''CREATE TABLE IF NOT EXISTS observed_host_usage (
        checksum TEXT PRIMARY KEY, archive_id TEXT NOT NULL, delivery_id TEXT NOT NULL,
        snapshot TEXT NOT NULL, observed_at_ms INTEGER NOT NULL
      )''');
      journal.execute('INSERT OR IGNORE INTO observed_host_usage VALUES(?,?,?,?,?)', [
        checksum,
        archiveId,
        deliveryId,
        raw,
        observed,
      ]);
    });
  }

  /// Null means both persistent routes were unavailable and the caller still owns the observation.
  bool? retainObservedHostChatUsage(MemoryRow delivery, Map<String, Object?> snapshot, int observedAt) {
    final prior = _restoreHostChatUsage();
    if (prior.ready) {
      try {
        final updated = importHostChatUsage(
          deliveryId: delivery['id']! as String,
          snapshot: snapshot,
          observedAtMs: observedAt,
        );
        return updated || prior.changed;
      } on SqliteException catch (error) {
        if (error.resultCode != SqlError.SQLITE_BUSY && error.resultCode != SqlError.SQLITE_LOCKED) rethrow;
      }
    }
    final durable = deferHostChatUsage(
      archiveId: delivery['archive_id']! as String,
      deliveryId: delivery['id']! as String,
      snapshot: snapshot,
      observedAtMs: observedAt,
      delivery: delivery,
    );
    return durable ? prior.changed : null;
  }

  bool retryDeferredHostChatUsage() => _restoreHostChatUsage().changed;

  ({bool changed, bool ready}) _restoreHostChatUsage() {
    var changed = false, ready = true;
    void replay(Database journal) {
      final completed = <({String table, String checksum})>[];
      final tables = journal
          .select(
            "SELECT name FROM sqlite_schema WHERE type='table' AND name IN ('host_chat_snapshots','observed_host_usage')",
          )
          .map((row) => row['name'])
          .toSet();
      final archiveId = archive['id'];
      // The first format had no phone observation clock. Old code can read its own entries in either direction.
      for (final table in ['host_chat_snapshots', 'observed_host_usage']) {
        if (!tables.contains(table)) continue;
        for (final saved in journal.select('SELECT * FROM $table WHERE archive_id=? ORDER BY rowid', [archiveId])) {
          final id = saved['delivery_id'] as String, raw = saved['snapshot'] as String;
          final observed = table == 'observed_host_usage' ? saved['observed_at_ms'] as int : null;
          if (_screenUsageChecksum([archiveId, id, raw, ?observed]) == saved['checksum']) {
            // Import validates the original binding and the revision of every physical receipt.
            try {
              if (importHostChatUsage(
                deliveryId: id,
                snapshot: jsonDecode(raw) as Map<String, Object?>,
                observedAtMs: observed,
              )) {
                changed = true;
              }
            } on DshRemoteException catch (error) {
              if (error.code != _conflict.code) rethrow;
            }
          }
          // BUSY above leaves the exact observation intact. A crash after main commit replays it once more.
          completed.add((table: table, checksum: saved['checksum'] as String));
        }
      }
      // A writer can keep the WAL write lock while all of its committed observations are still readable.
      ready = true;
      for (final row in completed) {
        journal.execute('DELETE FROM ${row.table} WHERE checksum=?', [row.checksum]);
      }
    }

    if (_mainFile.isNotEmpty && File('$_mainFile.screen-usage.sqlite').existsSync()) {
      // Earlier versions kept Host observations alongside screen accounting. Read those first on upgrade.
      ready = false;
      _withScreenUsageJournal(replay, create: false);
    }
    if (ready && _mainFile.isNotEmpty && File('$_mainFile.host-usage.sqlite').existsSync()) {
      ready = false;
      _withHostUsageJournal(replay, create: false);
    }
    return (changed: changed, ready: ready);
  }

  bool _withHostUsageJournal(void Function(Database) action, {required bool create}) {
    if (_mainFile.isEmpty) return false;
    final path = '$_mainFile.host-usage.sqlite';
    Database? journal;
    try {
      journal = sqlite3.open(path, mode: create ? OpenMode.readWriteCreate : OpenMode.readWrite);
      if (create) journal.select('PRAGMA journal_mode=WAL');
      action(journal);
      return true;
    } on SqliteException {
      return false;
    } finally {
      journal?.close();
    }
  }
}
