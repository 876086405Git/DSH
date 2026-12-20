// UI verification for Hive seat management (#3873), room deletion (#3905),
// and SSH agent-host cross-device controls (#3896).
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/hive/hive_page.dart' show HivePage, hiveClockProvider;
import 'package:dsh_app/ui/hive/hive_panel.dart';
import 'package:dsh_app/ui/hive/hive_recipient.dart' show HiveDial;
import 'package:dsh_app/ui/hive/room_page.dart';
import 'package:dsh_app/ui/hive/room_side.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import 'hive_sample.dart';

class _ManageWatch extends HiveWatch {
  _ManageWatch(HiveHostView initial) : super(AgentChannel(() => throw const DshClosedException('a test'))) {
    view = initial;
  }

  final removed = <(String, String)>[];
  final renamed = <(String, String, String)>[];
  final rebound = <({String room, String seat, String? agent, String? session, String? cwd, String? mode})>[];
  final deleted = <String>[];
  Object? renameError;

  @override
  Future<void> removeSeat(String room, String seat) async => removed.add((room, seat));

  @override
  Future<void> renameSeat(String room, String seat, String name) async {
    if (renameError case final error?) throw error;
    renamed.add((room, seat, name));
  }

  @override
  Future<void> rebindSeat(
    String room,
    String seat, {
    String? agent,
    String? session,
    String? cwd,
    String? mode,
  }) async => rebound.add((room: room, seat: seat, agent: agent, session: session, cwd: cwd, mode: mode));

  @override
  Future<void> deleteRoom(String room) async => deleted.add(room);
}

class _FixedSettings extends SettingsController {
  _FixedSettings(this.across);

  final bool across;

  @override
  AppSettings build() => AppSettings(loaded: true, hiveAcross: across);
}

({HiveSource source, HiveModel model, HiveRoom room, _ManageWatch watch}) _buildScenario({String codexName = ''}) {
  final log = RoomLog();
  for (final raw in <Map<String, Object?>>[
    {
      'id': '1.pc.a',
      'at': [1, 'pc'],
      'time': hiveNow - 60_000,
      'by': 'you',
      'open': {'title': '重构登录', 'cwd': '/work/app'},
    },
    {
      'id': '2.pc.a',
      'at': [2, 'pc'],
      'time': hiveNow - 59_000,
      'by': 'you',
      'seat': {'id': 'claude', 'agent': 'claude', 'node': 'pc-1', 'label': 'Claude'},
    },
    {
      'id': '3.pc.a',
      'at': [3, 'pc'],
      'time': hiveNow - 58_000,
      'by': 'you',
      'seat': {
        'id': 'codex',
        'agent': 'codex',
        'node': 'pc-1',
        'label': 'Codex',
        if (codexName.isNotEmpty) 'name': codexName,
      },
    },
    {
      'id': '4.pc.a',
      'at': [4, 'pc'],
      'time': hiveNow - 50_000,
      'by': 'codex',
      'say': '我先看测试。',
      'to': <String>[],
    },
  ]) {
    log.know(RoomRecord.fromJson(raw)!);
  }
  final view = HiveHostView(
    id: 'pc-1',
    name: '书房电脑',
    agents: const [
      (id: 'claude', label: 'Claude'),
      (id: 'codex', label: 'Codex'),
    ],
    sessions: const [],
    rooms: {'r1': log},
    talk: const [],
  );
  final watch = _ManageWatch(view);
  final source = HiveSource(host: HostRef.local, name: '这台手机', phone: true, view: view, watch: watch);
  final model = HiveModel.of([source]);
  return (source: source, model: model, room: model.room('r1')!, watch: watch);
}

