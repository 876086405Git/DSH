// 轻量模式 (docs/design/companion.md §7): she talks to her model straight from
// the phone, with no engine and no host: DeepSeek's, with the API key saved in
// the app, or another the person picked (companion_mind.dart). Everything here
// is in the Messages format; a service that speaks OpenAI's is converted at the
// wire (companion_openai_wire.dart). The room writes new source lines to its
// shared SQLite owner; CompanionLightHistory below remains the reader for old
// visible logs.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dsh_client/companion.dart' show MemorySelection;
import 'package:dsh_client/dsh_client.dart' show CompanionScreenImage;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import 'companion_context.dart';
import 'companion_mind.dart';
import 'companion_openai_wire.dart';

export 'companion_mind.dart';

/// One verbatim transcript line. Request-only context is assembled separately.
class CompanionLine {
  const CompanionLine.user(this.text, {this.legacyText}) : fromHer = false;
  const CompanionLine.her(this.text) : fromHer = true, legacyText = null;

  static CompanionLine? fromJson(Object? json, {int version = 2}) {
    if (json is! Map) return null;
    final text = json['text'];
    if (text is! String || text.isEmpty) return null;
    final migrated = companionMigrateLegacyLine(text, version: version, user: json['role'] == 'user');
    return switch (json['role']) {
      'user' => CompanionLine.user(
        migrated.text,
        legacyText: migrated.legacyText ?? (json['legacyText'] is String ? json['legacyText'] as String : null),
      ),
      'assistant' => CompanionLine.her(text),
      _ => null,
    };
  }

  final bool fromHer;
  final String text;

  /// Lossless backup for a narrowly recognized v1 generated prefix.
  final String? legacyText;

  String get role => fromHer ? 'assistant' : 'user';

  Map<String, Object?> toJson() => {'role': role, 'text': text, if (legacyText != null) 'legacyText': legacyText};
}

/// The API's alternating request view. Joining here does not change the raw
/// SQLite message IDs, versions, or stored text used by extraction.
List<CompanionLine> companionLightContext(Iterable<CompanionLine> lines, {int window = 24}) {
  final all = lines.toList();
  var start = max(0, all.length - window);
  while (start < all.length && all[start].fromHer) {
    start++;
  }
  final out = <CompanionLine>[];
  for (final line in all.skip(start)) {
    if (out.isNotEmpty && out.last.fromHer == line.fromHer) {
      final joined = '${out.last.text}\n${line.text}';
      out[out.length - 1] = line.fromHer ? CompanionLine.her(joined) : CompanionLine.user(joined);
    } else {
      out.add(line);
    }
  }
  return out;
}

enum CompanionLightFailure { noKey, badKey, noModel, noCredit, busy, network, server }

/// What an answer other than 200 means to the person. Services disagree on the
/// status (a spent balance comes as 402, 403 or 429), so their words go first.
CompanionLightFailure _refusal(int status, String note) {
  final words = note.toLowerCase();
  if (status == 402 ||
      RegExp(r'insufficient.{0,12}(quota|balance|credit|fund)|credit balance|arrearage|余额|欠费').hasMatch(words)) {
    return CompanionLightFailure.noCredit;
  }
  return switch (status) {
    401 || 403 => CompanionLightFailure.badKey,
    404 => CompanionLightFailure.noModel,
    400 when RegExp(r'model.{0,80}not.{0,4}(exist|found)|(invalid|unknown) model|模型不存在').hasMatch(words) =>
      CompanionLightFailure.noModel,
    429 => CompanionLightFailure.busy,
    _ => CompanionLightFailure.server,
  };
}

enum CompanionHostFailure { disconnected, modelUnavailable, unavailable, busy, requestFailed, deviceConflict, retryClosed, selectionChanged, interrupted }

// Host failures keep their route identity through the Agent's existing error
// channel. In particular they never ask for a phone-only DeepSeek key.
CompanionHostFailure companionHostFailure(String? code, {int? httpStatus}) => switch (code) {
  _ when httpStatus == 429 => CompanionHostFailure.busy,
  'RATE_LIMIT' || 'companion/auxiliary-busy' => CompanionHostFailure.busy,
  'companion/auxiliary-model-unavailable' || 'UNKNOWN_MODEL' || 'MISSING_MODEL' =>
    CompanionHostFailure.modelUnavailable,
  'companion/auxiliary-selection-changed' => CompanionHostFailure.selectionChanged,
  'transport-error' || 'cancelled' => CompanionHostFailure.disconnected,
  'route-unavailable' ||
  'companion/auxiliary-unavailable' ||
  'companion/auxiliary-session-unavailable' ||
  'companion/auxiliary-forbidden' ||
  'COMPANION_AUXILIARY_UNAVAILABLE' ||
  'CLIENT_UPGRADE_REQUIRED' => CompanionHostFailure.unavailable,
  _ => CompanionHostFailure.requestFailed,
};

