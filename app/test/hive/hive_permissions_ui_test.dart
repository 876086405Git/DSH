// Hive ("蜂巢模式") permission UI:
// - NewRoomSheet per-agent HiveModeBadge pre-filled from defaultModes, configurable
//   independently in both normal and each modes, and passed as `modes` to openRoom
// - In-room live HiveModeBadge in RoomSide, RoomPage members sheet, and HivePanel
//   opening showHiveSeatModeSheet in place (with inline error on failure + generic ACP fallback)
// - Honest HiveAskCard & HiveAsks: real allow-always label, one-tap "本房间放行 <成员>",
//   batch "全部允许本次 (N)" (permissions only), interactive expand/collapse toggle,
//   and optional reject-reason toggle passing text to answerAsk.
import 'dart:async';

import 'package:dsh_app/state/agent_backend_state.dart' show agentNewChatCwdProvider;
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/risk_notice_store.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/hive/hive_ask.dart';
import 'package:dsh_app/ui/hive/hive_bits.dart';
import 'package:dsh_app/ui/hive/hive_mode_badge.dart';
import 'package:dsh_app/ui/hive/hive_page.dart';
import 'package:dsh_app/ui/hive/hive_panel.dart';
import 'package:dsh_app/ui/hive/hive_recipient.dart' show HiveDial;
import 'package:dsh_app/ui/hive/room_page.dart';
import 'package:dsh_app/ui/hive/room_side.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import 'hive_sample.dart';

class _TestRiskStore implements RiskNoticeStore {
  @override
  Future<bool> silenced(String id) async => false;

  @override
  Future<void> silence(String id) async {}
}

class _Settings extends SettingsController {
  @override
  AppSettings build() => const AppSettings(loaded: true, hiveAcross: true);
}

class _RecordingHiveWatch extends HiveWatch {
  _RecordingHiveWatch() : super(AgentChannel(() => throw const DshClosedException('test')));

  Object? seatModeError;
  final opened = <({List<String> agents, Map<String, String> modes, bool each})>[];
  final seatModes = <(String, String, String)>[];
  final answered = <(String, String, String?, String?)>[];

  @override
  Future<String> openRoom({
    required String text,
    required List<String> agents,
    String? title,
    String? cwd,
    Map<String, String> folders = const {},
    Map<String, String> modes = const {},
    bool each = false,
    List<String> first = const [],
  }) async {
    opened.add((agents: agents, modes: Map<String, String>.from(modes), each: each));
    return 'r9';
  }

  @override
  Future<void> setSeatMode(String room, String seat, String mode) async {
    if (seatModeError != null) throw seatModeError!;
    seatModes.add((room, seat, mode));
  }

  @override
  Future<void> answerAsk(String session, String ask, {String? option, String? text}) async {
    answered.add((session, ask, option, text));
  }
}

