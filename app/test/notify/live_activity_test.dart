// The live activity in words (lib/notify/live_activity.dart): the pet's mood,
// the conversation it names, the chip, and when it says nothing.

import 'dart:async';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/bots_state.dart' show dsBotApiFactoryProvider, dsBotProvider, dsBotSessionFilterProvider;
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/live_activity_state.dart';
import 'package:dsh_app/state/notify_state.dart';
import 'package:dsh_app/state/session_attention_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PendingMux extends DshMux {
  _PendingMux(super.carrier);

  final controller = StreamController<HostEvent>.broadcast(sync: true);
  List<HostEvent> pending = const [];

  @override
  Stream<HostEvent> get hostEvents => controller.stream;

  @override
  List<HostEvent> get pendingRequests => pending;

  @override
  MuxGeneration? get generation => null;
}

class _PendingClient extends DshClient {
  _PendingClient() : super(DshConnection(Uri.parse('http://127.0.0.1:9')));

  late final _mux = _PendingMux(carrier);

  @override
  _PendingMux get mux => _mux;
}

class _StaticLocal extends LocalConnectionController {
  _StaticLocal(this.connection);
  final HostConnection? connection;

  @override
  Future<HostConnection?> build() async => connection;
}

class _StaticHost extends ActiveHostController {
  _StaticHost(this.host);
  final HostRef host;

  @override
  HostRef build() => host;
}

class _StaticPendingInteractions extends PendingInteractionsController {
  _StaticPendingInteractions(this.initial);
  final Map<String, PendingKind> initial;

  @override
  Map<String, PendingKind> build() => initial;
}

const _local = HostRef.local;
const _ssh = HostRef.ssh('lab');
final _t0 = DateTime(2026, 11, 1, 9);

PetRun _run(String id, {HostRef host = _local, String? root, bool subagent = false, int at = 0, String? title}) =>
    PetRun(
      host,
      id,
      root: root,
      subagent: subagent,
      since: _t0.add(Duration(seconds: at)),
      title: title,
    );

