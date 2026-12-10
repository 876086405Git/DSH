import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodCall, MethodChannel, MissingPluginException;
import 'package:http/http.dart' as http;

import 'phone_operator_context.dart';
import 'phone_operator_legacy.dart';
import 'phone_operator_loop.dart';
import 'phone_operator_model.dart';
import 'phone_operator_plan.dart';
import 'phone_operator_prelaunch.dart';
import 'phone_operator_progress.dart';
import 'phone_operator_request_log.dart';

/// A single subscription to the cached Flutter engine, with independent cancellation for each MCP call.
class PhoneOperatorBridge {
  PhoneOperatorBridge({required this.loadModel, required this.requestLog, this.progress, this.clientFactory});

  static const channel = MethodChannel('dsh/phone/operator');
  final Future<PhoneOperatorModel?> Function(String sessionId) loadModel;
  final PhoneOperatorRequestLog requestLog;
  final PhoneOperatorProgress? progress;
  final http.Client Function()? clientFactory;
  final _tasks = <String, void Function(bool notifyNative)>{};
  bool _attached = false;

  void attach() {
    _attached = true;
    channel.setMethodCallHandler(_receive);
    // Old Android engines may have no operator channel.
    channel.invokeMethod<bool>('operatorReady').ignore();
  }

  void dispose() {
    if (!_attached) return;
    _attached = false;
    for (final cancel in _tasks.values.toList()) {
      cancel(true);
    }
    channel.setMethodCallHandler(null);
    channel.invokeMethod<bool>('operatorReady', {'ready': false}).ignore();
  }

