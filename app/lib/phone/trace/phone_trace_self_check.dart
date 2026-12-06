/// Three local read intervals, reconstructed from persisted native trace records.
/// This is independent of model tasks and the background self-check profiles.
class PhoneTraceSelfCheckRead {
  const PhoneTraceSelfCheckRead._(this.index, this.persisted, this.startMs, this.endMs, this.durationMs, this.outcome);
  final int index;
  final bool persisted;
  final int? startMs;
  final int? endMs;
  final int? durationMs;
  final String? outcome;

  static PhoneTraceSelfCheckRead _parse(Object? value, int index) {
    if (value is! Map || value['index'] is! int || value['index'] != index || value['persisted'] is! bool) _invalid();
    final persisted = value['persisted'] as bool;
    final start = _number(value, 'start_ms');
    final end = _number(value, 'end_ms');
    final duration = _number(value, 'duration_ms');
    final outcome = value['outcome'];
    if (persisted) {
      if (start == null ||
          end == null ||
          duration != end - start ||
          end < start ||
          !const {'success', 'error', 'denied', 'stopped'}.contains(outcome)) {
        _invalid();
      }
    } else if (start != null || end != null || duration != null || outcome != null) {
      _invalid();
    }
    return PhoneTraceSelfCheckRead._(index, persisted, start, end, duration, outcome as String?);
  }
}

class PhoneTraceSelfCheckSnapshot {
  const PhoneTraceSelfCheckSnapshot._({
    required this.runHandle,
    required this.state,
    required this.active,
    required this.completedReads,
    required this.startMs,
    required this.reads,
    this.reason,
    this.endMs,
    this.elapsedMs,
    this.sumMs,
    this.remainderMs,
    this.timingConsistent,
    this.allPositive,
  });
  final String runHandle;
  final String state;
  final bool active;
  final String? reason;
  final int completedReads;
  final int startMs;
  final int? endMs;
  final int? elapsedMs;
  final List<PhoneTraceSelfCheckRead> reads;
  final int? sumMs;
  final int? remainderMs;
  final bool? timingConsistent;
  final bool? allPositive;

  factory PhoneTraceSelfCheckSnapshot.fromMap(Map value) {
    const states = {'running', 'draining', 'persisting', 'done', 'cancelled', 'timed_out', 'unavailable', 'failed'};
    final handle = value['run_handle'];
    final state = value['state'];
    final active = value['active'];
    final reason = value['reason'];
    final count = _number(value, 'completed_reads');
    if (value['v'] is! int ||
        value['v'] != 1 ||
        value['kind'] != 'local_read_trace' ||
        value['clock'] != 'android_elapsed_realtime' ||
        handle is! String ||
        handle.isEmpty ||
        handle.length > 256 ||
        !states.contains(state) ||
        active is! bool ||
        active != const {'running', 'draining', 'persisting'}.contains(state) ||
        !const {null, 'cancelled', 'timeout', 'unavailable', 'invalid'}.contains(reason) ||
        count == null ||
        count > 3) {
      _invalid();
    }
    final start = _number(value, 'start_ms');
    final end = _number(value, 'end_ms');
    final elapsed = _number(value, 'elapsed_ms');
    final rawReads = value['reads'];
    if (start == null ||
        rawReads is! List ||
        rawReads.length != 3 ||
        (end == null ? elapsed != null : end < start || elapsed != end - start)) {
      _invalid();
    }
    final reads = List<PhoneTraceSelfCheckRead>.unmodifiable([
      for (var i = 0; i < 3; i++) PhoneTraceSelfCheckRead._parse(rawReads[i], i),
    ]);
    final sum = _number(value, 'sum_ms');
    final remainder = _number(value, 'remainder_ms', signed: true);
    final consistent = value['timing_consistent'];
    final positive = value['all_positive'];
    final complete =
        state == 'done' &&
        count == 3 &&
        end != null &&
        reads.every((read) => read.persisted && read.outcome == 'success');
    if (!complete) {
      if (sum != null || remainder != null || consistent != null || positive != null) _invalid();
    } else {
      final measuredSum = reads.fold<int>(0, (total, read) => total + read.durationMs!);
      var cursor = start;
      var ordered = true;
      for (final read in reads) {
        ordered = ordered && read.startMs! >= cursor && read.endMs! <= end;
        cursor = read.endMs!;
      }
      final measuredRemainder = elapsed! - measuredSum;
      final expected = ordered && measuredRemainder >= 0;
      if (sum != measuredSum ||
          remainder != measuredRemainder ||
          consistent is! bool ||
          consistent != expected ||
          positive != (expected ? reads.every((read) => read.durationMs! > 0) : null)) {
        _invalid();
      }
    }
    return PhoneTraceSelfCheckSnapshot._(
      runHandle: handle,
      state: state as String,
      active: active,
      reason: reason as String?,
      completedReads: count,
      startMs: start,
      endMs: end,
      elapsedMs: elapsed,
      reads: reads,
      sumMs: sum,
      remainderMs: remainder,
      timingConsistent: consistent as bool?,
      allPositive: positive as bool?,
    );
  }
}

class PhoneTraceSelfCheckStart {
  const PhoneTraceSelfCheckStart._(this.runHandle, this.reason);
  final String? runHandle;
  final String? reason;
  factory PhoneTraceSelfCheckStart.fromMap(Map value) {
    if (value['v'] is! int || value['v'] != 1 || value['accepted'] is! bool) _invalid();
    final handle = value['run_handle'];
    final reason = value['reason'];
    if (value['accepted'] == true) {
      if (handle is! String || handle.isEmpty || handle.length > 256 || reason != null) _invalid();
    } else if (handle != null || !const {'busy', 'unavailable', 'invalid'}.contains(reason)) {
      _invalid();
    }
    return PhoneTraceSelfCheckStart._(handle as String?, reason as String?);
  }
}

int? _number(Map value, String key, {bool signed = false}) {
  if (!value.containsKey(key)) _invalid();
  final number = value[key];
  if (number == null) return null;
  if (number is! int || !signed && number < 0) _invalid();
  return number;
}

Never _invalid() => throw const FormatException('Invalid local read trace');
