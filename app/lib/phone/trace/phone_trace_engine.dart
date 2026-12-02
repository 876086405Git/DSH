import 'package:dsh_client/dsh_client.dart';

import 'phone_trace.dart';

/// Reads durable history without activating a session, starting a model request,
/// retaining messages, or changing the conversation selected by the UI.
Future<List<PhoneEngineAttempt>?> readPhoneEngineAttempts(DshClient client, PhoneTrace trace) async {
  final session = trace.sessionId;
  final turn = trace.engineTurn;
  if (session == null || turn == null || trace.entry.taskId == null || !trace.entry.completed || trace.calls.isEmpty) {
    return null;
  }
  final SessionProjections? cut;
  try {
    cut = await client.projections(session);
  } on StateError {
    // The optional SDK read can fail when its HTTP client is retired. This
    // boundary also includes SDK decoding; native and attribution parsing do not.
    return null;
  }
  if (cut == null || cut.asOfSeq < 0) return null;
  final events = <SessionLogEvent>[];
  int? before;
  // Native tasks can outlive the chat history window. Page to this exact turn,
  // with a bound on a developer export's work; missing history remains unknown.
  while (events.length < 10000) {
    final HistoryPage page;
    try {
      page = await client.history(session, throughSeq: cut.asOfSeq, beforeSeq: before, maxMessages: 500);
    } on StateError {
      // A partial history cannot establish a complete set of engine attempts.
      return null;
    }
    if (page.events.isEmpty) return null;
    final oldest = page.events.map((event) => event.seq).reduce((a, b) => a < b ? a : b);
    if (before != null && oldest >= before) return null;
    events.addAll(page.events);
    if (page.events.any((event) => event is TurnStartedEvent && event.turn == turn) || !page.hasMore) break;
    before = oldest;
  }
  return phoneEngineAttempts(trace, events);
}

/// Reads terminal engine attempts, including retries visible in the log. An
/// adapter may preflight or retry internally, so these are not physical model
/// request counters and their reported usage cannot prove complete turn costs.
List<PhoneEngineAttempt>? phoneEngineAttempts(PhoneTrace trace, Iterable<SessionLogEvent> history) {
  final turn = trace.engineTurn;
  if (turn == null ||
      trace.entry.taskId == null ||
      !trace.entry.completed ||
      trace.calls.isEmpty ||
      trace.entry.callsTruncated) {
    return null;
  }
  final events = history.toList()..sort((a, b) => a.seq.compareTo(b.seq));
  final starts = events.whereType<TurnStartedEvent>().where((event) => event.turn == turn).toList();
  final ends = events.whereType<TurnEndedEvent>().where((event) => event.turn == turn).toList();
  if (starts.length != 1 || ends.length != 1 || ends.single.seq <= starts.single.seq) return null;
  final start = starts.single, end = ends.single;
  final run = events.where((event) => event.seq >= start.seq && event.seq <= end.seq).toList();
  // A missing event could hold another attempt. Duplicates also invalidate the
  // association; overlapping pages must not repeat the same reported usage.
  if (run.length != end.seq - start.seq + 1) return null;
  for (var index = 0; index < run.length; index++) {
    if (run[index].seq != start.seq + index) return null;
  }
  final nativeCalls = <String, PhoneTraceCall>{};
  for (final call in trace.calls) {
    final id = call.callId;
    if (id == null || id.isEmpty || nativeCalls.containsKey(id)) return null;
    nativeCalls[id] = call;
  }
  final engineCalls = run.whereType<ToolCallEvent>().where((event) => event.turn == turn).toList();
  for (final entry in nativeCalls.entries) {
    final matches = engineCalls.where((event) => event.callId == entry.key).toList();
    if (matches.length != 1 || matches.single.name != 'mcp__phone__${entry.value.tool}') return null;
  }
  // If this turn contains more phone calls than this native task, attributing
  // the whole turn would double-count across separate native task records.
  if (engineCalls.where((event) => event.name.startsWith('mcp__phone__')).length != nativeCalls.length) return null;

  final attempts = <PhoneEngineAttempt>[];
  final startsByStep = <int, DateTime>{};
  final terminalSteps = <int>{};
  for (final event in run) {
    if (event is StepStartedEvent && event.turn == turn) {
      startsByStep[event.step] = event.time;
      continue;
    }
    if (event.type == 'llm/retry-started' && event.data['turn'] == turn && event.data['step'] is int) {
      startsByStep[event.data['step'] as int] = event.time;
      continue;
    }
    final step = switch (event) {
      AssistantMessageEvent(turn: final t, :final step) when t == turn => step,
      AssistantAttemptEvent(turn: final t, :final step) when t == turn => step,
      _ => null,
    };
    if (step == null) continue;
    terminalSteps.add(step);
    final boundary = startsByStep.remove(step);
    final interval = boundary == null || boundary.millisecondsSinceEpoch <= 0 || event.time.millisecondsSinceEpoch <= 0
        ? null
        : event.time.difference(boundary).inMilliseconds;
    final raw = _usage(event);
    final reported = raw?['reported'];
    final fields = raw?.containsKey('reported') == true ? (reported is Map ? reported : null) : raw;
    int? count(String key) {
      final value = fields?[key];
      if (value is! int || value < 0 || value > 9007199254740991) return null;
      // Older adapters normalized missing fields to zero for UI rendering.
      return reported is! Map && value == 0 ? null : value;
    }

    final input = count('inputTokens'), cached = count('cacheReadTokens'), written = count('cacheWriteTokens');
    final allInput = input == null || cached == null || written == null ? null : input + cached + written;
    attempts.add(
      PhoneEngineAttempt(
        step: step,
        inputTokens: allInput != null && allInput <= 9007199254740991 ? allInput : null,
        outputTokens: count('outputTokens'),
        cachedInputTokens: cached,
        engineIntervalMs: interval != null && interval >= 0 ? interval : null,
        partial: event is! AssistantMessageEvent || event.interrupted,
      ),
    );
  }
  // A crash may close the turn with no terminal record for its final attempt.
  // Earlier records do not then prove a complete list of engine observations.
  if (startsByStep.isNotEmpty ||
      run.whereType<StepStartedEvent>().any((event) => !terminalSteps.contains(event.step))) {
    return null;
  }
  return List.unmodifiable(attempts);
}

Map? _usage(SessionLogEvent event) {
  final raw = event.data['usage'];
  if (raw is Map) return raw;
  final stream = event.data['stream'];
  if (stream is! List) return null;
  for (final record in stream.reversed) {
    if (record is! Map || record['type'] != 'chunk') continue;
    final chunk = record['chunk'];
    if (chunk is Map && chunk['type'] == 'usage' && chunk['usage'] is Map) return chunk['usage'] as Map;
  }
  return null;
}
