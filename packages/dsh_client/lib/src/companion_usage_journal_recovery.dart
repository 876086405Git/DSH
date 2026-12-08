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
({Database? probe, bool otherHandle}) _claimDamagedJournal(String path) {
  Database? probe;
  var otherHandle = false;
  try {
    probe = sqlite3.open(path, mode: OpenMode.readWrite, vfs: 'unix-excl');
    probe.config.setIntConfig(_noCheckpointOnClose, 1);
    probe.select('SELECT count(*) FROM sqlite_schema');
  } on SqliteException catch (error) {
    if (probe != null && _damagedUsagePage(error)) {
      final handles = _journalHandleCount(path);
      if (handles == 1) return (probe: probe, otherHandle: false);
      otherHandle = handles != null && handles > 1;
    }
  }
  probe?.close();
  return (probe: null, otherHandle: otherHandle);
}

(String, String)? _journalDescriptorIdentity(String process, Link fd) {
  final slot = fd.path.substring(fd.path.lastIndexOf('/') + 1);
  final info = File('$process/fdinfo/$slot').readAsLinesSync();
  final inode = info.where((line) => line.startsWith('ino:')).firstOrNull?.substring(4).trim();
  final mount = info.where((line) => line.startsWith('mnt_id:')).firstOrNull?.substring(7).trim();
  if (inode == null || mount == null) {
    return null;
  }
  final entry = File('$process/mountinfo').readAsLinesSync().where((line) => line.startsWith('$mount ')).firstOrNull;
  return entry == null ? null : (entry.split(' ')[2], inode);
}

(String, String)? _openJournalIdentity(String process, List<FileSystemEntity> handles, String target) {
  for (final fd in handles.whereType<Link>()) {
    try {
      if (fd.targetSync() == target) return _journalDescriptorIdentity(process, fd);
    } on FileSystemException {
      continue;
    }
  }
  return null;
}

int? _journalHandleCount(String path) {
  final unixProc = Platform.isLinux || Platform.isAndroid || Platform.operatingSystem == 'ohos';
  final handles = Directory(unixProc ? '/proc/self/fd' : '/dev/fd');
  try {
    final target = File(path).resolveSymbolicLinksSync();
    var matches = 0;
    var incomplete = false;
    final entries = handles.listSync(followLinks: false);
    (String, String)? ownId;
    for (final handle in entries) {
      try {
        final name = handle is Link ? handle.targetSync() : handle.path;
        final bool sameFile;
        if (unixProc && handle is Link && name.endsWith(' (deleted)')) {
          ownId ??= _openJournalIdentity('/proc/self', entries, target);
          sameFile = ownId != null && _journalDescriptorIdentity('/proc/self', handle) == ownId;
        } else {
          sameFile = name.startsWith('/') && (name == target || FileSystemEntity.identicalSync(name, target));
        }
        if (sameFile && ++matches > 1) return matches;
      } on PathNotFoundException {
        // The enumeration itself can have already closed its directory handle.
        continue;
      } on FileSystemException {
        // Other entries can still prove that a second reader is present.
        incomplete = true;
      }
    }
    return incomplete ? null : matches;
  } on FileSystemException {
    return null;
  }
}

// An idle SQLite connection holds no transaction lock. On Linux its open
// descriptor still names the original inode even after an exclusive probe succeeds.
bool _linuxPeerHoldsJournal(String path) {
  final String target, self;
  final List<FileSystemEntity> processes, ownHandles;
  try {
    target = File(path).resolveSymbolicLinksSync();
    self = Directory('/proc/self').resolveSymbolicLinksSync();
    processes = Directory('/proc').listSync(followLinks: false);
    ownHandles = Directory('$self/fd').listSync(followLinks: false);
  } on FileSystemException {
    return false;
  }
  // An unlinked hard link has no usable name. Compare the device and inode
  // reported for the descriptors without opening the SQLite file again.
  final ownId = _openJournalIdentity(self, ownHandles, target);
  for (final process in processes.whereType<Directory>()) {
    if (process.path == self || int.tryParse(process.path.substring('/proc/'.length)) == null) {
      continue;
    }
    try {
      for (final fd in Directory('${process.path}/fd').listSync(followLinks: false).whereType<Link>()) {
        try {
          final name = fd.targetSync();
          if (name.endsWith(' (deleted)')) {
            if (ownId != null && _journalDescriptorIdentity(process.path, fd) == ownId) return true;
            continue;
          }
          if (name == target || (name.startsWith('/') && FileSystemEntity.identicalSync(name, target))) {
            return true;
          }
        } on FileSystemException {
          // The descriptor closed or became inaccessible after the listing.
        }
      }
    } on FileSystemException {
      // Kernel threads and processes outside this user's view may not expose fds.
    }
  }
  return false;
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
  final slots = <int>{};
  bool scan(String sql) {
    PreparedStatement? statement;
    try {
      statement = journal.prepare(sql);
      final cursor = statement.selectCursor();
      while (cursor.moveNext()) {
        slots.add(cursor.current.values.single as int);
      }
      return true;
    } on SqliteException catch (error) {
      if (!_damagedUsagePage(error)) rethrow;
      return false;
    } finally {
      statement?.close();
    }
  }

  final tableSlots = 'SELECT rowid FROM $table NOT INDEXED ORDER BY rowid';
  if (!scan(tableSlots)) {
    // A leaf can stop a walk before its readable suffix. The key index has
    // a different physical order; sorting it by rowid in SQL would buffer
    // all keys and lose even its readable prefix on a later error.
    scan('$tableSlots DESC');
    try {
      final keys = journal.select("SELECT name FROM pragma_index_list(?) WHERE origin IN ('pk','u')", [table]);
      String quote(String name) => '"${name.replaceAll('"', '""')}"';
      for (final key in keys) {
        final name = key['name'] as String;
        final indexed = 'SELECT rowid FROM $table INDEXED BY ${quote(name)}';
        if (scan(indexed)) break;
        final columns = journal.select('SELECT name FROM pragma_index_info(?) ORDER BY seqno', [name]);
        if (columns.isNotEmpty && columns.every((row) => row['name'] is String)) {
          final reversed = columns.map((row) => '${quote(row['name'] as String)} DESC').join(',');
          scan('$indexed ORDER BY $reversed');
        }
      }
    } on SqliteException catch (error) {
      if (!_damagedUsagePage(error)) rethrow;
    }
  }

  // Replay proven slots in journal order, regardless of which walk found them.
  // Never probe the integer distances between unrelated rowids.
  for (final slot in slots.toList()..sort()) {
    try {
      final rows = journal.select('SELECT $columns FROM $table NOT INDEXED WHERE rowid=?', [slot]);
      if (rows.isNotEmpty) yield rows.single;
    } on SqliteException catch (error) {
      if (!_damagedUsagePage(error)) rethrow;
    }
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
