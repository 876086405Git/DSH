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
      final completed = <({String table, Object? checksum})>[];
      final tables = journal
          .select(
            "SELECT name FROM sqlite_schema WHERE type='table' AND name IN ('host_chat_snapshots','observed_host_usage')",
          )
          .map((row) => row['name'])
          .toSet();
      Object? archiveId;
      try {
        archiveId = archive['id'];
      } on SqliteException {
        // An unreadable main archive does not say anything about these journal bytes.
        return;
      }
      // The first format had no phone observation clock. Old code can read its own entries in either direction.
      for (final table in ['host_chat_snapshots', 'observed_host_usage']) {
        if (!tables.contains(table)) continue;
        for (final saved in journal.select('SELECT * FROM $table WHERE archive_id=? ORDER BY rowid', [archiveId])) {
          try {
            if (_importSavedHostUsage(archiveId, saved, timed: table == 'observed_host_usage')) changed = true;
          } on SqliteException {
            // The main transaction did not finish. Keep this observation available for replay.
            return;
          } on Object catch (error) {
            if (error is FormatException || error is DshProtocolException) {
              log('Skipping a malformed Host usage observation', name: 'companion.usage');
            } else if (error is! DshRemoteException || error.code != _conflict.code) {
              rethrow;
            }
          }
          // A crash after main commit can replay the same receipt once more.
          completed.add((table: table, checksum: saved['checksum']));
        }
      }
      // A writer can keep the WAL write lock while all of its committed observations are still readable.
      ready = true;
      for (final row in completed) {
        journal.execute('DELETE FROM ${row.table} WHERE archive_id=? AND checksum IS ?', [archiveId, row.checksum]);
      }
    }

    if (_mainFile.isEmpty) return (changed: false, ready: true);
    // Earlier versions mixed Host observations with screen accounting. Replay that file first.
    for (final suffix in ['screen-usage.sqlite', 'host-usage.sqlite']) {
      final path = '$_mainFile.$suffix';
      if (!ready) break;
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.directory ||
          (type == FileSystemEntityType.link && FileSystemEntity.isDirectorySync(path))) {
        continue;
      }
      if (type == FileSystemEntityType.notFound) {
        // A directory that cannot be searched also looks empty to typeSync.
        try {
          File(path).openSync().closeSync();
        } on PathNotFoundException {
          continue;
        } on FileSystemException {
          return (changed: changed, ready: false);
        }
      }
      ready = false;
      _withHostUsageJournal(replay, create: false, path: path, onIsolated: () => ready = true);
    }
    return (changed: changed, ready: ready);
  }

  bool _importSavedHostUsage(Object? archiveId, Row saved, {required bool timed}) {
    final id = saved['delivery_id'], raw = saved['snapshot'];
    final observed = timed ? saved['observed_at_ms'] : null;
    const invalid = FormatException('Invalid saved Host usage observation');
    if (id is! String || raw is! String || (timed && observed is! int)) throw invalid;
    if (_screenUsageChecksum([archiveId, id, raw, ?observed]) != saved['checksum']) throw invalid;
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) throw invalid;
    if (observed is int) {
      try {
        _checkedNow(observed);
      } on DshRemoteException {
        throw invalid;
      }
    }
    return importHostChatUsage(deliveryId: id, snapshot: decoded, observedAtMs: observed as int?);
  }

  bool _withHostUsageJournal(void Function(Database) action, {
    required bool create,
    String? path,
    void Function()? onIsolated,
  }) {
    if (_mainFile.isEmpty) return false;
    final file = path ?? '$_mainFile.host-usage.sqlite';
    Database? journal;
    try {
      journal = sqlite3.open(file, mode: create ? OpenMode.readWriteCreate : OpenMode.readWrite);
      if (file.endsWith('.screen-usage.sqlite')) journal.execute('PRAGMA busy_timeout=1000');
      if (create) journal.select('PRAGMA journal_mode=WAL');
      action(journal);
      return true;
    } on SqliteException catch (error) {
      if (error.resultCode == SqlError.SQLITE_BUSY || error.resultCode == SqlError.SQLITE_LOCKED ||
          (create && error.resultCode == SqlError.SQLITE_FULL)) {
        return false;
      }
      if (error.resultCode == SqlError.SQLITE_CORRUPT || error.resultCode == SqlError.SQLITE_NOTADB) {
        journal?.close();
        journal = null;
        if (_isolateUnreadableUsageJournal(file, error.resultCode)) onIsolated?.call();
      } else {
        log('Host usage journal failed with SQLite code ${error.extendedResultCode}', name: 'companion.usage');
      }
      // Permanent write failures still belong to the caller.
      if (create) rethrow;
      return false;
    } finally {
      journal?.close();
    }
  }

  bool _isolateUnreadableUsageJournal(String path, int code) {
    final aside = '$path.unreadable-${uuidV4()}';
    log('Isolating unreadable usage journal (SQLite $code)', name: 'companion.usage');
    final moved = <String>[];
    try {
      // Keep the database and any existing journal companions together, including rollback mode.
      for (final suffix in ['-journal', '-wal', '-shm', '']) {
        final member = File('$path$suffix');
        if (suffix.isNotEmpty && !member.existsSync()) continue;
        member.renameSync('$aside$suffix');
        moved.add(suffix);
      }
      return true;
    } on FileSystemException {
      for (final suffix in moved.reversed) {
        try {
          File('$aside$suffix').renameSync('$path$suffix');
        } on FileSystemException {
          log('A usage journal companion remains isolated', name: 'companion.usage');
        }
      }
      log('Could not move unreadable usage journal (SQLite $code)', name: 'companion.usage');
      return false;
    }
  }
}
