// What she thinks with, against a service on this machine: what goes out in
// either format, how the answer comes back, and the person's choice from
// settings to the request.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_agent_loop.dart';
import 'package:dsh_app/companion/companion_light.dart';
import 'package:dsh_app/companion/companion_memory_worker.dart';
import 'package:dsh_app/state/companion_agent_state.dart';
import 'package:dsh_app/state/provider_keys.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_client/dsh_client.dart' show CompanionScreenImage;
import 'package:flutter/services.dart' show Uint8List;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

typedef _Seen = ({String path, HttpHeaders headers, Map<String, Object?> body});

/// A model service here: each request gets the next of [answers], its bytes
/// cut every [step] so that lines, JSON and characters break anywhere.
class _Service {
  _Service._(this._server, this.answers, this.step, this.status);

  static Future<_Service> start(List<String> answers, {int step = 7, int status = 200}) async {
    final service = _Service._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), answers, step, status);
    service._server.listen(service._answer);
    addTearDown(() => service._server.close(force: true));
    return service;
  }

  final HttpServer _server;
  final List<String> answers;
  final int step, status;
  final seen = <_Seen>[];

  String get url => 'http://127.0.0.1:${_server.port}';

  Future<void> _answer(HttpRequest request) async {
    final body = jsonDecode(await utf8.decodeStream(request)) as Map<String, Object?>;
    seen.add((path: request.uri.path, headers: request.headers, body: body));
    final bytes = utf8.encode(answers[seen.length - 1]);
    final response = request.response..statusCode = status;
    for (var at = 0; at < bytes.length; at += step) {
      response.add(bytes.sublist(at, at + step > bytes.length ? bytes.length : at + step));
      await response.flush();
    }
    await response.close();
  }

  CompanionMind mind({ProviderApi api = ProviderApi.openaiCompletions, Map<String, String> headers = const {}}) =>
      CompanionMind(
        provider: 'custom-relay',
        service: 'Relay',
        label: 'Big',
        api: api,
        baseUrl: api == ProviderApi.openaiCompletions ? '$url/v1' : url,
        model: 'big-1',
        headers: headers,
        apiKey: 'relay-key',
      );
}

String _sse(List<Map<String, Object?>> events, {bool done = true}) =>
    '${events.map((event) => 'data: ${jsonEncode(event)}\n\n').join()}${done ? 'data: [DONE]\n\n' : ''}';

Map<String, Object?> _chunk(Map<String, Object?> delta, {String? finish}) => {
  'choices': [
    {'index': 0, 'delta': delta, 'finish_reason': finish},
  ],
};

Map<String, Object?> _piece(int index, {String? id, String? name, String? arguments}) => _chunk({
  'tool_calls': [
    {
      'index': index,
      'id': ?id,
      'function': {'name': ?name, 'arguments': ?arguments},
    },
  ],
});

const _lookUp = CompanionAgentTool(
  name: 'look_up',
  description: 'Finds a place.',
  inputSchema: {
    'type': 'object',
    'properties': {
      'place': {'type': 'string'},
    },
  },
);

Future<({String words, CompanionAgentMessage? message, CompanionUsage? usage, CompanionLightError? error})> _round(
  CompanionMind mind, {
  List<Map<String, Object?>> messages = const [
    {'role': 'user', 'content': 'Hi'},
  ],
  List<CompanionAgentTool> tools = const [_lookUp],
}) async {
  final client = http.Client(), words = StringBuffer();
  CompanionAgentMessage? message;
  CompanionUsage? usage;
  CompanionLightError? error;
  try {
    await streamCompanionAgentReply(
      client: client,
      mind: mind,
      system: 'You are the whale.',
      messages: messages,
      tools: tools,
      onMessage: (value) => message = value,
      onUsage: (value) => usage = value,
    ).forEach(words.write);
  } on CompanionLightError catch (failure) {
    error = failure;
  } finally {
    client.close();
  }
  return (words: '$words', message: message, usage: usage, error: error);
}

