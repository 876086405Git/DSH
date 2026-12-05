import 'dart:convert';
import 'dart:typed_data';

import 'phone_operator_context.dart';
import 'phone_operator_element.dart';
import 'phone_operator_loop.dart';
import 'phone_operator_plan.dart';

part 'phone_operator_legacy_screen.dart';
part 'phone_operator_run.dart';

class PhoneOperatorToolOutput {
  const PhoneOperatorToolOutput(
    this.text, {
    this.isError = false,
    this.image,
    this.imageMime,
    this.planResult,
    this.openedPackage,
    this.userInterjections = const [],
    this.userInterjected = false,
    this.postScreenConfirmed = false,
    this.readRestricted = false,
    this.sensitiveWriteAcknowledged = false,
    this.partialInputAcknowledgedOn,
    this.writeNotDispatched = false,
    this.screenBodyOffset,
    this.targetSensitive,
    this.expectMetAtDispatch,
    this.verificationPackage,
  });
  final String text;
  final bool isError;
  final Uint8List? image;
  final String? imageMime, openedPackage, verificationPackage;
  final Map<Object?, Object?>? planResult;
  final bool userInterjected, postScreenConfirmed, readRestricted;
  final bool sensitiveWriteAcknowledged, writeNotDispatched;
  final String? partialInputAcknowledgedOn;
  final bool? targetSensitive, expectMetAtDispatch;
  final List<String> userInterjections;
  String get directNotice => userInterjections.map((text) => '用户插话：「$text」').join('\n\n'); // l10n:keep native receipt
  final int? screenBodyOffset;

  // A successful native SCREEN can attest the UTF-16 boundary after its queued user notices.
  String get screenBody => text.substring(screenBodyOffset ?? 0);
  String? get screenNotice => screenBodyOffset == null ? null : text.substring(0, screenBodyOffset).trimRight();
}

/// The callback executes one native operation under the enclosing task's owner.
class PhoneOperatorLegacy {
  PhoneOperatorLegacy({
    required this.call,
    this.supportsRun = false,
    this.supportsVerificationWait = false,
    Duration Function()? now,
    Future<void> Function(Duration)? sleep,
  }) : _sleep = sleep ?? Future<void>.delayed {
    final clock = Stopwatch()..start();
    _now = now ?? () => clock.elapsed;
  }

  final bool supportsRun;
  final bool supportsVerificationWait;
  final Future<PhoneOperatorToolOutput> Function(String tool, Map<String, Object?> args) call;
  late final Duration Function() _now;
  final Future<void> Function(Duration) _sleep;

  PhoneOperatorScreen? _lastVisualRead;

  // These are the standalone poor-tree notices published by ScreenFormat and BackgroundTree.
  // l10n:keep-begin native observation protocol
  bool _weak(_Frame frame) => const LineSplitter()
      .convert(frame.text)
      .contains(
        frame.id.startsWith('b') ? '（本页文字信息不足，可能是游戏、画布或小程序）' : '提示：本页文字很少（游戏、自绘界面常见）。能看图的模型可以 screen 加 image；否则请用户协助。',
      );

