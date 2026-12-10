import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderException;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show SqlError, SqliteException;

import '../../state/easter_egg_state.dart';
import '../../state/workshop_account_state.dart';
import '../../whale_island/whale_island_client.dart';
import '../companion_roster.dart' show currentSocialRosterOwner;
import 'companion_social_roster.dart';
import '../companion_float.dart' show companionPackNameProvider;
import '../companion_state.dart' show companionNameProvider, companionPersonaProvider;
import 'social_card_codec.dart';
import 'social_client.dart';
import 'social_generation.dart' show socialInput;
import 'social_identity.dart';
import 'social_invite_code.dart';
import 'social_mail.dart';
import 'social_public_text.dart';
import 'social_pulse_cadence.dart';
import 'social_room_sync.dart';
import 'social_store.dart';
import 'social_types.dart';

final socialNowProvider = Provider<DateTime Function()>((_) => DateTime.now);
final socialWaitProvider = Provider<Future<void> Function(Duration)>(
  (_) =>
      (delay) => Future<void>.delayed(delay),
);
final socialStoreProvider = FutureProvider<SocialStore>((ref) async {
  final identity = await ref.read(socialIdentityProvider.future);
  final root = Directory('${(await getApplicationSupportDirectory()).path}/companion');
  await root.create(recursive: true);
  if (!ref.mounted) throw const _SocialActionCancelled();
  final store = SocialStore.openForIdentity(root.path, identity.fishId);
  ref.onDispose(store.close);
  return store;
}, retry: (_, _) => null);

class _SocialActionCancelled implements Exception {
  const _SocialActionCancelled();
}

class RealCompanionSocialController extends CompanionSocialController {
  RealCompanionSocialController(this.drafter, this.runner);
  final Provider<SocialCardDrafter> drafter;
  final Provider<VisitRunner> runner;

  late SocialIdentity _self;
  late SocialStore _db;
  SignedSocialCard? _own;
  Future<void>? _opening, _syncing;
  String? _rosterKey;
  int get _rosterEpoch => ref.read(socialRosterChangeProvider);
  Future<void> _tail = Future.value();
  Future<void> _hosting = Future.value();
  CompanionSocialState? _saved;
  int _revision = -1;
  (int, int)? _day;
  bool _drafting = false;
  int _draftTicket = 0;

  /// Withdrawals per neighbor: a scan that began before one doesn't stage.
  final _withdrawals = <String, int>{};
  Future<void>? _pendingDraft;
  SocialOuting? _outing;
  Completer<void>? _visitCancel;
  VisitPostcard? _homecoming;
  SocialFailure? _visitFailure;
  SocialClient get _client => ref.read(socialClientProvider);
  DateTime get _now => ref.read(socialNowProvider)();

  @override
  CompanionSocialState build() {
    // Start measuring elapsed time before the room's first pulse subscription.
    ref.read(socialPulseCadenceProvider);
    syncWhenRoomReopens(ref, _backgroundSync);
    final listener = AppLifecycleListener(
      onResume: () {
        // Historical local dates can change even when today's bounds agree.
        _day = null;
        unawaited(
          _local(() async {
            _render();
            _backgroundSync();
          }).catchError((Object _) {}),
        );
      },
    );
    ref.onDispose(listener.dispose);
    ref.onDispose(_cancelVisit);
    ref.listen(socialRosterChangeProvider, (_, _) {
      // Invalidate work captured by the previous companion immediately. The
      // hosting queue serializes this withdrawal with an earlier in-flight PUT.
      _cancelVisit();
      _cancelDraft();
      unawaited(_local(_applyHosting).catchError((Object _) {}));
      unawaited(_local(_draftRosterIfNeeded).catchError((Object _) {}));
    });
    scheduleMicrotask(_backgroundSync);
    return const CompanionSocialState();
  }

  void _backgroundSync() {
    if (ref.mounted) unawaited(sync().catchError((Object _) {}));
  }

