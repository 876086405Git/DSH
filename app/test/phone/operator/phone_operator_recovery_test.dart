import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_context.dart';
import 'package:dsh_app/phone/operator/phone_operator_legacy.dart';
import 'package:dsh_app/phone/operator/phone_operator_loop.dart';
import 'package:dsh_app/phone/operator/phone_operator_prelaunch.dart';
import 'package:flutter_test/flutter_test.dart';

String _page(String prefix, int id, String label) =>
    '屏幕 $prefix$id · ${prefix == 'b' ? '后台屏 · ' : ''}Example · 竖屏 · 键盘收起 · 共 2 项\n'
    '顶部\n  [1] 文本 $label\n列表 [2] 可下滑\n（树扫描完整；已读元素全列出）';

PhoneOperatorToolOutput _reply(
  String action,
  String screen, {
  String outcome = 'done',
  Object? warnings,
  bool interjected = false,
  bool malformed = false,
}) => PhoneOperatorToolOutput(
  'native receipt',
  isError: outcome != 'done',
  userInterjected: interjected,
  postScreenConfirmed: true,
  planResult: {
    'outcome': outcome,
    'stopped_at': outcome == 'done' ? null : 1,
    'screen': screen,
    'candidates': <Object?>[],
    'warnings': ?warnings,
    'steps': [
      {
        'step': 1,
        'do': malformed ? 'different' : action,
        'resolved': null,
        'skipped': false,
        'completed': true,
        if (action == 'collect') 'output': 'public collected row',
      },
    ],
  },
);