  Future<({PhoneOperatorStepResult observation, Uint8List? jpeg})?> observeWeakScreen(
    PhoneOperatorScreen current,
    PhoneOperatorCancellation task,
  ) async {
    if (task.isCancelled || current is! _Frame || identical(current, _lastVisualRead) || !_weak(current)) return null;
    final background = current.id.startsWith('b');
    PhoneOperatorToolOutput output;
    try {
      // Omitting image lets the driver decide whether this new frame is still poor.
      output = await call('screen', {if (background) 'background': true});
    } catch (_) {
      return (
        observation: PhoneOperatorStepResult(PhoneOperatorOutcome.unknown, current, detail: '没有收到本次读屏结果'),
        jpeg: null,
      );
    }
    final notice = output.userInterjected || output.text.startsWith('用户插话：「');
    final body = output.screenBody;
    // A quoted refusal can appear inside a real interjection on an ordinary failed read.
    final restricted = output.readRestricted || !output.isError && _protectedScreen(body);
    // Only the native offset separates a queued message from this public read.
    final frame = output.isError || notice && (output.screenBodyOffset == null || restricted)
        ? null
        : _Frame.parse(notice ? body : output.text, fromRead: true);
    final sameRoute = frame != null && frame.id.startsWith('b') == background;
    final observed = sameRoute ? frame : PhoneOperatorScreen('');
    if (notice || output.isError || restricted) {
      return (
        observation: PhoneOperatorStepResult(
          PhoneOperatorOutcome.stopped,
          !restricted && !sameRoute ? current : observed,
          detail: output.text,
          withholdCollected: restricted,
          sourceReadDenied: output.readRestricted,
        ),
        jpeg: null,
      );
    }
    if (!sameRoute || task.isCancelled) {
      return (
        observation: PhoneOperatorStepResult(
          PhoneOperatorOutcome.stopped,
          sameRoute ? frame : current,
          detail: '未取得同一路线的当前读屏，已停止',
        ),
        jpeg: null,
      );
    }
    _lastVisualRead = frame;
    return (
      observation: PhoneOperatorStepResult(PhoneOperatorOutcome.done, frame),
      jpeg: _weak(frame) && output.imageMime == 'image/jpeg' ? output.image : null,
    );
  }
  // l10n:keep-end

  Future<PhoneOperatorStepResult> initial(
    PhoneOperatorToolOutput output,
    PhoneOperatorCancellation task, {
    bool background = false,
  }) async {
    final last = PhoneOperatorScreen(output.screenBody);
    if (task.isCancelled && !output.readRestricted) {
      return PhoneOperatorStepResult(PhoneOperatorOutcome.stopped, last, detail: output.screenNotice ?? '');
    }
    return _observe(output, task, last, fromRead: false, background: background);
  }

  /// Confirm this OPEN only from its attested package and same-route post-screen.
  Future<PhoneOperatorStepResult> openForPlan(
    String package,
    PhoneOperatorScreen before,
    PhoneOperatorCancellation task, {
    required bool background,
  }) async {
    if (task.isCancelled) return PhoneOperatorStepResult(PhoneOperatorOutcome.stopped, before);
    // l10n:keep-begin native open result
    try {
      final output = await call('openPackage', {'app': package, if (background) 'background': true});
      final notice = output.directNotice;
      if (notice.isNotEmpty) {
        final prefix = '$notice\n\n';
        final body = output.text.startsWith(prefix) ? output.text.substring(prefix.length) : '';
        final frame = _Frame.parse(body, fromRead: true);
        final sameRoute = frame != null && frame.id.startsWith('b') == background;
        return PhoneOperatorStepResult(
          PhoneOperatorOutcome.stopped,
          sameRoute ? frame : before,
          detail: notice,
          actionConfirmed:
              !output.isError &&
              !output.readRestricted &&
              output.openedPackage == package &&
              !_protectedScreen(body) &&
              sameRoute,
        );
      }
      // A completed native OPEN may reach Dart after cancellation. Record its own attested
      // post-screen; the enclosing task still stops before it can dispatch the buffered plan.
      if (!output.isError &&
          !output.readRestricted &&
          output.openedPackage == package &&
          !_protectedScreen(output.text)) {
        final frame = _Frame.parse(output.text, fromRead: true);
        if (frame != null && frame.id.startsWith('b') == background) {
          if (frame.elements.isEmpty) {
            return PhoneOperatorStepResult(PhoneOperatorOutcome.done, frame, replanAfterOpen: true);
          }
          // The exact package receipt and its post-screen are the only observations for this OPEN.
          return PhoneOperatorStepResult(
            PhoneOperatorOutcome.done,
            frame,
            openExpectationMet: (condition, requestScreen) {
              final baseline = requestScreen is _Frame ? requestScreen : _Frame.parse(requestScreen.text);
              if (baseline == null || baseline.id.startsWith('b') != background) return false;
              try {
                return _matches(condition, frame, baseline, openedPackage: package);
              } on _StepStop {
                return false;
              }
            },
          );
        }
      }
      final result = await _observe(output, task, before, fromRead: true, background: background, legacyNotice: false);
      if (result.outcome != PhoneOperatorOutcome.done) return result;
      final frame = result.screen;
      return PhoneOperatorStepResult(
        PhoneOperatorOutcome.unknown,
        frame is _Frame && frame.id.startsWith('b') != background ? before : frame,
        detail: '原生未确认目标应用和同路线后屏，勿重试打开',
      );
    } catch (_) {
      return PhoneOperatorStepResult(PhoneOperatorOutcome.unknown, before, detail: '未收到打开结果，勿重试');
    }
    // l10n:keep-end
  }

