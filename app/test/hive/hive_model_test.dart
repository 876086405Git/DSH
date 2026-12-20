// What the pages are told, out of what the Hosts tell.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/state/computer_introductions.dart';
import 'package:dsh_app/state/computers_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/ui/hive/hive_bits.dart';
import 'package:dsh_app/ui/hive/hive_doing.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../desktop/support.dart' show FakeComputer, sampleGateway;
import 'hive_sample.dart';

class _HiveWsServer {
  _HiveWsServer._(this.server, this.node);

  final HttpServer server;
  final HiveNode node;
  final _sockets = <WebSocket>[];

  static Future<_HiveWsServer> start(String nodeId) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final node = HiveNode(nodeId);
    final host = _HiveWsServer._(server, node);
    unawaited(() async {
      await for (final request in server) {
        if (request.uri.path == agentBackendsChannelPath && WebSocketTransformer.isUpgradeRequest(request)) {
          final socket = await WebSocketTransformer.upgrade(request);
          host._sockets.add(socket);
          void Function(List<Object?>)? onFrame;
          void Function()? closeLink;
          void send(Object? message) {
            if (socket.readyState == WebSocket.open) {
              try {
                socket.add(jsonEncode(message));
              } on StateError {
                // Socket closed concurrently while tearing down a test.
              }
            }
          }

          socket.listen(
            (raw) {
              final message = jsonDecode(raw as String);
              if (message is List<Object?>) {
                onFrame?.call(message);
                return;
              }
              final req = message as Map<String, Object?>;
              if (req['op'] == 'link') {
                send({'id': req['id'], 'ok': true, 'result': {'v': 1, 'node': node.id}});
                closeLink?.call();
                final link = node.link(req['node']! as String, send);
                onFrame = link.receive;
                closeLink = link.down;
              } else {
                send({'id': req['id'], 'ok': true, 'result': <String, Object?>{}});
              }
            },
            onDone: () => closeLink?.call(),
            onError: (_) => closeLink?.call(),
          );
          send({'op': 'ready', 'v': 1});
        } else {
          request.response
            ..statusCode = HttpStatus.notFound
            ..close();
        }
      }
    }());
    return host;
  }

  DshClient client() => DshClient(DshConnection(Uri.parse('http://127.0.0.1:${server.port}')));

  void publishHere({
    required String id,
    required String name,
    required List<Map<String, Object?>> agents,
    List<Map<String, Object?>> sessions = const [],
    bool phone = false,
  }) {
    node.append(
      'hive',
      {
        'here': {
          'id': id,
          'name': name,
          if (phone) 'phone': true,
          'agents': agents,
          'sessions': sessions,
        },
      },
      {'k': 'here', 'x': 'here'},
    );
  }

  Future<void> close() async {
    for (final socket in _sockets.toList()) {
      await socket.close();
    }
    await server.close(force: true);
  }
}

void Function() _wireNodes(HiveNode a, HiveNode b) {
  var up = true;
  late void Function(List<Object?>) toB;
  late void Function(List<Object?>) toA;
  void forward(void Function(List<Object?>) Function() target, List<Object?> frame) {
    final wire = jsonDecode(jsonEncode(frame)) as List<Object?>;
    scheduleMicrotask(() {
      if (up) target()(wire);
    });
  }

  final linkA = a.link(b.id, (frame) => forward(() => toB, frame));
  final linkB = b.link(a.id, (frame) => forward(() => toA, frame));
  toA = linkA.receive;
  toB = linkB.receive;
  return () {
    up = false;
    linkA.down();
    linkB.down();
  };
}

class _FixedRemote extends RemoteConnectionController {
  _FixedRemote(super.host, this._connection);

  final HostConnection _connection;

  @override
  Future<HostConnection?> build() async => _connection;
}

class _FixedLocal extends LocalConnectionController {
  _FixedLocal(this._connection);

  final HostConnection _connection;

  @override
  Future<HostConnection?> build() async => _connection;
}

class _FixedSettings extends SettingsController {
  _FixedSettings(this._across);

  final bool _across;

  @override
  AppSettings build() => AppSettings(loaded: true, hiveAcross: _across);

  void setAcross(bool value) => state = state.copyWith(hiveAcross: value);
}

class _FixedActiveHost extends ActiveHostController {
  _FixedActiveHost(this._initial);

  final HostRef _initial;

  @override
  HostRef build() => _initial;
}

class _FixedComputers extends ComputersController {
  _FixedComputers(this._computers);

  final List<PairedComputer> _computers;

  @override
  ComputersState build() => ComputersState(computers: _computers, loaded: true);
}

class _FixedHosts extends HostsController {
  _FixedHosts(this._ssh);

  final List<SshHostConfig> _ssh;

  @override
  HostsState build() => HostsState(ssh: _ssh, loaded: true);
}

class _RecordingIntroducer extends ComputerIntroducer {
  final runs = <Set<String>>[];

  @override
  Future<List<String>> run(Map<String, DshConnection> agents) async {
    runs.add(agents.keys.toSet());
    return const [];
  }
}

