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
    say('reply', '还没结束，我接着看下一集。', role: 'user');
    final turn = begin(claim(), role: character);
    final sources = (turn['sources'] as List).cast<MemoryRow>();
    expect(sources.map((row) => row['id']), ['screen:host:before', 'reply']);
    expect(sources.map((row) => row['role']), ['assistant', 'user']);
    final result = write(turn, 'with-reply', 'remember', {
      'sources': ['screen:host:before', 'reply'],
      'collection': 'our_story',
      'kind': 'episode',
      'text': '我们一起看完一集，他又接着看下一集。',
    });
    expect(result.applied, isTrue);
    final proof = (store.cards().single['evidence'] as List).cast<MemoryRow>();
    expect(
      proof.map((row) => row['message_id']),
      unorderedEquals(['screen:host:before', 'reply']),
    );
    expect(proof.map((row) => row['support_group']).toSet(), hasLength(1));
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
      say('another-session', '好。', role: 'user', session: 'light:new');
      final newSession = begin(claim(), role: character);
      expect(
        (newSession['sources'] as List).map((row) => (row as MemoryRow)['id']),
        ['another-session'],
      );
      store.finishAgentMaintenance(
        turnId: newSession['id']! as String,
        complete: true,
      );
      character =
          store.ensureCompanionCharacter(sourceKey: 'local:other')['id']!
              as String;
      say('other-role', '好。', role: 'user');
      final otherRole = begin(claim(), role: character);
      expect(
        (otherRole['sources'] as List).map((row) => (row as MemoryRow)['id']),
        ['other-role'],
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
    test('turning off after ${committed ? 'a tool commit' : 'dispatch'} consumes only the served mixed scope', () {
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
      expect(rows['served-user']!['extraction_state'], 'skipped');
      expect(rows['served-user']!['extraction_reason'], 'maintenance_incomplete');
      expect(rows['unserved-user']!['extraction_state'], 'pending');
      expect(store.cards().map((row) => row['id']), committed ? [savedCard] : isEmpty);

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