Future<void> _pumpApp(WidgetTester tester, Widget home, {List<Override> overrides = const []}) async {
  usePhoneView(tester);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(() => _FixedSettings(true)),
        hiveClockProvider.overrideWithValue(() => hiveNow),
        ...overrides,
      ],
      child: MaterialApp(
        theme: testTheme(Brightness.light),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);

  testWidgets('RoomSide seat actions rebind fresh session, switch agent, and remove seat with confirmation (#3873)', (
    tester,
  ) async {
    final s = _buildScenario();
    final removedSeats = <String>[];
    final codexCellId = s.room.cells['codex']!;

    await _pumpApp(
      tester,
      Scaffold(
        body: RoomSide(
          room: s.room,
          model: s.model,
          now: hiveNow,
          onEnter: (_) {},
          onSayTo: (_) {},
          onSeatRemoved: removedSeats.add,
        ),
      ),
    );

    final manageBtn = find.byKey(ValueKey('room-seat-manage-$codexCellId'));
    expect(manageBtn, findsOneWidget);

    // 1. Rebind to a fresh session.
    await tester.tap(manageBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('room-seat-rebind-fresh')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('room-seat-rebind-fresh')));
    await tester.pumpAndSettle();
    expect(s.watch.rebound.length, 1);
    expect((s.watch.rebound.first.room, s.watch.rebound.first.seat, s.watch.rebound.first.agent), ('r1', 'codex', null));

    // 2. Switch seat to another reachable agent (Claude).
    await tester.tap(manageBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('room-seat-rebind-agent')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('room-seat-rebind-agent-claude')));
    await tester.pumpAndSettle();
    expect(s.watch.rebound.length, 2);
    expect((s.watch.rebound.last.room, s.watch.rebound.last.seat, s.watch.rebound.last.agent), ('r1', 'codex', 'claude'));

    // 3. Remove seat with confirmation dialog.
    await tester.tap(manageBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('room-seat-remove')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('room-seat-remove-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('room-seat-remove-confirm')));
    await tester.pumpAndSettle();
    expect(s.watch.removed, [('r1', 'codex')]);
    expect(removedSeats, ['codex']);
  });

  testWidgets('RoomSide delete button confirms and invokes deleteRoom + onDeleted (#3905)', (tester) async {
    final s = _buildScenario();
    var deletedCallback = false;

    await _pumpApp(
      tester,
      Scaffold(
        body: RoomSide(
          room: s.room,
          model: s.model,
          now: hiveNow,
          onEnter: (_) {},
          onSayTo: (_) {},
          onDeleted: () => deletedCallback = true,
        ),
      ),
    );

    final deleteBtn = find.byKey(const ValueKey('room-delete-button'));
    await tester.ensureVisible(deleteBtn);
    await tester.tap(deleteBtn);
    await tester.pumpAndSettle();
    expect(find.textContaining('删除后无法恢复'), findsOneWidget);
    expect(find.textContaining('各 Agent 各自的独立对话与工作区文件都会保留'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('room-delete-confirm')));
    await tester.pumpAndSettle();
    expect(s.watch.deleted, ['r1']);
    expect(deletedCallback, isTrue);
  });

  testWidgets('RoomPage members sheet exposes seat management and deletes + pops the room (#3873, #3905)', (
    tester,
  ) async {
    final s = _buildScenario();
    final codexCellId = s.room.cells['codex']!;

    await _pumpApp(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RoomPage(room: 'r1'))),
              child: const Text('open-room'),
            ),
          ),
        ),
      ),
      overrides: [hiveSourcesProvider.overrideWithValue([s.source])],
    );

    await tester.tap(find.text('open-room'));
    await tester.pumpAndSettle();
    expect(find.text('重构登录'), findsWidgets);

    // Open members sheet from the recipient dial button in the room header.
    await tester.tap(find.byType(HiveDial));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('room-seat-manage-$codexCellId')), findsOneWidget);
    final deleteBtn = find.byKey(const ValueKey('room-members-delete-button'));
    expect(deleteBtn, findsOneWidget);

    await tester.tap(deleteBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('room-delete-confirm')));
    await tester.pumpAndSettle();

    expect(s.watch.deleted, ['r1']);
    expect(find.text('open-room'), findsOneWidget);
  });

  testWidgets('HivePanel shows cross-device switch for SSH agent-host and pair-as-computer action (#3896)', (
    tester,
  ) async {
    final sshView = HiveHostView(
      id: 'ssh-node-1',
      name: 'ProdBox',
      agents: const [(id: 'codex', label: 'Codex')],
      sessions: const [],
      rooms: const {},
      talk: const [],
    );
    final sshClient = DshClient(DshConnection(Uri.parse('http://127.0.0.1:1')))..agentHost = () async => null;
    addTearDown(sshClient.close);
    final source = HiveSource(
      host: const HostRef.ssh('ssh-1'),
      name: 'ProdBox',
      phone: false,
      view: sshView,
      client: sshClient,
      watch: _ManageWatch(sshView),
    );
    final model = HiveModel.of([source]);

    await _pumpApp(
      tester,
      Scaffold(
        body: Stack(
          children: [
            HivePanel(model: model, cell: null, device: 0, now: hiveNow, onClose: () {}),
          ],
        ),
      ),
      overrides: [hiveHasCrossDeviceHostsProvider.overrideWithValue(true)],
    );

    expect(find.byKey(const ValueKey('hive-pair-ssh-node')), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
  });

  testWidgets('RoomSide seat rebind picker skips remote devices with empty view.id (#3873)', (tester) async {
    final s = _buildScenario();
    const unreadyRemoteView = HiveHostView(
      id: '',
      name: 'UnreadyRemote',
      agents: [(id: 'dsh', label: 'DSH')],
      sessions: [],
      rooms: {},
      talk: [],
    );
    final unreadyRemote = HiveSource(
      host: const HostRef.computer('pc-unready'),
      name: 'UnreadyRemote',
      phone: false,
      view: unreadyRemoteView,
      watch: _ManageWatch(unreadyRemoteView),
    );
    final model = HiveModel.of([s.source, unreadyRemote]);
    final room = model.room('r1')!;
    final codexCellId = room.cells['codex']!;

    await _pumpApp(
      tester,
      Scaffold(
        body: RoomSide(room: room, model: model, now: hiveNow, onEnter: (_) {}, onSayTo: (_) {}),
      ),
    );

    await tester.tap(find.byKey(ValueKey('room-seat-manage-$codexCellId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('room-seat-rebind-agent')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('room-seat-rebind-agent-claude')), findsOneWidget);
    expect(find.byKey(const ValueKey('room-seat-rebind-agent-dsh')), findsNothing);
  });

  testWidgets('Unstarted seat shows hiveSeatName in RoomSide and renames, clears, and surfaces errors', (tester) async {
    final s = _buildScenario(codexName: '薄荷');
    final codexCellId = s.room.cells['codex']!;

    await _pumpApp(
      tester,
      Scaffold(
        body: RoomSide(room: s.room, model: s.model, now: hiveNow, onEnter: (_) {}, onSayTo: (_) {}),
      ),
    );

    // Unstarted seat has no live session yet, so RoomMemberRow must still display seat.name.
    expect(find.text('薄荷'), findsOneWidget);

    final manageBtn = find.byKey(ValueKey('room-seat-manage-$codexCellId'));
    await tester.tap(manageBtn);
    await tester.pumpAndSettle();
    expect(find.text('管理成员 薄荷'), findsOneWidget);
    expect(find.byKey(const ValueKey('room-seat-rename')), findsOneWidget);

    // Unchanged save is a no-op and keeps the seat actions sheet open.
    await tester.tap(find.byKey(const ValueKey('room-seat-rename')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '薄荷'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(s.watch.renamed, isEmpty);

    // Rename succeeds and closes the sheet.
    await tester.tap(find.byKey(const ValueKey('room-seat-rename')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '主程');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(s.watch.renamed, [('r1', 'codex', '主程')]);

    // Clearing the name sends "" to restore the default name.
    await tester.tap(manageBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('room-seat-rename')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(s.watch.renamed.last, ('r1', 'codex', ''));

    // Backend duplicate/validation error stays visible inline (never hidden in a SnackBar behind the sheet).
    s.watch.renameError = const DshRemoteException('bad-request', 'name already used in this room');
    await tester.tap(manageBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('room-seat-rename')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Claude');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('hive-seat-action-error')), findsOneWidget);
    expect(find.textContaining('name already used in this room'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('Wide desktop RoomPage exposes explicit manage button for rename, remove, and delete', (tester) async {
    final s = _buildScenario(codexName: '薄荷');
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(() => _FixedSettings(true)),
          hiveClockProvider.overrideWithValue(() => hiveNow),
          hiveSourcesProvider.overrideWithValue([s.source]),
        ],
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const RoomPage(room: 'r1'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final manageBtn = find.byKey(const ValueKey('room-manage-button'));
    expect(manageBtn, findsOneWidget);
    await tester.tap(manageBtn);
    await tester.pumpAndSettle();
    expect(find.text('薄荷'), findsOneWidget);
    expect(find.byKey(const ValueKey('room-members-delete-button')), findsOneWidget);
  });

  testWidgets('HivePage room card overflow menu deletes room on both mobile and desktop layouts', (tester) async {
    for (final (label, size) in [('mobile', const Size(390, 844)), ('desktop', const Size(1280, 800))]) {
      final s = _buildScenario(codexName: '薄荷');
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(() => _FixedSettings(true)),
            hiveClockProvider.overrideWithValue(() => hiveNow),
            hiveSourcesProvider.overrideWithValue([s.source]),
          ],
          child: MaterialApp(
            theme: testTheme(Brightness.light),
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const HivePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menuBtn = find.byKey(const ValueKey('room-card-menu-r1'));
      expect(menuBtn, findsOneWidget, reason: '$label room card should expose overflow menu');
      final menuSize = tester.getSize(menuBtn);
      expect(menuSize.width, greaterThanOrEqualTo(36), reason: '$label overflow menu has comfortable tap width');
      expect(menuSize.height, greaterThanOrEqualTo(36), reason: '$label overflow menu has comfortable tap height');
      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel('更多'), findsWidgets, reason: '$label overflow menu stays in semantics tree');
      semantics.dispose();
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('room-card-delete-r1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('room-delete-confirm')));
      await tester.pumpAndSettle();
      expect(s.watch.deleted, ['r1'], reason: '$label overflow menu should delete room');
    }
  });
}