void main() {
  group('a service that speaks Chat Completions', () {
    test('gets her whole round in its own words', () async {
      final service = await _Service.start([
        _sse([
          _chunk({'content': 'ok'}, finish: 'stop'),
        ]),
      ]);
      await _round(
        service.mind(headers: {'x-title': 'room'}),
        messages: [
          {'role': 'user', 'content': 'Where is it?'},
          {
            'role': 'assistant',
            'content': [
              {'type': 'thinking', 'thinking': 'A place, so look.'},
              {'type': 'text', 'text': 'Let me see.'},
              {
                'type': 'tool_use',
                'id': 'a',
                'name': 'look_up',
                'input': {'place': '灯塔'},
              },
              {'type': 'tool_use', 'id': 'b', 'name': 'look_up', 'input': const <String, Object?>{}},
            ],
          },
          {
            'role': 'user',
            'content': [
              {'type': 'tool_result', 'tool_use_id': 'a', 'content': 'north'},
              {'type': 'tool_result', 'tool_use_id': 'b', 'content': 'no place', 'is_error': true},
              {'type': 'text', 'text': 'Memory: likes the sea.'},
              {
                'type': 'image',
                'source': {'type': 'base64', 'media_type': 'image/jpeg', 'data': 'AAAA'},
              },
            ],
          },
        ],
      );
      final (:path, :headers, :body) = service.seen.single;
      expect(path, '/v1/chat/completions');
      expect(headers.value('authorization'), 'Bearer relay-key');
      expect(headers.value('x-title'), 'room');
      expect(headers.value('x-api-key'), isNull);
      expect(body.keys, isNot(contains('thinking')), reason: 'the switch is DeepSeek\'s own');
      expect([body['model'], body['stream'], body['max_tokens']], ['big-1', true, 4096]);
      expect(body['messages'], [
        {'role': 'system', 'content': 'You are the whale.'},
        {'role': 'user', 'content': 'Where is it?'},
        {
          'role': 'assistant',
          'content': 'Let me see.',
          'reasoning_content': 'A place, so look.',
          'tool_calls': [
            {
              'id': 'a',
              'type': 'function',
              'function': {'name': 'look_up', 'arguments': '{"place":"灯塔"}'},
            },
            {
              'id': 'b',
              'type': 'function',
              'function': {'name': 'look_up', 'arguments': '{}'},
            },
          ],
        },
        {'role': 'tool', 'tool_call_id': 'a', 'content': 'north'},
        {'role': 'tool', 'tool_call_id': 'b', 'content': 'no place'},
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'Memory: likes the sea.'},
            {
              'type': 'image_url',
              'image_url': {'url': 'data:image/jpeg;base64,AAAA'},
            },
          ],
        },
      ]);
      expect(body['tools'], [
        {
          'type': 'function',
          'function': {'name': 'look_up', 'description': 'Finds a place.', 'parameters': _lookUp.inputSchema},
        },
      ]);
    });

    for (final step in [1, 7, 4096]) {
      test('parallel calls arrive in pieces of $step bytes, and its thinking is not her words', () async {
        final service = await _Service.start([
          _sse([
            _chunk({'role': 'assistant', 'content': null, 'reasoning_content': '两个地方'}),
            _chunk({'reasoning_content': '，都查。'}),
            _chunk({'content': '我看看'}),
            _chunk({'content': '哦。'}),
            _piece(0, id: 'a', name: 'look_up', arguments: ''),
            _piece(0, arguments: '{"pla'),
            _piece(1, id: 'b', name: 'look_up', arguments: '{"place":'),
            _piece(0, arguments: 'ce":"灯塔"}'),
            _piece(1, arguments: '"码头"}'),
            _chunk(const {}, finish: 'tool_calls'),
            {
              'choices': const <Object?>[],
              'usage': {
                'prompt_tokens': 100,
                'completion_tokens': 20,
                'prompt_tokens_details': {'cached_tokens': 60},
              },
            },
          ]),
        ], step: step);
        final result = await _round(service.mind());
        expect(result.error, isNull);
        expect(result.words, '我看看哦。');
        final message = result.message!;
        expect([message.stopReason, message.text], ['tool_use', '我看看哦。']);
        expect(
          [for (final call in message.calls) (call.id, call.name, '${call.input}')],
          [('a', 'look_up', '{place: 灯塔}'), ('b', 'look_up', '{place: 码头}')],
        );
        expect(message.content.first, {'type': 'thinking', 'thinking': '两个地方，都查。'});
        final usage = result.usage!;
        expect(
          [usage.provider, usage.model, usage.terminal, usage.complete],
          ['custom-relay', 'big-1', 'complete', true],
        );
        expect([usage.inputUncached, usage.inputCacheRead, usage.outputTokens], [40, 60, 20]);
        expect(usage.telemetry, {'inputTokens': 40, 'cacheReadTokens': 60, 'outputTokens': 20});
      });
    }

    test('calls all numbered 0, a plain stop and no [DONE] still make a whole round', () async {
      final service = await _Service.start([
        _sse([
          _piece(0, id: 'a', name: 'look_up', arguments: '{"place":"A"}'),
          _piece(0, id: 'b', name: 'look_up', arguments: '{"place":"B"}'),
          _chunk(const {}, finish: 'stop'),
        ], done: false),
      ]);
      final result = await _round(service.mind());
      expect(result.error, isNull);
      expect(result.message!.stopReason, 'tool_use');
      expect([for (final call in result.message!.calls) call.input['place']], ['A', 'B']);
    });

    test('thinking left in front of the words is not said; an ordinary < is', () async {
      final service = await _Service.start([
        _sse([
          for (final text in ['\n<thi', 'nk>她在', '问好</thi', 'nk>\n\n你', '好呀']) _chunk({'content': text}),
          _chunk(const {}, finish: 'stop'),
        ]),
        _sse([
          for (final text in ['<', '3 想你']) _chunk({'content': text}),
          _chunk(const {}, finish: 'stop'),
        ]),
      ]);
      expect((await _round(service.mind())).words, '你好呀');
      expect((await _round(service.mind())).words, '<3 想你');
    });

    test('a body that stops halfway is a failed reply, a spent allowance a cut one', () async {
      final service = await _Service.start([
        _sse([
          _chunk({'content': '你好'}),
        ], done: false),
        _sse([
          _chunk({'content': '你好'}, finish: 'length'),
        ]),
      ]);
      final halfway = await _round(service.mind());
      expect([halfway.error?.failure, halfway.usage?.terminal], [CompanionLightFailure.network, 'incomplete']);
      final cut = await _round(service.mind());
      expect([cut.error, cut.message, cut.usage?.terminal], [null, null, 'max_tokens']);
    });
  });

  test('a service that speaks Messages keeps its own thinking, sent back with the calls it led to', () async {
    final service = await _Service.start([
      _sse([
        {
          'type': 'content_block_start',
          'index': 0,
          'content_block': {'type': 'thinking', 'thinking': ''},
        },
        {
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'thinking_delta', 'thinking': 'Look it up.'},
        },
        {
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'signature_delta', 'signature': 'signed'},
        },
        {
          'type': 'content_block_start',
          'index': 1,
          'content_block': {'type': 'tool_use', 'id': 'a', 'name': 'look_up', 'input': const <String, Object?>{}},
        },
        {
          'type': 'content_block_delta',
          'index': 1,
          'delta': {'type': 'input_json_delta', 'partial_json': '{"place":"灯塔"}'},
        },
        {'type': 'content_block_stop', 'index': 1},
        {
          'type': 'message_delta',
          'delta': {'stop_reason': 'tool_use'},
        },
        {'type': 'message_stop'},
      ], done: false),
      _sse([
        {
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'text_delta', 'text': '在北边。'},
        },
        {
          'type': 'message_delta',
          'delta': {'stop_reason': 'end_turn'},
        },
        {'type': 'message_stop'},
      ], done: false),
    ]);
    final words = await _loop(service.mind(api: ProviderApi.anthropicMessages));
    expect(words, ['', '在北边。']);
    final [first, second] = service.seen;
    expect(first.path, '/v1/messages');
    expect(first.headers.value('x-api-key'), 'relay-key');
    expect(first.body.keys, isNot(contains('thinking')));
    expect((second.body['messages']! as List)[1], {
      'role': 'assistant',
      'content': [
        {'type': 'thinking', 'thinking': 'Look it up.', 'signature': 'signed'},
        {
          'type': 'tool_use',
          'id': 'a',
          'name': 'look_up',
          'input': {'place': '灯塔'},
        },
      ],
    });
  });

  test('the tool loop runs the same over Chat Completions', () async {
    final service = await _Service.start([
      _sse([
        _chunk({'reasoning_content': 'Look it up.'}),
        _piece(0, id: 'a', name: 'look_up', arguments: '{"place":"灯塔"}'),
        _chunk(const {}, finish: 'tool_calls'),
      ]),
      _sse([
        _chunk({'content': '在北边。'}, finish: 'stop'),
      ]),
    ]);
    expect(await _loop(service.mind()), ['', '在北边。']);
    expect((service.seen.last.body['messages']! as List).skip(2), [
      {
        'role': 'assistant',
        'content': null,
        'reasoning_content': 'Look it up.',
        'tool_calls': [
          {
            'id': 'a',
            'type': 'function',
            'function': {'name': 'look_up', 'arguments': '{"place":"灯塔"}'},
          },
        ],
      },
      {'role': 'tool', 'tool_call_id': 'a', 'content': 'north of 灯塔'},
    ]);
  });

  for (final (status, body, failure) in [
    (401, '{"error":{"message":"Incorrect API key provided"}}', CompanionLightFailure.badKey),
    (404, '{"error":{"code":"model_not_found"}}', CompanionLightFailure.noModel),
    (400, '{"error":{"message":"Model Not Exist"}}', CompanionLightFailure.noModel),
    (402, '{"error":{"message":"Insufficient Balance"}}', CompanionLightFailure.noCredit),
    (429, '{"error":{"code":"insufficient_quota"}}', CompanionLightFailure.noCredit),
    (403, '{"error":{"message":"用户余额不足"}}', CompanionLightFailure.noCredit),
    (429, '{"error":{"message":"Rate limit reached"}}', CompanionLightFailure.busy),
    (400, '{"error":{"message":"big-1 does not support tools"}}', CompanionLightFailure.server),
    (500, 'oops', CompanionLightFailure.server),
  ]) {
    test('HTTP $status $body is ${failure.name}', () async {
      final service = await _Service.start([body], step: 4096, status: status);
      final result = await _round(service.mind());
      expect(result.error?.failure, failure);
      expect(result.error?.detail, '$status $body');
      expect([result.usage?.httpStatus, result.usage?.terminal], [status, 'http_error']);
    });
  }

  test('a photo goes to her own model in the service\'s format', () async {
    final service = await _Service.start([
      _sse([
        _chunk({'content': '一座灯塔'}, finish: 'stop'),
      ]),
    ]);
    final image = CompanionScreenImage.fromNative({
      'mime_type': 'image/jpeg',
      'bytes': Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]),
      'width': 2,
      'height': 2,
    });
    final reply = await CompanionLightMemoryTransport(mind: service.mind()).call(
      requestId: 'look',
      category: 'chat',
      system: 'Describe it.',
      input: 'Where?',
      image: image,
      maxTokens: 600,
      cancelled: Completer<void>().future,
      onDispatchUncertain: () {},
      onSent: () {},
      onUsage: (_) {},
    );
    expect(reply.text, '一座灯塔');
    expect((service.seen.single.body['messages']! as List).last, {
      'role': 'user',
      'content': [
        {
          'type': 'image_url',
          'image_url': {'url': 'data:image/jpeg;base64,/9j/2Q=='},
        },
        {'type': 'text', 'text': 'Where?'},
      ],
    });
  });

  test('a turn that moves between the Host and the phone leaves each side its own thinking', () {
    const call = {'type': 'tool_use', 'id': 'a', 'name': 'look_up', 'input': <String, Object?>{}};
    const source = {'kind': 'model', 'provider': 'p', 'model': 'm'};
    const messages = <Map<String, Object?>>[
      {
        'role': 'assistant',
        'content': [
          {'type': 'thinking', 'thinking': 'host'},
          call,
        ],
        'source': source,
      },
      {
        'role': 'assistant',
        'content': [
          {'type': 'thinking', 'thinking': 'phone', 'signature': 's'},
          call,
        ],
      },
    ];
    expect(companionMessagesFor(messages, host: true), [
      messages.first,
      {
        'role': 'assistant',
        'content': [call],
      },
    ]);
    expect(companionMessagesFor(messages, host: false), [
      {
        'role': 'assistant',
        'content': [call],
      },
      messages.last,
    ]);
  });

  group('the person\'s choice', () {
    Future<ProviderContainer> app() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      while (!container.read(settingsProvider).loaded) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      return container;
    }

    Future<String> ask(ProviderContainer app) async {
      final reply = await app
          .read(companionAgentMemoryTransportProvider)
          .call(
            requestId: 'r',
            category: 'followup',
            system: 's',
            input: 'i',
            maxTokens: 10,
            cancelled: Completer<void>().future,
            onDispatchUncertain: () {},
            onSent: () {},
            onUsage: (_) {},
          );
      return reply.text;
    }

    test('settings from before it keep DeepSeek, its model and its key', () async {
      SharedPreferences.setMockInitialValues({'companion_light_model': 'deepseek-v4-pro'});
      FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'sk-old'});
      final mind = (await app()).read(settingsProvider).companionMind;
      expect(mind, const CompanionMind.deepseek(apiKey: 'sk-old', model: 'deepseek-v4-pro'));
      expect('${mind.endpoint}', 'https://api.deepseek.com/anthropic/v1/messages');
    });

    test(
      'a typed one is asked from the next request on, survives a restart and stays after DeepSeek is back',
      () async {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'sk-old'});
        final hello = _sse([
          _chunk({'content': 'hello'}, finish: 'stop'),
        ]);
        final service = await _Service.start([hello, hello]);
        final first = await app();
        final mind = service.mind(headers: {'x-title': 'room'});
        await first.read(settingsProvider.notifier).setCompanionMind(mind, typed: true);
        expect(await ask(first), 'hello');

        final second = await app();
        expect(second.read(settingsProvider).companionMind, mind);
        expect(await ask(second), 'hello');
        expect(service.seen.map((seen) => seen.headers.value('authorization')).toSet(), {'Bearer relay-key'});

        await second.read(settingsProvider.notifier).setCompanionLightModel('deepseek-flash');
        final third = (await app()).read(settingsProvider);
        expect(third.companionMind, const CompanionMind.deepseek(apiKey: 'sk-old'));
        expect(third.companionTyped, mind);
      },
    );

    test('one borrowed from a provider follows its key and address, and has none once it is deleted', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({'${ProviderKeyVault.prefix}custom-relay': 'old'});
      final container = await app(), settings = container.read(settingsProvider.notifier);
      CompanionMind now() => container.read(settingsProvider).companionMind;
      await settings.setCompanionMind(
        const CompanionMind(
          provider: 'custom-relay',
          service: 'Relay',
          label: 'Big',
          api: ProviderApi.openaiCompletions,
          baseUrl: 'https://a.example/v1',
          model: 'big-1',
          keyRef: 'custom-relay',
          apiKey: 'old',
        ),
      );
      expect(await const FlutterSecureStorage().read(key: 'companion_mind'), isNot(contains('old')));
      await settings.followProvider(
        'custom-relay',
        api: ProviderApi.anthropicMessages,
        baseUrl: 'https://b.example',
        headers: null,
      );
      await settings.saveProviderKey('custom-relay', 'new');
      expect(['${now().endpoint}', now().apiKey], ['https://b.example/v1/messages', 'new']);
      expect((await app()).read(settingsProvider).companionMind, now());
      await settings.removeProviderKey('custom-relay');
      expect(now().configured, isFalse);
    });
  });
}

/// Her loop over [mind] with one tool; what was said in each round.
Future<List<String>> _loop(CompanionMind mind) async {
  final exchanges = <CompanionAgentExchange>[], words = <String>[];
  final transport = CompanionLightMemoryTransport(mind: mind);
  await runCompanionAgentLoop(
    tools: [
      (
        definition: _lookUp,
        execute: (call) async => CompanionAgentToolResult(content: 'north of ${call.input['place']}'),
      ),
    ],
    exchanges: exchanges,
    isCurrent: () => true,
    controlRevision: () => 0,
    request: () async {
      final request = CompanionAgentModelRequest('r${words.length}');
      final message = await transport.readAgent(
        request: request,
        system: 's',
        messages: [
          {'role': 'user', 'content': 'Where?'},
          for (final exchange in exchanges) ...[
            exchange.assistant.toRequest(),
            {'role': 'user', 'content': exchange.results},
          ],
        ],
        tools: const [_lookUp],
        isCurrent: () => true,
        onText: (_) {},
        onDispatchUncertain: () {},
        onSent: () {},
        onUsage: (_) {},
      );
      words.add(message!.text);
      return (message: message, requestId: request.id);
    },
  );
  return words;
}
