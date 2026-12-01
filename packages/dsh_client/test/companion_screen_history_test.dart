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
}
