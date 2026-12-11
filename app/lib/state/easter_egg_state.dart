// Easter egg & Stargazer keepsake state: the verified GitHub Stargazer gilded
// medal, the 10-knock boarding pass on the About page, the five deep-sea
// keepsake badges (keyed by stable wire IDs so future flying-fish social cards
// can wear them), and one-shot echoes for 伙伴小屋.
//
// Lifecycle of `pendingCompanionEcho` & `pendingStargazerEcho`:
// - `pendingCompanionEcho` is set `true` once when `unlockFromKnocks` first
//   unlocks the secret door; `pendingStargazerEcho` is set `true` once when
//   `recordVerifiedStargazer` first records a GitHub-verified star.
// - Cleared to `false` atomically by `takeCompanionEcho` / `takeStargazerEcho`
//   when `CompanionPage` claims its arrival greeting slot (`_takeGreeting`).
// - If the person never opens 伙伴小屋, the flags stay dormant in local prefs
//   with no effect on any other subsystem.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../whale_island/whale_island_client.dart' show WhaleIslandClaimResult;
import '../whale_island/whale_island_dna.dart';

const easterEggStorageKey = 'dsh_easter_egg_v1';

/// Number of rapid taps on the author row required to open the secret door.
const easterEggRequiredKnocks = 10;

/// Maximum pause between two taps before the knock cadence resets.
const easterEggKnockWindow = Duration(milliseconds: 2200);

enum EasterEggBadgeId {
  stargazer('stargazer'),
  chimneyKnocker('chimney_knocker'),
  nightWatch('night_watch'),
  cabinConfidant('cabin_confidant'),
  horizonVoyager('horizon_voyager'),
  workshopCreator('workshop_creator');

  const EasterEggBadgeId(this.wireId);

  /// Stable identifier persisted locally and shareable on future social cards.
  final String wireId;

  static EasterEggBadgeId? fromWire(String raw) {
    for (final id in values) {
      if (id.wireId == raw) return id;
    }
    return null;
  }
}

/// Ascending milestone tiers for total Workshop creator likes & installs.
const workshopLikeMilestones = <int>[1, 10, 50, 100, 500];
const workshopDownloadMilestones = <int>[10, 50, 200, 1000];

enum WorkshopMilestoneKind {
  likes('likes'),
  downloads('downloads');

  const WorkshopMilestoneKind(this.wire);

  final String wire;

  static WorkshopMilestoneKind? fromWire(Object? raw) => switch (raw) {
    'likes' => likes,
    'downloads' => downloads,
    _ => null,
  };
}

/// One-shot celebration cue for 伙伴小屋 when a creator's Workshop works cross a
/// new like or install milestone.
class WorkshopMilestoneEcho {
  const WorkshopMilestoneEcho({
    required this.kind,
    required this.milestone,
    required this.total,
    this.topWorkTitle,
  });

  final WorkshopMilestoneKind kind;
  final int milestone;
  final int total;
  final String? topWorkTitle;

  Map<String, Object?> toJson() => {
    'kind': kind.wire,
    'milestone': milestone,
    'total': total,
    if (topWorkTitle != null) 'topWorkTitle': topWorkTitle,
  };

  static WorkshopMilestoneEcho? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = WorkshopMilestoneKind.fromWire(raw['kind']);
    final milestone = raw['milestone'];
    final total = raw['total'];
    if (kind == null || milestone is! int || milestone < 1 || total is! int || total < 1) {
      return null;
    }
    final titleRaw = raw['topWorkTitle'];
    final title = titleRaw is String && titleRaw.trim().isNotEmpty ? titleRaw.trim() : null;
    return WorkshopMilestoneEcho(
      kind: kind,
      milestone: milestone,
      total: total,
      topWorkTitle: title,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WorkshopMilestoneEcho &&
      other.kind == kind &&
      other.milestone == milestone &&
      other.total == total &&
      other.topWorkTitle == topWorkTitle;

  @override
  int get hashCode => Object.hash(kind, milestone, total, topWorkTitle);
}

/// Verified GitHub Stargazer engraving metadata (`204` on `/user/starred`)
/// and optional authoritative Whale Island claim (`serialNo`, `islandDna`, `dnaHash`).
class StargazerRecord {
  const StargazerRecord({
    required this.githubId,
    required this.login,
    required this.starredAtMs,
    required this.verifiedAtMs,
    this.serialNo,
    this.islandDna,
    this.dnaHash,
    this.claimedAt,
    this.totalClaimed,
  });

