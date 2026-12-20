import 'dart:async';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

import 'support/fake_remote.dart';

void main() {
  late FakeRemoteServer server;
  late RemoteAccount account;
  late MemorySecretStore secrets;
  late Map<String, RemoteHost> targets;

  setUp(() async {
    server = await FakeRemoteServer.start();
    addTearDown(server.close);
    for (final name in ['Previous', 'Alpha', 'Beta']) {
      final host = await FakeRemoteHost.start(server, name: name);
      addTearDown(host.close);
    }
    secrets = MemorySecretStore();
    account = RemoteAccount(secrets: secrets, serverUrl: server.url);
    addTearDown(account.close);
    await account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
    targets = {for (final host in await account.listHosts()) host.name: host};
  });

  Future<Object> select(String name, {void Function(RemoteConnectionState)? onState}) =>
      account.connectHost(targets[name]!, onState: onState, timeout: const Duration(seconds: 5)).then<Object>((client) {
        addTearDown(client.close);
        return client;
      }, onError: (Object error) => error);

  test('sequential connections to distinct hosts stay open; reconnecting same host retires old client', () async {
    final alpha = await select('Alpha') as DshClient;
    final beta = await select('Beta') as DshClient;
    expect(alpha.mux.state, DshConnectionState.connected);
    expect(beta.mux.state, DshConnectionState.connected);
    expect(account.clientForHost(targets['Alpha']!.id), same(alpha));
    expect(account.clientForHost(targets['Beta']!.id), same(beta));
    expect(account.activeClient, same(beta));

    final alpha2 = await select('Alpha') as DshClient;
    expect(alpha.mux.state, DshConnectionState.closed);
    expect(alpha2.mux.state, DshConnectionState.connected);
    expect(beta.mux.state, DshConnectionState.connected);
    expect(account.clientForHost(targets['Alpha']!.id), same(alpha2));
    expect(account.activeClient, same(alpha2));
    expect(server.protocolErrors, isEmpty);
  });

  test('the newest selection for the same host wins while the previous client is retiring', () async {
    final previous = await select('Alpha') as DshClient;
    final published = <RemoteConnectionPhase>[];
    final states = account.connectionStates.listen((state) {
      if (state.hostId == targets['Alpha']!.id && state.phase == RemoteConnectionPhase.connecting) {
        published.add(state.phase);
      }
    });
    addTearDown(states.cancel);
    // A third connect for Alpha starts during the first client's close, before the second can open.
    final third = previous.remoteCarrier!.states
        .firstWhere((state) => state.phase == RemoteConnectionPhase.closed)
        .then((_) => select('Alpha'));
    final second = await select('Alpha');
    final last = await third;
    expect(published, [RemoteConnectionPhase.connecting]);
    expect(second, isA<RemoteConnectException>());
    expect(last, isA<DshClient>());
    expect(account.clientForHost(targets['Alpha']!.id), same(last));
    expect((last as DshClient).mux.state, DshConnectionState.connected);
    expect(server.protocolErrors, isEmpty);
  });

  test('only the last selection for the same host may open while the account restores', () async {
    await account.close();
    account = RemoteAccount(secrets: secrets, serverUrl: server.url);
    addTearDown(account.close);
    final firstStates = <RemoteConnectionState>[];
    final selections = await Future.wait([select('Alpha', onState: firstStates.add), select('Alpha')]);
    expect(firstStates, isEmpty);
    expect(selections.first, isA<RemoteConnectException>());
    expect(selections.last, isA<DshClient>());
    expect(account.clientForHost(targets['Alpha']!.id), same(selections.last));
    expect(server.protocolErrors, isEmpty);
  });

  for (final action in ['close', 'logout']) {
    test('$action retires a selection still waiting for the previous client', () async {
      final previous = await select('Previous') as DshClient;
      final states = <RemoteConnectionState>[];
      final retired = previous.remoteCarrier!.states
          .firstWhere((state) => state.phase == RemoteConnectionPhase.closed)
          .then((_) => action == 'close' ? account.close() : account.logout());
      final reconnect = await select('Previous', onState: states.add);
      await retired;
      expect(states, isEmpty);
      expect(reconnect, isA<RemoteConnectException>());
      expect(account.activeClient, isNull);
      if (action == 'logout') expect(await account.currentUser(), isNull);
      expect(server.protocolErrors, isEmpty);
    });
  }
}
