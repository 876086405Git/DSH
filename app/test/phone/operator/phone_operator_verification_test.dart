import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_context.dart';
import 'package:dsh_app/phone/operator/phone_operator_legacy.dart';
import 'package:dsh_app/phone/operator/phone_operator_loop.dart';
import 'package:dsh_app/phone/operator/phone_operator_plan.dart';
import 'package:flutter_test/flutter_test.dart';

String frame(bool background, int id, String row, {bool partial = false}) =>
    '屏幕 ${background ? 'b' : 's'}$id · ${background ? '后台屏 · ' : ''}App · 竖屏 · 键盘收起 · 共 1 项\n$row'
    '${background
        ? '\n${partial ? '（控件树扫描未完整结束；未读取的节点数量未知）' : '（树扫描完整；已读元素全列出）'}'
        : partial
        ? '\n提示：部分窗口或元素读不到'
        : ''}';

PhoneOperatorToolOutput receipt(
  String? screen, {
  String action = 'tap',
  String outcome = 'done',
  bool? completed,
  bool postScreenConfirmed = true,
  bool? expectMetAtDispatch,
  List<String>? warnings,
}) => PhoneOperatorToolOutput(
  'native receipt',
  isError: outcome != 'done',
  postScreenConfirmed: postScreenConfirmed,
  expectMetAtDispatch: expectMetAtDispatch,
  planResult: {
    'outcome': outcome,
    'stopped_at': outcome == 'done' ? null : 1,
    'screen': screen,
    'candidates': <Object?>[],
    'warnings': ?warnings,
    'steps': [
      {'step': 1, 'do': action, 'resolved': null, 'skipped': false, 'completed': ?completed},
    ],
  },
);

PhoneOperatorStep tap([Map<String, Object?>? condition]) => PhoneOperatorCommand.parse({
  'do': 'tap',
  'on': {'text': 'Send'},
  'expect': ?condition,
}, background: null) as PhoneOperatorStep;