class CompanionLightError implements Exception {
  const CompanionLightError(this.failure, [this.detail]);

  final CompanionLightFailure failure;
  final String? detail;

  @override
  String toString() => 'CompanionLightError(${failure.name}${detail == null ? '' : ': $detail'})';
}

/// Fits the existing Agent error channel without widening Light's enum or
/// losing the Host reason when the Agent retains a failed turn.
class CompanionHostError extends CompanionLightError {
  const CompanionHostError(this.hostFailure, [String? detail])
    : super(
        hostFailure == CompanionHostFailure.busy ? CompanionLightFailure.busy : CompanionLightFailure.server,
        detail,
      );

  final CompanionHostFailure hostFailure;
}

/// One sent request's usage receipt. The raw objects retain the provider's
/// fields; missing final components stay unknown, including after a start-only
/// disconnect. [complete] means message_stop arrived, not that the answer was
/// usable: max_tokens and refusal still have their own [terminal].
class CompanionUsage {
  const CompanionUsage({
    required this.provider,
    required this.model,
    required this.startUsage,
    required this.finalUsage,
    required this.startEvent,
    required this.finalEvent,
    required this.semantics,
    required this.inputUncached,
    required this.inputCacheRead,
    required this.inputCacheWrite,
    required this.outputTokens,
    required this.stopReason,
    required this.terminal,
    required this.complete,
    required this.httpStatus,
    this.initialProviderRejection,
  });

  /// A view for the existing token UI. The caller records the original Host
  /// map first, including runtime-normalized fields absent from this view.
  factory CompanionUsage.fromReceipt(Map<String, Object?> receipt) {
    int? count(String key) => receipt[key] is int && (receipt[key]! as int) >= 0 ? receipt[key] as int : null;
    Map<String, Object?>? map(String key) =>
        receipt[key] is Map<String, Object?> ? receipt[key] as Map<String, Object?> : null;
    return CompanionUsage(
      provider: receipt['provider']! as String,
      model: receipt['model']! as String,
      startUsage: map('start_usage'),
      finalUsage: map('final_usage'),
      startEvent: receipt['start_event'] as String?,
      finalEvent: receipt['final_event'] as String?,
      semantics: receipt['usage_semantics'] as String? ?? 'unknown',
      inputUncached: count('input_uncached'),
      inputCacheRead: count('input_cache_read'),
      inputCacheWrite: count('input_cache_write'),
      outputTokens: count('output_tokens'),
      stopReason: receipt['stop_reason'] as String?,
      terminal: receipt['terminal'] as String? ?? 'incomplete',
      complete: receipt['complete'] == true,
      httpStatus: count('http_status'),
      initialProviderRejection: switch (receipt['initial_provider_rejection']) {
        final String kind => kind,
        _ => null,
      },
    );
  }

  final String provider;
  final String model;
  final Map<String, Object?>? startUsage;
  final Map<String, Object?>? finalUsage;
  final String? startEvent;
  final String? finalEvent;
  final String semantics;
  final int? inputUncached;
  final int? inputCacheRead;
  final int? inputCacheWrite;
  final int? outputTokens;
  final String? stopReason;

  /// complete, max_tokens, refusal, incomplete, http_error, provider_error,
  /// network_error, or cancelled.
  final String terminal;
  final bool complete;
  final int? httpStatus;
  // Only a busy response before any frame other than a heartbeat.
  final String? initialProviderRejection;

  /// An additive telemetry count of reported input components, not a complete
  /// billable input total. Unknown components remain null in the receipt.
  int? get reportedInputTokens {
    final parts = [inputUncached, inputCacheRead, inputCacheWrite].whereType<int>();
    return parts.isEmpty ? null : parts.fold<int>(0, (sum, part) => sum + part);
  }

  /// The usage-v4 ledger's token report: the start frame's input components,
  /// overlaid by the final frame's (output only ever from the final one); a
  /// field sent as null is -1.
  Map<String, Object?> get telemetry {
    const names = {
      'input_tokens': 'inputTokens',
      'cache_read_input_tokens': 'cacheReadTokens',
      'cache_creation_input_tokens': 'cacheWriteTokens',
      'output_tokens': 'outputTokens',
    };
    return {
      for (final MapEntry(:key, :value) in names.entries)
        if (finalUsage?.containsKey(key) ?? false)
          value: finalUsage![key] ?? -1
        else if (key != 'output_tokens' && (startUsage?.containsKey(key) ?? false))
          value: startUsage![key] ?? -1,
    };
  }

