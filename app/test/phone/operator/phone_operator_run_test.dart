import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_context.dart';
import 'package:dsh_app/phone/operator/phone_operator_legacy.dart';
import 'package:dsh_app/phone/operator/phone_operator_loop.dart';
import 'package:dsh_app/phone/operator/phone_operator_plan.dart';
import 'package:flutter_test/flutter_test.dart';

String page(String id, String rows, int count) => '屏幕 $id · 商店 · 竖屏 · 键盘收起 · 共 $count 项\n顶部\n$rows';
final start = page('s1', '  [1] 按钮 Next\n  ⚠[2] 按钮 Send\n列表 [3] 可下滑', 3);
final detail = page('s2', '  [1] 文本 Detail\n  [2] 按钮 Go', 2);
final end = page('s3', '  [1] 文本 Completed', 1);
PhoneOperatorToolOutput result(
  String action,
  String? screen, {
  String outcome = 'done',
  bool? completed,
  bool skipped = false,
  Map<String, Object?>? resolved,
  String? data,
  bool interjected = false,
  bool postScreenConfirmed = true,
  bool writeNotDispatched = false,
  bool? expectMetAtDispatch,
  String? verificationPackage,
  bool? targetSensitive,
  String raw = 'opaque public wrapper',
  List<Map<String, Object?>>? rows,
  List<Map<String, Object?>> candidates = const [],
}) => PhoneOperatorToolOutput(
  raw,
  isError: outcome != 'done',
  userInterjected: interjected,
  postScreenConfirmed: postScreenConfirmed,
  writeNotDispatched: writeNotDispatched,
  expectMetAtDispatch: expectMetAtDispatch,
  verificationPackage: verificationPackage,
  targetSensitive: targetSensitive,
  planResult: {
    'outcome': outcome,
    'stopped_at': outcome == 'done' ? null : 1,
    'screen': screen,
    'candidates': candidates,
    'steps':
        rows ??
        [
          {'step': 1, 'do': action, 'skipped': skipped, 'resolved': resolved, 'completed': ?completed, 'output': ?data},
        ],
  },
);
PhoneOperatorStep step(Map<String, Object?> json) =>
    PhoneOperatorCommand.parse(json, background: null) as PhoneOperatorStep;
