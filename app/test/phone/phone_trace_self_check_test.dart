import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_app/phone/trace/phone_trace_self_check.dart';

Map<String, Object?> report() => {
  'v': 1,
  'kind': 'local_read_trace',
  'run_handle': 'local-run',
  'clock': 'android_elapsed_realtime',
  'state': 'done',
  'active': false,
  'reason': null,
  'completed_reads': 3,
  'start_ms': 100,
  'end_ms': 112,
  'elapsed_ms': 12,
  'sum_ms': 5,
  'remainder_ms': 7,
  'timing_consistent': true,
  'all_positive': false,
  'reads': [
    for (final (index, start, end) in [(0, 107, 107), (1, 107, 109), (2, 109, 112)])
      {
        'index': index,
        'persisted': true,
        'start_ms': start,
        'end_ms': end,
        'duration_ms': end - start,
        'outcome': 'success',
      },
  ],
};

void main() {
  test('readback preserves measured zero and the scheduling remainder', () {
    final value = PhoneTraceSelfCheckSnapshot.fromMap(report());
    expect(value.reads.map((read) => read.durationMs), [0, 2, 3]);
    expect(value.elapsedMs, 12);
    expect(value.sumMs, 5);
    expect(value.remainderMs, 7);
    expect(value.timingConsistent, isTrue);
    expect(value.allPositive, isFalse);
  });

  test('a stopped prefix retains its known interval and unknown suffix', () {
    final raw = report()
      ..addAll({
        'state': 'cancelled',
        'reason': 'cancelled',
        'completed_reads': 1,
        'sum_ms': null,
        'remainder_ms': null,
        'timing_consistent': null,
        'all_positive': null,
      });
    raw['reads'] = [
      {'index': 0, 'persisted': true, 'start_ms': 107, 'end_ms': 109, 'duration_ms': 2, 'outcome': 'error'},
      for (var i = 1; i < 3; i++)
        {'index': i, 'persisted': false, 'start_ms': null, 'end_ms': null, 'duration_ms': null, 'outcome': null},
    ];
    final value = PhoneTraceSelfCheckSnapshot.fromMap(raw);
    expect(value.reads.map((read) => read.durationMs), [2, null, null]);
    expect(value.sumMs, isNull);
    expect(value.timingConsistent, isNull);
    raw['timing_consistent'] = true;
    expect(() => PhoneTraceSelfCheckSnapshot.fromMap(raw), throwsFormatException);
  });

  test('all three durations and the total may honestly be zero', () {
    final raw = report()..addAll({'end_ms': 100, 'elapsed_ms': 0, 'sum_ms': 0, 'remainder_ms': 0});
    raw['reads'] = [
      for (var i = 0; i < 3; i++)
        {'index': i, 'persisted': true, 'start_ms': 100, 'end_ms': 100, 'duration_ms': 0, 'outcome': 'success'},
    ];
    final value = PhoneTraceSelfCheckSnapshot.fromMap(raw);
    expect(value.timingConsistent, isTrue);
    expect(value.allPositive, isFalse);
    raw['all_positive'] = true;
    expect(() => PhoneTraceSelfCheckSnapshot.fromMap(raw), throwsFormatException);
  });

  test('a stored overlapping set is a failed consistency check, not a pass', () {
    final raw = report()..addAll({'sum_ms': 36, 'remainder_ms': -24, 'timing_consistent': false, 'all_positive': null});
    raw['reads'] = [
      for (var i = 0; i < 3; i++)
        {'index': i, 'persisted': true, 'start_ms': 100, 'end_ms': 112, 'duration_ms': 12, 'outcome': 'success'},
    ];
    final value = PhoneTraceSelfCheckSnapshot.fromMap(raw);
    expect(value.remainderMs, -24);
    expect(value.timingConsistent, isFalse);
    raw['timing_consistent'] = true;
    expect(() => PhoneTraceSelfCheckSnapshot.fromMap(raw), throwsFormatException);
  });

  test('the DTO independently checks the addition and version', () {
    for (final change in [
      {'sum_ms': 6},
      {'elapsed_ms': 13},
      {'remainder_ms': 6},
      {'v': 1.0},
      {'completed_reads': 3.0},
      {'clock': 'wall_clock'},
      {'active': true},
      {'state': 'future_state'},
    ]) {
      expect(() => PhoneTraceSelfCheckSnapshot.fromMap(report()..addAll(change)), throwsFormatException);
    }
  });

  test('three fixed identities are required without filling absent reads with zero', () {
    final raw = report();
    (raw['reads'] as List).removeLast();
    expect(() => PhoneTraceSelfCheckSnapshot.fromMap(raw), throwsFormatException);
    final duplicate = report();
    (duplicate['reads'] as List)[1] = (duplicate['reads'] as List)[0];
    expect(() => PhoneTraceSelfCheckSnapshot.fromMap(duplicate), throwsFormatException);
    final missing = report();
    ((missing['reads'] as List)[0] as Map).remove('duration_ms');
    expect(() => PhoneTraceSelfCheckSnapshot.fromMap(missing), throwsFormatException);
  });

  test('active persistence carries no final arithmetic before readback', () {
    final raw = report()
      ..addAll({
        'state': 'persisting',
        'active': true,
        'sum_ms': null,
        'remainder_ms': null,
        'timing_consistent': null,
        'all_positive': null,
      });
    final value = PhoneTraceSelfCheckSnapshot.fromMap(raw);
    expect(value.active, isTrue);
    expect(value.sumMs, isNull);
  });

  test('start acknowledges a local handle or a bounded refusal', () {
    expect(
      PhoneTraceSelfCheckStart.fromMap({'v': 1, 'accepted': true, 'run_handle': 'local-run'}).runHandle,
      'local-run',
    );
    expect(PhoneTraceSelfCheckStart.fromMap({'v': 1, 'accepted': false, 'reason': 'busy'}).reason, 'busy');
    expect(
      () => PhoneTraceSelfCheckStart.fromMap({'v': 1, 'accepted': false, 'run_handle': 'foreign', 'reason': 'busy'}),
      throwsFormatException,
    );
  });
}
