import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_screen_origins.dart';
import 'package:dsh_client/companion.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';

class _Preferences extends InMemorySharedPreferencesStore {
  _Preferences(this.refuse, Map<String, Object> saved) : super.withData(saved);
  bool refuse;

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      refuse ? Future.value(false) : super.setValue(valueType, key, value);
}

class _FirstReadFails extends _Preferences {
  _FirstReadFails(Map<String, Object> saved) : super(false, saved);
  bool fail = true;
  @override
  Future<Map<String, Object>> getAll() async {
    if (fail) {
      fail = false;
      throw StateError('controlled first read');
    }
    return super.getAll();
  }
}

class _PruneStore extends CompanionMemoryStore {
  _PruneStore(super.database) : super(nowMilliseconds: () => 1000);

  void Function()? afterDeletionRead;

  @override
  int get latestMessageDeletion {
    final value = super.latestMessageDeletion;
    afterDeletionRead?.call();
    return value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = 'room:🌊';
  const a = 'ssh:original';
  const b = 'ssh:restored';
  const first = 'screen:$session:00000000-0000-4000-8000-000000000001';
  const second = 'screen:$session:00000000-0000-4000-8000-000000000002';
  const legacy = 'screen:$session:00000000-0000-8000-8000-000000000003';
  const unbound = 'screen::00000000-0000-4000-8000-000000000004';

  for (final (name, hosts, sources, extra, secondHost) in <(String, Object?, Object?, Map<String, Object?>, bool)>[
    ('healthy evidence', [a, b], {first: a, second: b}, {}, true),
    ('one damaged source', [a], {first: a, second: 17}, {}, false),
    ('one damaged Host name', [a, null], {first: a, second: b}, {}, true),
    ('missing Host directory', null, {first: a, second: b}, {}, true),
    ('one listed Host contradicts a proven second Host', [a], {first: a, second: b}, {}, true),
    ('one listed Host contradicts a persisted source conflict', [a], {first: a, second: ''}, {}, false),
    ('unreadable uncertainty flag', [a], {first: a, second: ''}, {'uncertain': 'unknown'}, false),
  ]) {
    test('cold screen routing preserves independently proven originals: $name', () async {
      final original = SharedPreferencesStorePlatform.instance;
      final key = 'flutter.companion_screen_origins_v1:${jsonEncode(['archive', 'role', session])}';
      final backing = _Preferences(false, {key: jsonEncode({'hosts': hosts, 'sources': sources, ...extra})});
      void install(SharedPreferencesStorePlatform platform) {
        SharedPreferencesStorePlatform.instance = platform;
        SharedPreferences.resetStatic();
      }
      install(backing);
      addTearDown(() => install(original));
      final origins = CompanionScreenOrigins();
      await origins.ready;
      final rows = [for (final id in [first, second, legacy]) <String, Object?>{'id': id}];
      List<String> select(CompanionScreenOrigins reader, String host) =>
          reader.select(archive: 'archive', role: 'role', session: session, host: host,
            possibleHosts: {host}, rows: rows).map((row) => row['id']! as String).toList();

      expect(select(origins, a), [first]);
      expect(select(origins, b), [if (secondHost) second]);
      await origins.settled;
      install(_Preferences(false, await backing.getAll()));
      final reopened = CompanionScreenOrigins();
      await reopened.ready;
      expect(select(reopened, a), [first]);
      expect(select(reopened, b), [if (secondHost) second]);
      expect(reopened.recordedHost('archive', 'role', session, first), a);
      await reopened.settled;
    });
  }

  test('a temporary first read failure never rewrites the former Host as a unique legacy room', () async {
    final original = SharedPreferencesStorePlatform.instance;
    void install(SharedPreferencesStorePlatform backend) {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = backend;
    }
    addTearDown(() => install(original));
    final backing = _Preferences(false, {});
    install(backing);
    final old = CompanionScreenOrigins();
    await old.ready;
    old.record(archive: 'archive', role: 'role', session: session, host: a, source: first);
    await old.settled;
    final recovered = _FirstReadFails(await backing.getAll());
    install(recovered);
    final now = CompanionScreenOrigins();
    await now.ready;
    List<String> pick(CompanionScreenOrigins origins, String host) => [
      for (final row in origins.select(archive: 'archive', role: 'role', session: session, host: host,
          possibleHosts: {host}, rows: [{'id': first}, {'id': second}])) row['id'] as String,
    ];
    final whenUnreadable = pick(now, b);
    now.record(archive: 'archive', role: 'role', session: session, host: b, source: second);
    await now.ready;
    await now.settled;
    final during = [pick(now, a), pick(now, b)];
    await now.settled;
    install(_Preferences(false, await recovered.getAll()));
    final cold = CompanionScreenOrigins();
    await cold.ready;
    expect([whenUnreadable, ...during, pick(cold, a), pick(cold, b)],
        [isEmpty, [first], [second], [first], [second]]);
    await cold.settled;
  });

  test('routing retries a deleted screen source after an archive read lock clears', () async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('screen-origins-lock-');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final store = _PruneStore(sqlite3.open(path));
    addTearDown(store.close);
    final writer = sqlite3.open(path);
    addTearDown(writer.close);
    final role = store.ensureCompanionCharacter(sourceKey: 'fixture')['id'] as String;
    final archive = store.archiveId;
    final origins = CompanionScreenOrigins();
    await origins.ready;
    store.submitMessage(id: first, sessionId: store.lightSessionId, role: 'assistant',
        text: '一起看过。', saidAtUtc: 1000, offsetMinutes: 0, characterId: role);
    origins.record(archive: archive, role: role, session: session, host: a, source: first);
    await origins.settled;
    expect(origins.recordedHost(archive, role, session, first), a);
    store.deleteMessage(id: first, expectedSourceRev: 1);
    store.afterDeletionRead = () => writer.execute('BEGIN EXCLUSIVE');
    try {
      expect(() => origins.prune(store),
          throwsA(isA<SqliteException>().having((error) => error.resultCode, 'resultCode', SqlError.SQLITE_BUSY)));
    } finally {
      store.afterDeletionRead = null;
      writer.execute('ROLLBACK');
    }
    origins.prune(store);
    await origins.settled;
    SharedPreferences.resetStatic();
    final reopened = CompanionScreenOrigins();
    await reopened.ready;
    expect(reopened.recordedHost(archive, role, session, first), isNull);
  });

