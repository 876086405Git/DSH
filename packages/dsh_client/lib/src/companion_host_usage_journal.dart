part of 'companion_memory_store.dart';

enum _JournalIsolation { isolated, retained, retryAfterRelease }

typedef _WaitingHostUsage = ({String deliveryId, int at, String snapshot});
typedef _HostUsageWrite = ({(String, String) archive, CompanionMemoryStore? writer, bool imported});

/// The bridge may retire after a successful GET. Keep the returned observation
/// on this phone until the original delivery can accept it.
extension CompanionHostUsageJournal on CompanionMemoryStore {
  static final _waiting = <(String, String), Map<_WaitingHostUsage, MemoryRow>>{};
  static final _parked = <(String, String), Timer>{};
  static final _hostUsageWrites = StreamController<_HostUsageWrite>.broadcast();

  void _listenForHostUsageWrites() {
    if (_mainFile.isEmpty) return;
    final own = (_mainFile, archiveId);
    _hostUsageSubscription = _hostUsageWrites.stream
        .where((event) => event.archive == own && !identical(event.writer, this))
        .listen((event) {
          if (event.imported) {
            onHostChatUsageImported?.call();
          } else {
            _hostUsageAwaitingImport = true;
            onParkedHostChatUsage?.call();
          }
        });
  }