void main() {
  for (final prefix in ['s', 'b']) {
    test('$prefix dispatches only normalized JSON and carries notices into the next request and completion', () async {
      final calls = <(String, Map<String, Object?>)>[];
      final inputs = <Map<String, Object?>>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, args) async {
          calls.add((name, jsonDecode(jsonEncode(args)) as Map<String, Object?>));
          return _reply('collect', _page(prefix, 2, 'Completed'));
        },
      );
      final command = {
        'do': 'collect',
        'on': {
          'role': 'list',
          'index': 0,
          'in': {'screen': '${prefix}1', 'id': 1, 'extra': 'PRIVATE_VALUE'},
        },
        'max_pages': 31,
        'timeout_ms': 0,
        'text': 'PRIVATE_VALUE',
        'expect': {
          'exists': {'text': 'Completed', 'index': 2147483647},
          'extra': 'PRIVATE_VALUE',
        },
      };
      final result = await runPhoneOperator(
        goal: 'Read the public result',
        initialScreen: PhoneOperatorScreen(_page(prefix, 1, 'Initial')),
        cancellation: PhoneOperatorCancellation(),
        maxSteps: 3,
        timeBudget: const Duration(seconds: 2),
        execute: adapter.execute,
        request: (_, input, _) {
          inputs.add(jsonDecode(input) as Map<String, Object?>);
          return Stream.value(
            inputs.length == 1 ? '${jsonEncode(command)}\n' : '{"done":true,"evidence":["[1] 文本 Completed"]}\n',
          );
        },
      );
      expect(result.completed, isTrue);
      expect(result.evidence, ['  [1] 文本 Completed']);
      expect(result.confirmedActions, ['collect']);
      expect(result.collected, ['public collected row']);
      expect(result.screen.text, _page(prefix, 2, 'Completed'));
      expect(inputs, hasLength(2));
      expect(inputs.first.containsKey('warnings'), isFalse);
      expect(inputs.last['warnings'], isA<List>());
      final notices = (inputs.last['warnings'] as List).cast<String>();
      for (final field in ['timeout_ms', 'max_pages']) {
        expect(notices.join(), contains('$field 从'));
      }
      expect(notices.join(), contains('已忽略'));
      for (final notice in notices) {
        expect(result.message, contains(notice));
      }
      expect(result.message, isNot(contains('PRIVATE')));
      expect(calls.map((call) => call.$1), ['run']);
      expect(calls.single.$2, {
        if (prefix == 'b') 'screen': 'background',
        'steps': [
          {
            'do': 'collect',
            'on': {
              'role': 'list',
              'index': 0,
              'in': {'screen': '${prefix}1', 'id': 1},
            },
            'max_pages': 30,
            'timeout_ms': 1,
            'expect': {
              'exists': {'text': 'Completed', 'index': 2147483647},
            },
          },
        ],
      });
    });
  }

  test('completion and handoff keep parser notices without creating screen evidence or actions', () async {
    for (final finish in [true, false]) {
      var calls = 0;
      final result = await runPhoneOperator(
        goal: 'Check the page',
        initialScreen: PhoneOperatorScreen(_page('s', 1, 'Completed')),
        cancellation: PhoneOperatorCancellation(),
        maxSteps: 1,
        timeBudget: const Duration(seconds: 2),
        request: (_, _, _) => Stream.value(
          finish
              ? '{"done":true,"evidence":["[1] 文本 Completed"],"extra":"PRIVATE"}\n'
              : '{"handoff":"Stop here","extra":"PRIVATE"}\n',
        ),
        execute: (_, screen, _) async {
          calls++;
          return PhoneOperatorStepResult(PhoneOperatorOutcome.done, screen);
        },
      );
      expect(result.completed, finish);
      expect(result.message, contains('plan：已忽略 1 个未知字段'));
      expect(result.message, isNot(contains('PRIVATE')));
      expect(result.confirmedActions, isEmpty);
      expect(calls, 0);
    }
  });

  test('a repair notice survives transport failure without confirming or retrying the action', () async {
    var calls = 0, requests = 0;
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (_, _) async {
        calls++;
        throw StateError('lost native reply');
      },
    );
    final result = await runPhoneOperator(
      goal: 'Read once',
      initialScreen: PhoneOperatorScreen(_page('s', 1, 'Initial')),
      cancellation: PhoneOperatorCancellation(),
      maxSteps: 3,
      timeBudget: const Duration(seconds: 2),
      request: (_, _, _) {
        requests++;
        return Stream.value('{"do":"read","timeout_ms":0}\n{"do":"key","key":"back"}\n');
      },
      execute: adapter.execute,
    );
    expect(result.completed, isFalse);
    expect(result.message, contains('timeout_ms 从 0 调整为 1'));
    expect(result.message, contains('勿重试'));
    expect(result.confirmedActions, isEmpty);
    expect(calls, 1);
    expect(requests, 1);
  });

  test('discarded prelaunch commands report repairs without executing their old numbered target', () async {
    var opens = 0, actions = 0;
    final inputs = <Map<String, Object?>>[];
    final launch = PhoneOperatorPrelaunch((label: 'Example', package: 'example.app'), () async {
      opens++;
      return PhoneOperatorStepResult(PhoneOperatorOutcome.done, PhoneOperatorScreen(_page('s', 2, 'Completed')));
    });
    final result = await runPhoneOperator(
      goal: 'Open Example',
      initialScreen: PhoneOperatorScreen(_page('s', 1, 'Initial')),
      prelaunch: launch,
      cancellation: PhoneOperatorCancellation(),
      maxSteps: 3,
      timeBudget: const Duration(seconds: 2),
      request: (_, input, _) {
        inputs.add(jsonDecode(input) as Map<String, Object?>);
        if (inputs.length == 1) launch.modelSent();
        return Stream.value(
          inputs.length == 1
              ? '{"do":"tap","on":{"screen":"s1","id":1},"timeout_ms":0,"extra":"PRIVATE"}\n'
              : '{"done":true,"evidence":["[1] 文本 Completed"]}\n',
        );
      },
      execute: (_, screen, _) async {
        actions++;
        return PhoneOperatorStepResult(PhoneOperatorOutcome.done, screen);
      },
    );
    expect(result.completed, isTrue);
    expect(opens, 1);
    expect(actions, 0);
    expect(inputs, hasLength(2));
    expect(result.confirmedActions, ['open']);
    expect(result.evidence, ['  [1] 文本 Completed']);
    expect(inputs.last['warnings'], isA<List>());
    final notices = (inputs.last['warnings'] as List).cast<String>();
    expect(notices.join(), contains('timeout_ms 从 0 调整为 1'));
    expect(notices.join(), contains('["extra"]'));
    for (final notice in notices) {
      expect(result.message, contains(notice));
    }
    expect(result.message, isNot(contains('PRIVATE')));
  });

  test('invalid target ranges stop before dispatch and report only the field constraint', () async {
    for (final prefix in ['s', 'b']) {
      for (final (field, selector) in <(String, Map<String, Object?>)>[
        ('index', {'text': 'Initial', 'index': -1}),
        ('index', {'text': 'Initial', 'index': 2147483648}),
        ('id', {'screen': '${prefix}1', 'id': 0}),
        ('id', {'screen': '${prefix}1', 'id': 2147483648}),
        ('screen', {'screen': '${prefix}0', 'id': 1}),
        ('screen', {'screen': '$prefix-1', 'id': 1}),
        ('screen', {'screen': '${prefix}01', 'id': 1}),
        ('screen', {'screen': prefix == 's' ? 'b1' : 's1', 'id': 1}),
        ('screen', {'screen': prefix + '9' * 64, 'id': 1}),
        ('screen', {'screen': 'PRIVATE_TARGET', 'id': 1}),
      ]) {
        var calls = 0, requests = 0;
        final adapter = PhoneOperatorLegacy(
          supportsRun: true,
          call: (_, _) async {
            calls++;
            return _reply('tap', _page(prefix, 2, 'Completed'));
          },
        );
        final result = await runPhoneOperator(
          goal: 'Use the selected control',
          initialScreen: PhoneOperatorScreen(_page(prefix, 1, 'Initial')),
          cancellation: PhoneOperatorCancellation(),
          maxSteps: 2,
          timeBudget: const Duration(seconds: 2),
          request: (_, _, _) {
            requests++;
            return Stream.value(
              '${jsonEncode({'do': 'tap', 'on': selector, 'extra': 'PRIVATE_VALUE'})}\n'
              '{"do":"key","key":"back"}\n',
            );
          },
          execute: adapter.execute,
        );
        expect(calls, 0, reason: '$prefix/$field/$selector');
        expect(requests, 1);
        expect(result.completed, isFalse);
        expect(result.steps, isEmpty);
        expect(result.confirmedActions, isEmpty);
        expect(result.reason, contains('plan.steps[0].on.$field'));
        expect(result.message, isNot(contains('PRIVATE')));
        expect(result.screen.text, _page(prefix, 1, 'Initial'));
      }
    }
  });

  test('terminal warnings survive invalid stream endings without publishing completion', () async {
    for (final trailing in [false, true]) {
      var actions = 0, requests = 0;
      Stream<String> response() async* {
        yield '{"done":true,"evidence":["[1] 文本 Completed"],"extra":"PRIVATE"}\n';
        if (trailing) {
          yield '{"do":"key","key":"back"}\n';
        } else {
          throw StateError('stream ended without a receipt');
        }
      }

      final result = await runPhoneOperator(
        goal: 'Check the page',
        initialScreen: PhoneOperatorScreen(_page('s', 1, 'Completed')),
        cancellation: PhoneOperatorCancellation(),
        maxSteps: 1,
        timeBudget: const Duration(seconds: 2),
        request: (_, _, _) {
          requests++;
          return response();
        },
        execute: (_, screen, _) async {
          actions++;
          return PhoneOperatorStepResult(PhoneOperatorOutcome.done, screen);
        },
      );
      expect(result.completed, isFalse);
      expect(result.evidence, isEmpty);
      expect(result.confirmedActions, isEmpty);
      expect(result.message, contains('计划调整：\nplan：已忽略 1 个未知字段（["extra"]）'));
      expect(result.message, isNot(contains('PRIVATE')));
      expect(requests, 1);
      expect(actions, 0);
    }
  });

  test('native warnings remain independent of outcomes, acknowledgements, cancellation and replanning', () async {
    for (final mode in [
      'done',
      'expect_failed',
      'not_found',
      'ambiguous',
      'timeout',
      'denied',
      'sensitive',
      'stopped',
      'malformed',
      'cancel',
      'interjected',
    ]) {
      final outputs = <PhoneOperatorResult>[];
      for (final includeWarnings in [false, true]) {
        const notice = 'plan.steps[0]：已忽略 1 个未知字段（"extra"）';
        final inputs = <Map<String, Object?>>[];
        final calls = <String>[];
        final cancellation = PhoneOperatorCancellation();
        final adapter = PhoneOperatorLegacy(
          supportsRun: true,
          call: (name, _) async {
            calls.add(name);
            if (name == 'screen') return PhoneOperatorToolOutput(_page('s', 3, 'Observed'));
            if (mode == 'cancel') cancellation.cancel();
            return _reply(
              'key',
              _page('s', 2, 'Completed'),
              outcome: const ['malformed', 'cancel', 'interjected'].contains(mode) ? 'done' : mode,
              warnings: includeWarnings ? [notice] : null,
              malformed: mode == 'malformed',
              interjected: mode == 'interjected',
            );
          },
        );
        final result = await runPhoneOperator(
          goal: 'Go back once',
          initialScreen: PhoneOperatorScreen(_page('s', 1, 'Initial')),
          cancellation: cancellation,
          maxSteps: 3,
          timeBudget: const Duration(seconds: 2),
          execute: adapter.execute,
          request: (_, input, _) {
            inputs.add(jsonDecode(input) as Map<String, Object?>);
            return Stream.value(
              inputs.length == 1
                  ? '{"do":"key","key":"back"}\n'
                  : mode == 'done'
                  ? '{"done":true,"evidence":["[1] 文本 Completed"]}\n'
                  : '{"handoff":"Review current result"}\n',
            );
          },
        );
        outputs.add(result);
        final verify = const {'expect_failed', 'not_found', 'ambiguous', 'timeout'}.contains(mode);
        expect(calls, verify ? ['run', 'screen'] : ['run'], reason: mode);
        expect(result.message.contains(notice), includeWarnings, reason: mode);
        if (inputs.length == 2) expect(inputs.last['warnings'], includeWarnings ? [notice] : null, reason: mode);
      }
      final plain = outputs.first, warned = outputs.last;
      expect(warned.completed, plain.completed, reason: mode);
      expect(warned.reason, plain.reason, reason: mode);
      expect(warned.confirmedActions, plain.confirmedActions, reason: mode);
      expect(warned.steps, plain.steps, reason: mode);
      expect(warned.screen.text, plain.screen.text, reason: mode);
      expect(warned.evidence, plain.evidence, reason: mode);
    }
  });

  test('optional warning envelopes cannot change the native result contract or become evidence', () async {
    for (final warnings in <Object?>[
      null,
      [],
      'not a list',
      [1],
      ['notice', null],
      {'unexpected': true},
      ['[1] 文本 Invented'],
    ]) {
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (_, _) async => _reply('read', _page('s', 2, 'Completed'), warnings: warnings),
      );
      final inventsEvidence = warnings is List && warnings.length == 1 && warnings.first is String;
      final result = await runPhoneOperator(
        goal: 'Check completion',
        initialScreen: PhoneOperatorScreen(_page('s', 1, 'Initial')),
        cancellation: PhoneOperatorCancellation(),
        maxSteps: 2,
        timeBudget: const Duration(seconds: 2),
        execute: adapter.execute,
        request: (_, _, _) => Stream.value(
          '{"do":"read"}\n{"done":true,"evidence":["[1] 文本 ${inventsEvidence ? 'Invented' : 'Completed'}"]}\n',
        ),
      );
      expect(result.completed, !inventsEvidence);
      expect(result.confirmedActions, ['read']);
      expect(result.screen.text, _page('s', 2, 'Completed'));
      if (inventsEvidence) {
        expect(result.evidence, isEmpty);
        expect(result.reason, contains('缺少完成证据'));
        expect(result.message, contains('计划调整：\n[1] 文本 Invented'));
      } else {
        expect(result.message, isNot(contains('计划调整：')));
      }
    }
  });
}
