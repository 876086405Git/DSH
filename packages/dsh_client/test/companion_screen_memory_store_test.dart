import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

/// Windows SQLite handles do not share delete access. On Linux the same
/// condition can be checked against the SQLite file descriptors in this process.
class _JournalWithoutDeleteSharing implements File {
  _JournalWithoutDeleteSharing(this.file, {this.beforeRename});
  final File file;
  final void Function()? beforeRename;

  @override
  String get path => file.path;

  @override
  bool existsSync() => file.existsSync();

  @override
  String resolveSymbolicLinksSync() => file.resolveSymbolicLinksSync();

  @override
  File renameSync(String newPath) {
    beforeRename?.call();
    if (Platform.isLinux) {
      for (final link in Directory('/proc/self/fd').listSync(followLinks: false).whereType<Link>()) {
        String target;
        try {
          target = link.targetSync();
        } on FileSystemException {
          continue;
        }
        if (target == path) {
          throw FileSystemException('A live handle does not share delete access', path, const OSError('Sharing violation', 32));
        }
      }
    }
    return file.renameSync(newPath);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AppearingUsageJournal implements File {
  _AppearingUsageJournal(this.file);
  final File file;
  Database? peer;
  int rawOpens = 0;

  void appear() {
    peer ??= sqlite3.open(file.path)
      ..execute('CREATE TABLE peer_receipt(id INTEGER)')
      ..execute('BEGIN IMMEDIATE');
  }

  @override
  bool existsSync() {
    final existed = file.existsSync();
    if (!existed) appear();
    return existed;
  }

  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) {
    rawOpens++;
    return file.openSync(mode: mode);
  }

  @override
  DateTime lastModifiedSync() => file.lastModifiedSync();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<int> _finishIdleJournalReader(Process reader, {Duration grace = const Duration(seconds: 10)}) async {
  await reader.stdin.close();
  return reader.exitCode.timeout(grace, onTimeout: () {
    reader.kill(ProcessSignal.sigkill);
    return reader.exitCode;
  });
}

void main() {
  test('idle journal reader teardown reaps a child that does not react to stdin EOF', () async {
    final reader = await Process.start('sleep', ['120']);
    try {
      expect(await _finishIdleJournalReader(reader, grace: const Duration(milliseconds: 50)), -ProcessSignal.sigkill.signalNumber);
      expect(reader.kill(ProcessSignal.sigkill), isFalse);
    } finally {
      reader.kill(ProcessSignal.sigkill);
      await reader.exitCode;
    }
  }, skip: Platform.isLinux ? false : 'Uses Linux child process exit status');

  late Directory directory;
  late Database database;
  late CompanionMemoryStore store;
  late String character;
  var now = 0, serial = 0;

  void open({bool screenMemoryEnabled = true, String Function()? createId}) {
    database = sqlite3.open('${directory.path}/memory.sqlite');
    store = CompanionMemoryStore(
      database,
      nowMilliseconds: () => now,
      createId: createId ?? () => 'memory-${++serial}',
      screenMemoryEnabled: screenMemoryEnabled,
    );
  }

  MemoryRow say(
    String id,
    String text, {
    String role = 'assistant',
    String session = 'light:screen',
    int offset = 480,
    String? sourceHostKey,
  }) => store.submitMessage(
    id: id,
    sessionId: session,
    sourceHostKey: sourceHostKey,
    role: role,
    text: text,
    saidAtUtc: now,
    offsetMinutes: offset,
    characterId: character,
  );

  MemoryRow claim({String kind = 'extract'}) => store.nextAgentMaintenance(
    kind: kind,
    offsetMinutes: 0,
    estimateTokens: (text) => (text.runes.length / 4).ceil(),
    forceTail: true,
  )!;

  MemoryRow begin(MemoryRow parent, {String? role}) =>
      store.beginAgentMaintenance(
        kind: parent['kind']! as String,
        claimId: parent['id']! as String,
        characterId: role,
      );

  CompanionAgentMemoryResult write(
    MemoryRow turn,
    String call,
    String tool,
    MemoryRow input,
  ) => store.applyAgentMemoryTool(
    turnId: turn['id']! as String,
    callId: call,
    toolName: tool,
    input: input,
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'companion-screen-memory-',
    );
    now = DateTime.utc(2026, 12, 1, 15, 30).millisecondsSinceEpoch;
    serial = 0;
    open();
    character =
        store.ensureCompanionCharacter(sourceKey: 'local:whale')['id']!
            as String;
  });

  tearDown(() async {
    store.close();
    await directory.delete(recursive: true);
  });

  CompanionShownScreenLine shownLine(String id, {String words = '灯是蓝色的。'}) => (
    history: (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int),
    id: id, sessionId: 'light:screen', characterId: character, hostKey: null,
    words: words, saidAtUtc: now, offsetMinutes: 0, saw: null, appLabel: null,
  );

  void deferScreen(String id) => expect(store.deferShownScreenOriginal(shownLine(id)), isTrue);

  void Function() damageUsagePage(String path, String table) {
    final journal = sqlite3.open(path);
    final root = journal.select('SELECT rootpage FROM sqlite_schema WHERE name=?', [table]).single['rootpage'] as int;
    final pageSize = journal.select('PRAGMA page_size').single.values.single as int;
    journal.close();
    final bytes = File(path).readAsBytesSync();
    final pageStart = (root - 1) * pageSize;
    final header = bytes[pageStart];
    void writeHeader(int value) {
      final file = File(path).openSync(mode: FileMode.writeOnlyAppend);
      try {
        file.setPositionSync(pageStart);
        file.writeByteSync(value);
      } finally {
        file.closeSync();
      }
    }
    writeHeader(0xa5);
    return () => writeHeader(header);
  }

  for (final access in ['original', 'removed hard link', 'different file', 'deleted name collides']) {
    test('a damaged journal respects an idle Linux reader: $access', () async {
      deferScreen('screen::earlier');
      final path = '${store.databasePath}.screen-usage.sqlite';
      damageUsagePage(path, 'sqlite_autoindex_shown_screen_lines_1');
      final other = Directory('${directory.path}/peer')..createSync();
      final alias = '${other.path}/${File(path).uri.pathSegments.last}';
      if (access == 'removed hard link') {
        expect((await Process.run('ln', [path, alias])).exitCode, 0);
      } else if (access == 'different file' || access == 'deleted name collides') {
        File(path).copySync(alias);
      }
      final sameFile = access == 'original' || access == 'removed hard link';
      final peer = await Process.start(Platform.resolvedExecutable,
          ['run', 'test/support/idle_journal_reader.dart', access == 'original' ? path : alias]);
      final diagnostics = peer.stderr.transform(utf8.decoder).join();
      try {
        final lines = peer.stdout.transform(utf8.decoder).transform(const LineSplitter());
        expect(await lines.first.timeout(const Duration(seconds: 20)), 'ready');
        if (access == 'removed hard link' || access == 'deleted name collides') {
          File(alias).deleteSync();
          if (access == 'deleted name collides') {
            // procfs appends this suffix to the unrelated file that the peer still has open.
            expect((await Process.run('ln', [path, '$alias (deleted)'])).exitCode, 0);
          }
        }
        expect(store.deferShownScreenOriginal(shownLine('screen::next')), isFalse);
        expect(File(path).existsSync(), sameFile);
        expect(directory.listSync().any((file) => file.path.contains('.unreadable-')), !sameFile);
      } finally {
        expect(await _finishIdleJournalReader(peer), 0, reason: await diagnostics);
      }
      if (sameFile) {
        expect(store.deferShownScreenOriginal(shownLine('screen::next')), isFalse);
      }
      expect(store.deferShownScreenOriginal(shownLine('screen::next')), isTrue);
      store.close();
      open();
      expect(store.messages().map((row) => row['id']), ['screen::earlier', 'screen::next']);
    }, skip: Platform.isLinux ? false : 'Uses Linux process file descriptors');
  }

