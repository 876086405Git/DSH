part of 'companion_memory_store.dart';

/// A healthy writer opens the actual journal first. Once recovery has created
/// its guard, keep a shared SQLite lock until that journal handle is closed.
/// This also covers the gap where Windows requires the probe to be closed.
Database? _usageWriterGuard(String path) {
  final guardPath = '$path.recovery-lock';
  if (!File(guardPath).existsSync()) return null;
  final guard = sqlite3.open(guardPath, mode: OpenMode.readOnly);
  try {
    guard.execute('BEGIN');
    guard.select('SELECT count(*) FROM sqlite_schema');
    return guard;
  } on Object {
    guard.close();
    rethrow;
  }
}

bool _damagedUsagePage(SqliteException error) =>
    error.resultCode == SqlError.SQLITE_CORRUPT || error.resultCode == SqlError.SQLITE_NOTADB;

// SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE keeps SQLite from discarding a committed
// WAL when the last handle closes on a database with an unreadable header.
const _noCheckpointOnClose = 1006;

// unix-excl locks the database at the first read, before SQLite parses a
// malformed header. POSIX process locks still permit another local connection.
Database? _claimDamagedJournal(String path) {
  Database? probe;
  try {
    probe = sqlite3.open(path, mode: OpenMode.readWrite, vfs: 'unix-excl');
    probe.config.setIntConfig(_noCheckpointOnClose, 1);
    probe.select('SELECT count(*) FROM sqlite_schema');
  } on SqliteException catch (error) {
    if (probe != null && _damagedUsagePage(error) && _onlyJournalHandle(path)) {
      return probe;
    }
  }
  probe?.close();
  return null;
}

bool _onlyJournalHandle(String path) {
  final unixProc = Platform.isLinux || Platform.isAndroid || Platform.operatingSystem == 'ohos';
  final handles = Directory(unixProc ? '/proc/self/fd' : '/dev/fd');
  try {
    final target = File(path).resolveSymbolicLinksSync();
    var matches = 0;
    for (final handle in handles.listSync(followLinks: false)) {
      try {
        final name = handle is Link ? handle.targetSync() : handle.path;
        if (name.startsWith('/') && (name == target || FileSystemEntity.identicalSync(name, target))) {
          if (++matches > 1) return false;
        }
      } on PathNotFoundException {
        // The enumeration itself can have already closed its directory handle.
        continue;
      }
    }
    return matches == 1;
  } on FileSystemException {
    return false;
  }
}

typedef _JournalUsage = ({Map<String, Object?> usage, int? sentAt, bool notSent});

_JournalUsage? _journalUsage(String table, Row row) {
  final maintenance = table == 'maintenance_receipts' || table == 'maintenance_unsent_receipts';
  final wording = table == 'wording_receipts';
  final fields = [
    row['archive_id'], if (maintenance) row['turn_id'], row['request_id'], if (wording) row['batch_id'],
    row['provider'], row['model'], row['raw_usage'],
  ];
  if (fields.any((value) => value is! String)) return null;
  final at = wording ? row['sent_at_ms'] : maintenance ? row['observed_sent_at_ms'] : null;
  if (at != null && at is! int) return null;
  if (_screenUsageChecksum([...fields, if (wording || maintenance) at, if (table == 'maintenance_unsent_receipts') false])
      != row['checksum']) {
    return null;
  }
  Object? payload;
  try {
    payload = jsonDecode(row['raw_usage'] as String);
  } on FormatException {
    return null;
  }
  final (sentAt, notSent, usage) = switch (payload) {
    [final int sent, final Map<String, Object?> usage] when !maintenance && !wording => (sent, false, usage),
    [false, final Map<String, Object?> usage] when table == 'unsent_receipts' => (null, true, usage),
    final Map<String, Object?> usage => (at as int?, false, usage),
    _ => (null, false, null),
  };
  if (usage == null || usage['terminal'] is! String ||
      (usage['usage_semantics'] != null && usage['usage_semantics'] is! String)) {
    return null;
  }
  return (usage: usage, sentAt: sentAt, notSent: notSent);
}

({String id, Map<String, Object?> snapshot, int? observed})? _journalHostUsage(Row saved, {required bool timed}) {
  final archive = saved['archive_id'], id = saved['delivery_id'], raw = saved['snapshot'];
  final observed = timed ? saved['observed_at_ms'] : null;
  if (archive is! String || id is! String || raw is! String ||
      timed && (observed is! int || observed < 0 || observed > 8640000000000000) ||
      _screenUsageChecksum([archive, id, raw, ?observed]) != saved['checksum']) {
    return null;
  }
  try {
    final snapshot = jsonDecode(raw);
    if (snapshot is! Map<String, Object?>) return null;
    final decoded = CompanionChatUsageSnapshot.fromJson(snapshot);
    if (decoded.binding != null && decoded.binding!.archiveId != archive) return null;
    return (id: id, snapshot: snapshot, observed: observed as int?);
  } on FormatException {
    return null;
  } on DshProtocolException {
    return null;
  }
}