  /// A Host receipt's runtime-normalized report, if it has one. Its snapshots
  /// are cumulative for one call, so the last one stands for the whole call.
  static Map<String, Object?>? normalizedTelemetry(Map<String, Object?> receipt) {
    if (receipt['runtime_normalized_usage'] case [..., final Map<String, Object?> last]) {
      if (last['reported'] case final Map<String, Object?> reported) return reported;
      return {
        // A legacy adapter's default zero does not prove a reported zero.
        for (final key in ['inputTokens', 'outputTokens', 'cacheReadTokens', 'cacheWriteTokens'])
          if (last[key] case final value? when value != 0) key: value,
      };
    }
    return null;
  }

  /// Usage metadata only: no request body, credential, or generated text.
  Map<String, Object?> toJson() => {
    'provider': provider,
    'model': model,
    'start_usage': startUsage,
    'final_usage': finalUsage,
    'start_event': startEvent,
    'final_event': finalEvent,
    'usage_semantics': semantics,
    'input_uncached': inputUncached,
    'input_cache_read': inputCacheRead,
    'input_cache_write': inputCacheWrite,
    'output_tokens': outputTokens,
    'stop_reason': stopReason,
    'terminal': terminal,
    'complete': complete,
    'http_status': httpStatus,
    if (initialProviderRejection != null) 'initial_provider_rejection': initialProviderRejection,
  };
}

/// A client tool in the official Messages schema, without a custom tool type.
class CompanionAgentTool {
  const CompanionAgentTool({required this.name, required this.description, required this.inputSchema});

  final String name;
  final String description;
  final Map<String, Object?> inputSchema;

  Map<String, Object?> toJson() => {'name': name, 'description': description, 'input_schema': inputSchema};
}

class CompanionAgentToolCall {
  const CompanionAgentToolCall({required this.id, required this.name, required this.input});

  final String id;
  final String name;
  final Map<String, Object?> input;
}

class CompanionAgentToolResult {
  const CompanionAgentToolResult({
    required this.content,
    this.isError = false,
    this.notice,
    this.externalWebContent = false,
    this.externalNoticeContent = false,
  });

  /// Includes a truthful failure explanation: DeepSeek ignores is_error.
  final String content;
  final bool isError;

  /// The adapter actually returned public-web text or a report containing it.
  /// This is application provenance, never a field trusted from model input.
  final bool externalWebContent;

  /// The memory owner returned actual externally sourced notification material.
  /// Never inferred from user wording or from any model-supplied argument.
  final bool externalNoticeContent;

  /// A committed deletion's short natural acknowledgement, even if the next
  /// model request fails. This is spoken text, not a tool log.
  final String? notice;
}

class CompanionAgentMessage {
  CompanionAgentMessage({required List<Map<String, Object?>> content, required this.stopReason, Map<String, Object?>? source})
    : content = List.unmodifiable(content.map(Map<String, Object?>.unmodifiable)),
      source = source == null ? null : Map<String, Object?>.unmodifiable(source);

  final List<Map<String, Object?>> content;
  final String? stopReason;

  /// Request-local Host provenance/replay, never persisted as phone memory.
  /// Rebuilding a retired message deliberately does not inherit this field.
  final Map<String, Object?>? source;

  String get text => [for (final block in content) if (block['type'] == 'text') block['text']! as String].join();

  Map<String, Object?> toRequest() => {
    'role': 'assistant',
    'content': content,
    if (source != null) 'source': source,
  };

  List<CompanionAgentToolCall> get calls => [
    for (final block in content)
      if (block['type'] == 'tool_use')
        CompanionAgentToolCall(
          id: block['id'] as String,
          name: block['name'] as String,
          input: block['input'] as Map<String, Object?>,
        ),
  ];
}

/// Her reply to [lines], as text deltas. Cancelling the subscription drops the
/// request; [client] is the caller's to close.
///
/// [onSent] runs immediately before client.send, after local validation.
/// [onUsage] runs once in finally for that sent request, even after an error or
/// cancellation. The caller retains a reservation for unknown final usage.
/// [onUsageSettled] hears the same receipt as [CompanionUsage.telemetry] right
/// after, partial unless message_stop arrived.
Stream<String> streamCompanionReply({
  required http.Client client,
  required CompanionMind mind,
  required String system,
  required List<CompanionLine> lines,
  CompanionTurnContext? context,
  MemorySelection? memory,
  CompanionScreenImage? image,
  int maxTokens = 800,
  void Function()? onSent,
  void Function(CompanionUsage usage)? onUsage,
  void Function(Map<String, Object?> usage, {required bool partial})? onUsageSettled,
}) {
  final exchange = _LightExchange();
  return exchange.bind(_streamCompanionMessage(
    exchange: exchange,
    client: client,
    mind: mind,
    system: system,
    messages: () => companionRequestMessages(
      [for (final line in lines) (role: line.role, text: line.text)],
      context: context,
      memory: memory,
      image: image,
    ),
    maxTokens: maxTokens,
    onSent: onSent,
    onUsage: onUsage,
    onUsageSettled: onUsageSettled,
  ));
}

