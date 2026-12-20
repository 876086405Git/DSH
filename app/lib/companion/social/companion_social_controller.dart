import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show AppLifecycleListener, StringCharacters;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderException;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show SqlError, SqliteException;

import '../../state/easter_egg_state.dart';
import '../../state/slim_mode_state.dart';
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
import 'social_model_transport.dart' show socialLanguage;
import 'social_public_text.dart';
import 'social_pulse_cadence.dart';
import 'social_room_sync.dart';
import 'social_store.dart';
import 'social_types.dart';
import 'social_visit.dart';
import 'social_visit_mail.dart';
import 'social_visit_memory.dart';
import 'visit_memory_text.dart';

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

  (SocialIdentity, SocialStore)? _opened;
  SocialIdentity get _self => _opened!.$1;
  SocialStore get _db => _opened!.$2;
  int _generation = 0;
  SignedSocialCard? _own;
  Future<void>? _opening, _syncing;
  String? _rosterKey;
  int get _rosterEpoch => ref.read(socialRosterChangeProvider);
  Future<void> _tail = Future.value();
  // Preserve card-write order across rebuilds, including an in-flight PUT.
  Future<void> _hosting = Future.value();
  CompanionSocialState? _saved;
  int _revision = -1;
  (int, int)? _day;
  bool _drafting = false;
  int _draftTicket = 0;

  /// Withdrawals per neighbor: a scan that began before one doesn't stage.
  final _withdrawals = <String, int>{};
  Future<void>? _draftAttempt;
  SocialOuting? _outing;
  SocialOuting? _dialogueOuting;
  Future<void>? _dialogues;
  Completer<void>? _dialogueCancel;
  Completer<void>? _sharedMemoryCancel;
  SocialVisit? _workingDialogue;
  bool _resumeAgain = false;
  final _failedDialogueTurns = <(String, int)>{};
  Completer<void>? _visitCancel;
  VisitPostcard? _homecoming;
  SocialFailure? _visitFailure;
  SocialClient get _client => ref.read(socialClientProvider);
  DateTime get _now => ref.read(socialNowProvider)();

  @override
  CompanionSocialState build() {
    _generation++;
    _opened = null;
    _own = null;
    _opening = _syncing = null;
    _tail = Future.value();
    _saved = null;
    _revision = -1;
    _day = null;
    _rosterKey = null;
    _cancelDraft();
    _dialogues = null;
    _dialogueOuting = null;
    _workingDialogue = null;
    _dialogueCancel = _sharedMemoryCancel = null;
    _resumeAgain = false;
    _failedDialogueTurns.clear();
    _withdrawals.clear();
    _homecoming = null;
    _visitFailure = null;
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
    ref.onDispose(() {
      _generation++;
      _cancelVisit();
      _cancelDraft();
    });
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
    if (_isCurrent(null)) unawaited(sync().catchError((Object _) {}));
  }

  Future<void> _ready() => _opening ??= _open().catchError((Object e, StackTrace trace) {
    if (_ownGeneration) _opening = null;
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
    final self = await _load(socialIdentityProvider);
    _checkLive();
    final db = await _load(socialStoreProvider);
    _checkLive();
    _opened = (self, db);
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

  // A Notifier is reused after invalidation. Async work keeps the build that
  // started it, including queued work whose callback has not run yet.
  T _inGeneration<T>(T Function() action) =>
      runZoned(action, zoneValues: {this: Zone.current[this] ?? _generation});

  /// Bookkeeping (what is running, what is open) belongs to the build that
  /// started it, whether or not she is shown right now.
  bool get _ownGeneration => (Zone.current[this] ?? _generation) == _generation;

  bool _isCurrent(int? epoch) =>
      _ownGeneration &&
      ref.mounted &&
      ref.read(slimModeProvider).shows(SlimFeature.companion) &&
      (epoch == null || epoch == _rosterEpoch);

  void _checkLive([int? epoch]) {
    if (!_isCurrent(epoch)) throw const _SocialActionCancelled();
  }

  Future<T?> _ordered<T>(Future<T> Function() action, {bool forCurrentCompanion = false}) => _inGeneration(() {
    final epoch = forCurrentCompanion && ref.mounted ? _rosterEpoch : null;
    final next = _tail.then((_) => _local(action, epoch: epoch));
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  });

  Future<T?> _local<T>(Future<T> Function() action, {int? epoch}) => _inGeneration(() async {
    try {
      _checkLive(epoch);
      await ref.read(slimModeProvider.notifier).ready;
      _checkLive(epoch);
      await _ready();
      _checkLive(epoch);
      await _reconcileRoster();
      _checkLive(epoch);
      return await action();
    } catch (error) {
      if (error is _SocialActionCancelled || !_isCurrent(epoch)) return null;
      if (error is SocketException ||
          error is TimeoutException ||
          error is WhaleIslandClaimException && error.error == WhaleIslandClaimError.networkError) {
        throw const SocialException(SocialFailure.offline);
      }
      rethrow;
    }
  });

  void _render() {
    if (!_isCurrent(null)) return;
    final now = _now.toLocal();
    _db.expirePendingPairs(now);
    final day = SocialStore.localDay(now);
    final (revision: revision, pendingHosting: hosting) = _db.snapshotMetadata;
    final pending = hosting != null;
    if (_revision != revision || day != _day) {
      _saved = _db.snapshot(now);
      final visits = _db.pendingVisits();
      final revisions = {for (final visit in visits) (visit.localKey, visit.revision)};
      _failedDialogueTurns.removeWhere((turn) => !revisions.contains(turn));
      final trip = visits.where((visit) => visit.selfRole == VisitSpeaker.guest).firstOrNull;
      final peer = trip == null
          ? null
          : _saved!.neighbors.where((neighbor) => neighbor.card.fishId == trip.peerFishId).firstOrNull;
      _dialogueOuting = trip == null || peer == null
          ? null
          : SocialOuting(
              neighbor: peer,
              gift: trip.gift,
              startedAt: trip.startedAt,
              visitId: trip.id,
              transcript: trip.prefix,
              waitingForReply: trip.phase == SocialVisitPhase.active && trip.prefix.length.isOdd,
            );
      _revision = revision;
      _day = day;
    } else if (state.ready &&
        state.hostingPending == pending &&
        state.drafting == _drafting &&
        state.outing == (_outing ?? _dialogueOuting) &&
        state.homecoming == _homecoming &&
        state.hasRetryableVisits == _failedDialogueTurns.isNotEmpty &&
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
      receiveGuests: s.receiveGuests,
      hostDailyCap: s.hostDailyCap,
      shareVisitMemories: s.shareVisitMemories,
      hasRetryableVisits: _failedDialogueTurns.isNotEmpty,
      drafting: _drafting,
      outing: _outing ?? _dialogueOuting,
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
    _draftAttempt = null;
    _drafting = false;
  }

  Future<void> _startDraft() {
    final ticket = ++_draftTicket;
    var unavailable = false;
    return _draftAttempt = _draft(ticket)
        .catchError((Object error, StackTrace trace) {
          unavailable =
              error is SocialException &&
              const {
                SocialFailure.noModel,
                SocialFailure.draftFailed,
                SocialFailure.privateText,
              }.contains(error.failure);
          Error.throwWithStackTrace(error, trace);
        })
        .whenComplete(() {
          if (_draftTicket == ticket && !unavailable) _draftAttempt = null;
        });
  }

  Future<void> _draftRosterIfNeeded() async {
    if (_rosterKey != null && _db.needsRosterDraft && (_draftAttempt == null || _drafting)) {
      await (_draftAttempt ?? _startDraft());
    }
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
          fishName: socialPublicName(socialInput(name.isEmpty ? card.fishName : name)),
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
  Future<void> sync() => _inGeneration(() => _syncing ??= _ordered(_poll)
      .whenComplete(() {
        if (!_ownGeneration) return;
        _syncing = null;
        // A porch that failed to open is retried by the caller's next sync, not behind its back.
        if (ref.mounted && _opening != null) _resumeDialogues();
      })
      .then((_) async {
        if (_isCurrent(null)) await _local(_draftRosterIfNeeded);
      }));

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
    // Read before anything expires: a reply the relay took in time still
    // counts when she reopens the app after the visit's deadline.
    final readStartedAt = _now;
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
      if (mail.kind == 'visit_open' && delayed.contains(mail.from.card.fishId)) continue;
      try {
        if (await _receive(mail, arrivedAt: DateTime.fromMillisecondsSinceEpoch(item.at))) ack.add(item.id);
      } on SocialException catch (e) {
        delayed.add(mail.from.card.fishId);
        pending ??= e;
      }
    }
    _checkLive();
    _expireDialogues(readStartedAt);
    _render();
    await _client.ackMail(_self, ack);
    _checkLive();
    final delivery = await _drainOutbox(delayed: delayed);
    pending ??= delivery;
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
      _db.expirePendingPairs(_now);
      if (delayed.contains(item.fishId) || !_db.hasPendingMail(item.id)) continue;
      if (item.visitKey case final key?) {
        final visit = _db.visit(key)!;
        if (visit.selfRole == VisitSpeaker.guest &&
            visit.phase == SocialVisitPhase.active &&
            !_now.isBefore(visit.deadline)) {
          continue;
        }
      }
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
      if (_client.mailCoolingDown) break;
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

  Future<bool> _receive(SocialMail mail, {required DateTime arrivedAt}) async {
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
      _db.confirmStagedPair(
        from.card,
        from.json,
        token: mail.body['token']! as String,
        now: _now,
        cardUpdate: self == null
            ? null
            : () => sealSocialMail(
                self: _self,
                from: self,
                to: from,
                kind: 'card',
                at: _now.millisecondsSinceEpoch,
                body: const {},
              ),
      );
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
    if (mail.kind.startsWith('visit_')) return _receiveDialogue(mail, arrivedAt);
    if (mail.kind != 'postcard') return true;
    final visit = _db.visit('received.$id.${mail.body['id']}');
    if (visit != null) {
      if (visit.phase == SocialVisitPhase.active && _dialogueSender(visit, from)) {
        // An older postcard can overtake the ending. It authenticates its
        // sender, but proves no extra real turns beyond our common prefix.
        final ending = <String, Object?>{...mail.body, 'realCount': visit.realCount};
        try {
          checkSocialVisitContent('visit_end', ending);
          _closeDialogue(visit, ending);
        } on FormatException {
          // Keep the accepted dialogue for its valid ending.
        }
      }
      return true;
    }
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
    if (_outing != null || _dialogueOuting != null) throw const SocialException(SocialFailure.outingUnderway);
    _visitNeighbor(fishId);
    if (note != null) requirePublicText([note]);
    final from = _published();
    final hosted = await _client.getCard(fishId);
    _checkLive(epoch);
    final visitor = _model(runner);
    if (hosted == null && visitor is! AsyncVisitRunner) throw const SocialException(SocialFailure.neighborGone);
    if (hosted != null) _db.updateNeighbor(hosted.card, hosted.json);
    final wire = _db.neighborWire(fishId);
    if (wire == null) throw const SocialException(SocialFailure.neighborGone);
    final cached = hosted != null && canonicalSocialJson(wire) == hosted.canonical
        ? hosted
        : await _client.codec.verify(wire);
    await _reconcileRoster();
    _checkLive(epoch);
    // Reconciliation may withdraw the card without advancing the notifier epoch.
    if (_own != from) return;
    if (wanted != null && !wanted()) return;
    _render();
    if (visitor is AsyncVisitRunner) {
      await _beginDialogue(from, cached, gift, note, fallback: hosted == null, wanted: wanted);
      return;
    }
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

  Future<void> _beginDialogue(
    SignedSocialCard guest,
    SignedSocialCard host,
    VisitGift gift,
    String? note, {
    required bool fallback,
    bool Function()? wanted,
  }) async {
    if (note != null && note.characters.length > 40) throw const SocialException(SocialFailure.visitFailed);
    final epoch = _rosterEpoch;
    final generation = _db.rosterGeneration;
    final memory = ref.read(socialVisitMemoryProvider);
    final scope = await memory?.capture(rosterKey: _rosterKey);
    _checkLive(epoch);
    if (_own != guest || _db.rosterGeneration != generation || (wanted != null && !wanted())) return;
    final now = _now;
    final id = randomSocialId();
    final visit = SocialVisit(
      id: id,
      localKey: id,
      selfRole: VisitSpeaker.guest,
      guest: guest.card,
      host: host.card,
      guestWire: guest.canonical,
      hostWire: host.canonical,
      rosterGeneration: generation,
      admittedAt: now,
      startedAt: now,
      deadline: now.add(const Duration(hours: 24)),
      phase: fallback ? SocialVisitPhase.fallback : SocialVisitPhase.active,
      gift: gift,
      note: note,
      memoryScope: scope,
    );
    if (!_dialogueFits(visit)) throw const SocialException(SocialFailure.visitFailed);
    if (!_db.startVisit(visit)) return;
    _homecoming = null;
    _visitFailure = null;
    _render();
    _resumeDialogues();
  }

  Future<bool> _receiveDialogue(SocialMail mail, DateTime arrivedAt) async {
    final body = mail.body;
    final id = body['id']! as String;
    if (mail.kind == 'visit_open') {
      final self = _own;
      final key = 'received.${mail.from.card.fishId}.$id';
      if (self == null ||
          _db.hidden ||
          self.json['updatedAtMs'] != body['hostStamp'] ||
          _db.visit(key) != null ||
          _db.hasVisitReceipt(key)) {
        return true;
      }
      if (!_db.receiveGuests || _db.hostDailyCapReached(_now)) {
        // Keep the opening unacknowledged if this reply cannot be delivered.
        if (_client.mailCoolingDown) return false;
        final frame = sealSocialMail(
          self: _self,
          from: self,
          to: mail.from,
          kind: 'visit_decline',
          at: _now.millisecondsSinceEpoch,
          body: {'id': id, 'turn': 1},
        );
        await _client.postMail(mail.from.card.fishId, frame);
        _checkLive();
        return true;
      }
      final epoch = _rosterEpoch;
      final generation = _db.rosterGeneration;
      final scope = await ref.read(socialVisitMemoryProvider)?.capture(rosterKey: _rosterKey);
      _checkLive(epoch);
      if (_own != self || _db.rosterGeneration != generation) return true;
      final now = _now;
      final visit = SocialVisit(
        id: id,
        localKey: key,
        selfRole: VisitSpeaker.host,
        guest: mail.from.card,
        host: self.card,
        guestWire: mail.from.canonical,
        hostWire: self.canonical,
        rosterGeneration: generation,
        admittedAt: now,
        startedAt: DateTime.fromMillisecondsSinceEpoch(body['startedAt']! as int),
        deadline: now.add(const Duration(hours: 24)),
        gift: VisitGift.values.byName(body['gift']! as String),
        note: body['note'] as String?,
        prefix: [VisitLine(VisitSpeaker.guest, body['text']! as String)],
        guestGift: body['guestGift']! as String,
        realCount: 1,
        memoryScope: scope,
      );
      if (_dialogueFits(visit)) _db.startVisit(visit);
      return true;
    }
    final hostReceives = mail.kind == 'visit_end' || body['turn'] == 2;
    final key = hostReceives ? 'received.${mail.from.card.fishId}.$id' : id;
    final visit = _db.visit(key);
    if (visit == null || visit.phase != SocialVisitPhase.active || !_dialogueSender(visit, mail.from)) return true;
    if (mail.kind == 'visit_end') {
      _closeDialogue(visit, body);
      return true;
    }
    final turn = body['turn']! as int;
    if (visit.prefix.length != turn) return true;
    if (mail.kind == 'visit_decline') {
      _db.updateVisit(visit.copyWith(phase: SocialVisitPhase.fallback));
      return true;
    }
    if (visit.selfRole == VisitSpeaker.guest && !arrivedAt.isBefore(visit.deadline)) return true;
    final prefix = [
      ...visit.prefix,
      VisitLine(turn.isEven ? VisitSpeaker.guest : VisitSpeaker.host, body['text']! as String),
    ];
    final closed = visit.selfRole == VisitSpeaker.guest && prefix.length == 4;
    final next = visit.copyWith(
      prefix: prefix,
      hostGift: turn == 1 ? body['giftName'] as String : null,
      realCount: prefix.length,
      phase: closed ? SocialVisitPhase.closed : SocialVisitPhase.active,
      finishedAt: closed ? _now : null,
    );
    if (!_dialogueFits(next)) return true;
    _db.updateVisit(next);
    return true;
  }

  bool _dialogueSender(SocialVisit visit, SignedSocialCard from) {
    if (from.card.fishId != visit.peerFishId) return false;
    final expected = jsonDecode(visit.selfRole == VisitSpeaker.guest ? visit.hostWire : visit.guestWire) as Map;
    return from.signingKey == expected['signingKey'] && from.publicKey == expected['publicKey'];
  }

  void _closeDialogue(SocialVisit visit, Map<String, Object?> body) {
    // Compare the raw claim before the empty-handed constructor canonicalizes it.
    if (body['guestGift'] != visit.guestGift) return;
    final lines = body['transcript']! as List;
    final changed = _db.updateVisit(
      visit.copyWith(
        phase: SocialVisitPhase.closed,
        prefix: [
          for (final line in lines)
            VisitLine(VisitSpeaker.values.byName(line['speaker'] as String), line['text'] as String),
        ],
        guestGift: body['guestGift']! as String,
        hostGift: body['hostGift']! as String,
        realCount: body['realCount']! as int,
        // A peer's clock is part of its account, not our local event clock.
        finishedAt: _now,
        report: body['reportForHostOwner'] as String?,
      ),
    );
    if (changed && _workingDialogue?.localKey == visit.localKey) _cancelDialogue();
  }

  /// Admitting a line must leave room for a complete terminal transcript.
  /// A grapheme can contain many scalars, so character limits alone cannot
  /// establish this. Previously accepted text and gifts are never shortened.
  bool _dialogueFits(SocialVisit visit) {
    const latest = 8640000000000000;
    return socialMailByteLength(
          from: jsonDecode(visit.guestWire) as Map<String, dynamic>,
          kind: 'visit_end',
          at: latest,
          body: {
            'id': visit.id,
            'at': latest,
            'realCount': visit.realCount,
            'guestGift': visit.guestGift ?? '…',
            'hostGift': visit.hostGift ?? '…',
            'transcript': [
              for (var i = 0; i < 4; i++)
                {'speaker': i.isEven ? 'guest' : 'host', 'text': i < visit.prefix.length ? visit.prefix[i].text : '…'},
            ],
            'reportForHostOwner': visit.realCount == 4 ? null : '…',
          },
        ) <=
        maxSocialMailBytes;
  }

  void _expireDialogues(DateTime readStartedAt) {
    var changed = false;
    for (final visit in _db.pendingVisits()) {
      if (visit.selfRole != VisitSpeaker.guest ||
          visit.phase != SocialVisitPhase.active ||
          _now.isBefore(visit.deadline) ||
          readStartedAt.isBefore(visit.deadline)) {
        continue;
      }
      if (_db.updateVisit(visit.copyWith(phase: SocialVisitPhase.fallback))) {
        changed = true;
        if (_workingDialogue?.localKey == visit.localKey) _cancelDialogue();
      }
    }
    if (changed) _render();
  }

  void _resumeDialogues() {
    if (!_isCurrent(null)) return;
    if (_dialogues != null) {
      _resumeAgain = true;
      return;
    }
    final task = _runDialogues();
    _dialogues = task;
    unawaited(
      task.catchError((Object _) {}).whenComplete(() {
        if (!_ownGeneration) return;
        if (identical(_dialogues, task)) _dialogues = null;
        if (_resumeAgain && ref.mounted) {
          _resumeAgain = false;
          _resumeDialogues();
        }
      }),
    );
  }

  bool _dialogueHasWork(SocialVisit visit) {
    if (_failedDialogueTurns.contains((visit.localKey, visit.revision))) return false;
    if (visit.phase == SocialVisitPhase.closed) {
      return visit.selfRole == VisitSpeaker.guest || visit.report != null || (!_db.hidden && _db.receiveGuests);
    }
    if (visit.phase == SocialVisitPhase.fallback) return true;
    if (!_now.isBefore(visit.deadline)) return false;
    if (visit.selfRole == VisitSpeaker.host && (_db.hidden || !_db.receiveGuests)) return false;
    final next = visit.prefix.length.isEven ? VisitSpeaker.guest : VisitSpeaker.host;
    return visit.prefix.length < 4 && next == visit.selfRole;
  }

  Future<void> _runDialogues() async {
    await _local(() async {
      final tried = <(String, int)>{};
      while (_isCurrent(null)) {
        final pending = _db.pendingVisits();
        final revisions = {for (final value in pending) (value.localKey, value.revision)};
        _failedDialogueTurns.removeWhere((turn) => !revisions.contains(turn));
        final visit = pending
            .where((value) => !tried.contains((value.localKey, value.revision)) && _dialogueHasWork(value))
            .firstOrNull;
        if (visit == null) break;
        tried.add((visit.localKey, visit.revision));
        try {
          await _workDialogue(visit);
        } catch (error) {
          if (!_isCurrent(null)) return;
          // A missing model or unusable answer needs a local correction.
          // Explicit retry or a new accepted revision can resume the turn.
          if ((error is FormatException ||
                  error is SocialException &&
                      (error.failure == SocialFailure.noModel ||
                          error.failure == SocialFailure.visitFailed ||
                          error.failure == SocialFailure.privateText)) &&
              _db.visit(visit.localKey)?.revision == visit.revision) {
            _failedDialogueTurns.add((visit.localKey, visit.revision));
          }
          if (error is! VisitCancelled &&
              error is! _SocialActionCancelled &&
              visit.selfRole == VisitSpeaker.guest &&
              _db.visit(visit.localKey)?.unfinished == true) {
            _visitFailure = error is SocialException ? error.failure : SocialFailure.visitFailed;
            _updateState(state, hostingPending: state.hostingPending);
          }
        }
      }
      _render();
      for (final visit in _db.pendingVisitMemories()) {
        if (!_isCurrent(null)) return;
        try {
          await _rememberDialogue(visit);
        } catch (_) {
          // The same event and captured deletion boundary retry on the next sync.
        }
      }
    });
  }

  Future<void> _workDialogue(SocialVisit visit) async {
    final epoch = _rosterEpoch;
    final cancel = Completer<void>();
    _dialogueCancel = cancel;
    _workingDialogue = visit;
    final memory = ref.read(socialVisitMemoryProvider);
    final scope = visit.memoryScope;
    var shared = false;
    bool current() {
      if (!_isCurrent(epoch) || cancel.isCompleted) return false;
      if (visit.selfRole == VisitSpeaker.guest &&
          visit.phase == SocialVisitPhase.active &&
          !_now.isBefore(visit.deadline)) {
        return false;
      }
      // A pause, cancel or companion change moves the stored revision on.
      if (cancel.isCompleted || _db.visit(visit.localKey)?.revision != visit.revision) return false;
      if (shared && (!_db.shareVisitMemories || memory == null || scope == null || !memory.isCurrent(scope))) {
        return false;
      }
      return true;
    }

    try {
      await ref.read(companionPersonaProvider.notifier).ready;
      await _reconcileRoster();
      if (!current()) return;
      final persona = ref.read(companionPersonaProvider).custom;
      String? recent;
      if (_db.shareVisitMemories && memory != null && scope != null) {
        // A resumed visit may not have opened its memory owner in this process.
        final selected = await memory.recentContext(scope);
        await _reconcileRoster();
        if (!current()) return;
        if (_db.shareVisitMemories && memory.isCurrent(scope) && selected != null) {
          recent = socialPublicText(selected).characters.take(120).toString().trim();
          shared = recent.isNotEmpty;
          if (shared) _sharedMemoryCancel = cancel;
        }
      }
      if (visit.phase == SocialVisitPhase.closed) {
        await _reportDialogue(visit, persona, recent, cancel, current);
        return;
      }
      final visitor = _model(runner);
      if (visitor is! AsyncVisitRunner) return;
      if (visit.phase == SocialVisitPhase.fallback) {
        final result = await visitor.completeRemaining(
          guest: visit.guest,
          host: visit.host,
          persona: persona,
          prefix: visit.prefix,
          gift: visit.gift,
          guestGift: visit.guestGift,
          hostGift: visit.hostGift,
          visitorNote: visit.note,
          recentContext: recent,
          cancel: cancel,
        );
        if (!current()) return;
        requirePublicText([result.guestGift, result.hostGift, ...result.suffix.map((line) => line.text)]);
        final next = visit.copyWith(
          prefix: [...visit.prefix, ...result.suffix],
          guestGift: result.guestGift,
          hostGift: result.hostGift,
          phase: SocialVisitPhase.closed,
          finishedAt: _now,
        );
        if (!_dialogueFits(next)) throw const SocialException(SocialFailure.visitFailed);
        await _ordered(() async {
          if (!current()) return;
          _db.updateVisit(next);
          _render();
        });
        return;
      }
      final reply = await visitor.reply(
        guest: visit.guest,
        host: visit.host,
        selfRole: visit.selfRole,
        persona: persona,
        prefix: visit.prefix,
        gift: visit.gift,
        guestGift: visit.guestGift,
        hostGift: visit.hostGift,
        visitorNote: visit.note,
        recentContext: recent,
        cancel: cancel,
      );
      if (!current()) return;
      final turn = visit.prefix.length;
      final kind = turn == 0 ? 'visit_open' : 'visit_reply';
      final body = turn == 0
          ? <String, Object?>{
              'id': visit.id,
              'startedAt': visit.startedAt.millisecondsSinceEpoch,
              'hostStamp': (jsonDecode(visit.hostWire) as Map)['updatedAtMs'],
              'gift': visit.gift.name,
              'note': visit.note,
              'guestGift': visit.gift == VisitGift.none ? '' : reply.giftName,
              'text': reply.line.text,
            }
          : <String, Object?>{'id': visit.id, 'turn': turn, 'text': reply.line.text, 'giftName': reply.giftName};
      final next = visit.copyWith(
        prefix: [...visit.prefix, reply.line],
        guestGift: turn == 0 ? body['guestGift'] as String : null,
        hostGift: turn == 1 ? reply.giftName : null,
        realCount: visit.selfRole == VisitSpeaker.guest ? turn + 1 : visit.realCount,
      );
      if (!_dialogueFits(next)) throw const SocialException(SocialFailure.visitFailed);
      final frame = await _sealDialogue(visit, kind, body);
      if (!current()) return;
      await _ordered(() async {
        if (!current()) return;
        if (!_db.updateVisit(next, frame: frame)) {
          return;
        }
        _render();
        await _drainOutbox();
      });
    } finally {
      if (identical(_dialogueCancel, cancel)) {
        _dialogueCancel = null;
        _sharedMemoryCancel = null;
        _workingDialogue = null;
      }
    }
  }

  Future<Uint8List> _sealDialogue(SocialVisit visit, String kind, Map<String, Object?> body) async {
    final guest = await _client.codec.verify(jsonDecode(visit.guestWire));
    final host = await _client.codec.verify(jsonDecode(visit.hostWire));
    _checkLive();
    return sealSocialMail(
      self: _self,
      from: visit.selfRole == VisitSpeaker.guest ? guest : host,
      to: visit.selfRole == VisitSpeaker.guest ? host : guest,
      kind: kind,
      at: _now.millisecondsSinceEpoch,
      body: body,
    );
  }

  Future<void> _reportDialogue(
    SocialVisit visit,
    String persona,
    String? recent,
    Completer<void> cancel,
    bool Function() current,
  ) async {
    final guest = visit.selfRole == VisitSpeaker.guest;
    final fallback = visit.realCount < 4;
    // The guest's report serves hosts with no confirmed line of their own,
    // or when they cannot write a local summary.
    final guestReport = !guest && fallback
        ? VisitSummary(reportForOwner: visit.report!, memoryIndices: const [2, 3])
        : null;
    VisitSummary summary;
    if (guestReport != null && (visit.realCount < 2 || _db.hidden || !_db.receiveGuests)) {
      summary = guestReport;
    } else {
      final visitor = _model(runner);
      if (visitor is! AsyncVisitRunner) return;
      try {
        summary = await visitor.summarize(
          guest: visit.guest,
          host: visit.host,
          selfRole: visit.selfRole,
          persona: persona,
          transcript: visit.prefix,
          guestGift: visit.guestGift!,
          hostGift: visit.hostGift!,
          visitorNote: visit.note,
          recentContext: recent,
          includeHostPostcard: guest && fallback,
          cancel: cancel,
        );
      } on SocialException catch (e) {
        if (guestReport == null || e.failure != SocialFailure.noModel) rethrow;
        summary = guestReport;
      }
    }
    if (!current()) return;
    final at = visit.finishedAt!;
    final frames = <Uint8List>[];
    if (guest) {
      final body = <String, Object?>{
        'id': visit.id,
        'at': at.millisecondsSinceEpoch,
        'realCount': visit.realCount,
        'guestGift': visit.guestGift,
        'hostGift': visit.hostGift,
        'transcript': [
          for (final line in visit.prefix) {'speaker': line.speaker.name, 'text': line.text},
        ],
        'reportForHostOwner': summary.reportForHostOwner,
      };
      frames.add(await _sealDialogue(visit, 'visit_end', body));
      if (fallback) frames.add(await _sealDialogue(visit, 'postcard', {...body}..remove('realCount')));
    }
    if (!current()) return;
    final memory = ref.read(socialVisitMemoryProvider);
    final scope = visit.memoryScope;
    // Preserve the captured scope; the async writer opens and validates it.
    final remember = memory != null && scope != null;
    final text = remember
        ? visitMemoryText(
            selfRole: visit.selfRole,
            english: !socialLanguage().toLowerCase().startsWith('zh'),
            localDate: at.toLocal().toIso8601String().split('T').first,
            self: guest ? visit.guest : visit.host,
            peer: guest ? visit.host : visit.guest,
            guestGift: visit.guestGift!,
            hostGift: visit.hostGift!,
            quotes: [
              for (final index in summary.memoryIndices)
                VisitMemoryQuote(
                  speaker: visit.prefix[index].speaker,
                  text: visit.prefix[index].text,
                  origin: index >= visit.realCount
                      ? VisitQuoteOrigin.simulated
                      : visit.prefix[index].speaker == visit.selfRole
                      ? VisitQuoteOrigin.local
                      : VisitQuoteOrigin.peer,
                ),
            ],
          )
        : null;
    await _ordered(() async {
      if (!current()) return;
      final postcard = VisitPostcard(
        id: visit.id,
        kind: guest ? PostcardKind.sent : PostcardKind.received,
        guest: visit.guest,
        host: visit.host,
        at: at,
        report: summary.reportForOwner,
        guestGift: visit.guestGift!,
        hostGift: visit.hostGift!,
        transcript: visit.prefix,
        read: guest,
      );
      if (!_db.completeVisit(visit, postcard: postcard, memoryPending: remember, memoryText: text, frames: frames)) {
        return;
      }
      if (guest) {
        _homecoming = postcard;
        _visitFailure = null;
      }
      _render();
      await _drainOutbox();
    });
  }

  Future<void> _rememberDialogue(SocialVisit visit) async {
    final memory = ref.read(socialVisitMemoryProvider);
    final scope = visit.memoryScope;
    if (memory == null || scope == null) return;
    await memory.remember(
      scope: scope,
      eventId: 'social.visit.${_self.fishId}.${visit.localKey}',
      at: visit.finishedAt!,
      text: visit.memoryText!,
    );
    _checkLive();
    _db.markVisitRemembered(visit.localKey);
  }

  void _cancelDialogue() {
    final cancel = _dialogueCancel;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
  }

  void _cancelVisit() {
    _outing = null;
    final cancel = _visitCancel;
    _visitCancel = null;
    cancel?.complete();
    _cancelDialogue();
  }

  Future<void> _autoVisit() async {
    if (_outing != null || _dialogueOuting != null || _own == null) return;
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
  Future<void> retryVisit({String? visitId}) => _local(() async {
    final failed = _failedDialogueTurns.length;
    _failedDialogueTurns.removeWhere((turn) => visitId == null || _db.visit(turn.$1)?.id == visitId);
    if (_failedDialogueTurns.length == failed) return;
    _visitFailure = null;
    _render();
    _resumeDialogues();
  });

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
    if (on && _workingDialogue?.selfRole == VisitSpeaker.host) _cancelDialogue();
    _render();
    await _applyHosting();
    if (!on) _resumeDialogues();
  });

  @override
  Future<void> setReceiveGuests(bool on) => _local(() async {
    _db.setReceiveGuests(on);
    if (!on && _workingDialogue?.selfRole == VisitSpeaker.host) _cancelDialogue();
    _render();
    if (on) _resumeDialogues();
  });

  @override
  Future<void> setHostDailyCap(int? cap) => _local(() async {
    _db.setHostDailyCap(cap);
    _render();
  });

  @override
  Future<void> setShareVisitMemories(bool on) => _local(() async {
    _db.setShareVisitMemories(on);
    final cancel = _sharedMemoryCancel;
    if (!on && cancel != null) {
      if (!cancel.isCompleted) cancel.complete();
      _resumeDialogues();
    }
    _render();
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
      if (_workingDialogue?.peerFishId == fishId) _cancelDialogue();
      _render();
    });
  }
}
