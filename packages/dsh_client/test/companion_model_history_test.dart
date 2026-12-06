import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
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
    store = CompanionMemoryStore(
      sqlite3.openInMemory(),
      nowMilliseconds: () => 1796140800000,
      createId: () => 'history-${++serial}',
    );
    character = store.ensureCompanionCharacter(sourceKey: 'local:history')['id']! as String;
  });
  tearDown(() => store.close());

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