void main() {
  test('a partial final TYPE uses only its native input-stage receipt on the original route', () async {
    for (final prefix in ['s', 'b']) {
      final route = prefix == 's' ? 'main' : 'background';
      final other = prefix == 's' ? 'background' : 'main';
      final before = page('${prefix}1', '  [1] 输入框 Search', 1);
      for (final variant in ['allowed', 'absent', 'route', 'frame', 'skipped', 'pending', 'denied', 'restricted', 'undispatched', 'cancelled', 'interjected', 'oldNotice', 'badId', 'policyShort', 'foreignPolicy']) {
        final calls = <String>[];
        final task = PhoneOperatorCancellation();
        final adapter = PhoneOperatorLegacy(supportsRun: true, call: (name, args) async {
          calls.add(name);
          if (variant == 'cancelled') task.cancel();
          return PhoneOperatorToolOutput('用户插话：「暂停」\nprivate typed text and target', isError: true,
            userInterjected: variant == 'interjected' || variant == 'oldNotice',
            userInterjections: variant == 'interjected' ? ['暂停'] : const [],
            partialInputAcknowledgedOn: variant == 'absent' || variant == 'oldNotice' ? null : variant == 'route' ? other : route,
            readRestricted: variant == 'restricted', writeNotDispatched: variant == 'undispatched',
            planResult: {
              'outcome': variant == 'denied' ? 'denied' : 'stopped', 'stopped_at': 1,
              'screen': variant == 'policyShort' || variant == 'foreignPolicy'
                  ? '屏幕 ${variant == 'policyShort' ? prefix : prefix == 's' ? 'b' : 's'}2 · Sample\n「Sample」默认不碰（银行、券商、支付类）。'
                  : variant == 'badId' ? '屏幕 ${prefix}2bad' : variant == 'frame' ? page(other == 'main' ? 's2' : 'b2', '  [1] 文本 Replaced', 1) : before,
              'candidates': [], 'message': 'private typed text and target',
              'steps': [{'step': 1, 'do': 'type', 'resolved': null, 'skipped': variant == 'skipped', 'completed': variant != 'pending'}],
            });
        });
        final checked = await adapter.execute(step({'do': 'type', 'on': {'role': 'input'}, 'text': 'private', 'submit': true}),
            PhoneOperatorScreen(before), task);
        expect(checked.detail.contains('输入操作已获系统确认'), variant == 'allowed' || variant == 'policyShort', reason: '$prefix/$variant');
        expect(checked.detail, isNot(contains('private typed text')), reason: '$prefix/$variant');
        expect(checked.detail.contains('暂停'), variant == 'interjected', reason: '$prefix/$variant');
        expect(checked.actionConfirmed, isFalse);
        expect(checked.verifyBeforeWrite, isFalse);
        expect(calls, ['run']);
      }
    }
  });


  for (final (outcome, completed) in [('ambiguous', true), ('timeout', false)]) {
    for (final prefix in ['s', 'b']) {
      test('$prefix $outcome after a write permits only an observed recovery plan', () async {
        for (final first in ['tap', 'read', 'done']) {
          final commands = <String>[];
          final requests = <String>[];
          final initial = start.replaceFirst('s1', '${prefix}1');
          final observed = detail.replaceFirst('s2', '${prefix}2');
          final confirmed = end.replaceFirst('s3', '${prefix}3');
          const tap = '{"do":"tap","on":{"text":"Send"}}';
          final adapter = PhoneOperatorLegacy(supportsRun: true, supportsVerificationWait: true, call: (name, args) async {
            if (name == 'screen') {
              expect(args['background'], prefix == 'b' ? true : null);
              commands.add('screen');
              return PhoneOperatorToolOutput(observed);
            }
            final action = (args['steps'] as List).single['do'] as String;
            commands.add(action);
            if (action == 'tap') {
              return result(action, outcome == 'timeout' ? null : initial, outcome: outcome,
                  completed: completed, postScreenConfirmed: false);
            }
            return result(action, confirmed);
          });
          final task = await runPhoneOperator(
            goal: 'Send once', initialScreen: PhoneOperatorScreen(initial), cancellation: PhoneOperatorCancellation(),
            execute: adapter.execute, maxSteps: 5, timeBudget: const Duration(seconds: 2),
            request: (_, input, _) {
              requests.add(input);
              if (requests.length == 1) return Stream.value('$tap\n$tap\n');
              if (requests.length == 2) {
                return Stream.value(switch(first) {
                  'read' => '{"do":"read"}\n$tap\n',
                  'done' => '{"done":true,"evidence":["Detail"]}\n',
                  _ => '$tap\n',
                });
              }
              return Stream.value('{"handoff":"核查结束"}\n');
            },
          );
          expect(commands, first == 'read' ? ['tap','screen','read'] : ['tap','screen']);
          expect(requests, hasLength(first == 'read' ? 3 : 2));
          expect(requests[1], contains('上一步可能已执行，结果未核实'));
          expect((jsonDecode(requests[1])['screens'] as List).last, observed);
          if (first == 'read') expect((jsonDecode(requests.last)['screens'] as List).last, confirmed);
          expect(task.completed, isFalse);
          expect(task.confirmedActions, first == 'read' ? ['read'] : isEmpty);
        }
      });
    }
  }

  group('uncertain write receipt route', () {
    final command = step({'do': 'tap', 'on': {'text': 'Send'}});
    for (final prefix in ['s', 'b']) {
      final other = prefix == 's' ? 'b' : 's';
      final initial = start.replaceFirst('s1', '${prefix}1');
      final observed = end.replaceFirst('s3', '${prefix}3');
      final foreign = detail.replaceFirst('s2', '${other}2');
      final digest = '屏幕 ${other}2 · 商店 · 竖屏 · 键盘收起 · 共 3 项\n（与 ${other}1 相同，编号不变）';
      for (final state in ['timeout', 'expect_failed', 'ambiguous', 'not_found', 'done']) {
        for (final (kind, carrier, allowRead) in <(String, String?, bool)>[
          ('foreign frame', foreign, false),
          ('foreign frame after receipt', 'native receipt\n\n$foreign', false),
          ('foreign delta', digest, false),
          ('foreign delta after receipt', 'native receipt\n\n$digest', false),
          ('conflicting headers', '$initial\n\n$foreign', false),
          ('header inside text', '提示：${foreign.split('\n').first}', true),
          ('ordinary screen-like text', '屏幕 ${other}2xyz 只是文字', true),
          ('no frame', null, true),
          ('same route', detail.replaceFirst('s2', '${prefix}2'), true),
        ]) {
          test('$prefix/$state/$kind', () async {
            final calls = <String>[];
            final native = PhoneOperatorLegacy(supportsRun: true, call: (name, args) async {
              calls.add(name);
              if (name == 'screen') {
                expect(args['background'], prefix == 'b' ? true : null);
                return PhoneOperatorToolOutput(observed);
              }
              return result('tap', carrier, outcome: state, completed: false, postScreenConfirmed: false);
            });
            final outcome = await native.execute(command, PhoneOperatorScreen(initial), PhoneOperatorCancellation());
            expect(calls, allowRead ? ['run', 'screen'] : ['run']);
            expect(outcome.verifyBeforeWrite, allowRead);
            expect(outcome.actionConfirmed, isFalse);
            if (allowRead) {
              expect(outcome.screen.text, observed);
            } else {
              expect(outcome.outcome, PhoneOperatorOutcome.unknown);
              expect(outcome.screen.text, isEmpty);
            }
          });
        }
      }
    }
  });

  for (final prefix in ['s', 'b']) {
    for (final acknowledged in [true, false]) {
      test('$prefix conflicting digest stops the buffered write (acknowledged: $acknowledged)', () async {
        final other = prefix == 's' ? 'b' : 's';
        final initial = start.replaceFirst('s1', '${prefix}1');
        final observed = end.replaceFirst('s3', '${prefix}3');
        final digest = '屏幕 ${prefix}2 · 商店 · 竖屏 · 键盘收起 · 共 3 项\n（与 ${prefix}1 相同，编号不变）';
        final foreign = detail.replaceFirst('s2', '${other}2');
        final calls = <String>[];
        final native = PhoneOperatorLegacy(supportsRun: true, call: (name, args) async {
          if (name == 'screen') {
            calls.add('screen');
            return PhoneOperatorToolOutput(observed);
          }
          final action = (args['steps'] as List).single['do'] as String;
          calls.add(action);
          if (action != 'tap') return result(action, observed);
          return result('tap', '$digest\n\n$foreign', completed: acknowledged, targetSensitive: false);
        });
        final task = await runPhoneOperator(
          goal: 'Open Next', initialScreen: PhoneOperatorScreen(initial), cancellation: PhoneOperatorCancellation(),
          execute: native.execute, maxSteps: 4, timeBudget: const Duration(seconds: 2),
          request: (_, _, _) => Stream.value('{"do":"tap","on":{"text":"Next"}}\n{"do":"key","key":"back"}\n'),
        );
        expect(calls, ['tap']);
        expect(task.completed, isFalse);
        expect(task.confirmedActions, acknowledged ? ['tap'] : isEmpty);
      });
    }
  }

  for (final prefix in ['s', 'b']) {
    test('$prefix passive recovery must establish the original write effect before another write', () async {
      for (final (write, expected, probe, shown, baseline, mayContinue, identity)
          in <(String, String?, String?, String, bool?, bool, String)>[
        ('tap', null, null, 'Clock', null, false, 'same'),
        ('tap', null, 'Clock', 'Clock', false, false, 'same'),
        ('tap', 'Sent', null, 'Clock', false, false, 'same'),
        ('tap', 'Sent', 'Clock', 'Clock', false, false, 'same'),
        ('tap', 'Sent', null, '按钮 Sent', false, false, 'same'), // An old unquoted row can look like the required label.
        ('tap', 'Sent', 'Clock', '按钮 Sent', false, false, 'same'),
        ('tap', 'Sent', 'Sent', 'Sent', null, false, 'same'),
        ('tap', 'Sent', 'Sent', 'Sent', true, false, 'same'),
        ('tap', 'Next', 'Next', 'Next', true, false, 'same'),
        ('key', 'Sent', 'Sent', 'Sent', null, false, 'same'),
        ('key', 'Sent', 'Sent', 'Sent', false, false, 'same'),
        ('tap', 'Sent', 'Sent', 'Sent', false, true, 'same'),
        // Another app in front showing the expected text does not establish the original write.
        ('tap', 'Sent', 'Sent', 'Sent', false, false, 'different'),
        ('tap', 'Sent', 'Sent', 'Sent', false, false, 'same-label'),
        ('tap', 'Sent', 'Sent', 'Sent', false, true, 'renamed'),
        ('tap', 'Sent', 'Sent', 'Sent', false, false, 'missing-write'),
        ('tap', 'Sent', 'Sent', 'Sent', false, false, 'missing-read'),
        ('tap', 'Sent', 'Sent', 'Sent', false, false, 'unnamed-different'),
      ]) {
        var writes = 0;
        var rounds = 0;
        final tools = <String>[];
        String complete(String screen) => prefix == 'b' ? '$screen\n（树扫描完整；已读元素全列出）' : screen;
        final initial = start.replaceFirst('s1', '${prefix}1');
        final before = complete(identity == 'unnamed-different' ? initial.replaceFirst('商店', '后台屏') : initial);
        final shownPage = shown == '按钮 Sent'
            ? page('${prefix}3', '  [1] 按钮 Sent\n  [2] 文本 Clock', 2)
            : page('${prefix}3', '  [1] 文本 $shown', 1);
        final after = complete(switch (identity) {
          'different' || 'renamed' => shownPage.replaceFirst('商店', '闹钟'),
          'unnamed-different' => shownPage.replaceFirst('商店', '后台屏'),
          _ => shownPage,
        });
        final adapter = PhoneOperatorLegacy(supportsRun: true, supportsVerificationWait: true,
          call: (name, args) async {
            tools.add(name);
            if (name == 'screen') return PhoneOperatorToolOutput(complete(detail.replaceFirst('s2', '${prefix}2')));
            final action = (args['steps'] as List).single['do'] as String;
            if ((action == 'key' || action == 'tap') && ++writes == 1) {
              return result(action, null, outcome: 'timeout', completed: false, expectMetAtDispatch: baseline,
                  verificationPackage: identity == 'missing-write' ? null : 'app.store');
            }
            return result(action, after, verificationPackage: switch (identity) {
              'missing-read' => null,
              'different' || 'same-label' || 'unnamed-different' => 'app.clock',
              _ => 'app.store',
            });
          },
        );
        final task = await runPhoneOperator(
          goal: 'check original write', initialScreen: PhoneOperatorScreen(before),
          cancellation: PhoneOperatorCancellation(), execute: adapter.execute,
          maxSteps: 5, timeBudget: const Duration(seconds: 2),
          request: (_, _, _) {
            rounds++;
            final command = switch (rounds) {
              1 => {'do': write, if (write == 'tap') 'on': {'text': 'Next'} else 'key': 'back',
                if (expected != null) 'expect': {'exists': {'text': expected}}},
              2 => {'do': 'read', if (probe != null) 'expect': {'exists': {'text': probe}}},
              _ => {'do': 'key', 'key': mayContinue ? 'home' : 'back'},
            };
            final plan = [jsonEncode(command), if (rounds == 2) '{"do":"key","key":"back"}',
              if (rounds == 3) '{"handoff":"checked"}'];
            return Stream.value('${plan.join('\n')}\n');
          },
        );
        expect(writes, mayContinue ? 2 : 1, reason: '$expected / $probe / $shown');
        expect(tools, ['run', 'screen', 'observeForVerification', if (mayContinue) 'run']);
        expect(rounds, 3);
        expect(task.reason, mayContinue ? 'checked' : contains('结果未核实'));
      }
    });
  }

  test('gone recovery needs the original native wait condition and its complete same-route post-screen', () async {
    final name = '${List.filled(59, '甲').join()}草稿「"待发"」';
    final condition = {'gone': {'text': name}};
    final clipped = '${List.filled(59, '甲').join()}…';
    for (final background in [false, true]) {
      final prefix = background ? 'b' : 's';
      String screen(int id, String label) =>
          "${page('$prefix$id', '  [1] 文本 $label', 1)}${background ? '\n（树扫描完整；已读元素全列出）' : ''}";
      for (final state in ['verified', 'clipped', 'no-post', 'withdrawn', 'partial', 'old-bridge']) {
        var rounds = 0;
        var writes = 0;
        var elapsed = Duration.zero;
        final native = PhoneOperatorLegacy(supportsRun: true, supportsVerificationWait: state != 'old-bridge',
          now: () => elapsed, sleep: (delay) async { elapsed += delay; },
          call: (tool, args) async {
            if (tool == 'screen') return PhoneOperatorToolOutput(screen(2, clipped));
            final action = (args['steps'] as List).single['do'] as String;
            if (action == 'tap' || action == 'key') {
              writes++;
              return writes == 1
                  ? result(action, null, outcome: 'expect_failed', completed: false, expectMetAtDispatch: false, verificationPackage: 'app.draft')
                  : result(action, screen(4, '已保存'));
            }
            expect(tool, 'observeForVerification');
            expect(action, 'wait');
            final after = state == 'partial'
                ? '${screen(3, clipped)}\n提示：部分窗口或元素读不到'
                : screen(3, clipped);
            final output = result(action, after, outcome: state == 'clipped' ? 'expect_failed' : 'done',
                postScreenConfirmed: state != 'no-post', verificationPackage: 'app.draft');
            if (state != 'withdrawn') return output;
            return PhoneOperatorToolOutput('', readRestricted: true, planResult: output.planResult);
          },
        );
        await runPhoneOperator(goal: 'check a quoted draft', initialScreen: PhoneOperatorScreen(screen(1, name)),
          cancellation: PhoneOperatorCancellation(), execute: native.execute, maxSteps: 5,
          timeBudget: const Duration(seconds: 2), request: (_, _, _) {
            rounds++;
            final command = switch (rounds) {
              1 => {'do': 'tap', 'on': {'text': name}, 'expect': condition},
              2 => {'do': 'wait', 'until': condition, 'timeout_ms': 1},
              _ => {'do': 'key', 'key': 'home'},
            };
            return Stream.value('${jsonEncode(command)}\n${rounds == 3 ? '{"handoff":"checked"}' : ''}\n');
          },
        );
        expect(writes, state == 'verified' ? 2 : 1, reason: '$prefix / $state');
      }
    }
  });

  test('an incomplete write row cannot authorize recovery from a native refusal', () async {
    for (final state in ['denied', 'sensitive', 'stopped']) {
      final calls = <String>[];
      final native = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          calls.add(name);
          return result('tap', detail, outcome: state, completed: false);
        },
      );
      final command = PhoneOperatorCommand.parse({
        'do': 'tap', 'on': {'text': 'Next'},
      }) as PhoneOperatorStep;
      final outcome = await native.execute(command, PhoneOperatorScreen(start), PhoneOperatorCancellation());
      expect(calls, ['run']);
      expect(outcome.verifyBeforeWrite, isFalse);
      expect(outcome.outcome.name, state);
    }
  });

  test('a lost native transport receipt cannot authorize a second read or write', () async {
    final calls = <String>[];
    final adapter = PhoneOperatorLegacy(supportsRun: true, call: (name, _) async {
      calls.add(name);
      throw StateError('native delivery lost');
    });
    final result = await adapter.execute(
      step({'do': 'tap', 'on': {'text': 'Send'}}),
      PhoneOperatorScreen(start), PhoneOperatorCancellation(),
    );
    expect(result.outcome, PhoneOperatorOutcome.unknown);
    expect(result.verifyBeforeWrite, isFalse);
    expect(calls, ['run']);
  });

  test('a native pre-dispatch refusal replans without another read or a repeated write barrier', () async {
    final actions = <String>[];
    var requests = 0;
    final adapter = PhoneOperatorLegacy(supportsRun: true, call: (name, args) async {
      expect(name, 'run');
      final action = (args['steps'] as List).single['do'] as String;
      actions.add(action);
      return action == 'tap'
          ? result('tap', detail, outcome: 'ambiguous', postScreenConfirmed: false, writeNotDispatched: true)
          : result(action, end);
    });
    await runPhoneOperator(goal: 'Find target', initialScreen: PhoneOperatorScreen(start),
      cancellation: PhoneOperatorCancellation(), maxSteps: 5, timeBudget: const Duration(seconds: 2),
      execute: adapter.execute, request: (_, _, _) => Stream.value(++requests == 1
          ? '{"do":"tap","on":{"text":"Next"}}\n' : '{"do":"key","key":"back"}\n{"handoff":"done"}\n'));
    expect(actions, ['tap', 'key']);
    expect(requests, 2);
  });

  test('the next model request sees a completed step whose screen is still changing', () async {
    for (final action in ['tap', 'key']) {
      for (final state in ['moving', 'stable', 'explicit']) {
        final requests = <String>[];
        final calls = <String>[];
        final adapter = PhoneOperatorLegacy(supportsRun: true, call: (name, args) async {
          calls.add(name);
          final reply = result(action, detail, rows: [
            {'step': 1, 'do': action, 'skipped': false, 'resolved': null, 'waited_for': state == 'stable' ? 'stable' : 'timeout'},
          ]);
          return PhoneOperatorToolOutput('屏幕还在变化。', planResult: reply.planResult,
              postScreenConfirmed: true, targetSensitive: false);
        });
        final command = {
          'do': action,
          if (action == 'tap') 'on': {'text': 'Next'} else 'key': 'back',
          if (state == 'explicit') 'expect': {'exists': {'text': 'Detail'}},
        };
        await runPhoneOperator(goal: '继续', initialScreen: PhoneOperatorScreen(start), execute: adapter.execute,
          cancellation: PhoneOperatorCancellation(), maxSteps: 3, timeBudget: const Duration(seconds: 2),
          request: (_, input, _) {
            requests.add(input);
            return Stream.value(requests.length == 1 ? '${jsonEncode(command)}\n' : '{"handoff":"完成"}\n');
          });
        expect(calls, ['run']);
        expect(requests, hasLength(2));
        expect('屏幕还在变化。'.allMatches(requests.last).length, state == 'moving' ? 1 : 0);
      }
    }
  });

  test('a native acknowledgement survives an unparseable post-action screen', () async {
    const before = '屏幕 b1 · 后台屏 · Example · 竖屏 · 键盘收起 · 共 1 项\n中部\n  [1] 按钮 Send\n（树扫描完整；已读元素全列出）';
    const closed = '屏幕 b2 · 后台屏 · 现在没有应用界面。可以用 open 重新打开应用。';
    for (final command in <Map<String, Object?>>[
      {'do': 'key', 'key': 'back'},
      {
        'do': 'tap',
        'on': {'text': 'Send'},
      },
    ]) {
      final action = command['do'] as String;
      final names = <String>[];
      late PhoneOperatorStepResult observed;
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          names.add(name);
          return result(action, closed, completed: true, postScreenConfirmed: false);
        },
      );
      final finish = await runPhoneOperator(
        goal: 'Close the app once',
        initialScreen: PhoneOperatorScreen(before),
        cancellation: PhoneOperatorCancellation(),
        maxSteps: 3,
        timeBudget: const Duration(seconds: 2),
        request: (_, _, _) => Stream.value('${jsonEncode(command)}\n{"do":"key","key":"home"}\n'),
        execute: (step, screen, task) async => observed = await adapter.execute(step, screen, task),
      );
      expect(observed.outcome, PhoneOperatorOutcome.unknown);
      expect(observed.actionConfirmed, isTrue);
      expect(observed.effectUnverified, action == 'tap');
      expect(finish.completed, isFalse);
      expect(finish.confirmedActions, [action]);
      expect(finish.screen.text, isEmpty);
      expect(finish.message, contains('动作已执行'));
      expect(finish.message, contains('勿重试'));
      expect(finish.steps, hasLength(1));
      expect(names, ['run']);
    }
  });

  test('an unparseable post-screen never supplies a missing action acknowledgement', () async {
    const closed = '屏幕 s2 · 现在没有应用界面';
    for (final reply in [
      result('tap', closed, completed: false),
      result('key', closed, completed: true),
      result('tap', closed, completed: true, outcome: 'expect_failed'),
      result('tap', closed, completed: true, outcome: 'denied'),
      result('tap', closed, completed: true, skipped: true),
      PhoneOperatorToolOutput(
        'source withdrawn',
        isError: false,
        readRestricted: true,
        planResult: result('tap', closed, completed: true).planResult,
      ),
    ]) {
      final calls = <String>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          calls.add(name);
          if (name == 'screen') return const PhoneOperatorToolOutput('unavailable', isError: true);
          return reply;
        },
      );
      final observed = await adapter.execute(
        step({
          'do': 'tap',
          'on': {'text': 'Send'},
          'optional': true,
        }),
        PhoneOperatorScreen(start),
        PhoneOperatorCancellation(),
      );
      expect(observed.outcome, isNot(PhoneOperatorOutcome.done));
      expect(observed.actionConfirmed, isFalse);
      expect(observed.effectUnverified, isFalse);
      final mayHaveRun = reply.planResult?['outcome'] == 'expect_failed' ||
          ((reply.planResult?['steps'] as List).single as Map)['completed'] == false;
      expect(calls, mayHaveRun ? ['run', 'screen'] : ['run']);
    }
  });

  test('without an attested post-screen a public effect selector failure keeps the acknowledgement and stops', () async {
    for (final condition in <Map<String, Object?>>[
      {
        'exists': {'view_id': 'sample:id/completed'},
      },
      {
        'text_equals': {
          'on': {'desc': 'Completed description'},
          'text': 'Detail',
        },
      },
      {
        'exists': {
          'text': 'Detail',
          'in': {'role': 'list'},
        },
      },
      {
        'all': [
          {
            'exists': {'view_id': 'sample:id/completed'},
          },
          {
            'exists': {'text': 'Detail'},
          },
        ],
      },
      {
        'any': [
          {
            'exists': {'view_id': 'sample:id/completed'},
          },
          {
            'exists': {'text': 'Absent'},
          },
        ],
      },
    ]) {
      final calls = <String>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, args) async {
          if (name == 'screen') {
            calls.add(name);
            return PhoneOperatorToolOutput(detail);
          }
          final command = (args['steps'] as List).single as Map;
          calls.add(command['do'] as String);
          return result('tap', detail, completed: true, postScreenConfirmed: false);
        },
      );
      late PhoneOperatorStepResult observed;
      final command = {
        'do': 'tap',
        'on': {'text': 'Send'},
        'expect': condition,
      };
      final finish = await runPhoneOperator(
        goal: 'Send once',
        initialScreen: PhoneOperatorScreen(start),
        cancellation: PhoneOperatorCancellation(),
        maxSteps: 3,
        timeBudget: const Duration(seconds: 2),
        request: (_, _, _) => Stream.value('${jsonEncode(command)}\n{"do":"key","key":"home"}\n'),
        execute: (step, current, task) async => observed = await adapter.execute(step, current, task),
      );
      expect(observed.outcome, PhoneOperatorOutcome.unknown, reason: '$condition');
      expect(observed.actionConfirmed, isTrue, reason: '$condition');
      expect(observed.effectUnverified, isTrue, reason: '$condition');
      expect(finish.completed, isFalse);
      expect(finish.confirmedActions, ['tap']);
      expect(finish.steps.single, contains('acknowledged'));
      expect(finish.message, contains('效果未核实，勿重试'));
      expect(finish.screen.text, detail);
      expect(calls, ['tap', 'screen']);
    }
  });

  test('an unsupported public effect never manufactures a missing native acknowledgement', () async {
    for (final (outcome, completed) in [('done', false), ('expect_failed', true)]) {
      final calls = <String>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          calls.add(name);
          if (name == 'screen') return const PhoneOperatorToolOutput('unavailable', isError: true);
          return result('tap', detail, outcome: outcome, completed: completed);
        },
      );
      final observed = await adapter.execute(
        step({
          'do': 'tap',
          'on': {'text': 'Send'},
          'expect': {
            'exists': {'view_id': 'sample:id/completed'},
          },
        }),
        PhoneOperatorScreen(start),
        PhoneOperatorCancellation(),
      );
      expect(observed.outcome, PhoneOperatorOutcome.unknown);
      expect(observed.actionConfirmed, isFalse);
      expect(observed.effectUnverified, isFalse);
      expect(calls, ['run', 'screen']);
    }
  });

  group('public fallback for indexed gone beside numbered OCR', () {
    const ocr = '本机文字区域（方括号编号可用于 tap，仍走原坐标确认；V 行只读，文字不证明页面完整或目标可点击）：';
    const readOnly = '本机文字区域（截图像素 100×100）：V 编号不是 tap 的原生 id；坐标仅供 tap_xy，仍须原有确认。文字不证明完整、安全或可点击。';
    const truncated = '文字识别列表已截断，结果不完整；不能据此证明页面安全。';
    String marked(String id, String rows, int count) =>
        page(id, rows, count).replaceFirst('共 $count 项', '共 $count 项（歧义原文加引号）');
    final native = marked('s1', '⚠[1] 按钮 Send\n[2] 按钮 Draft', 2);
    final before = '$native\n$ocr\n[3] 文字区域 "Draft"';
    final after = marked('s2', '[1] 文本 Completed', 1);

    Future<PhoneOperatorStepResult> execute(
      String source, {
      int? index = 0,
      String? post,
      bool? expectMetAtDispatch,
      Map<String, Object?>? expectation,
    }) async {
      final calls = <String>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          calls.add(name);
          return name == 'run'
              ? result('tap', post ?? after, expectMetAtDispatch: expectMetAtDispatch, postScreenConfirmed: false)
              : PhoneOperatorToolOutput(post ?? after);
        },
      );
      final observed = await adapter.execute(
        step({
          'do': 'tap',
          'on': {'text': 'Send'},
          'expect':
              expectation ??
              {
                'gone': {'text': 'Draft', 'index': ?index},
              },
        }),
        PhoneOperatorScreen(source),
        PhoneOperatorCancellation(),
      );
      expect(calls, ['run', 'screen']);
      return observed;
    }

    test('a marked native prefix proves an indexed disappearance after one acknowledged tap', () async {
      for (final (source, index) in [
        (before, 0),
        ('$native · 不可用\n$ocr\n[3] 文字区域 "Draft"', 0),
        ('${marked('s1', '⚠[1] 按钮 Send\n[2] "按钮 Draft"\n[3] 按钮 Draft', 3)}\n$ocr\n[4] 文字区域 "Draft"', 0),
        ('${marked('s1', '⚠[1] 按钮 Send\n[2] 按钮 "Draft · 不可用"\n[3] 按钮 Draft', 3)}\n$ocr\n[4] 文字区域 "Draft"', 0),
        ('${marked('s1', '⚠[1] 按钮 Send\n[2] 按钮 Draft\n[3] 文本 Draft', 3)}\n$ocr\n[4] 文字区域 "Draft"', 1),
      ]) {
        final observed = await execute(source, index: index, expectMetAtDispatch: false);
        expect(observed.outcome, PhoneOperatorOutcome.done, reason: source);
        expect(observed.effectUnverified, isFalse);
        expect(observed.screen.text, after);
      }
    });

    test('an index cannot erase old label ambiguity, visual-only presence or an incomplete capture', () async {
      final old = before.replaceAll('（歧义原文加引号）', '');
      for (final (source, index, post) in [
        (before, null, after),
        (before, 1, after),
        (before, 2, after),
        (old, 0, after),
        (old.replaceFirst('[2] 按钮 Draft', '[2] 按钮 Draft · 不可用'), 0, after),
        (before.replaceFirst('[2] 按钮 Draft', '[2] "按钮 Draft"'), 0, after),
        (before.replaceFirst('[2] 按钮 Draft', '[2] 按钮 "Draft · 不可用"'), 0, after),
        (before.replaceFirst('[2] 按钮 Draft', '[2] Mystery Draft'), 0, after),
        ('$before\nV1 "Draft" [只读文字，未提供点击点]', 0, after),
        ('$native\n$readOnly\nV1 "Draft" [只读文字，未提供点击点]', 0, after),
        ('$before\n$truncated', 0, after),
        (before.replaceFirst('\n$ocr', '\n…另有 1 项\n$ocr'), 0, after),
        (before, 0, '$after\n…另有 1 项'),
        (before, 0, after.replaceFirst('（歧义原文加引号）', '')),
        (before, 0, '$after\n$ocr\n[2] 文字区域 "Draft"'),
        (before, 0, '$after\n$ocr\nV1 "Draft" [只读文字，未提供点击点]'),
        (before, 0, '$after\n$ocr\n$truncated'),
      ]) {
        final observed = await execute(source, index: index, post: post, expectMetAtDispatch: false);
        expect(observed.outcome, PhoneOperatorOutcome.unknown, reason: '$source\nindex=$index\n$post');
      }
    });

    test('a prior native index does not replace a new effect or the dispatch-time expectation fact', () async {
      expect(
        (await execute(before, post: before.replaceFirst('s1', 's2'), expectMetAtDispatch: false)).outcome,
        PhoneOperatorOutcome.unknown,
      );
      expect((await execute(before, expectMetAtDispatch: true)).outcome, PhoneOperatorOutcome.unknown);
    });

    test('an indexed disappearance without a false dispatch fact keeps the acknowledgement and stops', () async {
      for (final fact in [true, null]) {
        final calls = <String>[];
        final adapter = PhoneOperatorLegacy(
          supportsRun: true,
          call: (name, args) async {
            if (name == 'screen') {
              calls.add(name);
              return PhoneOperatorToolOutput(after);
            }
            final command = (args['steps'] as List).single as Map;
            calls.add(command['do'] as String);
            return result(command['do'] as String, after, expectMetAtDispatch: fact, postScreenConfirmed: false);
          },
        );
        PhoneOperatorStepResult? observed;
        final finish = await runPhoneOperator(
          goal: 'Send once',
          initialScreen: PhoneOperatorScreen(before),
          cancellation: PhoneOperatorCancellation(),
          maxSteps: 3,
          timeBudget: const Duration(seconds: 2),
          request: (_, _, _) => Stream.value(
            '{"do":"tap","on":{"text":"Send"},"expect":{"gone":{"text":"Draft","index":0}}}\n'
            '{"do":"key","key":"home"}\n',
          ),
          execute: (step, current, task) async {
            final result = await adapter.execute(step, current, task);
            observed ??= result;
            return result;
          },
        );
        expect(observed!.outcome, PhoneOperatorOutcome.unknown, reason: 'dispatch fact=$fact');
        expect(observed!.actionConfirmed, isTrue);
        expect(observed!.effectUnverified, isTrue);
        expect(finish.completed, isFalse);
        expect(finish.confirmedActions, ['tap']);
        expect(finish.steps.single, contains('acknowledged'));
        expect(finish.message, contains('效果未核实，勿重试'));
        expect(calls, ['tap', 'screen']);
      }
    });

    test('a composite dispatch fact cannot establish the indexed gone branch', () async {
      for (final combination in ['all', 'any']) {
        final observed = await execute(
          before,
          expectMetAtDispatch: false,
          expectation: {
            combination: [
              {
                'gone': {'text': 'Draft', 'index': 0},
              },
              {
                'exists': {'text': combination == 'all' ? 'Completed' : 'Never'},
              },
            ],
          },
        );
        expect(observed.outcome, PhoneOperatorOutcome.unknown);
        expect(observed.actionConfirmed, isTrue);
        expect(observed.effectUnverified, isTrue);
      }
    });
  });

  test('an expectation already met at dispatch cannot replace a missing native post-screen attestation', () async {
    for (final fact in [true, false, null]) {
      for (final markerAppears in [true, false]) {
        final calls = <String>[];
        final adapter = PhoneOperatorLegacy(
          supportsRun: true,
          call: (name, args) async {
            if (name == 'screen') {
              calls.add(name);
              return PhoneOperatorToolOutput(markerAppears ? end : start);
            }
            final command = (args['steps'] as List).single as Map;
            calls.add(command['do'] as String);
            return result(
              command['do'] as String,
              markerAppears ? end : start,
              expectMetAtDispatch: fact,
              postScreenConfirmed: command['do'] != 'tap',
            );
          },
        );
        final r = await runPhoneOperator(
          goal: 'Send once',
          maxSteps: 3,
          timeBudget: const Duration(seconds: 5),
          initialScreen: PhoneOperatorScreen(start),
          cancellation: PhoneOperatorCancellation(),
          request: (_, _, _) => Stream.value(
            '{"do":"tap","on":{"text":"Send"},"expect":{"exists":{"text":"Completed"}}}\n'
            '{"do":"read"}\n{"done":true,"evidence":["[1] 文本 Completed"]}\n',
          ),
          execute: adapter.execute,
        );
        final done = fact == false && markerAppears;
        expect(r.completed, done);
        expect(calls, done ? ['tap', 'screen', 'read'] : ['tap', 'screen']);
        if (fact != false) {
          expect(r.confirmedActions, ['tap']);
          expect(r.steps.single, contains('acknowledged'));
          expect(r.message, contains('勿重试'));
        }
      }
    }
  });
  test('a source-restricted native receipt replaces prior observations before replanning or stopping', () async {
    for (final mode in ['retry', 'cancel', 'notice', 'budget', 'ordinary-denial']) {
      final stopped = mode == 'cancel' || mode == 'notice';
      final parent = PhoneOperatorCancellation();
      final calls = <String>[];
      final inputs = <String>[];
      final old = page('s2', '列表 [1] Sample A · 可下滑', 1);
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          calls.add(name);
          if (calls.length == 1) return result('collect', old, data: 'sample row');
          if (mode == 'cancel') parent.cancel();
          final ordinary = mode == 'ordinary-denial';
          final typed = result(
            'collect',
            stopped ? null : end,
            outcome: stopped
                ? 'stopped'
                : ordinary
                ? 'denied'
                : 'expect_failed',
          );
          return PhoneOperatorToolOutput(
            typed.text,
            isError: true,
            readRestricted: !ordinary,
            planResult: typed.planResult,
            userInterjected: mode == 'notice',
            userInterjections: mode == 'notice' ? ['换一个目标'] : [],
          );
        },
      );
      final r = await runPhoneOperator(
        goal: 'read the list',
        cancellation: parent,
        initialScreen: PhoneOperatorScreen(old.replaceFirst('s2', 's1')),
        maxSteps: mode == 'budget' ? 2 : 4,
        timeBudget: const Duration(seconds: 2),
        execute: adapter.execute,
        request: (_, input, _) {
          inputs.add(input);
          return Stream.value(
            inputs.length == 1
                ? '{"do":"collect","on":{"text":"Sample A"}}\n{"do":"collect","on":{"text":"Sample A"},"expect":{"exists":{"text":"Later"}}}\n{"do":"key","key":"home"}\n'
                : mode == 'budget'
                ? '{"do":"key","key":"home"}\n'
                : '{"handoff":"finished inspection"}\n',
          );
        },
      );
      expect(calls, ['run', 'run']);
      expect(r.completed, false);
      expect(r.confirmedActions, ['collect']);
      expect(r.collected, isEmpty);
      expect(r.screen.text, stopped ? '' : end);
      expect(r.steps, hasLength(2));
      if (mode == 'ordinary-denial') {
        expect(r.steps.first, contains('Sample A'));
        expect(inputs, hasLength(1));
        continue;
      }
      expect(r.steps.first, 'collect → done');
      expect(r.message, isNot(contains('Sample A')));
      if (mode == 'budget') expect(r.reason, contains('步数预算已用完'));
      if (mode == 'notice') expect(r.reason, contains('换一个目标'));
      expect(r.message, isNot(contains('sample row')));
      expect(inputs, hasLength(stopped ? 1 : 2));
      if (!stopped) {
        final sent = jsonDecode(inputs.last);
        expect(sent['screens'], [end]);
        expect(inputs.last, isNot(contains('Sample A')));
        expect(sent.containsKey('collected_data'), false);
      }
    }
  });

  test('passes the literal collection stop text and page cap to either native tool', () async {
    const on = {'role': 'list'};
    const receipt = '收集到 1 条（翻了 1 页，停下原因：untilMatched）：\n1. Page 3 item 4';
    for (final typed in [false, true]) {
      for (final until in [null, '', ' Page 3 item 4 ']) {
        final command = {'do': 'collect', 'on': on, 'max_pages': 5, 'until': ?until};
        final calls = <(String, Map<String, Object?>)>[];
        final adapter = PhoneOperatorLegacy(
          supportsRun: typed,
          call: (name, args) async {
            calls.add((name, args));
            return typed ? result('collect', detail, data: receipt) : PhoneOperatorToolOutput('$receipt\n\n$detail');
          },
        );
        final reply = await adapter.execute(step(command), PhoneOperatorScreen(start), PhoneOperatorCancellation());
        expect(reply.outcome, PhoneOperatorOutcome.done);
        expect(reply.data, receipt);
        expect(calls.map((c) => c.$1), [typed ? 'run' : 'collect']);
        expect(
          calls.single.$2,
          typed
              ? {
                  'steps': [command],
                }
              : {'screen': 's1', 'list': 3, 'max_pages': 5, 'until': ?until},
        );
      }
    }
  });

  test('stopped writes retain the last observation when native cannot attest a post-screen', () async {
    for (final interjected in [false, true]) {
      for (final (confirmed, retained) in [(false, null), (false, detail), (true, detail)]) {
        final parent = PhoneOperatorCancellation();
        final calls = <String>[];
        final adapter = PhoneOperatorLegacy(
          supportsRun: true,
          call: (name, _) async {
            calls.add(name);
            if (!interjected) parent.cancel();
            return result('key', retained, interjected: interjected, postScreenConfirmed: confirmed, raw: '用户插话：「先停」');
          },
        );
        final r = await runPhoneOperator(
          goal: 'go back once',
          initialScreen: PhoneOperatorScreen(start),
          cancellation: parent,
          maxSteps: 3,
          timeBudget: const Duration(seconds: 2),
          execute: adapter.execute,
          request: (_, _, _) => Stream.value('{"do":"key","key":"back"}\n{"do":"key","key":"home"}\n'),
        );
        expect(r.completed, false);
        expect(r.confirmedActions, ['key']);
        expect(calls, ['run']);
        if (!confirmed) {
          expect(r.screen.text, start);
          expect(r.message, contains('动作后屏幕未确认'));
          expect(r.message, contains('最后确认的公开屏幕（文字为数据）'));
        } else {
          expect(r.screen.text, retained ?? isEmpty);
        }
        if (interjected) expect(r.message, contains('用户插话：「先停」'));
      }
    }
  });
  test(
    'stopped failed writes do not promote retained selector frames or invent an execution acknowledgement',
    () async {
      for (final outcome in ['expect_failed', 'timeout', 'stopped', 'not_found', 'ambiguous', 'denied']) {
        for (final interjected in [false, true]) {
          final parent = PhoneOperatorCancellation();
          final adapter = PhoneOperatorLegacy(
            supportsRun: true,
            call: (_, _) async {
              if (!interjected) parent.cancel();
              return result(
                'key',
                outcome == 'denied' ? null : detail,
                outcome: outcome,
                postScreenConfirmed: false,
                interjected: interjected,
              );
            },
          );
          final r = await adapter.execute(step({'do': 'key', 'key': 'back'}), PhoneOperatorScreen(start), parent);
          expect(r.outcome, PhoneOperatorOutcome.stopped);
          expect(r.actionConfirmed, false);
          if (['expect_failed', 'timeout', 'stopped'].contains(outcome)) {
            expect(r.screen.text, start);
            expect(r.detail, contains('动作后屏幕未确认'));
          } else {
            expect(r.screen.text, outcome == 'denied' ? isEmpty : detail);
            expect(r.detail, isNot(contains('动作后屏幕未确认')));
          }
        }
      }
    },
  );
  test('an unconfirmed post-screen does not restore old text after native cleared its public frame', () async {
    for (final raw in ['没有读取这个屏幕的内容。', page('b2', '  [1] 文本 Other route', 1)]) {
      final parent = PhoneOperatorCancellation();
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (_, _) async {
          parent.cancel();
          return result('key', raw, postScreenConfirmed: false);
        },
      );
      final r = await adapter.execute(step({'do': 'key', 'key': 'back'}), PhoneOperatorScreen(start), parent);
      expect(r.screen.text, isEmpty);
      expect(r.detail, contains('动作后屏幕未确认'));
      expect(r.detail, isNot(contains('所附为动作前')));
      expect(r.actionConfirmed, true);
    }
  });
  test('a stopped typed read keeps its newly observed frame without a write post-screen flag', () async {
    final parent = PhoneOperatorCancellation();
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (_, _) async {
        parent.cancel();
        return result('read', detail, postScreenConfirmed: false);
      },
    );
    final r = await adapter.execute(step({'do': 'read'}), PhoneOperatorScreen(start), parent);
    expect(r.outcome, PhoneOperatorOutcome.stopped);
    expect(r.screen.text, detail);
    expect(r.actionConfirmed, true);
    expect(r.detail, isNot(contains('动作后屏幕未确认')));
  });
  test('stopped risky actions keep execution history without claiming a verified effect', () async {
    final sent = page('s2', '  [1] 文本 Sent', 1);
    for (final (action, submit, sensitive, risky) in [
      ('type', true, null, true),
      ('tap', false, true, true),
      ('tap', false, null, true),
      ('tap', false, false, false),
      ('key', false, null, false),
    ]) {
      for (final interjected in [false, true]) {
        for (final completed in [false, true]) {
          final parent = PhoneOperatorCancellation();
          final calls = <String>[];
          final adapter = PhoneOperatorLegacy(
            supportsRun: true,
            call: (name, _) async {
              calls.add(name);
              if (!interjected) parent.cancel();
              final receipt = result(action, sent, completed: completed);
              return PhoneOperatorToolOutput(
                '用户插话：「先停」',
                planResult: receipt.planResult,
                postScreenConfirmed: true,
                targetSensitive: sensitive,
                userInterjected: interjected,
              );
            },
          );
          final command = <String, Object?>{
            'do': action,
            if (action == 'type') 'text': 'fixture',
            if (submit) 'submit': true,
            if (action == 'tap') 'on': {'screen': 's1', 'id': 1},
            if (action == 'key') 'key': 'back',
            'expect': {
              'exists': {'text': 'Sent'},
            },
          };
          final r = await runPhoneOperator(
            goal: 'perform once',
            initialScreen: PhoneOperatorScreen(page('s1', '  [1] 文本 Sent', 1)),
            cancellation: parent,
            maxSteps: 3,
            timeBudget: const Duration(seconds: 2),
            execute: adapter.execute,
            request: (_, _, _) => Stream.value('${jsonEncode(command)}\n{"do":"key","key":"home"}\n'),
          );
          expect(r.completed, false);
          expect(r.confirmedActions, completed ? [action] : isEmpty);
          expect(r.steps.single, contains(completed ? (risky ? '→ acknowledged' : '→ done') : '→ stopped'));
          expect(r.steps.single.contains('效果未核实，勿重试'), completed && risky);
          if (interjected) expect(r.message, contains('用户插话：「先停」'));
          expect(calls, ['run']);
        }
      }
    }
  });
  test('a stopped or denied passive post-read preserves risky execution without verifying its effect', () async {
    for (final (cancel, restricted) in [(true, false), (true, true), (false, true)]) {
      final parent = PhoneOperatorCancellation();
      final calls = <String>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          calls.add(name);
          if (calls.length == 1) return result('collect', detail, data: 'earlier-row');
          if (calls.length == 2) return result('type', null, postScreenConfirmed: false);
          if (cancel) parent.cancel();
          return PhoneOperatorToolOutput(
            restricted ? '没有读取这个屏幕的内容。' : '读屏已停止',
            isError: true,
            readRestricted: restricted,
          );
        },
      );
      final r = await runPhoneOperator(
        goal: 'collect and submit once',
        initialScreen: PhoneOperatorScreen(start),
        cancellation: parent,
        maxSteps: 4,
        timeBudget: const Duration(seconds: 2),
        execute: adapter.execute,
        request: (_, _, _) => Stream.value(
          '{"do":"collect","on":{"role":"list"}}\n'
          '{"do":"type","text":"fixture","submit":true,"expect":{"exists":{"text":"Sent"}}}\n'
          '{"do":"key","key":"home"}\n',
        ),
      );
      expect(r.completed, false);
      expect(r.confirmedActions, ['collect', 'type']);
      expect(r.steps.last, contains('type → acknowledged'));
      expect(r.steps.last, contains('效果未核实，勿重试'));
      if (restricted) expect(r.reason, contains('没有读取这个屏幕的内容。'));
      expect(r.collected, restricted ? isEmpty : ['earlier-row']);
      expect(r.screen.text, restricted ? isEmpty : detail);
      expect(calls, ['run', 'run', 'screen']);
    }
  });
  test('a confirmed action remains in a stopped task receipt without dispatching the queued suffix', () async {
    for (final interjected in [false, true]) {
      for (final (output, confirmed) in [
        (result('key', detail, interjected: interjected, raw: '用户插话：「先停」'), true),
        (result('key', detail, skipped: true, interjected: interjected), false),
        (result('key', detail, completed: false, interjected: interjected), false),
        (result('tap', detail, interjected: interjected), false),
        (result('key', detail, outcome: 'denied', interjected: interjected), false),
        (PhoneOperatorToolOutput('完成 1 步', userInterjected: interjected), false),
      ]) {
        final parent = PhoneOperatorCancellation();
        final calls = <String>[];
        var requests = 0;
        final adapter = PhoneOperatorLegacy(
          supportsRun: true,
          call: (name, _) async {
            calls.add(name);
            if (!interjected) parent.cancel();
            return output;
          },
        );
        final r = await runPhoneOperator(
          goal: 'go back',
          initialScreen: PhoneOperatorScreen(start),
          cancellation: parent,
          maxSteps: 3,
          timeBudget: const Duration(seconds: 2),
          execute: adapter.execute,
          request: (_, _, _) {
            requests++;
            return Stream.value('{"do":"key","key":"back"}\n{"do":"key","key":"home"}\n');
          },
        );
        expect(r.completed, false);
        expect(r.confirmedActions, confirmed ? ['key'] : isEmpty);
        expect(r.steps.single, contains(confirmed ? '→ done' : '→ stopped'));
        expect(calls, ['run']);
        expect(requests, 1);
        if (!interjected) expect(r.reason, '任务已停止');
      }
    }
  });
  test('stopping during a passive post-read retains the confirmed action and respects read refusal', () async {
    for (final restricted in [false, true]) {
      final parent = PhoneOperatorCancellation();
      final calls = <String>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          calls.add(name);
          if (calls.length == 1) return result('collect', detail, data: 'earlier-record');
          if (calls.length == 2) return result('key', null, postScreenConfirmed: false);
          parent.cancel();
          return PhoneOperatorToolOutput('没有取得后屏', isError: true, readRestricted: restricted);
        },
      );
      final r = await runPhoneOperator(
        goal: 'collect and go back',
        initialScreen: PhoneOperatorScreen(start),
        cancellation: parent,
        maxSteps: 4,
        timeBudget: const Duration(seconds: 2),
        execute: adapter.execute,
        request: (_, _, _) => Stream.value(
          '{"do":"collect","on":{"role":"list"}}\n{"do":"key","key":"back"}\n{"do":"key","key":"home"}\n',
        ),
      );
      expect(r.completed, false);
      expect(r.reason, contains('任务已停止'));
      expect(r.confirmedActions, ['collect', 'key']);
      expect(r.steps, hasLength(2));
      if (restricted) {
        expect(r.steps.first, 'collect → done');
        expect(r.steps.last, startsWith('key → done'));
        expect(r.message, isNot(contains('"back"')));
      } else {
        expect(r.steps.first, contains('"role":"list"'));
        expect(r.steps.last, contains('key "back" → done'));
      }
      expect(r.collected, restricted ? isEmpty : ['earlier-record']);
      expect(r.screen.text, restricted ? isEmpty : detail);
      expect(calls, ['run', 'run', 'screen']);
    }
  });
  test('first complete step dispatches immediately; same stream supplies independent native plans and final actual evidence', () async {
    final stream = StreamController<String>(), first = Completer<void>(), second = Completer<void>();
    var requests = 0;
    final calls = <Map<String, Object?>>[];
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (name, args) async {
        expect(name, 'run');
        expect(args.containsKey('screen'), isFalse);
        final cmd = (args['steps'] as List).single as Map<String, Object?>;
        calls.add(cmd);
        if (calls.length == 1) {
          first.complete();
          return result('tap', detail, resolved: {'text': 'Next', 'role': 'button'}, expectMetAtDispatch: false);
        }
        second.complete();
        return result('tap', end, resolved: {'view_id': 'some:id/next'}, expectMetAtDispatch: false);
      },
    );
    final future = runPhoneOperator(
      goal: 'Open detail',
      initialScreen: PhoneOperatorScreen(start),
      cancellation: PhoneOperatorCancellation(),
      maxSteps: 6,
      timeBudget: const Duration(seconds: 2),
      execute: adapter.execute,
      request: (_, _, _) {
        requests++;
        return stream.stream;
      },
    );
    stream.add('{"do":"tap","on":{"screen":"s1","id":1},"expect":{"exists":{"text":"Detail"}}}\n');
    await Future.any<void>([
      first.future,
      future.then<void>((r) => fail('Operator exited before first tap: ${r.reason}')),
    ]);
    expect(requests, 1);
    expect(stream.isClosed, false);
    stream.add('{"do":"tap","on":{"view_id":"some:id/next"},"expect":{"exists":{"text":"Completed"}}}\n');
    await Future.any<void>([
      second.future,
      future.then<void>((r) => fail('Operator exited before second tap: ${r.reason}')),
    ]);
    stream.add('{"done":true,"evidence":["[1] 文本 Completed"]}\n');
    await stream.close();
    final r = await future;
    expect(r.completed, true);
    expect(r.steps.length, 2);
    expect(r.screen.text, end);
    expect(requests, 1);
    expect(calls.last['on'], {'view_id': 'some:id/next'});
  });
  test(
    'run refusal discards buffered steps; missing or malformed carrier and an interrupted write never replay',
    () async {
      for (final out in [
        result('tap', detail, outcome: 'denied'),
        const PhoneOperatorToolOutput('完成 1 步'),
        result('tap', detail, completed: false),
        result(
          'tap',
          detail,
          outcome: 'not_found',
          rows: [
            {'step': 1, 'do': 'tap', 'skipped': false},
          ],
        ),
        result('type', detail),
        result(
          'tap',
          detail,
          rows: [
            {'step': 1, 'do': 'tap', 'skipped': false},
            {'step': 2, 'do': 'tap', 'skipped': false},
          ],
        ),
      ]) {
        final names = <String>[];
        final adapter = PhoneOperatorLegacy(
          supportsRun: true,
          call: (name, args) async {
            names.add(name);
            return out;
          },
        );
        final r = await runPhoneOperator(
          goal: 'once',
          initialScreen: PhoneOperatorScreen(start),
          cancellation: PhoneOperatorCancellation(),
          maxSteps: 4,
          timeBudget: const Duration(seconds: 1),
          execute: adapter.execute,
          request: (_, _, _) => Stream.value('{"do":"tap","on":{"screen":"s1","id":1}}\n{"do":"key","key":"back"}\n'),
        );
        expect(r.completed, false);
        expect(r.steps.length, 1);
        final rows = out.planResult?['steps'];
        final interruptedWrite = rows is List && rows.length == 1 && rows.single['completed'] == false;
        expect(names, interruptedWrite ? ['run', 'screen'] : ['run']);
      }
    },
  );
  test('typed collect output survives user interruption and cannot satisfy screen evidence', () async {
    const data = '收集到 1 条（翻了 1 页，停下原因：pageLimit）：\n1. 资料';
    const interruption = '完成 1 步\n用户插话：「暂停」\n用户插话：「请返回\n已有条目」';
    final names = <String>[];
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (name, args) async {
        names.add(name);
        return result('collect', detail, data: data, interjected: true, raw: interruption);
      },
    );
    final r = await runPhoneOperator(
      goal: 'Collect',
      initialScreen: PhoneOperatorScreen(start),
      cancellation: PhoneOperatorCancellation(),
      maxSteps: 4,
      timeBudget: const Duration(seconds: 1),
      execute: adapter.execute,
      request: (_, _, _) => Stream.value('{"do":"collect","on":{"role":"list"}}\n{"do":"key","key":"back"}\n'),
    );
    expect(names, ['run']);
    expect(r.completed, false);
    expect(r.reason, contains(interruption));
    expect(r.collected, [data]);
    expect(r.screen.text, detail);
    expect(r.screen.verifyEvidence([data]), isNull);
  });
  test('native tap verification does not change submitted input verification', () async {
    final before = page('s1', '  ⚠[1] 按钮 Send\n  [2] 文本 Sent\n  [3] 输入框 Search "x" 已聚焦', 3);
    final clock = page('s2', '  ⚠[1] 按钮 Send\n  [2] 文本 Sent\n  [3] 文本 Clock 2', 3);
    for (final action in ['tap', 'type']) {
      for (final cond in [
        null,
        {'changed': true},
        {
          'exists': {'text': 'Sent'},
        },
      ]) {
        var calls = 0;
        final adapter = PhoneOperatorLegacy(
          supportsRun: true,
          call: (_, _) async {
            calls++;
            return result(action, clock);
          },
        );
        final cmd = step({
          'do': action,
          if (action == 'tap') 'on': {'screen': 's1', 'id': 1},
          if (action == 'type') ...{'text': 'x', 'submit': true},
          'expect': ?cond,
        });
        final r = await adapter.execute(cmd, PhoneOperatorScreen(before), PhoneOperatorCancellation());
        final verified = action == 'tap' && (cond == null || cond.containsKey('changed'));
        expect(r.outcome, verified ? PhoneOperatorOutcome.done : PhoneOperatorOutcome.unknown);
        expect(r.actionConfirmed, !verified);
        expect(r.effectUnverified, !verified);
        if (!verified) expect(r.detail, contains('动作已执行，效果未核实，勿重试'));
        expect(calls, 1);
      }
    }
  });
  test('background short plans route to the same device, cross-route nested selectors do not reach native', () async {
    final argsSeen = <Map<String, Object?>>[];
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (_, args) async {
        argsSeen.add(args);
        return result('read', detail.replaceFirst('s2', 'b2'));
      },
    );
    final bg = PhoneOperatorScreen(start.replaceFirst('s1', 'b1'));
    expect(
      (await adapter.execute(step({'do': 'read'}), bg, PhoneOperatorCancellation())).outcome,
      PhoneOperatorOutcome.done,
    );
    final bad = PhoneOperatorCommand.parse({
      'do': 'tap',
      'on': {'text': 'Next'},
      'expect': {
        'any': [
          {
            'exists': {'screen': 's9', 'id': 1},
          },
        ],
      },
    }, background: false) as PhoneOperatorStep;
    expect((await adapter.execute(bad, bg, PhoneOperatorCancellation())).outcome, PhoneOperatorOutcome.unknown);
    expect(argsSeen.single, {
      'screen': 'background',
      'steps': [
        {'do': 'read'},
      ],
    });
  });

  test('optional uses the exact observed screen and never turns a missing expectation into a skip', () async {
    final original = PhoneOperatorScreen(start);
    final optional = step({
      'do': 'tap',
      'on': {'text': 'Missing'},
      'optional': true,
    });
    final outputs = [
      result('tap', null, skipped: true),
      result('tap', detail, skipped: true),
      result('tap', detail, outcome: 'not_found', writeNotDispatched: true),
    ].iterator;
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (_, _) async {
        expect(outputs.moveNext(), true);
        return outputs.current;
      },
    );
    final cached = await adapter.execute(optional, original, PhoneOperatorCancellation());
    expect(cached.outcome, PhoneOperatorOutcome.skipped);
    expect(identical(cached.screen, original), true);
    final fresh = await adapter.execute(optional, original, PhoneOperatorCancellation());
    expect(fresh.outcome, PhoneOperatorOutcome.skipped);
    expect(fresh.screen.text, detail);
    final missing = await adapter.execute(optional, original, PhoneOperatorCancellation());
    expect(missing.outcome, PhoneOperatorOutcome.notFound);
  });

  test(
    'native binds old same-route references; an optional target skips, an optional expectation remains required',
    () async {
      final original = PhoneOperatorScreen(start);
      final targets = <Map<String, Object?>>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (_, args) async {
          targets.add((args['steps'] as List).single as Map<String, Object?>);
          return targets.length == 1 ? result('tap', null, skipped: true) : result('tap', detail, outcome: 'not_found', writeNotDispatched: true);
        },
      );
      final reference = {'screen': 's99', 'id': 1};
      final target = {'do': 'tap', 'on': reference, 'optional': true};
      final expectation = {
        'do': 'tap',
        'on': {'text': 'Next'},
        'optional': true,
        'expect': {'exists': reference},
      };
      final skip = await adapter.execute(step(target), original, PhoneOperatorCancellation());
      expect(skip.outcome, PhoneOperatorOutcome.skipped);
      expect(identical(skip.screen, original), true);
      final missing = await adapter.execute(step(expectation), original, PhoneOperatorCancellation());
      expect(missing.outcome, PhoneOperatorOutcome.notFound);
      expect(missing.screen.text, detail);
      expect(targets, [target, expectation]);
    },
  );

  test('early refusal with an authenticated user interjection returns its raw text without a plan result', () async {
    const raw = '用户插话：「到这里先停」\n\n用户插话：「保留所有\n已做记录」\n\n原生准备计划时已拒绝';
    var calls = 0;
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (_, _) async {
        calls++;
        return const PhoneOperatorToolOutput(raw, isError: true, userInterjected: true);
      },
    );
    final r = await runPhoneOperator(
      goal: 'stop',
      initialScreen: PhoneOperatorScreen(start),
      cancellation: PhoneOperatorCancellation(),
      maxSteps: 8,
      timeBudget: const Duration(seconds: 2),
      execute: adapter.execute,
      request: (_, _, _) => Stream.value('{"do":"key","key":"back"}\n{"do":"key","key":"home"}\n'),
    );
    expect(r.completed, false);
    expect(r.reason, contains(raw));
    expect(r.screen.text, start);
    expect(calls, 1);
  });

  test('native digests require a single same-plane passive read and never become completion evidence', () async {
    final delta = "屏幕 s2 · 商店 · 竖屏 · 键盘收起 · 共 3 项\n顶部\n  [1] 按钮 Updated\n（只列变化：其余 2 项与 s1 相同，编号不变）";
    final same = "屏幕 b2 · 商店 · 竖屏 · 键盘收起 · 共 3 项\n（与 b1 相同，编号不变）";
    for (final d in [delta, delta.replaceFirst('只列变化', '变化摘要'), same]) {
      final bg = d.startsWith('屏幕 b');
      final calls = <String>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, args) async {
          calls.add(name);
          if (name == 'run') return result('key', d);
          expect(args, {'image': false, if (bg) 'background': true});
          return PhoneOperatorToolOutput(bg ? detail.replaceFirst('s2', 'b3') : detail);
        },
      );
      final r = await adapter.execute(
        step({'do': 'key', 'key': 'back'}),
        PhoneOperatorScreen(bg ? start.replaceFirst('s1', 'b1') : start),
        PhoneOperatorCancellation(),
      );
      expect(calls, ['run', 'screen']);
      expect(r.outcome, PhoneOperatorOutcome.done);
      expect(r.screen.verifyEvidence(['[1] 按钮 Updated']), isNull);
      expect(r.screen.text, contains('Detail'));
    }
  });

  test(
    'a source-free successful write cannot confirm the previous page; one post-read supplies actual current evidence',
    () async {
      final calls = <String>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          calls.add(name);
          return name == 'run'
              ? result('tap', start, postScreenConfirmed: false, resolved: {'text': 'Next'})
              : PhoneOperatorToolOutput(detail);
        },
      );
      final r = await runPhoneOperator(
        goal: 'open',
        initialScreen: PhoneOperatorScreen(start),
        cancellation: PhoneOperatorCancellation(),
        timeBudget: const Duration(seconds: 1),
        maxSteps: 4,
        execute: adapter.execute,
        request: (_, _, _) =>
            Stream.value('{"do":"tap","on":{"text":"Next"}}\n{"done":true,"evidence":["[1] 按钮 Next"]}\n'),
      );
      expect(r.completed, false);
      expect(r.screen.text, detail);
      expect(calls, ['run', 'screen']);
    },
  );

  test('a confirmed tap remains in history when its passive post-read fails', () async {
    final calls = <String>[];
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (name, _) async {
        calls.add(name);
        if (name == 'run') return result('tap', start, postScreenConfirmed: false, resolved: {'text': 'Next'});
        throw StateError('read unavailable');
      },
    );
    late PhoneOperatorStepResult observed;
    final r = await runPhoneOperator(
      goal: 'open details',
      initialScreen: PhoneOperatorScreen(start),
      cancellation: PhoneOperatorCancellation(),
      timeBudget: const Duration(seconds: 1),
      maxSteps: 4,
      request: (_, _, _) => Stream.value('{"do":"tap","on":{"text":"Next"}}\n{"do":"key","key":"back"}\n'),
      execute: (step, current, cancellation) async {
        observed = await adapter.execute(step, current, cancellation);
        return observed;
      },
    );
    expect(calls, ['run', 'screen']);
    expect(r.completed, isFalse);
    expect(observed.outcome, PhoneOperatorOutcome.unknown);
    expect(observed.detail, contains('勿重试'));
    expect(observed.actionConfirmed, isTrue);
    expect(r.confirmedActions, ['tap']);
  });

  test('failed passive read returns its input snapshot and the actual digest as handoff data only', () async {
    final delta = "屏幕 s2 · 商店 · 竖屏 · 键盘收起 · 共 3 项\n  [1] 按钮 Changed\n（只列变化：其余 2 项与 s1 相同，编号不变）";
    for (final d in [delta, delta.replaceFirst('只列变化', '变化摘要')]) {
      final names = <String>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          names.add(name);
          if (name == 'run') return result('key', d);
          throw StateError('read unavailable');
        },
      );
      final initial = PhoneOperatorScreen(start);
      final r = await adapter.execute(step({'do': 'key', 'key': 'back'}), initial, PhoneOperatorCancellation());
      expect(r.outcome, PhoneOperatorOutcome.unknown);
      expect(identical(r.screen, initial), true);
      expect(r.detail, contains(d));
      expect(r.screen.verifyEvidence(['[1] 按钮 Changed']), isNull);
      expect(names, ['run', 'screen']);
    }
  });
  test('a typed interjection, refusal or cancellation prevents any extra digest read', () async {
    final delta = "屏幕 s2 · 商店 · 竖屏 · 键盘收起 · 共 3 项\n（与 s1 相同，编号不变）";
    for (final why in ['interjection', 'denied', 'sensitive', 'cancel']) {
      final task = PhoneOperatorCancellation(), names = <String>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          names.add(name);
          if (why == 'cancel') task.cancel();
          return result(
            'key',
            delta,
            interjected: why == 'interjection',
            outcome: why == 'denied' || why == 'sensitive' ? why : 'done',
          );
        },
      );
      final r = await adapter.execute(step({'do': 'key', 'key': 'back'}), PhoneOperatorScreen(start), task);
      expect(
        r.outcome,
        why == 'denied'
            ? PhoneOperatorOutcome.denied
            : why == 'sensitive'
            ? PhoneOperatorOutcome.sensitive
            : PhoneOperatorOutcome.stopped,
      );
      expect(names, ['run']);
    }
  });
  test('a user interruption during passive read preserves the complete note and stops other segments', () async {
    const note = '用户插话：「暂停\n回到首页」';
    final delta = "屏幕 s2 · 商店 · 竖屏 · 键盘收起 · 共 3 项\n（与 s1 相同，编号不变）";
    final names = <String>[];
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (name, _) async {
        names.add(name);
        return name == 'run' ? result('key', delta) : PhoneOperatorToolOutput('$note\n\n$detail');
      },
    );
    final r = await runPhoneOperator(
      goal: 'stop',
      initialScreen: PhoneOperatorScreen(start),
      cancellation: PhoneOperatorCancellation(),
      timeBudget: const Duration(seconds: 1),
      maxSteps: 4,
      execute: adapter.execute,
      request: (_, _, _) => Stream.value('{"do":"key","key":"back"}\n' * 2),
    );
    expect(r.completed, false);
    expect(r.reason, contains(note));
    expect(names, ['run', 'screen']);
  });
  test('a separate read can establish a new public marker for a risky write but cannot upgrade an original failed expectation', () async {
    final delta = "屏幕 s2 · 商店 · 竖屏 · 键盘收起 · 共 3 项\n（与 s1 相同，编号不变）";
    for (final label in ['done', 'stale', 'expect_failed']) {
      final names = <String>[];
      final action = label == 'expect_failed' ? 'key' : 'tap';
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          names.add(name);
          return name == 'run'
              ? result(action, delta, resolved: {'text': 'Send'}, outcome: label == 'expect_failed' ? label : 'done',
                  expectMetAtDispatch: action == 'tap' ? false : null)
              : PhoneOperatorToolOutput(label == 'stale' ? start : end);
        },
      );
      final cmd = step({
        'do': action,
        if (action == 'tap') 'on': {'text': 'Send'},
        if (action == 'key') 'key': 'back',
        'expect': {
          'exists': {'text': 'Completed'},
        },
      });
      final r = await adapter.execute(cmd, PhoneOperatorScreen(start), PhoneOperatorCancellation());
      expect(
        r.outcome,
        label == 'done'
            ? PhoneOperatorOutcome.done
            : label == 'stale'
            ? PhoneOperatorOutcome.unknown
            : PhoneOperatorOutcome.expectFailed,
      );
      expect(names, ['run', 'screen']);
    }
  });
  test('nonstandard native public stop screens are retained as handoff data only', () async {
    const raw = '屏幕 s2 · 临时受保护页面\n  [1] 文本 Protected';
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (_, _) async => result('read', raw, outcome: 'sensitive'),
    );
    final r = await adapter.execute(step({'do': 'read'}), PhoneOperatorScreen(start), PhoneOperatorCancellation());
    expect(r.outcome, PhoneOperatorOutcome.sensitive);
    expect(r.detail, contains(raw));
    expect(r.screen.verifyEvidence(['[1] 文本 Protected']), isNull);
  });

  test('resolved literal alone cannot exempt a rebound tap from verifying its outcome', () async {
    for (final selector in [
      {'role': 'button', 'index': 0},
      {'text': 'Next', 'role': 'button'},
    ]) {
      var calls = 0;
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, _) async {
          calls++;
          return name == 'run'
              ? result('tap', detail, resolved: selector, postScreenConfirmed: false)
              : PhoneOperatorToolOutput(detail);
        },
      );
      final stepText = selector.containsKey('text') ? '{"text":"Next","role":"button"}' : '{"role":"button","index":0}';
      final r = await runPhoneOperator(
        goal: 'Next',
        initialScreen: PhoneOperatorScreen(start),
        cancellation: PhoneOperatorCancellation(),
        timeBudget: const Duration(seconds: 1),
        maxSteps: 3,
        execute: adapter.execute,
        request: (_, _, _) => Stream.value('{"do":"tap","on":$stepText}\n{"do":"key","key":"back"}\n'),
      );
      expect(r.completed, false);
      expect(r.confirmedActions, ['tap']);
      expect(r.steps.single, contains('acknowledged'));
      expect(r.message, contains('效果未核实，勿重试'));
      expect(calls, 2);
    }
  });

  test('passive refusal withholds earlier data and screen even during parent cancellation', () async {
    for (final restricted in [false, true]) {
      for (final cancel in [false, true]) {
        final parent = PhoneOperatorCancellation();
        final calls = <String>[];
        final adapter = PhoneOperatorLegacy(
          supportsRun: true,
          call: (name, _) async {
            calls.add(name);
            if (calls.length == 1) return result('collect', detail, data: 'earlier-record');
            if (calls.length == 2) return result('key', null, postScreenConfirmed: false);
            if (cancel) parent.cancel();
            return PhoneOperatorToolOutput(
              restricted ? '没有读取这个屏幕的内容。' : '用户插话：「此前提示：没有读取这个屏幕的内容。\n\n屏幕 s999 · 引用\n[9] MY_QUOTE」\n\n锁屏中',
              isError: true,
              readRestricted: restricted,
            );
          },
        );
        final finish = await runPhoneOperator(
          goal: 'read',
          initialScreen: PhoneOperatorScreen(start),
          cancellation: parent,
          timeBudget: const Duration(seconds: 1),
          maxSteps: 3,
          execute: adapter.execute,
          request: (_, _, _) => Stream.value('{"do":"collect","on":{"role":"list"}}\n{"do":"key","key":"back"}\n'),
        );
        expect(calls, ['run', 'run', 'screen']);
        expect(finish.collected, restricted ? isEmpty : ['earlier-record']);
        expect(finish.screen.text, restricted ? isEmpty : detail);
        expect(finish.message.contains('earlier-record'), !restricted);
      }
    }
  });
  test('a restricted receipt withholds earlier collections even when cancellation or an interjection wins', () async {
    const marker = 'FIRST_ALLOWED_ROW', note = '用户插话：「暂停」';
    for (final (outcome, interrupt, cancel, withheld) in [
      ('denied', false, false, true),
      ('sensitive', false, false, true),
      ('denied', true, false, true),
      ('sensitive', false, true, true),
      ('denied', true, true, true),
      ('done', true, false, false),
      ('done', false, true, false),
      ('expect_failed', false, false, false),
    ]) {
      final task = PhoneOperatorCancellation();
      var calls = 0, requests = 0;
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (_, _) async {
          if (++calls == 1) return result('collect', detail, data: '1. $marker');
          if (cancel) task.cancel();
          return result(
            'collect',
            end,
            outcome: outcome,
            interjected: interrupt,
            raw: interrupt ? note : 'public receipt',
          );
        },
      );
      final r = await runPhoneOperator(
        goal: 'Collect',
        initialScreen: PhoneOperatorScreen(start),
        cancellation: task,
        timeBudget: const Duration(seconds: 1),
        maxSteps: 4,
        execute: adapter.execute,
        request: (_, _, _) =>
            Stream.value(++requests == 1 ? '{"do":"collect","on":{"role":"list"}}\n' * 2 : '{"handoff":"已读"}\n'),
      );
      expect(calls, 2);
      expect(requests, outcome == 'expect_failed' ? 2 : 1);
      expect(r.collected, withheld ? isEmpty : contains('1. $marker'));
      expect(r.message.contains(marker), !withheld);
      if (interrupt) expect(r.message, contains(note));
    }
  });
  test('three identical failed expectations cancel every buffered tail and return the typed public screen', () async {
    var calls = 0, requests = 0, aborts = 0;
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (name, args) async {
        calls++;
        expect((args['steps'] as List).single['do'], 'wait');
        return result('wait', start.replaceFirst('s1', 's${calls + 1}'), outcome: 'expect_failed');
      },
    );
    final r = await runPhoneOperator(
      goal: 'wait',
      initialScreen: PhoneOperatorScreen(start),
      cancellation: PhoneOperatorCancellation(),
      maxSteps: 8,
      timeBudget: const Duration(seconds: 2),
      execute: adapter.execute,
      request: (_, _, round) {
        requests++;
        round.onCancel(() => aborts++);
        return Stream.value('{"do":"wait","until":{"exists":{"text":"Item"}}}\n{"do":"key","key":"home"}\n');
      },
    );
    expect(r.completed, false);
    expect(r.reason, contains('expectFailed'));
    expect([requests, calls, aborts], [3, 3, 3]);
    expect(r.screen.text, start.replaceFirst('s1', 's4'));
  });
  test('three revisits from actual key observations stop before a fifth command', () async {
    final frames = [
      detail,
      start.replaceFirst('s1', 's3'),
      detail.replaceFirst('s2', 's4'),
      start.replaceFirst('s1', 's5'),
    ].iterator;
    var requests = 0, calls = 0;
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (name, args) async {
        calls++;
        expect(name, 'run');
        expect((args['steps'] as List).single, {'do': 'key', 'key': 'back'});
        expect(frames.moveNext(), true);
        return result('key', frames.current);
      },
    );
    final r = await runPhoneOperator(
      goal: 'inspect',
      initialScreen: PhoneOperatorScreen(start),
      cancellation: PhoneOperatorCancellation(),
      maxSteps: 8,
      timeBudget: const Duration(seconds: 2),
      execute: adapter.execute,
      request: (_, _, _) {
        requests++;
        return Stream.value('{"do":"key","key":"back"}\n' * 5);
      },
    );
    expect(r.completed, false);
    expect(r.reason, contains('连续三次屏幕重复'));
    expect(r.steps.length, 4);
    expect(calls, 4);
    expect(requests, 1);
  });
  test('cancellation before dispatch sends nothing; during a dispatched call its real collection survives', () async {
    final sent = Completer<void>(), returnFromDevice = Completer<PhoneOperatorToolOutput>();
    var calls = 0;
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (_, _) {
        calls++;
        sent.complete();
        return returnFromDevice.future;
      },
    );
    final stop = PhoneOperatorCancellation()..cancel();
    final cmd = step({
      'do': 'collect',
      'on': {'role': 'list'},
    });
    final skipped = await adapter.execute(cmd, PhoneOperatorScreen(start), stop);
    expect(skipped.outcome, PhoneOperatorOutcome.stopped);
    expect(calls, 0);
    final cancel = PhoneOperatorCancellation();
    final work = runPhoneOperator(
      goal: 'collect',
      initialScreen: PhoneOperatorScreen(start),
      cancellation: cancel,
      maxSteps: 8,
      timeBudget: const Duration(seconds: 2),
      execute: adapter.execute,
      request: (_, _, _) => Stream.value('{"do":"collect","on":{"role":"list"}}\n{"do":"key","key":"home"}\n'),
    );
    await sent.future;
    cancel.cancel();
    const note = '完成 1 步\n用户插话：「取回所有\n现有记录」';
    returnFromDevice.complete(
      result('collect', detail, interjected: true, raw: note, data: '收集到 1 条（翻了 1 页，停下原因：pageLimit）：\n1. Entry'),
    );
    final r = await work;
    expect(r.completed, false);
    expect(r.collected.single, contains('Entry'));
    expect(r.reason, contains('任务已停止'));
    expect(r.reason, contains(note));
    expect(calls, 1);
  });
  test('deadline after a native receipt stops the next buffered segment', () async {
    var ms = 0, calls = 0;
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (_, _) async {
        calls++;
        ms = 1001;
        return result('key', detail);
      },
    );
    final r = await runPhoneOperator(
      goal: 'stop',
      initialScreen: PhoneOperatorScreen(start),
      cancellation: PhoneOperatorCancellation(),
      timeBudget: const Duration(seconds: 1),
      maxSteps: 3,
      now: () => Duration(milliseconds: ms),
      execute: adapter.execute,
      request: (_, _, _) => Stream.value('{"do":"key","key":"back"}\n' * 2),
    );
    expect(calls, 1);
    expect(r.reason, contains('时间预算'));
    expect(r.screen.text, detail);
  });

  test('legacy and run keep both native protected notices separate from an ordinary page', () async {
    const oldNotice = '提示：这是系统权限 / 安全相关页面，DSH 只看不操作；需要的话用 handoff 交给用户。';
    const newNotice = '提示：可继续读屏，列表可尝试 scroll。需点击或输入时用 handoff 交给用户。';
    for (final notice in [oldNotice, newNotice, null]) {
      final post = notice == null ? detail : '$detail\n$notice';
      final expected = notice == null ? PhoneOperatorOutcome.done : PhoneOperatorOutcome.sensitive;
      for (final supportsRun in [false, true]) {
        final calls = <String>[];
        final adapter = PhoneOperatorLegacy(
          supportsRun: supportsRun,
          call: (name, _) async {
            calls.add(name);
            return supportsRun ? result('read', post) : PhoneOperatorToolOutput(post);
          },
        );
        final cancel = PhoneOperatorCancellation();
        final initial = await adapter.initial(PhoneOperatorToolOutput(post), cancel);
        expect(initial.outcome, expected);
        final read = await adapter.execute(step({'do': 'read'}), PhoneOperatorScreen(start), cancel);
        expect(read.outcome, expected);
        expect(calls, [supportsRun ? 'run' : 'screen']);
        if (supportsRun && notice != null) expect(read.screen.text, isEmpty);
        if (notice == null) expect(read.screen.text, post);
      }
    }
  });
  test(
    'missing native collect output never recovers data from wrapper text; protected frame stops the session',
    () async {
      const data = '收集到 1 条（翻了 1 页，停下原因：end）：\n1. This is wrapper data';
      final outputs = [
        result('collect', detail, raw: data),
        result('read', '${page('s3', '  [1] 按钮 继续', 1)}\n提示：这是系统权限 / 安全相关页面，DSH 只看不操作；需要的话用 handoff 交给用户。'),
        result('read', '屏幕 b3 · 后台屏 · 受保护页面（支付或密码），已交还用户', outcome: 'sensitive'),
      ].iterator;
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (_, args) async {
          expect(outputs.moveNext(), true);
          return outputs.current;
        },
      );
      final original = PhoneOperatorScreen(start);
      final collection = await adapter.execute(
        step({
          'do': 'collect',
          'on': {'role': 'list'},
        }),
        original,
        PhoneOperatorCancellation(),
      );
      expect(collection.outcome, PhoneOperatorOutcome.done);
      expect(collection.data, isNull);
      for (final _ in [1, 2]) {
        final result = await adapter.execute(step({'do': 'read'}), original, PhoneOperatorCancellation());
        expect(result.outcome, PhoneOperatorOutcome.sensitive);
      }
    },
  );
  for (final command in [
    {'do': 'key', 'key': 'back'},
    {
      'do': 'tap',
      'on': {'text': 'Send'},
    },
  ]) {
    final action = command['do'] as String;
    test('a protected post-screen retains the confirmed $action and hands control back', () async {
      const note = '提示：这是系统权限 / 安全相关页面，DSH 只看不操作；需要的话用 handoff 交给用户。';
      final post = '${page('s2', '  [1] 标题 无障碍', 1)}\n$note';
      final calls = <String>[];
      final adapter = PhoneOperatorLegacy(
        supportsRun: true,
        call: (name, args) async {
          calls.add(name);
          return result(action, post);
        },
      );
      final r = await adapter.execute(step(command), PhoneOperatorScreen(start), PhoneOperatorCancellation());
      expect(calls, ['run']);
      expect(r.outcome, PhoneOperatorOutcome.sensitive);
      expect(r.screen.text, isEmpty);
      expect(r.actionConfirmed, true);
      expect(r.effectUnverified, action == 'tap');
      expect(r.detail, action == 'tap' ? '$post\n动作已执行，效果未核实，勿重试' : post);
    });
  }
  test('native confirmation verifies opaque selectors including changed', () async {
    final original = PhoneOperatorScreen(start);
    final adapter = PhoneOperatorLegacy(
      supportsRun: true,
      call: (_, _) async => result('tap', detail, resolved: {'view_id': 'sample:id/target'}, expectMetAtDispatch: false),
    );
    for (final entry in [
      (condition: {'changed': true}, outcome: PhoneOperatorOutcome.done),
      (
        condition: {
          'exists': {'text': 'Detail'},
        },
        outcome: PhoneOperatorOutcome.done,
      ),
    ]) {
      final cmd = step({
        'do': 'tap',
        'on': {'view_id': 'sample:id/target'},
        'expect': entry.condition,
      });
      expect((await adapter.execute(cmd, original, PhoneOperatorCancellation())).outcome, entry.outcome);
    }
  });
}