/// The same wire and receipt as the text-only entry point. Tool arguments are
/// accumulated by content index and are exposed only after message_stop.
/// The caller executes calls after this stream (and its receipt finally) ends.
Stream<String> streamCompanionAgentReply({
  required http.Client client,
  required CompanionMind mind,
  required String system,
  required List<Map<String, Object?>> messages,
  required List<CompanionAgentTool> tools,
  required void Function(CompanionAgentMessage) onMessage,
  int maxTokens = 800,
  void Function()? onSent,
  void Function(CompanionUsage usage)? onUsage,
  void Function(Map<String, Object?> usage, {required bool partial})? onUsageSettled,
}) {
  final exchange = _LightExchange();
  return exchange.bind(_streamCompanionMessage(
    exchange: exchange,
    client: client,
    mind: mind,
    system: system,
    messages: () => messages,
    tools: tools,
    collector: _CompanionAgentMessageBuilder(),
    onMessage: onMessage,
    maxTokens: maxTokens,
    onSent: onSent,
    onUsage: onUsage,
    onUsageSettled: onUsageSettled,
  ));
}

/// [messages] as the Host or the phone's own service takes them. A turn may
/// move between the two: what a model thought goes back only where it thought
/// it, and the Host's replay note (`source`) only to the Host.
List<Map<String, Object?>> companionMessagesFor(List<Map<String, Object?>> messages, {required bool host}) => [
  for (final message in messages)
    {
      'role': message['role'],
      'content': switch (message['content']) {
        final List blocks when (message['source'] != null) != host => [
          for (final block in blocks.cast<Map<String, Object?>>())
            if (block['type'] != 'thinking' && block['type'] != 'redacted_thinking') block,
        ],
        final content => content,
      },
      if (host) 'source': ?message['source'],
    },
];

/// The Messages body used for dispatch and preflight accounting. This does not
/// send, choose a route, or create another conversational protocol.
Map<String, Object?> companionAgentRequestBody({
  required String system,
  required List<Map<String, Object?>> messages,
  List<CompanionAgentTool> tools = const [],
  CompanionMind mind = const CompanionMind.deepseek(),
  int maxTokens = 800,
}) => {
  'model': mind.model,
  'stream': true,
  'max_tokens': mind.allowance(maxTokens),
  // Off, a line comes back as quickly as she would say it.
  if (mind.deepSeek) 'thinking': {'type': 'disabled'},
  'system': system,
  'messages': companionMessagesFor(messages, host: false),
  if (tools.isNotEmpty) 'tools': [for (final tool in tools) tool.toJson()],
};

// Match the phone Host auxiliary frame budget. Count UTF-8 wire bytes before
// the decoder or LineSplitter can retain an unterminated line.
const _maxMessageEventBytes = 192 * 1024;

const _openAiDone = '[DONE]';

const _messageEventTooLarge = CompanionLightError(CompanionLightFailure.server, 'Messages event exceeds 192 KiB');

// Not an async* generator: cancelling one that waits for the next chunk only
// returns once the provider sends more bytes, so an idle timeout or a reader
// that stops would hang. The controller hands cancel, pause and resume to the
// body directly. Frames already found in a chunk are delivered before the
// overflow error, so a reader that stops at message_stop never sees it.
Stream<List<int>> _boundedMessageBytes(Stream<List<int>> source, {int maxBytes = _maxMessageEventBytes}) {
  var eventBytes = 0, commentBytes = 0;
  var atLineStart = true, comment = false, afterCR = false, afterFieldCR = false;
  late final StreamSubscription<List<int>> upstream;
  final controller = StreamController<List<int>>(sync: true);
  void read(List<int> chunk) {
    var start = 0;
    for (var i = 0; i < chunk.length; i++) {
      final byte = chunk[i];
      if (afterCR && byte == 10) {
        afterCR = false;
        if (!afterFieldCR) continue;
        // The LF completes the preceding field's CRLF, even in another chunk.
      } else {
        afterCR = byte == 13;
        if (afterCR || byte == 10) {
          final field = !atLineStart && !comment;
          afterFieldCR = afterCR && field;
          if (!field) {
            if (atLineStart) eventBytes = 0;
            controller.add(chunk.sublist(start, i + 1));
            start = i + 1;
          }
          atLineStart = true;
          if (!field) continue;
        } else if (atLineStart) {
          comment = byte == 0x3a; // SSE comment prefix ':'.
          commentBytes = 0;
          atLineStart = false;
        }
      }
      if ((comment ? ++commentBytes : ++eventBytes) > maxBytes) {
        controller.addError(_messageEventTooLarge);
        unawaited(upstream.cancel());
        unawaited(controller.close());
        return;
      }
    }
    if (start < chunk.length) controller.add(start == 0 ? chunk : chunk.sublist(start));
  }

  controller
    ..onListen = () {
      upstream = source.listen(read, onError: controller.addError, onDone: controller.close);
    }
    ..onPause = (() => upstream.pause())
    ..onResume = (() => upstream.resume())
    ..onCancel = (() => upstream.cancel());
  return controller.stream;
}

