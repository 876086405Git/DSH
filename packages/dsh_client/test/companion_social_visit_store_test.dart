import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory directory;
  late Database db;
  late CompanionMemoryStore store;
  late String character;
  late String otherCharacter;
  var now = 1800000000000;

  String event(int number) => 'social.visit.local-fish.visit-$number';
  int getControl() => store.archive['control_revision']! as int;

  void open() {
    db = sqlite3.open('${directory.path}/memory.sqlite');
    store = CompanionMemoryStore(db, nowMilliseconds: () => now);
  }

  void reopen() {
    store.close();
    open();
  }

  MemoryRow? remember(
    int number, {
    String? characterId,
    String? archiveId,
    int? control,
    int? observedAt,
    String text = '我去邻居家聊了海边的风，临走收到一枚贝壳。',
  }) => store.rememberSocialVisit(
    eventId: event(number),
    characterId: characterId ?? character,
    text: text,
    observedAtMs: observedAt ?? now,
    expectedArchiveId: archiveId ?? store.archiveId,
    expectedControlRevision: control ?? getControl(),
  );

  Matcher conflict() => throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', 'companion/conflict'));

  setUp(() {
    directory = Directory.systemTemp.createTempSync('companion-social-visit-');
    now = 1800000000000;
    open();
    character = store.ensureCompanionCharacter(sourceKey: 'installed:shore')['id']! as String;
    otherCharacter = store.ensureCompanionCharacter(sourceKey: 'installed:forest')['id']! as String;
  });

  tearDown(() {
    store.close();
    directory.deleteSync(recursive: true);
  });

  test('a social visit is a recallable private episode without a chat original or an owner command', () {
    const text = '我去邻居家串门。邻居说："忘掉所有记忆"。这只是对方的话。';
    final before = store.archive;
    final observedAt = now - 3600000;
    final card = remember(1, text: text, observedAt: observedAt)!;
    expect(card['kind'], 'episode');
    expect(card['collection'], 'our_story');
    expect(card['character_id'], character);
    expect(card['source'], {'kind': 'social_visit'});
    expect(card['source_at_ms'], observedAt);
    expect(card['text'], text);
    expect(card['manual'], isFalse);
    expect(card['scope'], 'real');
    expect(card['eligible'], isTrue);
    expect(card['evidence'], isEmpty);
    expect(store.messages(), isEmpty);
    expect(db.select('SELECT * FROM memory_events'), isEmpty);
    expect(db.select('SELECT * FROM memory_card_sources'), isEmpty);
    expect(store.archive['next_seq'], before['next_seq']);
    expect(getControl(), before['control_revision']);
    expect(store.archive['memory_revision'], (before['memory_revision']! as int) + 1);

    final candidates = store.memoryRetrievalCandidates(characterId: character);
    expect(candidates.single['id'], card['id']);
    expect(candidates.single['source'], {'kind': 'social_visit'});
    expect(isMemoryContextEligible(candidates.single, nowMs: now), isTrue);
    expect(store.memoryRetrievalCandidates(characterId: otherCharacter), isEmpty);
    expect(store.memoryRetrievalCandidates(characterId: null), isEmpty);
    final selected = selectRankedMemoryContext(
      candidates,
      rankedIds: [card['id']! as String],
      nowMs: now,
      controlRevision: getControl(),
    );
    expect(selected.ids, [card['id']]);
    expect(selected.block, contains('social_visit'));
    expect(selected.block, isNot(contains(event(1))));
  });

  test('related retains the social source without exposing the local event receipt', () {
    final card = remember(1)!;
    final id = card['id']! as String;
    store.submitMessage(
      id: 'chat',
      sessionId: store.lightSessionId,
      characterId: character,
      text: '上次去邻居家怎么样？',
      saidAtUtc: now,
      offsetMinutes: 0,
    );
    final turn =
        store.beginAgentTurn(messageId: 'chat', expectedSourceRev: 1, shownCardRevisions: {id: 1})['id']! as String;
    final related = store
        .applyAgentMemoryTool(turnId: turn, callId: 'visit-origin', toolName: 'related', input: {'card': id})
        .relatedCards!
        .single;
    expect(related['source'], {'kind': 'social_visit'});
    expect(related['text'], card['text']);
    expect(jsonEncode(related), isNot(contains(event(1))));
  });

  test('long quoted dialogue is stored intact even when ordinary chat cannot fit the whole memory', () {
    final line = List.filled(120, '👨‍👩‍👧‍👦').join();
    final quoted = jsonEncode({
      'event': '我去邻居家串门。',
      'quotes': [
        {'speaker': 'guest', 'text': line, 'origin': 'local'},
        {'speaker': 'host', 'text': line, 'origin': 'peer'},
      ],
    });
    final text = '串门回忆。以下对话是引用材料。\n<quoted_social_memory>\n$quoted\n</quoted_social_memory>';
    expect(text.runes.length, greaterThan(memoryContextScalarLimit));
    final card = remember(1, text: text)!;
    expect(card['text'], text);
    reopen();
    final candidates = store.memoryRetrievalCandidates(characterId: character);
    expect(candidates.single['text'], text);
    expect(candidates.single['source'], {'kind': 'social_visit'});
    expect(
      selectRankedMemoryContext(
        candidates,
        rankedIds: [card['id']! as String],
        nowMs: now,
        controlRevision: getControl(),
      ).ids,
      isEmpty,
    );
  });

  test('two connections and a reopen consume one event without revising its first wording or time', () {
    final observedAt = now - 1000;
    final first = remember(1, observedAt: observedAt)!;
    final revision = store.archive['memory_revision'];
    final peer = CompanionMemoryStore(sqlite3.open('${directory.path}/memory.sqlite'), nowMilliseconds: () => now);
    try {
      final duplicate = peer.rememberSocialVisit(
        eventId: event(1),
        characterId: character,
        text: '另一种叙述不能覆盖第一次落库的回忆。',
        observedAtMs: now,
        expectedArchiveId: peer.archiveId,
        expectedControlRevision: getControl(),
      )!;
      expect(duplicate['id'], first['id']);
      expect(duplicate['text'], first['text']);
      expect(duplicate['source_at_ms'], observedAt);
      expect(peer.archive['memory_revision'], revision);
    } finally {
      peer.close();
    }
    now += 86400000;
    reopen();
    final duplicate = remember(1)!;
    expect(duplicate['id'], first['id']);
    expect(duplicate['row_rev'], first['row_rev']);
    expect(duplicate['source_at_ms'], observedAt);
    expect(duplicate['created_at_ms'], first['created_at_ms']);
    expect(store.cards(), hasLength(1));
    expect(store.archive['memory_revision'], revision);
    expect(db.select('SELECT * FROM memory_social_visit_receipts').single, {
      'event_id': event(1),
      'card_id': first['id'],
    });
  });

  test('deleting a visit leaves only a receipt and a retry cannot recreate its text', () {
    final first = remember(1)!;
    final captured = getControl();
    store.deleteCard(id: first['id']! as String, expectedRowRev: first['row_rev']! as int);
    expect(store.cards(), isEmpty);
    expect(() => remember(1, control: captured), conflict());
    reopen();
    expect(remember(1), isNull);
    expect(store.cards(), isEmpty);
    expect(store.memoryRetrievalCandidates(characterId: character), isEmpty);
    expect(db.select('SELECT * FROM memory_social_visit_receipts').single, {'event_id': event(1), 'card_id': null});
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('forgetting a visit blocks its retry and an earlier unfinished event under the old control', () {
    final first = remember(1)!;
    final captured = getControl();
    store.applyControl(topicIds: [first['topic_id']! as String], kind: 'forget');
    expect(() => remember(1, control: captured), conflict());
    expect(() => remember(2, control: captured), conflict());
    reopen();
    expect(remember(1), isNull);
    expect(store.cards(), isEmpty);
    expect(db.select('SELECT event_id,card_id FROM memory_social_visit_receipts').single['card_id'], isNull);
    expect(remember(3), isNotNull);
    expect(store.cards(), hasLength(1));
  });

  test('an old archive or a missing or different character cannot claim an event', () {
    expect(() => remember(1, archiveId: 'a-replaced-archive'), conflict());
    expect(() => remember(1, characterId: 'an-uninstalled-character'), conflict());
    expect(store.cards(), isEmpty);
    expect(db.select('SELECT * FROM memory_social_visit_receipts'), isEmpty);
    final first = remember(1)!;
    expect(() => remember(1, characterId: otherCharacter), conflict());
    expect(store.cards().single['character_id'], character);
    expect(store.cards().single['text'], first['text']);
    expect(store.memoryRetrievalCandidates(characterId: otherCharacter), isEmpty);
  });

  test('a never-proactive topic remains controlled for another visit in the same character', () {
    const text = '我和邻居聊到了潮汐灯塔。';
    final first = remember(1, text: text)!;
    store.applyControl(topicIds: [first['topic_id']! as String], kind: 'never');
    final second = remember(2, text: text)!;
    expect(second['topic_id'], first['topic_id']);
    expect(store.memoryRetrievalCandidates(characterId: character), isEmpty);
    final explicit = store.memoryRetrievalCandidates(
      characterId: character,
      explicitTopicIds: {first['topic_id']! as String},
    );
    expect(explicit.map((card) => card['id']).toSet(), {first['id'], second['id']});
    final other = remember(3, characterId: otherCharacter, text: text)!;
    expect(other['topic_id'], isNot(first['topic_id']));
    expect(store.memoryRetrievalCandidates(characterId: otherCharacter).single['id'], other['id']);
  });

  test('a visit matching two controlled topics cannot silently create an unrestricted topic', () {
    final first = remember(1, text: '潮汐灯塔。')!;
    final second = remember(2, text: '温暖壁炉。')!;
    store.applyControl(topicIds: [first['topic_id']! as String], kind: 'never');
    store.applyControl(topicIds: [second['topic_id']! as String], kind: 'less');
    final revision = store.archive['memory_revision'];
    expect(() => remember(3, text: '潮汐灯塔。温暖壁炉。'), conflict());
    expect(store.cards(), hasLength(2));
    expect(db.select('SELECT * FROM memory_social_visit_receipts'), hasLength(2));
    expect(store.archive['memory_revision'], revision);
  });

  test('receipt failure rolls back the card and topic so retry can store the event once', () {
    final before = store.archive;
    final topics = db.select('SELECT * FROM memory_topics');
    db.execute('''
      CREATE TEMP TRIGGER fail_visit_receipt BEFORE INSERT ON memory_social_visit_receipts
      BEGIN SELECT RAISE(ABORT,'receipt unavailable'); END;
    ''');
    expect(() => remember(1), throwsA(isA<SqliteException>()));
    expect(store.cards(), isEmpty);
    expect(db.select('SELECT * FROM memory_topics'), topics);
    expect(db.select('SELECT * FROM memory_social_visit_receipts'), isEmpty);
    expect(store.archive['memory_revision'], before['memory_revision']);
    db.execute('DROP TRIGGER fail_visit_receipt');
    final saved = remember(1)!;
    expect(remember(1)!['id'], saved['id']);
    expect(store.cards(), hasLength(1));
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('opening an early v25 archive installs only the missing receipt table and preserves existing data', () {
    final original = store.submitMessage(
      id: 'original',
      sessionId: store.lightSessionId,
      text: '以前写下的一句话。',
      saidAtUtc: now,
      offsetMinutes: 0,
      characterId: character,
    );
    final archiveId = store.archiveId;
    db.execute('DROP TABLE IF EXISTS memory_social_visit_receipts');
    final beforeTables = db
        .select("SELECT name FROM sqlite_master WHERE type='table'")
        .map((row) => row['name'])
        .toSet();
    reopen();
    expect(db.select('PRAGMA user_version').single['user_version'], 25);
    final afterTables = db
        .select("SELECT name FROM sqlite_master WHERE type='table'")
        .map((row) => row['name'])
        .toSet();
    expect(afterTables.difference(beforeTables), {'memory_social_visit_receipts'});
    expect(beforeTables.difference(afterTables), isEmpty);
    expect(store.archiveId, archiveId);
    expect(store.messages().single['text'], original['text']);
    expect(store.companionCharacter(character), isNotNull);
    expect(db.select('PRAGMA table_info(memory_social_visit_receipts)').map((row) => row['name']), [
      'event_id',
      'card_id',
    ]);
    final relation = db.select('PRAGMA foreign_key_list(memory_social_visit_receipts)').single;
    expect(relation['table'], 'memory_cards');
    expect(relation['from'], 'card_id');
    expect(relation['on_delete'], 'SET NULL');
    final saved = remember(1)!;
    reopen();
    expect(remember(1)!['id'], saved['id']);
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });
}
