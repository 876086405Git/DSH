// Hive per-host defaults sync (no wipe-on-load race, multi-host, includes dsh),
// effective permission mode projection on HiveCell, and Hive permission actions.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_client/src/hive/node.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hive_sample.dart';

class _HiveSocket extends StreamView<dynamic> implements WebSocket {
  _HiveSocket(_FakeHiveHost host) : this._(host, StreamController<dynamic>());
  _HiveSocket._(this.host, this.incoming) : super(incoming.stream);

  final _FakeHiveHost host;
  final StreamController<dynamic> incoming;
  HiveLink? link;

  void send(Object? message) {
    if (!incoming.isClosed) incoming.add(jsonEncode(message));
  }

  @override
  void add(dynamic data) {
    final message = jsonDecode(data as String);
    if (message is List<Object?>) return link!.receive(message);
    final request = message as Map<String, Object?>;
    final op = request['op'];
    if (op == 'link') {
      send({'id': request['id'], 'ok': true, 'result': {'v': 1, 'node': host.node.id}});
      link = host.node.link(request['node']! as String, send);
      return;
    }
    host.requests.add(request);
    final error = host.errors[op];
    if (error != null) {
      send({'id': request['id'], 'ok': false, 'error': error});
    } else {
      send({'id': request['id'], 'ok': true, 'result': host.replies[op] ?? <String, Object?>{}});
    }
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    link?.down();
    unawaited(incoming.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHiveHost {
  _FakeHiveHost(this.id, this.name, this.agents) : node = HiveNode('node-$id') {
    node.append(
      'hive',
      {
        'here': {
          'id': id,
          'name': name,
          'agents': [
            for (final a in agents) {'id': a, 'label': a},
          ],
          'sessions': <Object?>[],
        },
      },
      {'k': 'here', 'x': 'here'},
    );
  }

  final String id;
  final String name;
  final List<String> agents;
  final HiveNode node;
  final requests = <Map<String, Object?>>[];
  final replies = <Object?, Object?>{};
  final errors = <Object?, Map<String, Object?>>{};

  DshClient client() => DshClient(_FakeConn(this));
}

class _FakeConn extends DshConnection {
  _FakeConn(this.host) : super(Uri.parse('http://127.0.0.1:9'));
  final _FakeHiveHost host;

  @override
  Future<WebSocket> connectWebSocket(String path, {Duration? timeout}) async => _HiveSocket(host);
}

class _FixedHost extends ActiveHostController {
  _FixedHost(this._host);
  final HostRef _host;
  @override
  HostRef build() => _host;
}

class _FixedSettings extends SettingsController {
  @override
  AppSettings build() => const AppSettings(loaded: true, hiveAcross: false);
}

class _FixedLocal extends LocalConnectionController {
  _FixedLocal(this._conn);
  final HostConnection? _conn;
  @override
  Future<HostConnection?> build() async => _conn;
}

class _RecordingWatch extends HiveWatch {
  _RecordingWatch({this.seatModeError}) : super(AgentChannel(() => throw const DshClosedException('test')));

  final Object? seatModeError;
  final seatModes = <(String, String, String)>[];
  final answered = <(String, String, String?, String?)>[];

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
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    debugDesktop = false;
  });

  tearDown(() {
    debugDesktop = null;
  });

  test('defaults sync waits for loaded prefs (no empty wipe), includes dsh, and syncs per-host independently', () async {
    const pcHost = HostRef.ssh('pc');
    SharedPreferences.setMockInitialValues({
      'agent_defaults.local.local.dsh': jsonEncode({'mode': 'bypassPermissions'}),
      'agent_defaults.local.local.claude': jsonEncode({'mode': 'acceptEdits'}),
      'agent_defaults.ssh.pc.claude': jsonEncode({'mode': 'bypassPermissions'}),
      'agent_defaults.ssh.pc.codex': jsonEncode({'mode': 'full-access'}),
    });

    final phoneHost = _FakeHiveHost('phone', 'Phone', ['dsh', 'claude']);
    final remoteHost = _FakeHiveHost('pc', 'Study PC', ['claude', 'codex']);
    final phoneClient = phoneHost.client();
    final pcClient = remoteHost.client();
    addTearDown(phoneClient.close);
    addTearDown(pcClient.close);

    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(pcHost)),
        settingsProvider.overrideWith(_FixedSettings.new),
        localConnectionProvider.overrideWith(
          () => _FixedLocal(HostConnection(client: phoneClient, isLocal: true)),
        ),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(
            HostConnection(client: pcClient, isLocal: false, kind: HostKind.ssh, hostId: 'pc', name: 'Study PC'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    // Keep hiveSourcesProvider alive while feeds and SharedPreferences settle.
    final sub = container.listen(hiveSourcesProvider, (_, _) {});
    addTearDown(sub.close);

    Future<void> waitUntil(bool Function() check) async {
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!check()) {
        if (DateTime.now().isAfter(deadline)) fail('timed out waiting for hive defaults sync');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    await waitUntil(
      () =>
          phoneHost.requests.any((r) => r['op'] == 'peer-defaults') &&
          remoteHost.requests.any((r) => r['op'] == 'peer-defaults'),
    );

    final phoneSyncs = phoneHost.requests.where((r) => r['op'] == 'peer-defaults').toList();
    final pcSyncs = remoteHost.requests.where((r) => r['op'] == 'peer-defaults').toList();

    // Crucially, NO empty wipe was sent before SharedPreferences finished loading.
    expect(phoneSyncs.first['defaults'], {
      'dsh': {'mode': 'bypassPermissions'},
      'claude': {'mode': 'acceptEdits'},
    });
    expect(pcSyncs.first['defaults'], {
      'claude': {'mode': 'bypassPermissions'},
      'codex': {'mode': 'full-access'},
    });

    // HiveSource.defaultModes reflects each host's own saved modes too.
    final sources = container.read(hiveSourcesProvider);
    expect(sources.firstWhere((s) => s.host == HostRef.local).defaultModes, {
      'dsh': 'bypassPermissions',
      'claude': 'acceptEdits',
    });
    expect(sources.firstWhere((s) => s.host == pcHost).defaultModes, {
      'claude': 'bypassPermissions',
      'codex': 'full-access',
    });
  });

  test('HiveCell.mode follows liveSession > seatMode > hostDefaultMode and projects syntheticBypass', () {
    final log = RoomLog();
    for (final raw in [
      {
        'id': '1.pc.a',
        'at': [1, 'pc'],
        'time': 100,
        'by': 'you',
        'open': {'title': 'ship', 'cwd': '/w'},
      },
      {
        'id': '2.pc.a',
        'at': [2, 'pc'],
        'time': 101,
        'by': 'you',
        'seat': {'id': 'claude', 'agent': 'claude', 'node': 'pc', 'label': 'Claude', 'mode': 'acceptEdits'},
      },
      {
        'id': '3.pc.a',
        'at': [3, 'pc'],
        'time': 102,
        'by': 'you',
        'seat': {'id': 'codex', 'agent': 'codex', 'node': 'pc', 'label': 'Codex', 'mode': 'auto'},
      },
      {
        'id': '4.pc.a',
        'at': [4, 'pc'],
        'time': 103,
        'by': 'you',
        'seatMode': {'seat': 'codex', 'mode': 'full-access'},
      },
      {
        'id': '5.pc.a',
        'at': [5, 'pc'],
        'time': 104,
        'by': 'you',
        'add': {'id': 't1', 'title': 'work'},
      },
      {
        'id': '6.pc.a',
        'at': [6, 'pc'],
        'time': 105,
        'by': 'codex',
        'task': 't1',
        'on': '5.pc.a',
        'change': {'state': 'doing', 'who': 'codex'},
      },
    ]) {
      log.know(RoomRecord.fromJson(raw)!);
    }

    final model = HiveModel.of([
      HiveSource(
        host: const HostRef.ssh('pc'),
        name: 'PC',
        phone: false,
        defaultModes: const {'claude': 'default', 'codex': 'read-only', 'dsh': 'bypassPermissions'},
        view: HiveHostView(
          id: 'pc',
          name: 'PC',
          agents: const [
            (id: 'claude', label: 'Claude'),
            (id: 'codex', label: 'Codex'),
            (id: 'dsh', label: 'DSH'),
          ],
          sessions: [
            // Live session reports bypassPermissions + syntheticBypass, overriding seat & default.
            hiveSession('claude/1', room: 'r1', busy: true, mode: 'bypassPermissions', syntheticBypass: true),
            // No live mode on codex session: falls back to seatMode ('full-access').
            hiveSession('codex/1', room: 'r1', busy: true),
          ],
          rooms: {'r1': log},
          talk: const [],
        ),
      ),
    ]);

    final claude = model.cells.values.singleWhere((c) => c.agent == 'claude');
    final codex = model.cells.values.singleWhere((c) => c.agent == 'codex');
    final dsh = model.cells.values.singleWhere((c) => c.agent == 'dsh');

    expect((claude.mode, claude.syntheticBypass, claude.isBypassMode), ('bypassPermissions', true, true));
    expect((codex.mode, codex.syntheticBypass, codex.isBypassMode), ('full-access', false, true));
    expect((dsh.mode, dsh.syntheticBypass, dsh.isBypassMode), ('bypassPermissions', false, true));
  });

  test('setHiveSeatMode, allowHiveCellForRoom (room, fallback, standalone), and approveAllHiveAsksOnce', () async {
    final watch = _RecordingWatch();
    final roomLog = RoomLog()
      ..know(
        RoomRecord.fromJson({
          'id': '1.pc.a',
          'at': [1, 'pc'],
          'time': 1,
          'by': 'you',
          'seat': {'id': 's-claude', 'agent': 'claude', 'node': 'pc', 'label': 'Claude'},
        })!,
      )
      ..know(
        RoomRecord.fromJson({
          'id': '2.pc.a',
          'at': [2, 'pc'],
          'time': 2,
          'by': 'you',
          'seat': {'id': 's-codex', 'agent': 'codex', 'node': 'pc', 'label': 'Codex'},
        })!,
      );
    final source = HiveSource(
      host: const HostRef.ssh('pc'),
      name: 'PC',
      phone: false,
      view: HiveHostView.empty,
      watch: watch,
    );
    final room = HiveRoom(
      id: 'r1',
      source: source,
      log: roomLog,
      view: roomLog.view(),
      cells: const {roomYou: HiveCell.you, 's-claude': 'ssh:pc/claude', 's-codex': 'ssh:pc/codex'},
    );
    const claudeCell = HiveCell(
      id: 'ssh:pc/claude',
      device: 0,
      agent: 'claude',
      name: 'Claude',
      session: 'claude/1',
      room: 'r1',
    );
    const codexCell = HiveCell(
      id: 'ssh:pc/codex',
      device: 0,
      agent: 'codex',
      name: 'Codex',
      session: 'codex/1',
      room: 'r1',
    );
    const permAsk = (
      id: 'p1',
      kind: 'permission',
      title: 'Run bash',
      text: 'ls',
      options: [
        (id: 'opt-once', label: 'Allow', kind: 'allow-once'),
        (id: 'opt-reject', label: 'Reject', kind: 'reject'),
      ],
      free: false,
    );
    const questionAsk = (
      id: 'q1',
      kind: 'question',
      title: 'Pick branch',
      text: 'main or dev?',
      options: [(id: '0', label: 'main', kind: 'choice')],
      free: true,
    );

    await setHiveSeatMode(room, 's-claude', 'acceptEdits');
    await allowHiveCellForRoom(room, source, claudeCell, permAsk);
    await allowHiveCellForRoom(room, source, codexCell, permAsk);
    expect(watch.seatModes, [
      ('r1', 's-claude', 'acceptEdits'),
      ('r1', 's-claude', 'bypassPermissions'),
      ('r1', 's-codex', 'full-access'),
    ]);

    // Older Host that rejects `room-seat-mode` with unknown-op falls back to session setMode + answerAsk.
    final oldHost = _FakeHiveHost('pc', 'PC', ['claude']);
    final oldClient = oldHost.client();
    addTearDown(oldClient.close);
    final oldWatch = _RecordingWatch(
      seatModeError: const DshRemoteException('agent-backends/unknown-op', 'unknown op room-seat-mode'),
    );
    final oldSource = HiveSource(
      host: const HostRef.ssh('pc'),
      name: 'PC',
      phone: false,
      view: HiveHostView.empty,
      client: oldClient,
      watch: oldWatch,
    );
    final oldRoom = HiveRoom(
      id: 'r1',
      source: oldSource,
      log: roomLog,
      view: roomLog.view(),
      cells: const {roomYou: HiveCell.you, 's-claude': 'ssh:pc/claude'},
    );
    await allowHiveCellForRoom(oldRoom, oldSource, claudeCell, permAsk);
    expect(
      oldHost.requests.where((r) => r['op'] == 'mode').map((r) => (r['key'], r['mode'])),
      [('claude/1', 'bypassPermissions')],
    );
    expect(oldWatch.answered, [('claude/1', 'p1', 'opt-once', null)]);

    // approveAllHiveAsksOnce answers only permission asks and skips question asks.
    await approveAllHiveAsksOnce([
      (source: source, cell: claudeCell, ask: permAsk),
      (source: source, cell: codexCell, ask: questionAsk),
    ]);
    expect(watch.answered, [('claude/1', 'p1', 'opt-once', null)]);
  });

  test('hiveSeatEffectiveMode and hiveSeatSyntheticBypass are not shadowed by defaults or another room', () {
    final r1Log = RoomLog();
    for (final raw in [
      {
        'id': '1.pc.a',
        'at': [1, 'pc'],
        'time': 100,
        'by': 'you',
        'open': {'title': 'room 1', 'cwd': '/w'},
      },
      {
        'id': '2.pc.a',
        'at': [2, 'pc'],
        'time': 101,
        'by': 'you',
        'seat': {'id': 'claude', 'agent': 'claude', 'node': 'pc', 'label': 'Claude', 'mode': 'acceptEdits'},
      },
      {
        'id': '3.pc.a',
        'at': [3, 'pc'],
        'time': 102,
        'by': 'you',
        'seat': {'id': 'codex', 'agent': 'codex', 'node': 'pc', 'label': 'Codex', 'mode': 'read-only'},
      },
      {
        'id': '4.pc.a',
        'at': [4, 'pc'],
        'time': 103,
        'by': 'you',
        'seat': {'id': 'dsh', 'agent': 'dsh', 'node': 'pc', 'label': 'DSH'},
      },
    ]) {
      r1Log.know(RoomRecord.fromJson(raw)!);
    }

    final r2Log = RoomLog();
    for (final raw in [
      {
        'id': '1.pc.b',
        'at': [1, 'pc'],
        'time': 200,
        'by': 'you',
        'open': {'title': 'room 2', 'cwd': '/w'},
      },
      {
        'id': '2.pc.b',
        'at': [2, 'pc'],
        'time': 201,
        'by': 'you',
        'seat': {'id': 'codex', 'agent': 'codex', 'node': 'pc', 'label': 'Codex', 'mode': 'auto'},
      },
    ]) {
      r2Log.know(RoomRecord.fromJson(raw)!);
    }

    HiveModel buildModel() => HiveModel.of([
      HiveSource(
        host: const HostRef.ssh('pc'),
        name: 'PC',
        phone: false,
        defaultModes: const {'claude': 'default', 'codex': 'auto', 'dsh': 'bypassPermissions'},
        view: HiveHostView(
          id: 'pc',
          name: 'PC',
          agents: const [
            (id: 'claude', label: 'Claude'),
            (id: 'codex', label: 'Codex'),
            (id: 'dsh', label: 'DSH'),
          ],
          sessions: [
            // Codex has a live synthetic-bypass session in room r2 (NOT r1).
            hiveSession('codex/1', room: 'r2', busy: true, mode: 'full-access', syntheticBypass: true),
          ],
          rooms: {'r1': r1Log, 'r2': r2Log},
          talk: const [],
        ),
      ),
    ]);

    var model = buildModel();
    var r1 = model.room('r1')!;
    final r2 = model.room('r2')!;

    // 1. Unstarted Claude seat keeps initial seat.mode ('acceptEdits'), not global default ('default').
    final claudeSeat = r1.view.seats['claude']!;
    final claudeCell = model.cells[r1.cells['claude']];
    expect(claudeCell?.mode, 'default');
    expect(hiveSeatEffectiveMode(r1, claudeSeat, claudeCell), 'acceptEdits');
    expect(hiveSeatSyntheticBypass(r1, claudeCell), isFalse);

    // 2. Unstarted Codex seat in r1 keeps 'read-only' and syntheticBypass=false, NOT shadowed by r2's live session!
    final r1CodexSeat = r1.view.seats['codex']!;
    final codexCell = model.cells[r1.cells['codex']];
    expect(hiveSeatEffectiveMode(r1, r1CodexSeat, codexCell), 'read-only');
    expect(hiveSeatSyntheticBypass(r1, codexCell), isFalse);

    // 3. Live Codex seat in r2 uses live session mode ('full-access') and syntheticBypass=true.
    final r2CodexSeat = r2.view.seats['codex']!;
    final r2CodexCell = model.cells[r2.cells['codex']];
    expect(hiveSeatEffectiveMode(r2, r2CodexSeat, r2CodexCell), 'full-access');
    expect(hiveSeatSyntheticBypass(r2, r2CodexCell), isTrue);

    // 4. Unstarted DSH seat with no seat.mode falls back to host default mode ('bypassPermissions').
    final dshSeat = r1.view.seats['dsh']!;
    final dshCell = model.cells[r1.cells['dsh']];
    expect(hiveSeatEffectiveMode(r1, dshSeat, dshCell), 'bypassPermissions');
    expect(hiveSeatSyntheticBypass(r1, dshCell), isFalse);

    // 5. Updating asleep Claude seat via CRDT seatMode is immediately reflected over global default.
    r1Log.know(
      RoomRecord.fromJson({
        'id': '5.pc.a',
        'at': [5, 'pc'],
        'time': 300,
        'by': 'you',
        'seatMode': {'seat': 'claude', 'mode': 'bypassPermissions'},
      })!,
    );
    model = buildModel();
    r1 = model.room('r1')!;
    expect(hiveSeatEffectiveMode(r1, r1.view.seats['claude']!, model.cells[r1.cells['claude']]), 'bypassPermissions');
    expect(hiveSeatEffectiveMode(r1, r1.view.seats['claude']!, null), 'bypassPermissions');
    expect(hiveSeatSyntheticBypass(r1, null), isFalse);
  });
}
