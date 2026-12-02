import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_receipts.dart';
import 'package:dsh_app/phone/operator/phone_operator_request_log.dart';
import 'package:dsh_app/phone/trace/phone_trace.dart';
import 'package:flutter_test/flutter_test.dart';

const _process = 'ac079df0-aab0-4a9b-95f7-85628e82d333';
const _otherProcess = 'e0b29a37-4f54-4c2d-81b6-96a4d49973aa';
const _first = '362740e1-7011-477e-9004-575d934a99dd/1';
const _second = '82fe07ae-f1a1-47d9-a1ac-29c04a53ec59/1';

PhoneTrace _trace({String process = _process, int? taskId = 7}) => PhoneTrace.fromMap({
  'schema_version': 1,
  'source': 'runtime_counter',
  'trace_id': '$process-99',
  'task_id': taskId,
  'start_ms': 100,
  'end_ms': 500,
  'completed': true,
  'call_count': 0,
  'calls_truncated': false,
  'waits_truncated': false,
  'calls': [],
  'user_waits': [],
});

PhoneOperatorRequestReceipt _receipt({
  String requestId = _first,
  int taskId = 7,
  int startUs = 7000000,
  int endUs = 7012345,
  PhoneOperatorRequestOutcome outcome = PhoneOperatorRequestOutcome.success,
  int? input,
  int? output,
  int? cached,
  String? cachedSource,
}) => PhoneOperatorRequestReceipt(
  requestId: requestId,
  nativeTaskId: taskId,
  startedAt: Duration(microseconds: startUs),
  endedAt: Duration(microseconds: endUs),
  outcome: outcome,
  inputTokens: input,
  outputTokens: output,
  cachedInputTokens: cached,
  cachedInputSource: cachedSource,
);

List<Map<String, Object?>> _requests(PhoneTraceSummary summary) =>
    (summary.toJson()['model_requests'] as List).cast<Map<String, Object?>>();