  Future<void> _ready() => _opening ??= _open().catchError((Object e, StackTrace trace) {
    _opening = null;
    Error.throwWithStackTrace(e, trace);
  });

  /// Neither provider retries on its own: a failed load is tried again here,
  /// the next time she opens the porch.
  Future<T> _load<T>(FutureProvider<T> provider) {
    final state = ref.read(provider);
    if (state.hasError && !state.isLoading) ref.invalidate(provider);
    return ref.read(provider.future);
  }

  Future<void> _open() async {
    _self = await _load(socialIdentityProvider);
    _checkLive();
    _db = await _load(socialStoreProvider);
    _checkLive();
    _db.bindIdentity(_self.fishId);
    await _reconcileRoster();
    final epoch = _rosterEpoch;
    final wire = _db.ownWire;
    if (wire != null) {
      final verified = await _client.codec.verify(wire);
      _checkLive(epoch);
      _own = verified;
      if (_own!.signingKey != _self.signingKey || _own!.publicKey != _self.publicKey) {
        throw StateError('The stored card belongs to another identity.');
      }
    }
    // Best effort: publishing also starts from the database's own floor.
    unawaited(_self.preservePublicationTime(_db.lastPublishedAtMs).catchError((Object _) {}));
    _render();
  }

  Future<void> _reconcileRoster() async {
    final epoch = _rosterEpoch;
    final key = await currentSocialRosterOwner();
    _checkLive(epoch);
    _rosterKey = key;
    if (_db.reconcileRoster(key)) {
      _own = null;
      _cancelVisit();
      _cancelDraft();
      _homecoming = null;
      _visitFailure = null;
      _render();
    }
  }

  bool _isCurrent(int? epoch) => ref.mounted && (epoch == null || epoch == _rosterEpoch);

  void _checkLive([int? epoch]) {
    if (!_isCurrent(epoch)) throw const _SocialActionCancelled();
  }

