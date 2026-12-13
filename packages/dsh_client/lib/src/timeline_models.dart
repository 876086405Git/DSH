/// Wire values of the Timeline owner's custom RPC channel.
library;

import 'errors.dart';
import 'json.dart';

enum TimelineIntent { pause, resume }

/// `sending` is Host-owned and cannot be submitted as a delivery receipt.
enum TimelineDelivery { accepted, unknown }

enum TimelinePriority {
  p0('P0'),
  p1('P1'),
  p2('P2'),
  p3('P3');

  const TimelinePriority(this.wire);
  final String wire;
}

final class TimelineTarget {
  const TimelineTarget.tree(String tree) : kind = 'tree', treeId = tree, taskId = null, reportId = null;
  const TimelineTarget.task(String tree, String task) : kind = 'task', treeId = tree, taskId = task, reportId = null;
  const TimelineTarget.report(String report) : kind = 'report', treeId = null, taskId = null, reportId = report;

  factory TimelineTarget.fromJson(Object? json) {
    final map = _map(json, 'target');
    return switch (map['kind']) {
      'tree' => TimelineTarget.tree(_string(map['tree'], 'tree')),
      'task' => TimelineTarget.task(_string(map['tree'], 'tree'), _string(map['task'], 'task')),
      'report' => TimelineTarget.report(_string(map['report'], 'report')),
      _ => throw const DshProtocolException('timeline: invalid target kind'),
    };
  }

  final String kind;
  final String? treeId;
  final String? taskId;
  final String? reportId;

  Map<String, Object?> toJson() => {'kind': kind, 'tree': ?treeId, 'task': ?taskId, 'report': ?reportId};
}

final class TimelineReply {
  const TimelineReply({required this.text, required this.createdAt});

  factory TimelineReply.fromJson(Object? json) {
    final map = _map(json, 'reply');
    return TimelineReply(text: _string(map['text'], 'text'), createdAt: _time(map['createdAt'], 'createdAt'));
  }

  final String text;
  final DateTime createdAt;
}

final class TimelineControlOutcome {
  const TimelineControlOutcome({required this.status, required this.at});

  factory TimelineControlOutcome.fromJson(Object? json) {
    final map = _map(json, 'outcome');
    return TimelineControlOutcome(status: _string(map['status'], 'status'), at: _time(map['at'], 'at'));
  }

  /// applied, completed, unavailable, answered or superseded. These confirm
  /// recorded task state, not the absence of external side effects.
  final String status;
  final DateTime at;
}

final class TimelineControlReceipt {
  const TimelineControlReceipt({required this.action, required this.delivery, this.outcome});

  factory TimelineControlReceipt.fromJson(Object? json) {
    final map = _map(json, 'control');
    return TimelineControlReceipt(
      action: _string(map['action'], 'action'),
      delivery: _string(map['delivery'], 'delivery'),
      outcome: map['outcome'] == null ? null : TimelineControlOutcome.fromJson(map['outcome']),
    );
  }

  final String action;
  final String delivery;
  final TimelineControlOutcome? outcome;
}

final class TimelineAnnotation {
  const TimelineAnnotation({
    required this.id,
    required this.target,
    required this.text,
    required this.createdAt,
    this.reply,
    this.control,
  });

  factory TimelineAnnotation.fromJson(Object? json) {
    final map = _map(json, 'annotation');
    return TimelineAnnotation(
      id: _string(map['id'], 'id'),
      target: TimelineTarget.fromJson(map['target']),
      text: _string(map['text'], 'text'),
      createdAt: _time(map['createdAt'], 'createdAt'),
      reply: map['reply'] == null ? null : TimelineReply.fromJson(map['reply']),
      control: map['control'] == null ? null : TimelineControlReceipt.fromJson(map['control']),
    );
  }

  final String id;
  final TimelineTarget target;
  final String text;
  final DateTime createdAt;
  final TimelineReply? reply;
  final TimelineControlReceipt? control;
}

final class TimelineImportResult {
  const TimelineImportResult({required this.tree, required this.reused, required this.notified});

  factory TimelineImportResult.fromJson(Map<String, Object?> map) => TimelineImportResult(
    tree: _string(map['tree'], 'tree'),
    reused: _bool(map['reused'], 'reused'),
    notified: _bool(map['notified'], 'notified'),
  );

  final String tree;
  final bool reused;
  final bool notified;
}

final class TimelineRemoveResult {
  const TimelineRemoveResult({required this.removed, required this.notified, required this.draft});

  factory TimelineRemoveResult.fromJson(Map<String, Object?> map) => TimelineRemoveResult(
    removed: _bool(map['removed'], 'removed'),
    notified: _bool(map['notified'], 'notified'),
    draft: map['draft'] == null ? false : _bool(map['draft'], 'draft'),
  );

  final bool removed;
  final bool notified;
  final bool draft;
}

final class TimelineControlResult {
  const TimelineControlResult({required this.annotation, required this.dispatch, required this.context});

  factory TimelineControlResult.fromJson(Map<String, Object?> map) => TimelineControlResult(
    annotation: TimelineAnnotation.fromJson(map['annotation']),
    dispatch: _bool(map['dispatch'], 'dispatch'),
    context: map['context'],
  );

  final TimelineAnnotation annotation;

  /// True asks the caller to send a normal Session prompt with this context
  /// and then save accepted/unknown via the delivery action. Saving this
  /// result alone does not mean the agent paused or resumed the task.
  final bool dispatch;
  final Object? context;
}

final class TimelineAnnotationResult {
  const TimelineAnnotationResult({required this.annotation, required this.context});

  factory TimelineAnnotationResult.fromJson(Map<String, Object?> map) =>
      TimelineAnnotationResult(annotation: TimelineAnnotation.fromJson(map['annotation']), context: map['context']);

  final TimelineAnnotation annotation;
  final Object? context;
}

Map<String, Object?> _map(Object? value, String field) =>
    asMap(value) ?? (throw DshProtocolException('timeline: invalid $field'));
String _string(Object? value, String field) =>
    asString(value) ?? (throw DshProtocolException('timeline: invalid $field'));
bool _bool(Object? value, String field) => asBool(value) ?? (throw DshProtocolException('timeline: invalid $field'));
DateTime _time(Object? value, String field) =>
    asEpochMs(value) ?? (throw DshProtocolException('timeline: invalid $field'));
