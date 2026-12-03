import 'dart:io';

import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory directory;
  late Database database;
  late CompanionMemoryStore store;
  late String character;
  var now = 0, serial = 0;

  void open({bool screenMemoryEnabled = true}) {
    database = sqlite3.open('${directory.path}/memory.sqlite');
    store = CompanionMemoryStore(
      database,
      nowMilliseconds: () => now,
      createId: () => 'memory-${++serial}',
      screenMemoryEnabled: screenMemoryEnabled,
    );
  }

  MemoryRow say(
    String id,
    String text, {
    String role = 'assistant',
    String session = 'light:screen',
    int offset = 480,
  }) => store.submitMessage(
    id: id,
    sessionId: session,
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
