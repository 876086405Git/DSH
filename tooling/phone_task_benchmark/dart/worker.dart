import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart' show ProviderApi;
import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:http/http.dart' as http;

import 'operator/phone_operator_bridge.dart';
import 'operator/phone_operator_model.dart';
import 'operator/phone_operator_request_log.dart';
import 'oracle.dart';
import 'transport.dart';

class RecordingClient extends http.BaseClient {
  RecordingClient(this.onSend);
  final void Function(http.BaseRequest) onSend;
  final _client = http.Client();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    onSend(request);
    return _client.send(request);
  }

  @override
  void close() => _client.close();
}

Future<void> main(List<String> arguments) async {
  if (arguments.length < 1 || arguments.length > 2) {
    throw ArgumentError('Expected scenario and optional uniform fast delay in milliseconds');
  }
  final scenario = arguments.first;
  final fastDelayMs = arguments.length == 2 ? int.parse(arguments[1]) : null;
  if (fastDelayMs != null && fastDelayMs < 0) throw ArgumentError('Negative fast delay');
  final goal = benchmarkGoals[scenario]!;
  final rpc = BenchmarkRpc();
  final requests = <Map<String, Object?>>[];
  final sends = <Map<String, Object?>>[];
  final receipts = <Map<String, Object?>>[];
  final log = PhoneOperatorRequestLog();
  final subscription = log.events.listen((receipt) {
    receipts.add({
      'request_id': receipt.requestId,
      'native_task_id': receipt.nativeTaskId,
      'started_at_us': receipt.startedAt.inMicroseconds,
      'ended_at_us': receipt.endedAt.inMicroseconds,
      'clock': 'production_dart_stopwatch',
      'outcome': receipt.outcome.name,
      'input_tokens': receipt.inputTokens,
      'output_tokens': receipt.outputTokens,
      'cached_input_tokens': receipt.cachedInputTokens,
    });
  });
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final serving = server.listen((request) async {
    final raw = await utf8.decoder.bind(request).join();
    final body = jsonDecode(raw) as Map<String, dynamic>;
    final ordinal = requests.length + 1;
    final messages = body['messages'] as List;
    final content = (messages.single as Map)['content'];
    final contextText = content is String
        ? content
        : (content as List).whereType<Map>().where((block) => block['type'] == 'text').single['text'] as String;
    final context = jsonDecode(contextText) as Map<String, dynamic>;
    final screens = (context['screens'] as List).cast<String>();
    final collected = ((context['collected_data'] as List?) ?? const []).cast<String>();
    final record = <String, Object?>{
      'ordinal': ordinal,
      'raw_body': raw,
      'request_utf16': raw.length,
      'request_utf8': utf8.encode(raw).length,
      // Re-sent observation bodies count again. Goal, steps, rules and JSON do not.
      'observation_chars': [...screens, ...collected].fold<int>(0, (sum, text) => sum + text.length),
      'context': context,
    };
    requests.add(record);
    try {
      final thinkMs = fastDelayMs ?? (scenario == 'slow-navigation' && ordinal == 2 ? 500 : 200);
      record['think_ms'] = thinkMs;
      record['clock_advance'] = await rpc.request('fastRequest', {'think_ms': thinkMs});
      final commands = scenarioPlan(scenario, context);
      record['commands'] = commands;
      request.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
      void event(Object value) => request.response.write('data: ${jsonEncode(value)}\n\n');
      event({
        'type': 'message_start',
        'message': {'role': 'assistant'},
      });
      for (final command in commands) {
        event({
          'type': 'content_block_delta',
          'delta': {'type': 'text_delta', 'text': '${jsonEncode(command)}\n'},
        });
        await request.response.flush();
      }
      event({
        'type': 'message_delta',
        'delta': {'stop_reason': 'end_turn'},
      });
      event({'type': 'message_stop'});
      await request.response.close();
    } catch (error) {
      record['fixture_error'] = '$error';
      request.response.statusCode = HttpStatus.internalServerError;
      await request.response.close();
    }
  });
  MethodChannel.outgoing = (call) => rpc.request(call.method, call.arguments);
  final bridge = PhoneOperatorBridge(
    requestLog: log,
    clientFactory: () => RecordingClient((request) {
      sends.add({'ordinal': sends.length + 1, 'method': request.method, 'url': '${request.url}'});
    }),
    loadModel: (_) async => PhoneOperatorModel(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/v1/messages'),
      protocol: ProviderApi.anthropicMessages,
      model: 'fixture',
      apiKey: '',
    ),
  );
  Future<Object?> handle(String method, Object? arguments) async {
    if (method == 'info') return {'scenario': scenario, 'goal': goal};
    if (method == 'report') {
      await Future<void>.delayed(Duration.zero);
      return {
        'requests': requests,
        'sends': sends,
        'receipts': receipts,
        'fast_http_requests': sends.length,
        'fast_observation_chars': requests.fold<int>(0, (sum, row) => sum + (row['observation_chars'] as int)),
        'flutter_codec': 'NOT_RUN',
        'provider': 'localhost_script',
        'timers': 'production_real_time_deadline_guards',
      };
    }
    return MethodChannel.deliver('dsh/phone/operator', MethodCall(method, arguments));
  }

  final listening = rpc.listen(handle);
  bridge.attach();
  try {
    await listening;
  } finally {
    bridge.dispose();
    await serving.cancel();
    await server.close(force: true);
    await subscription.cancel();
    log.dispose();
  }
}
