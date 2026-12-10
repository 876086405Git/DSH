part of 'phone_operator_legacy.dart';

const _runOutcomes = {
  'done': PhoneOperatorOutcome.done,
  'expect_failed': PhoneOperatorOutcome.expectFailed,
  'not_found': PhoneOperatorOutcome.notFound,
  'ambiguous': PhoneOperatorOutcome.ambiguous,
  'denied': PhoneOperatorOutcome.denied,
  'sensitive': PhoneOperatorOutcome.sensitive,
  'stopped': PhoneOperatorOutcome.stopped,
  'timeout': PhoneOperatorOutcome.timeout,
};

bool _otherRunPlane(Object? value, String prefix) => switch (value) {
  Map() =>
    value['screen'] is String && !(value['screen'] as String).startsWith(prefix) ||
        value.values.any((child) => _otherRunPlane(child, prefix)),
  List() => value.any((child) => _otherRunPlane(child, prefix)),
  _ => false,
};

// Native DONE for a condition that requires changed already compares against the dispatch capture.
bool _requiresChange(Map<String, Object?> condition) => switch (condition) {
  {'changed': true} => true,
  {'all': List<Map<String, Object?>> children} => children.any(_requiresChange),
  {'any': List<Map<String, Object?>> children} => children.every(_requiresChange),
  _ => false,
};

bool _conflictingWriteFrame(String raw, String prefix) {
  if (_headerStart.hasMatch(raw) && !raw.startsWith('屏幕 $prefix')) return true;
  final lines = const LineSplitter().convert(raw);
  if (_ambiguousHeaders(lines)) return true;
  final start = lines.indexWhere(_header.hasMatch);
  if (start < 0 || start > 0 && lines[start - 1].isNotEmpty) return false;
  return _header.firstMatch(lines[start])![1]![0] != prefix;
}

