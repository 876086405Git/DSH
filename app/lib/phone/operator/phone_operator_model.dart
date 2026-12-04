import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart' show ProviderApi;
import 'package:http/http.dart' as http;

import 'phone_operator_loop.dart';
import 'phone_operator_receipts.dart';

/// A request-local view of a model already configured by the person. Never
/// persist this object or include its headers in an error or task transcript.
final class PhoneOperatorModel {
  const PhoneOperatorModel({
    required this.endpoint,
    required this.protocol,
    required this.model,
    required this.apiKey,
    this.headers = const {},
    this.thinkingOptions = const {},
    this.maxTokensField = 'max_completion_tokens',
    this.maxOutputTokens = 2000,
    this.supportsStore = true,
    this.supportsUsageInStreaming = true,
    this.requiresFinishReason = true,
    this.completionsOptions = const {},
    this.supportsImages = false,
  });

  final Uri endpoint;
  final ProviderApi protocol;
  final String model;
  final String apiKey;
  final Map<String, String> headers;
  // Wire settings for the lowest level this configured model offers.
  final Map<String, Object?> thinkingOptions;
  final String maxTokensField;
  final int maxOutputTokens;
  final bool supportsStore;
  final bool supportsUsageInStreaming;
  final bool requiresFinishReason;
  final Map<String, Object?> completionsOptions;
  final bool supportsImages;

  Object _userContent(String context, Uint8List? jpeg) {
    if (!supportsImages || jpeg == null || jpeg.isEmpty) return context;
    final data = base64Encode(jpeg);
    final responses = protocol == ProviderApi.openaiResponses;
    return [
      {'type': responses ? 'input_text' : 'text', 'text': context},
      switch (protocol) {
        ProviderApi.anthropicMessages => {
          'type': 'image',
          'source': {'type': 'base64', 'media_type': 'image/jpeg', 'data': data},
        },
        ProviderApi.openaiCompletions => {
          'type': 'image_url',
          'image_url': {'url': 'data:image/jpeg;base64,$data'},
        },
        ProviderApi.openaiResponses => {
          'type': 'input_image',
          'detail': 'auto',
          'image_url': 'data:image/jpeg;base64,$data',
        },
      },
    ];
  }

  Map<String, Object?> body(String rules, String context, {Uint8List? jpeg}) => switch (protocol) {
    ProviderApi.anthropicMessages => {
      'model': model,
      'system': rules,
      'messages': [
        {'role': 'user', 'content': _userContent(context, jpeg)},
      ],
      'max_tokens': maxOutputTokens,
      if (thinkingOptions.isEmpty) 'thinking': {'type': 'disabled'},
      ...thinkingOptions,
      'stream': true,
    },
    ProviderApi.openaiCompletions => {
      'model': model,
      'messages': [
        {'role': 'system', 'content': rules},
        {'role': 'user', 'content': _userContent(context, jpeg)},
      ],
      maxTokensField: maxOutputTokens,
      if (supportsStore) 'store': false,
      if (supportsUsageInStreaming) 'stream_options': {'include_usage': true},
      ...completionsOptions,
      ...thinkingOptions,
      'stream': true,
    },
    ProviderApi.openaiResponses => {
      'model': model,
      'instructions': rules,
      'input': [
        {'role': 'user', 'content': _userContent(context, jpeg)},
      ],
      'max_output_tokens': maxOutputTokens,
      'store': false,
      ...thinkingOptions,
      'stream': true,
    },
  };
}

final class PhoneOperatorModelError implements Exception {
  const PhoneOperatorModelError(this.code, [this.status]);
  final String code;
  final int? status;

  @override
  String toString() => 'PhoneOperatorModelError($code${status == null ? '' : ', $status'})';
}

/// One operator invocation runs requests in sequence against one configured model.
final class PhoneOperatorModelConnection {
  PhoneOperatorModelConnection([this._createClient]);
  final http.Client Function()? _createClient;
  http.Client? _client;

  http.Client _acquire() => _client ??= (_createClient ?? http.Client.new)();

  void _discard(http.Client client) {
    if (!identical(_client, client)) return;
    _client = null;
    try {
      client.close();
    } catch (_) {
      // A transport cleanup error must not replace the request result or its receipt.
    }
  }

  void close() {
    final client = _client;
    if (client != null) _discard(client);
  }
}

final _requestClock = Stopwatch()..start();