@visibleForTesting
Stream<List<int>> companionMessageBytesForTest(Stream<List<int>> source, {int maxBytes = _maxMessageEventBytes}) =>
    _boundedMessageBytes(source, maxBytes: maxBytes);

// The subscriber can leave while send waits for headers or the parser waits for a frame.
class _LightExchange {
  final abort = Completer<void>();
  StreamIterator<String>? lines;
  Future<void>? _bodyCleanup;

  Future<void> cancelBody() {
    final body = lines;
    if (body == null) return Future<void>.value();
    // StreamIterator forgets its subscription on the first cancel. Both
    // the reader and its receipt must await that same cleanup future.
    return _bodyCleanup ??= body.cancel();
  }

  Stream<String> bind(Stream<String> source) {
    late final StreamSubscription<String> reader;
    var finished = false;
    final output = StreamController<String>(sync: true);
    output
      ..onListen = () {
        reader = source.listen(output.add, onError: output.addError, onDone: () {
          finished = true;
          unawaited(output.close());
        });
      }
      ..onPause = (() => reader.pause())
      ..onResume = (() => reader.resume())
      ..onCancel = () async {
        if (finished) {
          return;
        }
        abort.complete();
        await Future.wait([reader.cancel(), cancelBody()]);
      };
    return output.stream;
  }
}

