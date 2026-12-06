import 'dart:async';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

import 'support/fake_remote.dart';

void main() {
  late FakeRemoteServer server;
  late FakeRemoteHost firstHost;
  FakeRemoteHost? secondHost;
  late MemorySecretStore secrets;
  late RemoteAccount account;
  late RemoteHost firstTarget;

  setUp(() async {
    server = await FakeRemoteServer.start();
    firstHost = await FakeRemoteHost.start(server, name: 'Alpha');
    secondHost = null;
    secrets = MemorySecretStore();
    account = RemoteAccount(secrets: secrets, serverUrl: server.url);
    await account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
    firstTarget = (await account.listHosts()).single;
  });

  tearDown(() async {
    await account.close();
    await secondHost?.close();
    await firstHost.close();
    await server.close();
    expect(server.protocolErrors, isEmpty);
  });

  for (final name in ['states', 'sessions', 'failures', 'account states']) {
    test('close completes while a $name observer is paused', () async {
      final client = await account.connectHost(firstTarget);
      final carrier = client.remoteCarrier!;
      final Stream<Object?> stream = switch (name) {
        'states' => carrier.states,
        'sessions' => carrier.sessions,
        'failures' => carrier.failures,
        _ => account.connectionStates,
      };
      final done = Completer<void>();
      final events = <Object?>[];
      final sub = stream.listen(events.add, onDone: done.complete)..pause();
      final closing = name == 'account states' ? account.close() : client.close();
      try {
        await closing.timeout(const Duration(seconds: 2));
        expect(carrier.isClosed, isTrue);
        expect(carrier.session, isNull);
        expect(client.mux.state, DshConnectionState.closed);
        expect(client.mux.generation, isNull);
        await _eventually(() => firstHost.connections.isEmpty);
        expect(done.isCompleted, isFalse, reason: 'the observer still owns its paused delivery');
        sub.resume();
        await done.future.timeout(const Duration(seconds: 2));
        if (name == 'states' || name == 'account states') {
          expect(events.whereType<RemoteConnectionState>().last.phase, RemoteConnectionPhase.closed);
        }
      } finally {
        // Even the failing baseline must release its pending close before teardown.
        await sub.cancel();
        await closing.timeout(const Duration(seconds: 2));
      }
    });
  }

  test('a paused carrier observer does not hold up logout credential cleanup', () async {
    final client = await account.connectHost(firstTarget);
    final sub = client.remoteCarrier!.states.listen((_) {})..pause();
    final logout = account.logout();
    try {
      await logout.timeout(const Duration(seconds: 2));
      expect(await account.currentUser(), isNull);
      expect(secrets.values.keys.where((key) => key.endsWith('.credentials')), isEmpty);
      await _eventually(() => firstHost.connections.isEmpty);
      expect(sub.isPaused, isTrue);
    } finally {
      await sub.cancel();
      await logout.timeout(const Duration(seconds: 2));
    }
  });

  test('a paused old carrier observer does not hold up selecting another Host', () async {
    secondHost = await FakeRemoteHost.start(server, name: 'Beta');
    final secondTarget = (await account.listHosts()).singleWhere((host) => host.id == secondHost!.deviceId);
    final oldClient = await account.connectHost(firstTarget);
    final sub = oldClient.remoteCarrier!.states.listen((_) {})..pause();
    final switching = account.connectHost(secondTarget);
    try {
      final nextClient = await switching.timeout(const Duration(seconds: 2));
      expect(oldClient.remoteCarrier!.isClosed, isTrue);
      expect(nextClient.remoteCarrier!.hostId, secondTarget.id);
      expect(nextClient.mux.generation, isNotNull);
      expect(account.activeClient, same(nextClient));
      await _eventually(() => firstHost.connections.isEmpty && secondHost!.connections.length == 1);
      sub.resume();
      await Future<void>.delayed(Duration.zero);
      expect(account.activeClient, same(nextClient), reason: 'late old notifications do not replace the new owner');
    } finally {
      await sub.cancel();
      await switching.timeout(const Duration(seconds: 2));
    }
  });

  test('unpaused state observers still receive closed and done', () async {
    final client = await account.connectHost(firstTarget);
    final phases = <RemoteConnectionPhase>[];
    final done = Completer<void>();
    final sub = client.remoteCarrier!.states.listen((state) => phases.add(state.phase), onDone: done.complete);
    try {
      await client.close().timeout(const Duration(seconds: 2));
      await done.future.timeout(const Duration(seconds: 2));
      expect(phases.last, RemoteConnectionPhase.closed);
      expect(phases.where((phase) => phase == RemoteConnectionPhase.closed), hasLength(1));
    } finally {
      await sub.cancel();
    }
  });
}

Future<void> _eventually(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(predicate(), isTrue);
}
