import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart' show ProviderApi;
import 'package:dsh_app/phone/operator/phone_operator_context.dart';
import 'package:dsh_app/phone/operator/phone_operator_loop.dart';
import 'package:dsh_app/phone/operator/phone_operator_model.dart';
import 'package:dsh_app/phone/operator/phone_operator_receipts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _Client extends http.BaseClient {
  _Client(this.response, {this.sendError});
  final Future<http.StreamedResponse> response;
  final Object? sendError;
  final sent = Completer<http.Request>();
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    sent.complete(request as http.Request);
    final error = sendError;
    if (error != null) throw error;
    return response;
  }

  @override
  void close() => closed = true;
}

PhoneOperatorModel _model(ProviderApi protocol, {bool supportsUsageInStreaming = true}) => PhoneOperatorModel(
  supportsUsageInStreaming: supportsUsageInStreaming,
  endpoint: Uri.parse('https://model.example.invalid/v1/messages'),
  protocol: protocol,
  model: 'configured-model',
  apiKey: 'fixture-key',
);

List<int> _event(Object value) => utf8.encode('data: ${value is String ? value : jsonEncode(value)}\n\n');

Stream<String> _stream(_Client client, ProviderApi protocol, [PhoneOperatorCancellation? cancel]) =>
    streamPhoneOperatorModel(
      model: _model(protocol),
      rules: 'rules',
      context: 'context',
      cancellation: cancel ?? PhoneOperatorCancellation(),
      clientFactory: () => client,
    );

class _Measured {
  final receipts = <PhoneOperatorRequestReceipt>[];
  int millis = 0;

  Stream<String> send(
    _Client client,
    ProviderApi protocol, {
    String id = 'round-1',
    int task = 91,
    bool supportsUsage = true,
    PhoneOperatorCancellation? cancel,
    FutureOr<void> Function(PhoneOperatorRequestReceipt)? sink,
  }) => streamPhoneOperatorModel(
    model: _model(protocol, supportsUsageInStreaming: supportsUsage),
    rules: 'rules',
    context: 'context',
    cancellation: cancel ?? PhoneOperatorCancellation(),
    clientFactory: () => client,
    requestId: id,
    nativeTaskId: task,
    now: () => Duration(milliseconds: millis),
    onReceipt: sink ?? receipts.add,
  );
}

http.StreamedResponse _events(List<Object> events) =>
    http.StreamedResponse(Stream.fromIterable(events.map(_event)), 200);

