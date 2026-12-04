import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  test('screen log reads exact host and role history with only the unbound room cutoff', () {
    var serial = 0;
    final store = CompanionMemoryStore(
      sqlite3.openInMemory(),
      nowMilliseconds: () => 1000,
      createId: () => 'screen-log-${++serial}',
    );
    addTearDown(store.close);
    final role =
        store.ensureCompanionCharacter(sourceKey: 'local:room')['id']!
            as String;
    final other =
        store.ensureCompanionCharacter(sourceKey: 'local:other')['id']!
            as String;
    final oldPhone = store.lightSessionId;
    MemoryRow say(
      String id,
      String phone, {
      String? character,
      String speaker = 'assistant',
    }) => store.submitMessage(
      id: id,
      sessionId: phone,
      role: speaker,
      text: id,
      saidAtUtc: 1000 + serial,
      offsetMinutes: 0,
      characterId: character,
    );
    say('screen:host:old-phone', oldPhone, character: role);
    for (var i = 0; i < 9; i++) {
      say('screen:host:older-$i', oldPhone, character: role);
    }
    say('screen::old-phone', oldPhone, character: role);
    say('screen:host:legacy-role', oldPhone);
    final phone = store.startLightConversation();
    final beforeRestart = say('screen::before-restart', phone, character: role);
    say('screen:host:current-phone', phone, character: role);
    say('screen:host:part:foreign', phone, character: role);
    say('screen:host:other-role', phone, character: other);
    say('screen:host:not-assistant', phone, character: role, speaker: 'user');
    say('ordinary-assistant', phone, character: role);
    say('screen::after-restart', phone, character: role);
    say('screen::nested:foreign', phone, character: role);
    say('screen:host:', phone, character: role);
    say('screen::', phone, character: role);
    // Colons belong to the host until the final separator. LIKE metacharacters
    // and a Unicode supplementary character must remain literal session text.
    const specialHost = 'host:part%_🪼';
    say('screen:$specialHost:exact', oldPhone, character: role);
    say('screen:host:partXY🪼:wildcard-lookalike', phone, character: role);
    say('screen:$specialHost:sub:foreign', phone, character: role);
    say('screen::legacy-role-current', phone);
    final removed = say(
      'deleted-user',
      phone,
      character: role,
      speaker: 'user',
    );
    store.deleteMessage(
      id: removed['id']! as String,
      expectedSourceRev: removed['source_rev']! as int,
    );
    expect(store.modelMessages(sessionId: phone, characterId: role), isEmpty);

    List<String> ids(String host, String? character, {int after = 0}) => [
      for (final row in store.screenMessagesForLog(
        hostSessionId: host,
        phoneSessionId: phone,
        characterId: character,
        phoneAfterSeq: after,
      ))
        row['id']! as String,
    ];
    expect(ids('host', role, after: beforeRestart['first_seq']! as int), [
      'screen:host:old-phone',
      for (var i = 0; i < 9; i++) 'screen:host:older-$i',
      'screen:host:current-phone',
      'screen::after-restart',
    ]);
    expect(ids('host:part', role, after: beforeRestart['first_seq']! as int), [
      'screen:host:part:foreign',
      'screen::after-restart',
    ]);
    expect(ids(specialHost, role, after: beforeRestart['first_seq']! as int), [
      'screen::after-restart',
      'screen:$specialHost:exact',
    ]);
    expect(ids('host', null), [
      'screen:host:legacy-role',
      'screen::legacy-role-current',
    ]);
    expect(ids('host', other), ['screen:host:other-role']);
    expect(ids('', role, after: beforeRestart['first_seq']! as int), [
      'screen::after-restart',
    ]);
    expect(
      store.messages().any((row) => row['id'] == 'screen::before-restart'),
      isTrue,
    );
  });

  group('first binding screen segment', () {
    late CompanionMemoryStore store;
    late String character;
    late String phone;
    var serial = 0;
    const at = 4000000;

    MemoryRow say(
      String id, {
      String role = 'assistant',
      String? sessionId,
      String? asCharacter,
      bool legacy = false,
      String scope = 'real',
      int saidAt = at,
    }) => store.submitMessage(
      id: id,
      sessionId: sessionId ?? phone,
      characterId: legacy ? null : asCharacter ?? character,
      role: role,
      scope: scope,
      text: id,
      saidAtUtc: saidAt,
      offsetMinutes: 0,
    );

    List<MemoryRow> before(MemoryRow source) => store.unboundScreenMessagesBefore(
      sessionId: source['session_id']! as String,
      characterId: source['character_id'] as String?,
      beforeSeq: source['first_seq']! as int,
      saidAtUtc: source['said_at_utc']! as int,
    );
    List<Object?> ids(List<MemoryRow> rows) => [for (final row in rows) row['id']];

    setUp(() {
      serial = 0;
      store = CompanionMemoryStore(
        sqlite3.openInMemory(),
        nowMilliseconds: () => at,
        createId: () => 'first-screen-${++serial}',
      );
      character = store.ensureCompanionCharacter(sourceKey: 'local:first-screen')['id']! as String;
      phone = store.lightSessionId;
    });
    tearDown(() => store.close());

    test('scopes before finding a boundary, regardless of the boundary time', () {
      final other = store.ensureCompanionCharacter(sourceKey: 'local:other')['id']! as String;
      say('screen::before-boundary');
      // Case-sensitive startsWith: this is ordinary speech, even in the future.
      say('Screen::ordinary-boundary', saidAt: at + 1);
      say('screen::kept');
      say('foreign-role', role: 'user', asCharacter: other);
      say('screen::foreign-role', asCharacter: other);
      say('foreign-phone', role: 'user', sessionId: 'light:other');
      say('screen::foreign-phone', sessionId: 'light:other');
      say('fiction', role: 'user', scope: 'story');
      say('screen::fiction', scope: 'story');
      say('legacy', role: 'user', legacy: true);
      final source = say('first-user', role: 'user');
      expect(ids(before(source)), ['screen::kept']);
      say('later-ordinary');
      say('screen::after-source');
      expect(ids(before(source)), ['screen::kept']);

      say('screen::before-bound-host');
      say('screen:host:boundary', saidAt: at - 1800001);
      // A Host session named ':nested' writes screen::nested:<id>; only a
      // single nonempty segment after screen:: is this phone's own line.
      say('screen::nested:suffix');
      say('screen::');
      say('screen::after-colon-host');
      final second = say('second-user', role: 'user');
      expect(ids(before(second)), ['screen::after-colon-host']);

      say('screen::before-user-boundary');
      say('screen::not-assistant', role: 'user', saidAt: at + 1);
      expect(before(say('third-user', role: 'user')), isEmpty);
    });

    test('keeps the latest screen segment across an idle gap or a wall clock rollback', () {
      say('screen::previous-conversation');
      say('previous-user', role: 'user');
      say('screen::before-idle', saidAt: at - 1800001);
      say('screen::before-clock-rollback', saidAt: at + 60000);
      final source = say('first-host-user', role: 'user');
      final rows = before(source);
      expect(ids(rows), ['screen::before-idle', 'screen::before-clock-rollback']);
      expect(rows.map((row) => row['said_at_utc']), [at - 1800001, at + 60000]);
      expect(before(say('next-user', role: 'user')), isEmpty,
          reason: 'the new conversation does not replay the earlier unbound segment');
    });

    test('takes the latest eight by saved sequence when speaking times disagree', () {
      say('screen::latest-first');
      say('screen::expired', saidAt: at - 1800001);
      say('screen::future', saidAt: at + 1);
      for (var i = 0; i < 8; i++) {
        // Newer sequence does not imply newer speaking time.
        say('screen::earlier-$i', saidAt: at - (i + 1) * 1000);
      }
      say('screen::tie-first', saidAt: at - 1000);
      say('screen::tie-second', saidAt: at - 1000);
      final source = say('user', role: 'user');
      expect(ids(before(source)), [
        'screen::earlier-2',
        'screen::earlier-3',
        'screen::earlier-4',
        'screen::earlier-5',
        'screen::earlier-6',
        'screen::earlier-7',
        'screen::tie-first',
        'screen::tie-second',
      ]);
    });

    test('keeps the history cutoff, current event fields and role validation', () {
      final deleted = say('old-user', role: 'user');
      say('screen::before-cutoff');
      store.deleteMessage(id: deleted['id']! as String, expectedSourceRev: deleted['source_rev']! as int);
      final edge = say('screen::thirty-minutes', saidAt: at - 1800000);
      say('screen::now');
      store.editMessage(
        id: edge['id']! as String,
        expectedSourceRev: edge['source_rev']! as int,
        text: 'Corrected screen wording.',
      );
      store.setScreenMemoryEnabled(false);
      final source = say('new-user', role: 'user');
      final rows = before(source);
      expect(ids(rows), ['screen::thirty-minutes', 'screen::now']);
      expect(rows.first['source_rev'], 2);
      expect(rows.first['text'], 'Corrected screen wording.');
      expect(rows.every((row) => row['extraction_reason'] == 'screen_memory_disabled'), isTrue);
      expect(
        rows,
        store
            .modelMessages(sessionId: phone, characterId: character)
            .where((row) => row['role'] == 'assistant')
            .toList(),
      );

      say('screen::legacy', legacy: true);
      expect(before(say('legacy-user', role: 'user', legacy: true)), isEmpty);
      expect(
        () => store.unboundScreenMessagesBefore(
          sessionId: phone,
          characterId: 'unknown-character',
          beforeSeq: source['first_seq']! as int,
          saidAtUtc: at,
        ),
        throwsA(isA<DshRemoteException>()),
      );
    });
  });
}