Stream<String> _streamCompanionMessage({
  required _LightExchange exchange,
  required http.Client client,
  required CompanionMind mind,
  required String system,
  required List<Map<String, Object?>> Function() messages,
  List<CompanionAgentTool> tools = const [],
  _CompanionAgentMessageBuilder? collector,
  void Function(CompanionAgentMessage)? onMessage,
  int maxTokens = 800,
  void Function()? onSent,
  void Function(CompanionUsage usage)? onUsage,
  void Function(Map<String, Object?> usage, {required bool partial})? onUsageSettled,
}) async* {
  if (exchange.abort.isCompleted) return;
  if (!mind.configured) throw const CompanionLightError(CompanionLightFailure.noKey);
  final openAi = mind.api == ProviderApi.openaiCompletions ? CompanionOpenAiReader() : null;
  final endpoint = mind.endpoint, key = mind.apiKey.trim();
  final body = companionAgentRequestBody(
    system: system,
    messages: messages(),
    tools: tools,
    mind: mind,
    maxTokens: maxTokens,
  );
  final request = http.AbortableRequest('POST', endpoint, abortTrigger: exchange.abort.future)
    ..headers.addAll({
      'content-type': 'application/json',
      'accept': 'text/event-stream',
      if (openAi == null) ...{
        if (key.isNotEmpty) 'x-api-key': key,
        'anthropic-version': '2023-06-01',
      } else if (key.isNotEmpty)
        'authorization': 'Bearer $key',
      ...mind.headers,
    })
    ..body = jsonEncode(openAi == null ? body : companionOpenAiBody(body, endpoint: endpoint));
  Map<String, Object?>? startUsage;
  Map<String, Object?>? finalUsage;
  String? stopReason;
  int? httpStatus;
  var terminal = 'cancelled';
  var complete = false, onlyHeartbeats = true;
  String? initialProviderRejection;
  // A failed local receipt reservation must prevent the request from leaving.
  onSent?.call();
  try {
    final pending = client.send(request);
    final response = await Future.any<http.StreamedResponse?>([
      pending,
      exchange.abort.future.then((_) => null),
    ]).timeout(const Duration(seconds: 30));
    if (response == null || exchange.abort.isCompleted) {
      // Some clients still return headers after cancellation. Release their response body too.
      pending.then((lateResponse) => lateResponse.stream.listen(null).cancel()).ignore();
      return;
    }
    httpStatus = response.statusCode;
    if (response.statusCode != 200) {
      terminal = 'http_error';
      // The body is only a note, read for a moment and a few hundred bytes at most.
      final note = await _note(response.stream, exchange);
      if (exchange.abort.isCompleted) return;
      throw CompanionLightError(_refusal(response.statusCode, note), '${response.statusCode} $note');
    }
    final events = _boundedMessageBytes(response.stream)
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        // A reply that stops arriving is a failed one, not a slow one.
        .timeout(const Duration(seconds: 45));
    final dataLines = <String>[];
    final lines = exchange.lines = StreamIterator(events);
    while (true) {
      final more = await lines.moveNext();
      // A service may leave out [DONE]: its finish reason has ended the reply.
      if (!more && !(openAi?.finished ?? false)) break;
      final line = more ? lines.current : '';
      if (line.isNotEmpty) {
        if (line == 'data') {
          dataLines.add('');
        } else if (line.startsWith('data:')) {
          dataLines.add(line.substring(line.startsWith('data: ') ? 6 : 5));
        }
        continue;
      }
      // An SSE event ends at a blank line. EOF alone cannot confirm a
      // trailing message_stop, and a JSON value may span several data fields.
      if (more && dataLines.isEmpty) continue;
      final data = more ? dataLines.join('\n') : _openAiDone;
      dataLines.clear();
      Object? event;
      try {
        event = jsonDecode(data);
      } on FormatException {
        // Non-JSON data, including [DONE], cannot establish an early rejection.
      }
      final ended = openAi != null && data.trim() == _openAiDone;
      if (event is! Map && !ended) {
        onlyHeartbeats = false;
        continue;
      }
      // An error event, or a bare {"error": …} (the API's own timeout answer has no type).
      if (event is Map && (event['type'] == 'error' || (event['type'] == null && event['error'] != null))) {
        terminal = 'provider_error';
        final error = event['error'];
        final (kind, code) = error is Map ? (error['type'], error['code']) : (null, null);
        final busy = kind == 'overloaded_error' || kind == 'rate_limit_error';
        if (busy && onlyHeartbeats) initialProviderRejection = kind as String;
        throw CompanionLightError(
          busy ? CompanionLightFailure.busy : _refusal(code is int ? code : 0, '$error'),
          error is Map ? '${error['message']}' : '$error',
        );
      }
      final Iterable<Map> events = openAi == null
          ? [event as Map]
          : ended
          ? openAi.close()
          : openAi.read(event as Map);
      for (final event in events) {
        if (event['type'] != 'ping') onlyHeartbeats = false;
        if (event['type'] != 'message_stop') collector?.add(event);
        switch (event['type']) {
          case 'content_block_start':
            final block = event['content_block'];
            if (block is Map &&
                block['type'] == 'text' &&
                block['text'] is String &&
                (block['text'] as String).isNotEmpty) {
              yield block['text'] as String;
            }
          case 'content_block_delta':
            final delta = event['delta'];
            if (delta is Map && delta['type'] == 'text_delta' && delta['text'] is String) {
              yield delta['text'] as String;
            }
          case 'message_start':
            final message = event['message'];
            if (message is Map && message['usage'] is Map) {
              startUsage ??= Map<String, Object?>.unmodifiable(message['usage'] as Map);
            }
          case 'message_delta':
            if (event['usage'] is Map) {
              finalUsage = Map<String, Object?>.unmodifiable(event['usage'] as Map);
            }
            final messageDelta = event['delta'];
            if (messageDelta is Map && messageDelta['stop_reason'] is String) {
              stopReason = messageDelta['stop_reason'] as String;
            }
          case 'message_stop':
            complete = true;
            terminal = switch (stopReason) {
              'max_tokens' => 'max_tokens',
              'refusal' => 'refusal',
              _ => 'complete',
            };
            if (collector != null && stopReason != 'max_tokens' && stopReason != 'refusal') {
              try {
                onMessage!(collector.finish(stopReason));
              } on FormatException catch (error) {
                terminal = 'provider_error';
                throw CompanionLightError(CompanionLightFailure.server, error.message);
              }
            }
            return;
        }
      }
    }
    if (exchange.abort.isCompleted) return;
    // The connection ended before message_stop: the reply is incomplete, not done.
    terminal = 'incomplete';
    throw const CompanionLightError(CompanionLightFailure.network, 'ended before message_stop');
  } on CompanionLightError catch (error) {
    if (identical(error, _messageEventTooLarge)) terminal = 'provider_error';
    rethrow;
  } on Object catch (error) {
    if (exchange.abort.isCompleted) return;
    terminal = 'network_error';
    throw CompanionLightError(CompanionLightFailure.network, '$error');
  } finally {
    try {
      await exchange.cancelBody();
    } finally {
      int? tokens(String key) {
        final value = finalUsage?[key];
        return value is int && value >= 0 ? value : null;
      }

      // The final message_delta.usage is cumulative. Do not add the
      // initial values, take maxima, or fill absent final fields from the start.
      final usage = CompanionUsage(
        provider: mind.provider,
        model: mind.model,
        startUsage: startUsage,
        finalUsage: finalUsage,
        startEvent: startUsage == null ? null : 'message_start',
        finalEvent: finalUsage == null ? null : 'message_delta',
        semantics: 'cumulative',
        inputUncached: tokens('input_tokens'),
        inputCacheRead: tokens('cache_read_input_tokens'),
        inputCacheWrite: tokens('cache_creation_input_tokens'),
        outputTokens: tokens('output_tokens'),
        stopReason: stopReason,
        terminal: terminal,
        complete: complete,
        httpStatus: httpStatus,
        initialProviderRejection: initialProviderRejection,
      );
      try {
        onUsage?.call(usage);
      } finally {
        // A local receipt write failure does not change the observed model usage.
        onUsageSettled?.call(usage.telemetry, partial: !complete);
      }
    }
  }
}