  bool get hasUnwrittenHostChatUsage => _waiting.containsKey((_mainFile, archiveId));
  bool get hasPendingHostChatUsage => _hostUsageAwaitingImport || hasUnwrittenHostChatUsage;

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
    final raw = _hostUsageSnapshot(incoming);
    final saved = _withHostUsageJournal(
      (journal) => _writeObservation(journal, archiveId, deliveryId, raw, observed),
      create: true,
    );
    if (saved) {
      _hostUsageAwaitingImport = true;
      _hostUsageWrites.add((archive: (_mainFile, archiveId), writer: this, imported: false));
    }
    return saved;
  }

  String _hostUsageSnapshot(CompanionChatUsageSnapshot incoming) => _canonicalJson({
    ..._hostUsageCoverage(incoming),
    'receipts': [for (final receipt in incoming.receipts) _hostReceiptData(receipt)],
  });

  static void _writeObservation(Database journal, String archive, String id, String raw, int observed) {
    journal.execute('''CREATE TABLE IF NOT EXISTS observed_host_usage (
      checksum TEXT PRIMARY KEY, archive_id TEXT NOT NULL, delivery_id TEXT NOT NULL,
      snapshot TEXT NOT NULL, observed_at_ms INTEGER NOT NULL
    )''');
    journal.execute('INSERT OR IGNORE INTO observed_host_usage VALUES(?,?,?,?,?)', [
      _screenUsageChecksum([archive, id, raw, observed]), archive, id, raw, observed,
    ]);
  }

  /// The bridge may be gone by the time either file accepts this observation.
  bool? retainObservedHostChatUsage(
    MemoryRow delivery,
    Map<String, Object?> snapshot,
    int observedAt, {
    void Function()? onPartialCommit,
  }) {
    final key = (_mainFile, archiveId);
    final waiting = _waiting[key];
    if (waiting == null) {
      final saved = _saveHostChatUsage(delivery, snapshot, observedAt, onPartialCommit: onPartialCommit);
      if (saved != null || _mainFile.isEmpty) return saved;
    } else {
      _checkedNow(observedAt);
      if (delivery['archive_id'] != archiveId) throw _conflict;
      _checkHostUsageBinding(delivery, CompanionChatUsageSnapshot.fromJson(snapshot));
    }
    final item = _queueHostObservation(delivery, snapshot, observedAt);
    if (waiting == null) return null;
    final changed = _flushWaitingHostUsage(waiting, current: item, onPartialCommit: onPartialCommit);
    return waiting.containsKey(item) ? null : changed;
  }

  _WaitingHostUsage _queueHostObservation(MemoryRow delivery, Map<String, Object?> snapshot, int observedAt) {
    final item = (
      deliveryId: delivery['id']! as String,
      at: observedAt,
      snapshot: _hostUsageSnapshot(CompanionChatUsageSnapshot.fromJson(snapshot)),
    );
    _waiting.putIfAbsent((_mainFile, archiveId), () => {}).putIfAbsent(item, () => Map.of(delivery));
    return item;
  }

  bool _flushWaitingHostUsage(
    Map<_WaitingHostUsage, MemoryRow> queue, {
    _WaitingHostUsage? current,
    void Function()? onPartialCommit,
  }) {
    var changed = false, reachedCurrent = false;
    try {
      while (queue.isNotEmpty) {
        final first = queue.entries.first;
        final item = first.key;
        try {
          final saved = _saveHostChatUsage(
            first.value, jsonDecode(item.snapshot) as MemoryRow, item.at, onPartialCommit: () => changed = true,
          );
          if (saved == null) break;
          if (saved) changed = true;
        } on SqliteException catch (error) {
          // Only a row rejected by SQLite can be retired. An inaccessible
          // archive can recover later, and cannot establish that its data is invalid.
          if (error.resultCode != SqlError.SQLITE_CONSTRAINT && error.resultCode != SqlError.SQLITE_MISMATCH) {
            if (current == item) rethrow;
            log('Pending Host usage is unavailable (SQLite ${error.extendedResultCode})', name: 'companion.usage');
            break;
          }
          queue.remove(item);
          if (current == item) rethrow;
          log('Rejected pending Host usage (SQLite ${error.extendedResultCode})', name: 'companion.usage');
          continue;
        } on DshRemoteException catch (error) {
          queue.remove(item);
          if (current == item) rethrow;
          log('Rejected pending Host usage (${error.code})', name: 'companion.usage');
          continue;
        }
        queue.remove(item);
        if (current == item) {
          reachedCurrent = true;
          break;
        }
      }
    } finally {
      if (queue.isEmpty) _waiting.remove((_mainFile, archiveId));
      if (changed && !reachedCurrent) onPartialCommit?.call();
    }
    return changed;
  }

  bool? _saveHostChatUsage(
    MemoryRow delivery, Map<String, Object?> snapshot, int observedAt, {void Function()? onPartialCommit}
  ) {
    final prior = _restoreHostChatUsage();
    bool? saved;
    try {
      saved = _writeHostChatUsage(delivery, snapshot, observedAt, mainReady: prior.ready);
    } finally {
      if (prior.changed && saved == null) onPartialCommit?.call();
    }
    return saved == null ? null : saved || prior.changed;
  }

  void _notifyHostUsageImported() {
    _hostUsageWrites.add((archive: (_mainFile, archiveId), writer: this, imported: true));
  }

  bool? _writeHostChatUsage(
    MemoryRow delivery, Map<String, Object?> snapshot, int observedAt, {required bool mainReady}
  ) {
    if (mainReady) {
      try {
        final changed = importHostChatUsage(
          deliveryId: delivery['id']! as String,
          snapshot: snapshot,
          observedAtMs: observedAt,
        );
        if (changed) _notifyHostUsageImported();
        return changed;
      } on SqliteException catch (error) {
        if (error.resultCode != SqlError.SQLITE_BUSY && error.resultCode != SqlError.SQLITE_LOCKED &&
            error.resultCode != SqlError.SQLITE_FULL && error.resultCode != SqlError.SQLITE_READONLY) {
          rethrow;
        }
      }
    }
    try {
      final durable = deferHostChatUsage(
        archiveId: delivery['archive_id']! as String,
        deliveryId: delivery['id']! as String,
        snapshot: snapshot,
        observedAtMs: observedAt,
        delivery: delivery,
      );
      return durable ? false : null;
    } on SqliteException catch (error) {
      // Isolating the damaged fallback does not save the observation that found it.
      if (error.resultCode == SqlError.SQLITE_CORRUPT || error.resultCode == SqlError.SQLITE_NOTADB) {
        _queueHostObservation(delivery, snapshot, observedAt);
      }
      rethrow;
    }
  }

  // Only a closed connection hands off its undurable rows. Do not retain
  // the room, its database handle, or any network client in this timer.
  void _parkUnwrittenHostUsage() {
    final key = (_mainFile, archiveId);
    if (_waiting.containsKey(key)) _scheduleParkedUsage(key, const Duration(seconds: 1));
  }

  static void _scheduleParkedUsage((String, String) key, Duration delay) {
    _parked.putIfAbsent(key, () => Timer(delay, () {
      _parked.remove(key);
      final queue = _waiting[key];
      if (queue == null) return;
      final before = queue.length;
      Database? main;
      try {
        // Reading an existing archive by its persisted id prevents a new phone
        // archive at the same path from inheriting the previous one's journal.
        main = sqlite3.open(key.$1, mode: OpenMode.readOnly);
        final rows = main.select('SELECT id FROM memory_archive WHERE singleton=1');
        final identity = rows.length == 1 ? rows.first['id'] : null;
        if (identity == key.$2) {
          _accessUsageJournal('${key.$1}.host-usage.sqlite', key.$2, (journal) {
            while (queue.isNotEmpty) {
              final item = queue.keys.first;
              _writeObservation(journal, key.$2, item.deliveryId, item.snapshot, item.at);
              queue.remove(item);
            }
          }, create: true, settledCopies: {});
        }
      } on SqliteException catch (error) {
        log('Pending Host usage is unavailable (SQLite ${error.extendedResultCode})', name: 'companion.usage');
      } on FileSystemException {
        log('Pending Host usage archive is inaccessible', name: 'companion.usage');
      } finally {
        main?.close();
      }
      if (queue.length < before) _hostUsageWrites.add((archive: key, writer: null, imported: false));
      if (queue.isEmpty) {
        _waiting.remove(key);
      } else {
        _scheduleParkedUsage(key, const Duration(seconds: 15));
      }
    }));
  }

  bool retryDeferredHostChatUsage() {
    final waiting = _waiting[(_mainFile, archiveId)];
    return waiting == null ? _restoreHostChatUsage().changed : _flushWaitingHostUsage(waiting);
  }

  ({bool changed, bool ready}) _restoreHostChatUsage() {
    var changed = false, ready = true;
    final imported = <(String, Object?)>{};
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
      SqliteException? unreadable;
      // The first format had no phone observation clock. Old code can read its own entries in either direction.
      for (final table in ['host_chat_snapshots', 'observed_host_usage']) {
        if (!tables.contains(table)) continue;
        Iterable<Row> savedRows;
        try {
          savedRows = journal.select('SELECT * FROM $table WHERE archive_id=? ORDER BY rowid', [archiveId]);
        } on SqliteException catch (error) {
          if (error.resultCode != SqlError.SQLITE_CORRUPT && error.resultCode != SqlError.SQLITE_NOTADB) {
            rethrow;
          }
          unreadable ??= error;
          savedRows = _readableUsageRows(journal, table).where((row) => row['archive_id'] == archiveId);
        }
        for (final saved in savedRows) {
          try {
            if (_importSavedHostUsage(archiveId, saved, timed: table == 'observed_host_usage') && !changed) {
              changed = true;
              // One owner wins the replay. Other live rooms can now read the committed receipt.
              _notifyHostUsageImported();
            }
            imported.add((table, saved['checksum']));
          } on SqliteException {
            // The main transaction did not finish. Keep this observation available for replay.
            _hostUsageAwaitingImport = true;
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
      if (unreadable != null) {
        throw unreadable;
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
      if (type == FileSystemEntityType.notFound || type == FileSystemEntityType.link) {
        // typeSync cannot distinguish a missing target from an unsearchable directory.
        try {
          File(path).lastModifiedSync();
        } on PathNotFoundException {
          continue;
        } on FileSystemException catch (error) {
          // ELOOP (or Windows ERROR_CANT_RESOLVE_FILENAME) cannot name a journal.
          final linkLoop = Platform.isWindows ? 1921 : (Platform.isMacOS || Platform.isIOS ? 62 : 40);
          if (type == FileSystemEntityType.link && error.osError?.errorCode == linkLoop) continue;
          _hostUsageAwaitingImport = true;
          return (changed: changed, ready: false);
        }
      }
      ready = false;
      imported.clear();
      _withHostUsageJournal(replay, create: false, path: path,
        imported: imported,
        onRecovery: (result) {
          if (result == _JournalIsolation.isolated) ready = true;
          if (result == _JournalIsolation.retryAfterRelease) {
            ready = false;
            _hostUsageAwaitingImport = true;
          }
        },
        // A cold owner has no in-memory observation to start its retry timer.
        onUnavailable: () => _hostUsageAwaitingImport = true,
      );
    }
    if (ready) _hostUsageAwaitingImport = false;
    return (changed: changed, ready: ready);
  }

  bool _importSavedHostUsage(Object? archiveId, Row saved, {required bool timed}) {
    final row = _journalHostUsage(saved, timed: timed);
    if (row == null || saved['archive_id'] != archiveId) throw const FormatException('Invalid saved Host usage observation');
    return importHostChatUsage(deliveryId: row.id, snapshot: row.snapshot, observedAtMs: row.observed);
  }

  bool _withHostUsageJournal(void Function(Database) action, {
    required bool create,
    String? path,
    void Function(_JournalIsolation)? onRecovery,
    Set<(String, Object?)> imported = const {},
    void Function()? onUnavailable,
  }) {
    if (_mainFile.isEmpty) return false;
    var needsScreenRecovery = false;
    final saved = _accessUsageJournal(path ?? '$_mainFile.host-usage.sqlite', archiveId, action,
        create: create, onRecovery: onRecovery, settledCopies: _settledDamagedCopies,
        onUnavailable: onUnavailable, imported: imported,
        beforeMovingMixedJournal: path == '$_mainFile.screen-usage.sqlite'
            ? (journal) {
                needsScreenRecovery = _awaitsScreenUsage(journal);
                return !needsScreenRecovery && _originalRecoveryFailure == null &&
                    _replayOriginals(journal, salvaging: true,
                        pendingEarlierScreenIds: _pendingEarlierPhoneScreens?.call() ?? const {});
              } : null);
    // The isolation handle is closed. Settle dispatch evidence and replay the
    // waiting originals on the live owner, in the same order as a cold open.
    if (needsScreenRecovery) {
      _retryDeferredScreenUsage(recoverOriginals: true,
          pendingEarlierScreenIds: _pendingEarlierPhoneScreens?.call() ?? const {});
    }
    return saved;
  }

  // The screen pass imports dispatch evidence before it replays originals.
  // While a readable screen usage receipt still waits, leave both to it.
  bool _awaitsScreenUsage(Database journal) {
    final tables = journal.select("""SELECT name FROM sqlite_schema WHERE type='table' AND name IN
      ('receipts','confirmed_receipts','unsent_receipts','notice_receipts')""");
    for (final row in tables) {
      try {
        if (_hasVerifiedUsageRow(journal, row['name'] as String, archiveId, _settledDamagedCopies)) return true;
      } on SqliteException catch (error) {
        if (error.resultCode != SqlError.SQLITE_CORRUPT && error.resultCode != SqlError.SQLITE_NOTADB) rethrow;
      }
    }
    return false;
  }

  static bool _accessUsageJournal(String file, String archiveId, void Function(Database) action, {
    required Set<(String, Object?)> settledCopies,
    required bool create,
    void Function(_JournalIsolation)? onRecovery,
    void Function()? onUnavailable,
    Set<(String, Object?)> imported = const {},
    bool Function(Database)? beforeMovingMixedJournal,
  }) {
    Database? journal, guard;
    try {
      journal = sqlite3.open(file, mode: create ? OpenMode.readWriteCreate : OpenMode.readWrite);
      if (create) guard = _usageWriterGuard(file);
      if (file.endsWith('.screen-usage.sqlite')) journal.execute('PRAGMA busy_timeout=1000');
      if (create) journal.select('PRAGMA journal_mode=WAL');
      action(journal);
      return true;
    } on SqliteException catch (error) {
      if (error.resultCode == SqlError.SQLITE_BUSY || error.resultCode == SqlError.SQLITE_LOCKED ||
          error.resultCode == SqlError.SQLITE_CANTOPEN || error.resultCode == SqlError.SQLITE_READONLY) {
        onUnavailable?.call();
        return false;
      }
      if (create && error.resultCode == SqlError.SQLITE_FULL) {
        return false;
      }
      if (error.resultCode == SqlError.SQLITE_CORRUPT || error.resultCode == SqlError.SQLITE_NOTADB) {
        journal?.config.setIntConfig(_noCheckpointOnClose, 1);
        journal?.close();
        journal = null;
        guard?.close();
        guard = null;
        try {
          final result = _isolateUnreadableUsageJournal(file, error.resultCode, archiveId, settledCopies,
              checkWholeJournal: true, imported: imported, beforeIsolatingOriginals: beforeMovingMixedJournal);
          onRecovery?.call(result);
        } on SqliteException {
          // The main archive may still be unable to accept a readable original.
          if (create) rethrow;
        }
      } else {
        log('Host usage journal failed with SQLite code ${error.extendedResultCode}', name: 'companion.usage');
      }
      // Permanent write failures still belong to the caller.
      if (create) rethrow;
      return false;
    } finally {
      journal?.close();
      guard?.close();
    }
  }

  static _JournalIsolation _isolationError(SqliteException error) =>
      error.resultCode == SqlError.SQLITE_BUSY || error.resultCode == SqlError.SQLITE_LOCKED
          ? _JournalIsolation.retryAfterRelease : _JournalIsolation.retained;

  static _JournalIsolation _isolateUnreadableUsageJournal(String path, int code, String archiveId, Set<(String, Object?)> settledCopies, {
    Set<(String, Object?)> imported = const {}, Set<(String, Object?)> expiredProofs = const {},
    bool checkWholeJournal = false, bool Function(Database)? beforeIsolatingOriginals,
  }) {
    // An original replay also writes to the main archive. Verify the side
    // independently, and leave it with a peer that still has a write transaction.
    final mixed = path.endsWith('.screen-usage.sqlite');
    if (mixed) settledCopies.addAll(imported);
    final consumed = mixed ? settledCopies : imported;
    Database? recovery;
    Database? probe;
    var locked = false;
    ResultSet? usageTables;
    try {
      // The pathname must still refer to the damaged journal after a Windows
      // sharing violation makes us close our own probe. Only recovery takes
      // this guard exclusively. SQLite releases it even if the recovering process dies.
      try {
        recovery = sqlite3.open('$path.recovery-lock');
        recovery.execute('BEGIN EXCLUSIVE');
      } on SqliteException catch (error) {
        return _isolationError(error);
      }
      try {
        probe = sqlite3.open(path, mode: OpenMode.readWrite);
        probe.config.setIntConfig(_noCheckpointOnClose, 1);
        probe.execute('PRAGMA locking_mode=EXCLUSIVE');
        probe.execute('BEGIN EXCLUSIVE');
        locked = true;
        usageTables = probe.select("""SELECT name FROM sqlite_schema WHERE type='table' AND name IN
          ('receipts','confirmed_receipts','unsent_receipts','notice_receipts','host_chat_snapshots','observed_host_usage',
           'wording_receipts','maintenance_receipts','maintenance_unsent_receipts')""");
        final tables = probe.select("""SELECT name FROM sqlite_schema WHERE type='table' AND name IN
          ('shown_screen_lines','completed_chat_replies','confirmed_host_replies','original_receipt_order')""");
        if (beforeIsolatingOriginals == null && tables.any((row) => row['name'] != 'original_receipt_order' &&
            _hasVerifiedOriginal(probe!, row['name'] as String, archiveId, consumed))) {
          return _JournalIsolation.retained;
        }
        if (beforeIsolatingOriginals != null && !checkWholeJournal &&
            tables.every((row) => probe!.select("PRAGMA quick_check('${row['name']}')").first.values.single == 'ok')) {
          return _JournalIsolation.retained;
        }
        if (checkWholeJournal && probe.select('PRAGMA quick_check(1)').first.values.single == 'ok') {
          if (mixed) settledCopies.clear();
          return _JournalIsolation.retained;
        }
      } on SqliteException catch (error) {
        if (error.resultCode != SqlError.SQLITE_CORRUPT && error.resultCode != SqlError.SQLITE_NOTADB) return _isolationError(error);
        // A writer can hold RESERVED before its first page write creates a journal.
        if (!locked && !Platform.isWindows) {
          probe?.close();
          final claim = _claimDamagedJournal(path);
          probe = claim.probe;
          if (probe == null) {
            return claim.otherHandle ? _JournalIsolation.retryAfterRelease : _JournalIsolation.retained;
          }
        }
      }
      if (usageTables != null && beforeIsolatingOriginals != null && !beforeIsolatingOriginals(probe!)) {
        return _JournalIsolation.retained;
      }
      // Either recovery route can get here first in a mixed journal. A row
      // owned by the other route still needs its ordinary replay opportunity.
      if (usageTables != null) {
        final skipped = expiredProofs.isEmpty ? consumed : consumed.union(expiredProofs);
        for (final row in usageTables) {
          try {
            if (_hasVerifiedUsageRow(probe!, row['name'] as String, archiveId, skipped)) {
              return _JournalIsolation.retained;
            }
          } on SqliteException catch (error) {
            if (error.resultCode != SqlError.SQLITE_CORRUPT && error.resultCode != SqlError.SQLITE_NOTADB) {
              return _isolationError(error);
            }
          }
        }
      }
      if (Platform.isLinux && _linuxPeerHoldsJournal(path)) {
        return _JournalIsolation.retryAfterRelease;
      }
      // Keep the recovery guard exclusive across both rename attempts.
      final moved = _moveUnreadableUsageJournal(path, code, primaryFirst: Platform.isWindows && !locked, releaseProbe: () {
        probe?.close();
        probe = null;
      });
      if (moved && mixed) settledCopies.clear();
      return moved ? _JournalIsolation.isolated : _JournalIsolation.retained;
    } finally {
      probe?.close();
      recovery?.close();
    }
  }

  static bool _moveUnreadableUsageJournal(String path, int code, {bool primaryFirst = false, void Function()? releaseProbe}) {
    final aside = '$path.unreadable-${uuidV4()}';
    log('Isolating unreadable usage journal (SQLite $code)', name: 'companion.usage');
    final moved = <String>[];
    try {
      // Keep the database and any existing journal companions together, including rollback mode.
      // With an unreadable Windows header let an active handle reject the
      // primary rename before touching any companion files.
      final members = primaryFirst ? ['', '-journal', '-wal', '-shm'] : ['-journal', '-wal', '-shm', ''];
      for (final suffix in members) {
        final member = File('$path$suffix');
        if (suffix.isNotEmpty && !member.existsSync()) continue;
        member.renameSync('$aside$suffix');
        moved.add(suffix);
      }
      return true;
    } on FileSystemException catch (error) {
      var restored = true;
      for (final suffix in moved.reversed) {
        try {
          File('$aside$suffix').renameSync('$path$suffix');
        } on FileSystemException {
          restored = false;
          log('A usage journal companion remains isolated', name: 'companion.usage');
        }
      }
      // Prefer moving under the exclusive SQLite lock. Windows SQLite handles
      // do not share delete access, so our own probe can prevent that move.
      // Restore any companions before releasing it. A live peer can still
      // refuse the second move, which leaves the journal available for retry.
      final errno = error.osError?.errorCode;
      final sharingViolation = errno == 32 || (Platform.isWindows && (errno == 5 || errno == 33));
      if (restored && sharingViolation && releaseProbe != null) {
        releaseProbe();
        return _moveUnreadableUsageJournal(path, code, primaryFirst: primaryFirst);
      }
      log('Could not move unreadable usage journal (SQLite $code)', name: 'companion.usage');
      return false;
    }
  }
}
