// Her model round in the Chat Completions format, for services that speak
// OpenAI's: the Messages body she writes goes out converted, and the chunks
// come back as the Messages events companion_light.dart already reads. Nothing
// above knows which of the two formats a service speaks.

import 'dart:convert';

/// [body] (a whole Messages request) as a Chat Completions one.
Map<String, Object?> companionOpenAiBody(Map<String, Object?> body, {required Uri endpoint}) {
  final tools = body['tools'] as List<Map<String, Object?>>?;
  // OpenAI's own models refuse the older name; the services modelled on it know only that one.
  final limit = endpoint.host == 'api.openai.com' ? 'max_completion_tokens' : 'max_tokens';
  return {
    'model': body['model'],
    'stream': true,
    'stream_options': {'include_usage': true},
    limit: body['max_tokens'],
    'thinking': ?body['thinking'],
    'messages': [
      {'role': 'system', 'content': body['system']},
      for (final message in body['messages']! as List<Map<String, Object?>>) ..._messages(message),
    ],
    if (tools != null)
      'tools': [
        for (final tool in tools)
          {
            'type': 'function',
            'function': {'name': tool['name'], 'description': tool['description'], 'parameters': tool['input_schema']},
          },
      ],
  };
}

List<Map<String, Object?>> _messages(Map<String, Object?> message) {
  final role = message['role'], content = message['content'];
  if (content is String) {
    return [
      {'role': role, 'content': content},
    ];
  }
  final blocks = (content! as List).cast<Map<String, Object?>>();
  List<Map<String, Object?>> of(String type) => [
    for (final block in blocks)
      if (block['type'] == type) block,
  ];
  if (role == 'assistant') {
    final text = [for (final block in of('text')) block['text']].join();
    final thinking = of('thinking'), calls = of('tool_use');
    return [
      {
        'role': 'assistant',
        'content': text.isEmpty ? null : text,
        // A service that thinks aloud wants its thinking back with the calls it led to.
        if (thinking.isNotEmpty) 'reasoning_content': [for (final block in thinking) block['thinking']].join(),
        if (calls.isNotEmpty)
          'tool_calls': [
            for (final call in calls)
              {
                'id': call['id'],
                'type': 'function',
                'function': {'name': call['name'], 'arguments': jsonEncode(call['input'])},
              },
          ],
      },
    ];
  }
  final said = [
    for (final block in blocks)
      if (block case {'type': 'text'})
        {'type': 'text', 'text': block['text']}
      else if (block case {'type': 'image', 'source': final Map source})
        {
          'type': 'image_url',
          'image_url': {'url': 'data:${source['media_type']};base64,${source['data']}'},
        },
  ];
  return [
    for (final result in of('tool_result'))
      {'role': 'tool', 'tool_call_id': result['tool_use_id'], 'content': result['content']},
    if (said.isNotEmpty) {'role': 'user', 'content': said},
  ];
}

/// Reads one reply's chunks as Messages events. Words pass through as they
/// arrive; tool calls come out whole at the end, when their arguments are.
class CompanionOpenAiReader {
  final _blocks = <String>[];
  final _calls = <({String id, StringBuffer name, StringBuffer arguments})>[];
  // Where a call's pieces go, by the index the service gives it.
  final _open = <Object?, int>{};
  Map? _usage;
  String? _finish;

  /// The start of the reply while it may still be a `<think>` some services
  /// leave in front of the words; null once the words have begun.
  String? _opening = '';

  /// The model has ended its reply, so a body that stops here without [DONE] is whole.
  bool get finished => _finish != null;

