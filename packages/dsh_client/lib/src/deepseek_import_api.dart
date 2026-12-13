/// DeepSeek account/archive import: one HTTP request, incremental NDJSON
/// progress and one terminal outcome. Sessions already written stay on cancel.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'carrier.dart';
import 'connection.dart';
import 'endpoint_compat.dart';
import 'errors.dart';
import 'json.dart';
import 'session_api.dart';

final class DeepSeekImportLimits {
  const DeepSeekImportLimits({required this.maxUploadBytes, required this.maxSessions, required this.account});
  final int maxUploadBytes;
  final int maxSessions;
  final bool account;
}

final class DeepSeekImportSkip {
  const DeepSeekImportSkip({required this.conversationId, required this.title, required this.reason});
  final String conversationId;
  final String? title;
  final String reason;
}

sealed class DeepSeekImportEvent {
  const DeepSeekImportEvent();
}

final class DeepSeekImportExport extends DeepSeekImportEvent {
  const DeepSeekImportExport(this.state);
  final String state;
}

final class DeepSeekImportDownload extends DeepSeekImportEvent {
  const DeepSeekImportDownload(this.received, this.total);
  final int received;
  final int? total;
}

final class DeepSeekImportProgress extends DeepSeekImportEvent {
  const DeepSeekImportProgress(this.done, this.total);
  final int done;
  final int total;
}

final class DeepSeekImportDone extends DeepSeekImportEvent {
  DeepSeekImportDone(
    this.workspaceId,
    this.workspacePath,
    List<String> sessionIds,
    this.conversationCount,
    this.omittedByLimit,
    List<DeepSeekImportSkip> skipped,
    this.reusedExportAt,
  ) : sessionIds = List.unmodifiable(sessionIds),
      skipped = List.unmodifiable(skipped);

  final String workspaceId;
  final String workspacePath;
  final List<String> sessionIds;
  final int conversationCount;
  final int omittedByLimit;
  final List<DeepSeekImportSkip> skipped;

  /// Account export reused by the Host, in Unix milliseconds; otherwise null.
  final int? reusedExportAt;
}

final class DeepSeekImportFailed extends DeepSeekImportEvent {
  const DeepSeekImportFailed(this.reason, this.message);
  final String reason;
  final String message;
}

/// The transport ended before a terminal outcome; partial imports may remain.
final class DeepSeekImportInterrupted implements Exception {
  const DeepSeekImportInterrupted([this.cause]);
  final Object? cause;

  @override
  String toString() => 'DeepSeekImportInterrupted: import ended before its outcome';
}

extension DshDeepSeekImport on DshClient {
  /// Null only when the endpoint is absent or the carrier cannot transport
  /// these HTTP streams. Authentication and business errors remain visible.
  Future<DeepSeekImportLimits?> deepSeekImportLimits() async {
    if (carrier is! DshHttpCarrier) return null;
    const endpoint = 'deepseekChatImport/limits';
    final Object? result;
    try {
      result = await rpc.call(endpoint);
    } catch (error) {
      if (isRemoteEndpointAbsent(error, endpoint)) return null;
      rethrow;
    }
    final value = _object(result);
    final account = value['account'];
    if (account is! bool) throw const DshProtocolException('deepseekChatImport/limits: invalid account capability');
    return DeepSeekImportLimits(
      maxUploadBytes: _integer(value['maxUploadBytes']),
      maxSessions: _integer(value['maxSessions']),
      account: account,
    );
  }

  Stream<DeepSeekImportEvent> importDeepSeekFromAccount({required String workspaceId}) {
    return _import((abort) => _http(this).postJsonStream(
      '/api/deepseek-chat-import/account',
      {'workspaceId': workspaceId, 'client': _clientMetadata()},
      abort: abort,
      // A server-side export may wait for many minutes between progress lines.
      idleTimeout: null,
    ));
  }

  Stream<DeepSeekImportEvent> importDeepSeekArchive({
    required String workspaceId,
    required Stream<List<int>> bytes,
    required int length,
  }) {
    return _import((abort) => _http(this).postStream(
      '/api/deepseek-chat-import/archive',
      bytes,
      length: length,
      query: {'workspaceId': workspaceId},
      abort: abort,
      idleTimeout: null,
    ));
  }
}

DshConnection _http(DshClient client) => switch (client.carrier) {
  DshHttpCarrier(:final connection) => connection,
  _ => throw const DshRemoteException(
    'deepseekChatImport/unsupported',
    'This connection cannot stream the DeepSeek import HTTP routes.',
  ),
};

Map<String, Object?> _clientMetadata() {
  // This is the calling client release, not the engine release. App builds
  // can supply their existing DSH_APP_VERSION; the fallback is this SDK's pubspec.
  const version = String.fromEnvironment('DSH_APP_VERSION', defaultValue: '0.1.0');
  final locale = Platform.localeName.split('.').first.split('@').first.replaceAll('_', '-');
  String headerText(String value) {
    final printable = value.replaceAll(RegExp(r'[^\x20-\x7e]'), '');
    return printable.length <= 64 ? printable : printable.substring(0, 64);
  }
  final language = headerText(locale);
  return {
    'version': headerText(version.split('+').first),
    'locale': language.isEmpty ? 'en' : language,
    'timezoneOffsetSeconds': DateTime.now().timeZoneOffset.inSeconds,
  };
}

