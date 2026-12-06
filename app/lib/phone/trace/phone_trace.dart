import 'dart:convert';

import '../operator/phone_operator_receipts.dart';
import '../operator/phone_operator_request_log.dart';

/// A native task uses one Android elapsedRealtime clock, including device sleep.
/// Identifiers used to join engine records never enter the exported report.
class PhoneTraceEntry {
  const PhoneTraceEntry({
    required this.traceId,
    required this.taskId,
    required this.startMs,
    required this.endMs,
    required this.completed,
    required this.callCount,
    required this.callsTruncated,
    required this.waitsTruncated,
  });

  factory PhoneTraceEntry.fromMap(Map<Object?, Object?> map) {
    final traceId = map['trace_id'];
    if (traceId is! String ||
        !RegExp(r'^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}-[1-9][0-9]*$').hasMatch(traceId)) {
      _invalid();
    }
    final start = _integer(map, 'start_ms');
    final end = _optionalInteger(map, 'end_ms');
    final completed = _boolean(map, 'completed');
    if (end != null && end < start || completed && end == null) _invalid();
    return PhoneTraceEntry(
      traceId: traceId,
      taskId: _optionalInteger(map, 'task_id'),
      startMs: start,
      endMs: end,
      completed: completed,
      callCount: _integer(map, 'call_count'),
      callsTruncated: _boolean(map, 'calls_truncated'),
      waitsTruncated: _boolean(map, 'waits_truncated'),
    );
  }

  final String traceId;
  final int? taskId;
  final int startMs;
  final int? endMs;
  final bool completed;
  final int callCount;
  final bool callsTruncated;
  final bool waitsTruncated;

  int? get elapsedMs => completed && endMs != null ? endMs! - startMs : null;

  String get processId => traceId.substring(0, traceId.lastIndexOf('-'));
}

class PhoneTrace {
  const PhoneTrace({
    required this.entry,
    required this.sessionId,
    required this.runId,
    required this.calls,
    required this.userWaits,
  });

  factory PhoneTrace.fromMap(Map<Object?, Object?> map) {
    if (map['schema_version'] != 1 || map['source'] != 'runtime_counter') _invalid();
    final entry = PhoneTraceEntry.fromMap(map);
    final calls = [for (final row in _rows(map, 'calls')) PhoneTraceCall.fromMap(row)];
    if (calls.length > entry.callCount || !entry.callsTruncated && calls.length != entry.callCount) _invalid();
    for (final call in calls) {
      if (call.startMs < entry.startMs || entry.endMs != null && call.endMs > entry.endMs!) _invalid();
      if (!entry.waitsTruncated && call.userWaitMs == null) _invalid();
    }
    final waits = <({int start, int end})>[];
    for (final row in _rows(map, 'user_waits')) {
      final start = _integer(row, 'start_ms'), end = _integer(row, 'end_ms');
      if (end < start || start < entry.startMs || entry.endMs != null && end > entry.endMs!) _invalid();
      waits.add((start: start, end: end));
    }
    return PhoneTrace(
      entry: entry,
      sessionId: _optionalString(map, 'session_id'),
      runId: _optionalString(map, 'run_id'),
      calls: List.unmodifiable(calls),
      userWaits: List.unmodifiable(waits),
    );
  }

  final PhoneTraceEntry entry;
  final String? sessionId;
  final String? runId;
  final List<PhoneTraceCall> calls;
  final List<({int start, int end})> userWaits;

  /// The engine mints an incarnation UUID followed by its durable turn number.
  /// Companion and legacy callers have no proven durable-turn association.
  int? get engineTurn {
    final match = RegExp(r'^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}:([0-9]+)$').firstMatch(runId ?? '');
    return match == null ? null : int.tryParse(match[1]!);
  }
}

class PhoneTraceCall {
  const PhoneTraceCall({
    required this.callId,
    required this.tool,
    required this.startMs,
    required this.endMs,
    required this.userWaitMs,
    required this.outcome,
    required this.responseChars,
    required this.hasImage,
    required this.stepsTruncated,
    required this.steps,
  });

  factory PhoneTraceCall.fromMap(Map<Object?, Object?> map) {
    final start = _integer(map, 'start_ms'), end = _integer(map, 'end_ms');
    final wait = _optionalInteger(map, 'user_wait_ms');
    final outcome = map['outcome'];
    if (end < start ||
        wait != null && wait > end - start ||
        !const {'success', 'error', 'denied', 'stopped'}.contains(outcome)) {
      _invalid();
    }
    return PhoneTraceCall(
      callId: _optionalString(map, 'call_id'),
      tool: _tools.contains(map['tool']) ? map['tool'] as String : 'unknown',
      startMs: start,
      endMs: end,
      userWaitMs: wait,
      outcome: outcome as String,
      responseChars: _integer(map, 'response_chars'),
      hasImage: _boolean(map, 'has_image'),
      stepsTruncated: _boolean(map, 'steps_truncated'),
      steps: List.unmodifiable([for (final row in _rows(map, 'steps')) PhoneTraceStep.fromMap(row)]),
    );
  }

