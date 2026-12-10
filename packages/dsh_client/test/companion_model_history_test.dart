import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Database database;
  late CompanionMemoryStore store;
  late String character;
  var serial = 0;
  const session = 'light:history';

  MemoryRow say(
    String id, {
    String role = 'assistant',
    String sessionId = session,
    String? asCharacter,
    bool legacy = false,
    String scope = 'real',
  }) => store.submitMessage(
    id: id,
    sessionId: sessionId,
    text: id,
    role: role,
    scope: scope,
    saidAtUtc: 1796140800000,
    offsetMinutes: 0,
    characterId: legacy ? null : asCharacter ?? character,
  );

  List<MemoryRow> history({int limit = 24, int screenLimit = 8}) =>
      store.modelMessages(sessionId: session, characterId: character, limit: limit, screenLimit: screenLimit);

  List<Object?> ids(Iterable<MemoryRow> rows) => [for (final row in rows) row['id']];

  setUp(() {
    serial = 0;
    database = sqlite3.openInMemory();
    store = CompanionMemoryStore(
      database,
      nowMilliseconds: () => 1796140800000,
      createId: () => 'history-${++serial}',
    );
    character = store.ensureCompanionCharacter(sourceKey: 'local:history')['id']! as String;
  });
  tearDown(() => store.close());

  test('older invisible screen originals do not consume model or Host history slots', () {
    MemoryRow add(String id, String text, {String role = 'assistant'}) => store.submitMessage(id: id,
        sessionId: session, characterId: character, role: role, text: text, saidAtUtc: 1796140800000, offsetMinutes: 0);
    const blank = '\u200b\u2060', visible = '❤️ می‌خوانم';
    add('screen:user:legacy', blank, role: 'user');
    add('screen::visible', visible);
    for (var i = 0; i < 10; i++) {
      add('screen::blank-$i', blank);
    }
    final after = add('user::after', '继续。', role: 'user');
    final before = after['first_seq']! as int;
    expect(ids(history(limit: 2, screenLimit: 1)), ['screen:user:legacy', 'screen::visible', 'user::after']);
    expect(ids(store.modelMessages(sessionId: session, characterId: character, idPrefix: 'screen::', limit: 1)),
        ['screen::visible']);
    expect(ids(store.unboundScreenMessagesBefore(sessionId: session, characterId: character, beforeSeq: before,
        saidAtUtc: 1796140800000)), ['screen::visible']);
    expect(store.screenLineTextForDelivery('screen::blank-9', archiveId: store.archiveId), isNull);
    expect(store.screenLineTextForDelivery('screen::visible', archiveId: store.archiveId), visible);
    expect(store.messages(), hasLength(13));
    store.editMessage(id: 'screen::blank-9', expectedSourceRev: 1, text: '灯亮了。');
    expect(ids(history(limit: 2, screenLimit: 1)), ['screen:user:legacy', 'screen::blank-9', 'user::after']);
  });

  test('a damaged screen text cell does not hide healthy conversation history', () {
    say('user-before', role: 'user');
    say('screen::old');
    say('screen::visible');
    database.execute("UPDATE memory_messages SET text=X'ff00' WHERE id='screen::old'");
    expect(ids(history(limit: 8, screenLimit: 8)), ['user-before', 'screen::visible']);
  });

  test('direction-only edits leave room for earlier spoken screen history', () {
    const marks = ['【AcTiOn：nod】', '[表情:开心]\u2060', '[动[emotion:calm]作:点头]'];
    final user = say('user::before', role: 'user');
    store.editMessage(id: user['id']! as String, expectedSourceRev: 1, text: marks.first);
    for (var i = 0; i < 16; i++) {
      final id = 'screen::lamp-$i';
      say(id);
      if (i >= 8) {
        store.editMessage(id: id, expectedSourceRev: 1, text: marks[i % marks.length]);
      }
    }
    final after = say('user::after', role: 'user');
    final before = after['first_seq']! as int;
    final spoken = [for (var i = 0; i < 8; i++) 'screen::lamp-$i'];
    expect(ids(history(limit: 2)), ['user::before', ...spoken, 'user::after']);
    expect(ids(store.unboundScreenMessagesBefore(
      sessionId: session, characterId: character, beforeSeq: before, saidAtUtc: 1796140800000,
    )), spoken);
    expect(store.screenLineTextForDelivery('screen::lamp-15', archiveId: store.archiveId), isNull);
    expect(store.messages().singleWhere((row) => row['id'] == 'screen::lamp-15')['text'], marks.first);
    expect(history(limit: 2).first['text'], marks.first);
    store.editMessage(id: 'screen::lamp-15', expectedSourceRev: 2, text: '【表情:开心】灯又亮了。');
    expect(ids(history()).where((id) => spoken.contains(id) || id == 'screen::lamp-15'),
        [...spoken.skip(1), 'screen::lamp-15']);
  });

  for (final reader in ['model history', 'first Host input', 'late delivery']) {
    test('a mixed screen correction sends its displayed words through $reader', () {
      const raw = '【动作：点头】栈桥[表情:开心]边的灯。', spoken = '栈桥边的灯。';
      const id = 'screen::lantern', literal = '字面上写着[动作:旋转]。';
      say('user::first', role: 'user');
      store.editMessage(id: 'user::first', expectedSourceRev: 1, text: literal);
      say('reply::first');
      store.editMessage(id: 'reply::first', expectedSourceRev: 1, text: raw);
      say(id);
      store.editMessage(id: id, expectedSourceRev: 1, text: raw);
      final after = say('user::after', role: 'user');

      final words = switch (reader) {
        'model history' => history().singleWhere((row) => row['id'] == id)['text'],
        'first Host input' => store.unboundScreenMessagesBefore(
          sessionId: session, characterId: character, beforeSeq: after['first_seq']! as int, saidAtUtc: 1796140800000,
        ).single['text'],
        _ => store.screenLineTextForDelivery(id, archiveId: store.archiveId),
      };
      expect(words, spoken);
      final original = store.messages().singleWhere((row) => row['id'] == id);
      expect([original['text'], original['source_rev']], [raw, 2]);
      expect(history().singleWhere((row) => row['id'] == 'user::first')['text'], literal);
      expect(history().singleWhere((row) => row['id'] == 'reply::first')['text'], raw);

      store.editMessage(id: id, expectedSourceRev: 2, text: '【动作:点头】');
      expect(store.screenLineTextForDelivery(id, archiveId: store.archiveId), isNull);
      expect(ids(history()), isNot(contains(id)));
    });
  }

  test('model history keeps a real exchange after twenty-two screen lines', () {
    say('user-before', role: 'user');
    say('reply-before');
    for (var i = 0; i < 22; i++) {
      say('screen:light:$i');
    }
    say('user-current', role: 'user');
    expect(ids(history()), [
      'user-before',
      'reply-before',
      for (var i = 14; i < 22; i++) 'screen:light:$i',
      'user-current',
    ]);
    // Existing readers retain their ordinary total LIMIT and prefix semantics.
    final unchanged = store.modelMessages(sessionId: session, characterId: character, limit: 24);
    expect(unchanged, hasLength(24));
    expect(ids(unchanged), isNot(contains('user-before')));
    expect(ids(store.modelMessages(sessionId: session, characterId: character, limit: 8, idPrefix: 'screen:')), [
      for (var i = 14; i < 22; i++) 'screen:light:$i',
    ]);
    expect(store.messages(sessionId: session), hasLength(25));
  });

  for (final oldScreen in [false, true]) {
    test('chat history skips unrelated rows when reading screen speech (old screen: $oldScreen)', () {
      if (oldScreen) say('screen::first');
      var count = 0;
      void addChat(int lines) {
        for (var i = 0; i < lines; i++) {
          say('ordinary-${count++}', role: i.isEven ? 'user' : 'assistant');
        }
      }

      int pageReads() =>
          database.status(StatusParameter.cacheHit).current + database.status(StatusParameter.cacheMiss).current;
      int measure() {
        final before = pageReads();
        final rows = history(limit: 4);
        final reads = pageReads() - before;
        expect(ids(rows), [if (oldScreen) 'screen::first', for (var i = count - 4; i < count; i++) 'ordinary-$i']);
        return reads;
      }

      addChat(32);
      final short = measure();
      addChat(512);
      expect(measure(), lessThanOrEqualTo(short * 2));
    });
  }

  test('bound screen replay finds the same Unicode host line as the room log', () {
    const host = '屋🚀_%';
    const line = 'screen:$host:11111111-1111-4111-8111-111111111111';
    say(line, sessionId: 'light:previous');
    say('screen:屋🚀X%:22222222-2222-4222-8222-222222222222');
    say('screen:屋🚀_Z:33333333-3333-4333-8333-333333333333');
    final log = store.screenMessagesForLog(
      hostSessionId: host, phoneSessionId: session, characterId: character,
    );
    expect(ids(log), [line]);
    expect(ids(store.modelMessages(characterId: character, idPrefix: 'screen:$host:')), [line]);
  });

  test('room screen log reads only matching bound lines and recent unbound lines', () {
    final other = store.ensureCompanionCharacter(sourceKey: 'local:other')['id']! as String;
    say('screen:room:bound', sessionId: 'light:old', scope: 'story');
    var count = 0;
    int readAfter(int groups) {
      for (var i = 0; i < groups; i++) {
        count++;
        say('chat-$count');
        say('screen:other:$count');
        say('screen:room:$count', asCharacter: other);
        say('screen::previous-$count', sessionId: 'light:old');
        say('screen::before-$count');
      }
      final cutoff = say('cutoff-$count')['first_seq']! as int;
      final latest = 'screen::current-$count';
      say(latest);
      int pages() => database.status(StatusParameter.cacheHit).current + database.status(StatusParameter.cacheMiss).current;
      final before = pages();
      final rows = store.screenMessagesForLog(
        hostSessionId: 'room', phoneSessionId: session, characterId: character, phoneAfterSeq: cutoff,
      );
      final reads = pages() - before;
      expect(ids(rows), ['screen:room:bound', latest]);
      return reads;
    }

    final small = readAfter(16);
    expect(readAfter(256), lessThanOrEqualTo(small * 2));
  });

  test('model history bounds each allowance and restores their original order', () {
    for (var i = 0; i < 30; i++) {
      say('ordinary:$i', role: i.isEven ? 'user' : 'assistant');
      say('screen:light:$i');
    }
    final rows = history();
    expect(rows, hasLength(32));
    expect(ids(rows.where((row) => (row['id']! as String).startsWith('ordinary:'))), [
      for (var i = 6; i < 30; i++) 'ordinary:$i',
    ]);
    expect(ids(rows.where((row) => (row['id']! as String).startsWith('screen:'))), [
      for (var i = 22; i < 30; i++) 'screen:light:$i',
    ]);
    final sequences = [for (final row in rows) row['first_seq']! as int];
    expect(sequences, orderedEquals([...sequences]..sort()));
    expect(store.messages(sessionId: session), hasLength(60));
  });

  test('model history scopes role, conversation and reality before both limits', () {
    say('own-user', role: 'user');
    say('own-reply');
    say('screen:own');
    final other = store.ensureCompanionCharacter(sourceKey: 'local:other')['id']! as String;
    for (var i = 0; i < 20; i++) {
      say('other-user:$i', role: 'user', asCharacter: other);
      say('screen:other:$i', asCharacter: other);
      say('other-session:$i', role: 'user', sessionId: 'light:other');
      say('screen:other-session:$i', sessionId: 'light:other');
      say('fiction:$i', role: 'user', scope: 'story');
      say('screen:fiction:$i', scope: 'story');
    }
    say('legacy-user', role: 'user', legacy: true);
    say('screen:legacy', legacy: true);
    expect(ids(history(limit: 2, screenLimit: 1)), ['own-user', 'own-reply', 'screen:own']);
    expect(ids(store.modelMessages(sessionId: session, characterId: null, limit: 24, screenLimit: 8)), ['legacy-user']);
  });

  test('the recent screen window skips old speech and other characters before reading', () {
    const after = 1796140800000;
    final other = store.ensureCompanionCharacter(sourceKey: 'other')['id']! as String;
    void add(String id, int at, String owner, {String role = 'assistant'}) {
      store.submitMessage(
        id: id,
        sessionId: session,
        characterId: owner,
        role: role,
        text: id,
        saidAtUtc: at,
        offsetMinutes: 0,
      );
    }

    add('screen::newer', after + 1000, character);
    add('screen::boundary', after, character);
    // The generic prefix reader also serves matching user rows.
    add('screen::user', after, character, role: 'user');
    int pages() =>
        database.status(StatusParameter.cacheHit).current + database.status(StatusParameter.cacheMiss).current;
    int measure() {
      final before = pages();
      final rows = store.modelMessages(
        sessionId: session,
        characterId: character,
        idPrefix: 'screen:',
        sinceUtcMs: after,
      );
      final reads = pages() - before;
      expect(ids(rows), ['screen::newer', 'screen::boundary', 'screen::user']);
      return reads;
    }

    var count = 0;
    void grow(int n) {
      while (count < n) {
        final i = count++;
        add('screen::stale-$i', after - 1, character);
        add('screen::other-$i', after + 1, other);
        add('chat-$i', after + 1, character);
      }
    }

    grow(32);
    final short = measure();
    grow(512);
    expect(measure(), lessThanOrEqualTo(short * 2));
  });

  test('model history applies the explicit forgetting cutoff to both allowances', () {
    final old = say('old-user', role: 'user');
    say('screen:old');
    store.deleteMessage(id: old['id']! as String, expectedSourceRev: old['source_rev']! as int);
    say('new-user', role: 'user');
    say('screen:new');
    expect(ids(history()), ['new-user', 'screen:new']);
    expect(ids(store.messages(sessionId: session)), contains('screen:old'));
  });
}
