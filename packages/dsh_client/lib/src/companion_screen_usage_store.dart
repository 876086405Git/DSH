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
  }) {
    return _withScreenUsageJournal(create: true, (journal) {
      journal.execute('''CREATE TABLE IF NOT EXISTS receipts (
        archive_id TEXT NOT NULL, request_id TEXT NOT NULL, provider TEXT NOT NULL,
        model TEXT NOT NULL, raw_usage TEXT NOT NULL, checksum TEXT NOT NULL, PRIMARY KEY(archive_id, request_id)
      )''');
      final receipt = [archiveId, requestId, provider, model, jsonEncode(usage)];
      journal.execute('INSERT OR IGNORE INTO receipts VALUES(?,?,?,?,?,?)', [
        ...receipt,
        _screenUsageChecksum(receipt),
      ]);
    });
  }

  void retryDeferredScreenUsage() {
    _withScreenUsageJournal(create: false, (journal) {
      final archiveId = archive['id'];
      for (final saved in journal.select('SELECT * FROM receipts WHERE archive_id=?', [archiveId])) {
        final binding = [
          saved['archive_id'],
          saved['request_id'],
          saved['provider'],
          saved['model'],
          saved['raw_usage'],
        ];
        if (binding.any((value) => value is! String) || _screenUsageChecksum(binding) != saved['checksum']) continue;
        final usage = jsonDecode(saved['raw_usage'] as String) as Map<String, Object?>;
        final terminal = usage['terminal'];
        if (terminal is! String || (usage['usage_semantics'] != null && usage['usage_semantics'] is! String)) continue;
        _transaction(() {
          final rows = _db.select(
            "SELECT * FROM memory_requests WHERE id=? AND category='chat' AND provider=? AND model=?",
            [saved['request_id'], saved['provider'], saved['model']],
          );
          if (rows.isEmpty) return;
          final row = rows.single;
          if (row['state'] == 'released' || (row['sent_at_ms'] == null && row['uncertain_at_ms'] == null)) return;
          if (row['raw_usage'] != null && row['raw_usage'] != saved['raw_usage']) return;
          final interrupted = row['state'] == 'interrupted' && row['terminal'] == 'interrupted';
          if (row['terminal'] != null &&
              row['terminal'] != terminal &&
              !interrupted &&
              row['terminal'] != 'dispatch_unknown') {
            return;
          }
          _recordUsage(row, usage);
          if (row['sent_at_ms'] != null && (row['terminal'] == null || interrupted)) {
            _db.execute("UPDATE memory_requests SET state='finished',terminal=? WHERE id=?", [terminal, row['id']]);
          }
        });
        // A crash between these two commits can only replay the same receipt.
        journal.execute('DELETE FROM receipts WHERE archive_id=? AND request_id=? AND raw_usage=?', [
          archiveId,
          saved['request_id'],
          saved['raw_usage'],
        ]);
      }
    });
  }

  bool _withScreenUsageJournal(void Function(Database) action, {required bool create}) {
    if (_mainFile.isEmpty) return false;
    final path = '$_mainFile.screen-usage.sqlite';
    if (!create && !File(path).existsSync()) return false;
    Database? journal;
    try {
      journal = sqlite3.open(path, mode: create ? OpenMode.readWriteCreate : OpenMode.readWrite);
      journal.execute('PRAGMA busy_timeout=1000');
      action(journal);
      return true;
    } on SqliteException {
      // The live owner still has its receipt. An existing durable entry
      // survives an unavailable archive or journal for the next local retry.
      return false;
    } finally {
      journal?.close();
    }
  }
}

String _screenUsageChecksum(List<Object?> receipt) => sha256.convert(utf8.encode(jsonEncode(receipt))).toString();