  final String? callId;
  final String tool;
  final int startMs;
  final int endMs;
  final int? userWaitMs;
  final String outcome;
  final int responseChars;
  final bool hasImage;
  final bool stepsTruncated;
  final List<PhoneTraceStep> steps;

  Map<String, Object?> toJson(int index, {required bool completeWaits}) => {
    'index': index,
    'tool': tool,
    'start_ms': startMs,
    'end_ms': endMs,
    'user_wait_ms': completeWaits ? userWaitMs : null,
    'outcome': outcome,
    'response_chars': responseChars,
    'has_image': hasImage,
    'steps_truncated': stepsTruncated,
    'steps': [for (final step in steps) step.toJson()],
  };

  static const _tools = {
    'apps',
    'open',
    'intent',
    'calendar_list',
    'notify',
    'clipboard',
    'screen',
    'collect',
    'tap',
    'type',
    'scroll',
    'key',
    'tap_xy',
    'handoff',
    'android_shell',
    'diagnostics',
    'replay',
    'run',
    'task',
  };
}

class PhoneTraceStep {
  const PhoneTraceStep(
    this.index,
    this.resolveMs,
    this.actMs,
    this.waitMs,
    this.waitedFor, {
    this.completed,
    this.waitEventCount,
    this.treeNodeVisits,
  });

  factory PhoneTraceStep.fromMap(Map<Object?, Object?> map) => PhoneTraceStep(
    _integer(map, 'index'),
    _optionalInteger(map, 'resolve_ms'),
    _optionalInteger(map, 'act_ms'),
    _optionalInteger(map, 'wait_ms'),
    const {'expect', 'expected', 'condition', 'stable', 'settled', 'timeout', 'none'}.contains(map['waited_for'])
        ? map['waited_for'] as String
        : null,
    completed: map.containsKey('completed') ? _boolean(map, 'completed') : null,
    waitEventCount: _optionalInteger(map, 'wait_event_count'),
    treeNodeVisits: _optionalInteger(map, 'tree_node_visits'),
  );

  final int index;
  final int? resolveMs;
  final int? actMs;
  final int? waitMs;
  final String? waitedFor;
  // Older records have no completion or count evidence.
  final bool? completed;
  final int? waitEventCount;
  final int? treeNodeVisits;

  Map<String, Object?> toJson() => {
    'index': index,
    'resolve_ms': resolveMs,
    'act_ms': actMs,
    'wait_ms': waitMs,
    'waited_for': waitedFor,
    if (completed != null) 'completed': completed,
    'wait_event_count': waitEventCount,
    'tree_node_visits': treeNodeVisits,
  };
}

/// Reported usage for one settled engine attempt, not one physical request.
/// Preflight may send nothing; an adapter may retry internally. Its durable
/// interval also includes engine work, not just model time.
class PhoneEngineAttempt {
  const PhoneEngineAttempt({
    required this.step,
    required this.inputTokens,
    required this.outputTokens,
    required this.cachedInputTokens,
    required this.engineIntervalMs,
    required this.partial,
  });

  final int step;
  final int? inputTokens;
  final int? outputTokens;
  final int? cachedInputTokens;
  final int? engineIntervalMs;
  final bool partial;

  Map<String, Object?> toJson(int index) => {
    'index': index,
    'observation': 'engine_attempt',
    'step': step,
    'input_tokens': inputTokens,
    'output_tokens': outputTokens,
    'cached_input_tokens': cachedInputTokens,
    'duration_ms': null,
    'engine_interval_ms': engineIntervalMs,
    'partial': partial,
  };
}

class PhoneTraceSummary {
  PhoneTraceSummary(this.trace, {this.engineAttempts, PhoneOperatorRequestLog? requestLog})
    : _operatorReceipts = trace.entry.taskId == null
          ? const []
          : requestLog?.peek(trace.entry.taskId!, traceProcessId: trace.entry.processId) ?? const [];

  final PhoneTrace trace;
  final List<PhoneOperatorRequestReceipt> _operatorReceipts;

  /// Null until the exact full engine turn is known. Even a complete turn does
  /// not establish physical request coverage or complete provider token totals.
  final List<PhoneEngineAttempt>? engineAttempts;