class _CompanionAgentMessageBuilder {
  final _blocks = <int, Map<String, Object?>>{};
  final _arguments = <int, StringBuffer>{};
  final _openTools = <int>{};
  FormatException? _error;

  void add(Map event) {
    if (_error != null) return;
    try {
      _add(event);
    } on FormatException catch (error) {
      // Still read message_delta usage and the actual stop reason. A truncated
      // tool must not replace a provider max_tokens/refusal receipt with a
      // locally inferred terminal, nor become executable along the way.
      _error = error;
    }
  }

  void _add(Map event) {
    final type = event['type'];
    if (type != 'content_block_start' && type != 'content_block_delta' && type != 'content_block_stop') return;
    final index = event['index'];
    if (index is! int || index < 0) throw const FormatException('Missing content block index');
    switch (type) {
      case 'content_block_start':
        final block = event['content_block'];
        if (block is! Map || _blocks.containsKey(index)) throw const FormatException('Invalid content block start');
        switch (block['type']) {
          case 'text':
            _blocks[index] = {'type': 'text', 'text': StringBuffer(block['text'] as String? ?? '')};
          // Never her words. The service may want it back with the results of this round's calls.
          case 'thinking':
            _blocks[index] = {'type': 'thinking', 'thinking': StringBuffer(block['thinking'] as String? ?? '')};
          case 'redacted_thinking':
            _blocks[index] = Map<String, Object?>.from(block);
          case 'tool_use':
            if (block['id'] is! String ||
                (block['id'] as String).isEmpty ||
                block['name'] is! String ||
                (block['name'] as String).isEmpty ||
                block['input'] is! Map) {
              throw const FormatException('Invalid tool call');
            }
            _blocks[index] = {
              'type': 'tool_use',
              'id': block['id'],
              'name': block['name'],
              'input': Map<String, Object?>.from(block['input'] as Map),
            };
            _arguments[index] = StringBuffer();
            _openTools.add(index);
          default:
            throw const FormatException('Unsupported content block');
        }
      case 'content_block_delta':
        final delta = event['delta'];
        if (delta is! Map) return;
        if (delta['type'] == 'text_delta' && delta['text'] is String) {
          // Preserve the existing text-delta contract; tool blocks below still
          // require their actual start and stop before an argument is usable.
          final block = _blocks.putIfAbsent(index, () => {'type': 'text', 'text': StringBuffer()});
          if (block['type'] != 'text') throw const FormatException('Text in a tool block');
          (block['text']! as StringBuffer).write(delta['text']);
        } else if (delta['type'] == 'thinking_delta') {
          (_blocks[index]!['thinking']! as StringBuffer).write(delta['thinking']);
        } else if (delta['type'] == 'signature_delta') {
          _blocks[index]!['signature'] = delta['signature'];
        } else if (delta['type'] == 'input_json_delta') {
          if (!_openTools.contains(index) || delta['partial_json'] is! String) {
            throw const FormatException('Arguments outside a tool block');
          }
          _arguments[index]!.write(delta['partial_json']);
        }
      case 'content_block_stop':
        if (_openTools.remove(index)) {
          final json = _arguments.remove(index)!.toString();
          final Object? input = json.isEmpty ? _blocks[index]!['input'] : jsonDecode(json);
          if (input is! Map) throw const FormatException('Tool arguments must be an object');
          _blocks[index]!['input'] = Map<String, Object?>.unmodifiable(input);
        }
    }
  }