void main() {
  late PhoneOperatorRequestLog log;
  setUp(() => log = PhoneOperatorRequestLog());
  tearDown(() => log.dispose());

  test('matches both native incarnation and task, preserving two invocation ordinal ones', () {
    log.record(_receipt(), traceProcessId: _process);
    log.record(_receipt(requestId: _second), traceProcessId: _process);
    log.record(_receipt(taskId: 8), traceProcessId: _process);
    log.record(_receipt(), traceProcessId: _otherProcess);
    final rows = _requests(PhoneTraceSummary(_trace(), requestLog: log));
    expect(rows.map((row) => row['request_id']), [_first, _second]);
    expect(rows.map((row) => row['index']), [0, 1]);
    expect(_requests(PhoneTraceSummary(_trace(taskId: 8), requestLog: log)), hasLength(1));
    expect(_requests(PhoneTraceSummary(_trace(process: _otherProcess), requestLog: log)), hasLength(1));
  });

  test('historical task ids never receive a restarted native process receipt', () {
    log.record(_receipt(), traceProcessId: _otherProcess);
    final old = PhoneTraceSummary(_trace(), requestLog: log).toJson();
    expect(old['model_requests'], isEmpty);
    expect((old['metrics'] as Map).values, everyElement(isNull));
    expect(_requests(PhoneTraceSummary(_trace(process: _otherProcess), requestLog: log)), hasLength(1));
  });

  test('old hosts without an incarnation and an empty restarted Dart log stay unknown', () {
    log.record(_receipt());
    for (final summary in [
      PhoneTraceSummary(_trace(), requestLog: log),
      PhoneTraceSummary(_trace(taskId: null), requestLog: log),
      PhoneTraceSummary(_trace()),
    ]) {
      final json = summary.toJson();
      expect(json['model_requests'], isEmpty);
      expect(json['model_scope'], 'unknown');
      expect((json['metrics'] as Map).values, everyElement(isNull));
    }
  });

  test('copy and save can read repeatedly and later receipts do not mutate a captured summary', () {
    log.record(_receipt(), traceProcessId: _process);
    final trace = _trace();
    final first = PhoneTraceSummary(trace, requestLog: log);
    final copied = first.exportJson();
    expect(PhoneTraceSummary(trace, requestLog: log).exportJson(), copied);
    final snapshot = log.peek(7, traceProcessId: _process);
    expect(() => snapshot.add(_receipt()), throwsUnsupportedError);
    log.record(_receipt(requestId: _second), traceProcessId: _process);
    expect(first.exportJson(), copied);
    expect(snapshot, hasLength(1));
    expect(_requests(PhoneTraceSummary(trace, requestLog: log)), hasLength(2));
    expect(log.peek(7, traceProcessId: _process), hasLength(2));
  });

  test('reported zero, absent usage and provider cache semantics survive all outcomes', () {
    log.record(_receipt(input: 0, output: 0, cached: 0), traceProcessId: _process);
    log.record(
      _receipt(requestId: _second, outcome: PhoneOperatorRequestOutcome.failure),
      traceProcessId: _process,
    );
    log.record(
      _receipt(
        requestId: '82fe07ae-f1a1-47d9-a1ac-29c04a53ec59/2',
        outcome: PhoneOperatorRequestOutcome.cancelled,
        input: 4,
        output: 8,
        cached: 60,
        cachedSource: 'cache_read_input_tokens',
      ),
      traceProcessId: _process,
    );
    final json = PhoneTraceSummary(_trace(), requestLog: log).toJson();
    final rows = (json['model_requests'] as List).cast<Map<String, Object?>>();
    expect(rows.map((row) => row['outcome']), ['success', 'failure', 'cancelled']);
    expect(rows.map((row) => (row['input_tokens'], row['output_tokens'], row['cached_input_tokens'])), [
      (0, 0, 0),
      (null, null, null),
      (4, 8, 60),
    ]);
    expect(rows.last['cached_input_source'], 'cache_read_input_tokens');
    expect(rows.map((row) => row['usage_scope']), everyElement('provider_reported'));
    expect((json['metrics'] as Map).values, everyElement(isNull));
  });

  test('request duration uses its own clock without changing the native partition', () {
    log.record(_receipt(), traceProcessId: _process);
    final json = PhoneTraceSummary(_trace(), requestLog: log).toJson();
    final row = (json['model_requests'] as List).single as Map;
    expect(row['duration_ms'], 12);
    expect(row['duration_scope'], 'request_stream_including_consumer_wait');
    expect(json['elapsed_ms'], 400);
    expect(json['phone_ms'], 0);
    expect(json['model_engine_ms'], 400);
    expect(json['model_ms'], isNull);
    expect(jsonEncode(row), isNot(contains('7000000')));
  });

  test('engine observations and operator receipts retain separate scopes without totals', () {
    log.record(_receipt(input: 4, output: 8, cached: 60), traceProcessId: _process);
    final summary = PhoneTraceSummary(
      _trace(),
      requestLog: log,
      engineAttempts: const [
        PhoneEngineAttempt(
          step: 1,
          inputTokens: 9,
          outputTokens: 3,
          cachedInputTokens: 0,
          engineIntervalMs: 50,
          partial: false,
        ),
      ],
    );
    final json = summary.toJson();
    expect(json, hasLength(19));
    expect(_requests(summary).map((row) => row['observation']), ['engine_attempt', 'operator_request']);
    expect(_requests(summary).map((row) => row['index']), [0, 1]);
    expect(json['model_scope'], 'engine_turn');
    expect(json['engine_model_ms'], 50);
    expect(json['model_ms'], isNull);
    expect((json['metrics'] as Map).values, everyElement(isNull));
  });

  test('peek does not consume existing event or legacy take consumers', () async {
    final receipts = [_receipt(), _receipt(requestId: _second)];
    final published = log.events.take(2).toList();
    for (final receipt in receipts) {
      log.record(receipt, traceProcessId: _process);
    }
    expect(log.peek(7, traceProcessId: _process), receipts);
    expect(await published, receipts);
    expect(log.take(7), receipts);
    expect(log.take(7), isEmpty);
  });
}
