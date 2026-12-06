part of 'companion_memory_store.dart';

/// Preserve a returned classifier receipt while the archive is write-locked.
/// The auxiliary database only holds accounting for the original request.
extension CompanionScreenUsageStore on CompanionMemoryStore {
  bool deferScreenUsage({
    required String archiveId,
    required String requestId,
    required String provider,
    required String model,
    required Map<String, Object?> usage,
    int? observedSentAtMs,
    bool notSent = false,
  }) {
    return _withScreenUsageJournal(create: true, (journal) {
      // Earlier versions read and consume bare provider receipts. Keep the
      // confirmed dispatch independently so a later upgrade can still replay it.
      journal.execute('BEGIN IMMEDIATE');
      _saveUsageReceipt(journal, 'receipts', archiveId, requestId, provider, model, usage);
      if (observedSentAtMs != null) {
        _saveUsageReceipt(journal, 'confirmed_receipts', archiveId, requestId, provider, model, [observedSentAtMs, usage]);
      }
      if (notSent) {
        _saveUsageReceipt(journal, 'unsent_receipts', archiveId, requestId, provider, model, [false, usage]);
      }
      journal.execute('COMMIT');
    });
  }

  void _saveUsageReceipt(Database journal, String table, String archiveId, String requestId,
      String provider, String model, Object payload) {
    journal.execute('''CREATE TABLE IF NOT EXISTS $table (
      archive_id TEXT NOT NULL, request_id TEXT NOT NULL, provider TEXT NOT NULL,
      model TEXT NOT NULL, raw_usage TEXT NOT NULL, checksum TEXT NOT NULL, PRIMARY KEY(archive_id, request_id)
    )''');
    final identity = [archiveId, requestId, provider, model];
    if (_sameReceiptPayload(_savedUsageReceipt(journal, table, identity), payload)) return;
    // A different payload or route for this primary key aborts the entire
    // journal transaction. An equivalent retry keeps the original bytes.
    final receipt = [...identity, jsonEncode(payload)];
    journal.execute('INSERT INTO $table VALUES(?,?,?,?,?,?)', [...receipt, _screenUsageChecksum(receipt)]);
  }

  String? _savedUsageReceipt(Database journal, String table, List<Object?> identity) {
    final saved = journal.select('''SELECT raw_usage,checksum FROM $table
      WHERE archive_id=? AND request_id=? AND provider=? AND model=?''', identity);
    if (saved.isEmpty) return null;
    final stored = saved.single['raw_usage'];
    return stored is String && _screenUsageChecksum([...identity, stored]) == saved.single['checksum'] ? stored : null;
  }

  /// The Host proved this request never left preflight. Keep its observed
  /// receipt and release the reservation in one primary transaction.
  void recordUnsentUsage(String id, Map<String, Object?> usage) => _transaction(() {
    _recordUnsentUsage(_request(id), usage);
  });

  void _recordUnsentUsage(Row row, Map<String, Object?> usage) {
    if (row['sent_at_ms'] != null || (row['state'] == 'released' && row['terminal'] != 'not_sent')) throw _conflict;
    // Startup can release an unsent reservation before its journal is read.
    // The Host proof also owns the usage, with no inferred dispatch timestamp.
    _storeUsage(row, usage);
    if (row['state'] != 'released') {
      _db.execute("UPDATE memory_requests SET state='released',terminal='not_sent' WHERE id=?", [row['id']]);
    }
  }

  void retryDeferredScreenUsage() {
    _withScreenUsageJournal(create: false, (journal) {
      final archiveId = archive['id']! as String;
      final tables = journal.select("SELECT name FROM sqlite_master WHERE type='table'").map((row) => row['name']).toSet();
      final disputed = <String>{};
      for (final table in ['receipts', 'confirmed_receipts', 'unsent_receipts']) {
        if (tables.contains(table)) {
          _replayScreenUsage(journal, table, archiveId, disputed, hasUnsentProofs: tables.contains('unsent_receipts'));
        }
      }
    });
    if (_originalRecoveryFailure != null) _recoverDeferredOriginals();
  }