/// Emits only text deltas. A clean end means the provider explicitly completed
/// this response; EOF, refusal, tool calls and output truncation are errors.
/// The caller may already have executed an earlier line when one occurs.
Stream<String> streamPhoneOperatorModel({
  required PhoneOperatorModel model,
  required String rules,
  required String context,
  required PhoneOperatorCancellation cancellation,
  Uint8List? jpeg,
  http.Client Function()? clientFactory,
  PhoneOperatorModelConnection? connection,
  Duration idleTimeout = const Duration(seconds: 45),
  String? requestId,
  int? nativeTaskId,
  Duration Function()? now,
  FutureOr<void> Function(PhoneOperatorRequestReceipt)? onReceipt,
  void Function()? onSend,
}) async* {
  if (cancellation.isCancelled) return;
  if (onReceipt != null && (requestId == null || nativeTaskId == null)) {
    throw ArgumentError('requestId and nativeTaskId are required for HTTP receipts');
  }
  final request = http.Request('POST', model.endpoint)
    ..followRedirects = false
    ..headers.addAll({
      'content-type': 'application/json',
      'accept': 'text/event-stream',
      if (model.protocol == ProviderApi.anthropicMessages) ...{
        if (model.apiKey.isNotEmpty) 'x-api-key': model.apiKey,
        'anthropic-version': '2023-06-01',
      } else if (model.apiKey.isNotEmpty)
        'authorization': 'Bearer ${model.apiKey}',
      ...model.headers,
    })
    ..body = jsonEncode(model.body(rules, context, jpeg: jpeg));
  final transport = connection ?? PhoneOperatorModelConnection(clientFactory);
  final client = transport._acquire();
  final readTime = now ?? () => _requestClock.elapsed;
  final wire = _PhoneOperatorWire(model.protocol, requiresFinishReason: model.requiresFinishReason);
  Duration? startedAt;
  Duration? abortedAt;
  final removeCancel = cancellation.onCancel(() {
    // A terminal provider event can precede asynchronous response-body cleanup.
    if (startedAt != null && !wire.complete) abortedAt = readTime();
    transport._discard(client);
  });
  // Cancelling a subscription at a yielded delta can exit directly through finally.
  var outcome = PhoneOperatorRequestOutcome.cancelled;
  try {
    if (cancellation.isCancelled) return;
    startedAt = readTime();
    final pending = client.send(request);
    try {
      if (!cancellation.isCancelled) onSend?.call();
    } catch (_) {
      // The request has already started; a local notification must not alter its receipt.
    }
    final response = await pending.timeout(const Duration(seconds: 30));
    if (cancellation.isCancelled) return;
    if (response.statusCode != 200) {
      // Upstream bodies can contain credentials or request content. The status
      // is enough to hand back without copying those bodies into the dialogue.
      throw PhoneOperatorModelError('http_error', response.statusCode);
    }
    await for (final data in _eventData(response.stream.timeout(idleTimeout))) {
      if (cancellation.isCancelled) return;
      final text = wire.add(data);
      if (text != null && text.isNotEmpty) yield text;
      if (wire.complete) {
        outcome = PhoneOperatorRequestOutcome.success;
        return;
      }
    }
    if (!cancellation.isCancelled) throw const PhoneOperatorModelError('incomplete');
  } catch (error) {
    if (cancellation.isCancelled) return;
    outcome = PhoneOperatorRequestOutcome.failure;
    if (error is PhoneOperatorModelError) rethrow;
    if (error is FormatException) throw const PhoneOperatorModelError('invalid_response');
    if (error is TimeoutException) throw const PhoneOperatorModelError('timeout');
    throw const PhoneOperatorModelError('network_error');
  } finally {
    removeCancel();
    if (connection == null || outcome != PhoneOperatorRequestOutcome.success) transport._discard(client);
    if (startedAt != null && onReceipt != null) {
      final receipt = PhoneOperatorRequestReceipt(
        requestId: requestId!,
        nativeTaskId: nativeTaskId!,
        startedAt: startedAt,
        endedAt: abortedAt ?? readTime(),
        outcome: abortedAt == null ? outcome : PhoneOperatorRequestOutcome.cancelled,
        inputTokens: wire.inputTokens,
        outputTokens: wire.outputTokens,
        cachedInputTokens: wire.cachedInputTokens,
        cachedInputSource: wire.cachedInputSource,
      );
      // The observer is invoked immediately. A slow or failed sink cannot replace
      // the transport outcome or delay delivery of the next model command.
      Future<void>.sync(() => onReceipt(receipt)).ignore();
    }
  }
}

Stream<String> _eventData(Stream<List<int>> bytes) async* {
  final data = <String>[];
  await for (final line in _boundedEvents(bytes).transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (data.isNotEmpty) yield data.join('\n');
      data.clear();
    } else if (line.startsWith('data:')) {
      final value = line.substring(5);
      data.add(value.startsWith(' ') ? value.substring(1) : value);
    }
  }
  if (data.isNotEmpty) throw const PhoneOperatorModelError('incomplete');
}