void main() {
  for (final background in [false, true]) {
    test('native confirmed ${background ? 'background' : 'main'} tap owns its expectation check', () async {
      for (final (condition, fact, afterRow, verified) in <(Map<String, Object?>?, bool?, String, bool)>[
        (null, null, '  [1] 文本 Saved', true),
        ({'changed': true}, null, '  [1] 文本 Saved', true),
        for (final combination in ['all', 'any'])
          (
            {
              combination: [
                {'exists': {'text': 'Saved'}},
                {'changed': true},
              ],
            },
            null,
            '  [1] 文本 Saved',
            combination == 'all',
          ),
        for (final fact in [true, false, null])
          (
            {
              'all': [
                {'exists': {'text': 'Saved'}},
              ],
            },
            fact,
            '  [1] 文本 Saved',
            fact == false,
          ),
        (
          {
            'exists': {'view_id': 'app:id/saved'},
          },
          false,
          '  [1] 文本 Saved',
          true,
        ),
        // The Send button was already there before the tap: its presence cannot show the tap worked.
        (
          {
            'exists': {'text': 'Send'},
          },
          true,
          '  ⚠[1] 按钮 Send',
          false,
        ),
      ]) {
        var calls = 0;
        final after = frame(background, 2, afterRow);
        final native = PhoneOperatorLegacy(
          supportsRun: true,
          call: (name, _) async {
            calls++;
            expect(name, 'run');
            return receipt(after, expectMetAtDispatch: fact);
          },
        );
        final result = await native.execute(
          tap(condition),
          PhoneOperatorScreen(frame(background, 1, '  ⚠[1] 按钮 Send')),
          PhoneOperatorCancellation(),
        );
        expect(result.outcome, verified ? PhoneOperatorOutcome.done : PhoneOperatorOutcome.unknown, reason: '$condition');
        expect(result.effectUnverified, !verified);
        expect(result.screen.text, after);
        expect(calls, 1);
      }
    });

    test('native confirmed partial ${background ? 'background' : 'main'} step cannot finish the task', () async {
      var calls = 0;
      var requests = 0;
      late PhoneOperatorStepResult action;
      final native = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          calls++;
          expect(name, 'run');
          return receipt(frame(background, 2, '  [1] 文本 Saved', partial: true));
        },
      );
      final result = await runPhoneOperator(
        goal: 'Send once',
        initialScreen: PhoneOperatorScreen(frame(background, 1, '  ⚠[1] 按钮 Send')),
        cancellation: PhoneOperatorCancellation(),
        maxSteps: 3,
        timeBudget: const Duration(seconds: 2),
        request: (_, _, _) {
          requests++;
          return Stream.value('${jsonEncode(tap().json)}\n{"done":true,"evidence":["[1] 文本 Saved"]}\n');
        },
        execute: (step, screen, task) async => action = await native.execute(step, screen, task),
      );
      expect(action.outcome, PhoneOperatorOutcome.done);
      expect(result.completed, isFalse);
      expect(result.confirmedActions, ['tap']);
      expect(result.evidence, isEmpty);
      expect(calls, 1);
      expect(requests, 1);
    });
  }

  test('native verified tap keeps warnings in the next request and final result', () async {
    for (final background in [false, true]) {
      const notice = 'plan.steps[0]：已恢复有效等待范围';
      final inputs = <Map<String, Object?>>[];
      var calls = 0;
      final native = PhoneOperatorLegacy(
        supportsRun: true,
        call: (_, _) async {
          calls++;
          return receipt(frame(background, 2, '  [1] 文本 Saved'), warnings: [notice]);
        },
      );
      final result = await runPhoneOperator(
        goal: 'Send once',
        initialScreen: PhoneOperatorScreen(frame(background, 1, '  ⚠[1] 按钮 Send')),
        cancellation: PhoneOperatorCancellation(),
        maxSteps: 3,
        timeBudget: const Duration(seconds: 2),
        execute: native.execute,
        request: (_, input, _) {
          inputs.add(jsonDecode(input) as Map<String, Object?>);
          return Stream.value(
            inputs.length == 1
                ? '${jsonEncode(tap({'changed': true}).json)}\n'
                : '{"done":true,"evidence":["[1] 文本 Saved"]}\n',
          );
        },
      );
      expect(result.completed, isTrue);
      expect(result.warnings, [notice]);
      expect(result.message, contains(notice));
      expect(inputs.length, 2);
      expect(inputs.last['warnings'], [notice]);
      expect(calls, 1);
    }
  });

  test('only an uncertain write reads the same route, without confirming or repeating the tap', () async {
    final initial = PhoneOperatorScreen(frame(false, 1, '  ⚠[1] 按钮 Send'));
    final saved = frame(false, 2, '  [1] 文本 Saved');
    final fresh = frame(false, 3, '  [1] 文本 Rechecked');
    for (final (output, expected, needsRead, acknowledged) in [
      (receipt(saved, completed: false), PhoneOperatorOutcome.unknown, true, false),
      (receipt(saved, action: 'key'), PhoneOperatorOutcome.unknown, false, false),
      (receipt(saved, outcome: 'expect_failed'), PhoneOperatorOutcome.expectFailed, true, false),
      (receipt(frame(true, 2, '  [1] 文本 Saved')), PhoneOperatorOutcome.unknown, false, true),
    ]) {
      for (final readSucceeds in needsRead ? [true, false] : [false]) {
        final calls = <String>[];
        final native = PhoneOperatorLegacy(
          supportsRun: true,
          call: (name, args) async {
            calls.add(name);
            if (name == 'run') return output;
            expect(name, 'screen');
            expect(args['background'], isNull);
            return readSucceeds ? PhoneOperatorToolOutput(fresh) : PhoneOperatorToolOutput('unreadable', isError: true);
          },
        );
        final result = await native.execute(tap({'changed': true}), initial, PhoneOperatorCancellation());
        expect(calls, needsRead ? ['run', 'screen'] : ['run']);
        expect(result.outcome, needsRead && !readSucceeds ? PhoneOperatorOutcome.unknown : expected);
        expect(result.actionConfirmed, acknowledged);
        expect(result.verifyBeforeWrite, needsRead && readSucceeds);
        if (readSucceeds) expect(result.screen.text, fresh);
        if (acknowledged) expect(result.screen.text, isEmpty);
      }
    }
  });

  test('a passive read cannot manufacture the native tap verification', () async {
    final calls = <String>[];
    final native = PhoneOperatorLegacy(
      supportsRun: true,
      call: (name, _) async {
        calls.add(name);
        return name == 'run'
            ? receipt(frame(false, 2, '  [1] 文本 Saved'), postScreenConfirmed: false)
            : PhoneOperatorToolOutput(frame(false, 3, '  [1] 文本 Saved'));
      },
    );
    final result = await native.execute(
      tap({'changed': true}),
      PhoneOperatorScreen(frame(false, 1, '  ⚠[1] 按钮 Send')),
      PhoneOperatorCancellation(),
    );
    expect(result.outcome, PhoneOperatorOutcome.unknown);
    expect(result.actionConfirmed, isTrue);
    expect(result.effectUnverified, isTrue);
    expect(calls, ['run', 'screen']);
  });
}
