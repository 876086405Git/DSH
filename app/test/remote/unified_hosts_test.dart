// Unified same-key host deduplication (HostSheet & RemoteScreen), Gateway ->
// DSH Remote smart fallback routing (preserving strict 32B key verification and
// failing closed on keyChanged), agents-only hasDsh propagation, concurrent
// multi-host Remote Hive sources, per-host RelayHostLink teardown, and unified
// single QR scan routing.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/remote/computer/computer_link.dart';
import 'package:dsh_app/remote/computer/computer_road.dart';
import 'package:dsh_app/remote/computer/unified_computer_link.dart';
import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/remote/relay/relay_backend.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/account_state.dart';
import 'package:dsh_app/state/computers_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/unified_hosts.dart';
import 'package:dsh_app/ui/chat/empty_actions.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/ui/remote/host_switcher.dart';
import 'package:dsh_app/ui/remote/pairing_page.dart';
import 'package:dsh_app/ui/remote/remote_screen.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart'
    show
        GatewayException,
        GatewayPairLink,
        RemoteDshClient,
        RemoteHostSession,
        RemoteTunnelCarrier,
        X25519KeyPair,
        gatewayKeyHash;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../account/support.dart' show FixedAccount;
import '../chat/support/harness.dart';
import '../shell/golden_harness.dart';
import 'support/fake_relay.dart';
import 'support/fake_ssh.dart';

class _RealHttpOverrides extends HttpOverrides {}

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

class _StubRemoteCarrier extends RemoteTunnelCarrier {
  _StubRemoteCarrier({
    required super.hostId,
    required this.stubHasDsh,
    this.stubGatewayId,
  }) : super(open: (_) => Completer<RemoteHostSession>().future);

  final bool stubHasDsh;
  final String? stubGatewayId;
  bool closedFlag = false;

  @override
  bool get hasDsh => stubHasDsh;

  @override
  String? get gatewayId => stubGatewayId;

  @override
  Future<void> close() async {
    closedFlag = true;
    await super.close();
  }
}

class _FakeHostHttp {
  _FakeHostHttp._(this.server, this.dshBody);

  final HttpServer server;
  Map<String, Object?> dshBody;

  static Future<_FakeHostHttp> start({required bool hasDsh}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final body = hasDsh
        ? <String, Object?>{'v': 1, 'installed': true, 'running': true, 'port': server.port, 'token': 'dsh-tok'}
        : <String, Object?>{'v': 1, 'installed': false};
    final host = _FakeHostHttp._(server, body);
    server.listen((request) async {
      await request.drain<void>();
      final path = request.uri.path;
      Object? payload;
      var status = 200;
      if (path == '/dsh-go/v1/agent-host') {
        payload = {'v': 1, 'version': '0.1.0', 'build': 'test'};
      } else if (path == '/dsh-go/v1/dsh') {
        payload = host.dshBody;
      } else {
        status = 404;
      }
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(payload ?? {}));
      await request.response.close();
    });
    return host;
  }

  Uri get uri => Uri(scheme: 'http', host: '127.0.0.1', port: server.port);
}

class _FakeRoad implements ComputerRoad {
  _FakeRoad(this.host);

  final _FakeHostHttp? host;
  final failures = <Object>[];
  var connects = 0;
  var closed = false;

  @override
  void Function(GatewayException reason)? onBroken;

  @override
  Future<AgentsAddress> connectAgents() async {
    connects++;
    if (failures.isNotEmpty) throw failures.removeAt(0);
    if (host == null) throw const GatewayException('unreachable', 'gateway unreachable');
    return AgentsAddress(uri: host!.uri, token: 'agents-token');
  }

  @override
  Future<Uri> dshAddress(int port) async => host!.uri;

  @override
  void dropAgents() {}

  @override
  void dropDsh() {}

  @override
  void onConnected() {}

  @override
  Future<void> close() async => closed = true;
}

class _MultiHostFakeRelay extends FakeRelayBackend implements RelayMultiHostBackend, RelayPairingBackend {
  _MultiHostFakeRelay({super.user, super.hosts, this.clientFactory});

  final DshClient Function(RelayHost host)? clientFactory;
  final disconnectedHosts = <String>[];
  final resolvedScans = <String>[];
  final activeClients = <String, DshClient>{};
  RelayStateCallback? lastOnState;

  @override
  Future<DshClient> connectHost(RelayHost host, {RelayStateCallback? onState}) async {
    lastOnState = onState;
    if (clientFactory != null) {
      onState?.call(RelayConnectionState.connecting, null);
      onState?.call(RelayConnectionState.handshaking, null);
      connected.add(host.id);
      if (connectErrors.isNotEmpty) throw connectErrors.removeAt(0);
      final client = clientFactory!(host);
      activeClients[host.id] = client;
      return client;
    }
    final client = await super.connectHost(host, onState: onState);
    activeClients[host.id] = client;
    return client;
  }