  // l10n:keep-begin native tool replies and model-facing results
  Future<PhoneOperatorStepResult> _observe(
    PhoneOperatorToolOutput output,
    PhoneOperatorCancellation task,
    PhoneOperatorScreen last, {
    required bool fromRead,
    bool background = false,
    bool redactReceipt = false,
    bool legacyNotice = true,
    String? interjection,
  }) async {
    if (output.readRestricted) {
      // A confirmed native disclosure restriction also applies if the parent stopped during this read.
      return PhoneOperatorStepResult(
        task.isCancelled || output.text.startsWith('用户插话：「')
            ? PhoneOperatorOutcome.stopped
            : PhoneOperatorOutcome.denied,
        PhoneOperatorScreen(''),
        detail: output.text,
        withholdCollected: true,
        sourceReadDenied: true,
      );
    }
    final parsed = fromRead && output.isError ? null : _Frame.parse(output.screenBody, fromRead: fromRead);
    final wrongRoute = parsed != null && parsed.id.startsWith('b') != background;
    final frame = wrongRoute ? null : parsed;
    final notice = output.screenNotice;
    if (task.isCancelled || notice != null) {
      return PhoneOperatorStepResult(PhoneOperatorOutcome.stopped, frame ?? last, detail: notice ?? '');
    }
    // SafetyGate can replace an entire screen with a short native refusal, including after a successful action.
    if (legacyNotice && output.text.startsWith('用户插话：「')) {
      // Every queued interjection is drained into this receipt. A message can
      // itself contain a closing quote, so take the whole native prefix.
      final screenStart = frame == null ? -1 : output.text.lastIndexOf(frame.text);
      final end = output.text.lastIndexOf('」\n\n', screenStart < 0 ? output.text.length : screenStart);
      final message = interjection ?? (end < 0 ? '用户在任务中插话，请核对后继续' : output.text.substring(0, end + 1)); // l10n:keep
      return PhoneOperatorStepResult(PhoneOperatorOutcome.stopped, frame ?? last, detail: message);
    }
    if (_protectedScreen(output.text)) {
      return PhoneOperatorStepResult(
        PhoneOperatorOutcome.sensitive,
        frame ?? PhoneOperatorScreen(''),
        detail: '原生读屏报告受保护页面，已交还',
      ); // l10n:keep
    }
    if (output.isError) {
      final reason = output.text.split('\n').first;
      if (const {
        '这是密码 / 验证码一类的输入框，DSH 不替用户点或填。请用 handoff 让用户自己来。',
        '这是密码框，DSH 不代填。请用 handoff 让用户自己输入。',
      }.contains(reason)) {
        return PhoneOperatorStepResult(PhoneOperatorOutcome.sensitive, frame ?? last, detail: reason);
      }
      final outcome = output.text.startsWith('这一条手机动作已取消，没有执行')
          ? PhoneOperatorOutcome.denied
          : output.text.startsWith('你停止了本轮手机操作')
          ? PhoneOperatorOutcome.stopped
          : PhoneOperatorOutcome.unknown;
      return PhoneOperatorStepResult(
        outcome,
        frame ?? last,
        detail: [
          if (!redactReceipt && output.text.isNotEmpty && !output.text.startsWith('屏幕 ')) output.text.split('\n').first,
          frame == null ? '原生调用未成功；所附为上次读屏，勿重试动作' : '原生调用未成功，勿重试动作',
        ].join(' '),
      ); // l10n:keep
    }
    if (frame != null) return PhoneOperatorStepResult(PhoneOperatorOutcome.done, frame);
    if (fromRead || wrongRoute || _ambiguousHeaders(const LineSplitter().convert(output.text))) {
      return PhoneOperatorStepResult(PhoneOperatorOutcome.unknown, last, detail: '未取得完整的当前屏幕'); // l10n:keep
    }
    return _read(task, last, background: background);
  }

