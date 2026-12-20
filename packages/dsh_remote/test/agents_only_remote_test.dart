import 'dart:async';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

import 'support/fake_remote.dart';

const _fastMux = MuxOptions(readyTimeout: Duration(seconds: 3), retryCaps: [Duration(milliseconds: 30)]);

void main() {
  late FakeRemoteServer server;
  late MemorySecretStore secrets;
  late RemoteAccount account;

  setUp(() async {
    server = await FakeRemoteServer.start();
    secrets = MemorySecretStore();
    account = RemoteAccount(secrets: secrets, serverUrl: server.url);
    await account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
  });

  tearDown(() async {
    expect(server.protocolErrors, isEmpty);
    await account.close();
    await server.close();
  });

  Future<RemoteHost> findHost(String deviceId) async =>
      (await account.listHosts()).singleWhere((host) => host.id == deviceId);

  test('agents-only host with harness.remote.v3 + dshgo.agents-only.v1 connects and exchanges Hive frames', () async {
    final host = await FakeRemoteHost.start(server, name: 'Agents Only Host', harnessVersion: null);
    addTearDown(host.close);
    host.capabilities = ['harness.remote.v3', 'agent.backends.v1', 'dsh.go.agents.v1', 'dshgo.agents-only.v1'];
    host.describeHasDsh = false;
    host.describeGatewayId = 'gw-agents-only-1';
    host.readyFrame = (seq) => {
      'type': 'ready',
      'generation': 1,
      'clientId': 'agents-only-$seq',
      'host': {'home': '/home/agents'},
    };

    // Wire a real HiveNode on the agents-only host backing agentBackends/call + watch.
    final hostNode = HiveNode('host-node-1');
    hostNode.append('hive', {
      'here': {
        'id': 'gw-agents-only-1',
        'name': 'Agents Only Host',
        'agents': [
          {'id': 'codex', 'label': 'Codex'},
        ],
        'sessions': const <Object?>[],
      },
      'room': 'room-1',
    });
    hostNode.append('t/room-1', {
      'id': 'msg-1',
      'at': [1, hostNode.id],
      'time': 1786000000000,
      'by': roomYou,
      'say': 'hello across agents-only tunnel',
    });

    final hostLinks = <String, void Function(List<Object?>)>{};
    final watchStreams = <String, FakeHostStream>{};
    host.onOpen = (stream) {
      if (stream.endpoint != agentBackendsWatchEndpoint) return;
      final req = (stream.args['request']! as Map).cast<String, Object?>();
      final peerNode = req['node'] as String?;
      if (peerNode == null) return;
      watchStreams[peerNode] = stream;
      stream.push({'node': hostNode.id});
      final link = hostNode.link(peerNode, (frame) {
        if (!stream.closed) stream.push({'frames': [frame]});
      });
      hostLinks[peerNode] = link.receive;
    };
    host.handlers[agentBackendsCallEndpoint] = (args) {
      final req = (args['request']! as Map).cast<String, Object?>();
      switch (req['op']) {
        case 'list':
          return {
            'ok': true,
            'value': {
              'ok': true,
              'result': {
                'backends': [
                  {'id': 'codex', 'label': 'Codex', 'installed': true},
                ],
                'live': const <Object?>[],
              },
            },
          };
        case 'frames':
          final peerNode = req['node']! as String;
          final receive = hostLinks[peerNode];
          final frames = (req['frames']! as List).cast<List<Object?>>();
          for (final frame in frames) {
            receive?.call(frame);
          }
          return {'ok': true, 'value': {'ok': true, 'result': <String, Object?>{}}};
        default:
          return {
            'ok': true,
            'value': {
              'ok': false,
              'error': {'code': 'unknown-op', 'message': 'unknown op ${req['op']}'},
            },
          };
      }
    };
    host.handlers['session/list'] = (_) => {
      'ok': false,
      'error': {'code': 'DSH_NOT_AVAILABLE', 'message': 'DSH is not installed on this computer'},
    };

    final target = await findHost(host.deviceId);
    expect(target.harnessVersion, isNull);

    final client = await account.connectHost(target, muxOptions: _fastMux);
    addTearDown(client.close);

    final carrier = client.remoteCarrier!;
    expect(carrier.hasDsh, isFalse);
    expect(carrier.session!.hasDsh, isFalse);
    expect(carrier.gatewayId, 'gw-agents-only-1');
    expect(carrier.session!.gatewayId, 'gw-agents-only-1');
    expect(client.carrier.hostVersion, isNull);
    expect(client.canReachAgentBackends, isTrue);

    // Unary agentBackends/call works.
    final snapshot = await client.agentBackends();
    expect(snapshot.backends.single.id, 'codex');

    // Non-agent DSH endpoints report DSH_NOT_AVAILABLE without dropping the tunnel.
    await expectLater(
      client.listSessions(),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'DSH_NOT_AVAILABLE')),
    );
    expect(client.mux.state, DshConnectionState.connected);

    // Full Hive frame exchange over agentBackends/watch + agentBackends/call(op: 'frames').
    final clientNode = HiveNode('client-node-1');
    final channel = client.openAgentChannel(node: clientNode);
    final hive = HiveWatch(channel);
    addTearDown(hive.dispose);

    final sawHostAndRoom = Completer<HiveHostView>();
    final sub = hive.changes.listen((view) {
      if (view.id == 'gw-agents-only-1' &&
          (view.rooms['room-1']?.all.isNotEmpty ?? false) &&
          !sawHostAndRoom.isCompleted) {
        sawHostAndRoom.complete(view);
      }
    });
    addTearDown(sub.cancel);

    expect(await hive.start(), isTrue);
    final view = await sawHostAndRoom.future.timeout(const Duration(seconds: 5));
    expect(view.name, 'Agents Only Host');
    expect(view.agents.single.id, 'codex');
    expect(view.rooms['room-1']!.all.single.say, 'hello across agents-only tunnel');
    expect(watchStreams.containsKey('client-node-1'), isTrue);

    await hive.dispose();
    // Round-trip barrier so any unawaited frames/stream.close replies settle before teardown closes the client.
    expect((await client.agentBackends()).backends.single.id, 'codex');
    expect(watchStreams['client-node-1']!.closed, isTrue);
  });

  for (final caps in [
    ['agent.backends.v1', 'dsh.go.agents.v1'],
    ['agent.backends.v1'],
    ['dsh.go.agents.v1'],
  ]) {
    test('agents-only host without harness.remote.v3 ($caps) connects cleanly', () async {
      final host = await FakeRemoteHost.start(server, name: 'Upstream Agents Host', harnessVersion: null);
      addTearDown(host.close);
      host.capabilities = caps;
      host.describeGatewayId = 'gw-upstream-2';
      // Minimal synthetic ready frame without clientId/host.
      host.readyFrame = (_) => {'type': 'ready', 'generation': 1};
      host.handlers[agentBackendsCallEndpoint] = (args) => {
        'ok': true,
        'value': {
          'ok': true,
          'result': {
            'backends': [
              {'id': 'claude', 'label': 'Claude Code', 'installed': true},
            ],
            'live': const <Object?>[],
          },
        },
      };

      final target = await findHost(host.deviceId);
      final client = await account.connectHost(target, muxOptions: _fastMux);
      addTearDown(client.close);

      final carrier = client.remoteCarrier!;
      expect(carrier.hasDsh, isFalse);
      expect(carrier.gatewayId, 'gw-upstream-2');
      expect(client.carrier.hostVersion, isNull);
      expect(client.canReachAgentBackends, isTrue);
      expect((await client.agentBackends()).backends.single.id, 'claude');
    });
  }

  test('normal DSH host defaults hasDsh to true and preserves gatewayId metadata when present', () async {
    final normalHost = await FakeRemoteHost.start(server, name: 'Normal DSH');
    addTearDown(normalHost.close);

    final hybridHost = await FakeRemoteHost.start(server, name: 'Hybrid Host');
    addTearDown(hybridHost.close);
    hybridHost.capabilities = ['harness.remote.v3', 'agent.backends.v1', 'dsh.go.agents.v1'];
    hybridHost.describeHasDsh = true;
    hybridHost.describeGatewayId = 'gw-hybrid-3';

    final normalClient = await account.connectHost(await findHost(normalHost.deviceId), muxOptions: _fastMux);
    addTearDown(normalClient.close);
    expect(normalClient.remoteCarrier!.hasDsh, isTrue);
    expect(normalClient.remoteCarrier!.gatewayId, isNull);
    expect(normalClient.carrier.hostVersion, '0.2.1-rc.2');

    final hybridClient = await account.connectHost(await findHost(hybridHost.deviceId), muxOptions: _fastMux);
    addTearDown(hybridClient.close);
    expect(hybridClient.remoteCarrier!.hasDsh, isTrue);
    expect(hybridClient.remoteCarrier!.gatewayId, 'gw-hybrid-3');

    // Disconnected carrier falls back to defaults (hasDsh == true, gatewayId == null).
    await hybridClient.close();
    expect(hybridClient.remoteCarrier!.hasDsh, isTrue);
    expect(hybridClient.remoteCarrier!.gatewayId, isNull);
  });
}
