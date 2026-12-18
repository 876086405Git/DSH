// Desktop host normalization tests (Issue #3909):
// - Restoring persisted `local:local` on desktop normalizes to `computer:this`
//   and connects through `remoteConnectionProvider(HostRef.thisComputer)`.
// - Calling `select(HostRef.local)` on desktop normalizes to `HostRef.thisComputer`.
// - Mobile (`defaultHostProvider == HostRef.local`) preserves `HostRef.local` unchanged.
// - RemoteScreen hides the remote active card on `thisComputer` and switches back
//   to `thisComputer` (not `local:local`) when leaving a remote host on desktop.

import 'dart:convert';

import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/remote_screen.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../remote/support/fake_relay.dart';
import '../remote/support/fake_ssh.dart';
import '../shell/golden_harness.dart' show FakeRuntime, goldenApp, runningStatus, usePhoneSurface;

class _FakeLocalConnection extends LocalConnectionController {
  _FakeLocalConnection(this._connection);

  final HostConnection? _connection;

  @override
  Future<HostConnection?> build() async => _connection;
}

class _FakeRemoteConnection extends RemoteConnectionController {
  _FakeRemoteConnection(super.host, this._connection);

  final HostConnection? _connection;

  @override
  Future<HostConnection?> build() async => _connection;
}

class _RawLocalActiveHost extends ActiveHostController {
  @override
  HostRef build() => HostRef.local;
}