  @override
  Future<void> disconnectHost(String hostId, {DshClient? client}) async {
    disconnectedHosts.add(hostId);
    final tracked = activeClients.remove(hostId);
    if (client != null) {
      await client.close();
    } else if (tracked != null) {
      await tracked.close();
    }
  }

  @override
  Future<bool> supportsPairing() async => true;

  @override
  Future<RelayPairingOffer> resolvePairing(String scanned) async {
    resolvedScans.add(scanned);
    return const RelayPairingOffer(
      server: 'https://dsh.r2049.cn',
      hostName: 'Studio Mac',
      hostPlatform: 'darwin',
      fingerprint: '0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0',
      token: Object(),
    );
  }

  @override
  Future<RelayPairingSession> claimPairing(RelayPairingOffer offer, {String? deepseekUserId}) async =>
      RelayPairingSession(
        code: '12345678',
        codeExpiresAt: DateTime.now().add(const Duration(minutes: 3)),
        phases: const Stream.empty(),
        completed: Completer<RelayHost>().future,
        onPause: (_) {},
        onCancel: () async {},
      );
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

class _FixedSettings extends SettingsController {
  _FixedSettings(this._value);

  final AppSettings _value;

  @override
  AppSettings build() => _value;
}

class _Launcher extends StatelessWidget {
  const _Launcher();