  Map<String, Object?> toJson() {
    final entry = trace.entry;
    final elapsed = entry.elapsedMs;
    final waits = _merge(trace.userWaits);
    final waitMs = elapsed == null || entry.waitsTruncated ? null : _length(waits);
    int? phoneMs, modelEngineMs;
    if (elapsed != null && !entry.callsTruncated && !entry.waitsTruncated) {
      final active = _merge([for (final call in trace.calls) (start: call.startMs, end: call.endMs)]);
      var waitingInsideCalls = 0;
      var callIndex = 0, waitIndex = 0;
      while (callIndex < active.length && waitIndex < waits.length) {
        final call = active[callIndex], wait = waits[waitIndex];
        final start = call.start > wait.start ? call.start : wait.start;
        final end = call.end < wait.end ? call.end : wait.end;
        if (end > start) waitingInsideCalls += end - start;
        if (call.end <= wait.end) {
          callIndex++;
        } else {
          waitIndex++;
        }
      }
      phoneMs = _length(active) - waitingInsideCalls;
      modelEngineMs = elapsed - phoneMs - waitMs!;
    }
    final attempts = engineAttempts;
    int? engineDuration() {
      if (attempts == null) return null;
      var sum = 0;
      for (final attempt in attempts) {
        final value = attempt.engineIntervalMs;
        if (value == null) return null;
        sum += value;
        if (sum > 9007199254740991) return null;
      }
      return sum;
    }

    return {
      'schema_version': 1,
      'source': 'runtime_counter',
      'trace_id': entry.traceId,
      'task_id': entry.taskId,
      'completed': entry.completed,
      'calls_truncated': entry.callsTruncated,
      'waits_truncated': entry.waitsTruncated,
      'elapsed_scope': 'native_task',
      'model_scope': attempts == null ? 'unknown' : 'engine_turn',
      'metrics': {
        // Durable assistant records do not count physical dispatches. A missing
        // retry receipt may also hide usage, so no complete totals are inferred.
        'model_calls': null,
        'input_tokens': null,
        'output_tokens': null,
        'cached_input_tokens': null,
        'misoperations': null,
        'main_interruptions': null,
      },
      'elapsed_ms': elapsed,
      'phone_ms': phoneMs,
      'user_wait_ms': waitMs,
      'model_engine_ms': modelEngineMs,
      'model_ms': null,
      'engine_model_ms': engineDuration(),
      'tool_calls': entry.callCount,
      'calls': [
        for (final (index, call) in trace.calls.indexed) call.toJson(index, completeWaits: !entry.waitsTruncated),
      ],
      // Observations have distinct scopes; neither list proves complete task coverage.
      'model_requests': [
        for (final (index, attempt) in (attempts ?? <PhoneEngineAttempt>[]).indexed) attempt.toJson(index),
        for (final (index, receipt) in _operatorReceipts.indexed)
          {
            'index': (attempts?.length ?? 0) + index,
            'observation': 'operator_request',
            // Native invocation UUID plus its request ordinal; contains no application text.
            'request_id': receipt.requestId,
            'duration_ms': (receipt.endedAt - receipt.startedAt).inMilliseconds,
            // Stream consumption can wait for a native step. This is not pure provider latency.
            'duration_scope': 'request_stream_including_consumer_wait',
            'outcome': receipt.outcome.name,
            'usage_scope': 'provider_reported',
            'input_tokens': receipt.inputTokens,
            'output_tokens': receipt.outputTokens,
            'cached_input_tokens': receipt.cachedInputTokens,
            'cached_input_source': receipt.cachedInputSource,
          },
      ],
    };
  }

  String exportJson() => const JsonEncoder.withIndent('  ').convert(toJson());
}

List<({int start, int end})> _merge(Iterable<({int start, int end})> intervals) {
  final sorted = intervals.toList()..sort((a, b) => a.start.compareTo(b.start));
  final result = <({int start, int end})>[];
  for (final interval in sorted) {
    if (result.isEmpty || interval.start > result.last.end) {
      result.add(interval);
    } else if (interval.end > result.last.end) {
      result[result.length - 1] = (start: result.last.start, end: interval.end);
    }
  }
  return result;
}

int _length(Iterable<({int start, int end})> intervals) =>
    intervals.fold(0, (sum, span) => sum + span.end - span.start);

List<Map<Object?, Object?>> _rows(Map<Object?, Object?> map, String key) {
  final value = map[key];
  if (value is! List) _invalid();
  return [
    for (final row in value)
      if (row is Map) row else _invalid(),
  ];
}

int _integer(Map<Object?, Object?> map, String key) => _optionalInteger(map, key) ?? _invalid();

int? _optionalInteger(Map<Object?, Object?> map, String key) {
  final value = map[key];
  if (value == null) return null;
  if (value is! int || value < 0) _invalid();
  return value;
}

bool _boolean(Map<Object?, Object?> map, String key) {
  final value = map[key];
  if (value is! bool) _invalid();
  return value;
}

String? _optionalString(Map<Object?, Object?> map, String key) {
  final value = map[key];
  if (value != null && value is! String) _invalid();
  return value as String?;
}

Never _invalid() => throw const FormatException('Invalid phone trace');