  void _replayScreenUsage(Database journal, String table, String archiveId, Set<String> disputed, {required bool hasUnsentProofs}) {
    for (final saved in journal.select('SELECT * FROM $table WHERE archive_id=?', [archiveId])) {
      final binding = [
        saved['archive_id'],
        saved['request_id'],
        saved['provider'],
        saved['model'],
        saved['raw_usage'],
      ];
      if (binding.any((value) => value is! String) || _screenUsageChecksum(binding) != saved['checksum']) continue;
      final requestId = saved['request_id'] as String;
      if (table == 'unsent_receipts' && disputed.contains(requestId)) continue;
      final payload = jsonDecode(saved['raw_usage'] as String);
      // Earlier journals contain only the provider receipt. Only an observed
      // Host dispatch frame supplies a send time alongside that receipt.
      final (observedSentAtMs, notSent, usage) = switch (payload) {
        [final int at, final Map<String, Object?> usage] => (at, false, usage),
        [false, final Map<String, Object?> usage] when table == 'unsent_receipts' => (null, true, usage),
        final Map<String, Object?> usage => (null, false, usage),
        _ => (null, false, null),
      };
      if (usage == null) continue;
      final terminal = usage['terminal'];
      if (terminal is! String || (usage['usage_semantics'] != null && usage['usage_semantics'] is! String)) continue;
      var retain = false;
      _transaction(() {
        final rows = _db.select(
          "SELECT * FROM memory_requests WHERE id=? AND category='chat' AND provider=? AND model=?",
          [saved['request_id'], saved['provider'], saved['model']],
        );
        if (rows.isEmpty) return;
        final row = rows.single;
        if (row['raw_usage'] != null && !_sameReceiptPayload(row['raw_usage'], usage)) {
          // A legacy reader may already have consumed the bare receipt. Keep
          // the contradictory proof for an unresolved request.
          retain = notSent && row['sent_at_ms'] == null && row['state'] != 'released';
          return;
        }
        if (notSent) {
          // A request already settled another way keeps that terminal; the
          // proof is no longer needed and must not stop the archive opening.
          if (row['sent_at_ms'] == null && (row['state'] != 'released' || row['terminal'] == 'not_sent')) {
            _recordUnsentUsage(row, usage);
          }
          return;
        }
        if (row['state'] == 'released' || (row['sent_at_ms'] == null && row['uncertain_at_ms'] == null)) {
          // An unsent reservation cannot take an ordinary usage receipt alone.
          // Pair it with its durable proof before discarding the first provider bytes.
          if (table == 'receipts' && hasUnsentProofs && row['raw_usage'] == null && row['sent_at_ms'] == null &&
              (row['state'] == 'reserved' || row['terminal'] == 'not_sent')) {
            final proof = _savedUsageReceipt(journal, 'unsent_receipts', binding.sublist(0, 4));
            if (_sameReceiptPayload(proof, [false, usage])) {
              _recordUnsentUsage(row, usage);
            } else if (proof != null) {
              // Older writers could pair different payloads. Keep both until
              // the request acquires a matching primary receipt.
              disputed.add(requestId);
              retain = true;
            }
          }
          return;
        }
        final interrupted = row['state'] == 'interrupted' && row['terminal'] == 'interrupted';
        if (row['terminal'] != null &&
            row['terminal'] != terminal &&
            !interrupted &&
            row['terminal'] != 'dispatch_unknown') {
          return;
        }
        _recordUsage(row, usage);
        if (observedSentAtMs != null && row['sent_at_ms'] == null && row['terminal'] == 'dispatch_unknown') {
          _db.execute("UPDATE memory_requests SET sent_at_ms=?,state='finished',terminal=? WHERE id=?", [
            observedSentAtMs, terminal, row['id'],
          ]);
        } else if (row['sent_at_ms'] != null && (row['terminal'] == null || interrupted)) {
          _db.execute("UPDATE memory_requests SET state='finished',terminal=? WHERE id=?", [terminal, row['id']]);
        }
      });
      if (retain) continue;
      // A crash between these two commits can only replay the same receipt.
      journal.execute('DELETE FROM $table WHERE archive_id=? AND request_id=? AND raw_usage=?', [
        archiveId,
        saved['request_id'],
        saved['raw_usage'],
      ]);
    }
  }