  @override
  Widget build(BuildContext context) => AppBackdrop(
    child: Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () => showHostSheet(context, onManage: () {}),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  final keyA = X25519KeyPair.generate().publicKeyBase64Url;
  final keyB = X25519KeyPair.generate().publicKeyBase64Url;
  final computerA = PairedComputer(
    id: gatewayKeyHash(keyA),
    name: '书房电脑',
    key: keyA,
    addresses: const ['192.168.1.8:47120'],
  );

  setUp(() {
    debugDesktop = false;
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() => debugDesktop = null);

  group('unified_hosts pure helpers', () {
    test('sameIdentityKey, matchingRelayHost, unmergedRelayHosts, and unifiedComputerSubtitle', () {
      final onlineSame = RelayHost(id: 'r-same-on', name: '书房电脑', online: true, identityKey: '  $keyA  ');
      final offlineSame = RelayHost(id: 'r-same-off', name: '书房电脑旧', online: false, identityKey: keyA);
      final otherHost = RelayHost(id: 'r-other', name: '公司 Mac', online: true, identityKey: keyB);
      const legacyHost = RelayHost(id: 'r-legacy', name: '旧主机', online: true);

      expect(sameIdentityKey(computerA, onlineSame), isTrue);
      expect(sameIdentityKey(computerA, otherHost), isFalse);
      expect(sameIdentityKey(computerA, legacyHost), isFalse);

      // Prefers the online descriptor when multiple share the same key.
      expect(matchingRelayHost(computerA, [offlineSame, onlineSame, otherHost])?.id, 'r-same-on');
      expect(matchingRelayHost(computerA, [offlineSame, otherHost])?.id, 'r-same-off');
      expect(matchingRelayHost(computerA, [otherHost, legacyHost]), isNull);

      final unmerged = unmergedRelayHosts([offlineSame, onlineSame, otherHost, legacyHost], [computerA]);
      expect(unmerged.map((h) => h.id).toList(), ['r-other', 'r-legacy']);

      expect(computerHasCrossNetwork(computerA), isFalse);
      expect(computerHasCrossNetwork(computerA, matchingRelay: onlineSame), isTrue);
      expect(computerHasCrossNetwork(computerA, matchingRelay: offlineSame), isTrue);
      expect(unifiedComputerSubtitle(computerA, matchingRelay: onlineSame), '支持跨网 · DSH Remote · 192.168.1.8:47120');
      expect(unifiedComputerSubtitle(computerA, matchingRelay: offlineSame), '支持跨网 · DSH Remote · 192.168.1.8:47120');
      expect(unifiedComputerSubtitle(computerA), '仅局域网 · 192.168.1.8:47120');

      final selfRelayComp = PairedComputer(
        id: computerA.id,
        name: '公司台式机',
        key: keyA,
        addresses: const ['192.168.1.8:47120'],
        relay: 'https://relay.example.com/gw',
      );
      expect(computerHasCrossNetwork(selfRelayComp), isTrue);
      expect(unifiedComputerSubtitle(selfRelayComp), '支持跨网 · 自建中继 · 192.168.1.8:47120');
      expect(unifiedComputerSubtitle(selfRelayComp, matchingRelay: onlineSame), '支持跨网 · 自建中继 · DSH Remote');

      final relayOnlyComp = PairedComputer(id: computerA.id, name: '移动本', key: keyA);
      expect(unifiedComputerSubtitle(relayOnlyComp, matchingRelay: onlineSame), '支持跨网 · DSH Remote');
      expect(unifiedComputerSubtitle(relayOnlyComp), '仅局域网');

      final relayUrlOnly = PairedComputer(
        id: computerA.id,
        name: '云主机',
        key: keyA,
        relay: 'https://relay.example.com/gw',
      );
      expect(unifiedComputerSubtitle(relayUrlOnly), '支持跨网 · relay.example.com');
    });
  });

  group('Same-key deduplication & unified QR in HostSheet and RemoteScreen', () {
    testWidgets('HostSheet merges same-key computer once with combined subtitle and removes switch warning', (
      tester,
    ) async {
      final secrets = MemorySecretStore();
      final sshServer = FakeSshServer();
      final relay = _MultiHostFakeRelay(
        user: sampleRelayUser,
        hosts: [
          RelayHost(id: 'r-study', name: '书房电脑', online: true, platform: 'windows', identityKey: keyA),
          RelayHost(id: 'r-studio', name: '工作室 Mac', online: true, platform: 'darwin', identityKey: keyB),
        ],
      );
      SharedPreferences.setMockInitialValues({
        ComputersController.prefsKey: jsonEncode([computerA.toJson()]),
      });

      usePhoneSurface(tester);
      await tester.pumpWidget(
        goldenApp(
          home: const _Launcher(),
          brightness: Brightness.light,
          overrides: [
            secretStoreProvider.overrideWithValue(secrets),
            networkKicksProvider.overrideWithValue(const Stream.empty()),
            relayBackendProvider.overrideWithValue(relay),
            sshTransportFactoryProvider.overrideWithValue(sshServer.connect),
            hostLinkStatusProvider.overrideWith((ref, host) => Stream.value(HostLinkStatus.idle)),
            urlOpenerProvider.overrideWithValue((_) async => true),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Paired computer appears once with combined LAN + DSH Remote subtitle.
      expect(find.text('书房电脑'), findsOneWidget);
      expect(find.text('支持跨网 · DSH Remote · 192.168.1.8:47120'), findsOneWidget);
      // Unmerged relay host still appears under DSH Remote.
      expect(find.text('工作室 Mac'), findsOneWidget);
      // Same-key relay row is NOT rendered separately.
      expect(find.byKey(const ValueKey('host-row-relay-r-study')), findsNothing);
      expect(find.byKey(const ValueKey('host-row-relay-r-studio')), findsOneWidget);
      // Obsolete single-host switching warning is removed.
      expect(find.textContaining('切换主机时会断开'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RemoteScreen shows one top-level scan entry, deduplicates same-key relay, and drops switch warning', (
      tester,
    ) async {
      final secrets = MemorySecretStore();
      final relay = _MultiHostFakeRelay(
        user: sampleRelayUser,
        hosts: [
          RelayHost(id: 'r-study', name: '书房电脑', online: true, platform: 'windows', identityKey: keyA),
          RelayHost(id: 'r-studio', name: '工作室 Mac', online: true, platform: 'darwin', identityKey: keyB),
        ],
      );
      SharedPreferences.setMockInitialValues({
        ComputersController.prefsKey: jsonEncode([computerA.toJson()]),
      });

      usePhoneSurface(tester);
      await tester.pumpWidget(
        goldenApp(
          home: const RemoteScreen(),
          brightness: Brightness.light,
          overrides: [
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
      await tester.pump(const Duration(milliseconds: 120));

      // Single unified top-level QR entry.
      expect(find.byKey(const ValueKey('remote-unified-scan')), findsOneWidget);
      expect(find.text('扫一扫连接电脑'), findsOneWidget);
      expect(find.text('扫码配对主机'), findsNothing);

      // Same-key computer rendered once with combined subtitle; duplicate relay row omitted.
      expect(find.text('书房电脑'), findsOneWidget);
      expect(find.text('支持跨网 · DSH Remote · 192.168.1.8:47120'), findsOneWidget);
      expect(find.byKey(const ValueKey('remote-row-r-study')), findsNothing);
      expect(find.byKey(const ValueKey('remote-row-r-studio')), findsOneWidget);

      // Obsolete single-host switch warning footer removed.
      expect(find.textContaining('切换后会断开'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('UnifiedComputerLink smart fallback & pin security', () {
    test('uses Gateway primary directly when reachable and never touches Relay', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final host = await _FakeHostHttp.start(hasDsh: false);
        addTearDown(() => host.server.close(force: true));
        final road = _FakeRoad(host);
        final relay = _MultiHostFakeRelay(
          user: sampleRelayUser,
          hosts: [RelayHost(id: 'r-study', name: '书房电脑', online: true, identityKey: keyA)],
        );
        final primary = ComputerLink(
          road: road,
          name: '书房电脑',
          retryFirstOpen: false,
          backoff: Backoff(maxAttempts: 1),
          connectClient: ({required baseUri, required token, required hostHeader}) async =>
              DshClient(DshConnection(baseUri, hostHeader: hostHeader)),
        );
        final link = UnifiedComputerLink(
          primary: primary,
          computerKey: keyA,
          resolveFallback: () async => (backend: relay, host: relay.hosts.first),
          backoff: Backoff(maxAttempts: 0),
        );
        addTearDown(link.close);

        final client = await link.open();
        expect(road.connects, 1);
        expect(link.usingFallback, isFalse);
        expect(link.hasDsh, isFalse);
        expect(link.activeComputerLink, same(primary));
        expect(link.currentClient, same(client));
        expect(relay.connected, isEmpty);
        expect(relay.approved, isEmpty);
      }, _RealHttpOverrides());
    });

    test('falls back to same-key online RelayHost on unreachable and auto-approves verified key', () async {
      final relayHost = RelayHost(
        id: 'r-study',
        name: '书房电脑',
        online: true,
        identityKey: keyA,
        fingerprint: '1122 3344 5566',
        trust: RelayTrust.unpinned,
      );
      final carrier = _StubRemoteCarrier(hostId: 'r-study', stubHasDsh: false, stubGatewayId: computerA.id);
      final relay = _MultiHostFakeRelay(
        user: sampleRelayUser,
        hosts: [relayHost],
        clientFactory: (_) => DshClient.withCarrier(carrier),
      );
      final road = _FakeRoad(null);
      final primary = ComputerLink(
        road: road,
        name: '书房电脑',
        retryFirstOpen: false,
        backoff: Backoff(maxAttempts: 1),
      );
      final link = UnifiedComputerLink(
        primary: primary,
        computerKey: keyA,
        resolveFallback: () async => (backend: relay, host: relayHost),
        backoff: Backoff(maxAttempts: 0),
      );
      addTearDown(link.close);

      final client = await link.open();
      expect(link.usingFallback, isTrue);
      expect(link.activeComputerLink, isNull);
      expect(link.hasDsh, isFalse, reason: 'agents-only Remote carrier propagates hasDsh=false');
      expect(relay.approved, {'r-study'});
      expect(relay.connected, ['r-study']);
      expect(link.currentClient, same(client));

      await link.close();
      expect(relay.disconnectedHosts, ['r-study']);
    });

    test('reconnect handoff switches from dropped Gateway LAN to DSH Remote fallback', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final host = await _FakeHostHttp.start(hasDsh: false);
        addTearDown(() => host.server.close(force: true));
        final road = _FakeRoad(host);
        final relayHost = RelayHost(id: 'r-study', name: '书房电脑', online: true, identityKey: keyA);
        final relay = _MultiHostFakeRelay(user: sampleRelayUser, hosts: [relayHost]);
        final primary = ComputerLink(
          road: road,
          name: '书房电脑',
          retryFirstOpen: false,
          probeEvery: const Duration(hours: 1),
          backoff: Backoff(
            initial: const Duration(milliseconds: 5),
            max: const Duration(milliseconds: 10),
            maxAttempts: 1,
          ),
          connectClient: ({required baseUri, required token, required hostHeader}) async =>
              DshClient(DshConnection(baseUri, hostHeader: hostHeader)),
        );
        final link = UnifiedComputerLink(
          primary: primary,
          computerKey: keyA,
          resolveFallback: () async => (backend: relay, host: relayHost),
          backoff: Backoff(maxAttempts: 0),
        );
        addTearDown(link.close);

        final published = <DshClient>[];
        final sub = link.clients.listen(published.add);
        addTearDown(sub.cancel);

        final initialClient = await link.open();
        expect(link.usingFallback, isFalse);

        // Next dial fails off-LAN; drop the live Gateway tunnel.
        road.failures.addAll(const [
          GatewayException('unreachable', 'off-LAN unreachable'),
          GatewayException('unreachable', 'off-LAN unreachable'),
        ]);
        road.onBroken!(const GatewayException('unreachable', 'tunnel dropped'));
        await Future<void>.delayed(const Duration(milliseconds: 120));

        expect(link.usingFallback, isTrue);
        expect(relay.approved, {'r-study'});
        expect(relay.connected, ['r-study']);
        expect(published, hasLength(1));
        expect(identical(published.single, initialClient), isFalse);
        expect(link.status.isConnected, isTrue);
      }, _RealHttpOverrides());
    });

    test('never auto-approves or connects when RelayHost identityKey mismatches or is null', () async {
      for (final badHost in [
        RelayHost(id: 'r-wrong', name: 'Other', online: true, identityKey: keyB, trust: RelayTrust.unpinned),
        const RelayHost(id: 'r-null', name: 'Legacy', online: true, identityKey: null, trust: RelayTrust.unpinned),
      ]) {
        final relay = _MultiHostFakeRelay(user: sampleRelayUser, hosts: [badHost]);
        final primary = ComputerLink(
          road: _FakeRoad(null),
          name: '书房电脑',
          retryFirstOpen: false,
          backoff: Backoff(maxAttempts: 1),
        );
        final link = UnifiedComputerLink(
          primary: primary,
          computerKey: keyA,
          resolveFallback: () async => (backend: relay, host: badHost),
          backoff: Backoff(maxAttempts: 0),
        );
        addTearDown(link.close);

        await expectLater(
          link.open(),
          throwsA(isA<HostLinkError>().having((e) => e.kind, 'kind', HostLinkErrorKind.unreachable)),
        );
        expect(relay.approved, isEmpty);
        expect(relay.connected, isEmpty);
        expect(link.usingFallback, isFalse);
      }
    });

    test('fails closed on RelayTrust.keyChanged without calling approveHost or connectHost', () async {
      final changedHost = RelayHost(
        id: 'r-changed',
        name: '书房电脑',
        online: true,
        identityKey: keyA,
        fingerprint: 'DEAD BEEF',
        trust: RelayTrust.keyChanged,
      );
      final relay = _MultiHostFakeRelay(user: sampleRelayUser, hosts: [changedHost]);
      final primary = ComputerLink(
        road: _FakeRoad(null),
        name: '书房电脑',
        retryFirstOpen: false,
        backoff: Backoff(maxAttempts: 1),
      );
      final link = UnifiedComputerLink(
        primary: primary,
        computerKey: keyA,
        resolveFallback: () async => (backend: relay, host: changedHost),
        backoff: Backoff(maxAttempts: 0),
      );
      addTearDown(link.close);

      await expectLater(
        link.open(),
        throwsA(isA<HostLinkError>().having((e) => e.kind, 'kind', HostLinkErrorKind.hostKeyMismatch)),
      );
      expect(relay.approved, isEmpty);
      expect(relay.connected, isEmpty);
      expect(link.status.phase, HostLinkPhase.failed);
      expect(link.status.error?.kind, HostLinkErrorKind.hostKeyMismatch);
    });

    test('never exposes null or closed currentClient on connected status during open or fallback-to-primary switch', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final host = await _FakeHostHttp.start(hasDsh: false);
        addTearDown(() => host.server.close(force: true));
        final road = _FakeRoad(host);
        // First open fails primary so UnifiedComputerLink connects via fallback first.
        road.failures.add(const GatewayException('unreachable', 'temporarily off-LAN'));

        final relayHost = RelayHost(id: 'r-study', name: '书房电脑', online: true, identityKey: keyA);
        final fallbackCarrier = _StubRemoteCarrier(hostId: 'r-study', stubHasDsh: false, stubGatewayId: computerA.id);
        final relay = _MultiHostFakeRelay(
          user: sampleRelayUser,
          hosts: [relayHost],
          clientFactory: (_) => DshClient.withCarrier(fallbackCarrier),
        );
        final primary = ComputerLink(
          road: road,
          name: '书房电脑',
          retryFirstOpen: false,
          backoff: Backoff(maxAttempts: 1),
          connectClient: ({required baseUri, required token, required hostHeader}) async =>
              DshClient(DshConnection(baseUri, hostHeader: hostHeader)),
        );
        final link = UnifiedComputerLink(
          primary: primary,
          computerKey: keyA,
          resolveFallback: () async => (backend: relay, host: relayHost),
          backoff: Backoff(maxAttempts: 0),
        );
        addTearDown(link.close);

        final connectedClients = <DshClient?>[];
        final connectedCarriersClosed = <bool>[];
        final sub = link.statuses.listen((s) {
          if (s.phase == HostLinkPhase.connected) {
            final c = link.currentClient;
            connectedClients.add(c);
            connectedCarriersClosed.add(c?.remoteCarrier is _StubRemoteCarrier ? (c!.remoteCarrier! as _StubRemoteCarrier).closedFlag : false);
          }
        });
        addTearDown(sub.cancel);

        // 1. Open via fallback: connected fires ONCE and currentClient is already the live fallback client.
        final fallbackClient = await link.open();
        expect(link.usingFallback, isTrue);
        expect(connectedClients, hasLength(1));
        expect(connectedClients.single, same(fallbackClient));
        expect(connectedCarriersClosed.single, isFalse);

        // 2. Simulate fallback failing, then reopen (now primary succeeds):
        // _disposeFallback must clear _client before closing fallback, and primary connected
        // must fire ONCE with the new live primary client (never the closed fallback client).
        relay.lastOnState?.call(
          RelayConnectionState.failed,
          const HostLinkError(HostLinkErrorKind.unreachable, 'drop'),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(link.status.phase, HostLinkPhase.failed);

        final primaryClient = await link.open();
        expect(link.usingFallback, isFalse);
        expect(fallbackCarrier.closedFlag, isTrue);
        expect(connectedClients, hasLength(2));
        expect(connectedClients.last, same(primaryClient));
        expect(identical(connectedClients.last, fallbackClient), isFalse);
        expect(connectedCarriersClosed.last, isFalse);
      }, _RealHttpOverrides());
    });
  });

  group('Agents-only hasDsh & per-host RelayHostLink isolation', () {
    test('remoteConnectionProvider propagates hasDsh=false from agents-only RemoteTunnelCarrier', () async {
      final carrier = _StubRemoteCarrier(hostId: 'r-agents', stubHasDsh: false, stubGatewayId: 'gw-agents');
      final relay = _MultiHostFakeRelay(
        user: sampleRelayUser,
        hosts: const [RelayHost(id: 'r-agents', name: 'Agents Mac', online: true)],
        clientFactory: (_) => DshClient.withCarrier(carrier),
      );
      final container = ProviderContainer(
        overrides: [
          relayBackendProvider.overrideWithValue(relay),
          networkKicksProvider.overrideWithValue(const Stream.empty()),
        ],
      );
      addTearDown(container.dispose);

      const refHost = HostRef.relay('r-agents', name: 'Agents Mac');
      final conn = await container.read(remoteConnectionProvider(refHost).future);
      expect(conn, isNotNull);
      expect(conn!.hasDsh, isFalse);
      expect(conn.client.remoteCarrier?.gatewayId, 'gw-agents');
    });

    testWidgets('ChatEmptyState renders agents-only no-DSH notice cleanly without action pill', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: ChatEmptyState(
              connected: false,
              onSuggestion: (_) {},
              idle: const ChatIdleAction(message: '这台电脑还没装 DSH'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('这台电脑还没装 DSH'), findsOneWidget);
      expect(find.byType(EmptyPrimaryPill), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('closing one RelayHostLink calls disconnectHost(hostId) without touching sibling hosts', () async {
      final relay = _MultiHostFakeRelay(
        user: sampleRelayUser,
        hosts: const [
          RelayHost(id: 'host-a', name: 'Host A', online: true),
          RelayHost(id: 'host-b', name: 'Host B', online: true),
        ],
      );
      final linkA = RelayHostLink(
        backend: relay,
        hostId: 'host-a',
        resolveHost: () async => relay.hosts[0],
        backoff: Backoff(maxAttempts: 0),
      );
      final linkB = RelayHostLink(
        backend: relay,
        hostId: 'host-b',
        resolveHost: () async => relay.hosts[1],
        backoff: Backoff(maxAttempts: 0),
      );
      addTearDown(linkB.close);

      final clientA = await linkA.open();
      final clientB = await linkB.open();
      expect(relay.connected, ['host-a', 'host-b']);
      expect(relay.closedClients, isEmpty);

      await linkA.close();
      expect(relay.disconnectedHosts, ['host-a']);
      expect(relay.closedClients, contains(clientA));
      expect(relay.closedClients, isNot(contains(clientB)));
      expect(linkB.currentClient, same(clientB));
    });

    test('closing an unopened or failed RelayHostLink never tears down a healthy concurrent link to the same host', () async {
      final relay = _MultiHostFakeRelay(
        user: sampleRelayUser,
        hosts: const [RelayHost(id: 'host-a', name: 'Host A', online: true)],
      );
      final liveLink = RelayHostLink(
        backend: relay,
        hostId: 'host-a',
        resolveHost: () async => relay.hosts[0],
        backoff: Backoff(maxAttempts: 0),
      );
      addTearDown(liveLink.close);

      final liveClient = await liveLink.open();
      expect(liveLink.currentClient, same(liveClient));

      // 1. An unopened link closed later must not call disconnectHost.
      final unopened = RelayHostLink(
        backend: relay,
        hostId: 'host-a',
        resolveHost: () async => relay.hosts[0],
        backoff: Backoff(maxAttempts: 0),
      );
      await unopened.close();
      expect(relay.disconnectedHosts, isEmpty);
      expect(relay.closedClients, isEmpty);
      expect(liveLink.currentClient, same(liveClient));

      // 2. A link whose open() failed (with _client == null) must not tear down liveLink on close().
      final failedLink = RelayHostLink(
        backend: relay,
        hostId: 'host-a',
        resolveHost: () async => const RelayHost(id: 'host-a', name: 'Host A', online: false),
        backoff: Backoff(maxAttempts: 0),
      );
      await expectLater(failedLink.open(), throwsA(isA<HostLinkError>()));
      await failedLink.close();
      expect(relay.disconnectedHosts, isEmpty);
      expect(relay.closedClients, isEmpty);
      expect(liveLink.currentClient, same(liveClient));
    });
  });

  group('Multi-host concurrent Remote Hive sources', () {
    test('includes multiple online unmerged RelayHosts, skips merged & duplicate gatewayId hosts', () async {
      final carrierB = _StubRemoteCarrier(hostId: 'r-mac', stubHasDsh: true, stubGatewayId: 'gw-mac');
      final carrierC = _StubRemoteCarrier(hostId: 'r-linux', stubHasDsh: false, stubGatewayId: 'gw-linux');
      final carrierDup = _StubRemoteCarrier(hostId: 'r-dup', stubHasDsh: true, stubGatewayId: computerA.id);

      final clientLocal = DshClient.withCarrier(_PendingCarrier());
      final clientComp = DshClient.withCarrier(_PendingCarrier());
      final clientMac = DshClient.withCarrier(carrierB);
      final clientLinux = DshClient.withCarrier(carrierC);
      final clientDup = DshClient.withCarrier(carrierDup);
      addTearDown(() async {
        await clientLocal.close();
        await clientComp.close();
        await clientMac.close();
        await clientLinux.close();
        await clientDup.close();
      });

      final hostComp = HostRef.computer(computerA.id);
      const hostMac = HostRef.relay('r-mac', name: '工作室 Mac');
      const hostLinux = HostRef.relay('r-linux', name: 'Linux 编译机');
      const hostDup = HostRef.relay('r-dup', name: '重复网关主机');

      final relay = _MultiHostFakeRelay(
        user: sampleRelayUser,
        hosts: [
          // Merged by identityKey -> must be skipped by unmergedRelayHosts.
          RelayHost(id: 'r-same', name: '书房电脑', online: true, identityKey: keyA),
          // Two unmerged online hosts -> BOTH must join Hive concurrently!
          RelayHost(id: 'r-mac', name: '工作室 Mac', online: true, identityKey: keyB),
          const RelayHost(id: 'r-linux', name: 'Linux 编译机', online: true),
          // Unmerged by key, but carries the same gatewayId as computerA -> deduped by gatewayId guard!
          const RelayHost(id: 'r-dup', name: '重复网关主机', online: true),
          // Offline -> excluded.
          const RelayHost(id: 'r-off', name: '离线机', online: false),
        ],
      );

      SharedPreferences.setMockInitialValues({
        ComputersController.prefsKey: jsonEncode([computerA.toJson()]),
      });

      final connections = <HostRef, HostConnection?>{
        hostComp: HostConnection(client: clientComp, isLocal: false, kind: HostKind.computer, hostId: computerA.id, name: '书房电脑'),
        hostMac: HostConnection(client: clientMac, isLocal: false, kind: HostKind.relay, hostId: 'r-mac', name: '工作室 Mac'),
        hostLinux: HostConnection(client: clientLinux, isLocal: false, kind: HostKind.relay, hostId: 'r-linux', name: 'Linux 编译机', hasDsh: false),
        hostDup: HostConnection(client: clientDup, isLocal: false, kind: HostKind.relay, hostId: 'r-dup', name: '重复网关主机'),
      };

      final container = ProviderContainer(
        overrides: [
          relayBackendProvider.overrideWithValue(relay),
          settingsProvider.overrideWith(() => _FixedSettings(const AppSettings(loaded: true, hiveAcross: true))),
          localConnectionProvider.overrideWith(
            () => _FixedLocalConnection(HostConnection(client: clientLocal, isLocal: true, name: '本机')),
          ),
          remoteConnectionProvider.overrideWith2((arg) => _FixedRemoteConnection(arg, connections)),
        ],
      );
      addTearDown(container.dispose);

      // Load async state first.
      await container.read(relayAccountProvider.future);
      await container.read(computersProvider.notifier).ready;
      await container.read(localConnectionProvider.future);
      await container.read(remoteConnectionProvider(hostComp).future);
      await container.read(remoteConnectionProvider(hostMac).future);
      await container.read(remoteConnectionProvider(hostLinux).future);
      await container.read(remoteConnectionProvider(hostDup).future);

      final sources = container.read(hiveSourcesProvider);
      final ids = sources.map((s) => s.host.id).toList();
      expect(ids, containsAll(['local', computerA.id, 'r-mac', 'r-linux']));
      expect(ids, isNot(contains('r-same')));
      expect(ids, isNot(contains('r-dup')));
      expect(ids, isNot(contains('r-off')));
    });
  });

  group('Unified QR scanning routing', () {
    testWidgets('RemotePairingPage.route() opens camera without DeepSeek sign-in and detects both QR formats', (
      tester,
    ) async {
      usePhoneView(tester);
      final relay = _MultiHostFakeRelay(user: sampleRelayUser, hosts: const []);
      final gwLink = GatewayPairLink(
        key: keyA,
        secret: 'c2VjcmV0',
        name: '客厅主机',
        addresses: const ['192.168.1.9:47120'],
      ).toUri().toString();
      const dshPairingCode = 'https://dsh.r2049.cn/pair#v1.AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8';

      Widget hostApp(String codeToScan) => testApp(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(RemotePairingPage.route()),
                child: const Text('scan'),
              ),
            ),
          ),
        ),
        overrides: [
          relayBackendProvider.overrideWithValue(relay),
          accountProvider.overrideWith(() => FixedAccount(const AccountState(phase: AccountPhase.signedOut))),
          pairingScannerProvider.overrideWithValue(
            (context, onCode) => Center(
              child: TextButton(onPressed: () => onCode(codeToScan), child: const Text('fake-camera')),
            ),
          ),
        ],
      );

      // 1) Gateway dshgo://pair QR works immediately even when signed out of DeepSeek.
      await tester.pumpWidget(hostApp(gwLink));
      await tester.pumpAndSettle();
      await tester.tap(find.text('scan'));
      await tester.pumpAndSettle();
      expect(find.text('fake-camera'), findsOneWidget);
      await tester.tap(find.text('fake-camera'));
      await tester.pumpAndSettle();
      expect(find.text('客厅主机'), findsOneWidget);
      expect(find.text('先登录 DeepSeek 账号'), findsNothing);

      // 2) dsh-pairing-v1 QR resolves automatically and only then asks for DeepSeek sign-in when signed out.
      await tester.pumpWidget(KeyedSubtree(key: const ValueKey('v1'), child: hostApp(dshPairingCode)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('scan'));
      await tester.pumpAndSettle();
      expect(find.text('fake-camera'), findsOneWidget);
      await tester.tap(find.text('fake-camera'));
      await tester.pumpAndSettle();
      expect(relay.resolvedScans, [dshPairingCode]);
      expect(find.text('先登录 DeepSeek 账号'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('RemoteScreen merged computer keyChanged re-trust and failed row tap retry', () {
    testWidgets('_ActiveCard re-trusts merged computer on hostKeyMismatch and _ComputersSection tap retries', (
      tester,
    ) async {
      final secrets = MemorySecretStore();
      final changedHost = RelayHost(
        id: 'r-study',
        name: '书房电脑',
        online: true,
        platform: 'windows',
        identityKey: keyA,
        fingerprint: 'DEAD BEEF CAFE BABE',
        trust: RelayTrust.keyChanged,
      );
      final relay = _MultiHostFakeRelay(user: sampleRelayUser, hosts: [changedHost]);
      SharedPreferences.setMockInitialValues({
        ComputersController.prefsKey: jsonEncode([computerA.toJson()]),
      });

      final hostRef = HostRef.computer(computerA.id);
      var retries = 0;

      usePhoneSurface(tester);
      await tester.pumpWidget(
        goldenApp(
          home: const RemoteScreen(),
          brightness: Brightness.light,
          overrides: [
            secretStoreProvider.overrideWithValue(secrets),
            networkKicksProvider.overrideWithValue(const Stream.empty()),
            relayBackendProvider.overrideWithValue(relay),
            hostLinkStatusProvider.overrideWith(
              (ref, host) => Stream.value(
                host == hostRef
                    ? const HostLinkStatus(
                        HostLinkPhase.failed,
                        error: HostLinkError(HostLinkErrorKind.hostKeyMismatch, '身份指纹变了'),
                      )
                    : HostLinkStatus.idle,
              ),
            ),
            remoteConnectionProvider.overrideWith2(
              (arg) => _RetryCountingRemoteConnection(arg, onRetry: () => retries++),
            ),
            urlOpenerProvider.overrideWithValue((_) async => true),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      final container = ProviderScope.containerOf(tester.element(find.byType(RemoteScreen)));
      container.read(activeHostProvider.notifier).select(hostRef);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      // 1) _ActiveCard exposes "重新信任" for merged HostKind.computer failing with hostKeyMismatch.
      expect(find.text('重新信任'), findsOneWidget);
      await tester.tap(find.text('重新信任'));
      await tester.pumpAndSettle();

      // RelayTrustDialog opens with the changed fingerprint; confirming calls forgetHost + retry.
      expect(find.text('DEAD BEEF CAFE BABE'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '重新信任'));
      await tester.pumpAndSettle();
      expect(relay.forgotten, ['r-study']);
      expect(retries, 1);

      // 2) Tapping the failed active computer row in _ComputersSection triggers retry() via _use().
      await tester.ensureVisible(find.byKey(ValueKey('computer-${computerA.id}')));
      await tester.tap(find.byKey(ValueKey('computer-${computerA.id}')));
      await tester.pumpAndSettle();
      expect(retries, 2);
      expect(tester.takeException(), isNull);
    });
  });
}

class _RetryCountingRemoteConnection extends RemoteConnectionController {
  _RetryCountingRemoteConnection(super.host, {required this.onRetry});

  final VoidCallback onRetry;

  @override
  Future<HostConnection?> build() async => null;

  @override
  void retry() => onRetry();
}
