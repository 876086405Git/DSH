import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_context.dart';
import 'package:dsh_app/phone/operator/phone_operator_legacy.dart';
import 'package:dsh_app/phone/operator/phone_operator_loop.dart';
import 'package:dsh_app/phone/operator/phone_operator_plan.dart';
import 'package:flutter_test/flutter_test.dart';

PhoneOperatorScreen _screen(int id, String label) => PhoneOperatorScreen('屏幕 s$id · App\n  [1] $label');

class _Run {
  final cancellation = PhoneOperatorCancellation();
  final requests = <String>[];
  final actions = <PhoneOperatorStep>[];
  final aborts = <int>[];
  var time = Duration.zero;

  Future<PhoneOperatorResult> run(
    Stream<String> Function(int round) model,
    FutureOr<PhoneOperatorStepResult> Function(PhoneOperatorStep step, int number) act, {
    int maxSteps = 5,
    Duration budget = const Duration(seconds: 2),
  }) => runPhoneOperator(
    goal: '保存',
    initialScreen: _screen(1, '首页'),
    cancellation: cancellation,
    maxSteps: maxSteps,
    timeBudget: budget,
    now: () => time,
    request: (_, input, round) {
      requests.add(input);
      final number = requests.length;
      round.onCancel(() => aborts.add(number));
      return model(number);
    },
    execute: (step, _, _) async {
      actions.add(step);
      return act(step, actions.length);
    },
  );
}

