// DSH-free SSH agent-host mode, concurrent multi-SSH Hive membership (mobile &
// desktop), TOFU pinning helper, and paired-computer relay URL/token editing.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/remote/ssh/ssh_link.dart';
import 'package:dsh_app/state/agent_host_state.dart';
import 'package:dsh_app/state/computers_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/remote/host_key_dialog.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart'
    show
        GatewayDialer,
        GatewayHostInfo,
        GatewayPairLink,
        GatewayPath,
        GatewaySession,
        GatewayStream,
        GatewayTarget,
        X25519KeyPair,
        gatewayKeyHash;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../desktop/support.dart' show FakeComputer;
import 'support/fake_relay.dart';
import 'support/fake_ssh.dart';

class _PendingCarrier extends DshCarrier {
  @override
  String get kind => 'stub';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) =>
      Completer<RpcResult>().future;

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => Completer<DshMuxLink>().future;

  @override
  Future<void> close() async {}
}

class _FixedSettings extends SettingsController {
  _FixedSettings(this._value);

  final AppSettings _value;

  @override
  AppSettings build() => _value;
}

class _FixedLocalConnection extends LocalConnectionController {
  _FixedLocalConnection(this._connection);

  final HostConnection? _connection;

  @override
  Future<HostConnection?> build() async => _connection;
}

class _FixedRemoteConnection extends RemoteConnectionController {
  _FixedRemoteConnection(super.host, this._map);

  final Map<HostRef, HostConnection?> _map;

  @override
  Future<HostConnection?> build() async => _map[host];
}

class _FakeGatewaySession implements GatewaySession {
  _FakeGatewaySession(this.host);

  @override
  final GatewayHostInfo host;

  final _done = Completer<void>();

  @override
  bool get closed => _done.isCompleted;

  @override
  Future<void> get done => _done.future;

  @override
  Stream<GatewayStream> get incoming => const Stream.empty();

  @override
  GatewayStream open(String service) => throw UnimplementedError();

  @override
  Future<void> close() async {
    if (!_done.isCompleted) _done.complete();
  }
}