  final int githubId;
  final String login;

  /// Exact GitHub `starred_at` UTC epoch ms (falls back to [verifiedAtMs] if older than page 1).
  final int starredAtMs;

  /// UTC epoch ms when this phone verified the star against GitHub's API.
  final int verifiedAtMs;

  /// Global sequential Whale Island number assigned by `/api/island/claim` (1, 2, 3...).
  final int? serialNo;

  /// Authoritative 9-trait Whale Island DNA locked by the registry.
  final WhaleIslandDna? islandDna;

  /// Authoritative DNA fingerprint returned by the registry.
  final String? dnaHash;

  /// ISO-8601 timestamp when the island was first claimed on the registry.
  final String? claimedAt;

  /// Snapshot of total claimed islands returned with the claim response.
  final int? totalClaimed;

  bool get hasClaimedIsland => serialNo != null && islandDna != null;

  /// Authoritative server DNA when claimed, otherwise deterministic local preview DNA.
  WhaleIslandDna get effectiveDna => islandDna ?? WhaleIslandDna.previewFor(githubId: githubId, login: login);

  /// Stable hash keying the preview cache for this record's effective island.
  String get effectiveDnaHash => (dnaHash != null && dnaHash!.isNotEmpty) ? dnaHash! : effectiveDna.dnaHash;

  StargazerRecord copyWith({
    int? githubId,
    String? login,
    int? starredAtMs,
    int? verifiedAtMs,
    int? serialNo,
    WhaleIslandDna? islandDna,
    String? dnaHash,
    String? claimedAt,
    int? totalClaimed,
  }) => StargazerRecord(
    githubId: githubId ?? this.githubId,
    login: login ?? this.login,
    starredAtMs: starredAtMs ?? this.starredAtMs,
    verifiedAtMs: verifiedAtMs ?? this.verifiedAtMs,
    serialNo: serialNo ?? this.serialNo,
    islandDna: islandDna ?? this.islandDna,
    dnaHash: dnaHash ?? this.dnaHash,
    claimedAt: claimedAt ?? this.claimedAt,
    totalClaimed: totalClaimed ?? this.totalClaimed,
  );

  Map<String, Object?> toJson() => {
    'githubId': githubId,
    'login': login,
    'starredAtMs': starredAtMs,
    'verifiedAtMs': verifiedAtMs,
    if (serialNo != null) 'serialNo': serialNo,
    if (islandDna != null) 'islandDna': islandDna!.toJson(),
    if (dnaHash != null) 'dnaHash': dnaHash,
    if (claimedAt != null) 'claimedAt': claimedAt,
    if (totalClaimed != null) 'totalClaimed': totalClaimed,
  };

  static StargazerRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['githubId'];
    final login = raw['login'];
    final starredAt = raw['starredAtMs'];
    final verifiedAt = raw['verifiedAtMs'];
    if (id is! int || id < 1 || login is! String || login.isEmpty) return null;
    if (starredAt is! int || verifiedAt is! int) return null;
    final serialRaw = raw['serialNo'];
    final serialNo = serialRaw is int && serialRaw >= 1 ? serialRaw : null;
    final islandDna = WhaleIslandDna.fromJson(raw['islandDna']);
    final dnaHashRaw = raw['dnaHash'];
    final dnaHash = dnaHashRaw is String && dnaHashRaw.isNotEmpty ? dnaHashRaw : null;
    final claimedAtRaw = raw['claimedAt'];
    final claimedAt = claimedAtRaw is String && claimedAtRaw.isNotEmpty ? claimedAtRaw : null;
    final totalRaw = raw['totalClaimed'];
    final totalClaimed = totalRaw is int && totalRaw >= 1 ? totalRaw : null;
    return StargazerRecord(
      githubId: id,
      login: login,
      starredAtMs: starredAt,
      verifiedAtMs: verifiedAt,
      serialNo: serialNo,
      islandDna: islandDna,
      dnaHash: dnaHash,
      claimedAt: claimedAt,
      totalClaimed: totalClaimed,
    );
  }
}