  for (final reuseEmptyRoom in [true, false]) {
    test('a pruned screen source stays removed after reopening (reuse empty room: $reuseEmptyRoom)', () async {
      final original = SharedPreferencesStorePlatform.instance;
      final backing = _Preferences(false, {});
      void install(SharedPreferencesStorePlatform backend) {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = backend;
      }
      install(backing);
      addTearDown(() => install(original));
      final store = CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => 1000);
      addTearDown(store.close);
      final role = store.ensureCompanionCharacter(sourceKey: 'fixture')['id'] as String;
      final archive = store.archive['id'] as String;
      final origins = CompanionScreenOrigins();
      await origins.ready;
      void add(String id, [String? host]) {
        store.submitMessage(id: id, sessionId: store.lightSessionId, role: 'assistant',
            text: '一起看过。', saidAtUtc: 1000, offsetMinutes: 0, characterId: role);
        if (host != null) origins.record(archive: archive, role: role, session: session, host: host, source: id);
      }
      add(first, a);
      if (!reuseEmptyRoom) add(second, b);
      await origins.settled;
      store.deleteMessage(id: first, expectedSourceRev: 1);
      backing.refuse = !reuseEmptyRoom;
      origins.prune(store);
      if (reuseEmptyRoom) {
        add(second, b);
      } else {
        await origins.settled;
        expect((await backing.getAll()).values.join(), contains(first));
        backing.refuse = false;
        origins.prune(store);
      }
      add(legacy);
      await origins.settled;
      final saved = await backing.getAll();
      install(_Preferences(false, saved));
      final cold = CompanionScreenOrigins();
      await cold.ready;
      final selected = cold.select(archive: archive, role: role, session: session, host: b,
          possibleHosts: {b}, rows: store.messages()).map((row) => row['id']).toList();
      await cold.settled;
      expect(selected, [second, if (reuseEmptyRoom) legacy]);
      expect(saved.values.join(), isNot(contains(first)));
    });
  }

  test('a bound session starting with a colon still ends the genuinely unbound segment', () async {
    SharedPreferences.setMockInitialValues({});
    final origins = CompanionScreenOrigins();
    await origins.ready;
    final store = CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => 1000);
    addTearDown(store.close);
    final role = store.ensureCompanionCharacter(sourceKey: 'local:fixture')['id'] as String;
    final archive = store.archive['id'] as String;
    MemoryRow put(String id) => store.submitMessage(id: id, sessionId: store.lightSessionId,
        role: 'assistant', text: '一条测试台词。', saidAtUtc: 1000, offsetMinutes: 0, characterId: role);
    put(unbound);
    const bound = 'screen::restored:00000000-0000-4000-8000-000000000005';
    put(bound);
    const later = 'screen::00000000-0000-4000-8000-000000000006';
    put(later);
    expect(store.unboundScreenMessagesBefore(sessionId: store.lightSessionId, characterId: role,
        beforeSeq: store.archive['next_seq'] as int, saidAtUtc: 1000).map((row) => row['id']), [later]);
    final chosen = origins.select(archive: archive, role: role, session: ':restored', host: b,
        possibleHosts: {a, b}, rows: store.messages());
    expect(chosen.map((row) => row['id']), [unbound, later]);
    await origins.settled;
  });

  for (final room in [(host: a, possible: {a, b}), (host: b, possible: {b})]) {
    test('a cold room keeps the saved host when the preference receipt is missing: ${room.host}', () async {
      SharedPreferences.setMockInitialValues({});
      final directory = Directory.systemTemp.createTempSync('screen-host-receipt');
      final path = '${directory.path}/memory.sqlite';
      CompanionMemoryStore open() => CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => 1000);
      var store = open();
      addTearDown(() {
        store.close();
        directory.deleteSync(recursive: true);
      });
      final role = store.ensureCompanionCharacter(sourceKey: 'fixture')['id'] as String;
      for (final id in [first, legacy, unbound]) {
        store.submitMessage(id: id, sessionId: store.lightSessionId, role: 'assistant',
            text: '一条屏幕旁白。', saidAtUtc: 1000, offsetMinutes: 0, characterId: role,
            sourceHostKey: id == first ? a : null);
      }
      store.close();
      store = open();
      final origins = CompanionScreenOrigins();
      await origins.ready;
      List<String> selected(List<MemoryRow> rows) => [
        for (final row in origins.select(archive: store.archive['id'] as String, role: role, session: session,
            host: room.host, possibleHosts: room.possible, rows: rows, store: store)) row['id'] as String,
      ];
      final expected = room.host == a ? [first] : [legacy];
      expect(selected(store.modelMessages(characterId: role, idPrefix: 'screen:$session:')), expected);
      expect(selected(store.screenMessagesForLog(hostSessionId: session, phoneSessionId: store.lightSessionId,
          characterId: role)), [...expected, unbound]);
      await origins.settled;
    });
  }

  for (final scenario in [(refuse: false, shared: true), (refuse: true, shared: true), (refuse: true, shared: false)]) {
    final (:refuse, :shared) = scenario;
    test('cold source routing after a preference write (refused: $refuse, shared: $shared)', () async {
      final originalPreferences = SharedPreferencesStorePlatform.instance;
      final directory = Directory.systemTemp.createTempSync('screen-owners');
      final path = '${directory.path}/memory.sqlite';
      final preferences = _Preferences(refuse, {});
      void install(SharedPreferencesStorePlatform backend) {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = backend;
      }
      CompanionMemoryStore open() => CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => 1000);
      var store = open();
      addTearDown(() {
        store.close();
        install(originalPreferences);
        directory.deleteSync(recursive: true);
      });
      install(preferences);
      final archive = store.archive['id'] as String;
      final role = store.ensureCompanionCharacter(sourceKey: 'local:fixture')['id'] as String;
      void add(String id) {
        store.submitMessage(id: id, sessionId: store.lightSessionId, role: 'assistant',
            text: '一条测试台词。', saidAtUtc: 1000, offsetMinutes: 0, characterId: role);
      }
      var origins = CompanionScreenOrigins();
      await origins.ready;
      for (final pair in [(first, a), if (shared) (second, b)]) {
        add(pair.$1);
        origins.record(archive: archive, role: role, session: session, host: pair.$2, source: pair.$1);
      }
      add(legacy);
      add(unbound);
      List<String> selected(String host, Set<String> possible) => [
        for (final row in origins.select(archive: archive, role: role, session: session, host: host,
            possibleHosts: possible, rows: store.messages())) row['id'] as String,
      ];
      if (shared) {
        expect(selected(a, {a, b}), [first, unbound]);
        expect(selected(b, {a, b}), [second, unbound]);
      } else {
        expect(selected(a, {a}), [first, legacy, unbound]);
      }
      await origins.settled;

      // Recreate both owners from durable state. The failed plugin's Dart
      // cache can contain uncommitted data and must not serve the cold read.
      final durable = await preferences.getAll();
      install(_Preferences(false, durable));
      store.close();
      store = open();
      origins = CompanionScreenOrigins();
      await origins.ready;
      expect(store.messages(), hasLength(shared ? 4 : 3));
      if (!shared) {
        expect(selected(a, {a}), [first, legacy, unbound],
            reason: 'a write failure does not discard speech from the single original room');
      } else if (refuse) {
        expect(selected(b, {a, b}), [unbound], reason: 'no durable proof for an ambiguous room');
      } else {
        expect(selected(a, {a, b}), [first, unbound]);
        expect(selected(b, {b}), [second, unbound], reason: 'retiring A does not reassign its old source');
        store.deleteMessage(id: first, expectedSourceRev: 1);
        origins.prune(store);
        await origins.settled;
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getKeys().map(prefs.get).join(), isNot(contains(first)));
        expect(selected(b, {a, b}), [second, unbound]);
      }
      await origins.settled;
    });
  }
}