void main() {
  test('each model protocol reserves 2000 output tokens for the streamed plan', () {
    for (final (protocol, field) in [
      (ProviderApi.anthropicMessages, 'max_tokens'),
      (ProviderApi.openaiCompletions, 'max_completion_tokens'),
      (ProviderApi.openaiResponses, 'max_output_tokens'),
    ]) {
      expect(_model(protocol).body('rules', 'screen')[field], 2000, reason: protocol.name);
    }
  });

  test('a round expiring while the model prepares the request starts no HTTP request', () async {
    const budget = Duration(seconds: 10);
    var elapsed = Duration.zero;
    final client = _Client(Future.value(_events(['[DONE]'])));
    final receipts = <PhoneOperatorRequestReceipt>[];
    final cancellations = <bool>[];
    var sends = 0;
    final result = await runPhoneOperator(
      goal: 'read',
      initialScreen: PhoneOperatorScreen('[1] row'),
      cancellation: PhoneOperatorCancellation(),
      maxSteps: 1,
      timeBudget: budget,
      now: () => elapsed,
      execute: (_, _, _) => throw StateError('unexpected step'),
      request: (rules, input, round) {
        round.onCancel(() {
          cancellations.add(round.isCancelled);
          round.cancel();
        });
        return streamPhoneOperatorModel(
          model: _model(ProviderApi.openaiCompletions),
          rules: rules,
          context: input,
          cancellation: round,
          clientFactory: () {
            elapsed = budget;
            return client;
          },
          requestId: 'deadline/1',
          nativeTaskId: 1,
          onSend: () => sends++,
          onReceipt: receipts.add,
        );
      },
    );
    expect(client.sent.isCompleted, isFalse);
    expect(sends, 0);
    expect(receipts, isEmpty);
    expect(cancellations, [true]);
    expect(client.closed, isTrue);
    expect(result.completed, isFalse);
    expect(result.reason, contains('时间预算'));
  });

  test('prelaunch is notified after send starts without waiting for response headers', () async {
    for (final failSynchronously in [false, true]) {
      final response = Completer<http.StreamedResponse>();
      final client = _Client(response.future, sendError: failSynchronously ? StateError('send failed') : null);
      final notices = <bool>[];
      final result = streamPhoneOperatorModel(
        model: _model(ProviderApi.openaiCompletions),
        rules: 'rules',
        context: 'context',
        cancellation: PhoneOperatorCancellation(),
        clientFactory: () => client,
        onSend: () => notices.add(client.sent.isCompleted),
      ).toList();
      if (failSynchronously) {
        await expectLater(result, throwsA(isA<PhoneOperatorModelError>()));
        expect(notices, isEmpty);
      } else {
        await client.sent.future;
        final beforeHeaders = List<bool>.of(notices);
        final awaitingHeaders = !response.isCompleted;
        response.complete(
          _events([
            {
              'choices': [
                {
                  'delta': {'content': 'ok'},
                  'finish_reason': 'stop',
                },
              ],
            },
            '[DONE]',
          ]),
        );
        expect(await result, ['ok']);
        expect(beforeHeaders, [true]);
        expect(awaitingHeaders, isTrue);
        expect(notices, [true]);
      }
      expect(client.closed, isTrue);
    }
  });
  for (final api in ProviderApi.values) {
    test('only the configured image model embeds a JPEG in the $api user input', () {
      final bytes = Uint8List.fromList([2, 5, 9]);
      for (final enabled in [false, true]) {
        final model = PhoneOperatorModel(
          endpoint: Uri.parse('https://example.invalid'),
          protocol: api,
          model: 'fixture',
          apiKey: '',
          supportsImages: enabled,
        );
        Object? content(Map<String, Object?> body) =>
            ((body[api == ProviderApi.openaiResponses ? 'input' : 'messages'] as List).last as Map)['content'];
        expect(content(model.body('rules', 'current')), 'current');
        expect(
          content(model.body('rules', 'current', jpeg: bytes)),
          enabled
              ? [
                  {'type': api == ProviderApi.openaiResponses ? 'input_text' : 'text', 'text': 'current'},
                  switch (api) {
                    ProviderApi.anthropicMessages => {
                      'type': 'image',
                      'source': {'type': 'base64', 'media_type': 'image/jpeg', 'data': 'AgUJ'},
                    },
                    ProviderApi.openaiCompletions => {
                      'type': 'image_url',
                      'image_url': {'url': 'data:image/jpeg;base64,AgUJ'},
                    },
                    ProviderApi.openaiResponses => {
                      'type': 'input_image',
                      'detail': 'auto',
                      'image_url': 'data:image/jpeg;base64,AgUJ',
                    },
                  },
                ]
              : 'current',
        );
      }
    });
  }

  test('text reaches the consumer before the final Messages event exists', () async {
    final chunks = StreamController<List<int>>();
    final client = _Client(Future.value(http.StreamedResponse(chunks.stream, 200)));
    final iterator = StreamIterator(_stream(client, ProviderApi.anthropicMessages));
    final first = iterator.moveNext();
    final request = await client.sent.future;
    expect(jsonDecode(request.body), containsPair('thinking', {'type': 'disabled'}));
    expect(request.headers['x-api-key'], 'fixture-key');
    expect(request.followRedirects, isFalse);
    chunks.add(
      _event({
        'type': 'content_block_delta',
        'delta': {'type': 'text_delta', 'text': '{"do":"read"}\n'},
      }),
    );
    expect(await first, isTrue);
    expect(iterator.current, '{"do":"read"}\n');
    final finished = iterator.moveNext();
    chunks.add(
      _event({
        'type': 'message_delta',
        'delta': {'stop_reason': 'end_turn'},
      }),
    );
    chunks.add(_event({'type': 'message_stop'}));
    expect(await finished, isFalse);
    await chunks.close();
    expect(client.closed, isTrue);
  });

  test('truncated provider output errors even after a valid done JSON line', () async {
    final events = [
      {
        'type': 'content_block_delta',
        'delta': {'type': 'text_delta', 'text': '{"done":true,"evidence":["[1] saved"]}\n'},
      },
      {
        'type': 'message_delta',
        'delta': {'stop_reason': 'max_tokens'},
      },
      {'type': 'message_stop'},
    ];
    final client = _Client(Future.value(http.StreamedResponse(Stream.fromIterable(events.map(_event)), 200)));
    await expectLater(_stream(client, ProviderApi.anthropicMessages).toList(), throwsA(isA<PhoneOperatorModelError>()));
  });

  test('a provider stop reason cannot be reversed or followed by more plan text', () async {
    const first = '{"do":"read"}\n', lateStep = '{"do":"key","key":"back"}\n';
    Map<String, Object?> messageText(String text) => {
      'type': 'content_block_delta',
      'delta': {'type': 'text_delta', 'text': text},
    };
    Map<String, Object?> messageReason(String reason) => {
      'type': 'message_delta',
      'delta': {'stop_reason': reason},
    };
    const messageEnd = {'type': 'message_stop'};
    Map<String, Object?> chat(String text, [String? reason]) => {
      'choices': [
        {
          'delta': {'content': text},
          'finish_reason': reason,
        },
      ],
    };
    for (final (protocol, records, code) in [
      (
        ProviderApi.anthropicMessages,
        [messageText(first), messageReason('max_tokens'), messageText(lateStep), messageEnd],
        'incomplete',
      ),
      (
        ProviderApi.anthropicMessages,
        [messageText(first), messageReason('max_tokens'), messageReason('end_turn'), messageEnd],
        'incomplete',
      ),
      (
        ProviderApi.anthropicMessages,
        [messageText(first), messageReason('end_turn'), messageText(lateStep), messageEnd],
        'invalid_response',
      ),
      (ProviderApi.openaiCompletions, [chat(first, 'stop'), chat(lateStep), '[DONE]'], 'invalid_response'),
    ]) {
      final client = _Client(Future.value(_events(records)));
      await expectLater(
        _stream(client, protocol),
        emitsInOrder([
          first,
          emitsError(isA<PhoneOperatorModelError>().having((e) => e.code, 'code', code)),
          emitsDone,
        ]),
      );
    }
  });

  test('a quiet EOF never means a successful model response', () async {
    for (final protocol in ProviderApi.values) {
      final client = _Client(Future.value(http.StreamedResponse(const Stream.empty(), 200)));
      await expectLater(_stream(client, protocol).toList(), throwsA(isA<PhoneOperatorModelError>()));
      expect(client.closed, isTrue);
    }
  });

  test('Completions keeps deltas and requires stop plus DONE', () async {
    final client = _Client(
      Future.value(
        http.StreamedResponse(
          Stream.fromIterable([
            _event({
              'choices': [
                {
                  'index': 0,
                  'delta': {'role': 'assistant', 'content': ''},
                  'finish_reason': null,
                },
              ],
            }),
            _event({
              'choices': [
                {
                  'index': 0,
                  'delta': {'content': '{"do":"read"}\n'},
                  'finish_reason': null,
                },
              ],
            }),
            _event({
              'choices': [
                {'index': 0, 'delta': {}, 'finish_reason': 'stop'},
              ],
            }),
            _event('[DONE]'),
          ]),
          200,
        ),
      ),
    );
    expect(await _stream(client, ProviderApi.openaiCompletions).toList(), ['{"do":"read"}\n']);
    final request = await client.sent.future;
    expect(request.headers['authorization'], 'Bearer fixture-key');
    final missingStop = _Client(Future.value(http.StreamedResponse(Stream.value(_event('[DONE]')), 200)));
    await expectLater(
      _stream(missingStop, ProviderApi.openaiCompletions).toList(),
      throwsA(isA<PhoneOperatorModelError>()),
    );
  });

  test('Completions rejects a different or malformed choice before emitting its delta', () async {
    Map<String, Object?> chunk(Object? index, String content) => {
      'choices': [
        {
          'index': index,
          'delta': {'content': content},
        },
      ],
    };
    for (final index in <Object?>[1, -1, 0.0, '0', null]) {
      final client = _Client(Future.value(_events([chunk(0, 'first'), chunk(index, 'other'), '[DONE]'])));
      await expectLater(
        _stream(client, ProviderApi.openaiCompletions),
        emitsInOrder([
          'first',
          emitsError(isA<PhoneOperatorModelError>().having((error) => error.code, 'code', 'invalid_response')),
          emitsDone,
        ]),
      );
    }
  });

  test('Messages rejects text from a closed block and still accepts distinct or unindexed blocks', () async {
    Map<String, Object?> delta(int? i) => {
      'type': 'content_block_delta',
      'index': ?i,
      'delta': {'type': 'text_delta', 'text': 'next'},
    };
    const stop = {'type': 'content_block_stop', 'index': 0};
    const finish = {
      'type': 'message_delta',
      'delta': {'stop_reason': 'end_turn'},
    };
    const end = {'type': 'message_stop'};
    Stream<String> decode(List<Object> events) =>
        _stream(_Client(Future.value(_events(events))), ProviderApi.anthropicMessages);
    for (final event in [
      delta(0),
      {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'text', 'text': 'late'},
      },
    ]) {
      await expectLater(
        decode([delta(0), stop, event, finish, end]),
        emitsInOrder([
          'next',
          emitsError(isA<PhoneOperatorModelError>().having((e) => e.code, 'code', 'invalid_response')),
          emitsDone,
        ]),
      );
    }
    expect(await decode([delta(0), stop, delta(1), delta(null), finish, end]).toList(), ['next', 'next', 'next']);
  });

  test('Responses text and part finalizers close only that part, and an item finalizer closes the item', () async {
    const part = {'item_id': 'a', 'output_index': 0, 'content_index': 0};
    const itemDone = {
      'type': 'response.output_item.done',
      'output_index': 0,
      'item': {'id': 'a'},
    };
    const end = {
      'type': 'response.completed',
      'response': {'status': 'completed'},
    };
    Map<String, Object?> delta(Map<String, Object?> key) => {
      'type': 'response.output_text.delta',
      ...key,
      'delta': 'next',
    };
    Stream<String> decode(List<Object> events) =>
        _stream(_Client(Future.value(_events(events))), ProviderApi.openaiResponses);
    for (final terminal in ['response.output_text.done', 'response.content_part.done']) {
      final close = {'type': terminal, ...part};
      await expectLater(
        decode([delta(part), close, delta(part), end]),
        emitsInOrder([
          'next',
          emitsError(isA<PhoneOperatorModelError>().having((e) => e.code, 'code', 'invalid_response')),
          emitsDone,
        ]),
      );
      expect(
        await decode([
          close,
          delta({...part, 'content_index': 1}),
          end,
        ]).toList(),
        ['next'],
      );
    }
    await expectLater(
      decode([
        itemDone,
        delta({...part, 'content_index': 2}),
        end,
      ]),
      emitsError(isA<PhoneOperatorModelError>().having((e) => e.code, 'code', 'invalid_response')),
    );
    expect(
      await decode([
        itemDone,
        delta({'item_id': 'b', 'output_index': 1, 'content_index': 0}),
        delta({}),
        end,
      ]).toList(),
      ['next', 'next'],
    );
  });

  test('Responses only completes at a completed response event', () async {
    final client = _Client(
      Future.value(
        http.StreamedResponse(
          Stream.fromIterable([
            _event({'type': 'response.output_text.delta', 'delta': '{"do":"read"}\n'}),
            _event({
              'type': 'response.completed',
              'response': {'status': 'completed'},
            }),
          ]),
          200,
        ),
      ),
    );
    expect(await _stream(client, ProviderApi.openaiResponses).toList(), ['{"do":"read"}\n']);
    expect(jsonDecode((await client.sent.future).body)['store'], isFalse);
    final refused = _Client(
      Future.value(
        http.StreamedResponse(Stream.value(_event({'type': 'response.refusal.delta', 'delta': 'refused'})), 200),
      ),
    );
    await expectLater(_stream(refused, ProviderApi.openaiResponses).toList(), throwsA(isA<PhoneOperatorModelError>()));
  });

  test('a configured provider without finish_reason still needs the explicit DONE event', () async {
    for (final done in [true, false]) {
      final client = _Client(
        Future.value(
          http.StreamedResponse(
            Stream.fromIterable([
              _event({
                'choices': [
                  {
                    'index': 0,
                    'delta': {'content': '{"done":true,"evidence":["[1] saved"]}\n'},
                  },
                ],
              }),
              if (done) _event('[DONE]'),
            ]),
            200,
          ),
        ),
      );
      final stream = streamPhoneOperatorModel(
        model: PhoneOperatorModel(
          endpoint: Uri.parse('https://model.example.invalid/v1/chat/completions'),
          protocol: ProviderApi.openaiCompletions,
          model: 'fixture',
          apiKey: 'fixture',
          requiresFinishReason: false,
        ),
        rules: 'rules',
        context: 'context',
        cancellation: PhoneOperatorCancellation(),
        clientFactory: () => client,
      );
      if (done) {
        expect(await stream.toList(), ['{"done":true,"evidence":["[1] saved"]}\n']);
      } else {
        await expectLater(stream.drain<void>(), throwsA(isA<PhoneOperatorModelError>()));
      }
    }
  });

  test('SSE data is reassembled across UTF8 byte and event line boundaries', () async {
    final bytes = utf8.encode(
      'data: {"type":"content_block_delta",\n'
      'data: "delta":{"type":"text_delta","text":"你好"}}\n\n'
      'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}\n\n'
      'data: {"type":"message_stop"}\n\n',
    );
    final client = _Client(
      Future.value(
        http.StreamedResponse(
          Stream.fromIterable([
            for (final byte in bytes) [byte],
          ]),
          200,
        ),
      ),
    );
    expect(await _stream(client, ProviderApi.anthropicMessages).toList(), ['你好']);
  });

  test('cancel closes the physical request and does not expose late text', () async {
    final pending = Completer<http.StreamedResponse>();
    final client = _Client(pending.future);
    final cancel = PhoneOperatorCancellation();
    final result = _stream(client, ProviderApi.anthropicMessages, cancel).toList();
    await client.sent.future;
    cancel.cancel();
    expect(client.closed, isTrue);
    pending.complete(http.StreamedResponse(Stream.value(_event({'type': 'message_stop'})), 200));
    expect(await result, isEmpty);
  });

  test('HTTP errors include the status without retaining an upstream body', () async {
    final client = _Client(Future.value(http.StreamedResponse(Stream.value(utf8.encode('secret body')), 429)));
    try {
      await _stream(client, ProviderApi.anthropicMessages).toList();
      fail('expected error');
    } on PhoneOperatorModelError catch (error) {
      expect(error.status, 429);
      expect(error.toString(), isNot(contains('secret')));
    }
    expect(client.closed, isTrue);
  });

  test('an oversized unfinished SSE line fails before transport EOF', () async {
    final chunks = StreamController<List<int>>();
    final client = _Client(Future.value(http.StreamedResponse(chunks.stream, 200)));
    final result = expectLater(
      _stream(client, ProviderApi.anthropicMessages).drain<void>(),
      throwsA(isA<PhoneOperatorModelError>().having((value) => value.code, 'code', 'invalid_response')),
    );
    await client.sent.future;
    chunks.add(List.filled(256 * 1024 + 1, 120));
    await result;
    expect(client.closed, isTrue);
    await chunks.close();
  });

  test('empty data fields count toward the physical event limit', () async {
    final chunks = StreamController<List<int>>();
    final client = _Client(Future.value(http.StreamedResponse(chunks.stream, 200)));
    final result = expectLater(
      _stream(client, ProviderApi.anthropicMessages).drain<void>(),
      throwsA(isA<PhoneOperatorModelError>().having((value) => value.code, 'code', 'invalid_response')),
    );
    await client.sent.future;
    chunks.add(utf8.encode(List.filled(44000, 'data:\n').join()));
    await result;
    expect(client.closed, isTrue);
    await chunks.close();
  });
  test('Messages receipt retains observed input and cached input and the last cumulative output', () async {
    final meter = _Measured()..millis = 20;
    final pending = Completer<http.StreamedResponse>();
    final client = _Client(pending.future);
    final result = meter.send(client, ProviderApi.anthropicMessages).toList();
    await client.sent.future;
    meter.millis = 27;
    pending.complete(
      _events([
        {
          'type': 'message_start',
          'message': {
            'usage': {'input_tokens': 4, 'cache_read_input_tokens': 60, 'output_tokens': 1},
          },
        },
        {
          'type': 'message_delta',
          'delta': {},
          'usage': {'output_tokens': 3},
        },
        {
          'type': 'message_delta',
          'delta': {'stop_reason': 'end_turn'},
          'usage': {'output_tokens': 8},
        },
        {'type': 'message_stop'},
      ]),
    );
    expect(await result, isEmpty);
    final receipt = meter.receipts.single;
    expect((receipt.nativeTaskId, receipt.requestId), (91, 'round-1'));
    expect((receipt.startedAt.inMilliseconds, receipt.endedAt.inMilliseconds), (20, 27));
    expect(receipt.outcome, PhoneOperatorRequestOutcome.success);
    expect((receipt.inputTokens, receipt.outputTokens, receipt.cachedInputTokens), (4, 8, 60));
    expect(receipt.cachedInputSource, 'cache_read_input_tokens');
  });

  test('Completions accepts a usage-only trailer and requests usage only on a compatible route', () async {
    for (final supported in [true, false]) {
      final meter = _Measured();
      final client = _Client(
        Future.value(
          _events([
            {
              'choices': [
                {'delta': {}, 'finish_reason': 'stop'},
              ],
            },
            {
              'choices': [],
              'usage': {
                'prompt_tokens': 32,
                'completion_tokens': 2,
                if (supported) 'prompt_tokens_details': {'cached_tokens': 0},
                'prompt_cache_hit_tokens': 19,
              },
            },
            '[DONE]',
          ]),
        ),
      );
      await meter.send(client, ProviderApi.openaiCompletions, supportsUsage: supported).drain<void>();
      final body = jsonDecode((await client.sent.future).body) as Map;
      expect(body.containsKey('stream_options'), supported);
      if (supported) expect(body['stream_options'], {'include_usage': true});
      final receipt = meter.receipts.single;
      expect((receipt.inputTokens, receipt.outputTokens, receipt.cachedInputTokens), (32, 2, supported ? 0 : 19));
      expect(receipt.cachedInputSource, supported ? 'prompt_tokens_details.cached_tokens' : 'prompt_cache_hit_tokens');
    }
  });

  test('Responses reports the wire counters on a completed or failed terminal response', () async {
    for (final success in [true, false]) {
      final meter = _Measured();
      final status = success ? 'completed' : 'failed';
      final client = _Client(
        Future.value(
          _events([
            {
              'type': 'response.$status',
              'response': {
                'status': status,
                'usage': {
                  'input_tokens': 16,
                  'output_tokens': 0,
                  'input_tokens_details': {'cached_tokens': 7},
                },
              },
            },
          ]),
        ),
      );
      final result = meter.send(client, ProviderApi.openaiResponses).drain<void>();
      if (success) {
        await result;
      } else {
        await expectLater(result, throwsA(isA<PhoneOperatorModelError>()));
      }
      final receipt = meter.receipts.single;
      expect(receipt.outcome, success ? PhoneOperatorRequestOutcome.success : PhoneOperatorRequestOutcome.failure);
      expect((receipt.inputTokens, receipt.outputTokens, receipt.cachedInputTokens), (16, 0, 7));
      expect(receipt.cachedInputSource, 'input_tokens_details.cached_tokens');
    }
  });

  test('two concurrent physical sends keep their original task IDs, clocks and missing counters', () async {
    final meter = _Measured()..millis = 4;
    final first = Completer<http.StreamedResponse>(), second = Completer<http.StreamedResponse>();
    final a = _Client(first.future), b = _Client(second.future);
    final ar = meter.send(a, ProviderApi.openaiResponses, id: 'a', task: 100).drain<void>();
    await a.sent.future;
    meter.millis = 10;
    final br = meter.send(b, ProviderApi.openaiResponses, id: 'b', task: 101).drain<void>();
    await b.sent.future;
    meter.millis = 15;
    second.complete(
      http.StreamedResponse(
        Stream.value(
          _event({
            'usage': {'input_tokens': 999},
          }),
        ),
        429,
      ),
    );
    await expectLater(br, throwsA(isA<PhoneOperatorModelError>().having((e) => e.status, 'status', 429)));
    meter.millis = 18;
    first.complete(
      _events([
        {
          'type': 'response.completed',
          'response': {
            'status': 'completed',
            'usage': {'input_tokens': 6, 'output_tokens': 'absent'},
          },
        },
      ]),
    );
    await ar;
    final receipts = meter.receipts;
    expect(receipts.map((r) => (r.requestId, r.nativeTaskId, r.startedAt.inMilliseconds, r.endedAt.inMilliseconds)), [
      ('b', 101, 10, 15),
      ('a', 100, 4, 18),
    ]);
    final failed = receipts.first, done = receipts.last;
    expect(failed.outcome, PhoneOperatorRequestOutcome.failure);
    expect(
      (failed.inputTokens, failed.outputTokens, failed.cachedInputTokens, failed.cachedInputSource),
      (null, null, null, null),
    );
    expect(
      (done.inputTokens, done.outputTokens, done.cachedInputTokens, done.cachedInputSource),
      (6, null, null, null),
    );
  });

  test('cancellation before send is uncounted; midstream abort retains only counters already received', () async {
    final meter = _Measured();
    final unused = _Client(Completer<http.StreamedResponse>().future);
    await meter
        .send(unused, ProviderApi.anthropicMessages, cancel: PhoneOperatorCancellation()..cancel())
        .drain<void>();
    expect(unused.sent.isCompleted, isFalse);
    expect(meter.receipts, isEmpty);

    meter.millis = 5;
    final events = StreamController<List<int>>();
    final client = _Client(Future.value(http.StreamedResponse(events.stream, 200)));
    final cancel = PhoneOperatorCancellation();
    final iterator = StreamIterator(meter.send(client, ProviderApi.anthropicMessages, cancel: cancel));
    final first = iterator.moveNext();
    await client.sent.future;
    events.add(
      _event({
        'type': 'message_start',
        'message': {
          'usage': {'input_tokens': 2},
        },
      }),
    );
    events.add(
      _event({
        'type': 'content_block_delta',
        'delta': {'type': 'text_delta', 'text': 'line'},
      }),
    );
    expect(await first, isTrue);
    meter.millis = 9;
    cancel.cancel();
    expect(client.closed, isTrue);
    meter.millis = 12;
    events.add(
      _event({
        'type': 'message_delta',
        'delta': {'stop_reason': 'end_turn'},
        'usage': {'output_tokens': 18},
      }),
    );
    events.add(_event({'type': 'message_stop'}));
    expect(await iterator.moveNext(), isFalse);
    await events.close();
    final receipt = meter.receipts.single;
    expect(receipt.outcome, PhoneOperatorRequestOutcome.cancelled);
    expect((receipt.startedAt.inMilliseconds, receipt.endedAt.inMilliseconds), (5, 9));
    expect((receipt.inputTokens, receipt.outputTokens, receipt.cachedInputTokens), (2, null, null));
  });

  test('dropping the response subscription after a live delta closes a single cancelled request', () async {
    final meter = _Measured()..millis = 1;
    final chunks = StreamController<List<int>>();
    final client = _Client(Future.value(http.StreamedResponse(chunks.stream, 200)));
    final stream = StreamIterator(meter.send(client, ProviderApi.openaiResponses));
    final first = stream.moveNext();
    await client.sent.future;
    chunks.add(_event({'type': 'response.output_text.delta', 'delta': 'one step'}));
    expect(await first, isTrue);
    meter.millis = 11;
    await stream.cancel();
    await chunks.close();
    final receipt = meter.receipts.single;
    expect(receipt.outcome, PhoneOperatorRequestOutcome.cancelled);
    expect(receipt.endedAt.inMilliseconds, 11);
    expect(client.closed, isTrue);
  });

  test('a slow or subsequently failed asynchronous observer cannot delay the next caller', () async {
    final meter = _Measured();
    final sinkDone = Completer<void>();
    final client = _Client(
      Future.value(
        _events([
          {
            'type': 'response.completed',
            'response': {'status': 'completed'},
          },
        ]),
      ),
    );
    await meter
        .send(
          client,
          ProviderApi.openaiResponses,
          sink: (receipt) {
            meter.receipts.add(receipt);
            return sinkDone.future;
          },
        )
        .drain<void>();
    expect(meter.receipts.single.outcome, PhoneOperatorRequestOutcome.success);
    expect(sinkDone.isCompleted, isFalse);
    sinkDone.completeError(StateError('diagnostic sink unavailable'));
  });

  test('receipt observer failure does not replace either success or an HTTP error', () async {
    for (final status in [200, 429]) {
      final meter = _Measured();
      final client = _Client(
        Future.value(
          status == 200
              ? _events([
                  {
                    'type': 'response.completed',
                    'response': {'status': 'completed'},
                  },
                ])
              : http.StreamedResponse(const Stream.empty(), status),
        ),
      );
      final result = meter
          .send(
            client,
            ProviderApi.openaiResponses,
            sink: (receipt) {
              meter.receipts.add(receipt);
              throw StateError('diagnostic sink unavailable');
            },
          )
          .drain<void>();
      if (status == 200) {
        await result;
      } else {
        await expectLater(result, throwsA(isA<PhoneOperatorModelError>().having((e) => e.status, 'status', status)));
      }
      expect(meter.receipts, hasLength(1));
    }
  });

  test('round cancellation during terminal response body cleanup preserves the success receipt', () async {
    final cleaning = Completer<void>(), release = Completer<void>();
    final chunks = StreamController<List<int>>(
      onCancel: () {
        cleaning.complete();
        return release.future;
      },
    );
    final client = _Client(Future.value(http.StreamedResponse(chunks.stream, 200)));
    final meter = _Measured()..millis = 1;
    final cancel = PhoneOperatorCancellation();
    final result = meter.send(client, ProviderApi.openaiResponses, cancel: cancel).drain<void>();
    await client.sent.future;
    chunks.add(
      _event({
        'type': 'response.completed',
        'response': {
          'status': 'completed',
          'usage': {'output_tokens': 4},
        },
      }),
    );
    await cleaning.future;
    meter.millis = 2;
    cancel.cancel();
    release.complete();
    await result;
    await chunks.close();
    final receipt = meter.receipts.single;
    expect(receipt.outcome, PhoneOperatorRequestOutcome.success);
    expect(receipt.outputTokens, 4);
  });

  test('an oversized unfinished event preserves preceding complete deltas for any chunk layout', () async {
    final overflow = List.filled(256 * 1024 + 1, 120);
    const delta = '{"do":"read"}\n';
    final payload = jsonEncode({'type': 'response.output_text.delta', 'delta': delta});
    for (final separator in ['\n', '\r\n', '\r']) {
      final prefix = utf8.encode('data: $payload$separator$separator');
      for (final split in [prefix.length, 0, prefix.length - 1]) {
        final bytes = [...prefix, ...overflow];
        final chunks = Stream.fromIterable([if (split > 0) bytes.sublist(0, split), bytes.sublist(split)]);
        final client = _Client(Future.value(http.StreamedResponse(chunks, 200)));
        final seen = <String>[];
        await expectLater(
          _stream(client, ProviderApi.openaiResponses).forEach(seen.add),
          throwsA(isA<PhoneOperatorModelError>().having((error) => error.code, 'code', 'invalid_response')),
        );
        expect(seen, [delta]);
      }
    }
  });

  test('optional Completions finish reason accepts missing or null and rejects nonstrings before DONE', () async {
    for (final fields in <Map<String, Object?>>[
      {},
      {'finish_reason': null},
      {'finish_reason': 7},
      {'finish_reason': {}},
    ]) {
      final client = _Client(
        Future.value(
          _events([
            {
              'choices': [
                {'delta': {}, ...fields},
              ],
            },
            '[DONE]',
          ]),
        ),
      );
      final stream = streamPhoneOperatorModel(
        model: PhoneOperatorModel(
          endpoint: Uri.parse('https://model.example.invalid'),
          protocol: ProviderApi.openaiCompletions,
          model: 'fixture',
          apiKey: 'fixture',
          requiresFinishReason: false,
        ),
        rules: 'rules',
        context: 'context',
        cancellation: PhoneOperatorCancellation(),
        clientFactory: () => client,
      );
      if (fields['finish_reason'] == null) {
        expect(await stream.toList(), isEmpty);
      } else {
        await expectLater(
          stream.drain<void>(),
          throwsA(isA<PhoneOperatorModelError>().having((error) => error.code, 'code', 'invalid_response')),
        );
      }
    }
  });

  test('physical SSE limit includes a split CRLF delimiter and starts fresh at each event', () async {
    const limit = 256 * 1024;
    final data = jsonEncode({'type': 'response.output_text.delta', 'delta': 'ok'});
    final terminal = _event({
      'type': 'response.completed',
      'response': {'status': 'completed'},
    });
    for (final ending in ['\n', '\r', '\r\n']) {
      for (final length in [limit, limit + 1]) {
        final base = utf8.encode('data: $data$ending$ending');
        final event = [...base.take(6), ...List.filled(length - base.length, 32), ...base.skip(6)];
        final response = Stream.fromIterable([
          utf8.encode(': preceding\r\n\r\n'),
          event.sublist(0, length - 1),
          [event.last],
          terminal,
        ]);
        final client = _Client(Future.value(http.StreamedResponse(response, 200)));
        final seen = <String>[];
        final finished = _stream(client, ProviderApi.openaiResponses).forEach(seen.add);
        if (length == limit) {
          await finished;
          expect(seen, ['ok']);
        } else {
          await expectLater(
            finished,
            throwsA(isA<PhoneOperatorModelError>().having((e) => e.code, 'code', 'invalid_response')),
          );
          expect(seen, isEmpty);
        }
      }
    }
  });
}