void main() {
  test('a predicted row completes in the action response after its first number changes', () async {
    final run = _Run();
    const actual = '    [2] 文本 Saved';
    final result = await run.run(
      (_) => Stream.value(
        '{"do":"tap","on":{"text":"保存","role":"button"}}\n'
        '{"done":true,"evidence_rows":[" [1] 文本 Saved "]}\n',
      ),
      (_, _) => PhoneOperatorStepResult(
        PhoneOperatorOutcome.done,
        PhoneOperatorScreen('屏幕 s2 · App\n  [1] 文本 Other\n$actual'),
      ),
    );
    expect(result.completed, true);
    expect(result.evidence, [actual]);
    expect(result.confirmedActions, ['tap']);
    expect(run.actions, hasLength(1));
    expect(run.requests, hasLength(1));
  });

  test('number-independent completion waits for a clean response and respects cancellation', () async {
    for (final ending in ['complete', 'error', 'trailing', 'cancel']) {
      final run = _Run();
      final waiting = Completer<void>();
      final release = Completer<void>();
      Stream<String> model() async* {
        yield '{"do":"read"}\n{"done":true,"evidence_rows":["[9] Saved"]}\n';
        waiting.complete();
        await release.future;
        if (ending == 'error') throw StateError('missing provider stop');
        if (ending == 'trailing') yield '{"do":"key","key":"back"}\n';
      }

      final future = run.run(
        (_) => model(),
        (_, _) => PhoneOperatorStepResult(PhoneOperatorOutcome.done, _screen(2, 'Saved')),
      );
      try {
        await Future.any([
          waiting.future,
          future.then((_) => fail('completion must wait for the end of the response')),
        ]);
        if (ending == 'cancel') run.cancellation.cancel();
      } finally {
        release.complete();
      }
      final result = await future;
      expect(result.completed, ending == 'complete', reason: ending);
      expect(run.actions, hasLength(1));
      expect(run.requests, hasLength(1));
      if (ending == 'complete') expect(result.evidence, ['  [1] Saved']);
      if (ending == 'error') expect(result.reason, contains('模型请求中断'));
      if (ending == 'trailing') expect(result.reason, contains('计划格式错误'));
      if (ending == 'cancel') expect(result.reason, contains('已停止'));
    }
  });

  test('number-independent completion accepts native tap confirmation and respects disclosure checks', () async {
    const before = '屏幕 s1 · App · 竖屏 · 键盘收起 · 共 1 项\n  [1] 按钮 Send';
    const after = '屏幕 s2 · App · 竖屏 · 键盘收起 · 共 2 项\n  [1] 文本 Other\n  [2] 文本 Completed';
    for (final mode in ['verified', 'missing-expect', 'already-met', 'protected', 'restricted']) {
      var nativeCalls = 0, requests = 0;
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          nativeCalls++;
          expect(name, 'run');
          return PhoneOperatorToolOutput(
            'native receipt',
            targetSensitive: true,
            expectMetAtDispatch: mode == 'already-met',
            readRestricted: mode == 'restricted',
            postScreenConfirmed: true,
            planResult: {
              'outcome': 'done',
              'stopped_at': null,
              'candidates': <Object?>[],
              'screen': mode == 'protected' ? after.replaceFirst('\n', '\n安全窗口（禁止截屏 / 读取）。要操作请 handoff。\n') : after,
              'steps': [
                {'step': 1, 'do': 'tap', 'skipped': false, 'resolved': null, 'completed': true},
              ],
            },
          );
        },
      );
      final command = {
        'do': 'tap',
        'on': {'text': 'Send'},
        if (mode != 'missing-expect')
          'expect': {
            'exists': {'text': 'Completed'},
          },
      };
      final result = await runPhoneOperator(
        goal: 'Send once',
        initialScreen: PhoneOperatorScreen(before),
        maxSteps: 3,
        timeBudget: const Duration(seconds: 2),
        cancellation: PhoneOperatorCancellation(),
        execute: adapter.execute,
        request: (_, _, _) {
          requests++;
          return Stream.value('${jsonEncode(command)}\n{"done":true,"evidence_rows":["[1] 文本 Completed"]}\n');
        },
      );
      // An expectation that already held before the tap cannot show the send happened.
      final confirmed = const {'verified', 'missing-expect'}.contains(mode);
      expect(result.completed, confirmed, reason: mode);
      expect(nativeCalls, 1);
      expect(requests, 1);
      if (mode == 'already-met') {
        expect(result.confirmedActions, ['tap']);
        expect(result.reason, contains('效果未核实'));
      }
      if (confirmed) expect(result.evidence, ['  [2] 文本 Completed']);
      if (mode == 'protected') expect(result.screen.text, isEmpty);
      if (!confirmed) expect(result.evidence, isEmpty);
    }
  });

  test('literal read and wait failures retain the same target when unrelated screen text changes', () async {
    const target = '{"exists":{"text":"changed","in":{"role":"list"}}}';
    for (final plan in ['{"do":"read","expect":$target}', '{"do":"wait","until":{"any":[$target]}}']) {
      final run = _Run();
      final result = await run.run(
        (_) => Stream.value('$plan\n'),
        (_, n) => PhoneOperatorStepResult(PhoneOperatorOutcome.expectFailed, _screen(n + 1, 'Clock $n')),
      );
      expect(run.requests, hasLength(3));
      expect(run.actions, hasLength(3));
      expect(result.reason, contains('expectFailed'));
    }
  });

  test('a nested relative expectation can refer to a different observation on each attempt', () async {
    final run = _Run();
    final result = await run.run(
      (round) => Stream.value(
        round <= 2
            ? '{"do":"wait","until":{"exists":{"text":"X"}},"expect":{"all":[{"changed":true},{"app":"app"}]}}\n'
            : '{"handoff":"new observation"}\n',
      ),
      (_, n) => PhoneOperatorStepResult(PhoneOperatorOutcome.expectFailed, _screen(n + 1, 'Clock $n')),
    );
    expect(run.requests, hasLength(3));
    expect(run.actions, hasLength(2));
    expect(result.reason, 'new observation');
  });

  test('request-time captures and reads do not consume the consecutive revisit count', () async {
    for (final newPage in [true, false]) {
      final a = PhoneOperatorScreen('屏幕 s1 · A\n[1] A');
      final b = PhoneOperatorScreen('屏幕 s3 · B\n[1] B');
      var captures = 0, requests = 0, reads = 0;
      final result = await runPhoneOperator(
        goal: '确认页面 B',
        initialScreen: a,
        maxSteps: 4,
        timeBudget: const Duration(seconds: 5),
        cancellation: PhoneOperatorCancellation(),
        observeForRequest: (_, _) async {
          if (++captures == 1) return null;
          return PhoneOperatorStepResult(
            PhoneOperatorOutcome.done,
            newPage ? b : PhoneOperatorScreen('屏幕 s3 · A\n[1] A'),
          );
        },
        request: (_, _, _) async* {
          if (++requests == 1) {
            yield '{"do":"read"}\n';
          } else {
            yield '{"do":"read"}\n{"done":true,"evidence":["[1] B"]}\n';
          }
        },
        execute: (_, current, _) async {
          reads++;
          return PhoneOperatorStepResult(
            PhoneOperatorOutcome.done,
            PhoneOperatorScreen(current.text.replaceFirst(RegExp(r'屏幕 s\d+'), '屏幕 s${reads + 3}')),
          );
        },
      );
      expect(captures, 2);
      expect(requests, 2);
      expect(reads, 2);
      expect(result.completed, newPage);
      if (!newPage) expect(result.reason, contains('缺少完成证据'));
    }
  });

  test('a full earlier history leaves all 32 steps of a new invocation available', () async {
    final calls = <Map>[];
    var reads = 0;
    final result = await runPhoneOperator(
      goal: '继续检查',
      hint: '继续',
      initialScreen: _screen(1, '本次初屏'),
      previousCompletedSteps: List.filled(32, 'tap'),
      maxSteps: 32,
      cancellation: PhoneOperatorCancellation(),
      timeBudget: const Duration(seconds: 5),
      request: (_, input, _) {
        calls.add(jsonDecode(input) as Map);
        return Stream.value('{"do":"read"}\n' * (calls.length == 1 ? 30 : 3));
      },
      execute: (_, _, _) async =>
          PhoneOperatorStepResult(PhoneOperatorOutcome.done, _screen(reads + 2, '当前页面 ${++reads}')),
    );
    expect(reads, 32);
    expect(result.reason, contains('步数预算'));
    expect(result.confirmedActions, List.filled(32, 'read'));
    expect(calls.map((c) => (c['steps'] as List).length), [0, 30]);
    expect(calls.every((c) => (c['previous_completed_steps'] as List).length == 32), true);
  });

  test('a skipped optional control does not reset a repeated failed attempt', () async {
    final run = _Run();
    var observed = _screen(1, '首页');
    const failed = '{"do":"tap","on":{"text":"目标"},"expect":{"changed":true}}\n';
    final result = await run.run(
      (round) => Stream.value('${round == 1 ? '' : '{"do":"tap","on":{"text":"无弹窗"},"optional":true}\n'}$failed'),
      (step, n) {
        if (step.json['optional'] == true) return PhoneOperatorStepResult(PhoneOperatorOutcome.skipped, observed);
        observed = _screen(n + 1, '首页');
        return PhoneOperatorStepResult(PhoneOperatorOutcome.expectFailed, observed);
      },
    );
    expect(run.requests, hasLength(3));
    expect(run.actions, hasLength(5));
    expect(result.reason, contains('expectFailed'));
  });

  test('reads, waits and skipped controls neither consume nor reset the repeated-screen guard', () async {
    final run = _Run();
    var observed = _screen(1, '首页');
    final result = await run.run(
      (_) => Stream.value(
        '{"do":"key","key":"back"}\n'
        '{"do":"read"}\n'
        '{"do":"tap","on":{"text":"无弹窗"},"optional":true}\n'
        '{"do":"wait","until":{"exists":{"text":"首页"}}}\n'
        '{"do":"key","key":"back"}\n'
        '{"do":"tap","on":{"text":"首页"}}\n'
        '{"do":"key","key":"home"}\n',
      ),
      (step, n) {
        observed = _screen(n + 1, '首页');
        if (step.json['optional'] == true) return PhoneOperatorStepResult(PhoneOperatorOutcome.skipped, observed);
        return PhoneOperatorStepResult(PhoneOperatorOutcome.done, observed);
      },
      maxSteps: 10,
    );
    expect(result.reason, contains('连续三次屏幕重复'));
    expect(run.actions.map((step) => step.action), ['key', 'read', 'tap', 'wait', 'key', 'tap']);
    expect(run.requests, hasLength(1));
  });

  test('each round validates selectors against its actual main or background screen', () async {
    for (final screenId in ['b1', 's1']) {
      final dispatched = <PhoneOperatorStep>[];
      final initial = PhoneOperatorScreen('屏幕 b1 · App\n  [1] 首页');
      final result = await runPhoneOperator(
        goal: '检查后台屏幕',
        initialScreen: initial,
        request: (_, _, _) => Stream.value('{"do":"tap","on":{"screen":"$screenId","id":1}}\n'),
        execute: (step, _, _) async {
          dispatched.add(step);
          return PhoneOperatorStepResult(PhoneOperatorOutcome.unknown, initial);
        },
        cancellation: PhoneOperatorCancellation(),
        maxSteps: 5,
        timeBudget: const Duration(seconds: 2),
      );
      expect(result.completed, isFalse);
      expect(dispatched.length, screenId == 'b1' ? 1 : 0);
    }
  });

  test('stream cleanup failure cannot replace the chosen handoff context', () async {
    final run = _Run();
    final chunks = StreamController<String>(
      onCancel: () async {
        throw StateError('cleanup failed');
      },
    );
    final result = run.run(
      (_) => chunks.stream,
      (_, _) => PhoneOperatorStepResult(PhoneOperatorOutcome.denied, _screen(2, '拒绝页面')),
    );
    chunks.add('{"do":"read"}\n{"do":"key","key":"home"}\n');
    final end = await result;
    await chunks.close();
    expect(end.completed, isFalse);
    expect(end.message, contains('保存'));
    expect(end.screen.text, contains('拒绝页面'));
    expect(end.steps.single, contains('denied'));
    expect(run.actions, hasLength(1));
  });

  test('first step dispatches while the third step has not been generated', () async {
    final run = _Run();
    final chunks = StreamController<String>();
    final dispatched = Completer<void>();
    var produced = 0;
    final result = run.run((_) => chunks.stream, (step, n) {
      if (n == 1) {
        expect(produced, 1);
        dispatched.complete();
      }
      return PhoneOperatorStepResult(PhoneOperatorOutcome.done, _screen(n + 1, '页面$n'));
    });
    chunks.add('{"do":"re');
    chunks.add('ad"}\n');
    produced++;
    await dispatched.future;
    chunks.add('{"do":"read"}\n');
    chunks.add('{"do":"read"}\n{"done":true,"evidence":["[1] 页面3"]}\n');
    produced += 2;
    await chunks.close();
    final end = await result;
    expect(end.completed, isTrue);
    expect(end.evidence, ['  [1] 页面3']);
    expect(run.actions.length, 3);
    expect(run.requests.length, 1);
  });

  for (final recoverable in [PhoneOperatorOutcome.timeout, PhoneOperatorOutcome.ambiguous]) {
    test('a ${recoverable.name} result retires buffered steps and replans from its actual new screen', () async {
      final run = _Run();
      final returned = _screen(2, '实际返回的新屏');
      final result = await run.run(
        (round) => Stream.value(
          round == 1
              ? '{"do":"tap","on":{"text":"目标"}}\n{"do":"key","key":"home"}\n'
              : '{"do":"key","key":"back"}\n{"done":true,"evidence":["[1] 已确认"]}\n',
        ),
        (_, n) => n == 1
            ? PhoneOperatorStepResult(recoverable, returned, detail: '重新选择目标')
            : PhoneOperatorStepResult(PhoneOperatorOutcome.done, _screen(3, '已确认')),
      );
      expect(result.completed, isTrue);
      expect(run.requests, hasLength(2));
      expect(run.actions.map((step) => step.action), ['tap', 'key']);
      expect(run.actions.last.json['key'], 'back');
      expect((jsonDecode(run.requests.last) as Map)['screens'].last, returned.text);
      expect((jsonDecode(run.requests.last) as Map)['steps'].single, contains(recoverable.name));
      expect(result.confirmedActions, ['key']);
      expect(run.aborts, [1, 2]);
    });
  }

  for (final recoverable in [
    PhoneOperatorOutcome.expectFailed,
    PhoneOperatorOutcome.notFound,
    PhoneOperatorOutcome.timeout,
    PhoneOperatorOutcome.ambiguous,
  ]) {
    test('the third same-screen ${recoverable.name} failure stops after exactly two replans', () async {
      final run = _Run();
      final result = await run.run(
        (_) => Stream.value('{"do":"tap","on":{"text":"目标"}}\n{"do":"key","key":"home"}\n'),
        (_, n) => PhoneOperatorStepResult(recoverable, _screen(n + 1, '首页')),
      );
      expect(run.requests, hasLength(3));
      expect(run.actions.map((step) => step.action), ['tap', 'tap', 'tap']);
      expect(result.completed, isFalse);
      expect(result.reason, contains(recoverable.name));
      expect(result.confirmedActions, isEmpty);
      expect(run.aborts, [1, 2, 3]);
    });
  }

  test('the second replan may recover an unchanged failed expectation', () async {
    final run = _Run();
    final result = await run.run(
      (_) => Stream.value(
        '{"do":"tap","on":{"text":"目标"},"expect":{"changed":true}}\n'
        '{"done":true,"evidence":["[1] 已确认"]}\n',
      ),
      (_, n) => PhoneOperatorStepResult(
        n < 3 ? PhoneOperatorOutcome.expectFailed : PhoneOperatorOutcome.done,
        _screen(n + 1, n < 3 ? '首页' : '已确认'),
      ),
    );
    expect(result.completed, isTrue);
    expect(run.requests, hasLength(3));
    expect(run.actions, hasLength(3));
    expect(result.confirmedActions, ['tap']);
  });

  test('a successful step resets the consecutive failure allowance', () async {
    final run = _Run();
    const failed = '{"do":"read","expect":{"exists":{"text":"缺少的目标"}}}\n';
    final result = await run.run(
      (round) => Stream.value('${round == 3 ? '{"do":"read"}\n' : ''}$failed'),
      (step, n) => PhoneOperatorStepResult(
        step.json.containsKey('expect') ? PhoneOperatorOutcome.expectFailed : PhoneOperatorOutcome.done,
        _screen(n + 1, '首页'),
      ),
      maxSteps: 8,
    );
    expect(run.requests, hasLength(5));
    expect(run.actions, hasLength(6));
    expect(result.reason, contains('expectFailed'));
  });

  for (final verifiesWrite in [false, true]) {
    test('only verification of the pending write resets the failure count (matches: $verifiesWrite)', () async {
      final run = _Run();
      const missing = '{"do":"read","expect":{"exists":{"text":"Missing"}}}';
      const expected = {'exists': {'text': 'Saved'}};
      final screen = PhoneOperatorScreen('屏幕 s2·App·竖屏·键盘收起·共 2 项\n  [1] 文本 Saved\n  [2] 文本 Other');
      final result = await run.run(
        (round) => Stream.value(switch (round) {
          3 => '{"do":"tap","on":{"text":"Save"},"expect":${jsonEncode(expected)}}\n',
          4 => '{"do":"read","expect":{"exists":{"text":"${verifiesWrite ? 'Saved' : 'Other'}"}}}\n',
          _ => '$missing\n',
        }),
        (step, number) => switch (number) {
          3 => PhoneOperatorStepResult(
            PhoneOperatorOutcome.timeout, screen, verifyBeforeWrite: true, recoveryExpectation: expected,
            verificationApp: ('s', 'app.store'),
          ),
          4 => PhoneOperatorStepResult(PhoneOperatorOutcome.done, screen, verifiedObservation: step.verificationOnly,
            verificationApp: ('s', 'app.store')),
          _ => PhoneOperatorStepResult(PhoneOperatorOutcome.expectFailed, screen),
        },
        maxSteps: 8,
      );
      expect(result.reason, contains('expectFailed'));
      expect(run.requests, hasLength(verifiesWrite ? 7 : 5));
      expect(run.actions.where((step) => step.action == 'tap'), hasLength(1));
    });
  }

  for (final blocked in [
    PhoneOperatorOutcome.denied,
    PhoneOperatorOutcome.sensitive,
    PhoneOperatorOutcome.stopped,
    PhoneOperatorOutcome.unknown,
  ]) {
    test('a ${blocked.name} first step discards two buffered actions and hands off', () async {
      final run = _Run();
      final entered = Completer<void>();
      final receipt = Completer<PhoneOperatorStepResult>();
      final chunks = StreamController<String>();
      final result = run.run((_) => chunks.stream, (_, n) {
        entered.complete();
        return receipt.future;
      });
      chunks.add('{"do":"read"}\n');
      await entered.future;
      chunks.add('{"do":"key","key":"home"}\n{"do":"read"}\n');
      receipt.complete(PhoneOperatorStepResult(blocked, _screen(2, '当前页面')));
      final end = await result;
      await chunks.close();
      expect(run.actions.length, 1);
      expect(run.aborts, [1]);
      expect(run.requests.length, 1);
      expect(end.completed, isFalse);
      expect(end.message, contains(_screen(2, '当前页面').text));
      expect(end.steps.single, contains(blocked.name));
    });
  }

  test('after a failed expectation only a fresh request can supply another action', () async {
    final run = _Run();
    final end = await run.run((n) {
      final selector = n == 1 ? '{"screen":"s1","id":1}' : '{"id":1,"screen":"s2"}';
      return Stream.value('{"do":"tap","on":$selector,"expect":{"changed":true}}\n{"do":"key","key":"home"}\n');
    }, (_, n) => PhoneOperatorStepResult(PhoneOperatorOutcome.expectFailed, _screen(n + 1, '首页')));
    expect(run.requests.length, 3);
    expect(run.actions.map((s) => s.action), ['tap', 'tap', 'tap']);
    expect(end.completed, isFalse);
    expect(end.reason, contains('expectFailed'));
    expect((jsonDecode(run.requests.last) as Map)['steps'], hasLength(2));
  });

  test('a reused number on a different page can fail once without retiring its next plan', () async {
    final run = _Run();
    final end = await run.run((n) {
      if (n == 3) return Stream.value('{"handoff":"交回主模型"}\n');
      return Stream.value('{"do":"tap","on":{"screen":"s$n","id":1},"expect":{"changed":true}}\n');
    }, (_, n) => PhoneOperatorStepResult(PhoneOperatorOutcome.expectFailed, _screen(n + 1, '第$n页')));
    expect(run.requests.length, 3);
    expect(run.actions, hasLength(2));
    expect(end.reason, '交回主模型');
  });

  test('three consecutive returning screens escalate across capture ids', () async {
    final run = _Run();
    final end = await run.run(
      (_) => Stream.value('{"do":"key","key":"back"}\n'),
      (_, n) => PhoneOperatorStepResult(PhoneOperatorOutcome.done, _screen(n + 1, n.isOdd ? '另一页' : '首页')),
    );
    expect(run.requests.length, 4);
    expect(run.actions, hasLength(4));
    expect(end.reason, contains('连续三次屏幕重复'));
  });

  test('a new action screen resets the consecutive repeated-screen count', () async {
    final run = _Run();
    final end = await run.run(
      (_) => Stream.value('{"do":"key","key":"back"}\n'),
      (_, n) => PhoneOperatorStepResult(PhoneOperatorOutcome.done, _screen(n + 1, n <= 2 ? '首页' : '另一页')),
      maxSteps: 8,
    );
    expect(run.requests, hasLength(6));
    expect(run.actions, hasLength(6));
    expect(end.reason, contains('连续三次屏幕重复'));
  });

  test('step budget stops the next buffered action', () async {
    final run = _Run();
    final end = await run.run(
      (_) => Stream.value('{"do":"read"}\n{"do":"read"}\n'),
      (_, n) => PhoneOperatorStepResult(PhoneOperatorOutcome.done, _screen(n + 1, '当前页面')),
      maxSteps: 1,
    );
    expect(end.reason, contains('步数预算'));
    expect(run.actions.length, 1);
    expect(run.requests.length, 1);
  });

  test('fake elapsed time stops a buffered step exactly at the deadline', () async {
    final run = _Run();
    final end = await run.run((_) => Stream.value('{"do":"read"}\n{"do":"read"}\n'), (_, n) {
      run.time = const Duration(seconds: 2);
      return PhoneOperatorStepResult(PhoneOperatorOutcome.done, _screen(n + 1, '当前页面'));
    });
    expect(end.reason, contains('时间预算'));
    expect(end.steps, hasLength(1));
    expect(run.aborts, [1]);
  });

  test('stop aborts an in-flight request before any model output', () async {
    final cancellation = PhoneOperatorCancellation();
    final begun = Completer<void>();
    final chunks = StreamController<String>(onListen: begun.complete);
    var aborted = false;
    final result = runPhoneOperator(
      goal: '保存',
      initialScreen: _screen(1, '首页'),
      maxSteps: 5,
      timeBudget: const Duration(minutes: 1),
      cancellation: cancellation,
      request: (_, _, round) {
        round.onCancel(() {
          aborted = true;
          unawaited(chunks.close());
        });
        return chunks.stream;
      },
      execute: (_, _, _) => fail('unexpected action'),
    );
    await begun.future;
    cancellation.cancel();
    final end = await result;
    expect(end.completed, isFalse);
    expect(end.reason, contains('已停止'));
    expect(aborted, isTrue);
  });

  test('stop during a native action drains its receipt and retires queued actions', () async {
    final run = _Run();
    final entered = Completer<void>();
    final receipt = Completer<PhoneOperatorStepResult>();
    final ended = Completer<void>();
    final result = run
        .run((_) => Stream.value('{"do":"read"}\n{"do":"key","key":"back"}\n'), (_, _) {
          entered.complete();
          return receipt.future;
        })
        .whenComplete(ended.complete);
    await entered.future;
    run.cancellation.cancel();
    expect(ended.isCompleted, isFalse);
    receipt.complete(PhoneOperatorStepResult(PhoneOperatorOutcome.done, _screen(2, '新屏')));
    final end = await result;
    expect(end.completed, isFalse);
    expect(end.steps, hasLength(1));
    expect(end.screen.text, contains('新屏'));
    expect(run.actions, hasLength(1));
  });

  test('an unconfirmed native write is recorded once without redispatch', () async {
    final run = _Run();
    final end = await run.run(
      (_) => Stream.value('{"do":"type","text":"private","submit":true}\n{"do":"read"}\n'),
      (_, _) => throw StateError('unknown native commit'),
    );
    expect(end.completed, isFalse);
    expect(end.steps.single, contains('unknown'));
    expect(end.message, isNot(contains('private')));
    expect(run.requests, hasLength(1));
    expect(run.actions, hasLength(1));
  });

  for (final finish in [true, false]) {
    test('collections remain available on ${finish ? 'completion' : 'handoff'} outside evidence and history', () async {
      final run = _Run();
      final end = await run.run(
        (n) {
          if (n == 1) {
            return Stream.value('{"do":"collect","on":{"role":"list"}}\n{"do":"collect","on":{"role":"list"}}\n');
          }
          if (n == 2) return Stream.value('{"do":"read"}\n');
          final quote = finish ? '[1] 页面3' : '[7] 仅采集到的数据';
          return Stream.value('{"done":true,"evidence":["$quote"]}\n');
        },
        (step, n) => PhoneOperatorStepResult(
          PhoneOperatorOutcome.done,
          _screen(n + 1, '页面$n'),
          data: step.action == 'collect' ? (n == 1 ? '[7] 仅采集到的数据' : '第二批数据') : null,
        ),
      );
      final next = jsonDecode(run.requests[1]) as Map;
      expect(next['collected_data'], ['[7] 仅采集到的数据', '第二批数据']);
      expect(next['steps'].join(' '), isNot(contains('数据')));
      expect(next['screens'].join(' '), isNot(contains('数据')));
      expect(run.requests.last, isNot(contains('数据')));
      expect(end.completed, finish);
      expect(end.collected, ['[7] 仅采集到的数据', '第二批数据']);
      expect(end.evidence, finish ? ['  [1] 页面3'] : isEmpty);
      expect(end.message, contains('采集数据（资料）：\n[7] 仅采集到的数据\n\n第二批数据'));
    });
  }

  for (final field in ['evidence', 'evidence_rows']) {
    test('a $field quote from the old screen cannot confirm the action', () async {
      final run = _Run();
      final end = await run.run(
        (_) => Stream.value('{"do":"read"}\n{"done":true,"$field":["[1] 首页"]}\n'),
        (_, _) => PhoneOperatorStepResult(PhoneOperatorOutcome.done, _screen(2, '另一页')),
      );
      expect(end.completed, isFalse);
      expect(end.reason, contains('缺少完成证据'));
    });
  }
}