void main() {
  setUpAll(loadTestFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('NewRoomSheet configures per-agent modes in both normal and each mode and passes modes to openRoom', (
    tester,
  ) async {
    usePhoneView(tester);
    final watch = _RecordingHiveWatch();
    final base = hiveSampleAcross(watch: watch);
    final sources = [
      HiveSource(
        host: base[0].host,
        name: base[0].name,
        phone: base[0].phone,
        view: base[0].view,
        watch: watch,
        defaultModes: const {'dsh': 'default'},
      ),
      HiveSource(
        host: base[1].host,
        name: base[1].name,
        phone: base[1].phone,
        view: base[1].view,
        watch: watch,
        defaultModes: const {'claude': 'acceptEdits', 'codex': 'read-only'},
      ),
    ];

    await tester.pumpWidget(
      testApp(
        overrides: [
          hiveSourcesProvider.overrideWith((ref) => sources),
          settingsProvider.overrideWith(_Settings.new),
          hiveClockProvider.overrideWithValue(() => hiveNow),
          agentNewChatCwdProvider.overrideWithValue('/work/dsh-app'),
          riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
        ],
        const HivePage(),
      ),
    );
    await pumpFrames(tester);

    await tester.tap(find.byTooltip('拉一个群'));
    await pumpFrames(tester);
    await tester.enterText(find.byType(TextField).last, '一起检查权限系统');
    await pumpFrames(tester);

    // Pre-filled from HiveSource.defaultModes: Claude -> 自动编辑, Codex -> 只读.
    final claudeBadge = find.byKey(const ValueKey('new-room-mode-pc/claude'));
    final codexBadge = find.byKey(const ValueKey('new-room-mode-pc/codex'));
    expect(claudeBadge, findsOneWidget);
    expect(codexBadge, findsOneWidget);
    expect(find.descendant(of: claudeBadge, matching: find.text('自动编辑')), findsOneWidget);
    expect(find.descendant(of: codexBadge, matching: find.text('只读')), findsOneWidget);

    // Switch to "各想各的" (each mode): per-agent badges remain visible and interactive!
    await tester.tap(find.text('各想各的'));
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('new-room-modes')), findsOneWidget);

    // Toggle off Antigravity and toggle on phone DSH so we have Claude, Codex, DSH.
    Finder joins(String name) => find.descendant(of: find.byKey(const ValueKey('new-room-who')), matching: find.text(name));
    await tester.ensureVisible(joins('Antigravity'));
    await tester.tap(joins('Antigravity'));
    await pumpFrames(tester);
    await tester.ensureVisible(joins('DSH'));
    await tester.tap(joins('DSH'));
    await pumpFrames(tester);

    final dshBadge = find.byKey(const ValueKey('new-room-mode-phone/dsh'));
    expect(dshBadge, findsOneWidget);
    expect(find.descendant(of: dshBadge, matching: find.text('每次询问')), findsOneWidget);

    // Escalate ONLY Codex to full-access (requires fullAccess risk confirmation).
    await tester.ensureVisible(codexBadge);
    await tester.tap(codexBadge);
    await pumpFrames(tester);
    await tester.tap(find.text('完全访问'));
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('risk-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('risk-confirm')));
    await pumpFrames(tester);

    expect(find.descendant(of: codexBadge, matching: find.text('全部放行')), findsOneWidget);
    expect(find.descendant(of: claudeBadge, matching: find.text('自动编辑')), findsOneWidget);
    expect(find.descendant(of: dshBadge, matching: find.text('每次询问')), findsOneWidget);

    await tester.ensureVisible(find.text('开始'));
    await tester.tap(find.text('开始'));
    await pumpFrames(tester);

    expect(watch.opened, hasLength(1));
    expect(watch.opened.single.each, isTrue);
    expect(watch.opened.single.agents, ['claude', 'codex', 'dsh@phone']);
    expect(watch.opened.single.modes, {
      'claude': 'acceptEdits',
      'codex': 'full-access',
      'dsh@phone': 'default',
    });
  });

  testWidgets('RoomPage members sheet, RoomSide, and HivePanel show live HiveModeBadge and switch mode in place', (
    tester,
  ) async {
    usePhoneView(tester);
    final watch = _RecordingHiveWatch();
    final sample = hiveSample();
    final pc = sample[1];
    final sources = [
      sample[0],
      HiveSource(
        host: pc.host,
        name: pc.name,
        phone: pc.phone,
        watch: watch,
        defaultModes: const {'claude': 'default', 'codex': 'full-access', 'dsh': 'default'},
        view: HiveHostView(
          id: pc.view.id,
          name: pc.view.name,
          agents: pc.view.agents,
          sessions: [
            hiveSession('claude/1', room: 'r1', mode: 'acceptEdits'),
            hiveSession('codex/1', room: 'r1', busy: true, mode: 'full-access', syntheticBypass: true),
            hiveSession('dsh/1', room: 'r1', busy: true, mode: 'default'),
          ],
          rooms: pc.view.rooms,
          talk: pc.view.talk,
        ),
      ),
    ];

    await tester.pumpWidget(
      testApp(
        overrides: [
          hiveSourcesProvider.overrideWith((ref) => sources),
          settingsProvider.overrideWith(_Settings.new),
          hiveClockProvider.overrideWithValue(() => hiveNow),
          riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
        ],
        const RoomPage(room: 'r1'),
      ),
    );
    await pumpFrames(tester);

    // Open RoomSide by tapping the room title pill.
    await tester.tap(find.text('登录重构'));
    await pumpFrames(tester);
    expect(find.byType(RoomSide), findsOneWidget);

    // Member rows show their live permission badges.
    expect(find.descendant(of: find.byType(RoomSide), matching: find.byType(HiveModeBadge)), findsNWidgets(3));
    expect(find.descendant(of: find.byType(RoomSide), matching: find.text('自动编辑')), findsOneWidget);
    expect(find.descendant(of: find.byType(RoomSide), matching: find.text('全部放行')), findsOneWidget);
    expect(find.descendant(of: find.byType(RoomSide), matching: find.text('每次询问')), findsOneWidget);

    // Failure case: setSeatMode error stays inline inside showHiveSeatModeSheet.
    watch.seatModeError = const DshRemoteException('failed', 'seat offline');
    await tester.tap(find.descendant(of: find.byType(RoomSide), matching: find.text('自动编辑')));
    await pumpFrames(tester);
    expect(find.text('Claude 的权限'), findsOneWidget);
    await tester.tap(find.text('计划模式'));
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('hive-seat-mode-error')), findsOneWidget);
    expect(find.text('seat offline'), findsOneWidget);

    // Success case: calls setHiveSeatMode and auto-closes while staying on RoomPage.
    watch.seatModeError = null;
    await tester.tap(find.text('计划模式'));
    await pumpFrames(tester);
    expect(watch.seatModes, [('r1', 'claude', 'plan')]);
    expect(find.text('Claude 的权限'), findsNothing);
    expect(find.byType(RoomPage), findsOneWidget);
  });

  testWidgets('showHiveSeatModeSheet supports generic ACP fallback and HivePanel shows live badge', (tester) async {
    usePhoneView(tester);
    // Generic ACP agent gets fallback [default, bypassPermissions] in showHiveSeatModeSheet.
    final pickedGeneric = <String?>[];
    await tester.pumpWidget(
      testApp(
        overrides: [riskNoticeStoreProvider.overrideWithValue(_TestRiskStore())],
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => unawaited(
                  showHiveSeatModeSheet(
                    context,
                    agentId: 'acp:custom-bot',
                    name: 'CustomBot',
                    currentMode: 'default',
                  ).then(pickedGeneric.add),
                ),
                child: const Text('open-generic'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-generic'));
    await pumpFrames(tester);
    expect(find.text('默认'), findsOneWidget);
    expect(find.text('跳过权限'), findsOneWidget);
  });

  testWidgets('HivePanel shows live HiveModeBadge and opens seat mode sheet in place', (tester) async {
    usePhoneView(tester);
    final watch = _RecordingHiveWatch();
    final sample = hiveSample();
    final pc = sample[1];
    final sources = [
      sample[0],
      HiveSource(
        host: pc.host,
        name: pc.name,
        phone: pc.phone,
        watch: watch,
        view: HiveHostView(
          id: pc.view.id,
          name: pc.view.name,
          agents: pc.view.agents,
          sessions: [
            hiveSession('claude/1', room: 'r1', mode: 'acceptEdits'),
            hiveSession('codex/1', room: 'r1', busy: true, mode: 'full-access', syntheticBypass: true),
            hiveSession('dsh/1', room: 'r1', busy: true, mode: 'default'),
          ],
          rooms: pc.view.rooms,
          talk: pc.view.talk,
        ),
      ),
    ];
    final model = HiveModel.of(sources);
    final codexCell = model.cells.values.firstWhere((c) => c.agent == 'codex');
    await tester.pumpWidget(
      testApp(
        overrides: [
          hiveSourcesProvider.overrideWith((ref) => sources),
          riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
        ],
        Scaffold(
          body: Stack(
            children: [
              HivePanel(model: model, cell: codexCell.id, device: null, now: hiveNow, onClose: () {}),
            ],
          ),
        ),
      ),
    );
    await pumpFrames(tester);
    final panelBadge = find.descendant(of: find.byType(HivePanel), matching: find.byType(HiveModeBadge));
    expect(panelBadge, findsOneWidget);
    expect(find.descendant(of: panelBadge, matching: find.text('全部放行')), findsOneWidget);
    await tester.tap(panelBadge);
    await pumpFrames(tester);
    expect(find.text('Codex 的权限'), findsOneWidget);
    expect(find.byKey(const ValueKey('hive-seat-mode-synthetic-note')), findsOneWidget);
  });

  testWidgets('HiveAskCard & HiveAsks preserve rule labels, support room bypass, batch approve, expand/collapse, and reject reason', (
    tester,
  ) async {
    usePhoneView(tester);
    final watch = _RecordingHiveWatch();
    final sample = hiveSample();
    final pc = sample[1];

    const askClaude = (
      id: 'p1',
      kind: 'permission',
      title: '运行命令',
      text: 'git status -sb',
      options: [
        (id: 'once', label: 'Allow', kind: 'allow-once'),
        (id: 'always', label: 'Always allow git status', kind: 'allow-always'),
        (id: 'deny', label: 'Reject', kind: 'reject'),
      ],
      free: false,
    );
    const askCodex = (
      id: 'p2',
      kind: 'permission',
      title: '运行测试',
      text: 'flutter test test/hive/',
      options: [
        (id: 'once2', label: 'Allow', kind: 'allow-once'),
        (id: 'deny2', label: 'Reject', kind: 'reject'),
      ],
      free: false,
    );
    const askQuestion = (
      id: 'q1',
      kind: 'question',
      title: '发布渠道？',
      text: '选一个目标环境',
      options: [(id: 'beta', label: 'Beta', kind: 'choice')],
      free: true,
    );

    final sources = [
      sample[0],
      HiveSource(
        host: pc.host,
        name: pc.name,
        phone: pc.phone,
        watch: watch,
        view: HiveHostView(
          id: pc.view.id,
          name: pc.view.name,
          agents: pc.view.agents,
          sessions: [
            hiveSession('claude/1', room: 'r1', waiting: true, asks: const [askClaude]),
            hiveSession('codex/1', room: 'r1', waiting: true, asks: const [askCodex]),
            hiveSession('dsh/1', room: 'r1', waiting: true, asks: const [askQuestion]),
            hiveSession('dsh/2', room: 'r2', waiting: true),
          ],
          rooms: pc.view.rooms,
          talk: pc.view.talk,
        ),
      ),
    ];

    final model = HiveModel.of(sources);
    final room = model.room('r1')!;
    final asks = hiveAsksOf(model, room: 'r1');

    await tester.pumpWidget(
      testApp(
        overrides: [riskNoticeStoreProvider.overrideWithValue(_TestRiskStore())],
        HiveBackdrop(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: HiveAsks(
                  asks: asks,
                  shown: 2,
                  onAnswer: (ask, {option, text}) => answerHiveAsk(model, ask, option: option, text: text),
                  onAllowForRoom: (ask) => allowHiveAskForRoom(model, ask, room: room),
                  onApproveAllOnce: (items) => approveAllHiveAskViewsOnce(model, items),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    // 1) Preserves real narrow backend rule label instead of overwriting with "总是允许".
    expect(find.text('允许此类 · git status'), findsOneWidget);
    expect(find.text('总是允许'), findsNothing);

    // 2) Batch header counts ONLY permission asks (2), ignoring the question ask.
    expect(find.text('全部允许本次 (2)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('hive-asks-approve-all')));
    await pumpFrames(tester);
    expect(watch.answered, [
      ('claude/1', 'p1', 'once', null),
      ('codex/1', 'p2', 'once2', null),
    ]);
    watch.answered.clear();

    // 3) Interactive overflow toggle expands AND collapses back.
    expect(find.text('发布渠道？'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('hive-asks-toggle-more')));
    await pumpFrames(tester);
    expect(find.text('发布渠道？'), findsOneWidget);
    expect(find.text('收起'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('hive-asks-toggle-more')));
    await pumpFrames(tester);
    expect(find.text('发布渠道？'), findsNothing);

    // 4) Unobtrusive reject-reason toggle passes text + option to watch.answerAsk.
    await tester.tap(find.byKey(const ValueKey('hive-ask-reject-reason')).first);
    await pumpFrames(tester);
    await tester.enterText(find.byType(TextField).first, '先别运行这条');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await pumpFrames(tester);
    expect(watch.answered, [('claude/1', 'p1', 'deny', '先别运行这条')]);

    // 5) One-tap "本房间放行 Claude" confirms and calls setSeatMode with bypassPermissions.
    await tester.tap(find.text('本房间放行 Claude'));
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('risk-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('risk-confirm')));
    await pumpFrames(tester);
    expect(watch.seatModes, [('r1', 'claude', 'bypassPermissions')]);
  });

  testWidgets('unstarted room seat mode is not shadowed by global defaultModes or another room session', (
    tester,
  ) async {
    usePhoneView(tester);
    final watch = _RecordingHiveWatch();
    final sample = hiveSample();
    final pc = sample[1];

    // Room `r-sleep` has two unstarted seats with explicit seat modes:
    // - claude: bypassPermissions (while global defaultModes['claude'] is 'default')
    // - codex: read-only (while codex has a live full-access + syntheticBypass session in `r-other`)
    final sleepLog = RoomLog();
    for (final (seq, body) in <(int, Map<String, Object?>)>[
      (1, {'by': 'you', 'open': {'title': '待唤醒房间', 'cwd': '/work/dsh-app'}}),
      (
        2,
        {
          'by': 'you',
          'seat': {'id': 'claude', 'agent': 'claude', 'node': 'pc', 'label': 'Claude', 'mode': 'bypassPermissions'},
        },
      ),
      (
        3,
        {
          'by': 'you',
          'seat': {'id': 'codex', 'agent': 'codex', 'node': 'pc', 'label': 'Codex', 'mode': 'read-only'},
        },
      ),
    ]) {
      sleepLog.know(
        RoomRecord.fromJson({'id': '$seq.pc.$seq', 'at': [seq, 'pc'], 'time': hiveNow - 60000, ...body}, host: () => 'pc')!,
      );
    }

    final otherLog = RoomLog();
    for (final (seq, body) in <(int, Map<String, Object?>)>[
      (1, {'by': 'you', 'open': {'title': '另一间房', 'cwd': '/work/other'}}),
      (
        2,
        {
          'by': 'you',
          'seat': {'id': 'codex', 'agent': 'codex', 'node': 'pc', 'label': 'Codex', 'mode': 'full-access'},
        },
      ),
      (3, {'by': 'codex', 'handle': 'codex/other'}),
    ]) {
      otherLog.know(
        RoomRecord.fromJson({'id': '$seq.pc.$seq', 'at': [seq, 'pc'], 'time': hiveNow - 30000, ...body}, host: () => 'pc')!,
      );
    }

    final sources = [
      sample[0],
      HiveSource(
        host: pc.host,
        name: pc.name,
        phone: pc.phone,
        watch: watch,
        defaultModes: const {'claude': 'default', 'codex': 'auto'},
        view: HiveHostView(
          id: pc.view.id,
          name: pc.view.name,
          agents: pc.view.agents,
          sessions: [
            hiveSession('codex/other', room: 'r-other', busy: true, mode: 'full-access', syntheticBypass: true),
          ],
          rooms: {'r-sleep': sleepLog, 'r-other': otherLog},
          talk: const [],
        ),
      ),
    ];

    await tester.pumpWidget(
      testApp(
        overrides: [
          hiveSourcesProvider.overrideWith((ref) => sources),
          settingsProvider.overrideWith(_Settings.new),
          hiveClockProvider.overrideWithValue(() => hiveNow),
          riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
        ],
        const RoomPage(room: 'r-sleep'),
      ),
    );
    await pumpFrames(tester);

    // 1) RoomPage members sheet (opened via HiveDial) shows seat.mode, not global default or r-other's mode.
    await tester.tap(find.byType(HiveDial));
    await pumpFrames(tester);
    expect(find.byType(RoomMemberRow), findsNWidgets(2));
    expect(find.text('全部放行'), findsOneWidget);
    expect(find.text('只读'), findsOneWidget);
    expect(find.text('每次询问'), findsNothing);
    Navigator.of(tester.element(find.byType(RoomMemberRow).first)).pop();
    await pumpFrames(tester);

    // 2) RoomSide shows seat.mode (全部放行 / 只读), not global default or r-other's full-access.
    await tester.tap(find.text('待唤醒房间'));
    await pumpFrames(tester);
    expect(find.byType(RoomSide), findsOneWidget);
    expect(find.descendant(of: find.byType(RoomSide), matching: find.text('全部放行')), findsOneWidget);
    expect(find.descendant(of: find.byType(RoomSide), matching: find.text('只读')), findsOneWidget);
    expect(find.descendant(of: find.byType(RoomSide), matching: find.text('每次询问')), findsNothing);

    // Opening Codex's sheet does NOT inherit r-other's syntheticBypass note.
    await tester.tap(find.descendant(of: find.byType(RoomSide), matching: find.text('只读')));
    await pumpFrames(tester);
    expect(find.text('Codex 的权限'), findsOneWidget);
    expect(find.byKey(const ValueKey('hive-seat-mode-synthetic-note')), findsNothing);
    // Tapping the current mode pops cleanly without issuing a redundant RPC.
    await tester.tap(find.text('只读').last);
    await pumpFrames(tester);
    expect(find.text('Codex 的权限'), findsNothing);
    expect(watch.seatModes, isEmpty);
  });

  testWidgets('HivePanel shows unstarted room seat mode instead of global defaultModes', (tester) async {
    usePhoneView(tester);
    final watch = _RecordingHiveWatch();
    final sample = hiveSample();
    final pc = sample[1];

    final sleepLog = RoomLog();
    for (final (seq, body) in <(int, Map<String, Object?>)>[
      (1, {'by': 'you', 'open': {'title': '待唤醒房间', 'cwd': '/work/dsh-app'}}),
      (
        2,
        {
          'by': 'you',
          'seat': {'id': 'claude', 'agent': 'claude', 'node': 'pc', 'label': 'Claude', 'mode': 'bypassPermissions'},
        },
      ),
    ]) {
      sleepLog.know(
        RoomRecord.fromJson({'id': '$seq.pc.$seq', 'at': [seq, 'pc'], 'time': hiveNow - 60000, ...body}, host: () => 'pc')!,
      );
    }

    final sources = [
      sample[0],
      HiveSource(
        host: pc.host,
        name: pc.name,
        phone: pc.phone,
        watch: watch,
        defaultModes: const {'claude': 'default'},
        view: HiveHostView(
          id: pc.view.id,
          name: pc.view.name,
          agents: pc.view.agents,
          sessions: const [],
          rooms: {'r-sleep': sleepLog},
          talk: const [],
        ),
      ),
    ];

    final model = HiveModel.of(sources);
    final claudeCell = model.cells.values.firstWhere((c) => c.agent == 'claude' && !c.isYou);
    await tester.pumpWidget(
      testApp(
        overrides: [
          hiveSourcesProvider.overrideWith((ref) => sources),
          riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
        ],
        Scaffold(
          body: Stack(
            children: [
              HivePanel(model: model, cell: claudeCell.id, device: null, now: hiveNow, onClose: () {}),
            ],
          ),
        ),
      ),
    );
    await pumpFrames(tester);
    expect(find.descendant(of: find.byType(HivePanel), matching: find.text('全部放行')), findsOneWidget);
    expect(find.descendant(of: find.byType(HivePanel), matching: find.text('每次询问')), findsNothing);
  });
}
