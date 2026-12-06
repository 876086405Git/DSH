import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_app/phone/trace/phone_trace.dart';
import 'package:dsh_app/phone/trace/phone_trace_engine.dart';

const _traceId = 'ac079df0-aab0-4a9b-95f7-85628e82d333-7';
const _runId = 'ac079df0-aab0-4a9b-95f7-85628e82d333:1';

Map<String, Object?> _call(String id, String tool, int start, int end, [int wait = 0]) => {
  'call_id': id,
  'tool': tool,
  'start_ms': start,
  'end_ms': end,
  'user_wait_ms': wait,
  'outcome': 'success',
  'response_chars': 80,
  'has_image': false,
  'steps_truncated': false,
  'steps': <Object?>[],
};

Map<String, Object?> _native() => {
  'schema_version': 1,
  'source': 'runtime_counter',
  'trace_id': _traceId,
  'task_id': 7,
  'session_id': 'session-private',
  'run_id': _runId,
  'start_ms': 100,
  'end_ms': 500,
  'completed': true,
  'call_count': 2,
  'calls_truncated': false,
  'waits_truncated': false,
  'calls': [_call('call-1', 'tap', 100, 180, 40), _call('call-2', 'screen', 300, 420)],
  'user_waits': [
    {'start_ms': 130, 'end_ms': 170, 'kind': 'confirm'},
  ],
};

Map<String, Object?> _usage(int input, int output, int cached) => {
  'inputTokens': input,
  'outputTokens': output,
  'cacheReadTokens': cached,
  'reported': {'inputTokens': input, 'outputTokens': output, 'cacheReadTokens': cached, 'cacheWriteTokens': 0},
};

List<SessionLogEvent> _history() {
  final rows = <(String, Map<String, Object?>)>[
    ('turn/start', {'turn': 1}),
    ('step/start', {'turn': 1, 'step': 1}),
    ('assistant/message', {'turn': 1, 'step': 1, 'usage': _usage(100, 10, 40)}),
    ('tool/call', {'turn': 1, 'step': 1, 'callId': 'call-1', 'name': 'mcp__phone__tap'}),
    ('tool/result', {'turn': 1, 'step': 1}),
    ('step/end', {'turn': 1, 'step': 1}),
    ('step/start', {'turn': 1, 'step': 2}),
    ('assistant/message', {'turn': 1, 'step': 2, 'usage': _usage(200, 20, 50)}),
    ('tool/call', {'turn': 1, 'step': 2, 'callId': 'call-2', 'name': 'mcp__phone__screen'}),
    ('tool/result', {'turn': 1, 'step': 2}),
    ('step/end', {'turn': 1, 'step': 2}),
    ('step/start', {'turn': 1, 'step': 3}),
    ('assistant/message', {'turn': 1, 'step': 3, 'usage': _usage(50, 5, 0)}),
    ('step/end', {'turn': 1, 'step': 3}),
    (
      'turn/end',
      {
        'turn': 1,
        'reason': {'kind': 'completed'},
      },
    ),
  ];
  return [
    for (final (seq, row) in rows.indexed)
      SessionLogEvent.fromJson({'seq': seq, 'time': 100000 + seq * 10, 'type': row.$1, 'data': row.$2}),
  ];
}

SessionLogEvent _replace(SessionLogEvent event, {String? type, int? time, Map<String, Object?>? data}) =>
    SessionLogEvent.fromJson({
      'seq': event.seq,
      'time': time ?? event.time.millisecondsSinceEpoch,
      'type': type ?? event.type,
      'data': data ?? event.data,
    });

