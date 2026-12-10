import 'social_types.dart';

enum SocialVisitPhase { active, fallback, closed, done, cancelled }

/// One durable dialogue. Only the guest chooses the final four-line transcript.
class SocialVisit {
  SocialVisit({
    required this.id,
    required this.localKey,
    required this.selfRole,
    required this.guest,
    required this.host,
    required this.guestWire,
    required this.hostWire,
    required this.rosterGeneration,
    required this.admittedAt,
    required this.startedAt,
    required this.deadline,
    required this.gift,
    this.note,
    List<VisitLine> prefix = const [],
    String? guestGift,
    this.hostGift,
    this.revision = 0,
    this.phase = SocialVisitPhase.active,
    this.finishedAt,
    this.realCount = 0,
    this.memoryScope,
    this.memoryPending = false,
    this.memoryText,
    this.report,
  }) : prefix = List.unmodifiable(prefix),
       guestGift = gift == VisitGift.none ? '' : guestGift;

  final String id;
  final String localKey;
  final VisitSpeaker selfRole;
  final SocialCard guest, host;

  /// The approved signed snapshots, kept as immutable canonical JSON.
  final String guestWire, hostWire;
  final int rosterGeneration;
  final DateTime admittedAt, startedAt, deadline;
  final VisitGift gift;
  final String? note;
  final List<VisitLine> prefix;
  final String? guestGift, hostGift;
  final int revision;
  final SocialVisitPhase phase;
  final DateTime? finishedAt;

  /// The common real prefix. A host's last reply is tentative until the guest
  /// answers or closes; fallback may replace only that unconfirmed suffix.
  final int realCount;
  final String? memoryScope;
  final bool memoryPending;
  final String? memoryText;
  final String? report;

  String get peerFishId => selfRole == VisitSpeaker.guest ? host.fishId : guest.fishId;
  bool get unfinished => phase != SocialVisitPhase.done && phase != SocialVisitPhase.cancelled;

  /// A proposed next revision; the store accepts it only against this revision.
  SocialVisit copyWith({
    List<VisitLine>? prefix,
    String? guestGift,
    String? hostGift,
    SocialVisitPhase? phase,
    DateTime? finishedAt,
    int? realCount,
    bool? memoryPending,
    String? memoryText,
    String? report,
  }) => SocialVisit(
    id: id,
    localKey: localKey,
    selfRole: selfRole,
    guest: guest,
    host: host,
    guestWire: guestWire,
    hostWire: hostWire,
    rosterGeneration: rosterGeneration,
    admittedAt: admittedAt,
    startedAt: startedAt,
    deadline: deadline,
    gift: gift,
    note: note,
    prefix: prefix ?? this.prefix,
    guestGift: guestGift ?? this.guestGift,
    hostGift: hostGift ?? this.hostGift,
    revision: revision + 1,
    phase: phase ?? this.phase,
    finishedAt: finishedAt ?? this.finishedAt,
    realCount: realCount ?? this.realCount,
    memoryScope: memoryScope,
    memoryPending: memoryPending ?? this.memoryPending,
    memoryText: memoryText ?? this.memoryText,
    report: report ?? this.report,
  );
}