  for (final table in ['completed_chat_replies', 'confirmed_host_replies']) {
    test('a failed $table write releases its damaged key for another reply', () {
      final question = say('question', '岸边有什么？', role: 'user');
      final control = store.archive['control_revision']! as int;
      final at = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
      final light = table == 'completed_chat_replies';
      String request(String name) {
        if (!light) return name;
        final id = store.reserveRequest(category: 'chat', provider: 'p', model: 'm', inputTokens: 1, outputTokens: 9)!;
        store.markRequestSent(id);
        return id;
      }
      final first = request('first'), next = request('next');
      bool save(String id, String words, int output) => light
          ? store.deferCompletedChatReply(source: question, requestId: id, controlRevision: control,
              text: words, saidAt: at, provider: 'p', model: 'm', usage: {'terminal': 'complete', 'output_tokens': output})
          : store.deferConfirmedHostReply(source: question, requestId: id, controlRevision: control, text: words, saidAt: at);

      expect(save(first, '河边亮着一盏灯。', 5), isTrue);
      final path = '${store.databasePath}.screen-usage.sqlite';
      final side = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
      try {
        final watch = Stopwatch()..start();
        expect(save(next, '水面上还有两只鸟。', 7), isFalse);
        expect(watch.elapsedMilliseconds, lessThan(800), reason: 'a busy side journal is reported without waiting');
      } finally {
        side.close();
      }
      final index = 'sqlite_autoindex_${table}_1';
      damageUsagePage(path, index);
      final probe = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        expect(() => probe.select('SELECT words FROM $table INDEXED BY $index WHERE archive_id=?', [store.archiveId]),
            throwsA(isA<SqliteException>().having((e) => e.resultCode, 'damaged key', SqlError.SQLITE_CORRUPT)));
        expect(probe.select('SELECT words FROM $table NOT INDEXED').single['words'], '河边亮着一盏灯。');
      } finally {
        probe.close();
      }
      const mainTimeout = 3000;
      database.execute('PRAGMA busy_timeout=$mainTimeout');
      final main = sqlite3.open(store.databasePath)..execute('BEGIN IMMEDIATE');
      try {
        final watch = Stopwatch()..start();
        expect(save(next, '水面上还有两只鸟。', 7), isFalse);
        expect(watch.elapsedMilliseconds, lessThan(mainTimeout ~/ 2), reason: 'repair can wait for the next attempt');
        expect(File(path).existsSync(), isTrue);
        expect(database.select('PRAGMA busy_timeout').single.values.single, mainTimeout);
      } finally {
        main.close();
      }
      expect(save(next, '水面上还有两只鸟。', 7), isFalse);
      expect(save(next, '水面上还有两只鸟。', 7), isTrue);
      for (var i = 0; i < 2; i++) {
        store.close();
        open();
        expect(store.messages().map((row) => (row['id'], row['text'])), [
          ('question', '岸边有什么？'), ('reply:question:$first', '河边亮着一盏灯。'), ('reply:question:$next', '水面上还有两只鸟。'),
        ]);
        if (light) {
          final counts = {for (final row in store.requests()) row['id']: row['output_tokens']};
          expect(counts, {first: 5, next: 7});
        }
      }
    });
  }

  for (final pendingDisplay in [false, true]) {
    test('a failed shown-line write releases its damaged index for the next attempt (pending display: $pendingDisplay)', () {
      deferScreen('screen::first');
      deferScreen('screen::second');
      final path = '${store.databasePath}.screen-usage.sqlite';
      const index = 'sqlite_autoindex_shown_screen_lines_1';
      damageUsagePage(path, index);
      final probe = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        expect(() => probe.select('SELECT words FROM shown_screen_lines INDEXED BY $index WHERE archive_id=?',
            [store.archiveId]), throwsA(isA<SqliteException>().having((e) => e.resultCode, 'index', SqlError.SQLITE_CORRUPT)));
        expect(probe.select('SELECT source_id FROM shown_screen_lines NOT INDEXED ORDER BY rowid')
            .map((row) => row['source_id']), ['screen::first', 'screen::second']);
      } finally {
        probe.close();
      }

      final pending = {'screen::second'};
      if (pendingDisplay) {
        store.keepPendingEarlierPhoneScreens(pending, () => pending);
      }
      final next = shownLine('screen::next', words: '灯转绿了。');
      expect(store.deferShownScreenOriginal(next), isFalse);
      if (pendingDisplay) {
        expect(store.messages().map((row) => row['id']), ['screen::first']);
        expect(File(path).existsSync(), isTrue);
        pending.clear();
        expect(store.deferShownScreenOriginal(next), isFalse);
      }
      expect(store.deferShownScreenOriginal(next), isTrue);
      store.close();
      open();
      expect(store.messages().map((row) => (row['id'], row['text'])), [
        ('screen::first', '灯是蓝色的。'), ('screen::second', '灯是蓝色的。'), ('screen::next', '灯转绿了。'),
      ]);
    });
  }

  test('a broken shown-line overflow preserves its readable sibling and the next original', () {
    final path = '${store.databasePath}.screen-usage.sqlite';
    expect(store.deferShownScreenOriginal(shownLine('screen::broken', words: '灯' * 24000)), isTrue);
    final sizeProbe = sqlite3.open(path, mode: OpenMode.readOnly);
    final size = sizeProbe.select('PRAGMA page_size').single.values.single as int;
    final pages = sizeProbe.select('PRAGMA page_count').single.values.single as int;
    sizeProbe.close();
    deferScreen('screen::sibling');
    final file = File(path).openSync(mode: FileMode.writeOnlyAppend);
    try {
      file.setPositionSync((pages - 2) * size);
      file.writeFromSync([0xff, 0xff, 0xff, 0xff]);
    } finally {
      file.closeSync();
    }
    final probe = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      expect(() => probe.select('SELECT words FROM shown_screen_lines WHERE rowid=1'),
          throwsA(isA<SqliteException>().having((e) => e.resultCode, 'overflow', SqlError.SQLITE_CORRUPT)));
      expect(probe.select('SELECT words FROM shown_screen_lines WHERE rowid=2').single['words'], '灯是蓝色的。');
    } finally {
      probe.close();
    }

    store.close();
    open();
    expect(store.messages().map((row) => row['id']), ['screen::sibling']);
    deferScreen('screen::next');
    store.close();
    open();
    expect(store.messages().map((row) => row['id']), ['screen::sibling', 'screen::next']);
  });

  for (final legacy in [false, true]) {
    test('damaged usage journal releases its own handle and respects a peer (legacy=$legacy)', () {
      final broken = File('${store.databasePath}.${legacy ? 'screen' : 'host'}-usage.sqlite');
      if (legacy) {
        broken.writeAsBytesSync(List.filled(1024, 0x51));
      } else {
        final db = sqlite3.open(broken.path);
        db.execute('CREATE TABLE previous(value)');
        db.close();
        final bytes = broken.readAsBytesSync()..[100] = 0;
        broken.writeAsBytesSync(bytes);
      }
      final original = broken.readAsBytesSync();
      final parent = Zone.current;
      void retry() {
        if (Platform.isLinux) {
          IOOverrides.runZoned(store.retryDeferredHostChatUsage, createFile: (path) {
            final file = parent.run(() => File(path));
            return path == broken.path ? _JournalWithoutDeleteSharing(file) : file;
          });
        } else {
          store.retryDeferredHostChatUsage();
        }
      }
      final peer = sqlite3.open(broken.path, mode: OpenMode.readOnly);
      try {
        expect(() => peer.select('SELECT name FROM sqlite_schema'), throwsA(isA<SqliteException>()));
        retry();
        expect(broken.readAsBytesSync(), original, reason: 'the peer still owns a handle');
        if (legacy && Platform.isLinux) {
          expect(store.hasPendingHostChatUsage, isTrue, reason: 'retry the unreadable header after its local reader closes');
        }
      } finally {
        peer.close();
      }
      retry();
      expect(broken.existsSync(), isFalse, reason: 'the isolation probe is the final live handle');
      final saved = directory.listSync().whereType<File>().where((f) => f.uri.pathSegments.last.startsWith('${broken.uri.pathSegments.last}.unreadable-'));
      expect(saved.single.readAsBytesSync(), original);
    }, skip: Platform.isWindows || Platform.isLinux ? false : 'Requires Windows delete sharing or Linux descriptor inspection');
  }

  for (final sameFile in [true, false]) {
    test('a removed alias identifies the local journal reader by file (same file: $sameFile)', () async {
      final journal = File('${store.databasePath}.screen-usage.sqlite')
        ..writeAsBytesSync(List.filled(1024, 0x51));
      final alias = File('${directory.path}/reader.sqlite');
      if (sameFile) {
        expect((await Process.run('ln', [journal.path, alias.path])).exitCode, 0);
      } else {
        journal.copySync(alias.path);
      }
      final reader = sqlite3.open(alias.path, mode: OpenMode.readOnly);
      try {
        alias.deleteSync();
        if (!sameFile) {
          // The kernel's display name for this unrelated descriptor now names the journal.
          expect((await Process.run('ln', [journal.path, '${alias.path} (deleted)'])).exitCode, 0);
        }
        store.retryDeferredHostChatUsage();
        expect(journal.existsSync(), sameFile);
        expect(store.hasPendingHostChatUsage, sameFile);
      } finally {
        reader.close();
      }
      store.retryDeferredHostChatUsage();
      expect(journal.existsSync(), isFalse);
      expect(store.hasPendingHostChatUsage, isFalse);
      final quarantined = directory.listSync().whereType<File>().where((file) =>
          file.uri.pathSegments.last.startsWith('${journal.uri.pathSegments.last}.unreadable-'));
      expect(quarantined.single.readAsBytesSync(), List.filled(1024, 0x51));
    }, skip: !Platform.isLinux);
  }

  test('an unlinked log leaves an idle reader of a damaged journal visible', () {
    final journal = File('${store.databasePath}.screen-usage.sqlite')..writeAsBytesSync(List.filled(1024, 0x51));
    final log = File('${directory.path}/old.log')..writeAsStringSync('old');
    final logReader = log.openSync();
    final peer = sqlite3.open(journal.path, mode: OpenMode.readOnly);
    try {
      log.deleteSync();
      store.retryDeferredHostChatUsage();
      expect(journal.existsSync(), isTrue);
      expect(store.hasPendingHostChatUsage, isTrue);
    } finally {
      peer.close();
      logReader.closeSync();
    }
    store.retryDeferredHostChatUsage();
    expect(journal.existsSync(), isFalse);
    expect(store.hasPendingHostChatUsage, isFalse);
  }, skip: !Platform.isLinux);

  for (final host in [false, true]) {
    test('a journal appearing during a presence check keeps its SQLite handles intact (Host: $host)', () {
      final suffix = host ? 'host-usage' : 'screen-usage';
      final path = '${store.databasePath}.$suffix.sqlite';
      final journal = _AppearingUsageJournal(File(path));
      final outer = Zone.current;
      try {
        IOOverrides.runZoned(() {
          if (host) {
            store.retryDeferredHostChatUsage();
          } else {
            store.discardShownScreenReceipt(archiveId: store.archiveId, sourceId: 'screen::saved');
          }
        }, createFile: (candidate) => candidate == path ? journal : outer.run(() => File(candidate)),
        fseGetTypeSync: (candidate, follow) {
          final type = outer.run(() => FileSystemEntity.typeSync(candidate, followLinks: follow));
          if (candidate == path && type == FileSystemEntityType.notFound) journal.appear();
          return type;
        });
        expect(journal.peer, isNotNull);
        expect(journal.rawOpens, 0);
      } finally {
        journal.peer?.close();
      }
    });
  }

  for (final staleWal in [true, false]) {
    final name = staleWal ? 'a damaged mixed journal with a stale WAL waits for a live local SQLite handle'
        : 'a damaged mixed journal without side files waits for a live local SQLite handle';
    test(name, () {
      final path = '${store.databasePath}.screen-usage.sqlite';
      final broken = File(path)..writeAsBytesSync(List.filled(1024, 0x51));
      // A crash after a checkpoint can leave the WAL at zero bytes.
      if (staleWal) {
        File('$path-wal').createSync();
      }
      final peer = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        expect(() => peer.select('SELECT name FROM sqlite_schema'),
            throwsA(isA<SqliteException>().having((e) => e.resultCode, 'header', SqlError.SQLITE_NOTADB)));
        store.retryDeferredHostChatUsage();
        expect(broken.existsSync(), isTrue);
      } finally {
        peer.close();
      }
      store.retryDeferredHostChatUsage();
      expect(broken.existsSync(), isFalse);
      deferScreen('screen::newer');
      say('user::next', '我也看到了。', role: 'user');
      expect(store.messages().map((r) => r['id']), ['screen::newer', 'user::next']);
    }, skip: Platform.isLinux || Platform.isAndroid || Platform.isWindows ? false : 'Needs native peer detection');
  }

  test('quarantine keeps the last committed WAL frames with an unreadable main file', () {
    final path = '${store.databasePath}.screen-usage.sqlite';
    final former = sqlite3.open(path);
    former.select('PRAGMA journal_mode=WAL');
    former.execute('CREATE TABLE previous(value)');
    former.select('PRAGMA wal_checkpoint(TRUNCATE)');
    former.execute('INSERT INTO previous VALUES(1)');
    former.config.setIntConfig(1006, 1); // SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE
    former.close();
    final wal = File('$path-wal').readAsBytesSync();
    expect(wal, isNotEmpty);
    final damaged = File(path);
    final file = damaged.openSync(mode: FileMode.writeOnlyAppend);
    try {
      file.setPositionSync(0);
      file.writeFromSync(List.filled(16, 0x51));
    } finally {
      file.closeSync();
    }

    store.retryDeferredHostChatUsage();
    expect(damaged.existsSync(), isFalse);
    final saved = directory.listSync().whereType<File>().where((f) =>
        f.uri.pathSegments.last.startsWith('${damaged.uri.pathSegments.last}.unreadable-') && f.path.endsWith('-wal'));
    expect(saved, hasLength(1));
    expect(saved.single.readAsBytesSync(), wal);
  }, skip: Platform.isLinux || Platform.isAndroid || Platform.isWindows ? false : 'Needs native peer detection');

  for (final partial in [false, true]) {
    test('a competing recovery never quarantines an acknowledged screen original (partial=$partial)', () {
      final peer = CompanionMemoryStore(sqlite3.open(store.databasePath), nowMilliseconds: () => now);
      addTearDown(peer.close);
      final broken = File('${store.databasePath}.screen-usage.sqlite');
      if (partial) {
        final db = sqlite3.open(broken.path);
        db.execute('CREATE TABLE host_chat_snapshots(archive_id TEXT)');
        db.close();
        damageUsagePage(broken.path, 'host_chat_snapshots');
      } else {
        broken.writeAsBytesSync(List.filled(1024, 0x51));
      }
      final line = (
        history: (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int),
        id: 'screen::peer-recovery', sessionId: 'light:screen', characterId: character,
        hostKey: null, words: '有船靠岸了。', saidAtUtc: now, offsetMinutes: 0, saw: null, appLabel: null,
      );
      final parent = Zone.current;
      var attempted = false, saved = false;
      void retry(CompanionMemoryStore owner, {void Function()? beforeMove}) {
        var attempts = 0;
        IOOverrides.runZoned(owner.retryDeferredHostChatUsage, createFile: (path) {
          final file = parent.run(() => File(path));
          return path == broken.path ? _JournalWithoutDeleteSharing(file, beforeRename: () {
            if (++attempts == (partial ? 1 : 2)) {
              beforeMove?.call();
            }
          }) : file;
        });
      }
      retry(store, beforeMove: () {
        if (attempted) {
          return;
        }
        attempted = true;
        parent.run(() {
          if (!partial) {
            retry(peer);
          }
          saved = peer.deferShownScreenOriginal(line);
        });
      });
      expect(attempted, isTrue);
      if (!saved) {
        expect(peer.deferShownScreenOriginal(line), isTrue);
      }
      say('user::next', '我也看见了。', role: 'user');
      expect(store.messages().where((row) => row['id'] == line.id).map((row) => row['text']), [line.words]);
    }, skip: Platform.isWindows || Platform.isLinux ? false : 'Requires Windows delete sharing or Linux descriptor inspection');
  }

  for (final invalid in [true, false]) {
    test('a saved Light reply without dispatch waits only if it can be restored (invalid time: $invalid)', () {
      final question = say('user::shore', '岸上的灯呢？', role: 'user', offset: 0);
      final request = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
          inputTokens: 3, outputTokens: 3)!;
      store.markRequestUncertain(request);
      final control = store.archive['control_revision']! as int;
      const words = '白灯亮了。';
      expect(store.deferCompletedChatReply(source: question, requestId: request, controlRevision: control,
          text: words, saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true), provider: 'local',
          model: 'model', usage: {'terminal': 'complete', 'output_tokens': 2}), isTrue);
      final path = '${store.databasePath}.screen-usage.sqlite';
      if (invalid) {
        // Older writers could sign a time that submitMessage cannot accept.
        final saved = sqlite3.open(path);
        final fields = [store.archiveId, request, question['id'], question['source_rev'], control, words, -1, 0];
        saved.execute('UPDATE completed_chat_replies SET said_at=-1,checksum=? WHERE request_id=?',
            [sha256.convert(utf8.encode(jsonEncode(fields))).toString(), request]);
        saved.close();
      }
      say('user::wait', '接着看。', role: 'user');
      final side = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        expect(side.select('SELECT request_id FROM completed_chat_replies').map((r) => r['request_id']),
            invalid ? isEmpty : [request]);
      } finally {
        side.close();
      }
      store.markRequestSent(request);
      say('user::later', '还在看。', role: 'user');
      expect(store.messages().where((r) => r['text'] == words), invalid ? isEmpty : hasLength(1));
    });
  }

  test('a malformed confirmed Host reply leaves its healthy sibling available', () {
    final source = say('user::lamp', '岸上的灯呢？', role: 'user', offset: 0);
    final control = store.archive['control_revision']! as int;
    final at = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
    for (final request in ['older', 'later']) {
      expect(store.deferConfirmedHostReply(source: source, requestId: request, controlRevision: control,
          text: '蓝灯$request。', saidAt: at), isTrue);
    }
    final side = sqlite3.open('${store.databasePath}.screen-usage.sqlite');
    final fields = [store.archiveId, source['id'], 'older', source['source_rev'], control, '   ', now, 0];
    side.execute('UPDATE confirmed_host_replies SET words=?,checksum=? WHERE request_id=?',
        ['   ', sha256.convert(utf8.encode(jsonEncode(fields))).toString(), 'older']);
    side.close();
    say('user::next', '我也看到了。', role: 'user');
    expect(store.messages().map((r) => r['id']), ['user::lamp', 'reply:user::lamp:later', 'user::next']);
    expect(store.messages().where((r) => r['text'] == '蓝灯later。'), hasLength(1));
  });

  test('a damaged Light reply table leaves other confirmed originals in receipt order', () {
    final question = say('user::lamp', '岸边有什么？', role: 'user', offset: 0);
    final control = store.archive['control_revision']! as int;
    final at = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
    final request = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 3, outputTokens: 3)!;
    store.markRequestSent(request);
    expect(store.deferConfirmedHostReply(source: question, requestId: 'host', controlRevision: control,
        text: '有一只船。', saidAt: at), isTrue);
    expect(store.deferCompletedChatReply(source: question, requestId: request, controlRevision: control,
        text: '船靠岸了。', saidAt: at, provider: 'local', model: 'model',
        usage: {'terminal': 'complete', 'output_tokens': 2}), isTrue);
    deferScreen('screen::lamp');
    final path = '${store.databasePath}.screen-usage.sqlite';
    store.close();
    damageUsagePage(path, 'completed_chat_replies');

    open();
    const expected = ['岸边有什么？', '有一只船。', '灯是蓝色的。'];
    expect(store.messages().map((row) => row['text']), expected);
    store.close();
    open();
    expect(store.messages().map((row) => row['text']), expected);
    expect(File(path).existsSync(), isFalse);
    deferScreen('screen::newer');
    say('user::next', '我也看到了。', role: 'user');
    expect(store.messages().map((row) => row['id']), [
      'user::lamp', 'reply:user::lamp:host', 'screen::lamp', 'screen::newer', 'user::next',
    ]);
  });

  for (final terminal in [false, true]) {
    test('a damaged journal stops waiting for missing dispatch evidence (terminal: $terminal)', () {
      final source = say('user::lamp', '灯呢？', role: 'user', offset: 0);
      final request = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
          inputTokens: 3, outputTokens: 3)!;
      store.markRequestUncertain(request);
      expect(store.deferCompletedChatReply(source: source, requestId: request,
          controlRevision: store.archive['control_revision']! as int, text: '白灯亮了。',
          saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true), provider: 'local', model: 'model',
          usage: {'terminal': 'complete', 'output_tokens': 2}), isTrue);
      expect(store.deferConfirmedHostReply(source: source, requestId: 'lost',
          controlRevision: store.archive['control_revision']! as int, text: '蓝灯亮了。',
          saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true)), isTrue);
      final path = '${store.databasePath}.screen-usage.sqlite';
      store.close();
      damageUsagePage(path, 'confirmed_host_replies');
      open();
      expect(File(path).existsSync(), isTrue, reason: 'fresh dispatch evidence may still arrive');
      if (terminal) {
        store.finishRequest(request, terminal: 'not_sent');
      } else {
        now += Duration.millisecondsPerDay;
      }
      store.close();
      open();
      expect(File(path).existsSync(), isFalse);
      expect(store.messages().map((row) => row['id']), ['user::lamp']);
      deferScreen('screen::newer');
      say('user::next', '我看到了。', role: 'user');
      expect(store.messages().map((row) => row['id']), ['user::lamp', 'screen::newer', 'user::next']);
    });
  }

  test('a damaged Host page keeps a readable Light reply available for later dispatch evidence', () {
    final question = say('user::lamp', '灯塔在哪？', role: 'user', offset: 0);
    final revision = store.archive['control_revision']! as int;
    final at = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
    final id = store.reserveRequest(category: 'chat', provider: 'local', model: 'model', inputTokens: 3, outputTokens: 3)!;
    store.markRequestUncertain(id);
    expect(store.deferCompletedChatReply(source: question, requestId: id, controlRevision: revision,
        text: '白灯亮了。', saidAt: at, provider: 'local', model: 'model',
        usage: {'terminal': 'complete', 'input_tokens': 3, 'output_tokens': 2}), isTrue);
    expect(store.deferConfirmedHostReply(source: question, requestId: 'host', controlRevision: revision,
        text: '蓝灯在塔里。', saidAt: at), isTrue);
    final path = '${store.databasePath}.screen-usage.sqlite';
    store.close();
    final restore = damageUsagePage(path, 'confirmed_host_replies');
    final side = sqlite3.open(path);
    try {
      expect(side.select('SELECT words FROM completed_chat_replies').single['words'], '白灯亮了。');
      expect(() => side.select('SELECT * FROM confirmed_host_replies'),
          throwsA(isA<SqliteException>().having((error) => error.resultCode, 'resultCode', SqlError.SQLITE_CORRUPT)));
    } finally {
      side.close();
    }
    open();
    expect(File(path).existsSync(), isTrue);
    restore();
    store.markRequestSent(id, observedAtMs: now);
    say('user::next', '还有吗？', role: 'user');
    expect(store.messages().where((row) => row['id'] == 'reply:user::lamp:$id').single['text'], '白灯亮了。');
  });

  test('readable originals keep their order when a locked usage journal reopens with a damaged table', () {
    final question = say('user::original', '灯塔在哪？', role: 'user', offset: 0);
    final revision = store.archive['control_revision']! as int;
    final saidAt = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
    final usage = {'terminal': 'complete', 'input_tokens': 3, 'output_tokens': 2};
    String reserve() => store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 10, outputTokens: 10)!;
    final pending = reserve(), sent = reserve(), witnessed = reserve();
    store.markRequestUncertain(pending);
    store.markRequestSent(sent);
    store.markRequestUncertain(witnessed);
    void deferLight(String id, String text) {
      expect(store.deferCompletedChatReply(source: question, requestId: id, controlRevision: revision,
          text: text, saidAt: saidAt, provider: 'local', model: 'model', usage: usage), isTrue);
    }
    deferLight(pending, '远处还有一束白光。');
    expect(store.deferConfirmedHostReply(source: question, requestId: 'host', controlRevision: revision,
        text: '在旧港口。', saidAt: saidAt), isTrue);
    deferLight(sent, '灯塔在北边。');
    deferLight(witnessed, '有一艘船。');
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: witnessed, provider: 'local', model: 'model',
        observedSentAtMs: now, usage: usage), isTrue);
    deferScreen('screen::before');
    final path = '${store.databasePath}.screen-usage.sqlite';
    store.close();
    final restorePage = damageUsagePage(path, 'receipts');
    final damaged = sqlite3.open(path);
    try {
      expect(() => damaged.select('SELECT * FROM receipts'),
          throwsA(isA<SqliteException>().having((e) => e.resultCode, 'resultCode', SqlError.SQLITE_CORRUPT)));
      expect(damaged.select('SELECT source_id FROM shown_screen_lines').single['source_id'], 'screen::before');
    } finally {
      damaged.close();
    }
    final gate = sqlite3.open(path)..execute('BEGIN EXCLUSIVE');
    try {
      open();
      expect(store.messages().map((m) => m['text']), ['灯塔在哪？']);
    } finally {
      gate.close();
    }
    say('user::first', '我也看见蓝灯了。', role: 'user', offset: 0);
    final firstWords = ['灯塔在哪？', '在旧港口。', '灯塔在北边。', '有一艘船。', '灯是蓝色的。', '我也看见蓝灯了。'];
    final firstIds = ['user::original', 'reply:user::original:host', 'reply:user::original:$sent',
      'reply:user::original:$witnessed', 'screen::before', 'user::first'];
    void checkBeforeDispatch() {
      expect(store.messages().map((m) => m['text']), orderedEquals(firstWords));
      expect(store.messages().map((m) => m['id']), orderedEquals(firstIds));
      expect(store.screenMessageAnswered('screen::before'), isTrue);
      expect(store.requests().singleWhere((r) => r['id'] == pending)['sent_at_ms'], isNull);
      final reader = sqlite3.open(path);
      try {
        final retained = reader.select('''SELECT r.request_id, r.words FROM completed_chat_replies r
          JOIN original_receipt_order o ON o.receipt_table='completed_chat_replies' AND o.slot=r.rowid''');
        expect(retained.map((r) => [r['request_id'], r['words']]), [[pending, '远处还有一束白光。']]);
      } finally {
        reader.close();
      }
    }
    checkBeforeDispatch();
    store.close();
    open();
    checkBeforeDispatch();
    restorePage();
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: pending, provider: 'local', model: 'model',
        observedSentAtMs: now, usage: usage), isTrue);
    say('user::after', '继续说吧。', role: 'user', offset: 0);
    for (var read = 0; read < 2; read++) {
      expect(store.messages().map((m) => m['text']), [...firstWords, '远处还有一束白光。', '继续说吧。']);
      expect(store.messages().map((m) => m['id']), [...firstIds, 'reply:user::original:$pending', 'user::after']);
      expect(store.requests().singleWhere((r) => r['id'] == pending)['sent_at_ms'], now);
      if (read == 0) {
        store.close();
        open();
      }
    }
    final reader = sqlite3.open(path);
    try {
      expect(reader.select('SELECT * FROM completed_chat_replies'), isEmpty);
    } finally {
      reader.close();
    }
  });

  test('a screen usage write recovers an older confirmed receipt before retry', () {
    final older = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 4, outputTokens: 3)!;
    store.markRequestUncertain(older);
    final usage = {'terminal': 'complete', 'input_tokens': 4};
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: older, provider: 'local',
        model: 'model', usage: usage, observedSentAtMs: now), isTrue);
    final next = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 4, outputTokens: 3)!;
    store.markRequestSent(next);
    damageUsagePage('${store.databasePath}.screen-usage.sqlite', 'receipts');
    bool write() => store.deferScreenUsage(archiveId: store.archiveId, requestId: next, provider: 'local',
        model: 'model', usage: usage);
    expect(write(), isFalse);
    expect(write(), isTrue);
    store.close();
    open();
    expect(store.requests().singleWhere((row) => row['id'] == older)['sent_at_ms'], now);
    expect(store.requests().singleWhere((row) => row['id'] == next)['raw_usage'], usage);
  });

  for (final variant in ['no originals', 'pending', 'empty damaged index', 'pending damaged index', 'invalid receipt']) {
    test('usage recovery after a damaged write only holds chat for an earlier original ($variant)', () {
      final older = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
          inputTokens: 4, outputTokens: 3)!;
      store.markRequestUncertain(older);
      const usage = {'terminal': 'complete', 'input_tokens': 4};
      expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: older, provider: 'local',
          model: 'model', usage: usage, observedSentAtMs: now), isTrue);
      final pendingOriginal = variant.startsWith('pending');
      final path = '${store.databasePath}.screen-usage.sqlite';
      if (variant != 'no originals') {
        deferScreen('screen::earlier');
        final side = sqlite3.open(path);
        if (variant == 'empty damaged index') side.execute('DELETE FROM shown_screen_lines');
        if (variant == 'invalid receipt') side.execute("UPDATE shown_screen_lines SET checksum='invalid'");
        side.close();
      }
      if (variant.endsWith('damaged index')) {
        const index = 'sqlite_autoindex_shown_screen_lines_1';
        damageUsagePage(path, index);
        final probe = sqlite3.open(path, mode: OpenMode.readOnly);
        try {
          expect(probe.select('SELECT source_id FROM shown_screen_lines NOT INDEXED'), hasLength(pendingOriginal ? 1 : 0));
          expect(() => probe.select('SELECT source_id FROM shown_screen_lines INDEXED BY $index WHERE archive_id=?',
              [store.archiveId]), throwsA(isA<SqliteException>()
              .having((e) => e.resultCode, 'damaged original index', SqlError.SQLITE_CORRUPT)));
        } finally {
          probe.close();
        }
      }
      final next = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
          inputTokens: 4, outputTokens: 3)!;
      store.markRequestSent(next);
      database.execute('CREATE TABLE storage_pressure(data BLOB)');
      database.execute('CREATE TEMP TRIGGER full_usage BEFORE UPDATE OF raw_usage ON memory_requests '
          'WHEN NEW.raw_usage IS NOT NULL BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END');
      final pages = database.select('PRAGMA page_count').single.values.single as int;
      database.execute('PRAGMA max_page_count=${pages + 16}');
      damageUsagePage(path, 'receipts');
      expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: next, provider: 'local',
          model: 'model', usage: usage), isFalse);
      expect(store.requests().singleWhere((row) => row['id'] == older)['sent_at_ms'], isNull);
      void submit() => say('user::next', '继续聊吧。', role: 'user');
      if (pendingOriginal) {
        expect(submit, throwsA(isA<SqliteException>()
            .having((error) => error.resultCode, 'earlier original waits for usage', SqlError.SQLITE_FULL)));
      } else {
        submit();
      }
      database.execute('DROP TRIGGER full_usage');
      if (pendingOriginal) submit();
      store.close();
      open();
      expect(store.messages().map((row) => row['id']), [if (pendingOriginal) 'screen::earlier', 'user::next']);
      expect(store.requests().singleWhere((row) => row['id'] == older)['sent_at_ms'], now);
    });
  }

  test('a hot shown write can retire a broken index after readable usage is replayed', () {
    final id = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 4, outputTokens: 3)!;
    store.markRequestSent(id);
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: id, provider: 'local', model: 'model',
        usage: {'terminal': 'complete', 'output_tokens': 3}), isTrue);
    deferScreen('screen::older');
    damageUsagePage('${store.databasePath}.screen-usage.sqlite', 'sqlite_autoindex_shown_screen_lines_1');
    final next = shownLine('screen::new');
    expect(store.deferShownScreenOriginal(next), isFalse);
    expect(store.deferShownScreenOriginal(next), isTrue);
    store.close();
    open();
    expect(store.messages().map((r) => r['id']), ['screen::older', 'screen::new']);
    expect(store.requests().singleWhere((r) => r['id'] == id)['output_tokens'], 3);
  });

  test('retired damaged journal retains conflicting legacy bytes without blocking a new write', () {
    final id = store.reserveRequest(category: 'chat', provider: 'local', model: 'model', inputTokens: 4, outputTokens: 3)!;
    final path = '${store.databasePath}.screen-usage.sqlite';
    const first = {'terminal': 'provider_error', 'revision': 'U1'};
    const later = {'terminal': 'provider_error', 'revision': 'U2'};
    bool defer(Map<String, Object?> usage, {bool unsent = false}) => store.deferScreenUsage(
        archiveId: store.archiveId, requestId: id, provider: 'local', model: 'model', usage: usage, notSent: unsent);
    expect(defer(first), isTrue);
    final side = sqlite3.open(path);
    final bare = side.select('SELECT * FROM receipts').single;
    side.execute('DELETE FROM receipts');
    expect(defer(later, unsent: true), isTrue);
    side.execute('UPDATE receipts SET raw_usage=?, checksum=?', [bare['raw_usage'], bare['checksum']]);
    side.close();
    damageUsagePage(path, 'sqlite_autoindex_receipts_1');
    store.retryDeferredScreenUsage();
    expect(File(path).existsSync(), isTrue);
    now += Duration.millisecondsPerDay;
    store.retryDeferredScreenUsage();
    expect(File(path).existsSync(), isFalse);
    expect(store.requests().singleWhere((r) => r['id'] == id)['raw_usage'], isNull);
    final copy = directory.listSync().singleWhere((f) => f.path.contains('.screen-usage.sqlite.unreadable-'));
    final saved = sqlite3.open(copy.path, mode: OpenMode.readOnly);
    try {
      expect(saved.select('SELECT raw_usage FROM receipts NOT INDEXED').single['raw_usage'], jsonEncode(first));
      expect(saved.select('SELECT raw_usage FROM unsent_receipts').single['raw_usage'], jsonEncode([false, later]));
    } finally {
      saved.close();
    }
  });

  test('a stale unsent copy cannot hold new usage behind a broken primary table', () {
    final id = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 4, outputTokens: 3)!;
    final usage = {'terminal': 'complete', 'input_tokens': 4};
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: id, provider: 'local', model: 'model',
        usage: {'terminal': 'not_sent'}, notSent: true), isTrue);
    store.markRequestSent(id);
    final next = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 4, outputTokens: 3)!;
    store.markRequestSent(next);
    final path = '${store.databasePath}.screen-usage.sqlite';
    store.close();
    damageUsagePage(path, 'receipts');
    open();
    expect(store.requests().singleWhere((r) => r['id'] == id)['sent_at_ms'], isNotNull);
    store.retryDeferredScreenUsage();
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: next, provider: 'local', model: 'model',
        usage: usage), isTrue);
  });

  test('a missing primary receipt keeps an unresolved unsent proof only for its evidence window', () {
    final id = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 4, outputTokens: 3)!;
    store.markRequestUncertain(id);
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: id, provider: 'local', model: 'model',
        usage: {'terminal': 'not_sent'}, notSent: true), isTrue);
    final path = '${store.databasePath}.screen-usage.sqlite';
    damageUsagePage(path, 'receipts');
    store.retryDeferredScreenUsage();
    expect(File(path).existsSync(), isTrue);
    expect(store.requests().singleWhere((r) => r['id'] == id)['raw_usage'], isNull);
    now += Duration.millisecondsPerDay;
    store.retryDeferredScreenUsage();
    expect(File(path).existsSync(), isFalse);
    expect(store.requests().singleWhere((r) => r['id'] == id)['raw_usage'], isNull);
  });

  test('a damaged screen usage table retires after its confirmation and original replay', () {
    final request = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 4, outputTokens: 3)!;
    store.markRequestUncertain(request);
    final usage = {'terminal': 'complete', 'input_tokens': 4};
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: request, provider: 'local', model: 'model',
        usage: usage, observedSentAtMs: now), isTrue);
    deferScreen('screen::shore');
    final path = '${store.databasePath}.screen-usage.sqlite';
    store.close();
    damageUsagePage(path, 'receipts');
    open();
    expect(store.messages().map((row) => row['id']), ['screen::shore']);
    final recovered = store.requests().singleWhere((row) => row['id'] == request);
    expect(recovered['sent_at_ms'], now);
    expect(recovered['raw_usage'], usage);
    expect(File(path).existsSync(), isFalse);
    expect(directory.listSync().where((file) => file.path.contains('.screen-usage.sqlite.unreadable-')), hasLength(1));

    final next = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 4, outputTokens: 3)!;
    store.markRequestSent(next);
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: next, provider: 'local', model: 'model',
        usage: usage), isTrue);
    store.close();
    open();
    expect(store.requests().singleWhere((row) => row['id'] == next)['raw_usage'], usage);
    expect(store.messages().map((row) => row['id']), ['screen::shore']);
  });

  test('a failed screen usage write releases a damaged empty journal for the next attempt', () {
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: 'old', provider: 'local', model: 'model',
        usage: {'terminal': 'complete'}), isTrue);
    store.retryDeferredScreenUsage();
    final path = '${store.databasePath}.screen-usage.sqlite';
    expect(File(path).existsSync(), isTrue);
    final reader = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      expect(reader.select('SELECT * FROM receipts'), isEmpty);
    } finally {
      reader.close();
    }
    damageUsagePage(path, 'receipts');

    final next = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 4, outputTokens: 3)!;
    store.markRequestSent(next);
    final usage = {'terminal': 'complete', 'output_tokens': 3};
    bool write() => store.deferScreenUsage(archiveId: store.archiveId, requestId: next, provider: 'local',
        model: 'model', usage: usage);
    expect(write(), isFalse);
    expect(write(), isTrue);
    store.retryDeferredScreenUsage();
    expect(store.requests().singleWhere((row) => row['id'] == next)['raw_usage'], usage);
  });

  for (final cold in [false, true]) {
    test('a damaged unsent table cannot hide an independent confirmed dispatch (cold: $cold)', () {
      final q = say('user::first', '江面有什么？', role: 'user', offset: 0);
      String reserve() => store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
          inputTokens: 10, outputTokens: 10)!;
      final unsent = reserve(), sent = reserve();
      final usage = {'terminal': 'complete', 'input_tokens': 3};
      expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: unsent, provider: 'local', model: 'model',
          usage: {'terminal': 'not_sent'}, notSent: true), isTrue);
      store.markRequestUncertain(sent);
      expect(store.deferCompletedChatReply(source: q, requestId: sent, controlRevision: store.archive['control_revision']! as int,
          text: '有一只木船。', saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
          provider: 'local', model: 'model', usage: usage), isTrue);
      expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: sent, provider: 'local', model: 'model',
          usage: usage, observedSentAtMs: now), isTrue);
      final path = '${store.databasePath}.screen-usage.sqlite';
      final restorePage = damageUsagePage(path, 'unsent_receipts');
      final side = sqlite3.open(path);
      try {
        expect(() => side.select('SELECT * FROM unsent_receipts'),
            throwsA(isA<SqliteException>().having((e) => e.resultCode, 'bad page', SqlError.SQLITE_CORRUPT)));
        expect(side.select('SELECT request_id FROM confirmed_receipts').single['request_id'], sent);
      } finally {
        side.close();
      }
      if (cold) {
        store.close();
        open();
      }
      say('user::next', '我看到了。', role: 'user', offset: 0);
      expect(store.messages().map((r) => r['text']), ['江面有什么？', '有一只木船。', '我看到了。']);
      expect(store.requests().singleWhere((r) => r['id'] == sent)['sent_at_ms'], now);
      expect(store.requests().singleWhere((r) => r['id'] == unsent)['raw_usage'], isNull);
      final reader = sqlite3.open(path);
      try {
        expect(reader.select('SELECT request_id FROM receipts').map((r) => r['request_id']), [unsent]);
      } finally {
        reader.close();
      }
      restorePage();
      store.close();
      open();
      expect(store.messages().map((r) => r['id']), ['user::first', 'reply:user::first:$sent', 'user::next']);
      expect(store.requests().singleWhere((r) => r['id'] == unsent)['raw_usage'], isNotNull);
    });
  }

  for (final action in ['submit', 'extract', 'organize']) {
    test('an already open reader restores another writer\'s screen original before $action', () {
      final path = store.databasePath;
      final peer = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => now);
      final earlier = say('user::earlier', '一起看海吧。', role: 'user', offset: 0);
      final line = (history: (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int),
        id: 'screen::from-peer', sessionId: 'light:screen', characterId: character as String?, hostKey: null as String?,
        words: '远处的蓝灯亮了。', saidAtUtc: now, offsetMinutes: 0, saw: null as String?, appLabel: null as String?);
      final lock = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
      try {
        expect(() => peer.saveShownScreenOriginal(line), throwsA(isA<SqliteException>()));
        expect(peer.deferShownScreenOriginal(line), isTrue);
      } finally {
        lock.close();
        peer.close();
      }
      expect(store.messages().map((row) => row['id']), [earlier['id']]);
      if (action == 'submit') {
        say('user::next', '是蓝色的。', role: 'user', offset: 0);
        expect(store.messages().map((row) => row['id']), [earlier['id'], line.id, 'user::next']);
        expect(store.screenMessageAnswered(line.id), isTrue);
      } else {
        now += Duration.millisecondsPerDay;
        final turn = begin(claim(kind: action), role: action == 'extract' ? character : null);
        expect((turn['sources']! as List).cast<MemoryRow>().map((r) => r['id']), [earlier['id'], line.id]);
      }
    });
  }

  test('an already open reader preserves an earlier peer line before showing its own next line', () {
    final peer = CompanionMemoryStore(sqlite3.open(store.databasePath), nowMilliseconds: () => now);
    try {
      expect(peer.deferShownScreenOriginal((
        history: (id: peer.archiveId, cutoff: peer.archive['history_after_seq']! as int),
        id: 'screen::first', sessionId: 'light:screen', characterId: character, hostKey: null,
        words: '先是红灯。', saidAtUtc: now, offsetMinutes: 0, saw: null, appLabel: null,
      )), isTrue);
    } finally {
      peer.close();
    }
    say('screen::second', '现在蓝灯亮了。', offset: 0);
    say('user::reply', '我也看见蓝灯。', role: 'user', offset: 0);
    expect(store.messages().map((row) => row['id']), ['screen::first', 'screen::second', 'user::reply']);
    expect(store.screenMessageAnswered('screen::second'), isTrue);
  });

  for (final opportunity in ['owner', 'user', 'release', 'cold', 'assistant', 'bound', 'story', 'malformed']) {
    test('a new room leaves only live earlier phone writes to their owner before $opportunity', () {
      // The second writer opened before the display, so it cannot have replayed it at startup.
      final peer = CompanionMemoryStore(sqlite3.open(store.databasePath), nowMilliseconds: () => now);
      const earlier = 'screen::old-room', other = 'screen::peer', fresh = 'screen::new-room';
      final line = (history: (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int),
        id: earlier, sessionId: 'light:screen', characterId: character as String?, hostKey: null as String?,
        words: '老码头还亮着灯。', saidAtUtc: now, offsetMinutes: 0, saw: null as String?, appLabel: null as String?);
      final pending = {earlier};
      try {
        expect(store.deferShownScreenOriginal(line), isTrue);
        store.keepPendingEarlierPhoneScreens({earlier}, () => pending);
        expect(peer.deferShownScreenOriginal((
          history: line.history, id: other, sessionId: line.sessionId, characterId: line.characterId,
          hostKey: null, words: '另一间房看见了旗。', saidAtUtc: now, offsetMinutes: 0, saw: null, appLabel: null,
        )), isTrue);
      } finally {
        peer.close();
      }
      say(fresh, '新房独木舟靠岸。', offset: 0);
      List<Object?> ids() => store.messages().map((row) => row['id']).toList();
      expect(ids(), [other, fresh]);
      final side = sqlite3.open('${store.databasePath}.screen-usage.sqlite');
      try {
        expect(side.select('SELECT source_id FROM shown_screen_lines').map((row) => row['source_id']), [earlier]);
      } finally {
        side.close();
      }
      if (opportunity == 'owner') {
        store.saveShownScreenOriginal(line);
        expect(ids(), [other, fresh, earlier]);
      } else if (opportunity == 'cold') {
        store.close();
        open();
        expect(ids(), [other, fresh, earlier]);
      } else {
        if (opportunity == 'release') pending.clear();
        final id = switch (opportunity) {
          'bound' => 'screen:harbor:next',
          'story' || 'release' => 'screen::after-room',
          'malformed' => 'screen::harbor:next',
          _ => 'next',
        };
        store.submitMessage(id: id, text: '我也看见了。', sessionId: 'light:screen', characterId: character,
            role: opportunity == 'user' ? 'user' : 'assistant', scope: opportunity == 'story' ? 'story' : 'real',
            saidAtUtc: now, offsetMinutes: 0);
        expect(ids(), [other, fresh, earlier, id]);
      }
    });
  }

  for (final kind in ['extract', 'organize']) {
    for (final hasPeer in [false, true]) {
      test('$kind leaves a pending phone screen to its owner (peer: $hasPeer)', () {
        const held = 'screen::held', peer = 'screen::peer';
        deferScreen(held);
        final pending = {held};
        store.keepPendingEarlierPhoneScreens({held}, () => pending);
        if (hasPeer) {
          deferScreen(peer);
        }
        now += Duration.millisecondsPerDay;

        void poll() {
          store.nextAgentMaintenance(kind: kind, offsetMinutes: 0, forceTail: true,
              estimateTokens: (text) => text.length);
        }
        List<Object?> ids() => store.messages().map((row) => row['id']).toList();
        poll();
        expect(ids(), [if (hasPeer) peer]);

        pending.clear();
        poll();
        expect(ids(), [if (hasPeer) peer, held]);
      });
    }
  }

  for (final kind in ['extract', 'organize']) {
    test('$kind settles usage while the only screen waits for its display callback', () {
      const held = 'screen::held';
      final request = store.reserveRequest(category: 'chat', provider: 'local', model: 'whale',
          inputTokens: 10, outputTokens: 5)!;
      store.markRequestSent(request, observedAtMs: now);
      final usage = {'terminal': 'complete', 'input_tokens': 4, 'output_tokens': 2};
      expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: request,
          provider: 'local', model: 'whale', usage: usage), isTrue);
      deferScreen(held);
      final pending = {held};
      store.keepPendingEarlierPhoneScreens(pending, () => pending);
      MemoryRow? next() => store.nextAgentMaintenance(kind: kind, offsetMinutes: 0, forceTail: true,
          estimateTokens: (text) => text.length);

      expect(store.requests().single['raw_usage'], isNull);
      next();
      expect(store.messages(), isEmpty);
      final journal = sqlite3.open('${store.databasePath}.screen-usage.sqlite', mode: OpenMode.readOnly);
      try {
        expect(journal.select('SELECT source_id FROM shown_screen_lines').single['source_id'], held);
      } finally {
        journal.close();
      }
      expect(store.requests().single['raw_usage'], usage);
      pending.clear();
      next();
      expect(store.messages().map((row) => row['id']), [held]);
    });
  }

  test('maintenance settles later usage while a reader holds the journal cleanup', () {
    const held = 'screen::held';
    final ids = <String>[];
    for (final count in [3, 5]) {
      final id = store.reserveRequest(category: 'chat', provider: 'local', model: 'whale',
          inputTokens: 10, outputTokens: 5)!;
      store.markRequestSent(id);
      expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: id, provider: 'local', model: 'whale',
          usage: {'terminal': 'complete', 'output_tokens': count}), isTrue);
      ids.add(id);
    }
    deferScreen(held);
    final pending = {held};
    store.keepPendingEarlierPhoneScreens(pending, () => pending);
    final side = sqlite3.open('${store.databasePath}.screen-usage.sqlite');
    try {
      side.execute('BEGIN');
      expect(side.select('SELECT request_id FROM receipts').map((row) => row['request_id']), unorderedEquals(ids));
      store.nextAgentMaintenance(kind: 'extract', offsetMinutes: 0, forceTail: true,
          estimateTokens: (text) => text.length);
      final usage = {for (final row in store.requests()) row['id']: row['raw_usage']};
      expect(usage, {ids[0]: {'terminal': 'complete', 'output_tokens': 3},
                     ids[1]: {'terminal': 'complete', 'output_tokens': 5}});
      expect(store.messages(), isEmpty);
      side.execute('COMMIT');
      store.retryDeferredScreenUsage();
      expect(side.select('SELECT request_id FROM receipts'), isEmpty);
      expect(side.select('SELECT source_id FROM shown_screen_lines').single['source_id'], held);
    } finally {
      side.close();
    }
  });

  test('pending-screen usage does not add a second busy wait to maintenance', () {
    const held = 'screen::held', timeout = 1200;
    final id = store.reserveRequest(category: 'chat', provider: 'local', model: 'whale',
        inputTokens: 10, outputTokens: 5)!;
    store.markRequestSent(id);
    final usage = {'terminal': 'complete', 'output_tokens': 2};
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: id, provider: 'local', model: 'whale',
        usage: usage), isTrue);
    deferScreen(held);
    final pending = {held};
    store.keepPendingEarlierPhoneScreens(pending, () => pending);
    database.execute('PRAGMA busy_timeout=$timeout');
    void poll() => store.nextAgentMaintenance(kind: 'extract', offsetMinutes: 0, forceTail: true,
        estimateTokens: (text) => text.length);
    int busyWait(void Function() call) {
      final clock = Stopwatch()..start();
      expect(call, throwsA(isA<SqliteException>().having((error) => error.resultCode, 'main lock', SqlError.SQLITE_BUSY)));
      return clock.elapsedMilliseconds;
    }
    final writer = sqlite3.open(store.databasePath)..execute('BEGIN IMMEDIATE');
    try {
      // Measure the normal writer wait on this handle and machine first.
      final oneWrite = busyWait(() => database.execute('BEGIN IMMEDIATE'));
      expect(busyWait(poll), lessThan(oneWrite + timeout * 3 ~/ 4));
      expect(database.select('PRAGMA busy_timeout').single.values.single, timeout);
      expect(store.messages(), isEmpty);
      expect(store.requests().single['raw_usage'], isNull);
    } finally {
      writer.close();
    }
    poll();
    expect(store.requests().single['raw_usage'], usage);
    expect(store.messages(), isEmpty);
  });

  for (final wake in ['maintenance', 'receipt retry', 'user input']) {
    test('a blocked maintenance replay preserves screen order at the next $wake', () {
      const held = 'screen::held', peer = 'screen::peer';
      deferScreen(held);
      final pending = {held};
      store.keepPendingEarlierPhoneScreens({held}, () => pending);
      deferScreen(peer);

      void poll() {
        store.nextAgentMaintenance(kind: 'extract', offsetMinutes: 0, forceTail: true,
            estimateTokens: (text) => text.length);
      }
      final writer = sqlite3.open(store.databasePath)..execute('BEGIN IMMEDIATE');
      try {
        poll();
      } finally {
        writer.close();
      }
      expect(store.messages(), isEmpty);

      if (wake == 'maintenance') {
        poll();
      } else if (wake == 'receipt retry') {
        store.retryDeferredScreenUsage();
      } else {
        say('user::reply', '我也看到了。', role: 'user', offset: 0);
      }
      expect(store.messages().map((row) => row['id']),
          wake == 'user input' ? [held, peer, 'user::reply'] : [peer]);
    });
  }

  test('an already open reader settles dispatch evidence before restoring a completed chat reply', () {
    final question = say('user::earlier', '海边有什么？', role: 'user', offset: 0);
    final peer = CompanionMemoryStore(sqlite3.open(store.databasePath), nowMilliseconds: () => now);
    final req = peer.reserveRequest(category: 'chat', provider: 'local', model: 'whale',
        inputTokens: 12, outputTokens: 12)!;
    peer.markRequestUncertain(req);
    final usage = {'terminal':'complete', 'input_tokens':3, 'output_tokens':2};
    try {
      expect(peer.deferCompletedChatReply(source: question, requestId: req,
          controlRevision: store.archive['control_revision']! as int, text: '有灯塔。',
          saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
          provider:'local', model:'whale', usage:usage), isTrue);
      expect(peer.deferScreenUsage(archiveId:peer.archiveId, requestId:req, provider:'local', model:'whale',
          observedSentAtMs:now, usage:usage), isTrue);
    } finally {
      peer.close();
    }
    say('user::next', '灯是什么颜色？', role:'user');
    expect(store.messages().map((row) => row['id']), [question['id'], 'reply:user::earlier:$req', 'user::next']);
    expect(store.requests().single['sent_at_ms'], now);
  });

  test('an already open reader retries newly discovered originals after SQLITE_FULL', () {
    final peer = CompanionMemoryStore(sqlite3.open(store.databasePath), nowMilliseconds: () => now);
    for (final id in ['first', 'second']) {
      expect(peer.deferShownScreenOriginal((
        history: (id: peer.archiveId, cutoff: peer.archive['history_after_seq']! as int),
        id: 'screen::$id', sessionId: 'light:screen', characterId: character, hostKey: null,
        words: '蓝灯。', saidAtUtc: now, offsetMinutes: 0, saw: null, appLabel: null,
      )), isTrue);
    }
    peer.close();
    database.execute('CREATE TABLE extra_space(data BLOB)');
    database.execute("CREATE TEMP TRIGGER full_second BEFORE INSERT ON memory_messages WHEN NEW.id='screen::second' "
        'BEGIN INSERT INTO extra_space VALUES(zeroblob(1048576)); END');
    final pages = database.select('PRAGMA page_count').single.values.single as int;
    database.execute('PRAGMA max_page_count=${pages + 8}');
    expect(() => say('user::new', '我也看到了。', role: 'user'),
        throwsA(isA<SqliteException>().having((e) => e.resultCode, 'full', SqlError.SQLITE_FULL)));
    expect(store.messages().map((r) => r['id']), ['screen::first']);
    database.execute('DROP TRIGGER full_second');
    say('user::new', '我也看到了。', role: 'user');
    expect(store.messages().map((r) => r['id']), ['screen::first', 'screen::second', 'user::new']);
  });

  test('settling the first visible receipt leaves later display permissions subject to deletion', () {
    final line = (history: (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int),
      id: 'screen::first', sessionId: 'light:screen', characterId: character as String?, hostKey: null as String?,
      words: '先看到航标。', saidAtUtc: now, offsetMinutes: 0, saw: null as String?, appLabel: null as String?);
    expect(store.deferShownScreenOriginal(line), isTrue);
    deferScreen('screen::later');
    store.saveShownScreenOriginal(line);
    expect(store.messages().map((row) => row['id']), [line.id]);
    store.deleteMessage(id: line.id, expectedSourceRev: 1);
    store.close();
    open();
    expect(store.messages(), isEmpty);
  });

  test('a read-only receipt file keeps the hot original and is cleaned after write permission returns', () {
    const id = 'screen::permission';
    deferScreen(id);
    final side = '${store.databasePath}.screen-usage.sqlite';
    try {
      expect(Process.runSync('chmod', ['0444', side]).exitCode, 0);
      final probe = sqlite3.open(side);
      try {
        try {
          probe.execute('BEGIN');
          probe.execute('DELETE FROM shown_screen_lines WHERE source_id=?', [id]);
          probe.execute('ROLLBACK');
          markTestSkipped('This account can write a mode-0444 file.');
          return;
        } on SqliteException catch (error) {
          expect(error.resultCode, SqlError.SQLITE_READONLY);
        }
      } finally {
        probe.close();
      }
      say('user::a', '看到了。', role: 'user');
      say('user::b', '是蓝光。', role: 'user');
      expect(store.messages().map((r) => r['id']), [id, 'user::a', 'user::b']);
      final readonly = sqlite3.open(side);
      try {
        expect(readonly.select('SELECT source_id FROM shown_screen_lines').single['source_id'], id);
      } finally {
        readonly.close();
      }
    } finally {
      Process.runSync('chmod', ['0600', side]);
    }
    say('user::c', '继续。', role: 'user');
    final writable = sqlite3.open(side);
    try {
      expect(writable.select('SELECT source_id FROM shown_screen_lines'), isEmpty);
    } finally {
      writable.close();
    }
  }, skip: Platform.isLinux || Platform.isMacOS ? false : 'POSIX file permissions');

  test('a full usage receipt cleanup leaves the next chat input writable', () {
    final request = store.reserveRequest(category: 'chat', provider: 'local', model: 'm',
        inputTokens: 3, outputTokens: 3)!;
    store.markRequestSent(request);
    final usage = {'terminal': 'complete', 'input_tokens': 2};
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: request,
        provider: 'local', model: 'm', usage: usage), isTrue);
    deferScreen('screen::light');
    final side = sqlite3.open('${store.databasePath}.screen-usage.sqlite');
    try {
      side.execute('''CREATE TABLE saturated(id INTEGER PRIMARY KEY AUTOINCREMENT);
        INSERT INTO saturated VALUES(9223372036854775807);
        CREATE TRIGGER no_space BEFORE DELETE ON receipts BEGIN
          INSERT INTO saturated VALUES(NULL);
        END''');
      expect(() => side.execute('DELETE FROM receipts WHERE request_id=?', [request]),
          throwsA(isA<SqliteException>().having((e) => e.resultCode, 'full', SqlError.SQLITE_FULL)));
      store.close();
      open();
      expect(store.requests().single['raw_usage'], usage);
      say('user::reply', '我也看到那盏灯了。', role: 'user');
      expect(store.messages().map((row) => row['id']), ['screen::light', 'user::reply']);
      expect(side.select('SELECT request_id FROM receipts').single['request_id'], request);
      side.execute('DROP TRIGGER no_space');
      store.retryDeferredScreenUsage();
      expect(side.select('SELECT request_id FROM receipts'), isEmpty);
    } finally {
      side.close();
    }
    store.close();
    open();
    expect(store.requests().single['raw_usage'], usage);
    expect(store.messages().map((row) => row['id']), ['screen::light', 'user::reply']);
  });

  test('a read-only primary archive keeps the original ahead of the next hot input', () {
    deferScreen('screen::permission');
    database.execute('PRAGMA query_only=ON');
    try {
      expect(() => say('user::first', '看到了。', role: 'user'),
          throwsA(isA<SqliteException>().having((e) => e.resultCode, 'read-only primary', SqlError.SQLITE_READONLY)));
      expect(store.messages(), isEmpty);
    } finally {
      database.execute('PRAGMA query_only=OFF');
    }
    say('user::first', '看到了。', role: 'user');
    expect(store.messages().map((r) => r['id']), ['screen::permission', 'user::first']);
  });

  for (final withUsage in [false, true]) {
    test('an already open owner can store its journaled original with cleanup locked (usage=$withUsage)', () {
      const id = 'screen::first';
      final line = (history: (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int),
        id: id, sessionId: 'light:screen', characterId: character as String?, hostKey: null as String?,
        words: '蓝灯。', saidAtUtc: now, offsetMinutes: 0, saw: null as String?, appLabel: null as String?);
      if (withUsage) {
        final req = store.reserveRequest(category: 'chat', provider: 'local', model: 'm',
            inputTokens: 3, outputTokens: 3)!;
        store.markRequestSent(req);
        expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: req, provider: 'local',
            model: 'm', usage: {'terminal':'complete', 'input_tokens':2}), isTrue);
      }
      expect(store.deferShownScreenOriginal(line), isTrue);
      final writer = sqlite3.open(store.databasePath)..execute('BEGIN IMMEDIATE');
      try {
        expect(() => store.saveShownScreenOriginal(line),
            throwsA(isA<SqliteException>().having((e) => e.resultCode, 'primary busy', SqlError.SQLITE_BUSY)));
      } finally {
        writer.close();
      }
      final side = sqlite3.open('${store.databasePath}.screen-usage.sqlite')..execute('BEGIN IMMEDIATE');
      try {
        store.saveShownScreenOriginal(line);
        say('user::reply', '看到了。', role: 'user');
        expect(store.messages().map((row) => row['id']), [id, 'user::reply']);
        expect(side.select('SELECT source_id FROM shown_screen_lines').single['source_id'], id);
      } finally {
        side.close();
      }
      expect(store.discardShownScreenReceipt(archiveId: store.archiveId, sourceId: id), isTrue);
    });
  }

  test('an original seen before a peer locks the journal keeps its place ahead of hot input', () {
    const earlier = 'screen::earlier';
    const next = 'user::next';
    deferScreen(earlier);
    final path = '${store.databasePath}.screen-usage.sqlite';
    final peer = sqlite3.open(path);
    final outer = Zone.current;
    var opens = 0;
    try {
      expect(peer.select('PRAGMA journal_mode=DELETE').single.values.single, 'delete');
      IOOverrides.runZoned(() {
        expect(() => say(next, '我看到了。', role: 'user'), throwsA(isA<SqliteException>()
            .having((error) => error.resultCode, 'journal lock', isIn([SqlError.SQLITE_BUSY, SqlError.SQLITE_LOCKED]))));
      }, createFile: (candidate) {
        if (candidate == path && ++opens == 2) peer.execute('BEGIN EXCLUSIVE');
        return outer.run(() => File(candidate));
      });
      expect(opens, greaterThanOrEqualTo(3));
      expect(store.messages(), isEmpty);
      expect(() => say(next, '我看到了。', role: 'user'), throwsA(isA<SqliteException>()));
      expect(store.messages(), isEmpty);
    } finally {
      peer.close();
    }
    say(next, '我看到了。', role: 'user');
    say(next, '我看到了。', role: 'user');
    expect(store.messages().map((row) => row['id']), [earlier, next]);
  });

  for (final lock in ['IMMEDIATE', 'EXCLUSIVE']) {
    test('an already open reader can accept input while only settled screen cleanup is locked ($lock)', () {
      const id = 'screen::settled';
      say(id, '灯是蓝色的。');
      deferScreen(id);
      final side = sqlite3.open('${store.databasePath}.screen-usage.sqlite')..execute('BEGIN $lock');
      try {
        final wait = Stopwatch()..start();
        say('user::new', '我看到了。', role:'user');
        wait.stop();
        expect(wait.elapsed, lessThan(const Duration(seconds: 1)));
        expect(store.messages().map((r) => r['id']), [id,'user::new']);
      } finally {
        side.close();
      }
    });
  }

  for (final kind in ['extract', 'organize']) {
    test('a locked transcript defers the $kind claim even with another eligible source', () {
      say('user::earlier', '我们昨天一起散步。', role: 'user', offset: 0);
      deferScreen('screen::yesterday');
      final path = store.databasePath;
      store.close();
      final lock = sqlite3.open('$path.screen-usage.sqlite')..execute('BEGIN EXCLUSIVE');
      now += Duration.millisecondsPerDay;
      MemoryRow? next() => store.nextAgentMaintenance(
        kind: kind, forceTail: true, offsetMinutes: 0, estimateTokens: (text) => text.length,
      );
      try {
        open();
        expect(next(), isNull);
      } finally {
        lock.close();
      }
      final parent = next()!;
      final turn = begin(parent, role: kind == 'extract' ? character : null);
      final sources = (turn['sources']! as List).cast<MemoryRow>();
      expect(sources.map((source) => source['id']), ['user::earlier', 'screen::yesterday']);
    });
  }

  for (final delayed in [false, true]) {
    for (final firstSaved in [false, true]) {
      test('cold recovery reads the next screen line while only journal cleanup is locked (first saved: $firstSaved, delayed read: $delayed)', () {
        const first = 'screen::first', second = 'screen::second';
        if (firstSaved) say(first, '灯是蓝色的。');
        deferScreen(first);
        deferScreen(second);
        final path = store.databasePath;
        store.close();
        final writer = sqlite3.open('$path.screen-usage.sqlite')..execute(delayed ? 'BEGIN EXCLUSIVE' : 'BEGIN IMMEDIATE');
        try {
          open();
          if (delayed) {
            writer.execute('COMMIT');
            writer.execute('BEGIN IMMEDIATE');
            store.retryDeferredScreenUsage();
          }
          expect(store.messages().map((row) => row['id']), [first, second]);
          expect(writer.select('SELECT source_id FROM shown_screen_lines'), hasLength(2));
          say('user::next', '第二盏也亮了。', role: 'user');
          expect(store.messages().map((row) => row['id']), [first, second, 'user::next']);
        } finally {
          writer.close();
        }
        store.retryDeferredScreenUsage();
        final side = sqlite3.open('$path.screen-usage.sqlite');
        try {
          expect(side.select('SELECT source_id FROM shown_screen_lines'), isEmpty);
        } finally {
          side.close();
        }
        store.close();
        open();
        expect(store.messages().map((row) => row['id']), [first, second, 'user::next']);
      });
    }
  }

  test('a reader holding the journal commit leaves settled originals available to chat', () {
    const ids = ['screen::first', 'screen::second'];
    for (final id in ids) {
      deferScreen(id);
    }
    final sidePath = '${store.databasePath}.screen-usage.sqlite';
    store.close();
    final reader = sqlite3.open(sidePath);
    try {
      expect(reader.select('PRAGMA journal_mode=DELETE').single.values.single, 'delete');
      reader.execute('BEGIN');
      expect(reader.select('SELECT source_id FROM shown_screen_lines'), hasLength(2));
      open();
      expect(store.messages().map((row) => row['id']), ids);
      say('user::reply', '两盏灯都亮了。', role: 'user');
      expect(store.messages().map((row) => row['id']), [...ids, 'user::reply']);
    } finally {
      reader.close();
    }
    store.retryDeferredScreenUsage();
    final journal = sqlite3.open(sidePath);
    try {
      expect(journal.select('SELECT source_id FROM shown_screen_lines'), isEmpty);
    } finally {
      journal.close();
    }
    store.close();
    open();
    expect(store.messages().map((row) => row['id']), [...ids, 'user::reply']);
  });

  test('cold replay removes a healthy screen receipt as soon as its original is archived', () {
    const id = 'screen::saved';
    deferScreen(id);
    store.close();
    open();
    expect(store.messages().map((row) => row['id']), [id]);
    final journal = sqlite3.open('${store.databasePath}.screen-usage.sqlite', mode: OpenMode.readOnly);
    try {
      expect(journal.select('SELECT source_id FROM shown_screen_lines'), isEmpty);
    } finally {
      journal.close();
    }
  });

  test('a damaged original cleanup leaves independently settled usage removable', () {
    const line = 'screen::first';
    final request = store.reserveRequest(category: 'chat', provider: 'local', model: 'm',
        inputTokens: 3, outputTokens: 3)!;
    store.markRequestSent(request);
    final usage = {'terminal': 'complete', 'input_tokens': 2};
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: request, provider: 'local',
        model: 'm', usage: usage), isTrue);
    deferScreen(line);
    final path = '${store.databasePath}.screen-usage.sqlite';
    store.close();
    final reader = sqlite3.open(path);
    try {
      reader.execute('BEGIN');
      expect(reader.select('SELECT source_id FROM shown_screen_lines'), hasLength(1));
      open();
      expect(store.messages().map((r) => r['id']), [line]);
      expect(store.requests().single['raw_usage'], usage);
    } finally {
      reader.close();
    }

    final side = sqlite3.open(path);
    try {
      // Only the screen table's delete trigger needs the missing order table.
      side.execute('DROP TABLE original_receipt_order');
      expect(side.select('SELECT request_id FROM receipts'), hasLength(1));
      say('user::reply', '都看到了。', role: 'user');
      expect(side.select('SELECT request_id FROM receipts'), isEmpty);
      expect(side.select('SELECT source_id FROM shown_screen_lines'), hasLength(1));
    } finally {
      side.close();
    }
  });

  test('a partly recovered transcript retries the remaining original after storage frees up', () {
    deferScreen('screen::first');
    deferScreen('screen::second');
    final path = store.databasePath;
    store.close();
    final side = sqlite3.open('$path.screen-usage.sqlite')..execute('BEGIN EXCLUSIVE');
    try {
      open();
    } finally {
      side.close();
    }
    database.execute('CREATE TABLE storage_pressure(data BLOB)');
    database.execute("CREATE TEMP TRIGGER fill_second BEFORE INSERT ON memory_messages WHEN NEW.id='screen::second' "
        'BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END');
    final pages = database.select('PRAGMA page_count').single.values.single as int;
    database.execute('PRAGMA max_page_count=${pages + 8}');
    store.retryDeferredScreenUsage();
    expect(store.messages().map((row) => row['id']), ['screen::first']);
    expect(() => say('user::reply', '看到了。', role: 'user'),
        throwsA(isA<SqliteException>().having((e) => e.resultCode, 'full', SqlError.SQLITE_FULL)));
    database.execute('DROP TRIGGER fill_second');
    say('user::reply', '看到了。', role: 'user');
    expect(store.messages().map((row) => row['id']), ['screen::first', 'screen::second', 'user::reply']);
  });

  void damageOriginalTable(String path, String table) {
    final side = sqlite3.open(path);
    final page = side.select('SELECT rootpage FROM sqlite_schema WHERE name=?', [table]).single['rootpage'] as int;
    final size = side.select('PRAGMA page_size').single.values.single as int;
    side.close();
    final file = File(path).openSync(mode: FileMode.writeOnlyAppend);
    try {
      file.setPositionSync((page - 1) * size);
      file.writeByteSync(0xff);
    } finally {
      file.closeSync();
    }
  }

  for (final (table, repaired) in [
    ('completed_chat_replies', false), ('completed_chat_replies', true),
    ('confirmed_host_replies', false), ('confirmed_host_replies', true),
  ]) {
    test('an invalid reply checksum retires without discarding a repaired receipt ($table, repair: $repaired)', () {
      final question = say('user::lamp', '灯在哪边？', role: 'user');
      final requests = <String>[];
      for (final words in ['北岸。', '港口。']) {
        final id = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
            inputTokens: 4, outputTokens: 2)!;
        store.markRequestSent(id);
        final control = store.archive['control_revision']! as int;
        final saidAt = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
        final saved = table == 'completed_chat_replies'
            ? store.deferCompletedChatReply(source: question, requestId: id, controlRevision: control,
                text: words, saidAt: saidAt, provider: 'local', model: 'model', usage: {'terminal': 'complete'})
            : store.deferConfirmedHostReply(source: question, requestId: id, controlRevision: control,
                text: words, saidAt: saidAt);
        expect(saved, isTrue);
        requests.add(id);
      }
      final id = requests.first;
      final journal = sqlite3.open('${store.databasePath}.screen-usage.sqlite');
      try {
        journal.execute("UPDATE $table SET words='旧内容。' WHERE request_id=?", [id]);
        if (repaired) {
          journal.execute('BEGIN');
          expect(journal.select('SELECT words FROM $table WHERE request_id=?', [id]).single['words'], '旧内容。');
        }
        store.nextAgentMaintenance(kind: 'extract', offsetMinutes: 0, forceTail: true,
            estimateTokens: (text) => text.length);
        expect(store.messages().map((row) => row['text']), ['灯在哪边？', '港口。']);
        if (repaired) {
          journal.execute('COMMIT');
          journal.execute("UPDATE $table SET words='北岸。' WHERE request_id=?", [id]);
        }
        say('user::again', '看见了。', role: 'user');
        expect(store.messages().map((row) => row['text']), ['灯在哪边？', '港口。', if (repaired) '北岸。', '看见了。']);
        expect(journal.select('SELECT request_id FROM $table'), isEmpty);
      } finally {
        journal.close();
      }
    });
  }

  for (final invalidSibling in [false, true]) {
    test('a single confirmed original is restored when its receipt order is unreadable (invalid sibling: $invalidSibling)', () {
      deferScreen('screen::only');
      if (invalidSibling) deferScreen('screen::never');
      final path = '${store.databasePath}.screen-usage.sqlite';
      store.close();
      final before = sqlite3.open(path);
      final index = before.select("PRAGMA index_list('original_receipt_order')").single['name'] as String;
      if (invalidSibling) {
        before.execute("UPDATE shown_screen_lines SET checksum='incomplete' WHERE source_id='screen::never'");
      }
      before.close();
      damageOriginalTable(path, 'original_receipt_order');
      damageOriginalTable(path, index);
      final side = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        expect(side.select("SELECT source_id FROM shown_screen_lines WHERE source_id='screen::only'").single['source_id'],
            'screen::only');
        expect(() => side.select('''SELECT o.rowid FROM shown_screen_lines r LEFT JOIN original_receipt_order o
          ON o.receipt_table='shown_screen_lines' AND o.slot=r.rowid'''), throwsA(isA<SqliteException>()
              .having((error) => error.resultCode, 'damaged order', SqlError.SQLITE_CORRUPT)));
      } finally {
        side.close();
      }
      open();
      expect(store.messages().map((row) => row['id']), ['screen::only']);
      expect(store.messages().single['text'], '灯是蓝色的。');
      store.close();
      open();
      expect(store.messages().map((row) => row['id']), ['screen::only']);
    });
  }

  for (final badReply in [false, true]) {
    test('a legacy journal with an unreadable index restores its only valid screen line (other bad row: $badReply)', () {
      deferScreen('screen::invalid');
      deferScreen('screen::shore');
      final archive = store.archiveId;
      final path = '${store.databasePath}.screen-usage.sqlite';
      store.close();
      final side = sqlite3.open(path);
      side.execute("UPDATE shown_screen_lines SET checksum='' WHERE source_id='screen::invalid'");
      if (badReply) {
        side.execute('INSERT INTO confirmed_host_replies VALUES(?,?,?,?,?,?,?,?,?)',
            [archive, 'user::old', 'request', 1, 0, '旧回复。', now, 0, 'invalid']);
      }
      // Earlier journals had no cross-table order or triggers.
      for (final row in side.select("SELECT name FROM sqlite_schema WHERE type='trigger'")) {
        side.execute('DROP TRIGGER ${row['name']}');
      }
      side.execute('DROP TABLE original_receipt_order');
      final index = side.select("PRAGMA index_list('shown_screen_lines')").single['name'] as String;
      side.close();
      damageUsagePage(path, index);
      final probe = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        expect(() => probe.select('SELECT * FROM shown_screen_lines WHERE archive_id=? ORDER BY rowid', [archive]),
            throwsA(isA<SqliteException>().having((e) => e.resultCode, 'archive lookup', SqlError.SQLITE_CORRUPT)));
        expect(probe.select('SELECT words FROM shown_screen_lines NOT INDEXED WHERE source_id=?', ['screen::shore'])
            .single['words'], '灯是蓝色的。');
      } finally {
        probe.close();
      }
      open();
      expect(store.messages().map((row) => row['id']), ['screen::shore']);
      expect(store.messages().single['text'], '灯是蓝色的。');
      store.close();
      open();
      expect(store.messages().map((row) => row['id']), ['screen::shore']);
    });
  }

  test('a superseded source must not raise the timestamp of a surviving Host reply', () {
    final old = say('user::old', '旧问题', role: 'user');
    final current = say('user::live', '现在呢？', role: 'user');
    store.editMessage(id: 'user::old', expectedSourceRev: 1, text: '改过的问题');
    final rev = store.archive['control_revision']! as int;
    void reply(MemoryRow question, String id, int time) {
      expect(store.deferConfirmedHostReply(source: question, requestId: id, controlRevision: rev,
        text: id, saidAt: DateTime.fromMillisecondsSinceEpoch(time, isUtc: true)), isTrue);
    }
    reply(old, 'superseded', now + 1000);
    reply(current, 'earlier', now - 1000);
    deferScreen('screen::later');
    final path = '${store.databasePath}.screen-usage.sqlite';
    store.close();
    final side = sqlite3.open(path);
    for (final trigger in side.select("SELECT name FROM sqlite_schema WHERE type='trigger'")) {
      side.execute('DROP TRIGGER ${trigger['name']}');
    }
    side.execute('DROP TABLE original_receipt_order');
    final index = side.select("PRAGMA index_list('shown_screen_lines')").single['name'] as String;
    side.close();
    damageUsagePage(path, index);
    open();
    expect(store.messages().map((row) => row['id']), [
      'user::old', 'user::live', 'reply:user::live:earlier', 'screen::later',
    ]);
  });

  for (final kind in ['waiting for dispatch', 'old source', 'matching live reply']) {
    test('a live callback respects the position of an authenticated legacy receipt ($kind)', () {
      final first = say('user::one', '灯在哪里？', role: 'user');
      final second = say('user::two', '船呢？', role: 'user');
      if (kind == 'old source') store.editMessage(id: 'user::two', expectedSourceRev: 1, text: '船在谁手里？');
      final revision = store.archive['control_revision'] as int;
      final request = store.reserveRequest(
        category: 'chat',
        provider: 'local',
        model: 'm',
        inputTokens: 1,
        outputTokens: 1,
      )!;
      store.markRequestUncertain(request);
      final start = now;
      now = start + 10;
      deferScreen('screen::earlier');
      now = start + 15;
      expect(
        store.deferConfirmedHostReply(
          source: first,
          requestId: 'first',
          controlRevision: revision,
          text: '蓝灯。',
          saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
        ),
        isTrue,
      );
      now = start + 20;
      final at = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
      if (kind == 'waiting for dispatch') {
        expect(
          store.deferCompletedChatReply(
            source: second,
            requestId: request,
            controlRevision: revision,
            text: '有帆。',
            saidAt: at,
            provider: 'local',
            model: 'm',
            usage: {'terminal': 'complete'},
          ),
          isTrue,
        );
      } else {
        expect(
          store.deferConfirmedHostReply(
            source: second,
            requestId: request,
            controlRevision: revision,
            text: '有帆。',
            saidAt: at,
          ),
          isTrue,
        );
      }
      if (kind == 'matching live reply') {
        now = start + 30;
        deferScreen('screen::later');
      }
      final path = '${store.databasePath}.screen-usage.sqlite';
      final side = sqlite3.open(path);
      for (final row in side.select("SELECT name FROM sqlite_schema WHERE type='trigger'")) {
        side.execute("DROP TRIGGER ${row['name']}");
      }
      side.execute('DROP TABLE original_receipt_order');
      expect(side.select('PRAGMA integrity_check').single.values.single, 'ok');
      side.close();
      final id = 'reply:user::two:$request';
      store.submitMessage(
        id: id,
        sessionId: 'light:screen',
        role: 'assistant',
        text: '有帆。',
        saidAtUtc: at.millisecondsSinceEpoch,
        offsetMinutes: 0,
        characterId: character,
        expectedControlRevision: revision,
      );
      expect(store.messages().map((r) => r['id']), [
        'user::one',
        'user::two',
        'screen::earlier',
        'reply:user::one:first',
        id,
      ]);
      store.close();
      open();
      expect(store.messages().map((r) => r['id']), [
        'user::one',
        'user::two',
        'screen::earlier',
        'reply:user::one:first',
        id,
        if (kind == 'matching live reply') 'screen::later',
      ]);
    });
  }

  test('a live callback keeps a later legacy reply of its table behind it after the clock went back', () {
    final first = say('user::one', '灯在哪里？', role: 'user');
    final second = say('user::two', '船呢？', role: 'user');
    final third = say('user::three', '帆呢？', role: 'user');
    store.editMessage(id: 'user::two', expectedSourceRev: 1, text: '船在谁手里？');
    final revision = store.archive['control_revision'] as int;
    final start = now;
    now = start + 10;
    deferScreen('screen::earlier');
    now = start + 15;
    expect(
      store.deferConfirmedHostReply(
        source: first,
        requestId: 'first',
        controlRevision: revision,
        text: '蓝灯。',
        saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
      ),
      isTrue,
    );
    now = start + 20;
    final at = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
    expect(
      store.deferConfirmedHostReply(source: second, requestId: 'second', controlRevision: revision, text: '有帆。', saidAt: at),
      isTrue,
    );
    // The wall clock went back before the next reply in the same table was journaled.
    now = start + 12;
    expect(
      store.deferConfirmedHostReply(
        source: third,
        requestId: 'third',
        controlRevision: revision,
        text: '白帆。',
        saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
      ),
      isTrue,
    );
    final path = '${store.databasePath}.screen-usage.sqlite';
    final side = sqlite3.open(path);
    for (final row in side.select("SELECT name FROM sqlite_schema WHERE type='trigger'")) {
      side.execute("DROP TRIGGER ${row['name']}");
    }
    side.execute('DROP TABLE original_receipt_order');
    side.close();
    const id = 'reply:user::two:second';
    store.submitMessage(
      id: id,
      sessionId: 'light:screen',
      role: 'assistant',
      text: '有帆。',
      saidAtUtc: at.millisecondsSinceEpoch,
      offsetMinutes: 0,
      characterId: character,
      expectedControlRevision: revision,
    );
    expect(store.messages().map((r) => r['id']), [
      'user::one', 'user::two', 'user::three', 'screen::earlier', 'reply:user::one:first', id,
    ]);
    store.close();
    open();
    expect(store.messages().map((r) => r['id']), [
      'user::one', 'user::two', 'user::three', 'screen::earlier', 'reply:user::one:first', id, 'reply:user::three:third',
    ]);
  });

  for (final (savedTime, damagedTable) in [
    (20, null), (1000, null), (20, 'shown_screen_lines'), (1000, 'confirmed_host_replies'),
  ]) {
    test('an invalid legacy reply leaves later words behind the live callback (stored time: $savedTime, damaged index: $damagedTable)', () {
      final first = say('user::one', '灯在哪里？', role: 'user');
      final second = say('user::two', '船呢？', role: 'user');
      final rev = store.archive['control_revision'] as int;
      final start = now;
      now = start + 10;
      deferScreen('screen::earlier');
      now = start + 15;
      expect(
        store.deferConfirmedHostReply(
          source: first,
          requestId: 'one',
          controlRevision: rev,
          text: '蓝灯。',
          saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
        ),
        isTrue,
      );
      now = start + 20;
      expect(
        store.deferConfirmedHostReply(
          source: second,
          requestId: 'two',
          controlRevision: rev,
          text: '有帆。',
          saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
        ),
        isTrue,
      );
      now = start + 30;
      expect(
        store.deferConfirmedHostReply(
          source: first,
          requestId: 'three',
          controlRevision: rev,
          text: '第三句。',
          saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
        ),
        isTrue,
      );
      final path = '${store.databasePath}.screen-usage.sqlite';
      final side = sqlite3.open(path);
      side.execute("UPDATE confirmed_host_replies SET checksum='bad', said_at=? WHERE request_id='two'", [
        start + savedTime,
      ]);
      for (final row in side.select("SELECT name FROM sqlite_schema WHERE type='trigger'")) {
        side.execute("DROP TRIGGER ${row['name']}");
      }
      side.execute('DROP TABLE original_receipt_order');
      expect(side.select('PRAGMA integrity_check').single.values.single, 'ok');
      side.close();
      if (damagedTable != null) {
        damageUsagePage(path, 'sqlite_autoindex_${damagedTable}_1');
      }
      now = start + 20;
      store.submitMessage(
        id: 'reply:user::two:two',
        sessionId: 'light:screen',
        role: 'assistant',
        text: '有帆。',
        saidAtUtc: now,
        offsetMinutes: 0,
        characterId: character,
        expectedControlRevision: rev,
      );
      expect(store.messages().map((r) => r['id']), [
        'user::one',
        'user::two',
        'screen::earlier',
        'reply:user::one:one',
        'reply:user::two:two',
      ]);
      store.close();
      open();
      expect(store.messages().map((r) => r['id']), [
        'user::one',
        'user::two',
        'screen::earlier',
        'reply:user::one:one',
        'reply:user::two:two',
        'reply:user::one:three',
      ]);
    });
  }

  test('an invalid first Host receipt does not move an earlier valid reply behind the live callback', () {
    final one = say('user::one', '灯在哪里？', role: 'user');
    final two = say('user::two', '船呢？', role: 'user');
    final revision = store.archive['control_revision'] as int;
    for (final (source, request, text, delay) in [(two, 'two', '有帆。', 20), (one, 'one', '蓝灯。', 10)]) {
      expect(store.deferConfirmedHostReply(source: source, requestId: request, controlRevision: revision,
          text: text, saidAt: DateTime.fromMillisecondsSinceEpoch(now + delay, isUtc: true)), isTrue);
    }
    final path = '${store.databasePath}.screen-usage.sqlite';
    final side = sqlite3.open(path);
    side.execute("UPDATE confirmed_host_replies SET checksum='bad' WHERE request_id='two'");
    for (final row in side.select("SELECT name FROM sqlite_schema WHERE type='trigger'")) {
      side.execute("DROP TRIGGER ${row['name']}");
    }
    side.execute('DROP TABLE original_receipt_order');
    side.close();
    damageUsagePage(path, 'sqlite_autoindex_confirmed_host_replies_1');

    now += 20;
    say('reply:user::two:two', '有帆。', offset: 0);
    final expected = ['user::one', 'user::two', 'reply:user::one:one', 'reply:user::two:two'];
    expect(store.messages().map((row) => row['id']), expected);
    store.close();
    open();
    expect(store.messages().map((row) => row['id']), expected);
  });

  test('a damaged legacy reply copy cannot stop a later live callback before an earlier screen', () {
    final q = say('user::q', '灯在哪里？', role: 'user');
    final rev = store.archive['control_revision'] as int;
    final req = store.reserveRequest(category: 'chat', provider: 'local', model: 'm', inputTokens: 1, outputTokens: 1)!;
    store.markRequestSent(req);
    now += 10;
    deferScreen('screen::earlier');
    now += 10;
    final at = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
    expect(
      store.deferCompletedChatReply(
        source: q,
        requestId: req,
        controlRevision: rev,
        text: '岸边。',
        saidAt: at,
        provider: 'local',
        model: 'm',
        usage: {'terminal': 'complete'},
      ),
      isTrue,
    );
    expect(
      store.deferConfirmedHostReply(source: q, requestId: req, controlRevision: rev, text: '岸边。', saidAt: at),
      isTrue,
    );
    final path = '${store.databasePath}.screen-usage.sqlite';
    final side = sqlite3.open(path);
    side.execute("UPDATE completed_chat_replies SET checksum='bad'");
    for (final row in side.select("SELECT name FROM sqlite_schema WHERE type='trigger'")) {
      side.execute("DROP TRIGGER ${row['name']}");
    }
    side.execute('DROP TABLE original_receipt_order');
    expect(side.select('PRAGMA integrity_check').single.values.single, 'ok');
    side.close();
    final reply = 'reply:user::q:$req';
    say(reply, '岸边。', offset: 0);
    store.close();
    open();
    expect(store.messages().map((r) => r['id']), ['user::q', 'screen::earlier', reply]);
  });

  test('a damaged legacy reply for another request cannot skip an earlier screen and Host reply', () {
    final first = say('user::one', '灯在哪里？', role: 'user');
    final second = say('user::two', '船呢？', role: 'user');
    final rev = store.archive['control_revision'] as int;
    final start = now;
    now = start + 10;
    deferScreen('screen::earlier');
    now = start + 15;
    expect(
      store.deferConfirmedHostReply(
        source: first,
        requestId: 'one',
        controlRevision: rev,
        text: '蓝灯。',
        saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
      ),
      isTrue,
    );
    now = start + 20;
    expect(
      store.deferConfirmedHostReply(
        source: second,
        requestId: 'two',
        controlRevision: rev,
        text: '有帆。',
        saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
      ),
      isTrue,
    );
    final path = '${store.databasePath}.screen-usage.sqlite';
    final side = sqlite3.open(path);
    side.execute("UPDATE confirmed_host_replies SET checksum='bad' WHERE request_id='two'");
    for (final row in side.select("SELECT name FROM sqlite_schema WHERE type='trigger'")) {
      side.execute("DROP TRIGGER ${row['name']}");
    }
    side.execute('DROP TABLE original_receipt_order');
    expect(side.select('PRAGMA integrity_check').single.values.single, 'ok');
    side.close();
    say('reply:user::two:two', '有帆。', offset: 0);
    store.close();
    open();
    expect(store.messages().map((r) => r['id']), [
      'user::one',
      'user::two',
      'screen::earlier',
      'reply:user::one:one',
      'reply:user::two:two',
    ]);
  });

  for (final order in ['one legacy table', 'recorded across tables', 'unknown across tables',
      'legacy with equal timestamps', 'only invalid rows in the unreadable table']) {
    test('an unreadable archive index preserves recoverable receipt order: $order', () {
      final question = say('user::before', '船到哪里了？', role: 'user');
      final archive = store.archiveId;
      final control = store.archive['control_revision']! as int;
      final path = '${store.databasePath}.screen-usage.sqlite';
      final invalidScreens = order == 'only invalid rows in the unreadable table';
      final tied = order == 'legacy with equal timestamps';
      final request = invalidScreens
          ? store.reserveRequest(category: 'chat', provider: 'local', model: 'model', inputTokens: 3, outputTokens: 3)!
          : null;
      if (request != null) store.markRequestSent(request);
      deferScreen('screen::first');
      if (order != 'one legacy table') {
        expect(store.deferConfirmedHostReply(source: question, requestId: 'host', controlRevision: control,
            text: '船在码头。', saidAt: DateTime.fromMillisecondsSinceEpoch(tied ? now : now - 1, isUtc: true)), isTrue);
      }
      if (request != null) {
        expect(store.deferCompletedChatReply(source: question, requestId: request, controlRevision: control,
            text: '灯还亮着。', saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true), provider: 'local',
            model: 'model', usage: {'terminal': 'complete'}), isTrue);
      }
      // Wall time can move backward between two inserts in the same table.
      if (order == 'unknown across tables') now -= 2;
      deferScreen('screen::last');
      store.close();
      final journal = sqlite3.open(path);
      if (invalidScreens) journal.execute("UPDATE shown_screen_lines SET checksum='invalid'");
      if (order != 'recorded across tables') {
        for (final trigger in journal.select("SELECT name FROM sqlite_schema WHERE type='trigger'")) {
          journal.execute('DROP TRIGGER ${trigger['name']}');
        }
        journal.execute('DROP TABLE original_receipt_order');
      } else {
        expect(journal.select('SELECT receipt_table FROM original_receipt_order NOT INDEXED ORDER BY rowid')
            .map((row) => row['receipt_table']), ['shown_screen_lines', 'confirmed_host_replies', 'shown_screen_lines']);
      }
      final index = journal.select("PRAGMA index_list('shown_screen_lines')").single['name'] as String;
      journal.close();
      damageUsagePage(path, index);
      final probe = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        expect(() => probe.select('SELECT * FROM shown_screen_lines WHERE archive_id=? ORDER BY rowid', [archive]),
            throwsA(isA<SqliteException>().having((e) => e.resultCode, 'archive index', SqlError.SQLITE_CORRUPT)));
        expect(probe.select('SELECT source_id FROM shown_screen_lines NOT INDEXED ORDER BY rowid')
            .map((row) => row['source_id']), ['screen::first', 'screen::last']);
      } finally {
        probe.close();
      }
      open();
      final expected = [
        'user::before',
        if (order == 'unknown across tables' || invalidScreens) 'reply:user::before:host',
        if (invalidScreens) 'reply:user::before:$request' else ...[
          'screen::first',
          if (order == 'recorded across tables') 'reply:user::before:host',
          'screen::last',
        ],
        if (tied) 'reply:user::before:host',
      ];
      expect(store.messages().map((row) => row['id']), expected);
      store.close();
      open();
      expect(store.messages().map((row) => row['id']), expected);
    });
  }

  for (final legacy in [false, true]) {
    for (final change in ['none', 'source', 'controls', 'both']) {
      test('only a current Host reply holds chat behind full usage (legacy: $legacy, changed: $change)', () {
        final question = say('user::source', '灯在哪里？', role: 'user');
        say('user::other', '另一个话题。', role: 'user');
        final originalControl = store.archive['control_revision']! as int;
        if (change != 'none') {
          store.editMessage(id: change == 'controls' ? 'user::other' : 'user::source',
              expectedSourceRev: 1, text: '改过的问题。');
        }
        final currentControl = store.archive['control_revision']! as int;
        // A late Host callback may hold the old source even after it sees newer controls.
        final replyControl = change == 'source' ? currentControl : originalControl;
        final currentSource = store.messages().firstWhere((row) => row['id'] == question['id']);
        expect(currentSource['source_rev'] == question['source_rev'], change == 'none' || change == 'controls');
        expect(currentControl == replyControl, change == 'none' || change == 'source');

        final request = store.reserveRequest(category: 'chat', provider: 'local', model: 'm',
            inputTokens: 2, outputTokens: 2)!;
        store.markRequestUncertain(request);
        expect(store.deferConfirmedHostReply(source: question, requestId: 'host', controlRevision: replyControl,
            text: '灯在岸边。', saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true)), isTrue);
        expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: request, provider: 'local', model: 'm',
            usage: {'terminal': 'complete', 'output_tokens': 2}, observedSentAtMs: now), isTrue);
        if (legacy) {
          final side = sqlite3.open('${store.databasePath}.screen-usage.sqlite');
          try {
            for (final row in side.select("SELECT name FROM sqlite_schema WHERE type='trigger'")) {
              side.execute("DROP TRIGGER ${row['name']}");
            }
            side.execute('DROP TABLE original_receipt_order');
          } finally {
            side.close();
          }
        }

        database.execute('''CREATE TABLE blocked(id INTEGER PRIMARY KEY AUTOINCREMENT);
          INSERT INTO blocked VALUES(9223372036854775807);
          CREATE TEMP TRIGGER full_usage BEFORE UPDATE OF raw_usage ON memory_requests
          BEGIN INSERT INTO blocked VALUES(NULL); END;''');
        final full = throwsA(isA<SqliteException>().having((error) => error.resultCode, 'usage write', SqlError.SQLITE_FULL));
        expect(() => database.execute('UPDATE memory_requests SET raw_usage=raw_usage WHERE id=?', [request]), full);
        void submit() => say('user::next', '继续。', role: 'user');
        if (change == 'none') {
          expect(submit, full);
          expect(store.messages().map((row) => row['id']), ['user::source', 'user::other']);
        } else {
          submit();
        }
        expect(store.requests().singleWhere((row) => row['id'] == request)['raw_usage'], isNull);
        database.execute('DROP TRIGGER full_usage');
        if (change == 'none') submit();
        store.close();
        open();
        expect(store.messages().map((row) => row['id']), [
          'user::source', 'user::other', if (change == 'none') 'reply:user::source:host', 'user::next',
        ]);
        expect(store.requests().singleWhere((row) => row['id'] == request)['output_tokens'], 2);
      });
    }
  }

  for (final recorded in [false, true]) {
    for (final cold in [false, true]) {
      test('readable originals from different tables keep their recoverable order (recorded=$recorded, cold=$cold)', () {
        final question = say('user::before', '灯在哪里？', role: 'user');
        final archive = store.archiveId;
        final control = store.archive['control_revision']! as int;
        final start = now;
        final request = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
            inputTokens: 3, outputTokens: 2)!;
        store.markRequestSent(request);
        now = start + 20;
        deferScreen('screen::first');
        expect(store.deferCompletedChatReply(source: question, requestId: request, controlRevision: control,
            text: '码头。', saidAt: DateTime.fromMillisecondsSinceEpoch(start + 30, isUtc: true),
            provider: 'local', model: 'model', usage: {'terminal': 'complete'}), isTrue);
        expect(store.deferConfirmedHostReply(source: question, requestId: 'host', controlRevision: control,
            text: '北岸。', saidAt: DateTime.fromMillisecondsSinceEpoch(start + 10, isUtc: true)), isTrue);
        // Its own table recorded this line second, even though the wall clock moved backwards.
        now = start + 5;
        deferScreen('screen::last');
        final side = sqlite3.open('${store.databasePath}.screen-usage.sqlite');
        try {
          expect(side.select('PRAGMA integrity_check').single.values.single, 'ok');
          for (final table in ['shown_screen_lines', 'confirmed_host_replies', 'completed_chat_replies']) {
            expect(side.select('SELECT rowid FROM $table WHERE archive_id=? ORDER BY rowid', [archive]), isNotEmpty);
          }
          if (!recorded) {
            for (final trigger in side.select("SELECT name FROM sqlite_schema WHERE type='trigger'")) {
              side.execute('DROP TRIGGER ${trigger['name']}');
            }
            side.execute('DROP TABLE original_receipt_order');
          }
        } finally {
          side.close();
        }
        if (cold) {
          store.close();
          open();
        }
        now = start + 40;
        say('user::after', '我看见了。', role: 'user');
        final light = 'reply:user::before:$request';
        final order = recorded
            ? ['screen::first', light, 'reply:user::before:host', 'screen::last']
            : ['reply:user::before:host', 'screen::first', 'screen::last', light];
        for (var pass = 0; pass < 2; pass++) {
          expect(store.messages().map((row) => row['id']), ['user::before', ...order, 'user::after']);
          if (pass == 0) {
            store.close();
            open();
          }
        }
      });
    }
  }

  test('an archived legacy screen copy does not hold back a reply behind an unreadable index', () {
    final question = say('user::before', '船到哪里了？', role: 'user');
    final control = store.archive['control_revision']! as int;
    final path = '${store.databasePath}.screen-usage.sqlite';
    say('screen::first', '灯是蓝色的。');
    deferScreen('screen::first');
    expect(store.deferConfirmedHostReply(source: question, requestId: 'host', controlRevision: control,
        text: '船在码头。', saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true)), isTrue);
    store.close();
    final journal = sqlite3.open(path);
    for (final trigger in journal.select("SELECT name FROM sqlite_schema WHERE type='trigger'")) {
      journal.execute('DROP TRIGGER ${trigger['name']}');
    }
    journal.execute('DROP TABLE original_receipt_order');
    expect(journal.select('SELECT source_id FROM shown_screen_lines').single['source_id'], 'screen::first');
    final index = journal.select("PRAGMA index_list('shown_screen_lines')").single['name'] as String;
    journal.close();
    damageUsagePage(path, index);
    const expected = ['user::before', 'screen::first', 'reply:user::before:host'];
    open();
    expect(store.messages().map((row) => row['id']), expected);
    store.close();
    open();
    expect(store.messages().map((row) => row['id']), expected);
  });

  for (final waiting in [false, true]) {
    test('Host recovery under storage pressure only holds chat for pending originals (originals: $waiting)', () {
      final id = store.reserveRequest(category: 'chat', provider: 'local', model: 'm', inputTokens: 2, outputTokens: 2)!;
      store.markRequestUncertain(id);
      expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: id, provider: 'local', model: 'm',
        usage: {'terminal': 'complete'}, observedSentAtMs: now), isTrue);
      if (waiting) deferScreen('screen::earlier');
      final path = '${store.databasePath}.screen-usage.sqlite';
      final side = sqlite3.open(path);
      side.execute('CREATE TABLE host_chat_snapshots(archive_id TEXT)');
      side.close();
      damageUsagePage(path, 'host_chat_snapshots');
      database.execute('''CREATE TABLE blocked(id INTEGER PRIMARY KEY AUTOINCREMENT);
        INSERT INTO blocked VALUES(9223372036854775807);
        CREATE TEMP TRIGGER stop_usage BEFORE UPDATE ON memory_requests BEGIN
          INSERT INTO blocked VALUES(NULL);
        END;''');
      final full = throwsA(isA<SqliteException>().having((e) => e.resultCode, 'full', SqlError.SQLITE_FULL));
      expect(() => database.execute('UPDATE memory_requests SET model=model'), full);
      store.retryDeferredHostChatUsage();
      if (waiting) {
        expect(() => say('user::new', '新消息', role: 'user'), full);
      } else {
        expect(say('user::new', '新消息', role: 'user')['id'], 'user::new');
      }
      database.execute('DROP TRIGGER stop_usage');
      store.retryDeferredHostChatUsage();
      expect(store.requests().singleWhere((row) => row['id'] == id)['sent_at_ms'], now);
      expect(store.messages().map((r) => r['id']), [if (waiting) 'screen::earlier' else 'user::new']);
    });
  }

  test('a live Host settles a notice before replaying the next mixed screen original', () {
    const model = 'deepseek-flash';
    final id = store.reserveRequest(category: 'notice', provider: 'deepseek', model: model,
        inputTokens: 1, outputTokens: 1)!;
    store.markRequestSent(id);
    const receipt = {'provider': 'deepseek', 'model': model, 'complete': true, 'terminal': 'complete',
      'input_uncached': 12, 'output_tokens': 8, 'stop_reason': 'end_turn', 'http_status': 200};
    expect(store.deferNoticeUsage(requestId: id, provider: 'deepseek', model: model, usage: receipt), isTrue);
    deferScreen('screen::notice-peer');
    final path = '${store.databasePath}.screen-usage.sqlite';
    final side = sqlite3.open(path);
    side.execute('CREATE TABLE host_chat_snapshots(archive_id TEXT)');
    side.close();
    damageUsagePage(path, 'host_chat_snapshots');

    database.execute('''CREATE TEMP TABLE at_replay(tokens INTEGER);
      CREATE TEMP TRIGGER watch_screen AFTER INSERT ON memory_messages WHEN NEW.id='screen::notice-peer'
      BEGIN INSERT INTO at_replay SELECT output_tokens FROM memory_requests WHERE category='notice'; END;''');
    store.retryDeferredHostChatUsage();
    store.retryDeferredHostChatUsage();
    final row = store.requests().singleWhere((r) => r['id'] == id);
    expect([row['terminal'], row['output_tokens']], ['complete', 8]);
    expect(database.select('SELECT tokens FROM at_replay').map((r) => r['tokens']), [8]);
    expect(store.messages().single['id'], 'screen::notice-peer');
  });

  test('Host recovery of a mixed journal keeps a reply awaiting its readable dispatch before a later screen line', () {
    final question = say('user::lamp', '岸边是什么？', role: 'user', offset: 0);
    final id = store.reserveRequest(category: 'chat', provider: 'local', model: 'model', inputTokens: 3, outputTokens: 3)!;
    store.markRequestUncertain(id);
    expect(store.deferCompletedChatReply(source: question, requestId: id,
        controlRevision: store.archive['control_revision']! as int, text: '白鹭。',
        saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true), provider: 'local', model: 'model',
        usage: {'terminal': 'complete'}), isTrue);
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: id, provider: 'local', model: 'model',
        usage: {'terminal': 'complete'}, observedSentAtMs: now), isTrue);
    deferScreen('screen::shore');
    final path = '${store.databasePath}.screen-usage.sqlite';
    final side = sqlite3.open(path);
    side.execute('CREATE TABLE host_chat_snapshots(archive_id TEXT)');
    side.close();
    damageUsagePage(path, 'host_chat_snapshots');
    store.retryDeferredHostChatUsage();
    expect(store.requests().singleWhere((row) => row['id'] == id)['sent_at_ms'], now);
    expect(store.messages().map((row) => row['id']), ['user::lamp', 'reply:user::lamp:$id', 'screen::shore']);
    store.close();
    open();
    expect(store.messages().map((row) => row['id']), ['user::lamp', 'reply:user::lamp:$id', 'screen::shore']);
  });

  test('unreadable receipt order does not isolate independently readable originals', () {
    final question = say('user::lamp', '岸边是什么？', role: 'user', offset: 0);
    final id = store.reserveRequest(category: 'chat', provider: 'local', model: 'model', inputTokens: 3, outputTokens: 3)!;
    store.markRequestUncertain(id);
    expect(store.deferCompletedChatReply(source: question, requestId: id,
        controlRevision: store.archive['control_revision']! as int, text: '白鹭。',
        saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true), provider: 'local', model: 'model',
        usage: {'terminal': 'complete'}), isTrue);
    deferScreen('screen::shore');
    final path = '${store.databasePath}.screen-usage.sqlite';
    store.close();
    final before = sqlite3.open(path);
    final index = before.select("PRAGMA index_list('original_receipt_order')").single['name'] as String;
    before.close();
    final fixTable = damageUsagePage(path, 'original_receipt_order');
    final fixIndex = damageUsagePage(path, index);
    final side = sqlite3.open(path);
    try {
      expect(side.select('SELECT words FROM completed_chat_replies').single['words'], '白鹭。');
      expect(side.select('SELECT source_id FROM shown_screen_lines').single['source_id'], 'screen::shore');
      expect(() => side.select('''SELECT o.rowid FROM completed_chat_replies r LEFT JOIN original_receipt_order o
        ON o.receipt_table='completed_chat_replies' AND o.slot=r.rowid'''),
          throwsA(isA<SqliteException>().having((error) => error.resultCode, 'SQLite result', SqlError.SQLITE_CORRUPT)));
    } finally {
      side.close();
    }
    open();
    expect(File(path).existsSync(), isTrue);
    fixIndex();
    fixTable();
    store.markRequestSent(id, observedAtMs: now);
    say('user::next', '几只？', role: 'user');
    expect(store.messages().map((row) => row['id']),
        [question['id'], 'reply:user::lamp:$id', 'screen::shore', 'user::next']);
  });

  test('readable originals precede a new input while a peer owns the damaged journal', () {
    final question = say('user::source', '灯亮了吗？', role: 'user');
    expect(store.deferConfirmedHostReply(source: question, requestId: 'host',
        controlRevision: store.archive['control_revision']! as int, text: '看到了。',
        saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true)), isTrue);
    deferScreen('screen::first');
    deferScreen('screen::second');
    final path = '${store.databasePath}.screen-usage.sqlite';
    final setup = sqlite3.open(path);
    setup.select('PRAGMA journal_mode=WAL');
    setup.close();
    damageOriginalTable(path, 'confirmed_host_replies');
    final peer = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
    try {
      say('user::after', '我也看到了。', role: 'user');
      expect(store.messages().map((row) => row['id']), [question['id'], 'screen::first', 'screen::second', 'user::after']);
      expect(File(path).existsSync(), isTrue);
      peer.execute('COMMIT');
    } finally {
      peer.close();
    }
    store.close();
    open();
    expect(store.messages().map((row) => row['id']), [question['id'], 'screen::first', 'screen::second', 'user::after']);
    expect(File(path).existsSync(), isFalse);
  });

  test('a cold archive waits for dispatch evidence before isolating a damaged original table', () {
    final question = say('user::original', '灯在哪儿？', role: 'user');
    final request = store.reserveRequest(category: 'chat', provider: 'local', model: 'whale',
        inputTokens: 10, outputTokens: 10)!;
    store.markRequestUncertain(request);
    final usage = {'terminal': 'complete', 'input_tokens': 3};
    expect(store.deferCompletedChatReply(source: question, requestId: request,
        controlRevision: store.archive['control_revision']! as int, text: '灯在东面。',
        saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true), provider: 'local', model: 'whale',
        usage: usage), isTrue);
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: request, provider: 'local', model: 'whale',
        observedSentAtMs: now, usage: usage), isTrue);
    final main = store.databasePath;
    final side = '$main.screen-usage.sqlite';
    expect(store.deferConfirmedHostReply(source: question, requestId: 'host',
        controlRevision: store.archive['control_revision']! as int, text: '天亮了。',
        saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true)), isTrue);
    damageOriginalTable(side, 'confirmed_host_replies');
    database.execute('CREATE TABLE storage_pressure(data BLOB)');
    store.close();
    database = sqlite3.open(main);
    database.execute('CREATE TEMP TRIGGER full_usage BEFORE UPDATE OF raw_usage ON memory_requests '
        'WHEN NEW.raw_usage IS NOT NULL BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END');
    final pages = database.select('PRAGMA page_count').single.values.single as int;
    database.execute('PRAGMA max_page_count=${pages + 8}');
    store = CompanionMemoryStore(database, nowMilliseconds: () => now);
    expect(() => say('user::later', '我也看到了。', role: 'user'),
        throwsA(isA<SqliteException>().having((e) => e.resultCode, 'full', SqlError.SQLITE_FULL)));
    expect(File(side).existsSync(), isTrue);
    expect(store.requests().single['sent_at_ms'], isNull);
    database.execute('DROP TRIGGER full_usage');
    say('user::later', '我也看到了。', role: 'user');
    expect(store.requests().single['sent_at_ms'], now);
    expect(store.messages().map((row) => row['id']), [question['id'], 'reply:user::original:$request', 'user::later']);
  });

  String legacyHostJournal() {
    final revision = store.archive['control_revision']! as int;
    final history = store.archive['history_after_seq']! as int;
    final delivery = store.rememberHostChatDelivery(hostKey: 'host', instanceId: 'instance', sessionId: 'bay',
        requestId: 'rpc', archiveId: store.archiveId, controlRevision: revision,
        historyAfterSeq: history, observedAt: now);
    expect(store.deferHostChatUsage(archiveId: store.archiveId, deliveryId: delivery['id']! as String,
        delivery: delivery, snapshot: {
          'v': 1, 'instanceId': 'instance', 'sessionId': 'bay', 'requestId': 'rpc',
          'binding': {'archiveId': store.archiveId, 'controlRevision': revision, 'historyAfterSeq': history},
          'state': 'settled', 'complete': false, 'revision': 5, 'gaps': ['no-call-observed'],
          'observedAdapterCalls': 0, 'activeCalls': 0, 'physicalRequests': null, 'receipts': <MemoryRow>[],
        }), isTrue);
    final path = '${store.databasePath}.screen-usage.sqlite';
    File('${store.databasePath}.host-usage.sqlite').renameSync(path);
    return path;
  }

  test('a damaged legacy Host table cannot overtake a temporarily full dispatch receipt', () {
    final question = say('user::original', '灯在哪儿？', role: 'user');
    final side = legacyHostJournal();
    final request = store.reserveRequest(category: 'chat', provider: 'local', model: 'whale',
        inputTokens: 10, outputTokens: 10)!;
    store.markRequestUncertain(request);
    final usage = {'terminal': 'complete', 'input_tokens': 3};
    expect(store.deferCompletedChatReply(source: question, requestId: request,
        controlRevision: store.archive['control_revision']! as int, text: '灯在东面。',
        saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true), provider: 'local', model: 'whale',
        usage: usage), isTrue);
    deferScreen('screen::later');
    expect(store.deferScreenUsage(archiveId: store.archiveId, requestId: request, provider: 'local', model: 'whale',
        observedSentAtMs: now, usage: usage), isTrue);
    final main = store.databasePath;
    database.execute('CREATE TABLE storage_pressure(data BLOB)');
    store.close();
    damageOriginalTable(side, 'observed_host_usage');
    final probe = sqlite3.open(side, mode: OpenMode.readOnly);
    try {
      expect(() => probe.select('SELECT * FROM observed_host_usage'), throwsA(isA<SqliteException>()
          .having((error) => error.resultCode, 'damaged Host table', SqlError.SQLITE_CORRUPT)));
      expect(probe.select('SELECT receipt_table FROM original_receipt_order ORDER BY rowid')
          .map((row) => row['receipt_table']), ['completed_chat_replies', 'shown_screen_lines']);
      expect(probe.select('SELECT * FROM confirmed_receipts'), hasLength(1));
    } finally {
      probe.close();
    }
    database = sqlite3.open(main);
    database.execute('CREATE TEMP TRIGGER full_usage BEFORE UPDATE OF raw_usage ON memory_requests '
        'WHEN NEW.raw_usage IS NOT NULL BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END');
    final pages = database.select('PRAGMA page_count').single.values.single as int;
    database.execute('PRAGMA max_page_count=${pages + 8}');
    store = CompanionMemoryStore(database, nowMilliseconds: () => now);
    expect(() => say('user::next', '看到了。', role: 'user'), throwsA(isA<SqliteException>()
        .having((error) => error.resultCode, 'full main archive', SqlError.SQLITE_FULL)));
    expect(store.requests().where((row) => row['id'] == request).single['sent_at_ms'], isNull);
    expect(store.messages().map((row) => row['id']), [question['id']]);
    database.execute('DROP TRIGGER full_usage');
    say('user::next', '看到了。', role: 'user');
    expect(store.messages().map((row) => row['id']),
        [question['id'], 'reply:user::original:$request', 'screen::later', 'user::next']);
  });

  test('a legacy Host recovery leaves earlier-room speech to its live display callback', () {
    final path = legacyHostJournal();
    final earlier = (history: (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int),
      id: 'screen::old-quay', sessionId: 'light:screen', characterId: character as String?, hostKey: null as String?,
      words: '旧灯塔亮着。', saidAtUtc: now, offsetMinutes: 0, saw: null as String?, appLabel: null as String?);
    expect(store.deferShownScreenOriginal(earlier), isTrue);
    final pending = {earlier.id};
    store.keepPendingEarlierPhoneScreens(pending, () => pending);
    damageOriginalTable(path, 'observed_host_usage');
    store.retryDeferredHostChatUsage();
    expect(store.messages(), isEmpty);
    expect(File(path).existsSync(), isTrue);
    say('screen::new-quay', '新码头有人挥手。', offset: 0);
    store.saveShownScreenOriginal(earlier);
    pending.clear();
    store.retryDeferredHostChatUsage();
    store.close();
    open();
    expect(store.messages().map((r) => r['text']), ['新码头有人挥手。', '旧灯塔亮着。']);
    expect(File(path).existsSync(), isFalse);
  });

  test('an older Host usage table cannot isolate a healthy pending Light reply', () {
    final q = say('user::estuary', '海湾里有什么？', role: 'user', offset: 0);
    final revision = store.archive['control_revision']! as int;
    final path = legacyHostJournal();
    final light = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 10, outputTokens: 10)!;
    store.markRequestUncertain(light);
    expect(store.deferCompletedChatReply(source: q, requestId: light, controlRevision: revision,
        text: '有两只白鹭。', saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
        provider: 'local', model: 'model', usage: {'terminal': 'complete'}), isTrue);
    deferScreen('screen::estuary');
    store.close();
    damageOriginalTable(path, 'observed_host_usage');
    final reader = sqlite3.open(path);
    try {
      expect(() => reader.select('SELECT * FROM observed_host_usage'),
          throwsA(isA<SqliteException>().having((e) => e.resultCode, 'legacy usage page', SqlError.SQLITE_CORRUPT)));
      expect(reader.select('SELECT request_id FROM completed_chat_replies').single['request_id'], light);
    } finally {
      reader.close();
    }
    open();
    say('user::next', '看见蓝灯了。', role: 'user', offset: 0);
    expect(store.messages().map((r) => r['text']), ['海湾里有什么？', '灯是蓝色的。', '看见蓝灯了。']);
    expect(directory.listSync().where((f) => f.uri.pathSegments.last.startsWith('${File(path).uri.pathSegments.last}.unreadable-')), isEmpty);
    store.close();
    open();
    expect(File(path).existsSync(), isTrue);
    final retained = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      expect(retained.select('''SELECT request_id FROM completed_chat_replies r JOIN original_receipt_order o
        ON o.receipt_table='completed_chat_replies' AND o.slot=r.rowid''').single['request_id'], light);
    } finally {
      retained.close();
    }
    store.markRequestSent(light, observedAtMs: now);
    say('user::after', '它们飞起来了。', role: 'user', offset: 0);
    store.close();
    open();
    expect(store.messages().map((r) => r['text']), ['海湾里有什么？', '灯是蓝色的。', '看见蓝灯了。', '有两只白鹭。', '它们飞起来了。']);
    expect(directory.listSync().whereType<File>().where((f) => f.path.contains('.unreadable-') &&
        !f.path.endsWith('-wal') && !f.path.endsWith('-shm') && !f.path.endsWith('-journal')), hasLength(1));
  });

  for (final broken in ['shown_screen_lines', 'confirmed_host_replies']) {
    for (final deleted in [false, true]) {
      test('a damaged $broken and usage page preserve a pending Light reply (deleted: $deleted)', () {
        final question = say('user::origin', '河口有什么？', role: 'user', offset: 0);
        final control = store.archive['control_revision']! as int;
        final at = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
        final light = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
            inputTokens: 10, outputTokens: 10)!;
        store.markRequestUncertain(light);
        expect(store.deferCompletedChatReply(source: question, requestId: light, controlRevision: control,
            text: '远处有一艘渡船。', saidAt: at, provider: 'local', model: 'model',
            usage: {'terminal': 'complete'}), isTrue);
        expect(store.deferConfirmedHostReply(source: question, requestId: 'host', controlRevision: control,
            text: '岸边有一盏灯。', saidAt: at), isTrue);
        deferScreen('screen::river');
        final path = '${store.databasePath}.screen-usage.sqlite';
        store.close();
        for (final table in ['receipts', broken]) {
          damageOriginalTable(path, table);
        }
        final probe = sqlite3.open(path);
        try {
          for (final table in ['receipts', broken]) {
            expect(() => probe.select('SELECT * FROM $table'), throwsA(isA<SqliteException>().having(
                (e) => e.resultCode, 'damaged page', SqlError.SQLITE_CORRUPT)));
          }
          expect(probe.select('SELECT * FROM original_receipt_order'), hasLength(3));
        } finally {
          probe.close();
        }
        open();
        say('user::later', '我也看见了。', role: 'user', offset: 0);
        final words = ['河口有什么？', broken == 'shown_screen_lines' ? '岸边有一盏灯。' : '灯是蓝色的。', '我也看见了。'];
        for (var read = 0; read < 2; read++) {
          expect(store.messages().map((r) => r['text']), words);
          if (broken != 'shown_screen_lines') expect(store.screenMessageAnswered('screen::river'), isTrue);
          expect(File(path).existsSync(), isTrue);
          expect(directory.listSync().where((f) => f.uri.pathSegments.last.startsWith('${File(path).uri.pathSegments.last}.unreadable-')), isEmpty);
          final reader = sqlite3.open(path, mode: OpenMode.readOnly);
          try {
            final remaining = reader.select('''SELECT r.request_id, r.words FROM completed_chat_replies r
              JOIN original_receipt_order o ON o.receipt_table='completed_chat_replies' AND o.slot=r.rowid''');
            expect(remaining.map((r) => [r['request_id'], r['words']]), [[light, '远处有一艘渡船。']]);
          } finally {
            reader.close();
          }
          if (read == 0) {
            store.close();
            open();
          }
        }
        if (deleted) {
          store.deleteMessage(id: 'user::origin', expectedSourceRev: 1);
        }
        store.markRequestSent(light, observedAtMs: now);
        say('user::after', '那边亮了。', role: 'user', offset: 0);
        store.close();
        open();
        expect(store.messages().map((r) => r['text']), [
          if (!deleted) words.first, ...words.skip(1), if (!deleted) '远处有一艘渡船。', '那边亮了。',
        ]);
        expect(directory.listSync().where((f) => f.uri.pathSegments.last.startsWith('${File(path).uri.pathSegments.last}.unreadable-')), hasLength(1));
      });
    }
  }

  for (final broken in ['shown_screen_lines', 'completed_chat_replies', 'confirmed_host_replies']) {
    for (final restart in [false, true]) {
      test('healthy confirmations survive a damaged $broken table (restart: $restart)', () {
        final question = say('user::original', '灯塔在什么地方？', role: 'user');
        final revision = store.archive['control_revision']! as int;
        final light = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
            inputTokens: 10, outputTokens: 10)!;
        store.markRequestSent(light);
        expect(store.deferConfirmedHostReply(source: question, requestId: 'host', controlRevision: revision,
            text: '在港口。', saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true)), isTrue);
        deferScreen('screen::first');
        expect(store.deferCompletedChatReply(source: question, requestId: light, controlRevision: revision,
            text: '在北边。', saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
            provider: 'local', model: 'model', usage: {'terminal': 'complete'}), isTrue);
        deferScreen('screen::last');
        final path = '${store.databasePath}.screen-usage.sqlite';
        damageOriginalTable(path, broken);
        final probe = sqlite3.open(path);
        try {
          expect(() => probe.select('SELECT * FROM $broken'), throwsA(isA<SqliteException>().having(
              (e) => e.resultCode, 'damaged original table', SqlError.SQLITE_CORRUPT)));
          expect(probe.select('SELECT * FROM original_receipt_order'), hasLength(4));
          final healthy = broken == 'shown_screen_lines' ? 'confirmed_host_replies' : 'shown_screen_lines';
          expect(probe.select('SELECT * FROM $healthy'), isNotEmpty);
        } finally {
          probe.close();
        }
        if (restart) {
          store.close();
          open();
        }
        say('user::after', '说下去。', role: 'user');
        final expected = [
          question['id'],
          if (broken != 'confirmed_host_replies') 'reply:user::original:host',
          if (broken != 'shown_screen_lines') 'screen::first',
          if (broken != 'completed_chat_replies') 'reply:user::original:$light',
          if (broken != 'shown_screen_lines') 'screen::last',
          'user::after',
        ];
        expect(store.messages().map((row) => row['id']), expected);
        expect(directory.listSync().where((f) => f.uri.pathSegments.last.startsWith('${File(path).uri.pathSegments.last}.unreadable-')), hasLength(1));
        store.close();
        open();
        expect(store.messages().map((row) => row['id']), expected);
      });
    }
  }

  test('screen and confirmed chat receipts keep their common order across process restarts', () {
    final question = say('user::original', '灯塔在什么地方？', role: 'user');
    final revision = store.archive['control_revision']! as int;
    final light = store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
        inputTokens: 10, outputTokens: 10)!;
    store.markRequestSent(light);
    expect(store.deferConfirmedHostReply(source: question, requestId: 'host', controlRevision: revision,
        text: '在港口。', saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true)), isTrue);
    deferScreen('screen::first');
    expect(store.deferCompletedChatReply(source: question, requestId: light, controlRevision: revision,
        text: '在北边。', saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
        provider: 'local', model: 'model', usage: {'terminal': 'complete'}), isTrue);
    deferScreen('screen::last');
    store.close();
    open();
    say('user::reply', '这盏灯是蓝色的。', role: 'user');
    for (var read = 0; read < 2; read++) {
      expect(store.messages().map((row) => row['id']), [
        question['id'], 'reply:user::original:host', 'screen::first',
        'reply:user::original:$light', 'screen::last', 'user::reply',
      ]);
      expect(store.screenMessageAnswered('screen::last'), isTrue);
      if (read == 0) {
        store.close();
        open();
      }
    }
  });

  for (final host in [false, true]) {
    for (final restart in [false, true]) {
      test('a screen line kept during a live write lock follows the earlier completed reply (host: $host, restart: $restart)', () {
        final question = say('user::original', '那盏灯在哪？', role: 'user');
        final control = store.archive['control_revision']! as int;
        final request = host ? 'host-request' : store.reserveRequest(category: 'chat', provider: 'local', model: 'model',
            inputTokens: 10, outputTokens: 10)!;
        if (!host) store.markRequestSent(request);
        final line = (history: (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int),
          id: 'screen::waiting', sessionId: 'light:screen', characterId: character as String?, hostKey: null as String?,
          words: '蓝灯亮起来了。', saidAtUtc: now, offsetMinutes: 0, saw: null as String?, appLabel: null as String?);
        final writer = sqlite3.open(store.databasePath)..execute('BEGIN IMMEDIATE');
        try {
          final time = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
          final kept = host
              ? store.deferConfirmedHostReply(source: question, requestId: request, controlRevision: control,
                  text: '就在港口。', saidAt: time)
              : store.deferCompletedChatReply(source: question, requestId: request, controlRevision: control,
                  text: '就在港口。', saidAt: time, provider: 'local', model: 'model', usage: {'terminal': 'complete'});
          expect(kept, isTrue);
          expect(() => store.saveShownScreenOriginal(line), throwsA(isA<SqliteException>()));
          expect(store.deferShownScreenOriginal(line), isTrue);
        } finally {
          writer.close();
        }
        if (restart) {
          store.close();
          open();
        }
        store.saveShownScreenOriginal(line);
        say('user::reply', '我也看见了。', role: 'user');
        final ids = [question['id'], 'reply:user::original:$request', line.id, 'user::reply'];
        expect(store.messages().map((r) => r['id']), ids);
        store.close();
        open();
        expect(store.messages().map((r) => r['id']), ids);
      });
    }
  }

  test('the first screen receipt written after downgrade follows the earlier confirmed reply', () {
    final question = say('user::original', '灯塔在什么地方？', role: 'user');
    final path = store.databasePath;
    final earlierGrant = store.shownScreenMemoryGrant;
    final fields = [store.archiveId, 'screen::from-older-writer', store.archive['history_after_seq'],
      'light:screen', character, null, '灯是蓝色的。', now, 0, null, null];
    final checksum = sha256.convert(utf8.encode(jsonEncode([...fields, earlierGrant])));
    expect(store.deferConfirmedHostReply(source: question, requestId: 'host',
        controlRevision: store.archive['control_revision']! as int,
        text: '在港口。', saidAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true)), isTrue);
    store.close();
    // The previous writer knows only its original table and checksum. It can
    // open while the journal is unavailable and write later without replaying.
    final older = sqlite3.open('$path.screen-usage.sqlite');
    try {
      older.execute('''CREATE TABLE IF NOT EXISTS shown_screen_lines (
        archive_id TEXT NOT NULL, source_id TEXT NOT NULL, cutoff INTEGER NOT NULL,
        session_id TEXT NOT NULL, character_id TEXT, host_key TEXT, words TEXT NOT NULL,
        said_at INTEGER NOT NULL, offset_minutes INTEGER NOT NULL, saw TEXT, app_label TEXT,
        checksum TEXT NOT NULL, PRIMARY KEY(archive_id,source_id)
      )''');
      older.execute('INSERT OR IGNORE INTO shown_screen_lines VALUES(?,?,?,?,?,?,?,?,?,?,?,?)',
          [...fields, 'v2:$earlierGrant:$checksum']);
    } finally {
      older.close();
    }
    open();
    expect(store.messages().map((r) => r['id']), [
      question['id'], 'reply:user::original:host', 'screen::from-older-writer',
    ]);
  });

  test('an exclusive receipt lock leaves settled cleanup pending without the normal writer wait', () {
    const id = 'screen::saved';
    deferScreen(id);
    final archive = store.archiveId;
    final lock = sqlite3.open('${store.databasePath}.screen-usage.sqlite')..execute('BEGIN EXCLUSIVE');
    try {
      final wait = Stopwatch()..start();
      expect(store.discardShownScreenReceipt(archiveId: archive, sourceId: id), isFalse);
      wait.stop();
      expect(wait.elapsed, lessThan(const Duration(seconds: 1)));
      expect(lock.select('SELECT source_id FROM shown_screen_lines').single['source_id'], id);
    } finally {
      lock.close();
    }
    expect(store.discardShownScreenReceipt(archiveId: archive, sourceId: id), isTrue);
    final check = sqlite3.open('${store.databasePath}.screen-usage.sqlite');
    try {
      expect(check.select('SELECT source_id FROM shown_screen_lines'), isEmpty);
    } finally {
      check.close();
    }
  });

  test('a damaged screen receipt does not block the next original on reopen', () {
    final path = store.databasePath;
    for (final id in ['damaged', 'sound']) {
      expect(store.deferShownScreenOriginal((
        history: (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int),
        id: 'screen::$id', sessionId: store.lightSessionId, characterId: character, hostKey: null,
        words: id, saidAtUtc: now, offsetMinutes: 0, saw: null, appLabel: null,
      )), isTrue);
    }
    final journal = sqlite3.open('$path.screen-usage.sqlite');
    try {
      journal.execute("UPDATE shown_screen_lines SET checksum=CAST(checksum AS BLOB) WHERE source_id='screen::damaged'");
    } finally {
      journal.close();
    }
    final reopened = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => now);
    addTearDown(reopened.close);
    expect(reopened.messages().map((row) => row['text']), ['sound']);
  });

  for (final delayed in [false, true]) {
    for (final permission in ['keep', 'off at display', 'turn off', 'turn off and on', 'unrelated edit']) {
      test('shown original keeps display permission: delayed=$delayed, $permission', () {
        const id = 'screen::draw', words = '蓝色抽屉里有一张画。';
        final path = store.databasePath;
        if (permission == 'unrelated edit') say('other', '另一条普通聊天。');
        if (permission == 'off at display') store.setScreenMemoryEnabled(false);
        final line = (
          history: (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int),
          id: id, sessionId: store.lightSessionId, characterId: character, hostKey: null,
          words: words, saidAtUtc: now, offsetMinutes: 0, saw: '抽屉', appLabel: null,
        );
        if (delayed) {
          final writer = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
          try {
            expect(store.deferShownScreenOriginal(line), isTrue);
          } finally {
            writer.close();
          }
        } else {
          store.saveShownScreenOriginal(line);
        }
        store.close();
        final side = delayed ? (sqlite3.open('$path.screen-usage.sqlite')..execute('BEGIN EXCLUSIVE')) : null;
        try {
          open();
          if (permission.startsWith('turn off')) store.setScreenMemoryEnabled(false);
          if (permission == 'turn off and on') store.setScreenMemoryEnabled(true);
          if (permission == 'unrelated edit') {
            store.editMessage(id: 'other', expectedSourceRev: 1, text: '改过的普通聊天。');
          }
        } finally {
          side?.close();
        }
        final parent = store.nextAgentMaintenance(kind: 'extract', offsetMinutes: 0,
            estimateTokens: (text) => text.length, forceTail: true);
        final offered = parent == null ? <MemoryRow>[] : (begin(parent, role: character)['sources']! as List).cast<MemoryRow>();
        final visible = store.messages().where((row) => row['id'] == id).single;
        expect([visible['text'], visible['character_id'], visible['source_rev']], [words, character, 1]);
        final eligible = permission == 'keep' || permission == 'unrelated edit';
        expect(offered.any((row) => row['id'] == id), eligible);
        if (!eligible) expect(visible['extraction_reason'], 'screen_memory_disabled');
      });
    }
  }

  for (final extracted in [false, true]) {
    test('an equivalent edit after re-enabling screen memory keeps its original retirement (extracted=$extracted)', () {
      const id = 'screen::lamp';
      say(id, 'Lamp 亮了。');
      if (extracted) {
        final turn = begin(claim(), role: character);
        store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
        now += Duration.millisecondsPerDay;
        begin(claim(kind: 'organize'));
      }
      store.setScreenMemoryEnabled(false);
      final original = store.messages().single;
      expect([original['extraction_state'], original['extraction_reason']],
          [extracted ? 'done' : 'skipped', 'screen_memory_disabled']);
      store.setScreenMemoryEnabled(true);

      for (final (revision, text) in [(1, 'LAMP  亮了。'), (2, 'lamp 亮了。')]) {
        store.editMessage(id: id, expectedSourceRev: revision, text: text);
        final visible = store.messages().single;
        expect([visible['text'], visible['source_rev']], [text, revision + 1]);
        expect([visible['extraction_state'], visible['extraction_reason']], ['skipped', 'screen_memory_disabled']);
        expect(store.nextAgentMaintenance(kind: 'extract', offsetMinutes: 0,
            estimateTokens: (text) => text.length, forceTail: true), isNull);
      }

      store.editMessage(id: id, expectedSourceRev: 3, text: 'Lamp 熄灭了。');
      final sources = (begin(claim(), role: character)['sources']! as List).cast<MemoryRow>();
      expect(sources.map((source) => source['id']), [id]);
    });
  }

  for (final view in ['model', 'display log', 'delivery', 'extract', 'organize']) {
    test('a damaged screen text leaves its neighboring originals available for $view', () {
      const healthy = 'screen::lamp', bad = 'screen::unreadable', user = 'user::next';
      say(healthy, '左边的蓝灯亮了。', offset: 0);
      say(bad, '旧记录。', offset: 0);
      say(user, '我看到了。', role: 'user', offset: 0);
      // SQLite can still read a structurally valid record whose text cell lost its storage type.
      database.execute("UPDATE memory_messages SET text=CAST(text AS BLOB) WHERE id=?", [bad]);
      store.close();
      open();
      expect(database.select('PRAGMA integrity_check').single.values.single, 'ok');
      if (view == 'model') {
        expect(store.modelMessages(sessionId: 'light:screen', characterId: character, idPrefix: 'screen::', limit: 1)
            .map((r) => r['id']), [healthy]);
      } else if (view == 'display log') {
        expect(store.screenMessagesForLog(hostSessionId: 'room', phoneSessionId: 'light:screen', characterId: character)
            .map((r) => r['id']), [healthy]);
      } else if (view == 'delivery') {
        expect(store.screenLineTextForDelivery(bad, archiveId: store.archiveId), isNull);
        expect(store.screenLineTextForDelivery(healthy, archiveId: store.archiveId), '左边的蓝灯亮了。');
      } else {
        if (view == 'organize') now += Duration.millisecondsPerDay;
        final parent = claim(kind: view);
        final role = (parent['scope_characters']! as List).first as String?;
        expect((begin(parent, role: role)['sources']! as List).cast<MemoryRow>().map((r) => r['id']), [healthy, user]);
      }
      if (view == 'extract') {
        expect(store.messages().singleWhere((r) => r['id'] == bad)['extraction_reason'], 'unreadable_screen_text');
      }
      expect(store.messages().map((r) => r['id']), [healthy, bad, user]);
      expect(database.select('SELECT typeof(text) AS type FROM memory_messages WHERE id=?', [bad]).single['type'], 'blob');
    });
  }

  for (final action in ['edit', 'equivalent retired edit', 'changed retired edit', 'invalid retired edit', 'delete']) {
    test('a damaged screen text can be explicitly repaired or removed: $action', () {
      const id = 'screen::bad';
      final correction = action == 'equivalent retired edit' ? 'lamp   亮了。' : '远处又亮起一盏灯。';
      say(id, 'Lamp 亮了。');
      if (action.endsWith('retired edit')) {
        store.setScreenMemoryEnabled(false);
        store.setScreenMemoryEnabled(true);
      }
      if (action.startsWith('equivalent') || action.startsWith('changed')) {
        database.execute('UPDATE memory_messages SET text=CAST(text AS BLOB) WHERE id=?', [id]);
      } else {
        database.execute("UPDATE memory_messages SET text=x'FF80' WHERE id=?", [id]);
      }
      store.close();
      open();
      if (action == 'delete') {
        store.deleteMessage(id: id, expectedSourceRev: 1);
        expect(store.messages(), isEmpty);
        return;
      }
      expect(store.editMessage(id: id, expectedSourceRev: 1, text: correction)['source_rev'], 2);
      expect(store.messages().single['text'], correction);
      final parent = store.nextAgentMaintenance(kind: 'extract', offsetMinutes: 0,
          estimateTokens: (s) => s.length, forceTail: true);
      if (action == 'equivalent retired edit') {
        expect(parent, isNull);
      } else {
        final sources = (begin(parent!, role: character)['sources']! as List).cast<MemoryRow>();
        expect(sources.single['text'], correction);
      }
    });
  }

  String saveScreenFact(String fact) {
    final seed = say('user::seed-$fact', fact, role: 'user');
    final chat = store.beginAgentTurn(
      messageId: seed['id']! as String, expectedSourceRev: 1, shownCardRevisions: const {},
    );
    final card = write(chat, 'save', 'remember', {'collection': 'our_story', 'text': fact});
    expect(card.applied, isTrue);
    store.closeAgentTurn(chat['id']! as String);
    return card.targetId!;
  }

  for (final mark in ['[表情:开心]', '[动[表情:开心]作:点头]']) {
    for (final editAfter in [false, true]) {
      test('forgetting a displayed screen fact survives a direction edit: $mark after=$editAfter', () {
        const fact = '栈桥边的灯。', screen = 'screen::lamp';
        const left = '左岸🌉亮了，', right = '，右岸亮了。';
        final card = saveScreenFact('栈桥边的灯。');
        final text = '$left栈桥$mark边的灯$right';
        say(screen, '$left栈桥边的灯$right');
        if (!editAfter) {
          store.editMessage(id: screen, expectedSourceRev: 1, text: text);
        }
        store.deleteCard(id: card, expectedRowRev: 1);
        if (editAfter) {
          store.editMessage(id: screen, expectedSourceRev: 1, text: text);
        }
        store.close();
        open();
        final turn = begin(claim(), role: character);
        final source = (turn['sources']! as List).cast<MemoryRow>().single;
        expect(source['text'], '$left\n$right');
        expect(store.messages().singleWhere((row) => row['id'] == screen)['text'], text);
        final denied = write(turn, 'old-fact', 'remember', {
          'text': fact, 'collection': 'our_story', 'sources': [screen],
        });
        expect(denied.code, 'source_fact_forgotten');
        final kept = write(turn, 'other-facts', 'remember', {
          'text': '左岸和右岸都亮了。', 'collection': 'our_story', 'sources': [screen],
        });
        expect(kept.applied, isTrue);
        final proof = (store.cards().singleWhere((row) => row['id'] == kept.targetId)['evidence']! as List)
            .cast<MemoryRow>();
        expect(proof.map((row) => row['quote']), unorderedEquals([left, right]));
        expect(proof.map((row) => row['support_group']).toSet(), hasLength(1));
        store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
        store.close();
        open();
        expect(store.memoryRetrievalCandidates(characterId: character, input: fact).map((row) => row['text']),
            isNot(contains(fact)));
      });
    }
  }

  test('a new spoken confirmation across a direction can restate a forgotten screen fact', () {
    const fact = '栈桥边的灯。', old = 'screen::old', fresh = 'screen::fresh';
    final card = saveScreenFact('栈桥边的灯。');
    say(old, '左岸亮了，栈桥边的灯，右岸亮了。');
    store.deleteCard(id: card, expectedRowRev: 1);
    say(fresh, '栈桥[表情:开心]边的灯。');
    final turn = begin(claim(), role: character);
    expect(write(turn, 'only-old', 'remember', {
      'text': fact, 'collection': 'our_story', 'sources': [old],
    }).code, 'source_fact_forgotten');
    expect(write(turn, 'confirmed', 'remember', {
      'text': fact, 'collection': 'our_story', 'sources': [old, fresh],
    }).applied, isTrue);
  });

  test('a direction outside the forgotten screen fact does not become an extraction source', () {
    final card = saveScreenFact('栈桥边的灯。');
    say('screen::only', '【动作：点头】栈桥[表情:开心]边的灯。');
    store.deleteCard(id: card, expectedRowRev: 1);
    store.close();
    open();
    expect(store.nextAgentMaintenance(kind: 'extract', offsetMinutes: 0,
        estimateTokens: (text) => text.length, forceTail: true), isNull);
  });

  for (final maskedLabel in [false, true]) {
    for (final actuallySpoken in [false, true]) {
      test('only a spoken screen confirmation can restore a fact: cut=$maskedLabel spoken=$actuallySpoken', () {
        const lamp = '栈桥边的灯。', envelope = '橙色信封。';
        final oldCard = saveScreenFact(lamp), second = saveScreenFact(envelope);
        const old = 'screen::old', fresh = 'screen::fresh';
        say(old, '左岸🌉亮了，栈桥边的灯，另一岸也亮了。');
        store.deleteCard(id: oldCard, expectedRowRev: 1);
        say(fresh, '春天来了。');
        store.editMessage(id: fresh, expectedSourceRev: 1, text: actuallySpoken
            ? '春天来了。【动作:抬头。橙色信封。低头】栈桥[表情:开心]边的灯。'
            : '春天来了。【动作:抬头。橙色信封。栈桥边的灯。低头】雨停了。');
        if (maskedLabel) {
          store.deleteCard(id: second, expectedRowRev: 1);
        }
        store.close();
        open();
        final turn = begin(claim(), role: character);
        final result = write(turn, 'confirm', 'remember', {
          'text': lamp, 'collection': 'our_story', 'sources': [old, fresh],
        });
        expect(result.applied, actuallySpoken);
        if (!actuallySpoken) {
          expect(result.code, 'source_fact_forgotten');
        }
      });
    }
  }

  for (final cutLabel in [false, true]) {
    test('maintenance reads displayed screen words and cites contiguous originals: cut=$cutLabel', () {
      const id = 'screen::dock', left = '栈桥🌉', right = '边的灯。';
      final card = cutLabel ? saveScreenFact('橙色信封。') : null;
      final raw = cutLabel ? '$left【动作:抬头。橙色信封。低头】$right' : '【动作:点头】$left[emotion:happy]$right';
      say(id, '栈桥的另一边。');
      store.editMessage(id: id, expectedSourceRev: 1, text: raw);
      if (card != null) {
        store.deleteCard(id: card, expectedRowRev: 1);
      }
      store.close();
      open();
      final turn = begin(claim(), role: character);
      final source = (turn['sources']! as List).cast<MemoryRow>().single;
      expect([source['id'], source['source_rev'], source['text']], [id, 2, '$left$right']);
      final saved = write(turn, 'save-dock', 'remember', {
        'collection': 'our_story', 'text': '栈桥边还有一盏灯。', 'sources': [id],
      });
      expect(saved.applied, isTrue);
      final proof = (store.cards().singleWhere((row) => row['id'] == saved.targetId)['evidence']! as List)
          .cast<MemoryRow>();
      expect(proof.map((row) => row['quote']), unorderedEquals([left, right]));
      expect(proof.map((row) => row['support_group']).toSet(), hasLength(1));
      expect(store.messages().singleWhere((row) => row['id'] == id)['text'], raw);
    });
  }

  test('batch extraction separates literal proof around a screen mark and keeps ordinary user text', () {
    const raw = '左🌉[动作:点头]右。';
    say('screen::dock', raw);
    say('user::literal', raw, role: 'user');
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
    final entries = (extractionInput(batch, processedAtUtc: now)['source']! as List).cast<MemoryRow>();
    expect(entries.singleWhere((row) => row['id'] == 'screen::dock')['quote_parts'], ['左🌉', '右。']);
    expect(entries.singleWhere((row) => row['id'] == 'user::literal')['text'], raw);
  });

  for (final storage in ['original bytes', 'invalid bytes', 'shorter bytes']) {
    test('a repaired screen source keeps a previously forgotten fact excluded: $storage', () {
      const id = 'screen::damaged', fact = '紫色头盔。';
      final row = say(id, '$fact灯塔亮了。');
      final old = jsonEncode([{
        'text': fact, 'after_seq': row['first_seq'], 'v19_rev': 1, 'v19_spans': [[0, fact.length]],
      }]);
      database.execute('UPDATE memory_events SET excluded_facts=? WHERE seq=?', [old, row['event_seq']]);
      if (storage == 'original bytes') {
        database.execute('UPDATE memory_messages SET text=CAST(text AS BLOB) WHERE id=?', [id]);
      } else if (storage == 'invalid bytes') {
        database.execute("UPDATE memory_messages SET text=x'FF80' WHERE id=?", [id]);
      } else {
        database.execute("UPDATE memory_messages SET text=CAST('短' AS BLOB) WHERE id=?", [id]);
      }
      store.close();
      open();
      store.editMessage(id: id, expectedSourceRev: 1, text: '$fact窗边亮了蓝灯。');
      final sources = (begin(claim(), role: character)['sources']! as List).cast<MemoryRow>();
      expect(sources.single['text'], contains('窗边亮了蓝灯'));
      expect(sources.single['text'], isNot(contains('紫色头盔')));
      expect(store.messages().single['source_rev'], 2);
    });
  }

  for (final kind in ['extract', 'organize']) {
    for (final mixed in [false, true]) {
      test('old silent screen originals do not buy a maintenance turn: $kind mixed=$mixed', () {
        const hidden = 'screen::old-blank', user = 'user::reply';
        say(hidden, '\u200b\u2060', offset: 0);
        if (mixed) say(user, '我看到了。', role: 'user', offset: 0);
        store.close();
        open();
        now += kind == 'organize' ? Duration.millisecondsPerDay : 130000;
        MemoryRow? poll() => store.nextAgentMaintenance(kind: kind, offsetMinutes: 0, estimateTokens: (s) => s.length);
        final parent = poll();
        if (mixed) {
          expect(parent, isNotNull);
          for (final role in (parent!['scope_characters']! as List).cast<String?>()) {
            final turn = begin(parent, role: role);
            expect((turn['sources']! as List).cast<MemoryRow>().map((r) => r['id']), [user]);
            expect(store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true), isTrue);
          }
        } else {
          expect(parent, isNull);
          expect(poll(), isNull);
        }
        expect(store.messages().map((r) => r['id']), [hidden, if (mixed) user]);
        if (kind == 'extract') {
          expect(store.archive['cursor_seq'], store.messages().last['event_seq']);
          store.editMessage(id: hidden, expectedSourceRev: 1, text: '灯亮了❤️。');
          now += 130000;
          final corrected = begin(poll()!, role: character);
          expect((corrected['sources']! as List).cast<MemoryRow>().map((r) => r['id']), [hidden]);
        }
      });
    }
  }

  for (final (label, intervening, expected) in [
    ('old invisible screen', 'screen:room:hidden', true),
    ('ordinary assistant', 'assistant:room:aside', false),
    ('other visible screen', 'screen:room:other', false),
  ]) {
    test('screen response after restart crosses only an old invisible screen: $label', () {
      const visible = 'screen:room:lamp', user = 'user:room:answer';
      say(visible, '门口亮起了蓝灯。', sourceHostKey: 'host:a');
      say(intervening, label == 'other visible screen' ? '另一盏灯。' : '\u2060\u200b', sourceHostKey: 'host:a');
      final first = begin(claim(), role: character);
      store.finishAgentMaintenance(turnId: first['id']! as String, complete: true);
      now += 3000;
      say(user, '那盏蓝灯我也看到了。', role: 'user', sourceHostKey: 'host:a');
      store.close();
      open();

      final turn = begin(claim(), role: character);
      final ids = (turn['sources']! as List).cast<MemoryRow>().map((r) => r['id']).toList();
      expect([store.screenMessageAnswered(visible), store.screenMessageAnswered(intervening), ids], [
        expected, label == 'other visible screen', [if (expected) visible, if (label == 'other visible screen') intervening, user],
      ]);
      expect(store.messages().map((r) => r['id']), [visible, intervening, user]);
    });
  }

  test('direction-only edits keep the answer with the last spoken screen line after restart', () {
    const screen = 'screen:room:lamp', between = 'screen:room:door', user = 'user:room:answer';
    say(screen, '门口亮起了蓝灯。', sourceHostKey: 'host:a');
    say(between, '门打开了。', sourceHostKey: 'host:a');
    final first = begin(claim(), role: character);
    store.finishAgentMaintenance(turnId: first['id']! as String, complete: true);
    store.editMessage(id: between, expectedSourceRev: 1, text: '[动作:点头]');
    now += 3000;
    say(user, '门口那盏蓝灯我也看到了。', role: 'user', sourceHostKey: 'host:a');
    store.close();
    open();
    final turn = begin(claim(), role: character);
    expect((turn['sources']! as List).cast<MemoryRow>().map((row) => row['id']), [screen, user]);
    expect(store.screenMessageAnswered(screen), isTrue);
    expect(store.screenMessageAnswered(between), isFalse);
  });

  test('screen response keeps the visible presented line when later receipts carry no text', () {
    const screen = 'screen::lantern', hidden = 'screen::blank', user = 'user::answer';
    for (final (id, words) in [(screen, '桥头亮着红灯。'), (hidden, '\u200d\ufe0f')]) {
      say(id, words);
      store.recordCompanionPresentation(characterId: character, presentationId: 'ticket-$id',
          kind: 'assistant', presentedAtMs: now, assistantSourceId: id);
    }
    final first = begin(claim(), role: character);
    store.finishAgentMaintenance(turnId: first['id']! as String, complete: true);
    now += 3000;
    say(user, '我也看到了。', role: 'user');
    store.close();
    open();

    final turn = begin(claim(), role: character);
    expect((turn['sources']! as List).cast<MemoryRow>().map((r) => r['id']), [screen, user]);
    expect((turn['presentations']! as List).cast<MemoryRow>().map((r) => r['id']), ['ticket-$screen']);
  });

  for (final (label, first, second, pairs) in [
    ('same saved host', 'local:one', 'local:one', true),
    ('different saved hosts', 'local:one', 'ssh:two', false),
    ('legacy screen', null, 'ssh:two', true),
    ('legacy user', 'local:one', null, true),
  ]) {
    test('screen reply and extract after restart respect $label', () {
      const screen = 'screen:duplicate:original';
      const user = 'user:duplicate:later';
      say(screen, '刚放到了片尾。', sourceHostKey: first);
      final original = begin(claim(), role: character);
      store.finishAgentMaintenance(turnId: original['id']! as String, complete: true);
      now += 3000;
      say(user, '这里刚跑完了。', role: 'user', sourceHostKey: second);
      store.close();
      open();
      expect(store.screenMessageAnswered(screen), pairs);
      final turn = begin(claim(), role: character);
      final sources = (turn['sources']! as List).cast<MemoryRow>();
      expect(sources.map((row) => row['id']), [if (pairs) screen, user]);
      expect(sources.any((row) => row.containsKey('host_key')), isFalse);
    });
  }

  for (final presented in [false, true]) {
    test('only the bounded earlier reply supplies the failed screen proof (presented: $presented)', () {
      const screen = 'screen:harbor:frame', older = 'user:harbor:older', later = 'user:harbor:later';
      const middle = 'reply:user:harbor:older:answer', long = 'reply:user:harbor:later:answer';
      say(screen, '我们看见灯塔亮了。');
      if (presented) {
        store.recordCompanionPresentation(
          characterId: character,
          presentationId: 'display-screen',
          kind: 'assistant',
          presentedAtMs: now,
          assistantSourceId: screen,
        );
      }
      final first = begin(claim(), role: character);
      store.finishAgentMaintenance(turnId: first['id'] as String, complete: true);
      now += 1000;
      say(older, '是同一座。', role: 'user');
      say(middle, '下一个港口还远。');
      if (presented) {
        store.recordCompanionPresentation(
          characterId: character,
          presentationId: 'display-answer',
          kind: 'assistant',
          presentedAtMs: now,
          assistantSourceId: middle,
        );
      }
      now += 1000;
      say(later, '继续看。', role: 'user');
      say(long, '很长的后续回答。' * 3000);
      MemoryRow limited() => store.nextAgentMaintenance(
        kind: 'extract',
        offsetMinutes: 0,
        forceTail: true,
        estimateTokens: (text) => 1,
        estimateContextTokens: (context) {
          final ids = (context['sources'] as List).cast<MemoryRow>().map((row) => row['id']);
          return ids.contains(long) ? 6001 : 100;
        },
      )!;
      final turn = begin(limited(), role: character);
      final ids = (turn['sources'] as List).cast<MemoryRow>().map((row) => row['id']);
      expect(ids, containsAll([screen, older, later]));
      expect(ids, isNot(contains(long)));
      const input = {'collection': 'our_story', 'source': screen, 'text': '我们看见灯塔亮了。'};
      database.execute('CREATE TABLE storage_pressure(data BLOB)');
      database.execute(
        'CREATE TEMP TRIGGER full_card BEFORE INSERT ON memory_cards '
        'BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END',
      );
      final pages = database.select('PRAGMA page_count').single.values.single as int;
      database.execute('PRAGMA max_page_count=${pages + 8}');
      expect(
        () => write(turn, 'first', 'remember', input),
        throwsA(isA<SqliteException>().having((e) => e.resultCode, 'full', 13)),
      );
      store.finishAgentMaintenance(
        turnId: turn['id'] as String,
        complete: true,
        storageFullWrites: [(tool: 'remember', input: input)],
      );
      expect(
        {
          for (final row in store.messages())
            if ([older, later].contains(row['id'])) row['id']: row['extraction_state'],
        },
        {older: 'pending', later: 'done'},
      );
      store.close();
      open();
      final retry = begin(limited(), role: character);
      expect(write(retry, 'again', 'remember', input).targetId, isNotNull);
      store.finishAgentMaintenance(turnId: retry['id'] as String, complete: true);
      expect(store.cards().map((row) => row['text']), [input['text']]);
    });
  }

  for (final alreadySaved in [false, true]) {
    test('a full write using completed screen context retains the pending reply (saved: $alreadySaved)', () {
      const screen = 'screen:trip:original', reply = 'user:trip:later';
      const input = {'collection': 'our_story', 'source': screen, 'text': '我们一起看了星星。'};
      say(screen, '我们一起看了星星。', sourceHostKey: 'local:one');
      final previous = begin(claim(), role: character);
      store.finishAgentMaintenance(turnId: previous['id']! as String, complete: true);
      now += 3000;
      say(reply, '哈哈，你也看见了。', role: 'user', sourceHostKey: 'local:one');
      say('other', '早上好。', role: 'user', session: 'different-room');
      var turn = begin(claim(), role: character);
      if (alreadySaved) {
        expect(write(turn, 'first', 'remember', input).targetId, isNotNull);
        store.finishAgentMaintenance(turnId: turn['id']! as String, complete: false);
        store.close();
        open();
        turn = begin(claim(), role: character);
      }
      database.execute('CREATE TABLE storage_pressure(data BLOB)');
      database.execute("CREATE TEMP TRIGGER full_receipt BEFORE INSERT ON memory_agent_calls WHEN NEW.call_id='save' "
          'BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END');
      final pages = database.select('PRAGMA page_count').single.values.single as int;
      database.execute('PRAGMA max_page_count=${pages + 8}');
      expect(() => write(turn, 'save', 'remember', input),
          throwsA(isA<SqliteException>().having((error) => error.resultCode, 'code', SqlError.SQLITE_FULL)));
      store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true,
          storageFullWrites: [(tool: 'remember', input: input)]);
      expect({for (final row in store.messages()) row['id']: row['extraction_state']},
          {screen: 'done', reply: alreadySaved ? 'done' : 'pending', 'other': 'done'});
      database.execute('DROP TRIGGER full_receipt');
      if (!alreadySaved) {
        final retry = begin(claim(), role: character);
        expect(write(retry, 'save-again', 'remember', input).targetId, isNotNull);
        store.finishAgentMaintenance(turnId: retry['id']! as String, complete: true);
      }
      expect(store.cards().map((row) => row['text']), [input['text']]);
    });
  }

  test('an untagged middle message cannot link two distinct known hosts', () {
    const screen = 'screen:duplicate:original';
    void complete() {
      final turn = begin(claim(), role: character);
      store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
    }
    say(screen, '刚放到了片尾。', sourceHostKey: 'local:one');
    complete();
    now += 3000;
    say('user:duplicate:older', '第一句。', role: 'user');
    complete();
    now += 3000;
    say('user:duplicate:latest', '第二句。', role: 'user', sourceHostKey: 'ssh:two');
    store.close();
    open();
    expect(store.screenMessageAnswered(screen), isTrue);
    final sources = (begin(claim(), role: character)['sources']! as List).cast<MemoryRow>();
    expect(sources.map((row) => row['id']), ['user:duplicate:latest']);
  });

  for (final (label, rest, visible) in [
    ('zero-width space', '\u200b', false),
    ('word joiner', '\u2060', false),
    ('joiner and selector', '\u200d\ufe0f', false),
    ('directional isolates', '\u2066\u2069', false),
    ('emoji', '🏳️‍🌈', true),
    ('Persian word', 'می‌خواهم', true),
    ('CJK variation', '葛\u{E0100}', true),
  ]) {
    test('only visible evidence survives forgetting screen words after reopen: $label', () {
      const fact = '鲸鱼', screen = 'screen:host:remainder';
      final first = say('user:host:seed', fact, role: 'user');
      final turn = store.beginAgentTurn(
        messageId: first['id']! as String, expectedSourceRev: 1, shownCardRevisions: const {},
      );
      final card = write(turn, 'save-whale', 'remember', {'collection': 'our_story', 'text': fact});
      expect(card.applied, isTrue);
      store.closeAgentTurn(turn['id']! as String);
      say(screen, '鲸鱼，$rest');
      store.deleteCard(id: card.targetId!, expectedRowRev: 1);
      store.close();
      open();
      say('user:host:survives', '码头上还有一条船。', role: 'user');
      final sources = (begin(claim(), role: character)['sources']! as List).cast<MemoryRow>();
      expect(sources.map((row) => row['id']), [if (visible) screen, 'user:host:survives']);
      if (visible) expect(sources.first['text'], '，$rest');
      expect(store.messages().singleWhere((row) => row['id'] == screen)['text'], '鲸鱼，$rest');
    });
  }

  for (final neighbor in [false, true]) {
    test('a pending exclusion from an older writer leaves only live sources after reopen: $neighbor', () {
      final seed = say('user:host:seed', '鲸鱼', role: 'user');
      final turn = store.beginAgentTurn(
        messageId: seed['id']! as String, expectedSourceRev: 1, shownCardRevisions: const {},
      );
      final card = write(turn, 'remember-whale', 'remember', {'collection': 'our_story', 'text': '鲸鱼'});
      store.closeAgentTurn(turn['id']! as String);
      final screen = say('screen:host:old', '鲸鱼，\u2060');
      store.deleteCard(id: card.targetId!, expectedRowRev: 1);
      // Earlier writers retained the exclusions but left this event pending.
      database.execute("UPDATE memory_events SET state='pending', reason=NULL WHERE seq=?", [screen['event_seq']]);
      store.close();
      open();
      if (neighbor) {
        say('user:host:later', '潮水正在上涨。', role: 'user');
        final next = begin(claim(), role: character);
        expect((next['sources'] as List).cast<MemoryRow>().map((s) => s['id']), ['user:host:later']);
      } else {
        expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
      }
      final saved = store.messages().singleWhere((s) => s['id'] == screen['id']);
      expect([saved['text'], saved['source_rev'], saved['extraction_state']], [screen['text'], 1, 'skipped']);
    });
  }

  test('screen speech queues once by its existing ID; ordinary assistant speech stays out', () {
    const text = '这么晚还在改代码，我陪你再看一会。';
    say('screen:host:one', text);
    say('screen:host:one', text);
    say('ordinary-answer', '明天见。');
    final rows = store.messages();
    expect(rows, hasLength(2));
    expect(rows.first['extraction_state'], 'pending');
    expect(rows.last['extraction_reason'], 'not_real_user');
    final turn = begin(claim(), role: character);
    expect((turn['sources'] as List).map((row) => (row as MemoryRow)['id']), [
      'screen:host:one',
    ]);
  });

  test('a screen source writes our_story directly, never a person, preference or impression', () {
    say('screen:host:star', '今晚我们一起看 DSH Go 的 star 又涨了。');
    final turn = begin(claim(), role: character);
    for (final collection in ['about_you', 'person', 'impression']) {
      final rejected = write(turn, 'reject-$collection', 'remember', {
        'source': 'screen:host:star',
        'collection': collection,
        'kind': 'fact',
        'text': '屏幕上的某个人住在上海。',
        if (collection == 'person') 'aliases': ['某个人'],
      });
      expect(rejected.code, 'source_wrong_domain');
    }
    final written = write(turn, 'shared-moment', 'remember', {
      'source': 'screen:host:star',
      'collection': 'our_story',
      'kind': 'episode',
      'text': '12 月 1 日晚上一起看 DSH Go 的 star 涨了。',
    });
    expect(written.applied, isTrue);
    final card = store.cards().single;
    expect(card['eligible'], isTrue);
    expect(card['status'], 'current');
    expect(card['character_id'], character);
    expect(card['collection'], 'our_story');
    expect(
      (card['evidence'] as List).single,
      containsPair('message_id', 'screen:host:star'),
    );
    store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
    expect(store.messages().single['extraction_state'], 'done');
  });

  for (final (fact, detail, remainder) in [
    ('ma', 'ma\u0301', null),
    ('ma', 'ma\u0323\u0301', null),
    ('ma', 'a\u0301ma', null),
    ('ma', 'a\u0323\u0301ma', null),
    ('ma\u0301', 'ma\u0301s', null),
    ('ma\u0301', 'ma\u0301\u0323', null),
    ('ma', 'má', null),
    ('má', 'ma\u0301', null),
    ('ma', '${'。' * 17}ma\u0301', null),
    ('ma', 'MA', '读到\n。读完了。'),
    ('ma', '\u0301ma', '读到 \u0301\n。读完了。'),
    ('ma', 'a\u0301，ma', '读到 a\u0301，\n。读完了。'),
    ('ma', 'ma\u0301，ma', '读到 ma\u0301，\n。读完了。'),
    ('ma\u0301', 'ma\u0301', '读到\n。读完了。'),
    ('ma', '山ma', '读到 山\n。读完了。'),
    ('ma', '🏔️ma', '读到 🏔️\n。读完了。'),
    ('1', '1.5', null),
  ]) {
    test('forgotten Latin words with combining marks after reopen: $fact in $detail', () {
      final original = say('user:host:word', fact, role: 'user');
      final turn = store.beginAgentTurn(
        messageId: original['id']! as String, expectedSourceRev: 1, shownCardRevisions: const {},
      );
      final card = write(turn, 'save-word', 'remember', {'collection': 'our_story', 'text': fact});
      expect(card.applied, isTrue);
      store.closeAgentTurn(turn['id']! as String);
      final spoken = '读到 $detail。读完了。';
      final screen = store.submitMessage(
        id: 'screen:host:word', sessionId: 'light:screen', role: 'assistant', text: spoken,
        characterId: character, saidAtUtc: ++now, offsetMinutes: 0, screenSaw: detail, screenAppLabel: detail,
      );
      store.deleteCard(id: card.targetId!, expectedRowRev: 1);
      store.close();
      open();
      final sources = (begin(claim(), role: character)['sources']! as List).cast<MemoryRow>();
      final projected = sources.single;
      expect(projected['id'], screen['id']);
      expect(projected['text'], remainder ?? spoken);
      for (final key in ['screen_saw', 'screen_app_label']) {
        expect(projected[key], remainder == null ? detail : null);
      }
      expect(store.messages().singleWhere((row) => row['id'] == screen['id'])['text'], spoken);
    });
  }

  const timing = '这段用时1.5秒。';
  for (final (fact, detail, retained) in [
    ('I like tea.', '“I like tea!”', false),
    ('I like tea.', '“I like tea! ”', false),
    ('I like tea.', '「I like tea?\u3000」', false),
    ('I like tea.', '"I like tea!\t"', false),
    ('I like tea.', '“I like tea!\n”', true),
    ('I like tea.', '“I like tea!\u2028”', true),
    ('I like tea.', '《“I like tea! ”》', true),
    ('I like tea.', '15"I like tea! "', true),
    (timing, '字幕「这段用时1.5秒！」', false),
    (timing, '对白“这段用时1.5秒？”', false),
    (timing, '对白"这段用时1.5秒!"', false),
    (timing, '片名《「这段用时1.5秒！」》', true),
    (timing, '对白“这段用时1.50秒！”', true),
    (timing, '对白“这段用时1.5秒以上！”', true),
    ('字幕。', '字幕「欢迎！」', true),
    ('对白。', '“欢迎！”对白', true),
    ('事实。', '"欢迎！"事实！"再见！"', true),
    ('事实。', '字幕“她说「事实！」。”', false),
    ('新品上市。', '15"新品上市！"有赠品！"', true),
    ('有赠品。', '15"新品上市！"有赠品！"', false),
    ('事实。', '６"屏幕字幕"事实！"', false),
    ('事实。', '"型号22"的屏幕上写着"事实！"', false),
  ]) {
    test('forgetting a quoted screen sentence after reopening the archive: $fact in $detail', () {
      final original = say('user:host:timing', fact, role: 'user');
      final turn = store.beginAgentTurn(
        messageId: original['id']! as String, expectedSourceRev: 1, shownCardRevisions: const {},
      );
      final card = write(turn, 'save-timing', 'remember', {'collection': 'our_story', 'text': fact});
      expect(card.applied, isTrue);
      store.closeAgentTurn(turn['id']! as String);
      const spoken = '这场比赛真好看。';
      final screen = store.submitMessage(
        id: 'screen:host:race', sessionId: 'light:screen', role: 'assistant', text: spoken,
        characterId: character, saidAtUtc: ++now, offsetMinutes: 480, screenSaw: detail, screenAppLabel: '比赛直播',
      );
      store.deleteCard(id: card.targetId!, expectedRowRev: 1);
      store.close();
      open();
      final sources = (begin(claim(), role: character)['sources']! as List).cast<MemoryRow>();
      expect(sources.single['id'], screen['id']);
      expect(sources.single['text'], spoken);
      expect(sources.single['screen_app_label'], '比赛直播');
      expect(sources.single['screen_saw'], retained ? detail : null);
      expect(store.messages().singleWhere((row) => row['id'] == screen['id'])['screen_saw'], detail);
    });
  }

  test('an immediate real reply retains the prior screen line after its own extraction finished', () {
    say('screen:host:before', '这一集到这里就结束啦。');
    final earlier = begin(claim(), role: character);
    store.finishAgentMaintenance(
      turnId: earlier['id']! as String,
      complete: true,
    );
    now += 3000;
    say(companionUserMessageId('host', 'reply'), '还没结束，我接着看下一集。', role: 'user');
    final turn = begin(claim(), role: character);
    final sources = (turn['sources'] as List).cast<MemoryRow>();
    expect(sources.map((row) => row['id']), ['screen:host:before', 'user:host:reply']);
    expect(sources.map((row) => row['role']), ['assistant', 'user']);
    final result = write(turn, 'with-reply', 'remember', {
      'sources': ['screen:host:before', 'user:host:reply'],
      'collection': 'our_story',
      'kind': 'episode',
      'text': '我们一起看完一集，他又接着看下一集。',
    });
    expect(result.applied, isTrue);
    final proof = (store.cards().single['evidence'] as List).cast<MemoryRow>();
    expect(
      proof.map((row) => row['message_id']),
      unorderedEquals(['screen:host:before', 'user:host:reply']),
    );
    expect(proof.map((row) => row['support_group']).toSet(), hasLength(1));
  });

  group('screen conversations', () {
    const exchanges = [
      (user: '你刚才也盯着灯塔看，别只笑我。', assistant: '被发现了，我是在等那束回头的光。'),
      (user: '我第一次去海边也等过，结果先困了。', assistant: '那次最后看到日出了吗？'),
      (user: '没有，和朋友蹲在堤边吃了一包饼干。', assistant: '饼干倒成了你们的日出纪念品。'),
      (user: '现在这个片尾让我想起那包咸饼干。', assistant: '今晚有灯塔，也有跨时空的饼干味。'),
      (user: '以后我们就叫它饼干灯塔吧。', assistant: '好，下次出现它，我就用这个暗号。'),
      (user: '说定了，下集接着一起看。', assistant: '饼干灯塔，下一集见。'),
    ];

    void finish(MemoryRow turn) =>
        store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);

    List<MemoryRow> round(int index, {String host = 'host:part'}) {
      final user = companionUserMessageId(host, 'round-$index');
      now += const Duration(minutes: 6).inMilliseconds;
      final first = say(user, exchanges[index].user, role: 'user');
      now += const Duration(minutes: 6).inMilliseconds;
      return [first, say('reply:$user:model-$index', exchanges[index].assistant)];
    }

    for (final history in ['other rooms', 'other characters', 'both']) {
      test('bound replay reads its host prefix independently of $history', () {
        const prefix = 'screen:room:%_🪼:';
        final first = say('${prefix}z', '第一句。');
        final second = say('${prefix}a', '后来补充的一句。');
        final other = store.ensureCompanionCharacter(sourceKey: 'local:other')['id']! as String;
        int pages() => database.status(StatusParameter.cacheHit).current + database.status(StatusParameter.cacheMiss).current;
        int measureAfter(int start, int end) {
          for (var i = start; i < end; i++) {
            if (history != 'other characters') {
              say('user:past:$i', '以前的对话。', role: 'user');
              say('screen:elsewhere:$i', '另一间屋子的画面。');
            }
            if (history != 'other rooms') {
              store.submitMessage(
                id: '${prefix}other-$i', sessionId: store.lightSessionId, characterId: other,
                text: '另一个角色。', role: 'assistant', saidAtUtc: now, offsetMinutes: 0,
              );
            }
          }
          final before = pages();
          final rows = store.modelMessages(characterId: character, idPrefix: prefix);
          final read = pages() - before;
          expect(rows.map((row) => row['id']), [first['id'], second['id']]);
          expect(rows.map((row) => row['text']), ['第一句。', '后来补充的一句。']);
          return read;
        }

        final short = measureAfter(0, 16);
        expect(measureAfter(16, 512), lessThanOrEqualTo(short * 2));
      });
    }

    test('an unanchored claim keeps ordinary facts without repeatedly reading the same history', () {
      final originals = <MemoryRow>[];
      for (var i = 0; i < 8; i++) {
        final user = companionUserMessageId('host:part', 'ordinary-$i');
        now += 1000;
        originals.add(say(user, '我今天在练笛子，第 $i 轮。', role: 'user'));
        now += 1000;
        originals.add(say('reply:$user:model-$i', '这一轮接着慢慢练。'));
      }
      now += const Duration(days: 2).inMilliseconds;
      var reads = 0;
      database.trace = SqliteTraceCallback((event) {
        if (event is SqliteTraceStatement) {
          final sql = event.sql ?? '';
          if (sql.contains('FROM memory_messages m') && sql.contains('ORDER BY m.first_seq DESC LIMIT 1')) reads++;
        }
        return 0;
      });
      final MemoryRow parent;
      try {
        parent = store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 0, estimateTokens: (_) => 1,
          estimateContextTokens: (_) => 1, forceTail: true,
        )!;
      } finally {
        database.trace = null;
      }
      final turn = begin(parent, role: character);
      final users = originals.where((row) => row['role'] == 'user').toList();
      final sources = (turn['sources'] as List).cast<MemoryRow>();
      expect(sources.map((row) => row['id']), users.map((row) => row['id']));
      for (var i = 0; i < users.length; i++) {
        expect(sources[i]['text'], users[i]['text']);
        expect(sources[i]['said_at_utc'], users[i]['said_at_utc']);
        expect(sources[i]['source_rev'], users[i]['source_rev']);
      }
      expect(write(turn, 'ordinary-fact', 'remember', {
        'source': users.first['id'], 'text': '他今天在练笛子。',
      }).applied, isTrue);
      final card = store.cards().single;
      expect(card['collection'], 'about_you');
      expect((card['evidence'] as List).map((row) => (row as MemoryRow)['message_id']), [users.first['id']]);
      finish(turn);
      expect(store.messages().where((row) => row['role'] == 'user').map((row) => row['extraction_state']),
          everyElement('done'));
      expect(store.messages().where((row) => row['role'] == 'assistant').map((row) => row['extraction_reason']),
          everyElement('not_real_user'));
      // One predecessor lookup per original is enough, including the empty
      // lookup before the first user. No wall-clock performance threshold.
      expect(reads, greaterThan(0));
      expect(reads, lessThanOrEqualTo(originals.length));
    });

    test('a new claim sees a late reply and then its edited revision after an earlier lookup', () {
      final screen = say('screen:host:part:late-reply', '片尾的灯塔又亮了。');
      now += 1000;
      final user = say('user:host:part:late-reply', '刚才你也一直在看。', role: 'user');
      final first = begin(claim(), role: character);
      expect((first['sources'] as List).map((row) => (row as MemoryRow)['id']), [screen['id'], user['id']]);
      store.finishAgentMaintenance(turnId: first['id']! as String, complete: false);

      now += 1000;
      final reply = say('reply:${user['id']}:model', '我还想再看一遍那个片尾。');
      final second = begin(claim(), role: character);
      expect(second['claim_id'], isNot(first['claim_id']));
      expect((second['sources'] as List).map((row) => (row as MemoryRow)['id']),
          [screen['id'], user['id'], reply['id']]);

      now += const Duration(days: 2).inMilliseconds;
      const corrected = '我在等灯塔转回来。';
      store.editMessage(id: reply['id']! as String, expectedSourceRev: 1, text: corrected);
      expect(store.isAgentTurnCurrent(second['id']! as String), isFalse);
      final current = begin(claim(), role: character);
      expect(current['claim_id'], isNot(second['claim_id']));
      final sources = (current['sources'] as List).cast<MemoryRow>();
      expect(sources.map((row) => row['id']), [screen['id'], user['id'], reply['id']]);
      final fresh = sources.singleWhere((row) => row['id'] == reply['id']);
      expect(fresh['text'], corrected);
      expect(fresh['source_rev'], 2);
      expect(fresh['said_at_utc'], reply['said_at_utc']);
      expect(write(current, 'current-story', 'remember', {
        'sources': sources.map((row) => row['id']).toList(),
        'collection': 'our_story', 'text': '一起看片尾灯塔，他笑她也一直在等那束光。',
      }).applied, isTrue);
      final evidence = (store.cards().single['evidence'] as List).cast<MemoryRow>();
      final proof = evidence.singleWhere((row) => row['message_id'] == reply['id']);
      expect(proof['source_rev'], 2);
      expect(proof['quote'], corrected);
      finish(current);
    });

    for (final oldScreen in [false, true]) {
      test('unrelated history keeps bounded extraction lookups (old screen: $oldScreen)', () {
        if (oldScreen) {
          say('screen:host:first', '海上的信号灯又亮了。');
          finish(begin(claim(), role: character));
          now += const Duration(hours: 2).inMilliseconds;
        }
        var round = 0;
        void addRounds(int count) {
          for (var i = 0; i < count; i++) {
            final user = companionUserMessageId('host', 'ordinary-${round++}');
            now += const Duration(minutes: 1).inMilliseconds;
            say(user, '今天又跟家里聊了几句。', role: 'user');
            say('reply:$user:saved', '嗯，我听着呢。');
          }
          while (true) {
            final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length);
            if (batch == null) break;
            expect(store.commitExtraction(batch, {'operations': <MemoryRow>[]}), isTrue);
          }
        }

        int pageReads() =>
            database.status(StatusParameter.cacheHit).current + database.status(StatusParameter.cacheMiss).current;
        ({int statements, int pages}) measure() {
          store.close();
          open();
          final pending = say(companionUserMessageId('host', 'pending-$round'), '刚刚说到哪儿了？', role: 'user');
          var statements = 0;
          late MemoryRow parent;
          database.trace = SqliteTraceCallback((event) {
            if (event is SqliteTraceStatement) statements++;
            return 0;
          });
          final before = pageReads();
          try {
            parent = claim();
          } finally {
            database.trace = null;
          }
          final pages = pageReads() - before;
          final turn = begin(parent, role: character);
          expect((turn['sources'] as List).map((source) => source['id']), [pending['id']]);
          finish(turn);
          return (statements: statements, pages: pages);
        }

        addRounds(8);
        final short = measure();
        addRounds(120);
        final long = measure();
        // A fixed number of statements can still visit every ordinary message.
        expect(long.statements, lessThanOrEqualTo(short.statements * 2));
        expect(long.pages, lessThanOrEqualTo(short.pages * 2));
      });
    }

    test('six rounds recover completed earlier sources and the final saved assistant after reopening', () {
      final originals = [say('screen:host:part:lighthouse', '灯塔都熄灯了，你还在替片尾加班。')];
      finish(begin(claim(), role: character));
      for (var i = 0; i < 3; i++) {
        originals.addAll(round(i));
      }
      finish(begin(claim(), role: character));
      for (var i = 3; i < 6; i++) {
        originals.addAll(round(i));
      }
      // The conversation lasts over an hour; each adjacent gap is still short.
      // Extraction time must not replace these captured speaking times.
      now += const Duration(days: 2).inMilliseconds;
      store.close();
      open();
      final turn = begin(claim(), role: character);
      final sources = (turn['sources'] as List).cast<MemoryRow>();
      expect(sources.map((row) => row['id']), originals.map((row) => row['id']));
      for (var i = 0; i < originals.length; i++) {
        for (final field in ['text', 'role', 'said_at_utc', 'source_rev', 'session_id', 'character_id']) {
          expect(sources[i][field], originals[i][field], reason: '${originals[i]['id']}: $field');
        }
      }
      expect(turn['presentations'], isEmpty, reason: 'ordinary saved replies need no invented display receipt');
      const story = '一起看片尾的灯塔，她笑他替片尾加班，他反吐槽她也在看；聊起海边等日出和咸饼干，约好把灯塔叫饼干灯塔，下集接着看。';
      final result = write(turn, 'six-round-story', 'remember', {
        'sources': originals.map((row) => row['id']).toList(),
        'collection': 'our_story',
        'kind': 'episode',
        'text': story,
      });
      expect(result.applied, isTrue);
      final card = store.cards().single;
      expect(card['text'], story);
      expect(card['collection'], 'our_story');
      expect(card['character_id'], character);
      final evidence = (card['evidence'] as List).cast<MemoryRow>();
      expect(evidence.map((row) => row['message_id']), unorderedEquals(originals.map((row) => row['id'])));
      expect(evidence.map((row) => row['support_group']).toSet(), hasLength(1));
      for (final original in originals) {
        final proof = evidence.singleWhere((row) => row['message_id'] == original['id']);
        expect(proof['quote'], original['text']);
        expect(proof['source_rev'], original['source_rev']);
      }
      finish(turn);
      expect(store.messages().where((row) => row['role'] == 'user').map((row) => row['extraction_state']),
          everyElement('done'));
      expect(store.messages().where((row) => (row['id'] as String).startsWith('reply:'))
          .map((row) => row['extraction_reason']), everyElement('not_real_user'));
    });

    for (final sample in [
      (name: 'adjacent boundary', host: 'host:part', nextHost: 'host:part', gap: 1800000, scope: 'same', include: true),
      (name: 'empty host', host: '', nextHost: '', gap: 3000, scope: 'same', include: true),
      (name: 'later silence', host: 'host', nextHost: 'host', gap: 1800001, scope: 'same', include: false),
      (name: 'clock rollback', host: 'host', nextHost: 'host', gap: -1, scope: 'same', include: false),
      (name: 'host changed', host: 'host', nextHost: 'new-host', gap: 3000, scope: 'same', include: false),
      (name: 'phone changed', host: 'host', nextHost: 'host', gap: 3000, scope: 'phone', include: false),
      (name: 'role changed', host: 'host', nextHost: 'host', gap: 3000, scope: 'role', include: false),
      (name: 'legacy identity', host: 'host', nextHost: 'host', gap: 3000, scope: 'legacy', include: false),
    ]) {
      test('later rounds keep captured boundaries: ${sample.name}', () {
        final originals = [say('screen:${sample.host}:start', '灯塔都熄灯了，你还在替片尾加班。')];
        originals.addAll(round(0, host: sample.host));
        finish(begin(claim(), role: character));
        now += sample.gap;
        if (sample.scope == 'role') {
          character = store.ensureCompanionCharacter(sourceKey: 'local:other')['id']! as String;
        }
        final session = sample.scope == 'phone' ? 'light:other' : 'light:screen';
        final userId = sample.scope == 'legacy' ? 'old-user-id' : companionUserMessageId(sample.nextHost, 'later');
        final user = say(userId, '以后我们就叫它饼干灯塔吧。', role: 'user', session: session);
        final reply = say('reply:$userId:model-later', '好，下次用这个暗号。', session: session);
        final turn = begin(claim(), role: character);
        expect((turn['sources'] as List).map((row) => (row as MemoryRow)['id']), [
          if (sample.include) ...originals.map((row) => row['id']),
          user['id'],
          if (sample.include) reply['id'],
        ]);
        expect(write(turn, 'ordinary-fact', 'remember', {
          'source': userId,
          'text': '他想把灯塔叫作饼干灯塔。',
        }).applied, isTrue, reason: 'a missing screen association must not retire the real user input');
      });
    }

    test('a new screen and an unrelated assistant each stop the previous conversation', () {
      say('screen:host:old', '上一集结束了。');
      round(0, host: 'host');
      finish(begin(claim(), role: character));
      final screen = say('screen:host:new', '这次是新的一集。');
      finish(begin(claim(), role: character));
      final current = round(1, host: 'host');
      final turn = begin(claim(), role: character);
      expect((turn['sources'] as List).map((row) => (row as MemoryRow)['id']), [
        screen['id'], ...current.map((row) => row['id']),
      ]);
      finish(turn);
      say('reply:user:other:unrelated:model', '另一个会话的回答。');
      now += 1000;
      say('user:host:after-unrelated', '我今天开始学笛子。', role: 'user');
      final later = begin(claim(), role: character);
      expect((later['sources'] as List).map((row) => (row as MemoryRow)['id']), ['user:host:after-unrelated']);
    });

    for (final episodeCost in [6000, 6001]) {
      test('whole optional conversation costs $episodeCost without poisoning a short queued user', () {
        final originals = [say('screen:host:part:budget', '灯塔都熄灯了，你还在替片尾加班。')];
        originals.addAll(round(0));
        originals.addAll(round(1));
        finish(begin(claim(), role: character));
        final current = round(2);
        now += 1000;
        final future = say('user:host:part:not-selected', '我明天要去学笛子。', role: 'user');
        final candidates = <List<String>>[];
        final parent = store.nextAgentMaintenance(
          kind: 'extract',
          offsetMinutes: 0,
          estimateTokens: (text) => (text.runes.length / 4).ceil(),
          forceTail: true,
          estimateContextTokens: (context) {
            final ids = (context['sources'] as List).map((row) => (row as MemoryRow)['id']! as String).toList();
            if (ids.contains(current.first['id']) && ids.contains(future['id'])) return 6001;
            if (ids.contains(originals.first['id'])) {
              candidates.add(ids);
              return episodeCost;
            }
            return 100;
          },
        )!;
        final turn = begin(parent, role: character);
        final all = [...originals, ...current];
        expect(candidates, isNotEmpty, reason: 'the complete optional episode must be priced after batch selection');
        expect(candidates, everyElement(orderedEquals(all.map((row) => row['id']))));
        final selected = (turn['sources'] as List).cast<MemoryRow>();
        expect(selected.map((row) => row['id']), episodeCost == 6000
            ? all.map((row) => row['id']) : [current.first['id']]);
        for (final source in selected) {
          expect(source['text'], all.singleWhere((row) => row['id'] == source['id'])['text']);
        }
        expect(store.messages().singleWhere((row) => row['id'] == current.first['id'])['extraction_state'], 'pending');
        finish(turn);
        final rows = store.messages();
        expect(rows.singleWhere((row) => row['id'] == current.first['id'])['extraction_state'], 'done');
        expect(rows.singleWhere((row) => row['id'] == future['id'])['extraction_state'], 'pending');
        expect(rows.map((row) => row['extraction_reason']), isNot(contains('input_too_long')));
        expect(store.requests(), isEmpty);
      });
    }

    for (final reenable in [false, true]) {
      test('a captured story stays off after reopening${reenable ? ' until re-enabled' : ''}', () {
        final earlier = [say('screen:host:part:off', '灯塔都熄灯了，你还在替片尾加班。'), ...round(0)];
        finish(begin(claim(), role: character));
        final current = round(1);
        final old = begin(claim(), role: character);
        expect((old['sources'] as List).map((row) => (row as MemoryRow)['id']), contains('screen:host:part:off'));
        store.setScreenMemoryEnabled(false);
        expect(store.isAgentTurnCurrent(old['id']! as String), isFalse);
        expect(write(old, 'late-story', 'remember', {
          'source': 'screen:host:part:off', 'collection': 'our_story', 'text': '一起看灯塔。',
        }).applied, isFalse);
        store.close();
        open(screenMemoryEnabled: false);
        if (reenable) store.setScreenMemoryEnabled(true);
        final later = begin(claim(), role: character);
        expect((later['sources'] as List).map((row) => (row as MemoryRow)['id']), reenable
            ? [...earlier, ...current].map((row) => row['id']) : [current.first['id']]);
        expect(store.messages().first['extraction_state'], 'done',
            reason: 'turning off does not retire an already completed screen revision');
        expect(write(later, 'ordinary-memory', 'remember', {
          'source': current.first['id'], 'text': '他第一次去海边等日出时先困了。',
        }).applied, isTrue);
        expect(store.cards().single['collection'], 'about_you');
      });
    }

    test('an edited optional reply invalidates the old claim and binds only the new original revision', () {
      say('screen:host:part:edited', '灯塔都熄灯了，你还在替片尾加班。');
      round(0);
      finish(begin(claim(), role: character));
      final current = round(1);
      final old = begin(claim(), role: character);
      final replyId = current.last['id']! as String;
      store.editMessage(id: replyId, expectedSourceRev: 1, text: '那次最后等到了灯塔亮起来吗？');
      expect(store.isAgentTurnCurrent(old['id']! as String), isFalse);
      expect(write(old, 'stale-reply', 'remember', {
        'source': replyId, 'collection': 'our_story', 'text': '我们聊过日出。',
      }).applied, isFalse);
      final currentTurn = begin(claim(), role: character);
      final source = (currentTurn['sources'] as List).cast<MemoryRow>().singleWhere((row) => row['id'] == replyId);
      expect(source['source_rev'], 2);
      expect(source['text'], '那次最后等到了灯塔亮起来吗？');
      expect(write(currentTurn, 'edited-story', 'remember', {
        'sources': [current.first['id'], replyId], 'collection': 'our_story', 'text': '我们聊到海边等灯塔亮起来。',
      }).applied, isTrue);
      expect((store.cards().single['evidence'] as List).cast<MemoryRow>()
          .singleWhere((row) => row['message_id'] == replyId)['source_rev'], 2);
    });

    test('deleting the anchor cannot recover old replies through a later queued user', () {
      say('screen:host:part:deleted', '灯塔都熄灯了，你还在替片尾加班。');
      round(0);
      finish(begin(claim(), role: character));
      store.deleteMessage(id: 'screen:host:part:deleted', expectedSourceRev: 1);
      now += 1000;
      say('user:host:part:new-fact', '我明天要去学笛子。', role: 'user');
      final turn = begin(claim(), role: character);
      expect((turn['sources'] as List).map((row) => (row as MemoryRow)['id']), ['user:host:part:new-fact']);
      expect(write(turn, 'independent', 'remember', {
        'source': 'user:host:part:new-fact', 'text': '他明天要去学笛子。',
      }).applied, isTrue);
    });

    test('a locally retired intermediate user breaks the episode above the archive cutoff', () {
      store.close();
      open(createId: () => '00000000-0000-4000-8000-${(++serial).toString().padLeft(12, '0')}');
      final screen = say('screen:host:part:retired-member', '灯塔都熄灯了，你还在替片尾加班。');
      final first = round(0);
      final chat = store.beginAgentTurn(
        messageId: first.first['id']! as String, expectedSourceRev: 1, shownCardRevisions: const {},
      );
      final remembered = write(chat, 'old-fact', 'remember', {'text': '他反过来笑她也盯着灯塔看。'});
      expect(remembered.applied, isTrue);
      store.closeAgentTurn(chat['id']! as String);
      store.saveManual(
        CompanionMemory(id: remembered.targetId!, text: '他喜欢白天看海。', kind: 'fact'),
        expectedRowRev: store.cards().single['row_rev']! as int,
        currentValueChange: true,
        realityKnown: true,
      );
      expect(store.archive['history_after_seq']! as int, lessThan(screen['first_seq']! as int));
      expect(store.messages().singleWhere((row) => row['id'] == first.first['id'])['extraction_reason'], 'history_cutoff');
      finish(begin(claim(), role: character));
      final current = round(1);
      final turn = begin(claim(), role: character);
      expect((turn['sources'] as List).map((row) => (row as MemoryRow)['id']), [current.first['id']]);
      expect(write(turn, 'retired-story', 'remember', {
        'sources': [screen['id'], first.first['id']], 'collection': 'our_story', 'text': '一起笑着看灯塔。',
      }).code, 'source_not_in_turn');
      expect(write(turn, 'new-fact', 'remember', {
        'source': current.first['id'], 'text': '他第一次去海边等日出时先困了。',
      }).applied, isTrue);
    });
  });

  for (final sample in [
    (name: 'same host', screen: 'screen:host-a:before', user: 'user:host-a:reply', gap: 3000, include: true),
    (name: 'host restart', screen: 'screen:host-a:before', user: 'user:host-b:reply', gap: 3000, include: false),
    (name: 'before first binding', screen: 'screen::before', user: 'user::reply', gap: 3000, include: true),
    (
      name: 'bound user after local screen',
      screen: 'screen::before',
      user: 'user:host-a:reply',
      gap: 3000,
      include: false,
    ),
    (name: 'legacy user identity', screen: 'screen:host-a:before', user: 'old-user-id', gap: 3000, include: false),
    (name: 'same source time', screen: 'screen:host-a:before', user: 'user:host-a:reply', gap: 0, include: true),
    (
      name: 'exact recent boundary',
      screen: 'screen:host-a:before',
      user: 'user:host-a:reply',
      gap: 1800000,
      include: true,
    ),
    (
      name: 'past recent boundary',
      screen: 'screen:host-a:before',
      user: 'user:host-a:reply',
      gap: 1800001,
      include: false,
    ),
    (name: 'reversed source time', screen: 'screen:host-a:before', user: 'user:host-a:reply', gap: -1, include: false),
    (
      name: 'host identity contains colon',
      screen: 'screen:host:part:before',
      user: 'user:host:part:reply',
      gap: 3000,
      include: true,
    ),
  ]) {
    test('screen reply context keeps source host and time: ${sample.name}', () {
      say(sample.screen, '这一集到这里就结束啦。');
      final earlier = begin(claim(), role: character);
      store.finishAgentMaintenance(turnId: earlier['id']! as String, complete: true);
      now += sample.gap;
      say(sample.user, '好，下一集我们以后再看。', role: 'user');
      // Delay maintenance and reopen the real archive. Pairing belongs to
      // when the two sources were said, not this later extraction clock.
      now += const Duration(days: 2).inMilliseconds;
      store.close();
      open();
      final turn = begin(claim(), role: character);
      expect((turn['sources'] as List).map((row) => (row as MemoryRow)['id']), [
        if (sample.include) sample.screen,
        sample.user,
      ]);
    });
  }

  test('screen reply context does not skip an intervening ordinary assistant reply', () {
    say('screen:host:before', '我们刚刚看完这一集。');
    final earlier = begin(claim(), role: character);
    store.finishAgentMaintenance(turnId: earlier['id']! as String, complete: true);
    say('ordinary-reply', '明天要早点出门。');
    say('user:host:reply', '好。', role: 'user');
    final turn = begin(claim(), role: character);
    expect((turn['sources'] as List).map((row) => (row as MemoryRow)['id']), ['user:host:reply']);
  });

  test('pending screen and user sources keep their independent provenance across host conversations', () {
    say('screen:host-old:pending', '刚才一起看了一集。');
    say('user:host-new:pending', '我喜欢红茶。', role: 'user');
    final turn = begin(claim(), role: character);
    expect((turn['sources'] as List).map((row) => (row as MemoryRow)['id']), [
      'screen:host-old:pending',
      'user:host-new:pending',
    ]);
  });

  test(
    'screen context does not cross the phone conversation or another role',
    () {
      say('screen:host:old', '我们刚才在看书。');
      final earlier = begin(claim(), role: character);
      store.finishAgentMaintenance(
        turnId: earlier['id']! as String,
        complete: true,
      );
      say('user:host:another-session', '好。', role: 'user', session: 'light:new');
      final newSession = begin(claim(), role: character);
      expect(
        (newSession['sources'] as List).map((row) => (row as MemoryRow)['id']),
        ['user:host:another-session'],
      );
      store.finishAgentMaintenance(
        turnId: newSession['id']! as String,
        complete: true,
      );
      character =
          store.ensureCompanionCharacter(sourceKey: 'local:other')['id']!
              as String;
      say('user:host:other-role', '好。', role: 'user');
      final otherRole = begin(claim(), role: character);
      expect(
        (otherRole['sources'] as List).map((row) => (row as MemoryRow)['id']),
        ['user:host:other-role'],
      );
    },
  );

  test('shared diary can keep a screen-only day using the source offset, excluding ordinary assistant speech', () {
    now = DateTime.utc(2026, 12, 1, 20).millisecondsSinceEpoch;
    say('screen:host:local-one', '下午一起看了项目的新进展。', offset: -300);
    say('screen:host:local-two', '已经到第二天了。', offset: 480);
    say('ordinary-private', '这是我自己的小秘密。', offset: -300);
    now = DateTime.utc(2026, 12, 2, 12).millisecondsSinceEpoch;
    final turn = begin(claim(kind: 'organize'));
    final sources = (turn['sources'] as List).cast<MemoryRow>();
    expect(turn['local_day'], '2026-12-01');
    expect(sources.map((row) => row['id']), ['screen:host:local-one']);
    expect(sources.single['offset_minutes'], -300);
    final written = write(turn, 'daily-screen-moment', 'diary', {
      'source': 'screen:host:local-one',
      'kind': 'episode',
      'text': '12 月 1 日下午，我们一起看了项目的新进展。',
    });
    expect(written.applied, isTrue);
    final diary = store.cards().single;
    expect(diary['collection'], 'diary');
    expect(diary['local_day'], '2026-12-01');
    expect(diary['character_id'], isNull);
    expect(
      (diary['evidence'] as List).single,
      containsPair('said_at_utc', sources.single['said_at_utc']),
    );
  });

  test('turning off retires a captured screen batch and keeps real user work pending', () {
    say('screen:host:pending', '你还在写代码呀。');
    say('real-user', '我喜欢红茶。', role: 'user');
    final turn = begin(claim(), role: character);
    final control = store.archive['control_revision'];
    store.setScreenMemoryEnabled(false);
    expect(
      store.archive['control_revision'],
      control,
      reason: 'a memory preference does not interrupt real chat',
    );
    expect(store.isAgentTurnCurrent(turn['id']! as String), isFalse);
    expect(
      write(turn, 'late', 'remember', {
        'source': 'screen:host:pending',
        'collection': 'our_story',
        'text': '一起写代码。',
      }).code,
      'turn_closed',
    );
    final rows = store.messages();
    expect(rows.first['extraction_reason'], 'screen_memory_disabled');
    expect(rows.last['extraction_state'], 'pending');
    final userTurn = begin(claim(), role: character);
    expect(
      (userTurn['sources'] as List).map((row) => (row as MemoryRow)['id']),
      ['real-user'],
    );
    expect(
      write(userTurn, 'user-still-works', 'remember', {
        'source': 'real-user',
        'collection': 'about_you',
        'text': '喜欢红茶。',
      }).applied,
      isTrue,
    );
  });

  for (final committed in [false, true]) {
    test('turning off after ${committed ? 'a tool commit' : 'dispatch'} keeps user sources pending', () {
      final servedRole = character;
      say('screen:host:served', '今晚一起看完这集了。');
      say('served-user', '是啊，今晚我们一起看完了这一集。', role: 'user');
      character = store.ensureCompanionCharacter(sourceKey: 'local:unserved')['id']! as String;
      say('unserved-user', '我喜欢红茶。', role: 'user');
      final turn = begin(claim(), role: servedRole);
      final turnId = turn['id']! as String;
      String dispatch() {
        final request = store.reserveAgentMaintenanceRequest(
          turnId: turnId,
          provider: 'deepseek',
          model: 'deepseek-flash',
          inputTokens: 100,
          outputTokens: 100,
        )!;
        store.markRequestSent(request);
        return request;
      }

      var request = dispatch();
      String? savedCard;
      if (committed) {
        // The Worker settles the first physical answer before executing its tool.
        store.finishRequest(request, terminal: 'complete');
        final saved = write(turn, 'first-remember', 'remember', {
          'source': 'served-user',
          'collection': 'our_story',
          'kind': 'episode',
          'text': '今晚我们一起看完了这一集。',
        });
        expect(saved.applied, isTrue);
        savedCard = saved.targetId;
        request = dispatch();
      }
      store.setScreenMemoryEnabled(false);
      expect(store.isAgentTurnCurrent(turnId), isFalse);
      expect(
        write(turn, 'late-remember', 'remember', {
          'source': 'served-user',
          'collection': 'our_story',
          'text': '今晚我们一起看完了这一集。',
        }).code,
        'turn_closed',
      );
      store.finishRequest(request, terminal: 'cancelled');
      // Both Worker finally and the adapter close settle this same old turn.
      store.finishAgentMaintenance(turnId: turnId, complete: false);
      store.finishAgentMaintenance(turnId: turnId, complete: false);
      final rows = {for (final row in store.messages()) row['id']! as String: row};
      expect(rows['screen:host:served']!['extraction_reason'], 'screen_memory_disabled');
      expect(rows['served-user']!['extraction_state'], 'pending');
      expect(rows['served-user']!['extraction_reason'], isNull);
      expect(rows['unserved-user']!['extraction_state'], 'pending');
      expect(store.cards().map((row) => row['id']), committed ? [savedCard] : isEmpty);

      final resumed = begin(claim(), role: servedRole);
      expect((resumed['sources'] as List).map((row) => (row as MemoryRow)['id']), ['served-user']);
      store.finishAgentMaintenance(turnId: resumed['id']! as String, complete: true);
      final unserved = begin(claim(), role: character);
      expect((unserved['sources'] as List).map((row) => (row as MemoryRow)['id']), ['unserved-user']);
      expect(
        write(unserved, 'unserved-remember', 'remember', {
          'source': 'unserved-user',
          'text': '喜欢红茶。',
        }).applied,
        isTrue,
      );
      store.finishAgentMaintenance(turnId: unserved['id']! as String, complete: true);
      expect(
        store.nextAgentMaintenance(
          kind: 'extract',
          offsetMinutes: 0,
          estimateTokens: (text) => (text.runes.length / 4).ceil(),
          forceTail: true,
        ),
        isNull,
      );
      expect(store.cards().where((row) => row['collection'] == 'our_story'), hasLength(committed ? 1 : 0));
    });
  }

  for (final kind in ['extract', 'organize']) {
    for (final otherUser in [false, true]) {
      test(
        'turning off keeps a dispatched $kind chat scope before another role screen${otherUser ? ' and user' : ''}',
        () {
          final activeRole = character;
          say('active-user', '我喜欢红茶。', role: 'user', offset: 0);
          character = store.ensureCompanionCharacter(sourceKey: 'local:waiting')['id']! as String;
          final waitingRole = character;
          say('screen:host:waiting', '今晚一起看完这集了。', offset: 0);
          if (otherUser) {
            say('waiting-user', '我喜欢绿茶。', role: 'user', offset: 0);
          }
          if (kind == 'organize') {
            now += const Duration(days: 1).inMilliseconds;
          }
          final parent = claim(kind: kind);
          expect(parent['scope_characters'], [if (kind == 'organize') null, activeRole, waitingRole]);
          if (kind == 'organize') {
            // The shared daily scope is complete before the first private role.
            final shared = begin(parent);
            store.finishAgentMaintenance(turnId: shared['id']! as String, complete: true);
          }
          final turn = begin(parent, role: activeRole);
          final turnId = turn['id']! as String;
          expect((turn['sources'] as List).map((row) => (row as MemoryRow)['id']), ['active-user']);
          final request = store.reserveAgentMaintenanceRequest(
            turnId: turnId,
            provider: 'deepseek',
            model: 'deepseek-flash',
            inputTokens: 100,
            outputTokens: 100,
          )!;
          store.markRequestSent(request);

          // The provider is in flight, before its first tool call.
          store.setScreenMemoryEnabled(false);
          expect(store.isAgentTurnCurrent(turnId), isTrue);
          final retained = claim(kind: kind);
          expect(retained['id'], parent['id']);
          expect(retained['scope_characters'], [if (kind == 'organize') null, activeRole, if (otherUser) waitingRole]);
          expect((retained['source_revisions'] as Map).containsKey('screen:host:waiting'), isFalse);
          expect(retained['completed_scopes'], kind == 'organize' ? [''] : isEmpty);
          final before = {for (final row in store.messages()) row['id']! as String: row};
          expect(before['active-user']!['extraction_state'], 'pending');
          expect(before['screen:host:waiting']!['extraction_reason'], 'screen_memory_disabled');
          if (otherUser) {
            expect(before['waiting-user']!['extraction_state'], 'pending');
          }
          store.finishRequest(request, terminal: 'complete');
          final saved = write(turn, 'active-remember', 'remember', {
            'source': 'active-user',
            'collection': 'about_you',
            'kind': 'preference',
            'text': '喜欢红茶。',
          });
          expect(saved.applied, isTrue);
          expect(claim(kind: kind)['changed_cards'], [saved.targetId]);
          final continuation = store.reserveAgentMaintenanceRequest(
            turnId: turnId,
            provider: 'deepseek',
            model: 'deepseek-flash',
            inputTokens: 100,
            outputTokens: 100,
          )!;
          store.markRequestSent(continuation);
          store.finishRequest(continuation, terminal: 'complete');
          store.finishAgentMaintenance(turnId: turnId, complete: true);
          expect(
            store.messages().singleWhere((row) => row['id'] == 'active-user')['extraction_state'],
            kind == 'extract' ? 'done' : 'pending',
          );
          if (otherUser) {
            final next = claim(kind: kind);
            expect(next['id'], parent['id'], reason: 'the remaining role shares the original budget and receipts');
            expect(next['changed_cards'], [saved.targetId]);
            final waiting = begin(next, role: waitingRole);
            expect((waiting['sources'] as List).map((row) => (row as MemoryRow)['id']), ['waiting-user']);
            expect(
              write(waiting, 'waiting-remember', 'remember', {'source': 'waiting-user', 'text': '喜欢绿茶。'}).applied,
              isTrue,
            );
            store.finishAgentMaintenance(turnId: waiting['id']! as String, complete: true);
          }
          store.setScreenMemoryEnabled(true);
          expect(
            store.nextAgentMaintenance(
              kind: kind,
              offsetMinutes: 0,
              estimateTokens: (text) => (text.runes.length / 4).ceil(),
              forceTail: true,
            ),
            isNull,
          );
          expect(store.cards(), hasLength(otherUser ? 2 : 1));
        },
      );
    }
  }

  test('turning off retains a later card-only organize scope', () {
    final activeRole = character;
    say('active-user', '我喜欢红茶。', role: 'user', offset: 0);
    character = store.ensureCompanionCharacter(sourceKey: 'local:waiting')['id']! as String;
    final waitingRole = character;
    final old = store.submitMessage(
      id: 'old-user',
      sessionId: 'light:screen',
      text: '那天我们一起看完了那集。',
      saidAtUtc: now - const Duration(days: 2).inMilliseconds,
      offsetMinutes: 0,
      characterId: waitingRole,
    );
    final original = store.beginAgentTurn(
      messageId: old['id']! as String,
      expectedSourceRev: old['source_rev']! as int,
      shownCardRevisions: const {},
    );
    final saved = write(original, 'old-story', 'remember', {'collection': 'our_story', 'text': '那天我们一起看完了那集。'});
    expect(saved.applied, isTrue);
    store.closeAgentTurn(original['id']! as String);
    say('screen:host:waiting', '今晚一起看完这集了。', offset: 0);
    now += const Duration(days: 1).inMilliseconds;
    final parent = claim(kind: 'organize');
    final shared = begin(parent);
    store.finishAgentMaintenance(turnId: shared['id']! as String, complete: true);
    final active = begin(parent, role: activeRole);
    final request = store.reserveAgentMaintenanceRequest(
      turnId: active['id']! as String,
      provider: 'deepseek',
      model: 'deepseek-flash',
      inputTokens: 100,
      outputTokens: 100,
    )!;
    store.markRequestSent(request);
    store.setScreenMemoryEnabled(false);
    expect(store.isAgentTurnCurrent(active['id']! as String), isTrue);
    store.finishRequest(request, terminal: 'complete');
    store.finishAgentMaintenance(turnId: active['id']! as String, complete: true);

    final next = claim(kind: 'organize');
    expect(next['id'], parent['id']);
    final waiting = begin(next, role: waitingRole);
    expect(waiting['sources'], isEmpty);
    expect((waiting['cards'] as List).map((row) => (row as MemoryRow)['id']), [saved.targetId]);
    store.grantAgentCards(
      turnId: waiting['id']! as String,
      cardRevisions: {
        for (final card in (waiting['cards'] as List).cast<MemoryRow>()) card['id']! as String: card['row_rev']! as int,
      },
    );
    // A keeper may examine an existing card without inventing new evidence.
    final cardRequest = store.reserveAgentMaintenanceRequest(
      turnId: waiting['id']! as String,
      provider: 'deepseek',
      model: 'deepseek-flash',
      inputTokens: 100,
      outputTokens: 100,
    )!;
    store.markRequestSent(cardRequest);
    store.finishRequest(cardRequest, terminal: 'complete');
    store.finishAgentMaintenance(turnId: waiting['id']! as String, complete: true);
    final checked = store.cards().single;
    expect(checked['id'], saved.targetId);
    expect(checked['text'], '那天我们一起看完了那集。');
    expect(checked['maintenance_row_rev'], checked['row_rev']);
  });

  test('turning off a served screen organize scope does not replay its user effect on a later day', () {
    say('screen:host:served', '我们一起看完了这一集。', offset: 0);
    say('served-user', '我们一起看完了这一集。', role: 'user', offset: 0);
    now += const Duration(days: 1).inMilliseconds;
    final parent = claim(kind: 'organize');
    final shared = begin(parent);
    store.finishAgentMaintenance(turnId: shared['id']! as String, complete: true);
    final turn = begin(parent, role: character);
    final turnId = turn['id']! as String;
    String dispatch() {
      final request = store.reserveAgentMaintenanceRequest(
        turnId: turnId,
        provider: 'deepseek',
        model: 'deepseek-flash',
        inputTokens: 100,
        outputTokens: 100,
      )!;
      store.markRequestSent(request);
      return request;
    }

    store.finishRequest(dispatch(), terminal: 'complete');
    final saved = write(turn, 'first-story', 'remember', {
      'source': 'served-user',
      'collection': 'our_story',
      'kind': 'episode',
      'text': '我们一起看完了这一集。',
    });
    expect(saved.applied, isTrue);
    final continuation = dispatch();
    store.setScreenMemoryEnabled(false);
    expect(store.isAgentTurnCurrent(turnId), isFalse);
    store.finishRequest(continuation, terminal: 'cancelled');
    store.finishAgentMaintenance(turnId: turnId, complete: false);
    store.finishAgentMaintenance(turnId: turnId, complete: false);
    expect(store.messages().singleWhere((row) => row['id'] == 'served-user')['extraction_state'], 'pending');

    now += const Duration(days: 1).inMilliseconds;
    // The real Worker tries local exact merging before the next daily claim.
    expect(store.mergeAgentExactDuplicates(), 0);
    expect(
      store.nextAgentMaintenance(
        kind: 'organize',
        offsetMinutes: 0,
        estimateTokens: (text) => (text.runes.length / 4).ceil(),
      ),
      isNull,
    );
    expect(store.cards().single['id'], saved.targetId);
  });

  test('turning off an unsent screen organize scope keeps its ordinary source available', () {
    say('screen:host:unsent', '我们一起看完了这一集。', offset: 0);
    say('unsent-user', '我们一起看完了这一集。', role: 'user', offset: 0);
    now += const Duration(days: 1).inMilliseconds;
    final parent = claim(kind: 'organize');
    final shared = begin(parent);
    store.finishAgentMaintenance(turnId: shared['id']! as String, complete: true);
    final unsent = begin(parent, role: character);
    store.setScreenMemoryEnabled(false);
    expect(store.isAgentTurnCurrent(unsent['id']! as String), isFalse);
    expect(store.requests(), isEmpty);
    expect(store.cards(), isEmpty);
    expect(store.messages().singleWhere((row) => row['id'] == 'unsent-user')['extraction_state'], 'pending');

    now += const Duration(days: 1).inMilliseconds;
    final later = begin(claim(kind: 'organize'), role: character);
    expect((later['sources'] as List).map((row) => (row as MemoryRow)['id']), ['unsent-user']);
    expect(
      write(later, 'first-effect', 'remember', {
        'source': 'unsent-user',
        'collection': 'our_story',
        'text': '我们一起看完了这一集。',
      }).applied,
      isTrue,
    );
    store.finishAgentMaintenance(turnId: later['id']! as String, complete: true);
    expect(store.cards(), hasLength(1));
  });

  for (final carried in [false, true]) {
    test(
      'off then on never restores an extracted screen from an unsent ${carried ? 'carried' : 'original'} organize scope',
      () {
        const screenId = 'screen:host:already-extracted';
        const userId = 'already-extracted-user';
        say(screenId, '我们一起看完了这一集。', offset: 0);
        say(userId, '我们一起看完了这一集。', role: 'user', offset: 0);
        void finish(MemoryRow turn) {
          final request = store.reserveAgentMaintenanceRequest(
            turnId: turn['id']! as String,
            provider: 'deepseek',
            model: 'deepseek-flash',
            inputTokens: 100,
            outputTokens: 100,
          )!;
          store.markRequestSent(request);
          store.finishRequest(request, terminal: 'complete');
          store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
        }

        finish(begin(claim(), role: character));
        expect(store.messages().map((row) => row['extraction_state']), ['done', 'done']);
        now += const Duration(hours: 25).inMilliseconds;
        var parent = claim(kind: 'organize');
        finish(begin(parent));
        if (carried) {
          // A previous process finished shared work but never reached the private
          // scope. The following parent legitimately captures that same revision.
          store.close();
          open();
          now += const Duration(hours: 25).inMilliseconds;
          parent = claim(kind: 'organize');
          if ((parent['scope_characters'] as List).contains(null)) finish(begin(parent));
        }
        final unsent = begin(parent, role: character);
        expect((unsent['sources'] as List).map((row) => (row as MemoryRow)['id']), [screenId, userId]);
        store.setScreenMemoryEnabled(false);
        expect(store.isAgentTurnCurrent(unsent['id']! as String), isFalse);
        expect(store.messages().map((row) => row['extraction_state']), ['done', 'done']);
        store.setScreenMemoryEnabled(true);
        // The exclusion belongs to the captured work, so it must survive a real
        // file reopen without deleting either source or changing its done state.
        store.close();
        open();
        now += const Duration(hours: 25).inMilliseconds;
        final later = begin(claim(kind: 'organize'), role: character);
        expect((later['sources'] as List).map((row) => (row as MemoryRow)['id']), [userId]);
        expect(
          write(later, 'retired-screen', 'remember', {
            'source': screenId,
            'collection': 'our_story',
            'text': '我们一起看完了这一集。',
          }).code,
          'source_not_in_turn',
        );
        expect(
          write(later, 'ordinary-source', 'remember', {
            'source': userId,
            'collection': 'our_story',
            'text': '我们一起看完了这一集。',
          }).applied,
          isTrue,
        );
      },
    );
  }

  group('cold organize screen retirement', () {
    void finish(MemoryRow turn) {
      final request = store.reserveAgentMaintenanceRequest(
        turnId: turn['id']! as String,
        provider: 'deepseek',
        model: 'deepseek-flash',
        inputTokens: 100,
        outputTokens: 100,
      )!;
      store.markRequestSent(request);
      store.finishRequest(request, terminal: 'complete');
      store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
    }

    for (final off in [false, true]) {
      test(
        'cold not_sent ${off ? 'off/on excludes the captured screen' : 'normally restores both sources'} on the same day',
        () {
          const screen = 'screen:host:cold-unserved';
          const user = 'user:host:cold-user';
          say(screen, '我们一起看完了这一集。', offset: 0);
          say(user, '我打算明天继续看。', role: 'user', offset: 0);
          finish(begin(claim(), role: character));
          now += const Duration(hours: 25).inMilliseconds;
          final parent = claim(kind: 'organize');
          final waiting = begin(parent);
          store.close();
          open();
          expect(store.isAgentTurnCurrent(waiting['id']! as String), isFalse);
          if (off) {
            store.setScreenMemoryEnabled(false);
            store.setScreenMemoryEnabled(true);
          }
          // No day or rolling permit was spent by that unsent organize.
          final restored = claim(kind: 'organize');
          expect(restored['id'], isNot(parent['id']));
          expect(restored['local_day'], parent['local_day']);
          finish(begin(restored));
          final private = begin(restored, role: character);
          expect((private['sources'] as List).map((row) => (row as MemoryRow)['id']), [if (!off) screen, user]);
          final attempted = write(private, 'old-screen', 'remember', {
            'source': screen,
            'collection': 'our_story',
            'text': '我们一起看完了这一集。',
          });
          expect(attempted.applied, !off);
          if (off) expect(attempted.code, 'source_not_in_turn');
          expect(
            write(private, 'ordinary-user', 'remember', {
              'source': user,
              'collection': 'our_story',
              'text': '他打算明天继续看。',
            }).applied,
            isTrue,
          );
          expect(store.messages().map((row) => row['extraction_state']), ['done', 'done']);
        },
      );
    }

    test('retirement does not mark a newer extracted revision captured only as its old revision', () {
      const screen = 'screen:host:corrected';
      say(screen, '我们一起看完了第一集。', offset: 0);
      finish(begin(claim(), role: character));
      now += const Duration(hours: 25).inMilliseconds;
      final old = claim(kind: 'organize');
      begin(old);
      store.close();
      open();
      store.editMessage(id: screen, expectedSourceRev: 1, text: '我们一起看完的是第二集。');
      finish(begin(claim(), role: character));
      store.setScreenMemoryEnabled(false);
      store.setScreenMemoryEnabled(true);
      final current = store.messages().single;
      expect(current['source_rev'], 2);
      expect(current['extraction_state'], 'done');
      expect(current['extraction_reason'], isNull);
      final restored = claim(kind: 'organize');
      finish(begin(restored));
      final private = begin(restored, role: character);
      expect((private['sources'] as List).single, containsPair('source_rev', 2));
      expect(
        write(private, 'new-version', 'remember', {
          'source': screen,
          'collection': 'our_story',
          'text': '我们一起看完的是第二集。',
        }).applied,
        isTrue,
      );
    });

    test('retirement leaves an extracted screen without any captured organize work available', () {
      const screen = 'screen:host:never-captured';
      say(screen, '我们今天一起看到了彩虹。', offset: 0);
      finish(begin(claim(), role: character));
      store.setScreenMemoryEnabled(false);
      store.setScreenMemoryEnabled(true);
      expect(store.messages().single['extraction_state'], 'done');
      expect(store.messages().single['extraction_reason'], isNull);
      now += const Duration(hours: 25).inMilliseconds;
      final parent = claim(kind: 'organize');
      finish(begin(parent));
      final private = begin(parent, role: character);
      expect((private['sources'] as List).single, containsPair('id', screen));
      expect(
        write(private, 'uncaptured-source', 'remember', {
          'source': screen,
          'collection': 'our_story',
          'text': '我们今天一起看到了彩虹。',
        }).applied,
        isTrue,
      );
    });

    test('cold disabled opening retires old unserved capture and keeps completed roles', () {
      final completedRole = character;
      const completedScreen = 'screen:host:cold-completed';
      const waitingScreen = 'screen:host:cold-waiting';
      const user = 'user:host:cold-ordinary';
      say(completedScreen, '我们一起看完了那场流星雨。', offset: 0);
      now++;
      character = store.ensureCompanionCharacter(sourceKey: 'local:cold-waiting')['id']! as String;
      say(waitingScreen, '我们今天一起看到了彩虹。', offset: 0);
      say(user, '我喜欢绿茶。', role: 'user', offset: 0);
      final extraction = claim();
      for (final role in (extraction['scope_characters'] as List).cast<String?>()) {
        finish(begin(extraction, role: role));
      }
      now += const Duration(hours: 25).inMilliseconds;
      final parent = claim(kind: 'organize');
      finish(begin(parent));
      final completed = begin(parent, role: completedRole);
      final saved = write(completed, 'completed-story', 'remember', {
        'source': completedScreen,
        'collection': 'our_story',
        'text': '我们一起看完了那场流星雨。',
      });
      expect(saved.applied, isTrue);
      finish(completed);
      final waiting = begin(parent, role: character);
      // Older releases can persist an off preference while these done source
      // captures remain. Reopen with that preference, without calling off again.
      store.close();
      open(screenMemoryEnabled: false);
      expect(store.screenMemoryEnabled, isFalse);
      expect(store.isAgentTurnCurrent(waiting['id']! as String), isFalse);
      expect(store.messages().firstWhere((row) => row['id'] == completedScreen)['extraction_reason'], isNull);
      expect(
        store.messages().firstWhere((row) => row['id'] == waitingScreen)['extraction_reason'],
        'screen_memory_disabled',
      );
      store.setScreenMemoryEnabled(true);
      now += const Duration(hours: 25).inMilliseconds;
      final restored = claim(kind: 'organize');
      expect(restored['scope_characters'], [character]);
      final private = begin(restored, role: character);
      expect((private['sources'] as List).map((row) => (row as MemoryRow)['id']), [user]);
      expect(
        write(private, 'retired-screen', 'remember', {
          'source': waitingScreen,
          'collection': 'our_story',
          'text': '我们今天一起看到了彩虹。',
        }).code,
        'source_not_in_turn',
      );
      expect(write(private, 'ordinary-user', 'remember', {'source': user, 'text': '喜欢绿茶。'}).applied, isTrue);
      expect(store.cards().where((row) => row['collection'] == 'our_story').single['id'], saved.targetId);
      expect(store.messages().map((row) => row['extraction_state']), ['done', 'done', 'done']);
    });
  });

  for (final mixedWaiting in [false, true]) {
    test(
      'off then on retains completed screen history while an unserved ${mixedWaiting ? 'mixed' : 'screen-only'} role stays trimmed',
      () {
        final completedRole = character;
        now++;
        final activeRole = store.ensureCompanionCharacter(sourceKey: 'local:active')['id']! as String;
        now++;
        final waitingRole = store.ensureCompanionCharacter(sourceKey: 'local:waiting')['id']! as String;
        String dispatch(MemoryRow turn) {
          final request = store.reserveAgentMaintenanceRequest(
            turnId: turn['id']! as String,
            provider: 'deepseek',
            model: 'deepseek-flash',
            inputTokens: 100,
            outputTokens: 100,
          )!;
          store.markRequestSent(request);
          return request;
        }

        void finish(MemoryRow turn) {
          store.finishRequest(dispatch(turn), terminal: 'complete');
          store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
        }

        void extract() {
          final parent = claim();
          for (final role in (parent['scope_characters'] as List).cast<String?>()) {
            finish(begin(parent, role: role));
          }
        }

        say('screen:host:completed', '我们一起看完了这场流星雨。', offset: 0);
        store.submitMessage(
          id: 'shared-user',
          sessionId: 'light:screen',
          text: '我喜欢红茶、蓝色和小说。',
          saidAtUtc: now,
          offsetMinutes: 0,
        );
        extract();
        now += const Duration(hours: 25).inMilliseconds;
        character = activeRole;
        say('active-user', '我周末想去散步。', role: 'user', offset: 0);
        character = waitingRole;
        say('screen:host:waiting', '今天我们一起看了新的一页。', offset: 0);
        if (mixedWaiting) {
          say('waiting-user', '我喜欢绿茶。', role: 'user', offset: 0);
        }
        extract();
        expect(store.messages().where(isCompanionScreenMemorySource).map((row) => row['extraction_state']), [
          'done',
          'done',
        ]);

        // The first day's shared writes exhaust the parent budget before B runs.
        final earlier = claim(kind: 'organize');
        final shared = begin(earlier);
        store.finishRequest(dispatch(shared), terminal: 'complete');
        for (final (index, text) in ['喜欢红茶。', '喜欢蓝色。', '喜欢小说。'].indexed) {
          expect(write(shared, 'shared-$index', 'remember', {'source': 'shared-user', 'text': text}).applied, isTrue);
        }
        store.finishAgentMaintenance(turnId: shared['id']! as String, complete: true);

        now += const Duration(hours: 25).inMilliseconds;
        final parent = claim(kind: 'organize');
        expect(parent['scope_characters'], [null, completedRole, activeRole, waitingRole]);
        finish(begin(parent));
        final completed = begin(parent, role: completedRole);
        store.finishRequest(dispatch(completed), terminal: 'complete');
        final saved = write(completed, 'first-story', 'remember', {
          'source': 'screen:host:completed',
          'collection': 'our_story',
          'text': '我们一起看完了这场流星雨。',
        });
        expect(saved.applied, isTrue);
        finish(completed);
        final active = begin(parent, role: activeRole);
        final activeRequest = dispatch(active);
        store.setScreenMemoryEnabled(false);
        expect(store.isAgentTurnCurrent(active['id']! as String), isTrue);
        final retained = claim(kind: 'organize');
        expect(retained['id'], parent['id']);
        expect(retained['completed_scopes'], ['', completedRole]);
        expect(retained['scope_characters'], [null, completedRole, activeRole, if (mixedWaiting) waitingRole]);
        // Both screen events were already done. Re-enable while A is active
        // to check retired C stays out without losing completed B's identity.
        store.setScreenMemoryEnabled(true);
        store.finishRequest(activeRequest, terminal: 'complete');
        expect(
          write(active, 'active-result', 'remember', {'source': 'active-user', 'text': '周末想去散步。'}).applied,
          isTrue,
        );
        finish(active);
        if (mixedWaiting) {
          final remaining = claim(kind: 'organize');
          expect(remaining['id'], parent['id']);
          final waiting = begin(remaining, role: waitingRole);
          expect((waiting['sources'] as List).map((row) => (row as MemoryRow)['id']), ['waiting-user']);
          expect(
            write(waiting, 'disabled-screen', 'remember', {
              'source': 'screen:host:waiting',
              'collection': 'our_story',
              'text': '今天我们一起看了新的一页。',
            }).code,
            'source_not_in_turn',
          );
          expect(
            write(waiting, 'waiting-result', 'remember', {'source': 'waiting-user', 'text': '喜欢绿茶。'}).applied,
            isTrue,
          );
          finish(waiting);
        }

        now += const Duration(hours: 25).inMilliseconds;
        expect(store.mergeAgentExactDuplicates(), 0);
        expect(
          store.nextAgentMaintenance(
            kind: 'organize',
            offsetMinutes: 0,
            estimateTokens: (text) => (text.runes.length / 4).ceil(),
          ),
          isNull,
          reason: 'the older unserved parent must not re-execute the completed role',
        );
        expect(store.cards().where((row) => row['collection'] == 'our_story').single['id'], saved.targetId);
      },
    );
  }

  test('turning off screen memory leaves a user-only extraction alive', () {
    say('user-only', '我喜欢红茶。', role: 'user');
    final turn = begin(claim(), role: character);
    store.setScreenMemoryEnabled(false);
    expect(store.isAgentTurnCurrent(turn['id']! as String), isTrue);
    expect(
      write(turn, 'still-running', 'remember', {
        'source': 'user-only',
        'text': '喜欢红茶。',
      }).applied,
      isTrue,
    );
    store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
    expect(store.messages().single['extraction_state'], 'done');
  });

  test('default-on store accepts saved opt-out; disabled lines are not backfilled after restart and re-enable', () {
    expect(store.screenMemoryEnabled, isTrue);
    store.setScreenMemoryEnabled(false);
    say('screen:host:off', '我们一起看过这一页。');
    store.close();
    open(screenMemoryEnabled: false);
    expect(store.screenMemoryEnabled, isFalse);
    store.setScreenMemoryEnabled(true);
    expect(
      store.messages().single['extraction_reason'],
      'screen_memory_disabled',
    );
    expect(
      store.nextAgentMaintenance(
        kind: 'extract',
        offsetMinutes: 0,
        estimateTokens: (text) => 1,
        forceTail: true,
      ),
      isNull,
    );
    say('screen:host:on', '我们又一起看了新的一页。');
    final turn = begin(claim(), role: character);
    expect((turn['sources'] as List).map((row) => (row as MemoryRow)['id']), [
      'screen:host:on',
    ]);
    now += const Duration(days: 1).inMilliseconds;
    final daily = begin(claim(kind: 'organize'));
    expect((daily['sources'] as List).map((row) => (row as MemoryRow)['id']), [
      'screen:host:on',
    ]);
  });

  test('screen memories use the same correction and deletion lineage after opting out', () {
    say('screen:host:lineage', '今晚一起看了 star 的变化。');
    final turn = begin(claim(), role: character);
    final written = write(turn, 'remember', 'remember', {
      'source': 'screen:host:lineage',
      'collection': 'our_story',
      'kind': 'episode',
      'text': '今晚一起看了 star 的变化。',
    });
    store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
    store.setScreenMemoryEnabled(false);
    expect(store.cards().single['id'], written.targetId);
    final correction = say('correction', '其实是昨晚。', role: 'user');
    final correcting = store.beginAgentTurn(
      messageId: correction['id']! as String,
      expectedSourceRev: 1,
      shownCardRevisions: {
        written.targetId!: store.cards().single['row_rev']! as int,
      },
    );
    expect(
      write(correcting, 'correct', 'revise', {
        'card': written.targetId,
        'text': '昨晚一起看了 star 的变化。',
      }).applied,
      isTrue,
    );
    final corrected = store.cards().single;
    expect(corrected['id'], written.targetId);
    expect(corrected['text'], '昨晚一起看了 star 的变化。');
    store.deleteCard(
      id: written.targetId!,
      expectedRowRev: corrected['row_rev']! as int,
    );
    expect(store.cards(), isEmpty);
  });
}