  Future<PhoneOperatorStepResult> _read(
    PhoneOperatorCancellation task,
    PhoneOperatorScreen last, {
    required bool background,
  }) async {
    if (task.isCancelled) return PhoneOperatorStepResult(PhoneOperatorOutcome.stopped, last);
    PhoneOperatorToolOutput output;
    try {
      output = await call('screen', {'image': false, if (background) 'background': true});
    } catch (_) {
      return PhoneOperatorStepResult(
        task.isCancelled ? PhoneOperatorOutcome.stopped : PhoneOperatorOutcome.unknown,
        last,
        detail: '读屏失败；所附为上次读屏，已完成的动作勿重试',
      ); // l10n:keep
    }
    return _observe(output, task, last, fromRead: true, background: background);
  }

  Future<PhoneOperatorStepResult> execute(
    PhoneOperatorStep step,
    PhoneOperatorScreen current,
    PhoneOperatorCancellation task,
  ) async {
    final before = current is _Frame ? current : _Frame.parse(current.text);
    if (task.isCancelled) return PhoneOperatorStepResult(PhoneOperatorOutcome.stopped, current);
    if (before == null) {
      return PhoneOperatorStepResult(PhoneOperatorOutcome.unknown, current, detail: '当前屏幕不完整'); // l10n:keep
    }
    if (supportsRun && (!step.verificationOnly || supportsVerificationWait)) {
      return _runOne(this, step, before, current, task);
    }
    final json = step.json;
    final background = before.id.startsWith('b');
    final wait = step.action == 'wait';
    // MainScreenDriver caps settling at 3000 ms and retries weak captures every 400 ms.
    // Ordinary postconditions use the already-settled native result without an added delay.
    // A version-1 host without the private observation call must poll SCREEN only.
    // Keep the native conditional wait default for these formerly native steps.
    final oldRunVerification = supportsRun && step.verificationOnly && (wait || json.containsKey('expect'));
    final limit = json['timeout_ms'] as int? ?? (oldRunVerification ? 8000 : wait ? 3000 : 0);
    final timeout = Duration(milliseconds: limit);
    var started = _now();
    PhoneOperatorElement? target;
    var screen = current;
    var detail = '';
    String? data;
    var writeIssued = false;
    Future<PhoneOperatorStepResult> unverifiedWrite() async {
      // An older bridge cannot request fresh native consent for this retry.
      final fresh = screen is _Frame && screen.fromRead
          ? PhoneOperatorStepResult(PhoneOperatorOutcome.done, screen)
          : await _read(task, screen, background: background);
      if (fresh.outcome != PhoneOperatorOutcome.done) return fresh;
      return PhoneOperatorStepResult(
        PhoneOperatorOutcome.unknown,
        fresh.screen,
        detail: '上一步可能已执行，结果未核实。请核对当前屏幕后再继续，勿重复操作。',
      );
    }
    try {
      final conditions = [
        if (wait) json['until'] as Map<String, Object?>,
        if (json.containsKey('expect')) json['expect'] as Map<String, Object?>,
      ];
      final checkDeadline = conditions.isNotEmpty && limit > 0;
      final selector = json['on'] as Map<String, Object?>?;
      if (selector != null) {
        target = _target(before, selector);
        if (target == null) {
          return PhoneOperatorStepResult(
            json['optional'] == true ? PhoneOperatorOutcome.skipped : _absent.outcome,
            current,
            detail: _absent.detail,
          );
        }
      } else if (step.action == 'type') {
        final inputs = before.elements.where((e) => e.role == '输入框');
        final focused = inputs.where((e) => e.focused).toList();
        // Unescaped quotes can leave the native focus state in an input's unparsed label.
        // A compact background receipt can omit inputs without an incomplete-tree marker.
        if (json['optional'] == true &&
            !background &&
            focused.isEmpty &&
            !before.partial &&
            !inputs.any((e) => e.value == null && e.label.contains('已聚焦'))) {
          return PhoneOperatorStepResult(PhoneOperatorOutcome.skipped, current);
        }
        if (focused.length != 1) throw _unsupported;
        target = focused.single;
      }
      if (!conditions.every(_canCheck)) throw _unsupported;
      if (background && step.action == 'open' && json.containsKey('url')) {
        throw const _StepStop(PhoneOperatorOutcome.unknown, '后台屏不支持打开链接，请核对目标屏幕');
      }
      PhoneOperatorStepResult observed;
      if (step.action == 'read' || wait) {
        observed = await _read(task, current, background: background);
      } else {
        final args = <String, Object?>{
          if (step.action != 'open') 'screen': before.id,
          if (target != null) (step.action == 'collect' ? 'list' : 'id'): target.id,
          if (step.action == 'open' && background && json.containsKey('app')) 'background': true,
          for (final key in const ['app', 'url', 'text', 'submit', 'long', 'key', 'max_pages', 'until'])
            if (json.containsKey(key)) key: json[key],
          if (json.containsKey('dir')) 'direction': json['dir'],
        };
        writeIssued = step.action != 'collect';
        final output = await call(step.action, args);
        // Native confirmation and action settling precede the condition wait.
        started = _now();
        String? interjection;
        if (step.action == 'collect' && !output.isError) {
          // PhoneCore may prepend several quoted user messages to the completed collection.
          final header = RegExp(r'^(?:(用户插话：「[\s\S]*」)\n\n)?((收集到 \d+ 条（(?:读取|翻了) \d+ 页)，停下原因：[^\n]*）：)(?:\n|$)')
              .firstMatch(output.text);
          if (header != null) {
            interjection = header[1];
            detail = '${header[3]}）'; // l10n:keep
            final rows = const LineSplitter().convert(output.text.substring(header.end));
            data = [header[2]!, ...rows.takeWhile((line) => line.isNotEmpty)].join('\n');
          }
        }
        observed = await _observe(
          output,
          task,
          current,
          fromRead: false,
          interjection: interjection,
          redactReceipt: step.action == 'type',
          background: background,
        );
      }
      if (observed.outcome != PhoneOperatorOutcome.done) {
        return observed.withholdCollected
            ? observed
            : PhoneOperatorStepResult(observed.outcome, observed.screen, detail: observed.detail, data: data);
      }
      final risk = json['submit'] == true || step.action == 'tap' && target?.risky == true;
      Future<PhoneOperatorStepResult> timedOut() async => writeIssued ? unverifiedWrite() : PhoneOperatorStepResult(
        PhoneOperatorOutcome.expectFailed,
        screen,
        detail: '当前屏幕未达到预期',
        data: data,
      ); // l10n:keep
      while (true) {
        screen = observed.screen;
        if (task.isCancelled) return PhoneOperatorStepResult(PhoneOperatorOutcome.stopped, screen, data: data);
        final remaining = timeout - (_now() - started);
        final frame = screen as _Frame;
        if (checkDeadline && frame.fromRead && remaining < Duration.zero) return await timedOut();
        if (risk && conditions.isEmpty) {
          return await unverifiedWrite();
        }
        if (conditions.every((c) => _matches(c, frame, before))) {
          if (risk && !_newExpectedState(conditions.single, frame, before)) {
            return await unverifiedWrite(); // l10n:keep
          }
          return PhoneOperatorStepResult(PhoneOperatorOutcome.done, screen, detail: detail, data: data);
        }
        if (remaining <= Duration.zero) return await timedOut();
        const interval = Duration(milliseconds: 400);
        await _sleep(remaining < interval ? remaining : interval);
        if (task.isCancelled) return PhoneOperatorStepResult(PhoneOperatorOutcome.stopped, screen, data: data);
        if (_now() - started > timeout) return await timedOut();
        observed = await _read(task, screen, background: frame.id.startsWith('b'));
        if (observed.outcome != PhoneOperatorOutcome.done) {
          return observed.withholdCollected
              ? observed
              : PhoneOperatorStepResult(observed.outcome, observed.screen, detail: observed.detail, data: data);
        }
      }
    } on _StepStop catch (error) {
      if (writeIssued) return unverifiedWrite();
      return PhoneOperatorStepResult(error.outcome, screen, detail: error.detail, data: data);
    }
  }
  // l10n:keep-end
}
