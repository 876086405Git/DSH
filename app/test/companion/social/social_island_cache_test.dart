import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _island = SocialIsland(serialNo: 42, dna: WhaleIslandDna.defaultPreview, handle: 'whale');
const _me = SocialCard(fishId: 'me', fishName: '小蓝', ownerAlias: '岛主', island: _island);
const _peer = SocialCard(fishId: 'peer', fishName: '小鲸', ownerAlias: '屋主', island: _island);
const _pending = SocialCard(fishId: 'pending', fishName: '小鱼', ownerAlias: '访客', island: _island);
const _wire = <String, dynamic>{
  'updatedAtMs': 7,
  'signature': 'stored signature',
  'whaleIsland': {'workerSignature': 'stored island signature'},
};
final _at = DateTime(2026, 12, 9, 10);

Map<String, Object?> _legacyCard(SocialCard card) => {
  'fishId': card.fishId,
  'fishName': card.fishName,
  'ownerAlias': card.ownerAlias,
  'publicPersona': '',
  'tags': <String>[],
  'greetingLine': '',
  'githubLogin': null,
  'island': {'serialNo': 42, 'dna': WhaleIslandDna.defaultPreview.toJson(), 'handle': 'whale'},
};

void main() {
  late Directory root;
  late SocialStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('social-island-cache-');
    store = SocialStore.open(root.path);
  });
  tearDown(() {
    store.close();
    root.deleteSync(recursive: true);
  });

  void saveCards() {
    store.savePublished(_me, _wire);
    store.saveDraft(_me);
    store.addNeighbor(_peer, _wire, _at);
    store.stagePair(_pending, _wire, _at, Uint8List.fromList([1]), token: 'code');
    store.receivePostcard(
      VisitPostcard(
        id: 'letter',
        kind: PostcardKind.received,
        guest: _peer,
        host: _me,
        at: _at,
        report: '在门口喝了茶。',
        guestGift: '茶',
        hostGift: '石子',
        transcript: const [VisitLine(VisitSpeaker.host, '下次见。')],
      ),
    );
    store.keepPostcard(store.snapshot(_at).postcards.single.id);
  }

  test('reopening a pre-binding database hides old stamps without losing cards or journal', () {
    saveCards();
    store.close();
    final legacy = sqlite3.open('${root.path}/social.sqlite');
    try {
      final me = jsonEncode(_legacyCard(_me));
      final peer = jsonEncode(_legacyCard(_peer));
      legacy.execute('UPDATE settings SET card=?,draft=?', [me, me]);
      legacy.execute('UPDATE journal_home SET card=?', [me]);
      legacy.execute('UPDATE neighbors SET card=?', [peer]);
      legacy.execute('UPDATE pending_pairs SET card=?', [jsonEncode(_legacyCard(_pending))]);
      final postcard = jsonDecode(legacy.select('SELECT data FROM postcards').single['data'] as String) as Map;
      postcard['guest'] = _legacyCard(_peer);
      postcard['host'] = _legacyCard(_me);
      legacy.execute('UPDATE postcards SET data=?', [jsonEncode(postcard)]);
    } finally {
      legacy.close();
    }
    store = SocialStore.open(root.path);

    final state = store.snapshot(_at);
    expect(state.card!.fishName, '小蓝');
    expect(state.card!.island, isNull);
    expect(state.draft!.island, isNull);
    expect(state.neighbors.single.card.island, isNull);
    final waiting = state.pendingPairs.single;
    expect(waiting.card.fishName, _pending.fishName);
    expect(waiting.card.island, isNull);
    expect(store.journalHost!.island, isNull);
    final letter = state.postcards.single;
    expect(letter.guest.island, isNull);
    expect(letter.host.island, isNull);
    expect(letter.kept, isTrue);
    expect(letter.report, '在门口喝了茶。');
    expect(letter.guestGift, '茶');
    expect(letter.hostGift, '石子');
    expect(letter.transcript.single.text, '下次见。');
    expect(store.ownWire, _wire);
    expect(store.neighborWire('peer'), _wire);

    // Editing or republishing an old projection must not re-authorize its stamp.
    expect(store.confirmStagedPair(waiting.card, _wire, token: 'code', now: _at), isTrue);
    store.saveDraft(state.draft!);
    store.savePublished(state.card!, _wire);
    store.close();
    store = SocialStore.open(root.path);
    final reopened = store.snapshot(_at);
    expect(reopened.card!.island, isNull);
    expect(reopened.neighbors.singleWhere((neighbor) => neighbor.card.fishId == _pending.fishId).card.island, isNull);
    expect(store.neighborWire(_pending.fishId), _wire);
    expect(store.journalHost!.island, isNull);
  });

  test('newly verified bound stamps survive every stored card projection and reopening', () {
    saveCards();
    store.close();
    store = SocialStore.open(root.path);
    final state = store.snapshot(_at);
    final cards = [
      state.card!,
      state.draft!,
      state.neighbors.single.card,
      state.pendingPairs.single.card,
      store.journalHost!,
      state.postcards.single.guest,
      state.postcards.single.host,
    ];
    for (final card in cards) {
      expect(card.island!.serialNo, 42);
      expect(card.island!.dna.dnaHash, WhaleIslandDna.defaultPreview.dnaHash);
    }
  });
}
