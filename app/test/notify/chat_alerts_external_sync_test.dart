import 'dart:async';

import 'package:dsh_app/notify/chat_alerts.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/dsh_client/test/support/companion_signal_host.dart';
import 'support.dart';

class _LiveProbeSource extends DshAlertSource {
  _LiveProbeSource(super.client);
  List<SessionSummary> sessions = [session('s', title: 'Live Task')];
  int listCalls = 0;
  int turnReads = 0;
  Completer<TurnOutcome?>? pausedTurn;
  TurnOutcome? defaultOutcome;

  @override
  Future<List<SessionSummary>> listSessions() async {
    listCalls++;
    return sessions;
  }

  @override
  Future<TurnOutcome?> lastTurn(String sessionId) {
    turnReads++;
    if (pausedTurn != null) return pausedTurn!.future;
    return Future.value(defaultOutcome);
  }
}

SessionSummary externalColdSession(String id, {DateTime? updatedAt}) => SessionSummary.fromJson({
  'sessionId': id,
  'updatedAt': (updatedAt ?? DateTime.utc(2026, 12, 18, 9, 12, 47)).millisecondsSinceEpoch,
  'running': false,
  'blank': false,
  'agentAvailable': false,
  'cwd': r'D:\code\workspace-a',
});

void main() {
  test('computer host polls and alerts for external Desktop turn completions even with frozen updatedAt', () async {
    final source = FakeAlertSource();
    final alerts = <ChatAlert>[];
    final createdAt = DateTime.utc(2026, 12, 18, 9, 12, 47);

    // Pre-existing external session already completed turn 1 before connect: initial seed must not alert.
    source.sessions = [
      session('normal-1', title: 'Normal'),
      externalColdSession('ext-1', updatedAt: createdAt),
    ];
    source.outcomes['ext-1'] = outcome(10, 'completed', reply: 'Earlier desktop turn', title: 'Desktop Chat');

    final tracker = HostAlertTracker(
      host: const HostRef.computer('pc-win'),
      source: source,
      onAlert: alerts.add,
      onWithdraw: (_, _, _) {},
      onSessionGone: (_, _) {},
      announceDelay: Duration.zero,
      externalPollInterval: const Duration(milliseconds: 80),
    )..start();
    addTearDown(tracker.dispose);

    await settle();
    expect(alerts, isEmpty, reason: 'initial seed records turn 1 seq without false-alerting');
    expect(source.lastTurnCalls.toSet(), {'ext-1'}, reason: 'normal indexed session is never probed');

    // User sends turn 2 in DSH Desktop: updatedAt stays frozen at createdAt and no SessionStatusEvent arrives.
    source.outcomes['ext-1'] = outcome(22, 'completed', reply: 'Second turn finished in Desktop', title: 'Desktop Chat');
    for (var i = 0; i < 20 && alerts.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    await settle();

    expect(alerts, hasLength(1));
    expect(alerts.single.sessionId, 'ext-1');
    expect(alerts.single.kind, AlertKind.done);
    expect(alerts.single.text, '已完成 · Second turn finished in Desktop');

    // Further polls without a new turn seq must not emit duplicate alerts.
    await Future<void>.delayed(const Duration(milliseconds: 180));
    await settle();
    expect(alerts, hasLength(1));
  });

  test('new external Desktop session alerts once turn/end lands after starting in-progress', () async {
    final source = FakeAlertSource()..sessions = [session('normal-1', title: 'Normal')];
    final alerts = <ChatAlert>[];
    final tracker = HostAlertTracker(
      host: const HostRef.computer('pc-win'),
      source: source,
      onAlert: alerts.add,
      onWithdraw: (_, _, _) {},
      onSessionGone: (_, _) {},
      announceDelay: Duration.zero,
      externalPollInterval: const Duration(milliseconds: 50),
    )..start();
    addTearDown(tracker.dispose);

    await settle();
    expect(alerts, isEmpty);

    // Session appears while turn 1 is still running (no turn/end yet -> lastTurn returns null).
    source.sessions = [
      session('normal-1', title: 'Normal'),
      externalColdSession('ext-new', updatedAt: DateTime.utc(2026, 12, 18, 9, 20)),
    ];
    source.outcomes['ext-new'] = null;
    for (var i = 0; i < 20 && !source.lastTurnCalls.contains('ext-new'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    await settle();
    expect(alerts, isEmpty);

    // Turn 1 completes while updatedAt stays frozen at 09:20.
    source.outcomes['ext-new'] = outcome(15, 'completed', reply: 'All set', title: 'New Desktop Chat');
    for (var i = 0; i < 20 && alerts.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    await settle();
    expect(alerts, hasLength(1));
    expect(alerts.single.sessionId, 'ext-new');
    expect(alerts.single.endSeq, 15);
  });

  test('external cold probes are capped to the 5 newest sessions', () async {
    final source = FakeAlertSource()
      ..sessions = [
        for (var i = 0; i < 8; i++)
          externalColdSession('ext-$i', updatedAt: DateTime.utc(2026, 12, 18, 9, i)),
      ];
    final alerts = <ChatAlert>[];
    final tracker = HostAlertTracker(
      host: const HostRef.computer('pc-win'),
      source: source,
      onAlert: alerts.add,
      onWithdraw: (_, _, _) {},
      onSessionGone: (_, _) {},
      announceDelay: Duration.zero,
      externalPollInterval: Duration.zero,
    )..start();
    addTearDown(tracker.dispose);

    await settle();
    expect(source.lastTurnCalls.toSet(), {'ext-7', 'ext-6', 'ext-5', 'ext-4', 'ext-3'});
    expect(alerts, isEmpty);
  });

  test('periodic poll does not interrupt an in-flight live lastTurn or downgrade freshness to reconciled', () async {
    final host = await CompanionSignalTestHost.start();
    addTearDown(host.close);
    final client = await host.connect();
    addTearDown(client.close);

    final liveSource = _LiveProbeSource(client);
    final alerts = <ChatAlert>[];
    final tracker = HostAlertTracker(
      host: const HostRef.computer('pc-win'),
      source: liveSource,
      onAlert: alerts.add,
      onWithdraw: (_, _, _) {},
      onSessionGone: (_, _) {},
      announceDelay: Duration.zero,
      externalPollInterval: const Duration(milliseconds: 30),
    )..start();
    addTearDown(tracker.dispose);

    // Wait for mux `$events` ready frame and initial seed.
    for (var i = 0; i < 40 && !liveSource.connected; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await settle();

    // Pause the live idle turn read while periodic polls tick repeatedly.
    liveSource.pausedTurn = Completer<TurnOutcome?>();
    await host.proof(client, session: 's', running: true);
    await settle();
    await host.proof(client, session: 's', running: false);
    for (var i = 0; i < 40 && liveSource.turnReads < 1; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(liveSource.turnReads, 1);

    final callsBeforePoll = liveSource.listCalls;
    for (var i = 0; i < 20 && liveSource.listCalls < callsBeforePoll + 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(liveSource.listCalls, greaterThanOrEqualTo(callsBeforePoll + 2));
    expect(liveSource.turnReads, 1, reason: 'periodic poll must not re-issue or hijack an in-flight live read');

    liveSource.pausedTurn!.complete(outcome(42, 'completed', reply: 'Live finish', title: 'Live Task'));
    await settle();

    expect(alerts, hasLength(1));
    expect(alerts.single.sessionId, 's');
    expect(alerts.single.signalFreshness, 'live');
    expect(liveSource.turnReads, 1);
  });

  test('historical external cold sessions beyond top 5 do not false-alert when promoted into top 5', () async {
    final source = FakeAlertSource()
      ..sessions = [
        for (var i = 0; i < 6; i++)
          externalColdSession('ext-$i', updatedAt: DateTime.utc(2026, 12, 18, 9, i)),
      ];
    for (var i = 0; i < 6; i++) {
      source.outcomes['ext-$i'] = outcome(10 + i, 'completed', reply: 'Old turn $i', title: 'Old $i');
    }

    final alerts = <ChatAlert>[];
    final tracker = HostAlertTracker(
      host: const HostRef.computer('pc-win'),
      source: source,
      onAlert: alerts.add,
      onWithdraw: (_, _, _) {},
      onSessionGone: (_, _) {},
      announceDelay: Duration.zero,
      externalPollInterval: const Duration(milliseconds: 40),
    )..start();
    addTearDown(tracker.dispose);

    await settle();
    expect(alerts, isEmpty);
    expect(source.lastTurnCalls.toSet(), {'ext-5', 'ext-4', 'ext-3', 'ext-2', 'ext-1'});

    // Opening ext-5 in DSH Go upgrades it out of external-cold, promoting historical ext-0 into the top 5.
    source.sessions = [
      session('ext-5', title: 'Opened', updatedAt: DateTime.utc(2026, 12, 18, 9, 5)),
      for (var i = 0; i < 5; i++)
        externalColdSession('ext-$i', updatedAt: DateTime.utc(2026, 12, 18, 9, i)),
    ];
    for (var i = 0; i < 20 && !source.lastTurnCalls.contains('ext-0'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    await settle();
    expect(source.lastTurnCalls, contains('ext-0'));
    expect(alerts, isEmpty, reason: 'promoted historical session must be seeded quietly without alerting');

    // A genuinely new turn later completed on ext-0 must alert normally.
    source.outcomes['ext-0'] = outcome(99, 'completed', reply: 'Fresh turn on ext-0', title: 'Old 0');
    for (var i = 0; i < 20 && alerts.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    await settle();
    expect(alerts, hasLength(1));
    expect(alerts.single.sessionId, 'ext-0');
    expect(alerts.single.endSeq, 99);
  });

  test('periodic poll self-heals when initial listSessions fails transiently without false alerts', () async {
    var listAttempts = 0;
    final flaky = _TransientListSource(() {
      listAttempts++;
      if (listAttempts == 1) throw const DshTransportException('initial hiccup');
    })
      ..sessions = [externalColdSession('ext-1', updatedAt: DateTime.utc(2026, 12, 18, 9, 0))]
      ..outcomes['ext-1'] = outcome(10, 'completed', reply: 'Before connect', title: 'Desktop');

    final alerts = <ChatAlert>[];
    final tracker = HostAlertTracker(
      host: const HostRef.computer('pc-win'),
      source: flaky,
      onAlert: alerts.add,
      onWithdraw: (_, _, _) {},
      onSessionGone: (_, _) {},
      announceDelay: Duration.zero,
      externalPollInterval: const Duration(milliseconds: 40),
    )..start();
    addTearDown(tracker.dispose);

    // Wait for initial failure + first self-healing seed poll.
    for (var i = 0; i < 20 && flaky.lastTurnCalls.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    await settle();
    expect(listAttempts, greaterThanOrEqualTo(2));
    expect(alerts, isEmpty, reason: 'self-healed initial seed must not false-alert');

    // Subsequent new completion alerts cleanly.
    flaky.outcomes['ext-1'] = outcome(25, 'completed', reply: 'After self-heal', title: 'Desktop');
    for (var i = 0; i < 20 && alerts.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    await settle();
    expect(alerts, hasLength(1));
    expect(alerts.single.endSeq, 25);
  });
}

class _TransientListSource extends FakeAlertSource {
  _TransientListSource(this.beforeList);
  final void Function() beforeList;

  @override
  Future<List<SessionSummary>> listSessions() async {
    beforeList();
    return super.listSessions();
  }
}
