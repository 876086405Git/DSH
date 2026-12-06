import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/remote/ssh/ssh_link.dart';
import 'package:dsh_app/remote/ssh/ssh_transport.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_ssh.dart';

class _NoLocal extends LocalConnectionController {
  @override
  Future<HostConnection?> build() async => null;
}

void main() {
  for (final reselect in [false, true]) {
    test('SSH recovery owns one transport when the host is reselected: $reselect', () async {
      SharedPreferences.setMockInitialValues({
        HostsController.prefsKey: jsonEncode([sampleSsh.toJson()]),
      });
      final server = FakeSshServer();
      final connector = FakeConnector();
      final recoveryStarted = Completer<void>();
      final allowRecovery = Completer<void>();
      final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final peers = <Future<void>>[];
      final sockets = <Socket>[];
      listener.listen((peer) {
        sockets.add(peer);
        peers.add(peer.drain<void>().whenComplete(peer.destroy));
      });
      var dials = 0;
      Future<SshTransport> connect(SshConnectParams params, HostKeyCheck verify) async {
        if (++dials == 2) {
          recoveryStarted.complete();
          await allowRecovery.future;
        }
        final transport = await server.connect(params, verify);
        final socket = await Socket.connect(listener.address, listener.port);
        sockets.add(socket);
        unawaited(transport.done.then((_) => socket.destroy()));
        return transport;
      }

      final container = ProviderContainer(
        overrides: [
          localConnectionProvider.overrideWith(_NoLocal.new),
          sshLinkFactoryProvider.overrideWithValue(
            (ref, config) => SshHostLink(
              config: config,
              loadSecrets: () async => const SshSecrets(password: 'test'),
              transportFactory: connect,
              connectClient: connector.call,
              backoff: Backoff(initial: Duration.zero),
            ),
          ),
        ],
      );
      final host = HostRef.ssh(sampleSsh.id);
      final status = container.listen(hostLinkStatusProvider(host), (_, _) {});
      final active = container.listen(activeConnectionProvider, (_, _) {});
      try {
        await container.read(hostsProvider.notifier).ready;
        final selection = container.read(activeHostProvider.notifier);
        selection.select(host);
        await container.pump();
        final first = await container.read(remoteConnectionProvider(host).future);
        final link = container.read(hostLinkProvider(host))!;

        server.last.drop();
        await recoveryStarted.future;
        if (reselect) {
          // A details/status view still watches this link while chat switches away.
          selection.select(HostRef.local);
          await container.pump();
          expect(container.read(activeConnectionProvider).value, isNull);
          selection.select(host);
          await container.pump();
        }
        final reopened = container.read(remoteConnectionProvider(host).future);
        await Future<void>.delayed(Duration.zero);
        // If a separate dial started, let it connect before the older recovery returns.
        if (dials > 2) await reopened;
        final ready = link.statuses.firstWhere((state) => state.isConnected);
        allowRecovery.complete();
        await ready;
        expect((await reopened)?.client, same(first!.client));
        final done = link.statuses.drain<void>();
        active.close();
        status.close();
        container.dispose();
        await done.timeout(const Duration(seconds: 3));
        // Each simulated SSH transport owns a real TCP connection. Count EOF
        // at the peer so a forgotten transport cannot pass merely by going idle.
        final drained = await Future.wait(peers)
            .then((_) => true)
            .timeout(const Duration(seconds: 1), onTimeout: () => false);
        expect((dials, peers.length, drained), (2, 2, true));
      } finally {
        if (!allowRecovery.isCompleted) allowRecovery.complete();
        container.dispose();
        for (final transport in server.transports) {
          transport.close();
        }
        for (final socket in sockets) {
          socket.destroy();
        }
        await listener.close();
      }
    });
  }
}