/// One NDJSON step gets exactly one native plan. Never retry via a different tool
/// once this plan may have reached the device.
Future<PhoneOperatorStepResult> _runOne(
  PhoneOperatorLegacy native,
  PhoneOperatorStep step,
  _Frame before,
  PhoneOperatorScreen current,
  PhoneOperatorCancellation task,
) async {
  // l10n:keep-begin operator handoff reasons
  if (_otherRunPlane(step.json, before.id[0])) {
    return PhoneOperatorStepResult(PhoneOperatorOutcome.unknown, before, detail: '目标编号属于另一屏幕路线');
  }
  PhoneOperatorScreen screen = current;
  String? data;
  var withholdCollected = false;
  var sourceReadDenied = false;
  var warnings = const <String>[];
  PhoneOperatorStepResult unknown() => PhoneOperatorStepResult(
    PhoneOperatorOutcome.unknown,
    screen,
    detail: '原生未确认本段结果，勿重试动作',
    data: data,
    withholdCollected: withholdCollected,
    sourceReadDenied: sourceReadDenied,
    warnings: warnings,
  );
  try {
    final reply = await native.call(step.verificationOnly ? 'observeForVerification' : 'run', {
      if (before.id.startsWith('b')) 'screen': 'background',
      'steps': [step.json],
    });
    sourceReadDenied = reply.readRestricted;
    if (sourceReadDenied) screen = PhoneOperatorScreen('');
    final package = reply.verificationPackage;
    final verificationApp = package == null || package.trim().isEmpty ? null : (before.id[0], package);
    final plan = reply.planResult;
    final adjustments = plan?['warnings'];
    if (adjustments is List && adjustments.every((value) => value is String)) {
      warnings = List<String>.unmodifiable(adjustments);
    }
    final outcome = _runOutcomes[plan?['outcome']];
    withholdCollected =
        sourceReadDenied || outcome == PhoneOperatorOutcome.denied || outcome == PhoneOperatorOutcome.sensitive;
    final raw = plan?['screen'];
    var after = raw is String ? _Frame.parse(raw) : null;
    final source = after?.id[0] ?? (raw is String ? RegExp(r'^屏幕 ([sb])\d+').firstMatch(raw)?.group(1) : null);
    if (after != null && (after.id[0] != before.id[0] || sourceReadDenied && _protectedScreen(after.text))) {
      after = null;
    }
    final isWrite = const {'tap', 'type', 'open', 'key', 'scroll'}.contains(step.action);
    final conflictingWriteFrame = isWrite && after == null && raw is String && _conflictingWriteFrame(raw, before.id[0]);
    final digest =
        !conflictingWriteFrame &&
        raw is String &&
        raw.startsWith('屏幕 ${before.id[0]}') &&
        _header.hasMatch(raw.split('\n').first) &&
        const LineSplitter().convert(raw).any(_delta.hasMatch);
    if (after != null) screen = after;
    final handoffText = !conflictingWriteFrame && raw is String && (source == null || source == before.id[0]) ? raw : '';
    if (plan != null && after == null && !digest) screen = PhoneOperatorScreen('');
    final rows = plan?['steps'];
    final row = rows is List && rows.length == 1 && rows.single is Map ? rows.single as Map : null;
    final matches =
        row != null &&
        row['step'] is int &&
        row['step'] == 1 &&
        row['do'] == step.action &&
        row.containsKey('resolved') &&
        (row['resolved'] == null || row['resolved'] is Map) &&
        row['skipped'] is bool;
    final acknowledged = matches && (!row.containsKey('completed') || row['completed'] == true);
    if (!withholdCollected && acknowledged && step.action == 'collect' && row['output'] is String) {
      data = row['output'] as String;
    }
    final actionConfirmed =
        !reply.readRestricted &&
        acknowledged &&
        row['skipped'] == false &&
        plan!.containsKey('screen') &&
        plan.containsKey('stopped_at') &&
        plan['candidates'] is List &&
        (outcome == PhoneOperatorOutcome.done && !reply.isError && plan['stopped_at'] == null ||
            outcome == PhoneOperatorOutcome.sensitive &&
                reply.isError &&
                reply.sensitiveWriteAcknowledged &&
                plan['stopped_at'] is int &&
                plan['stopped_at'] == 1 &&
                const {'open', 'key', 'tap', 'type', 'scroll'}.contains(step.action));
    // Native DONE includes its expectation check. Bind that fact to the original
    // same-route post-frame; a later passive read cannot supply this attestation.
    final nativeTapVerified =
        step.action == 'tap' &&
        actionConfirmed &&
        outcome == PhoneOperatorOutcome.done &&
        reply.postScreenConfirmed &&
        after != null;
    final settleDetail = actionConfirmed && outcome == PhoneOperatorOutcome.done && reply.postScreenConfirmed &&
            after != null && row['waited_for'] == 'timeout' && step.json['expect'] == null && step.json['until'] == null
        ? '屏幕还在变化。'
        : '';
    final risk =
        step.json['submit'] == true ||
        step.action == 'tap' && (outcome != PhoneOperatorOutcome.done || reply.targetSensitive != false);
    const effectNotice = '动作已执行，效果未核实，勿重试';
    // A later SCREEN can supply a public frame, but cannot attest what the native observation checked.
    final verifiedObservation = step.verificationOnly && actionConfirmed && reply.postScreenConfirmed &&
        outcome == PhoneOperatorOutcome.done && after != null && !after.partial;
    if (reply.userInterjected || task.isCancelled) {
      final unconfirmedPost =
          !reply.postScreenConfirmed &&
          step.action != 'read' &&
          step.action != 'wait' &&
          row?['skipped'] != true &&
          (outcome == PhoneOperatorOutcome.done ||
              outcome == PhoneOperatorOutcome.expectFailed ||
              outcome == PhoneOperatorOutcome.timeout ||
              outcome == PhoneOperatorOutcome.stopped);
      final retainBeforeWrite = !sourceReadDenied && unconfirmedPost && (raw == null || after != null);
      return PhoneOperatorStepResult(
        PhoneOperatorOutcome.stopped,
        retainBeforeWrite ? current : screen,
        detail: [
          if (reply.userInterjected)
            sourceReadDenied || step.action == 'type' && outcome == PhoneOperatorOutcome.stopped
                ? reply.directNotice : reply.text,
          if (actionConfirmed && risk) effectNotice,
          if (unconfirmedPost) retainBeforeWrite ? '动作后屏幕未确认；所附为动作前最后确认的屏幕，勿重试动作' : '动作后屏幕未确认，勿重试动作',
        ].join('\n'),
        data: data,
        withholdCollected: withholdCollected,
        sourceReadDenied: sourceReadDenied,
        actionConfirmed: actionConfirmed,
        effectUnverified: actionConfirmed && risk,
        warnings: warnings,
      );
    }
    if (plan == null ||
        !plan.containsKey('screen') ||
        !plan.containsKey('stopped_at') ||
        plan['candidates'] is! List ||
        outcome == null ||
        rows is! List ||
        rows.length > 1 ||
        rows.isNotEmpty && !matches ||
        reply.isError != (outcome != PhoneOperatorOutcome.done) ||
        matches && !acknowledged && row['completed'] != false) {
      return unknown();
    }
    if (!sourceReadDenied && raw is String && _protectedScreen(raw)) {
      return PhoneOperatorStepResult(
        PhoneOperatorOutcome.sensitive,
        PhoneOperatorScreen(''),
        detail: [if (handoffText.isNotEmpty) handoffText, if (actionConfirmed && risk) effectNotice].join('\n'),
        data: data,
        withholdCollected: withholdCollected,
        actionConfirmed: actionConfirmed,
        effectUnverified: actionConfirmed && risk,
        warnings: warnings,
      );
    }
    final done = outcome == PhoneOperatorOutcome.done;
    final pendingReceipt = matches && row['completed'] == false && row['skipped'] == false;
    final verifyWrite =
        !reply.writeNotDispatched &&
        isWrite &&
        (done && pendingReceipt ||
            outcome == PhoneOperatorOutcome.ambiguous ||
            outcome == PhoneOperatorOutcome.timeout ||
            outcome == PhoneOperatorOutcome.expectFailed ||
            outcome == PhoneOperatorOutcome.notFound);
    if (matches && !acknowledged && !pendingReceipt || done && pendingReceipt && !verifyWrite) return unknown();
    if (done) {
      if (!matches || plan['stopped_at'] != null || row['skipped'] == true && step.json['optional'] != true) {
        return unknown();
      }
    } else if (plan['stopped_at'] is! int ||
        plan['stopped_at'] != 1 ||
        !matches && (outcome == PhoneOperatorOutcome.notFound || outcome == PhoneOperatorOutcome.expectFailed)) {
      return unknown();
    }
    if (sourceReadDenied) {
      // Core can retain the original failure after discarding the source's data.
      // Replan only with this receipt's public frame. Never read again to rebuild it.
      if (done || verifyWrite ||
          (outcome == PhoneOperatorOutcome.expectFailed || outcome == PhoneOperatorOutcome.notFound) && after == null) {
        return unknown();
      }
      return PhoneOperatorStepResult(
        outcome,
        screen,
        // A restricted reply cannot also publish a partial input receipt. Never use a
        // contradictory stage flag to forward raw target or input text.
        detail: step.action == 'type' && reply.partialInputAcknowledgedOn != null
            ? ''
            : plan['message'] is String ? plan['message'] as String : '',
        withholdCollected: true,
        sourceReadDenied: true,
        warnings: warnings,
      );
    }
    if (verifyWrite) {
      if (conflictingWriteFrame) return unknown();
      // A failure's raw screen can be the interpreter's pre-action baseline.
      final read = await native._read(task, current, background: before.id.startsWith('b'));
      if (read.outcome != PhoneOperatorOutcome.done) {
        return PhoneOperatorStepResult(
          read.outcome,
          read.screen,
          detail: '$phoneOperatorUnverifiedWrite\n${read.detail}'.trimRight(),
          sourceReadDenied: read.sourceReadDenied,
          withholdCollected: read.withholdCollected,
          warnings: warnings,
        );
      }
      final expected = step.json['expect'];
      final absentAtDispatch = reply.expectMetAtDispatch == false && const {'tap', 'type', 'scroll'}.contains(step.action);
      return PhoneOperatorStepResult(
        pendingReceipt ? PhoneOperatorOutcome.unknown : outcome,
        read.screen,
        detail: phoneOperatorUnverifiedWrite,
        verifyBeforeWrite: true,
        verificationApp: verificationApp,
        recoveryExpectation: absentAtDispatch && expected is Map<String, Object?> ? expected : null,
        warnings: warnings,
      );
    }
    if (outcome == PhoneOperatorOutcome.ambiguous) {
      final candidates = plan['candidates'];
      return PhoneOperatorStepResult(
        outcome,
        screen,
        detail: candidates is List && candidates.isNotEmpty ? '候选：${jsonEncode(candidates)}' : '目标不唯一',
        data: data,
        warnings: warnings,
      );
    }
    if (outcome == PhoneOperatorOutcome.stopped ||
        outcome == PhoneOperatorOutcome.timeout ||
        outcome == PhoneOperatorOutcome.sensitive ||
        outcome == PhoneOperatorOutcome.denied) {
      final message = plan['message'];
      return PhoneOperatorStepResult(
        outcome,
        screen,
        detail: [
          if (step.action != 'type' && message is String) message,
          if (step.action == 'type' && outcome == PhoneOperatorOutcome.stopped && reply.isError &&
              reply.partialInputAcknowledgedOn == (before.id.startsWith('b') ? 'background' : 'main') &&
              acknowledged && row['skipped'] == false && !reply.writeNotDispatched && !reply.postScreenConfirmed &&
              !sourceReadDenied && !conflictingWriteFrame && source == before.id[0] &&
              raw is String && _headerStart.hasMatch(raw))
            '输入操作已获系统确认。',
          if (after == null && handoffText.isNotEmpty) handoffText,
          if (actionConfirmed && risk) effectNotice,
        ].join('\n'),
        data: data,
        withholdCollected: withholdCollected,
        actionConfirmed: actionConfirmed,
        effectUnverified: actionConfirmed && risk,
        warnings: warnings,
      );
    }
    // ScreenDigest has no complete rows for unchanged elements. A separate passive
    // observation may supply a full screen but cannot change the recorded step outcome.
    // Without this private native fact, a successful write may contain the pre-dispatch
    // snapshot retained by PhoneInterpreter when the driver lost its post-action frame.
    final needsPostRead =
        done && row!['skipped'] != true && step.action != 'read' && step.action != 'wait' && !reply.postScreenConfirmed;
    if (digest || (needsPostRead && (raw == null || after != null))) {
      final read = await native._read(task, current, background: before.id.startsWith('b'));
      if (read.withholdCollected ||
          read.outcome == PhoneOperatorOutcome.sensitive ||
          read.outcome == PhoneOperatorOutcome.denied ||
          read.outcome == PhoneOperatorOutcome.stopped) {
        return PhoneOperatorStepResult(
          read.outcome,
          read.screen,
          detail: [if (read.detail.isNotEmpty) read.detail, if (actionConfirmed && risk) effectNotice].join('\n'),
          data: read.withholdCollected ? null : data,
          withholdCollected:
              read.withholdCollected ||
              read.outcome == PhoneOperatorOutcome.sensitive ||
              read.outcome == PhoneOperatorOutcome.denied,
          sourceReadDenied: read.sourceReadDenied,
          actionConfirmed: actionConfirmed,
          effectUnverified: actionConfirmed && risk,
          warnings: warnings,
        );
      }
      final observed = read.screen;
      if (read.outcome != PhoneOperatorOutcome.done || observed is! _Frame || observed.id[0] != before.id[0]) {
        return PhoneOperatorStepResult(
          PhoneOperatorOutcome.unknown,
          current,
          data: data,
          detail: digest ? '未取得完整后屏，勿重试动作。所附为上次完整读屏；本次公开差异：\n$raw' : '未取得可靠后屏，勿重试动作。所附为上次完整读屏',
          // Native already ran it: the continuation must still see it as done.
          actionConfirmed: actionConfirmed,
          effectUnverified: actionConfirmed && risk,
          warnings: warnings,
        );
      }
      after = observed;
      screen = observed;
    }
    if (done && row!['skipped'] == true) {
      if (raw != null && after == null) return unknown();
      return PhoneOperatorStepResult(
        PhoneOperatorOutcome.skipped,
        after == null || after.text == before.text ? current : after,
        warnings: warnings,
      );
    }
    // An expectation already true before dispatch cannot show that this tap worked.
    final expected = step.json['expect'];
    final missingTapBaseline = step.action == 'tap' && expected is Map<String, Object?> &&
        reply.expectMetAtDispatch == null && !(nativeTapVerified && _requiresChange(expected));
    if (actionConfirmed && risk && (reply.expectMetAtDispatch == true || missingTapBaseline)) {
      return PhoneOperatorStepResult(
        PhoneOperatorOutcome.unknown,
        screen,
        detail: missingTapBaseline ? effectNotice : '派发前预期已成立；$effectNotice',
        actionConfirmed: true,
        effectUnverified: true,
        warnings: warnings,
      );
    }
    if (nativeTapVerified) return PhoneOperatorStepResult(outcome, screen, detail: settleDetail, data: data, warnings: warnings);
    if (after == null) {
      if (!actionConfirmed) return unknown();
      return PhoneOperatorStepResult(
        PhoneOperatorOutcome.unknown,
        screen,
        detail: risk ? effectNotice : '动作已执行，后屏未确认，勿重试',
        data: data,
        actionConfirmed: true,
        effectUnverified: risk,
        warnings: warnings,
      );
    }
    // Only the actual tap target classified by the native gate can exempt an acknowledged ordinary tap.
    if (risk && !(outcome == PhoneOperatorOutcome.notFound && matches && row['resolved'] == null)) {
      final condition = step.json['expect'];
      var effectVerified = false;
      if (outcome == PhoneOperatorOutcome.done && condition is Map<String, Object?>) {
        // The native index needs this direct gone to be false at the actual dispatch.
        // A composite fact cannot establish when an individual branch became true.
        final allowIndexedNativeGone =
            actionConfirmed && reply.expectMetAtDispatch == false && condition.keys.single == 'gone';
        try {
          effectVerified =
              _matches(condition, after, before, allowIndexedNativeGone: allowIndexedNativeGone) &&
              _newExpectedState(condition, after, before, allowIndexedNativeGone: allowIndexedNativeGone);
        } on _StepStop {
          // Native selectors may use attributes absent from the public frame.
          // That leaves the effect unverified without undoing the acknowledgement.
        }
      }
      if (!effectVerified) {
        if (actionConfirmed) {
          return PhoneOperatorStepResult(
            PhoneOperatorOutcome.unknown,
            screen,
            detail: effectNotice,
            actionConfirmed: true,
            effectUnverified: true,
            warnings: warnings,
          );
        }
        return unknown();
      }
    }
    return PhoneOperatorStepResult(outcome, screen, detail: settleDetail, data: data, warnings: warnings,
        verifiedObservation: verifiedObservation, verificationApp: verifiedObservation ? verificationApp : null);
  } catch (_) {
    // No native receipt establishes permission to resume this invocation or read its source.
    return unknown();
  }
  // l10n:keep-end
}
