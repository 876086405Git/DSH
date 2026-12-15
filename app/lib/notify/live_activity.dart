// The live activity (native: android/.../notify/LiveActivity.kt): one ongoing
// notification Android 16 promotes to a Live Update — the status bar chip, the
// top of the shade, the lock screen — and HyperOS, ColorOS and MagicOS draw in
// their islands.
//
// What it says is the pet's mood (pet_mood.dart) put into words, from the same
// reducer, so the island and the pet never disagree; it shows the pet's own
// picture for that state. Phone control is added natively and outranks this.
//
// | 宠物状态 | 实时活动 |
// |---|---|
// | thinking / working / juggling / sweeping | running: the clock in the chip |
// | notification | waiting: 「待确认」/「待回答」 |
// | attention | done: 「完成」 for the pet's moment, app in the background only |
// | error | failed: 「出错」, same |
// | anything else | running while something runs, else nothing |

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../l10n/l10n.dart';
import '../pets/pet_mood.dart';
import '../pets/pet_state.dart';
import 'chat_alerts.dart' show alertTitle;

enum LiveKind { running, waiting, done, failed }

/// What the live activity says. Equal values are not pushed again.
@immutable
class LiveActivity {
  const LiveActivity({
    required this.kind,
    required this.title,
    required this.text,
    required this.chip,
    required this.publicText,
    required this.mood,
    this.since,
    this.target,
    this.eventId,
    this.focusChip,
    this.requestId,
    this.approveLabel,
    this.declineLabel,
    this.hasActiveRuns,
    this.badgeCount,
  });

  final LiveKind kind;

  /// The conversation's title, masked.
  final String title;
  final String text;

  /// A word or two for the chip and the island.
  final String chip;

  /// Ultra-short 2–5 char label for HyperOS Super Island bigIslandArea.
  final String? focusChip;

  /// The lock screen's line when it hides sensitive content.
  final String publicText;

  /// The pet state whose picture goes with it.
  final PetStateName mood;

  /// When the run started: the chip counts up from it.
  final DateTime? since;

  /// The conversation a tap opens.
  final PetTarget? target;

  /// The request it waits on (real host eventId only; never synthetic).
  final String? eventId;

  /// Pending approval request ID when inline Allow/Deny actions are safe to offer.
  final String? requestId;
  final String? approveLabel;
  final String? declineLabel;

  /// True whenever ANY session is still running across connected hosts.
  final bool? hasActiveRuns;

  /// Extra concurrent active runs or pending items beyond the primary one (0 when single).
  final int? badgeCount;

  Map<String, Object?> toMap() => {
    'kind': kind.name,
    'title': title,
    'text': text,
    'chip': chip,
    'publicText': publicText,
    'mood': mood.name,
    'sinceMs': ?since?.millisecondsSinceEpoch,
    if (target case final target?) ...target.toMap(),
    'eventId': ?eventId,
    'focusChip': ?focusChip,
    'requestId': ?requestId,
    'approveLabel': ?approveLabel,
    'declineLabel': ?declineLabel,
    'hasActiveRuns': ?hasActiveRuns,
    'badgeCount': ?badgeCount,
  };

  @override
  bool operator ==(Object other) =>
      other is LiveActivity &&
      other.kind == kind &&
      other.title == title &&
      other.text == text &&
      other.chip == chip &&
      other.focusChip == focusChip &&
      other.publicText == publicText &&
      other.mood == mood &&
      other.since == since &&
      other.target == target &&
      other.eventId == eventId &&
      other.requestId == requestId &&
      other.approveLabel == approveLabel &&
      other.declineLabel == declineLabel &&
      other.hasActiveRuns == hasActiveRuns &&
      other.badgeCount == badgeCount;

  @override
  int get hashCode => Object.hash(
    kind,
    title,
    text,
    chip,
    focusChip,
    publicText,
    mood,
    since,
    target,
    eventId,
    requestId,
    approveLabel,
    declineLabel,
    hasActiveRuns,
    badgeCount,
  );

  @override
  String toString() => 'LiveActivity(${kind.name} "$title" · $text)';
}

