import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_memory.dart';
import 'package:dsh_app/companion/companion_roster.dart';
import 'package:dsh_app/companion/social/social_visit_memory.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

final class _MemoryRetry extends ProviderObserver {
  _MemoryRetry(this.provider);

  final Object provider;
  final failed = Completer<SqliteException>();
  final invalidated = Completer<void>();

  @override
  void didUpdateProvider(ProviderObserverContext context, Object? previousValue, Object? newValue) {
    if (context.provider != provider || newValue is! AsyncValue<CompanionMemoryOwner>) return;
    final error = newValue.error;
    if (error is SqliteException && !failed.isCompleted) failed.complete(error);
  }

  @override
  void didDisposeProvider(ProviderObserverContext context) {
    if (context.provider == provider && failed.isCompleted && !invalidated.isCompleted) invalidated.complete();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const sourceKey = 'installed:sea';
  final at = DateTime.utc(2026, 12, 9, 12);
  late Directory root;
  late ProviderContainer container;

  String memoryRoot() => Directory('${root.path}/companion').absolute.path;
  SocialVisitMemory port() {
    final memory = container.read(socialVisitMemoryProvider);
    expect(memory, isNotNull, reason: 'The production provider must connect to the real memory owner.');
    return memory!;
  }

  Future<CompanionMemoryOwner> owner() => container.read(companionMemoryOwnerProvider(memoryRoot()).future);
  Future<String> capture() async => (await port().capture(rosterKey: await currentSocialRosterOwner()))!;
  Future<bool> remember(String scope, {String event = 'one', String text = '我和邻居坐在窗边聊海风。'}) =>
      port().remember(scope: scope, eventId: 'social.visit.fish.$event', at: at, text: text);

  setUp(() {
    SharedPreferences.setMockInitialValues({'companion_identity_owner': sourceKey});
    root = Directory.systemTemp.createTempSync('social-visit-memory-');
    container = ProviderContainer(retry: (_, _) => null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      paths,
      (call) async => switch (call.method) {
        'getApplicationSupportDirectory' => root.path,
        _ => throw StateError('Unexpected path method ${call.method}'),
      },
    );
  });

  tearDown(() {
    container.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    root.deleteSync(recursive: true);
  });

  test('the production port writes a role-owned social event into the room memory owner', () async {
    final scope = await capture();
    expect(port().isCurrent(scope), isTrue);
    expect(await remember(scope), isTrue);
    final store = (await owner()).store;
    final card = store.cards().single;
    expect(store.companionCharacter(card['character_id']! as String)!['source_key'], sourceKey);
    expect(card['source'], {'kind': 'social_visit'});
    expect(card['source_at_ms'], at.millisecondsSinceEpoch);
    expect(store.memoryRetrievalCandidates(characterId: card['character_id']! as String).single['id'], card['id']);
    expect(store.messages(), isEmpty);
  });

  test('a reopened port validates the original scope before its first memory read', () async {
    final scope = await capture();
    expect(await remember(scope), isTrue);
    final id = (await owner()).store.cards().single['id'];
    container.dispose();
    container = ProviderContainer(retry: (_, _) => null);
    expect(port().isCurrent(scope), isFalse, reason: 'A cold port has not opened the original archive yet.');
    expect(await remember(scope), isTrue);
    expect(port().isCurrent(scope), isTrue);
    expect((await owner()).store.cards().single['id'], id);
    expect(await remember(scope, event: 'two'), isTrue);
    expect((await owner()).store.cards(), hasLength(2));
  });

  test('forgetting fences the original scope and a deleted receipt cannot recreate the visit', () async {
    final scope = await capture();
    expect(await remember(scope), isTrue);
    final store = (await owner()).store;
    final card = store.cards().single;
    store.deleteCard(id: card['id']! as String, expectedRowRev: card['row_rev']! as int);
    expect(port().isCurrent(scope), isFalse);
    expect(await remember(scope), isFalse);
    expect(await remember(scope, event: 'late'), isFalse);
    expect(store.cards(), isEmpty);
    // Even an explicit new capture cannot resurrect a consumed old event.
    final newScope = await capture();
    expect(await remember(newScope), isTrue);
    expect(store.cards(), isEmpty);
  });

  test('a replacement archive cannot inherit an unfinished visit from the missing archive', () async {
    final scope = await capture();
    final archive = (await owner()).store.archiveId;
    container.dispose();
    File('${memoryRoot()}/memory.sqlite').renameSync('${memoryRoot()}/previous-memory.sqlite');
    container = ProviderContainer(retry: (_, _) => null);
    expect(await remember(scope), isFalse);
    final store = (await owner()).store;
    expect(store.archiveId, isNot(archive));
    expect(store.cards(), isEmpty);
  });

  test('a durable failed handoff and an A to B to A handoff revoke the captured role', () async {
    final scope = await capture();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('companion_identity_handoff_v1', jsonEncode([1, 'installed:forest']));
    expect(await currentSocialRosterOwner(), isNull);
    expect(await remember(scope), isFalse);
    expect(await port().recentContext(scope), isNull);
    await prefs.setString('companion_identity_handoff_v1', jsonEncode([2, sourceKey]));
    expect(await currentSocialRosterOwner(), isNot(jsonEncode([0, sourceKey])));
    expect(await remember(scope), isFalse);
    expect((await owner()).store.cards(), isEmpty);
    expect(await remember(await capture(), event: 'new-role'), isTrue);
  });

  test('owner invalidation reopens the same archive without caching a closed connection', () async {
    final scope = await capture();
    final original = await owner();
    container.invalidate(companionMemoryOwnerProvider(memoryRoot()));
    expect(port().isCurrent(scope), isFalse);
    expect(await remember(scope), isTrue);
    expect(identical(await owner(), original), isFalse);
    expect((await owner()).store.cards(), hasLength(1));
  });

  test('an unavailable write remains retryable instead of being reported as withdrawn', () async {
    final scope = await capture();
    final writer = sqlite3.open('${memoryRoot()}/memory.sqlite');
    writer.execute('BEGIN IMMEDIATE');
    try {
      await expectLater(remember(scope), throwsA(isA<SqliteException>()));
    } finally {
      writer.execute('ROLLBACK');
      writer.close();
    }
    expect(await remember(scope), isTrue);
    expect((await owner()).store.cards(), hasLength(1));
  });

  test('a failed cold open retries the original scope after the archive lock is released', () async {
    final scope = await capture();
    container.dispose();
    container = ProviderContainer(retry: (_, _) => null);
    final writer = sqlite3.open('${memoryRoot()}/memory.sqlite');
    writer.execute('BEGIN IMMEDIATE');
    try {
      await expectLater(remember(scope), throwsA(isA<SqliteException>()));
      expect(port().isCurrent(scope), isFalse);
    } finally {
      writer.execute('ROLLBACK');
      writer.close();
    }
    expect(await remember(scope), isTrue);
    expect((await owner()).store.cards(), hasLength(1));
  });

  test('cold capture resumes default retries without a room listener', () async {
    await capture();
    container.dispose();
    final retry = _MemoryRetry(companionMemoryOwnerProvider(memoryRoot()));
    container = ProviderContainer(observers: [retry]);
    final writer = sqlite3.open('${memoryRoot()}/memory.sqlite');
    writer.execute('BEGIN IMMEDIATE');
    try {
      final pending = capture();
      expect((await retry.failed.future).resultCode, 5);
      // This observer does not read, watch or invalidate the owner. Wait for
      // its real default retry before releasing the independent SQLite writer.
      await retry.invalidated.future;
      writer.execute('ROLLBACK');
      final scope = await pending;
      expect(port().isCurrent(scope), isTrue);
      expect(await remember(scope), isTrue);
      expect((await owner()).store.cards(), hasLength(1));
    } finally {
      if (!writer.autocommit) writer.execute('ROLLBACK');
      writer.close();
    }
  });

  test('optional context uses eligible role candidates, not a never topic or a past visit', () async {
    final store = (await owner()).store;
    for (final (id, text) in [
      ('1743837a-e591-42b1-883c-878173fa63b5', '一起听过屋檐的雨。'),
      ('2743837a-e591-42b1-883c-878173fa63b5', '潮汐灯塔。'),
    ]) {
      store.saveManual(
        CompanionMemory(id: id, text: text),
        expectedRowRev: null,
        currentValueChange: true,
        realityKnown: true,
      );
    }
    var scope = await capture();
    // A past visit opens with fixed headings, not a moment worth bringing along.
    expect(
      await port().remember(
        scope: scope,
        eventId: 'social.visit.fish.later',
        at: DateTime.now().add(const Duration(days: 1)),
        text: '上次去小汐家喝了茶。',
      ),
      isTrue,
    );
    final never = store.cards().singleWhere((card) => card['text'] == '潮汐灯塔。');
    store.applyControl(topicIds: [never['topic_id']! as String], kind: 'never');
    final other = store.ensureCompanionCharacter(sourceKey: 'installed:forest')['id']! as String;
    store.rememberSocialVisit(
      eventId: 'social.visit.other.secret',
      characterId: other,
      text: '另一位伙伴独有的回忆。',
      observedAtMs: at.add(const Duration(hours: 1)).millisecondsSinceEpoch,
      expectedArchiveId: store.archiveId,
      expectedControlRevision: store.archive['control_revision']! as int,
    );
    scope = await capture();
    expect(await port().recentContext(scope), '一起听过屋檐的雨。');
    expect(store.messages(), isEmpty);
  });
}
