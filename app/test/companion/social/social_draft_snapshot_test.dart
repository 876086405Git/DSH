import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _me = SocialCard(fishId: 'me', fishName: '小蓝', ownerAlias: '屋主', tags: ['茶']);
const _peer = SocialCard(fishId: 'peer', fishName: '小鲸', ownerAlias: '邻居');
final _at = DateTime(2026, 12, 9, 12);

void main() {
  late Directory dir;
  late SocialStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('social-draft-');
    store = SocialStore.open(dir.path);
  });
  tearDown(() {
    store.close();
    dir.deleteSync(recursive: true);
  });

  test('a receipt, read mark and new day preserve the draft being edited on the porch', () {
    store.bindIdentity(_me.fishId);
    store.saveDraft(_me);
    final original = store.snapshot(_at).draft!;
    final edited = original.copyWith(ownerAlias: '我改的名字');
    store.issueInvite('token', _at.add(SocialStore.inviteLifetime));
    store.redeemInvite('token', _peer, {'updatedAtMs': 1}, _at, Uint8List(1), rejection: (_) => Uint8List(1));
    expect(store.snapshot(_at).draft, same(original));
    expect(
      store.receivePostcard(
        VisitPostcard(
          id: 'tea',
          kind: PostcardKind.received,
          guest: _peer,
          host: _me,
          at: _at,
          report: '喝了茶。',
          guestGift: '茶',
          hostGift: '贝壳',
          transcript: const [],
        ),
      ),
      isTrue,
    );
    final received = store.snapshot(_at);
    expect(received.draft, same(original));
    store.markRead(received.postcards.single.id);
    final nextDay = store.snapshot(_at.add(const Duration(days: 1)));
    expect(nextDay.postcards.single.read, isTrue);
    expect(identical(nextDay.draft, original) ? edited : nextDay.draft, same(edited));
    expect(() => original.tags.add('修改缓存'), throwsUnsupportedError);
  });

  test('each saved redraft replaces the object even when another handle saves equal fields', () {
    store.saveDraft(_me);
    final original = store.snapshot(_at).draft!;
    final before = store.revision;
    final writer = SocialStore.open(dir.path);
    try {
      writer.saveDraft(_me);
    } finally {
      writer.close();
    }
    expect(store.revision, greaterThan(before));
    final replacement = store.snapshot(_at).draft!;
    expect(replacement, isNot(same(original)));
    expect(replacement.ownerAlias, original.ownerAlias);
    expect(replacement.localDraftGeneration, original.localDraftGeneration);
    expect(store.snapshot(_at).draft, same(replacement));
  });

  test('a legacy draft keeps its identity when a replacement transaction rolls back', () {
    store.saveDraft(_me);
    final db = sqlite3.open('${dir.path}/social.sqlite');
    try {
      final encoded = db.select('SELECT draft FROM settings').single['draft'] as String;
      final oldFormat = jsonDecode(encoded) as Map<String, dynamic>;
      oldFormat.remove('draftVersion');
      db.execute('UPDATE settings SET draft=?', [jsonEncode(oldFormat)]);
      final legacy = store.snapshot(_at).draft!;
      final before = store.revision;
      db.execute('''CREATE TRIGGER fail_draft BEFORE UPDATE OF needs_draft ON roster
        BEGIN SELECT RAISE(ABORT, 'interrupted'); END''');
      expect(() => store.saveDraft(_me), throwsA(isA<SqliteException>()));
      expect(store.revision, before);
      expect(store.snapshot(_at).draft, same(legacy));
      db.execute('DROP TRIGGER fail_draft');
      store.saveDraft(_me);
      expect(store.snapshot(_at).draft, isNot(same(legacy)));
    } finally {
      db.close();
    }
  });

  test('reopening restores a draft, publishing and changing companions clear it', () {
    store.bindIdentity(_me.fishId);
    store.reconcileRoster('first');
    store.saveDraft(_me);
    final original = store.snapshot(_at).draft!;
    store.close();
    store = SocialStore.open(dir.path);
    final restored = store.snapshot(_at).draft!;
    expect(restored.tags, original.tags);
    expect(restored, isNot(same(original)));
    expect(store.snapshot(_at).draft, same(restored));
    store.savePublished(_me, {'updatedAtMs': 1});
    expect(store.snapshot(_at).draft, isNull);
    store.saveDraft(_me);
    expect(store.snapshot(_at).draft, isNot(same(restored)));
    expect(store.reconcileRoster('second'), isTrue);
    expect(store.snapshot(_at).draft, isNull);
    store.close();
    store = SocialStore.open(dir.path);
    expect(store.snapshot(_at).draft, isNull);
  });
}
