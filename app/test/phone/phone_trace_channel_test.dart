import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_app/phone/trace/phone_trace_channel.dart';
import 'package:dsh_app/phone/operator/phone_operator_receipts.dart';
import 'package:dsh_app/phone/operator/phone_operator_request_log.dart';

const _id = 'ac079df0-aab0-4a9b-95f7-85628e82d333-7';

Map<String, Object?> _record() => {
  'schema_version': 1,
  'source': 'runtime_counter',
  'trace_id': _id,
  'task_id': 42,
  'session_id': null,
  'run_id': null,
  'start_ms': 100,
  'end_ms': 500,
  'completed': true,
  'call_count': 1,
  'calls_truncated': false,
  'waits_truncated': false,
  'user_waits': [],
  'calls': [
    {
      'call_id': null,
      'tool': 'screen',
      'start_ms': 100,
      'end_ms': 200,
      'user_wait_ms': 0,
      'outcome': 'success',
      'response_chars': 50,
      'has_image': false,
      'steps_truncated': false,
      'steps': [],
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('dsh/phone/trace');
  const channel = PhoneTraceChannel();

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(methods, null),
  );

  test('lists, reads and exports only from the dedicated diagnostics channel', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call.method);
      if (call.method == 'list') return [_record()];
      expect(call.arguments, {'trace_id': _id});
      return _record();
    });
    expect((await channel.list()).single.traceId, _id);
    final exported = jsonDecode((await channel.exportJson(_id))!);
    expect(exported['elapsed_ms'], 400);
    expect(exported['task_id'], 42);
    expect(calls, ['list', 'read']);
  });

  test('eviction stays absent and cannot export a neighbouring task', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      methods,
      (_) async => null,
    );
    expect(await channel.exportJson(_id), isNull);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      methods,
      (_) async => _record(),
    );
    expect(() => channel.read('ac079df0-aab0-4a9b-95f7-85628e82d333-8'), throwsFormatException);
  });

  test('repeated exports retain the exact native process receipts without consuming them', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call.method);
      return _record();
    });
    final log = PhoneOperatorRequestLog();
    addTearDown(log.dispose);
    const receipt = PhoneOperatorRequestReceipt(
      requestId: '362740e1-7011-477e-9004-575d934a99dd/1',
      nativeTaskId: 42,
      startedAt: Duration(seconds: 70),
      endedAt: Duration(seconds: 70, milliseconds: 21),
      outcome: PhoneOperatorRequestOutcome.success,
      inputTokens: 4,
      outputTokens: 8,
      cachedInputTokens: 60,
      cachedInputSource: 'cache_read_input_tokens',
    );
    log.record(receipt, traceProcessId: 'e0b29a37-4f54-4c2d-81b6-96a4d49973aa');
    expect(jsonDecode((await channel.exportJson(_id, requestLog: log))!)['model_requests'], isEmpty);
    log.record(receipt, traceProcessId: 'ac079df0-aab0-4a9b-95f7-85628e82d333');
    final copied = await channel.exportJson(_id, requestLog: log);
    final saved = await channel.exportJson(_id, requestLog: log);
    expect(saved, copied);
    final exported = jsonDecode(copied!);
    expect(exported['model_requests'], hasLength(1));
    expect(exported['model_requests'][0]['duration_ms'], 21);
    expect(exported['model_requests'][0]['cached_input_tokens'], 60);
    expect((exported['metrics'] as Map).values, everyElement(isNull));
    expect(calls, ['read', 'read', 'read']);
  });

  test('an unavailable channel is distinguishable from an empty task history', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(methods, (_) async {
      throw MissingPluginException();
    });
    expect(channel.list, throwsA(isA<MissingPluginException>()));
  });
}