void main() {
  group('native time accounting', () {
    test('partitions the native task window without counting human wait twice', () {
      final summary = PhoneTraceSummary(PhoneTrace.fromMap(_native())).toJson();
      expect(summary['elapsed_ms'], 400);
      expect(summary['phone_ms'], 160);
      expect(summary['user_wait_ms'], 40);
      expect(summary['model_engine_ms'], 200);
      expect(summary['model_ms'], isNull);
      expect(summary['elapsed_scope'], 'native_task');
      expect(summary['model_scope'], 'unknown');
      expect((summary['metrics'] as Map).values, everyElement(isNull));
    });

    test('parallel calls and overlapping confirmation waits use interval unions', () {
      final native = _native()
        ..['calls'] = [_call('call-1', 'tap', 100, 300, 140), _call('call-2', 'screen', 200, 400, 70)]
        ..['user_waits'] = [
          {'start_ms': 130, 'end_ms': 230, 'kind': 'confirm'},
          {'start_ms': 180, 'end_ms': 270, 'kind': 'handoff'},
        ];
      final summary = PhoneTraceSummary(PhoneTrace.fromMap(native)).toJson();
      expect(summary['phone_ms'], 160);
      expect(summary['user_wait_ms'], 140);
      expect(summary['model_engine_ms'], 100);
    });

    test('a pause between calls is human time, not model time', () {
      final native = _native()
        ..['user_waits'] = [
          {'start_ms': 130, 'end_ms': 170, 'kind': 'confirm'},
          {'start_ms': 190, 'end_ms': 290, 'kind': 'pause'},
        ];
      final summary = PhoneTraceSummary(PhoneTrace.fromMap(native)).toJson();
      expect(summary['phone_ms'], 160);
      expect(summary['user_wait_ms'], 140);
      expect(summary['model_engine_ms'], 100);
    });

    test('a user wait spanning two calls accounts for the gap once', () {
      final native = _native()
        ..['calls'] = [_call('call-1', 'tap', 120, 200, 20), _call('call-2', 'screen', 300, 360, 30)]
        ..['user_waits'] = [
          {'start_ms': 180, 'end_ms': 330, 'kind': 'pause'},
        ];
      final summary = PhoneTraceSummary(PhoneTrace.fromMap(native)).toJson();
      expect(summary['phone_ms'], 90);
      expect(summary['user_wait_ms'], 150);
      expect(summary['model_engine_ms'], 160);
    });

    test('a bounded trace never reports a retained prefix as complete timing', () {
      final native = _native()
        ..['call_count'] = 1001
        ..['calls_truncated'] = true;
      final trace = PhoneTrace.fromMap(native);
      final summary = PhoneTraceSummary(trace).toJson();
      expect(summary['tool_calls'], 1001);
      expect(summary['elapsed_ms'], 400);
      expect(summary['phone_ms'], isNull);
      expect(summary['model_engine_ms'], isNull);
      expect(phoneEngineAttempts(trace, _history()), isNull);
    });

    test('unfinished native tasks have no final elapsed or partition totals', () {
      final native = _native()
        ..['end_ms'] = null
        ..['completed'] = false;
      final summary = PhoneTraceSummary(PhoneTrace.fromMap(native)).toJson();
      for (final key in ['elapsed_ms', 'phone_ms', 'user_wait_ms', 'model_engine_ms']) {
        expect(summary[key], isNull, reason: key);
      }
    });

    test('truncated human waits make every elapsed partition unknown', () {
      final native = _native()..['waits_truncated'] = true;
      ((native['calls'] as List).first as Map)['user_wait_ms'] = null;
      final summary = PhoneTraceSummary(PhoneTrace.fromMap(native)).toJson();
      expect(summary['elapsed_ms'], 400);
      for (final key in ['phone_ms', 'user_wait_ms', 'model_engine_ms']) {
        expect(summary[key], isNull, reason: key);
      }
      expect(summary['waits_truncated'], isTrue);
      expect(((summary['calls'] as List).first as Map)['user_wait_ms'], isNull);
    });

    test('malformed boundaries fail without echoing their content', () {
      for (final mutation in <void Function(Map<String, Object?>)>[
        (m) => m['start_ms'] = true,
        (m) => m['end_ms'] = 1,
        (m) => m['call_count'] = 1,
        (m) => ((m['calls'] as List).first as Map)['user_wait_ms'] = null,
        (m) => m['user_waits'] = [
          {'start_ms': 0, 'end_ms': 10},
        ],
      ]) {
        final native = _native();
        mutation(native);
        expect(() => PhoneTrace.fromMap(native), throwsFormatException);
      }
    });
  });

  group('engine attribution', () {
    test('joins the final engine reply without inferring physical request totals', () {
      final trace = PhoneTrace.fromMap(_native());
      final attempts = phoneEngineAttempts(trace, _history());
      final summary = PhoneTraceSummary(trace, engineAttempts: attempts).toJson();
      expect(summary['model_scope'], 'engine_turn');
      expect(summary['metrics'], {
        'model_calls': null,
        'input_tokens': null,
        'output_tokens': null,
        'cached_input_tokens': null,
        'misoperations': null,
        'main_interruptions': null,
      });
      expect(summary['engine_model_ms'], 30);
      expect(summary['model_ms'], isNull);
      expect(attempts!.map((r) => r.engineIntervalMs), [10, 10, 10]);
      expect(attempts.map((r) => r.inputTokens), [140, 250, 50]);
      expect(attempts.map((r) => r.outputTokens), [10, 20, 5]);
      expect(attempts.map((r) => r.cachedInputTokens), [40, 50, 0]);
      expect((summary['model_requests'] as List).map((r) => (r as Map)['observation']), everyElement('engine_attempt'));
    });

    test('native completion before the final engine end proves no final usage', () {
      final trace = PhoneTrace.fromMap(_native());
      expect(phoneEngineAttempts(trace, _history().take(14)), isNull);
      expect(phoneEngineAttempts(trace, _history().skip(1)), isNull);
    });

    test('missing or duplicated events do not produce plausible partial sums', () {
      final trace = PhoneTrace.fromMap(_native());
      final missing = _history()..removeAt(7);
      final duplicate = _history()..add(_history()[7]);
      expect(phoneEngineAttempts(trace, missing), isNull);
      expect(phoneEngineAttempts(trace, duplicate), isNull);
    });

    test('a different run, duplicate call, or split native task is not guessed', () {
      final trace = PhoneTrace.fromMap(_native());
      final differentCall = _history();
      differentCall[3] = _replace(differentCall[3], data: {...differentCall[3].data, 'callId': 'other-call'});
      expect(phoneEngineAttempts(trace, differentCall), isNull);
      final native = _native()..['run_id'] = 'companion-direct';
      expect(phoneEngineAttempts(PhoneTrace.fromMap(native), _history()), isNull);
      final unstarted = _native()..['task_id'] = null;
      expect(phoneEngineAttempts(PhoneTrace.fromMap(unstarted), _history()), isNull);
      final split = _native()
        ..['call_count'] = 1
        ..['calls'] = [_call('call-1', 'tap', 100, 180, 40)];
      expect(phoneEngineAttempts(PhoneTrace.fromMap(split), _history()), isNull);
    });

    test('unrelated engine tools can share the turn but cannot reuse a native call ID', () {
      final trace = PhoneTrace.fromMap(_native());
      final history = _history();
      final extra = history[4];
      void replaceExtra(String id, String name) {
        history[4] = _replace(extra, type: 'tool/call', data: {'turn': 1, 'step': 1, 'callId': id, 'name': name});
      }

      replaceExtra('other-id', 'search');
      expect(phoneEngineAttempts(trace, history), hasLength(3));
      replaceExtra('call-1', 'search');
      expect(phoneEngineAttempts(trace, history), isNull);
      replaceExtra('call-1', 'mcp__phone__tap');
      expect(phoneEngineAttempts(trace, history), isNull);
      replaceExtra('other-id', 'mcp__phone__tap');
      expect(phoneEngineAttempts(trace, history), isNull);
    });

    test('absent reported fields remain unknown while explicit zeros count', () {
      final trace = PhoneTrace.fromMap(_native());
      final history = _history();
      history[2] = _replace(
        history[2],
        data: {
          ...history[2].data,
          'usage': {
            'inputTokens': 0,
            'outputTokens': 0,
            'reported': {'outputTokens': 0},
          },
        },
      );
      final summary = PhoneTraceSummary(trace, engineAttempts: phoneEngineAttempts(trace, history)).toJson();
      expect((summary['metrics'] as Map)['input_tokens'], isNull);
      expect((summary['metrics'] as Map)['cached_input_tokens'], isNull);
      expect((summary['metrics'] as Map)['output_tokens'], isNull);
      expect(phoneEngineAttempts(trace, history)!.first.outputTokens, 0);
      history[2] = _replace(
        history[2],
        data: {
          ...history[2].data,
          'usage': {'inputTokens': 0, 'outputTokens': 0},
        },
      );
      expect(phoneEngineAttempts(trace, history)!.first.outputTokens, isNull);
    });

    test('failed engine attempts retain partial usage without becoming request totals', () {
      final trace = PhoneTrace.fromMap(_native());
      final history = _history();
      history[5] = _replace(
        history[5],
        type: 'assistant/attempt',
        data: {
          'turn': 1,
          'step': 1,
          'stream': [
            {
              'type': 'chunk',
              'time': 100050,
              'chunk': {'type': 'usage', 'usage': _usage(15, 2, 0)},
            },
          ],
        },
      );
      final attempts = phoneEngineAttempts(trace, history)!;
      expect(attempts.length, 4);
      expect(attempts[1].partial, isTrue);
      expect(attempts[1].inputTokens, 15);
      final summary = PhoneTraceSummary(trace, engineAttempts: attempts).toJson();
      expect((summary['metrics'] as Map)['model_calls'], isNull);
      expect((summary['metrics'] as Map)['input_tokens'], isNull);
      expect((summary['metrics'] as Map)['output_tokens'], isNull);
    });

    test('a terminal credentials failure cannot count as a physical request', () {
      final trace = PhoneTrace.fromMap(_native());
      final history = _history();
      history[12] = _replace(
        history[12],
        type: 'assistant/attempt',
        data: {
          'turn': 1,
          'step': 3,
          'stream': [
            {
              'type': 'chunk',
              'time': 100120,
              'chunk': {
                'type': 'finish',
                'reason': {
                  'kind': 'error',
                  'failure': {'code': 'MISSING_CREDENTIAL'},
                },
              },
            },
          ],
        },
      );
      history[14] = _replace(
        history[14],
        data: {
          'turn': 1,
          'reason': {'kind': 'error'},
        },
      );
      final attempts = phoneEngineAttempts(trace, history)!;
      expect(attempts.length, 3);
      expect(attempts.last.partial, isTrue);
      expect(attempts.last.outputTokens, isNull);
      final summary = PhoneTraceSummary(trace, engineAttempts: attempts).toJson();
      expect((summary['metrics'] as Map).values, everyElement(isNull));
    });

    test('host clock reversal never becomes a fabricated request duration', () {
      final trace = PhoneTrace.fromMap(_native());
      final history = _history();
      history[2] = _replace(history[2], time: 1);
      final attempts = phoneEngineAttempts(trace, history)!;
      expect(attempts.first.engineIntervalMs, isNull);
      expect(PhoneTraceSummary(trace, engineAttempts: attempts).toJson()['engine_model_ms'], isNull);
    });

    test('a crash with an open final attempt leaves the observation list unknown', () {
      final history = _history();
      history[12] = _replace(history[12], type: 'system/message', data: {});
      expect(phoneEngineAttempts(PhoneTrace.fromMap(_native()), history), isNull);
    });
  });

  test('native plan waiting outcomes preserve known none instead of unknown', () {
    final native = _native();
    final call = (native['calls'] as List).first as Map<String, Object?>;
    call['tool'] = 'run';
    call['steps'] = [
      for (final (index, waitedFor) in ['expect', 'stable', 'timeout', 'none'].indexed)
        {'index': index, 'resolve_ms': 1, 'act_ms': 2, 'wait_ms': 0, 'waited_for': waitedFor},
    ];
    final summary = PhoneTraceSummary(PhoneTrace.fromMap(native)).toJson();
    final steps = ((summary['calls'] as List).first as Map)['steps'] as List;
    expect(steps.map((step) => (step as Map)['waited_for']), ['expect', 'stable', 'timeout', 'none']);
    expect((steps.last as Map)['wait_ms'], 0);
  });

  group('native plan counters', () {
    test('legacy steps omit unknown completion and keep counts unknown', () {
      final native = _native();
      ((native['calls'] as List).first as Map)['steps'] = [
        {'index': 0, 'resolve_ms': 2, 'act_ms': null, 'wait_ms': null, 'waited_for': 'none'},
      ];
      final trace = PhoneTrace.fromMap(native);
      final step = trace.calls.first.steps.single;
      expect(step.completed, isNull);
      expect(step.waitEventCount, isNull);
      expect(step.treeNodeVisits, isNull);
      final summary = jsonDecode(PhoneTraceSummary(trace).exportJson()) as Map;
      expect(summary.length, 19);
      expect((summary['metrics'] as Map).values, everyElement(isNull));
      final exported = summary['calls'][0]['steps'][0] as Map;
      expect(exported.containsKey('completed'), isFalse);
      expect(exported['wait_event_count'], isNull);
      expect(exported['tree_node_visits'], isNull);
      expect(exported['act_ms'], isNull);
      expect(exported['wait_ms'], isNull);
    });

    test('single tool steps retain partial false, measured zero and nonzero counts', () {
      final native = _native();
      ((native['calls'] as List).first as Map)['steps'] = [
        {
          'index': 0,
          'resolve_ms': 2,
          'act_ms': null,
          'wait_ms': null,
          'waited_for': 'none',
          'completed': false,
          'wait_event_count': 0,
          'tree_node_visits': 0,
        },
        {
          'index': 1,
          'resolve_ms': 2,
          'act_ms': 3,
          'wait_ms': 4,
          'waited_for': 'stable',
          'completed': true,
          'wait_event_count': 7,
          'tree_node_visits': 11,
        },
      ];
      final trace = PhoneTrace.fromMap(native);
      expect(trace.calls.first.tool, 'tap');
      expect(trace.calls.first.steps.map((step) => step.completed), [false, true]);
      expect(trace.calls.first.steps.map((step) => step.waitEventCount), [0, 7]);
      expect(trace.calls.first.steps.map((step) => step.treeNodeVisits), [0, 11]);
      final summary = jsonDecode(PhoneTraceSummary(trace).exportJson());
      expect(summary['calls'][0]['steps'], (native['calls'] as List).first['steps']);
    });

    test('explicitly unknown counts do not become zero on completed steps', () {
      final step = PhoneTraceStep.fromMap({
        'index': 0,
        'completed': true,
        'wait_event_count': null,
        'tree_node_visits': null,
      });
      expect(step.completed, isTrue);
      expect(step.waitEventCount, isNull);
      expect(step.treeNodeVisits, isNull);
      expect(step.toJson(), containsPair('completed', true));
      expect(step.toJson(), containsPair('wait_event_count', null));
      expect(step.toJson(), containsPair('tree_node_visits', null));
    });

    test('present completion and counts reject invalid values', () {
      for (final value in <Object?>[null, 0, 'false', <Object?>[]]) {
        expect(() => PhoneTraceStep.fromMap({'index': 0, 'completed': value}), throwsFormatException);
      }
      for (final key in ['wait_event_count', 'tree_node_visits']) {
        for (final value in <Object?>[-1, false, 0.5, '0', <Object?>[]]) {
          expect(() => PhoneTraceStep.fromMap({'index': 0, key: value}), throwsFormatException, reason: key);
        }
      }
    });
  });

  test('export contains only numeric counters and fixed vocabulary', () {
    final native = _native()
      ..['screen'] = 'SECRET-SCREEN'
      ..['session_id'] = 'SECRET-SESSION';
    final call = (native['calls'] as List).first as Map<String, Object?>;
    call['call_id'] = 'SECRET-CALL';
    call['steps'] = [
      {
        'index': 0,
        'resolve_ms': 2,
        'act_ms': 3,
        'wait_ms': 4,
        'waited_for': 'stable',
        'resolved': {'text': 'SECRET-TARGET'},
        'text': 'SECRET-INPUT',
      },
    ];
    final json = PhoneTraceSummary(PhoneTrace.fromMap(native)).exportJson();
    expect(json, isNot(contains('SECRET')));
    expect(json, isNot(contains(_runId)));
    expect(jsonDecode(json)['calls'][0]['steps'][0], {
      'index': 0,
      'resolve_ms': 2,
      'act_ms': 3,
      'wait_ms': 4,
      'waited_for': 'stable',
      'wait_event_count': null,
      'tree_node_visits': null,
    });
  });
}
