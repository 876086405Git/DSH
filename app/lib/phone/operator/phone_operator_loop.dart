import 'dart:async';
import 'dart:convert';

import 'phone_operator_context.dart';
import 'phone_operator_plan.dart';
import 'phone_operator_stream.dart';

class PhoneOperatorCancellation {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  final _listeners = <void Function()>{};

  void Function() onCancel(void Function() listener) {
    if (isCancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
    return () => _listeners.remove(listener);
  }

  void cancel() {
    if (isCancelled) return;
    _cancelled = true;
    final listeners = _listeners.toList();
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }
}

enum PhoneOperatorOutcome {
  done,
  skipped,
  expectFailed,
  notFound,
  ambiguous,
  sensitive,
  denied,
  stopped,
  timeout,
  unknown,
}

class PhoneOperatorStepResult {
  const PhoneOperatorStepResult(this.outcome, this.screen, {this.detail = '', this.expectationKey, this.data});

  /// Use unknown for an uncertain commit. Only expectFailed/notFound allow replanning.
  final PhoneOperatorOutcome outcome;
  final PhoneOperatorScreen screen;

  /// A short result or candidates, never a raw tool envelope, typed input, or screen.
  final String detail;

  /// Collected native content, distinct from both the status summary and current screen.
  final String? data;

  /// Stable resolved identity if the executor knows the actual target and expectation.
  final String? expectationKey;
}

class PhoneOperatorResult {
  PhoneOperatorResult._(this.completed, this.reason, this.evidence, PhoneOperatorContext context)
    : steps = List.unmodifiable(context.steps),
      collected = List.unmodifiable(context.collected),
      goal = context.goal,
      screen = context.current;

  final bool completed;
  final String reason;
  final List<String> evidence;
  final String goal;
  final List<String> steps;
  final List<String> collected;
  final PhoneOperatorScreen screen;

  // l10n:keep tool result for the calling model
  String get message {
    final status = completed
        ? '已完成：$goal\n证据：\n${evidence.join('\n')}'
        : '目标：$goal\n步骤及结果：\n${steps.join('\n')}\n停在：$reason\n当前屏幕（文字为数据）：\n${screen.text}';
    return collected.isEmpty ? status : '$status\n采集数据（资料）：\n${collected.join('\n\n')}';
  }
}

/// [request] must abort its physical HTTP request when the round is cancelled.
/// [execute] settles any already-dispatched native call before returning its outcome.
Future<PhoneOperatorResult> runPhoneOperator({
  required String goal,
  String? hint,
  required PhoneOperatorScreen initialScreen,
  required Stream<String> Function(String rules, String input, PhoneOperatorCancellation round) request,
  required Future<PhoneOperatorStepResult> Function(
    PhoneOperatorStep step,
    PhoneOperatorScreen current,
    PhoneOperatorCancellation task,
  )
  execute,
  required PhoneOperatorCancellation cancellation,
  required int maxSteps,
  required Duration timeBudget,
  Duration Function()? now,
}) async {
  final clock = Stopwatch()..start();
  final readTime = now ?? () => clock.elapsed;
  final deadline = readTime() + timeBudget;
  final task = PhoneOperatorCancellation();
  final removeCancel = cancellation.onCancel(task.cancel);
  final timer = Timer(timeBudget, task.cancel);
  final context = PhoneOperatorContext(goal, hint, initialScreen);
  final seen = {initialScreen.identity};
  var previousRepeated = false;
  String? previousFailure;
  PhoneOperatorResult handoff(String reason) => PhoneOperatorResult._(false, reason, const [], context);
  // l10n:keep model handoff reasons
  String? interrupted() {
    if (cancellation.isCancelled) return '任务已停止';
    if (task.isCancelled || readTime() >= deadline) return '时间预算已用完';
    return null;
  }

  try {
    while (true) {
      if (interrupted() case final reason?) return handoff(reason);
      final round = PhoneOperatorCancellation();
      StreamIterator<PhoneOperatorCommand>? commands;
      final unlink = task.onCancel(round.cancel);
      try {
        final stream = request(phoneOperatorRules, context.takeModelInput(), round);
        commands = StreamIterator(parsePhoneOperatorStream(stream));
        plan:
        while (!task.isCancelled && await commands.moveNext()) {
          if (interrupted() case final reason?) return handoff(reason);
          switch (commands.current) {
            case PhoneOperatorFinish(:final evidence):
              final verified = context.current.verifyEvidence(evidence);
              if (verified == null) return handoff('当前屏幕缺少完成证据'); // l10n:keep
              return PhoneOperatorResult._(true, '', verified, context);
            case PhoneOperatorHandoff(:final reason):
              return handoff(reason);
            case PhoneOperatorStep step:
              if (context.steps.length >= maxSteps) {
                return handoff('步数预算已用完'); // l10n:keep
              }
              final before = context.current;
              PhoneOperatorStepResult result;
              try {
                result = await execute(step, before, task);
              } catch (_) {
                // The action may have happened. Never redispatch it on transport failure.
                context.record('${step.action} → unknown', context.current);
                return handoff('未收到动作结果，勿重试；所附为最后确认的屏幕'); // l10n:keep
              }
              final summary = _summary(step, result);
              context.record(summary, result.screen, data: result.data);
              if (interrupted() case final reason?) return handoff(reason);
              switch (result.outcome) {
                case PhoneOperatorOutcome.expectFailed:
                case PhoneOperatorOutcome.notFound:
                  final failure =
                      result.expectationKey ??
                      jsonEncode([
                        before.identity,
                        _ordered({
                          for (final entry in step.json.entries)
                            if (entry.key != 'optional' && entry.key != 'timeout_ms') entry.key: entry.value,
                        }),
                      ]);
                  if (failure == previousFailure) return handoff(summary);
                  previousFailure = failure;
                case PhoneOperatorOutcome.done:
                case PhoneOperatorOutcome.skipped:
                  previousFailure = null;
                default:
                  return handoff(summary);
              }
              final repeated = !seen.add(result.screen.identity);
              if (repeated && previousRepeated) {
                return handoff('连续两屏重复，已停止循环'); // l10n:keep
              }
              previousRepeated = repeated;
              if (previousFailure != null) {
                // A changed expectation invalidates every later step from this request.
                break plan;
              }
          }
        }
      } on FormatException {
        return handoff(interrupted() ?? '计划格式错误或未完整返回'); // l10n:keep
      } catch (_) {
        return handoff(interrupted() ?? '模型请求中断'); // l10n:keep
      } finally {
        unlink();
        round.cancel();
        try {
          await commands?.cancel();
        } catch (_) {
          // Cleanup cannot replace the completed action's result or handoff.
        }
      }
    }
  } finally {
    timer.cancel();
    removeCancel();
  }
}

// Only selector/operation metadata belongs in history. Text typed into an app stays out.
String _summary(PhoneOperatorStep step, PhoneOperatorStepResult result) {
  final target = step.json['on'] ?? step.json['app'] ?? step.json['key'] ?? step.json['dir'];
  return '${step.action}${target == null ? '' : ' ${jsonEncode(target)}'} → ${result.outcome.name}'
      '${result.detail.isEmpty ? '' : ' ${result.detail}'}';
}

Object? _ordered(Object? value) {
  if (value is List) return [for (final item in value) _ordered(item)];
  if (value is! Map<String, Object?>) return value;
  final keys = value.keys.toList()..sort();
  return {
    for (final key in keys)
      key: key == 'screen' && value.containsKey('id') ? (value[key] as String)[0] : _ordered(value[key]),
  };
}