Backoff _quickBackoff({int maxAttempts = 4}) => Backoff(
  initial: const Duration(milliseconds: 10),
  max: const Duration(milliseconds: 30),
  maxAttempts: maxAttempts,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final agentsOnlyConfig = sampleSsh.copyWith(dshMode: SshDshMode.none);

  setUp(() {
    debugDesktop = false;
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() => debugDesktop = null);

  group('SshHostConfig SshDshMode.none & joinHive', () {
    test('round-trips dshMode.none and joinHive in JSON and copyWith (plus legacy agentHost alias)', () {
      final config = sampleSsh.copyWith(dshMode: SshDshMode.none, joinHive: true);
      final json = config.toJson();
      expect(json['dshMode'], 'none');
      expect(json['joinHive'], isTrue);

      final decoded = SshHostConfig.fromJson(jsonDecode(jsonEncode(json)))!;
      expect(decoded, config);
      expect(decoded.dshMode, SshDshMode.none);
      expect(decoded.joinHive, isTrue);
      expect(decoded.hashCode, config.hashCode);

      // Legacy 'agentHost' JSON alias maps cleanly to SshDshMode.none.
      final legacyAlias = SshHostConfig.fromJson({
        'id': 'ssh-alias',
        'host': '10.0.0.2',
        'user': 'u',
        'dshMode': 'agentHost',
        'joinHive': true,
      })!;
      expect(legacyAlias.dshMode, SshDshMode.none);
      expect(legacyAlias.joinHive, isTrue);

      // Legacy JSON without joinHive or with unknown dshMode defaults cleanly.
      final legacy = SshHostConfig.fromJson({'id': 'ssh-1', 'host': '10.0.0.1', 'user': 'u'})!;
      expect(legacy.dshMode, SshDshMode.managed);
      expect(legacy.joinHive, isFalse);
      expect(legacy.toJson().containsKey('joinHive'), isFalse);

      // Equality distinguishes joinHive.
      expect(config.copyWith(joinHive: false), isNot(config));
    });

    test('toggling joinHive leaves connectionKey and pinned host key invariant', () {
      final off = sampleSsh.copyWith(dshMode: SshDshMode.none, joinHive: false);
      final on = off.copyWith(joinHive: true);
      expect(on.connectionKey, off.connectionKey);
      expect(on.hostKeyFingerprint, off.hostKeyFingerprint);
      expect(on.hostKeyType, off.hostKeyType);
      // Switching dshMode DOES change connectionKey.
      expect(off.connectionKey, isNot(sampleSsh.connectionKey));
    });
  });

  group('SshHostLink SshDshMode.none', () {
    test('connects SSH without starting DSH and applies joinHive updateConfig in place', () async {
      final server = FakeSshServer();
      final link = SshHostLink(
        config: agentsOnlyConfig,
        loadSecrets: () async => const SshSecrets(password: 'pw'),
        transportFactory: server.connect,
        backoff: _quickBackoff(),
        keepAliveInterval: const Duration(hours: 1),
      );
      addTearDown(link.close);

      final client = await link.open();
      expect(link.hasDsh, isFalse);
      expect(link.status.isConnected, isTrue);
      expect(client.mux.state, DshConnectionState.idle, reason: 'SshDshMode.none must not start DSH mux');
      expect(server.remote.launches, 0, reason: 'must never launch dsh web');
      expect(server.last.scripts, isEmpty);
      expect(server.last.tunnels, isEmpty);
      await expectLater(link.restartManaged(), throwsStateError);

      // updateConfig applies joinHive without closing transport.
      link.updateConfig(agentsOnlyConfig.copyWith(joinHive: true));
      expect(link.config.joinHive, isTrue);
      expect(server.transports, hasLength(1));

      await link.close();
      expect(server.last.isClosed, isTrue);
    });

    test('remoteConnectionProvider propagates hasDsh=false and wires agentHost via agentHostProvider', () async {
      final server = FakeSshServer();
      final secrets = MemorySecretStore();
      final container = ProviderContainer(
        overrides: [
          secretStoreProvider.overrideWithValue(secrets),
          networkKicksProvider.overrideWithValue(const Stream.empty()),
          sshTransportFactoryProvider.overrideWithValue(server.connect),
        ],
      );
      addTearDown(container.dispose);

      await container.read(hostsProvider.notifier).ready;
      await container.read(hostsProvider.notifier).saveSsh(agentsOnlyConfig, secrets: const SshSecrets(password: 'pw'));

      final host = HostRef.ssh(agentsOnlyConfig.id);
      final connection = await container.read(remoteConnectionProvider(host).future);
      expect(connection, isNotNull);
      expect(connection!.hasDsh, isFalse);
      expect(connection.client.agentHost, isNotNull);
      expect(connection.client.canReachAgentBackends, isTrue);
      expect(container.exists(agentHostProvider(host)), isTrue);
    });
  });

  group('HostsController.setSshJoinHive', () {
    test('updates joinHive in place without touching secrets or pinned host key', () async {
      final secrets = MemorySecretStore();
      final container = ProviderContainer(
        overrides: [
          secretStoreProvider.overrideWithValue(secrets),
          networkKicksProvider.overrideWithValue(const Stream.empty()),
        ],
      );
      addTearDown(container.dispose);

      final hosts = container.read(hostsProvider.notifier);
      await hosts.ready;
      await hosts.saveSsh(
        agentsOnlyConfig,
        secrets: const SshSecrets(password: 'top-secret'),
      );

      final saved = await hosts.setSshJoinHive(agentsOnlyConfig.id, true);
      expect(saved, isTrue);
      final updated = container.read(hostsProvider).sshById(agentsOnlyConfig.id)!;
      expect(updated.joinHive, isTrue);
      expect(updated.hostKeyFingerprint, agentsOnlyConfig.hostKeyFingerprint);
      expect(updated.hostKeyType, agentsOnlyConfig.hostKeyType);
      expect(updated.connectionKey, agentsOnlyConfig.connectionKey);
      expect((await hosts.loadSecrets(agentsOnlyConfig.id)).password, 'top-secret');

      // Persisted across restart.
      final prefsRaw = (await SharedPreferences.getInstance()).getString(HostsController.prefsKey)!;
      final reloaded = (jsonDecode(prefsRaw) as List).map(SshHostConfig.fromJson).whereType<SshHostConfig>().single;
      expect(reloaded.joinHive, isTrue);

      // Unknown host returns false cleanly.
      expect(await hosts.setSshJoinHive('ssh-missing', true), isFalse);
    });
  });

  group('Concurrent multi-SSH Hive sources', () {
    for (final desktop in [false, true]) {
      test('includes pinned joinHive SSH hosts concurrently and skips unpinned/disabled (desktop=$desktop)', () async {
        debugDesktop = desktop;
        final sshJoinedA = sampleSsh.copyWith(dshMode: SshDshMode.none, joinHive: true);
        final sshJoinedB = const SshHostConfig(
          id: 'ssh-joined-b',
          name: 'GPU Box',
          host: '10.0.0.22',
          user: 'dev',
          dshMode: SshDshMode.managed,
          joinHive: true,
          hostKeyType: 'ssh-ed25519',
          hostKeyFingerprint: 'SHA256:pinned-b',
        );
        final sshUnpinned = const SshHostConfig(
          id: 'ssh-unpinned',
          name: 'Unverified Box',
          host: '10.0.0.23',
          user: 'dev',
          dshMode: SshDshMode.none,
          joinHive: true,
          hostKeyFingerprint: null,
        );
        final sshOptOut = const SshHostConfig(
          id: 'ssh-opt-out',
          name: 'Private Box',
          host: '10.0.0.24',
          user: 'dev',
          dshMode: SshDshMode.none,
          joinHive: false,
          hostKeyType: 'ssh-ed25519',
          hostKeyFingerprint: 'SHA256:pinned-opt-out',
        );

        SharedPreferences.setMockInitialValues({
          HostsController.prefsKey: jsonEncode([
            sshJoinedA.toJson(),
            sshJoinedB.toJson(),
            sshUnpinned.toJson(),
            sshOptOut.toJson(),
          ]),
        });

        final clientOwn = DshClient.withCarrier(_PendingCarrier());
        final clientA = DshClient.withCarrier(_PendingCarrier());
        final clientB = DshClient.withCarrier(_PendingCarrier());
        addTearDown(() async {
          await clientOwn.close();
          await clientA.close();
          await clientB.close();
        });

        final hostA = HostRef.ssh(sshJoinedA.id);
        final hostB = HostRef.ssh(sshJoinedB.id);
        final connections = <HostRef, HostConnection?>{
          if (desktop)
            HostRef.thisComputer: HostConnection(
              client: clientOwn,
              isLocal: false,
              kind: HostKind.computer,
              hostId: 'this',
              name: 'This PC',
            ),
          hostA: HostConnection(
            client: clientA,
            isLocal: false,
            kind: HostKind.ssh,
            hostId: sshJoinedA.id,
            name: sshJoinedA.name,
            hasDsh: false,
          ),
          hostB: HostConnection(
            client: clientB,
            isLocal: false,
            kind: HostKind.ssh,
            hostId: sshJoinedB.id,
            name: sshJoinedB.name,
          ),
        };

        final container = ProviderContainer(
          overrides: [
            if (desktop)
              thisComputerProvider.overrideWith(() => FakeComputer(const ThisComputer(phase: ThisComputerPhase.ready))),
            relayBackendProvider.overrideWithValue(FakeRelayBackend()),
            settingsProvider.overrideWith(() => _FixedSettings(const AppSettings(loaded: true, hiveAcross: true))),
            localConnectionProvider.overrideWith(
              () => _FixedLocalConnection(HostConnection(client: clientOwn, isLocal: true, name: '本机')),
            ),
            remoteConnectionProvider.overrideWith2((arg) => _FixedRemoteConnection(arg, connections)),
          ],
        );
        addTearDown(container.dispose);

        await container.read(hostsProvider.notifier).ready;
        await container.read(computersProvider.notifier).ready;
        await container.read(localConnectionProvider.future);
        if (desktop) await container.read(remoteConnectionProvider(HostRef.thisComputer).future);
        await container.read(remoteConnectionProvider(hostA).future);
        await container.read(remoteConnectionProvider(hostB).future);

        final sources = container.read(hiveSourcesProvider);
        final sshIds = sources.where((s) => s.host.kind == HostKind.ssh).map((s) => s.host.id).toList();
        expect(sshIds, containsAll([sshJoinedA.id, sshJoinedB.id]));
        expect(sshIds, isNot(contains(sshUnpinned.id)), reason: 'unpinned SSH host must never auto-connect in Hive');
        expect(sshIds, isNot(contains(sshOptOut.id)));

        // When hostA is already the active host, it must appear once (not duplicated).
        container.read(activeHostProvider.notifier).select(hostA);
        final withActive = container.read(hiveSourcesProvider);
        expect(withActive.where((s) => s.host == hostA), hasLength(1));
        expect(withActive.where((s) => s.host == hostB), hasLength(1));
      });
    }

    test('desktop excludes joinHive=false SSH host from Hive even when agent_host.on.<id> was true', () async {
      debugDesktop = true;
      final sshLeft = const SshHostConfig(
        id: 'ssh-left-hive',
        name: 'Left Box',
        host: '10.0.0.25',
        user: 'dev',
        dshMode: SshDshMode.managed,
        joinHive: false,
        hostKeyType: 'ssh-ed25519',
        hostKeyFingerprint: 'SHA256:pinned-left',
      );
      SharedPreferences.setMockInitialValues({
        HostsController.prefsKey: jsonEncode([sshLeft.toJson()]),
        'agent_host.on.${sshLeft.id}': true,
      });

      final clientOwn = DshClient.withCarrier(_PendingCarrier());
      final clientLeft = DshClient.withCarrier(_PendingCarrier());
      addTearDown(() async {
        await clientOwn.close();
        await clientLeft.close();
      });

      final hostLeft = HostRef.ssh(sshLeft.id);
      final connections = <HostRef, HostConnection?>{
        HostRef.thisComputer: HostConnection(
          client: clientOwn,
          isLocal: false,
          kind: HostKind.computer,
          hostId: 'this',
          name: 'This PC',
        ),
        hostLeft: HostConnection(
          client: clientLeft,
          isLocal: false,
          kind: HostKind.ssh,
          hostId: sshLeft.id,
          name: sshLeft.name,
        ),
      };

      final container = ProviderContainer(
        overrides: [
          thisComputerProvider.overrideWith(() => FakeComputer(const ThisComputer(phase: ThisComputerPhase.ready))),
          relayBackendProvider.overrideWithValue(FakeRelayBackend()),
          settingsProvider.overrideWith(() => _FixedSettings(const AppSettings(loaded: true, hiveAcross: true))),
          localConnectionProvider.overrideWith(
            () => _FixedLocalConnection(HostConnection(client: clientOwn, isLocal: true, name: '本机')),
          ),
          remoteConnectionProvider.overrideWith2((arg) => _FixedRemoteConnection(arg, connections)),
        ],
      );
      addTearDown(container.dispose);

      await container.read(hostsProvider.notifier).ready;
      await container.read(computersProvider.notifier).ready;
      await container.read(remoteConnectionProvider(HostRef.thisComputer).future);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final sources = container.read(hiveSourcesProvider);
      expect(sources.where((s) => s.host == hostLeft), isEmpty);
      expect(container.read(hiveHasCrossDeviceHostsProvider), isFalse);
    });

    test('hiveAcrossBridgeProvider bridges an active SSH host on mobile when connected', () async {
      debugDesktop = false;
      final sshConfig = sampleSsh.copyWith(dshMode: SshDshMode.none);
      SharedPreferences.setMockInitialValues({
        HostsController.prefsKey: jsonEncode([sshConfig.toJson()]),
      });

      final clientSsh = DshClient.withCarrier(_PendingCarrier());
      addTearDown(clientSsh.close);
      final hostSsh = HostRef.ssh(sshConfig.id);

      final container = ProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _FixedSettings(const AppSettings(loaded: true, hiveAcross: true))),
          localConnectionProvider.overrideWith(() => _FixedLocalConnection(null)),
          remoteConnectionProvider.overrideWith2(
            (arg) => _FixedRemoteConnection(arg, {
              hostSsh: HostConnection(
                client: clientSsh,
                isLocal: false,
                kind: HostKind.ssh,
                hostId: sshConfig.id,
                name: sshConfig.name,
                hasDsh: false,
              ),
            }),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(hostsProvider.notifier).ready;
      container.read(activeHostProvider.notifier).select(hostSsh);
      await container.read(remoteConnectionProvider(hostSsh).future);

      final sub = container.listen(hiveAcrossBridgeProvider, (_, _) {});
      addTearDown(sub.close);
      // Bridge must watch hiveWatchProvider(clientSsh) when active is SSH.
      expect(container.exists(hiveWatchProvider(clientSsh)), isTrue);
    });
  });

  group('ComputersController.updateRelay & hasRelayToken', () {
    final hostKey = X25519KeyPair.generate().publicKeyBase64Url;
    final hostId = gatewayKeyHash(hostKey);

    ProviderContainer makeContainer(MemorySecretStore secrets) {
      final container = ProviderContainer(
        overrides: [
          secretStoreProvider.overrideWithValue(secrets),
          gatewayDeviceProvider.overrideWithValue((name: 'Phone', platform: 'android')),
          gatewayDialerFactoryProvider.overrideWithValue(
            (identity, device) => _RecordingDialer(
              identity: identity,
              name: device.name,
              platform: device.platform,
              onDial: (target, pair) async => _FakeGatewaySession(
                GatewayHostInfo(
                  name: 'Studio PC',
                  id: hostId,
                  platform: 'windows',
                  version: '2.1.0',
                  token: 'host-http-token',
                ),
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('sets relay+token, keeps token, clears token, clears stale token on URL change, clears relay, validates URL', () async {
      final secrets = MemorySecretStore();
      final container = makeContainer(secrets);
      final computers = container.read(computersProvider.notifier);

      await computers.pair(
        GatewayPairLink(
          key: hostKey,
          secret: 'c2VjcmV0',
          name: 'Studio PC',
          addresses: const ['192.168.1.8:47120'],
        ),
      );
      expect(await computers.hasRelayToken(hostId), isFalse);
      expect(container.read(computersProvider).byId(hostId)!.relay, isNull);

      // 1. Set relay + token (normalizes wss:// and trailing slash, trims token).
      await computers.updateRelay(hostId, relay: 'wss://relay-a.example.com/gw/', relayToken: '  tok-a  ');
      expect(container.read(computersProvider).byId(hostId)!.relay, 'https://relay-a.example.com/gw');
      expect(await computers.hasRelayToken(hostId), isTrue);
      expect(await secrets.read(ComputersController.relayTokenKey(hostId)), 'tok-a');

      // 2. Keep existing token when relay URL is unchanged (even with trailing slash).
      await computers.updateRelay(hostId, relay: 'https://relay-a.example.com/gw/');
      expect(await computers.hasRelayToken(hostId), isTrue);
      expect(await secrets.read(ComputersController.relayTokenKey(hostId)), 'tok-a');

      // 3. Clear token only without clearing relay URL.
      await computers.updateRelay(hostId, clearToken: true);
      expect(container.read(computersProvider).byId(hostId)!.relay, 'https://relay-a.example.com/gw');
      expect(await computers.hasRelayToken(hostId), isFalse);
      expect(await secrets.read(ComputersController.relayTokenKey(hostId)), isNull);

      // Re-add token, then change relay URL without providing a new token -> stale token MUST be deleted.
      await computers.updateRelay(hostId, relayToken: 'tok-old');
      expect(await computers.hasRelayToken(hostId), isTrue);
      await computers.updateRelay(hostId, relay: 'https://relay-b.example.com');
      expect(container.read(computersProvider).byId(hostId)!.relay, 'https://relay-b.example.com');
      expect(await computers.hasRelayToken(hostId), isFalse);
      expect(await secrets.read(ComputersController.relayTokenKey(hostId)), isNull);

      // 4. Set token on relay B, then clearRelay: true -> clears both relay URL and token.
      await computers.updateRelay(hostId, relayToken: 'tok-b');
      expect(await computers.hasRelayToken(hostId), isTrue);
      await computers.updateRelay(hostId, clearRelay: true);
      expect(container.read(computersProvider).byId(hostId)!.relay, isNull);
      expect(await computers.hasRelayToken(hostId), isFalse);
      expect(await secrets.read(ComputersController.relayTokenKey(hostId)), isNull);

      // 5. Invalid URL throws ArgumentError without mutating state.
      await expectLater(
        computers.updateRelay(hostId, relay: 'http://public.example.com'),
        throwsArgumentError,
      );
      await expectLater(
        computers.updateRelay(hostId, relay: 'not a url'),
        throwsArgumentError,
      );
      expect(container.read(computersProvider).byId(hostId)!.relay, isNull);
    });
  });

  group('ensureSshHostKeyPinned', () {
    testWidgets('returns true immediately when already pinned, and prompts+pins when unpinned', (tester) async {
      final server = FakeSshServer();
      final unpinned = sampleSsh.copyWith(hostKeyType: () => null, hostKeyFingerprint: () => null);
      late bool? alreadyPinnedResult;
      late bool? promptedResult;
      late WidgetRef capturedRef;

      await tester.pumpWidget(
        testApp(
          Consumer(
            builder: (context, ref, _) {
              capturedRef = ref;
              return Scaffold(
                body: Column(
                  children: [
                    TextButton(
                      onPressed: () async {
                        alreadyPinnedResult = await ensureSshHostKeyPinned(context, ref, sampleSsh);
                      },
                      child: const Text('pinned'),
                    ),
                    TextButton(
                      onPressed: () async {
                        promptedResult = await ensureSshHostKeyPinned(context, ref, unpinned);
                      },
                      child: const Text('unpinned'),
                    ),
                  ],
                ),
              );
            },
          ),
          overrides: [
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            sshTransportFactoryProvider.overrideWithValue(server.connect),
          ],
        ),
      );
      await capturedRef.read(hostsProvider.notifier).ready;
      await capturedRef.read(hostsProvider.notifier).saveSsh(unpinned);

      await tester.tap(find.text('pinned'));
      await tester.pumpAndSettle();
      expect(alreadyPinnedResult, isTrue);
      expect(server.connects, isEmpty);

      await tester.tap(find.text('unpinned'));
      await tester.pumpAndSettle();
      expect(find.byType(HostKeyDialog), findsOneWidget);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(promptedResult, isTrue);
      expect(capturedRef.read(hostsProvider).sshById(unpinned.id)?.hostKeyFingerprint, server.hostKey.fingerprint);
    });
  });
}

class _RecordingDialer extends GatewayDialer {
  _RecordingDialer({
    required super.identity,
    required super.name,
    required super.platform,
    required this.onDial,
  });

  final Future<GatewaySession> Function(GatewayTarget target, String? pair) onDial;

  @override
  Future<GatewaySession> dial(
    GatewayTarget target, {
    String? pair,
    void Function(String address)? onAddress,
    void Function(GatewayPath path)? onPath,
  }) => onDial(target, pair);
}
