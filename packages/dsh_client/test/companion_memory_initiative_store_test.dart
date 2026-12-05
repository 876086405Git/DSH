import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _day = 86400000;

void _reserveInOtherIsolate((String, int, String, SendPort) input) async {
  final (path, now, character, result) = input;
  final receive = ReceivePort();
  final store = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => now);
  try {
    final candidate = store.nextMemoryInitiative(nowMs: now, offsetMinutes: 0, characterId: character)!;
    result.send(receive.sendPort);
    await receive.first;
    result.send(
      store.reserveInitiative(kind: 'signal', nowMs: now, maxPerDay: 12, gapMs: 0, memoryCandidate: candidate),
    );
  } catch (error, stack) {
    result.send({'error': '$error', 'stack': '$stack'});
  } finally {
    receive.close();
    store.close();
  }
}

void main() {
  late Directory directory;
  late Database database;
  late CompanionMemoryStore store;
  late String character;
  var serial = 0;
  var now = DateTime.utc(2026, 12, 1, 10).millisecondsSinceEpoch;
  String nextId() => '00000000-0000-4000-8000-${(++serial).toString().padLeft(12, '0')}';
  void open() {
    database = sqlite3.open('${directory.path}/memory.sqlite');
    store = CompanionMemoryStore(database, nowMilliseconds: () => now, createId: nextId);
  }

  void reopen() {
    store.close();
    open();
  }

  MemoryRow card(String id) => store.cards(includeInactive: true).singleWhere((row) => row['id'] == id);
  MemoryRow story(String tag, {String? asCharacter, int? sourceAt, int sourceOffset = 0}) {
    final source = store.submitMessage(
      id: 'source:$tag',
      sessionId: store.lightSessionId,
      text: '一起看了$tag。',
      saidAtUtc: sourceAt ?? now - _day,
      offsetMinutes: sourceOffset,
      characterId: asCharacter ?? character,
    );
    final turn = store.beginAgentTurn(
      messageId: source['id']! as String,
      expectedSourceRev: 1,
      shownCardRevisions: const {},
    );
    final remembered = store.applyAgentMemoryTool(
      turnId: turn['id']! as String,
      callId: 'remember:$tag',
      toolName: 'remember',
      input: {'collection': 'our_story', 'kind': 'episode', 'text': '一起看了$tag。'},
    );
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.closeAgentTurn(turn['id']! as String);
    return card(remembered.targetId!);
  }

  MemoryRow diary() {
    final source = store.submitMessage(
      id: 'diary-source',
      sessionId: store.lightSessionId,
      text: '今天一起看了海边灯塔。',
      saidAtUtc: now - _day,
      offsetMinutes: 0,
      characterId: character,
    );
    final claim = store.nextAgentMaintenance(
      kind: 'organize',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
    )!;
    final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
    final remembered = store.applyAgentMemoryTool(
      turnId: turn['id']! as String,
      callId: 'diary',
      toolName: 'diary',
      input: {'text': '这一天一起看了海边灯塔。', 'source': source['id']},
    );
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
    return card(remembered.targetId!);
  }

  MemoryRow? choose({String? asCharacter, int offsetMinutes = 0, Set<String> excludedKeys = const {}}) =>
      store.nextMemoryInitiative(
        nowMs: now,
        offsetMinutes: offsetMinutes,
        characterId: asCharacter ?? character,
        excludedKeys: excludedKeys,
      );
  String? reserve(MemoryRow candidate, {int gapMs = 0, int maxPerDay = 12}) => store.reserveInitiative(
    kind: 'signal',
    nowMs: now,
    maxPerDay: maxPerDay,
    gapMs: gapMs,
    memoryCandidate: candidate,
  );

  setUp(() {
    now = DateTime.utc(2026, 12, 1, 10).millisecondsSinceEpoch;
    serial = 0;
    directory = Directory.systemTemp.createTempSync('memory-initiative-');
    open();
    character = store.ensureCompanionCharacter(sourceKey: 'local:initiative')['id']! as String;
    store.initializeInitiative({
      'v': 2,
      'lastGreetingAtMs': null,
      'inviteAtMs': <int>[],
      'signalAtMs': <int>[],
      'declinedUntilMs': 0,
      'night': null,
    });
  });
  tearDown(() {
    store.close();
    directory.deleteSync(recursive: true);
  });

  test('shared memory supplies a next-day topic without manufacturing a user invitation', () {
    final saved = story('海边灯塔');
    final candidate = choose()!;
    expect(candidate['card_id'], saved['id']);
    expect(store.nextAgentFollowup(nowMs: now, characterId: character), isNull);
    expect(store.followups(), isEmpty);
    expect(candidate.containsKey('message_id'), isFalse);
    expect(candidate.containsKey('invitation'), isFalse);
    expect(store.memoryInitiativeCard(candidate, nowMs: now, characterId: character)!['text'], saved['text']);
    expect(store.initiativeRecord()!['signalAtMs'], isEmpty, reason: 'selection is not presentation');
    expect(choose(excludedKeys: {candidate['key']! as String}), isNull);
  });

  for (final outcome in ['shown', 'unknown']) {
    test('a $outcome memory signal remains consumed after the ledger ages and the database reopens', () {
      story('只问一次-$outcome');
      final candidate = choose()!;
      final spend = reserve(candidate)!;
      store.settleInitiative(spend, outcome: outcome);
      expect(choose(), isNull);
      expect(reserve(candidate), isNull);
      // Presentation currentness and the debit are deliberately different.
      expect(store.isMemoryInitiativeCurrent(candidate, nowMs: now, characterId: character), isTrue);
      now += _day;
      reopen();
      expect(database.select('PRAGMA user_version').single['user_version'], 23);
      expect(choose(), isNull, reason: 'a spend outside the rolling budget still consumes this exact topic');
      expect(reserve(candidate), isNull);
      expect(database.select('SELECT state FROM memory_initiative_spends').single['state'], outcome);
    });
  }

  test('a cold reserved memory signal becomes unknown and cannot be shown under a new reservation', () {
    story('保留的展示');
    final candidate = choose()!;
    reserve(candidate);
    reopen();
    expect(database.select('SELECT state FROM memory_initiative_spends').single['state'], 'unknown');
    expect(choose(), isNull);
    expect(reserve(candidate), isNull);
  });

  test('released memory attempts get fresh identities and old receipts cannot settle the retry', () {
    story('还没显示');
    final candidate = choose()!;
    final first = reserve(candidate)!;
    store.settleInitiative(first, outcome: 'released');
    expect(choose()!['key'], candidate['key']);
    final second = reserve(candidate)!;
    expect(second, isNot(first));
    expect(() => store.settleInitiative(first, outcome: 'shown'), throwsA(isA<DshRemoteException>()));
    store.settleInitiative(first, outcome: 'released');
    expect(
      database.select('SELECT state FROM memory_initiative_spends WHERE id=?', [second]).single['state'],
      'reserved',
    );
    store.settleInitiative(second, outcome: 'shown');
    expect(store.initiativeRecord()!['signalAtMs'], [now]);
  });

  test('two simultaneous SQLite connections reserve the same memory topic only once', () async {
    story('同时看到的片段');
    final path = '${directory.path}/memory.sqlite';
    final one = ReceivePort(), two = ReceivePort();
    final first = StreamIterator<Object?>(one), second = StreamIterator<Object?>(two);
    final a = await Isolate.spawn(_reserveInOtherIsolate, (path, now, character, one.sendPort));
    final b = await Isolate.spawn(_reserveInOtherIsolate, (path, now, character, two.sendPort));
    try {
      expect(await first.moveNext().timeout(const Duration(seconds: 10)), isTrue);
      expect(await second.moveNext().timeout(const Duration(seconds: 10)), isTrue);
      expect(first.current, isA<SendPort>());
      expect(second.current, isA<SendPort>());
      (first.current! as SendPort).send('reserve');
      (second.current! as SendPort).send('reserve');
      expect(await first.moveNext().timeout(const Duration(seconds: 10)), isTrue);
      expect(await second.moveNext().timeout(const Duration(seconds: 10)), isTrue);
      final results = [first.current, second.current];
      expect(results.whereType<String>(), hasLength(1));
      expect(results.where((value) => value == null), hasLength(1));
      expect(database.select('SELECT * FROM memory_initiative_spends'), hasLength(1));
    } finally {
      a.kill();
      b.kill();
      await first.cancel();
      await second.cancel();
      one.close();
      two.close();
    }
  });

  test('correction and deletion immediately fence captured wording and its late reservation', () {
    final saved = story('第一集');
    final captured = choose()!;
    store.saveManual(
      CompanionMemory(id: saved['id']! as String, text: '一起看的是第二集。', kind: 'episode', keywords: const []),
      expectedRowRev: saved['row_rev']! as int,
      currentValueChange: true,
      realityKnown: true,
    );
    expect(store.isMemoryInitiativeCurrent(captured, nowMs: now, characterId: character), isFalse);
    expect(store.memoryInitiativeCard(captured, nowMs: now, characterId: character), isNull);
    expect(reserve(captured), isNull);
    expect(store.memoryRetrievalCandidates(characterId: character).single['text'], '一起看的是第二集。');
    now += _day;
    final corrected = choose()!;
    expect(corrected['key'], isNot(captured['key']));
    expect(store.memoryInitiativeCard(corrected, nowMs: now, characterId: character)!['text'], '一起看的是第二集。');
    final current = card(saved['id']! as String);
    store.deleteCard(id: current['id']! as String, expectedRowRev: current['row_rev']! as int);
    expect(store.isMemoryInitiativeCurrent(corrected, nowMs: now, characterId: character), isFalse);
    expect(reserve(corrected), isNull);
    expect(choose(), isNull);
  });

  test('editing an original source removes its old episode from optional memory topics', () {
    story('原始说法');
    final captured = choose()!;
    store.editMessage(id: 'source:原始说法', expectedSourceRev: 1, text: '那不是我们一起看的片段。');
    expect(store.isMemoryInitiativeCurrent(captured, nowMs: now, characterId: character), isFalse);
    expect(reserve(captured), isNull);
    expect(choose(), isNull);
  });

  test('an episode with a corrected parent reference cannot be selected through its old body', () {
    final parent = story('原来的片段');
    final source = store.submitMessage(
      id: 'dependent-source',
      sessionId: store.lightSessionId,
      text: '我们也聊过那个镜头。',
      saidAtUtc: now - _day,
      offsetMinutes: 0,
      characterId: character,
    );
    final turn = store.beginAgentTurn(
      messageId: source['id']! as String,
      expectedSourceRev: 1,
      shownCardRevisions: {parent['id']! as String: parent['row_rev']! as int},
    );
    final dependent = store.applyAgentMemoryTool(
      turnId: turn['id']! as String,
      callId: 'dependent-story',
      toolName: 'remember',
      input: {
        'collection': 'our_story',
        'kind': 'episode',
        'text': '我们聊过那个镜头的灯光。',
        'references': [parent['id']],
      },
    );
    expect(dependent.applied, isTrue, reason: dependent.code);
    store.closeAgentTurn(turn['id']! as String);
    store.saveManual(
      CompanionMemory(id: parent['id']! as String, text: '原来聊的是另一部片子。', kind: 'episode', keywords: const []),
      expectedRowRev: parent['row_rev']! as int,
      currentValueChange: true,
      realityKnown: true,
    );
    // The corrected parent belongs to today; the old dependent remains stored
    // but cannot lend its invalid reference to a new optional topic.
    expect(card(dependent.targetId!)['text'], '我们聊过那个镜头的灯光。');
    expect(choose(), isNull);
  });

  test('memory topics keep private episodes in their role while diaries remain shared', () {
    final saved = story('角色自己的片段');
    final other = store.ensureCompanionCharacter(sourceKey: 'local:other')['id']! as String;
    final own = choose()!;
    expect(own['card_id'], saved['id']);
    expect(choose(asCharacter: other), isNull);
    expect(store.nextMemoryInitiative(nowMs: now, offsetMinutes: 0, characterId: null), isNull);
    expect(store.isMemoryInitiativeCurrent(own, nowMs: now, characterId: other), isFalse);
    final shared = diary();
    final elsewhere = choose(asCharacter: other)!;
    expect(elsewhere['card_id'], shared['id']);
    final sharedOnly = store.nextMemoryInitiative(nowMs: now, offsetMinutes: 0, characterId: null)!;
    expect(sharedOnly['card_id'], shared['id']);
    expect(elsewhere['key'], isNot(sharedOnly['key']));
  });

  test('a shown diary date stays consumed after correction without hiding its current text', () {
    final saved = diary();
    final candidate = choose()!;
    store.settleInitiative(reserve(candidate)!, outcome: 'shown');
    store.saveManual(
      CompanionMemory(id: saved['id']! as String, text: '这一天看的是港口，不是灯塔。', keywords: const []),
      expectedRowRev: saved['row_rev']! as int,
      currentValueChange: true,
      realityKnown: true,
    );
    expect(store.isMemoryInitiativeCurrent(candidate, nowMs: now, characterId: character), isFalse);
    expect(choose(), isNull, reason: 'organization or correction must not ask about the same diary day twice');
    final current = store.memoryFixedLayerCards(characterId: character, fromDay: '2026-11-29', beforeDay: '2026-12-01');
    expect(current.single['text'], '这一天看的是港口，不是灯塔。');
    expect(current.single['local_day'], '2026-11-30');
  });

  for (final mode in ['less', 'never']) {
    test('a $mode topic is not converted into an unsolicited memory signal', () {
      final saved = story('不要主动提起');
      final captured = choose()!;
      store.applyControl(topicIds: [saved['topic_id']! as String], kind: mode);
      expect(choose(), isNull);
      expect(reserve(captured), isNull);
    });
  }

  for (final boundary in [
    (
      offset: 480,
      now: DateTime.utc(2026, 12, 1, 16, 30),
      first: DateTime.utc(2026, 11, 29, 16),
      today: DateTime.utc(2026, 12, 1, 16),
    ),
    (
      offset: -300,
      now: DateTime.utc(2026, 12, 2, 4, 30),
      first: DateTime.utc(2026, 11, 29, 5),
      today: DateTime.utc(2026, 12, 1, 5),
    ),
  ]) {
    test('two completed local dates respect the ${boundary.offset} minute offset across UTC midnight', () {
      now = boundary.now.millisecondsSinceEpoch;
      final firstAt = boundary.first.millisecondsSinceEpoch;
      final todayAt = boundary.today.millisecondsSinceEpoch;
      story('太早', sourceAt: firstAt - 1, sourceOffset: boundary.offset);
      final oldest = story('最早仍有效', sourceAt: firstAt, sourceOffset: boundary.offset);
      final newest = story('昨天最后一刻', sourceAt: todayAt - 1, sourceOffset: boundary.offset);
      story('今天的片段', sourceAt: todayAt, sourceOffset: boundary.offset);
      final first = choose(offsetMinutes: boundary.offset)!;
      expect(first['card_id'], newest['id']);
      final second = choose(offsetMinutes: boundary.offset, excludedKeys: {first['key']! as String})!;
      expect(second['card_id'], oldest['id']);
      expect(
        choose(offsetMinutes: boundary.offset, excludedKeys: {first['key']! as String, second['key']! as String}),
        isNull,
      );
      now = second['expires_at_ms']! as int;
      expect(store.isMemoryInitiativeCurrent(second, nowMs: now, characterId: character), isFalse);
      expect(reserve(second), isNull);
    });
  }

  group('a screen story keeps the local date of its latest evidence', () {
    MemoryRow screenStory(List<(DateTime, int)> captures) {
      final ids = <String>[];
      for (final (time, offset) in captures) {
        final id = 'screen::capture-${ids.length}';
        store.submitMessage(
          id: id, sessionId: store.lightSessionId, role: 'assistant', text: '那条小船靠岸了。',
          saidAtUtc: time.millisecondsSinceEpoch, offsetMinutes: offset, characterId: character,
        );
        ids.add(id);
      }
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, forceTail: true, estimateTokens: (text) => text.length,
      )!;
      final turn = store.beginAgentMaintenance(
        kind: 'extract', claimId: claim['id']! as String, characterId: character,
      );
      final turnId = turn['id']! as String;
      final saved = store.applyAgentMemoryTool(
        turnId: turnId, callId: 'remember', toolName: 'remember',
        input: {'collection': 'our_story', 'kind': 'episode', 'text': '我们看着小船靠岸。', 'sources': ids},
      );
      expect(saved.applied, isTrue, reason: saved.code);
      store.finishAgentMaintenance(turnId: turnId, complete: true);
      return card(saved.targetId!);
    }

    final spring = DateTime.utc(2026, 3, 8, 4, 30); // 23:30 on March 7 at UTC-5.
    final autumn = DateTime.utc(2026, 11, 1, 4, 30); // 00:30 on November 1 at UTC-4.
    for (final (label, captures, readAt, offset, expected) in [
      ('spring next day', [(spring.subtract(const Duration(hours: 2)), -240), (spring, -300)],
          DateTime.utc(2026, 3, 8, 18), -240, true),
      ('spring third day', [(spring, -300)], DateTime.utc(2026, 3, 10, 18), -240, false),
      ('autumn same day', [(autumn, -240)], DateTime.utc(2026, 11, 1, 17), -300, false),
      ('autumn second day', [(autumn.subtract(const Duration(days: 1)), -240)],
          DateTime.utc(2026, 11, 2, 17), -300, true),
      ('same offset', [(spring, -300)], DateTime.utc(2026, 3, 8, 18), -300, true),
      ('agreeing simultaneous sources', [(spring, -300), (spring, -300)],
          DateTime.utc(2026, 3, 8, 18), -240, true),
      ('conflicting simultaneous sources', [(spring, -300), (spring, -240)],
          DateTime.utc(2026, 3, 8, 18), -240, false),
    ]) {
      test(label, () {
        now = readAt.millisecondsSinceEpoch;
        final saved = screenStory(captures);
        reopen();
        final picked = choose(offsetMinutes: offset);
        expect(picked?['card_id'], expected ? saved['id'] : null);
        if (picked != null) {
          expect(store.memoryInitiativeCard(picked, nowMs: now, characterId: character)?['id'], saved['id']);
        }
      });
    }

    test('a reference-only episode inherits the dated proof of the shared screen source', () {
      now = DateTime.utc(2026, 3, 8, 18).millisecondsSinceEpoch;
      final parent = screenStory([(spring, -300)]);
      final source = store.submitMessage(
        id: 'after-screen', sessionId: store.lightSessionId, text: '记住那条小船。', saidAtUtc: now,
        offsetMinutes: -240, characterId: character,
      );
      final turn = store.beginAgentTurn(
        messageId: source['id']! as String, expectedSourceRev: 1,
        shownCardRevisions: {parent['id']! as String: parent['row_rev']! as int},
      );
      final derived = store.applyAgentMemoryTool(
        turnId: turn['id']! as String, callId: 'linked', toolName: 'remember',
        input: {'collection': 'our_story', 'text': '我们说起了小船。', 'sources': <String>[], 'references': [parent['id']]},
      );
      expect(derived.applied, isTrue, reason: derived.code);
      store.closeAgentTurn(turn['id']! as String);
      reopen();
      final first = choose(offsetMinutes: -240)!;
      final second = choose(offsetMinutes: -240, excludedKeys: {first['key']! as String})!;
      expect([first['card_id'], second['card_id']], unorderedEquals([parent['id'], derived.targetId]));
    });

    test('a story date reads only evidence belonging to that story', () {
      now = DateTime.utc(2026, 3, 8, 18).millisecondsSinceEpoch;
      final saved = screenStory([(spring, -300)]);
      // Real planner statistics for many unrelated originals and proof rows.
      database.execute('''
        WITH RECURSIVE numbers(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM numbers WHERE n<4000)
        INSERT INTO memory_messages(id,session_id,first_seq,source_rev,event_seq,role,scope,text,said_at_utc,offset_minutes)
        SELECT 'other:'||n,'old',10000+n,1,10000+n,'user','real','其他话题',10000+n,0 FROM numbers
      ''');
      database.execute('''
        INSERT INTO memory_cards(id,row_rev,kind,text,eligible,manual,topic_id,source_at_ms,created_at_ms,updated_at_ms)
        SELECT id,1,'fact',text,1,0,?,said_at_utc,said_at_utc,said_at_utc FROM memory_messages WHERE session_id='old'
      ''', [saved['topic_id']]);
      database.execute('''
        INSERT INTO memory_card_sources(card_id,support_group,message_id,source_rev,quote)
        SELECT id,'g',id,1,text FROM memory_messages WHERE session_id='old'
      ''');
      database.execute('ANALYZE');
      var unrelated = 0;
      database.createFunction(functionName: 'observe_story_time', argumentCount: const AllowedArgumentCount(2),
        directOnly: false, function: (args) {
          if ((args[0]! as String).startsWith('other:')) unrelated++;
          return args[1];
        });
      final columns = database.select('PRAGMA table_info(memory_messages)').map((row) => row['name'] as String);
      final projection = columns.map((name) => name == 'said_at_utc' ? 'observe_story_time(id,said_at_utc) AS said_at_utc' : name);
      database.execute('CREATE TEMP VIEW memory_messages AS SELECT ${projection.join(',')} FROM main.memory_messages');
      expect(choose(offsetMinutes: -240)?['card_id'], saved['id']);
      expect(unrelated, 0, reason: 'the idle-room read must follow the chosen card and its proof to the source');
    });

    test('an edit instant does not borrow the offset recorded for the original speech', () {
      now = spring.millisecondsSinceEpoch;
      final source = store.submitMessage(
        id: 'edited-source', sessionId: store.lightSessionId, text: '那条小船。', saidAtUtc: now - _day,
        offsetMinutes: -300, characterId: character,
      );
      store.editMessage(id: source['id']! as String, expectedSourceRev: 1, text: '那条纸船。');
      final turn = store.beginAgentTurn(
        messageId: source['id']! as String, expectedSourceRev: 2, shownCardRevisions: const {},
      );
      final saved = store.applyAgentMemoryTool(
        turnId: turn['id']! as String, callId: 'edited', toolName: 'remember',
        input: {'collection': 'our_story', 'text': '我们想起纸船。'},
      );
      expect(saved.applied, isTrue, reason: saved.code);
      store.closeAgentTurn(turn['id']! as String);
      now = DateTime.utc(2026, 3, 8, 18).millisecondsSinceEpoch;
      reopen();
      expect(choose(offsetMinutes: -240), isNull);
      now += _day;
      expect(choose(offsetMinutes: -240)?['card_id'], saved.targetId);
    });
  });

  test('memory signals share invitation spacing and the existing daily presentation budget', () {
    story('共同片段一');
    story('共同片段二');
    final invite = store.reserveInitiative(kind: 'invite', nowMs: now, maxPerDay: 2, gapMs: 21600000)!;
    store.settleInitiative(invite, outcome: 'shown');
    final memory = choose()!;
    expect(reserve(memory, gapMs: 21600000, maxPerDay: 2), isNull);
    now += 21600000;
    store.settleInitiative(reserve(memory, gapMs: 21600000, maxPerDay: 2)!, outcome: 'shown');
    now += 21600000;
    expect(reserve(choose()!, gapMs: 21600000, maxPerDay: 2), isNull);
    expect(store.initiativeRecord()!['inviteAtMs'], hasLength(1));
    expect(store.initiativeRecord()!['signalAtMs'], hasLength(1));
    expect(store.followups(), isEmpty);
  });
}
