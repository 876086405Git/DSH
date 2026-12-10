// Real SQLite owner, production usage SDK, and a loopback HTTP transport.
// Responses are protocol fixtures; no model, vendor bill or full engine runs.
import 'dart:async';
import 'dart:convert';
import 'dart:developer' show NativeRuntime, reachabilityBarrier;
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:dsh_app/companion/companion_local.dart';
import 'package:dsh_app/companion/companion_memory.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _at = 1795260000123;
const _host = 'local:test-owner';

class _Store extends CompanionMemoryStore {
  _Store(super.database, int Function() now) : super(nowMilliseconds: now);
  final closed = Completer<void>();
  List<MemoryRow> atClose = [];
  @override
  void close() {
    atClose = requests();
    super.close();
    closed.complete();
  }
}

class _InspectingUsageOwner extends CompanionMemoryOwner {
  _InspectingUsageOwner(_Store store, this.inspect)
      : super(store, CompanionLocal.at(Directory('/unused-usage-owner')), nowMilliseconds: () => _at);

  final void Function() inspect;

  @override
  void changed() {
    inspect();
    super.changed();
  }
}

class _Fixture {
  int now = _at;
  _Fixture({this.path, this.host = _host});
  final String host;
  final String? path;
  late final database = path == null ? sqlite3.openInMemory() : sqlite3.open(path!);
  late final store = _Store(database, () => now);
  late final owner = CompanionMemoryOwner(
    store,
    CompanionLocal.at(Directory('/unused-usage-owner')),
    nowMilliseconds: () => now,
  );
  late final HttpServer server;
  late final DshClient client;
  final queries = <Map<String, String>>[];
  final methods = <String>[];
  final started = Completer<void>();
  int status = 200;
  bool disposed = false;
  late Future<Map<String, Object?>> Function(Map<String, String>) answer;

  Future<void> open() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:${server.port}')));
    server.listen((request) async {
      methods.add(request.method);
      final query = Map<String, String>.from(request.uri.queryParameters);
      queries.add(query);
      expect(request.uri.path, '/dsh-go/v1/companion/usage');
      if (!started.isCompleted) started.complete();
      final response = await answer(query);
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(response));
      await request.response.close();
    });
    addTearDown(() async {
      await server.close(force: true);
      await client.close();
      disposeOwner();
      await store.closed.future;
    });
  }

  void disposeOwner() {
    if (disposed) return;
    disposed = true;
    owner.dispose();
  }

  MemoryRow delivery([String id = 'request']) => store.rememberHostChatDelivery(
    hostKey: host,
    instanceId: 'original-instance',
    sessionId: 'old-session',
    requestId: id,
    archiveId: store.archive['id']! as String,
    controlRevision: store.archive['control_revision']! as int,
    historyAfterSeq: store.archive['history_after_seq']! as int,
    observedAt: now,
  );

  Future<void> pull() => owner.refreshHostChatUsage(client, host);
}

Map<String, Object?> _snapshot(MemoryRow delivery, {String state = 'settled', int revision = 3}) {
  final running = state == 'running';
  return {
    'v': 1,
    'instanceId': delivery['instance_id'],
    'sessionId': delivery['session_id'],
    'requestId': delivery['request_id'],
    'binding': {
      'archiveId': delivery['archive_id'],
      'controlRevision': delivery['control_revision'],
      'historyAfterSeq': delivery['history_after_seq'],
    },
    'state': state,
    'complete': !running,
    'revision': revision,
    'gaps': [],
    'observedAdapterCalls': 1,
    'activeCalls': running ? 1 : 0,
    'physicalRequests': 1,
    'receipts': [
      {
        'receiptId': 'physical-${delivery['request_id']}',
        'callId': 'call-${delivery['request_id']}',
        'revision': revision,
        'requestIds': [delivery['request_id']],
        'provider': 'deepseek',
        'model': 'deepseek-flash',
        'phase': running ? 'active' : 'finished',
        'observation': 'fetch-invoked',
        'dispatched': true,
        'dispatchAtMs': _at - 1200,
        'handoffAtMs': _at - 1300,
        'physicalRequests': 1,
        'terminal': running ? 'incomplete' : 'complete',
        'complete': !running,
        'httpStatus': 200,
        'errorCode': null,
        'usage': {
          'provider': 'deepseek',
          'model': 'deepseek-flash',
          'start_usage': {'input_tokens': 90, 'vendor_extra': 7},
          'final_usage': {'input_tokens': 9, 'cache_read_input_tokens': 4, 'output_tokens': 3, 'vendor_extra': 11},
          'start_event': 'message_start',
          'final_event': 'message_delta',
          'usage_semantics': 'cumulative',
          'input_uncached': 9,
          'input_cache_read': 4,
          'input_cache_write': null,
          'output_tokens': 3,
          'stop_reason': running ? null : 'end_turn',
          'terminal': running ? 'incomplete' : 'complete',
          'complete': !running,
          'http_status': 200,
        },
      },
    ],
  };
}

Map<String, Object?> _unknown(MemoryRow delivery, {String instance = 'new-instance'}) => {
  'v': 1,
  'instanceId': instance,
  'sessionId': delivery['session_id'],
  'requestId': delivery['request_id'],
  'binding': null,
  'state': 'unknown',
  'complete': false,
  'revision': 0,
  'gaps': [if (instance != delivery['instance_id']) 'instance-changed' else 'missing-root'],
  'observedAdapterCalls': 0,
  'activeCalls': 0,
  'physicalRequests': null,
  'receipts': [],
};

