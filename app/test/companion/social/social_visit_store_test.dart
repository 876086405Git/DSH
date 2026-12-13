import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:dsh_app/companion/social/social_visit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _guest = SocialCard(fishId: 'guest', fishName: '小芦', ownerAlias: '小满');
const _host = SocialCard(fishId: 'host', fishName: '禾禾', ownerAlias: '屋主');
const _lines = [
  VisitLine(VisitSpeaker.guest, '我带茶来了。'),
  VisitLine(VisitSpeaker.host, '杯子放在窗边。'),
  VisitLine(VisitSpeaker.guest, '我喜欢这里的风。'),
  VisitLine(VisitSpeaker.host, '下次再来坐坐。'),
];
final _at = DateTime(2026, 12, 10, 12);
final _frame = Uint8List.fromList([1, 2, 3]);
const _wire = {'updatedAtMs': 1};

SocialVisit _visit(
  SocialStore store,
  String id, {
  VisitSpeaker role = VisitSpeaker.guest,
  DateTime? admittedAt,
  DateTime? startedAt,
}) => SocialVisit(
  id: id,
  localKey: role == VisitSpeaker.guest ? id : 'received.guest.$id',
  selfRole: role,
  guest: _guest,
  host: _host,
  guestWire: '{"signed":"guest"}',
  hostWire: '{"signed":"host"}',
  rosterGeneration: store.rosterGeneration,
  admittedAt: admittedAt ?? _at,
  startedAt: startedAt ?? _at,
  deadline: (startedAt ?? _at).add(const Duration(hours: 24)),
  gift: VisitGift.tea,
  prefix: role == VisitSpeaker.host ? [_lines.first] : const [],
  guestGift: role == VisitSpeaker.host ? '茶' : null,
  realCount: role == VisitSpeaker.host ? 1 : 0,
  memoryScope: 'local-scope',
);

SocialVisit _append(SocialStore store, SocialVisit value, {Uint8List? frame}) {
  final count = value.prefix.length + 1;
  final guest = value.selfRole == VisitSpeaker.guest;
  final next = value.copyWith(
    prefix: _lines.take(count).toList(),
    guestGift: '茶',
    hostGift: count >= 2 ? '石子' : null,
    realCount: !guest && count.isEven ? count - 1 : count,
    phase: guest && count == 4 ? SocialVisitPhase.closed : SocialVisitPhase.active,
    finishedAt: guest && count == 4 ? _at : null,
  );
  expect(store.updateVisit(next, frame: frame), isTrue);
  return store.visit(value.localKey)!;
}

VisitPostcard _postcard(SocialVisit value, {DateTime? at}) => VisitPostcard(
  id: value.id,
  kind: value.selfRole == VisitSpeaker.guest ? PostcardKind.sent : PostcardKind.received,
  guest: value.guest,
  host: value.host,
  at: at ?? _at,
  report: '我们在窗边喝了茶。',
  guestGift: value.guestGift!,
  hostGift: value.hostGift!,
  transcript: value.prefix,
  read: value.selfRole == VisitSpeaker.guest,
);

Matcher _failure(SocialFailure failure) =>
    throwsA(isA<SocialException>().having((error) => error.failure, 'failure', failure));