Future<void> _flush() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ActiveHostController & activeConnectionProvider normalization (#3909)', () {
    test('desktop restores persisted local:local as thisComputer and connects to thisComputer', () async {
      SharedPreferences.setMockInitialValues({
        ActiveHostController.prefsKey: HostRef.local.encode(),
        'last_session_selection': jsonEncode({'host': 'local:local', 'sessionId': null}),
      });

      final desktopClient = DshClient(DshConnection(Uri.parse('http://127.0.0.1:45501')));
      addTearDown(desktopClient.close);
      final desktopConn = HostConnection(
        client: desktopClient,
        label: '这台电脑',
        isLocal: false,
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        hasDsh: true,
      );

      final container = ProviderContainer(
        overrides: [
          defaultHostProvider.overrideWithValue(HostRef.thisComputer),
          localConnectionProvider.overrideWith(() => _FakeLocalConnection(null)),
          remoteConnectionProvider(HostRef.thisComputer).overrideWith(
            () => _FakeRemoteConnection(HostRef.thisComputer, desktopConn),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.listen(activeHostProvider, (_, _) {});
      container.listen(activeConnectionProvider, (_, _) {});
      await container.read(activeHostProvider.notifier).ready;
      await _flush();

      expect(container.read(activeHostProvider), HostRef.thisComputer);
      expect(container.read(activeConnectionProvider).value, same(desktopConn));

      final prefs = await SharedPreferences.getInstance();
      expect(HostRef.decode(prefs.getString(ActiveHostController.prefsKey)), HostRef.thisComputer);
    });

    test('desktop select(HostRef.local) normalizes to thisComputer without persisting local:local', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer(
        overrides: [defaultHostProvider.overrideWithValue(HostRef.thisComputer)],
      );
      addTearDown(container.dispose);

      await container.read(activeHostProvider.notifier).ready;
      container.read(activeHostProvider.notifier).select(const HostRef.ssh('ssh-1'));
      expect(container.read(activeHostProvider), const HostRef.ssh('ssh-1'));

      container.read(activeHostProvider.notifier).select(HostRef.local);
      await _flush();

      expect(container.read(activeHostProvider), HostRef.thisComputer);
      final prefs = await SharedPreferences.getInstance();
      expect(HostRef.decode(prefs.getString(ActiveHostController.prefsKey)), HostRef.thisComputer);
    });

    test('desktop activeConnectionProvider routes raw HostRef.local to thisComputer', () async {
      SharedPreferences.setMockInitialValues({});
      final desktopClient = DshClient(DshConnection(Uri.parse('http://127.0.0.1:45502')));
      addTearDown(desktopClient.close);
      final desktopConn = HostConnection(
        client: desktopClient,
        label: '这台电脑',
        isLocal: false,
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        hasDsh: true,
      );

      final container = ProviderContainer(
        overrides: [
          defaultHostProvider.overrideWithValue(HostRef.thisComputer),
          activeHostProvider.overrideWith(_RawLocalActiveHost.new),
          localConnectionProvider.overrideWith(() => _FakeLocalConnection(null)),
          remoteConnectionProvider(HostRef.thisComputer).overrideWith(
            () => _FakeRemoteConnection(HostRef.thisComputer, desktopConn),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.listen(activeConnectionProvider, (_, _) {});
      await _flush();
      expect(container.read(activeConnectionProvider).value, same(desktopConn));
    });

    test('mobile preserves HostRef.local on restore, select, and activeConnectionProvider', () async {
      SharedPreferences.setMockInitialValues({ActiveHostController.prefsKey: HostRef.local.encode()});
      final phoneClient = DshClient(DshConnection(Uri.parse('http://127.0.0.1:45503')));
      addTearDown(phoneClient.close);
      final phoneConn = HostConnection(client: phoneClient, isLocal: true);

      final container = ProviderContainer(
        overrides: [
          defaultHostProvider.overrideWithValue(HostRef.local),
          localConnectionProvider.overrideWith(() => _FakeLocalConnection(phoneConn)),
        ],
      );
      addTearDown(container.dispose);

      container.listen(activeHostProvider, (_, _) {});
      container.listen(activeConnectionProvider, (_, _) {});
      await container.read(activeHostProvider.notifier).ready;
      await _flush();

      expect(container.read(activeHostProvider), HostRef.local);
      expect(container.read(activeConnectionProvider).value, same(phoneConn));

      container.read(activeHostProvider.notifier).select(const HostRef.ssh('ssh-1'));
      container.read(activeHostProvider.notifier).select(HostRef.local);
      await _flush();
      expect(container.read(activeHostProvider), HostRef.local);
    });
  });

  group('RemoteScreen active host card on desktop (#3909)', () {
    testWidgets('hides active card on thisComputer and switches back to thisComputer from SSH', (tester) async {
      SharedPreferences.setMockInitialValues({
        HostsController.prefsKey: jsonEncode([sampleSsh.toJson()]),
      });
      usePhoneSurface(tester);

      final secrets = MemorySecretStore();
      final relay = FakeRelayBackend(user: sampleRelayUser, hosts: const []);

      await tester.pumpWidget(
        goldenApp(
          home: const RemoteScreen(),
          brightness: Brightness.light,
          overrides: [
            defaultHostProvider.overrideWithValue(HostRef.thisComputer),
            secretStoreProvider.overrideWithValue(secrets),
            networkKicksProvider.overrideWithValue(const Stream.empty()),
            relayBackendProvider.overrideWithValue(relay),
            hostLinkStatusProvider.overrideWith((ref, host) => Stream.value(HostLinkStatus.idle)),
            urlOpenerProvider.overrideWithValue((_) async => true),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
      expect(container.read(activeHostProvider), HostRef.thisComputer);
      // Must NOT show a "Using This computer / Switch to this phone" card on desktop.
      expect(find.text('切回本机'), findsNothing);
      expect(find.textContaining('正在使用'), findsNothing);

      // Switching to a remote SSH host shows the active card; returning goes to thisComputer.
      container.read(activeHostProvider.notifier).select(HostRef.ssh(sampleSsh.id));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('正在使用'), findsOneWidget);
      expect(find.text('这台电脑'), findsOneWidget);

      await tester.tap(find.text('这台电脑'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(container.read(activeHostProvider), HostRef.thisComputer);
      expect(find.textContaining('正在使用'), findsNothing);
    });
  });
}
