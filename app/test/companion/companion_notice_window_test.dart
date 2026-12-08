import 'dart:async';
import 'dart:ffi';

import 'package:dsh_app/companion/companion_elapsed_clock.dart';
import 'package:dsh_app/companion/companion_notice_triage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'companion_notice_triage_test.dart' show FakeCompanionNotices;

class _PendingChannel extends FakeCompanionNotices {
  static const wire = MethodChannel('test/companion-notice-window');
  final native = CompanionNoticeChannel(wire);

  @override
  Future<List<CompanionNoticePending>> pending() => native.pending();
}

class _Counter implements CompanionNoticeModelTransport {
  final calls = <String>[];

  @override
  bool get configured => true;

  @override
  void cancel() {}

  @override
  Future<List<CompanionNoticeDecision>> classify(
    CompanionNoticeBatch batch, {
    required bool Function() current,
    required Future<bool> Function() authorize,
    required bool Function() reserve,
    required String Function(String kind, String value) fingerprint,
  }) async {
    if (current() && await authorize() && reserve()) calls.add(batch.items.single.key);
    return [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final forward in [false, true]) {
    test('a wall correction while awaiting pending preserves notice age (forward=$forward)', () async {
      final ticks = CompanionBootTimeClock.open();
      final age = Duration(seconds: forward ? 1 : 21);
      var wall = DateTime(2026, 12, 9);
      final published = wall.subtract(age);
      final channel = _PendingChannel();
      final counter = _Counter();
      final sampled = Completer<void>();
      final returned = Completer<void>();
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final first = ticks.readMilliseconds() - age.inMilliseconds;
      messenger.setMockMethodCallHandler(_PendingChannel.wire, (call) async {
        expect(call.method, 'notices.pending');
        final at = wall.millisecondsSinceEpoch - (ticks.readMilliseconds() - first);
        if (!sampled.isCompleted) {
          sampled.complete();
          await returned.future;
        }
        return [
          if (channel.inbox.isNotEmpty) {'pkg': 'a', 'key': 'key', 'atMs': at, 'queuedElapsedMs': first},
        ];
      });
      final triage = CompanionNoticeTriage(
        channel: channel,
        rate: CompanionNoticeRate(sqlite3.openInMemory()),
        model: counter,
        deliver: (_) {},
        onFailure: (_) {},
        now: () => wall,
      );
      try {
        channel.post('a', 'key', published, '消息');
        triage.start();
        await sampled.future.timeout(const Duration(seconds: 3));
        wall = wall.add(Duration(hours: forward ? 1 : -1));
        returned.complete();
        await pumpEventQueue();
        expect(counter.calls, forward ? isEmpty : ['key']);
        triage.wake();
        await pumpEventQueue();
        expect(counter.calls, forward ? isEmpty : ['key']);
      } finally {
        if (!returned.isCompleted) returned.complete();
        await triage.close();
        await channel.events.close();
        messenger.setMockMethodCallHandler(_PendingChannel.wire, null);
      }
    }, skip: !CompanionBootTimeClock.supportsAbi(Abi.current()) ? 'Requires native Android/Linux BOOTTIME' : false);
  }

  for (final sample in [
    (name: 'long reply after rollback', stamp: 1000, elapsed: 36_000, wallDelay: -3_600_000, age: 1_000, ready: true),
    (name: 'one millisecond before ready', stamp: 1000, elapsed: 20_999, wallDelay: 0, age: 2_000, ready: false),
    (name: 'exactly ready', stamp: 1000, elapsed: 21_000, wallDelay: 0, age: 2_000, ready: true),
    (name: 'older native reply', stamp: null, elapsed: 2000, wallDelay: 0, age: 21_000, ready: true),
    (name: 'elapsed clock unavailable', stamp: 1000, elapsed: -1, wallDelay: 0, age: 21_000, ready: true),
    (name: 'elapsed origin in the future', stamp: 9000, elapsed: 2000, wallDelay: 0, age: 1000, ready: false),
  ]) {
    test('notices keep their first-arrival window with ${sample.name}', () async {
      final channel = _PendingChannel();
      final model = _Counter();
      var wall = DateTime(2026, 12, 9);
      final published = wall.subtract(Duration(milliseconds: sample.age));
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var firstRead = true;
      messenger.setMockMethodCallHandler(_PendingChannel.wire, (call) async {
        final at = wall.millisecondsSinceEpoch - sample.age;
        if (firstRead) {
          firstRead = false;
          wall = wall.add(Duration(milliseconds: sample.wallDelay));
        }
        return [
          if (channel.inbox.isNotEmpty)
            {'pkg': 'a', 'key': 'key', 'atMs': at, if (sample.stamp != null) 'queuedElapsedMs': sample.stamp},
        ];
      });
      final triage = CompanionNoticeTriage(
        channel: channel,
        rate: CompanionNoticeRate(sqlite3.openInMemory()),
        model: model,
        deliver: (_) {},
        onFailure: (_) {},
        now: () => wall,
        elapsedMilliseconds: () => sample.elapsed,
      );
      try {
        channel.post('a', 'key', published, '消息');
        triage.start();
        await pumpEventQueue();
        expect(model.calls, sample.ready ? ['key'] : isEmpty);
        triage.wake();
        await pumpEventQueue();
        expect(model.calls, sample.ready ? ['key'] : isEmpty);
      } finally {
        await triage.close();
        await channel.events.close();
        messenger.setMockMethodCallHandler(_PendingChannel.wire, null);
      }
    });
  }
}