/// What the live activity shows for [pet] (the global pet state); null: nothing.
///
/// [titles] holds the titles of conversations seen running (unmasked), so a
/// finished one keeps its name for its moment. [showDone] / [showFailed]
/// follow the 「一轮完成」 / 「出错或被停下」 notification switches.
LiveActivity? liveActivityOf({
  required PetState pet,
  required List<PetRun> runs,
  required List<PetPending> pending,
  PetFocus? focus,
  Map<PetTarget, String> titles = const {},
  bool showDone = true,
  bool showFailed = true,
}) {
  final l10n = appL10n;
  final roots = {for (final r in runs) PetTarget(r.host, r.root)};
  final running = roots.isNotEmpty;
  final fallbackTarget = pet.target ?? (running ? roots.first : null);
  if (fallbackTarget == null) return null;

  DateTime? started(PetTarget t) {
    DateTime? first;
    for (final r in runs) {
      final since = r.since;
      if (r.host != t.host || r.root != t.sessionId || since == null) continue;
      if (first == null || since.isBefore(first)) first = since;
    }
    return first;
  }

  // Its own title while it runs, else the one it last had.
  String titleFor(PetTarget t) {
    var title = titles[t];
    for (final r in runs) {
      final candidate = r.title;
      if (r.host == t.host && r.root == t.sessionId && candidate != null && candidate.trim().isNotEmpty) {
        title = candidate;
        break;
      }
    }
    // The open chat already follows title changes that an older list misses.
    final focusedTitle = focus?.title;
    if (focus?.target == t && focusedTitle != null && focusedTitle.trim().isNotEmpty) {
      title = focusedTitle;
    }
    return alertTitle(title);
  }

  /// Picks an actually running conversation when [pet.target] points at a
  /// finished/unseen conversation whose done/failed card was suppressed.
  PetTarget? runningTarget() {
    if (!running) return null;
    if (pet.target != null && roots.contains(pet.target)) return pet.target;
    PetRun? recent;
    for (final r in runs) {
      if (r.subagent) continue;
      if (recent == null || (r.since != null && (recent.since == null || r.since!.isAfter(recent.since!)))) {
        recent = r;
      }
    }
    return recent != null ? PetTarget(recent.host, recent.root) : roots.first;
  }

  int badgeCountFor(LiveKind kind) => switch (kind) {
    LiveKind.done || LiveKind.failed => roots.length.clamp(0, 99),
    LiveKind.waiting => math
        .max(pending.length - 1, {...roots, for (final p in pending) p.target}.length - 1)
        .clamp(0, 99),
    LiveKind.running => (roots.length - 1).clamp(0, 99),
  };

  // More conversations than the one it names: 「· 3 个对话在跑」.
  String counted(String line) => roots.length > 1 ? '$line · ${l10n.liveRunsCount(roots.length)}' : line;

  LiveActivity make(
    LiveKind kind,
    PetTarget target,
    String text,
    String chip,
    String focusChip,
    String publicText, {
    String? eventId,
    String? requestId,
  }) => LiveActivity(
    kind: kind,
    title: titleFor(target),
    text: text,
    chip: chip,
    focusChip: focusChip,
    publicText: publicText,
    mood: pet.state,
    since: kind == LiveKind.running || kind == LiveKind.waiting ? started(target) : null,
    target: target,
    eventId: eventId,
    requestId: requestId,
    approveLabel: requestId != null ? l10n.liveApprove : null,
    declineLabel: requestId != null ? l10n.liveDecline : null,
    hasActiveRuns: running,
    badgeCount: badgeCountFor(kind),
  );

  LiveActivity? runningAs(PetStateName state) {
    final target = runningTarget();
    if (target == null) return null;
    final (text, chip, focusChip) = switch (state) {
      PetStateName.working => (l10n.liveWorking, l10n.liveChipWorking, l10n.liveFocusChipWorking),
      PetStateName.juggling => (l10n.liveJuggling, l10n.liveChipJuggling, l10n.liveFocusChipJuggling),
      PetStateName.sweeping => (l10n.liveSweeping, l10n.liveChipSweeping, l10n.liveFocusChipSweeping),
      _ => (l10n.liveThinking, l10n.liveChipThinking, l10n.liveFocusChipThinking),
    };
    return make(LiveKind.running, target, counted(text), chip, focusChip, l10n.livePublicRunning);
  }

  switch (pet.state) {
    case PetStateName.notification:
      final request = pending.where((p) => p.target == fallbackTarget).firstOrNull ?? pending.firstOrNull;
      final target = request?.target ?? fallbackTarget;
      final question = request?.question ?? false;
      final realEventId = request?.realEventId;
      final requestId = !question && (request?.approvable ?? false) ? realEventId : null;
      final detail = request?.detail;
      final line = detail != null && detail.isNotEmpty
          ? detail
          : (question ? l10n.commonWaitingAnswer : l10n.commonWaitingApproval);
      return make(
        LiveKind.waiting,
        target,
        counted(line),
        question ? l10n.liveChipQuestion : l10n.liveChipApproval,
        question ? l10n.liveFocusChipQuestion : l10n.liveFocusChipApproval,
        l10n.livePublicWaiting,
        eventId: realEventId,
        requestId: requestId,
      );
    case PetStateName.attention when !pet.foreground && showDone:
      return make(
        LiveKind.done,
        fallbackTarget,
        l10n.statePetDone,
        l10n.liveChipDone,
        l10n.liveFocusChipDone,
        l10n.livePublicDone,
      );
    case PetStateName.error when !pet.foreground && showFailed:
      return make(
        LiveKind.failed,
        fallbackTarget,
        l10n.statePetFailed,
        l10n.liveChipFailed,
        l10n.liveFocusChipFailed,
        l10n.livePublicFailed,
      );
    case PetStateName.thinking || PetStateName.working || PetStateName.juggling || PetStateName.sweeping:
      return runningAs(pet.state);
    default:
      return runningAs(PetStateName.thinking);
  }
}

/// Remembers titles from [runs] and then the current [focus], newest last,
/// keeping at most [max].
void learnLiveTitles(Map<PetTarget, String> titles, List<PetRun> runs, {PetFocus? focus, int max = 32}) {
  for (final r in runs) {
    final title = r.title;
    if (title == null || title.trim().isEmpty) continue;
    final key = PetTarget(r.host, r.root);
    titles.remove(key);
    titles[key] = title;
  }
  final focusedTitle = focus?.title;
  if (focus != null && focusedTitle != null && focusedTitle.trim().isNotEmpty) {
    titles.remove(focus.target);
    titles[focus.target] = focusedTitle;
  }
  while (titles.length > max) {
    titles.remove(titles.keys.first);
  }
}