class EasterEggState {
  const EasterEggState({
    this.unlockedAtMs,
    this.callsign,
    this.stargazer,
    this.pendingCompanionEcho = false,
    this.pendingStargazerEcho = false,
    this.visitedHorizon = false,
    this.badges = const {},
    this.workshopLikeMilestone = 0,
    this.workshopDownloadMilestone = 0,
    this.pendingWorkshopEcho,
  });

  /// UTC epoch milliseconds when the 10-knock pass was first unlocked.
  final int? unlockedAtMs;

  /// Deterministic 4-hex acoustic callsign derived from [unlockedAtMs].
  final String? callsign;

  /// Non-null once GitHub `GET /user/starred` has returned `204` for this user.
  final StargazerRecord? stargazer;

  /// True until 伙伴小屋 greets the person about the newly found pass once.
  final bool pendingCompanionEcho;

  /// True until 伙伴小屋 thanks the person for lighting the GitHub star once.
  final bool pendingStargazerEcho;

  /// True once the person has tapped `chimneys.ai` on the About page.
  final bool visitedHorizon;

  /// Unlocked badge IDs mapped to their unlock UTC epoch milliseconds.
  final Map<EasterEggBadgeId, int> badges;

  /// Highest reached total-likes milestone for the user's Workshop creations.
  final int workshopLikeMilestone;

  /// Highest reached total-downloads milestone for the user's Workshop creations.
  final int workshopDownloadMilestone;

  /// Pending one-shot milestone celebration to speak in 伙伴小屋.
  final WorkshopMilestoneEcho? pendingWorkshopEcho;

  bool get isUnlocked => unlockedAtMs != null;
  bool get isStargazer => stargazer != null;
  int get unlockedCount => badges.length;
  bool hasBadge(EasterEggBadgeId id) => badges.containsKey(id);
  int? badgeUnlockedAtMs(EasterEggBadgeId id) => badges[id];

  /// Wire IDs ready to attach to a public companion card.
  List<String> get unlockedBadgeWireIds => [
    for (final id in EasterEggBadgeId.values)
      if (badges.containsKey(id)) id.wireId,
  ];

  EasterEggState copyWith({
    int? unlockedAtMs,
    String? callsign,
    StargazerRecord? stargazer,
    bool? pendingCompanionEcho,
    bool? pendingStargazerEcho,
    bool? visitedHorizon,
    Map<EasterEggBadgeId, int>? badges,
    int? workshopLikeMilestone,
    int? workshopDownloadMilestone,
    WorkshopMilestoneEcho? pendingWorkshopEcho,
    bool clearPendingWorkshopEcho = false,
  }) => EasterEggState(
    unlockedAtMs: unlockedAtMs ?? this.unlockedAtMs,
    callsign: callsign ?? this.callsign,
    stargazer: stargazer ?? this.stargazer,
    pendingCompanionEcho: pendingCompanionEcho ?? this.pendingCompanionEcho,
    pendingStargazerEcho: pendingStargazerEcho ?? this.pendingStargazerEcho,
    visitedHorizon: visitedHorizon ?? this.visitedHorizon,
    badges: badges == null ? this.badges : Map.unmodifiable(badges),
    workshopLikeMilestone: workshopLikeMilestone ?? this.workshopLikeMilestone,
    workshopDownloadMilestone: workshopDownloadMilestone ?? this.workshopDownloadMilestone,
    pendingWorkshopEcho: clearPendingWorkshopEcho ? null : (pendingWorkshopEcho ?? this.pendingWorkshopEcho),
  );

  Map<String, Object?> toJson() => {
    if (unlockedAtMs != null) 'unlockedAtMs': unlockedAtMs,
    if (callsign != null) 'callsign': callsign,
    if (stargazer != null) 'stargazer': stargazer!.toJson(),
    'pendingCompanionEcho': pendingCompanionEcho,
    'pendingStargazerEcho': pendingStargazerEcho,
    'visitedHorizon': visitedHorizon,
    'badges': {for (final e in badges.entries) e.key.wireId: e.value},
    if (workshopLikeMilestone > 0) 'workshopLikeMilestone': workshopLikeMilestone,
    if (workshopDownloadMilestone > 0) 'workshopDownloadMilestone': workshopDownloadMilestone,
    if (pendingWorkshopEcho != null) 'pendingWorkshopEcho': pendingWorkshopEcho!.toJson(),
  };