// Bound the physical bytes before LineSplitter can buffer an unfinished line.
// Count all fields and delimiters, including an event made of empty data rows.
// This is a local resource cap, not a claimed provider limit.
Stream<List<int>> _boundedEvents(Stream<List<int>> source) async* {
  const limit = 256 * 1024;
  var size = 0;
  var crAtLimit = false;
  var lineHasContent = false;
  var afterCr = false;
  void countByte() {
    if (++size > limit) throw const PhoneOperatorModelError('invalid_response');
  }

  await for (final chunk in source) {
    var start = 0;
    for (var i = 0; i < chunk.length; i++) {
      final byte = chunk[i];
      if (crAtLimit) {
        // Only at the exact cap must a final CR wait to distinguish CR from CRLF.
        if (byte == 10) throw const PhoneOperatorModelError('invalid_response');
        yield const [13];
        crAtLimit = false;
      }
      if (afterCr && byte == 10) {
        // A completed blank line owns its optional LF; never charge it to the next event.
        if (size != 0) countByte();
        afterCr = false;
        continue;
      }
      countByte();
      if (byte == 10 || byte == 13) {
        if (!lineHasContent) {
          // Let the consumer process this event before inspecting a later one in the same HTTP chunk.
          crAtLimit = byte == 13 && size == limit;
          final end = crAtLimit ? i : i + 1;
          if (end > start) yield start == 0 && end == chunk.length ? chunk : chunk.sublist(start, end);
          start = i + 1;
          size = 0;
        }
        lineHasContent = false;
        afterCr = byte == 13;
      } else {
        lineHasContent = true;
        afterCr = false;
      }
    }
    if (start < chunk.length) yield start == 0 ? chunk : chunk.sublist(start);
  }
  if (crAtLimit) yield const [13];
}

final class _PhoneOperatorWire {
  _PhoneOperatorWire(this.protocol, {required this.requiresFinishReason});
  final ProviderApi protocol;
  final bool requiresFinishReason;
  var complete = false;
  String? _stopReason;
  final _closedBlocks = <int>{};
  final _closedItems = <(String, int)>{};
  final _closedParts = <((String, int), int)>{};
  int? inputTokens, outputTokens, cachedInputTokens;
  String? cachedInputSource;

  void _usage(Object? value) {
    if (value is! Map) return;
    int? count(Object? number) => number is int && number >= 0 ? number : null;
    final chat = protocol == ProviderApi.openaiCompletions;
    inputTokens = count(value[chat ? 'prompt_tokens' : 'input_tokens']) ?? inputTokens;
    outputTokens = count(value[chat ? 'completion_tokens' : 'output_tokens']) ?? outputTokens;
    // Stream snapshots can contain only some fields; successive snapshots are not deltas to sum.
    final detailsKey = chat ? 'prompt_tokens_details' : 'input_tokens_details';
    final details = value[detailsKey];
    final detailedCount = details is Map ? count(details['cached_tokens']) : null;
    final (String, int?) cache;
    if (protocol == ProviderApi.anthropicMessages) {
      cache = ('cache_read_input_tokens', count(value['cache_read_input_tokens']));
    } else if (detailedCount != null) {
      cache = ('$detailsKey.cached_tokens', detailedCount);
    } else if (chat) {
      cache = ('prompt_cache_hit_tokens', count(value['prompt_cache_hit_tokens']));
    } else {
      return;
    }
    if (cache.$2 != null) {
      cachedInputSource = cache.$1;
      cachedInputTokens = cache.$2;
    }
  }

  String? add(String data) {
    if (data == '[DONE]') {
      if (protocol != ProviderApi.openaiCompletions || requiresFinishReason && _stopReason != 'stop') {
        throw const PhoneOperatorModelError('incomplete');
      }
      complete = true;
      return null;
    }
    final raw = jsonDecode(data);
    if (raw is! Map<String, Object?>) throw const PhoneOperatorModelError('invalid_response');
    if (raw['error'] != null || raw['type'] == 'error') {
      throw const PhoneOperatorModelError('provider_error');
    }
    return switch (protocol) {
      ProviderApi.anthropicMessages => _messages(raw),
      ProviderApi.openaiCompletions => _completions(raw),
      ProviderApi.openaiResponses => _responses(raw),
    };
  }