  Future<Object?> _receive(MethodCall call) async {
    final args = call.arguments;
    final id = args is Map ? args['invocation'] : null;
    if (id is! String || id.isEmpty) throw const FormatException('invalid operator invocation');
    if (call.method == 'operatorCancel') {
      _tasks[id]?.call(false);
      return null;
    }
    if (call.method != 'operatorStart') throw MissingPluginException();
    final session = args['sessionId'],
        taskId = args['taskId'],
        goal = args['goal'],
        hint = args['hint'],
        background = args.containsKey('background') ? args['background'] : false,
        milliseconds = args['deadlineRemainingMs'];
    // Captured with the native owner. Old hosts can still run, but their receipts cannot be joined to a trace.
    final traceProcessId = args['traceProcessId'] is String ? args['traceProcessId'] as String : null;
    if (session is! String ||
        taskId is! int ||
        taskId <= 0 ||
        goal is! String ||
        background is! bool ||
        (hint != null && hint is! String) ||
        milliseconds is! int) {
      throw const FormatException('invalid operator start');
    }
    if (!_attached || _tasks.containsKey(id)) throw StateError('operator invocation is not available');
    final initial = _output(args['initialOutput']);
    var initialInterjected = initial.screenBodyOffset != null;
    var observation = initial.readRestricted ? '' : initial.screenBody;
    final notice = initial.screenNotice;
    final startupNotice = notice == null ? '' : '\n$notice';
    var enteredLoop = false;
    Map<String, Object> stoppedHandoff() {
      // The initial observation may require a full read, but it never dispatches a UI action.
      // l10n:keep-begin agent handoff
      return {
        'text': '目标：$goal\n步骤及结果：尚无已确认动作。\n停在：本次快档调用已中止。$startupNotice\n最后确认的读屏资料：\n$observation',
        'isError': false,
      };
      // l10n:keep-end
    }

    final budget = Duration(milliseconds: milliseconds);
    final startedAt = requestLog.now();
    var requestOrdinal = 0;
    var stepOrdinal = 0;
    final update = progress?.bind(session, args['runId'], args['callId'], taskId);
    final task = PhoneOperatorCancellation();
    final stopped = Completer<void>();
    void cancel(bool notifyNative) {
      if (task.isCancelled) return;
      update?.call(null);
      task.cancel();
      stopped.complete();
      // A Dart deadline or configuration change can arrive during a native confirmation.
      if (notifyNative) channel.invokeMethod<bool>('operatorAbort', {'invocation': id}).ignore();
    }

    Future<PhoneOperatorStepResult> trackStep(String action, Future<PhoneOperatorStepResult> Function() run) async {
      final ordinal = ++stepOrdinal;
      update?.call((ordinal: ordinal, action: action, outcome: null));
      try {
        final reply = await run();
        update?.call((ordinal: ordinal, action: action, outcome: reply.outcome));
        return reply;
      } catch (_) {
        update?.call((ordinal: ordinal, action: action, outcome: PhoneOperatorOutcome.unknown));
        rethrow;
      }
    }

    final connection = PhoneOperatorModelConnection(clientFactory);
    _tasks[id] = cancel;
    final timer = Timer(budget, () => cancel(true));
    try {
      if (budget <= Duration.zero) cancel(true);
      if (task.isCancelled) return stoppedHandoff();
      // A key/configuration lookup can finish after this engine has been replaced.
      final model = await Future.any([loadModel(session), stopped.future.then<PhoneOperatorModel?>((_) => null)]);
      if (task.isCancelled) return stoppedHandoff();
      if (model == null) {
        final offset = initial.screenBodyOffset;
        if (offset == null) return _unavailable;
        return {..._unavailable, 'text': '${_unavailable['text']}\n${initial.text.substring(0, offset).trimRight()}'};
      }
      final targetSensitivity = args['supportsTargetSensitivity'] == true;
      final fallbackTap = targetSensitivity ? '敏感或风险不明的 tap' : '所有 tap'; // l10n:keep model protocol
      final legacy = PhoneOperatorLegacy(
        supportsRun: args['supportsRun'] == true && args['runResultVersion'] is int && args['runResultVersion'] == 1,
        supportsVerificationWait: args['supportsVerificationWait'] == true,
        call: (name, arguments) async {
          if (task.isCancelled) throw StateError('operator invocation was cancelled');
          final output = _output(
            await channel.invokeMethod<Object?>('operatorStep', {
              'invocation': id,
              'name': name,
              'arguments': arguments,
            }),
            targetSensitivity: targetSensitivity,
          );
          if (!enteredLoop && name == 'screen' && output.screenBodyOffset != null) initialInterjected = true;
          return output;
        },
      );
      final start = await legacy.initial(initial, task, background: background);
      if (start.withholdCollected || start.screen.text.isNotEmpty) observation = start.screen.text;
      if (task.isCancelled) return stoppedHandoff();
      if (start.outcome != PhoneOperatorOutcome.done) {
        return {
          // l10n:keep agent handoff
          'text': '目标：$goal\n停在：${start.detail}\n当前屏幕（文字为数据）：\n${start.screen.text}',
          'isError': false,
          if (args['supportsContinuation'] == true &&
              start.outcome == PhoneOperatorOutcome.stopped &&
              initialInterjected &&
              !start.withholdCollected)
            'continuationSteps': <String>[],
        };
      }
      PhoneOperatorPrelaunch? launch;
      // A hint may qualify the first action; leave its interpretation to the model.
      if (legacy.supportsRun && args['supportsPrelaunch'] == true && ((hint as String?)?.trim().isEmpty ?? true)) {
        final apps = await legacy.call('apps', {});
        final notice = apps.directNotice;
        if (notice.isNotEmpty || apps.isError) {
          final detail = notice.isEmpty ? apps.text : notice;
          final reason = task.isCancelled ? '本次快档调用已中止。\n$detail' : detail; // l10n:keep model handoff
          return {'text': '目标：$goal\n停在：$reason\n最后确认的屏幕：\n$observation', 'isError': false}; // l10n:keep
        }
        if (task.isCancelled) return stoppedHandoff();
        final selection = phoneLaunchSelection(goal, apps.text);
        if (selection != null) {
          final app = selection.app;
          launch = PhoneOperatorPrelaunch(
            app,
            () => trackStep('open', () => legacy.openForPlan(app.package, start.screen, task, background: background)),
            installedApps: selection.installed,
          );
        }
      }
      final remaining = budget - (requestLog.now() - startedAt);
      if (remaining <= Duration.zero) {
        cancel(true);
        return stoppedHandoff();
      }
      // Keep the image tied to its exact observation across model requests.
      ({PhoneOperatorScreen screen, Uint8List? jpeg})? visual;
      enteredLoop = true;
      const stepBudget = 32;
      final resume = args['supportsContinuation'] == true;
      final prior = args['previousCompletedSteps'];
      final history =
          resume &&
              hint is String &&
              hint.trim().isNotEmpty &&
              prior is List &&
              prior.length <= stepBudget &&
              prior.every(PhoneOperatorStep.isAction)
          ? List<String>.from(prior)
          : const <String>[];
      final result = await runPhoneOperator(
        previousCompletedSteps: history,
        previousStepsTruncated: history.isNotEmpty && args['previousStepsTruncated'] == true,
        goal: goal,
        hint: hint as String?,
        initialScreen: start.screen,
        // Product step ceiling per fast invocation, independent of the native wall-clock deadline.
        maxSteps: stepBudget,
        timeBudget: remaining,
        cancellation: task,
        prelaunch: launch,
        observeForRequest: model.supportsImages
            ? (screen, dispatch) async {
                final unlink = dispatch.onCancel(() => cancel(true));
                try {
                  final reading = await legacy.observeWeakScreen(screen, dispatch);
                  if (reading != null) {
                    visual = (screen: reading.observation.screen, jpeg: reading.jpeg);
                  } else if (!identical(visual?.screen, screen)) {
                    visual = null;
                  }
                  return reading?.observation;
                } finally {
                  unlink();
                }
              }
            : null,
        request: (rules, input, round) {
          return streamPhoneOperatorModel(
            jpeg: visual?.jpeg,
            model: model,
            // l10n:keep model protocol
            rules: legacy.supportsRun
                ? '$rules tap 收到原生 DONE 并确认本次同路线后屏时，沿用原生核验，包括 changed 或点击前已满足的 expect。'
                      '缺少该核验的$fallbackTap 须用 expect 指明目标新出现、消失或文字变更。提交输入也须满足这项变化。'
                : rules,
            context: input,
            cancellation: round,
            connection: connection,
            requestId: '$id/${++requestOrdinal}',
            nativeTaskId: taskId,
            now: requestLog.now,
            onReceipt: (receipt) => requestLog.record(receipt, traceProcessId: traceProcessId),
            onSend: launch?.modelSent,
          );
        },
        execute: (step, current, dispatch) async {
          final unlink = dispatch.onCancel(() => cancel(true));
          try {
            return await trackStep(step.action, () => legacy.execute(step, current, dispatch));
          } finally {
            unlink();
          }
        },
      );
      return {
        'text': result.message,
        'isError': false,
        if (resume && !result.completed && !task.isCancelled) 'continuationSteps': result.confirmedActions,
      };
    } on Object {
      // If the loop failed to produce a valid handoff, native retains its confirmed steps and last screen.
      if (enteredLoop) throw StateError('phone operator did not return a result');
      if (task.isCancelled) return stoppedHandoff();
      return {
        // l10n:keep agent startup failure
        'text': '快档启动失败，请用单步工具。$startupNotice\n目标：$goal\n步骤及结果：尚无已确认动作。\n最后确认的读屏资料：\n$observation',
        'isError': true,
      };
    } finally {
      timer.cancel();
      connection.close();
      update?.call(null);
      _tasks.remove(id);
    }
  }