  // Create all three legacy tables and their order triggers before the first
  // new receipt commits. A downgraded writer may then insert a different kind
  // with its existing schema and still obtain the next journal position.
  void _prepareOriginalReceiptOrder(Database journal) {
    journal.execute('''CREATE TABLE IF NOT EXISTS shown_screen_lines (
      archive_id TEXT NOT NULL, source_id TEXT NOT NULL, cutoff INTEGER NOT NULL,
      session_id TEXT NOT NULL, character_id TEXT, host_key TEXT, words TEXT NOT NULL,
      said_at INTEGER NOT NULL, offset_minutes INTEGER NOT NULL, saw TEXT, app_label TEXT,
      checksum TEXT NOT NULL, PRIMARY KEY(archive_id,source_id)
    );
    CREATE TABLE IF NOT EXISTS completed_chat_replies (
      archive_id TEXT NOT NULL, request_id TEXT NOT NULL, source_id TEXT NOT NULL, source_rev INTEGER NOT NULL,
      control_revision INTEGER NOT NULL, words TEXT NOT NULL, said_at INTEGER NOT NULL, offset_minutes INTEGER NOT NULL,
      checksum TEXT NOT NULL, PRIMARY KEY(archive_id, request_id)
    );
    CREATE TABLE IF NOT EXISTS confirmed_host_replies (
      archive_id TEXT NOT NULL, source_id TEXT NOT NULL, request_id TEXT NOT NULL, source_rev INTEGER NOT NULL,
      control_revision INTEGER NOT NULL, words TEXT NOT NULL, said_at INTEGER NOT NULL, offset_minutes INTEGER NOT NULL,
      checksum TEXT NOT NULL, PRIMARY KEY(archive_id, source_id, request_id)
    );
    CREATE TABLE IF NOT EXISTS original_receipt_order (
      receipt_table TEXT NOT NULL, slot INTEGER NOT NULL, UNIQUE(receipt_table,slot)
    )''');
    for (final table in ['shown_screen_lines', 'completed_chat_replies', 'confirmed_host_replies']) {
      // INSERT OR IGNORE retains the original position. An older consumer
      // deleting a receipt also frees its position before rowid reuse.
      journal.execute('''CREATE TRIGGER IF NOT EXISTS ${table}_record_order AFTER INSERT ON $table BEGIN
        INSERT INTO original_receipt_order(receipt_table,slot) VALUES('$table',NEW.rowid);
      END;
      CREATE TRIGGER IF NOT EXISTS ${table}_discard_order AFTER DELETE ON $table BEGIN
        DELETE FROM original_receipt_order WHERE receipt_table='$table' AND slot=OLD.rowid;
      END''');
    }
  }

  bool _withScreenUsageJournal(void Function(Database) action, {
    required bool create, bool ifMissing = false, bool waitForLock = true, void Function(SqliteException)? onFailure,
  }) {
    if (_mainFile.isEmpty) return ifMissing;
    final path = '$_mainFile.screen-usage.sqlite';
    if (!create && !File(path).existsSync()) {
      if (!ifMissing) return false;
      // A hidden parent also makes existsSync return false. A settled receipt
      // is known to be gone only when opening the file confirms that.
      try {
        File(path).openSync().closeSync();
      } on PathNotFoundException {
        return true;
      }
    }
    Database? journal;
    try {
      journal = sqlite3.open(path, mode: create ? OpenMode.readWriteCreate : OpenMode.readWrite);
      journal.execute(!waitForLock || _pollingRecoveryJournal ? 'PRAGMA busy_timeout=0' : 'PRAGMA busy_timeout=1000');
      action(journal);
      return true;
    } on SqliteException catch (error) {
      onFailure?.call(error);
      // The live owner still has its receipt. An existing durable entry
      // survives an unavailable archive or journal for the next local retry.
      return false;
    } finally {
      journal?.close();
    }
  }
}

String _screenUsageChecksum(List<Object?> receipt) => sha256.convert(utf8.encode(jsonEncode(receipt))).toString();
