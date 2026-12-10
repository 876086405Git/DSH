// 伙伴小屋的邻里（docs/design/companion-social.md）: what the room's pages
// show and ask for. The pages read [companionSocialProvider] and call its
// controller; how cards are signed, carried and stored stays behind it.
//
// Nothing here is private to the person: a [SocialCard] is what friends see,
// a [VisitPostcard] is what both homes keep.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../whale_island/whale_island_dna.dart';

/// The published half of a `dsh.fish.card.v2`: exactly what a neighbor sees.
class SocialCard {
  const SocialCard({
    required this.fishId,
    required this.fishName,
    required this.ownerAlias,
    this.publicPersona = '',
    this.tags = const [],
    this.greetingLine = '',
    this.githubLogin,
    this.island,
    this.localDraftGeneration,
  });

  final String fishId;
  final String fishName;
  final String ownerAlias;

  /// One line about her, at most 60 characters.
  final String publicPersona;

  /// At most three short interests.
  final List<String> tags;

  /// What she says at a neighbor's door, at most 30 characters.
  final String greetingLine;

  /// Set when the owner linked the Workshop's GitHub sign-in.
  final String? githubLogin;

  /// Only when the island's attestation verified on this phone.
  final SocialIsland? island;

  /// Local confirmation context for the current companion. Never sent to neighbors.
  final int? localDraftGeneration;

  SocialCard copyWith({
    String? fishName,
    String? ownerAlias,
    String? publicPersona,
    List<String>? tags,
    String? greetingLine,
  }) => SocialCard(
    fishId: fishId,
    fishName: fishName ?? this.fishName,
    ownerAlias: ownerAlias ?? this.ownerAlias,
    publicPersona: publicPersona ?? this.publicPersona,
    tags: tags ?? this.tags,
    greetingLine: greetingLine ?? this.greetingLine,
    githubLogin: githubLogin,
    island: island,
    localDraftGeneration: localDraftGeneration,
  );
}

/// A Star holder's numbered island, carried on their card.
class SocialIsland {
  const SocialIsland({required this.serialNo, required this.dna, this.handle});

  final int serialNo;
  final WhaleIslandDna dna;
  final String? handle;
}

class SocialNeighbor {
  const SocialNeighbor({
    required this.card,
    required this.pairedAt,
    this.lastVisitAt,
    this.visitsToday = 0,
    this.pinned = false,
  });

  final SocialCard card;
  final DateTime pairedAt;

  /// When this phone's companion last went to their home.
  final DateTime? lastVisitAt;

  /// Trips to them since local midnight, for the per-neighbor daily cap.
  final int visitsToday;

  /// Kept at the top of the neighbor list.
  final bool pinned;
}

/// What she takes along. [none] is「空手随便逛逛」.
enum VisitGift { tea, pebble, bookmark, shell, none }

enum VisitSpeaker { guest, host }

class VisitLine {
  const VisitLine(this.speaker, this.text);

  final VisitSpeaker speaker;
  final String text;
}

/// [sent]: this phone's companion went out. [received]: a neighbor's came here.
enum PostcardKind { sent, received }

class VisitPostcard {
  const VisitPostcard({
    required this.id,
    required this.kind,
    required this.guest,
    required this.host,
    required this.at,
    required this.report,
    required this.guestGift,
    required this.hostGift,
    this.transcript = const [],
    this.read = false,
    this.kept = false,
  });

  final String id;
  final PostcardKind kind;

  /// The companion who visited, and the home she visited.
  final SocialCard guest;
  final SocialCard host;
  final DateTime at;

  /// Three or four sentences for this phone's owner, in her own voice when
  /// [kind] is [PostcardKind.sent].
  final String report;

  /// The souvenirs that changed hands, as plain names (「桂花茶」).
  final String guestGift;
  final String hostGift;

  /// At most eight lines.
  final List<VisitLine> transcript;
  final bool read;

  /// Put into the journal (「收进手账本」).
  final bool kept;
}

/// Live companions now and distinct ones today (UTC+8), across all phones.
class OceanPulse {
  const OceanPulse({required this.online, required this.today});

  final int online;
  final int today;
}

enum VisitPace { manual, daily, everyThreeDays, weekly, custom }

class SocialPace {
  const SocialPace({this.pace = VisitPace.manual, this.customDays = 2, this.perNeighborDailyCap = 1});

  final VisitPace pace;

  /// Used when [pace] is [VisitPace.custom].
  final int customDays;

  /// Null: no cap.
  final int? perNeighborDailyCap;
}

/// A trip under way. The room shows her away until it ends.
class SocialOuting {
  const SocialOuting({required this.neighbor, required this.gift, required this.startedAt});

  final SocialNeighbor neighbor;
  final VisitGift gift;
  final DateTime startedAt;
}

/// The pairing code shown as a QR and as text to copy.
class SocialInvite {
  const SocialInvite({required this.link, required this.expiresAt});

  /// `https://go.chimneys.ai/f#v1.…`; a scanned or pasted copy goes back to
  /// [CompanionSocialController.acceptInvite].
  final Uri link;
  final DateTime expiresAt;
}

