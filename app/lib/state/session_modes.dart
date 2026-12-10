// What a conversation is set to right now: its permission preset, whether
// plan mode is on, and the agent preset it was started with. Read from the open chat's own log (the snapshot's
// projections, then any `permission/preset` / `plan/mode` events after them),
// so the composer's permission pill and the ＋ panel need no extra request.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_state.dart';

/// A conversation's preset and plan mode, as its log has them.
class SessionModes {
  const SessionModes({this.preset, this.plan = false, this.agentPreset});

  static const unknown = SessionModes();

  /// `read-only`, `workspace-write`, `auto`, `danger-full-access`, `custom`;
  /// null until the log or the snapshot says.
  final String? preset;

  /// Plan mode is on (logged: a selection made mid-turn shows once the next
  /// step takes it).
  final bool plan;

  /// The agent preset's id, from the snapshot; null until it says.
  final String? agentPreset;

  /// Looser than 工作区内修改: the pill above the composer says so.
  bool get risky => preset == 'danger-full-access' || preset == 'auto';

  @override
  bool operator ==(Object other) =>
      other is SessionModes && other.preset == preset && other.plan == plan && other.agentPreset == agentPreset;

  @override
  int get hashCode => Object.hash(preset, plan, agentPreset);
}

final _modesCache = Expando<
  ({int epoch, int asOfSeq, String? basePreset, bool basePlan, int? lastSeq, String? preset, bool plan})
>('sessionModes');

/// Folds [projections] and the [events] logged after them.
SessionModes foldSessionModes(SessionProjections projections, Iterable<SessionLogEvent> events) {
  final basePreset = projections.permissionPreset;
  final planValue = projections.values['plan'];
  final basePlan = planValue is Map && planValue['active'] == true;
  if (events is SessionLogView) {
    final cached = _modesCache[events];
    final bool incremental =
        cached != null &&
        cached.epoch == events.epoch &&
        cached.asOfSeq == projections.asOfSeq &&
        cached.basePreset == basePreset &&
        cached.basePlan == basePlan;
    var preset = incremental ? cached.preset : basePreset;
    var plan = incremental ? cached.plan : basePlan;
    var lastSeq = incremental ? cached.lastSeq : null;
    final fromSeq = lastSeq ?? projections.asOfSeq;
    for (final event in events.eventsAfter(fromSeq)) {
      lastSeq = event.seq;
      switch (event) {
        case PermissionPresetChangedEvent(preset: final next) when next.isNotEmpty:
          preset = next;
        case UnknownEvent(type: 'plan/mode', :final data):
          plan = data['active'] == true;
        default:
          break;
      }
    }
    _modesCache[events] = (
      epoch: events.epoch,
      asOfSeq: projections.asOfSeq,
      basePreset: basePreset,
      basePlan: basePlan,
      lastSeq: lastSeq,
      preset: preset,
      plan: plan,
    );
    return SessionModes(preset: preset, plan: plan, agentPreset: projections.agentPreset);
  }
  var preset = basePreset;
  var plan = basePlan;
  for (final event in events) {
    if (event.seq <= projections.asOfSeq) continue;
    switch (event) {
      case PermissionPresetChangedEvent(preset: final next) when next.isNotEmpty:
        preset = next;
      case UnknownEvent(type: 'plan/mode', :final data):
        plan = data['active'] == true;
      default:
        break;
    }
  }
  return SessionModes(preset: preset, plan: plan, agentPreset: projections.agentPreset);
}

/// [SessionModes] of an open conversation; recomputed whenever its log
/// changes, and only notifies when the answer does. The turns are traced
/// afresh exactly when the log changes; the items also change with every
/// streamed delta.
final sessionModesProvider = Provider.autoDispose.family<SessionModes, String>((ref, sessionId) {
  ref.watch(chatProvider(sessionId).select((s) => s.turns));
  final chat = ref.read(chatProvider(sessionId).notifier);
  return foldSessionModes(chat.projections, chat.events);
});