class _FakeGatewayConnection extends DshConnection {
  _FakeGatewayConnection(this.gatewayId) : super(Uri.parse('http://127.0.0.1:1'));

  final String gatewayId;

  @override
  Future<DshHttpResponse> get(
    String path, {
    Map<String, String>? query,
    Map<String, String>? headers,
    Duration? timeout,
    bool followRedirects = true,
    int? maxResponseBytes,
  }) async => DshHttpResponse(
    200,
    'application/json',
    utf8.encode(jsonEncode({'id': gatewayId, 'devices': <Object?>[]})),
  );
}

Future<void> _waitFor(bool Function() check, {Duration timeout = const Duration(seconds: 5)}) async {
  final stop = DateTime.now().add(timeout);
  while (!check()) {
    if (DateTime.now().isAfter(stop)) fail('timed out waiting for condition');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  setUpAll(loadTestFonts);

  test('a cell for every agent, and one more for each further session at work', () {
    final model = HiveModel.of(hiveSample());
    final pc = model.cells.values.where((cell) => cell.device == 1).toList();
    expect(pc.map((cell) => cell.agent), ['claude', 'codex', 'dsh', 'dsh', 'acp:agy']);
    expect((model.agents, model.busy), (6, 2));
    final [first, second] = pc.where((cell) => cell.agent == 'dsh').toList();
    expect((first.busy, first.waiting, first.task?.title), (true, false, '改接口超时'));
    expect((second.busy, second.waiting, second.task?.title), (false, true, '选签名密钥'));
    final codex = pc[1];
    expect((codex.task?.title, codex.task?.step, codex.room), ('补登录测试', 3, 'r1'));
    expect(model.matesOf(codex.id), {HiveCell.you, pc[0].id, first.id});
  });

  test('what happened reads in order, each thing at its cell', () {
    final model = HiveModel.of(hiveSample()), events = model.events;
    expect([for (final event in events) event.time], [for (final event in events) event.time]..sort());
    final last = events.last;
    expect((last.kind, last.ask, last.text), (HiveEventKind.say, true, '锁放在 submit 里，还是放在按钮上？'));
    expect(model.cells[last.to.single]!.agent, 'claude');
    final opening = events.first;
    expect((opening.from, opening.all, opening.to.length), (HiveCell.you, true, 3));
    final found = events.firstWhere((event) => event.text.startsWith('找到了'));
    expect(found.headline, '找到了：连点两次会发出两个请求。');
    final reply = events.lastWhere((event) => event.about == 'a2');
    expect((reply.ask, reply.headline), (false, '好，我这边一起改。'));
    expect(events.where((event) => event.kind == HiveEventKind.need).single.text, '这次用哪一把签名密钥？');
  });

  test('an earlier moment shows what was in hand then, and nothing from later', () {
    final model = HiveModel.of(hiveSample(), until: hiveNow - 45 * 60000);
    expect(model.rooms.single.view.title, '登录重构');
    expect(model.rooms.single.done, 0);
    expect(model.cells.values.where((cell) => cell.busy).map((cell) => cell.task!.title), ['找出重复提交', '改接口超时']);
    expect(model.events.every((event) => event.time <= hiveNow - 45 * 60000), isTrue);
    expect(model.cells.length, HiveModel.of(hiveSample()).cells.length, reason: 'the map keeps its shape');
  });

  test('what an agent does right now, in words', () {
    final model = HiveModel.of(hiveSample(more: 1));
    String? at(String agent) =>
        switch (model.cells.values.firstWhere((cell) => cell.device == 1 && cell.agent == agent).doing) {
          final doing? => hiveDoingText(doing),
          null => null,
        };
    expect((at('codex'), at('dsh'), at('claude')), ('编辑 login_test.dart', '运行 flutter test test/api_test.dart', null));
    expect(hiveDoingShows((name: 'Read', args: {'file_path': 'a'}, title: null)), isFalse);
    expect(hiveDoingText((name: 'other', args: {}, title: 'list_agents')), isNotEmpty);
    expect(HiveModel.of(hiveSample(), until: hiveNow - 1).cells.values.every((cell) => cell.doing == null), isTrue);
  });

  test('a room with work left where nobody is at anything asks for a word', () {
    HiveModel at({bool busy = false}) {
      final log = RoomLog();
      for (final (at, body) in const [
        {
          'open': {'title': '三样东西', 'cwd': '/work'},
        },
        {
          'seat': {'id': 'codex', 'agent': 'codex', 'node': 'pc', 'label': 'Codex'},
        },
        {
          'add': {'id': 't1', 'title': '收货地址', 'steps': <String>[], 'needs': <String>[]},
        },
      ].indexed) {
        log.know(
          RoomRecord.fromJson({
            'id': '$at',
            'at': [at + 1, 'pc'],
            'time': hiveNow + at,
            'by': 'you',
            ...body,
          })!,
        );
      }
      return HiveModel.of([
        HiveSource(
          host: hiveSample().last.host,
          name: '电脑',
          phone: false,
          view: HiveHostView(
            id: 'pc',
            name: '电脑',
            agents: const [(id: 'codex', label: 'Codex')],
            sessions: [hiveSession('codex/1', room: 'r1', busy: busy)],
            rooms: {'r1': log},
            talk: const [],
          ),
        ),
      ]);
    }

    final still = at(), room = still.rooms.single, l10n = lookupL10n(const Locale('zh'));
    expect(still.stuck(room, room.last + 1000), isNull);
    expect(roomStatus(l10n, room, still, room.last + 100_000), ('停在「收货地址」', true));
    final busy = at(busy: true);
    expect(busy.stuck(busy.rooms.single, busy.rooms.single.last + 100_000), isNull);
  });

  test('on their own: each answer is its author\'s words, and nobody claims anything', () {
    final model = HiveModel.of(hiveSampleEach()), room = model.rooms.single;
    expect(room.view.tasks.values.map((task) => task.title), ['Claude 的看法', 'Codex 的看法', 'DSH 的看法']);
    expect(model.events.map((event) => event.kind).toSet(), {HiveEventKind.say});
    expect(model.events.last.headline, '同一类失败在三个地方长得不一样。');
    expect(roomStatus(lookupL10n(const Locale('zh')), room, model, hiveNow), ('DSH 还在想', false));
  });

  test('a room over two devices is one room, its members each where they are', () {
    final model = HiveModel.of(hiveSampleAcross()), room = model.rooms.single;
    expect(room.spread, isTrue);
    expect(room.places, {'claude': '书房电脑', 'codex': '书房电脑', 'dsh': '这台手机'});
    expect(
      {for (final seat in room.cells.entries) seat.key: model.cells[seat.value]?.device},
      {'you': 0, 'claude': 1, 'codex': 1, 'dsh': 0},
    );
    final across = model.events.firstWhere((event) => event.text.startsWith('手机上的系统'));
    expect((model.cells[across.from]!.device, model.cells[across.to.single]!.device), (1, 0));
    expect(room.away, isEmpty);

    final alone = HiveModel.of(hiveSampleAcross(away: true)).rooms.single;
    expect(alone.away.map((seat) => seat.id), ['dsh']);
    final left = HiveModel.of(hiveSampleAcross(away: true));
    expect(left.cells.values.map((cell) => cell.device), everyElement(isNonNegative));
    final said = left.events.firstWhere((event) => event.text.startsWith('装好了'));
    expect((left.who(said.from)?.name, left.placeOf(left.who(said.from)!)), ('DSH', null));
    expect(roomStatus(lookupL10n(const Locale('zh')), room, model, hiveNow), ('Codex 6 分钟没动静了', true));
  });

  test('who waits for a permission in its own conversation is told apart from a decision', () {
    final model = HiveModel.of(hiveSample(more: 4));
    expect(model.heldUp(model.room('r1')!).map((cell) => cell.agent), ['claude']);
    expect(model.heldUp(model.room('r2')!), isEmpty, reason: 'that one asked in the room');
  });

  test('a member goes by its own name, in the room and as a cell; its agent keeps its own elsewhere', () {
    final model = HiveModel.of(hiveSample(named: true)), room = model.room('r1')!;
    expect(room.view.seats.values.map(hiveSeatName), ['洋槐', '椴树', '枇杷']);
    expect([for (final seat in room.view.seats.keys) model.cells[room.cells[seat]]!.name], ['洋槐', '椴树', '枇杷']);
    expect(model.room('r2')!.view.seats.values.map(hiveSeatName), ['DSH', 'Antigravity']);
  });

  test('who cannot go on says so', () {
    final event = HiveModel.of(hiveSample(more: 3)).events.singleWhere((event) => event.kind == HiveEventKind.trouble);
    expect((event.from, event.text, event.to.length), ('ssh:pc/codex', '额度用完了', 0));
  });

  test('agents nobody has spoken to are there, at rest', () {
    final model = HiveModel.of(hiveSample(quiet: true));
    expect((model.agents, model.busy, model.rooms.length, model.events.length), (4, 0, 0, 0));
    expect(model.cells.values.every((cell) => !cell.waiting && cell.task == null), isTrue);
    expect(HiveModel.of(const []).cells.keys, [HiveCell.you]);
  });

  test('a seat whose session is gone stays on its agent', () {
    final sources = hiveSample(), pc = sources[1];
    final model = HiveModel.of([
      sources[0],
      HiveSource(
        host: pc.host,
        name: pc.name,
        phone: false,
        view: HiveHostView(
          id: 'pc',
          name: 'pc',
          agents: pc.view.agents,
          sessions: const [],
          rooms: pc.view.rooms,
          talk: const [],
        ),
      ),
    ]);
    final codex = model.cells.values.singleWhere((cell) => cell.agent == 'codex');
    expect((codex.session, codex.busy, codex.task?.title), (null, false, '补登录测试'));
  });

  test('desktop hiveSourcesProvider surfaces a bridged neighbour phone (2 devices), deduplicates paired computers & gateway devices, and drops on disconnect', () async {
    SharedPreferences.setMockInitialValues({});
    debugDesktop = true;
    addTearDown(() => debugDesktop = false);

    final desktop = await _HiveWsServer.start('desktop-host');
    final computer2 = await _HiveWsServer.start('computer-2-host');
    addTearDown(() async {
      await desktop.close();
      await computer2.close();
    });
    desktop.publishHere(
      id: 'pc-1',
      name: 'StudyPC',
      agents: const [
        {'id': 'claude', 'label': 'Claude'},
        {'id': 'codex', 'label': 'Codex'},
        {'id': 'acp:dsh', 'label': 'DSH'},
      ],
    );
    computer2.publishHere(
      id: 'pc-2',
      name: 'WorkPC',
      agents: const [
        {'id': 'codex', 'label': 'Codex'},
      ],
    );

    // Bridge a phone into desktop's HiveNode through a relay, and also link computer-2 directly to desktop's HiveNode.
    final phoneBridge = HiveNode('phone-bridge');
    phoneBridge.append(
      'hive',
      {
        'here': {
          'id': 'phone-1',
          'name': 'localhost',
          'phone': true,
          'agents': const [
            {'id': 'dsh', 'label': 'DSH'},
          ],
          'sessions': const <Object?>[],
        },
      },
      {'k': 'here', 'x': 'here'},
    );
    final relayAllowed = RegExp(r'^[^/]+/(hive$|talk$|t/|to/)');
    final phoneRelay = HiveNode('phone-relay', may: (_, feed) => relayAllowed.hasMatch(feed));
    final cutPhone1 = _wireNodes(phoneBridge, phoneRelay);
    final cutPhone2 = _wireNodes(phoneRelay, desktop.node);
    final cutPc2 = _wireNodes(computer2.node, desktop.node);
    addTearDown(() {
      cutPc2();
      cutPhone2();
      cutPhone1();
    });

    final desktopClient = desktop.client();
    final pc2Client = computer2.client();
    addTearDown(() async {
      await desktopClient.close();
      await pc2Client.close();
    });

    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(() => _FixedSettings(true)),
        activeHostProvider.overrideWith(() => _FixedActiveHost(HostRef.thisComputer)),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: desktopClient, isLocal: false, kind: HostKind.computer, hostId: 'this')),
        ),
        computersProvider.overrideWith(
          () => _FixedComputers(const [PairedComputer(id: 'pc2-key', name: 'WorkPC', key: 'k')]),
        ),
        remoteConnectionProvider(const HostRef.computer('pc2-key')).overrideWith(
          () => _FixedRemote(
            const HostRef.computer('pc2-key'),
            HostConnection(client: pc2Client, name: 'WorkPC', isLocal: false, kind: HostKind.computer),
          ),
        ),
        thisComputerProvider.overrideWith(
          () => FakeComputer(
            ThisComputer(
              phase: ThisComputerPhase.ready,
              gateway: sampleGateway(
                devices: [
                  GatewayDevice(id: 'gw-phone', name: '小米 14', platform: 'android', online: true),
                  GatewayDevice(id: 'gw-pc2', name: 'WorkPC', platform: 'windows', computer: true, online: true),
                ],
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(hiveSourcesProvider, (_, _) {});
    addTearDown(sub.close);

    await _waitFor(() {
      final list = container.read(hiveSourcesProvider);
      return list.length == 3 && list.any((s) => s.view.id == 'phone-1') && list.any((s) => s.view.id == 'pc-2');
    });
    final sources = container.read(hiveSourcesProvider);
    // Exactly 3 devices: 这台电脑, WorkPC (direct, NOT duplicated from mesh), 小米 14 (bridged phone, NOT duplicated from gateway).
    expect(sources.map((s) => s.name).toList(), ['这台电脑', 'WorkPC', '小米 14']);
    final phone = sources.last;
    expect((phone.mobile, phone.direct, phone.client, phone.view.id), (true, false, null, 'phone-1'));
    expect(phone.watch, same(sources.first.watch));
    expect(phone.view.agents.single.id, 'dsh');
    final model = HiveModel.of(sources);
    expect((model.devices.length, model.agents), (3, 5));

    // When the phone disconnects from the mesh (while still listed online in gateway), it falls back cleanly
    // without duplicates; when also offline in gateway, only the computers remain.
    cutPhone2();
    cutPhone1();
    await _waitFor(() => container.read(hiveSourcesProvider).every((s) => s.view.id != 'phone-1'));
    expect(container.read(hiveSourcesProvider).map((s) => s.name).toList(), ['这台电脑', 'WorkPC', '小米 14']);
    expect(container.read(hiveSourcesProvider).last.view.agents, isEmpty);
  });

  test('desktop hiveSourcesProvider shows an online paired phone without a hive feed cleanly and hides it when hiveAcross is off', () async {
    SharedPreferences.setMockInitialValues({});
    debugDesktop = true;
    addTearDown(() => debugDesktop = false);

    final desktop = await _HiveWsServer.start('desktop-only');
    addTearDown(desktop.close);
    desktop.publishHere(
      id: 'pc-1',
      name: 'StudyPC',
      agents: const [
        {'id': 'codex', 'label': 'Codex'},
      ],
    );
    final desktopClient = desktop.client();
    addTearDown(desktopClient.close);

    final settings = _FixedSettings(true);
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(() => settings),
        activeHostProvider.overrideWith(() => _FixedActiveHost(HostRef.thisComputer)),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: desktopClient, isLocal: false, kind: HostKind.computer, hostId: 'this')),
        ),
        computersProvider.overrideWith(() => _FixedComputers(const [])),
        thisComputerProvider.overrideWith(
          () => FakeComputer(
            ThisComputer(
              phase: ThisComputerPhase.ready,
              gateway: sampleGateway(
                devices: const [
                  GatewayDevice(id: 'gw-phone', name: '小米 14', platform: 'android', online: true),
                  GatewayDevice(id: 'gw-ipad', name: 'iPad', platform: 'ios', online: false),
                ],
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(hiveSourcesProvider, (_, _) {});
    addTearDown(sub.close);

    await _waitFor(() => container.read(hiveSourcesProvider).first.view.id == 'pc-1');
    final sources = container.read(hiveSourcesProvider);
    expect(sources.map((s) => s.name).toList(), ['这台电脑', '小米 14']);
    expect((sources[1].mobile, sources[1].direct, sources[1].watch), (true, false, null));
    expect(sources[1].view.agents, isEmpty);

    settings.setAcross(false);
    expect(container.read(hiveSourcesProvider).map((s) => s.name).toList(), ['这台电脑']);
  });

  test('mobile hiveAcrossBridgeProvider keeps local + paired computer HiveNode bridge alive without HivePage open', () async {
    SharedPreferences.setMockInitialValues({});
    debugDesktop = false;

    final phoneEngine = await _HiveWsServer.start('phone-engine-node');
    final desktopHost = await _HiveWsServer.start('desktop-host-node');
    addTearDown(() async {
      await phoneEngine.close();
      await desktopHost.close();
    });
    phoneEngine.publishHere(
      id: 'phone-1',
      name: 'localhost',
      phone: true,
      agents: const [
        {'id': 'dsh', 'label': 'DSH'},
      ],
    );
    desktopHost.publishHere(
      id: 'pc-1',
      name: 'StudyPC',
      agents: const [
        {'id': 'codex', 'label': 'Codex'},
      ],
    );

    final localClient = phoneEngine.client();
    final pcClient = desktopHost.client();
    addTearDown(() async {
      await localClient.close();
      await pcClient.close();
    });

    final settings = _FixedSettings(true);
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(() => settings),
        activeHostProvider.overrideWith(() => _FixedActiveHost(const HostRef.computer('pc-key'))),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: pcClient, name: 'StudyPC', isLocal: false, kind: HostKind.computer)),
        ),
        localConnectionProvider.overrideWith(
          () => _FixedLocal(HostConnection(client: localClient, isLocal: true)),
        ),
      ],
    );
    addTearDown(container.dispose);

    // Watch ONLY the lightweight keep-alive provider (simulating HomeShell while HivePage is closed),
    // and attach a desktop HiveWatch to verify the full Phone -> Desktop mesh visibility end-to-end.
    final desktopClient = desktopHost.client();
    final desktopWatch = HiveWatch(desktopClient.openAgentChannel());
    addTearDown(() async {
      await desktopWatch.dispose();
      await desktopClient.close();
    });
    expect(await desktopWatch.start(), isTrue);

    final sub = container.listen(hiveAcrossBridgeProvider, (_, _) {});
    addTearDown(sub.close);

    await _waitFor(() => desktopWatch.view.neighbours.any((n) => n.id == 'phone-1'));
    final discovered = desktopWatch.view.neighbours.single;
    expect((discovered.id, discovered.isPhone, discovered.agents.single.id), ('phone-1', true, 'dsh'));

    // Turning hiveAcross off tears down the bridge cleanly and removes the phone from Desktop HiveWatch.
    settings.setAcross(false);
    await _waitFor(() => desktopWatch.view.neighbours.isEmpty);
    expect(desktopHost.node.reaches('phone-engine-node'), isFalse);
  });

  test('HiveModel hides deleted rooms and preserves past messages from removed seats via formerSeats (#3873, #3905)', () {
    final log = RoomLog();
    for (final raw in <Map<String, Object?>>[
      {
        'id': '1.pc.a',
        'at': [1, 'pc'],
        'time': hiveNow - 60_000,
        'by': 'you',
        'open': {'title': 'seat cleanup', 'cwd': '/w'},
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
        'seat': {'id': 'codex', 'agent': 'codex', 'node': 'pc-1', 'label': 'Codex'},
      },
      {
        'id': '4.pc.a',
        'at': [4, 'pc'],
        'time': hiveNow - 55_000,
        'by': 'codex',
        'say': 'leaving a note before removal',
        'to': <String>[],
      },
      {'id': '5.pc.a', 'at': [5, 'pc'], 'time': hiveNow - 50_000, 'by': 'you', 'seatRemove': 'codex'},
    ]) {
      log.know(RoomRecord.fromJson(raw)!);
    }

    final deletedLog = RoomLog();
    deletedLog.know(
      RoomRecord.fromJson({
        'id': '1.pc.b',
        'at': [1, 'pc'],
        'time': hiveNow - 40_000,
        'by': 'you',
        'open': {'title': 'deleted room', 'cwd': '/w'},
      })!,
    );
    deletedLog.know(
      RoomRecord.fromJson({'id': '2.pc.b', 'at': [2, 'pc'], 'time': hiveNow - 30_000, 'by': 'you', 'deleted': true})!,
    );

    final peerTombstoneLog = RoomLog();
    peerTombstoneLog.know(
      RoomRecord.fromJson({
        'id': '1.pc.c',
        'at': [1, 'pc'],
        'time': hiveNow - 35_000,
        'by': 'you',
        'open': {'title': 'remote deleted', 'cwd': '/w'},
      })!,
    );

    final src1 = HiveSource(
      host: HostRef.local,
      name: 'Phone',
      phone: true,
      view: HiveHostView(
        id: 'pc-1',
        name: 'Phone',
        agents: const [(id: 'claude', label: 'Claude')],
        sessions: const [],
        rooms: {'r-keep': log, 'r-del': deletedLog, 'r-peer-del': peerTombstoneLog},
        talk: const [],
      ),
    );
    final src2 = HiveSource(
      host: const HostRef.computer('pc-2'),
      name: 'PC',
      phone: false,
      view: const HiveHostView(
        id: 'pc-2',
        name: 'PC',
        agents: [],
        sessions: [],
        rooms: {},
        talk: [],
        deletedRooms: {'r-peer-del'},
      ),
    );

    final model = HiveModel.of([src1, src2]);
    expect(model.rooms.map((r) => r.id), ['r-keep']);
    final kept = model.room('r-keep')!;
    expect(kept.cells.keys, ['you', 'claude']);
    final codexMsg = model.events.singleWhere((e) => e.text == 'leaving a note before removal');
    expect(model.who(codexMsg.from)?.agent, 'codex');
  });

  test('hiveSourcesProvider discovers agent-host-enabled SSH hosts, deduplicates against paired computers, and links them (#3896)', () async {
    SharedPreferences.setMockInitialValues({'agent_host.on.ssh-enabled': true, 'agent_host.on.ssh-dup': true});
    debugDesktop = false;

    final phone = await _HiveWsServer.start('phone-ssh-test');
    final sshServer = await _HiveWsServer.start('ssh-enabled-node');
    final pairedDup = await _HiveWsServer.start('paired-dup-node');
    addTearDown(() async {
      await phone.close();
      await sshServer.close();
      await pairedDup.close();
    });
    phone.publishHere(id: 'phone-1', name: 'localhost', phone: true, agents: const [{'id': 'dsh', 'label': 'DSH'}]);
    sshServer.publishHere(id: 'ssh-host-1', name: 'ProdBox', agents: const [{'id': 'codex', 'label': 'Codex'}]);
    pairedDup.publishHere(id: 'dup-host-1', name: 'DualBox', agents: const [{'id': 'claude', 'label': 'Claude'}]);

    final phoneClient = phone.client();
    final sshClient = sshServer.client();
    final dupClient = pairedDup.client();
    final dupSshClient = pairedDup.client();
    addTearDown(() async {
      await phoneClient.close();
      await sshClient.close();
      await dupClient.close();
      await dupSshClient.close();
    });

    final hosts = [
      const SshHostConfig(id: 'ssh-enabled', name: 'ProdBox', host: '10.0.0.10', user: 'dev'),
      const SshHostConfig(id: 'ssh-disabled', name: 'PlainBox', host: '10.0.0.11', user: 'dev'),
      const SshHostConfig(
        id: 'ssh-attach',
        name: 'AttachBox',
        host: '10.0.0.12',
        user: 'dev',
        dshMode: SshDshMode.attachOnly,
      ),
      const SshHostConfig(id: 'ssh-dup', name: 'DualBoxSSH', host: '10.0.0.13', user: 'dev'),
    ];
    const paired = [PairedComputer(id: 'pc-dup', name: 'DualBox', key: 'k-dup')];
    final settings = _FixedSettings(true);

    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(() => settings),
        activeHostProvider.overrideWith(() => _FixedActiveHost(HostRef.local)),
        activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: phoneClient, isLocal: true))),
        localConnectionProvider.overrideWith(() => _FixedLocal(HostConnection(client: phoneClient, isLocal: true))),
        hostsProvider.overrideWith(() => _FixedHosts(hosts)),
        computersProvider.overrideWith(() => _FixedComputers(paired)),
        remoteConnectionProvider(const HostRef.computer('pc-dup')).overrideWith(
          () => _FixedRemote(
            const HostRef.computer('pc-dup'),
            HostConnection(client: dupClient, name: 'DualBox', isLocal: false, kind: HostKind.computer, hostId: 'pc-dup'),
          ),
        ),
        remoteConnectionProvider(const HostRef.ssh('ssh-enabled')).overrideWith(
          () => _FixedRemote(
            const HostRef.ssh('ssh-enabled'),
            HostConnection(client: sshClient, name: 'ProdBox', isLocal: false, kind: HostKind.ssh, hostId: 'ssh-enabled'),
          ),
        ),
        remoteConnectionProvider(const HostRef.ssh('ssh-dup')).overrideWith(
          () => _FixedRemote(
            const HostRef.ssh('ssh-dup'),
            HostConnection(client: dupSshClient, name: 'DualBoxSSH', isLocal: false, kind: HostKind.ssh, hostId: 'ssh-dup'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(hiveSourcesProvider, (_, _) {});
    addTearDown(sub.close);

    await _waitFor(() {
      final list = container.read(hiveSourcesProvider);
      return list.any((s) => s.host == const HostRef.ssh('ssh-enabled') && s.view.id == 'ssh-host-1') &&
          list.any((s) => s.host == const HostRef.computer('pc-dup') && s.view.id == 'dup-host-1');
    });

    final sources = container.read(hiveSourcesProvider);
    expect(sources.map((s) => s.host).toList(), [
      HostRef.local,
      const HostRef.computer('pc-dup'),
      const HostRef.ssh('ssh-enabled'),
    ]);
    expect(container.read(hiveHasCrossDeviceHostsProvider), isTrue);

    // Turning hiveAcross off hides non-active SSH hosts too.
    settings.setAcross(false);
    expect(container.read(hiveSourcesProvider).map((s) => s.host).toList(), [HostRef.local]);
  });

  test('mobile hiveAcrossBridgeProvider bridges active SSH agent-host and skips plain SSH without agent-host (#3896)', () async {
    SharedPreferences.setMockInitialValues({'agent_host.on.ssh-1': true});
    debugDesktop = false;

    final phoneEngine = await _HiveWsServer.start('phone-ssh-bridge');
    final sshHost = await _HiveWsServer.start('ssh-host-bridge');
    addTearDown(() async {
      await phoneEngine.close();
      await sshHost.close();
    });
    phoneEngine.publishHere(id: 'phone-1', name: 'localhost', phone: true, agents: const [{'id': 'dsh', 'label': 'DSH'}]);
    sshHost.publishHere(id: 'ssh-1', name: 'ProdBox', agents: const [{'id': 'codex', 'label': 'Codex'}]);

    final localClient = phoneEngine.client();
    final sshAgentConn = DshConnection(Uri.parse('http://127.0.0.1:${sshHost.server.port}'));
    final sshClient = sshHost.client()..agentHost = () async => sshAgentConn;
    final plainSshClient = sshHost.client();
    final observerClient = sshHost.client();
    final observerWatch = HiveWatch(observerClient.openAgentChannel());
    addTearDown(() async {
      await observerWatch.dispose();
      await observerClient.close();
      await localClient.close();
      await sshClient.close();
      await plainSshClient.close();
      sshAgentConn.close();
    });
    expect(await observerWatch.start(), isTrue);

    // Plain SSH host without agent-host must not bridge or open a Hive WebSocket.
    final plainContainer = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(() => _FixedSettings(true)),
        activeHostProvider.overrideWith(() => _FixedActiveHost(const HostRef.ssh('ssh-plain'))),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: plainSshClient, name: 'PlainBox', isLocal: false, kind: HostKind.ssh, hostId: 'ssh-plain')),
        ),
        localConnectionProvider.overrideWith(() => _FixedLocal(HostConnection(client: localClient, isLocal: true))),
        hostsProvider.overrideWith(
          () => _FixedHosts(const [SshHostConfig(id: 'ssh-plain', name: 'PlainBox', host: '10.0.0.9', user: 'dev')]),
        ),
      ],
    );
    addTearDown(plainContainer.dispose);
    final plainSub = plainContainer.listen(hiveAcrossBridgeProvider, (_, _) {});
    addTearDown(plainSub.close);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(observerWatch.view.neighbours, isEmpty);

    // Managed SSH host with agent-host enabled bridges phone + SSH without HivePage open.
    final settings = _FixedSettings(true);
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(() => settings),
        activeHostProvider.overrideWith(() => _FixedActiveHost(const HostRef.ssh('ssh-1'))),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: sshClient, name: 'ProdBox', isLocal: false, kind: HostKind.ssh, hostId: 'ssh-1')),
        ),
        localConnectionProvider.overrideWith(() => _FixedLocal(HostConnection(client: localClient, isLocal: true))),
        hostsProvider.overrideWith(
          () => _FixedHosts(const [SshHostConfig(id: 'ssh-1', name: 'ProdBox', host: '10.0.0.10', user: 'dev')]),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(hiveAcrossBridgeProvider, (_, _) {});
    addTearDown(sub.close);

    await _waitFor(() => observerWatch.view.neighbours.any((n) => n.id == 'phone-1'));
    expect(observerWatch.view.neighbours.single.agents.single.id, 'dsh');
  });

  test('paired computers and SSH agent-host are introduced in a single pass and tolerate disposal mid-await (#3896)', () async {
    SharedPreferences.setMockInitialValues({'agent_host.on.ssh-1': true});
    debugDesktop = false;

    final gwConn = _FakeGatewayConnection('ssh-gw-id');
    addTearDown(gwConn.close);

    final phone = await _HiveWsServer.start('phone-intro');
    final pc1 = await _HiveWsServer.start('pc1-intro');
    final pc2 = await _HiveWsServer.start('pc2-intro');
    final ssh = await _HiveWsServer.start('ssh-intro');
    addTearDown(() async {
      await phone.close();
      await pc1.close();
      await pc2.close();
      await ssh.close();
    });
    phone.publishHere(id: 'phone-1', name: 'localhost', phone: true, agents: const [{'id': 'dsh', 'label': 'DSH'}]);
    pc1.publishHere(id: 'pc-1', name: 'PC1', agents: const [{'id': 'codex', 'label': 'Codex'}]);
    pc2.publishHere(id: 'pc-2', name: 'PC2', agents: const [{'id': 'claude', 'label': 'Claude'}]);
    ssh.publishHere(id: 'ssh-1', name: 'ProdBox', agents: const [{'id': 'codex', 'label': 'Codex'}]);

    final phoneClient = phone.client();
    final pc1Client = pc1.client()..agentHost = () async => gwConn;
    final pc2Client = pc2.client()..agentHost = () async => gwConn;
    final sshClient = ssh.client()..agentHost = () async => gwConn;
    addTearDown(() async {
      await phoneClient.close();
      await pc1Client.close();
      await pc2Client.close();
      await sshClient.close();
    });

    final introducer = _RecordingIntroducer();
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(() => _FixedSettings(true)),
        computerIntroducerProvider.overrideWithValue(introducer),
        activeHostProvider.overrideWith(() => _FixedActiveHost(HostRef.local)),
        activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: phoneClient, isLocal: true))),
        localConnectionProvider.overrideWith(() => _FixedLocal(HostConnection(client: phoneClient, isLocal: true))),
        computersProvider.overrideWith(
          () => _FixedComputers(const [
            PairedComputer(id: 'pc-1', name: 'PC1', key: 'k1'),
            PairedComputer(id: 'pc-2', name: 'PC2', key: 'k2'),
          ]),
        ),
        hostsProvider.overrideWith(
          () => _FixedHosts(const [SshHostConfig(id: 'ssh-1', name: 'ProdBox', host: '10.0.0.10', user: 'dev')]),
        ),
        remoteConnectionProvider(const HostRef.computer('pc-1')).overrideWith(
          () => _FixedRemote(
            const HostRef.computer('pc-1'),
            HostConnection(client: pc1Client, name: 'PC1', isLocal: false, kind: HostKind.computer, hostId: 'pc-1'),
          ),
        ),
        remoteConnectionProvider(const HostRef.computer('pc-2')).overrideWith(
          () => _FixedRemote(
            const HostRef.computer('pc-2'),
            HostConnection(client: pc2Client, name: 'PC2', isLocal: false, kind: HostKind.computer, hostId: 'pc-2'),
          ),
        ),
        remoteConnectionProvider(const HostRef.ssh('ssh-1')).overrideWith(
          () => _FixedRemote(
            const HostRef.ssh('ssh-1'),
            HostConnection(client: sshClient, name: 'ProdBox', isLocal: false, kind: HostKind.ssh, hostId: 'ssh-1'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(hiveSourcesProvider, (_, _) {});
    addTearDown(sub.close);

    await _waitFor(() => introducer.runs.any((ids) => ids.containsAll(const ['pc-1', 'pc-2', 'ssh-gw-id'])));
    expect(introducer.runs.last, {'pc-1', 'pc-2', 'ssh-gw-id'});

    // Disposal mid-await must not throw StateError from ref.read after unmount.
    final gate = Completer<DshConnection?>();
    final slowSsh = ssh.client()..agentHost = () => gate.future;
    addTearDown(slowSsh.close);
    final c2 = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(() => _FixedSettings(true)),
        computerIntroducerProvider.overrideWithValue(_RecordingIntroducer()),
        activeHostProvider.overrideWith(() => _FixedActiveHost(HostRef.local)),
        activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: phoneClient, isLocal: true))),
        localConnectionProvider.overrideWith(() => _FixedLocal(HostConnection(client: phoneClient, isLocal: true))),
        computersProvider.overrideWith(() => _FixedComputers(const [PairedComputer(id: 'pc-1', name: 'PC1', key: 'k1')])),
        hostsProvider.overrideWith(
          () => _FixedHosts(const [SshHostConfig(id: 'ssh-1', name: 'ProdBox', host: '10.0.0.10', user: 'dev')]),
        ),
        remoteConnectionProvider(const HostRef.computer('pc-1')).overrideWith(
          () => _FixedRemote(
            const HostRef.computer('pc-1'),
            HostConnection(client: pc1Client, name: 'PC1', isLocal: false, kind: HostKind.computer, hostId: 'pc-1'),
          ),
        ),
        remoteConnectionProvider(const HostRef.ssh('ssh-1')).overrideWith(
          () => _FixedRemote(
            const HostRef.ssh('ssh-1'),
            HostConnection(client: slowSsh, name: 'ProdBox', isLocal: false, kind: HostKind.ssh, hostId: 'ssh-1'),
          ),
        ),
      ],
    );
    final sub2 = c2.listen(hiveSourcesProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    sub2.close();
    c2.dispose();
    gate.complete(gwConn);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
}