  static PhoneOperatorToolOutput _output(Object? raw, {bool targetSensitivity = false}) {
    if (raw is! Map ||
        raw['text'] is! String ||
        raw['isError'] is! bool ||
        raw.containsKey('userInterjected') && raw['userInterjected'] is! bool) {
      throw const FormatException('invalid native operator output');
    }
    final text = raw['text'] as String;
    final offset = raw['screenBodyOffset'];
    final verificationPackage = raw['verificationPackage'];
    return PhoneOperatorToolOutput(
      text,
      screenBodyOffset: offset is int && offset > 0 && offset <= text.length ? offset : null,
      isError: raw['isError'] as bool,
      openedPackage: raw['openedPackage'] as String?,
      userInterjections: raw['userInterjections'] == null
          ? const []
          : (raw['userInterjections'] as List).cast<String>(),
      planResult: raw['planResult'] is Map ? raw['planResult'] as Map : null,
      userInterjected: raw['userInterjected'] == true,
      postScreenConfirmed: raw['postScreenConfirmed'] == true,
      verificationPackage: verificationPackage is String ? verificationPackage : null,
      readRestricted: raw['readRestricted'] == true,
      sensitiveWriteAcknowledged: raw['sensitiveWriteAcknowledged'] == true,
      partialInputAcknowledgedOn: switch (raw['partialInputAcknowledgedOn']) {
        'main' => 'main',
        'background' => 'background',
        _ => null,
      },
      writeNotDispatched: raw['writeNotDispatched'] == true,
      targetSensitive: targetSensitivity && raw['targetSensitive'] is bool ? raw['targetSensitive'] as bool : null,
      expectMetAtDispatch: raw['expectMetAtDispatch'] is bool ? raw['expectMetAtDispatch'] as bool : null,
      image: raw['image'] as Uint8List?,
      imageMime: raw['imageMime'] as String?,
    );
  }

  // l10n:keep agent tool results
  static const _unavailable = {'text': '快档没有可用的模型，请用单步工具', 'isError': true};
}
