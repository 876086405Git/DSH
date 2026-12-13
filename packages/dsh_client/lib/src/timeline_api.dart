/// Timeline edits use Connection RPC `/timeline` + `edit`, whose payload is
/// the edit itself. Typert `/api/<endpoint>` and its `{args}` are different.
library;

import 'dart:convert';

import 'carrier.dart';
import 'connection.dart';
import 'errors.dart';
import 'json.dart';
import 'rpc.dart';
import 'rpc_envelope.dart';
import 'session_api.dart';
import 'timeline_models.dart';

export 'timeline_models.dart';

extension TimelineApi on DshClient {
  /// Transport capability only. An unregistered Timeline plugin still
  /// returns null when an edit receives HTTP 404. No write is used to probe.
  bool get canEditTimeline => carrier is DshHttpCarrier;

  Future<TimelineImportResult?> importTimelineTree(
    String sessionId, {
    required String id,
    required String content,
    bool copy = false,
    bool continueWork = false,
  }) async {
    final value = await _timelineEdit({
      'action': 'import',
      'sessionId': sessionId,
      'id': id,
      'content': content,
      'copy': copy,
      'continue': continueWork,
    });
    return value == null ? null : TimelineImportResult.fromJson(value);
  }

  Future<TimelineRemoveResult?> removeTimelineTree(String sessionId, String tree, {bool? draft}) async {
    final value = await _timelineEdit({'action': 'remove', 'sessionId': sessionId, 'tree': tree, 'draft': ?draft});
    return value == null ? null : TimelineRemoveResult.fromJson(value);
  }

  /// Saves a pause/resume request. The caller follows [TimelineControlResult.dispatch]
  /// with a normal Session prompt and [setTimelineDelivery]. It must not
  /// report the work as paused/resumed merely because this edit succeeded.
  Future<TimelineControlResult?> controlTimeline(
    String sessionId, {
    required TimelineTarget target,
    required String id,
    required TimelineIntent intent,
    required String text,
  }) async {
    if (target.kind == 'report') throw ArgumentError.value(target.kind, 'target', 'control addresses a tree or task');
    final value = await _timelineEdit({
      'action': 'control',
      'sessionId': sessionId,
      'target': target.toJson(),
      'id': id,
      'intent': intent.name,
      'text': text,
    });
    return value == null ? null : TimelineControlResult.fromJson(value);
  }

  /// A prompt may fail after it was admitted. Record unknown instead of
  /// resending it. Null means this transport/Host lacks the channel.
  Future<bool?> setTimelineDelivery(String sessionId, {required String id, required TimelineDelivery delivery}) async =>
      await _timelineEdit({'action': 'delivery', 'sessionId': sessionId, 'id': id, 'delivery': delivery.name}) == null
      ? null
      : true;

  /// Saves the discussion. Agent notification is a separate normal prompt;
  /// a notification failure does not undo this committed annotation.
  Future<TimelineAnnotationResult?> annotateTimeline(
    String sessionId, {
    required TimelineTarget target,
    required String id,
    required String text,
  }) async {
    final value = await _timelineEdit({
      'action': 'annotate',
      'sessionId': sessionId,
      'target': target.toJson(),
      'id': id,
      'text': text,
    });
    return value == null ? null : TimelineAnnotationResult.fromJson(value);
  }

  Future<bool?> setTimelinePriority(
    String sessionId, {
    required String tree,
    required String task,
    required TimelinePriority? priority,
  }) async =>
      await _timelineEdit({
            'action': 'priority',
            'sessionId': sessionId,
            'tree': tree,
            'task': task,
            'priority': priority?.wire,
          }) ==
          null
      ? null
      : true;

  Future<Map<String, Object?>?> _timelineEdit(Map<String, Object?> payload) async {
    final transport = carrier;
    if (transport is! DshHttpCarrier) return null;
    const endpoint = '/timeline/edit';
    final rpcId = uuidV4();
    final envelope = <String, Object?>{'type': 'client-request', 'rpcId': rpcId, 'method': 'edit', 'payload': payload};
    transport.tracer?.call(DshTraceEntry('out', 'rpc', envelope));
    final response = await transport.connection.postJson(endpoint, envelope);
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw DshHttpException(
        response.statusCode,
        httpRpcStatusMessage(response.statusCode, endpoint),
        body: response.text,
      );
    }
    final Map<String, Object?>? decoded;
    try {
      decoded = asMap(jsonDecode(utf8.decode(response.body)));
    } on FormatException {
      throw const DshProtocolException('timeline: response is not JSON');
    }
    transport.tracer?.call(DshTraceEntry('in', 'rpc', {'endpoint': endpoint, 'body': decoded}));
    final result = readRpcEnvelope(decoded, rpcId, endpoint);
    final value = switch (result) {
      RpcOk(:final value) => asMap(value),
      RpcError(:final error) => throw error,
    };
    if (value == null || value['action'] != payload['action']) {
      throw const DshProtocolException('timeline: invalid edit result action');
    }
    return value;
  }
}