  CompanionAgentMessage finish(String? stopReason) {
    if (_error case final error?) throw error;
    if (_openTools.isNotEmpty) throw const FormatException('Tool block did not finish');
    final indices = _blocks.keys.toList()..sort();
    final ids = <String>{};
    for (final block in _blocks.values) {
      if (block case {'type': final String type && ('text' || 'thinking')}) block[type] = '${block[type]}';
      if (block['type'] == 'tool_use' && !ids.add(block['id'] as String)) {
        throw const FormatException('Duplicate tool call ID');
      }
    }
    return CompanionAgentMessage(content: [for (final index in indices) _blocks[index]!], stopReason: stopReason);
  }
}

/// Up to [limit] bytes of an error body, within [wait]; never more, never longer.
Future<String> _note(Stream<List<int>> body, _LightExchange exchange, {int limit = 512, Duration wait = const Duration(seconds: 2)}) async {
  final bytes = <int>[];
  final done = Completer<void>();
  late final StreamSubscription<List<int>> sub;
  sub = body.listen(
    (chunk) {
      bytes.addAll(chunk.take(limit - bytes.length));
      if (bytes.length >= limit && !done.isCompleted) done.complete();
    },
    onError: (Object _) {
      if (!done.isCompleted) done.complete();
    },
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
    cancelOnError: true,
  );
  await Future.any([done.future, exchange.abort.future]).timeout(wait, onTimeout: () {});
  final cleanup = sub.cancel();
  if (exchange.abort.isCompleted) {
    await cleanup;
  } else {
    cleanup.ignore();
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// The light conversation, kept on this phone.
///
/// One page holds the current one. Reads, saves and clears of the same file
/// run one after another in the order they were asked for, across instances:
/// a page that has just closed finishes its last save before the next page
/// reads, and a clear cannot delete a save asked for after it.
class CompanionLightHistory {
  CompanionLightHistory(this.file);

  /// Next to the pack (`<root>/light-chat.json`): removing the pack keeps it.
  factory CompanionLightHistory.at(Directory root) => CompanionLightHistory(File('${root.path}/light-chat.json'));

  final File file;
  final List<CompanionLine> _lines = [];
  Future<void>? _loading;

  /// Bumped by [clear]: a read that started before it must not bring the old lines back.
  int _epoch = 0;

  /// The tail of each file's queue of reads and writes.
  static final _queues = <String, Future<void>>{};

  Future<void> _queued(Future<void> Function() op) {
    final key = file.absolute.path;
    final next = (_queues[key] ?? Future<void>.value()).then((_) => op()).catchError((Object _) {});
    _queues[key] = next;
    return next;
  }

  /// Lines kept on disk; older ones fall off.
  static const keep = 80;

  /// Lines sent with each message (about a dozen turns).
  static const window = 24;

  List<CompanionLine> get lines => List.unmodifiable(_lines);

  /// Reads the file once; every caller waits for that same read, so the old
  /// conversation always comes before anything added after it.
  Future<void> load() {
    final epoch = _epoch;
    return _loading ??= _queued(() async {
      try {
        final json = jsonDecode(await file.readAsString());
        if (epoch == _epoch && json is Map && json['lines'] is List) {
          final version = json['v'] == 1 ? 1 : 2;
          _lines.insertAll(0, [
            for (final line in json['lines'] as List) ?CompanionLine.fromJson(line, version: version),
          ]);
          if (_lines.length > keep) _lines.removeRange(0, _lines.length - keep);
        }
      } on Object {
        // Missing or unreadable: she starts afresh rather than not talking.
      }
    });
  }

  /// The caller must pass only the human's text; use streamCompanionReply's
  /// context argument for events. Integrate the page change with this schema.
  void add(CompanionLine line) {
    _lines.add(line);
    if (_lines.length > keep) _lines.removeRange(0, _lines.length - keep);
  }

  /// Takes back the last line when it's the person's and went unanswered.
  CompanionLine? dropUnanswered() => _lines.isNotEmpty && !_lines.last.fromHer ? _lines.removeLast() : null;

  /// What the model gets: the last [window] lines, starting with the person,
  /// with lines from the same side joined (the API wants them alternating).
  List<CompanionLine> context() {
    return companionLightContext(_lines, window: window);
  }

  /// Writes the conversation as it is now (taken at the call, not when the
  /// write's turn comes).
  Future<void> save() {
    final json = jsonEncode({
      'v': 2,
      'lines': [for (final line in _lines) line.toJson()],
    });
    return _queued(() async {
      try {
        await file.parent.create(recursive: true);
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(json);
        await temp.rename(file.path);
      } on Object {
        // A lost write costs her a little memory, never the conversation in progress.
      }
    });
  }

  Future<void> clear() {
    _epoch++;
    _lines.clear();
    return _queued(() async {
      try {
        if (await file.exists()) await file.delete();
      } on Object {
        // Nothing to forget, or it can't be: the next save overwrites it.
      }
    });
  }
}