Stream<DeepSeekImportEvent> _import(Future<DshHttpStreamResponse> Function(DshHttpAbort) open) {
  final abort = DshHttpAbort();
  DshHttpStreamResponse? response;
  StreamSubscription<DeepSeekImportEvent>? reader;
  StreamIterator<String>? chunks;
  var cancelled = false;
  late final StreamController<DeepSeekImportEvent> controller;

  Future<void> cancel() async {
    cancelled = true;
    abort.abort();
    // Stop event delivery before waking an async parser waiting for body bytes.
    // Cancelling an async* subscription alone does not interrupt its pending await.
    final readerCancellation = reader?.cancel();
    await chunks?.cancel();
    await readerCancellation;
    await response?.cancel();
  }

  Future<void> start() async {
    try {
      final opened = response = await open(abort);
      if (cancelled) {
        await opened.cancel();
        return;
      }
      if (opened.statusCode != HttpStatus.ok) {
        final body = await opened.body.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).join();
        throw DshHttpException(opened.statusCode, 'DeepSeek import: HTTP ${opened.statusCode}', body: body);
      }
      if (opened.contentType != 'application/x-ndjson') {
        throw const DshProtocolException('DeepSeek import: expected application/x-ndjson');
      }
      chunks = StreamIterator(opened.body.cast<List<int>>().transform(utf8.decoder));
      reader = _readEvents(chunks!, () => cancelled).listen(
        controller.add,
        onError: (Object error, StackTrace stack) {
          if (!cancelled) controller.addError(error, stack);
          unawaited(controller.close());
        },
        onDone: () => unawaited(controller.close()),
        cancelOnError: true,
      );
      if (controller.isPaused) reader!.pause();
    } catch (error, stack) {
      await response?.cancel();
      if (!cancelled) {
        controller.addError(error, stack);
        unawaited(controller.close());
      }
    }
  }

  controller = StreamController<DeepSeekImportEvent>(
    onListen: () => unawaited(start()),
    onPause: () => reader?.pause(),
    onResume: () => reader?.resume(),
    onCancel: cancel,
  );
  return controller.stream;
}

Stream<DeepSeekImportEvent> _readEvents(
  StreamIterator<String> chunks,
  bool Function() isCancelled,
) async* {
  final pending = StringBuffer();
  try {
    while (await chunks.moveNext()) {
      if (isCancelled()) return;
      final text = chunks.current;
      var start = 0;
      for (;;) {
        final end = text.indexOf('\n', start);
        if (end < 0) {
          pending.write(text.substring(start));
          break;
        }
        pending.write(text.substring(start, end));
        final line = pending.toString();
        pending.clear();
        start = end + 1;
        if (line.trim().isEmpty) continue;
        final event = _decodeLine(line);
        yield event;
        if (event is DeepSeekImportDone || event is DeepSeekImportFailed) return;
      }
    }
    if (isCancelled()) return;
    // Accept a complete final JSON outcome without a newline, but a torn final
    // line is an interrupted response, not an empty successful import.
    final last = pending.toString();
    if (last.trim().isNotEmpty) {
      final Object? decoded;
      try {
        decoded = jsonDecode(last);
      } on FormatException catch (error) {
        throw DeepSeekImportInterrupted(error);
      }
      final event = _event(decoded);
      yield event;
      if (event is DeepSeekImportDone || event is DeepSeekImportFailed) return;
    }
  } catch (error) {
    if (isCancelled()) return;
    if (error is DshProtocolException || error is DeepSeekImportInterrupted) {
      rethrow;
    }
    throw DeepSeekImportInterrupted(error);
  } finally {
    await chunks.cancel();
  }
  throw const DeepSeekImportInterrupted();
}

DeepSeekImportEvent _decodeLine(String text) {
  try {
    return _event(jsonDecode(text));
  } on FormatException {
    throw const DshProtocolException('DeepSeek import: malformed JSON line');
  }
}

DeepSeekImportEvent _event(Object? json) {
  final line = _object(json);
  switch (line['type']) {
    case 'export':
      return DeepSeekImportExport(_string(line['state']));
    case 'download':
      return DeepSeekImportDownload(_integer(line['received']), _optionalInteger(line['total']));
    case 'progress':
      return DeepSeekImportProgress(_integer(line['done']), _integer(line['total']));
    case 'outcome':
      final outcome = _object(line['outcome']);
      if (outcome['ok'] == false) {
        final error = _object(outcome['error']);
        return DeepSeekImportFailed(_string(error['reason']), _string(error['message']));
      }
      if (outcome['ok'] != true) throw const DshProtocolException('DeepSeek import: invalid outcome');
      final result = _object(outcome['value']);
      final sessions = result['sessionIds'];
      final skipped = result['skipped'];
      if (sessions is! List || sessions.any((id) => id is! String) || skipped is! List) {
        throw const DshProtocolException('DeepSeek import: invalid session or skip list');
      }
      return DeepSeekImportDone(
        _string(result['workspaceId']),
        _string(result['workspacePath']),
        sessions.cast<String>(),
        _integer(result['conversationCount']),
        _integer(result['omittedByLimit']),
        skipped.map((item) {
          final skip = _object(item);
          return DeepSeekImportSkip(
            conversationId: _string(skip['conversationId']),
            title: skip['title'] == null ? null : _string(skip['title']),
            reason: _string(skip['reason']),
          );
        }).toList(growable: false),
        _optionalInteger(outcome['reusedExportAt']),
      );
    default:
      throw const DshProtocolException('DeepSeek import: unknown event type');
  }
}

Map<String, Object?> _object(Object? value) => asMap(value) ?? (throw const DshProtocolException('DeepSeek import: expected object'));
String _string(Object? value) => value is String ? value : throw const DshProtocolException('DeepSeek import: expected text');
int _integer(Object? value) => value is int && value >= 0 ? value : throw const DshProtocolException('DeepSeek import: expected non-negative integer');
int? _optionalInteger(Object? value) => value == null ? null : _integer(value);