  String? _messages(Map<String, Object?> value) {
    final index = value['index'];
    final closed = index is int && _closedBlocks.contains(index);
    switch (value['type']) {
      case 'message_start':
        final message = value['message'];
        if (message is Map) _usage(message['usage']);
      case 'content_block_start':
        final block = value['content_block'];
        if (block is! Map) throw const PhoneOperatorModelError('invalid_response');
        if (block['type'] == 'tool_use') throw const PhoneOperatorModelError('unexpected_tool');
        return block['type'] == 'text' ? _text(block['text'], closed: closed) : null;
      case 'content_block_delta':
        final delta = value['delta'];
        if (delta is! Map) throw const PhoneOperatorModelError('invalid_response');
        if (delta['type'] == 'input_json_delta') throw const PhoneOperatorModelError('unexpected_tool');
        return delta['type'] == 'text_delta' ? _text(delta['text'], closed: closed) : null;
      case 'content_block_stop':
        if (index is int && index >= 0) _closedBlocks.add(index);
      case 'message_delta':
        _usage(value['usage']);
        final delta = value['delta'];
        if (delta is! Map) throw const PhoneOperatorModelError('invalid_response');
        final reason = delta['stop_reason'];
        if (reason != null) {
          if (reason is! String) throw const PhoneOperatorModelError('invalid_response');
          if (reason != 'end_turn' && reason != 'stop_sequence') throw const PhoneOperatorModelError('incomplete');
          _stopReason = reason;
        }
      case 'message_stop':
        if (_stopReason == null) throw const PhoneOperatorModelError('incomplete');
        complete = true;
    }
    return null;
  }

  String? _completions(Map<String, Object?> value) {
    _usage(value['usage']);
    final choices = value['choices'];
    if (choices is! List) throw const PhoneOperatorModelError('invalid_response');
    if (choices.isEmpty) return null; // An optional usage-only trailer.
    if (choices.length != 1 || choices.first is! Map) throw const PhoneOperatorModelError('invalid_response');
    final choice = choices.first as Map;
    final index = choice['index'];
    if (choice.containsKey('index') && (index is! int || index != 0)) {
      throw const PhoneOperatorModelError('invalid_response');
    }
    final delta = choice['delta'];
    if (delta is! Map) throw const PhoneOperatorModelError('invalid_response');
    if (delta['tool_calls'] != null || delta['function_call'] != null) {
      throw const PhoneOperatorModelError('unexpected_tool');
    }
    if (delta['refusal'] case final String refusal when refusal.isNotEmpty) {
      throw const PhoneOperatorModelError('refused');
    }
    // The last choice can contain both a final text delta and its finish reason.
    final content = delta['content'];
    final text = content == null ? null : _text(content);
    final reason = choice['finish_reason'];
    if (reason != null) {
      if (reason is! String) throw const PhoneOperatorModelError('invalid_response');
      if (reason != 'stop') throw const PhoneOperatorModelError('incomplete');
      _stopReason = reason;
    }
    return text;
  }

  String? _responses(Map<String, Object?> value) {
    final response = value['response'];
    if (response is Map) _usage(response['usage']);
    final item = value['item'];
    final id = value['type'] == 'response.output_item.done' ? (item is Map ? item['id'] : null) : value['item_id'];
    final index = value['output_index'];
    final part = value['content_index'];
    final itemKey = id is String && id.isNotEmpty && index is int && index >= 0 ? (id, index) : null;
    final partKey = itemKey != null && part is int && part >= 0 ? (itemKey, part) : null;
    switch (value['type']) {
      case 'response.output_text.delta':
        return _text(value['delta'], closed: _closedParts.contains(partKey) || _closedItems.contains(itemKey));
      case 'response.output_text.done':
      case 'response.content_part.done':
        if (partKey != null) _closedParts.add(partKey);
      case 'response.output_item.done':
        if (itemKey != null) _closedItems.add(itemKey);
      case 'response.refusal.delta':
      case 'response.refusal.done':
        throw const PhoneOperatorModelError('refused');
      case 'response.output_item.added':
        if (item is Map && item['type'] == 'function_call') throw const PhoneOperatorModelError('unexpected_tool');
      case 'response.failed':
      case 'response.incomplete':
        throw const PhoneOperatorModelError('incomplete');
      case 'response.completed':
        if (response is! Map || response['status'] != 'completed') {
          throw const PhoneOperatorModelError('invalid_response');
        }
        complete = true;
    }
    return null;
  }

  String _text(Object? value, {bool closed = false}) {
    if (value is! String || value.isNotEmpty && (closed || _stopReason != null)) {
      throw const PhoneOperatorModelError('invalid_response');
    }
    return value;
  }
}
