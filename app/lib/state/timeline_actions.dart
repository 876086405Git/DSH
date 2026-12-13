// Changing the Timeline from the phone (DSH 0.3 `/timeline` channel): pause or
// resume work, set a task's priority, and leave the agent a note. A pause,
// resume or note is saved first; the agent hears of it through an ordinary
// prompt in the session (steering a running turn), written the way the
// plugin's own client writes it (`src/client/actions.ts`).

import 'dart:math';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'chat_state.dart';
import 'connection_state.dart' show activeConnectionProvider;
import 'timeline_state.dart';

/// Whether the Timeline can be changed over this connection (a direct HTTP
/// Host; not a remote tunnel).
final timelineEditableProvider = Provider<bool>(
  (ref) => ref.watch(activeConnectionProvider.select((c) => c.value?.client.canEditTimeline ?? false)),
);

/// How a pause, resume or note went.
enum TimelineSent {
  /// Saved, and the agent was told.
  sent,

  /// Saved, but the prompt telling the agent may not have gone out.
  savedOnly,

  /// This Host has no Timeline to change.
  unavailable,
}

class TimelineEditor {
  TimelineEditor(this.ref, this.sessionId);

  final WidgetRef ref;
  final String sessionId;

  DshClient? get _client {
    final client = ref.read(activeConnectionProvider).value?.client;
    return client != null && client.canEditTimeline ? client : null;
  }

  static final _random = Random();

  static String _noteId() =>
      'note-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_random.nextInt(1 << 30).toRadixString(36)}';

  static TimelineTarget _target(TimelineTree tree, TimelineTask? task) =>
      task == null ? TimelineTarget.tree(tree.id) : TimelineTarget.task(tree.id, task.id);

  /// Asks the agent to pause, or to pick up again, the whole plan or one
  /// task. The tree only changes when the agent acts on it.
  Future<TimelineSent> control(TimelineTree tree, TimelineTask? task, TimelineIntent intent) async {
    final client = _client;
    if (client == null) return TimelineSent.unavailable;
    final l10n = appL10n;
    final result = await client.controlTimeline(
      sessionId,
      target: _target(tree, task),
      id: _noteId(),
      intent: intent,
      text: intent == TimelineIntent.pause ? l10n.chatTimelineMsgPause : l10n.chatTimelineMsgResume,
    );
    if (result == null) return TimelineSent.unavailable;
    if (!result.dispatch) return TimelineSent.sent;
    final message = [
      '${l10n.chatTimeline} · ${l10n.chatTimelineMsgControls}',
      _context(result.annotation, result.context, tree, task),
      '${result.annotation.text}\n${l10n.chatTimelineMsgControlReply}',
    ].join('\n\n');
    final told = await _tell(message);
    // A prompt can be admitted and still fail on the way back: unknown, never a resend.
    await client.setTimelineDelivery(
      sessionId,
      id: result.annotation.id,
      delivery: told ? TimelineDelivery.accepted : TimelineDelivery.unknown,
    );
    return told ? TimelineSent.sent : TimelineSent.savedOnly;
  }

  /// Leaves a note on the plan or a task and tells the agent, unless it has
  /// already answered.
  Future<TimelineSent> note(TimelineTree tree, TimelineTask? task, String text) async {
    final client = _client;
    if (client == null) return TimelineSent.unavailable;
    final l10n = appL10n;
    final result = await client.annotateTimeline(sessionId, target: _target(tree, task), id: _noteId(), text: text);
    if (result == null) return TimelineSent.unavailable;
    if (result.annotation.reply != null) return TimelineSent.sent;
    final message = [
      '${l10n.chatTimeline} · ${l10n.chatTimelineMsgNotes}',
      _context(result.annotation, result.context, tree, task),
      l10n.chatTimelineMsgNoteRequest,
      '${l10n.chatTimelineMsgUserNote}:\n${result.annotation.text}',
    ].join('\n\n');
    return await _tell(message) ? TimelineSent.sent : TimelineSent.savedOnly;
  }

