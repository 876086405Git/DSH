import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';

import '../operator/phone_operator_request_log.dart';
import 'phone_trace.dart';
import 'phone_trace_engine.dart';
import 'phone_trace_self_check.dart';

/// Android-only diagnostics channel; it never dispatches a phone action.
class PhoneTraceChannel {
  const PhoneTraceChannel();

  static const _channel = MethodChannel('dsh/phone/trace');

  Future<List<PhoneTraceEntry>> list() async {
    final value = await _channel.invokeListMethod<Object?>('list');
    if (value == null) throw const FormatException('Invalid phone trace list');
    return List.unmodifiable([
      for (final row in value)
        if (row is Map) PhoneTraceEntry.fromMap(row) else throw const FormatException('Invalid phone trace entry'),
    ]);
  }

  /// Null means that retention removed this record since the list was read.
  Future<PhoneTrace?> read(String traceId) async {
    final map = await _channel.invokeMapMethod<Object?, Object?>('read', {'trace_id': traceId});
    if (map == null) return null;
    final trace = PhoneTrace.fromMap(map);
    if (trace.entry.traceId != traceId) throw const FormatException('Phone trace identity changed');
    return trace;
  }

  /// Reads the independently stored three-read diagnostic, never an ordinary model task.
  Future<PhoneTraceSelfCheckSnapshot?> readSelfCheck(String runHandle) async {
    final map = await _channel.invokeMapMethod<Object?, Object?>('readSelfCheck', {'run_handle': runHandle});
    if (map == null) return null;
    final snapshot = PhoneTraceSelfCheckSnapshot.fromMap(map);
    if (snapshot.runHandle != runHandle) throw const FormatException('Local read trace identity changed');
    return snapshot;
  }

  Future<PhoneTraceSummary?> summary(
    String traceId, {
    DshClient? localClient,
    PhoneOperatorRequestLog? requestLog,
  }) async {
    final trace = await read(traceId);
    if (trace == null) return null;
    List<PhoneEngineAttempt>? attempts;
    if (localClient != null) {
      try {
        attempts = await readPhoneEngineAttempts(localClient, trace);
      } on DshException {
        // An offline, deleted or unavailable history cannot identify engine attempts.
      }
    }
    return PhoneTraceSummary(trace, engineAttempts: attempts, requestLog: requestLog);
  }

  Future<String?> exportJson(String traceId, {DshClient? localClient, PhoneOperatorRequestLog? requestLog}) async =>
      (await summary(traceId, localClient: localClient, requestLog: requestLog))?.exportJson();
}