PetState _pet(PetStateName state, {PetTarget? target, bool foreground = false}) =>
    PetState(state: state, target: target, foreground: foreground, packId: 'deepy');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const a = PetTarget(_local, 'a');

  test('nothing runs and nothing waits: nothing to show', () {
    expect(liveActivityOf(pet: _pet(PetStateName.idle), runs: const [], pending: const []), isNull);
    expect(
      liveActivityOf(
        pet: _pet(PetStateName.sleeping, target: a),
        runs: const [],
        pending: const [],
      ),
      isNull,
    );
  });

  test('a run names its conversation and counts from its start', () {
    final live = liveActivityOf(
      pet: _pet(PetStateName.working, target: a),
      runs: [
        _run('a', at: 5, title: '修登录页'),
        _run('sub', root: 'a', subagent: true, at: 2),
      ],
      pending: const [],
    )!;
    expect(live.kind, LiveKind.running);
    expect(live.title, '修登录页');
    expect(live.text, '正在干活');
    expect(live.chip, '干活中');
    expect(live.publicText, 'DSH 正在干活');
    expect(live.mood, PetStateName.working);
    // The subagent started first: the conversation has been at it since then.
    expect(live.since, _t0.add(const Duration(seconds: 2)));
    expect(live.target, a);
  });

  test('other conversations running are counted, across hosts', () {
    final live = liveActivityOf(
      pet: _pet(PetStateName.thinking, target: a),
      runs: [
        _run('a', title: 'A'),
        _run('b'),
        _run('c', host: _ssh),
      ],
      pending: const [],
    )!;
    expect(live.text, '正在思考 · 3 个对话在跑');
  });

  test('titles are masked, and an untitled one says so', () {
    final secret = liveActivityOf(
      pet: _pet(PetStateName.working, target: a),
      runs: [_run('a', title: '部署 sk-abcdefghijklmnopqrstuvwxyz0123')],
      pending: const [],
    )!;
    expect(secret.title, isNot(contains('qrstuvwxyz0123')));
    final untitled = liveActivityOf(
      pet: _pet(PetStateName.working, target: a),
      runs: [_run('a')],
      pending: const [],
    )!;
    expect(untitled.title, isNotEmpty);
  });

  test('a waiting request says which kind and carries its event', () {
    final approval = liveActivityOf(
      pet: _pet(PetStateName.notification, target: a),
      runs: [_run('a', title: 'A')],
      pending: [const PetPending(host: _local, sessionId: 'a', key: 'e1')],
    )!;
    expect(approval.kind, LiveKind.waiting);
    expect(approval.text, '等你确认');
    expect(approval.chip, '待确认');
    expect(approval.eventId, 'e1');
    expect(approval.since, _t0);

    final question = liveActivityOf(
      pet: _pet(PetStateName.notification, target: a),
      runs: [_run('a', title: 'A')],
      pending: [const PetPending(host: _local, sessionId: 'a', key: 'q1', question: true)],
    )!;
    expect(question.chip, '待回答');
    expect(question.eventId, 'q1');
  });

  test('done and failed show only while the app is away, and only when their notifications are on', () {
    final titles = {a: '修登录页'};
    final done = liveActivityOf(
      pet: _pet(PetStateName.attention, target: a),
      runs: const [],
      pending: const [],
      titles: titles,
    )!;
    expect(done.kind, LiveKind.done);
    expect(done.title, '修登录页');
    expect(done.chip, '完成');
    expect(done.since, isNull);

    final failed = liveActivityOf(
      pet: _pet(PetStateName.error, target: a),
      runs: const [],
      pending: const [],
      titles: titles,
    )!;
    expect(failed.kind, LiveKind.failed);

    expect(
      liveActivityOf(
        pet: _pet(PetStateName.attention, target: a, foreground: true),
        runs: const [],
        pending: const [],
      ),
      isNull,
    );
    expect(
      liveActivityOf(
        pet: _pet(PetStateName.attention, target: a),
        runs: const [],
        pending: const [],
        showDone: false,
      ),
      isNull,
    );
    // Another conversation still runs: back to that, keeping its real target, title, and clock.
    final bTarget = const PetTarget(_local, 'b');
    final other = liveActivityOf(
      pet: _pet(PetStateName.attention, target: a, foreground: true),
      runs: [_run('b', title: 'B', at: 7)],
      pending: const [],
    )!;
    expect(other.kind, LiveKind.running);
    expect(other.target, bTarget);
    expect(other.title, 'B');
    expect(other.since, _t0.add(const Duration(seconds: 7)));
    expect(other.hasActiveRuns, isTrue);
    expect(other.badgeCount, 0);

    final failedSuppressed = liveActivityOf(
      pet: _pet(PetStateName.error, target: a),
      runs: [_run('b', title: 'B', at: 12)],
      pending: const [],
      showFailed: false,
    )!;
    expect(failedSuppressed.kind, LiveKind.running);
    expect(failedSuppressed.target, bTarget);
    expect(failedSuppressed.title, 'B');
    expect(failedSuppressed.since, _t0.add(const Duration(seconds: 12)));
  });

  test('titles are remembered from runs, newest kept', () {
    final titles = <PetTarget, String>{};
    learnLiveTitles(titles, [_run('a', title: 'A'), _run('sub', root: 'a', subagent: true, title: 'A'), _run('b')]);
    expect(titles, {a: 'A'});
    learnLiveTitles(titles, [for (var i = 0; i < 40; i++) _run('s$i', title: 'S$i')], max: 32);
    expect(titles.length, 32);
    expect(titles.containsKey(a), isFalse);
    expect(titles[const PetTarget(_local, 's39')], 'S39');
  });

  test('the push carries the pet and the conversation the way native reads it', () {
    final live = liveActivityOf(
      pet: _pet(PetStateName.working, target: a),
      runs: [_run('a', title: 'A')],
      pending: const [],
    )!;
    final map = LivePush(enabled: true, packId: 'deepy', activity: live).toMap();
    expect(map['enabled'], true);
    expect(map['packId'], 'deepy');
    final activity = map['activity']! as Map<String, Object?>;
    expect(activity['kind'], 'running');
    expect(activity['mood'], 'working');
    expect(activity['sessionId'], 'a');
    expect(activity['host'], _local.encode());
    expect(activity['sinceMs'], _t0.millisecondsSinceEpoch);
    expect(const LivePush(enabled: false).toMap(), {'enabled': false});
  });

  test('hasActiveRuns and badgeCount track concurrent runs across done/running/waiting', () {
    final single = liveActivityOf(
      pet: _pet(PetStateName.working, target: a),
      runs: [_run('a', title: 'A')],
      pending: const [],
    )!;
    expect(single.hasActiveRuns, isTrue);
    expect(single.badgeCount, 0);

    final multi = liveActivityOf(
      pet: _pet(PetStateName.working, target: a),
      runs: [_run('a', title: 'A'), _run('b', title: 'B'), _run('c', host: _ssh, title: 'C')],
      pending: const [],
    )!;
    expect(multi.hasActiveRuns, isTrue);
    expect(multi.badgeCount, 2);

    final doneWithAnotherRunning = liveActivityOf(
      pet: _pet(PetStateName.attention, target: a),
      runs: [_run('b', title: 'B')],
      pending: const [],
      titles: {a: 'A'},
    )!;
    expect(doneWithAnotherRunning.kind, LiveKind.done);
    expect(doneWithAnotherRunning.hasActiveRuns, isTrue);
    expect(doneWithAnotherRunning.badgeCount, 1);

    final doneIdle = liveActivityOf(
      pet: _pet(PetStateName.attention, target: a),
      runs: const [],
      pending: const [],
      titles: {a: 'A'},
    )!;
    expect(doneIdle.hasActiveRuns, isFalse);
    expect(doneIdle.badgeCount, 0);
  });

  test('focusChip stays concise (<= 6 chars) in both Chinese and English', () {
    addTearDown(() => AppLocale.use(AppLocale.zhCN));
    for (final locale in [AppLocale.zhCN, AppLocale.en]) {
      AppLocale.use(locale);
      final cases = [
        liveActivityOf(pet: _pet(PetStateName.thinking, target: a), runs: [_run('a')], pending: const [])!,
        liveActivityOf(pet: _pet(PetStateName.working, target: a), runs: [_run('a')], pending: const [])!,
        liveActivityOf(pet: _pet(PetStateName.juggling, target: a), runs: [_run('a')], pending: const [])!,
        liveActivityOf(pet: _pet(PetStateName.sweeping, target: a), runs: [_run('a')], pending: const [])!,
        liveActivityOf(
          pet: _pet(PetStateName.notification, target: a),
          runs: [_run('a')],
          pending: [const PetPending(host: _local, sessionId: 'a', key: 'e1')],
        )!,
        liveActivityOf(
          pet: _pet(PetStateName.notification, target: a),
          runs: [_run('a')],
          pending: [const PetPending(host: _local, sessionId: 'a', key: 'q1', question: true)],
        )!,
        liveActivityOf(pet: _pet(PetStateName.attention, target: a), runs: const [], pending: const [])!,
        liveActivityOf(pet: _pet(PetStateName.error, target: a), runs: const [], pending: const [])!,
      ];
      for (final item in cases) {
        expect(item.focusChip, isNotNull);
        expect(item.focusChip!.runes.length, inInclusiveRange(1, 6), reason: '${locale.languageCode}: ${item.focusChip}');
      }
    }
  });

  test('waiting approval carries requestId & button labels; plan review and synthetic keys omit requestId', () {
    final approval = liveActivityOf(
      pet: _pet(PetStateName.notification, target: a),
      runs: [_run('a', title: 'A')],
      pending: [const PetPending(host: _local, sessionId: 'a', key: 'req-42', approvable: true)],
    )!;
    expect(approval.eventId, 'req-42');
    expect(approval.requestId, 'req-42');
    expect(approval.approveLabel, appL10n.liveApprove);
    expect(approval.declineLabel, appL10n.liveDecline);

    final planReview = liveActivityOf(
      pet: _pet(PetStateName.notification, target: a),
      runs: [_run('a', title: 'A')],
      pending: [const PetPending(host: _local, sessionId: 'a', key: 'plan-1', question: false, approvable: false)],
    )!;
    expect(planReview.chip, '待确认');
    expect(planReview.eventId, 'plan-1');
    expect(planReview.requestId, isNull);
    expect(planReview.approveLabel, isNull);

    final synthetic = liveActivityOf(
      pet: _pet(PetStateName.notification, target: a),
      runs: [_run('a', title: 'A')],
      pending: [const PetPending(host: _local, sessionId: 'a', key: 'approval', approvable: false, syntheticKey: true)],
    )!;
    expect(synthetic.eventId, isNull);
    expect(synthetic.requestId, isNull);
  });

  test('petPendingProvider watches both local and remote hosts with real eventIds and maps plan fallback cleanly', () async {
    final localClient = _PendingClient();
    final remoteClient = _PendingClient();
    addTearDown(() async {
      await localClient.mux.controller.close();
      await remoteClient.mux.controller.close();
      await localClient.close();
      await remoteClient.close();
    });
    localClient.mux.pending = const [
      ApprovalRequestedEvent(ApprovalRequest(eventId: 'local-ev-9', sessionId: 's-local', toolName: 'bash', callId: 'c1')),
    ];
    remoteClient.mux.pending = const [
      UserQuestionRequestedEvent(
        UserQuestionRequest(
          eventId: 'remote-plan-3',
          sessionId: 's-plan',
          questions: [UserQuestion(id: 'q', question: 'Proceed?', intent: {'kind': 'plan-review'})],
        ),
      ),
    ];
    final localConn = HostConnection(client: localClient, label: '本机', isLocal: true);
    final remoteConn = HostConnection(client: remoteClient, label: '远程', isLocal: false, kind: HostKind.ssh, hostId: 'lab');

    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _StaticHost(_ssh)),
        pendingSettleProvider.overrideWithValue(Duration.zero),
        localConnectionProvider.overrideWith(() => _StaticLocal(localConn)),
        activeConnectionProvider.overrideWithValue(AsyncData(remoteConn)),
        pendingInteractionsProvider.overrideWith(() => _StaticPendingInteractions(const {'fallback-plan': PendingKind.plan})),
      ],
    );
    addTearDown(container.dispose);

    // Let async localConnectionProvider resolve.
    await container.read(localConnectionProvider.future);
    final pending = container.read(petPendingProvider);

    final localItem = pending.singleWhere((p) => p.host == _local && p.sessionId == 's-local');
    expect(localItem.realEventId, 'local-ev-9');
    expect(localItem.question, isFalse);
    expect(localItem.approvable, isTrue);

    final remotePlan = pending.singleWhere((p) => p.host == _ssh && p.sessionId == 's-plan');
    expect(remotePlan.realEventId, 'remote-plan-3');
    expect(remotePlan.question, isFalse);
    expect(remotePlan.approvable, isFalse);

    final fallbackPlan = pending.singleWhere((p) => p.host == _ssh && p.sessionId == 'fallback-plan');
    expect(fallbackPlan.question, isFalse);
    expect(fallbackPlan.syntheticKey, isTrue);
    expect(fallbackPlan.realEventId, isNull);
  });

  test('petPendingProvider handles null focus and deduplicates focused hostPending item', () {
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _StaticHost(_local)),
        petHostPendingProvider.overrideWith(
          () => _StaticHostPending(const [
            PetPending(host: _local, sessionId: 's-focus', key: 'ev-1', detail: 'run bash'),
            PetPending(host: _local, sessionId: 's-other', key: 'ev-2', question: true),
          ]),
        ),
        pendingInteractionsProvider.overrideWith(
          () => _StaticPendingInteractions(const {'s-focus': PendingKind.approval, 's-fallback': PendingKind.question}),
        ),
      ],
    );
    addTearDown(container.dispose);

    // Null focus keeps all hostPending items plus uncovered fallback entries.
    final withoutFocus = container.read(petPendingProvider);
    expect(withoutFocus.map((p) => (p.sessionId, p.key)), [
      ('s-focus', 'ev-1'),
      ('s-other', 'ev-2'),
      ('s-fallback', 'question'),
    ]);

    // Focused session without a waitingKey takes the same non-dedup path as null focus.
    container.read(petFocusProvider.notifier).report(const PetFocus(host: _local, sessionId: 's-focus'));
    final withoutOwn = container.read(petPendingProvider);
    expect(withoutOwn.map((p) => (p.sessionId, p.key)), [
      ('s-focus', 'ev-1'),
      ('s-other', 'ev-2'),
      ('s-fallback', 'question'),
    ]);

    // Focused waiting item leads the list, carries matched host detail, and is not duplicated.
    container.read(petFocusProvider.notifier).report(
      const PetFocus(
        host: _local,
        sessionId: 's-focus',
        waitingKey: 'ev-1',
        waitingApprovable: true,
      ),
    );
    final withFocus = container.read(petPendingProvider);
    expect(withFocus.map((p) => (p.sessionId, p.key)), [
      ('s-focus', 'ev-1'),
      ('s-other', 'ev-2'),
      ('s-fallback', 'question'),
    ]);
    expect(withFocus.first.approvable, isTrue);
    expect(withFocus.first.detail, 'run bash');
  });

  test('petSignalsProvider filters out DS Bot owned sessions while keeping normal sessions', () {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(
      overrides: [
        dsBotSessionFilterProvider.overrideWithValue((host, sessionId) => host == _local && sessionId == 'bot-hidden'),
        petRunsProvider.overrideWith(() => _StaticRuns([_run('bot-hidden', title: 'Bot'), _run('normal', title: 'User')])),
        petPendingProvider.overrideWithValue(const [
          PetPending(host: _local, sessionId: 'bot-hidden', key: 'e-bot'),
          PetPending(host: _local, sessionId: 'normal', key: 'e-user'),
        ]),
      ],
    );
    addTearDown(container.dispose);
    final signals = container.read(petSignalsProvider);
    expect(signals.runs.map((r) => r.sessionId), ['normal']);
    expect(signals.pending.map((p) => p.sessionId), ['normal']);
  });

  test('petSignalsProvider stays passive and never eagerly opens dsBotProvider when DS Bot is unmounted', () {
    SharedPreferences.setMockInitialValues({});
    var apiFactoryCalls = 0;
    final client = _PendingClient();
    addTearDown(() async {
      await client.mux.controller.close();
      await client.close();
    });
    final conn = HostConnection(client: client, label: '本机', isLocal: true);
    final container = ProviderContainer(
      overrides: [
        activeConnectionProvider.overrideWithValue(AsyncData(conn)),
        dsBotApiFactoryProvider.overrideWithValue((_) {
          apiFactoryCalls++;
          return null;
        }),
        petRunsProvider.overrideWith(() => _StaticRuns([_run('normal', title: 'User')])),
        petPendingProvider.overrideWithValue(const []),
      ],
    );
    addTearDown(container.dispose);

    final signals = container.read(petSignalsProvider);
    expect(signals.runs.map((r) => r.sessionId), ['normal']);
    expect(container.exists(dsBotProvider), isFalse);
    expect(apiFactoryCalls, 0);
  });

  test('LiveSystemStatus parses diagnostic fields and NotifyChannel sends fresh/forceRefresh/updateChannels/liveStop', () async {
    final parsed = LiveSystemStatus.fromMap({
      'supported': true,
      'allowed': false,
      'settings': true,
      'channelBlocked': true,
      'canPromote': false,
      'focusAllowed': false,
      'focusNeedsEnable': true,
      'promotable': true,
      'backend': 'android16+xiaomi_focus',
      'vendor': 'xiaomi',
      'sdk': 36,
    });
    expect(parsed.channelBlocked, isTrue);
    expect(parsed.canPromote, isFalse);
    expect(parsed.focusAllowed, isFalse);
    expect(parsed.focusNeedsEnable, isTrue);
    expect(parsed.promotable, isTrue);
    expect(parsed.backend, 'android16+xiaomi_focus');
    expect(parsed.vendor, 'xiaomi');
    expect(parsed.sdk, 36);

    const methods = MethodChannel('test/live-wire-b');
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      if (call.method == 'liveStatus') return {'supported': true, 'allowed': true, 'backend': 'android16'};
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(methods, null));

    final channel = NotifyChannel(methods: methods);
    await channel.liveStatus(fresh: true);
    expect(calls.last.method, 'liveStatus');
    expect(calls.last.arguments, {'fresh': true});

    await channel.refreshLive(const LivePush(enabled: true));
    expect(calls.last.method, 'live');
    expect(calls.last.arguments, {'enabled': true, 'forceRefresh': true});

    await channel.refreshChannels(locale: 'en');
    expect(calls.last.method, 'updateChannels');
    expect(calls.last.arguments, {'locale': 'en'});

    final stops = <(String?, String?)>[];
    channel.onLiveStop((host, session) async {
      stops.add((host, session));
      return true;
    });
    const codec = StandardMethodCodec();
    await messenger.handlePlatformMessage(
      methods.name,
      codec.encodeMethodCall(const MethodCall('liveStop', {'host': '{"kind":"local","id":"local"}', 'sessionId': 's1'})),
      (_) {},
    );
    await messenger.handlePlatformMessage(
      methods.name,
      codec.encodeMethodCall(const MethodCall('liveStop')),
      (_) {},
    );
    expect(stops, [('{"kind":"local","id":"local"}', 's1'), (null, null)]);
  });

  test('Android livePushProvider sends target-matched canStop eligibility and LivePush serializes it', () {
    SharedPreferences.setMockInitialValues({});
    final live = liveActivityOf(
      pet: _pet(PetStateName.working, target: a),
      runs: [_run('a', title: 'A')],
      pending: const [],
    )!;
    expect(const LivePush(enabled: true).toMap().containsKey('canStop'), isFalse);
    expect(LivePush(enabled: true, activity: live, canStop: false).toMap(), containsPair('canStop', false));
    expect(LivePush(enabled: true, activity: live, canStop: true).toMap(), containsPair('canStop', true));

    bool? androidCanStop(PetState pet) {
      final c = ProviderContainer(
        overrides: [
          operatingSystemProvider.overrideWithValue('android'),
          notifyPrefsProvider.overrideWith(_StaticNotifyPrefs.new),
          liveActivityProvider.overrideWithValue(live),
          petStateProvider.overrideWithValue(pet),
        ],
      );
      addTearDown(c.dispose);
      return c.read(livePushProvider).canStop;
    }

    expect(androidCanStop(const PetState(target: a, canStop: true)), isTrue);
    expect(androidCanStop(const PetState(target: a)), isFalse);
    expect(androidCanStop(const PetState(target: PetTarget(_ssh, 'a'), canStop: true)), isFalse);
    expect(androidCanStop(const PetState(canStop: true)), isFalse);
  });
}

class _StaticNotifyPrefs extends NotifyPrefsController {
  @override
  NotifyPrefs build() => const NotifyPrefs(loaded: true);
}

class _StaticRuns extends PetRunsController {
  _StaticRuns(this.initial);
  final List<PetRun> initial;

  @override
  List<PetRun> build() => initial;
}

class _StaticHostPending extends PetHostPendingController {
  _StaticHostPending(this.initial);
  final List<PetPending> initial;

  @override
  List<PetPending> build() => initial;
}
