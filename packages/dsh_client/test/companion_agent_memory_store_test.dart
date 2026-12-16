import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'support/old_memory_schema.dart';

/// A stored message on the fields a test captured from it: the store may also
/// carry its own extraction bookkeeping on the row.
Map<String, Object?> _captured(CompanionMemoryStore store, Map<String, Object?> like) {
  final row = store.messages().singleWhere((source) => source['id'] == like['id']);
  return {for (final key in like.keys) key: row[key]};
}

void main() {
  late Directory directory;
  late Database database;
  late CompanionMemoryStore store;
  var now = 1800000000000, nextId = 0;
  var descendingIds = false;
  String id() {
    final serial = ++nextId;
    final ordered = descendingIds ? 1000000 - serial : serial;
    return '00000000-0000-4000-8000-${ordered.toString().padLeft(12, '0')}';
  }
  void open() {
    database = sqlite3.open('${directory.path}/memory.sqlite');
    store = CompanionMemoryStore(database, nowMilliseconds: () => now, createId: id);
  }

  void reopen() {
    store.close();
    open();
  }

  MemoryRow say(String messageId, String text) =>
      store.submitMessage(id: messageId, sessionId: 'light:agent', text: text, saidAtUtc: now, offsetMinutes: 0);
  MemoryRow seed(String text, {List<String> keywords = const []}) {
    final cardId = id();
    store.saveManual(
      CompanionMemory(id: cardId, text: text, keywords: keywords),
      expectedRowRev: null,
      currentValueChange: true,
      realityKnown: true,
    );
    return store.cards().singleWhere((card) => card['id'] == cardId);
  }

  String begin(MemoryRow source, [Iterable<MemoryRow> shown = const []]) =>
      store.beginAgentTurn(
            messageId: source['id']! as String,
            expectedSourceRev: source['source_rev']! as int,
            shownCardRevisions: {for (final card in shown) card['id']! as String: card['row_rev']! as int},
          )['id']!
          as String;
  CompanionAgentMemoryResult call(String turn, String callId, String name, MemoryRow input) =>
      store.applyAgentMemoryTool(turnId: turn, callId: callId, toolName: name, input: input);

  String character(String key) => store.ensureCompanionCharacter(sourceKey: key)['id']! as String;
  MemoryRow sayAs(String messageId, String text, String roleId, {String role = 'user'}) => store.submitMessage(
    id: messageId,
    sessionId: 'light:agent',
    text: text,
    role: role,
    saidAtUtc: now,
    offsetMinutes: 0,
    characterId: roleId,
  );
  MemoryRow actualCard(String cardId) => store.cards(includeInactive: true).singleWhere((row) => row['id'] == cardId);
  void grantMaintenance(MemoryRow turn) => store.grantAgentCards(
    turnId: turn['id']! as String,
    cardRevisions: {
      for (final card in turn['cards'] as List<MemoryRow>) card['id']! as String: card['row_rev']! as int,
    },
  );

  void withFullCardWrite(String operation, void Function() write) {
    database.execute('CREATE TABLE IF NOT EXISTS storage_pressure(data BLOB)');
    database.execute('CREATE TEMP TRIGGER full_card BEFORE $operation ON memory_cards '
        'BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END');
    final pages = database.select('PRAGMA page_count').single.values.single as int;
    database.execute('PRAGMA max_page_count=${pages + 8}');
    try {
      expect(write, throwsA(isA<SqliteException>().having((error) => error.resultCode, 'code', SqlError.SQLITE_FULL)));
    } finally {
      database.execute('DROP TRIGGER full_card');
      database.execute('PRAGMA max_page_count=2147483646');
    }
  }

  void observed(String requestId, {int input = 100, int output = 10}) {
    store.markRequestSent(requestId);
    store.recordUsage(requestId, {
      'input_uncached': input,
      'input_cache_read': 0,
      'input_cache_write': 0,
      'output_tokens': output,
      'usage_semantics': 'provider_raw',
    });
    store.finishRequest(requestId, terminal: 'complete');
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('companion-agent-memory-');
    now = 1800000000000;
    nextId = 0;
    descendingIds = false;
    open();
  });
  tearDown(() async {
    store.close();
    await directory.delete(recursive: true);
  });

  for (final completed in [true, false]) {
    test('extraction retries use prior writes for this role\'s pending sources after reopen (completed: $completed)', () {
      final other = character('local:cycling');
      const saved = '练琴要带节拍器。';
      say('music', saved);
      sayAs('cycling', '我们去骑车。', other);

      String claim() => store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, forceTail: true, estimateTokens: (text) => text.length,
      )!['id']! as String;
      final first = store.beginAgentMaintenance(kind: 'extract', claimId: claim());
      final firstId = first['id']! as String;
      expect(call(firstId, 'save-music', 'remember', {'text': saved, 'sources': ['music']}).applied, isTrue);
      if (completed) store.finishAgentMaintenance(turnId: firstId, complete: true);
      reopen();

      say('aquarium', '海洋馆周五开放。');
      final nextClaim = claim();
      if (completed) {
        final cycling = store.beginAgentMaintenance(kind: 'extract', claimId: nextClaim, characterId: other);
        store.finishAgentMaintenance(turnId: cycling['id']! as String, complete: true);
      }
      final next = store.beginAgentMaintenance(kind: 'extract', claimId: nextClaim);
      expect((next['sources'] as List<MemoryRow>).map((row) => row['id']), [if (!completed) 'music', 'aquarium']);
      expect(store.cards().single['text'], saved);
      expect(store.extractionAlreadyChangedMemory(next['id']! as String), !completed);
    });
  }

  group('applied extraction evidence', () {
    String extract() {
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, forceTail: true, estimateTokens: (text) => text.length,
      )!;
      return store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String)['id']! as String;
    }

    for (final (accepted, oldReceipt) in [(true, false), (false, false), (true, true), (false, true)]) {
      test('an extraction invitation retains only its own pending source after reopen '
          '(accepted: $accepted, old receipt: $oldReceipt)', () {
        final fact = say('book', '我们一起装订了那本画册。');
        final first = extract();
        final card = call(first, 'save-book', 'remember', {'source': fact['id'], 'text': fact['text']}).targetId!;
        store.finishAgentMaintenance(turnId: first, complete: true);

        final invitation = say('ask', '下次问我画册装订好了没有。');
        final other = say('weather', '看完视频以后外面下雨了。');
        final old = extract();
        store.grantAgentCards(turnId: old, cardRevisions: {card: actualCard(card)['row_rev'] as int});
        final result = call(old, 'schedule', 'ask_later', {
          'source': invitation['id'], 'card': card, 'whenMs': accepted ? now : now - 1,
        });
        expect(result.applied, accepted);
        if (!accepted) expect(result.code, 'invalid_time');
        if (oldReceipt) {
          // Earlier v23 builds stored the opportunity and call receipt but missed the invitation event.
          database.execute('UPDATE memory_events SET applied_extraction_turn=NULL WHERE message_id=?', [invitation['id']]);
        }

        reopen();
        final retry = extract();
        expect(store.extractionAlreadyChangedMemory(retry), accepted);
        store.finishAgentMaintenance(turnId: retry, complete: true, storageFullWrites: [
          for (final row in [invitation, other])
            (tool: 'remember', input: {'source': row['id'], 'text': row['text']}),
        ]);
        reopen();
        final states = {for (final row in store.messages()) row['id']: row['extraction_state']};
        expect(states, {'book': 'done', 'ask': 'pending', 'weather': 'pending'});
        expect(store.nextFollowup(nowMs: now)?['id'], accepted ? result.targetId : isNull);
      });
    }

    test('retrying an applied person card leaves one creation while another fact is pending', () {
      say('ticket', '小周替我订了车票，我把票放在蓝信封里。');
      final person = {'source': 'ticket', 'text': '小周替我订了车票。', 'aliases': ['小周']};
      final first = extract();
      final created = call(first, 'person', 'person', person);
      expect(created.targetId, isNotNull);
      store.finishAgentMaintenance(turnId: first, complete: false, storageFullWrites: [
        (tool: 'remember', input: {'source': 'ticket', 'text': '我把票放在蓝信封里。'}),
      ]);
      reopen();
      final retry = extract();
      final repeated = call(retry, 'person-again', 'person', person);
      expect(repeated.applied, isTrue);
      expect(store.cards().map((row) => row['id']), [created.targetId]);
      final fact = call(retry, 'fact', 'remember', {'source': 'ticket', 'text': '我把票放在蓝信封里。'});
      expect(fact.targetId, isNotNull);
      store.finishAgentMaintenance(turnId: retry, complete: true);
      expect(store.messages().single['extraction_state'], 'done');
    });

    test('a continuation can replay both card writes when space returns before the turn closes', () {
      say('ticket', '票在蓝信封里。明天还有课。');
      final turn = extract();
      final first = {'source': 'ticket', 'text': '票在蓝信封里。'};
      final second = {'source': 'ticket', 'text': '明天还有课。'};
      expect(call(turn, 'ticket', 'remember', first).targetId, isNotNull);
      database.execute('CREATE TABLE storage_pressure(data BLOB)');
      database.execute("CREATE TEMP TRIGGER full_card BEFORE INSERT ON memory_cards WHEN NEW.text='明天还有课。' "
          'BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END');
      final pages = database.select('PRAGMA page_count').single.values.single as int;
      database.execute('PRAGMA max_page_count=${pages + 8}');
      expect(() => call(turn, 'tomorrow', 'remember', second),
          throwsA(isA<SqliteException>().having((error) => error.resultCode, 'code', SqlError.SQLITE_FULL)));
      database.execute('DROP TRIGGER full_card');
      expect(call(turn, 'again-ticket', 'remember', first).applied, isTrue);
      expect(call(turn, 'again-tomorrow', 'remember', second).targetId, isNotNull);
      store.finishAgentMaintenance(turnId: turn, complete: true, storageFullWrites: [(tool: 'remember', input: second)]);
      expect(store.cards().map((row) => row['text']), unorderedEquals([first['text'], second['text']]));
      expect(store.messages().single['extraction_state'], 'done');
    });

    for (final outcome in ['shown', 'unknown', 'released']) {
      test('a renewed appointment keeps the actual earlier delivery outcome $outcome', () {
        store.initializeInitiative({
          'v': 2, 'lastGreetingAtMs': null, 'inviteAtMs': <int>[], 'signalAtMs': <int>[],
          'declinedUntilMs': 0, 'night': null,
        });
        final card = seed('周末去看画展。')['id'] as String;
        final source = say('ask', '下次问我画展去了没有。');
        final turn = extract();
        store.grantAgentCards(turnId: turn, cardRevisions: {card: actualCard(card)['row_rev'] as int});
        final input = {'source': source['id'], 'card': card, 'whenMs': now};
        final first = call(turn, 'first', 'ask_later', input);
        final spend = store.reserveInitiative(
          kind: 'followup',
          nowMs: now,
          maxPerDay: 2,
          gapMs: 0,
          followupId: first.targetId,
        )!;
        store.settleInitiative(spend, outcome: outcome);
        final revised = call(turn, 'change', 'revise', {
          'changes': [
            {'card': card, 'text': '我们会看不同的画。', 'source': source['id']},
          ],
        });
        expect(revised.applied, isTrue, reason: revised.code);
        final result = call(turn, 'renew', 'ask_later', input);
        expect(result.applied, isTrue, reason: result.code);
        expect(result.targetId == first.targetId, outcome != 'released');
        expect(store.nextFollowup(nowMs: now)?['id'], outcome == 'released' ? result.targetId : isNull);
      });
    }

    for (final change in ['revise', 'reschedule']) {
      test('a never shown extraction invitation can be renewed after $change', () {
        final card = seed('周末去看画展。')['id'] as String;
        final source = say('ask', '下次问我画展去了没有。');
        final turn = extract();
        store.grantAgentCards(turnId: turn, cardRevisions: {card: actualCard(card)['row_rev'] as int});
        final ask = {'source': source['id'], 'card': card, 'whenMs': now};
        final old = call(turn, 'first', 'ask_later', ask);
        expect(old.applied, isTrue);
        final changed = change == 'revise'
            ? call(turn, 'different', 'revise', {
                'changes': [
                  {'card': card, 'text': '周末要看一个新画展。', 'source': 'ask'},
                ],
              })
            : call(turn, 'different', 'ask_later', {...ask, 'whenMs': now + 60000});
        expect(changed.applied, isTrue, reason: changed.code);
        expect(store.followups().singleWhere((row) => row['id'] == old.targetId)['state'], 'closed');
        final renewed = call(turn, 'renewed', 'ask_later', ask);
        expect(renewed.applied, isTrue, reason: renewed.code);
        expect(renewed.targetId, isNot(old.targetId));
        expect(store.nextFollowup(nowMs: now)?['id'], renewed.targetId);
        expect(store.followups().where((row) => row['state'] == 'pending'), hasLength(1));
      });
    }

    for (final changed in [false, true]) {
      test('extraction uses the reference revision held when each call committed (group changed: $changed)', () {
        final parent = seed('昨天看到了一座灯塔。')['id'] as String;
        say('ticket', '我们一起画了灯塔。之后下雨了。');
        final input = {
          'text': '我们画了灯塔。',
          'source': 'ticket',
          'references': [parent],
        };
        final turn = extract();
        void grant(String id) =>
            store.grantAgentCards(turnId: id, cardRevisions: {parent: actualCard(parent)['row_rev'] as int});
        grant(turn);
        final old = call(turn, 'create-child', 'remember', input);
        expect(old.targetId, isNotNull);
        if (changed) {
          final revised = call(turn, 'group', 'revise', {
            'changes': [
              {'card': parent, 'text': '东边是我们画的那座灯塔。', 'source': 'ticket'},
              {
                'card': old.targetId,
                'text': '我们画的是东边的灯塔。',
                'sources': <String>[],
                'references': [parent],
              },
            ],
          });
          expect(revised.applied, isTrue, reason: revised.code);
        }
        const failed = {'source': 'ticket', 'text': '之后下雨了。'};
        database.execute('CREATE TABLE extra_pressure(data BLOB)');
        database.execute(
          "CREATE TEMP TRIGGER full_other BEFORE INSERT ON memory_cards WHEN NEW.text='之后下雨了。' "
          'BEGIN INSERT INTO extra_pressure VALUES(zeroblob(1048576)); END',
        );
        final pages = database.select('PRAGMA page_count').single.values.single as int;
        database.execute('PRAGMA max_page_count=${pages + 8}');
        expect(
          () => call(turn, 'rain', 'remember', failed),
          throwsA(isA<SqliteException>().having((error) => error.resultCode, 'code', SqlError.SQLITE_FULL)),
        );
        store.finishAgentMaintenance(
          turnId: turn,
          complete: true,
          storageFullWrites: [(tool: 'remember', input: failed)],
        );
        reopen();
        final attempt = extract();
        grant(attempt);
        final replay = call(attempt, 'again', 'remember', input);
        expect(replay.applied, isTrue, reason: replay.code);
        expect(replay.changedCardIds.isNotEmpty, changed);
        expect(store.cards().where((row) => row['text'] == input['text']), hasLength(1));
      });
    }

    for (final groupEditsParent in [true, false]) {
      for (final (laterEdit, retry) in [(false, false), (false, true), (true, false)]) {
        test('a full replay checks the parent revision produced by its own group '
            '(group edits parent: $groupEditsParent, later edit: $laterEdit, retry: $retry)', () {
          final parent = seed('周末去画展。')['id'] as String;
          final child = seed('有一幅蓝色的画。')['id'] as String;
          say('exhibit', '我们看了周末画展里的蓝色作品。');
          final turn = extract();
          store.grantAgentCards(turnId: turn, cardRevisions: {parent: 1, child: 1});
          final input = {
            'changes': [
              if (groupEditsParent) {'card': parent, 'source': 'exhibit', 'text': '我们去了周末的画展。'},
              {'card': child, 'source': 'exhibit', 'references': [parent], 'text': '最喜欢画展里的蓝色作品。'},
            ],
          };
          final original = call(turn, 'group', 'revise', input);
          expect(original.applied, isTrue, reason: original.code);
          if (laterEdit) {
            final revised = call(turn, 'later', 'cancel', {'card': parent});
            expect(revised.applied, isTrue, reason: revised.code);
          }
          final revision = actualCard(parent)['row_rev'];
          withFullCardWrite('UPDATE', () => call(turn, 'full', 'revise', input));
          if (retry) {
            final replayed = call(turn, 'repeat', 'revise', input);
            expect(replayed.applied, isTrue, reason: replayed.code);
            expect(replayed.changedCardIds, isEmpty);
          }
          final complete = store.finishAgentMaintenance(
            turnId: turn, complete: true, storageFullWrites: [(tool: 'revise', input: input)],
          );
          reopen();
          expect(complete, !laterEdit);
          expect(store.messages().single['extraction_state'], laterEdit ? 'pending' : 'done');
          expect(actualCard(parent)['row_rev'], revision);
        });
      }
    }

    for (final tool in ['cancel', 'quiet']) {
      for (final scenario in ['replaced', 'recovered', 'unrelated']) {
        test('settlement checks the effect of a full $tool call ($scenario)', () {
          final card = seed('周五去博物馆。')['id'] as String;
          final other = seed('明天一起看展。')['id'] as String;
          say('plan', '先取消这次预约，之后还可以再约。');
          final turn = extract();
          store.grantAgentCards(turnId: turn, cardRevisions: {card: 1, other: 1});
          final input = {'card': card, if (tool == 'quiet') 'mode': 'less'};
          expect(call(turn, 'original', tool, input).applied, isTrue);
          expect(call(turn, 'replace', tool == 'quiet' ? 'quiet' : 'postpone', {
            'card': scenario == 'unrelated' ? other : card,
            if (tool == 'quiet') 'mode': 'normal',
          }).applied, isTrue);
          withFullCardWrite('UPDATE', () => call(turn, 'full', tool, input));
          if (scenario == 'recovered') expect(call(turn, 'retry', tool, input).applied, isTrue);
          final settled = store.finishAgentMaintenance(
            turnId: turn, complete: true, storageFullWrites: [(tool: tool, input: input)],
          );
          reopen();
          final applied = scenario != 'replaced';
          expect(actualCard(card)[tool == 'quiet' ? 'topic_mode' : 'plan_state'],
              tool == 'quiet' ? (applied ? 'less' : 'normal') : (applied ? 'cancelled' : 'postponed'));
          expect(store.messages().single['extraction_state'], applied ? 'done' : 'pending');
          expect(settled, applied);
        });
      }
    }

    for (final tool in ['revise', 'remember']) {
      for (final overlap in [true, false]) {
        test('a repeated $tool respects later card edits (overlap: $overlap)', () {
          final card = seed('车票还在桌上。')['id'] as String;
          final other = seed('车票在家里。')['id'] as String;
          say('ticket', '车票装在蓝色信封里，后来我又拿出来了。');
          final turn = extract();
          store.grantAgentCards(turnId: turn, cardRevisions: {card: 1, other: 1});
          final first = {'card': card, 'source': 'ticket', 'text': '车票在蓝信封里。'};
          expect(call(turn, 'blue', tool, first).applied, isTrue);
          expect(call(turn, 'outside', tool, {
            ...first, 'card': overlap ? card : other, 'text': '车票放在信封外面。',
          }).applied, isTrue);
          withFullCardWrite('UPDATE', () => call(turn, 'full', tool, first));
          if (overlap) {
            expect(store.messages().single['extraction_state'], isNot('done'));
            expect(actualCard(card)['text'], '车票放在信封外面。');
          }
          final before = actualCard(card)['row_rev'] as int;
          final retried = call(turn, 'retry', tool, first);
          expect(retried.applied, isTrue, reason: retried.code);
          expect(actualCard(card)['text'], first['text']);
          expect(actualCard(card)['row_rev'], overlap ? before + 1 : before);
          store.finishAgentMaintenance(turnId: turn, complete: true, storageFullWrites: [(tool: tool, input: first)]);
          expect(store.messages().single['extraction_state'], 'done');
        });
      }
    }

    for (final empty in [false, true]) {
      for (final failAfterEdit in [false, true]) {
        test('settlement uses the reference granted at the failed write (after group: $failAfterEdit, empty: $empty)', () {
          final parent = seed('我们昨天去了画展。')['id'] as String;
          say('exhibit', '我最喜欢的是蓝色的画。');
          final turn = extract();
          store.grantAgentCards(turnId: turn, cardRevisions: {parent: 1});
          final input = {if (empty) 'sources': <String>[], 'references': [parent], 'text': '我们喜欢蓝色的画。'};
          void fail() => withFullCardWrite('INSERT', () => call(turn, 'full', 'remember', input));
          fail();
          final child = call(turn, 'saved', 'remember', input).targetId!;
          final group = call(turn, 'group', 'revise', {
            'changes': [
              {'card': parent, 'source': 'exhibit', 'text': '我们看了画展里的蓝色作品。'},
              {'card': child, 'references': [parent], 'text': '这幅作品是蓝色的。'},
            ],
          });
          expect(group.applied, isTrue, reason: group.code);
          if (failAfterEdit) fail();
          store.finishAgentMaintenance(turnId: turn, complete: true, storageFullWrites: [
            (tool: 'remember', input: input),
            if (failAfterEdit) (tool: 'remember', input: input),
          ]);
          reopen();
          expect(store.messages().single['extraction_state'], failAfterEdit ? 'pending' : 'done');
          expect(actualCard(child)['text'], '这幅作品是蓝色的。');
        });
      }
    }

    for (final tool in ['revise', 'quiet']) {
      for (final (edit, full) in [
        ('none', false), ('none', true), ('same', false), ('same', true), ('unrelated', true),
      ]) {
        for (final granted in [false, true]) {
          test('a cold $tool replay respects user changes ($edit, full: $full, granted: $granted)', () {
            final card = seed('车票在桌上。')['id'] as String;
            final other = seed('周末去美术馆。')['id'] as String;
            say('ticket', '车票装在蓝信封里。');
            final input = tool == 'quiet'
                ? {'card': card, 'mode': 'less'}
                : {'card': card, 'source': 'ticket', 'text': '车票在蓝信封里。', 'keywords': ['信封']};
            void grant(String turn) =>
                store.grantAgentCards(turnId: turn, cardRevisions: {card: actualCard(card)['row_rev'] as int});
            final initial = extract();
            grant(initial);
            final first = call(initial, 'initial', tool, input);
            expect(first.applied, isTrue, reason: first.code);
            store.finishAgentMaintenance(turnId: initial, complete: false);
            if (edit != 'none') {
              final target = actualCard(edit == 'same' ? card : other);
              if (tool == 'quiet') {
                store.applyControl(topicIds: [target['topic_id'] as String], kind: edit == 'same' ? 'normal' : 'less');
              } else {
                store.saveManual(
                  CompanionMemory(id: target['id'] as String, text: target['text'] as String, keywords: ['手动标签']),
                  expectedRowRev: target['row_rev'] as int, currentValueChange: false, realityKnown: true,
                );
              }
            }
            reopen();
            final claim = store.nextAgentMaintenance(
              kind: 'extract', offsetMinutes: 0, forceTail: true, estimateTokens: (_) => 1,
              estimateContextTokens: (context) => (context['cards'] as List).isEmpty ? 1 : memoryBatchInputTokens + 1,
            )!;
            final stage = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id'] as String);
            expect(stage['cards'], isEmpty);
            final turn = stage['id'] as String;
            if (granted) grant(turn);
            final before = actualCard(card);
            if (full) {
              database.execute('CREATE TABLE storage_pressure(data BLOB)');
              database.execute("CREATE TEMP TRIGGER full_receipt BEFORE INSERT ON memory_agent_calls WHEN NEW.call_id='full' "
                  'BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END');
              final pages = database.select('PRAGMA page_count').single.values.single as int;
              database.execute('PRAGMA max_page_count=${pages + 8}');
              expect(() => call(turn, 'full', tool, input),
                  throwsA(isA<SqliteException>().having((error) => error.resultCode, 'code', SqlError.SQLITE_FULL)));
              database.execute('DROP TRIGGER full_receipt');
              database.execute('PRAGMA max_page_count=2147483646');
            }
            final replay = call(turn, 'retry', tool, input);
            expect(replay.applied, granted && edit != 'same', reason: replay.code);
            if (!granted) expect(replay.code, 'card_not_in_turn');
            expect(replay.changedCardIds, isEmpty);
            expect(actualCard(card), before);
            final complete = store.finishAgentMaintenance(
              turnId: turn, complete: true, storageFullWrites: [if (full) (tool: tool, input: input)],
            );
            reopen();
            expect(complete, edit != 'same');
            expect(store.messages().single['extraction_state'], edit == 'same' ? 'pending' : 'done');
            expect(actualCard(card)['row_rev'], before['row_rev']);
            if (edit == 'same') {
              expect(actualCard(card)[tool == 'quiet' ? 'topic_mode' : 'keywords'],
                  tool == 'quiet' ? 'normal' : ['手动标签']);
            }
          });
        }
      }
    }

    test('the full write digest lookup can seek the applied call without scanning call history', () {
      final plan = database.select(
        "EXPLAIN QUERY PLAN SELECT c.turn_id FROM memory_agent_calls c "
        "WHERE c.state='applied' AND c.tool_name=? AND c.input_sha256=?",
        ['person', 'unseen'],
      );
      expect(
        plan.map((row) => row['detail']),
        contains(predicate<String>((line) => line.startsWith('SEARCH c ') && line.contains('input_sha256=?'))),
      );
    });

    for (final source in ['omitted', 'empty', 'ticket']) {
      for (final changed in [false, true]) {
        for (final retryFull in [false, true]) {
          test('a referenced extraction compares the original revision '
              '(source: $source, edited: $changed, retry full: $retryFull)', () {
            final anchor = seed('周末画画。')['id'] as String;
            say('ticket', '我把画笔放在蓝色袋子里。');
            final input = {
              'text': '我把画笔放在蓝色袋子里。',
              if (source == 'ticket') 'source': 'ticket',
              if (source == 'empty') 'sources': <String>[],
              'references': [anchor],
            };
            void grant(String turn) =>
                store.grantAgentCards(turnId: turn, cardRevisions: {anchor: actualCard(anchor)['row_rev'] as int});
            final first = extract();
            grant(first);
            final original = call(first, 'first', 'remember', input);
            expect(original.targetId, isNotNull);
            store.finishAgentMaintenance(turnId: first, complete: false);
            if (changed) {
              store.setPinned(id: anchor, expectedRowRev: actualCard(anchor)['row_rev'] as int, pinned: true);
            }
            reopen();
            final second = extract();
            grant(second);
            if (retryFull) {
              store.finishAgentMaintenance(turnId: second, complete: true, storageFullWrites: [(tool: 'remember', input: input)]);
              expect(store.messages().singleWhere((row) => row['id'] == 'ticket')['extraction_state'], changed ? 'pending' : 'done');
            } else {
              final replay = call(second, 'new-call', 'remember', input);
              expect(replay.applied, isTrue, reason: replay.code);
              expect(replay.changedCardIds.isEmpty, !changed);
              expect(database.select('SELECT id FROM memory_cards WHERE text=?', [input['text']]), hasLength(changed ? 2 : 1));
            }
          });
        }
      }
    }

    for (final sameWrite in [true, false]) {
      test('a full retry of a card compares its original tool input (same: $sameWrite)', () {
        const fact = '车票装在蓝信封里。', other = '先把车票放在桌上。';
        say('ticket', '$other$fact');
        final first = extract();
        final input = {'source': 'ticket', 'text': fact};
        expect(call(first, 'save', 'remember', input).applied, isTrue);
        reopen();
        store.finishAgentMaintenance(turnId: extract(), complete: true, storageFullWrites: [
          (tool: 'remember', input: sameWrite ? input : {...input, 'text': other}),
        ]);
        expect(store.messages().single['extraction_state'], sameWrite ? 'done' : 'pending');
      });

      for (final oldReceipt in [false, true]) {
        test('a full invitation retry compares the appointment (same: $sameWrite, old receipt: $oldReceipt)', () {
          final card = seed('周末去看画展。')['id'] as String;
          final source = say('ask', '下次问我画展去了没有。');
          final first = extract();
          store.grantAgentCards(turnId: first, cardRevisions: {card: actualCard(card)['row_rev'] as int});
          final ask = {'source': source['id'], 'card': card, 'whenMs': now};
          final ticket = call(first, 'schedule', 'ask_later', ask);
          expect(ticket.applied, isTrue);
          if (oldReceipt) {
            database.execute("UPDATE memory_events SET applied_extraction_turn=NULL WHERE message_id='ask'");
          }
          reopen();
          store.finishAgentMaintenance(turnId: extract(), complete: true, storageFullWrites: [
            (tool: 'ask_later', input: {...ask, 'cue': '聊聊画展', 'whenMs': sameWrite ? now : now + 60000}),
          ]);
          expect(store.messages().singleWhere((row) => row['id'] == 'ask')['extraction_state'], sameWrite ? 'done' : 'pending');
          expect(store.followups().map((row) => row['id']), [ticket.targetId]);
        });
      }
    }

    for (final legacy in [false, true]) {
      for (final savedSecond in [false, true]) {
        test('only the surviving pending source counts (saved second: $savedSecond, v22: $legacy)', () {
          final first = say('reading', '我的读书笔记写在右边。');
          final second = say('travel', '我把火车票放在蓝色信封里。');
          final old = extract();
          final saved = call(old, 'reading-note', 'remember', {'source': first['id'], 'text': first['text']});
          expect(saved.targetId, isNotNull);
          if (savedSecond) {
            expect(call(old, 'travel-note', 'remember', {'source': second['id'], 'text': second['text']}).targetId,
                isNotNull);
          }
          reopen();
          store.deleteCard(id: saved.targetId!, expectedRowRev: 1);
          if (legacy) restoreOldMemorySchema(database, 22);
          reopen();
          final retry = extract();
          expect(store.messages().map((row) => (row['id'], row['extraction_state'])).toSet(),
              {('reading', 'skipped'), ('travel', 'pending')});
          expect(store.extractionAlreadyChangedMemory(retry), savedSecond);
          if (!savedSecond) {
            expect(call(retry, 'travel-note', 'remember', {'source': second['id'], 'text': second['text']}).targetId,
                isNotNull);
            expect(store.extractionAlreadyChangedMemory(retry), isTrue);
          }
        });
      }

      test('a later chat revision cannot lend its proof to an old extraction (v22: $legacy)', () {
        final first = say('reading', '我每周跑十公里。');
        final second = say('cycling', '我喜欢骑自行车。');
        final old = extract();
        final saved = call(old, 'reading-note', 'remember', {'source': first['id'], 'text': first['text']});
        reopen();
        final chat = begin(second, [actualCard(saved.targetId!)]);
        final revised = call(chat, 'change-note', 'revise', {'card': saved.targetId, 'text': second['text']});
        expect(revised.applied, isTrue, reason: revised.code);
        store.closeAgentTurn(chat);
        if (legacy) restoreOldMemorySchema(database, 22);
        reopen();
        final retry = extract();
        expect((actualCard(saved.targetId!)['evidence'] as List).single['message_id'], second['id']);
        expect(store.extractionAlreadyChangedMemory(retry), isFalse);
      });
    }

    for (final retry in ['same invitation', 'new utterance', 'new time']) {
      test('a shown extraction invitation survives a cold retry with $retry', () {
        const day = Duration.millisecondsPerDay;
        store.initializeInitiative({
          'v': 2, 'lastGreetingAtMs': null, 'inviteAtMs': <int>[], 'signalAtMs': <int>[],
          'declinedUntilMs': 0, 'night': null,
        });
        final card = seed('那只陶杯正在上釉。')['id'] as String;
        final source = say('invite', '下次问我陶杯上釉好了没有。');
        final due = now + Duration.millisecondsPerHour;
        CompanionAgentMemoryResult schedule(String callId, String sourceId, int when) {
          final turn = extract();
          store.grantAgentCards(turnId: turn, cardRevisions: {card: actualCard(card)['row_rev'] as int});
          return call(turn, callId, 'ask_later', {'source': sourceId, 'card': card, 'whenMs': when});
        }

        String? show() {
          final ticket = store.nextAgentFollowup(nowMs: now, characterId: null);
          if (ticket == null) return null;
          final spend = store.reserveInitiative(
            kind: 'followup', nowMs: now, maxPerDay: 2, gapMs: 6 * Duration.millisecondsPerHour,
            followupId: ticket['id'] as String,
          );
          if (spend == null) return null;
          store.settleInitiative(spend, outcome: 'shown');
          return ticket['id'] as String;
        }

        final first = schedule('ask', source['id'] as String, due);
        expect(first.applied, isTrue);
        now = due - 1;
        expect(show(), isNull);
        now = due;
        expect(show(), first.targetId!);
        now -= Duration.millisecondsPerMinute;
        reopen();
        final nextSource = retry == 'new utterance' ? say('fresh', '我还想让你再问一次。') : source;
        final next = schedule('ask-again', nextSource['id'] as String, retry == 'new time' ? due + day : due);
        now = due + day - 1;
        expect(show(), isNull);
        now++;
        if (retry == 'same invitation') {
          expect(show(), isNull);
          expect(next.targetId, first.targetId);
          expect(store.followups().map((row) => row['id']), [first.targetId]);
        } else {
          expect(next.applied, isTrue);
          expect(next.targetId, isNot(first.targetId));
          expect(show(), next.targetId);
        }
      });
    }
  });

  for (final action in ['delete_source', 'delete_card', 'forget', 'never', 'agent_forget', 'agent_never']) {
    test('a local $action keeps unrelated pending sources extractable across reopen and edit', () {
      final original = say('target', '我喝咖啡不加糖。');
      final creating = begin(original);
      final saved = call(creating, 'remember-target', 'remember', {
        'text': original['text'],
        'keywords': ['咖啡'],
      });
      expect(saved.applied, isTrue);
      store.closeAgentTurn(creating);
      final target = actualCard(saved.targetId!);
      final waiting = say('waiting', '我开始学长笛。');
      store.submitMessage(
        id: 'old-assistant', sessionId: 'light:agent', role: 'assistant',
        text: '我记得你喝咖啡不加糖。', saidAtUtc: now, offsetMinutes: 0,
      );
      final oldBatch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
      if (action == 'delete_source') {
        store.deleteMessage(id: 'target', expectedSourceRev: 1);
      } else if (action == 'delete_card') {
        store.deleteCard(id: saved.targetId!, expectedRowRev: target['row_rev']! as int);
      } else if (action.startsWith('agent_')) {
        final command = action == 'agent_forget' ? '忘掉这条咖啡偏好，聊天保留。' : '以后别主动提这条咖啡偏好。';
        final controlling = begin(say('command', command), [target]);
        final result = action == 'agent_forget'
            ? call(controlling, 'control-target', 'forget', {'card': saved.targetId})
            : call(controlling, 'control-target', 'quiet', {'card': saved.targetId, 'mode': 'never'});
        expect(result.applied, isTrue);
        store.closeAgentTurn(controlling);
      } else {
        store.applyControl(topicIds: [target['topic_id']! as String], kind: action);
      }
      expect(store.isBatchCurrent(oldBatch), isFalse);
      expect(store.messages(forModel: true), isEmpty, reason: 'old assistant replies still obey the history boundary');
      expect(store.archive['history_after_seq']! as int, greaterThan(waiting['first_seq']! as int));
      expect(store.messages().singleWhere((row) => row['id'] == 'waiting')['extraction_state'], 'pending');
      if (action == 'delete_source') {
        expect(store.messages().any((row) => row['id'] == 'target'), isFalse);
      } else {
        expect(store.messages().singleWhere((row) => row['id'] == 'target'), allOf(
          containsPair('text', original['text']),
          containsPair('extraction_state', 'skipped'),
          containsPair('extraction_reason', 'history_cutoff'),
        ));
      }
      reopen();
      if (action != 'delete_source') {
        store.editMessage(id: 'target', expectedSourceRev: 1, text: '我仍然喝无糖咖啡。');
        expect(store.messages().singleWhere((row) => row['id'] == 'target')['extraction_reason'], 'history_cutoff');
      }
      final edited = store.editMessage(id: 'waiting', expectedSourceRev: 1, text: '我最近开始学长笛。');
      expect(edited['first_seq'], waiting['first_seq']);
      expect(store.messages(forModel: true), isEmpty);
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      );
      expect(claim, isNotNull);
      expect(claim!['source_revisions'], {
        'waiting': 2,
        if (action.startsWith('agent_')) 'command': 1,
      });
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [
        'waiting', if (action.startsWith('agent_')) 'command',
      ]);
      final remembered = call(extracting['id']! as String, 'remember-waiting', 'remember', {
        'text': edited['text'], 'source': 'waiting',
      });
      expect(remembered.applied, isTrue);
      store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
      expect(actualCard(remembered.targetId!)['text'], edited['text']);
      expect(store.messages().singleWhere((row) => row['id'] == 'waiting')['extraction_state'], 'done');
      expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
      expect(store.messages(forModel: true), isEmpty);
    });
  }

  for (final (action, ending, separator) in [
    for (final action in ['delete_card', 'forget', 'agent_forget'])
      for (final ending in ['', '。'])
        for (final separator in ['，', '!', '！', '?', '？']) (action, ending, separator),
  ]) {
    test('$action retires a pending literal duplicate with ending "$ending" before "$separator" that never proved the forgotten card', () {
      final original = say('original', '我喝咖啡不加糖。');
      final creating = begin(original);
      final remembered = call(creating, 'remember-original', 'remember', {
        'text': '我喝咖啡不加糖$ending', 'keywords': ['咖啡'],
      });
      expect(remembered.applied, isTrue, reason: remembered.code);
      store.closeAgentTurn(creating);
      final target = actualCard(remembered.targetId!);
      final repeated = say('unserved-repeat', '我喝咖啡不加糖$separator');
      final waiting = say('independent-waiting', '我开始学长笛。');
      final keywordOnly = say('keyword-only', '我想去咖啡馆听音乐。');
      expect(target['evidence'], everyElement(containsPair('message_id', original['id'])));
      expect(database.select(
        'SELECT 1 FROM memory_card_cleanup_sources WHERE message_id=?', [repeated['id']],
      ), isEmpty, reason: 'the duplicate has never been evidence or inherited cleanup');
      final oldBatch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
      expect(oldBatch.sources.map((row) => row['id']), containsAll([original['id'], repeated['id'], waiting['id']]));
      final oldReply = parseExtractionProposal(jsonEncode({
        'schema_version': 2, 'batch_id': oldBatch.id,
        'covered_message_ids': [for (final source in oldBatch.sources) source['id']],
        'completion': 'complete', 'operations': <Object?>[],
      }), oldBatch);

      if (action == 'delete_card') {
        store.deleteCard(id: remembered.targetId!, expectedRowRev: target['row_rev']! as int);
      } else if (action == 'forget') {
        store.applyControl(topicIds: [target['topic_id']! as String], kind: 'forget');
      } else {
        final controlling = begin(say('forget-command', '这条咖啡偏好不用记了，原话保留。'), [target]);
        final forgotten = call(controlling, 'forget-original', 'forget', {'card': remembered.targetId});
        expect(forgotten.applied, isTrue, reason: forgotten.code);
        store.closeAgentTurn(controlling);
      }
      expect(store.cards(), isEmpty);
      expect(store.messages().singleWhere((row) => row['id'] == repeated['id']), allOf(
        containsPair('text', repeated['text']),
        containsPair('source_rev', 1),
        containsPair('extraction_state', 'skipped'),
        containsPair('extraction_reason', 'history_cutoff'),
      ));
      expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'pending');
      expect(store.messages().singleWhere((row) => row['id'] == keywordOnly['id'])['extraction_state'], 'pending');
      expect(store.commitExtraction(oldBatch, oldReply), isFalse);
      expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'pending');

      reopen();
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      );
      expect(claim, isNotNull);
      expect(claim!['source_revisions'], {
        waiting['id']: 1,
        keywordOnly['id']: 1,
        if (action == 'agent_forget') 'forget-command': 1,
      });
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      final kept = call(extracting['id']! as String, 'remember-independent', 'remember', {
        'text': waiting['text'], 'source': waiting['id'],
      });
      expect(kept.applied, isTrue, reason: kept.code);
      store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
      expect(store.cards().single['text'], waiting['text']);
      expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'done');
      expect(store.messages().singleWhere((row) => row['id'] == repeated['id']), allOf(
        containsPair('text', repeated['text']), containsPair('extraction_reason', 'history_cutoff'),
      ));
      expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
    });
  }

  for (final (action, punctuation) in [
    for (final action in ['delete_card', 'forget', 'agent_forget'])
      for (final punctuation in ['!', '！', '?', '？']) (action, punctuation),
  ]) {
    test('$action keeps internal "$punctuation" when matching a complete pending fact', () {
      final body = '作品叫 Hello$punctuation 世界';
      final target = seed('$body。');
      expect(target['text'], '$body。');
      final repeated = say('title-copy', body);
      final longer = say('longer-title', '$body的续集明年发布。');
      expect(database.select(
        'SELECT 1 FROM memory_card_cleanup_sources WHERE message_id=?', [repeated['id']],
      ), isEmpty);
      if (action == 'delete_card') {
        store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
      } else if (action == 'forget') {
        store.applyControl(topicIds: [target['topic_id']! as String], kind: 'forget');
      } else {
        final controlling = begin(say('forget-command', '这条作品信息不用记了，原话保留。'), [target]);
        final forgotten = call(controlling, 'forget-title', 'forget', {'card': target['id']});
        expect(forgotten.applied, isTrue, reason: forgotten.code);
        store.closeAgentTurn(controlling);
      }
      expect(store.cards(), isEmpty);
      expect(store.messages().singleWhere((row) => row['id'] == repeated['id']), allOf(
        containsPair('text', body), containsPair('source_rev', 1),
        containsPair('extraction_state', 'skipped'), containsPair('extraction_reason', 'history_cutoff'),
      ));
      expect(store.messages().singleWhere((row) => row['id'] == longer['id']), allOf(
        containsPair('text', longer['text']), containsPair('source_rev', 1),
        containsPair('extraction_state', 'pending'),
      ));
      reopen();
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      );
      expect(claim, isNotNull);
      expect(claim!['source_revisions'], {
        longer['id']: 1,
        if (action == 'agent_forget') 'forget-command': 1,
      });
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), isNot(contains(repeated['id'])));
      store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
      expect(store.messages().singleWhere((row) => row['id'] == repeated['id'])['extraction_reason'], 'history_cutoff');
    });
  }

  for (final (boundary, split, separate) in [
    ('LF', '\n', true), ('CRLF', '\r\n', true), ('LS', '\u2028', true),
    ('PS', '\u2029', true), ('VT', '\v', true), ('FF', '\f', true),
    ('NEL', '\u0085', false), ('tab', '\t', false), ('NBSP', '\u00a0', false), ('ideographic space', '　', false),
  ]) {
    for (final edit in [false, true]) {
      test('forget keeps adjacent facts across $boundary after cold open (edited: $edit)', () {
        const body = '宇航员👩🏽‍🚀摘了紫色头盔';
        const last = '船回到了码头';
        final original = say('original', '$body。');
        final originalTurn = begin(original);
        final created = call(originalTurn, 'create', 'remember', {'text': '$body。', 'keywords': ['紫色头盔']});
        expect(created.applied, isTrue);
        final target = actualCard(created.targetId!);
        store.closeAgentTurn(originalTurn);
        var first = '灯塔的灯亮了';
        String raw() => '$first$split$body$split$last。';
        final mixed = say('mixed', raw());
        store.deleteCard(id: created.targetId!, expectedRowRev: target['row_rev'] as int);
        if (edit) {
          first = '灯塔的绿灯亮了';
          store.editMessage(id: 'mixed', expectedSourceRev: 1, text: raw());
        }
        reopen();
        expect(store.cards(), isEmpty);
        expect(store.messages().singleWhere((row) => row['id'] == mixed['id'])['text'], raw());
        final legacy = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
        final oldView = legacy.sources.singleWhere((row) => row['id'] == mixed['id']);
        final claim = store.nextAgentMaintenance(kind: 'extract', offsetMinutes: 0, forceTail: true,
            estimateTokens: (text) => text.length)!;
        final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id'] as String);
        final view = (turn['sources'] as List).cast<MemoryRow>().singleWhere((row) => row['id'] == mixed['id']);
        final turnId = turn['id'] as String;
        expect(view['text'], oldView['text']);
        expect(view['source_rev'], edit ? 2 : 1);
        for (final (fact, key) in [(first, '灯塔'), (last, '码头')]) {
          final result = call(turnId, 'keep-$key', 'remember', {
            'text': fact, 'source': 'mixed', 'keywords': [key],
          });
          expect(result.applied, isTrue, reason: result.code);
        }
        final restored = call(turnId, 'restore', 'remember', {
          'text': body, 'source': 'mixed', 'keywords': ['紫色头盔'],
        });
        store.finishAgentMaintenance(turnId: turnId, complete: true);
        reopen();
        expect((view['text'] as String).contains(body), !separate, reason: 'projected text shown to the extractor');
        expect(restored.applied, !separate);
        if (separate) expect(oldView['quote_parts'], [first, '$last。']);
        expect(store.cards().map((row) => row['text']), unorderedEquals([first, last, if (!separate) body]));
        final asking = begin(say('ask', '你记得紫色头盔吗？'));
        final recalled = call(asking, 'read', 'recall', {'query': '紫色头盔'}).recallSelection!;
        expect(recalled.ids.isEmpty, separate);
        store.closeAgentTurn(asking);
      });
    }
  }

  for (final (name, split) in [('LS', '\u2028'), ('PS', '\u2029'), ('VT', '\v'), ('FF', '\f')]) {
    test('a rollback can read the exact removed $name clause for its own source revision', () {
      const body = '宇航员👩🏽‍🚀摘了紫色头盔';
      final title = '《引言$split$body$split终章》';
      final target = seed('$body。');
      final mixed = say('mixed', '$title。灯塔亮了$split$body$split船回港。');

      void check(int rev, String words) {
        final row = database.select('SELECT excluded_facts FROM memory_events WHERE message_id=? AND source_rev=?',
            ['mixed', rev]).single;
        final fact = (jsonDecode(row['excluded_facts'] as String) as List).single as Map;
        expect(fact['v19_rev'], rev, reason: 'older readers accept exact spans only on their original revision');
        final ranges = (fact['v19_spans'] as List).cast<List<Object?>>();
        expect(ranges, [[words.lastIndexOf(body), words.lastIndexOf(body) + body.length]]);
        final view = store.nextBatch(forceTail: true, estimateTokens: (t) => t.length)!.sources.single;
        expect(view['text'], contains(title));
        expect((view['text'] as String).split(body).length, 2, reason: 'only the protected title still contains these words');
      }

      store.deleteCard(id: target['id'] as String, expectedRowRev: 1);
      reopen();
      check(1, mixed['text'] as String);
      final edited = '新开场👩🏽‍🚀。$title。灯塔亮了$split$body$split船回港。';
      store.editMessage(id: 'mixed', expectedSourceRev: 1, text: edited);
      reopen();
      check(2, edited);
      final onlyTitle = '新开场👩🏽‍🚀。$title。灯塔亮了$split船回港。';
      store.editMessage(id: 'mixed', expectedSourceRev: 2, text: onlyTitle);
      reopen();
      final view = store.nextBatch(forceTail: true, estimateTokens: (t) => t.length)!.sources.single;
      expect(view['text'], onlyTitle, reason: 'an old offset cannot transfer to a book containing the same words');
    });
  }

  test('a mixed pending message excludes a punctuated fact and keeps a longer sentence', () {
    final target = seed('I like tea.');
    const raw = 'Before? I like tea! I like tea with milk.\r\nI like tea？ After.';
    say('mixed', raw);
    store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
    reopen();
    expect(store.messages().single['text'], raw);
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
    final parts = (batch.sources.single['quote_parts'] as List?)?.cast<String>();
    expect(parts, isNotNull);
    expect(parts, ['Before?', '! I like tea with milk.', '？ After.']);
  });

  test('an exact and a punctuated coffee sentence are both excluded from one original', () {
    final target = seed('我喝咖啡不加糖。');
    const raw = '我喝咖啡不加糖。我喝咖啡不加糖！我今天学会了游泳。';
    say('mixed', raw);
    store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
    final source = batch.sources.single;
    expect(source['text'], allOf(contains('我今天学会了游泳。'), isNot(contains('我喝咖啡不加糖'))));
    final parts = (source['quote_parts']! as List).cast<String>();
    expect(parts.every(raw.contains), isTrue);
    expect(store.messages().single['text'], raw);
  });

  test('a title with internal punctuation matches between new sentence boundaries', () {
    final target = seed('作品叫 Hello! 世界。');
    const raw = '前句？作品叫 Hello! 世界？后句。作品叫 Hello! 世界的续集明年发布。';
    say('titles', raw);
    store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
    expect(batch.sources.single['quote_parts'], ['前句？', '？后句。作品叫 Hello! 世界的续集明年发布。']);
  });

  test('punctuation inside a book title cannot bound an independent forgotten sentence', () {
    final target = seed('我住上海。');
    const title = '我的新书叫《你住哪里？我住上海！》。';
    const raw = '$title我住上海！另有新事实。';
    say('title', raw);
    store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
    expect(batch.sources.single['quote_parts'], [title, '！另有新事实。']);
    expect(store.messages().single['text'], raw);
  });

  for (final edited in [false, true]) {
    test('a new exclusion keeps the current clause rule on the same source (edited: $edited)', () {
      final saved = seed('蓝色 信封。');
      const current = '旁注。蓝色 信封！另一个蓝字。蓝色\u2028信封！最后一句。';
      say('mixed', current);
      store.deleteCard(id: saved['id'] as String, expectedRowRev: 1);
      if (edited) {
        store.editMessage(id: 'mixed', expectedSourceRev: 1, text: current.replaceFirst('旁注', '本页旁注'));
      }
      reopen();
      final view = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!.sources;
      final parts = view.singleWhere((row) => row['id'] == 'mixed')['quote_parts'] as List<String>;
      expect(parts, [edited ? '本页旁注。' : '旁注。', '！另一个蓝字。蓝色\u2028信封！最后一句。']);
    });
  }

  group('clause exclusions saved before Unicode line breaks became boundaries', () {
    setUp(() {
      // The released matcher produced all the rows in this export by deleting a real card.
      final fixture = File('test/fixtures/companion_legacy_clause_exclusions.sql');
      database.execute(fixture.readAsStringSync());
      reopen();
    });

    for (final (source, space, stop) in [('ls', '\u2028', '！'), ('ps', '\u2029', '？'), ('vt', '\v', '!'), ('ff', '\f', '?')]) {
      for (final edited in [false, true]) {
        test('$source keeps the deleted clause after cold open (unrelated edit: $edited)', () {
          final old = database.select('SELECT excluded_facts FROM memory_events WHERE message_id=? AND source_rev=1', [source]).single;
          expect(jsonDecode(old['excluded_facts'] as String), [{'text': '蓝色 信封。', 'after_seq': 7}]);
          final pencil = edited ? '底层放橙色铅笔。' : '底层放黑色铅笔。';
          final original = '地图上有艘船。蓝色$space信封$stop$pencil';
          if (edited) {
            store.editMessage(id: source, expectedSourceRev: 1, text: original);
          }
          reopen();
          expect(store.messages().singleWhere((row) => row['id'] == source)['text'], original);
          final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
          final rendered = batch.sources.singleWhere((row) => row['id'] == source);
          final claim = store.nextAgentMaintenance(kind: 'extract', offsetMinutes: 0, forceTail: true, estimateTokens: (text) => text.length)!;
          final t = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id'] as String);
          final agent = (t['sources'] as List).cast<MemoryRow>().singleWhere((row) => row['id'] == source);
          expect(agent['text'], rendered['text']);
          expect(agent['text'], contains('地图上有艘船'));
          expect(agent['text'], contains(pencil));
          expect(agent['text'], isNot(contains('蓝色')));
          final turn = t['id'] as String;
          expect(call(turn, 'repeat', 'remember', {'text': '蓝色 信封。', 'source': source}).code, 'source_fact_forgotten');
          expect(call(turn, 'pencil', 'remember', {'text': pencil, 'source': source}).applied, isTrue);
          store.finishAgentMaintenance(turnId: turn, complete: true);
          reopen();
          expect(store.cards().map((row) => row['text']), [pencil]);
        });
      }
    }

    test('an intervening break cannot use two different clause rules at once', () {
      const changed = '地图上有艘船\u2028蓝色\u2029信封！底层放黑色铅笔。';
      store.editMessage(id: 'ls', expectedSourceRev: 1, text: changed);
      reopen();
      final visible = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!.sources;
      expect(visible.singleWhere((row) => row['id'] == 'ls')['text'], changed);
    });

    test('a newly quoted title does not inherit the removed occurrence', () {
      const changed = '地图上有艘船。书名是《序。蓝色\u2028信封！后记》。底层放黑色铅笔。';
      store.editMessage(id: 'ls', expectedSourceRev: 1, text: changed);
      reopen();
      final visible = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!.sources;
      expect(visible.singleWhere((row) => row['id'] == 'ls')['text'], changed);
    });
  });

  group('pending withdrawals recorded by v19', () {
    const title = '《前句。 I like tea。 后句》';
    const original = '$title 开场。 I like tea。 I swim.';
    const redacted = '《前句。\n。 后句》 开场。\n。 I swim.';

    void withdraw({bool upgrade = true, String text = original}) {
      final target = seed('I like tea.');
      say('mixed', text);
      store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
      // The outside clause records this exact exclusion under either matcher.
      // A real v19 event stores only the fact and its cutoff, without positions.
      if (upgrade) restoreOldMemorySchema(database, 19);
      reopen();
    }

    String projected() => store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!
        .sources.single['text']! as String;

    test('the same source retains both old masks after upgrade and reopen', () {
      withdraw();
      reopen();
      expect(projected(), redacted);
      expect(store.messages().single['text'], original);
    });

    test('editing adjacent words carries the old mask without masking an added independent title', () {
      withdraw();
      const added = '《上集。 I like tea。 下集》';
      store.editMessage(id: 'mixed', expectedSourceRev: 1, text: '今天。$original $added');
      reopen();
      expect(projected(), '今天。$redacted $added');
    });

    test('removing the old title releases its mask even if the outside exclusion survives', () {
      withdraw();
      store.editMessage(id: 'mixed', expectedSourceRev: 1, text: '开场。 I like tea。 I swim.');
      reopen();
      store.editMessage(id: 'mixed', expectedSourceRev: 2, text: '$title 开场。 I like tea。 I cycle.');
      reopen();
      expect(projected(), '$title 开场。\n。 I cycle.');
    });

    test('rewriting the title in one edit cannot transfer its mask to a different book', () {
      withdraw();
      const replacement = '《新版。 I like tea。 另一幕》';
      store.editMessage(id: 'mixed', expectedSourceRev: 1, text: '$replacement 开场。 I like tea。 I swim.');
      reopen();
      expect(projected(), '$replacement 开场。\n。 I swim.');
    });

    test('editing the adjacent sentence inside the same title keeps the unchanged occurrence', () {
      withdraw();
      store.editMessage(id: 'mixed', expectedSourceRev: 1, text: original.replaceFirst('前句', '另一开头'));
      reopen();
      expect(projected(), redacted.replaceFirst('前句', '另一开头'));
    });

    for (final spelling in ['i like tea', 'I  like tea']) {
      test('an equivalent edit to "$spelling" retains the same withdrawn occurrence', () {
        withdraw();
        store.editMessage(id: 'mixed', expectedSourceRev: 1, text: original.replaceFirst('I like tea', spelling));
        reopen();
        expect(projected(), redacted);
      });
    }

    test('an intact equivalent title retains its mask after an unrelated outside edit', () {
      withdraw();
      const edited = '新开场 《前句。 i  LIKE tea。 后句》 开场。 I like tea。 I swim.';
      store.editMessage(id: 'mixed', expectedSourceRev: 1, text: edited);
      reopen();
      expect(projected(), '新开场 $redacted');
    });

    for (final editAgain in [false, true]) {
      test('an intervening v20 writer cannot move old positions onto a new revision (edit=$editAgain)', () {
        withdraw();
        final inherited = database.select(
          "SELECT excluded_facts FROM memory_events WHERE message_id='mixed' AND source_rev=1",
        ).single['excluded_facts'];
        final changed = store.editMessage(id: 'mixed', expectedSourceRev: 1,
            text: editAgain ? 'I like tea。 X' : '0123456789ABCDE. I like tea。 I swim.');
        // Older v20 writers kept the entire fact map while an outside clause
        // matched, including any unknown fields from an earlier revision.
        database.execute('UPDATE memory_events SET excluded_facts=? WHERE seq=?', [inherited, changed['event_seq']]);
        reopen();
        if (editAgain) {
          store.editMessage(id: 'mixed', expectedSourceRev: 2, text: 'I like tea。 Y');
          reopen();
        }
        expect(projected(), editAgain ? '。 Y' : '0123456789ABCDE.\n。 I swim.');
      });
    }

    test('a later independent original may repeat a removed fact', () {
      withdraw();
      store.editMessage(id: 'mixed', expectedSourceRev: 1, text: 'I swim.');
      say('later', 'I like tea.');
      reopen();
      final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
      expect({for (final source in batch.sources) source['id']: source['text']},
          {'mixed': 'I swim.', 'later': 'I like tea.'});
    });

    test('new withdrawals keep independent titles in the same mixed source', () {
      withdraw(upgrade: false);
      expect(projected(), '$title 开场。\n。 I swim.');
    });

    test('an old withdrawal keeps unrelated title clauses and longer wording visible', () {
      const untouched = '《提问？ I like tea！ 结束》 I like tea with milk。';
      withdraw(text: '$original $untouched');
      expect(projected(), '$redacted $untouched');
    });
  });

  test('a changed final mark keeps commas literal inside a complete forgotten sentence', () {
    final target = seed('I live in Paris, France.');
    const raw = 'Before? I live in Paris, France! I live in Paris, France twice a year.';
    say('address', raw);
    store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
    expect(batch.sources.single['quote_parts'], ['Before?', '! I live in Paris, France twice a year.']);
    expect(store.messages().single['text'], raw);
  });

  test('editing a fully excluded pending revision can supply independent evidence after reopening', () {
    final target = seed('I like tea.');
    say('retired', 'I like tea.');
    say('mixed', 'I like tea. I swim.');
    store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
    store.editMessage(id: 'mixed', expectedSourceRev: 1, text: 'I like tea!');
    store.editMessage(id: 'retired', expectedSourceRev: 1, text: 'I like tea?');
    expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
    reopen();
    store.editMessage(id: 'mixed', expectedSourceRev: 2, text: 'I like tea?');
    expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
    reopen();
    store.editMessage(id: 'retired', expectedSourceRev: 2, text: 'I like tea. I play chess.');
    store.editMessage(id: 'mixed', expectedSourceRev: 3, text: 'I like tea. I play chess.');
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length);
    expect(batch, isNotNull);
    expect(batch!.sources.map((row) => row['id']), ['mixed']);
    expect(batch.sources.single['quote_parts'], ['I play chess.']);
  });

  for (final tail in ['I still swim.', '']) {
    test('an edit keeps punctuation-equivalent exclusions with residual "$tail"', () {
      final target = seed('I like tea.');
      say('mixed', 'I like tea. I started swimming.');
      store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
      final text = 'I like tea! $tail';
      store.editMessage(id: 'mixed', expectedSourceRev: 1, text: text);
      reopen();
      final message = store.messages().single;
      expect(message['text'], text);
      expect(message['source_rev'], 2);
      final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length);
      if (tail.isEmpty) {
        expect(message['extraction_state'], 'skipped');
        expect(message['extraction_reason'], 'history_cutoff');
        expect(batch, isNull);
      } else {
        expect(message['extraction_state'], 'pending');
        expect(batch!.sources.single['text'], allOf(contains(tail), isNot(contains('I like tea'))));
      }
    });
  }

  for (final hasFresh in [false, true]) {
    test('a punctuated proposal respects the fresh restatement boundary (fresh: $hasFresh)', () {
      final target = seed('I like tea.');
      say('mixed', 'I like tea. I still swim.');
      store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
      if (hasFresh) say('fresh', 'I like tea!');
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      )!;
      final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String)['id']! as String;
      final result = call(turn, 'remember-tea', 'remember', {
        'text': hasFresh ? 'I like tea.' : 'I like tea!',
        'sources': ['mixed', if (hasFresh) 'fresh'],
      });
      if (hasFresh) {
        expect(result.applied, isTrue, reason: result.code);
        expect((actualCard(result.targetId!)['evidence'] as List).cast<MemoryRow>(),
            contains(containsPair('message_id', 'fresh')));
      } else {
        expect(result.code, 'source_fact_forgotten');
        expect(store.cards(), isEmpty);
      }
      store.finishAgentMaintenance(turnId: turn, complete: true);
    });
  }

  test('restatement requires one retained quote even when its display join spells the fact', () {
    final target = seed('I like tea.');
    say('old', 'I like tea. I still swim.');
    store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
    final marker = seed('markerword');
    say('fresh', 'I like markerword tea!');
    store.deleteCard(id: marker['id']! as String, expectedRowRev: marker['row_rev']! as int);
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    )!;
    final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
    expect((turn['sources'] as List<MemoryRow>).singleWhere((s) => s['id'] == 'fresh')['text'], 'I like\ntea!');
    final denied = call(turn['id']! as String, 'across-fragments', 'remember', {
      'text': 'I like tea!', 'sources': ['old', 'fresh'],
    });
    expect(denied.code, 'source_fact_forgotten');
    store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
  });

  test('terminal punctuation does not make a longer pending clause a literal duplicate', () {
    final target = seed('我喝咖啡不加糖。');
    final waiting = say('longer-clause', '我喝咖啡不加糖的时候会配饼干。');
    store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
    expect(store.messages().single, allOf(
      containsPair('text', waiting['text']),
      containsPair('extraction_state', 'pending'),
    ));
    reopen();
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    );
    expect(claim, isNotNull);
    expect(claim!['source_revisions'], {waiting['id']: 1});
  });

  test('forgetting a bare integer keeps a pending decimal value whole', () {
    final target = seed('药量是 1');
    final mixed = say('integer-decimal', '药量是 1.5，从明天开始。');
    store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
    reopen();
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
    final remaining = batch.sources.singleWhere((row) => row['id'] == mixed['id'])['text'] as String;
    expect(remaining, contains('药量是 1.5'));
  });

  test('a decimal point does not split a pending number into a literal duplicate', () {
    final target = seed('药量是 1。');
    final waiting = say('decimal-update', '药量是 1.5，从明天开始。');
    store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
    expect(store.messages().single, allOf(
      containsPair('text', waiting['text']),
      containsPair('extraction_state', 'pending'),
    ));
  });

  for (final action in ['delete_card', 'forget', 'agent_forget']) {
    for (final fixture in [
      (linked: false, separator: '，'),
      (linked: true, separator: '，'),
      (linked: false, separator: '。'),
      (linked: true, separator: '。'),
    ]) {
      test('$action keeps independent pending facts around a forgotten fact ($fixture)', () {
        const forgottenText = '我喝咖啡不加糖';
        const firstFact = '我开始学长笛';
        const secondFact = '周末我会去爬山';
        final mixedText = '$firstFact${fixture.separator}$forgottenText${fixture.separator}$secondFact。';
        final original = say('original', fixture.linked ? mixedText : '$forgottenText。');
        final creating = begin(original);
        final remembered = call(creating, 'remember-original', 'remember', {'text': forgottenText});
        expect(remembered.applied, isTrue, reason: remembered.code);
        store.closeAgentTurn(creating);
        final target = actualCard(remembered.targetId!);
        final mixed = fixture.linked ? original : say('mixed-pending', mixedText);
        final oldBatch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;

        if (action == 'delete_card') {
          store.deleteCard(id: remembered.targetId!, expectedRowRev: target['row_rev']! as int);
        } else if (action == 'forget') {
          store.applyControl(topicIds: [target['topic_id']! as String], kind: 'forget');
        } else {
          final controlling = begin(say('forget-command', '这条咖啡偏好不用记了，原话保留。'), [target]);
          final forgotten = call(controlling, 'forget-original', 'forget', {'card': remembered.targetId});
          expect(forgotten.applied, isTrue, reason: forgotten.code);
          store.closeAgentTurn(controlling);
        }
        expect(store.cards(), isEmpty);
        expect(store.isBatchCurrent(oldBatch), isFalse);
        expect(store.messages().singleWhere((row) => row['id'] == mixed['id']), allOf(
          containsPair('text', mixedText),
          containsPair('source_rev', 1),
          containsPair('extraction_state', 'pending'),
        ));

        reopen();
        final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
        final remaining = batch.sources.singleWhere((row) => row['id'] == mixed['id'])['text'] as String;
        expect(remaining, allOf(contains(firstFact), contains(secondFact), isNot(contains(forgottenText))));
        final claim = store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
        )!;
        expect(claim['source_revisions'], containsPair(mixed['id'], 1));
        final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
        final turn = extracting['id']! as String;
        final source = (extracting['sources'] as List<MemoryRow>).singleWhere((row) => row['id'] == mixed['id']);
        expect(source['text'], remaining);
        final recreated = call(turn, 'recreate-forgotten', 'remember', {
          'text': forgottenText, 'source': mixed['id'],
        });
        expect(recreated.applied, isFalse, reason: 'retaining a source does not restore its forgotten fact');
        expect(store.cards(), isEmpty);
        for (final fact in [firstFact, secondFact]) {
          final kept = call(turn, 'remember-$fact', 'remember', {'text': fact, 'source': mixed['id']});
          expect(kept.applied, isTrue, reason: kept.code);
          final replayed = call(turn, 'remember-$fact', 'remember', {'text': fact, 'source': mixed['id']});
          expect(replayed.replayed, isTrue);
          expect(replayed.targetId, kept.targetId);
          final card = actualCard(kept.targetId!);
          expect(card['eligible'], isTrue);
          for (final proof in card['evidence'] as List<MemoryRow>) {
            final quote = proof['quote'] as String;
            expect(mixedText.contains(quote), isTrue, reason: 'each proof remains an original contiguous quote');
            expect(quote, isNot(contains(forgottenText)));
          }
        }
        store.finishAgentMaintenance(turnId: turn, complete: true);
        expect(store.cards().map((row) => row['text']), unorderedEquals([firstFact, secondFact]));
        expect(store.messages().singleWhere((row) => row['id'] == mixed['id']), allOf(
          containsPair('text', mixedText), containsPair('extraction_state', 'done'),
        ));
        expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
      });
    }
  }

  for (final withReference in [false, true]) {
    test('a wholly forgotten source cannot supply an empty proof group (reference: $withReference)', () {
      const forgottenText = '我喝咖啡不加糖。';
      final target = seed(forgottenText);
      final original = say('forgotten-original', forgottenText);
      store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
      expect(store.messages().single['extraction_state'], 'skipped');
      reopen();

      final fresh = say('valid-original', '周末我会去爬山。');
      final creating = begin(fresh);
      final saved = call(creating, 'remember-hiking', 'remember', {'text': fresh['text']});
      expect(saved.applied, isTrue, reason: saved.code);
      store.closeAgentTurn(creating);
      final before = store.cards();
      final turn = begin(original, [actualCard(saved.targetId!)]);
      final input = <String, Object?>{
        'text': '我偏爱无糖的咖啡',
        if (withReference) 'references': [saved.targetId],
      };
      final restored = call(turn, 'restore-without-proof', 'remember', input);
      expect(restored.applied, isFalse, reason: 'a paraphrase still needs nonempty direct evidence');
      expect(restored.code, 'source_not_in_turn');
      expect(store.cards(), before);
      final replayed = call(turn, 'restore-without-proof', 'remember', input);
      expect(replayed.replayed, isTrue);
      expect(replayed.code, restored.code);
      expect(store.cards(), before);

      final referenced = call(turn, 'remember-from-valid-reference', 'remember', {
        'text': '我周末喜欢去山里走走', 'sources': <String>[], 'references': [saved.targetId],
      });
      expect(referenced.applied, isTrue, reason: 'a valid reference alone remains a complete proof');
      store.closeAgentTurn(turn);
      expect(store.messages().singleWhere((row) => row['id'] == original['id'])['text'], forgottenText);
    });
  }

  test('editing another fact preserves a local exclusion and its earlier confirmation boundary', () {
    const forgottenText = '我喝咖啡不加糖。';
    const oldInterest = '我开始学长笛。';
    const newInterest = '我改成学小提琴。';
    final target = seed(forgottenText);
    final mixed = say('mixed-pending', '$forgottenText$oldInterest');
    store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
    final fresh = say('later-confirmation', forgottenText);
    final edited = store.editMessage(
      id: mixed['id']! as String, expectedSourceRev: 1, text: '$forgottenText$newInterest',
    );
    expect(edited['first_seq'], mixed['first_seq']);
    expect(edited['event_seq']! as int, greaterThan(fresh['event_seq']! as int));
    reopen();

    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    )!;
    final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
    final projected = (extracting['sources'] as List<MemoryRow>)
        .singleWhere((source) => source['id'] == mixed['id']);
    expect(projected['text'], newInterest);
    expect(projected['source_rev'], 2);
    final turn = extracting['id']! as String;
    final denied = call(turn, 'restore-from-edited-source', 'remember', {
      'text': forgottenText, 'source': mixed['id'],
    });
    expect(denied.applied, isFalse);
    expect(denied.code, 'source_fact_forgotten');
    final kept = call(turn, 'remember-new-interest', 'remember', {
      'text': newInterest, 'source': mixed['id'],
    });
    expect(kept.applied, isTrue, reason: kept.code);
    final reaffirmed = call(turn, 'remember-later-confirmation', 'remember', {
      'text': forgottenText, 'sources': [mixed['id'], fresh['id']],
    });
    expect(reaffirmed.applied, isTrue,
        reason: 'confirmation after forgetting remains new even when it predates the unrelated edit');
    expect((actualCard(reaffirmed.targetId!)['evidence'] as List).cast<MemoryRow>()
        .map((proof) => proof['message_id']), contains(fresh['id']));
    store.finishAgentMaintenance(turnId: turn, complete: true);
    expect(store.messages().singleWhere((row) => row['id'] == mixed['id'])['text'], '$forgottenText$newInterest');
    expect(store.cards().map((card) => card['text']), unorderedEquals([newInterest, forgottenText]));
  });

  test('literal withdrawal finds an overlapping occurrence after a rejected word boundary', () {
    final target = seed('AB-AB');
    const text = 'XAB-AB-AB，我开始学长笛。';
    final mixed = say('overlapping-original', text);
    store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
    reopen();
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
    final source = batch.sources.singleWhere((row) => row['id'] == mixed['id']);
    expect(source['quote_parts'], ['XAB-', '，我开始学长笛。']);
    expect(source['text'], 'XAB-\n，我开始学长笛。');
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    )!;
    final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
    final turn = extracting['id']! as String;
    final kept = call(turn, 'remember-flute', 'remember', {'text': '我开始学长笛', 'source': mixed['id']});
    expect(kept.applied, isTrue, reason: kept.code);
    for (final proof in (actualCard(kept.targetId!)['evidence'] as List).cast<MemoryRow>()) {
      expect(text.contains(proof['quote']! as String), isTrue);
      expect(proof['quote'], isNot(contains('AB-AB')));
    }
    store.finishAgentMaintenance(turnId: turn, complete: true);
    expect(store.messages().single['text'], text);
  });

  for (final (integer, fraction, hasLiteral) in [
    ('1', '5', false), ('1', '5', true), ('１', '５', false), ('١', '٥', true), ('𝟙', '𝟝', true),
  ]) {
    final number = '$integer.$fraction';
    test('terminal-dot withdrawal preserves a decimal before a later literal (literal: $hasLiteral, $number)', () {
      final target = seed('费率是 $integer.');
      final text = hasLiteral ? '费率是 $number；费率是 $integer. 我开始学长笛。' : '费率是 $number，我开始学长笛。';
      final mixed = say('decimal-original', text);
      store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
      expect(store.messages().single['extraction_state'], 'pending');
      reopen();
      final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
      final source = batch.sources.singleWhere((row) => row['id'] == mixed['id']);
      expect(source['text'], hasLiteral ? '费率是 $number；\n我开始学长笛。' : text);
      if (hasLiteral) expect(source['quote_parts'], ['费率是 $number；', '我开始学长笛。']);
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      )!;
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      final turn = extracting['id']! as String;
      final kept = call(turn, 'remember-decimal', 'remember', {'text': '费率是 $number', 'source': mixed['id']});
      expect(kept.applied, isTrue, reason: kept.code);
      expect(actualCard(kept.targetId!)['evidence'], isNotEmpty);
      for (final proof in (actualCard(kept.targetId!)['evidence'] as List).cast<MemoryRow>()) {
        expect(text.contains(proof['quote']! as String), isTrue);
      }
      store.finishAgentMaintenance(turnId: turn, complete: true);
      expect(store.messages().single['text'], text);
    });
  }

  for (final (shorter, longer) in [
    for (final (integer, separator, fraction) in [('１', '．', '５'), ('١', '٫', '٥')])
      for (final suffix in ['', separator]) ('版本是 $integer$suffix', '版本是 $integer$separator$fraction'),
    ('车次是 １８', '车次是 １８７'),
    ('１７路车站', '１１７路车站'),
    ('费率是 1.5', '费率是 1.5７'),
    ('𝟙𝟠路车站', '𝟟𝟙𝟠路车站'),
    ('车次是 18', '车次是 187'),
    ('5元', '1.5元'),
    ('．５元', '１．５元'),
    ('٥元', '١٫٥元'),
  ]) {
    test('withdrawing "$shorter" preserves the distinct number in "$longer"', () {
      final target = seed(shorter);
      final text = '$longer；$shorter，周末去爬山。';
      say('mixed-version', text);
      store.deleteCard(id: target['id']! as String, expectedRowRev: target['row_rev']! as int);
      reopen();
      final source = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!.sources.single;
      expect(source['quote_parts'], ['$longer；', '，周末去爬山。']);
      expect(store.messages().single['text'], text);
    });
  }

  for (final equivalent in [false, true]) {
    test('a ${equivalent ? "formatting" : "changed"} edit keeps the forgotten part out of retained pending facts', () {
      const forgottenText = '我喝咖啡不加糖';
      final original = say('original', '$forgottenText。');
      final creating = begin(original);
      final remembered = call(creating, 'remember-original', 'remember', {'text': forgottenText});
      expect(remembered.applied, isTrue, reason: remembered.code);
      store.closeAgentTurn(creating);
      final target = actualCard(remembered.targetId!);
      final mixed = say('mixed-pending', '$forgottenText。我开始学长笛。');
      store.deleteCard(id: remembered.targetId!, expectedRowRev: target['row_rev']! as int);
      final newFact = equivalent ? '我开始学长笛。' : '我改成学小提琴。';
      const changedPreference = '我现在改喝加糖咖啡。';
      final editedText = equivalent ? '${mixed['text']} ' : '$changedPreference$newFact';
      final edited = store.editMessage(id: mixed['id']! as String, expectedSourceRev: 1, text: editedText);
      expect(edited['source_rev'], 2);
      expect(store.messages().singleWhere((row) => row['id'] == mixed['id'])['extraction_state'], 'pending');
      reopen();
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      )!;
      expect(claim['source_revisions'], {mixed['id']: 2});
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      final source = (extracting['sources'] as List<MemoryRow>).single;
      expect(source['text'], allOf(contains(newFact), isNot(contains(forgottenText))));
      final turn = extracting['id']! as String;
      if (equivalent) {
        expect(call(turn, 'recreate-forgotten', 'remember', {
          'text': forgottenText, 'source': mixed['id'],
        }).applied, isFalse);
      } else {
        expect(source['text'], contains(changedPreference));
        final changed = call(turn, 'remember-changed-preference', 'remember', {
          'text': changedPreference, 'source': mixed['id'],
        });
        expect(changed.applied, isTrue, reason: changed.code);
      }
      final kept = call(turn, 'remember-edited-fact', 'remember', {'text': newFact, 'source': mixed['id']});
      expect(kept.applied, isTrue, reason: kept.code);
      store.finishAgentMaintenance(turnId: turn, complete: true);
      expect(store.cards().map((row) => row['text']), unorderedEquals([
        newFact, if (!equivalent) changedPreference,
      ]));
      expect(store.messages().singleWhere((row) => row['id'] == mixed['id'])['text'], editedText);

      final reaffirming = begin(say('new-confirmation', '$forgottenText。'));
      final fresh = call(reaffirming, 'remember-new-confirmation', 'remember', {'text': forgottenText});
      expect(fresh.applied, isTrue, reason: 'a later original is outside the old source withdrawal');
      store.closeAgentTurn(reaffirming);
    });
  }

  test('structured extraction keeps a fresh fact but cannot reuse its quote for a forgotten fact', () {
    const forgottenText = '我喝咖啡不加糖';
    const newFact = '我开始学长笛。';
    const secondFact = '周末我会去爬山。';
    final original = say('original', '$forgottenText。');
    final creating = begin(original);
    final remembered = call(creating, 'remember-original', 'remember', {'text': '$forgottenText。'});
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.closeAgentTurn(creating);
    final target = actualCard(remembered.targetId!);
    final mixed = say('mixed-pending', '$newFact$forgottenText。$secondFact');
    store.deleteCard(id: remembered.targetId!, expectedRowRev: target['row_rev']! as int);
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length);
    expect(batch, isNotNull, reason: 'the independent new fact still needs extraction');
    final current = batch!;
    expect(() => parseExtractionProposal(jsonEncode({
      'schema_version': 2, 'batch_id': current.id,
      'covered_message_ids': [for (final source in current.sources) source['id']],
      'completion': 'complete',
      'operations': [{
        'op': 'create', 'kind': 'fact', 'text': '$newFact$secondFact',
        'evidence': [{'message_id': mixed['id'], 'quote': current.sources.single['text']}],
      }],
    }), current), throwsFormatException, reason: 'a display join across a removed clause is not an original quote');
    final proposal = parseExtractionProposal(jsonEncode({
      'schema_version': 2, 'batch_id': current.id,
      'covered_message_ids': [for (final source in current.sources) source['id']],
      'completion': 'complete',
      'operations': [
        for (final text in [newFact, secondFact, forgottenText, '$forgottenText！']) {
          'op': 'create', 'kind': 'fact', 'text': text,
          'evidence': [{'message_id': mixed['id'], 'quote': text == secondFact ? secondFact : newFact}],
        },
      ],
    }), current);
    expect(store.commitExtraction(current, proposal), isTrue);
    expect(store.cards().map((row) => row['text']), unorderedEquals([newFact, secondFact]));
    expect(store.messages().singleWhere((row) => row['id'] == mixed['id'])['extraction_state'], 'done');
  });

  for (final (forgottenBody, gap) in [
    ('版本是 1.5', ''), ('版本是 1.5', ' '), ('版本是 ١.٥', ''), ('版本是 𝟙.𝟝', ' '),
  ]) {
    final cardText = '$forgottenBody$gap。';
    test('punctuation-equivalent decimal facts stay excluded from maintenance sources across reopen ($cardText)', () {
      const firstFact = '我开始学长笛';
      const secondFact = '周末我会去爬山';
      // The mixed clause omits the card's terminal punctuation. Keep the decimal intact.
      final mixedText = '$firstFact，$forgottenBody，$secondFact。';
      final original = say('decimal-original', cardText);
      final creating = begin(original);
      final remembered = call(creating, 'remember-decimal', 'remember', {'text': cardText});
      expect(remembered.applied, isTrue, reason: remembered.code);
      store.closeAgentTurn(creating);
      final target = actualCard(remembered.targetId!);
      expect(target['text'], cardText);
      final mixed = say('decimal-mixed', mixedText);
      store.deleteCard(id: remembered.targetId!, expectedRowRev: target['row_rev']! as int);
      expect(store.cards(), isEmpty);
      expect(store.messages().singleWhere((row) => row['id'] == mixed['id']), allOf(
        containsPair('text', mixedText),
        containsPair('source_rev', 1),
        containsPair('extraction_state', 'pending'),
      ));

      final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length);
      expect(batch, isNotNull, reason: 'the two independent facts still need extraction');
      final beforeReopen = batch!.sources.singleWhere((source) => source['id'] == mixed['id']);
      expect(beforeReopen['text'], allOf(
        contains(firstFact), contains(secondFact), isNot(contains(forgottenBody)),
      ));
      final quotes = (beforeReopen['quote_parts']! as List).cast<String>();
      expect(quotes, hasLength(2));
      for (final quote in quotes) {
        expect(mixedText.contains(quote), isTrue);
        expect(quote, isNot(contains(forgottenBody)));
      }

      reopen();
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      );
      expect(claim, isNotNull);
      expect(claim!['source_revisions'], containsPair(mixed['id'], 1));
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      final turn = extracting['id']! as String;
      final projected = (extracting['sources'] as List<MemoryRow>)
          .singleWhere((source) => source['id'] == mixed['id']);
      expect(projected['text'], beforeReopen['text']);
      expect(projected.containsKey('quote_parts'), isFalse,
          reason: 'maintenance sends projected text once; contiguous proof quotes remain local');
      final restored = call(turn, 'restore-decimal', 'remember', {
        'text': cardText, 'source': mixed['id'],
      });
      expect(restored.applied, isFalse);
      expect(store.cards(), isEmpty);
      for (final fact in [firstFact, secondFact]) {
        final kept = call(turn, 'remember-$fact', 'remember', {'text': fact, 'source': mixed['id']});
        expect(kept.applied, isTrue, reason: kept.code);
        final replayed = call(turn, 'remember-$fact', 'remember', {'text': fact, 'source': mixed['id']});
        expect(replayed.replayed, isTrue);
        expect(replayed.targetId, kept.targetId);
      }
      store.finishAgentMaintenance(turnId: turn, complete: true);
      reopen();
      expect(store.cards().map((card) => card['text']), unorderedEquals([firstFact, secondFact]));
      for (final card in store.cards()) {
        expect(card['eligible'], isTrue);
        expect(card['evidence'], isNotEmpty);
        for (final proof in (card['evidence'] as List).cast<MemoryRow>()) {
          final quote = proof['quote']! as String;
          expect(proof['message_id'], mixed['id']);
          expect(proof['source_rev'], 1);
          expect(mixedText.contains(quote), isTrue);
          expect(quotes.any((part) => part.contains(quote)), isTrue,
              reason: 'each saved proof stays within one retained original fragment');
          expect(quote, isNot(contains(forgottenBody)));
        }
      }
      expect(store.messages().singleWhere((row) => row['id'] == mixed['id']), allOf(
        containsPair('text', mixedText), containsPair('source_rev', 1), containsPair('extraction_state', 'done'),
      ));
    });

    test('legacy extraction removes a punctuation-equivalent decimal fact without bridging retained quotes ($cardText)', () {
      const firstFact = '我开始学长笛';
      const secondFact = '周末我会去爬山';
      final mixedText = '$firstFact，$forgottenBody，$secondFact。';
      final original = say('decimal-original', cardText);
      final creating = begin(original);
      final remembered = call(creating, 'remember-decimal', 'remember', {'text': cardText});
      expect(remembered.applied, isTrue, reason: remembered.code);
      store.closeAgentTurn(creating);
      final target = actualCard(remembered.targetId!);
      expect(target['text'], cardText);
      final mixed = say('decimal-mixed', mixedText);
      store.deleteCard(id: remembered.targetId!, expectedRowRev: target['row_rev']! as int);
      final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length);
      expect(batch, isNotNull, reason: 'the independent facts must remain available to the legacy lane');
      final current = batch!;
      final projected = current.sources.singleWhere((source) => source['id'] == mixed['id']);
      expect(projected['text'], allOf(
        contains(firstFact), contains(secondFact), isNot(contains(forgottenBody)),
      ));
      final quotes = (projected['quote_parts']! as List).cast<String>();
      expect(quotes, hasLength(2));
      final input = extractionInput(current, processedAtUtc: now);
      final sent = (input['source'] as List).cast<MemoryRow>()
          .singleWhere((source) => source['id'] == mixed['id']);
      expect(sent.containsKey('text'), isFalse);
      expect(sent['quote_parts'], quotes);
      final joined = quotes.join('\n');
      expect(mixedText.contains(joined), isFalse);
      expect(() => parseExtractionProposal(jsonEncode({
        'schema_version': 2, 'batch_id': current.id,
        'covered_message_ids': [for (final source in current.sources) source['id']],
        'completion': 'complete',
        'operations': [{
          'op': 'create', 'kind': 'fact', 'text': '$firstFact；$secondFact',
          'evidence': [{'message_id': mixed['id'], 'quote': joined}],
        }],
      }), current), throwsFormatException, reason: 'a deleted decimal clause still separates its two original quotes');
      final proposal = parseExtractionProposal(jsonEncode({
        'schema_version': 2, 'batch_id': current.id,
        'covered_message_ids': [for (final source in current.sources) source['id']],
        'completion': 'complete',
        'operations': [
          for (final text in [firstFact, secondFact, cardText]) {
            'op': 'create', 'kind': 'fact', 'text': text,
            'evidence': [{'message_id': mixed['id'], 'quote': text == secondFact ? secondFact : firstFact}],
          },
        ],
      }), current);
      expect(store.commitExtraction(current, proposal), isTrue);
      reopen();
      expect(store.cards().map((card) => card['text']), unorderedEquals([firstFact, secondFact]));
      for (final card in store.cards()) {
        expect(card['eligible'], isTrue);
        expect(card['evidence'], isNotEmpty);
        for (final proof in (card['evidence'] as List).cast<MemoryRow>()) {
          final quote = proof['quote']! as String;
          expect(proof['message_id'], mixed['id']);
          expect(proof['source_rev'], 1);
          expect(mixedText.contains(quote), isTrue);
          expect(quotes.any((part) => part.contains(quote)), isTrue);
          expect(quote, isNot(contains(forgottenBody)));
        }
      }
      expect(store.messages().singleWhere((row) => row['id'] == mixed['id']), allOf(
        containsPair('text', mixedText), containsPair('source_rev', 1), containsPair('extraction_state', 'done'),
      ));
    });
  }

  for (final operation in ['reference_only', 'merge']) {
    test('$operation cannot restore a forgotten fact from an independent card sharing its original', () {
      const forgottenText = '我喝咖啡不加糖';
      const firstFact = '我开始学长笛';
      const secondFact = '周末我会去爬山';
      final mixed = say('mixed-original', '$forgottenText。$firstFact。$secondFact。');
      final creating = begin(mixed);
      final forgotten = call(creating, 'remember-preference', 'remember', {'text': forgottenText});
      final first = call(creating, 'remember-flute', 'remember', {'text': firstFact});
      final second = call(creating, 'remember-hiking', 'remember', {'text': secondFact});
      for (final result in [forgotten, first, second]) {
        expect(result.applied, isTrue, reason: result.code);
      }
      store.closeAgentTurn(creating);
      final target = actualCard(forgotten.targetId!);
      store.deleteCard(id: forgotten.targetId!, expectedRowRev: target['row_rev']! as int);
      expect(store.cards().map((row) => row['text']), unorderedEquals([firstFact, secondFact]));
      reopen();
      final before = store.cards();
      final consolidating = begin(say('consolidate', '请整理剩下的兴趣手记。'), before);
      final result = operation == 'reference_only'
          ? call(consolidating, 'restore-from-reference', 'remember', {
              'text': forgottenText, 'references': [first.targetId], 'sources': <String>[],
            })
          : call(consolidating, 'restore-through-merge', 'merge', {
              'card': first.targetId, 'from': [second.targetId], 'text': forgottenText,
            });
      expect(result.applied, isFalse, reason: 'the shared original excludes this literal through every write path');
      expect(store.cards(), before, reason: 'reject the rewrite before changing either independent card');
      store.closeAgentTurn(consolidating);
      final reaffirming = begin(say('new-confirmation', '$forgottenText。'), [actualCard(first.targetId!)]);
      final fresh = call(reaffirming, 'remember-new-confirmation', 'remember', {
        'text': forgottenText, 'references': [first.targetId],
      });
      expect(fresh.applied, isTrue, reason: 'a fresh explicit original can support the fact alongside the old reference');
      expect((actualCard(fresh.targetId!)['evidence'] as List).cast<MemoryRow>().single['message_id'], 'new-confirmation');
      store.closeAgentTurn(reaffirming);
    });
  }

  for (final mixedText in ['我喝咖啡不加糖还喜欢爬山。', '我喜欢爬山而且我喝咖啡不加糖。']) {
    test('literal withdrawal keeps an adjoining new fact without punctuation ($mixedText)', () {
      const forgottenText = '我喝咖啡不加糖';
      final mixed = say('mixed-original', mixedText);
      final creating = begin(mixed);
      final remembered = call(creating, 'remember-preference', 'remember', {'text': forgottenText});
      expect(remembered.applied, isTrue, reason: remembered.code);
      store.closeAgentTurn(creating);
      final target = actualCard(remembered.targetId!);
      store.deleteCard(id: remembered.targetId!, expectedRowRev: target['row_rev']! as int);
      expect(store.messages().single['extraction_state'], 'pending');
      reopen();
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      )!;
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      final source = (extracting['sources'] as List<MemoryRow>).single;
      expect(source['text'], allOf(contains('喜欢爬山'), isNot(contains(forgottenText))));
      final turn = extracting['id']! as String;
      expect(call(turn, 'recreate-preference', 'remember', {
        'text': forgottenText, 'source': mixed['id'],
      }).applied, isFalse);
      final fresh = call(turn, 'remember-hiking', 'remember', {'text': '我喜欢爬山', 'source': mixed['id']});
      expect(fresh.applied, isTrue, reason: fresh.code);
      for (final proof in (actualCard(fresh.targetId!)['evidence'] as List).cast<MemoryRow>()) {
        expect(mixedText.contains(proof['quote'] as String), isTrue);
        expect(proof['quote'], isNot(contains(forgottenText)));
      }
      store.finishAgentMaintenance(turnId: turn, complete: true);
      expect(store.cards().single['text'], '我喜欢爬山');
      expect(store.messages().single['text'], mixedText);
    });
  }

  for (final operation in ['reference_only', 'merge']) {
    test('$operation cannot use an older completed source to cancel a local withdrawal', () {
      const forgottenText = '我喝咖啡不加糖';
      final old = say('older-completed', '$forgottenText。我以前学过画画。');
      final earlier = begin(old);
      final drawing = call(earlier, 'remember-drawing', 'remember', {'text': '我以前学过画画'});
      expect(drawing.applied, isTrue, reason: drawing.code);
      store.closeAgentTurn(earlier);
      final completed = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
      expect(store.commitExtraction(completed, parseExtractionProposal(jsonEncode({
        'schema_version': 2, 'batch_id': completed.id,
        'covered_message_ids': [old['id']], 'completion': 'complete', 'operations': <Object?>[],
      }), completed)), isTrue);
      expect(store.messages().single['extraction_state'], 'done');
      final mixed = say('pending-original', '$forgottenText。我开始学长笛。');
      final creating = begin(mixed);
      final forgotten = call(creating, 'remember-preference', 'remember', {'text': forgottenText});
      final flute = call(creating, 'remember-flute', 'remember', {'text': '我开始学长笛'});
      expect(forgotten.applied, isTrue, reason: forgotten.code);
      expect(flute.applied, isTrue, reason: flute.code);
      store.closeAgentTurn(creating);
      store.deleteCard(id: forgotten.targetId!, expectedRowRev: actualCard(forgotten.targetId!)['row_rev']! as int);
      final before = store.cards();
      final consolidating = begin(say('consolidate', '整理现有的兴趣手记。'), before);
      final result = operation == 'reference_only'
          ? call(consolidating, 'recreate-preference', 'remember', {
              'text': forgottenText, 'references': [drawing.targetId, flute.targetId], 'sources': <String>[],
            })
          : call(consolidating, 'recreate-preference', 'merge', {
              'card': flute.targetId, 'from': [drawing.targetId], 'text': forgottenText,
            });
      expect(result.applied, isFalse, reason: 'the unmasked original predates the withdrawal');
      expect(store.cards(), before);
      store.closeAgentTurn(consolidating);

      final edited = store.editMessage(
        id: old['id']! as String, expectedSourceRev: 1, text: '${old['text']}我现在还学陶艺。',
      );
      expect(edited['first_seq'], old['first_seq']);
      final reaffirming = begin(edited, [actualCard(flute.targetId!)]);
      final fresh = call(reaffirming, 'remember-new-revision', 'remember', {
        'text': forgottenText, 'references': [flute.targetId],
      });
      expect(fresh.applied, isTrue, reason: 'the current revision is newer even when its first message sequence is old');
      expect((actualCard(fresh.targetId!)['evidence'] as List).cast<MemoryRow>().single['source_rev'], 2);
      store.closeAgentTurn(reaffirming);
    });
  }

  for (final reverse in [false, true]) {
    test('a grouped rewrite checks the planned parent new proof after forgetting (reverse: $reverse)', () {
      const forgottenText = '我喝咖啡不加糖';
      final mixed = say('mixed-original', '$forgottenText。我开始学长笛。周末我会去爬山。');
      final creating = begin(mixed);
      final forgotten = call(creating, 'remember-preference', 'remember', {'text': forgottenText});
      final parent = call(creating, 'remember-parent', 'remember', {'text': '我开始学长笛'});
      final child = call(creating, 'remember-child', 'remember', {
        'text': '学长笛之外周末也会爬山', 'references': [parent.targetId],
      });
      for (final result in [forgotten, parent, child]) {
        expect(result.applied, isTrue, reason: result.code);
      }
      store.closeAgentTurn(creating);
      store.deleteCard(id: forgotten.targetId!, expectedRowRev: actualCard(forgotten.targetId!)['row_rev']! as int);
      final fresh = say('new-confirmation', '$forgottenText。这条偏好现在可以重新记下。');
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      )!;
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      grantMaintenance(extracting);
      final turn = extracting['id']! as String;
      List<MemoryRow> changes(String source) {
        final values = <MemoryRow>[
          {'card': parent.targetId, 'text': forgottenText, 'source': source},
          {
            'card': child.targetId, 'text': '$forgottenText，这条偏好已经重新确认',
            'sources': <String>[], 'references': [parent.targetId],
          },
        ];
        return reverse ? values.reversed.toList() : values;
      }
      final before = store.cards();
      final old = call(turn, 'old-proof-group', 'revise', {'changes': changes(mixed['id']! as String)});
      expect(old.applied, isFalse);
      expect(old.code, 'source_fact_forgotten');
      expect(store.cards(), before);
      final input = {'changes': changes(fresh['id']! as String)};
      final renewed = call(turn, 'fresh-proof-group', 'revise', input);
      expect(renewed.applied, isTrue, reason: 'the child inherits the same plan\'s genuinely new parent proof');
      expect(renewed.changedCardIds, unorderedEquals([parent.targetId, child.targetId]));
      final parentAfter = actualCard(parent.targetId!);
      final childAfter = actualCard(child.targetId!);
      expect((parentAfter['evidence'] as List).cast<MemoryRow>().single['message_id'], fresh['id']);
      expect(childAfter['evidence'], isEmpty);
      expect(childAfter['current_basis_seq'], fresh['first_seq']);
      expect(store.memoryRetrievalCandidates(characterId: null).map((row) => row['id']),
          containsAll([parent.targetId, child.targetId]));
      expect(call(turn, 'fresh-proof-group', 'revise', input).replayed, isTrue);
      expect(actualCard(parent.targetId!)['row_rev'], parentAfter['row_rev']);
      expect(actualCard(child.targetId!)['row_rev'], childAfter['row_rev']);
      store.finishAgentMaintenance(turnId: turn, complete: true);
    });
  }

  for (final fresh in [false, true]) {
    test('a merge update checks the final target proof after forgetting (fresh: $fresh)', () {
      const forgottenText = '我喝咖啡不加糖';
      final mixed = say('mixed-original', '$forgottenText。我开始学长笛，现在的爱好是长笛练习。');
      final creating = begin(mixed);
      final forgotten = call(creating, 'remember-preference', 'remember', {'text': forgottenText});
      final target = call(creating, 'remember-target', 'remember', {'text': '我开始学长笛'});
      expect(forgotten.applied, isTrue, reason: forgotten.code);
      expect(target.applied, isTrue, reason: target.code);
      late String from;
      if (!fresh) {
        final earlier = call(creating, 'remember-from', 'remember', {'text': '现在的爱好是长笛练习'});
        expect(earlier.applied, isTrue, reason: earlier.code);
        from = earlier.targetId!;
      }
      store.closeAgentTurn(creating);
      final dependentTurn = begin(say('dependent-original', '长笛是我最近开始的兴趣。'), [actualCard(target.targetId!)]);
      final dependent = call(dependentTurn, 'remember-dependent', 'remember', {
        'text': '我最近开始学长笛', 'references': [target.targetId],
      });
      expect(dependent.applied, isTrue, reason: dependent.code);
      store.closeAgentTurn(dependentTurn);
      store.deleteCard(id: forgotten.targetId!, expectedRowRev: actualCard(forgotten.targetId!)['row_rev']! as int);
      MemoryRow proofSource = mixed;
      if (fresh) {
        proofSource = say('new-confirmation', '$forgottenText。我仍把长笛作为新爱好。');
        final renewed = begin(proofSource);
        final later = call(renewed, 'remember-from', 'remember', {'text': '长笛仍是我的新爱好'});
        expect(later.applied, isTrue, reason: later.code);
        from = later.targetId!;
        store.closeAgentTurn(renewed);
      }
      final before = store.cards();
      final merging = begin(say('merge-command', '合并两条长笛手记，并按原话整理关联的手记。'), before);
      final input = {
        'card': target.targetId, 'from': [from],
        'updates': [{
          'card': dependent.targetId, 'text': '$forgottenText，这条偏好已经重新确认',
          'sources': <String>[], 'references': [target.targetId],
        }],
      };
      final merged = call(merging, 'merge-proof', 'merge', input);
      if (!fresh) {
        expect(merged.applied, isFalse);
        expect(merged.code, 'source_fact_forgotten');
        expect(store.cards(), before);
      } else {
        expect(merged.applied, isTrue, reason: 'the dependent inherits the merged target\'s genuinely new proof');
        expect(merged.changedCardIds, unorderedEquals([target.targetId, from, dependent.targetId]));
        final targetAfter = actualCard(target.targetId!);
        final dependentAfter = actualCard(dependent.targetId!);
        expect((targetAfter['evidence'] as List).cast<MemoryRow>().map((proof) => proof['message_id']),
            contains(proofSource['id']));
        expect(dependentAfter['evidence'], isEmpty);
        expect(dependentAfter['current_basis_seq'], proofSource['first_seq']);
        expect(store.cards().map((row) => row['id']), unorderedEquals([target.targetId, dependent.targetId]));
        expect(store.memoryRetrievalCandidates(characterId: null).map((row) => row['id']),
            contains(dependent.targetId));
        expect(call(merging, 'merge-proof', 'merge', input).replayed, isTrue);
        expect(actualCard(target.targetId!)['row_rev'], targetAfter['row_rev']);
        expect(actualCard(dependent.targetId!)['row_rev'], dependentAfter['row_rev']);
      }
      store.closeAgentTurn(merging);
    });
  }

  for (final removeNewProof in [false, true]) {
    test('a merged target uses its updated ancestor final proof (remove new proof: $removeNewProof)', () {
      const forgottenText = '我喝咖啡不加糖';
      final mixed = say('mixed-original', '$forgottenText。我开始学长笛。');
      final creating = begin(mixed);
      final forgotten = call(creating, 'remember-preference', 'remember', {'text': forgottenText});
      final parent = call(creating, 'remember-parent', 'remember', {'text': '我开始学长笛'});
      final target = call(creating, 'remember-target', 'remember', {
        'text': '长笛是我新开始的兴趣', 'references': [parent.targetId],
      });
      for (final result in [forgotten, parent, target]) {
        expect(result.applied, isTrue, reason: result.code);
      }
      store.closeAgentTurn(creating);
      final other = begin(say('other-original', '$forgottenText。我也会练习长笛。'));
      final from = call(other, 'remember-from', 'remember', {'text': '我也会练习长笛'});
      expect(from.applied, isTrue, reason: from.code);
      store.closeAgentTurn(other);
      store.deleteCard(id: forgotten.targetId!, expectedRowRev: actualCard(forgotten.targetId!)['row_rev']! as int);
      final fresh = say('new-confirmation', '$forgottenText。我仍在学长笛。');
      if (removeNewProof) {
        final reaffirming = begin(fresh, [actualCard(parent.targetId!), actualCard(target.targetId!)]);
        final renewed = call(reaffirming, 'renew-parent-proof', 'revise', {
          'changes': [
            {'card': parent.targetId, 'text': '我仍在学长笛'},
            {
              'card': target.targetId, 'text': '长笛是我新开始的兴趣',
              'sources': <String>[], 'references': [parent.targetId],
            },
          ],
        });
        expect(renewed.applied, isTrue, reason: renewed.code);
        store.closeAgentTurn(reaffirming);
      }
      final source = removeNewProof ? say('later-source', '我今天继续练习长笛。') : fresh;
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      )!;
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      grantMaintenance(extracting);
      final turn = extracting['id']! as String;
      final before = store.cards();
      final input = {
        'card': target.targetId, 'from': [from.targetId], 'text': forgottenText,
        'updates': [{
          'card': parent.targetId, 'text': '我继续练习长笛', 'source': source['id'],
        }],
      };
      final merged = call(turn, 'merge-updated-ancestor', 'merge', input);
      if (removeNewProof) {
        expect(merged.applied, isFalse, reason: 'a proof removed by this plan cannot authorize the merged body');
        expect(merged.code, 'source_fact_forgotten');
        expect(store.cards(), before);
      } else {
        expect(merged.applied, isTrue, reason: 'the target inherits the updated ancestor\'s final proof');
        expect(merged.changedCardIds, unorderedEquals([target.targetId, from.targetId, parent.targetId]));
        final parentAfter = actualCard(parent.targetId!);
        final targetAfter = actualCard(target.targetId!);
        expect((parentAfter['evidence'] as List).cast<MemoryRow>().single['message_id'], fresh['id']);
        expect(targetAfter['current_basis_seq'], fresh['first_seq']);
        expect(store.memoryRetrievalCandidates(characterId: null).map((row) => row['id']),
            containsAll([parent.targetId, target.targetId]));
        expect(call(turn, 'merge-updated-ancestor', 'merge', input).replayed, isTrue);
        expect(actualCard(parent.targetId!)['row_rev'], parentAfter['row_rev']);
        expect(actualCard(target.targetId!)['row_rev'], targetAfter['row_rev']);
      }
      store.finishAgentMaintenance(turnId: turn, complete: true);
    });
  }

  for (final survivingProof in ['none', 'or', 'and']) {
    test('a raw source refresh checks complete surviving proofs before rewriting (survivor: $survivingProof)', () {
      const forgottenText = '我喝咖啡不加糖';
      const parentText = '我开始学长笛';
      final original = say('old-original', '$forgottenText。$parentText。周末我会去爬山。');
      final creating = begin(original);
      final forgotten = call(creating, 'old-fact', 'remember', {'text': forgottenText});
      final parent = call(creating, 'parent', 'remember', {'text': parentText});
      final child = call(creating, 'child', 'remember', {'text': '周末我会去爬山'});
      for (final result in [forgotten, parent, child]) {
        expect(result.applied, isTrue, reason: result.code);
      }
      store.closeAgentTurn(creating);
      store.deleteCard(id: forgotten.targetId!, expectedRowRev: actualCard(forgotten.targetId!)['row_rev']! as int);

      final erased = say('new-but-erased', '$forgottenText。$parentText。我开始集邮。');
      final nextTurn = begin(erased);
      final root = call(nextTurn, 'erase-root', 'remember', {'text': '我开始集邮'});
      expect(root.applied, isTrue, reason: root.code);
      final fromIds = <String>[];
      if (survivingProof != 'and') {
        final duplicate = call(nextTurn, 'duplicate', 'remember', {'text': parentText});
        expect(duplicate.applied, isTrue, reason: duplicate.code);
        fromIds.add(duplicate.targetId!);
      }
      store.closeAgentTurn(nextTurn);
      MemoryRow? fresh;
      if (survivingProof != 'none') {
        fresh = say('new-survivor', '$forgottenText。$parentText。');
        if (survivingProof == 'or') {
          final renewing = begin(fresh);
          final duplicate = call(renewing, 'independent-duplicate', 'remember', {'text': parentText});
          expect(duplicate.applied, isTrue, reason: duplicate.code);
          fromIds.add(duplicate.targetId!);
          store.closeAgentTurn(renewing);
        } else {
          final claim = store.nextAgentMaintenance(
            kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
          )!;
          final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
          final duplicate = call(extracting['id']! as String, 'combined-duplicate', 'remember', {
            'text': parentText, 'sources': [erased['id'], fresh['id']],
          });
          expect(duplicate.applied, isTrue, reason: duplicate.code);
          fromIds.add(duplicate.targetId!);
          store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
        }
      }
      final merging = begin(say('merge-command', '长笛的几条手记是同一件事。'), [
        actualCard(parent.targetId!), for (final id in fromIds) actualCard(id),
      ]);
      final merged = call(merging, 'merge-parent', 'merge', {'card': parent.targetId, 'from': fromIds});
      expect(merged.applied, isTrue, reason: merged.code);
      store.closeAgentTurn(merging);
      final parentBefore = actualCard(parent.targetId!);
      final childBefore = actualCard(child.targetId!);
      final proof = (parentBefore['evidence'] as List).cast<MemoryRow>();
      expect(proof.map((row) => row['support_group']).toSet(), hasLength(survivingProof == 'or' ? 3 : 2));
      final erasedGroup = proof.singleWhere((row) => row['message_id'] == erased['id'])['support_group'];
      expect(proof.where((row) => row['support_group'] == erasedGroup).map((row) => row['message_id']),
          unorderedEquals([erased['id'], if (survivingProof == 'and') fresh!['id']]));
      expect(childBefore['current_basis_seq'], original['first_seq']);
      expect((childBefore['evidence'] as List).single, containsPair('message_id', original['id']));

      final deleting = begin(say('delete-command', '忘掉集邮并删除对应原话，重新整理另一条手记。'), [
        parentBefore, childBefore, actualCard(root.targetId!),
      ]);
      final beforeCards = store.cards(), beforeMessages = store.messages(), beforeArchive = store.archive;
      final input = {
        'card': root.targetId, 'deleteChat': true,
        'changes': [
          {'card': root.targetId, 'forget': true},
          {'card': child.targetId, 'text': forgottenText, 'sources': <String>[], 'references': [parent.targetId]},
        ],
      };
      final proposed = call(deleting, 'forget-and-rewrite', 'forget', input);
      if (survivingProof != 'or') {
        expect(proposed.applied, isFalse,
            reason: 'a removed proof or one member of its withdrawn AND group cannot restore the old fact');
        expect(proposed.code, 'source_fact_forgotten');
        expect(store.pendingRawErase(characterId: null), isNull);
        expect(store.cards(), beforeCards);
        expect(store.messages(), beforeMessages);
        expect(store.archive, beforeArchive);
      } else {
        final survivor = fresh!;
        expect(proposed.applied, isTrue, reason: proposed.code);
        expect(proposed.changedCardIds, unorderedEquals([root.targetId, child.targetId]));
        expect(proposed.rawEraseState, 'pending');
        expect(actualCard(parent.targetId!), parentBefore);
        expect(_captured(store, erased), erased);
        final pending = proposed.pendingRawEraseId!;
        expect(store.markRawEraseOffered(pending, characterId: null).state, 'awaiting');
        final confirmed = store.confirmRawErase(pending, characterId: null);
        expect(confirmed.state, 'confirmed');
        expect(confirmed.changedCardIds, unorderedEquals([parent.targetId, child.targetId]));
        expect(store.messages().any((row) => row['id'] == erased['id']), isFalse);
        expect(_captured(store, survivor), survivor);
        final parentAfter = actualCard(parent.targetId!);
        final childAfter = actualCard(child.targetId!);
        expect((parentAfter['evidence'] as List).cast<MemoryRow>().map((row) => row['message_id']),
            unorderedEquals([original['id'], survivor['id']]));
        expect(childAfter['text'], forgottenText);
        expect(childAfter['evidence'], isEmpty);
        expect(childAfter['current_basis_seq'], survivor['first_seq']);
        expect(store.memoryRetrievalCandidates(characterId: null).map((row) => row['id']),
            containsAll([parent.targetId, child.targetId]));
        expect(store.confirmRawErase(pending, characterId: null).changedCardIds, isEmpty);
        expect(call(deleting, 'forget-and-rewrite', 'forget', input).replayed, isTrue);
        expect(actualCard(parent.targetId!)['row_rev'], parentAfter['row_rev']);
        expect(actualCard(child.targetId!)['row_rev'], childAfter['row_rev']);
      }
      store.closeAgentTurn(deleting);
    });
  }

  test('repeated retained fragments produce one proof without changing the original', () {
    const forgottenText = '我喝咖啡不加糖';
    const retainedText = '我喜欢爬山';
    final mixed = say('mixed-original', '$retainedText $forgottenText $retainedText');
    final creating = begin(mixed);
    final forgotten = call(creating, 'remember-preference', 'remember', {'text': forgottenText});
    expect(forgotten.applied, isTrue, reason: forgotten.code);
    store.closeAgentTurn(creating);
    store.deleteCard(id: forgotten.targetId!, expectedRowRev: actualCard(forgotten.targetId!)['row_rev']! as int);
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    )!;
    final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
    expect((extracting['sources'] as List<MemoryRow>).single['text'], '$retainedText\n$retainedText');
    final kept = call(extracting['id']! as String, 'remember-hiking', 'remember', {
      'text': retainedText, 'source': mixed['id'],
    });
    expect(kept.applied, isTrue, reason: kept.code);
    final proof = (actualCard(kept.targetId!)['evidence'] as List).cast<MemoryRow>().single;
    expect(proof, allOf(containsPair('message_id', mixed['id']), containsPair('source_rev', 1),
        containsPair('quote', retainedText)));
    store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
    expect(store.messages().single, allOf(
      containsPair('text', mixed['text']), containsPair('extraction_state', 'done'),
    ));
  });

  for (final lane in ['structured', 'agent']) {
    test('$lane can still take a long pending original after removing one fact', () {
      const forgottenText = '我喝咖啡不加糖';
      const newFact = '我会在周末练长笛。';
      final original = say('original', '$forgottenText。');
      final creating = begin(original);
      final forgotten = call(creating, 'remember-preference', 'remember', {'text': forgottenText});
      expect(forgotten.applied, isTrue, reason: forgotten.code);
      store.closeAgentTurn(creating);
      final repetitions = memoryBatchInputTokens ~/ (2 * newFact.length) + 1;
      final mixed = say('long-pending', '$forgottenText。${List.filled(repetitions, newFact).join()}');
      final before = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length);
      expect(before, isNotNull);
      expect(before!.sources.map((row) => row['id']), contains(mixed['id']), reason: 'the original fits before forgetting');
      store.deleteCard(id: forgotten.targetId!, expectedRowRev: actualCard(forgotten.targetId!)['row_rev']! as int);
      if (lane == 'structured') {
        final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length);
        expect(batch, isNotNull, reason: 'removing text must not double the remaining text in the token estimate');
        final current = batch!;
        expect(store.commitExtraction(current, parseExtractionProposal(jsonEncode({
          'schema_version': 2, 'batch_id': current.id,
          'covered_message_ids': [mixed['id']], 'completion': 'complete',
          'operations': [{
            'op': 'create', 'kind': 'fact', 'text': newFact,
            'evidence': [{'message_id': mixed['id'], 'quote': newFact}],
          }],
        }), current)), isTrue);
      } else {
        final claim = store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
        );
        expect(claim, isNotNull, reason: 'the default SDK context budget counts each remaining phrase once');
        final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim!['id']! as String);
        final kept = call(extracting['id']! as String, 'remember-flute', 'remember', {
          'text': newFact, 'source': mixed['id'],
        });
        expect(kept.applied, isTrue, reason: kept.code);
        store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
      }
      expect(store.cards().single['text'], newFact);
      expect(store.messages().singleWhere((row) => row['id'] == mixed['id']), allOf(
        containsPair('text', mixed['text']), containsPair('extraction_state', 'done'),
      ));
    });
  }

  test('schema18 pending originals retain independent facts after upgrade and local forgetting', () {
    const forgottenText = '我喝咖啡不加糖';
    const newFact = '我开始学长笛。';
    final original = say('original', '$forgottenText。');
    final creating = begin(original);
    final remembered = call(creating, 'remember-original', 'remember', {'text': forgottenText});
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.closeAgentTurn(creating);
    final mixed = say('mixed-pending', '$forgottenText，$newFact');
    final beforeCards = store.cards();
    final beforeMessages = store.messages();
    final archiveId = store.archive['id'];
    restoreOldMemorySchema(database, 18);
    reopen();
    expect(store.archive['id'], archiveId);
    expect(store.cards(), beforeCards);
    expect(store.messages(), beforeMessages);
    final target = actualCard(remembered.targetId!);
    store.deleteCard(id: remembered.targetId!, expectedRowRev: target['row_rev']! as int);
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length);
    expect(batch, isNotNull, reason: 'upgraded pending originals use the same partial withdrawal');
    expect(batch!.sources.single['id'], mixed['id']);
    expect(batch.sources.single['text'], allOf(contains(newFact), isNot(contains(forgottenText))));
    expect(database.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('a residual clause stays pending without restoring the forgotten literal', () {
    const forgottenText = '我喝咖啡不加糖';
    final original = say('original', '$forgottenText。');
    final creating = begin(original);
    final remembered = call(creating, 'remember-original', 'remember', {'text': forgottenText});
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.closeAgentTurn(creating);
    final target = actualCard(remembered.targetId!);
    final mixed = say('residual-pending', '$forgottenText，早餐也一样。');
    store.deleteCard(id: remembered.targetId!, expectedRowRev: target['row_rev']! as int);
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    );
    expect(claim, isNotNull, reason: 'the model decides whether the residual clause is worth a card');
    final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim!['id']! as String);
    final source = (extracting['sources'] as List<MemoryRow>).single;
    expect(source['id'], mixed['id']);
    expect(source['text'], allOf(contains('早餐也一样'), isNot(contains(forgottenText))));
    expect(call(extracting['id']! as String, 'recreate-forgotten', 'remember', {
      'text': forgottenText, 'source': mixed['id'],
    }).applied, isFalse);
    store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
    expect(store.cards(), isEmpty);
    expect(store.messages().singleWhere((row) => row['id'] == mixed['id'])['text'], mixed['text']);
  });

  test('disabling screen memory still retires a partially forgotten pending screen line', () {
    final role = character('local:mixed-screen');
    const forgottenText = '我们看过咖啡冲泡演示';
    final screen = sayAs('screen:mixed-pending', '$forgottenText，后来看到长笛演奏。', role, role: 'assistant');
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    )!;
    final creating = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
    final remembered = call(creating['id']! as String, 'remember-screen', 'remember', {
      'collection': 'our_story', 'text': forgottenText, 'source': screen['id'],
    });
    expect(remembered.applied, isTrue, reason: remembered.code);
    final target = actualCard(remembered.targetId!);
    store.deleteCard(id: remembered.targetId!, expectedRowRev: target['row_rev']! as int);
    expect(store.messages().single['extraction_state'], 'pending');
    store.setScreenMemoryEnabled(false);
    expect(store.messages().single, allOf(
      containsPair('text', screen['text']), containsPair('extraction_state', 'skipped'),
      containsPair('extraction_reason', 'screen_memory_disabled'),
    ));
    store.finishAgentMaintenance(turnId: creating['id']! as String, complete: false);
    reopen();
    expect(store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    ), isNull);
    expect(store.cards(), isEmpty);
  });

  test('forgetting a private fact keeps another character literal duplicate pending', () {
    final firstRole = character('first-role');
    final otherRole = character('other-role');
    final original = sayAs('private-original', '我们一起练过长笛。', firstRole);
    final creating = begin(original);
    final remembered = call(creating, 'remember-private', 'remember', {
      'collection': 'our_story', 'text': '我们一起练过长笛',
    });
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.closeAgentTurn(creating);
    final sameRole = sayAs('private-repeat', '我们一起练过长笛。', firstRole);
    final other = sayAs('other-private-repeat', '我们一起练过长笛，那天很开心。', otherRole);
    final target = actualCard(remembered.targetId!);
    store.deleteCard(id: remembered.targetId!, expectedRowRev: target['row_rev']! as int);
    expect(store.messages().singleWhere((row) => row['id'] == sameRole['id'])['extraction_reason'], 'history_cutoff');
    expect(store.messages().singleWhere((row) => row['id'] == other['id']), allOf(
      containsPair('text', other['text']), containsPair('character_id', otherRole),
      containsPair('extraction_state', 'pending'),
    ));
    reopen();
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    );
    expect(claim, isNotNull);
    expect(claim!['source_revisions'], {other['id']: 1});
    final extracting = store.beginAgentMaintenance(
      kind: 'extract', claimId: claim['id']! as String, characterId: otherRole,
    );
    final kept = call(extracting['id']! as String, 'remember-other-private', 'remember', {
      'collection': 'our_story', 'text': '我们一起练过长笛', 'source': other['id'],
    });
    expect(kept.applied, isTrue, reason: kept.code);
    store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
    expect(actualCard(kept.targetId!)['character_id'], otherRole);
    expect(store.messages().singleWhere((row) => row['id'] == other['id'])['extraction_state'], 'done');
  });

  test('refreshing the same fact keeps an unserved repeated sentence available for its independent fact', () {
    final original = say('refresh-original', '我喝咖啡不加糖。');
    final creating = begin(original);
    final remembered = call(creating, 'remember-before-refresh', 'remember', {'text': '我喝咖啡不加糖'});
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.closeAgentTurn(creating);
    final before = actualCard(remembered.targetId!);
    final waiting = say('unserved-before-refresh', '我喝咖啡不加糖，另外我开始学长笛。');
    final confirmed = say('confirmed-again', '我喝咖啡不加糖。');
    final refreshing = begin(confirmed, [before]);
    final refreshed = call(refreshing, 'refresh-same-fact', 'remember', {
      'card': remembered.targetId, 'text': before['text'], 'source': confirmed['id'],
    });
    expect(refreshed.applied, isTrue, reason: refreshed.code);
    store.closeAgentTurn(refreshing);
    final current = actualCard(remembered.targetId!);
    expect(current['text'], before['text']);
    expect(current['row_rev'], (before['row_rev']! as int) + 1);
    expect(current['evidence'], [allOf(
      containsPair('message_id', confirmed['id']), containsPair('source_rev', 1),
    )]);
    expect(store.messages().singleWhere((row) => row['id'] == waiting['id']), allOf(
      containsPair('text', waiting['text']), containsPair('source_rev', 1),
      containsPair('extraction_state', 'pending'), containsPair('extraction_reason', null),
    ));
    expect(database.select(
      'SELECT 1 FROM memory_card_cleanup_sources WHERE message_id=?', [waiting['id']],
    ), isEmpty);

    reopen();
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    );
    expect(claim, isNotNull);
    expect(claim!['source_revisions'], {waiting['id']: 1, confirmed['id']: 1});
    final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
    final independent = call(extracting['id']! as String, 'remember-new-flute-fact', 'remember', {
      'text': '我开始学长笛', 'source': waiting['id'],
    });
    expect(independent.applied, isTrue, reason: independent.code);
    store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
    expect(actualCard(independent.targetId!)['text'], '我开始学长笛');
    expect(actualCard(remembered.targetId!)['text'], before['text']);
    expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'done');
  });

  for (final settlement in ['cold_open', 'late_finish']) {
    test('deleting a root preserves an independent AND member after $settlement', () {
      final x = say('root-source', '我住厦门。');
      final y = say('independent-source', '我收集邮票。');
      final repeated = say('dependent-source', '住厦门后开始收集邮票。');
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      )!;
      final creating = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String)['id']! as String;
      final root = call(creating, 'remember-root', 'remember', {'text': '住厦门', 'source': x['id']});
      expect(root.applied, isTrue);
      final composite = call(creating, 'remember-composite', 'remember', {
        'text': '住厦门，也收集邮票', 'sources': [x['id'], y['id']],
      });
      expect(composite.applied, isTrue);
      final restatement = call(creating, 'remember-dependent', 'remember', {
        'text': repeated['text'], 'source': repeated['id'],
      });
      expect(restatement.applied, isTrue);
      // Cards become visible before this maintenance opportunity finishes.
      // The owner's deletion must not complete every still-pending source.
      store.deleteCard(id: root.targetId!, expectedRowRev: actualCard(root.targetId!)['row_rev']! as int);
      expect(store.cards(), isEmpty);
      expect(store.isAgentTurnCurrent(creating), isFalse);
      expect(store.messages().singleWhere((row) => row['id'] == y['id'])['extraction_state'], 'pending');
      for (final source in [x, repeated]) {
        expect(store.messages().singleWhere((row) => row['id'] == source['id'])['extraction_state'], 'pending');
      }
      if (settlement == 'late_finish') store.finishAgentMaintenance(turnId: creating, complete: false);
      reopen();
      final next = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      )!;
      expect(next['source_revisions'], {x['id']: 1, y['id']: 1, repeated['id']: 1});
      final continuing = store.beginAgentMaintenance(kind: 'extract', claimId: next['id']! as String)['id']! as String;
      expect(call(continuing, 'recreate-root', 'remember', {'text': '住厦门', 'source': x['id']}).applied, isFalse);
      expect(call(continuing, 'remember-independent', 'remember', {'text': y['text'], 'source': y['id']}).applied, isTrue);
      store.finishAgentMaintenance(turnId: continuing, complete: true);
      expect(store.cards().single['text'], y['text']);
      expect(store.messages().singleWhere((row) => row['id'] == y['id'])['extraction_state'], 'done');
      expect(store.messages(forModel: true), isEmpty);
    });
  }

  test('an extract turn can forget its target and continue with another captured pending source', () {
    final targetSource = say('target', '我住厦门。');
    final setup = begin(targetSource);
    final target = call(setup, 'remember-target', 'remember', {'text': targetSource['text']}).targetId!;
    store.closeAgentTurn(setup);
    final independent = say('independent', '我收集邮票。');
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    )!;
    final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
    grantMaintenance(turn);
    final turnId = turn['id']! as String;
    expect(call(turnId, 'forget-target', 'forget', {'card': target}).applied, isTrue);
    expect(store.isAgentTurnCurrent(turnId), isTrue);
    final refreshed = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
    expect((refreshed['sources'] as List<MemoryRow>).map((row) => row['id']), [independent['id']]);
    expect(call(turnId, 'remember-independent', 'remember', {
      'text': independent['text'], 'source': independent['id'],
    }).applied, isTrue);
    store.finishAgentMaintenance(turnId: turnId, complete: true);
    expect(store.cards().single['text'], independent['text']);
    expect(store.messages().singleWhere((row) => row['id'] == targetSource['id'])['extraction_reason'], 'history_cutoff');
    expect(store.messages().singleWhere((row) => row['id'] == independent['id'])['extraction_state'], 'done');
    expect(store.messages(forModel: true), isEmpty);
  });

  for (final includeCard in [false, true]) {
    for (final reverse in [false, true]) {
      test('grouped rewrite retains the independent part of its original (card: $includeCard, reverse: $reverse)', () {
        final x = say('root-original', '我住杭州。');
        final creatingX = begin(x);
        final root = call(creatingX, 'remember-root', 'remember', {'text': '我住杭州'});
        expect(root.applied, isTrue, reason: root.code);
        store.closeAgentTurn(creatingX);
        final compound = say('compound-original', '我住杭州，也喜欢红茶。');
        final creatingCompound = begin(compound);
        final combined = call(creatingCompound, 'remember-compound', 'remember', {
          'text': '我住杭州，也喜欢红茶',
        });
        expect(combined.applied, isTrue, reason: combined.code);
        store.closeAgentTurn(creatingCompound);
        final waiting = say('independent-original', '我开始学长笛。');
        for (final original in [x, compound, waiting]) {
          expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'pending');
        }
        final controlling = begin(say('forget-address', '住址不要保留，红茶那部分留着。'), [actualCard(root.targetId!)]);
        final related = call(controlling, 'read-related', 'related', {'card': root.targetId});
        expect(related.applied, isTrue, reason: related.code);
        expect(related.relatedCards!.map((row) => row['id']), containsAll([root.targetId, combined.targetId]));
        final changes = <MemoryRow>[
          {'card': root.targetId, 'forget': true},
          {'card': combined.targetId, 'text': '我喜欢红茶'},
        ];
        final forgotten = call(controlling, 'forget-address', 'forget', {
          if (includeCard) 'card': root.targetId,
          'changes': reverse ? changes.reversed.toList() : changes,
        });
        expect(forgotten.applied, isTrue, reason: forgotten.code);
        expect(forgotten.changedCardIds, unorderedEquals([root.targetId, combined.targetId]));
        expect(store.cards().single['id'], combined.targetId);
        expect(actualCard(combined.targetId!)['text'], '我喜欢红茶');
        final retained = (actualCard(combined.targetId!)['evidence'] as List).cast<MemoryRow>();
        expect(retained.single['message_id'], compound['id']);
        expect(retained.single['quote'], compound['text']);
        expect(store.messages().singleWhere((row) => row['id'] == x['id']), allOf(
          containsPair('text', x['text']), containsPair('extraction_state', 'skipped'),
          containsPair('extraction_reason', 'history_cutoff'),
        ));
        expect(store.messages().singleWhere((row) => row['id'] == compound['id']), allOf(
          containsPair('text', compound['text']), containsPair('extraction_state', 'pending'),
        ));
        expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'pending');
        store.closeAgentTurn(controlling);
        reopen();
        final claim = store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
        );
        expect(claim, isNotNull);
        expect(claim!['source_revisions'], {compound['id']: 1, waiting['id']: 1, 'forget-address': 1});
        final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
        final sources = extracting['sources'] as List<MemoryRow>;
        expect(sources.map((row) => row['id']), [compound['id'], waiting['id'], 'forget-address']);
        expect(sources.first['text'], allOf(contains('喜欢红茶'), isNot(contains('我住杭州'))));
        expect(call(extracting['id']! as String, 'recreate-address', 'remember', {
          'text': '我住杭州', 'source': compound['id'],
        }).applied, isFalse);
        final remembered = call(extracting['id']! as String, 'remember-independent', 'remember', {
          'text': waiting['text'], 'source': waiting['id'],
        });
        expect(remembered.applied, isTrue, reason: remembered.code);
        store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
        expect(store.cards().map((row) => row['text']), unorderedEquals(['我喜欢红茶', waiting['text']]));
        expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'done');
        expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
        expect(store.messages(forModel: true), isEmpty);
      });

      test('grouped deletion preserves an independent AND member (card: $includeCard, reverse: $reverse)', () {
        final x = say('root-original', '我住杭州。');
        final y = say('independent-original', '我喜欢红茶。');
        final claim = store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
        );
        expect(claim, isNotNull);
        final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim!['id']! as String);
        expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [x['id'], y['id']]);
        final turn = extracting['id']! as String;
        final root = call(turn, 'remember-root', 'remember', {'text': '我住杭州', 'source': x['id']});
        expect(root.applied, isTrue, reason: root.code);
        final derived = call(turn, 'remember-derived', 'remember', {
          'text': '我住杭州，也喜欢红茶', 'sources': [x['id'], y['id']],
        });
        expect(derived.applied, isTrue, reason: derived.code);
        final proof = (actualCard(derived.targetId!)['evidence'] as List).cast<MemoryRow>();
        expect(proof.map((row) => row['message_id']), [x['id'], y['id']]);
        expect(proof.map((row) => row['support_group']).toSet(), hasLength(1));
        final changes = <MemoryRow>[
          {'card': root.targetId, 'forget': true},
          {'card': derived.targetId, 'forget': true},
        ];
        final forgotten = call(turn, 'forget-root-and-effect', 'forget', {
          if (includeCard) 'card': root.targetId,
          'changes': reverse ? changes.reversed.toList() : changes,
        });
        expect(forgotten.applied, isTrue, reason: forgotten.code);
        expect(forgotten.changedCardIds, unorderedEquals([root.targetId, derived.targetId]));
        expect(store.cards(), isEmpty);
        expect(store.isAgentTurnCurrent(turn), isTrue);
        expect(store.messages().singleWhere((row) => row['id'] == x['id'])['extraction_reason'], 'history_cutoff');
        expect(store.messages().singleWhere((row) => row['id'] == y['id'])['extraction_state'], 'pending');
        final refreshed = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
        expect((refreshed['sources'] as List<MemoryRow>).map((row) => row['id']), [y['id']]);
        // The two removed IDs and this new card fit the existing three-card
        // allowance. No failed or artificially closed claim drives this check.
        final remembered = call(turn, 'remember-independent', 'remember', {'text': y['text'], 'source': y['id']});
        expect(remembered.applied, isTrue, reason: remembered.code);
        store.finishAgentMaintenance(turnId: turn, complete: true);
        expect(store.cards().single['text'], y['text']);
        expect(store.messages().singleWhere((row) => row['id'] == y['id'])['extraction_state'], 'done');
        expect(store.messages().singleWhere((row) => row['id'] == x['id'])['text'], x['text']);
        expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
        expect(store.messages(forModel: true), isEmpty);
      });
    }
  }

  for (final sameBody in [false, true]) {
    for (final reverse in [false, true]) {
      test('grouped deletion keeps all semantic roots (same body: $sameBody, reverse: $reverse)', () {
        final originals = [
          say('first-a', '我住杭州。'),
          say('first-b', '杭州是我现在常住的城市。'),
          say('second-a', sameBody ? '我住杭州已经三年。' : '我收藏邮票。'),
          say('second-b', sameBody ? '我的日常生活都在杭州。' : '周末会把新收到的邮票分类。'),
        ];
        final waiting = say('independent-original', '我开始学长笛。');
        final claim = store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
        );
        expect(claim, isNotNull);
        final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim!['id']! as String);
        expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [
          for (final original in originals) original['id'], waiting['id'],
        ]);
        final turn = extracting['id']! as String;
        final first = call(turn, 'remember-first', 'remember', {
          'text': '我住杭州', 'sources': [originals[0]['id'], originals[1]['id']],
        });
        expect(first.applied, isTrue, reason: first.code);
        final second = call(turn, 'remember-second', 'remember', {
          'text': sameBody ? '我住杭州' : '我收藏邮票',
          'sources': [originals[2]['id'], originals[3]['id']],
        });
        expect(second.applied, isTrue, reason: second.code);
        final changes = <MemoryRow>[
          {'card': first.targetId, 'forget': true},
          {'card': second.targetId, 'forget': true},
        ];
        // A changes-only group is a supported input. Equal bodies are mutual
        // literal effects; they must not remove every possible root.
        final forgotten = call(turn, 'forget-group', 'forget', {
          'changes': reverse ? changes.reversed.toList() : changes,
        });
        expect(forgotten.applied, isTrue, reason: forgotten.code);
        expect(forgotten.changedCardIds, unorderedEquals([first.targetId, second.targetId]));
        expect(store.cards(), isEmpty);
        for (final original in originals) {
          expect(store.messages().singleWhere((row) => row['id'] == original['id']), allOf(
            containsPair('text', original['text']),
            containsPair('extraction_state', sameBody && original['id'] == originals[2]['id'] ? 'pending' : 'skipped'),
          ));
        }
        expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'pending');
        expect(store.isAgentTurnCurrent(turn), isTrue);
        final refreshed = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
        expect((refreshed['sources'] as List<MemoryRow>).map((row) => row['id']), [
          if (sameBody) originals[2]['id'], waiting['id'],
        ]);
        final remembered = call(turn, 'remember-independent', 'remember', {
          'text': waiting['text'], 'source': waiting['id'],
        });
        expect(remembered.applied, isTrue, reason: remembered.code);
        store.finishAgentMaintenance(turnId: turn, complete: true);
        expect(store.cards().single['text'], waiting['text']);
        expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'done');
        expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
      });
    }
  }

  for (final referenced in [false, true]) {
    test('grouped deletion preserves an independent rewrite source (reference: $referenced)', () {
      final x = say('root-original', '我住杭州。');
      final creatingX = begin(x);
      final root = call(creatingX, 'remember-root', 'remember', {'text': '我住杭州'});
      expect(root.applied, isTrue, reason: root.code);
      store.closeAgentTurn(creatingX);
      final y = say('rewritten-original', '我喜欢红茶。');
      final creatingY = begin(y, [actualCard(root.targetId!)]);
      final independent = call(creatingY, 'remember-independent', 'remember', {
        'text': '我喜欢红茶', if (referenced) 'references': [root.targetId],
      });
      expect(independent.applied, isTrue, reason: independent.code);
      store.closeAgentTurn(creatingY);
      final waiting = say('waiting-original', '我开始学长笛。');
      final controlling = begin(say('forget-address', '忘记住址，红茶偏好保留。'), [
        actualCard(root.targetId!), actualCard(independent.targetId!),
      ]);
      final forgotten = call(controlling, 'forget-with-rewrite', 'forget', {
        'changes': [
          {'card': independent.targetId, 'text': '我喜欢喝红茶', 'references': <String>[]},
          {'card': root.targetId, 'forget': true},
        ],
      });
      expect(forgotten.applied, isTrue, reason: forgotten.code);
      expect(forgotten.changedCardIds, unorderedEquals([root.targetId, independent.targetId]));
      expect(store.cards().single['id'], independent.targetId);
      expect(actualCard(independent.targetId!)['text'], '我喜欢喝红茶');
      final proof = (actualCard(independent.targetId!)['evidence'] as List).cast<MemoryRow>();
      expect(proof.single['message_id'], y['id']);
      expect(proof.single['quote'], y['text']);
      expect(store.messages().singleWhere((row) => row['id'] == x['id'])['extraction_reason'], 'history_cutoff');
      // Membership in changes, including a removed reference, does not make
      // the surviving independent clause's own original a forgotten source.
      for (final original in [y, waiting]) {
        expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'pending');
      }
      store.closeAgentTurn(controlling);
      reopen();
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      );
      expect(claim, isNotNull);
      expect(claim!['source_revisions'], {y['id']: 1, waiting['id']: 1, 'forget-address': 1});
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [
        y['id'], waiting['id'], 'forget-address',
      ]);
      final remembered = call(extracting['id']! as String, 'remember-waiting', 'remember', {
        'text': waiting['text'], 'source': waiting['id'],
      });
      expect(remembered.applied, isTrue, reason: remembered.code);
      store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
      expect(store.cards().map((row) => row['text']), unorderedEquals(['我喜欢喝红茶', waiting['text']]));
      for (final original in [y, waiting]) {
        expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'done');
      }
      expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
    });
  }

  for (final reverse in [false, true]) {
    test('grouped roots follow mixed dependencies through a rewrite (reverse: $reverse)', () {
      final x = say('root-original', '我住杭州。');
      final creatingX = begin(x);
      final root = call(creatingX, 'remember-root', 'remember', {'text': '我住杭州'});
      expect(root.applied, isTrue, reason: root.code);
      store.closeAgentTurn(creatingX);
      final c = say('referencing-original', '我喜欢红茶。');
      final creatingC = begin(c, [actualCard(root.targetId!)]);
      final referencing = call(creatingC, 'remember-referencing', 'remember', {
        'text': '我喜欢红茶', 'references': [root.targetId],
      });
      expect(referencing.applied, isTrue, reason: referencing.code);
      store.closeAgentTurn(creatingC);
      final y = say('independent-original', '我收集邮票。');
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      );
      expect(claim, isNotNull);
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim!['id']! as String);
      expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [x['id'], c['id'], y['id']]);
      grantMaintenance(extracting);
      final turn = extracting['id']! as String;
      final derived = call(turn, 'remember-derived', 'remember', {
        'text': '我喜欢红茶，也收集邮票', 'sources': [c['id'], y['id']],
      });
      expect(derived.applied, isTrue, reason: derived.code);
      final changes = <MemoryRow>[
        {'card': root.targetId, 'forget': true},
        {'card': referencing.targetId, 'text': '我喜欢红茶', 'references': <String>[]},
        {'card': derived.targetId, 'forget': true},
      ];
      // X -> C is a reference, C -> D is a literal effect. C survives after
      // its reference is removed, but remains a node in the old group graph.
      final forgotten = call(turn, 'forget-mixed-effects', 'forget', {
        'changes': reverse ? changes.reversed.toList() : changes,
      });
      expect(forgotten.applied, isTrue, reason: forgotten.code);
      expect(forgotten.changedCardIds, unorderedEquals([root.targetId, referencing.targetId, derived.targetId]));
      expect(store.cards().single['id'], referencing.targetId);
      expect(actualCard(referencing.targetId!)['text'], '我喜欢红茶');
      expect(store.isAgentTurnCurrent(turn), isTrue);
      expect(store.messages().singleWhere((row) => row['id'] == x['id'])['extraction_reason'], 'history_cutoff');
      for (final original in [c, y]) {
        expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'pending');
      }
      final refreshed = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      expect((refreshed['sources'] as List<MemoryRow>).map((row) => row['id']), [c['id'], y['id']]);
      // Reuse the surviving ID to retain both independent facts without
      // exceeding the three distinct changed IDs of this maintenance turn.
      final remembered = call(turn, 'remember-independent', 'remember', {
        'card': referencing.targetId, 'text': '我喜欢红茶，也收集邮票', 'sources': [c['id'], y['id']],
      });
      expect(remembered.applied, isTrue, reason: remembered.code);
      final proof = (actualCard(referencing.targetId!)['evidence'] as List).cast<MemoryRow>();
      expect(proof.map((row) => row['message_id']), [c['id'], y['id']]);
      store.finishAgentMaintenance(turnId: turn, complete: true);
      expect(store.cards().single['text'], '我喜欢红茶，也收集邮票');
      for (final original in [c, y]) {
        expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'done');
      }
      expect(store.messages().singleWhere((row) => row['id'] == x['id'])['text'], x['text']);
      expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
    });
  }

  for (final semanticChange in [false, true]) {
    for (final rawRequest in [false, true]) {
      test('manual editing retires replaced pending proof (semantic: $semanticChange, raw: $rawRequest)', () {
        final original = say('edited-original', '我使用 IPAD 阅读。');
        final creating = begin(original);
        final saved = call(creating, 'remember-original', 'remember', {'text': original['text']});
        expect(saved.applied, isTrue, reason: saved.code);
        store.closeAgentTurn(creating);
        final waiting = say('independent-original', '我开始学长笛。');
        final before = actualCard(saved.targetId!);
        final editedText = semanticChange ? '我使用纸质书阅读。' : '我使用 ipad 阅读。';
        final changedValue = normalizeMemoryText(editedText) != normalizeMemoryText(before['text']! as String);
        expect(changedValue, semanticChange);
        expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'pending');
        final revision = store.saveManual(
          CompanionMemory(
            id: saved.targetId!, text: editedText, kind: before['kind']! as String,
            keywords: before['keywords'] as List<String>, pinned: before['pinned'] == true,
          ),
          expectedRowRev: before['row_rev']! as int,
          currentValueChange: changedValue,
          realityKnown: changedValue || before['eligible'] == true,
        );
        final manual = actualCard(saved.targetId!);
        expect(manual['row_rev'], revision);
        expect(manual['manual'], isTrue);
        expect(manual['text'], editedText);
        expect(manual['evidence'], isEmpty, reason: 'old chat is not proof of the new manual wording');
        if (rawRequest) {
          final controlling = begin(say('delete-edited', '删除这条手记和它的原话。'), [manual]);
          final forgotten = call(controlling, 'forget-edited', 'forget', {'card': saved.targetId, 'deleteChat': true});
          expect(forgotten.applied, isTrue, reason: forgotten.code);
          expect(forgotten.rawEraseState, 'no_originals');
          expect(forgotten.pendingRawEraseId, isNull);
          expect(store.pendingRawErase(characterId: null), isNull);
          store.closeAgentTurn(controlling);
        } else {
          store.deleteCard(id: saved.targetId!, expectedRowRev: revision);
        }
        expect(store.cards(), isEmpty);
        expect(store.messages().singleWhere((row) => row['id'] == original['id']), allOf(
          containsPair('text', original['text']),
          containsPair('extraction_state', 'skipped'),
          containsPair('extraction_reason', 'history_cutoff'),
        ));
        expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'pending');
        reopen();
        final claim = store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
        );
        expect(claim, isNotNull);
        expect(claim!['source_revisions'], {waiting['id']: 1, if (rawRequest) 'delete-edited': 1});
        final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
        expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [
          waiting['id'], if (rawRequest) 'delete-edited',
        ]);
        final remembered = call(extracting['id']! as String, 'remember-independent', 'remember', {
          'text': waiting['text'], 'source': waiting['id'],
        });
        expect(remembered.applied, isTrue, reason: remembered.code);
        store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
        expect(store.cards().single['text'], waiting['text']);
        expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'done');
        expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
        expect(store.messages(forModel: true), isEmpty);
      });
    }
  }

  for (final fixture in [
    (tool: 'revise', name: 'repeated fact', text: '我喜欢红茶', source: '我仍然喜欢红茶，请更新这条手记。'),
    (tool: 'remember', name: 'repeated fact', text: '我喜欢红茶', source: '我仍然喜欢红茶，请更新这条手记。'),
    (tool: 'revise', name: 'changed fact', text: '我喜欢乌龙茶', source: '我现在改喜欢乌龙茶，请更正手记。'),
  ]) {
    test('structured ${fixture.tool} retires replaced proof after deletion: ${fixture.name}', () {
      final original = say('old-proof', '我喜欢红茶。');
      final creating = begin(original);
      final saved = call(creating, 'remember-original', 'remember', {'text': '我喜欢红茶'});
      expect(saved.applied, isTrue, reason: saved.code);
      store.closeAgentTurn(creating);
      final before = actualCard(saved.targetId!);
      expect((before['evidence'] as List).cast<MemoryRow>().single['message_id'], original['id']);
      expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'pending');
      final replacement = say('new-proof', fixture.source);
      expect(replacement['first_seq']! as int, greaterThan(before['current_basis_seq']! as int));
      final revising = begin(replacement, [before]);
      final revised = call(revising, 'replace-proof', fixture.tool, {'card': saved.targetId, 'text': fixture.text});
      expect(revised.applied, isTrue, reason: revised.code);
      expect(revised.changedCardIds, [saved.targetId]);
      expect(store.isAgentTurnCurrent(revising), isTrue);
      final current = actualCard(saved.targetId!);
      expect(current['text'], fixture.text);
      expect(current['row_rev'], (before['row_rev']! as int) + 1);
      expect(current['current_basis_seq'], replacement['first_seq']);
      final proof = (current['evidence'] as List).cast<MemoryRow>();
      expect(proof.single['message_id'], replacement['id']);
      expect(proof.single['quote'], replacement['text']);
      expect(store.messages().singleWhere((row) => row['id'] == replacement['id'])['extraction_state'], 'pending');
      store.closeAgentTurn(revising);
      final waiting = say('waiting-original', '我开始学长笛。');
      store.deleteCard(id: saved.targetId!, expectedRowRev: current['row_rev']! as int);
      expect(store.cards(), isEmpty);
      expect(store.messages().singleWhere((row) => row['id'] == replacement['id'])['extraction_reason'], 'history_cutoff');
      // Even an identical body can replace all links to its earlier proof.
      // That still-pending original cannot recreate the fact after deletion.
      expect(store.messages().singleWhere((row) => row['id'] == original['id']), allOf(
        containsPair('text', original['text']),
        containsPair('extraction_state', 'skipped'),
        containsPair('extraction_reason', 'history_cutoff'),
      ));
      expect(store.messages().singleWhere((row) => row['id'] == replacement['id'])['text'], replacement['text']);
      expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'pending');
      reopen();
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      );
      expect(claim, isNotNull);
      expect(claim!['source_revisions'], {waiting['id']: 1});
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [waiting['id']]);
      final remembered = call(extracting['id']! as String, 'remember-waiting', 'remember', {
        'text': waiting['text'], 'source': waiting['id'],
      });
      expect(remembered.applied, isTrue, reason: remembered.code);
      store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
      expect(store.cards().single['text'], waiting['text']);
      expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'done');
      expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
      expect(store.messages(forModel: true), isEmpty);
    });
  }

  for (final tool in ['revise', 'remember']) {
    test('structured $tool keeps a current source that remains in the new proof', () {
      final original = say('current-proof', '我喜欢红茶。');
      final creating = begin(original);
      final saved = call(creating, 'remember-original', 'remember', {'text': '我喜欢红茶'});
      expect(saved.applied, isTrue, reason: saved.code);
      final before = actualCard(saved.targetId!);
      expect(store.isAgentTurnCurrent(creating), isTrue);
      final revised = call(creating, 'repeat-current-proof', tool, {'card': saved.targetId, 'text': '我喜欢红茶'});
      expect(revised.applied, isTrue, reason: revised.code);
      expect(revised.changedCardIds, [saved.targetId]);
      expect(store.isAgentTurnCurrent(creating), isTrue);
      final current = actualCard(saved.targetId!);
      expect(current['row_rev'], (before['row_rev']! as int) + 1);
      expect(current['current_basis_seq'], original['first_seq']);
      final proof = (current['evidence'] as List).cast<MemoryRow>();
      expect(proof.single['message_id'], original['id']);
      expect(proof.single['quote'], original['text']);
      expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'pending');
      store.closeAgentTurn(creating);
      final waiting = say('waiting-original', '我开始学长笛。');
      reopen();
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      );
      expect(claim, isNotNull);
      expect(claim!['source_revisions'], {original['id']: 1, waiting['id']: 1});
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [original['id'], waiting['id']]);
      final remembered = call(extracting['id']! as String, 'remember-waiting', 'remember', {
        'text': waiting['text'], 'source': waiting['id'],
      });
      expect(remembered.applied, isTrue, reason: remembered.code);
      store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
      expect(store.cards().map((row) => row['text']), unorderedEquals(['我喜欢红茶', waiting['text']]));
      for (final source in [original, waiting]) {
        expect(store.messages().singleWhere((row) => row['id'] == source['id'])['extraction_state'], 'done');
      }
      expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
    });
  }

  test('deleting a reference-only child preserves its surviving parent pending source', () {
    final role = character('local:reference-parent');
    final original = sayAs('parent-original', '我住杭州。', role);
    final creating = begin(original);
    final parent = call(creating, 'remember-parent', 'remember', {'text': '我住杭州'});
    expect(parent.applied, isTrue, reason: parent.code);
    final child = call(creating, 'remember-child', 'remember', {
      'collection': 'our_story', 'kind': 'episode', 'text': '我们曾聊起落脚的城市',
      'sources': <String>[], 'references': [parent.targetId],
    });
    expect(child.applied, isTrue, reason: child.code);
    final parentBefore = actualCard(parent.targetId!);
    final childBefore = actualCard(child.targetId!);
    expect(parentBefore['character_id'], isNull);
    expect(childBefore['character_id'], role);
    expect(childBefore['evidence'], isEmpty);
    expect((parentBefore['evidence'] as List).cast<MemoryRow>().single['message_id'], original['id']);
    expect(database.select('SELECT parent_card_id FROM memory_card_references WHERE card_id=?', [child.targetId])
        .map((row) => row['parent_card_id']), [parent.targetId]);
    expect(database.select('SELECT message_id FROM memory_card_cleanup_sources WHERE card_id=?', [child.targetId])
        .map((row) => row['message_id']), [original['id']]);
    store.closeAgentTurn(creating);
    final waiting = sayAs('waiting-original', '我开始学长笛。', role);
    store.deleteCard(id: child.targetId!, expectedRowRev: childBefore['row_rev']! as int);
    expect(store.cards().map((row) => row['id']), [parent.targetId]);
    expect(actualCard(parent.targetId!), parentBefore);
    expect(store.messages().singleWhere((row) => row['id'] == original['id']), allOf(
      containsPair('text', original['text']), containsPair('source_rev', 1), containsPair('extraction_state', 'pending'),
    ));
    expect(store.messages(forModel: true), isEmpty);
    reopen();
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    );
    expect(claim, isNotNull);
    expect(claim!['source_revisions'], {original['id']: 1, waiting['id']: 1});
    final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
    expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [original['id'], waiting['id']]);
    expect((extracting['cards'] as List<MemoryRow>).map((row) => row['id']), contains(parent.targetId));
    grantMaintenance(extracting);
    final turn = extracting['id']! as String;
    final retained = call(turn, 'retain-parent-proof', 'remember', {
      'card': parent.targetId, 'text': parentBefore['text'], 'source': original['id'],
    });
    expect(retained.applied, isTrue, reason: retained.code);
    final remembered = call(turn, 'remember-waiting', 'remember', {'text': waiting['text'], 'source': waiting['id']});
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.finishAgentMaintenance(turnId: turn, complete: true);
    expect(store.cards().map((row) => row['text']), unorderedEquals([parentBefore['text'], waiting['text']]));
    for (final source in [original, waiting]) {
      expect(store.messages().singleWhere((row) => row['id'] == source['id'])['extraction_state'], 'done');
    }
    expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
    expect(store.messages(forModel: true), isEmpty);
  });

  for (final direct in [false, true]) {
    for (final reverse in [false, true]) {
      test('grouped revisions preserve old inherited sources (direct: $direct, reverse: $reverse)', () {
        final role = character('local:grouped-provenance');
        final original = sayAs('ancestor-original', '我住杭州。', role);
        final creating = begin(original);
        final parent = call(creating, 'remember-ancestor', 'remember', {'text': '我住杭州'});
        expect(parent.applied, isTrue, reason: parent.code);
        final middle = call(creating, 'remember-middle', 'remember', {
          'collection': 'our_story', 'kind': 'episode', 'text': '我们聊过落脚的城市',
          'sources': <String>[], 'references': [parent.targetId],
        });
        expect(middle.applied, isTrue, reason: middle.code);
        MemoryRow? directSource;
        var childTurn = creating;
        if (direct) {
          store.closeAgentTurn(creating);
          now += 60000;
          directSource = sayAs('child-original', '我每晚练小提琴。', role);
          childTurn = begin(directSource, [actualCard(middle.targetId!)]);
        }
        final own = directSource;
        final child = call(childTurn, 'remember-child', 'remember', {
          'collection': 'our_story', 'kind': 'episode',
          'text': direct ? '我们聊过城市生活和每晚练琴的安排' : '我们顺着城市话题聊过日常安排',
          'sources': [if (own != null) own['id']], 'references': [middle.targetId],
        });
        expect(child.applied, isTrue, reason: child.code);
        store.closeAgentTurn(childTurn);
        final parentBefore = actualCard(parent.targetId!);
        final middleBefore = actualCard(middle.targetId!);
        final childBefore = actualCard(child.targetId!);
        expect(parentBefore['character_id'], isNull);
        expect(middleBefore['character_id'], role);
        expect(childBefore['character_id'], role);
        expect((parentBefore['evidence'] as List).cast<MemoryRow>().single['message_id'], original['id']);
        expect(middleBefore['evidence'], isEmpty);
        expect((childBefore['evidence'] as List).cast<MemoryRow>().map((row) => row['message_id']), [
          if (own != null) own['id'],
        ]);
        expect(database.select('SELECT parent_card_id FROM memory_card_references WHERE card_id=?', [middle.targetId])
            .map((row) => row['parent_card_id']), [parent.targetId]);
        expect(database.select('SELECT parent_card_id FROM memory_card_references WHERE card_id=?', [child.targetId])
            .map((row) => row['parent_card_id']), [middle.targetId]);
        for (final card in [middleBefore, childBefore]) {
          expect(database.select('SELECT message_id FROM memory_card_cleanup_sources WHERE card_id=?', [card['id']])
              .map((row) => row['message_id']), unorderedEquals([
            original['id'], if (card['id'] == child.targetId && own != null) own['id'],
          ]));
        }
        now += 60000;
        final waiting = sayAs('waiting-original', '我开始学长笛。', role);
        final fresh = sayAs('replacement-original', '我们改聊音乐，练琴前先把乐谱摆好。', role);
        expect(fresh['first_seq'], greaterThan(childBefore['current_basis_seq']! as int));
        final revising = begin(fresh, [middleBefore, childBefore]);
        final changes = <MemoryRow>[
          {
            'card': middle.targetId, 'text': '我们聊过新的音乐安排',
            'source': fresh['id'], 'references': <String>[],
          },
          {
            'card': child.targetId, 'text': '我们约好练琴前先备好乐谱',
            'sources': <String>[], 'references': [middle.targetId],
          },
        ];
        // Both input orders write the new parent first. The child's old
        // inherited origin must still be classified using the pre-write chain.
        final revised = call(revising, 'revise-chain', 'revise', {
          'changes': reverse ? changes.reversed.toList() : changes,
        });
        expect(revised.applied, isTrue, reason: revised.code);
        expect(revised.changedCardIds, unorderedEquals([middle.targetId, child.targetId]));
        expect(store.isAgentTurnCurrent(revising), isTrue);
        expect(actualCard(parent.targetId!), parentBefore);
        final middleAfter = actualCard(middle.targetId!);
        final childAfter = actualCard(child.targetId!);
        expect(middleAfter['text'], '我们聊过新的音乐安排');
        expect(childAfter['text'], '我们约好练琴前先备好乐谱');
        expect(middleAfter['row_rev'], (middleBefore['row_rev']! as int) + 1);
        expect(childAfter['row_rev'], (childBefore['row_rev']! as int) + 1);
        for (final card in [middleAfter, childAfter]) {
          expect(card['current_basis_seq'], fresh['first_seq']);
          expect(card['source_at_ms'], fresh['said_at_utc']);
          expect(database.select('SELECT message_id FROM memory_card_cleanup_sources WHERE card_id=?', [card['id']])
              .map((row) => row['message_id']), [fresh['id']]);
        }
        expect((middleAfter['evidence'] as List).cast<MemoryRow>().single['message_id'], fresh['id']);
        expect(childAfter['evidence'], isEmpty);
        expect(database.select('SELECT parent_card_id FROM memory_card_references WHERE card_id=?', [middle.targetId]),
            isEmpty);
        expect(database.select('SELECT parent_card_id,parent_row_rev FROM memory_card_references WHERE card_id=?', [
          child.targetId,
        ]), [
          {'parent_card_id': middle.targetId, 'parent_row_rev': middleAfter['row_rev']},
        ]);
        expect(store.memoryRetrievalCandidates(characterId: role).map((row) => row['id']),
            containsAll([parent.targetId, middle.targetId, child.targetId]));
        for (final source in [original, waiting, fresh]) {
          final row = store.messages().singleWhere((row) => row['id'] == source['id']);
          expect(row['text'], source['text']);
          expect(row['source_rev'], 1);
          expect(row['extraction_state'], 'pending', reason: '${source['id']} was not replaced by the group');
          expect(row['extraction_reason'], isNull);
        }
        if (own != null) {
          expect(store.messages().singleWhere((row) => row['id'] == own['id']), allOf(
            containsPair('text', own['text']), containsPair('source_rev', 1),
            containsPair('extraction_state', 'skipped'), containsPair('extraction_reason', 'history_cutoff'),
          ));
        }
        store.closeAgentTurn(revising);
        reopen();
        expect(actualCard(parent.targetId!), parentBefore);
        expect(actualCard(middle.targetId!), middleAfter);
        expect(actualCard(child.targetId!), childAfter);
        final claim = store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
        );
        expect(claim, isNotNull);
        expect(claim!['source_revisions'], {original['id']: 1, waiting['id']: 1, fresh['id']: 1});
        final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
        expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [
          original['id'], waiting['id'], fresh['id'],
        ]);
        grantMaintenance(extracting);
        final turn = extracting['id']! as String;
        final retained = call(turn, 'retain-ancestor', 'remember', {
          'card': parent.targetId, 'text': parentBefore['text'], 'source': original['id'],
        });
        expect(retained.applied, isTrue, reason: retained.code);
        final remembered = call(turn, 'remember-waiting', 'remember', {'text': waiting['text'], 'source': waiting['id']});
        expect(remembered.applied, isTrue, reason: remembered.code);
        store.finishAgentMaintenance(turnId: turn, complete: true);
        expect(store.cards().map((row) => row['id']), unorderedEquals([
          parent.targetId, middle.targetId, child.targetId, remembered.targetId,
        ]));
        expect(actualCard(middle.targetId!), middleAfter);
        expect(actualCard(child.targetId!), childAfter);
        for (final source in [original, waiting, fresh]) {
          expect(store.messages().singleWhere((row) => row['id'] == source['id'])['extraction_state'], 'done');
        }
        if (own != null) {
          expect(store.messages().singleWhere((row) => row['id'] == own['id'])['extraction_reason'], 'history_cutoff');
        }
        expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
      });
    }
  }

  for (final containsRoot in [false, true]) {
    test('grouped deletion checks a referenced composite direct source (contains root: $containsRoot)', () {
      final original = say('root-original', '我住杭州。');
      final supporting = say('composite-original', containsRoot ? '我住杭州，也喜欢红茶。' : '我喜欢红茶。');
      final waiting = say('waiting-original', '我开始学长笛。');
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      );
      expect(claim, isNotNull);
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim!['id']! as String);
      expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [
        original['id'], supporting['id'], waiting['id'],
      ]);
      final turn = extracting['id']! as String;
      final root = call(turn, 'remember-root', 'remember', {'text': '我住杭州', 'source': original['id']});
      expect(root.applied, isTrue, reason: root.code);
      final composite = call(turn, 'remember-composite', 'remember', {
        'text': '我住杭州，也喜欢红茶', 'source': supporting['id'], 'references': [root.targetId],
      });
      expect(composite.applied, isTrue, reason: composite.code);
      final proof = (actualCard(composite.targetId!)['evidence'] as List).cast<MemoryRow>();
      expect(proof.single['message_id'], supporting['id']);
      expect(proof.single['quote'], supporting['text']);
      expect(database.select('SELECT parent_card_id FROM memory_card_references WHERE card_id=?', [composite.targetId])
          .map((row) => row['parent_card_id']), [root.targetId]);
      expect(database.select('SELECT message_id FROM memory_card_cleanup_sources WHERE card_id=?', [composite.targetId])
          .map((row) => row['message_id']), unorderedEquals([original['id'], supporting['id']]));
      final forgotten = call(turn, 'forget-group', 'forget', {
        'changes': [
          {'card': root.targetId, 'forget': true},
          {'card': composite.targetId, 'forget': true},
        ],
      });
      expect(forgotten.applied, isTrue, reason: forgotten.code);
      expect(forgotten.changedCardIds, unorderedEquals([root.targetId, composite.targetId]));
      expect(store.cards(), isEmpty);
      expect(store.isAgentTurnCurrent(turn), isTrue);
      expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_reason'], 'history_cutoff');
      expect(store.messages().singleWhere((row) => row['id'] == supporting['id'])['extraction_state'], 'pending');
      final remaining = [supporting, waiting];
      final refreshed = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      expect((refreshed['sources'] as List<MemoryRow>).map((row) => row['id']), remaining.map((row) => row['id']));
      expect((refreshed['sources'] as List<MemoryRow>).first['text'],
          allOf(contains('喜欢红茶'), isNot(contains('我住杭州'))));
      // One new card proves both surviving clauses without exceeding the
      // three distinct changed IDs of this claim: root, composite, replacement.
      final remembered = call(turn, 'remember-independent', 'remember', {
        'text': '我喜欢红茶，也开始学长笛。',
        'sources': [for (final source in remaining) source['id']],
      });
      expect(remembered.applied, isTrue, reason: remembered.code);
      expect((actualCard(remembered.targetId!)['evidence'] as List).cast<MemoryRow>().map((row) => row['message_id']),
          remaining.map((row) => row['id']));
      store.finishAgentMaintenance(turnId: turn, complete: true);
      expect(store.cards().single['id'], remembered.targetId);
      for (final source in remaining) {
        expect(store.messages().singleWhere((row) => row['id'] == source['id'])['extraction_state'], 'done');
      }
      for (final source in [original, supporting]) {
        expect(store.messages().singleWhere((row) => row['id'] == source['id'])['text'], source['text']);
      }
      expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
      expect(store.messages(forModel: true), isEmpty);
    });
  }

  for (final route in ['manual', 'structured']) {
    for (final newFact in [false, true]) {
      test('a locally retired source edit respects normalization after $route replacement (new fact: $newFact)', () {
        final original = say('retired-original', '我使用 IPAD 阅读。');
        final creating = begin(original);
        final saved = call(creating, 'remember-original', 'remember', {'text': original['text']});
        expect(saved.applied, isTrue, reason: saved.code);
        store.closeAgentTurn(creating);
        final before = actualCard(saved.targetId!);
        const replacementText = '我使用纸质书阅读。';
        if (route == 'manual') {
          store.saveManual(
            CompanionMemory(id: saved.targetId!, text: replacementText),
            expectedRowRev: before['row_rev']! as int, currentValueChange: true, realityKnown: true,
          );
          expect(actualCard(saved.targetId!)['evidence'], isEmpty);
        } else {
          final replacement = say('replacement-original', '我现在使用纸质书阅读，请更新手记。');
          final revising = begin(replacement, [before]);
          final revised = call(revising, 'replace-proof', 'revise', {'card': saved.targetId, 'text': replacementText});
          expect(revised.applied, isTrue, reason: revised.code);
          expect((actualCard(saved.targetId!)['evidence'] as List).cast<MemoryRow>().single['message_id'], replacement['id']);
          store.closeAgentTurn(revising);
        }
        expect(actualCard(saved.targetId!)['text'], replacementText);
        expect(store.messages().singleWhere((row) => row['id'] == original['id']), allOf(
          containsPair('extraction_state', 'skipped'), containsPair('extraction_reason', 'history_cutoff'),
        ));
        expect(store.archive['history_after_seq']! as int, lessThan(original['first_seq']! as int));
        final editedText = newFact ? '我改用电子墨水屏阅读。' : '我使用 ipad 阅读。';
        expect(normalizeMemoryText(editedText) == normalizeMemoryText(original['text']! as String), !newFact);
        now += 1000;
        final edited = store.editMessage(id: original['id']! as String, expectedSourceRev: 1, text: editedText);
        expect(edited['source_rev'], 2);
        expect(edited['first_seq'], original['first_seq']);
        expect(edited['said_at_utc'], original['said_at_utc']);
        expect(edited['offset_minutes'], original['offset_minutes']);
        expect(edited['edited_at_utc'], now);
        expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'],
            newFact ? 'pending' : 'skipped');
        final waiting = say('waiting-original', '我开始学长笛。');
        store.deleteCard(id: saved.targetId!, expectedRowRev: actualCard(saved.targetId!)['row_rev']! as int);
        expect(store.cards(), isEmpty);
        expect(store.messages().singleWhere((row) => row['id'] == original['id'])['text'], editedText);
        if (!newFact) {
          expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_reason'], 'history_cutoff');
        }
        reopen();
        final claim = store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
        );
        expect(claim, isNotNull);
        expect(claim!['source_revisions'], {if (newFact) original['id']: 2, waiting['id']: 1});
        final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
        expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [
          if (newFact) original['id'], waiting['id'],
        ]);
        final turn = extracting['id']! as String;
        if (newFact) {
          final remembered = call(turn, 'remember-new-fact', 'remember', {'text': editedText, 'source': original['id']});
          expect(remembered.applied, isTrue, reason: remembered.code);
          expect((actualCard(remembered.targetId!)['evidence'] as List).cast<MemoryRow>().single['source_rev'], 2);
        }
        final remembered = call(turn, 'remember-waiting', 'remember', {'text': waiting['text'], 'source': waiting['id']});
        expect(remembered.applied, isTrue, reason: remembered.code);
        store.finishAgentMaintenance(turnId: turn, complete: true);
        expect(store.cards().map((row) => row['text']), unorderedEquals([if (newFact) editedText, waiting['text']]));
        expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'],
            newFact ? 'done' : 'skipped');
        expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'done');
        expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
        expect(store.messages(forModel: true), isEmpty);
      });
    }
  }

  test('an explicit parsed correction retires its replaced pending source before later deletion', () {
    final original = say('wrong-original', '我咖啡喝半糖。');
    final creating = begin(original);
    final saved = call(creating, 'remember-wrong', 'remember', {'text': original['text'], 'keywords': ['咖啡', '半糖']});
    expect(saved.applied, isTrue, reason: saved.code);
    store.closeAgentTurn(creating);
    final before = actualCard(saved.targetId!);
    expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'pending');
    final correction = say('correction-original', '咖啡改成我咖啡一直喝无糖。');
    final parsed = parseMemoryControl(correction['text']! as String, store.cards());
    expect(parsed, isNotNull);
    expect(parsed, allOf(
      containsPair('kind', 'correct'), containsPair('ambiguous', false),
      containsPair('target_card_id', saved.targetId), containsPair('replacement_text', '我咖啡一直喝无糖。'),
    ));
    store.correctFromMessage(
      cardId: saved.targetId!, expectedRowRev: before['row_rev']! as int,
      messageId: correction['id']! as String, expectedSourceRev: 1, text: parsed!['replacement_text']! as String,
    );
    final current = actualCard(saved.targetId!);
    expect(current['text'], '我咖啡一直喝无糖。');
    expect(current['current_basis_seq'], correction['first_seq']);
    expect((current['evidence'] as List).cast<MemoryRow>().single['message_id'], correction['id']);
    expect(store.messages().singleWhere((row) => row['id'] == correction['id'])['extraction_state'], 'done');
    final waiting = say('waiting-original', '我开始学长笛。');
    store.deleteCard(id: saved.targetId!, expectedRowRev: current['row_rev']! as int);
    expect(store.cards(), isEmpty);
    expect(store.messages().singleWhere((row) => row['id'] == original['id']), allOf(
      containsPair('text', original['text']), containsPair('extraction_state', 'skipped'),
      containsPair('extraction_reason', 'history_cutoff'),
    ));
    reopen();
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    );
    expect(claim, isNotNull);
    expect(claim!['source_revisions'], {waiting['id']: 1});
    final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
    expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [waiting['id']]);
    final remembered = call(extracting['id']! as String, 'remember-waiting', 'remember', {
      'text': waiting['text'], 'source': waiting['id'],
    });
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
    expect(store.cards().single['text'], waiting['text']);
    expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'done');
    expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
    expect(store.messages(forModel: true), isEmpty);
  });

  test('deleting a reference ancestor does not consume the surviving root source', () {
    final role = character('local:reference-chain');
    final original = sayAs('root-original', '我住杭州。', role);
    final creating = begin(original);
    final root = call(creating, 'remember-root', 'remember', {'text': '我住杭州'});
    expect(root.applied, isTrue, reason: root.code);
    final parent = call(creating, 'remember-parent', 'remember', {
      'collection': 'our_story', 'kind': 'episode', 'text': '我们聊过城市生活',
      'sources': <String>[], 'references': [root.targetId],
    });
    expect(parent.applied, isTrue, reason: parent.code);
    final child = call(creating, 'remember-child', 'remember', {
      'collection': 'our_story', 'kind': 'episode', 'text': '我们谈过日常安排',
      'sources': <String>[], 'references': [parent.targetId],
    });
    expect(child.applied, isTrue, reason: child.code);
    expect(actualCard(parent.targetId!)['evidence'], isEmpty);
    expect(actualCard(child.targetId!)['evidence'], isEmpty);
    final rootBefore = actualCard(root.targetId!);
    expect((rootBefore['evidence'] as List).cast<MemoryRow>().single['message_id'], original['id']);
    store.closeAgentTurn(creating);
    final waiting = sayAs('waiting-original', '我开始学长笛。', role);
    store.deleteCard(id: parent.targetId!, expectedRowRev: actualCard(parent.targetId!)['row_rev']! as int);
    expect(store.cards().map((row) => row['id']), unorderedEquals([root.targetId, child.targetId]));
    expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'pending');
    reopen();
    final stale = store.staleMemoryTargets(characterId: role);
    expect(stale.single['id'], child.targetId);
    expect(stale.single['reason'], 'reference_changed');
    store.deleteCard(id: child.targetId!, expectedRowRev: stale.single['row_rev']! as int);
    expect(store.cards().single['id'], root.targetId);
    expect(actualCard(root.targetId!), rootBefore);
    expect(store.messages().singleWhere((row) => row['id'] == original['id']), allOf(
      containsPair('text', original['text']), containsPair('source_rev', 1), containsPair('extraction_state', 'pending'),
    ));
    reopen();
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    );
    expect(claim, isNotNull);
    expect(claim!['source_revisions'], {original['id']: 1, waiting['id']: 1});
    final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
    expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [original['id'], waiting['id']]);
    grantMaintenance(extracting);
    final turn = extracting['id']! as String;
    final retained = call(turn, 'retain-root-proof', 'remember', {
      'card': root.targetId, 'text': rootBefore['text'], 'source': original['id'],
    });
    expect(retained.applied, isTrue, reason: retained.code);
    final remembered = call(turn, 'remember-waiting', 'remember', {'text': waiting['text'], 'source': waiting['id']});
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.finishAgentMaintenance(turnId: turn, complete: true);
    expect(store.cards().map((row) => row['text']), unorderedEquals([rootBefore['text'], waiting['text']]));
    for (final source in [original, waiting]) {
      expect(store.messages().singleWhere((row) => row['id'] == source['id'])['extraction_state'], 'done');
    }
    expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
    expect(store.messages(forModel: true), isEmpty);
  });

  for (final fixture in [
    (name: 'new fact', original: '我喜欢红茶。', fact: '我喜欢红茶', edited: '我开始学长笛。', retires: false),
    (name: 'still contains root', original: '我喜欢红茶。', fact: '我喜欢红茶', edited: '我喜欢红茶，也开始学长笛。', retires: false),
    (name: 'equivalent summary source', original: '红茶是我最喜欢的茶。', fact: '我最喜欢红茶', edited: '红茶是我最喜欢的茶。 ', retires: true),
  ]) {
    test('deleting a merged OR fact handles an edited source: ${fixture.name}', () {
      final original = say('edited-proof', fixture.original);
      final creating = begin(original);
      final first = call(creating, 'remember-first', 'remember', {'text': fixture.fact});
      expect(first.applied, isTrue, reason: first.code);
      store.closeAgentTurn(creating);
      final alternate = say('retained-proof', '${fixture.fact}。');
      final joining = begin(alternate, [actualCard(first.targetId!)]);
      final second = call(joining, 'remember-alternative', 'remember', {'text': fixture.fact});
      expect(second.applied, isTrue, reason: second.code);
      final merged = call(joining, 'merge-or-proofs', 'merge', {'card': first.targetId, 'from': [second.targetId]});
      expect(merged.applied, isTrue, reason: merged.code);
      expect(merged.changedCardIds, unorderedEquals([first.targetId, second.targetId]));
      expect(store.isAgentTurnCurrent(joining), isTrue);
      store.closeAgentTurn(joining);
      expect(store.cards().single['id'], first.targetId);
      final groups = <String, Set<Object?>>{};
      for (final proof in (actualCard(first.targetId!)['evidence'] as List).cast<MemoryRow>()) {
        (groups[proof['support_group']! as String] ??= {}).add(proof['message_id']);
      }
      expect(groups.values, unorderedEquals([{original['id']}, {alternate['id']}]));
      final equivalent = normalizeMemoryText(fixture.original) == normalizeMemoryText(fixture.edited);
      expect(equivalent, fixture.name == 'equivalent summary source');
      final edited = store.editMessage(id: original['id']! as String, expectedSourceRev: 1, text: fixture.edited);
      expect(edited['source_rev'], 2);
      expect(edited['first_seq'], original['first_seq']);
      expect(edited['said_at_utc'], original['said_at_utc']);
      final current = actualCard(first.targetId!);
      expect(current['status'], 'current');
      expect(current['eligible'], isTrue);
      final evidence = (current['evidence'] as List).cast<MemoryRow>();
      expect(evidence.map((row) => row['message_id']), contains(alternate['id']));
      if (!equivalent) {
        // New content must withdraw its old proof; the equivalent-edit case
        // only fixes the later deletion behavior, not an internal proof shape.
        expect(evidence.single['message_id'], alternate['id']);
      }
      expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'pending');
      final waiting = say('waiting-original', '我周末参加合唱。');
      store.deleteCard(id: first.targetId!, expectedRowRev: current['row_rev']! as int);
      expect(store.cards(), isEmpty);
      expect(store.messages().singleWhere((row) => row['id'] == original['id']), allOf(
        containsPair('source_rev', 2), containsPair('text', fixture.edited),
        containsPair('extraction_state', fixture.retires ? 'skipped' : 'pending'),
      ));
      if (fixture.retires) {
        expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_reason'], 'history_cutoff');
      }
      expect(store.messages().singleWhere((row) => row['id'] == alternate['id'])['extraction_reason'], 'history_cutoff');
      expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'pending');
      reopen();
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      );
      expect(claim, isNotNull);
      expect(claim!['source_revisions'], {if (!fixture.retires) original['id']: 2, waiting['id']: 1});
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
      expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [
        if (!fixture.retires) original['id'], waiting['id'],
      ]);
      final turn = extracting['id']! as String;
      final remainingText = fixture.name == 'still contains root' ? '我开始学长笛。' : fixture.edited;
      if (!fixture.retires) {
        final remembered = call(turn, 'remember-new-fact', 'remember', {'text': remainingText, 'source': original['id']});
        expect(remembered.applied, isTrue, reason: remembered.code);
        expect((actualCard(remembered.targetId!)['evidence'] as List).cast<MemoryRow>().single['source_rev'], 2);
      }
      final remembered = call(turn, 'remember-waiting', 'remember', {'text': waiting['text'], 'source': waiting['id']});
      expect(remembered.applied, isTrue, reason: remembered.code);
      store.finishAgentMaintenance(turnId: turn, complete: true);
      expect(store.cards().map((row) => row['text']), unorderedEquals([
        if (!fixture.retires) remainingText, waiting['text'],
      ]));
      expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'],
          fixture.retires ? 'skipped' : 'done');
      expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'done');
      expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
      expect(store.messages(forModel: true), isEmpty);
    });
  }

  for (final retired in [false, true]) {
    test('equivalent screen edits preserve their retirement reason (history cutoff: $retired)', () {
      final role = character('local:screen-retirement');
      store.setScreenMemoryEnabled(true);
      final original = sayAs('screen:retired-caption', '屏幕上有 IPAD 阅读页。', role, role: 'assistant');
      final waiting = sayAs('waiting-original', '我开始学长笛。', role);
      String? manualId;
      if (retired) {
        final claim = store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
        );
        expect(claim, isNotNull);
        final creating = store.beginAgentMaintenance(kind: 'extract', claimId: claim!['id']! as String, characterId: role);
        expect((creating['sources'] as List<MemoryRow>).map((row) => row['id']), [original['id'], waiting['id']]);
        final turn = creating['id']! as String;
        final saved = call(turn, 'remember-screen', 'remember', {
          'collection': 'our_story', 'kind': 'episode', 'text': original['text'], 'source': original['id'],
        });
        expect(saved.applied, isTrue, reason: saved.code);
        manualId = saved.targetId!;
        final before = actualCard(manualId);
        expect((before['evidence'] as List).cast<MemoryRow>().single['message_id'], original['id']);
        store.saveManual(
          CompanionMemory(id: manualId, text: '我们改为聊纸质书。', kind: 'episode'),
          expectedRowRev: before['row_rev']! as int, currentValueChange: true, realityKnown: true,
        );
        expect(actualCard(manualId)['manual'], isTrue);
        expect(actualCard(manualId)['evidence'], isEmpty);
        expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_reason'], 'history_cutoff');
        expect(store.isAgentTurnCurrent(turn), isFalse);
        store.finishAgentMaintenance(turnId: turn, complete: false);
        expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'pending');
      }
      expect(store.archive['history_after_seq']! as int, lessThan(original['first_seq']! as int));
      store.setScreenMemoryEnabled(false);
      const firstEdit = '屏幕上有 ipad 阅读页。';
      const secondEdit = '屏幕上有  ipad 阅读页。';
      expect(normalizeMemoryText(firstEdit), normalizeMemoryText(original['text']! as String));
      expect(normalizeMemoryText(secondEdit), normalizeMemoryText(firstEdit));
      expect(store.editMessage(id: original['id']! as String, expectedSourceRev: 1, text: firstEdit)['source_rev'], 2);
      expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'skipped');
      store.setScreenMemoryEnabled(true);
      final edited = store.editMessage(id: original['id']! as String, expectedSourceRev: 2, text: secondEdit);
      expect(edited['source_rev'], 3);
      expect(edited['first_seq'], original['first_seq']);
      expect(edited['said_at_utc'], original['said_at_utc']);
      final revision = store.messages().singleWhere((row) => row['id'] == original['id']);
      expect(revision['extraction_state'], 'skipped');
      expect(revision['extraction_reason'], retired ? 'history_cutoff' : 'screen_memory_disabled');
      if (manualId != null) {
        store.deleteCard(id: manualId, expectedRowRev: actualCard(manualId)['row_rev']! as int);
        expect(store.cards(), isEmpty);
      }
      reopen();
      store.setScreenMemoryEnabled(true);
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      );
      expect(claim, isNotNull);
      expect(claim!['source_revisions'], {waiting['id']: 1});
      final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
      expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [waiting['id']]);
      final turn = extracting['id']! as String;
      expect(call(turn, 'remember-retired-screen', 'remember', {
        'collection': 'our_story', 'kind': 'episode', 'text': secondEdit, 'source': original['id'],
      }).applied, isFalse);
      final remembered = call(turn, 'remember-waiting', 'remember', {'text': waiting['text'], 'source': waiting['id']});
      expect(remembered.applied, isTrue, reason: remembered.code);
      store.finishAgentMaintenance(turnId: turn, complete: true);
      expect(store.cards().map((row) => row['text']), [waiting['text']]);
      expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'skipped');
      expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'done');
      expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
      if (retired) {
        expect(store.messages(forModel: true), isEmpty);
      }
    });
  }

  for (final kind in ['extract', 'organize']) {
    for (final (cutoff, newFact) in [(false, false), (false, true), (true, false)]) {
      test('$kind context after off/on edits (history cutoff: $cutoff, new fact: $newFact)', () {
        now = DateTime.utc(2026, 12, 1, 15, 30).millisecondsSinceEpoch;
        final role = character('local:cutoff-context');
        final screen = sayAs('screen:host:before', '屏幕上有 IPAD 阅读页。', role, role: 'assistant');
        final initial = store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
        );
        expect(initial, isNotNull);
        final creating = store.beginAgentMaintenance(
          kind: 'extract', claimId: initial!['id']! as String, characterId: role,
        );
        final turnId = creating['id']! as String;
        if (cutoff) {
          final saved = call(turnId, 'remember-screen', 'remember', {
            'source': screen['id'], 'text': screen['text'], 'collection': 'our_story', 'kind': 'episode',
          });
          expect(saved.applied, isTrue, reason: saved.code);
          final before = actualCard(saved.targetId!);
          store.saveManual(
            CompanionMemory(id: saved.targetId!, text: '我们改为聊纸质书。', kind: 'episode'),
            expectedRowRev: before['row_rev']! as int, currentValueChange: true, realityKnown: true,
          );
          expect(actualCard(saved.targetId!)['evidence'], isEmpty);
          expect(store.messages().single['extraction_reason'], 'history_cutoff');
        }
        store.finishAgentMaintenance(turnId: turnId, complete: !cutoff);

        store.setScreenMemoryEnabled(false);
        const firstEdit = '屏幕上有 ipad 阅读页。';
        final secondEdit = newFact ? '屏幕上有一幅灯塔地图。' : '屏幕上有  ipad 阅读页。';
        expect(normalizeMemoryText(firstEdit), normalizeMemoryText(screen['text']! as String));
        expect(normalizeMemoryText(secondEdit) == normalizeMemoryText(firstEdit), !newFact);
        store.editMessage(id: screen['id']! as String, expectedSourceRev: 1, text: firstEdit);
        store.setScreenMemoryEnabled(true);
        final edited = store.editMessage(id: screen['id']! as String, expectedSourceRev: 2, text: secondEdit);
        expect(edited['source_rev'], 3);
        expect(edited['first_seq'], screen['first_seq']);
        expect(edited['said_at_utc'], screen['said_at_utc']);
        expect(store.archive['history_after_seq']! as int, lessThan(screen['first_seq']! as int));
        expect(store.messages().single['extraction_state'], newFact ? 'pending' : 'skipped');
        final reason = cutoff ? 'history_cutoff' : newFact ? null : 'screen_memory_disabled';
        expect(store.messages().single['extraction_reason'], reason);
        if (newFact) {
          // Finish the live revision so extraction must add it as optional
          // reply context, rather than merely include it as pending input.
          final pending = store.nextAgentMaintenance(
            kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
          );
          expect(pending, isNotNull);
          final extracting = store.beginAgentMaintenance(
            kind: 'extract', claimId: pending!['id']! as String, characterId: role,
          );
          store.finishAgentMaintenance(turnId: extracting['id']! as String, complete: true);
        }

        now += 3000;
        final user = sayAs('user:host:reply', '我现在开始学长笛。', role);
        if (kind == 'organize') now += const Duration(hours: 25).inMilliseconds;
        final claim = store.nextAgentMaintenance(
          kind: kind, offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
        );
        expect(claim, isNotNull);
        if (kind == 'extract') {
          expect(claim!['source_revisions'], {if (newFact) screen['id']: 3, user['id']: 1});
        }
        for (final scope in <String?>[if (kind == 'organize') null, role]) {
          final current = store.beginAgentMaintenance(
            kind: kind, claimId: claim!['id']! as String, characterId: scope,
          );
          final sources = current['sources'] as List<MemoryRow>;
          expect(sources.map((row) => row['id']), [if (newFact) screen['id'], user['id']]);
          expect(sources.singleWhere((row) => row['id'] == user['id'])['text'], user['text']);
          if (newFact) {
            expect(sources.first['source_rev'], 3);
            expect(sources.first['text'], secondEdit);
          }
          store.finishAgentMaintenance(turnId: current['id']! as String, complete: true);
        }
        expect(store.messages().first['extraction_reason'], reason);
      });
    }
  }

  test('a new fact revision cannot inherit an older cleanup origin through a later formatting edit', () {
    final original = say('edited-proof', '红茶是我最喜欢的茶。');
    final creating = begin(original);
    final first = call(creating, 'remember-first', 'remember', {'text': '我最喜欢红茶'});
    expect(first.applied, isTrue, reason: first.code);
    store.closeAgentTurn(creating);
    final alternate = say('retained-proof', '我最喜欢红茶。');
    final joining = begin(alternate, [actualCard(first.targetId!)]);
    final second = call(joining, 'remember-alternative', 'remember', {'text': '我最喜欢红茶'});
    expect(second.applied, isTrue, reason: second.code);
    final merged = call(joining, 'merge-or-proofs', 'merge', {'card': first.targetId, 'from': [second.targetId]});
    expect(merged.applied, isTrue, reason: merged.code);
    expect(merged.changedCardIds, unorderedEquals([first.targetId, second.targetId]));
    store.closeAgentTurn(joining);
    final groups = <String, Set<Object?>>{};
    for (final proof in (actualCard(first.targetId!)['evidence'] as List).cast<MemoryRow>()) {
      (groups[proof['support_group']! as String] ??= {}).add(proof['message_id']);
    }
    expect(groups.values, unorderedEquals([{original['id']}, {alternate['id']}]));
    const newFact = '我开始学长笛。';
    final changed = store.editMessage(id: original['id']! as String, expectedSourceRev: 1, text: newFact);
    expect(changed['source_rev'], 2);
    expect(normalizeMemoryText(newFact), isNot(normalizeMemoryText(original['text']! as String)));
    final formatted = store.editMessage(id: original['id']! as String, expectedSourceRev: 2, text: '$newFact ');
    expect(formatted['source_rev'], 3);
    expect(formatted['first_seq'], original['first_seq']);
    expect(normalizeMemoryText(formatted['text']! as String), normalizeMemoryText(newFact));
    final current = actualCard(first.targetId!);
    expect(current['status'], 'current');
    expect((current['evidence'] as List).cast<MemoryRow>().single['message_id'], alternate['id']);
    expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'pending');
    final waiting = say('waiting-original', '我周末参加合唱。');
    store.deleteCard(id: first.targetId!, expectedRowRev: current['row_rev']! as int);
    expect(store.cards(), isEmpty);
    expect(store.messages().singleWhere((row) => row['id'] == original['id']), allOf(
      containsPair('source_rev', 3), containsPair('text', '$newFact '), containsPair('extraction_state', 'pending'),
    ));
    expect(store.messages().singleWhere((row) => row['id'] == alternate['id'])['extraction_reason'], 'history_cutoff');
    reopen();
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    );
    expect(claim, isNotNull);
    expect(claim!['source_revisions'], {original['id']: 3, waiting['id']: 1});
    final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
    expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [original['id'], waiting['id']]);
    final turn = extracting['id']! as String;
    final retained = call(turn, 'remember-new-fact', 'remember', {'text': newFact, 'source': original['id']});
    expect(retained.applied, isTrue, reason: retained.code);
    expect((actualCard(retained.targetId!)['evidence'] as List).cast<MemoryRow>().single['source_rev'], 3);
    final remembered = call(turn, 'remember-waiting', 'remember', {'text': waiting['text'], 'source': waiting['id']});
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.finishAgentMaintenance(turnId: turn, complete: true);
    expect(store.cards().map((row) => row['text']), unorderedEquals([newFact, waiting['text']]));
    for (final source in [original, waiting]) {
      expect(store.messages().singleWhere((row) => row['id'] == source['id'])['extraction_state'], 'done');
    }
    expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
    expect(store.messages(forModel: true), isEmpty);
  });

  test('v17 cleanup upgrade preserves current direct origins without guessing withdrawn ones', () {
    final original = say('old-edited-proof', '红茶是我最喜欢的茶。');
    final creating = begin(original);
    final first = call(creating, 'remember-first', 'remember', {'text': '我最喜欢红茶'});
    expect(first.applied, isTrue, reason: first.code);
    store.closeAgentTurn(creating);
    final alternate = say('old-retained-proof', '我最喜欢红茶。');
    final joining = begin(alternate, [actualCard(first.targetId!)]);
    final second = call(joining, 'remember-alternative', 'remember', {'text': '我最喜欢红茶'});
    expect(second.applied, isTrue, reason: second.code);
    final merged = call(joining, 'merge-or-proofs', 'merge', {'card': first.targetId, 'from': [second.targetId]});
    expect(merged.applied, isTrue, reason: merged.code);
    expect(merged.changedCardIds, unorderedEquals([first.targetId, second.targetId]));
    store.closeAgentTurn(joining);
    const newFact = '我开始学长笛。';
    store.editMessage(id: original['id']! as String, expectedSourceRev: 1, text: newFact);
    expect(actualCard(first.targetId!)['status'], 'current');
    expect((actualCard(first.targetId!)['evidence'] as List).cast<MemoryRow>().single['message_id'], alternate['id']);

    final direct = say('old-current-proof', '我每周都会去爬山。');
    final saving = begin(direct);
    final independent = call(saving, 'remember-current-proof', 'remember', {'text': '我每周爬山'});
    expect(independent.applied, isTrue, reason: independent.code);
    store.closeAgentTurn(saving);
    expect((actualCard(independent.targetId!)['evidence'] as List).cast<MemoryRow>().single['message_id'], direct['id']);
    final messagesBefore = store.messages();
    const originsSql = 'SELECT card_id,message_id,proof_withdrawn FROM memory_card_cleanup_sources ORDER BY card_id,message_id';
    final originsBefore = [for (final row in database.select(originsSql)) {...row}];
    expect(originsBefore.singleWhere((row) => row['card_id'] == first.targetId && row['message_id'] == original['id'])
        ['proof_withdrawn'], 1);
    // Reconstruct only the actual v17 structure from API-produced relations.
    // No event, proof, source revision or cleanup identity is synthesized.
    store.close();
    final oldDatabase = sqlite3.open('${directory.path}/memory.sqlite');
    try {
      restoreOldMemorySchema(oldDatabase, 17);
      expect(oldDatabase.select('PRAGMA table_info(memory_card_cleanup_sources)').map((row) => row['name']),
          ['card_id', 'message_id', 'proof_withdrawn']);
      expect([for (final row in oldDatabase.select(originsSql)) {...row}], originsBefore);
      expect(oldDatabase.select('PRAGMA foreign_key_check'), isEmpty);
    } finally {
      oldDatabase.close();
    }
    open();
    expect(store.messages(), messagesBefore);
    expect(database.select('PRAGMA foreign_key_check'), isEmpty);
    expect(actualCard(first.targetId!)['status'], 'current');
    expect(actualCard(independent.targetId!)['status'], 'current');

    final edited = store.editMessage(id: original['id']! as String, expectedSourceRev: 2, text: '$newFact ');
    expect(edited['source_rev'], 3);
    expect(normalizeMemoryText(edited['text']! as String), normalizeMemoryText(newFact));
    final reformatted = store.editMessage(id: direct['id']! as String, expectedSourceRev: 1, text: '${direct['text']} ');
    expect(reformatted['source_rev'], 2);
    expect(normalizeMemoryText(reformatted['text']! as String), normalizeMemoryText(direct['text']! as String));
    final waiting = say('waiting-original', '我周末参加合唱。');
    store.deleteCard(id: independent.targetId!, expectedRowRev: actualCard(independent.targetId!)['row_rev']! as int);
    expect(store.messages().singleWhere((row) => row['id'] == direct['id']), allOf(
      containsPair('source_rev', 2), containsPair('extraction_state', 'skipped'),
      containsPair('extraction_reason', 'history_cutoff'),
    ));
    store.deleteCard(id: first.targetId!, expectedRowRev: actualCard(first.targetId!)['row_rev']! as int);
    expect(store.cards(includeInactive: true), isEmpty);
    expect(store.messages().singleWhere((row) => row['id'] == original['id']), allOf(
      containsPair('source_rev', 3), containsPair('text', '$newFact '), containsPair('extraction_state', 'pending'),
    ));
    expect(store.messages().singleWhere((row) => row['id'] == alternate['id'])['extraction_reason'], 'history_cutoff');
    expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'pending');
    reopen();
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    );
    expect(claim, isNotNull);
    expect(claim!['source_revisions'], {original['id']: 3, waiting['id']: 1});
    final extracting = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
    expect((extracting['sources'] as List<MemoryRow>).map((row) => row['id']), [original['id'], waiting['id']]);
    final turn = extracting['id']! as String;
    final retained = call(turn, 'remember-new-fact', 'remember', {'text': newFact, 'source': original['id']});
    expect(retained.applied, isTrue, reason: retained.code);
    final remembered = call(turn, 'remember-waiting', 'remember', {'text': waiting['text'], 'source': waiting['id']});
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.finishAgentMaintenance(turnId: turn, complete: true);
    expect(store.cards().map((row) => row['text']), unorderedEquals([newFact, waiting['text']]));
    for (final source in [original, waiting]) {
      expect(store.messages().singleWhere((row) => row['id'] == source['id'])['extraction_state'], 'done');
    }
    expect(store.messages().singleWhere((row) => row['id'] == direct['id'])['extraction_state'], 'skipped');
    expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
  });

  test('disabling an unserved organize capture keeps a screen source explicitly retired', () {
    final role = character('local:organize-screen-retirement');
    store.setScreenMemoryEnabled(true);
    final original = store.submitMessage(
      id: 'screen:organize-retired-caption', sessionId: 'light:agent', role: 'assistant',
      text: '屏幕上有 IPAD 阅读页。', saidAtUtc: now - const Duration(days: 1).inMilliseconds,
      offsetMinutes: 0, characterId: role,
    );
    final waiting = sayAs('waiting-original', '我开始学长笛。', role);
    final extracting = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    );
    expect(extracting, isNotNull);
    final creating = store.beginAgentMaintenance(kind: 'extract', claimId: extracting!['id']! as String, characterId: role);
    expect((creating['sources'] as List<MemoryRow>).map((row) => row['id']), [original['id'], waiting['id']]);
    final turn = creating['id']! as String;
    final saved = call(turn, 'remember-screen', 'remember', {
      'collection': 'our_story', 'kind': 'episode', 'text': original['text'], 'source': original['id'],
    });
    expect(saved.applied, isTrue, reason: saved.code);
    final before = actualCard(saved.targetId!);
    store.saveManual(
      CompanionMemory(id: saved.targetId!, text: '我们改为聊纸质书。', kind: 'episode'),
      expectedRowRev: before['row_rev']! as int, currentValueChange: true, realityKnown: true,
    );
    expect(actualCard(saved.targetId!)['evidence'], isEmpty);
    expect(store.isAgentTurnCurrent(turn), isFalse);
    store.finishAgentMaintenance(turnId: turn, complete: false);
    expect(store.messages().singleWhere((row) => row['id'] == original['id']), allOf(
      containsPair('extraction_state', 'skipped'), containsPair('extraction_reason', 'history_cutoff'),
    ));
    expect(store.archive['history_after_seq']! as int, lessThan(original['first_seq']! as int));
    expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'pending');
    // The real previous-day opportunity captures A without serving a role.
    // No fabricated organize receipt or direct event update is involved.
    final organizing = store.nextAgentMaintenance(
      kind: 'organize', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    );
    expect(organizing, isNotNull);
    expect(organizing!['source_revisions'], {original['id']: 1});
    expect(organizing['scope_characters'], contains(role));
    expect(organizing['completed_scopes'], isEmpty);
    store.setScreenMemoryEnabled(false);
    expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'skipped');
    store.setScreenMemoryEnabled(true);
    const editedText = '屏幕上有 ipad 阅读页。';
    expect(normalizeMemoryText(editedText), normalizeMemoryText(original['text']! as String));
    final edited = store.editMessage(id: original['id']! as String, expectedSourceRev: 1, text: editedText);
    expect(edited['source_rev'], 2);
    expect(edited['first_seq'], original['first_seq']);
    expect(edited['said_at_utc'], original['said_at_utc']);
    expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'skipped');
    store.deleteCard(id: saved.targetId!, expectedRowRev: actualCard(saved.targetId!)['row_rev']! as int);
    expect(store.cards(), isEmpty);
    reopen();
    store.setScreenMemoryEnabled(true);
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    );
    expect(claim, isNotNull);
    expect(claim!['source_revisions'], {waiting['id']: 1});
    final current = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
    expect((current['sources'] as List<MemoryRow>).map((row) => row['id']), [waiting['id']]);
    final remembered = call(current['id']! as String, 'remember-waiting', 'remember', {
      'text': waiting['text'], 'source': waiting['id'],
    });
    expect(remembered.applied, isTrue, reason: remembered.code);
    store.finishAgentMaintenance(turnId: current['id']! as String, complete: true);
    expect(store.cards().single['text'], waiting['text']);
    expect(store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'skipped');
    expect(store.messages().singleWhere((row) => row['id'] == waiting['id'])['extraction_state'], 'done');
    expect(store.nextBatch(forceTail: true, estimateTokens: (text) => text.length), isNull);
    expect(store.messages(forModel: true), isEmpty);
  });

  test('turn revision follows visible writes, including raw writes from another connection', () {
    final other = sqlite3.open('${directory.path}/memory.sqlite');
    addTearDown(other.close);
    expect(store.hasControlRevision(0), isTrue);

    other.execute('BEGIN IMMEDIATE');
    other.execute('UPDATE memory_archive SET control_revision=1');
    expect(store.hasControlRevision(0), isTrue);
    other.execute('COMMIT');
    expect(store.hasControlRevision(0), isFalse);
    expect(store.hasControlRevision(1), isTrue);

    database.execute('BEGIN IMMEDIATE');
    database.execute('UPDATE memory_archive SET control_revision=2');
    expect(store.hasControlRevision(2), isTrue);
    database.execute('ROLLBACK');
    expect(store.hasControlRevision(1), isTrue);
  });

  test('structured corrections use current references without reparsing the user sentence', () {
    final card = seed('面试安排在周四');
    final source = say('source', '我把面试改成周五了，稍后再确认。');
    final turn = begin(source, [card]);
    final before = store.archive['control_revision'];
    final first = call(turn, 'revise-1', 'revise', {'card': card['id'], 'text': '面试安排在周五'});
    expect(first.applied, isTrue);
    expect(first.beforeControlRevision, before);
    expect(first.controlRevision, (before! as int) + 1);
    expect(first.currentCardRevisions[card['id']], 2);
    final second = call(turn, 'revise-2', 'revise', {'card': card['id'], 'text': '面试安排在周五下午'});
    expect(second.applied, isTrue);
    expect(second.beforeControlRevision, first.controlRevision);
    expect(second.currentCardRevisions[card['id']], 3);
    expect(store.cards().single['text'], '面试安排在周五下午');
    expect((store.cards().single['evidence'] as List).single, containsPair('message_id', 'source'));
    expect(store.messages().single['text'], source['text']);
    expect(
      store.beginAgentTurn(messageId: 'source', expectedSourceRev: 1, shownCardRevisions: const {})['changed_cards'],
      [card['id']],
    );

    // Changing an existing automatic card must inherit the new topic, even
    // when its previous topic is equally quiet and later explicitly restored.
    store.closeAgentTurn(turn);
    final coffeeMaking = begin(say('rewrite-coffee-source', '我喝咖啡不加糖。'));
    final coffeeCard = call(coffeeMaking, 'rewrite-coffee', 'remember', {
      'text': '我喝咖啡不加糖。',
      'keywords': ['咖啡'],
    }).targetId!;
    expect(call(coffeeMaking, 'rewrite-coffee-never', 'quiet', {'card': coffeeCard, 'mode': 'never'}).applied, isTrue);
    store.closeAgentTurn(coffeeMaking);
    final coffeeTopic = actualCard(coffeeCard)['topic_id'];
    final interviewSource = say('rewrite-interview-source', '面试安排在周五下午。');
    final interview = begin(interviewSource, [actualCard(card['id']! as String)]);
    expect(
      call(interview, 'rewrite-interview-keyword', 'remember', {
        'card': card['id'],
        'text': '面试安排在周五下午',
        'keywords': ['面试'],
      }).applied,
      isTrue,
    );
    expect(call(interview, 'rewrite-interview-never', 'quiet', {'card': card['id'], 'mode': 'never'}).applied, isTrue);
    store.closeAgentTurn(interview);
    final interviewTopic = actualCard(card['id']! as String)['topic_id'];
    final controlsBeforeRewrite = store.topicControls();
    const rewrittenText = '我最近的咖啡甜度是无糖';
    final rewritingSource = say('rewrite-current-source', rewrittenText);
    final rewriting = begin(rewritingSource, [actualCard(card['id']! as String)]);
    final rewritten = call(rewriting, 'rewrite-existing', 'remember', {
      'card': card['id'],
      'text': rewrittenText,
      'keywords': ['无糖'],
    });
    expect(rewritten.applied, isTrue);
    expect(rewritten.changedCardIds, [card['id']]);
    final rewrittenCard = actualCard(card['id']! as String);
    expect(rewrittenCard['manual'], isFalse);
    expect(rewrittenCard['topic_id'], coffeeTopic);
    expect(rewrittenCard['topic_mode'], 'never');
    expect((rewrittenCard['evidence'] as List).single, containsPair('message_id', rewritingSource['id']));
    expect(store.topicControls(), controlsBeforeRewrite);
    expect(store.cards(includeInactive: true).where((row) => row['topic_id'] == interviewTopic), isEmpty);
    store.closeAgentTurn(rewriting);
    final restoringOld = begin(say('rewrite-restore-old-source', '面试以后可以聊了。'));
    final oldControl = call(restoringOld, 'rewrite-read-old', 'recall', {'query': '面试'});
    expect(oldControl.recalledControl, {
      'topic_id': interviewTopic,
      'mode': 'never',
      'anchors': ['面试'],
      'character_id': null,
    });
    expect(
      call(restoringOld, 'rewrite-restore-old', 'quiet', {'topic': interviewTopic, 'mode': 'normal'}).applied,
      isTrue,
    );
    expect(actualCard(card['id']! as String), rewrittenCard);
    expect(actualCard(coffeeCard)['topic_mode'], 'never');
    expect(explicitMemoryTopics('无糖', store.cards()), isEmpty);
    final afterOldRestore = selectMemoryContext(
      store.memoryRetrievalCandidates(characterId: null),
      input: '无糖',
      nowMs: now,
      controlRevision: store.archive['control_revision']! as int,
    );
    expect(afterOldRestore.ids, isNot(contains(card['id'])));
    expect(afterOldRestore.block, isNot(contains(rewrittenText)));
    expect(store.requests(), isEmpty);
  });

  test('new cards inherit only their exact character control and ambiguous controls write no card', () {
    final a = character('local:topic-a');
    final b = character('local:topic-b');
    final first = begin(sayAs('a-first', '我们周五一起复诊。', a));
    final saved = call(first, 'remember-a', 'remember', {
      'collection': 'our_story',
      'text': '我们周五一起复诊。',
      'keywords': ['复诊'],
    });
    expect(saved.applied, isTrue);
    expect(call(first, 'quiet-a', 'quiet', {'card': saved.targetId, 'mode': 'never'}).applied, isTrue);
    final privateTopic = actualCard(saved.targetId!)['topic_id'];

    final same = begin(sayAs('a-later', '我们周六一起复诊。', a));
    final sameCard = call(same, 'remember-a-later', 'remember', {
      'collection': 'our_story',
      'text': '我们周六一起复诊。',
      'keywords': ['复诊'],
    });
    expect(sameCard.applied, isTrue);
    expect(actualCard(sameCard.targetId!)['topic_id'], privateTopic);
    expect(actualCard(sameCard.targetId!)['topic_mode'], 'never');
    final other = begin(sayAs('b-first', '我们周六一起复诊。', b));
    final otherCard = call(other, 'remember-b', 'remember', {
      'collection': 'our_story',
      'text': '我们周六一起复诊。',
      'keywords': ['复诊'],
    });
    expect(otherCard.applied, isTrue);
    expect(actualCard(otherCard.targetId!)['topic_id'], isNot(privateTopic));
    expect(actualCard(otherCard.targetId!)['topic_mode'], 'normal');
    final shared = begin(sayAs('shared-first', '我周六复诊。', a));
    final sharedCard = call(shared, 'remember-shared', 'remember', {
      'text': '你周六复诊。',
      'keywords': ['复诊'],
    });
    expect(sharedCard.applied, isTrue);
    expect(actualCard(sharedCard.targetId!)['character_id'], isNull);
    expect(actualCard(sharedCard.targetId!)['topic_id'], isNot(privateTopic));
    expect(actualCard(sharedCard.targetId!)['topic_mode'], 'normal');

    // Two independently controlled shared topics are real public-tool effects.
    // Neither a role mismatch nor ambiguous anchors can invent a new success.
    final setup = begin(say('independent', '修琴周六完成，陶杯周日烧好。'));
    final music = call(setup, 'music', 'remember', {
      'text': '修琴周六完成。',
      'keywords': ['修琴'],
    });
    final pottery = call(setup, 'pottery', 'remember', {
      'text': '陶杯周日烧好。',
      'keywords': ['陶杯'],
    });
    expect(music.applied, isTrue);
    expect(pottery.applied, isTrue);
    expect(actualCard(music.targetId!)['topic_id'], isNot(actualCard(pottery.targetId!)['topic_id']));
    expect(call(setup, 'quiet-music', 'quiet', {'card': music.targetId, 'mode': 'never'}).applied, isTrue);
    expect(call(setup, 'quiet-pottery', 'quiet', {'card': pottery.targetId, 'mode': 'never'}).applied, isTrue);
    reopen();
    final attempt = begin(say('ambiguous', '修琴和陶杯以后再谈。'));
    final beforeCards = store.cards(includeInactive: true);
    final beforeArchive = store.archive;
    final rejected = call(attempt, 'ambiguous-write', 'remember', {
      'text': '修琴和陶杯以后再谈。',
      'keywords': ['修琴', '陶杯'],
    });
    expect(rejected.applied, isFalse);
    expect(rejected.code, 'ambiguous_controlled_topic');
    expect(rejected.changedCardIds, isEmpty);
    expect(rejected.targetId, isNull);
    expect(store.cards(includeInactive: true), beforeCards);
    expect(store.archive, beforeArchive);
    expect(store.agentToolCall(turnId: attempt, callId: 'ambiguous-write')!.state, 'ignored');

    // Three actual sources create independent topics before any star control.
    // Keep the original live-topic ambiguity above: restoring empty controls
    // must not guess that two independently controlled facts are one topic.
    final otherControls = store.topicControls();
    const starText = '我们喜欢一起看星星。';
    final stars = <String>[];
    for (final sourceId in const ['star-one', 'star-two', 'star-three']) {
      final making = begin(sayAs(sourceId, starText, a));
      final made = call(making, 'remember-star', 'remember', {
        'collection': 'our_story',
        'text': starText,
        'keywords': ['星星'],
      });
      expect(made.applied, isTrue);
      stars.add(made.targetId!);
      store.closeAgentTurn(making);
    }
    final starTopics = [for (final cardId in stars) actualCard(cardId)['topic_id']! as String];
    expect(starTopics.toSet(), hasLength(3));
    final quieting = begin(sayAs('stars-less', '以后少提星星。', a), stars.map(actualCard));
    expect(call(quieting, 'less-one', 'quiet', {'card': stars[0], 'mode': 'less'}).applied, isTrue);
    expect(call(quieting, 'less-two', 'quiet', {'card': stars[1], 'mode': 'less'}).applied, isTrue);
    expect(call(quieting, 'less-three', 'quiet', {'card': stars[2], 'mode': 'less'}).applied, isTrue);
    store.closeAgentTurn(quieting);
    final merging = begin(sayAs('stars-merge', '把同一件看星星的事合成一条。', a), stars.map(actualCard));
    final merged = call(merging, 'merge-three', 'merge', {'card': stars[0], 'from': stars.skip(1).toList()});
    expect(merged.applied, isTrue);
    expect(merged.changedCardIds, unorderedEquals(stars));
    expect(actualCard(stars[0])['topic_mode'], 'less');
    expect(store.cards(includeInactive: true).where((card) => stars.skip(1).contains(card['id'])), isEmpty);
    store.closeAgentTurn(merging);

    final restoringSource = sayAs('stars-allowed', '以后可以聊星星了，我们仍喜欢一起看星星。', a);
    final restoring = begin(restoringSource, [actualCard(stars[0])]);
    expect(call(restoring, 'normal-result', 'quiet', {'card': stars[0], 'mode': 'normal'}).applied, isTrue);
    final emptyTopics = starTopics.skip(1).toSet();
    final emptyControls = store.topicControls().where((row) => emptyTopics.contains(row['topic_id'])).toList();
    expect(emptyControls, hasLength(2));
    expect(emptyControls.every((row) => row['mode'] == 'less' && jsonEncode(row['anchors']) == '["星星"]'), isTrue);
    final stillAmbiguous = call(restoring, 'stars-before-read', 'remember', {
      'collection': 'our_story',
      'text': starText,
      'keywords': ['星星'],
    });
    expect(stillAmbiguous.code, 'ambiguous_controlled_topic');
    final cardsBeforeRestore = store.cards(includeInactive: true);
    final archiveBeforeRead = store.archive;
    expect(
      call(restoring, 'unread-topic', 'quiet', {'topic': starTopics[1], 'mode': 'normal'}).code,
      'topic_not_in_turn',
    );
    expect(store.archive, archiveBeforeRead);
    final otherRole = begin(sayAs('b-stars', '以后可以聊星星了。', b));
    final otherRead = call(otherRole, 'b-read-stars', 'recall', {'query': '星星'});
    expect(otherRead.applied, isTrue);
    expect(otherRead.recalledControl, isNull);
    expect(otherRead.recallSelection!.ids, isNot(contains(stars[0])));
    expect(
      call(otherRole, 'b-restore-stars', 'quiet', {'topic': starTopics[1], 'mode': 'normal'}).code,
      'topic_not_in_turn',
    );
    store.closeAgentTurn(otherRole);

    final beforeFirstRead = store.archive;
    final firstRead = call(restoring, 'read-star-control', 'recall', {'query': '星星'});
    expect(firstRead.applied, isTrue);
    expect(firstRead.changedCardIds, isEmpty);
    expect(firstRead.recallSelection!.ids, contains(stars[0]));
    final firstTopic = firstRead.recalledControl!['topic_id']! as String;
    expect(emptyTopics, contains(firstTopic));
    expect(firstRead.targetId, firstTopic);
    expect(firstRead.recalledControl, {
      'topic_id': firstTopic,
      'mode': 'less',
      'anchors': ['星星'],
      'character_id': a,
    });
    expect(store.archive, beforeFirstRead);
    final firstRestore = call(restoring, 'restore-first-control', 'quiet', {'topic': firstTopic, 'mode': 'normal'});
    expect(firstRestore.applied, isTrue);
    expect(firstRestore.changedCardIds, isEmpty);
    expect(firstRestore.targetId, firstTopic);
    final secondTopic = emptyTopics.singleWhere((topic) => topic != firstTopic);
    final oldRead = call(restoring, 'read-star-control', 'recall', {'query': '星星'});
    expect(oldRead.replayed, isTrue);
    expect(oldRead.targetId, firstTopic);
    expect(oldRead.recalledControl, isNull, reason: 'replaying a read cannot grant the next matching control');
    expect(
      call(restoring, 'second-without-read', 'quiet', {'topic': secondTopic, 'mode': 'normal'}).code,
      'topic_not_in_turn',
    );
    final secondRead = call(restoring, 'read-next-star-control', 'recall', {'query': '星星'});
    expect(secondRead.recalledControl, {
      'topic_id': secondTopic,
      'mode': 'less',
      'anchors': ['星星'],
      'character_id': a,
    });
    // This receipt really grants the still-quiet second control before cold
    // reopen. Reading its old identity must not reopen the closed execution.
    reopen();
    final closedRead = call(restoring, 'read-next-star-control', 'recall', {'query': '星星'});
    expect(closedRead.replayed, isTrue);
    expect(closedRead.targetId, secondTopic);
    expect(closedRead.recalledControl, isNull);
    expect(closedRead.recallSelection, isNull);
    expect(call(restoring, 'closed-restore', 'quiet', {'topic': secondTopic, 'mode': 'normal'}).code, 'turn_closed');
    final continuedSource = sayAs('stars-continue', '星星现在可以聊了，我们喜欢一起看星星。', a);
    final continued = begin(continuedSource);
    expect(
      call(continued, 'fresh-read-star-control', 'recall', {'query': '星星'}).recalledControl,
      secondRead.recalledControl,
    );
    final secondRestore = call(continued, 'restore-second-control', 'quiet', {'topic': secondTopic, 'mode': 'normal'});
    expect(secondRestore.applied, isTrue);
    expect(secondRestore.changedCardIds, isEmpty);
    final restoredArchive = store.archive;
    expect(
      call(continued, 'restore-second-control', 'quiet', {'topic': secondTopic, 'mode': 'normal'}).replayed,
      isTrue,
    );
    expect(store.archive, restoredArchive);
    expect(store.cards(includeInactive: true), cardsBeforeRestore);
    expect(store.topicControls(), otherControls);
    final afterRestore = call(continued, 'stars-after-restore', 'remember', {
      'collection': 'our_story',
      'text': starText,
      'keywords': ['星星'],
    });
    expect(afterRestore.applied, isTrue);
    expect(actualCard(afterRestore.targetId!)['topic_mode'], 'normal');
    expect(actualCard(afterRestore.targetId!)['character_id'], a);
    expect(
      store.beginAgentTurn(
        messageId: continuedSource['id']! as String,
        expectedSourceRev: 1,
        shownCardRevisions: const {},
      )['changed_cards'],
      [afterRestore.targetId],
    );

    // A live private topic now yields its real control receipt. Topic-only
    // writes still accept normal, not less; keep this private never control
    // for the shared manual-card isolation checks below.
    store.closeAgentTurn(continued);
    final liveSource = sayAs('live-topic-only', '以后可以聊复诊了。', a);
    final liveTurn = begin(liveSource);
    final liveRead = call(liveTurn, 'read-live-topic', 'recall', {'query': '复诊'});
    expect(liveRead.applied, isTrue);
    expect(liveRead.recalledControl, {
      'topic_id': privateTopic,
      'mode': 'never',
      'anchors': ['复诊'],
      'character_id': a,
    });
    expect(
      call(liveTurn, 'topic-less-is-not-normal', 'quiet', {'topic': privateTopic, 'mode': 'less'}).code,
      'invalid_mode',
    );
    expect(actualCard(saved.targetId!)['topic_mode'], 'never');
    expect(
      store.beginAgentTurn(
        messageId: liveSource['id']! as String,
        expectedSourceRev: 1,
        shownCardRevisions: const {},
      )['changed_cards'],
      isEmpty,
    );
    expect(actualCard(afterRestore.targetId!)['topic_mode'], 'normal');
    expect(store.topicControls(), otherControls);
    expect(store.requests(), isEmpty, reason: 'these are public SDK transactions, not HTTP request receipts');

    // The real editor creates a new shared manual card with no keywords. A
    // new fact is not permission to reopen an existing expression control.
    store.closeAgentTurn(liveTurn);
    const coffeeText = '我最近的咖啡甜度是无糖';
    final coffeeSource = begin(say('manual-coffee-source', coffeeText));
    final coffee = call(coffeeSource, 'remember-coffee', 'remember', {
      'text': coffeeText,
      'keywords': ['咖啡'],
    }).targetId!;
    store.closeAgentTurn(coffeeSource);
    final coffeeControl = begin(say('manual-coffee-control', '以后不要提咖啡了。'), [actualCard(coffee)]);
    expect(call(coffeeControl, 'quiet-coffee', 'quiet', {'card': coffee, 'mode': 'never'}).applied, isTrue);
    store.closeAgentTurn(coffeeControl);
    final coffeeBefore = actualCard(coffee);
    final controlsBeforeManual = store.topicControls();
    final manualCoffee = seed(coffeeText);
    expect(manualCoffee['collection'], 'about_you');
    expect(manualCoffee['character_id'], isNull);
    expect(manualCoffee['manual'], isTrue);
    expect(manualCoffee['keywords'], isEmpty);
    expect(manualCoffee['topic_id'], coffeeBefore['topic_id']);
    expect(manualCoffee['topic_mode'], 'never');
    expect(actualCard(coffee), coffeeBefore);
    expect(store.topicControls(), controlsBeforeManual);
    expect(explicitMemoryTopics('最近', store.cards()), isEmpty);
    final ordinary = selectMemoryContext(
      store.memoryRetrievalCandidates(characterId: null),
      input: '最近',
      nowMs: now,
      controlRevision: store.archive['control_revision']! as int,
    );
    expect(ordinary.ids, isNot(contains(manualCoffee['id'])));
    expect(ordinary.block, isNot(contains(coffeeText)));

    // The existing clinic control belongs to a, while its shared card remains
    // normal. A manual shared card must not inherit a private role's control.
    final privateBefore = actualCard(saved.targetId!);
    final sharedBefore = actualCard(sharedCard.targetId!);
    final manualShared = seed('我们周六一起复诊。', keywords: ['复诊']);
    expect(manualShared['character_id'], isNull);
    expect(manualShared['topic_id'], isNot(privateTopic));
    expect(manualShared['topic_mode'], 'normal');
    expect(actualCard(saved.targetId!), privateBefore);
    expect(actualCard(sharedCard.targetId!), sharedBefore);
    final unrelatedManual = seed('今天想折一架纸飞机。');
    expect(unrelatedManual['topic_mode'], 'normal');
    expect(store.topicControls(), controlsBeforeManual);

    final manualCardsBefore = store.cards(includeInactive: true);
    final manualArchiveBefore = store.archive;
    expect(
      () => seed('修琴和陶杯都准备好了。'),
      throwsA(
        isA<DshRemoteException>()
            .having((error) => error.code, 'code', 'companion/invalid-request')
            .having((error) => error.details['status'], 'status', 400)
            .having((error) => error.details['reason'], 'reason', 'ambiguous_controlled_topic'),
      ),
    );
    expect(store.cards(includeInactive: true), manualCardsBefore);
    expect(store.archive, manualArchiveBefore);
    expect(store.topicControls(), controlsBeforeManual);

    // Create both normal topics before quieting either. Public merge then
    // normal of its result leaves one actual empty less control, not a fake ID.
    const windText = '我最近买的风铃是蓝色。';
    final windTurn = begin(say('manual-empty-source', windText));
    final windFirst = call(windTurn, 'wind-first', 'remember', {
      'text': windText,
      'keywords': ['风铃'],
    }).targetId!;
    final windSecond = call(windTurn, 'wind-second', 'remember', {
      'text': windText,
      'keywords': ['风铃'],
    }).targetId!;
    final windFirstTopic = actualCard(windFirst)['topic_id'];
    final windEmptyTopic = actualCard(windSecond)['topic_id'];
    expect(windFirstTopic, isNot(windEmptyTopic));
    expect(call(windTurn, 'less-wind-first', 'quiet', {'card': windFirst, 'mode': 'less'}).applied, isTrue);
    expect(call(windTurn, 'less-wind-second', 'quiet', {'card': windSecond, 'mode': 'less'}).applied, isTrue);
    store.closeAgentTurn(windTurn);
    final windMerge = begin(say('manual-empty-merge', '把两条相同的风铃记忆合并，现在可以聊合并的这条。'), [
      actualCard(windFirst),
      actualCard(windSecond),
    ]);
    expect(
      call(windMerge, 'merge-wind', 'merge', {
        'card': windFirst,
        'from': [windSecond],
      }).applied,
      isTrue,
    );
    expect(call(windMerge, 'normal-wind-result', 'quiet', {'card': windFirst, 'mode': 'normal'}).applied, isTrue);
    store.closeAgentTurn(windMerge);
    final windTargetBefore = actualCard(windFirst);
    expect(windTargetBefore['topic_id'], windFirstTopic);
    expect(windTargetBefore['topic_mode'], 'normal');
    expect(store.cards(includeInactive: true).where((row) => row['topic_id'] == windEmptyTopic), isEmpty);
    final windControls = store.topicControls();
    expect(windControls.singleWhere((row) => row['topic_id'] == windEmptyTopic), {
      'topic_id': windEmptyTopic,
      'mode': 'less',
      'anchors': ['风铃'],
    });
    final manualEmpty = seed('我最近喜欢听风铃的声音。');
    expect(manualEmpty['topic_id'], windEmptyTopic);
    expect(manualEmpty['topic_mode'], 'less');
    expect(manualEmpty['keywords'], isEmpty);
    expect(store.topicControls(), windControls);
    expect(actualCard(windFirst), windTargetBefore);

    // The existing Page editor can change this unrelated, keyword-free card.
    // Zero matches keep its topic; ambiguous matches cannot commit a prefix.
    final editingId = unrelatedManual['id']! as String;
    store.saveManual(
      CompanionMemory(id: editingId, text: '我最近想做一架纸飞机。'),
      expectedRowRev: actualCard(editingId)['row_rev']! as int,
      currentValueChange: true,
      realityKnown: true,
    );
    expect(actualCard(editingId)['topic_id'], unrelatedManual['topic_id']);
    expect(actualCard(editingId)['topic_mode'], 'normal');
    final beforeAmbiguousEdit = store.cards(includeInactive: true);
    final archiveBeforeAmbiguousEdit = store.archive;
    final controlsBeforeEdit = store.topicControls();
    expect(
      () => store.saveManual(
        CompanionMemory(id: editingId, text: '修琴和陶杯都准备好了。'),
        expectedRowRev: actualCard(editingId)['row_rev']! as int,
        currentValueChange: true,
        realityKnown: true,
      ),
      throwsA(
        isA<DshRemoteException>()
            .having((error) => error.code, 'code', 'companion/invalid-request')
            .having((error) => error.details['status'], 'status', 400)
            .having((error) => error.details['reason'], 'reason', 'ambiguous_controlled_topic'),
      ),
    );
    expect(store.cards(includeInactive: true), beforeAmbiguousEdit);
    expect(store.archive, archiveBeforeAmbiguousEdit);
    expect(store.topicControls(), controlsBeforeEdit);
    store.saveManual(
      CompanionMemory(id: editingId, text: coffeeText),
      expectedRowRev: actualCard(editingId)['row_rev']! as int,
      currentValueChange: true,
      realityKnown: true,
    );
    expect(actualCard(editingId)['manual'], isTrue);
    expect(actualCard(editingId)['keywords'], isEmpty);
    expect(actualCard(editingId)['topic_id'], coffeeBefore['topic_id']);
    expect(actualCard(editingId)['topic_mode'], 'never');
    expect(actualCard(coffee), coffeeBefore);
    expect(store.topicControls(), controlsBeforeEdit);
    expect(explicitMemoryTopics('最近', store.cards()), isEmpty);
    final afterEditing = selectMemoryContext(
      store.memoryRetrievalCandidates(characterId: null),
      input: '最近',
      nowMs: now,
      controlRevision: store.archive['control_revision']! as int,
    );
    expect(afterEditing.ids, isNot(contains(editingId)));
    expect(afterEditing.block, isNot(contains(coffeeText)));
  });

  for (final mode in const ['less', 'never']) {
    test('a remembered shared topic keeps $mode across reopen without quieting another clause', () {
      store.initializeInitiative({
        'v': 2,
        'lastGreetingAtMs': null,
        'inviteAtMs': <int>[],
        'signalAtMs': <int>[],
        'declinedUntilMs': 0,
        'night': null,
      });
      final first = begin(say('controlled-first', '我在周末骑行。'));
      final saved = call(first, 'remember-first', 'remember', {
        'text': '你在周末骑行。',
        'keywords': ['骑行'],
      });
      expect(saved.applied, isTrue);
      final scheduled = call(first, 'schedule-first', 'ask_later', {'card': saved.targetId, 'whenMs': now});
      expect(scheduled.applied, isTrue);
      final ticket = store.nextFollowup(nowMs: now)!;
      expect(ticket['id'], scheduled.targetId);
      final spend = store.reserveInitiative(
        kind: 'followup',
        nowMs: now,
        maxPerDay: 2,
        gapMs: 0,
        followupId: ticket['id']! as String,
      )!;
      final outcome = mode == 'less' ? 'shown' : 'unknown';
      store.settleInitiative(spend, outcome: outcome);
      expect(store.followups().single['state'], mode == 'less' ? 'asked' : 'maybe_shown');
      // This SDK fixture records a sent request through the public ledger API;
      // it does not claim an HTTP provider was contacted.
      final request = store.reserveRequest(
        category: 'chat',
        provider: 'deepseek',
        model: 'deepseek-flash',
        inputTokens: 100,
        outputTokens: 800,
      )!;
      observed(request);
      final paid = store.requests();
      expect(paid.single['id'], request);
      expect(paid.single['sent_at_ms'], isNotNull);
      expect(paid.single['state'], 'finished');
      final spent = database
          .select('SELECT * FROM memory_initiative_spends')
          .map((row) => Map<String, Object?>.from(row))
          .toList();
      expect(spent.single['state'], outcome);
      final consumed = store.followups().single;
      final consumedCard = actualCard(saved.targetId!);
      expect(
        call(first, 'already-normal-consumed', 'quiet', {'card': saved.targetId, 'mode': 'normal'}).applied,
        isTrue,
      );
      final stillConsumed = store.followups().single;
      expect(stillConsumed['id'], consumed['id']);
      expect(stillConsumed['state'], consumed['state']);
      expect(stillConsumed['presented_at_ms'], consumed['presented_at_ms']);
      expect(store.nextFollowup(nowMs: now), isNull);
      expect(actualCard(saved.targetId!), consumedCard);
      expect(database.select('SELECT * FROM memory_initiative_spends'), spent);
      expect(store.requests(), paid);
      expect(call(first, 'quiet-first', 'quiet', {'card': saved.targetId, 'mode': mode}).applied, isTrue);
      final topic = actualCard(saved.targetId!)['topic_id'];
      reopen();

      final later = begin(say('controlled-later', '我会在河边骑行，也想做面包。'));
      final related = call(later, 'remember-related', 'remember', {
        'text': '你会在河边骑行。',
        'keywords': ['骑行'],
      });
      final unrelated = call(later, 'remember-unrelated', 'remember', {
        'text': '你想做面包。',
        'keywords': ['面包'],
      });
      expect(related.applied, isTrue);
      expect(unrelated.applied, isTrue);
      expect(actualCard(related.targetId!)['topic_id'], topic);
      expect(actualCard(related.targetId!)['topic_mode'], mode);
      expect(actualCard(unrelated.targetId!)['topic_id'], isNot(topic));
      expect(actualCard(unrelated.targetId!)['topic_mode'], 'normal');
      expect(call(later, 'ask-muted', 'ask_later', {'card': related.targetId, 'whenMs': now}).code, 'topic_quiet');
      expect(
        (actualCard(related.targetId!)['evidence'] as List).single,
        containsPair('message_id', 'controlled-later'),
      );
      reopen();
      expect(actualCard(related.targetId!)['topic_id'], topic);
      expect(actualCard(related.targetId!)['topic_mode'], mode);
      expect(actualCard(unrelated.targetId!)['topic_mode'], 'normal');

      final oldOpportunities = store.followups();
      expect(oldOpportunities.single['state'], mode == 'less' ? 'closed' : 'maybe_shown');
      final controlled = [actualCard(saved.targetId!), actualCard(related.targetId!)];
      final independent = actualCard(unrelated.targetId!);
      final cutoff = store.archive['history_after_seq'];
      final restoring = begin(say('restore-normal', '以后可以聊骑行了。'), controlled);
      final restored = call(restoring, 'restore-normal', 'quiet', {'card': saved.targetId, 'mode': 'normal'});
      expect(restored.applied, isTrue);
      expect(restored.targetId, topic);
      expect(restored.changedCardIds, unorderedEquals(controlled.map((card) => card['id'])));
      for (final card in controlled) {
        expect(actualCard(card['id']! as String), {...card, 'topic_mode': 'normal', 'maintenance_row_rev': 0});
      }
      final topicRow = database.select('SELECT mode,control_anchors FROM memory_topics WHERE id=?', [topic]).single;
      expect(topicRow['mode'], 'normal');
      expect(jsonDecode(topicRow['control_anchors']! as String), isEmpty);
      expect(store.topicControls().any((row) => row['topic_id'] == topic), isFalse);
      expect(actualCard(unrelated.targetId!), independent);
      expect(store.archive['history_after_seq'], cutoff);
      expect(store.followups(), oldOpportunities);
      expect(store.nextFollowup(nowMs: now), isNull);
      expect(database.select('SELECT * FROM memory_initiative_spends'), spent);
      expect(store.requests(), paid);

      final fresh = begin(say('normal-new-source', '现在我改去公园骑行。'));
      final remembered = call(fresh, 'normal-new-memory', 'remember', {
        'text': '你现在去公园骑行。',
        'keywords': ['骑行'],
      });
      expect(remembered.applied, isTrue);
      expect(actualCard(remembered.targetId!)['topic_mode'], 'normal');
      expect(
        (actualCard(remembered.targetId!)['evidence'] as List).single,
        containsPair('message_id', 'normal-new-source'),
      );
      reopen();
      expect(actualCard(saved.targetId!)['topic_mode'], 'normal');
      expect(actualCard(related.targetId!)['topic_mode'], 'normal');
      expect(actualCard(remembered.targetId!)['topic_mode'], 'normal');
      expect(actualCard(unrelated.targetId!), independent);
      expect(store.followups(), oldOpportunities);
      expect(store.nextFollowup(nowMs: now), isNull);
      expect(database.select('SELECT * FROM memory_initiative_spends'), spent);
      expect(store.requests(), paid);

      // Create both same-fact cards before either new control exists. Their
      // distinct keywords are each present in their own original source.
      const sameFact = '你喜欢在天台看星星。';
      final targetTurn = begin(say('merge-quiet-target-source', '我喜欢在天台看星星。'));
      final targetMemory = call(targetTurn, 'merge-quiet-target', 'remember', {
        'text': sameFact,
        'keywords': ['天台'],
      });
      expect(targetMemory.applied, isTrue);
      store.closeAgentTurn(targetTurn);
      final fromTurn = begin(say('merge-quiet-from-source', '我喜欢在天台看星星。'));
      final fromMemory = call(fromTurn, 'merge-quiet-from', 'remember', {
        'text': sameFact,
        'keywords': ['星星'],
      });
      expect(fromMemory.applied, isTrue);
      store.closeAgentTurn(fromTurn);
      final targetId = targetMemory.targetId!, fromId = fromMemory.targetId!;
      final targetTopic = actualCard(targetId)['topic_id'], fromTopic = actualCard(fromId)['topic_id'];
      expect(targetTopic, isNot(fromTopic));
      final targetMode = mode == 'less' ? 'never' : 'less';
      final quietTarget = begin(say('merge-quiet-target-command', '按这个主题控制频率。'), [actualCard(targetId)]);
      expect(call(quietTarget, 'quiet-target', 'quiet', {'card': targetId, 'mode': targetMode}).applied, isTrue);
      store.closeAgentTurn(quietTarget);
      final quietFrom = begin(say('merge-quiet-from-command', '另一条也按这个主题控制频率。'), [actualCard(fromId)]);
      expect(call(quietFrom, 'quiet-from', 'quiet', {'card': fromId, 'mode': mode}).applied, isTrue);
      store.closeAgentTurn(quietFrom);
      final controls = database
          .select('SELECT id,mode,control_anchors FROM memory_topics WHERE id IN (?,?) ORDER BY id', [
            targetTopic,
            fromTopic,
          ])
          .map((row) => Map<String, Object?>.from(row))
          .toList();
      expect(jsonDecode(controls.singleWhere((row) => row['id'] == targetTopic)['control_anchors']! as String), ['天台']);
      expect(jsonDecode(controls.singleWhere((row) => row['id'] == fromTopic)['control_anchors']! as String), ['星星']);
      final joining = begin(say('merge-quiet-command', '这两条说的是同一件事。'), [actualCard(targetId), actualCard(fromId)]);
      final joined = call(joining, 'merge-quiet', 'merge', {
        'card': targetId,
        'from': [fromId],
      });
      expect(joined.applied, isTrue);
      expect(joined.changedCardIds, unorderedEquals([targetId, fromId]));
      expect(joined.targetId, targetId);
      expect(actualCard(targetId)['topic_mode'], 'never');
      expect(actualCard(targetId)['topic_id'], mode == 'never' ? fromTopic : targetTopic);
      expect(store.cards().any((card) => card['id'] == fromId), isFalse);
      final emptyLessTopic = mode == 'less' ? fromTopic : targetTopic;
      expect(store.cards().any((card) => card['topic_id'] == emptyLessTopic), isFalse);
      expect(
        database.select('SELECT id,mode,control_anchors FROM memory_topics WHERE id IN (?,?) ORDER BY id', [
          targetTopic,
          fromTopic,
        ]),
        controls,
      );
      store.closeAgentTurn(joining);
      reopen();
      expect(
        database.select('SELECT id,mode,control_anchors FROM memory_topics WHERE id IN (?,?) ORDER BY id', [
          targetTopic,
          fromTopic,
        ]),
        controls,
      );
      // Only the original from-topic anchor occurs here. An empty controlled
      // topic still applies its own mode, without inheriting the other anchor.
      final fromOnly = begin(say('merge-from-only-source', '我还想看星星。'));
      final fromOnlyMemory = call(fromOnly, 'merge-from-only', 'remember', {
        'text': '你还想看星星。',
        'keywords': ['星星'],
      });
      expect(fromOnlyMemory.applied, isTrue);
      expect(actualCard(fromOnlyMemory.targetId!)['topic_id'], fromTopic);
      expect(actualCard(fromOnlyMemory.targetId!)['topic_mode'], mode);
      expect(
        call(fromOnly, 'merge-from-only-later', 'ask_later', {'card': fromOnlyMemory.targetId, 'whenMs': now}).code,
        'topic_quiet',
      );
      expect(actualCard(unrelated.targetId!), independent);
      expect(store.requests(), paid);
      expect(database.select('SELECT * FROM memory_initiative_spends'), spent);
    });
  }

  test('a strict tool call that fills optional fields with empty strings still creates a card', () {
    const fact = '我喜欢喝不加糖的豆浆。';
    final turn = begin(say('source', fact));
    final receipt = call(turn, 'strict', 'remember', {'card': '', 'source': ' ', 'collection': '', 'text': fact});
    expect(receipt.applied, isTrue);
    expect(store.cards().single['id'], receipt.targetId);
    expect(store.cards().single['collection'], 'about_you');
    expect(call(turn, 'strict-empty', 'remember', {'card': '', 'text': ' '}).code, 'content_empty');
    // A retry of the same call that leaves the blank fields out is the same call.
    expect(call(turn, 'strict', 'remember', {'text': fact}).targetId, receipt.targetId);
    expect(store.cards(), hasLength(1));
  });

  test('unknown and empty calls write no cards and one source keeps its three-card budget', () {
    final source = say('source', '我们慢慢聊就好。');
    final turn = begin(source);
    final before = store.archive;
    expect(call(turn, 'unknown', 'forget', {'card': 'not-supplied'}).code, 'card_not_in_turn');
    expect(call(turn, 'empty', 'remember', {'text': '  '}).code, 'content_empty');
    expect(store.cards(), isEmpty);
    expect(store.archive, before);
    final receipts = [
      for (var index = 0; index < 3; index++)
        call(turn, 'save-$index', 'remember', {'text': '记忆 $index', if (index == 1) 'keywords': <String>[]}),
    ];
    expect(receipts.every((receipt) => receipt.applied), isTrue);
    final after = store.cards();
    expect(after.singleWhere((card) => card['id'] == receipts.first.targetId)['keywords'], ['记忆 0']);
    expect(after.singleWhere((card) => card['id'] == receipts[1].targetId)['keywords'], isEmpty);
    expect(
      selectMemoryContext(
        after,
        input: '记忆 0',
        nowMs: now,
        controlRevision: store.archive['control_revision']! as int,
      ).ids,
      [receipts.first.targetId],
    );
    final repeatedTurn = begin(source);
    expect(repeatedTurn, turn);
    expect(call(repeatedTurn, 'fourth', 'remember', {'text': '第四张'}).code, 'card_limit');
    final replay = call(turn, 'save-0', 'remember', {'text': '记忆 0'});
    expect(replay.replayed, isTrue);
    expect(replay.targetId, receipts.first.targetId);
    expect(store.cards(), after);
    expect(() => call(turn, 'save-0', 'remember', {'text': '替换参数'}), throwsA(isA<DshRemoteException>()));
    final stored = jsonEncode([
      for (final row in database.select('SELECT * FROM memory_agent_calls')) {...row},
    ]);
    expect(stored, isNot(contains('记忆 0')));
    expect(stored, isNot(contains('第四张')));

    // Four independent source turns legally inherit one persistent control.
    // No individual turn writes more than its existing three-card allowance.
    store.closeAgentTurn(turn);
    final rideOneTurn = begin(say('ride-one', '我骑车常走河边路。'));
    final rideOne = call(rideOneTurn, 'remember-ride-one', 'remember', {
      'text': '我骑车常走河边路。',
      'keywords': ['骑车'],
    }).targetId!;
    expect(call(rideOneTurn, 'quiet-riding', 'quiet', {'card': rideOne, 'mode': 'never'}).applied, isTrue);
    store.closeAgentTurn(rideOneTurn);
    final rideTwoTurn = begin(say('ride-two', '我骑车戴蓝色头盔。'));
    final rideTwo = call(rideTwoTurn, 'remember-ride-two', 'remember', {
      'text': '我骑车戴蓝色头盔。',
      'keywords': ['骑车'],
    }).targetId!;
    store.closeAgentTurn(rideTwoTurn);
    final rideThreeTurn = begin(say('ride-three', '我骑车用银色车灯。'));
    final rideThree = call(rideThreeTurn, 'remember-ride-three', 'remember', {
      'text': '我骑车用银色车灯。',
      'keywords': ['骑车'],
    }).targetId!;
    store.closeAgentTurn(rideThreeTurn);
    final rideFourTurn = begin(say('ride-four', '我骑车穿黄色雨衣。'));
    final rideFour = call(rideFourTurn, 'remember-ride-four', 'remember', {
      'text': '我骑车穿黄色雨衣。',
      'keywords': ['骑车'],
    }).targetId!;
    store.closeAgentTurn(rideFourTurn);
    final rideIds = [rideOne, rideTwo, rideThree, rideFour];
    final rideTopic = actualCard(rideOne)['topic_id']! as String;
    expect(rideIds.map((id) => actualCard(id)['topic_id']), everyElement(rideTopic));
    expect(rideIds.map((id) => actualCard(id)['topic_mode']), everyElement('never'));

    // The old card path is unchanged, even when every actual card is granted.
    final cardProbe = begin(say('ride-card-probe', '以后可以聊骑车了，保留这四件不同的事。'), rideIds.map(actualCard));
    final beforeCardProbe = store.cards(includeInactive: true);
    final rejectedCard = call(cardProbe, 'normal-four-cards', 'quiet', {'card': rideOne, 'mode': 'normal'});
    expect(rejectedCard.code, 'card_limit');
    expect(rejectedCard.changedCardIds, isEmpty);
    expect(store.cards(includeInactive: true), beforeCardProbe);
    store.closeAgentTurn(cardProbe);

    final spendingSource = say('ride-topic-normal', '我现在愿意恢复刚才的话题。我的书签是竹制的。我的杯垫是陶瓷的。我的笔记本是方格的。我的印章是木制的。');
    final spendingTurn = begin(spendingSource);
    final spentOne = call(spendingTurn, 'spent-one', 'remember', {'text': '我的书签是竹制的。', 'keywords': <String>[]});
    final spentTwo = call(spendingTurn, 'spent-two', 'remember', {'text': '我的杯垫是陶瓷的。', 'keywords': <String>[]});
    final spentThree = call(spendingTurn, 'spent-three', 'remember', {'text': '我的笔记本是方格的。', 'keywords': <String>[]});
    expect([spentOne, spentTwo, spentThree].every((receipt) => receipt.applied), isTrue);
    final spentIds = [spentOne.targetId!, spentTwo.targetId!, spentThree.targetId!];
    expect(
      call(spendingTurn, 'unread-riding-topic', 'quiet', {'topic': rideTopic, 'mode': 'normal'}).code,
      'topic_not_in_turn',
    );
    final topicRead = call(spendingTurn, 'read-riding-topic', 'recall', {'query': '骑车'});
    expect(topicRead.applied, isTrue);
    expect(topicRead.recallSelection!.ids, isEmpty);
    expect(topicRead.recalledControl, {
      'topic_id': rideTopic,
      'mode': 'never',
      'anchors': ['骑车'],
      'character_id': null,
    });
    final beforeTopicNormal = store.cards(includeInactive: true);
    final sourceRowsBeforeNormal = store.messages();
    final restored = call(spendingTurn, 'restore-riding-topic', 'quiet', {'topic': rideTopic, 'mode': 'normal'});
    expect(restored.applied, isTrue);
    expect(restored.targetId, rideTopic);
    expect(restored.changedCardIds, isEmpty);
    // cards() joins the topic mode. All card fields and nested proof values
    // remain unchanged; the mode observed through that join must change.
    expect(store.cards(includeInactive: true), [
      for (final row in beforeTopicNormal) {...row, if (row['topic_id'] == rideTopic) 'topic_mode': 'normal'},
    ]);
    expect(store.messages(), sourceRowsBeforeNormal);
    expect(store.topicControls(), isEmpty);
    expect(
      store.beginAgentTurn(
        messageId: spendingSource['id']! as String,
        expectedSourceRev: spendingSource['source_rev']! as int,
        shownCardRevisions: const {},
      )['changed_cards'],
      unorderedEquals(spentIds),
    );
    final oldTopicRead = call(spendingTurn, 'read-riding-topic', 'recall', {'query': '骑车'});
    expect(oldTopicRead.replayed, isTrue);
    expect(oldTopicRead.targetId, rideTopic);
    expect(oldTopicRead.recalledControl, isNull);
    final cardsAfterRestore = store.cards(includeInactive: true);
    final archiveAfterRestore = store.archive;
    final stillFourth = call(spendingTurn, 'still-fourth', 'remember', {'text': '我的印章是木制的。', 'keywords': <String>[]});
    expect(stillFourth.code, 'card_limit');
    expect(stillFourth.changedCardIds, isEmpty);
    expect(store.cards(includeInactive: true), cardsAfterRestore);
    expect(store.archive, archiveAfterRestore);
    expect(store.requests(), isEmpty, reason: 'public SDK tool transactions do not manufacture HTTP receipts');
  });

  for (final reversed in [false, true]) {
    for (final authorizedByLaterCard in [false, true]) {
      test('raw cleanup waits for source closure, reversed=$reversed, authorized=$authorizedByLaterCard', () {
        // Both histories use real tool writes. Only the legal UUID order differs;
        // no proof, cleanup flag or card ID is inserted or rewritten through SQL.
        descendingIds = reversed;
        const rootText = '我住杭州。';
        const firstText = '我住杭州。常去河边散步。';
        final rawY = say('closure-y', '居住城市是杭州，常去河边散步。');
        final yTurn = begin(rawY);
        final first = call(yTurn, 'first-y', 'remember', {'text': firstText}).targetId!;
        store.closeAgentTurn(yTurn);
        final rawZ = say('closure-z', '家在杭州，常去河边散步。');
        final zTurn = begin(rawZ);
        final alternative = call(zTurn, 'first-z', 'remember', {'text': firstText}).targetId!;
        store.closeAgentTurn(zTurn);
        final merging = begin(say('closure-merge', '这两条记录的是同一件事。'), [actualCard(first), actualCard(alternative)]);
        expect(call(merging, 'merge-first', 'merge', {'card': first, 'from': [alternative]}).applied, isTrue);
        store.closeAgentTurn(merging);
        final beforeEdit = (actualCard(first)['evidence']! as List).cast<MemoryRow>();
        expect(beforeEdit.map((proof) => proof['support_group']).toSet(), hasLength(2));
        expect(beforeEdit.map((proof) => proof['message_id']), unorderedEquals([rawY['id'], rawZ['id']]));

        final editedY = store.editMessage(
          id: rawY['id']! as String,
          expectedSourceRev: 1,
          text: '居住城市是杭州，常去河边散步，也常去图书馆。',
        );
        expect(actualCard(first)['status'], 'current');
        expect((actualCard(first)['evidence']! as List).single, containsPair('message_id', rawZ['id']));
        expect(
          database.select('SELECT proof_withdrawn FROM memory_card_cleanup_sources WHERE card_id=? AND message_id=?',
              [first, rawY['id']]).single['proof_withdrawn'],
          1,
          reason: 'editMessage withdrew Y from the earlier OR proof; Z still proves the card',
        );

        String? second;
        if (authorizedByLaterCard) {
          final later = begin(editedY);
          second = call(later, 'second-y', 'remember', {'text': '我住杭州。常去图书馆。'}).targetId!;
          store.closeAgentTurn(later);
          expect((actualCard(second)['evidence']! as List).single, allOf(
            containsPair('message_id', rawY['id']), containsPair('source_rev', 2),
          ));
          expect(first.compareTo(second), reversed ? greaterThan(0) : lessThan(0));
        }
        final rawX = say('closure-x', rootText);
        final xTurn = begin(rawX);
        final root = call(xTurn, 'root-x', 'remember', {'text': rootText}).targetId!;
        store.closeAgentTurn(xTurn);
        final request = say('closure-forget', '忘掉杭州住址和相关原话。');
        final deleting = begin(request, store.cards());
        final beforeCards = store.cards(includeInactive: true);
        final beforeMessages = store.messages();
        final beforeArchive = store.archive;
        CompanionAgentMemoryResult? removed;
        Object? failure;
        try {
          removed = call(deleting, 'forget-closure', 'forget', {
            'card': root,
            'deleteChat': true,
            'changes': [
              {'card': root, 'forget': true},
              {'card': first, 'forget': true},
              if (second != null) {'card': second, 'forget': true},
            ],
          });
        } on Object catch (error) {
          failure = error;
        }
        if (!authorizedByLaterCard) {
          expect(failure, isA<DshRemoteException>().having((error) => error.code, 'code', 'companion/cleanup-source-unknown'));
          expect(removed, isNull);
          expect(store.cards(includeInactive: true), beforeCards);
          expect(store.messages(), beforeMessages);
          expect(store.archive, beforeArchive);
          expect(store.pendingRawErase(characterId: null), isNull);
          store.closeAgentTurn(deleting);
          return;
        }
        // Both orderings reach this ordinary endpoint; an early cleanup refusal
        // is the business failure, not a timeout or a future unique to the fix.
        expect(failure, isNull, reason: 'the later card independently authorizes Y before the plan is complete');
        final result = removed!;
        expect(result.applied, isTrue);
        expect(result.changedCardIds, unorderedEquals([root, first, second]));
        expect(result.rawEraseState, 'pending');
        final pendingId = result.pendingRawEraseId!;
        expect(store.cards(includeInactive: true), isEmpty);
        expect(store.messages().map((row) => row['id']), beforeMessages.map((row) => row['id']));
        for (final raw in [rawX, editedY, rawZ]) {
          expect(_captured(store, raw), raw, reason: 'raw history awaits the person\'s actual confirmation');
        }
        expect(store.pendingRawErase(characterId: null)!.rawMessageCount, 3);
        store.closeAgentTurn(deleting);
        expect(store.markRawEraseOffered(pendingId, characterId: null).state, 'awaiting');
        expect(store.confirmRawErase(pendingId, characterId: null).state, 'confirmed');
        expect(store.messages().map((row) => row['id']), ['closure-merge', 'closure-forget']);
        final confirmedArchive = store.archive;
        expect(store.confirmRawErase(pendingId, characterId: null).state, 'confirmed');
        expect(store.archive, confirmedArchive, reason: 'confirmation replay is idempotent');
      });
    }
  }

  test('forget budgets the complete R33 body closure while independent shared-proof facts survive', () {
    final original = say('original', '我住杭州，也养猫。');
    final claimed = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
    final texts = ['我住杭州。', '我养猫。', '我住杭州，也养猫。', '我住杭州；也养猫。', '我住杭州\n也养猫。'];
    final proposal = parseExtractionProposal(
      jsonEncode({
        'schema_version': 2,
        'batch_id': claimed.id,
        'covered_message_ids': [original['id']],
        'completion': 'complete',
        'operations': [
          for (final text in texts)
            {
              'op': 'create',
              'kind': 'fact',
              'text': text,
              'keywords': ['杭州', '养猫'],
              'evidence': [
                {'message_id': original['id'], 'quote': original['text']},
              ],
            },
        ],
      }),
      claimed,
    );
    expect(store.commitExtraction(claimed, proposal), isTrue);
    final cards = store.cards();
    final home = cards.singleWhere((card) => card['text'] == '我住杭州。');
    final cat = cards.singleWhere((card) => card['text'] == '我养猫。');
    final turn = begin(say('first-request', '那条居住信息不用保留了。'), cards);
    final before = store.archive;
    expect(call(turn, 'forget-home', 'forget', {'card': home['id']}).code, 'card_limit');
    expect(store.cards(), cards);
    expect(store.archive, before);
    final overBudget = call(turn, 'forget-home-and-source', 'forget', {'card': home['id'], 'deleteChat': true});
    expect(overBudget.applied, isFalse);
    expect(overBudget.code, 'card_limit');
    expect(store.cards(), cards);
    expect(store.archive, before);
    expect(store.messages().singleWhere((row) => row['id'] == original['id'])['text'], original['text']);
    // A separate real manual deletion makes a later user turn fit the budget.
    final extra = cards.singleWhere((card) => card['text'] == '我住杭州\n也养猫。');
    store.deleteCard(id: extra['id']! as String, expectedRowRev: extra['row_rev']! as int);
    final next = begin(say('next-request', '现在忘掉居住信息。'), store.cards());
    final compounds = store.cards().where((row) => row['id'] != home['id'] && row['id'] != cat['id']).toList();
    final accepted = call(next, 'forget-home', 'forget', {
      'changes': [
        {'card': home['id'], 'forget': true},
        for (final card in compounds) {'card': card['id'], 'text': '我养猫。'},
      ],
    });
    expect(accepted.applied, isTrue);
    expect(accepted.changedCardIds, hasLength(3));
    expect(store.cards().singleWhere((row) => row['id'] == cat['id']), cat);
    expect(store.cards().every((row) => row['text'] == '我养猫。'), isTrue);
    for (final retained in store.cards()) {
      expect((retained['evidence'] as List).single, containsPair('quote', original['text']));
    }
    expect(store.messages().where((row) => row['id'] == 'original').single['text'], original['text']);
    expect(database.select('SELECT * FROM memory_deleted_messages'), isEmpty);

    // One selected raw root does not authorize another member of a derived
    // AND group merely because that composite is also explicitly removed.
    store.closeAgentTurn(next);
    final rawX = say('and-raw-x', '我住厦门。');
    final rawY = say('and-raw-y', '我收集邮票。');
    final extraction = store.nextAgentMaintenance(
      kind: 'extract',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
      forceTail: true,
    )!;
    final extracting =
        store.beginAgentMaintenance(kind: 'extract', claimId: extraction['id']! as String)['id']! as String;
    final rootX = call(extracting, 'and-home', 'remember', {
      'text': '我住厦门。',
      'sources': [rawX['id']],
    }).targetId!;
    final independentY = call(extracting, 'and-stamps', 'remember', {
      'text': '我收集邮票。',
      'sources': [rawY['id']],
    }).targetId!;
    final composite = call(extracting, 'and-both', 'remember', {
      'text': '我住厦门，也收集邮票。',
      'sources': [rawX['id'], rawY['id']],
    }).targetId!;
    store.finishAgentMaintenance(turnId: extracting, complete: true);
    final proof = (actualCard(composite)['evidence'] as List).cast<MemoryRow>();
    expect(proof.map((row) => row['support_group']).toSet(), hasLength(1));
    expect(proof.map((row) => row['message_id']), unorderedEquals([rawX['id'], rawY['id']]));
    final unchangedY = actualCard(independentY);
    say('and-forget', '忘掉厦门住址，连原话也删，集邮的事保留。');
    final deletionClaim = store.nextAgentMaintenance(
      kind: 'extract',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
      forceTail: true,
    )!;
    final deletionTurn = store.beginAgentMaintenance(kind: 'extract', claimId: deletionClaim['id']! as String);
    final deleting = deletionTurn['id']! as String;
    expect(deletionTurn['source_message_id'], isNull);
    store.grantAgentCards(turnId: deleting, cardRevisions: {rootX: actualCard(rootX)['row_rev']! as int});
    final shown = call(deleting, 'and-related', 'related', {'card': rootX}).relatedCards!;
    expect(shown.map((row) => row['id']), containsAll([rootX, composite]));
    final removed = call(deleting, 'and-delete-source', 'forget', {
      'card': rootX,
      'deleteChat': true,
      'changes': [
        {'card': rootX, 'forget': true},
        {'card': composite, 'forget': true},
      ],
    });
    expect(removed.applied, isTrue);
    expect(removed.changedCardIds, unorderedEquals([rootX, composite]));
    // A maintenance turn still forgets the cards, but cannot request an erase.
    expect(removed.rawEraseState, 'maintenance');
    expect(removed.pendingRawEraseId, isNull);
    expect(store.pendingRawErase(characterId: null), isNull);
    expect(_captured(store, rawX), rawX);
    final keptY = store.messages().singleWhere((row) => row['id'] == rawY['id']);
    expect(keptY['text'], rawY['text']);
    expect(keptY['source_rev'], rawY['source_rev']);
    expect(actualCard(independentY), unchangedY);
    expect(store.isAgentTurnCurrent(deleting), isTrue);
    store.finishAgentMaintenance(turnId: deleting, complete: true);

    // Losing Y_X's only proof is not permission to treat its body as another
    // raw root. A same-body Y_Z can exist independently before any merge.
    final rawZ = say('duplicate-raw-z', '我喜欢铜管乐。');
    final zTurn = begin(rawZ);
    final fromZ = call(zTurn, 'duplicate-z', 'remember', {'text': '我喜欢铜管乐。'}).targetId!;
    store.closeAgentTurn(zTurn);
    final sharedRaw = say('duplicate-raw-x', '我住梧桐路，也喜欢铜管乐。');
    final sharedTurn = begin(sharedRaw);
    final primary = call(sharedTurn, 'duplicate-home', 'remember', {'text': '我住梧桐路。'}).targetId!;
    final fromX = call(sharedTurn, 'duplicate-x', 'remember', {'text': '我喜欢铜管乐。'}).targetId!;
    store.closeAgentTurn(sharedTurn);
    final duplicateTurn = begin(say('duplicate-forget', '忘掉梧桐路住址和那句原话，独立说过的爱好保留。'), [actualCard(primary)]);
    expect(
      call(duplicateTurn, 'duplicate-root-related', 'related', {'card': primary}).relatedCards!.map((row) => row['id']),
      contains(fromX),
    );
    expect(
      call(duplicateTurn, 'duplicate-fact-related', 'related', {'card': fromX}).relatedCards!.map((row) => row['id']),
      contains(fromZ),
    );
    final retainedBefore = actualCard(fromZ);
    final isolated = call(duplicateTurn, 'duplicate-delete', 'forget', {
      'card': primary,
      'deleteChat': true,
      'changes': [
        {'card': fromX, 'forget': true},
        {'card': primary, 'forget': true},
        {'card': fromZ, 'text': '我喜欢铜管乐。'},
      ],
    });
    expect(isolated.applied, isTrue);
    expect(isolated.targetId, primary);
    expect(isolated.changedCardIds, unorderedEquals([primary, fromX, fromZ]));
    expect(isolated.rawEraseState, 'pending');
    final isolatedId = isolated.pendingRawEraseId!;
    final isolatedView = store.pendingRawErase(characterId: null)!;
    expect(isolatedView.id, isolatedId);
    expect(isolatedView.previewText, sharedRaw['text']);
    expect(isolatedView.rawMessageCount, 1);
    expect(isolatedView.expiresAtUtcMs, isNull);
    expect(store.confirmRawErase(isolatedId, characterId: null).state, 'deferred');
    expect(_captured(store, sharedRaw), sharedRaw);
    expect(call(duplicateTurn, 'ignored-while-pending', 'unknown_memory_tool', const {}).code, 'unknown_memory_tool');
    expect(store.pendingRawErase(characterId: null)!.id, isolatedId);
    expect(store.confirmRawErase('another-id', characterId: null).state, 'not_found');
    expect(store.pendingRawErase(characterId: null)!.id, isolatedId);
    final beforeIndependentPin = store.archive;
    store.setPinned(id: independentY, expectedRowRev: actualCard(independentY)['row_rev']! as int, pinned: true);
    expect(store.archive['memory_revision'], (beforeIndependentPin['memory_revision']! as int) + 1);
    expect(store.archive['control_revision'], beforeIndependentPin['control_revision']);
    expect(store.pendingRawErase(characterId: null)!.id, isolatedId);
    store.closeAgentTurn(duplicateTurn);
    expect(store.markRawEraseOffered(isolatedId, characterId: null).state, 'awaiting');
    final cutoff = store.archive['history_after_seq'];
    say('while-choosing', '这段等待期间的新聊天仍应保留。');
    final isolatedConfirmed = store.confirmRawErase(isolatedId, characterId: null);
    expect(isolatedConfirmed.state, 'confirmed');
    expect(isolatedConfirmed.changedCardIds, isEmpty);
    expect(store.archive['history_after_seq'], cutoff);
    expect(store.messages().any((row) => row['id'] == sharedRaw['id']), isFalse);
    expect(store.cards().where((row) => row['id'] == primary || row['id'] == fromX), isEmpty);
    final independentRaw = store.messages().singleWhere((row) => row['id'] == rawZ['id']);
    expect(independentRaw['text'], rawZ['text']);
    expect(independentRaw['source_rev'], rawZ['source_rev']);
    final retainedAfter = actualCard(fromZ);
    expect(retainedAfter['text'], retainedBefore['text']);
    expect(retainedAfter['row_rev'], (retainedBefore['row_rev']! as int) + 1);
    expect(retainedAfter['current_basis_seq'], retainedBefore['current_basis_seq']);
    expect(retainedAfter['source_at_ms'], retainedBefore['source_at_ms']);
    expect((retainedAfter['evidence'] as List).single, containsPair('message_id', rawZ['id']));
    final afterConfirmed = store.archive;
    expect(store.confirmRawErase(isolatedId, characterId: null).changedCardIds, isEmpty);
    expect(store.declineRawErase(isolatedId, characterId: null).state, 'confirmed');
    expect(store.invalidateRawErase(), isFalse);
    expect(store.archive, afterConfirmed);
    store.closeAgentTurn(duplicateTurn);

    // A legacy extraction can add a literal dependency without bumping control.
    // Its real new source shares no proof ID with the frozen original.
    final laterRaw = say('later-raw', '我收藏青石灯。');
    final laterCreating = begin(laterRaw);
    final laterCard = call(laterCreating, 'later-card', 'remember', {'text': '我收藏青石灯。'}).targetId!;
    store.closeAgentTurn(laterCreating);
    final laterDeleting = begin(say('later-request', '忘掉青石灯，原话也不留。'), [actualCard(laterCard)]);
    final laterPending = call(laterDeleting, 'later-delete', 'forget', {'card': laterCard, 'deleteChat': true});
    final laterId = laterPending.pendingRawEraseId!;
    store.closeAgentTurn(laterDeleting);
    expect(store.markRawEraseOffered(laterId, characterId: null).state, 'awaiting');
    final beforeLateExtraction = store.archive;
    final lateSource = say('later-proof', '我收藏青石灯，也种兰花。');
    final lateBatch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
    expect(lateBatch.sources.map((source) => source['id']), contains(lateSource['id']));
    final lateProposal = parseExtractionProposal(
      jsonEncode({
        'schema_version': 2,
        'batch_id': lateBatch.id,
        'covered_message_ids': [for (final source in lateBatch.sources) source['id']],
        'completion': 'complete',
        'operations': [
          {
            'op': 'create',
            'kind': 'fact',
            'text': '我收藏青石灯，也种兰花。',
            'keywords': ['青石灯'],
            'evidence': [
              {'message_id': lateSource['id'], 'quote': lateSource['text']},
            ],
          },
        ],
      }),
      lateBatch,
    );
    expect(store.commitExtraction(lateBatch, lateProposal), isTrue);
    expect(store.archive['control_revision'], beforeLateExtraction['control_revision']);
    expect(store.archive['memory_revision'], greaterThan(beforeLateExtraction['memory_revision']! as int));
    final afterLateExtraction = store.cards();
    expect(store.confirmRawErase(laterId, characterId: null).state, 'invalidated');
    expect(store.cards(), afterLateExtraction);
    expect(_captured(store, laterRaw), laterRaw);
    expect(store.pendingRawErase(characterId: null), isNull);

    // Expiry must never bless a new raw plan over a stale literal closure.
    final retrySource = say('late-declined-source', '我在种长寿花。');
    final author = begin(retrySource);
    final root = call(author, 'root', 'remember', {'text': '我在种长寿花。'}).targetId!;
    store.closeAgentTurn(author);
    final request = begin(say('late-declined-request', '忘掉长寿花，原话也删。'), [actualCard(root)]);
    final proposed = call(request, 'delete', 'forget', {'card': root, 'deleteChat': true});
    final pending = proposed.pendingRawEraseId!;
    store.closeAgentTurn(request);
    expect(store.markRawEraseOffered(pending, characterId: null).state, 'awaiting');
    now += 5 * 60000;
    expect(store.confirmRawErase(pending, characterId: null).state, 'expired');
    final stable = store.archive['control_revision'];
    final late = say('new-plant-literal', '我在种长寿花，喜欢看它开花。');
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.length)!;
    expect(batch.sources.map((source) => source['id']), contains(late['id']));
    final changes = parseExtractionProposal(jsonEncode({
      'schema_version': 2, 'batch_id': batch.id,
      'covered_message_ids': [for (final source in batch.sources) source['id']],
      'completion': 'complete',
      'operations': [{
        'op': 'create', 'kind': 'fact', 'text': late['text'], 'keywords': ['长寿花'],
        'evidence': [{'message_id': late['id'], 'quote': late['text']}],
      }],
    }), batch);
    expect(store.commitExtraction(batch, changes), isTrue);
    expect(store.archive['control_revision'], stable);
    final fresh = begin(say('after-late-literal', '请重新发起上次的原话删除。'));
    expect(call(fresh, 'retry-read', 'related', {'rawEraseRetry': true}).applied, isFalse);
    expect(store.confirmRawErase(pending, characterId: null).state, 'expired');
    expect(_captured(store, retrySource), retrySource);
    expect(_captured(store, late), late);
    store.closeAgentTurn(fresh);
  });

  test(
    'ADD49 current maintenance cannot replace a manual correction with older evidence or partly apply its group',
    () {
      now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
      final old = say('old-interview', '面试安排在周四。');
      final initial = begin(old);
      final interview = call(initial, 'first-interview', 'remember', {'text': '面试安排在周四。'}).targetId!;
      store.closeAgentTurn(initial);
      final unretiredOld = say('unretired-old-interview', '面试原定周四。');
      final beforeEdit = actualCard(interview);
      now += 3600000;
      store.saveManual(
        CompanionMemory(id: interview, text: '面试安排在周五。'),
        expectedRowRev: beforeEdit['row_rev']! as int,
        currentValueChange: true,
        realityKnown: true,
      );
      final corrected = actualCard(interview);
      expect(corrected['current_basis_seq'], greaterThan(old['first_seq']! as int));
      expect(corrected['current_basis_seq'], greaterThan(unretiredOld['first_seq']! as int));
      expect(store.messages().singleWhere((row) => row['id'] == old['id'])['extraction_reason'], 'history_cutoff');
      expect(store.messages().singleWhere((row) => row['id'] == unretiredOld['id'])['extraction_state'], 'pending');
      now += 3600000;
      final fresh = say('new-interview', '面试又改成周六了；我也开始学提琴。');
      final later = begin(fresh);
      final violin = call(later, 'first-violin', 'remember', {'text': '我开始学提琴。'}).targetId!;
      store.closeAgentTurn(later);
      final independent = actualCard(violin);
      expect(fresh['first_seq'], greaterThan(corrected['current_basis_seq']! as int));
      now += 86400000;
      final claim = store.nextAgentMaintenance(
        kind: 'organize',
        offsetMinutes: 0,
        estimateTokens: (text) => text.length,
      )!;
      final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
      final turnId = turn['id']! as String;
      grantMaintenance(turn);
      final availableSources = (turn['sources'] as List<MemoryRow>).map((row) => row['id']);
      expect(availableSources, isNot(contains(old['id'])), reason: 'a locally retired original stays outside maintenance');
      expect(availableSources, contains(unretiredOld['id']), reason: 'independent older evidence still reaches the basis guard');
      expect(
        store.isAgentTurnCurrent(turnId),
        isTrue,
        reason: 'this is a new claim after the manual control, not a stale run',
      );
      final control = store.archive['control_revision'];
      expect(call(turnId, 'retry-denied-read', 'related', {'rawEraseRetry': true}).code, 'not_a_chat_turn');
      expect(call(turnId, 'retry-denied-proposal', 'forget',
          {'rawEraseRetry': 'opaque', 'deleteChat': true}).code, 'not_a_chat_turn');
      expect(store.pendingRawErase(characterId: null), isNull);
      // The correction retired the old original, so it never reaches this turn.
      expect(
        call(turnId, 'old-again', 'revise', {'card': interview, 'source': old['id'], 'text': '面试安排在周四。'}).code,
        'source_not_in_turn',
      );
      expect(actualCard(interview), corrected);
      expect(
        call(turnId, 'group-old', 'revise', {
          'changes': [
            {'card': violin, 'source': fresh['id'], 'text': '我在学提琴。'},
            {'card': interview, 'source': old['id'], 'text': '面试安排在周四。'},
          ],
        }).code,
        'source_not_in_turn',
      );
      expect(actualCard(violin), independent, reason: 'an earlier valid member cannot survive a rejected group');
      expect(actualCard(interview), corrected);
      expect(
        call(turnId, 'unretired-old-again', 'revise', {
          'card': interview, 'source': unretiredOld['id'], 'text': '面试安排在周四。',
        }).code,
        'older_than_current',
      );
      expect(actualCard(interview), corrected);
      expect(
        call(turnId, 'group-unretired-old', 'revise', {
          'changes': [
            {'card': violin, 'source': fresh['id'], 'text': '我在学提琴。'},
            {'card': interview, 'source': unretiredOld['id'], 'text': '面试安排在周四。'},
          ],
        }).code,
        'older_than_current',
      );
      expect(actualCard(violin), independent, reason: 'an earlier valid member cannot survive a rejected stale-evidence group');
      expect(actualCard(interview), corrected);
      expect(store.archive['control_revision'], control);
      expect(store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String)['changed_cards'], isEmpty);
      final accepted = call(turnId, 'group-new', 'revise', {
        'changes': [
          {'card': violin, 'source': fresh['id'], 'text': '我在学提琴。'},
          {'card': interview, 'source': fresh['id'], 'text': '面试安排在周六。'},
        ],
      });
      expect(accepted.applied, isTrue, reason: 'equal-basis rewording and genuinely newer evidence remain legal');
      expect(accepted.changedCardIds, unorderedEquals([violin, interview]));
      expect(actualCard(violin)['current_basis_seq'], independent['current_basis_seq']);
      expect(actualCard(interview)['current_basis_seq'], fresh['first_seq']);
      expect(actualCard(interview)['text'], '面试安排在周六。');
      store.finishAgentMaintenance(turnId: turnId, complete: true);
      reopen();
      expect(actualCard(interview)['text'], '面试安排在周六。');
      expect(store.messages().singleWhere((row) => row['id'] == old['id'])['text'], old['text']);
    },
  );

  test('ADD53 grouped corrections use the planned parent basis without accepting genuinely older evidence', () {
    now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
    final old = say('group-parent-old', '面试安排在周四。');
    final creating = begin(old);
    final parent = call(creating, 'parent', 'remember', {'text': '面试安排在周四。'}).targetId!;
    store.closeAgentTurn(creating);
    now += 3600000;
    final detail = say('group-child-old', '面试前要把材料准备好。');
    final linking = begin(detail, [actualCard(parent)]);
    final child = call(linking, 'child', 'remember', {
      'text': '周四面试前要准备好材料。',
      'references': [parent],
    }).targetId!;
    store.closeAgentTurn(linking);
    final parentBefore = actualCard(parent);
    final childBefore = actualCard(child);
    expect(childBefore['current_basis_seq'], greaterThan(parentBefore['current_basis_seq']! as int));
    expect(parentBefore['source_at_ms'], old['said_at_utc']);
    expect(childBefore['source_at_ms'], detail['said_at_utc']);
    now += 3600000;
    final fresh = say('group-parent-new', '面试改到周五，材料也按周五安排。');
    expect(fresh['first_seq'], greaterThan(childBefore['current_basis_seq']! as int));
    now += 86400000;
    final claim = store.nextAgentMaintenance(
      kind: 'organize',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
    )!;
    final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
    final turnId = turn['id']! as String;
    grantMaintenance(turn);
    expect((turn['sources'] as List).map((row) => (row as MemoryRow)['id']), containsAll([old['id'], fresh['id']]));
    expect((turn['cards'] as List).map((row) => (row as MemoryRow)['id']), containsAll([parent, child]));
    final archive = store.archive;
    final rejected = call(turnId, 'old-group', 'revise', {
      'changes': [
        {
          'card': child,
          'text': '周四面试前要准备好材料。',
          'sources': <String>[],
          'references': [parent],
        },
        {'card': parent, 'source': old['id'], 'text': '面试还是安排在周四。'},
      ],
    });
    expect(rejected.code, 'older_than_current');
    expect(rejected.applied, isFalse);
    expect(actualCard(parent), parentBefore);
    expect(actualCard(child), childBefore);
    expect(store.archive, archive);
    expect(store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String)['changed_cards'], isEmpty);
    final accepted = call(turnId, 'fresh-group', 'revise', {
      'changes': [
        {
          'card': child,
          'text': '周五面试前要准备好材料。',
          'sources': <String>[],
          'references': [parent],
        },
        {'card': parent, 'source': fresh['id'], 'text': '面试安排在周五。'},
      ],
    });
    expect(accepted.applied, isTrue, reason: 'the child precedes its freshly revised parent in the same plan');
    expect(accepted.changedCardIds, unorderedEquals([parent, child]));
    final parentAfter = actualCard(parent);
    final childAfter = actualCard(child);
    expect(parentAfter['text'], '面试安排在周五。');
    expect(childAfter['text'], '周五面试前要准备好材料。');
    expect(parentAfter['row_rev'], (parentBefore['row_rev']! as int) + 1);
    expect(childAfter['row_rev'], (childBefore['row_rev']! as int) + 1);
    expect(parentAfter['current_basis_seq'], fresh['first_seq']);
    expect(childAfter['current_basis_seq'], fresh['first_seq']);
    expect(parentAfter['source_at_ms'], fresh['said_at_utc']);
    expect(childAfter['source_at_ms'], fresh['said_at_utc']);
    expect(
      database.select('SELECT parent_card_id,parent_row_rev FROM memory_card_references WHERE card_id=?', [child]),
      [
        {'parent_card_id': parent, 'parent_row_rev': parentAfter['row_rev']},
      ],
    );
    expect(store.memoryRetrievalCandidates(characterId: null).map((row) => row['id']), containsAll([parent, child]));
    expect(store.archive['control_revision'], (archive['control_revision']! as int) + 1);
    store.finishAgentMaintenance(turnId: turnId, complete: true);
    reopen();
    expect(actualCard(parent)['current_basis_seq'], fresh['first_seq']);
    expect(actualCard(child)['current_basis_seq'], fresh['first_seq']);
    expect(actualCard(parent)['source_at_ms'], fresh['said_at_utc']);
    expect(actualCard(child)['source_at_ms'], fresh['said_at_utc']);
    expect(store.memoryRetrievalCandidates(characterId: null).map((row) => row['id']), containsAll([parent, child]));
  });

  test('related does not read or grant an independent quiet topic from the same source without an invitation', () {
    final making = begin(say('two-facts', '我每天喝白茶。竹笛课在周五。'));
    final tea = call(making, 'tea', 'remember', {'text': '我每天喝白茶。', 'keywords': ['白茶']}).targetId!;
    final flute = call(making, 'flute', 'remember', {'text': '竹笛课在周五。', 'keywords': ['竹笛']}).targetId!;
    expect(actualCard(tea)['topic_id'], isNot(actualCard(flute)['topic_id']));
    expect(call(making, 'quiet', 'quiet', {'card': flute, 'mode': 'never'}).applied, isTrue);
    store.closeAgentTurn(making);

    for (final sample in [
      (key: 'neutral', text: '我想问白茶。', invited: false),
      (key: 'invited', text: '我想问竹笛。', invited: true),
      (key: 'again', text: '说说白茶。', invited: false),
    ]) {
      final turn = begin(say(sample.key, sample.text), [actualCard(tea)]);
      final input = {'card': tea};
      for (final replay in [false, true]) {
        final result = call(turn, 'related', 'related', input);
        expect(result.applied, isTrue);
        expect(result.replayed, replay);
        final related = {for (final row in result.relatedCards!) row['id']: row};
        expect(related[tea]?['required_effect'], isTrue);
        expect(related.containsKey(flute), sample.invited);
        if (sample.invited) {
          expect(related[flute]?['text'], '竹笛课在周五。');
          expect(related[flute]?['required_effect'], isFalse);
        }
      }
      final access = call(turn, 'flute-access', 'related', {'card': flute});
      expect(access.applied, sample.invited);
      if (!sample.invited) expect(access.code, 'card_not_in_turn');
      store.closeAgentTurn(turn);
      expect(actualCard(flute)['topic_mode'], 'never');
    }
  });

  test('an external control invalidates a turn after recall grants only its actual returned IDs', () {
    final card = seed('我喜欢蓝色', keywords: ['蓝色']);
    final other = seed('另一个独立事实');
    final source = say('source', '说说蓝色。');
    final turn = begin(source);
    final read = call(turn, 'read', 'recall', {'query': '蓝色'});
    expect(read.applied, isTrue);
    expect(read.recallSelection!.ids, [card['id']]);
    expect(call(turn, 'unseen', 'revise', {'card': other['id'], 'text': '未授予的改写'}).code, 'card_not_in_turn');
    store.grantAgentCards(turnId: turn, cardRevisions: {card['id']! as String: card['row_rev']! as int});
    store.saveManual(
      CompanionMemory(id: card['id']! as String, text: '我喜欢橙色'),
      expectedRowRev: card['row_rev']! as int,
      currentValueChange: true,
      realityKnown: true,
    );
    expect(call(turn, 'late', 'revise', {'card': card['id'], 'text': '旧请求的绿色'}).code, 'control_changed');
    expect(store.cards().singleWhere((row) => row['id'] == card['id'])['text'], '我喜欢橙色');

    final raw = say('controlled-raw', '我收藏石版画。');
    final making = begin(raw);
    final rawCard = call(making, 'controlled-card', 'remember', {'text': '我收藏石版画。'}).targetId!;
    store.closeAgentTurn(making);
    final removing = begin(say('controlled-request', '忘记石版画，连原话也删。'), [actualCard(rawCard)]);
    final requested = call(removing, 'controlled-delete', 'forget', {'card': rawCard, 'deleteChat': true});
    final rawEraseId = requested.pendingRawEraseId!;
    store.closeAgentTurn(removing);
    expect(store.markRawEraseOffered(rawEraseId, characterId: null).state, 'awaiting');
    final changedCard = actualCard(card['id']! as String);
    store.saveManual(
      CompanionMemory(id: card['id']! as String, text: '我喜欢黑色'),
      expectedRowRev: changedCard['row_rev']! as int,
      currentValueChange: true,
      realityKnown: true,
    );
    final afterExternalControl = store.archive;
    expect(store.confirmRawErase(rawEraseId, characterId: null).state, 'invalidated');
    expect(store.archive, afterExternalControl);
    expect(_captured(store, raw), raw);

    final expiringRaw = say('expiring-raw', '我喜欢海盐饼干。');
    final expiringMaking = begin(expiringRaw);
    final expiringCard = call(expiringMaking, 'expiring-card', 'remember', {'text': '我喜欢海盐饼干。'}).targetId!;
    store.closeAgentTurn(expiringMaking);
    final expiringTurn = begin(say('expiring-request', '海盐饼干的记忆连原话也删。'), [actualCard(expiringCard)]);
    final expiring = call(expiringTurn, 'expiring-delete', 'forget', {'card': expiringCard, 'deleteChat': true});
    final expiringId = expiring.pendingRawEraseId!;
    final premature = begin(say('premature-retry', '请再次确认。'));
    expect(call(premature, 'deferred-retry', 'related', {'rawEraseRetry': true}).applied, isFalse);
    expect(store.pendingRawErase(characterId: null)!.id, expiringId);
    expect(store.markRawEraseOffered(expiringId, characterId: null).state, 'awaiting');
    final deadline = store.pendingRawErase(characterId: null)!.expiresAtUtcMs;
    expect(call(premature, 'awaiting-retry', 'related', {'rawEraseRetry': true}).applied, isFalse);
    expect(store.pendingRawErase(characterId: null)!.expiresAtUtcMs, deadline);
    // A delayed model continuation cannot reuse this already-submitted source.
    // The caller can even provide a future speech time; the Store admission time governs.
    final futureDated = store.submitMessage(id: 'early-expiry-source', sessionId: 'light:agent',
        text: '我想再申请。', saidAtUtc: now + 86400000, offsetMinutes: 0);

    final beforeExpiry = store.archive;
    now += const Duration(minutes: 5).inMilliseconds;
    expect(store.confirmRawErase(expiringId, characterId: null).state, 'expired');
    expect(store.markRawEraseOffered(expiringId, characterId: null).state, 'expired');
    expect(store.archive, beforeExpiry);
    expect(_captured(store, expiringRaw), expiringRaw);
    expect(store.pendingRawErase(characterId: null), isNull);
    const retryRead = {'rawEraseRetry': true};
    expect(call(premature, 'late-model-continuation', 'related', retryRead).code, 'raw_retry_needs_new_request');
    store.closeAgentTurn(premature);
    final lateTurn = begin(futureDated);
    expect(call(lateTurn, 'turn-opened-after-expiry', 'related', retryRead).code, 'raw_retry_needs_new_request');
    store.closeAgentTurn(lateTurn);
    expect(call(expiringTurn, 'same-source', 'related', retryRead).applied, isFalse);
    final wrongRole = begin(sayAs('retry-other-role', '请再删原话。', character('local:other-retry')));
    expect(call(wrongRole, 'related', 'related', retryRead).applied, isFalse);
    store.closeAgentTurn(wrongRole);
    store.closeAgentTurn(expiringTurn);
    final newSource = say('new-expiry-request', '请再确认一次，删掉海盐饼干的原话。');
    final newTurn = begin(newSource);
    final stableControl = store.archive['control_revision'];
    final stableCutoff = store.archive['history_after_seq'];
    // An unrelated pin updates memory, but does not change this raw deletion closure.
    final otherId = other['id']! as String;
    store.setPinned(id: otherId, expectedRowRev: actualCard(otherId)['row_rev']! as int, pinned: true);
    expect(store.archive['control_revision'], stableControl);
    for (final invalid in <MemoryRow>[
      {'rawEraseRetry': false}, {'rawEraseRetry': true, 'card': expiringCard}, {'rawEraseRetry': true, 'extra': 1},
    ]) {
      expect(call(newTurn, 'bad-read-${invalid.keys.join()}-${invalid.values.first}', 'related', invalid).applied, isFalse);
    }
    expect(call(newTurn, 'old-id', 'forget', {'rawEraseRetry': expiringId, 'deleteChat': true}).applied, isFalse);
    final located = call(newTurn, 'locate', 'related', retryRead);
    expect(located.applied, isTrue);
    expect(located.relatedCards, isEmpty);
    expect(located.targetId, isNotNull);
    expect(located.targetId, isNot(expiringId));
    final again = call(newTurn, 'locate', 'related', retryRead);
    expect(again.replayed, isTrue);
    expect(again.targetId, located.targetId);
    const receiptOnly = {'rawEraseRetry': true};
    final another = begin(say('unread-retry', '也要重新确认。'));
    final input = {'rawEraseRetry': located.targetId, 'deleteChat': true};
    expect(call(another, 'guessed', 'forget', input).applied, isFalse);
    expect(call(another, 'ordinary', 'related', {}).applied, isTrue);
    expect(call(another, 'after-ordinary', 'forget', input).applied, isFalse);
    final sameAnchor = call(another, 'real-read', 'related', receiptOnly);
    expect(sameAnchor.targetId, located.targetId);
    for (final invalid in <MemoryRow>[{...input, 'card': expiringCard}, {...input, 'changes': []},
      {...input, 'deleteChat': false}, {'rawEraseRetry': located.targetId}]) {
      expect(call(another, 'bad-write-${jsonEncode(invalid)}', 'forget', invalid).applied, isFalse);
    }
    // The new receipt is staged, then SQLite rejects the real COMMIT.
    // The original terminal holder must survive and the call must be retryable.
    database.execute('CREATE TEMP TABLE retry_parent (id INTEGER PRIMARY KEY)');
    database.execute('CREATE TEMP TABLE retry_child (p INTEGER REFERENCES retry_parent(id) DEFERRABLE INITIALLY DEFERRED)');
    database.execute("""CREATE TEMP TRIGGER fail_retry_commit AFTER UPDATE OF state ON main.memory_agent_calls
       WHEN NEW.call_id='request' AND NEW.state='applied'
       BEGIN INSERT INTO retry_child VALUES(99); END""");
    expect(() => call(another, 'request', 'forget', input), throwsA(isA<SqliteException>()));
    expect(store.agentToolCall(turnId: another, callId: 'request'), isNull);
    expect(store.pendingRawErase(characterId: null), isNull);
    expect(store.confirmRawErase(expiringId, characterId: null).state, 'expired');
    database.execute('DROP TRIGGER fail_retry_commit');
    final renewed = call(another, 'request', 'forget', input);
    expect(renewed.applied, isTrue);
    expect(renewed.changedCardIds, isEmpty);
    expect(renewed.controlRevision, stableControl);
    expect(store.archive['history_after_seq'], stableCutoff);
    expect(store.confirmRawErase(expiringId, characterId: null).state, 'not_found');
    final proposal = store.pendingRawErase(characterId: null)!;
    expect(proposal.id, renewed.pendingRawEraseId);
    expect(proposal.expiresAtUtcMs, isNull);
    expect(store.confirmRawErase(proposal.id, characterId: null).state, 'deferred');
    expect(call(newTurn, 'locate', 'related', retryRead).relatedCards, isNull);
    expect(store.markRawEraseOffered(proposal.id, characterId: null).state, 'awaiting');
    expect(store.pendingRawErase(characterId: null)!.expiresAtUtcMs, now + 5 * 60000);
    expect(store.confirmRawErase(proposal.id, characterId: null).state, 'confirmed');
    expect(store.messages().any((row) => row['id'] == expiringRaw['id']), isFalse);
    expect(store.messages().any((row) => row['id'] == newSource['id']), isTrue);
    expect(store.archive['history_after_seq'], stableCutoff);
    store.closeAgentTurn(newTurn);
    store.closeAgentTurn(another);

    // The first observation of expiry can be the related call. A source first
    // admitted at the absolute deadline already belongs to the next opportunity.
    final lazyRaw = say('lazy-expiry-raw', '我看到了木雕。');
    final made = begin(lazyRaw);
    final lazyCard = call(made, 'remember', 'remember', {'text': '我看到了木雕。'}).targetId!;
    store.closeAgentTurn(made);
    final lazyFirst = begin(say('lazy-expiry-original', '忘掉木雕，删原话。'), [actualCard(lazyCard)]);
    final lazyId = call(lazyFirst, 'first', 'forget', {'card': lazyCard, 'deleteChat': true}).pendingRawEraseId!;
    expect(store.markRawEraseOffered(lazyId, characterId: null).state, 'awaiting');
    store.closeAgentTurn(lazyFirst);
    now += 5 * 60000 - 1;
    final justBefore = say('one-ms-before-expiry', '重新发起原话删除。');
    now++;
    final exactlyAt = store.submitMessage(id: 'at-unobserved-expiry', sessionId: 'light:agent',
        text: '现在重新发起原话删除。', saidAtUtc: now - 86400000, offsetMinutes: 0);
    final atTurn = begin(exactlyAt);
    final onTime = call(atTurn, 'locate-at-deadline', 'related', retryRead);
    expect(onTime.applied, isTrue);
    final tooSoon = begin(justBefore);
    expect(call(tooSoon, 'late-after-expiry', 'related', retryRead).code, 'raw_retry_needs_new_request');
    expect(store.declineRawErase(lazyId, characterId: null).state, 'expired');
    expect(call(atTurn, 'renew-after-late-click', 'forget',
        {'rawEraseRetry': onTime.targetId, 'deleteChat': true}).pendingRawEraseId, isNotNull);
    store.closeAgentTurn(atTurn);
    store.closeAgentTurn(tooSoon);
  });

  test('structured ask-later reaches real reserve and once-only presentation without a raw invitation regex', () {
    store.initializeInitiative({
      'v': 2,
      'lastGreetingAtMs': null,
      'inviteAtMs': <int>[],
      'signalAtMs': <int>[],
      'declinedUntilMs': 0,
      'night': null,
    });
    final card = seed('这次修琴的情况');
    final source = say('source', '过一阵子再聊这个吧。');
    final turn = begin(source, [card]);
    final scheduled = call(turn, 'later', 'ask_later', {'card': card['id'], 'whenMs': now + 60000});
    expect(scheduled.applied, isTrue);
    expect(store.nextFollowup(nowMs: now), isNull);
    now += 60000;
    final initial = store.nextFollowup(nowMs: now)!;
    expect(initial['id'], scheduled.targetId);
    expect(initial['agent_origin'], 1);
    expect(initial['invitation'], source['text']);
    expect(store.isFollowupCurrent(initial, nowMs: now), isTrue);
    expect(call(turn, 'another-card', 'remember', {'text': '用户喜欢轻松聊天'}).applied, isTrue);
    expect(store.isFollowupCurrent(initial, nowMs: now), isFalse);
    final current = store.nextFollowup(nowMs: now)!;
    expect(current['id'], initial['id']);
    final spend = store.reserveInitiative(
      kind: 'followup',
      nowMs: now,
      maxPerDay: 2,
      gapMs: 0,
      followupId: current['id']! as String,
    )!;
    store.settleInitiative(spend, outcome: 'shown');
    expect(store.nextFollowup(nowMs: now), isNull);
    reopen();
    expect(store.followups().single['state'], 'asked');
    expect(store.nextFollowup(nowMs: now), isNull);
    store.deleteMessage(id: 'source', expectedSourceRev: 1);
    expect(store.followups(), isEmpty);
  });

  test('quiet and cancel retire actual pending followups without changing an unrelated card', () {
    final first = seed('项目进度');
    final other = seed('喜欢喝茶');
    final turn = begin(say('source', '这几件事都聊过了。'), [first, other]);
    expect(call(turn, 'schedule', 'ask_later', {'card': first['id'], 'whenMs': now}).applied, isTrue);
    expect(store.nextFollowup(nowMs: now), isNotNull);
    final pending = store.nextFollowup(nowMs: now)!;
    final cardBeforeNormal = actualCard(first['id']! as String);
    final paid = store.requests();
    expect(call(turn, 'already-normal', 'quiet', {'card': first['id'], 'mode': 'normal'}).applied, isTrue);
    final rebound = store.nextFollowup(nowMs: now)!;
    expect(store.isFollowupCurrent(pending, nowMs: now), isFalse);
    expect(store.isFollowupCurrent(rebound, nowMs: now), isTrue);
    for (final field in const [
      'id',
      'state',
      'card_id',
      'card_rev',
      'message_id',
      'source_rev',
      'invitation',
      'opens_at_ms',
      'expires_at_ms',
      'presented_at_ms',
    ]) {
      expect(rebound[field], pending[field]);
    }
    expect(actualCard(first['id']! as String), cardBeforeNormal);
    expect(store.requests(), paid);
    expect(call(turn, 'quiet', 'quiet', {'card': first['id'], 'mode': 'less'}).applied, isTrue);
    expect(store.nextFollowup(nowMs: now), isNull);
    expect(store.cards().singleWhere((card) => card['id'] == other['id']), other);
    expect(call(turn, 'quiet-topic', 'ask_later', {'card': first['id'], 'whenMs': now}).code, 'topic_quiet');
    expect(call(turn, 'other-later', 'ask_later', {'card': other['id'], 'whenMs': now}).applied, isTrue);
    expect(call(turn, 'cancel', 'cancel', {'card': other['id']}).applied, isTrue);
    expect(store.nextFollowup(nowMs: now), isNull);
    expect(store.cards().singleWhere((card) => card['id'] == other['id'])['plan_state'], 'cancelled');
  });

  test('cold reopen keeps identity receipts but never creates a fresh execution allowance', () {
    final source = say('source', '这是这次实际发送的原话。');
    final turn = begin(source);
    final remembered = call(turn, 'save', 'remember', {'text': '仅存一次的事实'});
    final pending = store.reserveAgentTaskCall(
      turnId: turn,
      callId: 'task',
      toolName: 'reminder',
      input: {'text': '待定'},
    );
    expect(pending.state, 'pending');
    reopen();
    final restored = store.beginAgentTurn(messageId: 'source', expectedSourceRev: 1, shownCardRevisions: const {});
    expect(restored['id'], turn);
    expect(restored['closed'], 1);
    expect(store.agentToolCall(turnId: turn, callId: 'save')!.targetId, remembered.targetId);
    expect(store.agentToolCall(turnId: turn, callId: 'task')!.state, 'pending');
    expect(call(turn, 'new-model-call', 'remember', {'text': '不可重规划'}).code, 'turn_closed');
    expect(store.cards(), hasLength(1));
    expect(store.taskForCommand('source', pending.itemNo), isNull);

    final keptRaw = say('declined-raw', '我喜欢叶片标本。');
    final keptTurn = begin(keptRaw);
    final keptCard = call(keptTurn, 'kept-card', 'remember', {'text': '我喜欢叶片标本。'}).targetId!;
    store.closeAgentTurn(keptTurn);
    final declining = begin(say('decline-request', '这条标本记忆连原话也删。'), [actualCard(keptCard)]);
    final offered = call(declining, 'decline-delete', 'forget', {'card': keptCard, 'deleteChat': true});
    final declinedId = offered.pendingRawEraseId!;
    final alreadySubmitted = say('same-ms-before-decline', '我现在再申请一次。');
    final beforeDecline = store.archive, beforeDeclineMessages = store.messages(), beforeDeclineCards = store.cards();
    expect(store.declineRawErase(declinedId, characterId: null).state, 'declined');
    expect(store.confirmRawErase(declinedId, characterId: null).state, 'declined');
    expect(store.archive, beforeDecline);
    expect(store.messages(), beforeDeclineMessages);
    expect(store.cards(), beforeDeclineCards);
    expect(_captured(store, keptRaw), keptRaw);
    expect(call(declining, 'decliner-cannot-reoffer', 'related', {'rawEraseRetry': true}).applied, isFalse);
    store.closeAgentTurn(declining);
    final second = begin(say('declined-again', '重新确认原来那句标本的话。'));
    final beforeDecision = begin(alreadySubmitted);
    expect(call(beforeDecision, 'late-after-click', 'related', {'rawEraseRetry': true}).code,
        'raw_retry_needs_new_request');
    store.closeAgentTurn(beforeDecision);
    // This second click must not move the first decline's sequence boundary.
    expect(store.declineRawErase(declinedId, characterId: null).state, 'declined');
    final retried = call(second, 'get-anchor', 'related', {'rawEraseRetry': true});
    expect(retried.applied, isTrue);
    expect(retried.relatedCards, isEmpty);
    final asked = call(second, 'retry-declined', 'forget', {'rawEraseRetry': retried.targetId, 'deleteChat': true});
    expect(asked.pendingRawEraseId, isNotNull);
    expect(asked.pendingRawEraseId, isNot(declinedId));
    expect(store.declineRawErase(asked.pendingRawEraseId!, characterId: null).state, 'declined');
    final originalRequestRow = store.messages().singleWhere((row) => row['id'] == 'decline-request');
    store.editMessage(id: 'decline-request', expectedSourceRev: originalRequestRow['source_rev'] as int,
        text: '我已经修改了最初的请求。');
    final changedOwner = begin(say('changed-original-owner', '请确认。'));
    expect(call(changedOwner, 'locate', 'related', {'rawEraseRetry': true}).applied, isFalse);
    store.closeAgentTurn(changedOwner);
    expect(store.invalidateRawErase(), isFalse);
    final afterLeave = begin(say('after-owner-leave', '还在吗？'));
    expect(call(afterLeave, 'get-anchor', 'related', {'rawEraseRetry': true}).applied, isFalse);
    expect(store.confirmRawErase(asked.pendingRawEraseId!, characterId: null).state, 'declined');
    expect(_captured(store, keptRaw), keptRaw);
    store.closeAgentTurn(afterLeave);
    store.closeAgentTurn(second);
    // Clear a still-locatable declined anchor, then replay the same applied read.
    final leavingSource = say('retry-live-leave-source', '我收藏灰色水晶。');
    final leavingAuthor = begin(leavingSource);
    final leavingCard = call(leavingAuthor, 'memory', 'remember', {'text': '我收藏灰色水晶。'}).targetId!;
    store.closeAgentTurn(leavingAuthor);
    final leavingTurn = begin(say('retry-live-leave-original', '忘掉水晶，请删原话。'), [actualCard(leavingCard)]);
    final leavingOffer = call(leavingTurn, 'original', 'forget', {'card': leavingCard, 'deleteChat': true});
    expect(store.declineRawErase(leavingOffer.pendingRawEraseId!, characterId: null).state, 'declined');
    store.closeAgentTurn(leavingTurn);
    final after = begin(say('retry-live-leave-next', '请重新申请。'));
    const readInput = {'rawEraseRetry': true};
    final live = call(after, 'locate', 'related', readInput);
    expect(live.applied, isTrue);
    expect(live.relatedCards, isEmpty);
    expect(store.invalidateRawErase(), isFalse);
    expect(call(after, 'locate', 'related', readInput).relatedCards, isNull);
    expect(call(after, 'new-read', 'related', readInput).applied, isFalse);
    expect(call(after, 'old-target', 'forget', {'rawEraseRetry': live.targetId, 'deleteChat': true}).applied, isFalse);
    expect(store.confirmRawErase(leavingOffer.pendingRawEraseId!, characterId: null).state, 'declined');
    expect(_captured(store, leavingSource), leavingSource);
    store.closeAgentTurn(after);


    final coldRaw = say('cold-raw', '我保存蓝色贝壳。');
    final coldMaking = begin(coldRaw);
    final coldCard = call(coldMaking, 'cold-card', 'remember', {'text': '我保存蓝色贝壳。'}).targetId!;
    store.closeAgentTurn(coldMaking);
    final coldDeleting = begin(say('cold-request', '忘掉蓝色贝壳，原话也不要。'), [actualCard(coldCard)]);
    final coldInput = <String, Object?>{'card': coldCard, 'deleteChat': true};
    final coldPending = call(coldDeleting, 'cold-delete', 'forget', coldInput);
    final coldId = coldPending.pendingRawEraseId!;
    expect(store.confirmRawErase(declinedId, characterId: null).state, 'not_found');
    expect(store.pendingRawErase(characterId: null)!.id, coldId);
    expect(store.markRawEraseOffered(coldId, characterId: null).state, 'awaiting');
    final deadline = store.pendingRawErase(characterId: null)!.expiresAtUtcMs!;
    expect(deadline, now + const Duration(minutes: 5).inMilliseconds);
    now += 60000;
    expect(store.markRawEraseOffered(coldId, characterId: null).state, 'awaiting');
    expect(store.pendingRawErase(characterId: null)!.expiresAtUtcMs, deadline);
    store.closeAgentTurn(coldDeleting);
    reopen();
    expect(store.pendingRawErase(characterId: null), isNull);
    expect(store.confirmRawErase(coldId, characterId: null).state, 'not_found');
    final coldReplay = call(coldDeleting, 'cold-delete', 'forget', coldInput);
    expect(coldReplay.replayed, isTrue);
    expect(coldReplay.rawEraseState, 'unavailable');
    expect(coldReplay.pendingRawEraseId, isNull);
    expect(_captured(store, coldRaw), coldRaw);
    expect(call(coldDeleting, 'cold-new-delete', 'forget', coldInput).code, 'turn_closed');
    final freshAfterReopen = begin(say('cold-retry-source', '请再确认。'));
    expect(call(freshAfterReopen, 'locate', 'related', {'rawEraseRetry': true}).applied, isFalse);
    store.closeAgentTurn(freshAfterReopen);
  });

  test('durable ordinals share original task fingerprints and late accepted receipts can drain', () {
    final source = say('source', '请提醒喝水，也记下蓝色。');
    const spec = CompanionReminderSpec(text: '喝水', waitReason: 'date_missing');
    final original = store.createReminderFromMessage(
      messageId: 'source',
      expectedSourceRev: 1,
      itemNo: 0,
      roomMode: 'light',
      executorId: 'phone',
      reminder: spec,
    );
    final turn = begin(source);
    final memory = call(turn, 'remember', 'remember', {'text': '蓝色'});
    final callInput = <String, Object?>{'text': '喝水'};
    final task = store.reserveAgentTaskCall(turnId: turn, callId: 'remind', toolName: 'reminder', input: callInput);
    expect(memory.itemNo, 1);
    expect(task.itemNo, 2);
    expect(
      store.reserveAgentTaskCall(turnId: turn, callId: 'remind', toolName: 'reminder', input: callInput).itemNo,
      2,
    );
    final actual = store.createReminderFromMessage(
      messageId: 'source',
      expectedSourceRev: 1,
      itemNo: task.itemNo,
      roomMode: 'light',
      executorId: 'phone',
      reminder: spec,
    );
    store.closeAgentTurn(turn);
    final settled = store.finishAgentTaskCall(turnId: turn, callId: 'remind', taskId: actual['task_id']! as String);
    expect(settled.state, 'accepted');
    expect(settled.taskId, actual['task_id']);
    expect(settled.taskId, isNot(original['task_id']));
    expect(store.taskForCommand('source', 2), actual);
    expect(
      store.finishAgentTaskCall(turnId: turn, callId: 'remind', taskId: actual['task_id']! as String).replayed,
      isTrue,
    );
  });

  test('a failed SQL commit rolls back the effect, call receipt and turn budget together', () {
    final turn = begin(say('source', '一次真实原话。'));
    database.execute(
      "CREATE TRIGGER fail_agent BEFORE INSERT ON memory_cards BEGIN SELECT RAISE(ABORT, 'fixture'); END",
    );
    expect(() => call(turn, 'save', 'remember', {'text': '必须原子保存'}), throwsA(isA<SqliteException>()));
    expect(store.cards(), isEmpty);
    expect(store.agentToolCall(turnId: turn, callId: 'save'), isNull);
    expect(database.select('SELECT changed_cards FROM memory_agent_turns').single['changed_cards'], '[]');
    database.execute('DROP TRIGGER fail_agent');
    expect(call(turn, 'save', 'remember', {'text': '必须原子保存'}).applied, isTrue);
  });

  test('a real schema14 fixture upgrades without changing existing cards or archive identity', () {
    final card = seed('原来就有的手记');
    say('source', '原来的聊天');
    final before = store.archive;
    restoreOldMemorySchema(database, 14);
    reopen();
    expect(database.select('PRAGMA user_version').single['user_version'], 25);
    expect(store.cards(), [card]);
    expect(store.archive, before);
    expect(database.select('SELECT * FROM memory_agent_turns'), isEmpty);
    expect(database.select('SELECT * FROM memory_agent_calls'), isEmpty);
  });

  test('a complete forget group retains independent clauses and rejects a bad later rewrite before writing', () {
    final original = say('original-group', '我住杭州，也喜欢红茶。');
    final creating = begin(original);
    final home = call(creating, 'home', 'remember', {'text': '我住杭州。'}).targetId!;
    final tea = call(creating, 'tea', 'remember', {
      'text': '我喜欢红茶。',
      'keywords': ['红茶', '饮品'],
    }).targetId!;
    final combined = call(creating, 'both', 'remember', {
      'text': '我住杭州，也喜欢红茶。',
      'keywords': ['我住杭州，也喜欢红茶。', '红茶'],
    }).targetId!;
    store.closeAgentTurn(creating);
    final turn = begin(say('forget-address', '住址不要保留，红茶那部分留着。'), [actualCard(home)]);
    final related = call(turn, 'related', 'related', {'card': home});
    expect(related.relatedCards!.map((row) => row['id']), containsAll([home, tea, combined]));
    final before = store.cards();
    final archive = store.archive;
    expect(
      call(turn, 'bad-tail', 'forget', {
        'changes': [
          {'card': home, 'forget': true},
          {'card': combined, 'text': '   '},
        ],
      }).code,
      'content_empty',
    );
    expect(store.cards(), before);
    expect(store.archive, archive);
    final originalMessages = store.messages();
    final badRawTail = call(turn, 'bad-raw-tail', 'forget', {
      'card': home,
      'deleteChat': true,
      'changes': [
        {'card': home, 'forget': true},
        {'card': combined, 'text': '   '},
      ],
    });
    expect(badRawTail.applied, isFalse);
    expect(badRawTail.code, 'content_empty');
    expect(store.cards(), before);
    expect(store.archive, archive);
    expect(store.messages(), originalMessages);
    expect(
      store.beginAgentTurn(
        messageId: 'forget-address',
        expectedSourceRev: 1,
        shownCardRevisions: const {},
      )['changed_cards'],
      isEmpty,
    );
    final applied = call(turn, 'retain-tea', 'forget', {
      'changes': [
        {'card': home, 'forget': true},
        {'card': combined, 'text': '我喜欢红茶。'},
      ],
    });
    expect(applied.applied, isTrue);
    expect(applied.changedCardIds, unorderedEquals([home, combined]));
    expect(store.cards().map((row) => row['id']), unorderedEquals([tea, combined]));
    expect(actualCard(tea), before.singleWhere((row) => row['id'] == tea));
    expect(actualCard(combined)['keywords'], ['红茶']);
    final retainedProof = (actualCard(combined)['evidence'] as List).cast<MemoryRow>();
    expect(retainedProof.single['message_id'], original['id']);
    expect(retainedProof.single['quote'], original['text']);
    expect(retainedProof.any((row) => row['message_id'] == 'forget-address'), isFalse);
    expect(store.messages().singleWhere((row) => row['id'] == original['id'])['text'], original['text']);
    expect(store.archive['control_revision'], (archive['control_revision']! as int) + 1);

    // Keep this original default-forget group as the independent control.
    // Public remember/merge/saveManual calls create the raw-linked survivors;
    // neither their proof groups nor their manual flag is inserted by SQL.
    store.closeAgentTurn(turn);
    final independentCards = store.cards();
    final independentSource = store.messages().singleWhere((row) => row['id'] == original['id']);
    final rawZ = say('raw-or-z', '我喜欢铜管乐。');
    final zTurn = begin(rawZ);
    final alternative = call(zTurn, 'or-z', 'remember', {
      'text': '我喜欢铜管乐。',
      'keywords': ['铜管乐'],
    }).targetId!;
    store.closeAgentTurn(zTurn);
    now += 60000;
    final rawX = say('raw-or-x', '我住厦门，也喜欢铜管乐和模型火车。');
    final xTurn = begin(rawX);
    final rawRoot = call(xTurn, 'raw-home', 'remember', {'text': '我住厦门。'}).targetId!;
    final duplicate = call(xTurn, 'or-x', 'remember', {
      'text': '我喜欢铜管乐。',
      'keywords': ['铜管乐'],
    }).targetId!;
    final manualProof = call(xTurn, 'manual-proof', 'remember', {'text': '我喜欢模型火车。'}).targetId!;
    final currentCards = store.cards(), currentMessages = store.messages(), currentArchive = store.archive;
    final currentRefused = call(xTurn, 'raw-current-source', 'forget', {'card': rawRoot, 'deleteChat': true});
    expect(currentRefused.applied, isFalse);
    expect(currentRefused.code, 'current_source');
    expect(store.cards(), currentCards);
    expect(store.messages(), currentMessages);
    expect(store.archive, currentArchive);
    store.closeAgentTurn(xTurn);
    final mergeOr = begin(say('merge-or', '铜管乐两条说的是同一件事。'), [actualCard(alternative), actualCard(duplicate)]);
    expect(
      call(mergeOr, 'merge-or', 'merge', {
        'card': alternative,
        'from': [duplicate],
      }).applied,
      isTrue,
    );
    store.closeAgentTurn(mergeOr);
    now += 60000;
    final manual = seed('我喜欢模型火车。', keywords: ['模型火车']);
    final manualId = manual['id']! as String;
    final mergeManual = begin(say('merge-manual', '模型火车这两条也相同。'), [actualCard(manualId), actualCard(manualProof)]);
    expect(
      call(mergeManual, 'merge-manual', 'merge', {
        'card': manualId,
        'from': [manualProof],
      }).applied,
      isTrue,
    );
    store.closeAgentTurn(mergeManual);
    final orBefore = actualCard(alternative);
    final manualBefore = actualCard(manualId);
    final alternatives = (orBefore['evidence'] as List).cast<MemoryRow>();
    expect(alternatives.map((row) => row['support_group']).toSet(), hasLength(2));
    expect(alternatives.map((row) => row['message_id']), unorderedEquals([rawZ['id'], rawX['id']]));
    expect(manualBefore['manual'], isTrue);
    expect((manualBefore['evidence'] as List).single, containsPair('message_id', rawX['id']));
    final request = store.reserveRequest(
      category: 'chat',
      provider: 'deepseek',
      model: 'deepseek-flash',
      inputTokens: 100,
      outputTokens: 800,
    )!;
    observed(request);
    final paid = store.requests();
    final deleting = begin(say('raw-forget', '忘掉厦门住址，连原话也删。'), [actualCard(rawRoot)]);
    final rawRelated = call(deleting, 'raw-related', 'related', {'card': rawRoot}).relatedCards!;
    expect(rawRelated.map((row) => row['id']), containsAll([rawRoot, alternative, manualId]));
    final rawRemoved = call(deleting, 'raw-forget', 'forget', {'card': rawRoot, 'deleteChat': true});
    expect(rawRemoved.applied, isTrue);
    expect(rawRemoved.changedCardIds, [rawRoot]);
    expect(rawRemoved.rawEraseState, 'pending');
    final rawEraseId = rawRemoved.pendingRawEraseId!;
    expect(_captured(store, rawX), rawX);
    expect(actualCard(alternative), orBefore);
    expect(actualCard(manualId), manualBefore);
    expect(store.requests(), paid);
    store.closeAgentTurn(deleting);
    expect(store.markRawEraseOffered(rawEraseId, characterId: null).state, 'awaiting');
    final rawConfirmed = store.confirmRawErase(rawEraseId, characterId: null);
    expect(rawConfirmed.state, 'confirmed');
    expect(rawConfirmed.changedCardIds, unorderedEquals([alternative, manualId]));
    expect(store.messages().any((row) => row['id'] == rawX['id']), isFalse);
    final keptZ = store.messages().singleWhere((row) => row['id'] == rawZ['id']);
    expect(keptZ['text'], rawZ['text']);
    expect(keptZ['source_rev'], rawZ['source_rev']);
    final keptOriginal = store.messages().singleWhere((row) => row['id'] == original['id']);
    expect(keptOriginal['text'], independentSource['text']);
    expect(keptOriginal['source_rev'], independentSource['source_rev']);
    for (final card in independentCards) {
      expect(actualCard(card['id']! as String), card);
    }
    final orAfter = actualCard(alternative);
    expect(orAfter['row_rev'], (orBefore['row_rev']! as int) + 1);
    expect(orAfter['manual'], isFalse);
    expect(orAfter['text'], orBefore['text']);
    expect(orAfter['current_basis_seq'], rawZ['first_seq']);
    expect(orAfter['source_at_ms'], rawZ['said_at_utc']);
    expect((orAfter['evidence'] as List).single, containsPair('message_id', rawZ['id']));
    final manualAfter = actualCard(manualId);
    expect(manualAfter['row_rev'], (manualBefore['row_rev']! as int) + 1);
    expect(manualAfter['manual'], isTrue);
    expect(manualAfter['text'], manualBefore['text']);
    expect(manualAfter['current_basis_seq'], manualBefore['current_basis_seq']);
    expect(manualAfter['source_at_ms'], manualBefore['source_at_ms']);
    expect(manualAfter['evidence'], isEmpty);
    expect(store.requests(), paid);
    expect(store.requests().single['sent_at_ms'], isNotNull);
    expect(store.requests().single['state'], 'finished');
    expect(store.requests().single['terminal'], 'complete');
    expect(store.requests().single['output_tokens'], 10);
    expect(
      () => say('raw-or-x', '我住厦门，也喜欢铜管乐和模型火车。'),
      throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', 'companion/deleted-source')),
    );
    store.closeAgentTurn(deleting);

    // A retained OR parent loses its newer basis. A child with an independent
    // direct proof must see that planned basis, not the parent's old row.
    now += 60000;
    final rawS = say('raw-ref-s', '铜管乐是我的爱好。');
    now += 60000;
    final rawK = say('raw-ref-k', '我的电话尾号是四二六一，我仍喜欢铜管乐。');
    final kTurn = begin(rawK);
    final refRoot = call(kTurn, 'ref-root', 'remember', {'text': '我的电话尾号是四二六一。'}).targetId!;
    final newerOr = call(kTurn, 'newer-or', 'remember', {
      'text': '我喜欢铜管乐。',
      'keywords': ['铜管乐'],
    }).targetId!;
    store.closeAgentTurn(kTurn);
    final mergeAgain = begin(say('merge-again', '仍然是同一个铜管乐爱好。'), [actualCard(alternative), actualCard(newerOr)]);
    expect(
      call(mergeAgain, 'merge-again', 'merge', {
        'card': alternative,
        'from': [newerOr],
      }).applied,
      isTrue,
    );
    store.closeAgentTurn(mergeAgain);
    final childClaim = store.nextAgentMaintenance(
      kind: 'extract',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
      forceTail: true,
    )!;
    final childTurn =
        store.beginAgentMaintenance(kind: 'extract', claimId: childClaim['id']! as String)['id']! as String;
    store.grantAgentCards(turnId: childTurn, cardRevisions: {alternative: actualCard(alternative)['row_rev']! as int});
    final child = call(childTurn, 'reference-child', 'remember', {
      'text': '铜管乐是用户的爱好。',
      'sources': [rawS['id']],
      'references': [alternative],
    }).targetId!;
    store.finishAgentMaintenance(turnId: childTurn, complete: true);
    expect(actualCard(child)['current_basis_seq'], rawK['first_seq']);
    expect((actualCard(child)['evidence'] as List).single, containsPair('message_id', rawS['id']));
    expect(rawS['first_seq']! as int, lessThan(rawK['first_seq']! as int));
    final refDeleting = begin(say('reference-forget', '忘掉电话号码，连原话也删。'), [actualCard(refRoot)]);
    expect(
      call(refDeleting, 'reference-root-related', 'related', {'card': refRoot}).relatedCards!.map((row) => row['id']),
      contains(alternative),
    );
    expect(
      call(refDeleting, 'reference-parent-related', 'related', {
        'card': alternative,
      }).relatedCards!.map((row) => row['id']),
      contains(child),
    );
    final beforeRefCards = store.cards(), beforeRefMessages = store.messages(), beforeRefArchive = store.archive;
    final refused = call(refDeleting, 'reference-forget', 'forget', {
      'card': refRoot,
      'deleteChat': true,
      'changes': [
        {'card': refRoot, 'forget': true},
        {
          'card': child,
          'text': '铜管乐是用户的爱好。',
          'references': [alternative],
        },
      ],
    });
    expect(refused.applied, isFalse);
    expect(refused.code, 'older_than_current');
    expect(store.cards(), beforeRefCards);
    expect(store.messages(), beforeRefMessages);
    expect(store.archive, beforeRefArchive);
    expect(store.requests(), paid);

    // A prepared destination topic must survive deletion of its last card in
    // this same public group. The retained rewrite uses the new real source.
    store.closeAgentTurn(refDeleting);
    final destinationRaw = say('destination-source', '我喝咖啡不加糖。');
    final destinationMaking = begin(destinationRaw);
    final destination = call(destinationMaking, 'destination-card', 'remember', {
      'text': '我喝咖啡不加糖。',
      'keywords': ['咖啡'],
    }).targetId!;
    expect(
      call(destinationMaking, 'destination-never', 'quiet', {'card': destination, 'mode': 'never'}).applied,
      isTrue,
    );
    store.closeAgentTurn(destinationMaking);
    final destinationTopic = actualCard(destination)['topic_id'];
    final movingMaking = begin(say('moving-source', '我想折一架纸飞机。'));
    final movingCard = call(movingMaking, 'moving-card', 'remember', {
      'text': '我想折一架纸飞机。',
      'keywords': ['纸飞机'],
    }).targetId!;
    store.closeAgentTurn(movingMaking);
    expect(store.cards().where((row) => row['topic_id'] == destinationTopic).map((row) => row['id']), [destination]);
    final destinationControls = store.topicControls();
    final movingSource = say('moving-current-source', '旧咖啡条目删掉，将这张记录改成我最近的咖啡甜度是无糖。');
    final moving = begin(movingSource, [actualCard(destination), actualCard(movingCard)]);
    final moved = call(moving, 'move-and-forget', 'forget', {
      'changes': [
        {'card': destination, 'forget': true},
        {
          'card': movingCard,
          'text': '我最近的咖啡甜度是无糖。',
          'keywords': ['无糖'],
          'sources': [movingSource['id']],
        },
      ],
    });
    expect(moved.applied, isTrue);
    expect(moved.changedCardIds, unorderedEquals([destination, movingCard]));
    expect(store.cards(includeInactive: true).any((row) => row['id'] == destination), isFalse);
    expect(actualCard(movingCard)['topic_id'], destinationTopic);
    expect(actualCard(movingCard)['topic_mode'], 'never');
    expect((actualCard(movingCard)['evidence'] as List).single, containsPair('message_id', movingSource['id']));
    expect(store.topicControls(), destinationControls);
    expect(
      store.messages().singleWhere((row) => row['id'] == destinationRaw['id']),
      allOf(
        containsPair('text', destinationRaw['text']),
        containsPair('source_rev', destinationRaw['source_rev']),
        containsPair('first_seq', destinationRaw['first_seq']),
      ),
    );
    expect(store.requests(), paid);

    // Surviving direct proof and a current parent both support the refreshed
    // basis. A retained child checks the preview before the same values persist.
    store.closeAgentTurn(moving);
    now += 60000;
    final refreshR10 = say('refresh-r10', '我喜欢陶笛，也参加周末合奏。');
    final refreshFirst = begin(refreshR10);
    final refreshCard = call(refreshFirst, 'refresh-r', 'remember', {'text': '我喜欢陶笛。'}).targetId!;
    final refreshChild = call(refreshFirst, 'refresh-c', 'remember', {'text': '我参加周末合奏。'}).targetId!;
    store.closeAgentTurn(refreshFirst);
    now += 60000;
    final refreshR20 = say('refresh-r20', '我住银杏路，也喜欢陶笛。');
    final refreshSecond = begin(refreshR20);
    final refreshRoot = call(refreshSecond, 'refresh-x', 'remember', {
      'text': '我住银杏路。',
      'keywords': ['银杏路'],
    }).targetId!;
    final refreshDuplicate = call(refreshSecond, 'refresh-duplicate', 'remember', {'text': '我喜欢陶笛。'}).targetId!;
    store.closeAgentTurn(refreshSecond);
    final refreshMerge = begin(say('refresh-merge', '两条陶笛记录是同一个爱好。'), [
      actualCard(refreshCard),
      actualCard(refreshDuplicate),
    ]);
    expect(
      call(refreshMerge, 'refresh-merge', 'merge', {
        'card': refreshCard,
        'from': [refreshDuplicate],
      }).applied,
      isTrue,
    );
    store.closeAgentTurn(refreshMerge);
    now += 60000;
    final refreshR30 = say('refresh-r30', '我把音乐当作长期爱好，临时玻璃展已经看完。');
    final refreshThird = begin(refreshR30);
    final refreshParent = call(refreshThird, 'refresh-p', 'remember', {'text': '我把音乐当作长期爱好。'}).targetId!;
    final refreshDisposable = call(refreshThird, 'refresh-d', 'remember', {'text': '临时玻璃展已经看完。'}).targetId!;
    store.closeAgentTurn(refreshThird);
    final refreshLink = begin(say('refresh-link', '忘掉临时玻璃展，陶笛和合奏的记录参照音乐爱好。'), [
      actualCard(refreshDisposable),
      actualCard(refreshCard),
      actualCard(refreshChild),
      actualCard(refreshParent),
    ]);
    expect(
      call(refreshLink, 'refresh-link', 'forget', {
        'changes': [
          {'card': refreshDisposable, 'forget': true},
          {
            'card': refreshCard,
            'text': '我喜欢陶笛。',
            'references': [refreshParent],
          },
          {
            'card': refreshChild,
            'text': '我参加周末合奏。',
            'references': [refreshCard],
          },
        ],
      }).applied,
      isTrue,
    );
    store.closeAgentTurn(refreshLink);
    final refreshBefore = actualCard(refreshCard);
    final refreshChildBefore = actualCard(refreshChild);
    final refreshParentBefore = actualCard(refreshParent);
    final refreshProofs = (refreshBefore['evidence'] as List).cast<MemoryRow>();
    expect(refreshProofs.map((proof) => proof['support_group']).toSet(), hasLength(2));
    expect(refreshProofs.map((proof) => proof['message_id']), unorderedEquals([refreshR10['id'], refreshR20['id']]));
    expect(refreshBefore['current_basis_seq'], refreshR30['first_seq']);
    expect(refreshChildBefore['current_basis_seq'], refreshR30['first_seq']);
    final refreshDeleting = begin(say('refresh-delete', '忘掉银杏路，连原话也删。'), [
      actualCard(refreshRoot),
      refreshBefore,
      refreshChildBefore,
    ]);
    final refreshRemoved = call(refreshDeleting, 'refresh-delete', 'forget', {
      'card': refreshRoot,
      'deleteChat': true,
      'changes': [
        {'card': refreshRoot, 'forget': true},
        {
          'card': refreshChild,
          'text': '我参加周末合奏。',
          'references': [refreshCard],
        },
      ],
    });
    expect(refreshRemoved.applied, isTrue);
    expect(refreshRemoved.changedCardIds, unorderedEquals([refreshRoot, refreshChild]));
    expect(refreshRemoved.rawEraseState, 'pending');
    expect(actualCard(refreshCard), refreshBefore);
    expect(actualCard(refreshChild)['row_rev'], (refreshChildBefore['row_rev']! as int) + 1);
    expect(_captured(store, refreshR20), refreshR20);
    store.closeAgentTurn(refreshDeleting);
    final refreshId = refreshRemoved.pendingRawEraseId!;
    expect(store.markRawEraseOffered(refreshId, characterId: null).state, 'awaiting');
    final refreshConfirmed = store.confirmRawErase(refreshId, characterId: null);
    expect(refreshConfirmed.state, 'confirmed');
    expect(refreshConfirmed.changedCardIds, unorderedEquals([refreshCard, refreshChild]));
    final refreshed = actualCard(refreshCard);
    expect(refreshed['row_rev'], (refreshBefore['row_rev']! as int) + 1);
    expect(refreshed['current_basis_seq'], refreshR30['first_seq']);
    expect(refreshed['source_at_ms'], refreshR30['said_at_utc']);
    expect((refreshed['evidence'] as List).single, containsPair('message_id', refreshR10['id']));
    final refreshedChild = actualCard(refreshChild);
    expect(refreshedChild['row_rev'], (refreshChildBefore['row_rev']! as int) + 2);
    expect(refreshedChild['current_basis_seq'], refreshR30['first_seq']);
    expect(refreshedChild['source_at_ms'], refreshR30['said_at_utc']);
    expect(
      (refreshedChild['evidence'] as List).single,
      allOf(
        containsPair('message_id', refreshR10['id']),
        containsPair('source_rev', refreshR10['source_rev']),
        containsPair('quote', refreshR10['text']),
      ),
    );
    expect(actualCard(refreshParent), refreshParentBefore);
    expect(
      store.memoryRetrievalCandidates(characterId: null).map((card) => card['id']),
      containsAll([refreshCard, refreshChild, refreshParent]),
    );
    expect(store.messages().any((source) => source['id'] == refreshR20['id']), isFalse);
    // The surviving originals keep every field the test captured; the store may
    // also carry its own extraction bookkeeping on them.
    Map<String, Object?> captured(Map<String, Object?> like) {
      final row = store.messages().singleWhere((source) => source['id'] == like['id']);
      return {for (final key in like.keys) key: row[key]};
    }

    expect(captured(refreshR10), refreshR10);
    expect(captured(refreshR30), refreshR30);
    expect(store.requests(), paid);
    store.closeAgentTurn(refreshDeleting);

    {
      // A manually backed fact survives the first operation and is a real
      // one-card residual. Three unrelated forgotten cards would exceed the
      // retry turn's limit even though publishing the proposal wrote zero cards.
      final otherCards = [seed('报名陶艺课。'), seed('喜欢观云。'), seed('常去书展。')];
      final source = say('retry-manual-source', '我住柏树路，也喜欢印章。');
      final setup = begin(source);
      final rootId = call(setup, 'root', 'remember', {'text': '我住柏树路。'}).targetId!;
      final duplicateId = call(setup, 'raw-seals', 'remember', {'text': '我喜欢印章。'}).targetId!;
      store.closeAgentTurn(setup);
      final standalone = seed('我喜欢印章。');
      final survivor = standalone['id']! as String;
      final merge = begin(say('retry-manual-merge', '这两条印章的事相同。'), [standalone, actualCard(duplicateId)]);
      expect(call(merge, 'merge', 'merge', {'card': survivor, 'from': [duplicateId]}).applied, isTrue);
      store.closeAgentTurn(merge);
      final originalRequest = begin(say('retry-manual-first', '忘掉柏树路，包括原话。'), [actualCard(rootId)]);
      expect(call(originalRequest, 'get-affected', 'related', {'card': rootId}).relatedCards!
          .map((row) => row['id']), contains(survivor));
      final first = call(originalRequest, 'first', 'forget', {'card': rootId, 'deleteChat': true});
      expect(first.changedCardIds, [rootId]);
      expect(store.declineRawErase(first.pendingRawEraseId!, characterId: null).state, 'declined');
      store.closeAgentTurn(originalRequest);
      final later = begin(say('retry-manual-second', '重新确认删除上次的原话。'), otherCards);
      final read = call(later, 'get-affected', 'related', {'rawEraseRetry': true});
      expect(read.relatedCards!.map((row) => row['id']), [survivor]);
      expect(read.relatedCards!.single['required_effect'], isTrue);
      final fresh = call(later, 'proposal', 'forget', {'rawEraseRetry': read.targetId, 'deleteChat': true});
      expect(fresh.changedCardIds, isEmpty);
      final freshId = fresh.pendingRawEraseId!;
      final tooMany = call(later, 'three-others', 'forget', {
        'changes': [for (final card in otherCards) {'card': card['id'], 'forget': true}],
      });
      expect(tooMany.code, 'card_limit');
      for (final card in otherCards) {
        expect(actualCard(card['id'] as String), card);
      }
      expect(store.markRawEraseOffered(freshId, characterId: null).state, 'awaiting');
      expect(store.confirmRawErase(freshId, characterId: null).changedCardIds, unorderedEquals([survivor]));
      expect(actualCard(survivor)['manual'], isTrue);
      expect(actualCard(survivor)['text'], standalone['text']);
      expect(actualCard(survivor)['evidence'], isEmpty);
      expect(store.messages().any((row) => row['id'] == source['id']), isFalse);
      store.closeAgentTurn(later);
    }
  });

  test('retrieval checks matching and obsolete paths to the same ancestor in one query', () {
    final parent = seed('我喜欢茶。'), left = seed('我喜欢绿茶。'), right = seed('我喜欢红茶。'), root = seed('我常去茶店。');
    void link(MemoryRow child, MemoryRow ancestor, int revision) => database.execute(
      'INSERT INTO memory_card_references(card_id,parent_card_id,parent_row_rev) VALUES (?,?,?)',
      [child['id'], ancestor['id'], revision],
    );
    link(left, parent, 1);
    link(right, parent, 2);
    link(root, left, 1);
    link(root, right, 1);
    var checks = 0;
    database.trace = SqliteTraceCallback((event) {
      if (event is SqliteTraceStatement && (event.sql?.contains('memory_card_references') ?? false)) checks++;
      return 0;
    });
    final candidates = store.memoryRetrievalCandidates(characterId: null);
    database.trace = null;
    expect(candidates.map((card) => card['id']), [parent['id'], left['id']]);
    expect(checks, 1);
  });

  for (final edit in ['pin', 'editor pin']) {
    test('a parent $edit keeps current stories visible without restoring stale references', () {
      final role = character('local:pin');
      const text = '我在练长笛。';
      final parent = seed(text)['id'] as String;
      String reference(String key, String parentId) {
        final turn = begin(sayAs(key, '我们聊过长笛。', role), [actualCard(parentId)]);
        final result = call(turn, key, 'remember', {
          'collection': 'our_story', 'text': '我们聊过$key。', 'sources': <String>[], 'references': [parentId],
        });
        expect(result.applied, isTrue, reason: result.code);
        store.closeAgentTurn(turn);
        return result.targetId!;
      }

      final stale = reference('第一次练习', parent);
      int save(bool pinned) => store.saveManual(
        CompanionMemory(id: parent, text: text, keywords: ['长笛'], pinned: pinned),
        expectedRowRev: actualCard(parent)['row_rev'] as int, currentValueChange: false, realityKnown: true,
      );
      save(false); // Changing the keywords invalidates the original reference.
      final child = reference('第二次练习', parent);
      final grandchild = reference('合奏', child);
      final visible = unorderedEquals([parent, child, grandchild]);
      expect(store.memoryPageCards(characterId: role).map((row) => row['id']), visible);

      if (edit == 'pin') {
        store.setPinned(id: parent, expectedRowRev: actualCard(parent)['row_rev'] as int, pinned: true);
      } else {
        save(true);
      }
      reopen();
      expect(store.memoryPageCards(characterId: role).map((row) => row['id']), visible);
      expect(store.memoryRetrievalCandidates(characterId: role).map((row) => row['id']), visible);
      expect(store.staleMemoryTargets(characterId: role).map((row) => row['id']), [stale]);
    });
  }

  test('planned reference revisions stay current while another character becomes read-stale without a write', () {
    final firstRole = character('local:first');
    final secondRole = character('local:second');
    final first = begin(sayAs('first-facts', '我住杭州，我们聊过这个地方。', firstRole));
    final home = call(first, 'home', 'remember', {
      'text': '我住杭州。',
      'keywords': ['住处'],
    }).targetId!;
    final story = call(first, 'story', 'remember', {
      'collection': 'our_story',
      'text': '我们聊过用户的住处。',
      'sources': <String>[],
      'references': [home],
    }).targetId!;
    store.closeAgentTurn(first);
    final second = begin(sayAs('second-facts', '我们也聊到过住处。', secondRole), [actualCard(home)]);
    final otherStory = call(second, 'story', 'remember', {
      'collection': 'our_story',
      'text': '另一个角色一起聊过住处。',
      'sources': <String>[],
      'references': [home],
    }).targetId!;
    store.closeAgentTurn(second);
    final otherBefore = actualCard(otherStory);
    final rawDeleting = begin(sayAs('raw-cross-role', '忘掉住址，连原话也删。', firstRole), [actualCard(home)]);
    final rawRelated = call(rawDeleting, 'raw-cross-role-related', 'related', {'card': home}).relatedCards!;
    expect(rawRelated.map((row) => row['id']), contains(story));
    expect(rawRelated.map((row) => row['id']), isNot(contains(otherStory)));
    final beforeRawCards = store.cards(), beforeRawMessages = store.messages(), beforeRawArchive = store.archive;
    final rawRefused = call(rawDeleting, 'raw-cross-role', 'forget', {
      'card': home,
      'deleteChat': true,
      'changes': [
        {'card': home, 'forget': true},
        {'card': story, 'forget': true},
      ],
    });
    expect(rawRefused.applied, isFalse);
    expect(rawRefused.code, 'card_not_in_turn');
    expect(store.cards(), beforeRawCards);
    expect(store.messages(), beforeRawMessages);
    expect(store.archive, beforeRawArchive);
    store.closeAgentTurn(rawDeleting);
    final editing = begin(sayAs('new-address', '现在住南京了。', firstRole), [actualCard(home), actualCard(story)]);
    final candidates = call(editing, 'related', 'related', {'card': home}).relatedCards!;
    expect(candidates.map((row) => row['id']), isNot(contains(otherStory)));
    expect(call(editing, 'incomplete', 'revise', {'card': home, 'text': '我住南京。'}).code, 'incomplete_effect_set');
    final edited = call(editing, 'complete', 'revise', {
      'changes': [
        {'card': home, 'text': '我住南京。'},
        {
          'card': story,
          'text': '我们聊过新的住处。',
          'sources': <String>[],
          'references': [home],
        },
      ],
    });
    expect(edited.applied, isTrue);
    expect(edited.currentCardRevisions[home], 2);
    expect(edited.currentCardRevisions[story], 2);
    expect(store.memoryRetrievalCandidates(characterId: firstRole).map((row) => row['id']), contains(story));
    expect(store.memoryPageCards(characterId: firstRole).map((row) => row['id']), contains(story));
    expect(actualCard(otherStory), otherBefore);
    expect(
      store.memoryRetrievalCandidates(characterId: secondRole).map((row) => row['id']),
      isNot(contains(otherStory)),
    );
    final stale = store.staleMemoryTargets(characterId: secondRole).single;
    expect(stale['id'], otherStory);
    expect(stale.containsKey('text'), isFalse);
    final cleanup = begin(sayAs('clean-stale', '不用再保留之前的故事。', secondRole));
    final shown = call(cleanup, 'stale', 'related', const {}).relatedCards!.single;
    expect(shown['id'], otherStory);
    expect(shown.containsKey('text'), isFalse);
    expect(call(cleanup, 'forget-stale', 'forget', {'card': otherStory}).applied, isTrue);
    expect(actualCard(home)['text'], '我住南京。');
    expect(actualCard(story)['text'], '我们聊过新的住处。');
  });

  test('a live notice may be recalled in chat but never read by an extraction turn', () {
    final card = store.rememberNotice(
      eventId: '1'.padLeft(64, '0'),
      notificationKey: '2'.padLeft(64, '0'),
      packageName: 'example.delivery',
      appName: 'Parcel',
      text: 'The parcel is ready for pickup.',
      observedAtMs: now,
      expectedControlRevision: store.archive['control_revision']! as int,
    )!;
    final id = card['id']! as String;
    final chat = begin(say('question', 'How is the parcel?'));
    CompanionAgentMemoryResult recall(String turn, String callId) => store.applyAgentMemoryTool(
      turnId: turn,
      callId: callId,
      toolName: 'recall',
      input: {'query': 'parcel'},
      rankedRecallIds: [id],
    );
    final fromChat = recall(chat, 'chat-lookup').recallSelection!;
    expect(fromChat.ids, [id]);
    expect(fromChat.block, contains('example.delivery'));
    expect(
      call(chat, 'chat-related', 'related', {'card': id}).relatedCards!.single['source'],
      containsPair('kind', 'notice'),
    );
    store.closeAgentTurn(chat);

    final claim = store.nextAgentMaintenance(
      kind: 'extract',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
      forceTail: true,
    )!;
    final maintenance = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
    final maintenanceId = maintenance['id']! as String;
    expect((maintenance['cards'] as List<MemoryRow>).map((row) => row['id']), isNot(contains(id)));
    final fromMaintenance = recall(maintenanceId, 'extract-lookup').recallSelection!;
    expect(fromMaintenance.ids, isEmpty);
    expect(fromMaintenance.block, isNot(contains('Parcel')));
    // Even a previously shown ID cannot turn the management tool into a source of notice text.
    store.grantAgentCards(turnId: maintenanceId, cardRevisions: {id: 1});
    final related = call(maintenanceId, 'extract-related', 'related', {'card': id});
    expect(related.relatedCards, isEmpty);
    store.finishAgentMaintenance(turnId: maintenanceId, complete: true);
  });

  test('semantic merge preserves actual AND and OR proof groups and consumed followup identity', () {
    final first = say('proof-one', '我住在杭州。');
    final second = say('proof-two', '住处一直没有变化。');
    final claim = store.nextAgentMaintenance(
      kind: 'extract',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
      forceTail: true,
    )!;
    final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String)['id']! as String;
    final target = call(turn, 'two-proofs', 'remember', {
      'text': '我住杭州。',
      'sources': [first['id'], second['id']],
    }).targetId!;
    store.finishAgentMaintenance(turnId: turn, complete: true);
    final detail = say('proof-dependent', '住处也是我们聊过的话题。');
    final dependentTurn = begin(detail, [actualCard(target)]);
    final dependent = call(dependentTurn, 'dependent', 'remember', {
      'text': '我们聊过用户在杭州的住处。',
      'references': [target],
    }).targetId!;
    store.closeAgentTurn(dependentTurn);
    expect(actualCard(dependent)['current_basis_seq'], greaterThan(actualCard(target)['current_basis_seq']! as int));
    final quietDependent = begin(say('quiet-dependent', '这条聊过住处的记录少提一点。'), [actualCard(dependent)]);
    expect(call(quietDependent, 'quiet-dependent', 'quiet', {'card': dependent, 'mode': 'less'}).applied, isTrue);
    store.closeAgentTurn(quietDependent);
    now += 3600000;
    final third = say('proof-three', '我的居住地是杭州。');
    expect(third['said_at_utc'], greaterThan(actualCard(target)['source_at_ms']! as int));
    final otherTurn = begin(third);
    final from = call(otherTurn, 'one-proof', 'remember', {'text': '我的居住地是杭州。'}).targetId!;
    store.closeAgentTurn(otherTurn);
    store.initializeInitiative({
      'v': 2,
      'lastGreetingAtMs': null,
      'inviteAtMs': <int>[],
      'signalAtMs': <int>[],
      'declinedUntilMs': 0,
      'night': null,
    });
    final invitation = begin(say('invitation', '现在可以再聊住处。'), [actualCard(from)]);
    final ticket = call(invitation, 'ask', 'ask_later', {'card': from, 'whenMs': now}).targetId!;
    final spend = store.reserveInitiative(kind: 'followup', nowMs: now, maxPerDay: 2, gapMs: 0, followupId: ticket)!;
    store.settleInitiative(spend, outcome: 'shown');
    store.closeAgentTurn(invitation);
    expect(third['first_seq'], greaterThan(actualCard(dependent)['current_basis_seq']! as int));
    final merging = begin(say('merge', '这两条说的是同一个住处。'), [actualCard(target), actualCard(from), actualCard(dependent)]);
    final merged = call(merging, 'merge-same', 'merge', {
      'card': target,
      'from': [from],
      'text': '我住杭州。',
      'updates': [
        {
          'card': dependent,
          'text': '我们聊过用户在杭州的同一个住处。',
          'sources': <String>[],
          'references': [target],
        },
      ],
    });
    expect(merged.applied, isTrue);
    expect(merged.changedCardIds, unorderedEquals([target, from, dependent]));
    expect(actualCard(target)['current_basis_seq'], third['first_seq']);
    expect(actualCard(dependent)['current_basis_seq'], third['first_seq']);
    expect(actualCard(target)['source_at_ms'], third['said_at_utc']);
    expect(actualCard(dependent)['source_at_ms'], third['said_at_utc']);
    expect(
      database.select('SELECT parent_row_rev FROM memory_card_references WHERE card_id=?', [
        dependent,
      ]).single['parent_row_rev'],
      actualCard(target)['row_rev'],
    );
    expect(store.memoryRetrievalCandidates(characterId: null).map((row) => row['id']), contains(dependent));
    final proofs = (actualCard(target)['evidence'] as List).cast<MemoryRow>();
    final groups = <String, Set<Object?>>{};
    for (final proof in proofs) {
      (groups[proof['support_group']! as String] ??= {}).add(proof['message_id']);
    }
    expect(
      groups.values,
      unorderedEquals([
        {first['id'], second['id']},
        {third['id']},
      ]),
    );
    expect(store.cards().map((row) => row['id']), unorderedEquals([target, dependent]));
    final consumed = store.followups().singleWhere((row) => row['id'] == ticket);
    expect(consumed['state'], 'asked');
    expect(consumed['card_id'], target);
    expect(store.nextFollowup(nowMs: now), isNull);
    expect(store.requests(), isEmpty);
    expect(actualCard(target)['topic_mode'], 'normal');
    expect(actualCard(dependent)['topic_mode'], 'less');
    store.closeAgentTurn(merging);

    // T and F describe the same fact. U and V share only their respective
    // topic keyword; they have different bodies, originals and no references.
    const sameFact = '你周四安排修琴，修的是小提琴。';
    final targetTurn = begin(say('topic-target-source', '我周四安排修琴，修的是小提琴。'));
    final topicTarget = call(targetTurn, 'topic-target', 'remember', {
      'text': sameFact,
      'keywords': ['修琴'],
    });
    expect(topicTarget.applied, isTrue);
    expect(
      call(targetTurn, 'topic-target-less', 'quiet', {'card': topicTarget.targetId, 'mode': 'less'}).applied,
      isTrue,
    );
    store.closeAgentTurn(targetTurn);
    final neighborTurn = begin(say('topic-target-neighbor-source', '我想请修琴师给中提琴调弦。'));
    final targetNeighbor = call(neighborTurn, 'topic-target-neighbor', 'remember', {
      'text': '你想请修琴师给中提琴调弦。',
      'keywords': ['修琴'],
    });
    expect(targetNeighbor.applied, isTrue);
    store.closeAgentTurn(neighborTurn);
    final topicTargetId = topicTarget.targetId!, targetNeighborId = targetNeighbor.targetId!;
    final normalTopic = actualCard(topicTargetId)['topic_id'];
    expect(actualCard(targetNeighborId)['topic_id'], normalTopic);
    final restoring = begin(say('topic-target-normal-source', '以后可以聊修琴了。'), [
      actualCard(topicTargetId),
      actualCard(targetNeighborId),
    ]);
    expect(call(restoring, 'topic-target-normal', 'quiet', {'card': topicTargetId, 'mode': 'normal'}).applied, isTrue);
    final scheduledTarget = call(restoring, 'topic-target-later', 'ask_later', {'card': topicTargetId, 'whenMs': now});
    expect(scheduledTarget.applied, isTrue);
    store.closeAgentTurn(restoring);
    final fromTurn = begin(say('topic-from-source', '我周四安排修琴，修的是小提琴。'));
    final topicFrom = call(fromTurn, 'topic-from', 'remember', {
      'text': sameFact,
      'keywords': ['小提琴'],
    });
    expect(topicFrom.applied, isTrue);
    expect(call(fromTurn, 'topic-from-never', 'quiet', {'card': topicFrom.targetId, 'mode': 'never'}).applied, isTrue);
    store.closeAgentTurn(fromTurn);
    final fromNeighborTurn = begin(say('topic-from-neighbor-source', '我喜欢小提琴的暖色音色。'));
    final fromNeighbor = call(fromNeighborTurn, 'topic-from-neighbor', 'remember', {
      'text': '你喜欢小提琴的暖色音色。',
      'keywords': ['小提琴'],
    });
    expect(fromNeighbor.applied, isTrue);
    store.closeAgentTurn(fromNeighborTurn);
    final topicFromId = topicFrom.targetId!, fromNeighborId = fromNeighbor.targetId!;
    final neverTopic = actualCard(topicFromId)['topic_id'];
    expect(neverTopic, isNot(normalTopic));
    expect(actualCard(fromNeighborId)['topic_id'], neverTopic);
    final untouchedNormal = actualCard(targetNeighborId), untouchedNever = actualCard(fromNeighborId);
    expect(untouchedNormal['topic_mode'], 'normal');
    expect(untouchedNever['topic_mode'], 'never');
    final topics = database
        .select('SELECT id,mode,control_anchors FROM memory_topics WHERE id IN (?,?) ORDER BY id', [
          normalTopic,
          neverTopic,
        ])
        .map((row) => Map<String, Object?>.from(row))
        .toList();
    expect(jsonDecode(topics.singleWhere((row) => row['id'] == normalTopic)['control_anchors']! as String), isEmpty);
    expect(jsonDecode(topics.singleWhere((row) => row['id'] == neverTopic)['control_anchors']! as String), ['小提琴']);
    final pendingTarget = store.followups().singleWhere((row) => row['id'] == scheduledTarget.targetId);
    expect(pendingTarget['state'], 'pending');
    expect(store.isFollowupCurrent(pendingTarget, nowMs: now), isTrue);
    final originalSpends = database
        .select('SELECT * FROM memory_initiative_spends')
        .map((row) => Map<String, Object?>.from(row))
        .toList();
    expect(originalSpends.single['id'], spend);
    expect(originalSpends.single['state'], 'shown');
    final mergingTopics = begin(say('merge-topics-source', '这两条修琴记录是同一件事。'), [
      actualCard(topicTargetId),
      actualCard(topicFromId),
    ]);
    final mergedTopics = call(mergingTopics, 'merge-topics', 'merge', {
      'card': topicTargetId,
      'from': [topicFromId],
    });
    expect(mergedTopics.applied, isTrue);
    expect(mergedTopics.changedCardIds, unorderedEquals([topicTargetId, topicFromId]));
    expect(mergedTopics.targetId, topicTargetId);
    expect(actualCard(topicTargetId)['topic_id'], neverTopic);
    expect(actualCard(topicTargetId)['topic_mode'], 'never');
    expect(store.cards().any((card) => card['id'] == topicFromId), isFalse);
    expect(actualCard(targetNeighborId), untouchedNormal);
    expect(actualCard(fromNeighborId), untouchedNever);
    expect(
      database.select('SELECT id,mode,control_anchors FROM memory_topics WHERE id IN (?,?) ORDER BY id', [
        normalTopic,
        neverTopic,
      ]),
      topics,
    );
    // Read the stored state before nextFollowup can refresh it. The merge
    // itself must retire this actual pending invitation without a new debit.
    final closedTarget = store.followups().singleWhere((row) => row['id'] == scheduledTarget.targetId);
    expect(closedTarget['state'], 'closed');
    expect(closedTarget['reason'], 'quiet');
    expect(closedTarget['card_id'], topicTargetId);
    for (final field in const [
      'id',
      'message_id',
      'source_rev',
      'invitation',
      'opens_at_ms',
      'expires_at_ms',
      'presented_at_ms',
    ]) {
      expect(closedTarget[field], pendingTarget[field]);
    }
    expect(database.select('SELECT * FROM memory_initiative_spends'), originalSpends);
    expect(store.nextFollowup(nowMs: now), isNull);
    expect(store.requests(), isEmpty);

    // These real originals identify the same unsweetened latte as coffee.
    // Internal controls may both match an explicit new synonymous body.
    store.closeAgentTurn(mergingTopics);
    final bodyExternalMaking = begin(say('body-external-source', '我喝咖啡不加糖。'));
    final bodyExternal = call(bodyExternalMaking, 'body-external', 'remember', {
      'text': '我喝咖啡不加糖。',
      'keywords': ['咖啡'],
    }).targetId!;
    expect(
      call(bodyExternalMaking, 'body-external-less', 'quiet', {'card': bodyExternal, 'mode': 'less'}).applied,
      isTrue,
    );
    store.closeAgentTurn(bodyExternalMaking);
    final bodyTargetRaw = say('body-target-source', '我最近的咖啡都是拿铁，甜度是无糖。');
    final bodyTargetMaking = begin(bodyTargetRaw);
    final bodyTarget = call(bodyTargetMaking, 'body-target', 'remember', {
      'text': '我最近的拿铁甜度是无糖。',
      'keywords': ['拿铁'],
    }).targetId!;
    store.closeAgentTurn(bodyTargetMaking);
    final bodyFromRaw = say('body-from-source', '我点的拿铁就是咖啡，最近一直选无糖。');
    final bodyFromMaking = begin(bodyFromRaw);
    final bodyFrom = call(bodyFromMaking, 'body-from', 'remember', {
      'text': '我点的拿铁最近一直无糖。',
      'keywords': ['无糖'],
    }).targetId!;
    store.closeAgentTurn(bodyFromMaking);
    final bodyQuieting = begin(say('body-quiet-source', '拿铁少提，无糖的这条不要主动提。'), [
      actualCard(bodyTarget),
      actualCard(bodyFrom),
    ]);
    expect(call(bodyQuieting, 'body-target-less', 'quiet', {'card': bodyTarget, 'mode': 'less'}).applied, isTrue);
    expect(call(bodyQuieting, 'body-from-never', 'quiet', {'card': bodyFrom, 'mode': 'never'}).applied, isTrue);
    store.closeAgentTurn(bodyQuieting);
    final bodyNeverTopic = actualCard(bodyFrom)['topic_id'];
    final bodyExternalTopic = actualCard(bodyExternal)['topic_id'];
    final bodyJoining = begin(say('body-merge-source', '这两条拿铁记录是同一种咖啡的无糖甜度。'), [
      actualCard(bodyTarget),
      actualCard(bodyFrom),
    ]);
    final beforeMixedBody = store.cards(includeInactive: true);
    final beforeMixedArchive = store.archive;
    final bodyControls = store.topicControls();
    final mixedBody = call(bodyJoining, 'body-mixed', 'merge', {
      'card': bodyTarget,
      'from': [bodyFrom],
      'text': '我最近的咖啡拿铁一直无糖。',
      'keywords': ['拿铁', '无糖'],
    });
    expect(mixedBody.applied, isFalse);
    expect(mixedBody.code, 'ambiguous_controlled_topic');
    expect(mixedBody.changedCardIds, isEmpty);
    expect(store.cards(includeInactive: true), beforeMixedBody);
    expect(store.archive, beforeMixedArchive);
    expect(store.topicControls(), bodyControls);
    final internalBody = call(bodyJoining, 'body-internal', 'merge', {
      'card': bodyTarget,
      'from': [bodyFrom],
      'text': '最近我的拿铁一直无糖。',
      'keywords': ['拿铁', '无糖'],
    });
    expect(internalBody.applied, isTrue);
    expect(internalBody.changedCardIds, unorderedEquals([bodyTarget, bodyFrom]));
    expect(actualCard(bodyTarget)['topic_id'], bodyNeverTopic);
    expect(actualCard(bodyTarget)['topic_mode'], 'never');
    expect(
      (actualCard(bodyTarget)['evidence'] as List).cast<MemoryRow>().map((row) => row['message_id']),
      unorderedEquals([bodyTargetRaw['id'], bodyFromRaw['id']]),
    );
    expect(store.topicControls(), bodyControls);
    store.closeAgentTurn(bodyJoining);

    // A later explicit body matches only the external coffee control. Its
    // less mode wins over the old never participant because it is this topic.
    final bodyAnotherMaking = begin(say('body-another-source', '这种饮品就是刚才的拿铁咖啡，我一直不加糖。'));
    final bodyAnother = call(bodyAnotherMaking, 'body-another', 'remember', {
      'text': '这种饮品一直不加糖。',
      'keywords': ['饮品'],
    }).targetId!;
    store.closeAgentTurn(bodyAnotherMaking);
    final bodyExternalJoining = begin(say('body-external-merge-source', '这条饮品记录与前面的咖啡甜度是同一件事。'), [
      actualCard(bodyTarget),
      actualCard(bodyAnother),
    ]);
    final externalBody = call(bodyExternalJoining, 'body-external-merge', 'merge', {
      'card': bodyTarget,
      'from': [bodyAnother],
      'text': '我最近喝咖啡不加糖。',
      'keywords': ['咖啡'],
    });
    expect(externalBody.applied, isTrue);
    expect(externalBody.changedCardIds, unorderedEquals([bodyTarget, bodyAnother]));
    expect(actualCard(bodyTarget)['topic_id'], bodyExternalTopic);
    expect(actualCard(bodyTarget)['topic_mode'], 'less');
    expect(store.cards(includeInactive: true).any((row) => row['id'] == bodyAnother), isFalse);
    expect(store.cards(includeInactive: true).where((row) => row['topic_id'] == bodyNeverTopic), isEmpty);
    expect(store.topicControls(), bodyControls);
    expect(
      call(bodyExternalJoining, 'body-still-quiet', 'ask_later', {'card': bodyTarget, 'whenMs': now}).code,
      'topic_quiet',
    );
    expect(store.requests(), isEmpty);
  });

  const longEditorKeyword = '我每个周末都会在家练习两个小时的古典吉他，然后和朋友一起散步。';
  for (final fixture in [
    (
      name: 'long default keyword',
      source: longEditorKeyword,
      tool: 'remember',
      input: <String, Object?>{'kind': 'fact', 'text': longEditorKeyword},
      keywords: [longEditorKeyword],
      edited: '我周末练习半小时吉他。',
    ),
    (
      name: 'person alias beyond eight keywords',
      source: '小周也叫周老师，是我的朋友。她周末练习古典吉他，也喜欢散步、红茶、读书和摄影。',
      tool: 'person',
      input: <String, Object?>{
        'text': '小周是我的朋友，周末练习古典吉他，喜欢散步、红茶、读书和摄影。',
        'keywords': ['朋友', '周末', '古典吉他', '散步', '红茶', '读书', '摄影', '小周'],
        'aliases': ['周老师'],
      },
      keywords: ['朋友', '周末', '古典吉他', '散步', '红茶', '读书', '摄影', '小周', '周老师'],
      edited: '周老师现在是我的吉他老师。',
    ),
  ]) {
    test('manual editing keeps automatic keywords beyond legacy limits: ${fixture.name}', () {
      final role = character('local:keyword-editor');
      final original = sayAs('editor-source', fixture.source, role);
      final turn = begin(original);
      final receipt = call(turn, 'automatic-card', fixture.tool, fixture.input);
      expect(receipt.applied, isTrue, reason: receipt.code);
      store.closeAgentTurn(turn);
      final cardId = receipt.targetId!;
      final row = store.memoryPageCards(characterId: role).single;
      expect(row['id'], cardId);
      final keywords = row['keywords'] as List<String>;
      expect(keywords, unorderedEquals(fixture.keywords));
      // The page changes only the body and carries its typed keywords back.
      final revision = store.saveManual(
        CompanionMemory(
          id: cardId,
          text: fixture.edited,
          kind: row['kind']! as String,
          keywords: keywords,
          pinned: row['pinned'] == true,
          expiresAt: row['expires_at_ms'] == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(row['expires_at_ms']! as int, isUtc: true),
        ),
        expectedRowRev: row['row_rev']! as int,
        currentValueChange: true,
        realityKnown: true,
      );
      expect(revision, (row['row_rev']! as int) + 1);
      reopen();
      final saved = store.memoryPageCards(characterId: role).single;
      expect(saved['id'], cardId);
      expect(saved['row_rev'], revision);
      expect(saved['text'], fixture.edited);
      expect(saved['keywords'] as List<String>, unorderedEquals(keywords));
      expect(saved['collection'], row['collection']);
      expect(saved['topic_id'], row['topic_id']);
      expect(saved['manual'], isTrue);
      expect(store.messages().single['text'], original['text']);
    });
  }

  test('ADD49 a person card keeps typed editor keywords through manual save and reopen', () {
    final role = character('local:person-editor');
    final original = sayAs('person-source', '小周就是周老师，是我的朋友。', role);
    final turn = begin(original);
    final person = call(turn, 'new-person', 'person', {
      'text': '周老师是用户的朋友。',
      'aliases': ['小周', '周老师'],
      'keywords': ['朋友', '小周'],
    }).targetId!;
    expect(call(turn, 'quiet-person-editor', 'quiet', {'card': person, 'mode': 'never'}).applied, isTrue);
    store.closeAgentTurn(turn);
    final row = store.memoryPageCards(characterId: role).single;
    expect(row['topic_mode'], 'never');
    // This is the editor's public-row contract and its actual save API. A
    // List<dynamic> containing strings still fails this List<String> cast.
    final keywords = row['keywords'] as List<String>;
    expect(keywords, unorderedEquals(['朋友', '小周', '周老师']));
    final revision = store.saveManual(
      CompanionMemory(
        id: row['id']! as String,
        text: '周老师是我的提琴老师。',
        kind: row['kind']! as String,
        keywords: keywords,
        pinned: row['pinned'] == true,
      ),
      expectedRowRev: row['row_rev']! as int,
      currentValueChange: true,
      realityKnown: true,
    );
    reopen();
    final saved = store.memoryPageCards(characterId: role).single;
    expect(saved['id'], person);
    expect(saved['row_rev'], revision);
    expect(saved['text'], '周老师是我的提琴老师。');
    expect(saved['collection'], 'person');
    expect(saved['keywords'] as List<String>, unorderedEquals(keywords));
    expect(store.messages().single['text'], original['text']);
    expect(saved['topic_id'], row['topic_id']);
    expect(saved['topic_mode'], 'never');
  });

  test('person aliases stay shared while stories and model history keep their captured character', () {
    final firstRole = character('workshop:["https://example.test","companion","one"]');
    final secondRole = character('local:other');
    expect(character('workshop:["https://example.test","companion","one"]'), firstRole);
    final first = begin(sayAs('about-person', '小周就是周老师，我和她一起谈过红茶。', firstRole));
    final person = call(first, 'person', 'person', {
      'text': '周老师是用户的朋友。',
      'aliases': ['小周', '周老师'],
      'keywords': <String>[],
    }).targetId!;
    final story = call(first, 'private', 'remember', {'collection': 'our_story', 'text': '我们聊过红茶。'}).targetId!;
    store.closeAgentTurn(first);
    say('legacy-user', '旧的用户原话');
    store.submitMessage(
      id: 'legacy-assistant',
      sessionId: 'light:agent',
      role: 'assistant',
      text: '没有可追认角色的旧回答',
      saidAtUtc: now,
      offsetMinutes: 0,
    );
    sayAs('own-assistant', '第一位的实际回答', firstRole, role: 'assistant');
    sayAs('other-user', '第二位的原话', secondRole);
    sayAs('other-assistant', '第二位的回答', secondRole, role: 'assistant');
    final candidates = store.memoryRetrievalCandidates(characterId: secondRole, input: '小周近况如何');
    expect(candidates.map((row) => row['id']), contains(person));
    expect(candidates.map((row) => row['id']), isNot(contains(story)));
    expect(
      selectMemoryContext(
        candidates,
        input: '小周近况如何',
        nowMs: now,
        controlRevision: store.archive['control_revision']! as int,
      ).ids,
      [person],
    );
    expect(store.memoryPageCards(characterId: firstRole).map((row) => row['id']), unorderedEquals([person, story]));
    expect(
      store.modelMessages(sessionId: 'light:agent', characterId: firstRole, limit: 1).single['id'],
      'own-assistant',
    );
    expect(store.modelMessages(sessionId: 'light:agent', characterId: null).map((row) => row['id']), ['legacy-user']);
    expect(
      store
          .modelMessages(sessionId: 'light:agent', characterId: firstRole)
          .any((row) => row['id'] == 'legacy-assistant' || row['id'] == 'other-user'),
      isFalse,
    );
  });

  test('shared moments use the page editor and deletion APIs without crossing character domains', () {
    final role = character('local:screen-companion'), other = character('local:other-companion');
    final source = sayAs('shared-evening', '昨晚我们一起看了那一集。', role);
    final turn = begin(source);
    final story = call(turn, 'shared-moment', 'remember', {
      'collection': 'our_story',
      'text': '昨晚我们一起看完了那一集。',
      'keywords': ['昨晚', '那一集'],
    }).targetId!;
    store.closeAgentTurn(turn);

    final row = store.memoryPageCards(characterId: role).single;
    expect(row['id'], story);
    expect(store.memoryPageCards(characterId: other), isEmpty);
    expect(store.memoryPageCards(characterId: null), isEmpty);
    final revision = store.saveManual(
      CompanionMemory(
        id: row['id']! as String,
        text: '昨晚我们只看了那一集的前半段。',
        kind: row['kind']! as String,
        keywords: row['keywords'] as List<String>,
        pinned: row['pinned'] == true,
      ),
      expectedRowRev: row['row_rev']! as int,
      currentValueChange: true,
      realityKnown: true,
    );
    reopen();
    final corrected = store.memoryPageCards(characterId: role).single;
    expect(corrected['row_rev'], revision);
    expect(corrected['text'], '昨晚我们只看了那一集的前半段。');
    expect(corrected['collection'], 'our_story');
    expect(corrected['character_id'], role);
    expect(store.memoryRetrievalCandidates(characterId: role).single['text'], corrected['text']);
    expect(store.messages().single['text'], source['text']);

    store.deleteCard(id: story, expectedRowRev: revision);
    reopen();
    expect(store.memoryPageCards(characterId: role), isEmpty);
    expect(store.memoryRetrievalCandidates(characterId: role), isEmpty);
    expect(store.messages().single['text'], source['text'], reason: 'deleting a memory does not erase its chat');
    expect(store.modelMessages(sessionId: 'light:agent', characterId: role), isEmpty,
      reason: 'the normal deletion cutoff prevents old chat from recreating the deleted memory');
  });

  test('maintenance roles share one write budget and every continuation has its own usage receipt', () {
    now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
    final firstRole = character('local:keeper-first');
    final secondRole = character('local:keeper-second');
    final quietCard = seed('很想念那株银杏。', keywords: ['银杏']);
    final quietId = quietCard['id']! as String;
    store.applyControl(topicIds: [quietCard['topic_id']! as String], kind: 'never');
    final firstSource = sayAs('day-first', '今天喝了红茶。', firstRole);
    sayAs('day-second', '今天散步了。', secondRole);
    now += 86400000;
    final estimatedContexts = <MemoryRow>[];
    final claim = store.nextAgentMaintenance(
      kind: 'organize',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
      estimateContextTokens: (context) {
        estimatedContexts.add(context);
        return jsonEncode(context).length;
      },
    )!;
    expect(claim['scope_characters'], [null, firstRole, secondRole]);
    final shared = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
    final sharedId = shared['id']! as String;
    expect((shared['cards'] as List<MemoryRow>).map((row) => row['id']), isNot(contains(quietId)));
    for (final ranked in <List<String>?>[null, [quietId]]) {
      final recalled = store.applyAgentMemoryTool(
        turnId: sharedId, callId: ranked == null ? 'lexical-quiet' : 'ranked-quiet', toolName: 'recall',
        input: {'query': '聊聊银杏'}, rankedRecallIds: ranked,
      );
      expect(recalled.applied, isTrue);
      expect(recalled.recallSelection!.ids, isNot(contains(quietId)));
    }
    final reviewed = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
    expect((reviewed['shown_cards'] as Map).containsKey(quietId), isFalse);
    expect(
      estimatedContexts,
      contains(
        allOf(
          containsPair('local_day', '2026-10-01'),
          containsPair('character_id', null),
          containsPair('zone_id', 'offset:0'),
          containsPair('sources', shared['sources']),
          containsPair('cards', shared['cards']),
          containsPair('presentations', shared['presentations']),
        ),
      ),
    );
    final one = store.reserveAgentMaintenanceRequest(
      turnId: sharedId,
      provider: 'deepseek',
      model: 'deepseek-flash',
      inputTokens: 500,
      outputTokens: 50,
    )!;
    expect(
      store.reserveAgentMaintenanceRequest(
        turnId: sharedId,
        provider: 'deepseek',
        model: 'deepseek-flash',
        inputTokens: 500,
        outputTokens: 50,
      ),
      isNull,
    );
    observed(one);
    final two = store.reserveAgentMaintenanceRequest(
      turnId: sharedId,
      provider: 'deepseek',
      model: 'deepseek-flash',
      inputTokens: 550,
      outputTokens: 50,
    )!;
    expect(two, isNot(one));
    observed(two, input: 120, output: 12);
    final diary = call(sharedId, 'diary', 'diary', {
      'text': '用户今天喝了红茶，也散了步。',
      'sources': (shared['sources'] as List).map((row) => (row as MemoryRow)['id']).toList(),
    });
    expect(diary.applied, isTrue);
    expect(actualCard(diary.targetId!)['local_day'], '2026-10-01');
    expect(store.isAgentTurnCurrent(sharedId), isTrue);
    store.finishAgentMaintenance(turnId: sharedId, complete: true);
    final first = store.beginAgentMaintenance(
      kind: 'organize',
      claimId: claim['id']! as String,
      characterId: firstRole,
    );
    final firstId = first['id']! as String;
    expect((first['sources'] as List).every((row) => (row as MemoryRow)['character_id'] == firstRole), isTrue);
    final three = store.reserveAgentMaintenanceRequest(
      turnId: firstId,
      provider: 'deepseek',
      model: 'deepseek-flash',
      inputTokens: 400,
      outputTokens: 50,
    )!;
    observed(three, input: 80, output: 8);
    expect(
      call(firstId, 'impression', 'impression', {'text': '用户愿意分享日常。', 'source': firstSource['id']}).applied,
      isTrue,
    );
    expect(
      call(firstId, 'story', 'remember', {
        'collection': 'our_story',
        'text': '我们聊过今天的红茶。',
        'source': firstSource['id'],
      }).applied,
      isTrue,
    );
    expect(
      call(firstId, 'fourth', 'remember', {'text': '超出整个父机会的第四张', 'source': firstSource['id']}).code,
      'card_limit',
    );
    store.finishAgentMaintenance(turnId: firstId, complete: true);
    expect(
      () => store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String, characterId: secondRole),
      throwsA(isA<DshRemoteException>()),
    );
    expect(store.requests().map((row) => row['id']), unorderedEquals([one, two, three]));
    expect(store.requests().fold<int>(0, (sum, row) => sum + (row['input_uncached']! as int)), 300);
    expect(store.requests().every((row) => row['terminal'] == 'complete'), isTrue);
    expect(
      store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (text) => text.length),
      isNull,
    );
    now += 86400000;
    final later = store.nextAgentMaintenance(
      kind: 'organize',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
    )!;
    expect(later['scope_characters'], [secondRole]);
    final remaining = store.beginAgentMaintenance(
      kind: 'organize',
      claimId: later['id']! as String,
      characterId: secondRole,
    );
    expect((remaining['sources'] as List).map((row) => (row as MemoryRow)['id']), ['day-second']);
    store.grantAgentCards(
      turnId: remaining['id']! as String,
      cardRevisions: {
        for (final row in remaining['cards'] as List<MemoryRow>) row['id']! as String: row['row_rev']! as int,
      },
    );
    expect(
      call(remaining['id']! as String, 'not-a-new-day', 'diary', {
        'text': '不能把前天的角色欠账当作昨天的日记。',
        'source': 'day-second',
      }).code,
      'diary_day_source_required',
    );
    expect(
      call(remaining['id']! as String, 'second-impression', 'impression', {
        'text': '用户会分享散步的日常。',
        'source': 'day-second',
      }).applied,
      isTrue,
    );
    store.finishAgentMaintenance(turnId: remaining['id']! as String, complete: true);
    now += 86400000;
    reopen();
    expect(
      store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (text) => text.length),
      isNull,
      reason: 'the served role revision is not recaptured from an older unfinished parent',
    );

    // The Page also exposes an existing private impression. Its real stored
    // role, not shared or another role's stronger control, chooses the topic.
    final editingImpression = store.cards().singleWhere(
      (row) => row['collection'] == 'impression' && row['character_id'] == firstRole,
    );
    final otherImpression = store.cards().singleWhere(
      (row) => row['collection'] == 'impression' && row['character_id'] == secondRole,
    );
    final editorOwnMaking = begin(sayAs('editor-own-source', '我们最近聊过咖啡。', firstRole));
    final editorOwn = call(editorOwnMaking, 'editor-own', 'remember', {
      'collection': 'our_story',
      'text': '我们最近聊过咖啡。',
      'keywords': ['咖啡'],
    }).targetId!;
    expect(call(editorOwnMaking, 'editor-own-less', 'quiet', {'card': editorOwn, 'mode': 'less'}).applied, isTrue);
    store.closeAgentTurn(editorOwnMaking);
    final editorOtherMaking = begin(sayAs('editor-other-source', '我们谈过咖啡的温度。', secondRole));
    final editorOther = call(editorOtherMaking, 'editor-other', 'remember', {
      'collection': 'our_story',
      'text': '我们谈过咖啡的温度。',
      'keywords': ['咖啡'],
    }).targetId!;
    expect(
      call(editorOtherMaking, 'editor-other-never', 'quiet', {'card': editorOther, 'mode': 'never'}).applied,
      isTrue,
    );
    store.closeAgentTurn(editorOtherMaking);
    final editorSharedMaking = begin(say('editor-shared-source', '我喝咖啡不加糖。'));
    final editorShared = call(editorSharedMaking, 'editor-shared', 'remember', {
      'text': '我喝咖啡不加糖。',
      'keywords': ['咖啡'],
    }).targetId!;
    expect(
      call(editorSharedMaking, 'editor-shared-never', 'quiet', {'card': editorShared, 'mode': 'never'}).applied,
      isTrue,
    );
    store.closeAgentTurn(editorSharedMaking);
    final editorOwnBefore = actualCard(editorOwn);
    final editorOtherBefore = actualCard(editorOther);
    final editorSharedBefore = actualCard(editorShared);
    final editorControls = store.topicControls();
    final editorRequests = store.requests();
    final editingImpressionId = editingImpression['id']! as String;
    expect(store.memoryPageCards(characterId: firstRole).map((row) => row['id']), contains(editingImpressionId));
    expect(
      store.memoryPageCards(characterId: secondRole).map((row) => row['id']),
      isNot(contains(editingImpressionId)),
    );
    store.saveManual(
      CompanionMemory(
        id: editingImpressionId,
        text: '我们聊起咖啡时彼此更放松。',
        kind: editingImpression['kind']! as String,
        keywords: (editingImpression['keywords']! as List).cast<String>(),
        pinned: editingImpression['pinned'] == true,
      ),
      expectedRowRev: actualCard(editingImpressionId)['row_rev']! as int,
      currentValueChange: true,
      realityKnown: true,
    );
    final privateEdited = actualCard(editingImpressionId);
    expect(privateEdited['collection'], 'impression');
    expect(privateEdited['character_id'], firstRole);
    expect(privateEdited['topic_id'], editorOwnBefore['topic_id']);
    expect(privateEdited['topic_mode'], 'less');
    expect(privateEdited['row_rev'], (editingImpression['row_rev']! as int) + 1);
    expect(actualCard(editorOwn), editorOwnBefore);
    expect(actualCard(editorOther), editorOtherBefore);
    expect(actualCard(editorShared), editorSharedBefore);
    expect(actualCard(otherImpression['id']! as String), otherImpression);
    expect(store.topicControls(), editorControls);
    expect(store.requests(), editorRequests);

    // Keep the three existing coffee controls above. A different real topic
    // makes the fixed-layer invitation and ambiguity checks independent.
    final magnoliaMaking = begin(sayAs('fixed-magnolia-source', '我们看过玉兰，也谈过散步。', firstRole));
    final magnolia = call(magnoliaMaking, 'fixed-magnolia', 'remember', {
      'collection': 'our_story',
      'text': '我们看过玉兰。',
      'keywords': ['玉兰'],
    });
    expect(magnolia.applied, isTrue);
    expect(
      call(magnoliaMaking, 'fixed-magnolia-never', 'quiet', {'card': magnolia.targetId, 'mode': 'never'}).applied,
      isTrue,
    );
    store.closeAgentTurn(magnoliaMaking);
    final bookMaking = begin(say('fixed-book-source', '我喜欢读纸书。'));
    final book = call(bookMaking, 'fixed-book', 'remember', {
      'text': '我喜欢读纸书。',
      'keywords': ['纸书'],
    });
    expect(book.applied, isTrue);
    store.closeAgentTurn(bookMaking);
    final impressionSource = sayAs('fixed-invitation-source', '我们聊过玉兰，散步时更自在。', firstRole);
    final impressionWriting = begin(impressionSource, [actualCard(editingImpressionId), actualCard(book.targetId!)]);
    expect(
      call(impressionWriting, 'fixed-invitation-impression', 'impression', {
        'card': editingImpressionId,
        'text': '聊过玉兰后，散步时彼此更自在。',
        'keywords': ['散步'],
        'sources': [impressionSource['id']],
        'references': [book.targetId],
      }).applied,
      isTrue,
    );
    store.closeAgentTurn(impressionWriting);
    final invitedImpression = actualCard(editingImpressionId);
    expect(invitedImpression['topic_id'], actualCard(magnolia.targetId!)['topic_id']);
    expect(invitedImpression['topic_mode'], 'never');
    expect(invitedImpression['keywords'], ['散步']);
    final cardsBeforeFixedReads = store.cards();
    final controlsBeforeFixedReads = store.topicControls();
    final archiveBeforeFixedReads = store.archive;
    final requestsBeforeFixedReads = store.requests();
    List<String> fixedIds(String? input, int expectedDomainSelects) {
      var selects = 0;
      database.trace = SqliteTraceCallback((event) {
        if (event is SqliteTraceStatement && (event.sql?.contains('SELECT c.*,t.mode AS topic_mode') ?? false)) {
          selects++;
        }
        return 0;
      });
      try {
        final rows = store.memoryFixedLayerCards(
          characterId: firstRole, fromDay: '2026-10-02', beforeDay: '2026-10-04', explicitUserInput: input,
        );
        expect(selects, expectedDomainSelects, reason: 'one fixed-layer SELECT, plus one for an invitation');
        return [for (final row in rows) row['id']! as String];
      } finally {
        database.trace = null;
      }
    }
    for (final input in [null, '  ', '今天看见玉兰了。', '如果玉兰怎么样？', '「聊聊玉兰」']) {
      expect(fixedIds(input, 1), isNot(contains(editingImpressionId)));
    }
    expect(fixedIds('请，聊聊玉兰？！', 2), contains(editingImpressionId));
    expect(
      store
          .memoryFixedLayerCards(
            characterId: firstRole,
            fromDay: '2026-10-02',
            beforeDay: '2026-10-04',
            explicitUserInput: '聊聊玉兰',
          )
          .map((row) => row['id']),
      contains(editingImpressionId),
    );
    expect(
      store
          .memoryFixedLayerCards(
            characterId: null,
            fromDay: '2026-10-02',
            beforeDay: '2026-10-04',
            explicitUserInput: '聊聊玉兰',
          )
          .map((row) => row['id']),
      isNot(contains(editingImpressionId)),
    );
    expect(
      store
          .memoryFixedLayerCards(
            characterId: secondRole,
            fromDay: '2026-10-02',
            beforeDay: '2026-10-04',
            explicitUserInput: '聊聊玉兰',
          )
          .map((row) => row['id']),
      isNot(contains(editingImpressionId)),
    );
    expect(store.cards(), cardsBeforeFixedReads);
    expect(store.topicControls(), controlsBeforeFixedReads);
    expect(store.archive, archiveBeforeFixedReads);
    expect(store.requests(), requestsBeforeFixedReads);

    // A shared ordinary card is outside the fixed subset but inside the
    // same real selection domain, so it can make the invitation ambiguous.
    final ambiguousMaking = begin(say('fixed-shared-magnolia-source', '我在窗边养了一盆玉兰。'));
    final ambiguous = call(ambiguousMaking, 'fixed-shared-magnolia', 'remember', {
      'text': '我在窗边养了一盆玉兰。',
      'keywords': ['玉兰'],
    });
    expect(ambiguous.applied, isTrue);
    expect(
      call(ambiguousMaking, 'fixed-shared-magnolia-never', 'quiet', {
        'card': ambiguous.targetId,
        'mode': 'never',
      }).applied,
      isTrue,
    );
    expect(actualCard(ambiguous.targetId!)['topic_id'], isNot(invitedImpression['topic_id']));
    expect(store.memoryPageCards(characterId: firstRole).map((row) => row['id']), contains(editingImpressionId));
    expect(
      store
          .memoryFixedLayerCards(
            characterId: firstRole,
            fromDay: '2026-10-02',
            beforeDay: '2026-10-04',
            explicitUserInput: '聊聊玉兰',
          )
          .map((row) => row['id']),
      isNot(contains(editingImpressionId)),
    );
    expect(
      call(ambiguousMaking, 'fixed-shared-magnolia-forget', 'forget', {'card': ambiguous.targetId}).applied,
      isTrue,
    );
    store.closeAgentTurn(ambiguousMaking);
    expect(
      store
          .memoryFixedLayerCards(
            characterId: firstRole,
            fromDay: '2026-10-02',
            beforeDay: '2026-10-04',
            explicitUserInput: '聊聊玉兰',
          )
          .map((row) => row['id']),
      contains(editingImpressionId),
    );

    // The other role can update a shared parent without rewriting this
    // private impression. An invitation cannot revive its stale reference.
    final bookChanging = begin(sayAs('fixed-book-changed-source', '我现在主要读电子书。', secondRole), [
      actualCard(book.targetId!),
    ]);
    expect(
      call(bookChanging, 'fixed-book-changed', 'remember', {
        'card': book.targetId,
        'text': '我现在主要读电子书。',
        'keywords': ['电子书'],
      }).applied,
      isTrue,
    );
    store.closeAgentTurn(bookChanging);
    expect(store.memoryPageCards(characterId: firstRole).map((row) => row['id']), isNot(contains(editingImpressionId)));
    expect(
      store
          .memoryFixedLayerCards(
            characterId: firstRole,
            fromDay: '2026-10-02',
            beforeDay: '2026-10-04',
            explicitUserInput: '聊聊玉兰',
          )
          .map((row) => row['id']),
      isNot(contains(editingImpressionId)),
    );

    // These are the Scope's explicit half-open date bounds, not a claim
    // that the Owner's current October 4 window includes October 1.
    final dated = actualCard(diary.targetId!);
    store.saveManual(
      CompanionMemory(id: diary.targetId!, text: dated['text']! as String, keywords: const ['红茶']),
      expectedRowRev: dated['row_rev']! as int,
      currentValueChange: true,
      realityKnown: true,
    );
    final diaryQuieting = begin(say('fixed-diary-quiet-source', '那天日记里的红茶暂时不主动聊。'), [actualCard(diary.targetId!)]);
    expect(
      call(diaryQuieting, 'fixed-diary-never', 'quiet', {'card': diary.targetId, 'mode': 'never'}).applied,
      isTrue,
    );
    store.closeAgentTurn(diaryQuieting);
    expect(actualCard(diary.targetId!)['local_day'], '2026-10-01');
    expect(
      store
          .memoryFixedLayerCards(characterId: firstRole, fromDay: '2026-09-30', beforeDay: '2026-10-02')
          .map((row) => row['id']),
      isNot(contains(diary.targetId)),
    );
    expect(
      store
          .memoryFixedLayerCards(
            characterId: firstRole,
            fromDay: '2026-09-30',
            beforeDay: '2026-10-02',
            explicitUserInput: '聊聊红茶',
          )
          .map((row) => row['id']),
      contains(diary.targetId),
    );
    expect(
      store
          .memoryFixedLayerCards(
            characterId: firstRole,
            fromDay: '2026-09-30',
            beforeDay: '2026-10-01',
            explicitUserInput: '聊聊红茶',
          )
          .map((row) => row['id']),
      isNot(contains(diary.targetId)),
    );
    expect(
      store
          .memoryFixedLayerCards(
            characterId: firstRole,
            fromDay: '2026-10-02',
            beforeDay: '2026-10-04',
            explicitUserInput: '聊聊红茶',
          )
          .map((row) => row['id']),
      isNot(contains(diary.targetId)),
    );
  });

  for (final correction in ['years', 'minutes', 'forward', 'unsent']) {
    test('daily organization keeps its receipts across a clock correction: $correction', () {
      const day = 86400000;
      final recorded = DateTime.utc(2030, 4, 1, 12).millisecondsSinceEpoch;
      final corrected = switch (correction) {
        'minutes' => recorded - 30 * 60000,
        'forward' => recorded + 2 * day,
        _ => DateTime.utc(2026, 12, 4, 12).millisecondsSinceEpoch,
      };
      MemoryRow? claim() => store.nextAgentMaintenance(
        kind: 'organize', offsetMinutes: 0, estimateTokens: (text) => text.length,
      );
      String? reserve(String turn) => store.reserveAgentMaintenanceRequest(
        turnId: turn, provider: 'deepseek', model: 'deepseek-flash', inputTokens: 100, outputTokens: 20,
      );
      now = recorded - day;
      say('old-organize-source', '昨天一起读了散文。');
      now = recorded;
      final first = claim()!;
      final oldTurn = store.beginAgentMaintenance(kind: 'organize', claimId: first['id']! as String)['id']! as String;
      if (correction != 'unsent') observed(reserve(oldTurn)!);
      store.finishAgentMaintenance(turnId: oldTurn, complete: correction != 'unsent');
      final receipts = store.requests();
      final original = database.select(
        'SELECT created_at_ms,local_day,state FROM memory_agent_maintenance_claims WHERE id=?', [first['id']],
      ).single;
      if (correction == 'years') {
        restoreOldMemorySchema(database, 20);
        reopen();
        expect(database.select('PRAGMA user_version').single['user_version'], 25);
      }
      now = corrected - day;
      say('corrected-yesterday', '昨天一起练了吉他。');
      now = corrected;
      reopen();
      if (correction == 'years' || correction == 'minutes') {
        expect(claim(), isNull, reason: 'a backward jump does not create an immediate extra opportunity');
        // Queue tomorrow's eligible source while this opportunity is cooling down.
        say('corrected-today', '今天一起观察了月亮。');
        now = corrected + day - 1;
        reopen();
        expect(claim(), isNull);
        now = correction == 'minutes' ? recorded + day : corrected + day;
        reopen();
      }
      final next = claim();
      expect(next, isNotNull, reason: 'a charged future day cannot suppress every corrected calendar day');
      final turn = store.beginAgentMaintenance(kind: 'organize', claimId: next!['id']! as String)['id']! as String;
      final physical = reserve(turn);
      expect(physical, isNotNull, reason: 'the logical daily opportunity can reserve its first physical request');
      observed(physical!);
      store.finishAgentMaintenance(turnId: turn, complete: true);
      expect(claim(), isNull, reason: 'a completed day receives one opportunity');
      if (correction != 'unsent') {
        final oldReceipt = store.requests().singleWhere((row) => row['id'] == receipts.single['id']);
        expect(oldReceipt, receipts.single);
      }
      expect(database.select(
        'SELECT created_at_ms,local_day,state FROM memory_agent_maintenance_claims WHERE id=?', [first['id']],
      ).single, original);
      if (correction == 'years') {
        now = recorded;
        reopen();
        expect(claim(), isNull, reason: 'returning to the originally charged calendar day cannot buy it again');
      }
    });
  }

  test('a future physical organization receipt preserves its cost and gives just one later day to two owners', () {
    const day = 86400000;
    final corrected = DateTime.utc(2026, 12, 4, 12).millisecondsSinceEpoch;
    final ahead = DateTime.utc(2030, 4, 1, 12).millisecondsSinceEpoch;
    MemoryRow? claim(CompanionMemoryStore owner) => owner.nextAgentMaintenance(
      kind: 'organize', offsetMinutes: 0, estimateTokens: (text) => text.length,
    );
    String? reserve(String turn) => store.reserveAgentMaintenanceRequest(
      turnId: turn, provider: 'deepseek', model: 'deepseek-flash', inputTokens: 100, outputTokens: 20,
    );
    now = corrected - 4 * day;
    say('early-source', '昨天一起整理了书架。');
    now += day;
    final original = claim(store)!;
    final turn = store.beginAgentMaintenance(kind: 'organize', claimId: original['id']! as String)['id']! as String;
    now = ahead;
    observed(reserve(turn)!);
    store.finishAgentMaintenance(turnId: turn, complete: true);
    final oldReceipt = store.requests().single;

    now = corrected - day;
    say('first-day', '昨天读了新书。');
    now = corrected;
    reopen();
    final early = claim(store);
    if (early != null) {
      final pending = store.beginAgentMaintenance(kind: 'organize', claimId: early['id']! as String)['id']! as String;
      expect(reserve(pending), isNull);
      store.finishAgentMaintenance(turnId: pending, complete: false);
    }
    say('second-day', '今天给小树浇了水。');
    now += day;
    reopen();
    final peer = CompanionMemoryStore(
      sqlite3.open('${directory.path}/memory.sqlite'), nowMilliseconds: () => now, createId: id,
    );
    try {
      final daily = claim(store)!;
      expect(claim(peer)?['id'], daily['id']);
      final active = store.beginAgentMaintenance(kind: 'organize', claimId: daily['id']! as String)['id']! as String;
      store.setRequestBudget(const CompanionMemoryBudget(dailyInputTokens: 150));
      expect(reserve(active), isNull, reason: 'the old input tokens still count against the ordinary budget');
      store.setRequestBudget(const CompanionMemoryBudget());
      final current = reserve(active);
      expect(current, isNotNull, reason: 'the old physical receipt must stop blocking the corrected daily opportunity');
      observed(current!);
      store.finishAgentMaintenance(turnId: active, complete: true);
      expect(claim(peer), isNull);
      expect(store.requests().singleWhere((row) => row['id'] == oldReceipt['id']), oldReceipt);
      expect(database.select(
        "SELECT id FROM memory_agent_maintenance_claims WHERE local_day=? AND state!='not_sent'", [daily['local_day']],
      ), hasLength(1));
    } finally {
      peer.close();
    }
  });

  test('an uncertain organization receipt observes the corrected clock across reopen', () {
    const day = Duration.millisecondsPerDay;
    String? reserve() => store.reserveRequest(
      category: 'organize', provider: 'deepseek', model: 'deepseek-flash', inputTokens: 100, outputTokens: 20,
    );
    now = DateTime.utc(2030, 4, 1, 12).millisecondsSinceEpoch;
    final first = reserve()!;
    store.markRequestUncertain(first);
    final receipt = store.requests().single;
    final corrected = DateTime.utc(2026, 12, 4, 12).millisecondsSinceEpoch;
    now = corrected;
    expect(reserve(), isNull);
    now += day - 1;
    reopen();
    expect(reserve(), isNull);
    now++;
    reopen();
    final later = reserve();
    expect(later, isNotNull, reason: 'the original uncertain charge has served its daily cooldown');
    store.finishRequest(later!, terminal: 'not_sent');

    // Returning to the original clock restores its ordinary rolling window.
    now = DateTime.utc(2030, 4, 1, 12).millisecondsSinceEpoch;
    expect(reserve(), isNull);
    now += day - 1;
    expect(reserve(), isNull);
    now++;
    expect(reserve(), isNotNull);
    expect(store.requests().singleWhere((row) => row['id'] == first), receipt);
  });

  for (final completionHours in [1, 25]) {
    test('a sent organization request observes a rollback before completing after ${completionHours}h', () {
      const hour = Duration.millisecondsPerHour;
      final corrected = DateTime.utc(2026, 12, 1).millisecondsSinceEpoch;
      String? reserve() => store.reserveRequest(
        category: 'organize', provider: 'deepseek', model: 'deepseek-flash', inputTokens: 100, outputTokens: 20,
      );
      now = corrected + 60 * hour;
      final original = reserve()!;
      store.markRequestSent(original);
      now = corrected;
      expect(reserve(), isNull);
      if (completionHours > 24) {
        now = corrected + 24 * hour;
        expect(reserve(), isNull, reason: 'an observed rollback does not release a request still in flight');
      }
      now = corrected + completionHours * hour;
      store.finishRequest(original, terminal: 'complete');
      if (completionHours < 24) {
        expect(reserve(), isNull);
        now = corrected + 24 * hour - 1;
        reopen();
        expect(reserve(), isNull);
        now++;
      }
      reopen();
      expect(reserve(), isNotNull, reason: 'the cooldown started when the dispatched request first saw the rollback');
    });
  }

  test('a genuinely unsent maintenance claim closes without consuming a daily permit or reopening its turn', () {
    now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
    say('unsent-day-source', '今天读完了一章书。');
    now += 86400000;
    expect(
      store.nextAgentMaintenance(
        kind: 'organize',
        offsetMinutes: 0,
        estimateTokens: (text) => text.length,
        estimateContextTokens: (_) => memoryBatchInputTokens + 1,
      ),
      isNull,
    );
    expect(database.select('SELECT * FROM memory_agent_maintenance_claims'), isEmpty);
    final first = store.nextAgentMaintenance(
      kind: 'organize',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
    )!;
    final original = store.beginAgentMaintenance(kind: 'organize', claimId: first['id']! as String);
    store.finishAgentMaintenance(turnId: original['id']! as String, complete: false);
    expect(
      database.select('SELECT state FROM memory_agent_maintenance_claims WHERE id=?', [first['id']]).single['state'],
      'not_sent',
    );
    expect(call(original['id']! as String, 'late', 'remember', {'text': '旧机会不可复活'}).code, 'turn_closed');
    final second = store.nextAgentMaintenance(
      kind: 'organize',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
    )!;
    expect(second['id'], isNot(first['id']));
    final active = store.beginAgentMaintenance(kind: 'organize', claimId: second['id']! as String);
    final request = store.reserveAgentMaintenanceRequest(
      turnId: active['id']! as String,
      provider: 'deepseek',
      model: 'deepseek-flash',
      inputTokens: 100,
      outputTokens: 20,
    )!;
    store.markRequestSent(request);
    expect(
      () => store.finishAgentMaintenance(turnId: active['id']! as String, complete: false),
      throwsA(isA<DshRemoteException>()),
    );
    store.finishRequest(request, terminal: 'error');
    store.finishAgentMaintenance(turnId: active['id']! as String, complete: false);
    expect(
      store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (text) => text.length),
      isNull,
    );
    reopen();
    expect(store.requests().single['id'], request);
    expect(store.requests().single['terminal'], 'error');
    expect(store.requests().single['raw_usage'], isNull);
    expect(store.isAgentTurnCurrent(active['id']! as String), isFalse);
    expect(store.cards(), isEmpty);
  });

  group('full maintenance dispatch receipts', () {
    MemoryRow? next() => store.nextAgentMaintenance(
      kind: 'organize',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
    );

    String reserve(String turnId) => store.reserveAgentMaintenanceRequest(
      turnId: turnId,
      provider: 'deepseek',
      model: 'deepseek-flash',
      inputTokens: 100,
      outputTokens: 10,
    )!;

    void preflight(String requestId) {
      store.markRequestUncertain(requestId);
      store.recordUsage(requestId, {'terminal': 'preflight_error'});
      store.finishRequest(requestId, terminal: 'preflight_error');
      store.finishRequest(requestId, terminal: 'not_sent');
    }

    for (final cold in [false, true]) {
      test('a proven unsent organize can retry the same diary day after cold open=$cold', () {
        now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
        final source = say('diary-source', '今天去公园散步了。');
        final card = seed('喜欢步行。');
        now += 86400000;
        final claim = next()!;
        final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
        grantMaintenance(turn);
        final turnId = turn['id']! as String;
        final requestId = reserve(turnId);
        preflight(requestId);
        if (cold) {
          reopen();
        } else {
          store.finishAgentMaintenance(turnId: turnId, complete: false);
        }
        final receipt = store.requests().single;
        expect(receipt['state'], 'released');
        expect(receipt['terminal'], 'not_sent');
        expect(receipt['sent_at_ms'], isNull);
        expect(receipt['uncertain_at_ms'], isNotNull);
        expect(receipt['raw_usage'], {'terminal': 'preflight_error'});
        final old = database.select('SELECT * FROM memory_agent_maintenance_claims WHERE id=?', [claim['id']]).single;
        expect(old['state'], 'not_sent');
        expect(jsonDecode(old['completed_scopes'] as String), isEmpty);
        expect(actualCard(card['id']! as String)['maintenance_row_rev'], card['maintenance_row_rev']);
        expect(store.isAgentTurnCurrent(turnId), isFalse);
        final retry = next()!;
        expect(retry['id'], isNot(claim['id']));
        expect(retry['local_day'], claim['local_day']);
        final live = store.beginAgentMaintenance(kind: 'organize', claimId: retry['id']! as String);
        expect((live['sources'] as List<MemoryRow>).map((row) => row['id']), [source['id']]);
        final second = reserve(live['id']! as String);
        observed(second);
        final diary = call(live['id']! as String, 'write-diary', 'diary', {'text': source['text'], 'source': source['id']});
        expect(diary.applied, isTrue, reason: diary.code);
        store.finishAgentMaintenance(turnId: live['id']! as String, complete: true);
        expect(actualCard(diary.targetId!)['local_day'], '2026-10-01');
        expect(store.requests().map((row) => row['id']), unorderedEquals([requestId, second]));
        expect(next(), isNull);
      });
    }

    for (final outcome in ['closed', 'legacy retry', 'legacy full repair', 'clock moved back', 'owner stopped', 'retry not sent', 'role source', 'source deleted', 'opted out']) {
      test('a captured diary waits for the previous day to finish ($outcome)', () {
        const day = Duration.millisecondsPerDay;
        now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
        void show(String id, String words, {String? role}) => store.submitMessage(
          id: id, sessionId: 'light:agent', role: 'assistant', characterId: role, text: words, saidAtUtc: now, offsetMinutes: 0,
        );
        MemoryRow begin(MemoryRow claim) => store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
        const first = 'screen::blue-tower', second = 'screen::canoe';
        show(first, '蓝塔亮了。');
        now += day;
        final firstTurn = begin(next()!)['id']! as String;
        if (outcome == 'legacy full repair') {
          observed(reserve(firstTurn));
          withFullCardWrite('INSERT', () => call(firstTurn, 'full-diary', 'diary', {'source': first, 'text': '蓝塔亮了。'}));
        } else {
          final refused = reserve(firstTurn);
          store.markRequestSent(refused);
          store.recordUsage(refused, {'terminal': 'http_error', 'http_status': 429});
          store.finishRequest(refused, terminal: 'http_error');
        }
        store.finishAgentMaintenance(turnId: firstTurn, complete: false);
        now++;
        final role = outcome == 'role source' ? character('local:canoe-viewer') : null;
        show(second, '又看见了独木舟。', role: role);

        now += day;
        reopen();
        final retry = begin(next()!);
        expect(retry['local_day'], '2026-10-01');
        final retryId = retry['id']! as String;
        if (outcome == 'clock moved back') now += 2 * Duration.millisecondsPerMinute;
        observed(reserve(retryId));
        expect(call(retryId, 'first-diary', 'diary', {'source': first, 'text': '蓝塔亮了。'}).applied, isTrue);
        store.finishAgentMaintenance(turnId: retryId, complete: true);
        if (outcome == 'legacy retry' || outcome == 'legacy full repair') {
          // The previous v24 writer had neither table when it finished this diary.
          database.execute('DROP TABLE memory_organize_resumed_claims');
          database.execute('DROP TABLE memory_organize_quota_wait');
          reopen();
        }
        if (outcome == 'clock moved back') now -= Duration.millisecondsPerMinute;
        final waiting = begin(next()!);
        expect(waiting['local_day'], '2026-10-02');
        expect((waiting['sources'] as List<MemoryRow>).map((row) => row['id']), [second]);
        final waitingId = waiting['id']! as String;
        expect(store.reserveAgentMaintenanceRequest(turnId: waitingId,
            provider: 'deepseek', model: 'deepseek-flash', inputTokens: 100, outputTokens: 10), isNull);
        if (outcome != 'owner stopped') {
          store.finishAgentMaintenance(turnId: waitingId, complete: false);
        }
        reopen();
        if (outcome == 'source deleted') {
          store.deleteMessage(id: second, expectedSourceRev: 1);
        } else if (outcome == 'opted out') {
          store.setScreenMemoryEnabled(false);
          store.setScreenMemoryEnabled(true);
        }
        expect(store.requests(), hasLength(2));

        now += day;
        reopen();
        if (outcome == 'clock moved back') now += Duration.millisecondsPerMinute + 1;
        final offered = next();
        if (outcome == 'source deleted' || outcome == 'opted out') {
          expect(offered, isNull);
          return;
        }
        expect(offered, isNotNull, reason: 'the captured second day never had a physical model request');
        final resumed = begin(offered!);
        expect(resumed['local_day'], '2026-10-02');
        expect((resumed['sources'] as List<MemoryRow>).map((row) => row['id']), [second]);
        var id = resumed['id']! as String;
        if (outcome == 'retry not sent') {
          preflight(reserve(id));
          store.finishAgentMaintenance(turnId: id, complete: false);
          reopen();
          final offeredAgain = next();
          expect(offeredAgain, isNotNull, reason: 'a released request did not spend the deferred diary opportunity');
          final retry = begin(offeredAgain!);
          expect(retry['local_day'], '2026-10-02');
          expect((retry['sources'] as List<MemoryRow>).map((row) => row['id']), [second]);
          id = retry['id']! as String;
        }
        observed(reserve(id));
        if (role != null) {
          store.finishAgentMaintenance(turnId: id, complete: true);
          final child = store.beginAgentMaintenance(kind: 'organize', claimId: next()!['id']! as String, characterId: role);
          expect(child['local_day'], '2026-10-02');
          expect((child['sources'] as List<MemoryRow>).map((row) => row['id']), [second]);
          observed(reserve(child['id']! as String));
          store.finishAgentMaintenance(turnId: child['id']! as String, complete: true);
          expect(store.requests(), hasLength(4));
          return;
        }
        expect(call(id, 'second-diary', 'diary', {'source': second, 'text': '又看见了独木舟。'}).applied, isTrue);
        store.finishAgentMaintenance(turnId: id, complete: true);
        expect(store.cards().map((row) => row['local_day']), unorderedEquals(['2026-10-01', '2026-10-02']));
        now += day;
        reopen();
        expect(next(), isNull);
        expect(store.requests(), hasLength(outcome == 'retry not sent' ? 4 : 3));
      });
    }

    for (final receipt in ['immediate', 'deferred', 'source deleted']) {
      test('a rejected ordinary shared diary retries its captured day ($receipt)', () {
        const day = Duration.millisecondsPerDay;
        now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
        final source = say('shared-garden', '今天一起给窗台的花浇了水。');
        now += day;
        final claimId = next()!['id']! as String;
        final turnId = store.beginAgentMaintenance(kind: 'organize', claimId: claimId)['id']! as String;
        final request = reserve(turnId);
        const usage = {'terminal': 'http_error', 'http_status': 429, 'complete': false};
        store.markRequestSent(request);
        if (receipt == 'deferred') {
          store.deferAgentMaintenanceUsage(archiveId: store.archiveId, turnId: turnId, requestId: request,
              provider: 'deepseek', model: 'deepseek-flash', usage: usage);
        } else {
          store.recordUsage(request, usage);
          store.finishRequest(request, terminal: 'http_error');
          store.finishAgentMaintenance(turnId: turnId, complete: false);
        }
        reopen();
        expect(next(), isNull, reason: 'the rejected dispatch still counts for the day');
        if (receipt == 'source deleted') {
          store.deleteMessage(id: 'shared-garden', expectedSourceRev: 1);
        }
        now += day;
        final resumed = next();
        if (receipt == 'source deleted') {
          expect(resumed, isNull);
          return;
        }
        expect(resumed?['id'], claimId);
        final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claimId);
        expect(turn['local_day'], '2026-10-01');
        expect((turn['sources'] as List<MemoryRow>).map((row) => row['id']), [source['id']]);
        observed(reserve(turn['id']! as String));
        store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
        now += day;
        expect(next(), isNull);
      });
    }

    for (final reserveThenRelease in [true, false]) {
      test('a later request for an older diary cannot have blocked an earlier capture (reserved: $reserveThenRelease)', () {
        const day = Duration.millisecondsPerDay, minute = Duration.millisecondsPerMinute;
        now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
        void show(String id) => store.submitMessage(id: id, sessionId: 'light:screen', role: 'assistant',
            text: '看到了。', saidAtUtc: now, offsetMinutes: 0);
        MemoryRow begin(MemoryRow claim) => store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
        show('screen::first');
        now += day;
        final first = begin(next()!)['id']! as String;
        final refused = reserve(first);
        store.markRequestSent(refused);
        store.recordUsage(refused, {'terminal': 'http_error', 'http_status': 429});
        store.finishRequest(refused, terminal: 'http_error');
        store.finishAgentMaintenance(turnId: first, complete: false);
        now++;
        show('screen::second');
        now += day + 2 * minute;
        final waiting = begin(store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0,
            estimateTokens: (text) => text.length,
            estimateContextTokens: (c) => c['local_day'] == '2026-10-01' ? memoryBatchInputTokens + 1 : 100)!);
        expect(waiting['local_day'], '2026-10-02');
        final turnId = waiting['id']! as String;
        if (reserveThenRelease) preflight(reserve(turnId));
        store.finishAgentMaintenance(turnId: turnId, complete: false);
        now -= minute;
        final older = begin(next()!);
        expect(older['local_day'], '2026-10-01');
        final olderId = older['id']! as String;
        observed(reserve(olderId));
        store.finishAgentMaintenance(turnId: olderId, complete: true);
        now += day + 2 * minute;
        reopen();
        expect(next(), isNull, reason: 'the older day had not used the allowance when the second day was captured');
      });
    }

    for (final prior in ['sent', 'unknown', 'write']) {
      test('a released receipt does not erase a prior $prior in its scope', () {
        now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
        final source = say('source', '今天去看了画展。');
        now += 86400000;
        final claim = next()!;
        final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
        final turnId = turn['id']! as String;
        if (prior == 'write') {
          final diary = call(turnId, 'diary', 'diary', {'text': source['text'], 'source': source['id']});
          expect(diary.applied, isTrue, reason: diary.code);
        } else {
          final first = reserve(turnId);
          if (prior == 'sent') {
            observed(first);
          } else {
            store.markRequestUncertain(first);
          }
        }
        preflight(reserve(turnId));
        reopen();
        final old = database.select('SELECT * FROM memory_agent_maintenance_claims WHERE id=?', [claim['id']]).single;
        expect(old['state'], 'interrupted');
        expect(jsonDecode(old['completed_scopes'] as String), ['']);
        expect(next(), isNull);
        if (prior == 'write') expect(store.cards().single['local_day'], '2026-10-01');
      });
    }

    for (final delivery in ['429', 'overload', 'late 429', 'disabled before late 429',
      'older writer late 429', 'disabled older writer late 429']) {
      test('the shared diary retries a spoken screen line on its own day ($delivery)', () {
        const day = Duration.millisecondsPerDay;
        now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
        final speaker = character('local:harbor');
        store.setScreenMemoryEnabled(true);
        const source = 'screen:host:harbor';
        sayAs(source, '海边的灯塔亮了。', speaker, role: 'assistant');
        final disabled = delivery.startsWith('disabled');
        if (disabled) {
          final extract = store.nextAgentMaintenance(kind: 'extract', forceTail: true, offsetMinutes: 0,
              estimateTokens: (text) => text.length)!;
          final turn = store.beginAgentMaintenance(kind: 'extract', claimId: extract['id']! as String,
              characterId: speaker)['id']! as String;
          observed(reserve(turn));
          store.finishAgentMaintenance(turnId: turn, complete: true);
          expect(store.messages().single['extraction_state'], 'done');
        } else {
          sayAs('private-reply', '这是私下的普通回复。', speaker, role: 'assistant');
        }
        now += day;
        final claimId = next()!['id']! as String;
        MemoryRow shared() => store.beginAgentMaintenance(kind: 'organize', claimId: claimId);
        void expectShared(MemoryRow turn) {
          expect(turn['character_id'], isNull);
          expect(turn['local_day'], '2026-10-01');
          expect((turn['sources'] as List<MemoryRow>).map((s) => (s['id'], s['character_id'])), [(source, speaker)]);
        }

        final first = shared();
        expectShared(first);
        final turnId = first['id']! as String;
        final request = reserve(turnId);
        store.markRequestSent(request);
        final usage = delivery == 'overload'
            ? {'terminal': 'provider_error', 'http_status': 200, 'initial_provider_rejection': 'overloaded_error'}
            : {'terminal': 'http_error', 'http_status': 429};
        if (delivery.contains('late')) {
          store.deferAgentMaintenanceUsage(archiveId: store.archiveId, turnId: turnId, requestId: request,
              provider: 'deepseek', model: 'deepseek-flash', usage: usage);
          final journal = sqlite3.open('${directory.path}/memory.sqlite.screen-usage.sqlite')..execute('BEGIN EXCLUSIVE');
          try {
            reopen();
            if (delivery.contains('older writer') && database.select(
                "SELECT 1 FROM sqlite_master WHERE name='memory_agent_pending_screen_scopes'").isNotEmpty) {
              // Older readers closed a shared turn with named speakers without writing this marker.
              database.execute('DELETE FROM memory_agent_pending_screen_scopes WHERE turn_id=?', [turnId]);
            }
            if (disabled) {
              store.setScreenMemoryEnabled(false);
              store.setScreenMemoryEnabled(true);
            }
          } finally {
            journal.close();
          }
        } else {
          store.recordUsage(request, usage);
          store.finishRequest(request, terminal: usage['terminal']! as String);
          store.finishAgentMaintenance(turnId: turnId, complete: false);
        }
        reopen();
        now += day - 1;
        expect(next(), isNull, reason: 'the sent request still owns its cooldown');
        now++;
        final retry = next();
        if (disabled) {
          expect(retry, isNull);
          return;
        }
        expect(retry?['id'], claimId, reason: 'a new private opportunity does not finish the original shared diary');
        final resumed = shared();
        expect(resumed['id'], turnId);
        expectShared(resumed);
        observed(reserve(turnId));
        expect(store.finishAgentMaintenance(turnId: turnId, complete: true), isTrue);
      });
    }

    for (final delivery in ['immediate', 'late', 'disabled before replay']) {
      test('a rejected shared screen diary can retry its own day ($delivery)', () {
        now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
        const source = 'screen::shared-tower';
        store.submitMessage(id: source, sessionId: 'light:agent', role: 'assistant',
            text: '港口的白塔亮了。', saidAtUtc: now, offsetMinutes: 0);
        now += Duration.millisecondsPerDay;
        final first = next()!;
        final turnId = store.beginAgentMaintenance(kind: 'organize', claimId: first['id']! as String)['id']! as String;
        final request = reserve(turnId);
        const usage = {'terminal': 'http_error', 'http_status': 429, 'complete': false};
        store.markRequestSent(request);
        if (delivery == 'immediate') {
          store.recordUsage(request, usage);
          store.finishRequest(request, terminal: 'http_error');
          store.finishAgentMaintenance(turnId: turnId, complete: false);
        } else {
          store.deferAgentMaintenanceUsage(archiveId: store.archiveId, turnId: turnId, requestId: request,
              provider: 'deepseek', model: 'deepseek-flash', usage: usage);
          final side = sqlite3.open('${directory.path}/memory.sqlite.screen-usage.sqlite')..execute('BEGIN EXCLUSIVE');
          try {
            reopen();
            if (delivery == 'disabled before replay') {
              store.setScreenMemoryEnabled(false);
              store.setScreenMemoryEnabled(true);
            }
          } finally {
            side.close();
          }
          reopen();
        }
        expect(next(), isNull, reason: 'the original dispatch still counts today');
        now += Duration.millisecondsPerDay;
        final renewed = next();
        expect(store.requests().single['raw_usage'], usage);
        if (delivery == 'disabled before replay') {
          expect(renewed, isNull);
          return;
        }
        expect(renewed, isNotNull);
        final turn = store.beginAgentMaintenance(kind: 'organize', claimId: renewed!['id']! as String);
        expect(turn['local_day'], '2026-10-01');
        expect((turn['sources'] as List<MemoryRow>).map((row) => row['id']), [source]);
        grantMaintenance(turn);
        final retryId = turn['id']! as String;
        observed(reserve(retryId));
        expect(call(retryId, 'write-diary', 'diary', {
          'source': source, 'kind': 'episode', 'text': '今天一起看到了港口的白塔。',
        }).applied, isTrue);
        store.finishAgentMaintenance(turnId: retryId, complete: true);
        expect(store.cards().single['local_day'], '2026-10-01');
        now += Duration.millisecondsPerDay;
        expect(next(), isNull, reason: 'a successful retry consumes this source');
      });
    }

    for (final preflight in [false, true]) {
      test('an open archive retries a blocked maintenance receipt on the next opportunity (preflight: $preflight)', () {
        now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
        final role = character('local:open-archive');
        store.setScreenMemoryEnabled(true);
        final source = sayAs('screen:host:open', '画面中有座灯塔。', role, role: 'assistant');
        now += Duration.millisecondsPerDay;
        final diary = next()!['id']! as String;
        final shared = store.beginAgentMaintenance(kind: 'organize', claimId: diary)['id']! as String;
        observed(reserve(shared));
        store.finishAgentMaintenance(turnId: shared, complete: true);
        final personal = store.beginAgentMaintenance(kind: 'organize', claimId: diary, characterId: role)['id']! as String;
        final request = reserve(personal);
        if (preflight) {
          store.markRequestUncertain(request);
        } else {
          store.markRequestSent(request);
        }
        final usage = {
          'provider': 'deepseek', 'model': 'deepseek-flash', if (!preflight) 'http_status': 429,
          'terminal': preflight ? 'preflight_error' : 'http_error', 'complete': false,
        };
        store.deferAgentMaintenanceUsage(archiveId: store.archive['id']! as String, turnId: personal,
            requestId: request, provider: 'deepseek', model: 'deepseek-flash', usage: usage, notSent: preflight);
        final journal = sqlite3.open('${directory.path}/memory.sqlite.screen-usage.sqlite');
        journal.execute('BEGIN EXCLUSIVE');
        try {
          reopen();
          expect(next(), isNull, reason: 'a repeated attempt while still locked keeps the original claim and receipt');
          expect(store.requests().singleWhere((row) => row['id'] == request)['raw_usage'], isNull);
        } finally {
          journal.close();
        }
        now += Duration.millisecondsPerDay;
        final renewed = next();
        expect(renewed, isNotNull, reason: 'the same open room can organize after the receipt journal unlocks');
        final turn = store.beginAgentMaintenance(kind: 'organize', claimId: renewed!['id']! as String, characterId: role);
        expect((turn['sources'] as List<MemoryRow>).map((row) => row['id']), [source['id']]);
        final receipt = store.requests().singleWhere((row) => row['id'] == request);
        expect(receipt['raw_usage'], usage);
        expect(receipt['state'], preflight ? 'released' : 'finished');
        expect(receipt['terminal'], preflight ? 'not_sent' : 'http_error');
      });
    }

    for (final deferred in [false, true]) {
      for (final (evidence, status, kind, retry) in [
        ('initial refusal', 200, 'rate_limit_error', true),
        ('generic error', 200, null, false),
        ('other status', 201, 'overloaded_error', false),
      ]) {
        test('a shared organize scope with uncertain dispatch respects $evidence (deferred: $deferred)', () {
          now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
          store.setScreenMemoryEnabled(true);
          const source = 'screen::shared';
          store.submitMessage(id: source, sessionId: 'room', role: 'assistant', text: '书页中央有一幅地图。',
              saidAtUtc: now, offsetMinutes: 0);
          now += Duration.millisecondsPerDay;
          final claim = next()!['id']! as String;
          final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim)['id']! as String;
          final request = reserve(turn);
          final usage = <String, Object?>{
            'provider': 'deepseek', 'model': 'deepseek-flash', 'terminal': 'provider_error', 'complete': false,
            'http_status': status, 'usage_semantics': 'unknown', 'initial_provider_rejection': ?kind,
          };
          store.markRequestUncertain(request);
          if (deferred) {
            store.deferAgentMaintenanceUsage(archiveId: store.archiveId, turnId: turn, requestId: request,
                provider: 'deepseek', model: 'deepseek-flash', usage: usage);
          } else {
            store.recordUsage(request, usage);
            store.finishRequest(request, terminal: 'provider_error');
            store.finishAgentMaintenance(turnId: turn, complete: false);
          }
          reopen();
          expect(next(), isNull);
          final saved = store.requests().single;
          expect(saved['raw_usage'], usage);
          expect(saved['terminal'], 'dispatch_unknown');
          expect(saved['sent_at_ms'], isNull);
          expect(saved['uncertain_at_ms'], isNotNull);
          now += Duration.millisecondsPerDay;
          final later = next();
          if (retry) {
            expect(later, isNotNull, reason: 'The confirmed initial refusal preserves the original shared scope.');
            final resumed = store.beginAgentMaintenance(kind: 'organize', claimId: later!['id']! as String);
            expect(resumed['local_day'], '2026-10-01');
            expect((resumed['sources'] as List<MemoryRow>).map((row) => row['id']), [source]);
          } else {
            expect(later, isNull);
          }
        });
      }
    }

    for (final recovery in ['finish', 'reopen', 'queued receipt', 'busy journal on first open', 'disabled while queued', 'preflight disabled while queued',
      'preflight old reader retired', 'preflight old reader disabled', 'early busy journal on first open',
      'early disabled while queued', 'early old reader retired', 'early old reader disabled']) {
      final earlyRejection = recovery.startsWith('early');
      final legacy = recovery.contains('old reader');
      final disabled = recovery.endsWith('disabled while queued') || legacy;
      final preflight = recovery.startsWith('preflight');
      final terminal = preflight ? 'preflight_error' : earlyRejection ? 'provider_error' : 'http_error';
      test('a rejected private screen scope remains available on a later day ($recovery)', () {
        now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
        final role = character('local:limited');
        store.setScreenMemoryEnabled(true);
        final source = sayAs('screen:host:limited', '阅读页上有一本纸质书。', role, role: 'assistant');
        if (disabled) {
          final extract = store.nextAgentMaintenance(kind: 'extract', forceTail: true, offsetMinutes: 0,
              estimateTokens: (text) => text.length)!;
          final id = store.beginAgentMaintenance(kind: 'extract', claimId: extract['id']! as String, characterId: role)['id']! as String;
          observed(reserve(id));
          store.finishAgentMaintenance(turnId: id, complete: true);
          expect(store.messages().single['extraction_state'], 'done');
        }
        now += Duration.millisecondsPerDay;
        final claimId = next()!['id']! as String;
        final sharedId = store.beginAgentMaintenance(kind: 'organize', claimId: claimId)['id']! as String;
        observed(reserve(sharedId));
        store.finishAgentMaintenance(turnId: sharedId, complete: true);
        final turnId = store.beginAgentMaintenance(kind: 'organize', claimId: claimId, characterId: role)['id']! as String;
        final request = reserve(turnId);
        final usage = {
          'provider': 'deepseek', 'model': 'deepseek-flash', if (!preflight) 'http_status': earlyRejection ? 200 : 429,
          'terminal': terminal, 'complete': false, 'usage_semantics': 'unknown',
          if (earlyRejection) 'initial_provider_rejection': 'rate_limit_error',
        };
        if (preflight) {
          store.markRequestUncertain(request);
          store.recordUsage(request, usage);
        } else {
          store.markRequestSent(request);
        }
        if (recovery != 'finish' && recovery != 'reopen') {
          final writer = sqlite3.open('${directory.path}/memory.sqlite');
          database.execute('PRAGMA busy_timeout=0');
          writer.execute('BEGIN IMMEDIATE');
          try {
            expect(() => store.recordUsage(request, usage),
                throwsA(isA<SqliteException>().having((e) => e.resultCode, 'code', SqlError.SQLITE_BUSY)));
            store.deferAgentMaintenanceUsage(archiveId: store.archive['id']! as String, turnId: turnId,
                requestId: request, provider: 'deepseek', model: 'deepseek-flash', usage: usage, notSent: preflight);
          } finally {
            writer.close();
          }
        } else {
          store.recordUsage(request, usage);
          store.finishRequest(request, terminal: terminal);
        }
        if (recovery == 'finish') {
          store.finishAgentMaintenance(turnId: turnId, complete: false);
        } else {
          if (recovery.endsWith('busy journal on first open') || disabled) {
            final journal = sqlite3.open('${directory.path}/memory.sqlite.screen-usage.sqlite');
            journal.execute('BEGIN EXCLUSIVE');
            try {
              if (recovery.endsWith('old reader retired')) {
                // An existing v24 file may have retired the role without any
                // evidence that a later reader may reopen its screen capture.
                database.execute('UPDATE memory_agent_maintenance_claims SET completed_scopes=?,state=? WHERE id=?',
                    [jsonEncode(['', role]), 'interrupted', claimId]);
                database.execute('UPDATE memory_agent_turns SET closed=1 WHERE id=?', [turnId]);
              }
              reopen();
              expect(store.requests().singleWhere((row) => row['id'] == request)['raw_usage'], preflight ? usage : isNull);
              if (legacy) {
                // v24's opt-out rewrites both captured columns, even when its
                // completed role leaves their final JSON bytes unchanged.
                database.execute('UPDATE memory_agent_maintenance_claims SET source_revisions=source_revisions,'
                    'event_sequences=event_sequences WHERE id=?', [claimId]);
              } else if (disabled) {
                store.setScreenMemoryEnabled(false);
                store.setScreenMemoryEnabled(true);
              }
            } finally {
              journal.close();
            }
          }
          reopen();
        }
        final receipt = store.requests().singleWhere((row) => row['id'] == request);
        expect(receipt['raw_usage'], usage);
        expect(receipt['terminal'], preflight ? 'not_sent' : terminal);
        expect(next(), isNull, reason: 'the earlier shared request still consumes its daily opportunity');
        now += Duration.millisecondsPerDay;
        reopen();
        expect(store.requests().singleWhere((row) => row['id'] == request), receipt);
        final resumed = next();
        if (disabled) {
          expect(resumed, isNull, reason: 'a late accounting receipt must respect an intervening opt-out');
          return;
        }
        expect(resumed, isNotNull, reason: 'the provider rejected this role before examining its screen line');
        expect(resumed!['scope_characters'], [role]);
        final fresh = store.beginAgentMaintenance(kind: 'organize', claimId: resumed['id']! as String, characterId: role);
        expect((fresh['sources'] as List<MemoryRow>).map((row) => row['id']), [source['id']]);
      });
    }

    for (final (laterReview, verdict) in [
      (false, '429'), (true, '429'), (false, 'confirmed preflight rejection'), (true, 'confirmed preflight rejection'),
      (false, 'initial busy frame'), (true, 'initial busy frame'),
    ]) {
      final preflight = verdict == 'confirmed preflight rejection';
      final earlyRejection = verdict == 'initial busy frame';
      test('a late $verdict returns only the card revision the interrupted scope checked (later review: $laterReview)', () {
        now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
        final role = character('local:card-review');
        final source = sayAs('user:host:older', '我们一起去了海洋馆。', role);
        final result = call(begin(source), 'own', 'remember', {
          'collection': 'our_story', 'text': '我们一起去了海洋馆。', 'source': source['id'],
        });
        expect(result.applied, isTrue, reason: result.code);
        final card = result.targetId!;
        final saved = actualCard(card);
        expect(saved['maintenance_row_rev'], isNot(saved['row_rev']));
        now += 2 * Duration.millisecondsPerDay;
        store.setScreenMemoryEnabled(true);
        final screen = sayAs('screen:host:limited', '阅读页上有一本纸质书。', role, role: 'assistant');
        now += Duration.millisecondsPerDay;
        final claim = next()!['id']! as String;
        final shared = store.beginAgentMaintenance(kind: 'organize', claimId: claim)['id']! as String;
        observed(reserve(shared));
        store.finishAgentMaintenance(turnId: shared, complete: true);
        final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim, characterId: role);
        expect((turn['cards'] as List<MemoryRow>).map((row) => row['id']), contains(card));
        grantMaintenance(turn);
        final turnId = turn['id']! as String;
        final request = reserve(turnId);
        final usage = <String, Object?>{
          'provider': 'deepseek', 'model': 'deepseek-flash',
          if (!preflight) 'http_status': earlyRejection ? 200 : 429,
          'terminal': preflight ? 'preflight_error' : earlyRejection ? 'provider_error' : 'http_error',
          if (earlyRejection) 'initial_provider_rejection': 'overloaded_error',
        };
        if (preflight) {
          store.markRequestUncertain(request);
          store.recordUsage(request, usage);
        } else {
          store.markRequestSent(request);
        }
        final writer = sqlite3.open('${directory.path}/memory.sqlite');
        writer.execute('BEGIN IMMEDIATE');
        database.execute('PRAGMA busy_timeout=0');
        try {
          expect(() => store.recordUsage(request, usage),
              throwsA(isA<SqliteException>().having((error) => error.resultCode, 'code', SqlError.SQLITE_BUSY)));
          store.deferAgentMaintenanceUsage(archiveId: store.archive['id']! as String, turnId: turnId,
              requestId: request, provider: 'deepseek', model: 'deepseek-flash', usage: usage, notSent: preflight);
        } finally {
          writer.close();
        }
        final journal = sqlite3.open('${directory.path}/memory.sqlite.screen-usage.sqlite');
        journal.execute('BEGIN EXCLUSIVE');
        try {
          reopen();
          expect(store.requests().singleWhere((row) => row['id'] == request)['raw_usage'], preflight ? usage : isNull);
          expect(actualCard(card)['maintenance_row_rev'], saved['row_rev'],
              reason: 'an unconfirmed sent request still counts under the existing daily policy');
          if (laterReview) {
            // This is the existing v24 reader's actual confirmation statement.
            final other = sqlite3.open('${directory.path}/memory.sqlite');
            try {
              other.execute('UPDATE memory_cards SET maintenance_row_rev=row_rev WHERE id=? AND row_rev=?',
                  [card, saved['row_rev']]);
            } finally {
              other.close();
            }
          }
        } finally {
          journal.close();
        }
        reopen();
        expect(store.requests().singleWhere((row) => row['id'] == request)['terminal'], preflight ? 'not_sent' : usage['terminal']);
        store.deleteMessage(id: screen['id']! as String, expectedSourceRev: 1);
        now += Duration.millisecondsPerDay;
        final fresh = next();
        if (laterReview) {
          expect(fresh, isNull, reason: 'the independent review of exactly this revision must remain effective');
        } else {
          expect(fresh, isNotNull, reason: 'the private card has independent surviving evidence and was never reviewed');
          final resumed = store.beginAgentMaintenance(kind: 'organize', claimId: fresh!['id']! as String, characterId: role);
          expect(resumed['sources'], isEmpty);
          expect((resumed['cards'] as List<MemoryRow>).map((row) => row['id']), [card]);
        }
        expect(actualCard(card)['row_rev'], saved['row_rev']);
        expect(actualCard(card)['text'], saved['text']);
      });
    }

    test('a released role receipt keeps only the served shared scope examined', () {
      now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
      final role = character('local:screen-organize');
      store.setScreenMemoryEnabled(true);
      final source = sayAs('screen:host:book', '阅读页上有一本纸质书。', role, role: 'assistant');
      now += 86400000;
      final claim = next()!;
      final claimId = claim['id']! as String;
      final shared = store.beginAgentMaintenance(kind: 'organize', claimId: claimId);
      observed(reserve(shared['id']! as String));
      store.finishAgentMaintenance(turnId: shared['id']! as String, complete: true);
      final child = store.beginAgentMaintenance(kind: 'organize', claimId: claimId, characterId: role);
      preflight(reserve(child['id']! as String));
      store.finishAgentMaintenance(turnId: child['id']! as String, complete: false);
      final old = database.select('SELECT * FROM memory_agent_maintenance_claims WHERE id=?', [claimId]).single;
      expect(old['state'], 'interrupted');
      expect(jsonDecode(old['completed_scopes'] as String), ['']);
      expect(next(), isNull);
      now += 86400000;
      reopen();
      final retry = next()!;
      expect(retry['scope_characters'], [role]);
      final live = store.beginAgentMaintenance(kind: 'organize', claimId: retry['id']! as String, characterId: role);
      expect((live['sources'] as List<MemoryRow>).map((row) => row['id']), [source['id']]);
    });
  });

  test('local exact consolidation reads evidence once and only for potentially equal cards', () {
    for (final (i, text) in ['绿茶。', '红茶。', '绿茶。', '乌龙。'].indexed) {
      final turn = begin(say('tea-$i', text));
      expect(call(turn, 'remember-$i', 'remember', {'text': text}).applied, isTrue);
      store.closeAgentTurn(turn);
    }
    var reads = 0, evidenceRows = 0;
    int? statement;
    database.trace = SqliteTraceCallback((event) {
      if (event is SqliteTraceStatement && (event.sql?.contains('SELECT s.*, m.role, m.scope, m.first_seq') ?? false)) {
        reads++;
        statement = event.statementAddress;
      } else if (event is SqliteTraceRow && event.statementAddress == statement) {
        evidenceRows++;
      } else if (event is SqliteTraceProfile && event.statementAddress == statement) {
        statement = null;
      }
      return 0;
    });
    expect(store.mergeAgentExactDuplicates(), 0);
    database.trace = null;
    expect((reads, evidenceRows), (1, 2));
  });

  test('local exact consolidation preserves shared proof alternatives and merges only one same-collection pair', () {
    final one = say('exact-one', '我住在杭州。');
    final firstTurn = begin(one);
    final target = call(firstTurn, 'first', 'remember', {
      'text': '用户住在杭州。',
      'keywords': ['住处'],
    }).targetId!;
    store.closeAgentTurn(firstTurn);
    now++;
    final two = say('exact-two', '我的住处还是杭州。');
    final secondTurn = begin(two);
    final alternate = call(secondTurn, 'alternate', 'remember', {'text': '用户住在杭州。'}).targetId!;
    store.closeAgentTurn(secondTurn);
    final mergeTurn = begin(say('confirm-same', '这两条说的是同一个住处。'), [actualCard(target), actualCard(alternate)]);
    expect(
      call(mergeTurn, 'explicit-merge', 'merge', {
        'card': target,
        'from': [alternate],
      }).applied,
      isTrue,
    );
    store.closeAgentTurn(mergeTurn);
    final claim = store.nextAgentMaintenance(
      kind: 'extract',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
      forceTail: true,
    )!;
    final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String);
    for (var index = 0; index < 2; index++) {
      expect(
        call(turn['id']! as String, 'duplicate-$index', 'remember', {
          'text': '用户住在杭州。',
          'source': one['id'],
          'keywords': ['杭州'],
        }).applied,
        isTrue,
      );
    }
    final person = call(turn['id']! as String, 'different-collection', 'person', {
      'text': '用户住在杭州。',
      'aliases': ['用户'],
      'source': one['id'],
    }).targetId!;
    final personBefore = actualCard(person);
    expect(store.mergeAgentExactDuplicates(), 0, reason: 'the live captured parent gets to finish first');
    expect(store.cards(), hasLength(4));
    store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
    expect(store.mergeAgentExactDuplicates(), 1);
    expect(store.cards(), hasLength(3), reason: 'one invocation changes only the one local pair');
    expect(actualCard(person), personBefore, reason: 'equal wording does not cross collection');
    final withAlternatives = store.cards().singleWhere(
      (row) => (row['evidence'] as List).any((proof) => (proof as MemoryRow)['message_id'] == two['id']),
    );
    final groups = <String, Set<Object?>>{};
    for (final proof in (withAlternatives['evidence'] as List).cast<MemoryRow>()) {
      (groups[proof['support_group']! as String] ??= {}).add(proof['message_id']);
    }
    expect(
      groups.values,
      unorderedEquals([
        {one['id']},
        {two['id']},
      ]),
    );
    expect(withAlternatives['keywords'], containsAll(['住处', '杭州']));
    expect(store.requests(), isEmpty);
    expect(database.select('SELECT * FROM memory_agent_maintenance_claims'), hasLength(1));
  });

  for (final day in [
    (
      name: 'spring',
      today: DateTime.utc(2026, 3, 9, 12),
      localDay: '2026-03-08',
      oldOffset: -300,
      currentOffset: -240,
      before: DateTime.utc(2026, 3, 8, 4, 30),
      early: DateTime.utc(2026, 3, 8, 5, 30),
      late: DateTime.utc(2026, 3, 9, 3, 30),
      after: DateTime.utc(2026, 3, 9, 4, 30),
    ),
    (
      name: 'autumn',
      today: DateTime.utc(2026, 11, 2, 12),
      localDay: '2026-11-01',
      oldOffset: -240,
      currentOffset: -300,
      before: DateTime.utc(2026, 11, 1, 3, 30),
      early: DateTime.utc(2026, 11, 1, 4, 30),
      late: DateTime.utc(2026, 11, 2, 4, 30),
      after: DateTime.utc(2026, 11, 2, 5, 30),
    ),
  ]) {
    test('ADD49 ${day.name} diary selects and validates the original source offset', () {
      now = day.today.millisecondsSinceEpoch;
      MemoryRow put(String messageId, String text, DateTime at, int offset) => store.submitMessage(
        id: messageId,
        sessionId: 'light:agent',
        text: text,
        saidAtUtc: at.millisecondsSinceEpoch,
        offsetMinutes: offset,
      );
      put('outside-before', '前一天的话。', day.before, day.oldOffset);
      final early = put('day-early', '当天一早的话。', day.early, day.oldOffset);
      final late = put('day-late', '当天晚间的话。', day.late, day.currentOffset);
      put('outside-after', '第二天的话。', day.after, day.currentOffset);
      final claim = store.nextAgentMaintenance(
        kind: 'organize',
        offsetMinutes: day.currentOffset,
        estimateTokens: (text) => text.length,
      )!;
      final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
      expect(turn['local_day'], day.localDay);
      final sources = (turn['sources'] as List).cast<MemoryRow>();
      expect(sources.map((source) => source['id']), [early['id'], late['id']]);
      for (final original in [early, late]) {
        final captured = sources.singleWhere((source) => source['id'] == original['id']);
        expect(captured['said_at_utc'], original['said_at_utc']);
        expect(captured['offset_minutes'], original['offset_minutes']);
      }
      // Use the early source alone: autumn's 00:30 would be rejected as the
      // previous day if the diary validator still used today's new offset.
      final written = call(turn['id']! as String, 'write-local-day', 'diary', {
        'text': '当天一早的记录。',
        'source': early['id'],
      });
      expect(written.applied, isTrue);
      store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
      reopen();
      final diary = actualCard(written.targetId!);
      expect(diary['local_day'], day.localDay);
      expect(diary['day_zone_id'], 'offset:${day.currentOffset}');
      final proof = (diary['evidence'] as List).single as MemoryRow;
      expect(proof['message_id'], early['id']);
      expect(proof['said_at_utc'], early['said_at_utc']);
      expect(proof['offset_minutes'], day.oldOffset);
    });
  }

  test(
    'a new diary needs its real target-day source while a controlled old-diary rewrite keeps its original day and proof',
    () {
      now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
      final original = say('old-day-source', '我住在杭州，也喜欢红茶。');
      final initial = begin(original);
      final location = call(initial, 'location', 'remember', {'text': '住在杭州'}).targetId!;
      store.closeAgentTurn(initial);
      now += 86400000;
      final claim = store.nextAgentMaintenance(
        kind: 'organize',
        offsetMinutes: 0,
        estimateTokens: (text) => text.length,
      )!;
      final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
      grantMaintenance(turn);
      final before = store.archive['memory_revision'];
      expect(
        call(turn['id']! as String, 'references-only', 'diary', {
          'text': '仅凭旧卡不能填写当天发生了什么。',
          'references': [location],
        }).code,
        'diary_day_source_required',
      );
      expect(store.archive['memory_revision'], before);
      expect(store.cards(), hasLength(1));
      final diary = call(turn['id']! as String, 'real-day', 'diary', {
        'text': '住在杭州，也喜欢红茶。',
        'source': original['id'],
      }).targetId!;
      expect(actualCard(diary)['local_day'], '2026-10-01');
      expect(actualCard(diary)['keywords'], ['住在杭州，也喜欢红茶。']);
      store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
      final control = say('later-control', '不要记住我的住处，喜欢红茶这件事保留。');
      now += 86400000;
      final nextClaim = store.nextAgentMaintenance(
        kind: 'organize',
        offsetMinutes: 0,
        estimateTokens: (text) => text.length,
      )!;
      final next = store.beginAgentMaintenance(kind: 'organize', claimId: nextClaim['id']! as String);
      grantMaintenance(next);
      expect(next['local_day'], '2026-10-02');
      expect(
        call(next['id']! as String, 'retain-tea', 'forget', {
          'changes': [
            {'card': location, 'forget': true},
            {'card': diary, 'text': '喜欢红茶。'},
          ],
        }).applied,
        isTrue,
      );
      final retained = actualCard(diary);
      expect(retained['text'], '喜欢红茶。');
      expect(retained['keywords'], ['喜欢红茶。']);
      expect(retained['local_day'], '2026-10-01');
      expect(retained['day_zone_id'], 'offset:0');
      expect((retained['evidence'] as List).map((proof) => (proof as MemoryRow)['message_id']), [original['id']]);
      expect(
        (retained['evidence'] as List).any((proof) => (proof as MemoryRow)['message_id'] == control['id']),
        isFalse,
      );
      expect(store.cards().map((row) => row['id']), [diary]);
      final fresh = store.beginAgentMaintenance(kind: 'organize', claimId: nextClaim['id']! as String);
      expect(fresh['id'], next['id']);
      expect(fresh['closed'], 0);
      expect(fresh['sources'], isEmpty, reason: 'the same live claim uses the new history cutoff');
      final visible = (fresh['cards'] as List<MemoryRow>).single;
      expect(visible['id'], diary);
      expect(visible['row_rev'], retained['row_rev']);
      expect(visible['text'], '喜欢红茶。');
      expect(visible['keywords'], ['喜欢红茶。']);
      expect(jsonEncode(fresh), isNot(contains('杭州')));
      expect(visible['local_day'], retained['local_day']);
      expect(visible['evidence'], isEmpty, reason: 'the retained local proof still contains the forgotten address');
      grantMaintenance(fresh);
      expect(store.isAgentTurnCurrent(next['id']! as String), isTrue);
      expect(actualCard(diary), retained, reason: 'context projection and actual grants do not rewrite local proof');
      expect(store.messages().singleWhere((row) => row['id'] == original['id'])['text'], original['text']);
    },
  );

  test(
    'an unsent role after a sent shared scope interrupts the parent and resumes only that unserved role in a new parent',
    () {
      now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
      final role = character('local:unserved-role');
      final source = sayAs('unserved-source', '今天一起谈了散步。', role);
      now += 86400000;
      final first = store.nextAgentMaintenance(
        kind: 'organize',
        offsetMinutes: 0,
        estimateTokens: (text) => text.length,
      )!;
      final shared = store.beginAgentMaintenance(kind: 'organize', claimId: first['id']! as String);
      final request = store.reserveAgentMaintenanceRequest(
        turnId: shared['id']! as String,
        provider: 'deepseek',
        model: 'deepseek-flash',
        inputTokens: 100,
        outputTokens: 10,
      )!;
      observed(request);
      store.finishAgentMaintenance(turnId: shared['id']! as String, complete: true);
      final untouched = store.beginAgentMaintenance(
        kind: 'organize',
        claimId: first['id']! as String,
        characterId: role,
      );
      store.finishAgentMaintenance(turnId: untouched['id']! as String, complete: false);
      final old = database.select('SELECT state,completed_scopes FROM memory_agent_maintenance_claims WHERE id=?', [
        first['id'],
      ]).single;
      expect(old['state'], 'interrupted');
      expect(jsonDecode(old['completed_scopes'] as String), ['']);
      expect(store.isAgentTurnCurrent(untouched['id']! as String), isFalse);
      expect(
        store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (text) => text.length),
        isNull,
      );
      now += 86400000;
      reopen();
      final next = store.nextAgentMaintenance(
        kind: 'organize',
        offsetMinutes: 0,
        estimateTokens: (text) => text.length,
      )!;
      expect(next['id'], isNot(first['id']));
      expect(next['scope_characters'], [role]);
      final live = store.beginAgentMaintenance(kind: 'organize', claimId: next['id']! as String, characterId: role);
      expect(live['id'], isNot(untouched['id']));
      expect((live['sources'] as List).map((row) => (row as MemoryRow)['id']), [source['id']]);
      expect(call(untouched['id']! as String, 'no-reopen', 'remember', {'text': '不能重开旧机会。'}).code, 'turn_closed');
      final nextRequest = store.reserveAgentMaintenanceRequest(
        turnId: live['id']! as String,
        provider: 'deepseek',
        model: 'deepseek-flash',
        inputTokens: 100,
        outputTokens: 10,
      )!;
      observed(nextRequest);
      expect(
        call(live['id']! as String, 'real-impression', 'impression', {
          'text': '用户愿意分享一起散步的日常。',
          'source': source['id'],
        }).applied,
        isTrue,
      );
      store.finishAgentMaintenance(turnId: live['id']! as String, complete: true);
      now += 86400000;
      reopen();
      expect(
        store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (text) => text.length),
        isNull,
      );
      expect(store.requests().map((row) => row['id']), unorderedEquals([request, nextRequest]));
    },
  );

  test(
    'cold interrupted organization consumes its served source scope without marking a later card revision or an unserved role',
    () {
      now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
      final role = character('local:cold-organize');
      final source = sayAs('cold-organize-source', '今天聊过练琴。', role);
      final card = seed('偏好简洁的说明。');
      now += 86400000;
      final claim = store.nextAgentMaintenance(
        kind: 'organize',
        offsetMinutes: 0,
        estimateTokens: (text) => text.length,
      )!;
      final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
      grantMaintenance(turn);
      final request = store.reserveAgentMaintenanceRequest(
        turnId: turn['id']! as String,
        provider: 'deepseek',
        model: 'deepseek-flash',
        inputTokens: 100,
        outputTokens: 10,
      )!;
      store.markRequestUncertain(request);
      store.setPinned(id: card['id']! as String, expectedRowRev: card['row_rev']! as int, pinned: true);
      reopen();
      expect(store.requests().single['terminal'], 'dispatch_unknown');
      final changed = actualCard(card['id']! as String);
      expect(changed['row_rev'], (card['row_rev']! as int) + 1);
      expect(
        changed['maintenance_row_rev'],
        isNot(changed['row_rev']),
        reason: 'the old captured revision cannot consume a new edit',
      );
      expect(
        jsonDecode(
          database.select('SELECT completed_scopes FROM memory_agent_maintenance_claims WHERE id=?', [
                claim['id'],
              ]).single['completed_scopes']
              as String,
        ),
        [''],
      );
      now += 86400000;
      final next = store.nextAgentMaintenance(
        kind: 'organize',
        offsetMinutes: 0,
        estimateTokens: (text) => text.length,
      )!;
      expect(next['scope_characters'], [null, role]);
      final shared = store.beginAgentMaintenance(kind: 'organize', claimId: next['id']! as String);
      expect(shared['sources'], isEmpty, reason: 'old role material cannot become a new shared diary day');
      grantMaintenance(shared);
      store.finishAgentMaintenance(turnId: shared['id']! as String, complete: true);
      final pending = store.beginAgentMaintenance(kind: 'organize', claimId: next['id']! as String, characterId: role);
      expect((pending['sources'] as List).map((row) => (row as MemoryRow)['id']), [source['id']]);
      expect(store.requests(), hasLength(1));
    },
  );

  test('scoped followup selection skips a failed candidate without asking it or crossing character invitations', () {
    final firstRole = character('local:followup-first');
    final secondRole = character('local:followup-second');
    final first = seed('修琴进度');
    final next = seed('烧杯进度');
    final elsewhere = seed('别处的安排');
    final one = begin(sayAs('first-invite', '之后再聊这两件事。', firstRole), [first, next]);
    final firstId = call(one, 'later-a', 'ask_later', {'card': first['id'], 'whenMs': now}).targetId!;
    final nextId = call(one, 'later-b', 'ask_later', {'card': next['id'], 'whenMs': now + 1}).targetId!;
    store.closeAgentTurn(one);
    final two = begin(sayAs('other-invite', '之后聊别处。', secondRole), [elsewhere]);
    final otherId = call(two, 'other', 'ask_later', {'card': elsewhere['id'], 'whenMs': now}).targetId!;
    now += 2;
    final chosen = store.nextAgentFollowup(nowMs: now, characterId: firstRole)!;
    expect(chosen['id'], firstId);
    expect(store.nextAgentFollowup(nowMs: now, characterId: firstRole, excludedIds: {firstId})!['id'], nextId);
    expect(store.nextAgentFollowup(nowMs: now, characterId: secondRole)!['id'], otherId);
    expect(store.nextAgentFollowup(nowMs: now, characterId: null), isNull);
    expect(store.isAgentFollowupCurrent(chosen, nowMs: now, characterId: secondRole), isFalse);
    expect(store.followups().every((row) => row['state'] == 'pending' && row['presented_at_ms'] == null), isTrue);
    expect(database.select('SELECT * FROM memory_initiative_spends'), isEmpty);
  });

  test('a displayed question remains answerable when the wall clock moves back before its frame', () {
    final role = character('local:scoreboard');
    final opening = sayAs('user::opening', '看屏上这两队。', role);
    final question = sayAs('assistant::question', '你看好哪一队？', role, role: 'assistant');
    now -= const Duration(hours: 1).inMilliseconds;
    final shownAt = now;
    store.recordCompanionPresentation(
      characterId: role, presentationId: 'frame', kind: 'assistant',
      assistantSourceId: question['id']! as String, presentedAtMs: shownAt,
    );
    now += 1000;
    final answer = sayAs('user::answer', '我看好客队。', role);
    reopen();
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    )!;
    final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
    CompanionAgentMemoryResult classify(MemoryRow source) => call(
      turn['id']! as String, source['id']! as String, 'relationship',
      {'kind': 'answered_question', 'source': source['id'], 'presentation': 'frame'},
    );
    expect(classify(opening).code, 'presentation_not_current');
    expect(classify(answer).applied, isTrue);
    expect(database.select('SELECT presented_at_ms FROM memory_affinity_presentations').single['presented_at_ms'],
        shownAt);
    expect(database.select("SELECT source_id FROM memory_affinity_events WHERE kind='answered_question'")
        .map((row) => row['source_id']), [answer['id']]);
  });

  test('a v23 rollback copy can upgrade again with its original question boundary', () {
    final role = character('local:scoreboard');
    final question = sayAs('question', '你看好哪队？', role, role: 'assistant');
    final early = sayAs('early', '我还没选好。', role);
    store.recordCompanionPresentation(
      characterId: role, presentationId: 'frame', kind: 'assistant',
      assistantSourceId: question['id']! as String, presentedAtMs: now,
    );
    // The rollback copy keeps the nullable column and lets v23 write its named columns.
    database.userVersion = 23;
    now -= const Duration(hours: 1).inMilliseconds;
    final answer = sayAs('answer', '客队。', role);
    reopen();
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    )!;
    final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
    CompanionAgentMemoryResult classify(MemoryRow source) => call(
      turn['id']! as String, source['id']! as String, 'relationship',
      {'kind': 'answered_question', 'source': source['id'], 'presentation': 'frame'},
    );
    expect(classify(early).code, 'presentation_not_current');
    expect(classify(answer).applied, isTrue);
    expect(database.userVersion, 25);
  });

  test('a migrated question keeps its old answer evidence without adopting a later frame boundary', () {
    final role = character('local:scoreboard');
    final question = sayAs('old-question', '你看好哪队？', role, role: 'assistant');
    store.recordCompanionPresentation(
      characterId: role, presentationId: 'old-frame', kind: 'assistant',
      assistantSourceId: question['id']! as String, presentedAtMs: now,
    );
    final shownAt = now;
    now += 1000;
    final answer = sayAs('old-answer', '客队。', role);
    restoreOldMemorySchema(database, 23);
    reopen();
    expect(database.userVersion, 25);
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    )!;
    final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
    expect(call(turn['id']! as String, 'answer', 'relationship', {
      'kind': 'answered_question', 'source': answer['id'], 'presentation': 'old-frame',
    }).applied, isTrue);
    expect(database.select('SELECT presented_at_ms FROM memory_affinity_presentations').single['presented_at_ms'],
        shownAt);
  });

  for (final rollback in [Duration.zero, const Duration(hours: 1)]) {
    test('a question frame separates an intervening message from its actual answer across $rollback', () {
      final role = character('local:scoreboard');
      final question = sayAs('assistant::question', '这场谁会赢？', role, role: 'assistant');
      final early = sayAs('user::early', '我先翻一页。', role);
      now -= rollback.inMilliseconds;
      store.recordCompanionPresentation(
        characterId: role, presentationId: 'frame', kind: 'assistant',
        assistantSourceId: question['id']! as String, presentedAtMs: now,
      );
      now -= rollback.inMilliseconds;
      final late = sayAs('user::answer', '我觉得是客队。', role);
      reopen();
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      )!;
      final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
      CompanionAgentMemoryResult classify(MemoryRow source) => call(
        turn['id']! as String, source['id']! as String, 'relationship',
        {'kind': 'answered_question', 'source': source['id'], 'presentation': 'frame'},
      );
      expect(classify(early).code, 'presentation_not_current');
      expect(classify(late).applied, isTrue);
      expect(
        () => store.recordCompanionInteraction(
          characterId: role, eventId: 'early', kind: 'answered_question',
          atMs: early['said_at_utc']! as int, offsetMinutes: 0,
          sourceId: early['id']! as String, presentationId: 'frame',
        ),
        throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', 'companion/conflict')),
      );
      expect(database.select("SELECT source_id FROM memory_affinity_events WHERE kind='answered_question'")
          .map((row) => row['source_id']), [late['id']]);
    });
  }

  test('an answer remains in the maintenance turn when its wall time precedes the displayed question', () {
    final role = character('local:scoreboard');
    final question = sayAs('question', '这场谁会赢？', role, role: 'assistant');
    store.recordCompanionPresentation(
      characterId: role, presentationId: 'frame', kind: 'assistant',
      assistantSourceId: question['id']! as String, presentedAtMs: now,
    );
    now -= const Duration(hours: 1).inMilliseconds;
    final answer = sayAs('answer', '客队。', role);
    reopen();
    final claim = store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
    )!;
    final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
    expect((turn['presentations'] as List).single, containsPair('id', 'frame'));
    expect(call(turn['id']! as String, 'actual-answer', 'relationship', {
      'kind': 'answered_question', 'source': answer['id'], 'presentation': 'frame',
    }).applied, isTrue);
  });

  for (final rollback in [Duration.zero, const Duration(hours: 1)]) {
    test('an earlier utterance cannot answer a later question after a clock change of $rollback', () {
      final role = character('local:dialogue');
      final earlier = sayAs('user::opening', '这场比赛刚开局。', role);
      now -= rollback.inMilliseconds;
      final question = sayAs('reply:user::opening:question', '接下来看哪一队？', role, role: 'assistant');
      store.recordCompanionPresentation(
        characterId: role,
        presentationId: 'display-question',
        kind: 'assistant',
        presentedAtMs: now,
        assistantSourceId: question['id']! as String,
      );
      now += 1000;
      final answer = sayAs('user::answer', '接下来看客队。', role);
      reopen();
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      )!;
      final turn = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
      CompanionAgentMemoryResult classify(MemoryRow source) => call(
        turn['id']! as String, source['id']! as String, 'relationship',
        {'kind': 'answered_question', 'source': source['id'], 'presentation': 'display-question'},
      );

      expect(classify(earlier).code, 'presentation_not_current');
      expect(database.select('SELECT kind FROM memory_affinity_presentations').single['kind'], 'assistant');
      expect(classify(answer).applied, isTrue);
      expect(
        () => store.recordCompanionInteraction(
          characterId: role, eventId: 'early', kind: 'answered_question',
          atMs: earlier['said_at_utc']! as int, offsetMinutes: 0,
          sourceId: earlier['id']! as String, presentationId: 'display-question',
        ),
        throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', 'companion/conflict')),
      );
      final events = database.select("SELECT source_id FROM memory_affinity_events WHERE kind='answered_question'");
      expect(events.map((row) => row['source_id']), [answer['id']]);
    });
  }

  test('semantic relationship facts require an actual shown ticket and never reopen a settled day', () {
    now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
    final role = character('local:dialogue');
    final assistant = sayAs('real-question', '想听听你的今天。', role, role: 'assistant');
    store.recordCompanionPresentation(
      characterId: role,
      presentationId: 'display-one',
      kind: 'assistant',
      presentedAtMs: now,
      assistantSourceId: assistant['id']! as String,
    );
    now += 1000;
    final answer = sayAs('real-answer', '今天工作很累，后来休息了一会儿。', role);
    store.recordCompanionInteraction(
      characterId: role,
      eventId: 'chat-one',
      kind: 'chat',
      atMs: now,
      offsetMinutes: 0,
      sourceId: answer['id']! as String,
    );
    final claim = store.nextAgentMaintenance(
      kind: 'extract',
      offsetMinutes: 0,
      estimateTokens: (text) => text.length,
      forceTail: true,
    )!;
    final active = store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String, characterId: role);
    final turn = active['id']! as String;
    expect((active['sources'] as List).map((row) => (row as MemoryRow)['id']), [assistant['id'], answer['id']]);
    expect((active['presentations'] as List).single, containsPair('id', 'display-one'));
    expect(
      call(turn, 'fake-display', 'relationship', {
        'kind': 'answered_question',
        'source': answer['id'],
        'presentation': 'not-shown',
      }).code,
      'presentation_not_in_turn',
    );
    expect(database.select("SELECT * FROM memory_affinity_events WHERE kind='answered_question'"), isEmpty);
    expect(
      call(turn, 'actual-answer', 'relationship', {
        'kind': 'answered_question',
        'source': answer['id'],
        'presentation': 'display-one',
      }).applied,
      isTrue,
    );
    expect(
      call(turn, 'same-answer', 'relationship', {
        'kind': 'answered_question',
        'source': answer['id'],
        'presentation': 'display-one',
      }).applied,
      isTrue,
    );
    expect(database.select('SELECT kind FROM memory_affinity_presentations').single['kind'], 'question');
    expect(database.select('SELECT answer_count FROM memory_affinity_days').single['answer_count'], 1);
    store.recordCompanionPresentation(
      characterId: role,
      presentationId: 'display-one',
      kind: 'assistant',
      presentedAtMs: assistant['said_at_utc']! as int,
      assistantSourceId: assistant['id']! as String,
    );
    now = DateTime.utc(2026, 10, 2, 12).millisecondsSinceEpoch;
    store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
    final settled = store.companionAffinity(characterId: role);
    expect(
      call(turn, 'late-classification', 'relationship', {'kind': 'confiding', 'source': answer['id']}).code,
      'affinity_day_settled',
    );
    expect(store.companionAffinity(characterId: role), settled);
    expect(database.select("SELECT * FROM memory_affinity_events WHERE kind='confiding'"), isEmpty);
    store.finishAgentMaintenance(turnId: turn, complete: true);
  });

  test(
    'schema15 upgrade preserves actual chat calls and accepted task location while adding closed maintenance lanes',
    () {
      final source = say('old-source', '记下红茶，也提醒喝水。');
      final turn = begin(source);
      final remembered = call(turn, 'memory', 'remember', {'text': '喜欢红茶'});
      final pending = store.reserveAgentTaskCall(
        turnId: turn,
        callId: 'task',
        toolName: 'reminder',
        input: {'text': '喝水'},
      );
      final task = store.createReminderFromMessage(
        messageId: 'old-source',
        expectedSourceRev: 1,
        itemNo: pending.itemNo,
        roomMode: 'light',
        executorId: 'phone',
        reminder: const CompanionReminderSpec(text: '喝水', waitReason: 'date_missing'),
      );
      store.finishAgentTaskCall(turnId: turn, callId: 'task', taskId: task['task_id']! as String);
      final beforeCard = store.cards();
      final beforeCalls = [
        for (final row in database.select('SELECT * FROM memory_agent_calls ORDER BY item_no')) {...row},
      ];
      final archive = store.archive;
      restoreOldMemorySchema(database, 15);
      expect(database.select('PRAGMA user_version').single['user_version'], 15);
      expect(database.select('PRAGMA foreign_key_check'), isEmpty);
      reopen();
      expect(database.select('PRAGMA user_version').single['user_version'], 25);
      expect(database.select('PRAGMA foreign_key_check'), isEmpty);
      expect(store.archive, archive);
      expect(store.cards(), beforeCard);
      expect([
        for (final row in database.select('SELECT * FROM memory_agent_calls ORDER BY item_no')) {...row},
      ], beforeCalls);
      expect(store.agentToolCall(turnId: turn, callId: 'memory')!.targetId, remembered.targetId);
      expect(store.agentToolCall(turnId: turn, callId: 'task')!.taskId, task['task_id']);
      expect(store.taskForCommand('old-source', pending.itemNo), task);
      expect(
        store.beginAgentTurn(messageId: 'old-source', expectedSourceRev: 1, shownCardRevisions: const {})['closed'],
        1,
      );
      expect(database.select('SELECT * FROM memory_agent_maintenance_claims'), isEmpty);
    },
  );

  for (final bindHost in [false, true]) {
    test('late final measurements survive another segment or a subsequent host import (host: $bindHost)', () {
      final start = DateTime.utc(2026, 12, 18, 7, 59, 10).millisecondsSinceEpoch;
      const offset = -480;
      MemoryRow run(bool delayed) {
        final path = '${directory.path}/${delayed ? 'late' : 'direct'}.sqlite';
        final db = sqlite3.open(path);
        final owner = CompanionMemoryStore(db, nowMilliseconds: () => start);
        final role = owner.ensureCompanionCharacter(sourceKey: 'local:companion')['id'] as String;
        final peerDb = sqlite3.open(path);
        final peer = CompanionMemoryStore(peerDb, nowMilliseconds: () => start);
        peerDb.execute('PRAGMA busy_timeout=0');
        void checkpoint(CompanionMemoryStore target, String segment, int anchor, int elapsed) {
          target.recordCompanionPresence(characterId: role, segmentId: segment, startedAtMs: anchor,
            elapsedMs: elapsed, offsetMinutes: offset, finalCheckpoint: true);
        }
        final through = start + Duration.millisecondsPerDay + 61000;
        try {
          expect(owner.importCompanionAffinity(characterId: role, sourceKind: 'phone', sourceId: 'phone',
            closeness: .0287, observedAtMs: start, offsetMinutes: offset), isTrue);
          checkpoint(owner, 'midnight', start, delayed ? 35000 : 155000);
          final other = start + 4 * Duration.millisecondsPerHour;
          if (!delayed && !bindHost) {
            checkpoint(owner, 'evening', other, 71000);
          }
          final errors = <int>[];
          var offered = false;
          if (delayed) {
            db.trace = SqliteTraceCallback((event) {
              if (offered || event is! SqliteTraceStatement || event.sql?.trim() != 'COMMIT') return 0;
              offered = true;
              final finals = [
                if (!bindHost) ('midnight', start, 95000),
                if (!bindHost) ('evening', other, 71000),
                ('midnight', start, 155000),
              ];
              for (final (segment, anchor, elapsed) in finals) {
                try {
                  checkpoint(peer, segment, anchor, elapsed);
                } on SqliteException catch (error) {
                  errors.add(error.resultCode);
                }
              }
              return 0;
            }, row: false, profile: false);
          }
          owner.settleCompanionAffinity(nowMs: through, offsetMinutes: offset);
          db.trace = null;
          if (delayed) {
            expect(errors, List.filled(bindHost ? 1 : 3, SqlError.SQLITE_BUSY));
          }
          if (bindHost) {
            expect(owner.importCompanionAffinity(characterId: role, sourceKind: 'host', sourceId: 'host',
              closeness: .048, observedAtMs: through, offsetMinutes: offset), isTrue);
          }
        } finally {
          peer.close();
          owner.close();
        }
        final coldDb = sqlite3.open(path);
        final cold = CompanionMemoryStore(coldDb, nowMilliseconds: () => start);
        try {
          cold.settleCompanionAffinity(nowMs: through, offsetMinutes: offset);
          final score = cold.companionAffinity(characterId: role)!;
          return {
            for (final name in ['score_milli', 'peak_milli', 'tier', 'floor_milli', 'settled_through_day']) name: score[name],
            'days': [for (final row in coldDb.select(
              'SELECT companionship_ms FROM memory_affinity_days WHERE character_id=? ORDER BY local_day', [role]))
              row['companionship_ms']],
          };
        } finally {
          cold.close();
        }
      }
      expect(run(true), run(false));
    });
  }

  for (final suffix in ['presence.sqlite', 'presence-settle.sqlite']) {
    test('daily affinity still settles with unavailable auxiliary file $suffix', () {
      final role = character('local:available-main');
      final start = DateTime.utc(2026, 11, 20, 12).millisecondsSinceEpoch;
      store.recordCompanionPresence(
        characterId: role,
        segmentId: 'afternoon',
        startedAtMs: start,
        elapsedMs: 125000,
        offsetMinutes: 0,
      );
      Directory('${directory.path}/memory.sqlite.$suffix').createSync();
      final nextDay = start + Duration.millisecondsPerDay;
      final settled = store.settleCompanionAffinity(nowMs: nextDay, offsetMinutes: 0).single;
      expect(settled['settled_through_day'], '2026-11-20');
      expect(settled['score_milli'] as int, greaterThan(0));
      reopen();
      expect(store.companionAffinity(characterId: role)!['score_milli'], settled['score_milli']);
      expect(store.settleCompanionAffinity(nowMs: nextDay, offsetMinutes: 0), isEmpty);
    });
  }

  for (final journalMode in ['wal', 'delete']) {
    test('a final checkpoint recorded before the settlement epoch counts that day ($journalMode)', () {
      now = DateTime.utc(2026, 11, 20, 12).millisecondsSinceEpoch;
      final start = now, ordinary = character('local:ordinary'), delayed = character('local:delayed');
      void checkpoint(CompanionMemoryStore target, String role, int elapsed) => target.recordCompanionPresence(
        characterId: role, segmentId: 'afternoon', startedAtMs: start, elapsedMs: elapsed,
        offsetMinutes: 0, finalCheckpoint: true,
      );
      checkpoint(store, ordinary, 125000);
      checkpoint(store, delayed, 65000);
      final path = '${directory.path}/memory.sqlite';
      final peerDb = sqlite3.open(path);
      final peer = CompanionMemoryStore(peerDb, nowMilliseconds: () => now);
      final writer = sqlite3.open(path);
      peerDb.execute('PRAGMA busy_timeout=0');
      database.execute('PRAGMA journal_mode=$journalMode');
      now += Duration.millisecondsPerDay;
      var offered = false;
      int? errorCode;
      database.trace = SqliteTraceCallback((event) {
        if (offered || event is! SqliteTraceStatement ||
            !(event.sql ?? '').trimLeft().startsWith('SELECT 1 FROM memory_affinity WHERE')) {
          return 0;
        }
        offered = true;
        writer.execute('BEGIN IMMEDIATE');
        try {
          checkpoint(peer, delayed, 125000);
        } on SqliteException catch (error) {
          errorCode = error.resultCode;
        } finally {
          writer.execute('ROLLBACK');
        }
        return 0;
      }, row: false, profile: false);
      try {
        store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
      } finally {
        database.trace = null;
        writer.close();
        peer.close();
      }
      expect(offered, isTrue);
      expect(errorCode, SqlError.SQLITE_BUSY);
      reopen();
      expect(store.companionAffinity(characterId: delayed)!['score_milli'],
          store.companionAffinity(characterId: ordinary)!['score_milli']);
      expect(database.select('SELECT companionship_ms FROM memory_affinity_days ORDER BY character_id')
          .map((row) => row['companionship_ms']), [125000, 125000]);
    });
  }

  test('a full scoring marker table still preserves the measured final checkpoint', () {
    final start = now = DateTime.utc(2026, 11, 20, 12).millisecondsSinceEpoch;
    final role = character('local:measured');
    void checkpoint(CompanionMemoryStore target, String segment, int at, int elapsed) =>
        target.recordCompanionPresence(
          characterId: role, segmentId: segment, startedAtMs: at, elapsedMs: elapsed,
          offsetMinutes: 0, finalCheckpoint: true,
        );
    checkpoint(store, 'yesterday', start - Duration.millisecondsPerDay, 65000);
    store.settleCompanionAffinity(nowMs: start, offsetMinutes: 0);
    checkpoint(store, 'afternoon', start, 65000);
    final path = '${directory.path}/memory.sqlite';
    final journal = sqlite3.open('$path.presence.sqlite');
    journal.execute('''
      CREATE TABLE pressure(id INTEGER PRIMARY KEY AUTOINCREMENT);
      INSERT INTO pressure(id) VALUES(9223372036854775807);
      CREATE TRIGGER full_marker BEFORE INSERT ON settling_finals
      BEGIN INSERT INTO pressure(id) VALUES(NULL); END
    ''');
    try {
      expect(() => journal.execute('INSERT INTO pressure(id) VALUES(NULL)'),
          throwsA(isA<SqliteException>().having((e) => e.resultCode, 'sqlite code', SqlError.SQLITE_FULL)));
    } finally {
      journal.close();
    }
    final peerDb = sqlite3.open(path);
    final peer = CompanionMemoryStore(peerDb, nowMilliseconds: () => now);
    peerDb.execute('PRAGMA busy_timeout=0');
    var offered = false;
    int? code;
    database.trace = SqliteTraceCallback((event) {
      if (offered || event is! SqliteTraceStatement ||
          !(event.sql ?? '').trimLeft().startsWith('UPDATE memory_affinity SET score_milli')) {
        return 0;
      }
      offered = true;
      try {
        checkpoint(peer, 'afternoon', start, 125000);
      } on SqliteException catch (error) {
        code = error.resultCode;
      }
      return 0;
    }, row: false, profile: false);
    try {
      store.settleCompanionAffinity(nowMs: start + Duration.millisecondsPerDay, offsetMinutes: 0);
    } finally {
      database.trace = null;
      peer.close();
    }
    expect(offered, isTrue);
    expect(code, SqlError.SQLITE_BUSY);
    reopen();
    expect(database.select("SELECT elapsed_ms FROM memory_affinity_presence WHERE segment_id='afternoon'")
        .single['elapsed_ms'], 125000);
    expect(database.select("SELECT companionship_ms FROM memory_affinity_days WHERE character_id=? AND local_day=?",
        [role, '2026-11-20']).single['companionship_ms'], 125000);
  });

  for (final duringCommit in [false, true]) {
    test('daily affinity includes a final checkpoint arriving during settlement (commit: $duringCommit)', () {
      now = DateTime.utc(2026, 11, 20, 12).millisecondsSinceEpoch;
      final start = now, baseline = character('local:ordinary'), delayed = character('local:delayed');
      void checkpoint(CompanionMemoryStore target, String role, int elapsed) {
        target.recordCompanionPresence(characterId: role, segmentId: 'afternoon', startedAtMs: start,
          elapsedMs: elapsed, offsetMinutes: 0, finalCheckpoint: true);
      }
      checkpoint(store, baseline, 125000);
      checkpoint(store, delayed, 65000);
      final peerDb = sqlite3.open('${directory.path}/memory.sqlite');
      final peer = CompanionMemoryStore(peerDb, nowMilliseconds: () => now);
      peerDb.execute('PRAGMA busy_timeout=0');
      now += Duration.millisecondsPerDay;
      var offered = false;
      int? errorCode;
      database.trace = SqliteTraceCallback((event) {
        if (offered || event is! SqliteTraceStatement) return 0;
        final sql = event.sql?.trim() ?? '';
        if (duringCommit ? sql == 'COMMIT' : sql.startsWith('UPDATE memory_affinity SET score_milli')) {
          offered = true;
          try {
            checkpoint(peer, delayed, 125000);
          } on SqliteException catch (error) {
            errorCode = error.resultCode;
          }
        }
        return 0;
      }, row: false, profile: false);
      try {
        store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
      } finally {
        database.trace = null;
        peer.close();
      }
      expect(offered, isTrue);
      expect(errorCode, SqlError.SQLITE_BUSY);
      for (var read = 0; read < 2; read++) {
        reopen();
        store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
        expect(database.select('SELECT companionship_ms FROM memory_affinity_days ORDER BY character_id')
          .map((row) => row['companionship_ms']), [125000, 125000]);
        final ordinary = store.companionAffinity(characterId: baseline)!;
        final restored = store.companionAffinity(characterId: delayed)!;
        for (final field in ['score_milli', 'peak_milli', 'tier', 'floor_milli', 'settled_through_day']) {
          expect(restored[field], ordinary[field], reason: field);
        }
      }
    });
  }

  test('actual presence and source facts settle once, keep today open and recover without bypassing the daily cap', () {
    now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
    final day = now;
    final role = character('local:affinity');
    for (var index = 0; index < 8; index++) {
      final source = sayAs('chat-$index', '今天第 $index 次真正发送。', role);
      store.recordCompanionInteraction(
        characterId: role,
        eventId: 'chat-$index',
        kind: 'chat',
        atMs: now,
        offsetMinutes: 0,
        sourceId: source['id']! as String,
      );
    }
    store.recordCompanionInteraction(
      characterId: role,
      eventId: 'retry-same-source',
      kind: 'chat',
      atMs: now,
      offsetMinutes: 0,
      sourceId: 'chat-0',
    );
    store.recordCompanionPresence(
      characterId: role,
      segmentId: 'visible',
      startedAtMs: now,
      elapsedMs: 1800000,
      offsetMinutes: 0,
    );
    store.recordCompanionPresence(
      characterId: role,
      segmentId: 'visible',
      startedAtMs: now,
      elapsedMs: 3600000,
      offsetMinutes: 0,
    );
    store.recordCompanionPresence(
      characterId: role,
      segmentId: 'visible',
      startedAtMs: now,
      elapsedMs: 3600000,
      offsetMinutes: 0,
    );
    for (final kind in ['pet', 'snack', 'play']) {
      for (var index = 0; index < 3; index++) {
        store.recordCompanionInteraction(
          characterId: role,
          eventId: '$kind-$index',
          kind: kind,
          atMs: now,
          offsetMinutes: 0,
        );
      }
    }
    store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
    expect(store.companionAffinity(characterId: role)!['score_milli'], 0);
    now = day + 86400000;
    store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
    expect(store.companionAffinity(characterId: role)!['score_milli'], 6775);
    expect(
      database.select('SELECT companionship_ms,chat_turns FROM memory_affinity_days').single,
      containsPair('companionship_ms', 3600000),
    );
    expect(database.select('SELECT chat_turns FROM memory_affinity_days').single['chat_turns'], 8);
    final once = store.companionAffinity(characterId: role);
    store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
    expect(store.companionAffinity(characterId: role), once);
    now = day + 6 * 86400000;
    store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
    expect(store.companionAffinity(characterId: role)!['score_milli'], 2775);
    final returning = sayAs('returning', '我回来啦。', role);
    store.recordCompanionInteraction(
      characterId: role,
      eventId: 'returning',
      kind: 'chat',
      atMs: now,
      offsetMinutes: 0,
      sourceId: returning['id']! as String,
    );
    now += 86400000;
    store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
    final recovered = store.companionAffinity(characterId: role)!;
    expect(recovered['score_milli'], 4561);
    expect(recovered['peak_milli'], 6775);
    expect(recovered['floor_milli'], 0);
  });

  test('legacy phone and first Host seeds adjust one role by max-delta without erasing earned activity', () {
    now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
    final role = character('local:legacy-owner');
    final other = character('local:new-character');
    expect(
      store.importCompanionAffinity(
        characterId: role,
        sourceKind: 'phone',
        sourceId: 'one-phone-slot',
        closeness: .1,
        observedAtMs: now,
        offsetMinutes: 0,
      ),
      isTrue,
    );
    expect(store.companionAffinity(characterId: role)!['first_met_ms'], isNull);
    final source = sayAs('real-after-import', '真正的今天。', role);
    store.recordCompanionInteraction(
      characterId: role,
      eventId: 'after-import',
      kind: 'chat',
      atMs: now,
      offsetMinutes: 0,
      sourceId: source['id']! as String,
    );
    now += 86400000;
    store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
    expect(store.companionAffinity(characterId: role)!['score_milli'], 100550);
    expect(
      store.importCompanionAffinity(
        characterId: role,
        sourceKind: 'host',
        sourceId: 'first-host-store',
        closeness: .2,
        observedAtMs: now,
        offsetMinutes: 0,
      ),
      isTrue,
    );
    final updated = store.companionAffinity(characterId: role)!;
    expect(updated['score_milli'], 200550);
    expect(updated['peak_milli'], 200550);
    expect(updated['tier'], 2);
    expect(updated['floor_milli'], 100000);
    expect(
      store.importCompanionAffinity(
        characterId: role,
        sourceKind: 'host',
        sourceId: 'different-host-store',
        closeness: .9,
        observedAtMs: now,
        offsetMinutes: 0,
      ),
      isFalse,
    );
    expect(
      store.importCompanionAffinity(
        characterId: other,
        sourceKind: 'phone',
        sourceId: 'one-phone-slot',
        closeness: .1,
        observedAtMs: now,
        offsetMinutes: 0,
      ),
      isFalse,
    );
    expect(store.companionAffinity(characterId: role), updated);
    expect(store.companionAffinity(characterId: other), isNull);
    final seeds = database.select(
      'SELECT old_seed_milli,new_seed_milli FROM memory_affinity_legacy_sources WHERE source_kind=?',
      ['host'],
    ).single;
    expect(seeds['old_seed_milli'], 100000);
    expect(seeds['new_seed_milli'], 200000);
    expect(database.select('SELECT COUNT(*) AS n FROM memory_affinity_days').single['n'], 1);
  });

  group('interrupted ordinary extraction', () {
    const message = '我把读书笔记写在右侧，也会标上日期。';
    const fact = '我把读书笔记写在右侧。';

    String extract([String? characterId]) {
      final claim = store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 0, estimateTokens: (text) => text.length, forceTail: true,
      )!;
      return store.beginAgentMaintenance(
        kind: 'extract', claimId: claim['id']! as String, characterId: characterId,
      )['id']! as String;
    }

    for (final pinned in [false, true]) {
      test('a shared pending original keeps its committed creation after reopening (pinned: $pinned)', () {
        say('reading', message);
        final first = extract();
        final saved = call(first, 'first-response', 'remember', {'sources': ['reading'], 'text': fact});
        expect(saved.applied, isTrue);
        expect(store.messages().single['extraction_state'], 'pending');
        reopen();
        if (pinned) store.setPinned(id: saved.targetId!, expectedRowRev: 1, pinned: true);
        final retry = extract();
        expect(retry, isNot(first));
        final before = store.archive;
        final repeated = call(retry, 'second-response', 'remember', {
          if (pinned) ...{'source': 'reading', 'kind': 'fact', 'collection': 'about_you'} else 'sources': ['reading'],
          'text': fact,
        });
        expect(repeated.applied, isTrue, reason: repeated.code);
        expect(repeated.changedCardIds, isEmpty);
        expect(repeated.targetId, isNull);
        expect(store.archive['memory_revision'], before['memory_revision']);
        expect(store.archive['control_revision'], before['control_revision']);
        expect(store.cards().single['id'], saved.targetId);
        expect(store.cards().single['pinned'], pinned);
        expect(store.messages().single['extraction_state'], 'pending');
        const other = '我会给读书笔记标上日期。';
        expect(call(retry, 'another-fact', 'remember', {'source': 'reading', 'text': other}).applied, isTrue);
        store.finishAgentMaintenance(turnId: retry, complete: true);
        reopen();
        expect(store.messages().single['extraction_state'], 'done');
        expect(store.cards().map((row) => row['text']), unorderedEquals([fact, other]));
      });
    }

    test('a v22 archive with earlier creations reuses the last fact with bounded receipt reads', () {
      // Use small pages so this file exercises more than a single cache page.
      database.execute('PRAGMA page_size=512');
      database.execute('VACUUM');
      final facts = List.generate(160, (i) => '我读过书架上的第 ${i + 1} 本书。');
      say('reading', '我读过书架上从第一本到第 ${facts.length} 本的全部书。');
      const indexes = "SELECT x.name FROM pragma_index_list('memory_agent_calls') x, pragma_index_info(x.name) i "
          "WHERE x.origin='c' AND i.seqno=0 AND i.name='input_sha256'";
      var count = 0;
      String claim() {
        final parent = store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 0, forceTail: true, estimateTokens: (_) => 1,
          estimateContextTokens: (context) => (context['cards'] as List).isEmpty ? 1 : 6001,
        )!;
        return store.beginAgentMaintenance(kind: 'extract', claimId: parent['id']! as String)['id']! as String;
      }
      ({int pages, int rows}) measure(int size) {
        String? saved;
        while (count < size) {
          final turn = claim();
          for (var i = 0; i < 3 && count < size; i++) {
            final result = call(turn, 'save-$count', 'remember', {'source': 'reading', 'text': facts[count++]});
            expect(result.applied, isTrue, reason: result.code);
            saved = result.targetId;
          }
          store.finishAgentMaintenance(turnId: turn, complete: false);
        }
        // These receipts already exist when a released v22 database first opens.
        for (final index in database.select(indexes)) {
          final name = (index['name'] as String).replaceAll('"', '""');
          database.execute('DROP INDEX "$name"');
        }
        restoreOldMemorySchema(database, 22);
        reopen();
        expect(database.userVersion, 25);
        final retry = claim();
        database.execute('PRAGMA cache_size=8');
        database.execute('PRAGMA shrink_memory');
        int pageReads() =>
            database.status(StatusParameter.cacheHit).current + database.status(StatusParameter.cacheMiss).current;
        var rows = 0;
        final before = pageReads();
        database.trace = SqliteTraceCallback((event) {
          if (event is SqliteTraceRow) rows++;
          return 0;
        }, statement: false, profile: false);
        late CompanionAgentMemoryResult repeated;
        try {
          repeated = call(retry, 'resumed', 'remember', {'source': 'reading', 'text': facts[size - 1]});
        } finally {
          database.trace = null;
        }
        final pages = pageReads() - before;
        database.execute('PRAGMA cache_size=-2000');
        expect(repeated.applied, isTrue, reason: repeated.code);
        expect(repeated.changedCardIds, isEmpty);
        expect(actualCard(saved!)['text'], facts[size - 1]);
        store.finishAgentMaintenance(turnId: retry, complete: false);
        return (pages: pages, rows: rows);
      }
      final short = measure(8);
      final long = measure(facts.length);
      expect(long.pages, lessThanOrEqualTo(short.pages * 2));
      expect(long.rows, lessThanOrEqualTo(short.rows * 2));
    });

    test('a failed continuation closes the claim while the shared event still needs extraction', () {
      say('reading', message);
      final first = extract();
      final request = store.reserveAgentMaintenanceRequest(
        turnId: first, provider: 'deepseek', model: 'deepseek-flash', inputTokens: 100, outputTokens: 10,
      )!;
      observed(request);
      final input = {'sources': ['reading'], 'text': fact};
      final created = call(first, 'first-save', 'remember', input);
      expect(created.applied, isTrue);
      final continuation = store.reserveAgentMaintenanceRequest(
        turnId: first, provider: 'deepseek', model: 'deepseek-flash', inputTokens: 100, outputTokens: 10,
      )!;
      store.markRequestSent(continuation);
      store.finishRequest(continuation, terminal: 'http_error');
      store.finishAgentMaintenance(turnId: first, complete: false);
      expect(database.select('SELECT state FROM memory_agent_maintenance_claims').single['state'], 'finished');
      expect(store.messages().single['extraction_state'], 'pending');

      final retry = extract();
      final repeated = call(retry, 'new-save', 'remember', input);
      expect(repeated.changedCardIds, isEmpty);
      expect(repeated.targetId, isNull);
      expect(store.cards().single['id'], created.targetId);
      expect(call(retry, 'date-note', 'remember', {'source': 'reading', 'text': '笔记还会标上日期。'}).applied, isTrue);
      store.finishAgentMaintenance(turnId: retry, complete: true);
      expect(store.messages().single['extraction_state'], 'done');
    });

    test('a completed source may later be evidence in an independent daily review', () {
      say('reading', message);
      final first = extract();
      final input = {'source': 'reading', 'text': fact};
      final original = call(first, 'extract-save', 'remember', input);
      expect(original.applied, isTrue);
      store.finishAgentMaintenance(turnId: first, complete: true);
      expect(store.messages().single['extraction_state'], 'done');
      now += Duration.millisecondsPerDay;
      final claim = store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (text) => text.length)!;
      final review = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String);
      final queued = database.select('SELECT event_sequences FROM memory_agent_maintenance_claims WHERE id=?', [claim['id']]);
      expect(queued.single['event_sequences'], '{}');
      expect((review['sources'] as List).single['id'], 'reading');
      final next = call(review['id']! as String, 'review-save', 'remember', input);
      expect(next.changedCardIds, hasLength(1));
      expect(next.targetId, isNot(original.targetId));
      store.finishAgentMaintenance(turnId: review['id']! as String, complete: true);
    });

    test('an identical sentence from another original and a different kind retain their own writes', () {
      say('reading', message);
      final first = extract();
      final saved = call(first, 'first-response', 'remember', {'source': 'reading', 'text': fact});
      expect(saved.applied, isTrue);
      reopen();
      say('independent', message);
      final retry = extract();
      final other = call(retry, 'same-words', 'remember', {'source': 'independent', 'text': fact});
      expect(other.targetId, isNotNull);
      final otherKind = call(retry, 'other-kind', 'remember', {'source': 'reading', 'kind': 'preference', 'text': fact});
      expect(otherKind.targetId, isNotNull);
      store.finishAgentMaintenance(turnId: retry, complete: true);
      expect(store.cards(), hasLength(3));
      expect((actualCard(other.targetId!)['evidence'] as List).single['message_id'], 'independent');
      expect(actualCard(otherKind.targetId!)['kind'], 'preference');
    });

    test('a character resumes its pending creation while another character keeps its own evidence', () {
      final reader = character('local:reader');
      final friend = character('local:friend');
      sayAs('reading', message, reader);
      final first = extract(reader);
      final original = call(first, 'first-response', 'remember', {'source': 'reading', 'text': fact});
      expect(original.targetId, isNotNull);
      reopen();

      final retry = extract(reader);
      final repeated = call(retry, 'new-response', 'remember', {'sources': ['reading'], 'text': fact});
      expect(repeated.applied, isTrue, reason: repeated.code);
      expect(repeated.changedCardIds, isEmpty);
      expect(repeated.targetId, isNull);
      expect(store.cards().single['id'], original.targetId);
      store.finishAgentMaintenance(turnId: retry, complete: true);

      sayAs('friends-note', message, friend);
      final independent = extract(friend);
      expect(call(independent, 'wrong-source', 'remember', {'source': 'reading', 'text': fact}).code,
          'source_not_in_turn');
      final own = call(independent, 'same-fact', 'remember', {'source': 'friends-note', 'text': fact});
      expect(own.changedCardIds, hasLength(1));
      expect((actualCard(own.targetId!)['evidence'] as List).single['message_id'], 'friends-note');
      expect(store.cards(), hasLength(2));
    });

    test('a new source revision can substantiate the same wording after a cold restart', () {
      say('reading', message);
      final first = extract();
      expect(call(first, 'first-response', 'remember', {'source': 'reading', 'text': fact}).applied, isTrue);
      reopen();
      store.editMessage(id: 'reading', expectedSourceRev: 1, text: '我的笔记还是写在右侧，也另外抄下了目录。');
      final retry = extract();
      final changed = call(retry, 'new-revision', 'remember', {'source': 'reading', 'text': fact});
      expect(changed.targetId, isNotNull);
      expect((actualCard(changed.targetId!)['evidence'] as List).single['source_rev'], 2);
      store.finishAgentMaintenance(turnId: retry, complete: true);
    });

    for (final (label, original, resumed) in <(String, MemoryRow, MemoryRow)>[
      ('explicit null kind', {'kind': null}, {'kind': null}),
      ('null kind to default', {'kind': null}, {'kind': 'fact'}),
      ('explicit keywords', {'keywords': ['笔记']}, {'keywords': ['笔记']}),
      ('original default keyword list', {'keywords': [fact]}, {}),
      ('resumed default keyword list', {}, {'keywords': [fact]}),
      ('original null keywords', {'keywords': null}, {}),
    ]) {
      test('a resumed creation keeps its original card with $label', () {
        say('reading', message);
        final input = {'source': 'reading', 'text': fact};
        final saved = call(extract(), 'first-save', 'remember', {...input, ...original});
        expect(saved.changedCardIds, hasLength(1));
        reopen();
        final retry = extract();
        final repeated = call(retry, 'second-save', 'remember', {...input, ...resumed});
        expect(repeated.applied, isTrue, reason: repeated.code);
        expect(repeated.changedCardIds, isEmpty);
        expect(store.cards().single['id'], saved.targetId);
        final different = call(retry, 'different-keywords', 'remember', {...input, 'keywords': ['日期']});
        expect(different.changedCardIds, hasLength(1));
        expect(store.cards(), hasLength(2));
      });
    }
  });

  test(
    'incomplete maintenance keeps user and screen events pending across dispatch failure and cold open',
    () {
      final firstRole = character('local:interrupted-first');
      final secondRole = character('local:interrupted-second');
      final first = sayAs('screen:host:first-pending', '第一位的看屏台词。', firstRole, role: 'assistant');
      final second = sayAs('second-pending', '第二位的旧原话。', secondRole);
      final claim = store.nextAgentMaintenance(
        kind: 'extract',
        offsetMinutes: 0,
        estimateTokens: (text) => text.length,
        forceTail: true,
      )!;
      final active = store.beginAgentMaintenance(
        kind: 'extract',
        claimId: claim['id']! as String,
        characterId: firstRole,
      );
      final request = store.reserveAgentMaintenanceRequest(
        turnId: active['id']! as String,
        provider: 'deepseek',
        model: 'deepseek-flash',
        inputTokens: 200,
        outputTokens: 20,
      )!;
      store.markRequestSent(request);
      store.finishRequest(request, terminal: 'error');
      store.finishAgentMaintenance(turnId: active['id']! as String, complete: false);
      final pending = database.select('SELECT state,reason FROM memory_events WHERE seq=?', [
        first['event_seq'],
      ]).single;
      expect(pending['state'], 'pending');
      expect(pending['reason'], isNull);
      expect(store.archive['cursor_seq'], 0);
      expect(
        database.select('SELECT state FROM memory_events WHERE seq=?', [second['event_seq']]).single['state'],
        'pending',
      );
      final edited = store.editMessage(id: second['id']! as String, expectedSourceRev: 1, text: '第二位真正修改后的新原话。');
      final retry = store.nextAgentMaintenance(
        kind: 'extract',
        offsetMinutes: 0,
        estimateTokens: (text) => text.length,
        forceTail: true,
      )!;
      final next = store.beginAgentMaintenance(
        kind: 'extract',
        claimId: retry['id']! as String,
        characterId: firstRole,
      );
      expect((next['sources'] as List).map((row) => (row as MemoryRow)['id']), [first['id']]);
      expect((next['sources'] as List).single, containsPair('source_rev', 1));
      final uncertain = store.reserveAgentMaintenanceRequest(
        turnId: next['id']! as String,
        provider: 'deepseek',
        model: 'deepseek-flash',
        inputTokens: 200,
        outputTokens: 20,
      )!;
      store.markRequestUncertain(uncertain);
      reopen();
      for (final source in [first, edited]) {
        expect(
          database.select('SELECT state,reason FROM memory_events WHERE seq=?', [source['event_seq']]).single,
          allOf(containsPair('state', 'pending'), containsPair('reason', null)),
        );
      }
      expect(
        database.select('SELECT state FROM memory_events WHERE seq=?', [second['event_seq']]).single['state'],
        'superseded',
      );
      final resumed = store.nextAgentMaintenance(
        kind: 'extract',
        offsetMinutes: 0,
        estimateTokens: (text) => text.length,
        forceTail: true,
      )!;
      expect(resumed['id'], isNot(retry['id']));
      expect(resumed['source_revisions'], {first['id']: 1, second['id']: 2});
      for (final role in [firstRole, secondRole]) {
        final resumedTurn = store.beginAgentMaintenance(
          kind: 'extract',
          claimId: resumed['id']! as String,
          characterId: role,
        );
        store.finishAgentMaintenance(turnId: resumedTurn['id']! as String, complete: true);
      }
      expect(
        store.messages().map((row) => row['extraction_state']),
        everyElement('done'),
      );
      expect(store.archive['cursor_seq'], edited['event_seq']);
      expect(store.requests().singleWhere((row) => row['id'] == uncertain)['terminal'], 'dispatch_unknown');
      expect(store.requests().singleWhere((row) => row['id'] == request)['terminal'], 'error');
      expect(store.messages().singleWhere((row) => row['id'] == first['id'])['text'], first['text']);
      expect(store.messages().singleWhere((row) => row['id'] == second['id'])['text'], edited['text']);
      expect(store.cards(), isEmpty);
    },
  );

  test('legacy seed without activity grants only three completed absence days before the first decay', () {
    now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
    final role = character('local:seed-without-activity');
    expect(
      store.importCompanionAffinity(
        characterId: role,
        sourceKind: 'phone',
        sourceId: 'phone-only',
        closeness: .105,
        observedAtMs: now,
        offsetMinutes: 0,
      ),
      isTrue,
    );
    expect(database.select('SELECT * FROM memory_affinity_days'), isEmpty);
    now = DateTime.utc(2026, 10, 4, 12).millisecondsSinceEpoch;
    store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
    expect(store.companionAffinity(characterId: role)!['score_milli'], 105000);
    expect(store.companionAffinity(characterId: role)!['settled_through_day'], '2026-10-03');
    now = DateTime.utc(2026, 10, 5, 12).millisecondsSinceEpoch;
    store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
    final afterFourth = store.companionAffinity(characterId: role)!;
    expect(afterFourth['score_milli'], 103000);
    expect(afterFourth['peak_milli'], 105000);
    expect(afterFourth['floor_milli'], 100000);
    expect(afterFourth['first_met_ms'], isNull);
    expect(database.select('SELECT * FROM memory_affinity_days'), isEmpty);
    store.settleCompanionAffinity(nowMs: now, offsetMinutes: 0);
    expect(store.companionAffinity(characterId: role), afterFourth);
  });
}