  Future<T?> _ordered<T>(Future<T> Function() action, {bool forCurrentCompanion = false}) {
    final epoch = forCurrentCompanion && ref.mounted ? _rosterEpoch : null;
    final next = _tail.then((_) => _local(action, epoch: epoch));
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<T?> _local<T>(Future<T> Function() action, {int? epoch}) async {
    try {
      _checkLive(epoch);
      await _ready();
      _checkLive(epoch);
      await _reconcileRoster();
      _checkLive(epoch);
      return await action();
    } catch (error) {
      if (error is _SocialActionCancelled || !_isCurrent(epoch)) return null;
      if (error is SocketException || error is TimeoutException) {
        throw const SocialException(SocialFailure.offline);
      }
      rethrow;
    }
  }

  void _render() {
    if (!ref.mounted) return;
    final now = _now.toLocal();
    _db.expirePendingPairs(now);
    final day = SocialStore.localDay(now);
    final (revision: revision, pendingHosting: hosting) = _db.snapshotMetadata;
    final pending = hosting != null;
    if (_revision != revision || day != _day) {
      _saved = _db.snapshot(now);
      _revision = revision;
      _day = day;
    } else if (state.hostingPending == pending &&
        state.drafting == _drafting &&
        state.outing == _outing &&
        state.homecoming == _homecoming &&
        state.visitFailure == _visitFailure) {
      return;
    }
    _updateState(_saved!, hostingPending: pending);
  }

  void _updateState(CompanionSocialState s, {required bool hostingPending}) {
    state = CompanionSocialState(
      ready: true,
      card: s.card,
      hostingPending: hostingPending,
      draft: s.draft,
      neighbors: s.neighbors,
      pendingPairs: s.pendingPairs,
      postcards: s.postcards,
      pace: s.pace,
      hidden: s.hidden,
      sharePulse: s.sharePulse,
      drafting: _drafting,
      outing: _outing,
      homecoming: _homecoming,
      visitFailure: _visitFailure,
    );
  }

  T _model<T>(Provider<T> provider) {
    try {
      return ref.read(provider);
    } on ProviderException catch (error) {
      if (error.exception is! UnimplementedError) rethrow;
      throw const SocialException(SocialFailure.noModel);
    } on UnimplementedError {
      throw const SocialException(SocialFailure.noModel);
    }
  }

  SignedSocialCard _published() => _own ?? (throw StateError('Publish a social card first.'));

  @override
  Future<void> draftCard() => _local(_startDraft, epoch: ref.mounted ? _rosterEpoch : null);

  void _cancelDraft() {
    _draftTicket++;
    _pendingDraft = null;
    _drafting = false;
  }

  Future<void> _startDraft() {
    final ticket = ++_draftTicket;
    return _pendingDraft = _draft(ticket).whenComplete(() {
      if (_draftTicket == ticket) _pendingDraft = null;
    });
  }

  Future<void> _draftRosterIfNeeded() async {
    if (_rosterKey != null && _db.needsRosterDraft) await (_pendingDraft ?? _startDraft());
  }

  Future<void> _draft(int ticket) async {
    if (_rosterKey == null && _db.rosterGeneration > 0) return;
    final epoch = _rosterEpoch;
    _drafting = true;
    try {
      _render();
    } catch (_) {
      _drafting = false;
      rethrow;
    }
    var saved = false;
    try {
      await Future.wait([
        ref.read(companionNameProvider.notifier).ready,
        ref.read(companionPersonaProvider.notifier).ready,
        ref.read(workshopAccountProvider.notifier).ready,
      ]);
      _checkLive(epoch);
      final name = ref.read(companionNameProvider) ?? await ref.read(companionPackNameProvider.future) ?? '';
      await _reconcileRoster();
      _checkLive(epoch);
      if (ticket != _draftTicket) return;
      final login = ref.read(workshopAccountProvider).login;
      // Account handles are only a default: keep redacted ones off the public card.
      final alias = login != null && socialInput(socialPublicText(login)) == login ? login : null;
      final base = SocialCard(
        fishId: _self.fishId,
        fishName: socialPublicText(name),
        ownerAlias: alias ?? '',
        githubLogin: alias,
      );
      final persona = socialPublicText(ref.read(companionPersonaProvider).custom);
      final card = await _model(drafter).draft(base: base, persona: persona, variant: _db.nextDraftVariant());
      await _reconcileRoster();
      _checkLive(epoch);
      if (ticket != _draftTicket) return;
      _db.saveDraft(
        SocialCard(
          fishId: base.fishId,
          fishName: socialPublicName(name.isEmpty ? card.fishName : name),
          ownerAlias: socialPublicName(card.ownerAlias),
          githubLogin: alias,
          publicPersona: socialPublicText(card.publicPersona),
          tags: card.tags.map(socialPublicText).toList(),
          greetingLine: socialPublicText(card.greetingLine),
        ),
      );
      saved = true;
    } catch (error) {
      if (ticket != _draftTicket || !_isCurrent(epoch)) return;
      if (error is UnimplementedError) throw const SocialException(SocialFailure.noModel);
      rethrow;
    } finally {
      if (ticket == _draftTicket) {
        _drafting = false;
        if (saved) {
          _render();
        } else if (ref.mounted) {
          _updateState(state, hostingPending: state.hostingPending);
        }
      }
    }
  }

  @override
  Future<void> publishCard(SocialCard card) => _ordered(() async {
    final epoch = _rosterEpoch;
    final generation = _db.rosterGeneration;
    if ((_rosterKey == null && generation > 0) || (card.localDraftGeneration ?? 0) != generation) {
      return;
    }
    requirePublicText(socialCardText(card));
    await Future.wait([ref.read(workshopAccountProvider.notifier).ready, ref.read(easterEggProvider.notifier).ready]);
    _checkLive(epoch);
    final account = ref.read(workshopAccountProvider);
    final record = ref.read(easterEggProvider).stargazer;
    Map<String, dynamic>? island;
    if (account.credential != null &&
        record != null &&
        record.hasClaimedIsland &&
        account.id == record.githubId &&
        card.githubLogin == account.login) {
      final claim = await ref.read(whaleIslandClientProvider).claim(account.credential!.token, fishId: _self.fishId);
      _checkLive(epoch);
      if (claim.githubId == record.githubId &&
          claim.workerSignature != null &&
          identical(account.credential, ref.read(workshopAccountProvider).credential)) {
        requirePublicText([claim.handle]);
        island = claim.toJson();
      }
    }
    final stamp = await _self.nextPublicationTime(_now.millisecondsSinceEpoch, after: _db.lastPublishedAtMs);
    _checkLive(epoch);
    final signed = await _client.codec.sign(card, _self, updatedAtMs: stamp, whaleIsland: island);
    _checkLive(epoch);
    final updates = <String, Uint8List>{};
    if (!state.hidden) {
      for (final peer in state.neighbors) {
        final wire = _db.neighborWire(peer.card.fishId);
        if (wire == null) continue;
        final to = await _client.codec.verify(wire);
        _checkLive(epoch);
        updates[peer.card.fishId] = sealSocialMail(
          self: _self,
          from: signed,
          to: to,
          kind: 'card',
          at: stamp,
          body: const {},
        );
      }
    }
    // A failed handoff can persist without a completed-change notification.
    await _reconcileRoster();
    _checkLive(epoch);
    if (_db.rosterGeneration != generation) return;
    _db.savePublished(signed.card, signed.json, updates: updates);
    _cancelDraft();
    _own = signed;
    _render();
    await _applyHosting();
    // Public hosting is complete. Each peer update can retry on next sync.
    await _drainOutbox();
  }, forCurrentCompanion: true);

  Future<void> _applyHosting() {
    final next = _hosting.then((_) => _writeHosting());
    _hosting = next.catchError((Object _) {});
    return next;
  }

  Future<void> _writeHosting() async {
    // A handoff that failed unnoticed must not let the old card go out.
    await _reconcileRoster();
    _checkLive();
    final rev = _db.pendingHosting;
    if (rev == null) return;
    if (_db.hidden || _own == null) {
      try {
        await _client.deleteCard(_self);
      } on SocialClientException catch (e) {
        if (e.code != 'not_found') rethrow;
      }
    } else if (_own case final card?) {
      await _client.putCard(_self, card);
    }
    _checkLive();
    _db.hostingApplied(rev);
    _render();
  }

  @override
  Future<SocialInvite?> createInvite() => _ordered<SocialInvite?>(() async {
    final epoch = _rosterEpoch;
    final generation = _db.rosterGeneration;
    _published();
    if (state.hidden) throw const SocialException(SocialFailure.neighborGone);
    await _applyHosting();
    await _reconcileRoster();
    _checkLive(epoch);
    if (_db.rosterGeneration != generation) {
      // Withdraw a card a PUT already in flight may have hosted for her.
      await _applyHosting();
      return null;
    }
    if (state.hidden) throw const SocialException(SocialFailure.neighborGone);
    final code = SocialInviteCode.create(_self);
    final until = _now.add(SocialStore.inviteLifetime);
    _db.issueInvite(code.token, until);
    return SocialInvite(link: code.link, expiresAt: until);
  }, forCurrentCompanion: true);

  @override
  Future<SocialPendingPair?> acceptInvite(String text) async {
    final code = SocialInviteCode.fromText(text);
    final withdrawals = _withdrawals[code?.fishId] ?? 0;
    return _ordered<SocialPendingPair?>(() async {
      final epoch = _rosterEpoch;
      final generation = _db.rosterGeneration;
      final from = _published();
      if (code == null) throw const SocialException(SocialFailure.inviteInvalid);
      if (code.fishId == _self.fishId) throw const SocialException(SocialFailure.ownInvite);
      if (_db.scannedInviteUsed(code.fishId, code.token)) throw const SocialException(SocialFailure.inviteUsed);
      if (_db.isBlocked(code.fishId)) throw const SocialException(SocialFailure.neighborGone);
      final to = await _client.getCard(code.fishId);
      await _reconcileRoster();
      _checkLive(epoch);
      if (_db.rosterGeneration != generation) return null;
      if (to == null) throw const SocialException(SocialFailure.neighborGone);
      if (to.signingKey != code.signingKey || to.publicKey != code.publicKey) {
        throw const SocialException(SocialFailure.inviteInvalid);
      }
      final now = _now;
      final frame = sealSocialMail(
        self: _self,
        from: from,
        to: to,
        kind: 'pair',
        at: now.millisecondsSinceEpoch,
        body: {'token': code.token},
      );
      if ((_withdrawals[code.fishId] ?? 0) != withdrawals) return null;
      final id = _db.stagePair(to.card, to.json, now, frame, token: code.token);
      _render();
      if (id != null) {
        final pending = _db.pendingMailById(id);
        if (pending == null) return null;
        await _client.postMail(pending.fishId, pending.frame);
        _checkLive(epoch);
        _db.mailSent(id);
      }
      _render();
      return state.pendingPairs.where((pair) => pair.card.fishId == code.fishId).firstOrNull;
    }, forCurrentCompanion: true);
  }

  SocialNeighbor _visitNeighbor(String fishId) {
    final peer = state.neighbors.firstWhere(
      (n) => n.card.fishId == fishId,
      orElse: () => throw const SocialException(SocialFailure.neighborGone),
    );
    final cap = state.pace.perNeighborDailyCap;
    if (cap != null && peer.visitsToday >= cap) throw const SocialException(SocialFailure.dailyCapReached);
    return peer;
  }

  @override
  Future<void> sync() => _syncing ??= _ordered(_poll).whenComplete(() => _syncing = null).then((_) async {
    if (ref.mounted) await _local(_draftRosterIfNeeded);
  });

  Future<void> _poll() async {
    _render();
    // A full outbound mailbox must not prevent this phone from receiving.
    SocialException? pending;
    try {
      await _applyHosting();
    } on SocialException catch (e) {
      pending = e;
    }
    final delayed = <String>{};
    final first = await _drainOutbox(delayed: delayed);
    pending ??= first;
    final frames = await _client.fetchMail(_self);
    final ack = <String>[];
    for (final item in frames) {
      _checkLive();
      SocialMail mail;
      try {
        mail = await openSocialMail(_self, item.body, codec: _client.codec);
      } on FormatException {
        ack.add(item.id);
        continue;
      }
      // A handoff may have persisted while the frame was being authenticated.
      await _reconcileRoster();
      _checkLive();
      if (_receive(mail)) ack.add(item.id);
    }
    _render();
    await _client.ackMail(_self, ack);
    _checkLive();
    if (frames.isNotEmpty) {
      final next = await _drainOutbox(delayed: delayed);
      pending ??= next;
    }
    if (pending != null) throw pending;
    await _autoVisit();
  }

  Future<SocialException?> _drainOutbox({Set<String>? delayed}) async {
    SocialException? first;
    delayed ??= <String>{};
    for (final item in _db.pendingMail()) {
      _checkLive();
      // A preceding request may have completed after a persisted handoff.
      await _reconcileRoster();
      // A preceding hosting or mail request may have crossed this deadline.
      _db.expirePendingPairs(_now);
      if (delayed.contains(item.fishId) || !_db.hasPendingMail(item.id)) continue;
      var frame = item.frame;
      if (item.pairToken case final token?) {
        final wire = _db.neighborWire(item.fishId);
        if (wire == null) {
          // A redelivered request for a neighbor the person has since removed.
          _db.mailSent(item.id);
          continue;
        }
        final to = await _client.codec.verify(wire);
        _checkLive();
        await _reconcileRoster();
        final from = _own;
        if (from == null || !_db.hasPendingMail(item.id)) continue;
        frame = sealSocialMail(
          self: _self,
          from: from,
          to: to,
          kind: 'pair_ok',
          at: _now.millisecondsSinceEpoch,
          body: {'token': token},
        );
      }
      try {
        await _client.postMail(item.fishId, frame);
        _checkLive();
        _db.mailSent(item.id);
      } on SocialException catch (e) {
        delayed.add(item.fishId);
        first ??= e;
      }
    }
    _render();
    return first;
  }

  bool _receive(SocialMail mail) {
    final from = mail.from;
    final id = from.card.fishId;
    final self = _own;
    if (id == _self.fishId || _db.isBlocked(id)) return true;
    if (mail.kind == 'pair') {
      // A switched companion needs an approved card before signing the
      // refusal of a revoked code. Keep the frame available until then.
      if (self == null) return false;
      final reply = sealSocialMail(
        self: _self,
        from: self,
        to: from,
        kind: 'pair_ok',
        at: _now.millisecondsSinceEpoch,
        body: {'token': mail.body['token']},
      );
      _db.redeemInvite(
        mail.body['token']! as String,
        from.card,
        from.json,
        _now,
        reply,
        rejection: (failure) => sealSocialMail(
          self: _self,
          from: self,
          to: from,
          kind: 'pair_no',
          at: _now.millisecondsSinceEpoch,
          body: {
            'token': mail.body['token'],
            'reason': switch (failure) {
              SocialFailure.inviteExpired => 'expired',
              SocialFailure.inviteUsed => 'used',
              _ => 'invalid',
            },
          },
        ),
      );
      return true;
    }
    if (mail.kind == 'pair_ok') {
      _db.confirmStagedPair(from.card, from.json, token: mail.body['token']! as String, now: _now);
      return true;
    }
    if (mail.kind == 'pair_no') {
      _db.refuseStagedPair(
        from.card,
        from.json,
        token: mail.body['token']! as String,
        reason: switch (mail.body['reason']) {
          'expired' => SocialFailure.inviteExpired,
          'used' => SocialFailure.inviteUsed,
          _ => SocialFailure.inviteInvalid,
        },
        now: _now,
      );
      return true;
    }
    if (!_db.hasNeighbor(id)) return true;
    _db.updateNeighbor(from.card, from.json);
    if (mail.kind != 'postcard') return true;
    // The relay does not carry a host-card version. While a fresh outfit is
    // awaiting approval, use only the prior local projection for the journal.
    final journalHost = self?.card ?? _db.journalHost;
    if (journalHost == null) return false;
    final body = mail.body;
    final lines = body['transcript']! as List;
    _db.receivePostcard(
      VisitPostcard(
        id: body['id']! as String,
        kind: PostcardKind.received,
        guest: from.card,
        host: journalHost,
        at: DateTime.fromMillisecondsSinceEpoch(body['at']! as int),
        report: body['reportForHostOwner']! as String,
        guestGift: body['guestGift']! as String,
        hostGift: body['hostGift']! as String,
        transcript: [
          for (final line in lines)
            VisitLine(VisitSpeaker.values.byName(line['speaker'] as String), line['text'] as String),
        ],
      ),
    );
    return true;
  }

  @override
  Future<void> sendVisit(String fishId, {required VisitGift gift, String? note}) =>
      _ordered(() => _depart(fishId, gift, note), forCurrentCompanion: true);

  /// [wanted], for an automatic outing, is asked once the lookups are done:
  /// the pace may have changed while they were out.
  Future<void> _depart(String fishId, VisitGift gift, String? note, {bool Function()? wanted}) async {
    final epoch = _rosterEpoch;
    _render();
    if (_outing != null) throw const SocialException(SocialFailure.outingUnderway);
    _visitNeighbor(fishId);
    if (note != null) requirePublicText([note]);
    final from = _published();
    final hosted = await _client.getCard(fishId);
    _checkLive(epoch);
    if (hosted == null) throw const SocialException(SocialFailure.neighborGone);
    _db.updateNeighbor(hosted.card, hosted.json);
    final wire = _db.neighborWire(fishId);
    if (wire == null) throw const SocialException(SocialFailure.neighborGone);
    final cached = canonicalSocialJson(wire) == hosted.canonical ? hosted : await _client.codec.verify(wire);
    await _reconcileRoster();
    _checkLive(epoch);
    // Reconciliation may withdraw the card without advancing the notifier epoch.
    if (_own != from) return;
    if (wanted != null && !wanted()) return;
    _render();
    final visitor = _model(runner);
    final trip = SocialOuting(neighbor: _visitNeighbor(fishId), gift: gift, startedAt: _now);
    final previousHomecoming = _homecoming;
    final previousFailure = _visitFailure;
    _outing = trip;
    _homecoming = null;
    _visitFailure = null;
    try {
      _render();
    } catch (_) {
      _outing = null;
      _homecoming = previousHomecoming;
      _visitFailure = previousFailure;
      rethrow;
    }
    unawaited(_travel(trip, visitor, from, cached, note));
  }

  Future<void> _travel(
    SocialOuting trip,
    VisitRunner visitor,
    SignedSocialCard guest,
    SignedSocialCard host,
    String? note,
  ) async {
    final elapsed = Stopwatch()..start();
    final wait = ref.read(socialWaitProvider);
    final cancel = _visitCancel = Completer<void>();
    try {
      final result = await visitor.run(guest: guest.card, host: host.card, gift: trip.gift, note: note, cancel: cancel);
      if (!ref.mounted || _outing != trip) return;
      requirePublicText([
        result.reportForHostOwner,
        result.guestGift,
        result.hostGift,
        ...result.transcript.map((line) => line.text),
      ]);
      final left = const Duration(minutes: 1) - elapsed.elapsed;
      if (left > Duration.zero) await wait(left);
      if (!ref.mounted || _outing != trip) return;
      await _ordered(() async {
        if (_outing != trip) return;
        final at = _now;
        final postcard = VisitPostcard(
          id: randomSocialId(),
          kind: PostcardKind.sent,
          guest: guest.card,
          host: host.card,
          at: at,
          report: result.reportForGuestOwner,
          guestGift: result.guestGift,
          hostGift: result.hostGift,
          transcript: result.transcript,
          read: true,
        );
        final frame = sealSocialMail(
          self: _self,
          from: guest,
          to: host,
          kind: 'postcard',
          at: at.millisecondsSinceEpoch,
          body: {
            'id': postcard.id,
            'at': at.millisecondsSinceEpoch,
            'reportForHostOwner': result.reportForHostOwner,
            'guestGift': result.guestGift,
            'hostGift': result.hostGift,
            'transcript': [
              for (final line in result.transcript) {'speaker': line.speaker.name, 'text': line.text},
            ],
          },
        );
        _db.finishVisit(postcard, frame);
        _outing = null;
        _homecoming = postcard;
        try {
          _render();
        } on SqliteException catch (error) {
          // The committed result can still be read while another writer holds a reservation.
          if (error.resultCode == SqlError.SQLITE_BUSY && ref.mounted) {
            _updateState(_db.snapshot(_now), hostingPending: _db.pendingHosting != null);
          }
          rethrow;
        }
        await _drainOutbox();
      });
    } catch (e) {
      if (ref.mounted && _outing == trip) {
        _outing = null;
        _visitFailure = e is SocialException ? e.failure : SocialFailure.visitFailed;
        // Report the failed trip even when the database is still unavailable.
        _updateState(state, hostingPending: state.hostingPending);
      }
    } finally {
      if (identical(_visitCancel, cancel)) _visitCancel = null;
    }
  }

  void _cancelVisit() {
    _outing = null;
    final cancel = _visitCancel;
    _visitCancel = null;
    cancel?.complete();
  }

  Future<void> _autoVisit() async {
    if (_outing != null || _own == null) return;
    // The saved pace: setPace doesn't wait for this, and the view may lag it.
    final pace = _db.pace;
    bool unchanged() {
      final now = _db.pace;
      return now.pace == pace.pace &&
          now.customDays == pace.customDays &&
          now.perNeighborDailyCap == pace.perNeighborDailyCap;
    }

    final days = switch (pace.pace) {
      VisitPace.manual => 0,
      VisitPace.daily => 1,
      VisitPace.everyThreeDays => 3,
      VisitPace.weekly => 7,
      VisitPace.custom => pace.customDays,
    };
    if (days < 1) return;
    final last = _db.autoVisitAnchor(_now);
    // Compare civil dates without counting 23/25-hour DST days as partial days.
    DateTime date(DateTime t) {
      final d = t.toLocal();
      return DateTime.utc(d.year, d.month, d.day);
    }

    if (last != null && date(_now).difference(date(last)).inDays < days) return;
    final peers =
        state.neighbors
            .where((p) => pace.perNeighborDailyCap == null || p.visitsToday < pace.perNeighborDailyCap!)
            .toList()
          ..sort(
            (a, b) => a.lastVisitAt == null
                ? (b.lastVisitAt == null ? a.pairedAt.compareTo(b.pairedAt) : -1)
                : b.lastVisitAt == null
                ? 1
                : a.lastVisitAt!.compareTo(b.lastVisitAt!),
          );
    for (final peer in peers) {
      try {
        final gift = VisitGift.values[Random.secure().nextInt(VisitGift.values.length)];
        await _depart(peer.card.fishId, gift, null, wanted: unchanged);
        return;
      } on SocialException catch (e) {
        if (e.failure != SocialFailure.neighborGone) rethrow;
      }
      if (!unchanged()) return;
    }
  }

  @override
  void acknowledgeHomecoming() {
    if (!ref.mounted || (_homecoming == null && _visitFailure == null)) return;
    _homecoming = null;
    _visitFailure = null;
    _updateState(state, hostingPending: state.hostingPending);
  }

  @override
  Future<void> markRead(String postcardId) => _local(() async {
    _db.markRead(postcardId);
    _render();
  });

  @override
  Future<void> keepPostcard(String postcardId) => _local(() async {
    _db.keepPostcard(postcardId);
    _render();
  });

  @override
  Future<void> setPace(SocialPace pace) => _local(() async {
    _db.setPace(pace);
    _render();
  });

  @override
  Future<void> setSharePulse(bool on) => _local(() async {
    _db.setSharePulse(on);
    _render();
  });

  @override
  Future<void> setHidden(bool on) => _local(() async {
    _db.setHidden(on);
    _render();
    await _applyHosting();
  });

  @override
  Future<void> dismissPendingPair(String fishId) {
    _withdrawals.update(fishId, (n) => n + 1, ifAbsent: () => 1);
    return _local(() async {
      _db.dismissPendingPair(fishId);
      _render();
    });
  }

  @override
  Future<void> setPinned(String fishId, {required bool pinned}) => _local(() async {
    _db.setPinned(fishId, pinned: pinned, now: _now);
    _render();
  });

  @override
  Future<void> removeNeighbor(String fishId, {bool block = false}) {
    _withdrawals.update(fishId, (n) => n + 1, ifAbsent: () => 1);
    return _local(() async {
      _db.removeNeighbor(fishId, block: block);
      if (_outing?.neighbor.card.fishId == fishId) _cancelVisit();
      _render();
    });
  }
}