  static EasterEggState fromJsonString(String? raw) {
    if (raw == null || raw.isEmpty) return const EasterEggState();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const EasterEggState();
      final unlockedRaw = decoded['unlockedAtMs'];
      final unlockedAtMs = unlockedRaw is int ? unlockedRaw : null;
      final callsignRaw = decoded['callsign'];
      final callsign = callsignRaw is String && callsignRaw.isNotEmpty
          ? callsignRaw
          : (unlockedAtMs == null ? null : deriveEasterEggCallsign(unlockedAtMs));
      final stargazer = StargazerRecord.fromJson(decoded['stargazer']);
      final badgesMap = <EasterEggBadgeId, int>{};
      if (decoded['badges'] case final Map<Object?, Object?> rawBadges) {
        for (final entry in rawBadges.entries) {
          final key = entry.key;
          final val = entry.value;
          if (key is String && val is int) {
            final badge = EasterEggBadgeId.fromWire(key);
            if (badge != null) badgesMap[badge] = val;
          }
        }
      }
      if (stargazer != null) {
        badgesMap.putIfAbsent(EasterEggBadgeId.stargazer, () => stargazer.starredAtMs);
      }
      final likeMsRaw = decoded['workshopLikeMilestone'];
      final downloadMsRaw = decoded['workshopDownloadMilestone'];
      return EasterEggState(
        unlockedAtMs: unlockedAtMs,
        callsign: callsign,
        stargazer: stargazer,
        pendingCompanionEcho: decoded['pendingCompanionEcho'] == true,
        pendingStargazerEcho: decoded['pendingStargazerEcho'] == true,
        visitedHorizon: decoded['visitedHorizon'] == true,
        badges: Map.unmodifiable(badgesMap),
        workshopLikeMilestone: likeMsRaw is int && likeMsRaw > 0 ? likeMsRaw : 0,
        workshopDownloadMilestone: downloadMsRaw is int && downloadMsRaw > 0 ? downloadMsRaw : 0,
        pendingWorkshopEcho: WorkshopMilestoneEcho.fromJson(decoded['pendingWorkshopEcho']),
      );
    } on FormatException {
      return const EasterEggState();
    }
  }
}