void main() {
  late Directory root;
  late SocialStore store;
  void reopen() {
    store.close();
    store = SocialStore.open(root.path);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('social-visit-store-');
    store = SocialStore.open(root.path);
    store.addNeighbor(_guest, _wire, _at);
    store.addNeighbor(_host, _wire, _at);
  });
  tearDown(() {
    store.close();
    root.deleteSync(recursive: true);
  });

  test('accepted lines and pending mail commit together across restart and competing writers', () {
    final initial = _visit(store, 'trip');
    expect(store.startVisit(initial), isTrue);
    final writer = sqlite3.open('${root.path}/social.sqlite');
    final competing = SocialStore(writer);
    addTearDown(competing.close);
    final next = initial.copyWith(prefix: [_lines.first], guestGift: '茶', realCount: 1);
    writer.execute("CREATE TRIGGER fail_visit_mail BEFORE INSERT ON outbox BEGIN SELECT RAISE(ABORT,'fixture'); END");
    expect(() => store.updateVisit(next, frame: _frame), throwsA(isA<SqliteException>()));
    expect(store.visit('trip')!.prefix, isEmpty);
    expect(store.pendingMail(), isEmpty);
    writer.execute('DROP TRIGGER fail_visit_mail');
    expect(store.updateVisit(next, frame: _frame), isTrue);
    expect(competing.updateVisit(next, frame: _frame), isFalse);
    reopen();
    final saved = store.visit('trip')!;
    expect(saved.prefix.single.text, _lines.first.text);
    expect(saved.revision, 1);
    expect(saved.guestWire, initial.guestWire);
    expect(saved.hostWire, initial.hostWire);
    expect(store.pendingMail().single.frame, _frame);
  });

  test('closed visits archive and enqueue both terminal frames exactly once', () {
    var value = _visit(store, 'trip');
    expect(store.startVisit(value), isTrue);
    for (var i = 0; i < 4; i++) {
      value = _append(store, value, frame: i.isEven ? _frame : null);
    }
    expect(value.phase, SocialVisitPhase.closed);
    final end = Uint8List.fromList([4]);
    final compatible = Uint8List.fromList([5]);
    final postcard = _postcard(value);
    expect(
      store.completeVisit(
        value,
        postcard: postcard,
        memoryPending: true,
        memoryText: 'A quoted public visit.',
        frames: [end, compatible],
      ),
      isTrue,
    );
    expect(store.completeVisit(value, postcard: postcard, memoryPending: true, frames: [end, compatible]), isFalse);
    reopen();
    expect(store.pendingVisits(), isEmpty);
    expect(store.snapshot(_at).postcards.single.id, 'trip');
    expect(store.pendingMail().map((mail) => mail.frame), [end, compatible]);
    final remembered = store.pendingVisitMemories().single;
    expect(remembered.report, postcard.report);
    expect(remembered.memoryText, 'A quoted public visit.');
    expect(remembered.memoryScope, 'local-scope');
    expect(remembered.finishedAt, _at);
    expect(store.hasVisitReceipt('trip'), isTrue);
    store.markVisitRemembered('trip');
    reopen();
    expect(store.pendingVisitMemories(), isEmpty);
    expect(store.visit('trip')!.memoryText, isNull);
    expect(store.snapshot(_at).postcards, hasLength(1));
  });

  test('fallback freezes its accepted prefix before a late reply can arrive', () {
    var value = _visit(store, 'trip');
    expect(store.startVisit(value), isTrue);
    value = _append(store, value, frame: _frame);
    final lateReply = value.copyWith(prefix: _lines.take(2).toList(), hostGift: '石子', realCount: 2);
    final fallback = value.copyWith(phase: SocialVisitPhase.fallback);
    expect(store.updateVisit(fallback), isTrue);
    expect(store.updateVisit(lateReply), isFalse);
    expect(store.pendingMail(), isEmpty);
    final wrong = fallback.copyWith(
      phase: SocialVisitPhase.closed,
      finishedAt: _at,
      prefix: [const VisitLine(VisitSpeaker.guest, '改写旧话。'), ..._lines.skip(1)],
      hostGift: '石子',
    );
    expect(store.updateVisit(wrong), isFalse);
    final closed = fallback.copyWith(phase: SocialVisitPhase.closed, finishedAt: _at, prefix: _lines, hostGift: '石子');
    expect(store.updateVisit(closed), isTrue);
    expect(
      store.updateVisit(closed.copyWith(prefix: [..._lines.reversed])),
      isFalse,
    );
    expect(store.visit('trip')!.realCount, 1);
  });

  for (final count in [2, 4]) {
    test('the host replaces only its unconfirmed reply at length $count', () {
      var value = _visit(store, 'trip', role: VisitSpeaker.host);
      expect(store.startVisit(value), isTrue);
      while (value.prefix.length < count) {
        value = _append(store, value, frame: _frame);
      }
      expect(value.realCount, count - 1);
      final finalLines = [
        ..._lines.take(count - 1),
        for (var i = count - 1; i < 4; i++) VisitLine(i.isEven ? VisitSpeaker.guest : VisitSpeaker.host, '补完第 $i 句。'),
      ];
      final closed = value.copyWith(
        phase: SocialVisitPhase.closed,
        finishedAt: _at,
        prefix: finalLines,
        hostGift: count == 2 ? '贝壳' : '石子',
      );
      expect(store.updateVisit(closed), isTrue);
      expect(store.pendingMail(), isEmpty);
      expect(store.visit(value.localKey)!.prefix.last.text, '补完第 3 句。');
      expect(store.updateVisit(closed.copyWith(prefix: _lines)), isFalse);
    });
  }

  test('an end cannot label a never-generated host reply as real', () {
    final value = _visit(store, 'trip', role: VisitSpeaker.host);
    expect(store.startVisit(value), isTrue);
    final forged = value.copyWith(
      phase: SocialVisitPhase.closed,
      finishedAt: _at,
      prefix: _lines,
      hostGift: '石子',
      realCount: 4,
    );
    expect(store.updateVisit(forged), isFalse);
    expect(store.visit(value.localKey)!.prefix, hasLength(1));
  });

  test('reception and hiding pause persisted replies and reject pre-switch callbacks', () {
    var value = _visit(store, 'trip', role: VisitSpeaker.host);
    expect(store.startVisit(value), isTrue);
    final late = value.copyWith(prefix: _lines.take(2).toList(), hostGift: '石子');
    store.setReceiveGuests(false);
    store.setReceiveGuests(true);
    expect(store.updateVisit(late, frame: _frame), isFalse);
    value = _append(store, store.visit(value.localKey)!, frame: _frame);
    final queued = store.pendingMail().single.id;
    for (final hidden in [false, true]) {
      if (hidden) {
        store.setHidden(true);
      } else {
        store.setReceiveGuests(false);
      }
      reopen();
      expect(store.pendingMail(), isEmpty);
      expect(store.hasPendingMail(queued), isFalse);
      expect(store.pendingMailById(queued), isNull);
      if (hidden) {
        store.setHidden(false);
      } else {
        store.setReceiveGuests(true);
      }
      expect(store.pendingMail().single.id, queued);
      expect(store.pendingMail().single.frame, _frame);
    }
    store.setReceiveGuests(false);
    value = store.visit(value.localKey)!;
    final closed = value.copyWith(phase: SocialVisitPhase.closed, finishedAt: _at, prefix: _lines, hostGift: '贝壳');
    expect(store.updateVisit(closed), isTrue);
    expect(store.completeVisit(closed, postcard: _postcard(closed), memoryPending: false), isTrue);
    expect(store.snapshot(_at).postcards.single.kind, PostcardKind.received);
    expect(store.pendingMail(), isEmpty);
  });

  test('guest reservations share the local-day cap with legacy visits', () {
    final pending = _visit(store, 'trip');
    expect(store.startVisit(pending), isTrue);
    expect(store.snapshot(_at).neighbors.firstWhere((peer) => peer.card.fishId == 'host').visitsToday, 1);
    final legacy = VisitPostcard(
      id: 'legacy',
      kind: PostcardKind.sent,
      guest: _guest,
      host: _host,
      at: _at,
      report: '回来了。',
      guestGift: '茶',
      hostGift: '石子',
      transcript: _lines,
    );
    expect(() => store.finishVisit(legacy, _frame), _failure(SocialFailure.dailyCapReached));
    store.cancelVisit(pending.localKey);
    expect(store.snapshot(_at).neighbors.firstWhere((peer) => peer.card.fishId == 'host').visitsToday, 0);
    expect(store.startVisit(_visit(store, 'retry')), isTrue);
  });

  test('host admission uses local arrival dates, not a peer-controlled start date', () {
    expect(store.startVisit(_visit(store, 'first', role: VisitSpeaker.host, startedAt: DateTime(2000))), isTrue);
    expect(store.startVisit(_visit(store, 'second', role: VisitSpeaker.host, startedAt: DateTime(2100))), isFalse);
    expect(
      store.startVisit(
        _visit(
          store,
          'tomorrow',
          role: VisitSpeaker.host,
          admittedAt: _at.add(const Duration(days: 1)),
          startedAt: DateTime(2000),
        ),
      ),
      isTrue,
    );
  });

  test('host daily caps use local admission days and keep cancelled admissions charged', () {
    store.setPace(const SocialPace(perNeighborDailyCap: null));
    store.setHostDailyCap(1);
    final midnight = DateTime(_at.year, _at.month, _at.day + 1);
    final before = midnight.subtract(const Duration(milliseconds: 1));
    final first = _visit(store, 'first', role: VisitSpeaker.host, admittedAt: before, startedAt: DateTime(2000));
    expect(store.startVisit(first), isTrue);
    expect(store.startVisit(first), isFalse);
    store.cancelVisit(first.localKey);
    reopen();
    expect(store.hostDailyCapReached(before), isTrue);
    expect(store.hostDailyCapReached(midnight), isFalse);
    expect(store.startVisit(_visit(store, 'next-day', role: VisitSpeaker.host, admittedAt: midnight)), isTrue);
    // A host admission never spends this phone's allowance for going out.
    expect(store.startVisit(_visit(store, 'outgoing', admittedAt: midnight)), isTrue);
    store.setHostDailyCap(null);
    reopen();
    for (var i = 0; i < 6; i++) {
      expect(store.startVisit(_visit(store, 'unlimited-$i', role: VisitSpeaker.host, admittedAt: midnight)), isTrue);
    }
    expect(store.hostDailyCapReached(midnight), isFalse);
  });

  test('existing version-five journals gain a default host cap without resetting saved choices', () {
    store.savePublished(_guest, _wire);
    store.close();
    final old = sqlite3.open('${root.path}/social.sqlite');
    expect(old.userVersion, 5);
    old.execute('''
      DROP TRIGGER changed_host_daily_cap;
      ALTER TABLE settings DROP COLUMN host_daily_cap;
    ''');
    old.close();
    store = SocialStore.open(root.path);
    expect(store.hostDailyCap, 5);
    expect(store.snapshot(_at).hostDailyCap, 5);
    expect(store.snapshot(_at).card!.fishId, _guest.fishId);
    expect(store.snapshot(_at).neighbors, hasLength(2));
    final revision = store.revision;
    store.setHostDailyCap(1);
    expect(store.revision, revision + 1);
    store.setHostDailyCap(1);
    expect(store.revision, revision + 1);
    reopen();
    expect(store.snapshot(_at).hostDailyCap, 1);
    store.setHostDailyCap(null);
    reopen();
    expect(store.hostDailyCap, isNull);
    expect(store.snapshot(_at).hostDailyCap, isNull);
    final reopened = sqlite3.open('${root.path}/social.sqlite');
    expect(reopened.userVersion, 5);
    reopened.close();
  });

  test('a delayed return charges its departure day but schedules from its finish', () {
    final departure = _at.subtract(const Duration(days: 1));
    var value = _visit(store, 'trip', admittedAt: departure, startedAt: departure);
    expect(store.startVisit(value), isTrue);
    for (var i = 0; i < 4; i++) {
      value = _append(store, value);
    }
    expect(store.completeVisit(value, postcard: _postcard(value), memoryPending: false), isTrue);
    reopen();
    int visitsAt(DateTime at) =>
        store.snapshot(at).neighbors.firstWhere((peer) => peer.card.fishId == 'host').visitsToday;
    expect(visitsAt(departure), 1);
    expect(visitsAt(_at), 0);
    expect(store.autoVisitAnchor(_at), value.finishedAt);
  });

  test('roster changes and removing neighbors retire sessions and pending frames', () {
    store.reconcileRoster('first');
    var value = _visit(store, 'trip');
    expect(store.startVisit(value), isTrue);
    value = _append(store, value, frame: _frame);
    expect(store.reconcileRoster('second'), isTrue);
    expect(store.visit(value.localKey)!.phase, SocialVisitPhase.cancelled);
    expect(store.pendingMail(), isEmpty);
    expect(
      store.updateVisit(
        value.copyWith(prefix: _lines.take(2).toList(), hostGift: '石子', realCount: 2),
      ),
      isFalse,
    );
    var next = _visit(store, 'next');
    expect(store.startVisit(next), isTrue);
    next = _append(store, next, frame: _frame);
    store.removeNeighbor('host');
    store.addNeighbor(_host, _wire, _at);
    expect(store.startVisit(_visit(store, 'next')), isFalse);
    expect(store.visit(next.localKey)!.phase, SocialVisitPhase.cancelled);
    expect(store.pendingMail(), isEmpty);
  });

  test('version-four journals migrate with stable defaults and survive reopening', () {
    store.savePublished(_guest, _wire);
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
    old.userVersion = 4;
    old.close();
    store = SocialStore.open(root.path);
    expect(store.snapshot(_at).card!.fishId, _guest.fishId);
    expect(store.snapshot(_at).neighbors, hasLength(2));
    expect(store.receiveGuests, isTrue);
    expect(store.shareVisitMemories, isFalse);
    store.setReceiveGuests(false);
    store.setShareVisitMemories(true);
    reopen();
    expect(store.snapshot(_at).receiveGuests, isFalse);
    expect(store.snapshot(_at).shareVisitMemories, isTrue);
    expect(store.pendingVisits(), isEmpty);
  });
}
