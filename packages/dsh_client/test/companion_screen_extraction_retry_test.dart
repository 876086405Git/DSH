import 'dart:io';

import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  const firstFact = '企鹅穿着黄色雨衣。';
  const secondFact = '它坐上了纸船。';
  late Directory directory;
  late CompanionMemoryStore store;
  late String character;
  final now = DateTime.utc(2026, 12, 2, 12).millisecondsSinceEpoch;

  CompanionMemoryStore open() => CompanionMemoryStore(
    sqlite3.open('${directory.path}/history.sqlite'),
    nowMilliseconds: () => now,
  );
  void reopen() {
    store.close();
    store = open();
  }

  String show(String id, String role) {
    store.submitMessage(
      id: id,
      sessionId: store.lightSessionId,
      role: 'assistant',
      text: '$firstFact$secondFact',
      saidAtUtc: now,
      offsetMinutes: 480,
      characterId: role,
    );
    return id;
  }

  String? reserve(String turn) => store.reserveAgentMaintenanceRequest(
    turnId: turn, provider: 'test', model: 'local', inputTokens: 100, outputTokens: 10,
  );
  String start(String role) {
    final claim = store.nextAgentMaintenance(
      kind: 'extract', forceTail: true, offsetMinutes: 480, estimateTokens: (text) => text.length,
    )!;
    final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
    final id = turn['id']! as String;
    final request = reserve(id)!;
    store.markRequestSent(request);
    store.finishRequest(request, terminal: 'complete');
    return id;
  }

  CompanionAgentMemoryResult remember(String turn, String call, String source, String text) =>
      store.applyAgentMemoryTool(
        turnId: turn, callId: call, toolName: 'remember',
        input: {'source': source, 'collection': 'our_story', 'kind': 'episode', 'text': text},
      );

  setUp(() {
    directory = Directory.systemTemp.createTempSync('screen-extraction-');
    store = open();
    character = store.ensureCompanionCharacter(sourceKey: 'local:screen-retry')['id']! as String;
  });
  tearDown(() {
    store.close();
    directory.deleteSync(recursive: true);
  });

  for (final interruption in ['process restart', 'continuation network failure', 'continuation budget exhausted']) {
    test('a $interruption preserves a committed screen fact and can finish a second fact', () {
      final source = show('screen::episode', character);
      final first = start(character);
      final written = remember(first, 'call-before', source, firstFact);
      expect(written.applied, isTrue);
      expect(store.messages().single['extraction_state'], 'pending');

      if (interruption == 'process restart') {
        reopen(); // No end_turn or finishAgentMaintenance was delivered.
      } else {
        if (interruption == 'continuation network failure') {
          final request = reserve(first)!;
          store.markRequestSent(request);
          store.finishRequest(request, terminal: 'cancelled');
        } else {
          store.setRequestBudget(const CompanionMemoryBudget(dailyExtractRequests: 1));
          expect(reserve(first), isNull);
          store.setRequestBudget(const CompanionMemoryBudget());
        }
        store.finishAgentMaintenance(turnId: first, complete: false);
      }

      final retry = start(character);
      expect(retry, isNot(first));
      final before = store.archive;
      final repeated = remember(retry, 'new-call-id', source, firstFact);
      expect(repeated.changedCardIds, isEmpty);
      expect(store.archive['memory_revision'], before['memory_revision']);
      expect(store.archive['control_revision'], before['control_revision']);
      expect(store.cards().single['id'], written.targetId);
      expect(store.messages().single['extraction_state'], 'pending');

      final other = remember(retry, 'other-fact', source, secondFact);
      expect(other.applied, isTrue, reason: other.code);
      expect(other.targetId, isNot(written.targetId));
      store.finishAgentMaintenance(turnId: retry, complete: true);
      reopen();
      expect(store.messages().single['extraction_state'], 'done');
      expect(store.cards().map((row) => row['text']), unorderedEquals([firstFact, secondFact]));
      for (final card in store.cards()) {
        final evidence = (card['evidence']! as List).single as MemoryRow;
        expect(evidence, containsPair('message_id', source));
        expect(evidence, containsPair('source_rev', 1));
        expect(card['character_id'], character);
      }
    });
  }

  for (final shape in ['one to list', 'list to one', 'defaults', 'alternate source order', 'event time fields']) {
    test('retry identifies the same prepared screen creation across $shape', () {
      final source = show('screen::one', character);
      final another = shape == 'alternate source order' ? show('screen::two', character) : null;
      final first = start(character);
      final base = {'collection': 'our_story', 'text': firstFact};
      final before = {
        ...base,
        if (shape == 'event time fields')
          'event_time': {'local_date': null, 'precision': 'unspecified', 'wording': '纸船'},
        if (shape == 'list to one') 'sources': [source]
        else if (another != null) 'sources': [source, another]
        else 'source': source,
      };
      final after = {
        ...base,
        if (shape == 'event time fields')
          'event_time': {'wording': '纸船', 'precision': 'unspecified', 'local_date': null},
        if (shape == 'one to list' || shape == 'event time fields') 'sources': [source]
        else if (another != null) 'sources': [another, source, another]
        else 'source': source,
        if (shape == 'defaults') ...{'kind': 'fact', 'keywords': [firstFact], 'references': <String>[]},
      };
      CompanionAgentMemoryResult apply(String turn, String id, MemoryRow input) =>
          store.applyAgentMemoryTool(turnId: turn, callId: id, toolName: 'remember', input: input);
      final original = apply(first, 'original', before);
      expect(original.applied, isTrue, reason: original.code);
      expect(() => apply(first, 'original', after), throwsA(isA<DshRemoteException>()));
      reopen();
      final retry = start(character);
      final response = apply(retry, 'retry', after);
      expect(response.applied, isTrue, reason: response.code);
      expect(response.changedCardIds, isEmpty);
      expect(store.cards().single['id'], original.targetId);
      // A changed kind or explicit keyword list changes the persisted creation.
      final distinct = apply(retry, 'changed-create', {
        ...after,
        if (shape == 'event time fields')
          'event_time': {'local_date': '2026-12-02', 'precision': 'day', 'wording': '纸船'}
        else ...{'kind': 'preference', 'keywords': ['纸船']},
      });
      expect(distinct.changedCardIds, hasLength(1));
      expect(distinct.targetId, isNot(original.targetId));
      store.finishAgentMaintenance(turnId: retry, complete: true);
    });
  }

  for (final explicitFirst in [false, true]) {
    test('a disconnected screen extraction replays an empty references list (explicit first: $explicitFirst)', () {
      final source = show('screen::raincoat', character);
      final story = {'collection': 'our_story', 'text': firstFact, 'source': source};
      final first = start(character);
      final created = store.applyAgentMemoryTool(turnId: first, callId: 'first', toolName: 'remember',
        input: {...story, if (explicitFirst) 'references': <String>[]});
      expect(created.applied, isTrue, reason: created.code);
      final request = reserve(first)!;
      store.markRequestSent(request);
      store.finishRequest(request, terminal: 'cancelled');
      store.finishAgentMaintenance(turnId: first, complete: false);
      final cardId = created.targetId!;
      store.setPinned(id: cardId, expectedRowRev: store.cards().single['row_rev']! as int, pinned: true);
      reopen();

      final retry = start(character);
      final replayed = store.applyAgentMemoryTool(turnId: retry, callId: 'retried', toolName: 'remember',
        input: {...story, if (!explicitFirst) 'references': <String>[]});
      expect(replayed.applied, isTrue, reason: replayed.code);
      expect(replayed.changedCardIds, isEmpty);
      final pinned = store.cards().single;
      expect([pinned['id'], pinned['pinned']], [cardId, true]);

      store.grantAgentCards(turnId: retry, cardRevisions: {cardId: pinned['row_rev']! as int});
      final independent = store.applyAgentMemoryTool(turnId: retry, callId: 'with-reference', toolName: 'remember',
        input: {...story, 'references': [cardId]});
      expect(independent.changedCardIds, hasLength(1), reason: independent.code);
      expect(independent.targetId, isNot(cardId));
      store.finishAgentMaintenance(turnId: retry, complete: true);
      reopen();
      expect(store.cards(), hasLength(2));
      expect(store.messages().single['extraction_state'], 'done');
    });
  }

  for (final edit in ['pin', 'keywords']) {
    test('a resumed single-source creation preserves an intervening $edit', () {
      final source = show('screen::edited-card', character);
      final singular = {'source': source};
      final plural = {'sources': [source]};
      final before = edit == 'pin' ? singular : plural;
      final after = edit == 'pin' ? plural : singular;
      final fact = {'collection': 'our_story', 'kind': 'episode', 'text': firstFact, 'keywords': ['雨衣']};
      CompanionAgentMemoryResult apply(String turn, String call, MemoryRow input) =>
          store.applyAgentMemoryTool(turnId: turn, callId: call, toolName: 'remember', input: input);

      final created = apply(start(character), 'original', {...fact, ...before});
      expect(created.applied, isTrue, reason: created.code);
      reopen();
      final cardId = created.targetId!;
      final revision = store.cards().single['row_rev'] as int;
      if (edit == 'pin') {
        store.setPinned(id: cardId, expectedRowRev: revision, pinned: true);
      } else {
        store.saveManual(
          CompanionMemory(id: cardId, text: firstFact, kind: 'episode', keywords: ['企鹅']),
          expectedRowRev: revision, currentValueChange: false, realityKnown: true,
        );
      }
      reopen();

      final retry = start(character);
      final replayed = apply(retry, 'retry', {...fact, ...after});
      expect(replayed.applied, isTrue, reason: replayed.code);
      expect(replayed.changedCardIds, isEmpty);
      expect(replayed.targetId, isNull);
      expect(store.cards().single['id'], cardId);
      expect(store.cards().single['pinned'], edit == 'pin');
      expect(store.cards().single['keywords'], [edit == 'pin' ? '雨衣' : '企鹅']);
      // A new creation can coincide with the owner's edited card.
      final distinct = apply(retry, 'new-creation', {...fact, ...after, 'keywords': ['企鹅']});
      expect(distinct.changedCardIds, hasLength(1));
      expect(distinct.targetId, isNot(cardId));
      store.finishAgentMaintenance(turnId: retry, complete: true);
      reopen();
      expect(store.cards(), hasLength(2));
      expect(store.messages().single['extraction_state'], 'done');
    });
  }

  for (final explicitFirst in [false, true]) {
    for (final evidence in ['single', 'alternate spelling', 'screen and reply']) {
      test('pinned screen creation replays default kind (explicit first: $explicitFirst, $evidence)', () {
        final paired = evidence == 'screen and reply';
        final source = show(paired ? 'screen:host:default-kind' : 'screen::default-kind', character);
        final reply = companionUserMessageId('host', 'raincoat');
        if (paired) {
          store.submitMessage(
            id: reply, sessionId: store.lightSessionId, role: 'user', text: '我也喜欢它那件黄色雨衣。',
            saidAtUtc: now + 1, offsetMinutes: 480, characterId: character,
          );
        }
        final base = {'collection': 'our_story', 'text': paired ? '我们都注意到了企鹅的黄色雨衣。' : firstFact};
        final original = {
          ...base,
          if (paired) 'sources': [source, reply] else 'source': source,
          if (explicitFirst) 'kind': 'fact',
        };
        final replay = {
          ...base,
          if (paired) 'sources': [source, reply]
          else if (evidence == 'alternate spelling') 'sources': [source]
          else 'source': source,
          if (!explicitFirst) 'kind': 'fact',
        };
        CompanionAgentMemoryResult apply(String turn, String call, MemoryRow input) =>
            store.applyAgentMemoryTool(turnId: turn, callId: call, toolName: 'remember', input: input);

        final first = start(character);
        final created = apply(first, 'original', original);
        expect(created.applied, isTrue);
        expect(() => apply(first, 'original', replay), throwsA(isA<DshRemoteException>()));
        reopen();
        store.setPinned(id: created.targetId!, expectedRowRev: store.cards().single['row_rev'] as int, pinned: true);
        reopen();

        final retry = start(character);
        final before = store.archive;
        final result = apply(retry, 'resumed', replay);
        expect(result.applied, isTrue);
        expect(result.changedCardIds, isEmpty);
        expect(result.targetId, isNull);
        expect(store.cards().single['id'], created.targetId);
        expect(store.cards().single['pinned'], isTrue);
        expect(store.archive['memory_revision'], before['memory_revision']);
        expect(store.archive['control_revision'], before['control_revision']);
        expect(store.messages().map((row) => row['extraction_state']), ['pending', if (paired) 'pending']);

        final changedKind = apply(retry, 'changed-kind', {...replay, 'kind': 'preference'});
        final changedKeywords = apply(retry, 'changed-keywords', {...replay, 'keywords': ['雨衣']});
        expect(changedKind.changedCardIds, hasLength(1));
        expect(changedKeywords.changedCardIds, hasLength(1));
        expect({created.targetId, changedKind.targetId, changedKeywords.targetId}, hasLength(3));
        store.finishAgentMaintenance(turnId: retry, complete: true);
      });
    }
  }

  for (final action in ['edit', 'delete']) {
    test('retry after an owner $action keeps their decision and accepts independent evidence', () {
      final source = show('screen::episode', character);
      final first = start(character);
      final saved = remember(first, 'original', source, firstFact);
      expect(saved.applied, isTrue);
      reopen();
      final card = store.cards().single;
      const replacement = '它穿着蓝色雨衣。';
      if (action == 'delete') {
        store.deleteCard(id: saved.targetId!, expectedRowRev: card['row_rev']! as int);
      } else {
        store.saveManual(
          CompanionMemory(id: saved.targetId!, text: replacement, kind: 'episode'),
          expectedRowRev: card['row_rev']! as int, currentValueChange: true, realityKnown: true,
        );
      }
      // A manual edit retires its old direct source. Explicit deletion can
      // retain the independent clause of the same pending original.
      final otherSource = action == 'edit' ? show('screen::later', character) : source;
      final retry = start(character);
      final oldFact = store.applyAgentMemoryTool(
        turnId: retry, callId: 'old-fact', toolName: 'remember',
        input: {'sources': [source], 'collection': 'our_story', 'kind': 'episode', 'text': firstFact},
      );
      expect(oldFact.changedCardIds, isEmpty);
      expect(remember(retry, 'independent-fact', otherSource, secondFact).applied, isTrue);
      store.finishAgentMaintenance(turnId: retry, complete: true);
      expect(store.cards().map((row) => row['text']), unorderedEquals([if (action == 'edit') replacement, secondFact]));
      expect(store.messages().singleWhere((row) => row['id'] == otherSource)['extraction_state'], 'done');
    });
  }

  for (final (replay, originalKind, retryKind) in [
    for (final shape in ['reverse', 'repeat']) ...[
      (shape, null, null), (shape, 'fact', null), (shape, null, 'fact'),
    ],
    ('invalid time anchor', null, null), ('different time anchor', null, null),
  ]) {
    test('retry preserves an edited screen story: $replay, kind $originalKind to $retryKind', () {
      final screen = show('screen:host:raincoat', character);
      final reply = companionUserMessageId('host', 'raincoat');
      store.submitMessage(
        id: reply, sessionId: store.lightSessionId, role: 'user',
        text: replay == 'different time anchor' ? '企鹅的雨衣真可爱。' : '我也喜欢那件黄色雨衣。',
        saidAtUtc: now + 1, offsetMinutes: 480, characterId: character,
      );
      final timed = replay.endsWith('time anchor');
      final story = {
        'collection': 'our_story', 'text': '我们都喜欢企鹅的黄色雨衣。', 'keywords': ['雨衣'],
        if (timed) 'event_time': {'local_date': null, 'precision': 'unspecified', 'wording': '企鹅'},
      };
      final original = {
        ...story, 'sources': timed ? [screen, reply] : [reply, screen],
        'kind': ?originalKind,
      };
      CompanionAgentMemoryResult apply(String turn, String call, MemoryRow input) =>
          store.applyAgentMemoryTool(turnId: turn, callId: call, toolName: 'remember', input: input);
      final saved = apply(start(character), 'original', original);
      expect(saved.applied, isTrue, reason: saved.code);
      reopen();
      final card = store.cards().single;
      expect((card['evidence'] as List).map((row) => row['message_id']), [screen, reply]);
      store.saveManual(
        CompanionMemory(id: saved.targetId!, text: card['text'] as String, keywords: ['企鹅'], pinned: true),
        expectedRowRev: card['row_rev'] as int, currentValueChange: false, realityKnown: true,
      );
      reopen();
      final retry = start(character);
      final after = {
        ...story, 'kind': ?retryKind,
        'sources': switch (replay) {
          'reverse' => [screen, reply],
          'repeat' => [reply, screen, reply],
          _ => [reply, screen],
        },
      };
      final result = apply(retry, 'restored', after);
      if (replay == 'invalid time anchor') {
        expect(result.code, 'invalid_event_time');
      } else if (replay == 'different time anchor') {
        expect(result.changedCardIds, hasLength(1)); // Both sources support the wording, at different times.
      } else {
        expect(result.applied, isTrue, reason: result.code);
        expect(result.changedCardIds, isEmpty);
        expect(result.targetId, isNull);
      }
      final retained = store.cards().singleWhere((row) => row['id'] == saved.targetId);
      expect(retained['keywords'], ['企鹅']);
      expect(retained['pinned'], isTrue);
      expect(store.cards(), hasLength(replay == 'different time anchor' ? 2 : 1));
      if (!timed) {
        final distinct = apply(retry, 'different-keywords', {...after, 'keywords': ['企鹅']});
        expect(distinct.changedCardIds, hasLength(1)); // Coinciding with the user's edit is a new creation.
      }
      store.finishAgentMaintenance(turnId: retry, complete: true);
    });
  }

  test('another original, character, or edited source revision can create its own screen fact', () {
    final source = show('screen::one', character);
    final first = start(character);
    final original = remember(first, 'original', source, firstFact);
    expect(original.applied, isTrue);
    reopen();

    store.editMessage(id: source, expectedSourceRev: 1, text: '$firstFact 它打开了伞。');
    final editedTurn = start(character);
    final edited = remember(editedTurn, 'revised', source, firstFact);
    expect(edited.applied, isTrue, reason: edited.code);
    expect(edited.changedCardIds, hasLength(1));
    expect(edited.targetId, isNot(original.targetId));
    store.finishAgentMaintenance(turnId: editedTurn, complete: true);

    for (final role in [character, store.ensureCompanionCharacter(sourceKey: 'local:other')['id']! as String]) {
      final newSource = show('screen::new-$role', role);
      final turn = start(role);
      final fresh = remember(turn, 'again', newSource, firstFact);
      expect(fresh.applied, isTrue, reason: fresh.code);
      expect(fresh.changedCardIds, hasLength(1));
      expect(fresh.targetId, isNot(edited.targetId));
      store.finishAgentMaintenance(turnId: turn, complete: true);
      final proof = store.cards().singleWhere((card) => card['id'] == fresh.targetId);
      expect(proof['character_id'], role);
      expect((proof['evidence']! as List).single, containsPair('message_id', newSource));
    }
  });
}