/// FNV-1a 16-bit fold of the unlock timestamp into a 4-char uppercase hex tag.
String deriveEasterEggCallsign(int unlockedAtMs) {
  var hash = 0x811c9dc5;
  for (final unit in unlockedAtMs.toRadixString(16).codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  final folded = ((hash >> 16) ^ (hash & 0xffff)) & 0xffff;
  final nonZero = folded == 0 ? 0x042a : folded;
  return nonZero.toRadixString(16).toUpperCase().padLeft(4, '0');
}

/// Local hours considered part of the late-night watch (`00:00`–`04:59`).
bool isEasterEggNightWatch(DateTime localTime) => localTime.hour >= 0 && localTime.hour < 5;

/// Injectable clock so late-night tests stay deterministic regardless of CI wall time.
final easterEggClockProvider = Provider<DateTime Function()>((_) => DateTime.now);

final easterEggProvider = NotifierProvider<EasterEggController, EasterEggState>(EasterEggController.new);

class EasterEggController extends Notifier<EasterEggState> {
  Future<void>? _loading;

  @override
  EasterEggState build() {
    _loading = _load();
    return const EasterEggState();
  }

  /// Resolves once persisted state has been merged into memory.
  Future<void> get ready => _loading ?? Future.value();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final disk = EasterEggState.fromJsonString(prefs.getString(easterEggStorageKey));
      final (hasCompanion, hasRemoteHost) = _ambientFromPrefs(prefs);
      if (!ref.mounted) return;
      state = _merge(disk, state);
      if (state.isUnlocked) {
        syncAmbientBadges(
          now: ref.read(easterEggClockProvider)(),
          hasCompanion: hasCompanion,
          hasRemoteHost: hasRemoteHost,
        );
      }
    } on Object {
      // Unreadable preferences leave in-memory state intact.
    }
  }

  static (bool hasCompanion, bool hasRemoteHost) _ambientFromPrefs(SharedPreferences prefs) {
    final hasCompanion =
        (prefs.getString('companion_identity_owner')?.isNotEmpty ?? false) ||
        (prefs.getString('companion_name')?.isNotEmpty ?? false) ||
        prefs.getInt('companion_last_seen') != null;
    var hasRemoteHost = false;
    final rawHosts = prefs.getString('remote_ssh_hosts');
    if (rawHosts != null && rawHosts.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawHosts);
        hasRemoteHost = decoded is List && decoded.isNotEmpty;
      } on FormatException {
        hasRemoteHost = false;
      }
    }
    return (hasCompanion, hasRemoteHost);
  }

  /// Reads ambient companion/host hints from SharedPreferences and unlocks matching badges.
  Future<({bool hasCompanion, bool hasRemoteHost})> readAmbientSignals() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final (hasCompanion, hasRemoteHost) = _ambientFromPrefs(prefs);
      return (hasCompanion: hasCompanion, hasRemoteHost: hasRemoteHost);
    } on Object {
      return (hasCompanion: false, hasRemoteHost: false);
    }
  }

  static EasterEggState _merge(EasterEggState disk, EasterEggState memory) {
    final diskHasAny =
        disk.isUnlocked ||
        disk.isStargazer ||
        disk.visitedHorizon ||
        disk.badges.isNotEmpty ||
        disk.workshopLikeMilestone > 0 ||
        disk.workshopDownloadMilestone > 0 ||
        disk.pendingWorkshopEcho != null;
    final memoryHasAny =
        memory.isUnlocked ||
        memory.isStargazer ||
        memory.visitedHorizon ||
        memory.badges.isNotEmpty ||
        memory.workshopLikeMilestone > 0 ||
        memory.workshopDownloadMilestone > 0 ||
        memory.pendingWorkshopEcho != null;
    if (!diskHasAny && !memoryHasAny) {
      return const EasterEggState();
    }
    final mergedBadges = <EasterEggBadgeId, int>{...disk.badges};
    for (final entry in memory.badges.entries) {
      final existing = mergedBadges[entry.key];
      if (existing == null || entry.value < existing) {
        mergedBadges[entry.key] = entry.value;
      }
    }
    final unlockedAt = switch ((disk.unlockedAtMs, memory.unlockedAtMs)) {
      (final int a, final int b) => a <= b ? a : b,
      (final int a, null) => a,
      (null, final int b) => b,
      (null, null) => null,
    };
    final stargazer = _mergeStargazer(disk.stargazer, memory.stargazer);
    final likeMilestone = math.max(disk.workshopLikeMilestone, memory.workshopLikeMilestone);
    final downloadMilestone = math.max(disk.workshopDownloadMilestone, memory.workshopDownloadMilestone);
    final memoryAdvancedWorkshop =
        memory.workshopLikeMilestone > disk.workshopLikeMilestone ||
        memory.workshopDownloadMilestone > disk.workshopDownloadMilestone;
    return EasterEggState(
      unlockedAtMs: unlockedAt,
      callsign: disk.callsign ?? memory.callsign ?? (unlockedAt == null ? null : deriveEasterEggCallsign(unlockedAt)),
      stargazer: stargazer,
      pendingCompanionEcho: memory.isUnlocked && !disk.isUnlocked
          ? memory.pendingCompanionEcho
          : disk.pendingCompanionEcho,
      pendingStargazerEcho: memory.isStargazer && !disk.isStargazer
          ? memory.pendingStargazerEcho
          : disk.pendingStargazerEcho,
      visitedHorizon: disk.visitedHorizon || memory.visitedHorizon,
      badges: Map.unmodifiable(mergedBadges),
      workshopLikeMilestone: likeMilestone,
      workshopDownloadMilestone: downloadMilestone,
      pendingWorkshopEcho: memoryAdvancedWorkshop
          ? (memory.pendingWorkshopEcho ?? disk.pendingWorkshopEcho)
          : (disk.pendingWorkshopEcho ?? memory.pendingWorkshopEcho),
    );
  }

  static StargazerRecord? _mergeStargazer(StargazerRecord? disk, StargazerRecord? memory) {
    if (disk == null) return memory;
    if (memory == null) return disk;
    if (disk.githubId != memory.githubId) return memory;
    return memory.copyWith(
      serialNo: memory.serialNo ?? disk.serialNo,
      islandDna: memory.islandDna ?? disk.islandDna,
      dnaHash: memory.dnaHash ?? disk.dnaHash,
      claimedAt: memory.claimedAt ?? disk.claimedAt,
      totalClaimed: memory.totalClaimed ?? disk.totalClaimed,
    );
  }

  Future<void> _persist(EasterEggState snapshot) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(easterEggStorageKey, jsonEncode(snapshot.toJson()));
    } on Object {
      // Missing platform storage in isolated widget tests leaves memory authoritative.
    }
  }

  /// Completes the 10-knock sequence and evaluates all eligible badges.
  ({bool newlyUnlocked, List<EasterEggBadgeId> newBadges}) unlockFromKnocks({
    DateTime? now,
    bool hasCompanion = false,
    bool hasRemoteHost = false,
  }) {
    final clock = (now ?? ref.read(easterEggClockProvider)()).toLocal();
    final ts = clock.toUtc().millisecondsSinceEpoch;
    final wasUnlocked = state.isUnlocked;
    final nextBadges = <EasterEggBadgeId, int>{...state.badges};
    final added = <EasterEggBadgeId>[];

    void grant(EasterEggBadgeId id) {
      if (!nextBadges.containsKey(id)) {
        nextBadges[id] = ts;
        added.add(id);
      }
    }

    grant(EasterEggBadgeId.chimneyKnocker);
    if (isEasterEggNightWatch(clock)) grant(EasterEggBadgeId.nightWatch);
    if (hasCompanion) grant(EasterEggBadgeId.cabinConfidant);
    if (hasRemoteHost || state.visitedHorizon) grant(EasterEggBadgeId.horizonVoyager);

    final unlockedAt = state.unlockedAtMs ?? ts;
    final next = state.copyWith(
      unlockedAtMs: unlockedAt,
      callsign: state.callsign ?? deriveEasterEggCallsign(unlockedAt),
      pendingCompanionEcho: wasUnlocked ? state.pendingCompanionEcho : true,
      badges: nextBadges,
    );
    state = next;
    unawaited(_persist(next));
    return (newlyUnlocked: !wasUnlocked, newBadges: added);
  }

  /// Records a GitHub-verified Stargazer medal and engraves `@login` + star timestamp.
  bool recordVerifiedStargazer({
    required int githubId,
    required String login,
    int? starredAtMs,
    int? serialNo,
    WhaleIslandDna? islandDna,
    String? dnaHash,
    String? claimedAt,
    int? totalClaimed,
    DateTime? now,
  }) {
    final verifiedAt = (now ?? ref.read(easterEggClockProvider)()).toUtc().millisecondsSinceEpoch;
    final existing = state.stargazer;
    final sameUser = existing != null && existing.githubId == githubId;
    final starTs = starredAtMs ?? (sameUser ? existing.starredAtMs : null) ?? verifiedAt;
    final wasStargazer = state.isStargazer;
    final record = StargazerRecord(
      githubId: githubId,
      login: login,
      starredAtMs: starTs,
      verifiedAtMs: verifiedAt,
      serialNo: serialNo ?? (sameUser ? existing.serialNo : null),
      islandDna: islandDna ?? (sameUser ? existing.islandDna : null),
      dnaHash: dnaHash ?? (sameUser ? existing.dnaHash : null),
      claimedAt: claimedAt ?? (sameUser ? existing.claimedAt : null),
      totalClaimed: totalClaimed ?? (sameUser ? existing.totalClaimed : null),
    );
    final nextBadges = <EasterEggBadgeId, int>{...state.badges};
    nextBadges[EasterEggBadgeId.stargazer] = starTs;
    final next = state.copyWith(
      stargazer: record,
      pendingStargazerEcho: wasStargazer ? state.pendingStargazerEcho : true,
      badges: nextBadges,
    );
    state = next;
    unawaited(_persist(next));
    return !wasStargazer;
  }

  /// Locks authoritative global `serialNo` & `dna` returned by `/api/island/claim`.
  void recordWhaleIslandClaim(WhaleIslandClaimResult claim, {DateTime? now}) {
    final existing = state.stargazer;
    final nowMs = (now ?? ref.read(easterEggClockProvider)()).toUtc().millisecondsSinceEpoch;
    final claimedAtMs = claim.claimedAtTime?.toUtc().millisecondsSinceEpoch;
    final sameUser = existing != null && existing.githubId == claim.githubId;
    final starTs = (sameUser ? existing.starredAtMs : null) ?? claimedAtMs ?? nowMs;
    final record = StargazerRecord(
      githubId: claim.githubId,
      login: claim.handle,
      starredAtMs: starTs,
      verifiedAtMs: (sameUser ? existing.verifiedAtMs : null) ?? nowMs,
      serialNo: claim.serialNo,
      islandDna: claim.dna,
      dnaHash: claim.dnaHash,
      claimedAt: claim.claimedAt,
      totalClaimed: claim.totalClaimed,
    );
    final nextBadges = <EasterEggBadgeId, int>{...state.badges};
    nextBadges.putIfAbsent(EasterEggBadgeId.stargazer, () => starTs);
    final next = state.copyWith(
      stargazer: record,
      pendingStargazerEcho: state.isStargazer ? state.pendingStargazerEcho : true,
      badges: nextBadges,
    );
    state = next;
    unawaited(_persist(next));
  }

  /// Re-evaluates ambient badges once the secret door has already been unlocked.
  List<EasterEggBadgeId> syncAmbientBadges({
    DateTime? now,
    bool hasCompanion = false,
    bool hasRemoteHost = false,
  }) {
    if (!state.isUnlocked) return const [];
    final clock = (now ?? ref.read(easterEggClockProvider)()).toLocal();
    final ts = clock.toUtc().millisecondsSinceEpoch;
    final nextBadges = <EasterEggBadgeId, int>{...state.badges};
    final added = <EasterEggBadgeId>[];

    void grant(EasterEggBadgeId id) {
      if (!nextBadges.containsKey(id)) {
        nextBadges[id] = ts;
        added.add(id);
      }
    }

    if (isEasterEggNightWatch(clock)) grant(EasterEggBadgeId.nightWatch);
    if (hasCompanion) grant(EasterEggBadgeId.cabinConfidant);
    if (hasRemoteHost || state.visitedHorizon) grant(EasterEggBadgeId.horizonVoyager);

    if (added.isEmpty) return const [];
    final next = state.copyWith(badges: nextBadges);
    state = next;
    unawaited(_persist(next));
    return added;
  }

  /// Records a visit to `chimneys.ai`; lights up `horizonVoyager` immediately if unlocked.
  bool markHorizonVisited({DateTime? now}) {
    final ts = (now ?? ref.read(easterEggClockProvider)()).toUtc().millisecondsSinceEpoch;
    final nextBadges = <EasterEggBadgeId, int>{...state.badges};
    var granted = false;
    if (state.isUnlocked && !nextBadges.containsKey(EasterEggBadgeId.horizonVoyager)) {
      nextBadges[EasterEggBadgeId.horizonVoyager] = ts;
      granted = true;
    }
    if (state.visitedHorizon && !granted) return false;
    final next = state.copyWith(visitedHorizon: true, badges: nextBadges);
    state = next;
    unawaited(_persist(next));
    return granted;
  }

  /// Atomically consumes the one-shot Stargazer gratitude echo in 伙伴小屋.
  bool takeStargazerEcho({DateTime? now}) {
    if (!state.pendingStargazerEcho) return false;
    final ts = (now ?? ref.read(easterEggClockProvider)()).toUtc().millisecondsSinceEpoch;
    final nextBadges = <EasterEggBadgeId, int>{...state.badges};
    if (state.isUnlocked) {
      nextBadges.putIfAbsent(EasterEggBadgeId.cabinConfidant, () => ts);
    }
    final next = state.copyWith(pendingStargazerEcho: false, badges: nextBadges);
    state = next;
    unawaited(_persist(next));
    return true;
  }

  /// Atomically consumes the one-shot greeting echo in 伙伴小屋 and lights `cabinConfidant`.
  bool takeCompanionEcho({DateTime? now}) {
    if (!state.pendingCompanionEcho) return false;
    final ts = (now ?? ref.read(easterEggClockProvider)()).toUtc().millisecondsSinceEpoch;
    final nextBadges = <EasterEggBadgeId, int>{...state.badges};
    nextBadges.putIfAbsent(EasterEggBadgeId.cabinConfidant, () => ts);
    final next = state.copyWith(pendingCompanionEcho: false, badges: nextBadges);
    state = next;
    unawaited(_persist(next));
    return true;
  }

  static int _highestMilestone(int total, List<int> tiers) {
    var reached = 0;
    for (final tier in tiers) {
      if (total >= tier) reached = tier;
    }
    return reached;
  }

  /// Evaluates Workshop creator badge & like/download milestones locally.
  ///
  /// Watermarks are strictly monotonic (never downgrade or re-fire for an
  /// already-reached tier). When both likes and downloads cross a new tier in
  /// the same refresh, likes take priority for the spoken echo while both
  /// watermarks advance together.
  ({bool badgeUnlocked, WorkshopMilestoneEcho? echo}) recordWorkshopCreatorProgress({
    required bool hasApprovedWork,
    required int totalLikes,
    required int totalDownloads,
    String? topWorkTitle,
    DateTime? now,
  }) {
    final ts = (now ?? ref.read(easterEggClockProvider)()).toUtc().millisecondsSinceEpoch;
    final likes = totalLikes < 0 ? 0 : totalLikes;
    final downloads = totalDownloads < 0 ? 0 : totalDownloads;
    final nextBadges = <EasterEggBadgeId, int>{...state.badges};
    var badgeUnlocked = false;
    if (hasApprovedWork && !nextBadges.containsKey(EasterEggBadgeId.workshopCreator)) {
      nextBadges[EasterEggBadgeId.workshopCreator] = ts;
      badgeUnlocked = true;
    }
    final reachedLike = _highestMilestone(likes, workshopLikeMilestones);
    final reachedDownload = _highestMilestone(downloads, workshopDownloadMilestones);
    final likeAdvanced = reachedLike > state.workshopLikeMilestone;
    final downloadAdvanced = reachedDownload > state.workshopDownloadMilestone;
    final cleanTitle = topWorkTitle?.trim();
    final title = (cleanTitle != null && cleanTitle.isNotEmpty)
        ? (cleanTitle.length <= 80 ? cleanTitle : '${cleanTitle.substring(0, 79)}…')
        : null;
    WorkshopMilestoneEcho? newEcho;
    if (likeAdvanced) {
      newEcho = WorkshopMilestoneEcho(
        kind: WorkshopMilestoneKind.likes,
        milestone: reachedLike,
        total: likes,
        topWorkTitle: title,
      );
    } else if (downloadAdvanced) {
      newEcho = WorkshopMilestoneEcho(
        kind: WorkshopMilestoneKind.downloads,
        milestone: reachedDownload,
        total: downloads,
        topWorkTitle: title,
      );
    }
    if (!badgeUnlocked && !likeAdvanced && !downloadAdvanced) {
      return (badgeUnlocked: false, echo: null);
    }
    final next = state.copyWith(
      badges: nextBadges,
      workshopLikeMilestone: likeAdvanced ? reachedLike : state.workshopLikeMilestone,
      workshopDownloadMilestone: downloadAdvanced ? reachedDownload : state.workshopDownloadMilestone,
      pendingWorkshopEcho: newEcho ?? state.pendingWorkshopEcho,
    );
    state = next;
    unawaited(_persist(next));
    return (badgeUnlocked: badgeUnlocked, echo: newEcho);
  }

  /// Atomically consumes the one-shot Workshop creator milestone echo in 伙伴小屋.
  WorkshopMilestoneEcho? takeWorkshopEcho({DateTime? now}) {
    final echo = state.pendingWorkshopEcho;
    if (echo == null) return null;
    final ts = (now ?? ref.read(easterEggClockProvider)()).toUtc().millisecondsSinceEpoch;
    final nextBadges = <EasterEggBadgeId, int>{...state.badges};
    if (state.isUnlocked) {
      nextBadges.putIfAbsent(EasterEggBadgeId.cabinConfidant, () => ts);
    }
    final next = state.copyWith(clearPendingWorkshopEcho: true, badges: nextBadges);
    state = next;
    unawaited(_persist(next));
    return echo;
  }
}