/// Fetch by rowid so an unreadable overflow chain in one body cannot conceal
/// a sibling row whose complete receipt is still retrievable.
Iterable<Row> _readableUsageRows(Database journal, String table, {bool includeSlot = false}) sync* {
  final columns = includeSlot ? 'rowid AS receipt_slot,*' : '*';
  try {
    ResultSet slots;
    try {
      slots = journal.select('SELECT rowid FROM $table NOT INDEXED ORDER BY rowid');
    } on SqliteException catch (error) {
      if (!_damagedUsagePage(error)) rethrow;
      // The primary-key index carries the same rowids in an independent tree.
      final key = journal.select("SELECT name FROM pragma_index_list(?) WHERE origin='pk'", [table]).firstOrNull;
      if (key == null) return;
      final name = (key['name'] as String).replaceAll('"', '""');
      slots = journal.select('SELECT rowid FROM $table INDEXED BY "$name" ORDER BY rowid');
    }
    for (final slot in slots) {
      try {
        final rows = journal.select('SELECT $columns FROM $table NOT INDEXED WHERE rowid=?', [slot.values.single]);
        if (rows.isNotEmpty) yield rows.single;
      } on SqliteException catch (error) {
        if (!_damagedUsagePage(error)) rethrow;
      }
    }
  } on SqliteException catch (error) {
    if (!_damagedUsagePage(error)) rethrow;
  }
}

// A broken receipt-table index does not invalidate a separately stored order.
// An unreadable or duplicated mapping cannot prove a position.
Map<(String, int), int?> _readOriginalSequences(Database journal) {
  final result = <(String, int), int?>{};
  for (final row in _readableUsageRows(journal, 'original_receipt_order', includeSlot: true)) {
    final table = row['receipt_table'], slot = row['slot'];
    if (table is String && slot is int) {
      result.update((table, slot), (_) => null, ifAbsent: () => row['receipt_slot'] as int);
    }
  }
  return result;
}

Iterable<Row> _usageReceiptsForArchive(Database journal, String table, Object? archive) {
  try {
    return journal.select('SELECT * FROM $table WHERE archive_id=?', [archive]);
  } on SqliteException catch (error) {
    if (!_damagedUsagePage(error)) rethrow;
    return _readableUsageRows(journal, table).where((row) => row['archive_id'] == archive);
  }
}

bool _hasVerifiedUsageRow(Database journal, String table, String archive, Set<(String, Object?)> imported) =>
    _readableUsageRows(journal, table)
        .where((row) => row['archive_id'] == archive && !imported.contains((table, row['checksum'])))
        .any((row) => table == 'host_chat_snapshots' || table == 'observed_host_usage'
        ? _journalHostUsage(row, timed: table == 'observed_host_usage') != null
        : _journalUsage(table, row) != null);

typedef _JournalReply = ({String input, String request, int rev, int control, String words, int at, int offset});

_JournalReply? _journalReply(Row row, {required bool host}) {
  final input = row['source_id'], request = row['request_id'];
  final fields = [row['archive_id'], if (host) ...[input, request] else ...[request, input],
    row['source_rev'], row['control_revision'], row['words'], row['said_at'], row['offset_minutes']];
  if (fields case [String _, String _, String _, final int rev, final int control, final String words,
      final int at, final int offset] when _screenUsageChecksum(fields) == row['checksum']) {
    return (input: input as String, request: request as String, rev: rev, control: control, words: words, at: at, offset: offset);
  }
  return null;
}

bool _recoverableReply(_JournalReply reply) =>
    reply.at >= 0 && reply.at <= 8640000000000000 && _recoverableOriginalText(reply.words);

({CompanionShownScreenLine line, int grant})? _journalShownLine(Row row) {
  final fields = [row['archive_id'], row['source_id'], row['cutoff'], row['session_id'], row['character_id'],
    row['host_key'], row['words'], row['said_at'], row['offset_minutes'], row['saw'], row['app_label']];
  final checksum = row['checksum'];
  if (fields case [final String archive, final String id, final int cutoff, final String session, final String? role,
      final String? host, final String words, final int at, final int offset, final String? saw,
      final String? label] when id.startsWith('screen:') && checksum is String) {
    final parts = checksum.split(':');
    final grant = parts.length == 3 && parts.first == 'v2' ? int.tryParse(parts[1]) : null;
    // A legacy digest proves the original words, with no permission to extract them.
    final digest = grant == null ? _screenUsageChecksum(fields) : 'v2:$grant:${_screenUsageChecksum([...fields, grant])}';
    if (checksum == digest) {
      return (line: (history: (id: archive, cutoff: cutoff), id: id, sessionId: session, characterId: role,
        hostKey: host, words: words, saidAtUtc: at, offsetMinutes: offset, saw: saw, appLabel: label), grant: grant ?? -1);
    }
  }
  return null;
}

bool _hasVerifiedOriginal(Database journal, String table, String archive, Set<(String, Object?)> consumed) =>
    _readableUsageRows(journal, table).any((row) => row['archive_id'] == archive &&
        !consumed.contains((table, row['checksum'])) && _verifiedOriginalRow(table, row));

bool _verifiedOriginalRow(String table, Row row) {
  if (table != 'shown_screen_lines') {
    final reply = _journalReply(row, host: table == 'confirmed_host_replies');
    return reply != null && _recoverableReply(reply);
  }
  final receipt = _journalShownLine(row);
  if (receipt == null) return false;
  final line = receipt.line;
  return line.sessionId.trim().isNotEmpty && line.saidAtUtc >= 0 && line.saidAtUtc <= 8640000000000000 &&
      (line.hostKey == null || line.hostKey!.isNotEmpty && line.hostKey!.trim() == line.hostKey) &&
      (line.saw == null || line.saw!.trim() == line.saw && line.saw!.runes.length <= 20 && _recoverableOriginalText(line.saw!)) &&
      (line.appLabel == null || _recoverableOriginalText(line.appLabel!)) && _recoverableOriginalText(line.words);
}

bool _recoverableOriginalText(String text) {
  try {
    _messageText(text);
    return true;
  } on DshRemoteException {
    return false;
  }
}