void main() {
  test('a failed room notification keeps the next Host journal retry scheduled', () async {
    final dir = Directory.systemTemp.createTempSync('host-usage-notification-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/archive.sqlite';
    final first = _Fixture(path: path);
    final a = first.delivery('first'), b = first.delivery('second');
    for (final row in [a, b]) {
      expect(first.store.deferHostChatUsage(
        archiveId: row['archive_id'] as String, deliveryId: row['id'] as String,
        snapshot: _snapshot(row), observedAtMs: _at,
      ), isTrue);
    }
    first.store.close();
    final side = sqlite3.open('$path.host-usage.sqlite');
    side.select('PRAGMA locking_mode=EXCLUSIVE');
    side.execute('BEGIN EXCLUSIVE');
    final cold = _Fixture(path: path);
    final store = cold.store;
    cold.database.execute("""
      CREATE TRIGGER hold_second BEFORE INSERT ON memory_host_chat_receipts
      WHEN NEW.receipt_id = 'physical-second'
      BEGIN SELECT RAISE(ABORT,'the second receipt is temporarily unavailable'); END
    """);
    final lock = sqlite3.open('${dir.path}/observer.sqlite');
    lock.execute('CREATE TABLE room_revision(value INTEGER)');
    final reader = sqlite3.open('${dir.path}/observer.sqlite');
    lock.execute('BEGIN EXCLUSIVE');
    final scheduled = <Duration, void Function()>{};
    var notices = 0;
    final callbackErrors = <Object>[];
    final owner = runZoned(
      () => _InspectingUsageOwner(store, () {
        notices++;
        reader.select('SELECT * FROM room_revision');
      }),
      zoneSpecification: ZoneSpecification(
        handleUncaughtError: (self, parent, zone, error, stack) {
          if (error is SqliteException && error.resultCode == SqlError.SQLITE_BUSY) {
            callbackErrors.add(error);
          } else {
            parent.handleUncaughtError(zone, error, stack);
          }
        },
        createTimer: (self, parent, zone, delay, callback) {
          final timer = parent.createTimer(zone, delay, callback);
          if (delay == const Duration(seconds: 1) || delay == const Duration(seconds: 15)) {
            scheduled[delay] = () {
              timer.cancel();
              zone.run(callback);
            };
          }
          return timer;
        },
      ),
    );
    try {
      side.close();
      final firstRetry = scheduled.remove(const Duration(seconds: 1));
      expect(firstRetry, isNotNull);
      firstRetry!();
      expect(callbackErrors.single, isA<SqliteException>().having((e) => e.resultCode, 'room read', SqlError.SQLITE_BUSY));
      expect(store.requests().map((r) => r['receipt_id']), ['physical-first']);
      expect(store.hasPendingHostChatUsage, isTrue);
      lock.execute('COMMIT');
      cold.database.execute('DROP TRIGGER hold_second');
      final next = scheduled.remove(const Duration(seconds: 15));
      expect(next, isNotNull);
      next!();
      expect(store.requests().map((r) => r['receipt_id']), containsAll(['physical-first', 'physical-second']));
      expect(notices, 2);
    } finally {
      owner.dispose();
      await store.closed.future;
      reader.close();
      lock.close();
    }
  });

  for (final locked in [false, true]) {
    test('a cold owner imports saved Host usage after its journal unlocks: $locked', () async {
      final dir = Directory.systemTemp.createTempSync('cold-host-usage-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final journal = '$path.host-usage.sqlite';
      final first = _Fixture(path: path);
      final delivery = first.delivery('saved');
      expect(first.store.deferHostChatUsage(
        archiveId: delivery['archive_id'] as String, deliveryId: delivery['id'] as String,
        snapshot: _snapshot(delivery), observedAtMs: _at,
      ), isTrue);
      first.store.close();

      final peer = sqlite3.open(journal);
      var peerClosed = false;
      try {
        expect(peer.select('SELECT COUNT(*) AS n FROM observed_host_usage').single['n'], 1);
        if (locked) {
          peer.select('PRAGMA locking_mode=EXCLUSIVE');
          peer.execute('BEGIN EXCLUSIVE');
          final reader = sqlite3.open(journal);
          try {
            expect(() => reader.select('SELECT COUNT(*) FROM observed_host_usage'), throwsA(
              isA<SqliteException>().having((e) => e.resultCode, 'competing reader', SqlError.SQLITE_BUSY),
            ));
          } finally {
            reader.close();
          }
        }
        final cold = _Fixture(path: path);
        final owner = cold.owner;
        try {
          if (locked) {
            expect(cold.store.requests(), isEmpty);
            final settled = Completer<void>();
            owner.addListener(() {
              if (!settled.isCompleted && cold.store.requests().isNotEmpty) settled.complete();
            });
            peer.execute('COMMIT');
            peer.close();
            peerClosed = true;
            await settled.future.timeout(const Duration(seconds: 10));
          }
          final row = cold.store.requests().single;
          expect(row['delivery_ids'], [delivery['id']]);
          expect(row['output_tokens'], 3);
          final reader = sqlite3.open(journal);
          try {
            expect(reader.select('SELECT COUNT(*) AS n FROM observed_host_usage').single['n'], 0);
          } finally {
            reader.close();
          }
          expect(cold.queries, isEmpty);
        } finally {
          owner.dispose();
          await cold.store.closed.future;
        }
      } finally {
        if (!peerClosed) peer.close();
      }
    });
  }

  for (final legacy in [false, true]) {
    test('a cold owner replays saved Host usage after journal access returns (legacy: $legacy)', () async {
      final dir = Directory.systemTemp.createTempSync('cold-host-access-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final first = _Fixture(path: path);
      final delivery = first.delivery('saved');
      expect(first.store.deferHostChatUsage(archiveId: first.store.archiveId, deliveryId: delivery['id'] as String,
          snapshot: _snapshot(delivery), observedAtMs: _at), isTrue);
      first.store.close();
      final file = File('$path.host-usage.sqlite');
      final journal = legacy ? file.renameSync('$path.screen-usage.sqlite') : file;
      final mode = journal.statSync().mode & 511;
      expect((await Process.run('chmod', ['000', journal.path])).exitCode, 0);
      try {
        expect(() => sqlite3.open(journal.path, mode: OpenMode.readOnly).close(), throwsA(
            isA<SqliteException>().having((error) => error.resultCode, 'journal open', SqlError.SQLITE_CANTOPEN)));
        final cold = _Fixture(path: path);
        final owner = cold.owner;
        try {
          expect(cold.store.requests(), isEmpty);
          expect(cold.store.hasPendingHostChatUsage, isTrue);
          final settled = Completer<void>();
          owner.addListener(() {
            if (!settled.isCompleted && cold.store.requests().isNotEmpty) settled.complete();
          });
          expect((await Process.run('chmod', [mode.toRadixString(8), journal.path])).exitCode, 0);
          await settled.future.timeout(const Duration(seconds: 10));
          final row = cold.store.requests().single;
          expect([row['delivery_ids'], row['observed_at_ms'], row['output_tokens']], [
            [delivery['id']], _at, 3,
          ]);
          expect(cold.store.hasPendingHostChatUsage, isFalse);
          expect(cold.queries, isEmpty);
        } finally {
          owner.dispose();
          await cold.store.closed.future;
        }
      } finally {
        await Process.run('chmod', [mode.toRadixString(8), journal.path]);
      }
    }, skip: Platform.isWindows || Process.runSync('id', ['-u']).stdout.toString().trim() == '0'
        ? 'Requires enforced POSIX permissions' : false);
  }

  for (final side in ['host', 'screen']) {
    test('a cold owner retries a damaged $side journal after its local reader closes', () async {
      final dir = Directory.systemTemp.createTempSync('local-journal-reader-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final journal = File('$path.$side-usage.sqlite');
      final original = List.filled(1024, 0x51);
      journal.writeAsBytesSync(original);
      final peer = sqlite3.open(journal.path, mode: OpenMode.readOnly);
      var peerClosed = false;
      final cold = _Fixture(path: path);
      final retries = <void Function()>[];
      final owner = runZoned(() => cold.owner, zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, delay, callback) {
          final timer = parent.createTimer(zone, delay, callback);
          if (delay == const Duration(seconds: 1) || delay == const Duration(seconds: 15)) {
            retries.add(() {
              timer.cancel();
              zone.run(callback);
            });
          }
          return timer;
        },
      ));
      try {
        expect(journal.existsSync(), isTrue);
        expect(cold.store.hasPendingHostChatUsage, isTrue);
        retries.removeAt(0)();
        expect(journal.existsSync(), isTrue);
        peer.close();
        peerClosed = true;
        retries.removeAt(0)();
        expect(journal.existsSync(), isFalse);
        expect(cold.store.hasPendingHostChatUsage, isFalse);
        final saved = dir.listSync().whereType<File>().where((file) =>
            file.uri.pathSegments.last.startsWith('${journal.uri.pathSegments.last}.unreadable-'));
        expect(saved.single.readAsBytesSync(), original);
      } finally {
        if (!peerClosed) peer.close();
        owner.dispose();
        await cold.store.closed.future;
      }
    }, skip: !Platform.isLinux);
  }

  test('a cold owner with a damaged Host journal still settles a new delivery', () async {
    final dir = Directory.systemTemp.createTempSync('damaged-cold-host-usage-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/archive.sqlite';
    final first = _Fixture(path: path);
    first.store.close();
    File('$path.host-usage.sqlite').writeAsStringSync('an incomplete journal');
    final cold = _Fixture(path: path);
    final delivery = cold.delivery('new');
    cold.answer = (_) async => _snapshot(delivery);
    await cold.open();
    await cold.pull();
    expect(cold.queries, hasLength(1));
    expect(cold.store.requests().single['delivery_ids'], [delivery['id']]);
    expect(cold.store.hasPendingHostChatUsage, isFalse);
  });

  test('a Host observation survives a temporarily read-only usage journal after the bridge leaves', () async {
    final dir = Directory.systemTemp.createTempSync('readonly-host-usage-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/archive.sqlite', side = '$path.host-usage.sqlite';
    final f = _Fixture(path: path);
    final row = f.delivery();
    final observed = f.now;
    // An existing readable database can open successfully and still reject its first write.
    final seed = sqlite3.open(side);
    seed.execute('CREATE TABLE probe(value TEXT)');
    seed.close();
    final mode = FileStat.statSync(side).mode & 511;
    expect((await Process.run('chmod', ['0444', side])).exitCode, 0);
    final writer = sqlite3.open(path);
    try {
      final probe = sqlite3.open(side);
      try {
        try {
          probe.execute("INSERT INTO probe VALUES('test')");
          markTestSkipped('The account bypasses the file write restriction');
          return;
        } on SqliteException catch (error) {
          expect(error.resultCode, SqlError.SQLITE_READONLY);
        }
      } finally {
        probe.close();
      }
      f.database.execute('PRAGMA busy_timeout=0');
      f.answer = (_) async {
        writer.execute('BEGIN IMMEDIATE');
        return _snapshot(row);
      };
      await f.open();
      await f.pull();
      await f.server.close(force: true);
      expect((await Process.run('chmod', [mode.toRadixString(8), side])).exitCode, 0);
      writer.execute('COMMIT');
      f.now += 60000;
      f.disposeOwner();
      await f.store.closed.future.timeout(const Duration(seconds: 5));
      final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => f.now);
      try {
        expect(cold.requests().map((r) => [r['delivery_ids'], r['observed_at_ms']]), [
          [[row['id']], observed],
        ]);
        expect(f.methods, ['GET']);
      } finally {
        cold.close();
      }
    } finally {
      if (!writer.autocommit) writer.execute('ROLLBACK');
      writer.close();
      await Process.run('chmod', [mode.toRadixString(8), side]);
    }
  }, skip: Platform.isWindows ? 'Uses POSIX file permissions' : false);

  for (final field in ['snapshot', 'checksum', 'observed_at_ms', 'delivery_id', 'invalid JSON', 'invalid shape']) {
    test('a malformed usage row leaves the next receipt available on cold open: $field', () {
      final dir = Directory.systemTemp.createTempSync('bad-host-usage-row-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final f = _Fixture(path: path);
      final bad = f.delivery('bad'), good = f.delivery('good');
      for (final row in [bad, good]) {
        expect(f.store.deferHostChatUsage(
          archiveId: row['archive_id'] as String,
          deliveryId: row['id'] as String,
          snapshot: _snapshot(row),
          observedAtMs: _at,
        ), isTrue);
      }
      f.store.close();
      final file = '$path.host-usage.sqlite';
      final side = sqlite3.open(file);
      try {
        if (field == 'invalid JSON' || field == 'invalid shape') {
          final raw = field == 'invalid JSON' ? '{' : '[]';
          final sum = sha256.convert(utf8.encode(jsonEncode([bad['archive_id'], bad['id'], raw, _at]))).toString();
          side.execute('UPDATE observed_host_usage SET snapshot=?,checksum=? WHERE delivery_id=?', [raw, sum, bad['id']]);
        } else {
          side.execute("UPDATE observed_host_usage SET $field=x'01' WHERE delivery_id=?", [bad['id']]);
        }
      } finally {
        side.close();
      }
      final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _at + 1);
      addTearDown(cold.close);
      expect(cold.requests().single['delivery_ids'], [good['id']]);
      expect(cold.pendingHostChatDeliveries(_host).single['id'], bad['id']);
      expect(cold.retryDeferredHostChatUsage(), isFalse);
      expect(File(file).existsSync(), isTrue);
      expect(dir.listSync().where((f) => f.path.contains('.unreadable-')), isEmpty);
    });
  }

  for (final sameArchive in [true, false]) {
    test('a room hears a late Host GET committed after the requesting owner leaves (same archive: $sameArchive)', () async {
      final dir = Directory.systemTemp.createTempSync('late-host-room-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/memory.sqlite';
      final first = _Fixture(path: path);
      final delivery = first.delivery();
      final release = Completer<void>();
      first.answer = (_) async {
        await release.future;
        return _snapshot(delivery);
      };
      await first.open();
      final pulling = first.pull();
      await first.started.future;
      first.disposeOwner();
      expect(first.store.closed.isCompleted, isFalse);
      final next = _Fixture(path: sameArchive ? path : '${dir.path}/other.sqlite');
      final seen = <List<Object?>>[];
      next.owner.addListener(() {
        seen.add(next.store.requests().map((row) => row['receipt_id']).toList());
      });
      try {
        release.complete();
        await pulling;
        await first.store.closed.future;
        await pumpEventQueue();
        final saved = next.store.requests();
        expect(saved, hasLength(sameArchive ? 1 : 0));
        if (sameArchive) expect(saved.single['delivery_ids'], [delivery['id']]);
        expect(seen, sameArchive ? [[saved.single['receipt_id']]] : isEmpty);
        expect(first.methods, ['GET']);
        expect(next.queries, isEmpty);
      } finally {
        next.disposeOwner();
        await next.store.closed.future;
      }
    });
  }

  test('an already open room hears the only Host receipt after its previous owner closes', () async {
    final dir = Directory.systemTemp.createTempSync('host-parked-room-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/memory.sqlite';
    final first = _Fixture(path: path);
    final row = first.delivery();
    final sibling = _Fixture(path: path);
    final settled = Completer<void>();
    sibling.owner.addListener(() {
      if (!settled.isCompleted && sibling.store.requests().isNotEmpty) settled.complete();
    });
    final main = sqlite3.open(path);
    final side = sqlite3.open('$path.host-usage.sqlite');
    try {
      first.database.execute('PRAGMA busy_timeout=0');
      main.execute('BEGIN IMMEDIATE');
      side.execute('BEGIN EXCLUSIVE');
      expect(first.store.retainObservedHostChatUsage(row, _snapshot(row), _at), isNull);
      first.disposeOwner();
      await first.store.closed.future;
      main.execute('COMMIT');
      side.execute('COMMIT');
      await settled.future.timeout(const Duration(seconds: 6));
      expect(sibling.store.requests().single['delivery_ids'], [row['id']]);
      expect(sibling.queries, isEmpty);
    } finally {
      main.close();
      side.close();
      first.disposeOwner();
      sibling.disposeOwner();
      await sibling.store.closed.future;
    }
  });

  test('the room sees an earlier queued receipt while the current observation is still pending', () async {
    final directory = Directory.systemTemp.createTempSync('host-partial-drain-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final f = _Fixture(path: path);
    final current = f.delivery('current');
    f.database.execute('PRAGMA busy_timeout=0');
    final writer = sqlite3.open(path);
    final side = sqlite3.open('$path.host-usage.sqlite')..execute('CREATE TABLE marker(id INTEGER)');
    var queued = false;
    f.answer = (_) async {
      final earlier = f.delivery('earlier');
      writer.execute('BEGIN IMMEDIATE');
      side.execute('BEGIN EXCLUSIVE');
      queued = f.store.retainObservedHostChatUsage(earlier, _snapshot(earlier), _at) == null;
      writer.execute('COMMIT');
      side.execute('COMMIT');
      return _snapshot(current);
    };
    await f.open();
    f.database.createFunction(
      functionName: 'hold_journal',
      argumentCount: const AllowedArgumentCount(0),
      function: (_) {
        side.execute('BEGIN EXCLUSIVE');
        return 1;
      },
    );
    f.database.execute('''CREATE TEMP TRIGGER hold_after_first AFTER INSERT ON memory_host_chat_receipts
      WHEN NEW.receipt_id='physical-earlier' BEGIN SELECT hold_journal(); END''');
    final notices = <List<Object?>>[];
    f.owner.addListener(() => notices.add(f.store.requests().map((row) => row['receipt_id']).toList()));
    try {
      await f.pull();
      expect(queued, isTrue);
      expect(f.store.hasUnwrittenHostChatUsage, isTrue);
      expect(f.store.requests().map((row) => row['receipt_id']), ['physical-earlier']);
      expect(notices, [['physical-earlier']]);
    } finally {
      if (!side.autocommit) side.execute('ROLLBACK');
      if (!writer.autocommit) writer.execute('ROLLBACK');
      side.close();
      writer.close();
    }
  });

  test('the room retries an observed receipt after its first journal write isolates the file', () async {
    final directory = Directory.systemTemp.createTempSync('host-isolated-observation-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final f = _Fixture(path: path);
    final row = f.delivery();
    final legacy = sqlite3.open('$path.screen-usage.sqlite');
    addTearDown(legacy.close);
    f.answer = (_) async {
      legacy.execute('BEGIN EXCLUSIVE');
      File('$path.host-usage.sqlite').writeAsStringSync('incomplete journal');
      return _snapshot(row);
    };
    await f.open();
    final notified = Completer<void>();
    f.owner.addListener(() {
      if (!notified.isCompleted && f.store.requests().isNotEmpty) notified.complete();
    });
    try {
      await f.pull();
      expect(f.store.hasUnwrittenHostChatUsage, isTrue);
      expect(f.store.requests(), isEmpty);
    } finally {
      if (!legacy.autocommit) legacy.execute('ROLLBACK');
    }
    await notified.future.timeout(const Duration(seconds: 5));
    expect(f.store.requests().single['delivery_ids'], [row['id']]);
    expect(f.queries, hasLength(1));
  });

  test('a journaled Host observation settles when only the main write lock ends', () async {
    final dir = await Directory.systemTemp.createTemp('host-durable-retry-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/archive.sqlite';
    final f = _Fixture(path: path);
    final delivery = f.delivery();
    f.database.execute('PRAGMA busy_timeout=0');
    f.answer = (_) async => _snapshot(delivery);
    await f.open();
    final main = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
    final notified = Completer<void>();
    f.owner.addListener(() {
      if (!notified.isCompleted && f.store.requests().isNotEmpty) notified.complete();
    });
    try {
      await f.pull();
      final side = sqlite3.open('$path.host-usage.sqlite', mode: OpenMode.readOnly);
      try {
        expect(side.select('SELECT delivery_id FROM observed_host_usage').single['delivery_id'], delivery['id']);
      } finally {
        side.close();
      }
      expect(f.store.requests(), isEmpty);
      main.execute('COMMIT');
      await notified.future.timeout(const Duration(seconds: 5));
      expect(f.store.requests().single['delivery_ids'], [delivery['id']]);
      expect(f.queries, hasLength(1));
    } finally {
      if (!main.autocommit) main.execute('ROLLBACK');
      main.close();
    }
  });

  for (final writerImports in [false, true]) {
    test('a direct journal write refreshes live rooms after main unlocks (writer imports: $writerImports)', () async {
      final dir = Directory.systemTemp.createTempSync('host-direct-replay-');
      final path = '${dir.path}/archive.sqlite';
      final writer = _Fixture(path: path);
      final row = writer.delivery();
      final rooms = [_Fixture(path: path), _Fixture(path: path), _Fixture(path: '${dir.path}/other.sqlite'), _Fixture(path: path)];
      final notices = [for (final _ in rooms) <String?>[]];
      final received = [Completer<void>(), Completer<void>()];
      final lock = sqlite3.open(path);
      try {
        writer.database.execute('PRAGMA busy_timeout=0');
        for (var i = 0; i < rooms.length; i++) {
          final room = rooms[i];
          room.owner.addListener(() {
            notices[i].add(room.store.requests().singleOrNull?['receipt_id'] as String?);
            if (i < 2 && !received[i].isCompleted) {
              received[i].complete();
            }
          });
          room.database.execute('PRAGMA busy_timeout=0');
        }
        lock.execute('BEGIN IMMEDIATE');
        expect(writer.store.retainObservedHostChatUsage(row, _snapshot(row), _at), isFalse);
        final side = sqlite3.open('$path.host-usage.sqlite', mode: OpenMode.readOnly);
        try {
          expect(side.select('SELECT delivery_id FROM observed_host_usage').single['delivery_id'], row['id']);
        } finally {
          side.close();
        }
        if (!writerImports) {
          writer.store.close();
        }
        await Future<void>.delayed(Duration.zero);
        rooms[3].disposeOwner();
        await rooms[3].store.closed.future;
        for (final room in rooms.take(2)) {
          expect(room.store.hasPendingHostChatUsage, isTrue, reason: 'a live room must receive the durable observation');
          expect(room.store.retryDeferredHostChatUsage(), isFalse);
        }
        expect(rooms.first.store.requests(), isEmpty);
        expect(notices, everyElement(isEmpty));
        lock.execute('COMMIT');
        if (writerImports) {
          expect(writer.store.retryDeferredHostChatUsage(), isTrue);
          writer.store.close();
        }
        await Future.wait(received.map((signal) => signal.future)).timeout(const Duration(seconds: 20));
        await Future<void>.delayed(Duration.zero);
        for (final i in [0, 1]) {
          final saved = rooms[i].store.requests().single;
          expect([saved['receipt_id'], saved['observed_at_ms']], ['physical-request', _at]);
          expect(notices[i], ['physical-request']);
        }
        expect(notices[2], isEmpty);
        expect(rooms[2].store.requests(), isEmpty);
        expect(notices[3], isEmpty);
      } finally {
        if (!lock.autocommit) {
          lock.execute('ROLLBACK');
        }
        lock.close();
        if (!writer.store.closed.isCompleted) {
          writer.store.close();
        }
        for (final room in rooms) {
          room.disposeOwner();
        }
        dir.deleteSync(recursive: true);
      }
    });
  }

  for (final lateUnlock in [false, true]) {
    test('active Host usage listeners see the saved observation after the bridge leaves (late: $lateUnlock)', () async {
      final dir = await Directory.systemTemp.createTemp('host-usage-listener-');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final f = _Fixture(path: path);
      final row = f.delivery();
      final main = sqlite3.open(path), side = sqlite3.open('$path.host-usage.sqlite');
      addTearDown(main.close);
      addTearDown(side.close);
      f.database.execute('PRAGMA busy_timeout=0');
      f.answer = (_) async => _snapshot(row);
      await f.open();
      final notified = Completer<void>();
      f.owner.addListener(() {
        if (!notified.isCompleted && f.store.requests().isNotEmpty) notified.complete();
      });
      main.execute('BEGIN IMMEDIATE');
      side.execute('BEGIN EXCLUSIVE');
      final observed = Completer<void>();
      var intervals = 0;
      try {
        await runZoned(() async {
          final pull = f.pull();
          await observed.future.timeout(const Duration(seconds: 3));
          if (lateUnlock) {
            // Give all fifteen attempts time to settle before either file accepts a write.
            await Future<void>.delayed(const Duration(milliseconds: 100));
            await pull.timeout(const Duration(seconds: 3));
          }
          await f.server.close(force: true);
          main.execute('COMMIT');
          side.execute('COMMIT');
          await pull;
          await notified.future.timeout(const Duration(seconds: 3));
        }, zoneSpecification: ZoneSpecification(createTimer: (self, parent, zone, duration, callback) {
          if (duration == const Duration(seconds: 1)) {
            if (++intervals == (lateUnlock ? 14 : 1)) observed.complete();
            return parent.createTimer(zone, const Duration(milliseconds: 10), callback);
          }
          if (duration == const Duration(seconds: 15)) {
            return parent.createTimer(zone, const Duration(milliseconds: 30), callback);
          }
          return parent.createTimer(zone, duration, callback);
        }));
        expect(f.queries, hasLength(1));
        expect(f.store.requests().single['delivery_ids'], [row['id']]);
      } finally {
        if (!main.autocommit) main.execute('ROLLBACK');
        if (!side.autocommit) side.execute('ROLLBACK');
      }
    });
  }

  for (final unopenable in [false, true]) {
    test('the next Host delivery is polled after the first write fails (unopenable journal: $unopenable)', () async {
      final dir = Directory.systemTemp.createTempSync('failed-usage-write-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final f = _Fixture(path: path);
      final a = f.delivery('a');
      f.now++;
      final b = f.delivery('b');
      final blockedPath = Directory('$path.host-usage.sqlite');
      if (unopenable) blockedPath.createSync();
      final lock = sqlite3.open(path);
      addTearDown(lock.close);
      f.database.execute('PRAGMA busy_timeout=0');
      f.answer = (query) async {
        if (query['requestId'] == 'a') {
          if (unopenable) {
            lock.execute('BEGIN IMMEDIATE');
          } else {
            f.database.execute("""CREATE TEMP TRIGGER reject_link BEFORE INSERT ON memory_host_chat_delivery_receipts
              BEGIN SELECT RAISE(ABORT, 'rejected link'); END""");
          }
          return _snapshot(a);
        }
        if (unopenable) {
          lock.execute('COMMIT');
        } else {
          f.database.execute('DROP TRIGGER reject_link');
        }
        return _snapshot(b);
      };
      await f.open();
      try {
        await f.pull().timeout(const Duration(seconds: 3));
        expect(f.queries.map((q) => q['requestId']), ['a', 'b']);
        if (unopenable) {
          expect(f.store.requests().expand((row) => row['delivery_ids'] as List<Object?>),
              unorderedEquals([a['id'], b['id']]));
          expect(f.store.pendingHostChatDeliveries(_host), isEmpty);
        } else {
          expect(f.store.requests().single['delivery_ids'], [b['id']]);
          expect(f.store.pendingHostChatDeliveries(_host).single['id'], a['id']);
        }
        f.disposeOwner();
        await f.store.closed.future.timeout(const Duration(seconds: 2));
      } finally {
        if (blockedPath.existsSync()) blockedPath.deleteSync();
        if (!lock.autocommit) lock.execute('ROLLBACK');
      }
    });
  }

  for (final count in [1, 2]) {
    test('two persistently locked usage files eventually release the receipt owner ($count observed)', () async {
      final dir = Directory.systemTemp.createTempSync('host-usage-busy-owner-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final f = _Fixture(path: path);
      final deliveries = {for (var i = 0; i < count; i++) 'request-$i': f.delivery('request-$i')};
      final mainLock = sqlite3.open(path);
      final sideLock = sqlite3.open('$path.host-usage.sqlite');
      final lastResponse = Completer<void>();
      addTearDown(mainLock.close);
      addTearDown(sideLock.close);
      f.database.execute('PRAGMA busy_timeout=0');
      var received = 0;
      f.answer = (query) async {
        if (received == 0) {
          mainLock.execute('BEGIN IMMEDIATE');
          sideLock.execute('BEGIN EXCLUSIVE');
        }
        if (++received == count) lastResponse.complete();
        return _snapshot(deliveries[query['requestId']]!);
      };
      await f.open();
      final resume = Completer<void>();
      var firstRetry = true;
      final pull = count == 1 ? f.pull() : runZoned(f.pull, zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, delay, callback) {
          if (delay != const Duration(seconds: 1)) return parent.createTimer(zone, delay, callback);
          if (firstRetry) {
            firstRetry = false;
            return parent.createTimer(zone, Duration.zero, () => unawaited(resume.future.then((_) => zone.run(callback))));
          }
          return parent.createTimer(zone, const Duration(milliseconds: 10), callback);
        },
      ));
      await lastResponse.future;
      try {
        f.disposeOwner();
        if (count == 2) {
          // The second GET has returned while its predecessor's first retry is still pending.
          await Future<void>.delayed(const Duration(seconds: 16));
          resume.complete();
        }
        await Future.wait([pull, f.store.closed.future]).timeout(const Duration(seconds: 20));
        expect(f.store.atClose, isEmpty);
        expect(f.methods, List.filled(count, 'GET'));
      } finally {
        mainLock.execute('COMMIT');
        sideLock.execute('COMMIT');
      }
      final reopened = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _at);
      addTearDown(reopened.close);
      expect(reopened.requests().expand((row) => row['delivery_ids'] as List<Object?>),
          unorderedEquals(deliveries.values.map((row) => row['id'])));
    });
  }

  test('a delayed retry of the first observation can still save after the archive unlocks', () async {
    final dir = Directory.systemTemp.createTempSync('host-usage-delayed-retry-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/archive.sqlite';
    final f = _Fixture(path: path);
    final delivery = f.delivery();
    final mainLock = sqlite3.open(path), sideLock = sqlite3.open('$path.host-usage.sqlite');
    addTearDown(mainLock.close);
    addTearDown(sideLock.close);
    f.database.execute('PRAGMA busy_timeout=0');
    f.answer = (_) async {
      mainLock.execute('BEGIN IMMEDIATE');
      sideLock.execute('BEGIN EXCLUSIVE');
      return _snapshot(delivery);
    };
    await f.open();
    // The phone resumes late, and the *first* retry still finds both files locked.
    final resumed = Completer<void>();
    var delayed = false;
    final pull = runZoned(f.pull, zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, delay, callback) {
        if (!delayed && delay == const Duration(seconds: 1)) {
          delayed = true;
          return parent.createTimer(zone, const Duration(seconds: 16), () {
            callback();
            resumed.complete();
          });
        }
        return parent.createTimer(zone, delay, callback);
      },
    ));
    try {
      await pull;
      f.disposeOwner();
      await resumed.future.timeout(const Duration(seconds: 23));
      mainLock.execute('COMMIT');
      sideLock.execute('COMMIT');
      await f.store.closed.future.timeout(const Duration(seconds: 5));
      expect(f.store.atClose.single['delivery_ids'], [delivery['id']]);
    } finally {
      if (!mainLock.autocommit) mainLock.execute('COMMIT');
      if (!sideLock.autocommit) sideLock.execute('COMMIT');
    }
  });

  for (final legacy in [false, true]) {
    test('an unreadable usage journal leaves the remaining Host receipts reachable: legacy $legacy', () async {
      final dir = Directory.systemTemp.createTempSync('unreadable-usage-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final f = _Fixture(path: path);
      final first = f.delivery('first');
      f.now++;
      final second = f.delivery('second');
      // A readable, earlier Host observation behind the unreadable legacy file must still replay.
      if (legacy) {
        expect(f.store.deferHostChatUsage(
          archiveId: first['archive_id'] as String,
          deliveryId: first['id'] as String,
          snapshot: _snapshot(first),
          observedAtMs: _at - 10,
        ), isTrue);
      }
      final broken = File('$path.${legacy ? 'screen' : 'host'}-usage.sqlite');
      if (legacy) {
        broken.writeAsBytesSync(List.filled(1024, 0x51));
      } else {
        final journal = sqlite3.open(broken.path);
        journal.execute('CREATE TABLE original_evidence(value TEXT)');
        journal.close();
        final bytes = broken.readAsBytesSync()..[100] = 0;
        broken.writeAsBytesSync(bytes);
      }
      final original = broken.readAsBytesSync();
      final check = sqlite3.open(broken.path);
      try {
        expect(() => check.select('SELECT name FROM sqlite_schema'),
            throwsA(isA<SqliteException>().having((e) => e.resultCode, 'SQLite code',
                legacy ? SqlError.SQLITE_NOTADB : SqlError.SQLITE_CORRUPT)));
      } finally {
        check.close();
      }
      f.answer = (query) async => _snapshot(query['requestId'] == 'first' ? first : second);
      await f.open();
      try {
        await f.pull().timeout(const Duration(seconds: 3));
        expect(f.queries.map((q) => q['requestId']), legacy ? ['second'] : ['first', 'second']);
        expect(f.store.hostChatDeliveries().map((r) => r['state']), everyElement('settled'));
        final rows = f.store.requests();
        expect(rows, hasLength(2));
        if (legacy) {
          expect(rows.singleWhere((r) => (r['delivery_ids'] as List).contains(first['id']))['observed_at_ms'], _at - 10);
        }
        expect(dir.listSync(recursive: true).whereType<File>().where((file) =>
            file.path != broken.path && file.lengthSync() == original.length &&
            orderedEquals(original).matches(file.readAsBytesSync(), {})), hasLength(1));
        f.disposeOwner();
        await f.store.closed.future.timeout(const Duration(seconds: 3));
      } finally {
        // Let an unfixed owner finish its retry as part of fixture teardown.
        if (broken.existsSync()) broken.deleteSync();
      }
    });
  }

  for (final permission in ['connection', 'directory']) {
    test('shown sources from two hosts survive a read-only archive ($permission)', () async {
      final folder = await Directory.systemTemp.createTemp('shown-readonly-');
      final path = '${folder.path}/memory.sqlite';
      final fixture = _Fixture(path: path);
      final store = fixture.store, owner = fixture.owner;
      final phoneSession = store.lightSessionId;
      final history = (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int);
      final grant = store.shownScreenMemoryGrant;
      CompanionShownScreenLine shown(String suffix, String host, String words) => (
        history: history, id: 'screen:shared:$suffix', sessionId: phoneSession, characterId: null, hostKey: host,
        words: words, saidAtUtc: _at, offsetMinutes: 480, saw: '海图', appLabel: '地图',
      );
      final first = shown('cd46d1a9-9ed2-4774-b029-000000000001', 'ssh:first', '蓝船进港了。');
      final second = shown('cd46d1a9-9ed2-4774-b029-000000000002', 'ssh:second', '金船起航了。');
      final side = sqlite3.open('$path.screen-usage.sqlite');
      final mode = folder.statSync().mode & 511;
      try {
        if (permission == 'directory') {
          side.select('PRAGMA journal_mode=WAL');
          side.execute('CREATE TABLE writable (n INTEGER)');
          expect(Process.runSync('chmod', ['0555', folder.path]).exitCode, 0);
          final probe = sqlite3.open('$path.screen-usage.sqlite');
          try {
            probe.execute('INSERT INTO writable VALUES(1)');
          } finally {
            probe.close();
          }
        } else {
          fixture.database.execute('PRAGMA query_only=ON');
        }
        for (final line in [first, first, second]) {
          await expectLater(owner.saveShownScreenLine(
            () => store.saveShownScreenOriginal(line, displayGrant: grant), original: line, displayGrant: grant,
          ), throwsA(isA<SqliteException>().having((e) => e.resultCode, 'main write', SqlError.SQLITE_READONLY)));
        }
        expect(store.messages(), isEmpty);
        if (permission == 'directory') {
          expect(Process.runSync('chmod', [mode.toRadixString(8), folder.path]).exitCode, 0);
        }
        final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _at);
        try {
          final rows = cold.messages();
          expect(rows.map((row) => row['text']), [first.words, second.words]);
          expect(rows.map((row) => row['id']), [first.id, second.id]);
          expect(rows.every((row) => row['session_id'] == phoneSession && row['said_at_utc'] == _at &&
              row['offset_minutes'] == 480 && row['screen_saw'] == '海图' && row['screen_app_label'] == '地图'), isTrue);
          expect(cold.screenSourceHostMatches(hostKey: 'ssh:second', sourceIds: [first.id, second.id]),
              {first.id: false, second.id: true});
        } finally {
          cold.close();
        }
      } finally {
        if (permission == 'directory') {
          Process.runSync('chmod', [mode.toRadixString(8), folder.path]);
        } else {
          fixture.database.execute('PRAGMA query_only=OFF');
        }
        owner.flushShownScreenLines();
        fixture.disposeOwner();
        await store.closed.future;
        side.close();
        await folder.delete(recursive: true);
      }
    }, skip: permission == 'directory' && (Platform.isWindows ||
        Process.runSync('id', ['-u']).stdout.toString().trim() == '0') ? 'Requires enforced POSIX permissions' : false);
  }

  for (final start in ['empty', 'waiting', 'journal available']) {
    test('shown words survive a full archive and keep their original order ($start)', () async {
      final folder = await Directory.systemTemp.createTemp('shown-full-');
      addTearDown(() => folder.delete(recursive: true));
      final path = '${folder.path}/memory.sqlite';
      final f = _Fixture(path: path);
      final owner = f.owner, db = f.database, store = f.store;
      final history = (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int);
      CompanionShownScreenLine line(String id, String words) => (
        history: history, id: 'screen::$id', sessionId: store.lightSessionId, characterId: null,
        hostKey: null, words: words, saidAtUtc: _at, offsetMinutes: 0, saw: null, appLabel: null,
      );
      final first = line('shoes', '蓝鞋停在钟楼下。'), second = line('bell', '钟响过两下。');
      final journal = sqlite3.open('$path.screen-usage.sqlite');
      final writer = sqlite3.open(path);
      db.execute('PRAGMA busy_timeout=0');
      db.execute('CREATE TABLE fixture_full(payload BLOB)');
      db.execute('CREATE TRIGGER fill_original BEFORE INSERT ON memory_messages BEGIN '
          'INSERT INTO fixture_full VALUES(zeroblob(262144)); END');
      final pages = db.select('PRAGMA page_count').single.values.single;
      db.execute('PRAGMA max_page_count=$pages');
      Future<void> save(CompanionShownScreenLine shown) =>
          owner.saveShownScreenLine(() => store.saveShownScreenOriginal(shown), phoneId: shown.id, original: shown);
      final full = isA<SqliteException>().having((e) => e.resultCode, 'SQLite code', SqlError.SQLITE_FULL);
      try {
        if (start != 'journal available') journal.execute('BEGIN IMMEDIATE');
        if (start == 'waiting') {
          writer.execute('BEGIN IMMEDIATE');
          await save(first);
          writer.execute('ROLLBACK');
          expect(() => owner.flushShownScreenLines(beforeUserMessage: true), throwsA(full));
        } else {
          // Preserve the write error delivered to the immediate caller.
          await expectLater(save(first), throwsA(full));
        }
        if (start != 'journal available') expect(owner.pendingPhoneScreenIds, contains(first.id));
        await save(second);
        if (start != 'journal available') {
          expect(owner.pendingPhoneScreenIds, containsAll([first.id, second.id]));
        } else {
          expect(journal.select('SELECT words FROM shown_screen_lines ORDER BY rowid').map((r) => r['words']),
              [first.words, second.words]);
        }
        if (!journal.autocommit) journal.execute('ROLLBACK');
        db.execute('DROP TRIGGER fill_original');
        db.execute('PRAGMA max_page_count=2147483646');
        owner.flushShownScreenLines(beforeUserMessage: true);
        owner.flushShownScreenLines(beforeUserMessage: true);
        expect(store.messages().map((r) => r['text']), [first.words, second.words]);
        expect(owner.pendingPhoneScreenIds, isEmpty);
      } finally {
        if (!writer.autocommit) writer.execute('ROLLBACK');
        if (!journal.autocommit) journal.execute('ROLLBACK');
        db.execute('DROP TRIGGER IF EXISTS fill_original');
        db.execute('PRAGMA max_page_count=2147483646');
        owner.flushShownScreenLines();
        f.disposeOwner();
        await store.closed.future.timeout(const Duration(seconds: 5));
        writer.close();
        journal.close();
      }
    });
  }

  for (final locked in [true, false]) {
    test('settled screen cleanup outlives a journal lock but finishes without a file (locked=$locked)', () async {
      final folder = await Directory.systemTemp.createTemp('shown-cleanup-');
      addTearDown(() => folder.delete(recursive: true));
      final path = '${folder.path}/memory.sqlite';
      final fixture = _Fixture(path: path);
      final store = fixture.store, owner = fixture.owner;
      final line = (
        id: 'screen::settled', history: (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int),
        sessionId: store.lightSessionId, characterId: null, hostKey: null,
        words: '码头有蓝灯。', saidAtUtc: _at, offsetMinutes: 0, saw: '灯牌', appLabel: '相册',
      );
      final writer = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
      fixture.database.execute('PRAGMA busy_timeout=0');
      final journalFile = File('$path.screen-usage.sqlite');
      Database? side;
      var attempts = 0, delivered = 0;
      try {
        await owner.saveShownScreenLine(() {
          attempts++;
          store.saveShownScreenOriginal(line);
          delivered++;
        }, phoneId: line.id, original: line);
        expect(delivered, 0);
        side = sqlite3.open(journalFile.path);
        expect(side.select('SELECT source_id FROM shown_screen_lines').single['source_id'], line.id);
        if (locked) {
          side.execute('BEGIN IMMEDIATE');
        } else {
          side.close();
          side = null;
          journalFile.deleteSync();
        }
        writer.execute('ROLLBACK');
        owner.flushShownScreenLines(beforeUserMessage: true);
        expect(delivered, 1);
        final settledAttempts = attempts;
        store.deleteMessage(id: line.id, expectedSourceRev: 1);
        expect(owner.pendingPhoneScreenIds, isEmpty);
        if (locked) {
          final elapsed = Stopwatch()..start();
          owner.flushShownScreenLines(beforeUserMessage: true);
          elapsed.stop();
          expect(elapsed.elapsed, lessThan(const Duration(seconds: 1)),
              reason: 'a cleanup-only retry must return before the ordinary SQLite busy timeout');
          expect(side!.select('SELECT words FROM shown_screen_lines').single['words'], line.words);
          side.execute('ROLLBACK');
        }
        owner.flushShownScreenLines();
        if (locked) {
          expect(side!.select('SELECT * FROM shown_screen_lines'), isEmpty);
        } else {
          expect(journalFile.existsSync(), isFalse);
        }
        expect(store.messages(), isEmpty);
        expect([attempts, delivered], [settledAttempts, 1]);
      } finally {
        side?.close();
        writer.close();
        owner.flushShownScreenLines();
        fixture.disposeOwner();
        await store.closed.future.timeout(const Duration(seconds: 5));
      }
    });
  }

  test('a damaged settled screen receipt releases the owner and keeps its saved words', () async {
    final folder = await Directory.systemTemp.createTemp('shown-cleanup-damaged-');
    addTearDown(() => folder.delete(recursive: true));
    final path = '${folder.path}/memory.sqlite';
    final f = _Fixture(path: path);
    final owner = f.owner, store = f.store;
    final line = (
      id: 'screen::settled', history: (id: store.archiveId, cutoff: store.archive['history_after_seq']! as int),
      sessionId: store.lightSessionId, characterId: null, hostKey: null,
      words: '晚风把船旗吹向东。', saidAtUtc: _at, offsetMinutes: 0, saw: '船旗', appLabel: null,
    );
    final writer = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
    final journal = File('$path.screen-usage.sqlite');
    f.database.execute('PRAGMA busy_timeout=0');
    var delivered = 0;
    try {
      await owner.saveShownScreenLine(() {
        store.saveShownScreenOriginal(line);
        delivered++;
        // The archive commit succeeded. Its redundant journal copy is now unreadable.
        journal.writeAsBytesSync(List.filled(1024, 0x51));
      }, phoneId: line.id, original: line);
      final receipt = sqlite3.open(journal.path);
      try {
        expect(receipt.select('SELECT words FROM shown_screen_lines').single['words'], line.words);
      } finally {
        receipt.close();
      }
      writer.execute('ROLLBACK');
      owner.flushShownScreenLines();
      expect(delivered, 1);
      expect(store.messages().map((row) => row['text']), [line.words]);
      f.disposeOwner();
      await store.closed.future.timeout(const Duration(seconds: 2));
      final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _at);
      try {
        expect(cold.messages().map((row) => row['text']), [line.words]);
      } finally {
        cold.close();
      }
    } finally {
      if (!writer.autocommit) writer.execute('ROLLBACK');
      // Let the old, blocked implementation terminate after the timeout assertion.
      if (journal.existsSync()) journal.deleteSync();
      owner.flushShownScreenLines();
      f.disposeOwner();
      await store.closed.future.timeout(const Duration(seconds: 5));
      writer.close();
    }
  });

  test('cleanup reports an inaccessible receipt when the file still exists', () async {
    final folder = await Directory.systemTemp.createTemp('shown-cleanup-hidden-');
    addTearDown(() => folder.delete(recursive: true));
    final path = '${folder.path}/memory.sqlite';
    final f = _Fixture(path: path);
    final store = f.store;
    final archive = store.archiveId;
    final journal = File('$path.screen-usage.sqlite')..writeAsBytesSync([0x51]);
    final mode = folder.statSync().mode & 0x1ff;
    try {
      expect((await Process.run('chmod', ['000', folder.path])).exitCode, 0);
      if (journal.existsSync()) {
        markTestSkipped('The current account can traverse directories with no search permission');
        return;
      }
      expect(() => journal.openSync(), throwsA(isA<PathAccessException>()));
      expect(() => store.discardShownScreenReceipt(archiveId: archive, sourceId: 'screen::hidden'),
          throwsA(isA<FileSystemException>()));
    } finally {
      expect((await Process.run('chmod', [mode.toRadixString(8), folder.path])).exitCode, 0);
      f.disposeOwner();
      await store.closed.future;
    }
  }, skip: Platform.isWindows ? 'Uses POSIX directory permissions' : false);

  for (final (locked, coldClockShift) in [
    (false, 0), (true, 0), (false, -86400000), (false, 86400000), (true, -86400000), (true, 86400000),
  ]) {
    test('a completed Host usage read survives the original bridge retiring during a phone write lock: $locked, cold clock: $coldClockShift', () async {
      final dir = Directory.systemTemp.createTempSync('late-host-usage-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final original = _Fixture(path: path);
      final delivery = original.delivery();
      final lock = sqlite3.open(path);
      addTearDown(lock.close);
      original.database.execute('PRAGMA busy_timeout=0');
      original.answer = (_) async {
        if (locked) lock.execute('BEGIN IMMEDIATE');
        return _snapshot(delivery);
      };
      await original.open();
      await original.pull();
      expect(original.methods, ['GET']);
      if (locked) lock.execute('COMMIT');
      // No more reads from the original instance are possible after this response.
      original.disposeOwner();
      await original.store.closed.future;
      final next = _Fixture(path: path)..now = _at + coldClockShift;
      next.answer = (_) async => _unknown(delivery);
      await next.open();
      await next.pull();
      final roots = next.store.hostChatDeliveries();
      expect(roots.map((row) => row['id']), [delivery['id']]);
      expect(roots.single['state'], 'settled');
      final row = next.store.requests().single;
      expect(row['observed_at_ms'], _at);
      expect(row['host_dispatch_at_ms'], _at - 1200);
      expect([row['input_uncached'], row['input_cache_read'], row['output_tokens']], [9, 4, 3]);
      expect((row['raw_usage'] as Map)['start_usage'], {'input_tokens': 90, 'vendor_extra': 7});
      expect(next.methods, isEmpty);
    });
  }

  for (final (laterClockShift, sideBusy) in [
    (-86400000, false), (86400000, false), (-86400000, true), (86400000, true),
  ]) {
    test('a second delivery keeps the first observation of their shared physical receipt: $laterClockShift, journal busy: $sideBusy', () async {
      final dir = Directory.systemTemp.createTempSync('usage-shared-observation-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final f = _Fixture(path: path);
      final first = f.delivery('one');
      f.now++;
      final second = f.delivery('two');
      f.now = _at;
      Database? journalLock;
      addTearDown(() => journalLock?.close());
      final lock = sqlite3.open(path);
      addTearDown(lock.close);
      f.database.execute('PRAGMA busy_timeout=0');
      f.answer = (query) async {
        final original = query['requestId'] == 'one';
        if (original) {
          lock.execute('BEGIN IMMEDIATE');
        } else {
          if (sideBusy) {
            // Lock the database that actually contains the first observation in either version.
            final heldFile = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.sqlite') && f.path != path)
                .singleWhere((f) {
                  final db = sqlite3.open(f.path);
                  try {
                    return db.select("SELECT name FROM sqlite_schema WHERE name='observed_host_usage'").isNotEmpty &&
                        db.select('SELECT 1 FROM observed_host_usage').isNotEmpty;
                  } finally {
                    db.close();
                  }
                });
            journalLock = sqlite3.open(heldFile.path)..execute('BEGIN EXCLUSIVE');
          }
          lock.execute('COMMIT');
          f.now = _at + laterClockShift;
        }
        final snapshot = _snapshot(original ? first : second);
        final shared = (snapshot['receipts'] as List).single as Map;
        shared['receiptId'] = 'shared-physical';
        shared['callId'] = 'shared-call';
        shared['requestIds'] = ['one', 'two'];
        return snapshot;
      };
      await f.open();
      await f.pull();
      expect(f.queries.map((row) => row['requestId']), ['one', 'two']);
      journalLock?.execute('COMMIT');
      f.disposeOwner();
      await f.store.closed.future;
      final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _at + laterClockShift);
      addTearDown(cold.close);
      final row = cold.requests().single;
      expect(row['delivery_ids'], unorderedEquals([first['id'], second['id']]));
      expect(row['observed_at_ms'], _at);
    });
  }

  for (final matching in [true, false]) {
    test('a pending Host usage import stores only its original accounting evidence: $matching', () async {
      final dir = Directory.systemTemp.createTempSync('host-usage-fields-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final f = _Fixture(path: path), block = sqlite3.open(path);
      addTearDown(block.close);
      final delivery = f.delivery();
      f.database.execute('PRAGMA busy_timeout=0');
      final data = jsonDecode(jsonEncode(_snapshot(delivery))) as Map<String, Object?>;
      data['prompt'] = 'unrelated-root-field';
      final binding = data['binding'] as Map;
      binding['responseBody'] = 'unrelated-binding-field';
      if (!matching) binding['archiveId'] = 'a-different-archive';
      final receipt = (data['receipts'] as List).single as Map;
      receipt['extra'] = 'unrelated-receipt-field';
      final usage = receipt['usage'] as Map;
      usage['extra'] = 'unrelated-usage-field';
      (usage['start_usage'] as Map)['vendor'] = {'marker': 'original-vendor-start'};
      (usage['final_usage'] as Map)['vendor'] = {'marker': 'original-vendor-final'};
      f.answer = (_) async => data;
      await f.open();
      block.execute('BEGIN IMMEDIATE');
      try {
        await f.pull();
        final bytes = [
          for (final file in dir.listSync().whereType<File>())
            if (file.path != path && (file.path.endsWith('.sqlite') || file.path.endsWith('-wal')))
              utf8.decode(file.readAsBytesSync(), allowMalformed: true),
        ].join();
        expect(bytes.contains('unrelated-'), isFalse);
        expect(bytes.contains('original-vendor-start'), matching);
        expect(bytes.contains('original-vendor-final'), matching);
      } finally {
        block.execute('COMMIT');
      }
      f.disposeOwner();
      await f.store.closed.future;
      final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _at);
      addTearDown(cold.close);
      expect(cold.requests(), hasLength(matching ? 1 : 0));
      if (matching) {
        final saved = cold.requests().single['raw_usage'] as Map;
        expect((saved['final_usage'] as Map)['vendor'], {'marker': 'original-vendor-final'});
        expect((saved['start_usage'] as Map)['vendor'], {'marker': 'original-vendor-start'});
      }
    });
  }

  test('an in-memory archive preserves the first observation after its pages were full', () async {
    final f = _Fixture();
    final first = f.delivery('first');
    f.now++;
    final second = f.delivery('second');
    f.now = _at;
    Map<String, Object?> shared(MemoryRow row) {
      final snap = _snapshot(row);
      final receipt = (snap['receipts'] as List).single as Map;
      receipt['receiptId'] = 'shared';
      receipt['callId'] = 'shared-call';
      receipt['requestIds'] = ['first', 'second'];
      return snap;
    }
    f.database.execute('CREATE TABLE padding(payload BLOB)');
    f.database.execute('''CREATE TEMP TRIGGER exhaust_pages BEFORE INSERT ON memory_host_chat_receipts
      BEGIN INSERT INTO padding VALUES(zeroblob(1048576)); END''');
    final pages = f.database.select('PRAGMA page_count').single.values.single;
    f.database.execute('PRAGMA max_page_count=$pages');
    expect(() => f.store.importHostChatUsage(deliveryId: first['id'] as String, snapshot: shared(first)),
        throwsA(isA<SqliteException>().having((e) => e.resultCode, 'SQLite result', SqlError.SQLITE_FULL)));
    f.answer = (query) async {
      if (query['requestId'] == 'first') return shared(first);
      f.database.execute('DROP TRIGGER exhaust_pages');
      f.database.execute('PRAGMA max_page_count=2147483646');
      f.now = _at + 60000;
      return shared(second);
    };
    await f.open();
    final resume = Completer<void>();
    try {
      await runZoned(f.pull, zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, delay, callback) {
          if (delay != const Duration(seconds: 1)) return parent.createTimer(zone, delay, callback);
          return parent.createTimer(zone, Duration.zero, () => unawaited(resume.future.then((_) => zone.run(callback))));
        },
      ));
      expect(f.queries.map((query) => query['requestId']), ['first', 'second']);
    } finally {
      resume.complete();
    }
    f.disposeOwner();
    await f.store.closed.future.timeout(const Duration(seconds: 3));
    final row = f.store.atClose.single;
    expect(row['delivery_ids'], unorderedEquals([first['id'], second['id']]));
    expect(row['observed_at_ms'], _at);
  });

  test('a later Host observation saves both receipts when the archive has already unlocked', () async {
    final dir = Directory.systemTemp.createTempSync('host-usage-available-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/archive.sqlite';
    final f = _Fixture(path: path);
    final first = f.delivery('first');
    f.now++;
    final second = f.delivery('second');
    final main = sqlite3.open(path), side = sqlite3.open('$path.host-usage.sqlite');
    addTearDown(main.close);
    addTearDown(side.close);
    f.database.execute('PRAGMA busy_timeout=0');
    f.answer = (query) async {
      if (query['requestId'] == 'first') {
        main.execute('BEGIN IMMEDIATE');
        side.execute('BEGIN EXCLUSIVE');
        return _snapshot(first);
      }
      side.execute('COMMIT');
      main.execute('COMMIT');
      return _snapshot(second);
    };
    await f.open();
    void Function()? resume;
    try {
      await runZoned(f.pull, zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, delay, callback) {
          if (delay == const Duration(seconds: 1) && resume == null) {
            final timer = parent.createTimer(zone, const Duration(minutes: 1), callback);
            resume = () {
              if (timer.isActive) {
                timer.cancel();
                zone.run(callback);
              }
            };
            return timer;
          }
          return parent.createTimer(zone, delay, callback);
        },
      ));
      expect(resume, isNotNull);
      final rows = f.store.requests();
      expect(f.queries.map((query) => query['requestId']), ['first', 'second']);
      expect(rows.expand((row) => row['delivery_ids'] as List<Object?>), unorderedEquals([first['id'], second['id']]));
    } finally {
      if (!main.autocommit) main.execute('ROLLBACK');
      if (!side.autocommit) side.execute('ROLLBACK');
      resume?.call();
    }
  });

  for (final shared in [false, true]) {
    test('a snapshot waiting for two files does not delay the next Host GET: shared $shared', () async {
      final dir = Directory.systemTemp.createTempSync('host-usage-independent-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final f = _Fixture(path: path);
      final a = f.delivery('a');
      f.now++;
      final b = f.delivery('b');
      final mainLock = sqlite3.open(path);
      final sideLock = sqlite3.open('$path.host-usage.sqlite');
      addTearDown(mainLock.close);
      addTearDown(sideLock.close);
      f.database.execute('PRAGMA busy_timeout=0');
      final bRead = Completer<void>();
      f.answer = (query) async {
        final second = query['requestId'] == 'b';
        if (second) {
          f.now = _at - 86400000;
          bRead.complete();
        } else {
          mainLock.execute('BEGIN IMMEDIATE');
          sideLock.execute('BEGIN EXCLUSIVE');
        }
        final data = _snapshot(second ? b : a);
        if (shared) {
          final receipt = (data['receipts'] as List).single as Map;
          receipt['receiptId'] = 'shared';
          receipt['callId'] = 'shared';
          receipt['requestIds'] = ['a', 'b'];
        }
        return data;
      };
      await f.open();
      final pull = f.pull();
      try {
        // Both requests must complete this opportunity, even if the bridge retires while SQLite is held.
        await bRead.future.timeout(const Duration(seconds: 3));
        await pull.timeout(const Duration(seconds: 3));
        expect(f.queries.map((q) => q['requestId']), ['a', 'b']);
        await f.server.close(force: true);
        f.disposeOwner();
        expect(f.store.closed.isCompleted, isFalse);
      } finally {
        sideLock.execute('COMMIT');
        mainLock.execute('COMMIT');
      }
      await f.store.closed.future.timeout(const Duration(seconds: 5));
      final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _at);
      addTearDown(cold.close);
      final rows = cold.requests();
      expect(cold.hostChatDeliveries().map((d) => d['state']), everyElement('settled'));
      if (shared) {
        expect(rows.single['delivery_ids'], unorderedEquals([a['id'], b['id']]));
        expect(rows.single['observed_at_ms'], _at + 1);
      } else {
        expect(rows, hasLength(2));
        expect(rows.singleWhere((r) => (r['delivery_ids'] as List).contains(a['id']))['observed_at_ms'], _at + 1);
        expect(rows.singleWhere((r) => (r['delivery_ids'] as List).contains(b['id']))['observed_at_ms'], _at - 86400000);
      }
    });
  }

  for (final sameArchive in [true, false]) {
    test('a replacement usage owner respects the first observation for its archive: $sameArchive', () async {
      final dir = Directory.systemTemp.createTempSync('host-usage-owner-handoff-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      final first = _Fixture(path: path);
      final a = first.delivery('a');
      first.now++;
      final b = first.delivery('b');
      final mainLock = sqlite3.open(path), sideLock = sqlite3.open('$path.host-usage.sqlite');
      addTearDown(mainLock.close);
      addTearDown(sideLock.close);
      first.database.execute('PRAGMA busy_timeout=0');
      Map<String, Object?> shared(MemoryRow row) {
        final response = _snapshot(row);
        final receipt = (response['receipts'] as List).single as Map;
        receipt['receiptId'] = 'shared';
        receipt['callId'] = 'one-call';
        receipt['requestIds'] = ['a', 'b'];
        return response;
      }
      void unlock() {
        if (!sideLock.autocommit) sideLock.execute('COMMIT');
        if (!mainLock.autocommit) mainLock.execute('COMMIT');
      }
      first.answer = (query) async {
        if (query['requestId'] == 'a') {
          mainLock.execute('BEGIN IMMEDIATE');
          sideLock.execute('BEGIN EXCLUSIVE');
          return shared(a);
        }
        first.status = 404;
        return {};
      };
      await first.open();
      try {
        await first.pull();
        first.disposeOwner();
        expect(first.store.closed.isCompleted, isFalse);
        final nextPath = sameArchive ? path : '${dir.path}/other.sqlite';
        // A new owner of this archive can open and write before the old owner's next local retry.
        if (sameArchive) unlock();
        final next = _Fixture(path: nextPath)..now = _at - 86400000;
        final target = sameArchive ? b : next.delivery('b');
        next.answer = (query) async {
          if (query['requestId'] == 'b') {
            next.status = 200;
            return shared(target);
          }
          next.status = 404;
          return {};
        };
        await next.open();
        await next.pull();
        expect(next.queries.map((q) => q['requestId']), contains('b'));
        next.disposeOwner();
        if (!sameArchive) {
          // An unrelated archive must already be able to close while both original files remain locked.
          await next.store.closed.future.timeout(const Duration(seconds: 2));
        }
        unlock();
        await Future.wait([first.store.closed.future, next.store.closed.future]);
        final cold = CompanionMemoryStore(sqlite3.open(nextPath), nowMilliseconds: () => _at);
        addTearDown(cold.close);
        final saved = cold.requests().single;
        expect(saved['delivery_ids'], unorderedEquals(sameArchive ? [a['id'], b['id']] : [target['id']]));
        expect(saved['observed_at_ms'], sameArchive ? _at + 1 : _at - 86400000);
      } finally {
        unlock();
      }
    });
  }

  test('two hosts can return the same usage IDs out of order while the phone archive is locked', () async {
    final dir = Directory.systemTemp.createTempSync('matching-host-receipts-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/archive.sqlite';
    final first = _Fixture(path: path), second = _Fixture(path: path, host: 'ssh:study');
    final a = first.delivery(), b = second.delivery();
    final lock = sqlite3.open(path);
    addTearDown(lock.close);
    for (final fixture in [first, second]) {
      fixture.database.execute('PRAGMA busy_timeout=0');
    }
    final allowFirst = Completer<void>();
    first.answer = (_) async {
      await allowFirst.future;
      return _snapshot(a);
    };
    second.answer = (_) async {
      final data = _snapshot(b);
      final usage = ((data['receipts'] as List).single as Map)['usage'] as Map;
      usage['output_tokens'] = 17;
      (usage['final_usage'] as Map)['output_tokens'] = 17;
      return data;
    };
    await first.open();
    await second.open();
    lock.execute('BEGIN IMMEDIATE');
    try {
      final reading = first.pull();
      await first.started.future;
      await second.pull();
      allowFirst.complete();
      await reading;
      expect([first.methods, second.methods], [['GET'], ['GET']]);
    } finally {
      if (!allowFirst.isCompleted) allowFirst.complete();
      lock.execute('COMMIT');
    }
    first.disposeOwner();
    second.disposeOwner();
    await Future.wait([first.store.closed.future, second.store.closed.future]);
    for (var reopen = 0; reopen < 2; reopen++) {
      final store = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _at);
      try {
        final rows = {for (final row in store.requests()) row['host_key']: row};
        expect(rows.keys, unorderedEquals([first.host, second.host]));
        for (final (host, delivery, output) in [(first.host, a, 3), (second.host, b, 17)]) {
          final row = rows[host]!;
          expect(row['delivery_ids'], [delivery['id']]);
          expect([row['instance_id'], row['receipt_id']], ['original-instance', 'physical-request']);
          expect([row['input_uncached'], row['input_cache_read'], row['output_tokens']], [9, 4, output]);
          expect(((row['raw_usage'] as Map)['final_usage'] as Map)['output_tokens'], output);
        }
      } finally {
        store.close();
      }
    }
  });

  test('pull uses the saved instance and old Session, retaining nullable raw fields exactly once', () async {
    final fixture = _Fixture();
    final saved = fixture.delivery();
    fixture.answer = (_) async => _snapshot(saved);
    await fixture.open();
    await fixture.pull();
    await fixture.pull();
    expect(fixture.methods, ['GET']);
    expect(fixture.queries.single, {
      'instanceId': 'original-instance',
      'sessionId': 'old-session',
      'requestId': 'request',
    });
    final receipt = fixture.store.requests().single;
    expect(receipt['input_uncached'], 9);
    expect(receipt['input_cache_read'], 4);
    expect(receipt['input_cache_write'], isNull);
    expect(receipt['output_tokens'], 3);
    expect(receipt['estimated_cny'], isNull);
    expect((receipt['raw_usage'] as Map)['start_usage'], {'input_tokens': 90, 'vendor_extra': 7});
    expect(((receipt['raw_usage'] as Map)['final_usage'] as Map)['vendor_extra'], 11);
    expect(fixture.store.pendingHostChatDeliveries(_host), isEmpty);
  });

  for (final route in ['no reconnect', 'new connection', 'still blocked', 'superseded connection', 'return to first connection', 'same connection']) {
    test('a queued Host usage refresh survives a failed archive read: $route', () async {
      final dir = Directory.systemTemp.createTempSync('usage-reconnect-after-lock-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final f = _Fixture(path: '${dir.path}/archive.sqlite');
      final next = _Fixture(), latest = _Fixture();
      final row = f.delivery('original');
      for (final host in [f, next, latest]) {
        host.answer = (_) async => _snapshot(row);
        await host.open();
      }
      final owner = f.owner;
      final lock = sqlite3.open(f.store.databasePath);
      f.database.execute('PRAGMA busy_timeout=0');
      f.database.select('PRAGMA journal_mode=DELETE');
      lock.execute('BEGIN EXCLUSIVE');
      var renamed = false;
      try {
        final first = owner.refreshHostChatUsage(f.client, _host);
        final stopped = expectLater(first, throwsA(isA<SqliteException>().having(
          (error) => error.resultCode, 'first read', SqlError.SQLITE_BUSY,
        )));
        lock.execute('COMMIT');
        if (route == 'still blocked') {
          f.database.execute('ALTER TABLE memory_host_chat_deliveries RENAME TO unavailable_deliveries');
          renamed = true;
        }
        final again = route == 'no reconnect'
            ? null
            : owner.refreshHostChatUsage(route == 'same connection' ? f.client : next.client, _host);
        final last = switch (route) {
          'superseded connection' => owner.refreshHostChatUsage(latest.client, _host),
          'return to first connection' => owner.refreshHostChatUsage(f.client, _host),
          _ => null,
        };
        final later = route == 'still blocked'
            ? expectLater(again!, throwsA(isA<SqliteException>().having(
                (error) => error.resultCode, 'second read', SqlError.SQLITE_ERROR,
              )))
            : route == 'same connection'
                ? stopped
                : again;
        if (route == 'same connection') expect(identical(first, again), isTrue);
        await stopped;
        if (later != null) await later;
        if (last != null) await last;
        expect(f.queries.map((q) => q['requestId']),
            route == 'same connection' || route == 'return to first connection' ? ['original'] : isEmpty);
        expect(next.queries.map((q) => q['requestId']), route == 'new connection' ? ['original'] : isEmpty);
        expect(latest.queries.map((q) => q['requestId']), route == 'superseded connection' ? ['original'] : isEmpty);
        if (route != 'no reconnect' && route != 'still blocked') {
          expect(f.store.requests().single['delivery_ids'], [row['id']]);
        }
        if (renamed) {
          f.database.execute('ALTER TABLE unavailable_deliveries RENAME TO memory_host_chat_deliveries');
          renamed = false;
          await owner.refreshHostChatUsage(next.client, _host);
          expect(next.queries, hasLength(1));
          expect(f.store.requests().single['delivery_ids'], [row['id']]);
        }
      } finally {
        if (renamed) f.database.execute('ALTER TABLE unavailable_deliveries RENAME TO memory_host_chat_deliveries');
        if (!lock.autocommit) lock.execute('ROLLBACK');
        lock.close();
      }
    });
  }

  for (final connection in ['same', 'replaced', 'old listener closed', 'replaced after a settled first read', 'return to the first connection']) {
    test('a cold batch uses the connected Host for deliveries it has not queried: $connection', () async {
      final directory = Directory.systemTemp.createTempSync('usage-cold-connection-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/archive.sqlite';
      final before = _Fixture(path: path);
      final pending = <String, MemoryRow>{};
      for (final id in ['first', 'second', 'third']) {
        before.now++;
        pending[id] = before.delivery(id);
      }
      before.disposeOwner();
      await before.store.closed.future;

      final cold = _Fixture(path: path);
      final live = _Fixture();
      final release = Completer<void>();
      var originalFinished = false;
      final laterReadAfterHandoff = <bool>[];
      cold.answer = (query) async {
        final id = query['requestId']!;
        if (id == 'first') {
          await release.future;
        } else {
          laterReadAfterHandoff.add(originalFinished);
        }
        cold.status = connection == 'same' || connection == 'replaced after a settled first read' || connection == 'return to the first connection' ? 200 : 503;
        return _snapshot(pending[id]!);
      };
      live.answer = (query) async => _snapshot(pending[query['requestId']]!);
      await cold.open();
      await live.open();
      final owner = cold.owner;
      final first = owner.refreshHostChatUsage(cold.client, _host);
      final observedFirst = first.then((_) => originalFinished = true);
      await cold.started.future.timeout(const Duration(seconds: 3));
      final next = owner.refreshHostChatUsage(connection == 'same' ? cold.client : live.client, _host);
      final repeated = owner.refreshHostChatUsage(connection == 'same' ? cold.client : live.client, _host);
      expect(identical(next, repeated), isTrue);
      final last = connection == 'return to the first connection' ? owner.refreshHostChatUsage(cold.client, _host) : null;
      final shutdown = connection == 'old listener closed' ? cold.server.close() : null;
      release.complete();
      await observedFirst;
      await next;
      if (last != null) await last;
      if (shutdown != null) await shutdown;
      final useFirst = connection == 'same' || connection == 'return to the first connection';
      final firstSettled = useFirst || connection == 'replaced after a settled first read';
      final expected = [if (firstSettled) 'first', 'second', 'third'];
      final currentIds = cold.store.requests().map((r) => r['receipt_id']).toSet();
      expect(currentIds, {for (final id in expected) 'physical-$id'}, reason: 'the live connection can see these physical receipts now');
      expect(cold.queries.map((q) => q['requestId']), useFirst ? ['first', 'second', 'third'] : ['first']);
      expect(live.queries.map((q) => q['requestId']), useFirst ? isEmpty : ['second', 'third']);
      if (useFirst) {
        final wasReplaced = connection == 'return to the first connection';
        expect(laterReadAfterHandoff, [wasReplaced, wasReplaced]);
      }
      cold.now += const Duration(minutes: 5).inMilliseconds - 1;
      await owner.refreshHostChatUsage(live.client, _host);
      expect(live.queries.map((q) => q['requestId']), useFirst ? isEmpty : ['second', 'third']);
      if (!firstSettled) {
        cold.now++;
        await owner.refreshHostChatUsage(live.client, _host);
        expect(live.queries.map((q) => q['requestId']), ['second', 'third', 'first']);
        expect(cold.store.requests(), hasLength(3));
      }
    });
  }

  test('same-host readers coalesce and a late receipt stays with its original control binding', () async {
    final fixture = _Fixture();
    final saved = fixture.delivery();
    final release = Completer<void>();
    fixture.answer = (_) async {
      await release.future;
      return _snapshot(saved);
    };
    await fixture.open();
    final first = fixture.pull();
    await fixture.started.future;
    final second = fixture.pull();
    expect(identical(first, second), isTrue);
    fixture.store.saveManual(
      const CompanionMemory(id: '11111111-1111-4111-8111-111111111111', text: '新的现况'),
      expectedRowRev: null,
      currentValueChange: true,
      realityKnown: true,
    );
    expect(fixture.store.archive['control_revision'], isNot(saved['control_revision']));
    release.complete();
    await first;
    expect(fixture.methods, ['GET']);
    expect(fixture.store.requests(), hasLength(1));
    expect(fixture.store.cards().single['text'], '新的现况');
    expect(fixture.store.hostChatDeliveries().single['control_revision'], saved['control_revision']);
  });

  test('a refresh during a pending read also settles the newly saved delivery', () async {
    final fixture = _Fixture();
    final saved = {'first': fixture.delivery('first')};
    final release = Completer<void>();
    fixture.answer = (query) async {
      final id = query['requestId']!;
      if (id == 'first') await release.future;
      return _snapshot(saved[id]!);
    };
    await fixture.open();
    final first = fixture.pull();
    await fixture.started.future;
    saved['next'] = fixture.delivery('next');
    final overlapping = fixture.pull();
    release.complete();
    await overlapping;

    expect(identical(first, overlapping), isTrue);
    expect(fixture.queries.map((query) => query['requestId']), ['first', 'next']);
    expect(fixture.methods, ['GET', 'GET']);
    expect(fixture.store.pendingHostChatDeliveries(_host), isEmpty);
    expect(fixture.store.requests(), hasLength(2));
  });

  test('unknown after an active receipt keeps evidence and backs off without adopting the new instance', () async {
    final fixture = _Fixture();
    final saved = fixture.delivery();
    fixture.answer = (_) async => _snapshot(saved, state: 'running', revision: 7);
    await fixture.open();
    await fixture.pull();
    fixture.now += 15000;
    fixture.answer = (_) async => _unknown(saved);
    await fixture.pull();
    final row = fixture.store.hostChatDeliveries().single;
    expect(row['state'], 'unknown');
    expect(row['snapshot_revision'], 7);
    expect(row['instance_id'], 'original-instance');
    expect(row['unknown_instance_id'], 'new-instance');
    expect(fixture.store.requests().single['output_tokens'], 3);
    fixture.now += 5 * 60000 - 1;
    await fixture.pull();
    expect(fixture.queries, hasLength(2));
    fixture.now++;
    await fixture.pull();
    expect(fixture.queries, hasLength(3));
    expect(fixture.queries.last['instanceId'], 'original-instance');
    expect(fixture.methods.every((method) => method == 'GET'), isTrue);
  });

  test('old route and HTTP failure do not release a delivery or manufacture free usage', () async {
    final fixture = _Fixture();
    fixture.delivery();
    fixture.status = 404;
    fixture.answer = (_) async => {
      'error': {'code': 'companion/not-found'},
    };
    await fixture.open();
    await fixture.pull();
    expect(fixture.store.hostChatDeliveries().single['state'], 'pending');
    expect(fixture.store.requests(), isEmpty);
    fixture.now += 299999;
    await fixture.pull();
    expect(fixture.queries, hasLength(1));
    fixture.now++;
    fixture.status = 503;
    fixture.answer = (_) async => {
      'error': {'code': 'companion/usage-unavailable', 'message': 'fixture'},
    };
    await fixture.pull();
    expect(fixture.queries, hasLength(2));
    expect(fixture.store.hostChatDeliveries().single['state'], 'pending');
    expect(fixture.store.requests(), isEmpty);
  });

  test('owner disposal waits for an already issued GET to import before SQLite closes', () async {
    final fixture = _Fixture();
    final saved = fixture.delivery();
    final release = Completer<void>();
    fixture.answer = (_) async {
      await release.future;
      return _snapshot(saved);
    };
    await fixture.open();
    final read = fixture.pull();
    await fixture.started.future;
    fixture.disposeOwner();
    expect(fixture.store.closed.isCompleted, isFalse);
    release.complete();
    await read;
    await fixture.store.closed.future;
    expect(fixture.store.atClose.single['output_tokens'], 3);
  });

  test('settled delivery IDs leave the live heap while the owner stays open', () async {
    final fixture = _Fixture();
    await fixture.open();
    for (var i = 0; i < 16; i++) {
      fixture.delivery('request-$i');
    }
    fixture.answer = (query) async {
      final row = fixture.store.pendingHostChatDeliveries(_host).singleWhere((r) => r['request_id'] == query['requestId']);
      return query['requestId'] == 'request-0' ? _unknown(row) : _snapshot(row);
    };
    await fixture.pull();
    expect(fixture.queries, hasLength(16));
    // Keep only the outstanding ID as a positive control. Read the settled
    // IDs from SQLite after the snapshot, so the test cannot retain them.
    final outstanding = fixture.store.pendingHostChatDeliveries(_host).single['id']! as String;
    final goal = reachabilityBarrier + 2;
    final pressure = <List<int>>[];
    for (var i = 0; reachabilityBarrier < goal && i < 10000; i++) {
      pressure.add(List<int>.generate(30000, (n) => n));
      if (pressure.length > 64) pressure.removeAt(0);
      await Future<void>.delayed(Duration.zero);
    }
    expect(reachabilityBarrier, greaterThanOrEqualTo(goal));
    final directory = Directory.systemTemp.createTempSync('settled-host-usage');
    try {
      final file = File('${directory.path}/heap');
      NativeRuntime.writeHeapSnapshotToFile(file.path);
      final heap = latin1.decode(await file.readAsBytes());
      expect(heap.contains(outstanding), isTrue);
      final settled = fixture.store.hostChatDeliveries().where((row) => row['state'] == 'settled');
      expect(settled, hasLength(15));
      expect(settled.map((row) => row['id']! as String).where(heap.contains), isEmpty);
    } finally {
      directory.deleteSync(recursive: true);
    }
  });

  test('two sessions sharing a request ID keep independent polling deadlines', () async {
    final fixture = _Fixture();
    final first = fixture.delivery('shared');
    final second = fixture.store.rememberHostChatDelivery(
      hostKey: _host,
      instanceId: first['instance_id']! as String,
      sessionId: 'another-session',
      requestId: 'shared',
      archiveId: first['archive_id']! as String,
      controlRevision: first['control_revision']! as int,
      historyAfterSeq: first['history_after_seq']! as int,
      observedAt: fixture.now,
    );
    var revision = 8;
    fixture.answer = (q) async {
      if (q['sessionId'] == second['session_id']) return _unknown(second);
      return _snapshot(first, state: revision == 8 ? 'running' : 'settled', revision: revision);
    };
    await fixture.open();
    await fixture.pull();
    // A delayed settled reply at revision six cannot replace revision eight.
    revision = 6;
    fixture.now += 15000;
    await fixture.pull();
    expect(fixture.store.pendingHostChatDeliveries(_host).map((r) => r['state']), unorderedEquals(['running', 'unknown']));
    fixture.now += 14999;
    await fixture.pull();
    expect(fixture.queries, hasLength(3));
    revision = 9;
    fixture.now++;
    await fixture.pull();
    expect(fixture.queries, hasLength(4));
    expect(fixture.store.pendingHostChatDeliveries(_host).single['id'], second['id']);
    fixture.now = _at + 299999;
    await fixture.pull();
    expect(fixture.queries, hasLength(4));
    fixture.now++;
    await fixture.pull();
    expect(fixture.queries, hasLength(5));
    expect(fixture.queries.last['sessionId'], second['session_id']);
  });

  test('one opportunity visits every pending delivery', () async {
    final fixture = _Fixture();
    final rows = {for (var i = 0; i < 5; i++) 'request-$i': fixture.delivery('request-$i')};
    fixture.answer = (query) async => _snapshot(rows[query['requestId']]!);
    await fixture.open();
    await fixture.pull();
    expect(fixture.queries, hasLength(5));
    expect(fixture.store.requests(), hasLength(5));
    expect(fixture.store.pendingHostChatDeliveries(_host), isEmpty);
  });

  test('reopening the actual SQLite file retains a pending root without a new model request', () async {
    final root = Directory.systemTemp.createTempSync('companion-pending-usage');
    addTearDown(() => root.deleteSync(recursive: true));
    final first = CompanionMemoryStore(sqlite3.open('${root.path}/memory.sqlite'), nowMilliseconds: () => _at);
    final saved = first.rememberHostChatDelivery(
      hostKey: _host,
      instanceId: 'old',
      sessionId: 'old-session',
      requestId: 'unsettled',
      archiveId: first.archive['id']! as String,
      controlRevision: 0,
      historyAfterSeq: 0,
      observedAt: _at,
    );
    first.close();
    final reopened = CompanionMemoryStore(
      sqlite3.open('${root.path}/memory.sqlite'),
      nowMilliseconds: () => _at + 60000,
    );
    addTearDown(reopened.close);
    expect(reopened.pendingHostChatDeliveries(_host).single['id'], saved['id']);
    expect(reopened.pendingHostChatDeliveries(_host).single['instance_id'], 'old');
    expect(reopened.requests(), isEmpty);
  });
}