  Iterable<Map<String, Object?>> read(Map chunk) sync* {
    if (chunk['usage'] case final Map usage) _usage = usage;
    final choices = chunk['choices'];
    if (choices is! List || choices.isEmpty) return; // The usage comes in a chunk of its own.
    final choice = choices.first as Map;
    if (choice['delta'] case final Map delta) {
      if (delta['reasoning_content'] case final String text when text.isNotEmpty) yield* _piece('thinking', text);
      if (delta['content'] case final String text when text.isNotEmpty) {
        final words = _words(text);
        if (words.isNotEmpty) yield* _piece('text', words);
      }
      if (delta['tool_calls'] case final List pieces) pieces.cast<Map>().forEach(_call);
    }
    if (choice['finish_reason'] case final String reason) _finish = reason;
  }

  /// At [DONE], or where the body ends once [finished].
  Iterable<Map<String, Object?>> close() sync* {
    // A short reply can end while it still looks like the start of a tag.
    if (_opening case final words? when words.isNotEmpty && !words.startsWith(_think)) yield* _piece('text', words);
    for (final (at, call) in _calls.indexed) {
      final index = _blocks.length + at;
      yield {
        'type': 'content_block_start',
        'index': index,
        'content_block': {
          'type': 'tool_use',
          'id': call.id.isEmpty ? 'call_$at' : call.id,
          'name': '${call.name}',
          'input': const <String, Object?>{},
        },
      };
      yield {
        'type': 'content_block_delta',
        'index': index,
        'delta': {'type': 'input_json_delta', 'partial_json': '${call.arguments}'},
      };
      yield {'type': 'content_block_stop', 'index': index};
    }
    yield {
      'type': 'message_delta',
      'delta': {
        'stop_reason': switch (_finish) {
          'length' => 'max_tokens',
          'content_filter' => 'refusal',
          // Some services end a round of calls with plain `stop`.
          _ => _calls.isEmpty ? 'end_turn' : 'tool_use',
        },
      },
      'usage': ?_settled(),
    };
    yield {'type': 'message_stop'};
  }

  Iterable<Map<String, Object?>> _piece(String type, String text) sync* {
    var index = _blocks.indexOf(type);
    if (index < 0) {
      index = _blocks.length;
      _blocks.add(type);
      yield {
        'type': 'content_block_start',
        'index': index,
        'content_block': {'type': type, type: ''},
      };
    }
    yield {
      'type': 'content_block_delta',
      'index': index,
      'delta': {'type': '${type}_delta', type: text},
    };
  }

  static const _think = '<think>', _thought = '</think>';

  /// What of [text] is hers to say now.
  String _words(String text) {
    if (_opening == null) return text;
    var words = _opening = (_opening! + text).trimLeft();
    if (_think.startsWith(words)) return '';
    if (words.startsWith(_think)) {
      final end = words.indexOf(_thought);
      if (end < 0) return '';
      words = words.substring(end + _thought.length).trimLeft();
    }
    _opening = null;
    return words;
  }

  void _call(Map piece) {
    final id = piece['id'] as String? ?? '', index = piece['index'];
    var at = _open[index];
    // Some services number every parallel call 0: another id is another call.
    if (at == null || (id.isNotEmpty && id != _calls[at].id)) {
      at = _open[index] = _calls.length;
      _calls.add((id: id, name: StringBuffer(), arguments: StringBuffer()));
    }
    if (piece['function'] case final Map function) {
      if (_calls[at].name.isEmpty) _calls[at].name.write(function['name'] ?? '');
      _calls[at].arguments.write(function['arguments'] ?? '');
    }
  }

  /// The service's own counts, with the Messages names beside them.
  Map<String, Object?>? _settled() {
    final usage = _usage;
    if (usage == null) return null;
    final prompt = usage['prompt_tokens'], details = usage['prompt_tokens_details'];
    final cached = details is Map ? details['cached_tokens'] : usage['prompt_cache_hit_tokens'];
    return {
      ...usage.cast<String, Object?>(),
      'input_tokens': prompt is int && cached is int ? prompt - cached : prompt,
      'cache_read_input_tokens': ?cached,
      'output_tokens': usage['completion_tokens'],
    };
  }
}
