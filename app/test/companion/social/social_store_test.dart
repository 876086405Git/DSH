import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _me = SocialCard(fishId: 'me', fishName: '小蓝', ownerAlias: '岛主');
const _friend = SocialCard(fishId: 'friend', fishName: '小鲸', ownerAlias: '屋主');
final _at = DateTime(2026, 12, 9, 10);
final _frame = Uint8List.fromList([1, 2, 3]);
final _wire = <String, dynamic>{'updatedAtMs': 7, 'signature': 'example'};
Uint8List _rejection(SocialFailure failure) => Uint8List.fromList([failure.index]);

VisitPostcard _post(String id, {bool sent = false, DateTime? at, SocialCard peer = _friend}) => VisitPostcard(
  id: id,
  kind: sent ? PostcardKind.sent : PostcardKind.received,
  guest: sent ? _me : peer,
  host: sent ? peer : _me,
  at: at ?? _at,
  report: '在门口喝了茶。',
  guestGift: '茶',
  hostGift: '石子',
  transcript: const [VisitLine(VisitSpeaker.host, '下次见。')],
  read: sent,
);

Matcher _failure(SocialFailure failure) => throwsA(isA<SocialException>().having((e) => e.failure, 'failure', failure));

void main() {
  late Directory root;
  late SocialStore store;
  void reopen() {
    store.close();
    store = SocialStore.open(root.path);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('social-store-');
    store = SocialStore.open(root.path);
  });
  tearDown(() {
    store.close();
    root.deleteSync(recursive: true);
  });

  test('draft, settings, verified island and outstanding visibility survive reopening', () {
    const preview = SocialCard(
      fishId: 'me',
      fishName: '鲸鱼',
      ownerAlias: '',
      githubLogin: 'whale',
      island: SocialIsland(serialNo: 42, dna: WhaleIslandDna.defaultPreview, handle: 'whale'),
    );
    store.saveDraft(preview);
    reopen();
    expect(store.snapshot(_at).draft!.island!.dna.dnaHash, WhaleIslandDna.defaultPreview.dnaHash);
    store.savePublished(preview, _wire);
    final publish = store.pendingHosting!;
    store.setHidden(true);
    final hide = store.pendingHosting!;
    store.hostingApplied(publish);
    store.setSharePulse(false);
    store.setPace(const SocialPace(pace: VisitPace.custom, customDays: 5, perNeighborDailyCap: null));
    reopen();
    final state = store.snapshot(_at);
    expect(state.draft, isNull);
    expect(state.card!.island!.serialNo, 42);
    expect(store.ownWire, _wire);
    expect(state.hidden, isTrue);
    expect(state.sharePulse, isFalse);
    expect(state.pace.customDays, 5);
    expect(state.pace.perNeighborDailyCap, isNull);
    expect(store.pendingHosting, hide);
    store.hostingApplied(hide);
    expect(store.pendingHosting, isNull);
  });

  test('a snapshot reads the public settings without loading the signed hosting copy', () async {
    final identity = await SocialIdentity.load(MemorySecretStore());
    final card = SocialCard(fishId: identity.fishId, fishName: '小蓝', ownerAlias: '岛主');
    final signed = await const SocialCardCodec().sign(card, identity, updatedAtMs: _at.millisecondsSinceEpoch);
    store.savePublished(card, signed.json);
    store.saveDraft(card.copyWith(fishName: '新草稿'));
    store.setPace(const SocialPace(pace: VisitPace.custom, customDays: 5, perNeighborDailyCap: 2));
    store.setSharePulse(false);
    store.setHidden(true);

    final db = sqlite3.open('${root.path}/social.sqlite');
    final reader = SocialStore(db);
    addTearDown(reader.close);
    final settingsReads = <String>[];
    final readsSettings = RegExp(r'\bFROM\s+settings\b', caseSensitive: false);
    db.trace = SqliteTraceCallback(
      (event) {
        final sql = event is SqliteTraceStatement ? event.sql : null;
        if (sql != null && readsSettings.hasMatch(sql)) settingsReads.add(sql);
        return 0;
      },
      row: false,
      profile: false,
    );
    late CompanionSocialState shown;
    try {
      shown = reader.snapshot(_at);
    } finally {
      db.trace = null;
    }

    expect(shown.card?.fishName, '小蓝');
    expect(shown.draft?.fishName, '新草稿');
    expect((shown.pace.pace, shown.pace.customDays, shown.pace.perNeighborDailyCap), (VisitPace.custom, 5, 2));
    expect((shown.hidden, shown.sharePulse), (true, false));
    expect(reader.ownWire, signed.json);
    // Replay the actual snapshot query on the same, unchanged database.
    final result = db.select(settingsReads.single);
    final wireBytes = result.single.values.contains(signed.canonical) ? utf8.encode(signed.canonical).length : 0;
    expect(wireBytes, 0, reason: 'Signed card bytes returned among ${result.columnNames.length} settings columns');
  });

  test('published updates coalesce, stop when hidden and cannot be cleared by late acknowledgements', () {
    store.issueInvite('code', _at.add(SocialStore.inviteLifetime));
    store.redeemInvite('code', _friend, _wire, _at, _frame, rejection: _rejection);
    final confirmation = store.pendingMail().single.id;
    expect(store.nextDraftVariant(), 1);
    store.saveDraft(_me);
    reopen();
    expect(store.nextDraftVariant(), 2);
    expect(store.pendingMail(), hasLength(1));
    store.savePublished(
      _me,
      _wire,
      updates: {
        'friend': Uint8List.fromList([4]),
        'removed': _frame,
      },
    );
    final previous = store.pendingMail().last.id;
    store.savePublished(
      _me,
      _wire,
      updates: {
        'friend': Uint8List.fromList([5]),
      },
    );
    store.mailSent(previous);
    expect(store.pendingMail().map((m) => m.fishId), ['friend', 'friend']);
    expect(store.pendingMail().last.frame, [5]);
    store.setHidden(true);
    store.savePublished(_me, _wire, updates: {'friend': _frame});
    reopen();
    expect(store.pendingMail().single.id, confirmation);
  });

  test('pulse reservation survives restart, honors visibility and recovers after a backwards clock', () {
    final rev = store.revision;
    const interval = SocialStore.pulseInterval;
    expect(store.reservePulse(_at), Duration.zero);
    reopen();
    expect(store.reservePulse(_at), interval);
    final second = SocialStore.open(root.path);
    try {
      final boundary = _at.add(interval);
      expect(second.reservePulse(boundary.subtract(const Duration(milliseconds: 1))), const Duration(milliseconds: 1));
      expect(store.reservePulse(boundary), Duration.zero);
      expect(second.reservePulse(boundary), interval);
      final rolledBack = _at.subtract(const Duration(days: 2));
      expect(second.reservePulse(rolledBack), interval);
      reopen();
      expect(store.reservePulse(rolledBack.add(interval)), Duration.zero);
      expect(store.revision, rev);
      store.setSharePulse(false);
      expect(second.reservePulse(_at), interval);
      store.setSharePulse(true);
      store.setHidden(true);
      expect(second.reservePulse(_at), interval);
      store.setHidden(false);
      expect(second.reservePulse(_at), Duration.zero);
    } finally {
      second.close();
    }
  });

  test('token replies distinguish early and expired; a code pairs several friends and repeats their acceptance', () {
    const other = SocialCard(fishId: 'other', fishName: '客人', ownerAlias: '');
    final end = _at.add(SocialStore.inviteLifetime);
    store.issueInvite('early', end);
    store.issueInvite('shared', end);
    store.issueInvite('expired', end);
    expect(
      store.redeemInvite(
        'early',
        _friend,
        _wire,
        _at.subtract(const Duration(milliseconds: 1)),
        _frame,
        rejection: _rejection,
      ),
      isFalse,
    );
    expect(store.pendingMail().single.frame, orderedEquals(_rejection(SocialFailure.inviteInvalid)));
    reopen();
    expect(store.redeemInvite('early', _friend, _wire, _at, _frame, rejection: _rejection), isFalse);
    expect(store.pendingMail().single.frame, orderedEquals(_rejection(SocialFailure.inviteInvalid)));
    expect(store.neighborWire('friend'), isNull);
    expect(store.redeemInvite('expired', other, _wire, end, _frame, rejection: _rejection), isFalse);
    expect(store.pendingMail().last.frame, orderedEquals(_rejection(SocialFailure.inviteExpired)));
    reopen();
    expect(
      store.redeemInvite(
        'expired',
        other,
        _wire,
        end.subtract(const Duration(milliseconds: 1)),
        _frame,
        rejection: _rejection,
      ),
      isFalse,
    );
    for (final mail in store.pendingMail()) {
      store.mailSent(mail.id);
    }
    expect(store.redeemInvite('shared', _friend, _wire, _at, _frame, rejection: _rejection), isTrue);
    final second = SocialStore.open(root.path);
    try {
      expect(second.redeemInvite('shared', other, _wire, _at, _frame, rejection: _rejection), isTrue);
      expect(second.snapshot(_at).neighbors.map((n) => n.card.fishId), unorderedEquals(['friend', 'other']));
      expect(second.pendingMail().last.frame, orderedEquals(_frame));
      const latecomer = SocialCard(fishId: 'late', fishName: '迟到', ownerAlias: '');
      expect(second.redeemInvite('shared', latecomer, _wire, end, _frame, rejection: _rejection), isFalse);
      expect(second.pendingMail().last.frame, orderedEquals(_rejection(SocialFailure.inviteExpired)));
      expect(second.neighborWire('late'), isNull);
      final revision = second.revision;
      // A lost reply and a later duplicate request still converge on pair_ok.
      expect(second.redeemInvite('shared', _friend, _wire, end, _frame, rejection: _rejection), isTrue);
      expect(second.revision, revision);
      expect(second.pendingMail().where((mail) => mail.fishId == 'friend'), hasLength(1));
      expect(second.pendingMail().singleWhere((mail) => mail.fishId == 'friend').frame, orderedEquals(_frame));
      expect(second.pendingMail().where((mail) => mail.fishId == 'other'), hasLength(1));
      for (final mail in second.pendingMail()) {
        second.mailSent(mail.id);
      }
      expect(store.pendingMail(), isEmpty);
    } finally {
      second.close();
    }
  });

  test('failure to queue confirmation rolls back the spend and neighbor', () {
    store.issueInvite('token', _at.add(SocialStore.inviteLifetime));
    final connection = sqlite3.open('${root.path}/social.sqlite');
    try {
      connection.execute("CREATE TRIGGER fail_outbox BEFORE INSERT ON outbox BEGIN SELECT RAISE(ABORT,'full'); END");
      expect(
        () => store.redeemInvite('token', _friend, _wire, _at, _frame, rejection: _rejection),
        throwsA(isA<SqliteException>()),
      );
      expect(store.neighborWire('friend'), isNull);
      connection.execute('DROP TRIGGER fail_outbox');
      expect(store.redeemInvite('token', _friend, _wire, _at, _frame, rejection: _rejection), isTrue);
    } finally {
      connection.close();
    }
  });

  test('scanner persists sealed work before POST; deletion wins against a late completion', () {
    final id = store.stagePair(_friend, _wire, _at, _frame, token: 'code')!;
    reopen();
    expect(store.neighborWire('friend'), isNull);
    expect(store.stagePair(_friend, _wire, _at, _frame, token: 'code'), id);
    expect(store.pendingMail().single.frame, orderedEquals(_frame));
    store.mailSent(id);
    store.mailSent(id);
    reopen();
    expect(store.scannedInviteUsed('friend', 'code'), isFalse);
    expect(store.snapshot(_at).neighbors, isEmpty);
    expect(store.snapshot(_at).pendingPairs.single.sentAt, _at);
    expect(store.stagePair(_friend, _wire, _at.add(const Duration(minutes: 1)), _frame, token: 'code'), isNull);
    expect(store.snapshot(_at).pendingPairs.single.sentAt, _at);
    expect(store.pendingMail(), isEmpty);
    expect(store.confirmStagedPair(_friend, _wire, token: 'code', now: _at), isTrue);
    expect(store.scannedInviteUsed('friend', 'code'), isTrue);
    expect(store.snapshot(_at).neighbors, hasLength(1));
    expect(store.snapshot(_at).pendingPairs, isEmpty);
    expect(() => store.stagePair(_friend, _wire, _at, _frame, token: 'code'), _failure(SocialFailure.inviteUsed));
    expect(store.stagePair(_friend, _wire, _at, _frame, token: 'other'), isNotNull);
    expect(store.snapshot(_at).neighbors.single.card.fishId, _friend.fishId);
    expect(store.snapshot(_at).pendingPairs.single.card.fishId, _friend.fishId);
    store.removeNeighbor('friend');
    final pending = store.stagePair(_friend, _wire, _at, _frame, token: 'fresh')!;
    store.removeNeighbor('friend', block: true);
    store.mailSent(pending);
    reopen();
    expect(store.isBlocked('friend'), isTrue);
    expect(store.neighborWire('friend'), isNull);
    expect(store.snapshot(_at).pendingPairs, isEmpty);
    expect(store.receivePostcard(_post('late')), isFalse);
    expect(() => store.stagePair(_friend, _wire, _at, _frame, token: 'more'), _failure(SocialFailure.neighborGone));
  });

  test('a confirmation needs the current token and both verified keys', () {
    final wire = {..._wire, 'publicKey': 'exchange key', 'signingKey': 'signing key'};
    expect(store.confirmStagedPair(_friend, wire, token: 'lost-reply', now: _at), isFalse);
    final oldId = store.stagePair(_friend, wire, _at, _frame, token: 'old-code')!;
    final id = store.stagePair(_friend, wire, _at, _frame, token: 'lost-reply')!;
    store.mailSent(oldId);
    reopen();
    expect(store.confirmStagedPair(_friend, wire, token: 'old-code', now: _at), isFalse);
    expect(
      store.refuseStagedPair(_friend, wire, token: 'old-code', reason: SocialFailure.inviteUsed, now: _at),
      isFalse,
    );
    for (final key in ['publicKey', 'signingKey']) {
      expect(store.confirmStagedPair(_friend, {...wire, key: 'different'}, token: 'lost-reply', now: _at), isFalse);
      expect(
        store.refuseStagedPair(
          _friend,
          {...wire, key: 'different'},
          token: 'lost-reply',
          reason: SocialFailure.inviteInvalid,
          now: _at,
        ),
        isFalse,
      );
      expect(store.hasPendingMail(id), isTrue);
      expect(store.neighborWire('friend'), isNull);
    }
    final confirmed = {...wire, 'updatedAtMs': 8};
    expect(store.confirmStagedPair(_friend, confirmed, token: 'lost-reply', now: _at), isTrue);
    final revision = store.revision;
    expect(store.confirmStagedPair(_friend, confirmed, token: 'lost-reply', now: _at), isFalse);
    expect(
      store.refuseStagedPair(_friend, confirmed, token: 'lost-reply', reason: SocialFailure.inviteUsed, now: _at),
      isFalse,
    );
    expect(store.revision, revision);
    expect(store.scannedInviteUsed('friend', 'lost-reply'), isTrue);
    expect(store.pendingMail(), isEmpty);
    store.mailSent(id);
    expect(store.neighborWire('friend'), confirmed);
  });

  test('pair confirmation replaces only its peer update and survives reopening', () {
    const other = SocialCard(fishId: 'other', fishName: '邻居', ownerAlias: '');
    store.addNeighbor(_friend, _wire, _at);
    store.addNeighbor(other, _wire, _at);
    store.savePublished(
      _me,
      _wire,
      updates: {
        'friend': Uint8List.fromList([4]),
        'other': Uint8List.fromList([8]),
      },
    );
    final previous = store.pendingMail().first;
    final untouched = store.pendingMail().last;
    final request = store.stagePair(_friend, _wire, _at, _frame, token: 'repair')!;
    store.mailSent(request);
    var sealed = 0;
    Uint8List update() {
      sealed++;
      return Uint8List.fromList([5]);
    }

    expect(store.confirmStagedPair(_friend, _wire, token: 'repair', now: _at, cardUpdate: update), isTrue);
    reopen();
    final replacement = store.pendingMail().singleWhere((mail) => mail.fishId == 'friend');
    expect(replacement.id, isNot(previous.id));
    expect(replacement.frame, [5]);
    expect(store.pendingMail().singleWhere((mail) => mail.fishId == 'other').id, untouched.id);
    expect(store.snapshot(_at).neighbors.singleWhere((peer) => peer.card.fishId == 'friend').pairedAt, _at);
    store.mailSent(previous.id);
    expect(store.hasPendingMail(replacement.id), isTrue);
    expect(store.confirmStagedPair(_friend, _wire, token: 'repair', now: _at, cardUpdate: update), isFalse);
    expect(sealed, 1);
    expect(store.pendingMail(), hasLength(2));
    store.setHidden(true);
    expect(store.pendingMail(), isEmpty);
  });

  test('pair confirmation seals no update for hidden or unverified replies', () {
    final wire = {..._wire, 'publicKey': 'exchange key', 'signingKey': 'signing key'};
    var sealed = 0;
    Uint8List update() {
      sealed++;
      return _frame;
    }

    expect(store.confirmStagedPair(_friend, wire, token: 'code', now: _at, cardUpdate: update), isFalse);
    store.stagePair(_friend, wire, _at, _frame, token: 'code');
    expect(store.confirmStagedPair(_friend, wire, token: 'other', now: _at, cardUpdate: update), isFalse);
    for (final key in ['publicKey', 'signingKey']) {
      expect(
        store.confirmStagedPair(_friend, {...wire, key: 'different'}, token: 'code', now: _at, cardUpdate: update),
        isFalse,
      );
    }
    expect(sealed, 0);
    store.setHidden(true);
    expect(store.confirmStagedPair(_friend, wire, token: 'code', now: _at, cardUpdate: update), isTrue);
    expect(store.hasNeighbor('friend'), isTrue);
    expect(store.pendingMail(), isEmpty);
    expect(sealed, 0);
    store.setHidden(false);
    expect(store.confirmStagedPair(_friend, wire, token: 'code', now: _at, cardUpdate: update), isFalse);
    expect(store.pendingMail(), isEmpty);
    expect(sealed, 0);
  });

  for (final failure in ['sealing', 'outbox']) {
    test('pair confirmation rolls back all state after $failure failure', () {
      store.addNeighbor(_friend, _wire, _at);
      store.savePublished(
        _me,
        _wire,
        updates: {
          'friend': Uint8List.fromList([4]),
        },
      );
      final previous = store.pendingMail().single;
      final request = store.stagePair(_friend, _wire, _at, _frame, token: 'repair')!;
      final revision = store.revision;
      final incoming = {..._wire, 'updatedAtMs': 8};
      final connection = sqlite3.open('${root.path}/social.sqlite');
      try {
        if (failure == 'outbox') {
          connection.execute(
            "CREATE TRIGGER fail_card_update BEFORE INSERT ON outbox WHEN NEW.card_update=1 "
            "BEGIN SELECT RAISE(ABORT,'injected card queue failure'); END",
          );
        }
        expect(
          () => store.confirmStagedPair(
            _friend.copyWith(fishName: '新的邻居名片'),
            incoming,
            token: 'repair',
            now: _at,
            cardUpdate: () {
              if (failure == 'sealing') throw StateError('injected sealing failure');
              return Uint8List.fromList([5]);
            },
          ),
          failure == 'sealing' ? throwsStateError : throwsA(isA<SqliteException>()),
        );
        expect(store.revision, revision);
        reopen();
        expect(store.scannedInviteUsed('friend', 'repair'), isFalse);
        expect(store.neighborWire('friend'), _wire);
        expect(store.snapshot(_at).neighbors.single.card.fishName, _friend.fishName);
        expect(store.snapshot(_at).pendingPairs.single.card.fishId, 'friend');
        expect(store.pendingMail().map((mail) => mail.id), [previous.id, request]);
        expect(store.pendingMail().first.frame, [4]);
        if (failure == 'outbox') connection.execute('DROP TRIGGER fail_card_update');
        expect(
          store.confirmStagedPair(
            _friend,
            incoming,
            token: 'repair',
            now: _at,
            cardUpdate: () => Uint8List.fromList([5]),
          ),
          isTrue,
        );
        expect(store.scannedInviteUsed('friend', 'repair'), isTrue);
        expect(store.snapshot(_at).pendingPairs, isEmpty);
        expect(store.pendingMail().single.frame, [5]);
      } finally {
        connection.close();
      }
    });
  }

  test('confirming a newer card writes the neighbor once', () async {
    final identity = await SocialIdentity.load(MemorySecretStore());
    final peer = SocialCard(fishId: identity.fishId, fishName: '扫码时名片', ownerAlias: '');
    final expected = await const SocialCardCodec().sign(peer, identity, updatedAtMs: 7);
    final incoming = await const SocialCardCodec().sign(peer.copyWith(fishName: '确认时新名片'), identity, updatedAtMs: 8);
    final token = encodeSocialBase64(List<int>.filled(16, 1));
    final request = store.stagePair(expected.card, expected.json, _at, _frame, token: token)!;
    store.saveDraft(_me);
    final draft = store.snapshot(_at).draft;

    final db = sqlite3.open('${root.path}/social.sqlite');
    final confirmer = SocialStore(db);
    addTearDown(confirmer.close);
    final writes = <SqliteUpdateKind>[];
    final updates = db.updatesSync.listen((event) {
      if (event.tableName == 'neighbors') writes.add(event.kind);
    });
    try {
      expect(
        confirmer.confirmStagedPair(
          incoming.card,
          incoming.json,
          token: token,
          now: _at.add(const Duration(minutes: 2)),
        ),
        isTrue,
      );
    } finally {
      await updates.cancel();
    }

    expect(store.neighborWire(identity.fishId), incoming.json);
    final state = store.snapshot(_at);
    expect(state.neighbors.single.card.fishName, incoming.card.fishName);
    expect(state.neighbors.single.pairedAt, _at);
    expect(state.pendingPairs, isEmpty);
    expect(store.scannedInviteUsed(identity.fishId, token), isTrue);
    expect(store.hasPendingMail(request), isFalse);
    expect(store.pendingMail(), isEmpty);
    expect(state.draft, same(draft));
    confirmer.saveDraft(_me);
    expect(store.snapshot(_at).draft, isNot(same(draft)));
    expect(writes, [SqliteUpdateKind.insert]);
  });

  test('confirmation keeps the first card at the newest revision and the original pairing time', () async {
    final identity = await SocialIdentity.load(MemorySecretStore());
    final peer = SocialCard(fishId: identity.fishId, fishName: '扫码时名片', ownerAlias: '');
    final cases = <({int expected, int incoming, int? existing, String winner})>[
      (expected: 8, incoming: 7, existing: null, winner: 'expected'),
      (expected: 8, incoming: 8, existing: null, winner: 'expected'),
      (expected: 7, incoming: 8, existing: 9, winner: 'existing'),
      (expected: 7, incoming: 8, existing: 8, winner: 'existing'),
      (expected: 7, incoming: 8, existing: 6, winner: 'incoming'),
    ];
    for (var index = 0; index < cases.length; index++) {
      final item = cases[index];
      final expected = await const SocialCardCodec().sign(peer, identity, updatedAtMs: item.expected);
      final incoming = await const SocialCardCodec().sign(
        peer.copyWith(fishName: '回函名片'),
        identity,
        updatedAtMs: item.incoming,
      );
      final existing = item.existing == null
          ? null
          : await const SocialCardCodec().sign(
              peer.copyWith(fishName: '已经结识的名片'),
              identity,
              updatedAtMs: item.existing!,
            );
      final token = encodeSocialBase64(List<int>.filled(16, index + 1));
      final request = store.stagePair(expected.card, expected.json, _at, _frame, token: token)!;
      final pairedAt = _at.add(const Duration(minutes: 1));
      if (existing != null) {
        final ownToken = encodeSocialBase64(List<int>.filled(16, index + 16));
        store.issueInvite(ownToken, _at.add(SocialStore.inviteLifetime));
        expect(
          store.redeemInvite(ownToken, existing.card, existing.json, pairedAt, _frame, rejection: _rejection),
          isTrue,
        );
      }
      expect(
        store.confirmStagedPair(incoming.card, incoming.json, token: token, now: _at.add(const Duration(minutes: 2))),
        isTrue,
      );
      final winner = switch (item.winner) {
        'expected' => expected,
        'existing' => existing!,
        _ => incoming,
      };
      expect(store.neighborWire(identity.fishId), winner.json, reason: '$item');
      final state = store.snapshot(_at);
      expect(state.neighbors.single.card.fishName, winner.card.fishName, reason: '$item');
      expect(state.neighbors.single.pairedAt, existing == null ? _at : pairedAt, reason: '$item');
      expect(state.pendingPairs, isEmpty);
      expect(store.scannedInviteUsed(identity.fishId, token), isTrue);
      expect(store.hasPendingMail(request), isFalse);
      expect(store.pendingMail(), hasLength(existing == null ? 0 : 1));
      store.removeNeighbor(identity.fishId);
    }
  });

  test('refusal remains visible until dismissal or a new code and stops retries', () {
    final id = store.stagePair(_friend, _wire, _at, _frame, token: 'expired')!;
    expect(
      store.refuseStagedPair(_friend, _wire, token: 'expired', reason: SocialFailure.inviteExpired, now: _at),
      isTrue,
    );
    store.mailSent(id);
    reopen();
    store.expirePendingPairs(_at.add(const Duration(days: 2)));
    var pending = store.snapshot(_at).pendingPairs.single;
    expect(pending.card.fishId, 'friend');
    expect(pending.sentAt, _at);
    expect(pending.refused, SocialFailure.inviteExpired);
    expect(store.pendingMail(), isEmpty);
    expect(store.stagePair(_friend, _wire, _at, _frame, token: 'expired'), isNull);
    expect(store.confirmStagedPair(_friend, _wire, token: 'expired', now: _at), isFalse);
    expect(store.neighborWire('friend'), isNull);
    final newTime = _at.add(const Duration(minutes: 1));
    store.stagePair(_friend, _wire, newTime, _frame, token: 'new-code');
    pending = store.snapshot(newTime).pendingPairs.single;
    expect(pending.refused, isNull);
    expect(pending.sentAt, newTime);
    expect(store.confirmStagedPair(_friend, _wire, token: 'expired', now: newTime), isFalse);
    store.dismissPendingPair('friend');
    final revision = store.revision;
    store.dismissPendingPair('friend');
    expect(store.revision, revision);
    expect(store.pendingMail(), isEmpty);
    expect(store.snapshot(_at).pendingPairs, isEmpty);
    expect(store.confirmStagedPair(_friend, _wire, token: 'new-code', now: newTime), isFalse);
  });

  test('unanswered requests expire at 24 hours across reopen and cannot return on rollback', () {
    final id = store.stagePair(_friend, _wire, _at, _frame, token: 'code')!;
    final boundary = _at.add(SocialStore.pendingPairLifetime);
    reopen();
    store.expirePendingPairs(boundary.subtract(const Duration(milliseconds: 1)));
    expect(store.hasPendingMail(id), isTrue);
    expect(store.snapshot(boundary).pendingPairs, hasLength(1));
    final second = SocialStore.open(root.path);
    try {
      expect(second.confirmStagedPair(_friend, _wire, token: 'code', now: boundary), isFalse);
      expect(store.hasPendingMail(id), isFalse);
      expect(store.snapshot(boundary).pendingPairs, isEmpty);
      expect(second.confirmStagedPair(_friend, _wire, token: 'code', now: _at), isFalse);
      expect(second.scannedInviteUsed('friend', 'code'), isFalse);
      final revision = store.revision;
      store.expirePendingPairs(boundary);
      expect(store.revision, revision);
    } finally {
      second.close();
    }
  });

  test('replacing and confirming a pending request roll back together on SQLite failures', () {
    final original = store.stagePair(_friend, _wire, _at, _frame, token: 'original')!;
    final connection = sqlite3.open('${root.path}/social.sqlite');
    try {
      final revision = store.revision;
      connection.execute("CREATE TRIGGER fail_outbox BEFORE INSERT ON outbox BEGIN SELECT RAISE(ABORT,'full'); END");
      expect(() => store.stagePair(_friend, _wire, _at, _frame, token: 'replacement'), throwsA(isA<SqliteException>()));
      connection.execute('DROP TRIGGER fail_outbox');
      expect(store.revision, revision);
      expect(store.hasPendingMail(original), isTrue);
      expect(store.confirmStagedPair(_friend, _wire, token: 'replacement', now: _at), isFalse);
      connection.execute(
        "CREATE TRIGGER fail_neighbor BEFORE INSERT ON neighbors BEGIN SELECT RAISE(ABORT,'full'); END",
      );
      expect(
        () => store.confirmStagedPair(_friend, _wire, token: 'original', now: _at),
        throwsA(isA<SqliteException>()),
      );
      connection.execute('DROP TRIGGER fail_neighbor');
      expect(store.revision, revision);
      expect(store.hasPendingMail(original), isTrue);
      expect(store.scannedInviteUsed('friend', 'original'), isFalse);
      expect(store.snapshot(_at).pendingPairs, hasLength(1));
      expect(store.confirmStagedPair(_friend, _wire, token: 'original', now: _at), isTrue);
      expect(store.pendingMail(), isEmpty);
      expect(store.snapshot(_at).pendingPairs, isEmpty);
    } finally {
      connection.close();
    }
  });

  test('version two journals retain completed neighbors and move unfinished scans into pending', () {
    const existing = SocialCard(fishId: 'existing', fishName: '老邻居', ownerAlias: '');
    store.addNeighbor(existing, _wire, _at);
    store.finishVisit(_post('completed', sent: true, peer: existing), _frame);
    final staged = store.stagePair(_friend, _wire, _at, _frame, token: 'unfinished')!;
    store.issueInvite('legacy-reply', _at.add(SocialStore.inviteLifetime));
    store.redeemInvite('legacy-reply', existing, _wire, _at, _frame, rejection: _rejection);
    store.close();
    final old = sqlite3.open('${root.path}/social.sqlite');
    old.execute('''
      DROP TRIGGER changed_visit_settings;
      ALTER TABLE settings DROP COLUMN receive_guests;
      ALTER TABLE settings DROP COLUMN share_visit_memories;
      DROP INDEX visit_outbox;
      ALTER TABLE outbox DROP COLUMN visit_key;
      DROP TABLE visits;
    ''');
    old.execute('DROP TABLE pending_pairs');
    old.execute('ALTER TABLE invites DROP COLUMN expired');
    old.execute('ALTER TABLE invites DROP COLUMN accepted_by');
    old.execute('ALTER TABLE outbox DROP COLUMN pair_token');
    old.execute('UPDATE invites SET used=1');
    old.userVersion = 2;
    old.close();
    store = SocialStore.open(root.path);
    expect(store.snapshot(_at).neighbors.single.card.fishId, 'existing');
    expect(store.snapshot(_at).pendingPairs.single.card.fishId, 'friend');
    expect(store.snapshot(_at).pendingPairs.single.sentAt, _at);
    expect(store.snapshot(_at).postcards.single.id, 'completed');
    expect(store.pendingMail(), hasLength(2));
    store.mailSent(staged);
    reopen();
    expect(store.snapshot(_at).neighbors, hasLength(1));
    expect(store.snapshot(_at).pendingPairs, hasLength(1));
    expect(store.confirmStagedPair(_friend, _wire, token: 'unfinished', now: _at), isTrue);
    expect(store.snapshot(_at).neighbors, hasLength(2));
  });

  test('the friend a code took before codes took several still gets its answer repeated', () {
    const other = SocialCard(fishId: 'other', fishName: '客人', ownerAlias: '');
    final end = _at.add(SocialStore.inviteLifetime);
    store.issueInvite('code', end);
    expect(store.redeemInvite('code', _friend, _wire, _at, _frame, rejection: _rejection), isTrue);
    store.close();
    final old = sqlite3.open('${root.path}/social.sqlite');
    old.execute('DELETE FROM invite_guests');
    old.execute("UPDATE invites SET used=1, accepted_by='friend'");
    old.close();
    store = SocialStore.open(root.path);
    final revision = store.revision;
    expect(store.redeemInvite('code', _friend, _wire, end, _frame, rejection: _rejection), isTrue);
    expect(store.revision, revision);
    expect(store.redeemInvite('code', other, _wire, _at, _frame, rejection: _rejection), isTrue);
    expect(store.snapshot(_at).neighbors, hasLength(2));
  });

  test('a clock correction drops a code, not the friends it already took', () {
    const early = SocialCard(fishId: 'early', fishName: '早到', ownerAlias: '');
    store.issueInvite('code', _at.add(SocialStore.inviteLifetime));
    expect(store.redeemInvite('code', _friend, _wire, _at, _frame, rejection: _rejection), isTrue);
    final before = _at.subtract(const Duration(milliseconds: 1));
    expect(store.redeemInvite('code', early, _wire, before, _frame, rejection: _rejection), isFalse);
    expect(store.pendingMail().last.frame, orderedEquals(_rejection(SocialFailure.inviteInvalid)));
    expect(store.redeemInvite('code', _friend, _wire, _at, _frame, rejection: _rejection), isTrue);
    expect(store.pendingMail().singleWhere((mail) => mail.fishId == 'friend').frame, orderedEquals(_frame));
  });

  test('pinned neighbors lead the list, latest pin first, and a removal drops the pin', () {
    const other = SocialCard(fishId: 'other', fishName: '客人', ownerAlias: '');
    const third = SocialCard(fishId: 'third', fishName: '三号', ownerAlias: '');
    store.addNeighbor(_friend, _wire, _at);
    store.addNeighbor(other, _wire, _at.add(const Duration(minutes: 1)));
    store.addNeighbor(third, _wire, _at.add(const Duration(minutes: 2)));
    List<String> order() => [for (final n in store.snapshot(_at).neighbors) n.card.fishId];
    final revision = store.revision;
    store.setPinned('third', pinned: true, now: _at);
    store.setPinned('other', pinned: true, now: _at.add(const Duration(seconds: 1)));
    expect(store.revision, greaterThan(revision));
    reopen();
    expect(order(), ['other', 'third', 'friend']);
    expect([for (final n in store.snapshot(_at).neighbors) n.pinned], [true, true, false]);
    store.setPinned('other', pinned: false, now: _at);
    expect(order(), ['third', 'friend', 'other']);
    store.setPinned('gone', pinned: true, now: _at);
    store.removeNeighbor('third');
    store.addNeighbor(third, _wire, _at.add(const Duration(minutes: 3)));
    expect(order(), ['friend', 'other', 'third']);
  });

  test('visit completion charges once; local-midnight cap survives removal and clock rollback', () {
    final morning = DateTime(2026, 12, 9);
    final before = DateTime(2026, 12, 8, 23, 59, 59, 999);
    store.addNeighbor(_friend, _wire, before);
    store.finishVisit(_post('one', sent: true, at: before), _frame);
    store.finishVisit(_post('one', sent: true, at: before), _frame);
    expect(store.pendingMail(), hasLength(1));
    expect(
      () => store.finishVisit(_post('two', sent: true, at: before), _frame),
      _failure(SocialFailure.dailyCapReached),
    );
    expect(store.snapshot(morning).neighbors.single.visitsToday, 0);
    store.finishVisit(_post('two', sent: true, at: morning), _frame);
    store.removeNeighbor('friend');
    expect(store.pendingMail(), isEmpty);
    expect(store.lastVisitAt, morning);
    store.addNeighbor(_friend, _wire, morning);
    reopen();
    expect(store.snapshot(before).neighbors.single.visitsToday, 1);
    expect(store.snapshot(morning).neighbors.single.lastVisitAt, morning);
    expect(store.snapshot(morning).postcards, hasLength(2));
  });

  test('stable roster reconciliation does not contend with another writer', () {
    final writer = sqlite3.open('${root.path}/social.sqlite');
    addTearDown(writer.close);
    void locked(void Function() check) {
      writer.execute('BEGIN IMMEDIATE');
      try {
        check();
      } finally {
        writer.execute('ROLLBACK');
      }
    }

    void unchanged(String? key, int generation) {
      locked(() {
        expect(store.reconcileRoster(key), isFalse);
        expect(() => store.reconcileRoster(key == null ? 'first' : null), throwsA(isA<SqliteException>()));
        expect(store.rosterGeneration, generation);
        expect(store.snapshot(_at).card?.fishId, _me.fishId);
      });
    }

    store.savePublished(_me, _wire);
    // An unobserved null owner must still be persisted before it can be a no-op.
    locked(() {
      expect(() => store.reconcileRoster(null), throwsA(isA<SqliteException>()));
      expect(store.rosterGeneration, 0);
      expect(store.snapshot(_at).card?.fishId, _me.fishId);
    });
    expect(store.reconcileRoster(null), isFalse);
    unchanged(null, 0);
    expect(store.reconcileRoster('first'), isTrue);
    expect(store.snapshot(_at).card, isNull);
    store.savePublished(_me, _wire);
    unchanged('first', 1);
  });

  test('roster switch cancels outstanding invitations, retains journal, and records withdrawal', () {
    const scanned = SocialCard(fishId: 'scanned', fishName: '星', ownerAlias: '');
    store.bindIdentity(_me.fishId);
    store.savePublished(_me, _wire);
    final priorHosting = store.pendingHosting!;
    expect(store.reconcileRoster('first'), isFalse);
    expect(store.snapshot(_at).card!.fishId, _me.fishId);
    store.addNeighbor(_friend, _wire, _at);
    store.finishVisit(_post('completed', sent: true), _frame);
    final delivery = store.pendingMail().single.id;
    store.issueInvite('reply', _at.add(SocialStore.inviteLifetime));
    expect(store.redeemInvite('reply', _friend, _wire, _at, _frame, rejection: _rejection), isTrue);
    final reply = store.pendingMail().last.id;
    final scanner = store.stagePair(scanned, _wire, _at, _frame, token: 'scanner')!;
    store.issueInvite('hosted', _at.add(SocialStore.inviteLifetime));
    store.savePublished(_me, _wire, updates: {'friend': _frame});
    expect(store.reconcileRoster('second'), isTrue);
    expect(store.hasPendingMail(scanner), isFalse);
    expect(store.snapshot(_at).pendingPairs, isEmpty);
    expect(store.hasPendingMail(reply), isTrue);
    expect(store.hasPendingMail(delivery), isTrue);
    expect(store.pendingMail(), hasLength(2));
    expect(store.redeemInvite('hosted', scanned, _wire, _at, _frame, rejection: _rejection), isFalse);
    expect(store.pendingMail().last.frame, orderedEquals(_rejection(SocialFailure.inviteInvalid)));
    expect(store.redeemInvite('reply', _friend, _wire, _at, _frame, rejection: _rejection), isTrue);
    expect(store.needsRosterDraft, isTrue);
    expect(store.ownWire, isNull);
    expect(store.journalHost!.fishId, _me.fishId);
    expect(store.journalHost!.fishName, _me.fishName);
    expect(store.lastPublishedAtMs, 7);
    final desired = store.pendingHosting!;
    store.hostingApplied(priorHosting);
    expect(store.pendingHosting, desired);
    expect(store.snapshot(_at).postcards.single.id, 'completed');
    expect(store.reconcileRoster('first'), isTrue);
    reopen();
    expect(store.rosterGeneration, 2);
    expect(() => store.bindIdentity('someone-else'), throwsStateError);
    store.bindIdentity(_me.fishId);
    expect(store.needsRosterDraft, isTrue);
    store.saveDraft(_me);
    expect(store.snapshot(_at).draft!.localDraftGeneration, 2);
    expect(store.needsRosterDraft, isFalse);
    store.savePublished(_me, {..._wire, 'updatedAtMs': 8});
    expect(store.snapshot(_at).card!.localDraftGeneration, 2);
    expect(store.ownWire!.containsKey('draftGeneration'), isFalse);
    expect(store.snapshot(_at).postcards.single.guest.localDraftGeneration, isNull);
  });

  test('automatic scheduling reads a settled clock without taking a write lock', () {
    final writer = sqlite3.open('${root.path}/social.sqlite');
    addTearDown(writer.close);
    void read(DateTime? expected) {
      writer.execute('BEGIN IMMEDIATE');
      try {
        expect(store.autoVisitAnchor(_at), expected);
      } finally {
        writer.execute('ROLLBACK');
      }
    }

    read(null);
    store.addNeighbor(_friend, _wire, _at);
    store.finishVisit(_post('settled', sent: true), _frame);
    read(_at);
  });

  test('clock correction re-arms automatic scheduling without changing past visit history', () {
    store.addNeighbor(_friend, _wire, _at);
    final future = _at.add(const Duration(days: 42));
    store.finishVisit(_post('future', sent: true, at: future), _frame);
    expect(store.autoVisitAnchor(_at), _at);
    reopen();
    final nextDay = _at.add(const Duration(days: 1));
    expect(store.autoVisitAnchor(nextDay), _at);
    expect(store.snapshot(future).neighbors.single.visitsToday, 1);
    store.finishVisit(_post('clock-corrected', sent: true, at: nextDay), _frame);
    expect(store.lastVisitAt, future);
    expect(store.autoVisitAnchor(nextDay), nextDay);
  });

  test('card refresh and repeat reads leave the visible revision unchanged', () {
    store.addNeighbor(_friend, _wire, _at);
    final start = store.revision;
    expect(store.updateNeighbor(_friend, _wire), isFalse);
    for (var i = 0; i < 20; i++) {
      store.snapshot(_at);
      store.setHidden(false);
      store.setSharePulse(true);
    }
    expect(store.revision, start);
    expect(store.updateNeighbor(_friend.copyWith(fishName: '新名字'), {..._wire, 'updatedAtMs': 8}), isTrue);
    expect(store.revision, greaterThan(start));
    expect(store.updateNeighbor(_friend, _wire), isFalse);
    expect(store.snapshot(_at).neighbors.single.card.fishName, '新名字');
  });

  test('sender-scoped receipts survive trimming; keeps and read flags survive duplicate delivery', () {
    const another = SocialCard(fishId: 'else', fishName: '星', ownerAlias: '');
    store.addNeighbor(_friend, _wire, _at);
    store.addNeighbor(another, _wire, _at);
    expect(store.receivePostcard(_post('same')), isTrue);
    final mine = store.snapshot(_at).postcards.single.id;
    store.keepPostcard(mine);
    store.markRead(mine);
    expect(store.receivePostcard(_post('same', peer: another)), isTrue);
    for (var i = 0; i < SocialStore.recentPostcards + 1; i++) {
      store.receivePostcard(_post('post-$i'));
    }
    reopen();
    expect(store.receivePostcard(_post('same', peer: another)), isFalse);
    expect(store.receivePostcard(_post('same')), isFalse);
    final journal = store.snapshot(_at).postcards;
    expect(journal, hasLength(SocialStore.recentPostcards + 1));
    final kept = journal.singleWhere((p) => p.kept);
    expect(kept.id, mine);
    expect(kept.read, isTrue);
    expect(kept.transcript.single.speaker, VisitSpeaker.host);
  });
}