/// A request awaiting the peer's matching confirmation, or its unread refusal.
class SocialPendingPair {
  const SocialPendingPair({required this.card, required this.sentAt, this.refused});

  final SocialCard card;
  final DateTime sentAt;
  final SocialFailure? refused;
}

class CompanionSocialState {
  const CompanionSocialState({
    this.ready = false,
    this.card,
    this.hostingPending = false,
    this.draft,
    this.drafting = false,
    this.neighbors = const [],
    this.pendingPairs = const [],
    this.postcards = const [],
    this.outing,
    this.homecoming,
    this.visitFailure,
    this.pace = const SocialPace(),
    this.sharePulse = true,
    this.hidden = false,
  });

  /// False until this phone's social identity is loaded.
  final bool ready;

  /// Most recently confirmed card. Visibility also depends on [hidden] and [hostingPending].
  final SocialCard? card;

  /// A requested publish or withdrawal still needs a response from the relay.
  final bool hostingPending;

  /// A drafted card waiting for「就穿这件出门」.
  final SocialCard? draft;
  final bool drafting;
  final List<SocialNeighbor> neighbors;
  final List<SocialPendingPair> pendingPairs;

  /// Newest first.
  final List<VisitPostcard> postcards;
  final SocialOuting? outing;

  /// The postcard from a trip that just ended, until the room has told the
  /// owner about it ([CompanionSocialController.acknowledgeHomecoming]).
  final VisitPostcard? homecoming;

  /// A trip that failed after departure; cleared on the next trip or acknowledgement.
  final SocialFailure? visitFailure;
  final SocialPace pace;

  /// 参与同频统计: heartbeats to Ocean Pulse while the room is open.
  final bool sharePulse;

  /// 深潜隐身: the hosted card is withdrawn and no heartbeats go out.
  final bool hidden;

  int get unread => postcards.where((p) => !p.read).length;
}

/// Why an action could not be done; the pages turn each into a sentence.
enum SocialFailure {
  offline,
  inviteInvalid,
  inviteExpired,
  inviteUsed,
  alreadyNeighbors,
  ownInvite,

  /// The draft still held something that looked private after redaction.
  privateText,
  dailyCapReached,
  outingUnderway,
  neighborGone,
  noModel,
  rateLimited,

  /// The model answered, but not with a visit that could be told.
  visitFailed,
}

class SocialException implements Exception {
  const SocialException(this.failure);

  final SocialFailure failure;

  @override
  String toString() => 'SocialException(${failure.name})';
}

/// Expected user-facing failures carry a [SocialException].
abstract class CompanionSocialController extends Notifier<CompanionSocialState> {
  /// Fetch waiting mail and retry pending delivery when the room opens or resumes.
  Future<void> sync() async {}

  /// Fill [CompanionSocialState.draft] with a new AI draft (「换一版」).
  Future<void> draftCard();

  /// Publish [card] as neighbors will see it (「就穿这件出门」).
  Future<void> publishCard(SocialCard card);

  /// Returns null if the active companion changes before the invite is ready.
  Future<SocialInvite?> createInvite();

  /// [text] is a scanned QR or anything pasted that contains an invite link.
  /// Returns null when a companion change cancels the pending action.
  Future<SocialPendingPair?> acceptInvite(String text);

  /// Dismiss a refused request or withdraw an outstanding request locally.
  Future<void> dismissPendingPair(String fishId);

  /// Starts a trip; returns once she has left. [note] is「顺便带句话」.
  Future<void> sendVisit(String fishId, {required VisitGift gift, String? note});
  void acknowledgeHomecoming();
  Future<void> markRead(String postcardId);
  Future<void> keepPostcard(String postcardId);
  Future<void> setPace(SocialPace pace);
  Future<void> setSharePulse(bool on);
  Future<void> setHidden(bool on);
  Future<void> removeNeighbor(String fishId, {bool block = false});
  Future<void> setPinned(String fishId, {required bool pinned});
}

/// What a trip produced, before it becomes two postcards (ours, and the one
/// delivered to the host).
class VisitOutcome {
  const VisitOutcome({
    required this.reportForGuestOwner,
    required this.reportForHostOwner,
    required this.guestGift,
    required this.hostGift,
    required this.transcript,
  });

  final String reportForGuestOwner;
  final String reportForHostOwner;
  final String guestGift;
  final String hostGift;
  final List<VisitLine> transcript;
}

/// Drafts the outfit card from her name and public persona only: never her
/// memory, screen history or conversations. No tools.
abstract interface class SocialCardDrafter {
  /// [variant] grows with each「换一版」so the next draft differs.
  Future<SocialCard> draft({required SocialCard base, required String persona, required int variant});
}

/// The owner withdrew a visit before its postcards were ready.
class VisitCancelled implements Exception {
  const VisitCancelled();
}

/// Plays a whole visit on this phone with no tools: at most four rounds.
abstract interface class VisitRunner {
  /// The caller owns one [cancel] signal per outing. Completing it also closes
  /// the current request. An interrupted visit produces no postcard.
  Future<VisitOutcome> run({
    required SocialCard guest,
    required SocialCard host,
    required VisitGift gift,
    String? note,
    Completer<void>? cancel,
  });
}