  /// Leaves a note on a report and tells the agent, unless it has already
  /// answered. The plugin's own client words it the same way.
  Future<TimelineSent> noteReport(TimelineReport report, String text) async {
    final client = _client;
    if (client == null) return TimelineSent.unavailable;
    final l10n = appL10n;
    final result = await client.annotateTimeline(
      sessionId,
      target: TimelineTarget.report(report.id),
      id: _noteId(),
      text: text,
    );
    if (result == null) return TimelineSent.unavailable;
    if (result.annotation.reply != null) return TimelineSent.sent;
    final data = result.context is Map ? result.context! as Map : const {};
    final (start, end) = (data['start'], data['end']);
    final lines = [
      '${l10n.chatTimelineMsgReport}: ${start is String && end is String ? '$start – $end (${report.id})' : report.id}',
      '${l10n.chatTimelineMsgProgress}: ${report.progress.join(' ')}',
      if (report.uncertainties.isNotEmpty) '${l10n.chatTimelineMsgUncertain}: ${report.uncertainties.join(' ')}',
      if (report.userActions.isNotEmpty) '${l10n.chatTimelineMsgUserActions}: ${report.userActions.join(' ')}',
      '${l10n.chatTimelineMsgReference}: ${result.annotation.id}',
    ];
    final message = [
      '${l10n.chatTimeline} · ${l10n.chatTimelineMsgNotes}',
      lines.join('\n'),
      l10n.chatTimelineMsgNoteRequest,
      '${l10n.chatTimelineMsgUserNote}:\n${result.annotation.text}',
    ].join('\n\n');
    return await _tell(message) ? TimelineSent.sent : TimelineSent.savedOnly;
  }

  /// Sets or clears a task's priority. Null when the Host has no Timeline.
  Future<bool?> priority(TimelineTree tree, TimelineTask task, TimelinePriority? priority) async {
    final client = _client;
    if (client == null) return null;
    return client.setTimelinePriority(sessionId, tree: tree.id, task: task.id, priority: priority);
  }

  Future<bool> _tell(String message) async {
    try {
      return await ref.read(chatProvider(sessionId).notifier).send(message, verbatim: true);
    } catch (_) {
      return false;
    }
  }

  /// What the request is about, with the exact ids the agent's tools take.
  static String _context(TimelineAnnotation note, Object? context, TimelineTree tree, TimelineTask? task) {
    final l10n = appL10n;
    final data = context is Map ? context : const {};
    String? text(String key) => data[key] is String && (data[key] as String).isNotEmpty ? data[key] as String : null;
    final lines = <String>[];
    if (task != null) {
      final title = text('taskTitle') ?? task.title;
      final status = text('status') ?? task.status;
      lines.add('${l10n.chatTimelineMsgTask}: $title (${task.id}) · ${timelineStatusLabel(l10n, status)}');
    }
    lines.add('${l10n.chatTimelineMsgPlan}: ${text('treeTitle') ?? tree.title} (${tree.id})');
    final latest = text('note') ?? (task != null && task.note.isNotEmpty ? task.note : null);
    final details = text('description') ?? (task?.description.isNotEmpty == true ? task!.description : null);
    if (latest ?? details case final body?) {
      final label = latest != null ? l10n.chatTimelineMsgLatest : l10n.chatTimelineMsgDetails;
      lines.add('$label: ${body.length > 200 ? '${body.substring(0, 200)}…' : body}');
    }
    lines.add('${l10n.chatTimelineMsgReference}: ${note.id}');
    return lines.join('\n');
  }
}

String timelineStatusLabel(L10n l10n, String status) => switch (status) {
  'done' => l10n.chatTimelineDone,
  'active' => l10n.chatTimelineActive,
  'blocked' => l10n.chatTimelineBlocked,
  'paused' => l10n.chatTimelinePaused,
  _ => l10n.chatTimelinePending,
};
