// Desktop DeepSeek account, API key sync, and model-channels integration tests
// (Issues #3904 and #3880):
// - Uses production `accountApiProvider`, `accountProvider`, `RemoteConnectionController`,
//   and `ProvidersPage` with `defaultHostProvider == HostRef.thisComputer` and NO mobile
//   `localRuntimeProvider` / `localConnectionProvider`.
// - Verifies existing signed-in state display, browser sign-in with this computer's actual
//   loopback DSH port, agents-only/uninstalled DSH handling, remote-host isolation, and
//   DeepSeek API key syncing to this computer's DSH.

import 'dart:async';

import 'package:dsh_app/desktop/dsh_presence.dart';
import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/account_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/provider_keys.dart';
import 'package:dsh_app/state/providers_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/subscriptions_state.dart';
import 'package:dsh_app/ui/account/account_page.dart';
import 'package:dsh_app/ui/common/list_page_row.dart';
import 'package:dsh_app/ui/providers/providers_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../plugins/support/fake_plugin_host.dart' show FakeMuxLink;
import '../providers/support.dart'
    show FakeSubscriptionBackend, MemoryProviderKeyVault, sampleBackend, settle, signedInAccount;
import '../shell/golden_harness.dart' show FakeRuntime, goldenApp, loadGoldenFonts, runningStatus;
import 'support.dart';

/// Production [DshHttpCarrier] subclass pointing at a real loopback `127.0.0.1:<port>`
/// URI while serving RPC and mux frames deterministically in-memory.
class _LoopbackDshCarrier extends DshHttpCarrier {
  _LoopbackDshCarrier(int port, {this.initialSignedIn = false})
    : super(DshConnection(Uri(scheme: 'http', host: '127.0.0.1', port: port)));

  final bool initialSignedIn;
  final rpcCalls = <(String, Map<String, Object?>)>[];
  _FakeDshMuxLink? link;
  Map<String, Object?> currentState = {
    'status': 'signed-out',
    'links': {
      'usageUrl': 'https://platform.deepseek.com/usage',
      'topUpUrl': 'https://platform.deepseek.com/top_up',
    },
  };

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    rpcCalls.add((endpoint, Map<String, Object?>.from(args)));
    switch (endpoint) {
      case 'account/getState':
        return RpcOk(currentState);
      case 'account/getProfile':
        return RpcOk({
          'status': 'ready',
          'value': {'id': 'u-desk-1', 'name': '桌面用户', 'contact': '139****0000'},
        });
      case 'account/startSignIn':
        final view = <String, Object?>{
          'status': 'signed-out',
          'links': currentState['links'],
          'attempt': {
            'id': 'att-desk-1',
            'phase': 'initializing',
            'expiresAt': DateTime.now().add(const Duration(minutes: 10)).millisecondsSinceEpoch,
          },
        };
        currentState = view;
        return RpcOk(view);
      case 'account/cancelSignIn':
        currentState = {'status': 'signed-out', 'links': currentState['links']};
        return RpcOk(currentState);
      case 'models/initializeDefaultModel':
      case 'credentials/set':
      case 'credentials/unset':
        return const RpcOk(null);
      default:
        return const RpcError(DshRemoteException('gateway/not-found', 'unhandled in test'));
    }
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async {
    if (initialSignedIn) {
      currentState = {
        'status': 'credential-stored',
        'links': currentState['links'],
      };
    }
    final next = _FakeDshMuxLink(initialState: () => currentState);
    link = next;
    return next;
  }
}

class _FakeDshMuxLink extends FakeMuxLink {
  _FakeDshMuxLink({required this.initialState});

  final Map<String, Object?> Function() initialState;
  DshMuxFrameHandler? _onFrame;
  String? _eventsId;
  String? _accountId;

  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) {
    _onFrame = onFrame;
  }

  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) {
    if (endpoint == r'$events') {
      _eventsId = streamId;
      scheduleMicrotask(() {
        _onFrame?.call({
          'type': 'item',
          'streamId': _eventsId!,
          'value': {
            'type': 'ready',
            'clientId': 'desktop-gen-1',
            'host': {'home': r'C:\Users\demo'},
          },
        });
      });
    } else if (endpoint == 'account/watch') {
      _accountId = streamId;
      scheduleMicrotask(() => pushAccount(initialState()));
    }
  }

  void pushAccount(Map<String, Object?> view) {
    final id = _accountId;
    if (id == null) return;
    _onFrame?.call({'type': 'item', 'streamId': id, 'value': view});
  }
}

class _FixedRemoteConnection extends RemoteConnectionController {
  _FixedRemoteConnection(super.host, this._connection);

  final HostConnection? _connection;

  @override
  Future<HostConnection?> build() async => _connection;
}

class _StaticPresence extends DshPresenceController {
  _StaticPresence(this._presence);

  final DshPresence? _presence;

  @override
  Future<DshPresence?> build() async => _presence;

  @override
  Future<void> start() async {}

  @override
  Future<void> install() async {}
}

class _StubHostLink implements HostLink {
  _StubHostLink(this.client);

  final DshClient client;
  final _statuses = StreamController<HostLinkStatus>.broadcast(sync: true);
  final _clients = StreamController<DshClient>.broadcast();
  final HostLinkStatus _status = const HostLinkStatus(HostLinkPhase.connected);

  @override
  HostLinkStatus get status => _status;

  @override
  DshClient? get currentClient => client;

  @override
  Stream<HostLinkStatus> get statuses => _statuses.stream;

  @override
  Stream<DshClient> get clients => _clients.stream;

  @override
  Future<DshClient> open() async => client;

  @override
  void kick() {}

  @override
  void retry() {}

  @override
  Future<void> close() async {
    await _statuses.close();
    await _clients.close();
  }
}

Future<void> _flush() async {
  for (var i = 0; i < 16; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('desktop account via thisComputer DSH (#3904, #3880)', () {
    test('reads already signed-in state without localRuntimeProvider', () async {
      final carrier = _LoopbackDshCarrier(45123, initialSignedIn: true);
      final client = DshClient.withCarrier(carrier, muxOptions: const MuxOptions(retryCaps: [Duration.zero]));
      addTearDown(client.close);

      final conn = HostConnection(
        client: client,
        isLocal: false,
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        hasDsh: true,
      );

      final container = ProviderContainer(
        overrides: [
          defaultHostProvider.overrideWithValue(HostRef.thisComputer),
          localConnectionProvider.overrideWith(NoConnection.new),
          remoteConnectionProvider(HostRef.thisComputer).overrideWith(() => _FixedRemoteConnection(HostRef.thisComputer, conn)),
        ],
      );
      addTearDown(container.dispose);

      container.listen(accountProvider, (_, _) {});
      await _flush();

      final api = container.read(accountApiProvider);
      expect(api, isA<DshAccountApi>());
      expect(api!.callbackOrigin, 'http://127.0.0.1:45123');

      final account = container.read(accountProvider);
      expect(account.connected, isTrue);
      expect(account.phase, AccountPhase.signedIn);
      expect(account.profile?.name, '桌面用户');
      expect(account.profile?.contact, '139****0000');
    });

    test('starts browser sign-in immediately using actual thisComputer DSH loopback port', () async {
      final carrier = _LoopbackDshCarrier(46234, initialSignedIn: false);
      final client = DshClient.withCarrier(carrier, muxOptions: const MuxOptions(retryCaps: [Duration.zero]));
      addTearDown(client.close);

      final browser = FakeBrowser();
      final conn = HostConnection(
        client: client,
        isLocal: false,
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        hasDsh: true,
      );

      final container = ProviderContainer(
        overrides: [
          defaultHostProvider.overrideWithValue(HostRef.thisComputer),
          localConnectionProvider.overrideWith(NoConnection.new),
          accountBrowserProvider.overrideWithValue(browser),
          remoteConnectionProvider(HostRef.thisComputer).overrideWith(() => _FixedRemoteConnection(HostRef.thisComputer, conn)),
        ],
      );
      addTearDown(container.dispose);

      container.listen(accountProvider, (_, _) {});
      await _flush();
      expect(container.read(accountProvider).phase, AccountPhase.signedOut);
      expect(container.read(accountProvider).connected, isTrue);

      final signInFuture = container.read(accountProvider.notifier).signIn(brightness: Brightness.light);
      await _flush();

      final startCall = carrier.rpcCalls.firstWhere((c) => c.$1 == 'account/startSignIn');
      expect(startCall.$2['callbackOrigin'], 'http://127.0.0.1:46234');
      expect(startCall.$2['loginSource'], 'web');

      carrier.link!.pushAccount({
        'status': 'signed-out',
        'attempt': {
          'id': 'att-desk-1',
          'phase': 'waiting-browser',
          'authorizeUrl': authorizeUrl,
          'expiresAt': DateTime.now().add(const Duration(minutes: 10)).millisecondsSinceEpoch,
        },
      });
      await _flush();
      expect(container.read(accountProvider).stage, SignInStage.waitingBrowser);
      expect(browser.opened, hasLength(1));

      carrier.link!.pushAccount({
        'status': 'credential-stored',
        'attempt': {'id': 'att-desk-1', 'phase': 'succeeded'},
      });
      expect(await signInFuture, SignInResult.success);
      await _flush();
      expect(container.read(accountProvider).phase, AccountPhase.signedIn);
      expect(container.read(accountProvider).profile?.name, '桌面用户');
    });

    test('agents-only computer (hasDsh=false) does not expose accountApi and uninstalled DSH fails fast', () async {
      final carrier = _LoopbackDshCarrier(47345, initialSignedIn: true);
      final client = DshClient.withCarrier(carrier, muxOptions: const MuxOptions(retryCaps: [Duration.zero]));
      addTearDown(client.close);

      final agentsOnly = HostConnection(
        client: client,
        isLocal: false,
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        hasDsh: false,
      );

      final container = ProviderContainer(
        overrides: [
          defaultHostProvider.overrideWithValue(HostRef.thisComputer),
          localConnectionProvider.overrideWith(NoConnection.new),
          dshPresenceProvider.overrideWith(() => _StaticPresence(const DshPresence(installed: false, running: false))),
          remoteConnectionProvider(HostRef.thisComputer).overrideWith(
            () => _FixedRemoteConnection(HostRef.thisComputer, agentsOnly),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.listen(dshPresenceProvider, (_, _) {});
      container.listen(accountProvider, (_, _) {});
      await _flush();

      expect(container.read(accountApiProvider), isNull);
      expect(carrier.rpcCalls, isEmpty);

      final result = await container.read(accountProvider.notifier).signIn();
      expect(result, SignInResult.failed);
      expect(container.read(accountProvider).failure?.kind, SignInFailureKind.noRuntime);
    });

    test('keeps remote paired computer isolated from thisComputer account', () async {
      final remoteCarrier = _LoopbackDshCarrier(48456, initialSignedIn: true);
      final remoteClient = DshClient.withCarrier(remoteCarrier, muxOptions: const MuxOptions(retryCaps: [Duration.zero]));
      addTearDown(remoteClient.close);

      const remoteHost = HostRef.computer('paired-mac');
      final remoteConn = HostConnection(
        client: remoteClient,
        isLocal: false,
        kind: HostKind.computer,
        hostId: 'paired-mac',
        hasDsh: true,
      );

      final container = ProviderContainer(
        overrides: [
          defaultHostProvider.overrideWithValue(HostRef.thisComputer),
          localConnectionProvider.overrideWith(NoConnection.new),
          remoteConnectionProvider(HostRef.thisComputer).overrideWith(
            () => _FixedRemoteConnection(HostRef.thisComputer, null),
          ),
          remoteConnectionProvider(remoteHost).overrideWith(() => _FixedRemoteConnection(remoteHost, remoteConn)),
        ],
      );
      addTearDown(container.dispose);

      container.read(activeHostProvider.notifier).select(remoteHost);
      container.listen(accountProvider, (_, _) {});
      await _flush();

      expect(container.read(accountApiProvider), isNull);
      expect(container.read(accountProvider).signedIn, isFalse);
      expect(remoteCarrier.rpcCalls, isEmpty);
    });

    test('syncs DeepSeek API Key to thisComputer DSH and never pushes it to remote computers', () async {
      final localCarrier = _LoopbackDshCarrier(49567);
      final localClient = DshClient.withCarrier(localCarrier, muxOptions: const MuxOptions(retryCaps: [Duration.zero]));
      addTearDown(localClient.close);

      final remoteCarrier = _LoopbackDshCarrier(49568);
      final remoteClient = DshClient.withCarrier(remoteCarrier, muxOptions: const MuxOptions(retryCaps: [Duration.zero]));
      addTearDown(remoteClient.close);

      const otherComputer = HostRef.computer('other-pc');
      final localLink = _StubHostLink(localClient);
      final remoteLink = _StubHostLink(remoteClient);
      addTearDown(localLink.close);
      addTearDown(remoteLink.close);

      final container = ProviderContainer(
        overrides: [
          defaultHostProvider.overrideWithValue(HostRef.thisComputer),
          settingsProvider.overrideWith(FakeSettings.new),
          hostLinkProvider(HostRef.thisComputer).overrideWithValue(localLink),
          hostLinkProvider(otherComputer).overrideWithValue(remoteLink),
          hostNameProvider(HostRef.thisComputer).overrideWithValue('这台电脑'),
          hostNameProvider(otherComputer).overrideWithValue('远端电脑'),
        ],
      );
      addTearDown(container.dispose);

      final localSub = container.listen(remoteConnectionProvider(HostRef.thisComputer), (_, _) {});
      final remoteSub = container.listen(remoteConnectionProvider(otherComputer), (_, _) {});
      addTearDown(localSub.close);
      addTearDown(remoteSub.close);
      await _flush();

      await container.read(settingsProvider.notifier).setApiKey('sk-desktop-sync-key-1234567890');
      await _flush();
      expect(localCarrier.rpcCalls, hasLength(1));
      expect(localCarrier.rpcCalls.last.$1, 'credentials/set');
      expect(localCarrier.rpcCalls.last.$2, {'ref': 'DEEPSEEK_API_KEY', 'value': 'sk-desktop-sync-key-1234567890'});
      expect(remoteCarrier.rpcCalls, isEmpty);

      await container.read(settingsProvider.notifier).setApiKey('');
      await _flush();
      expect(localCarrier.rpcCalls, hasLength(2));
      expect(localCarrier.rpcCalls.last.$1, 'credentials/unset');
      expect(localCarrier.rpcCalls.last.$2, {'ref': 'DEEPSEEK_API_KEY'});
      expect(remoteCarrier.rpcCalls, isEmpty);
    });
  });

  group('ProvidersPage desktop thisComputer recognition (#3880)', () {
    Future<void> pumpProviders(WidgetTester tester, HostConnection conn, HostRef host) async {
      await tester.runAsync(loadGoldenFonts);
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(390 * 2, 1200 * 2);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        goldenApp(
          home: const ProvidersPage(),
          brightness: Brightness.light,
          overrides: [
            providerBackendProvider.overrideWithValue(sampleBackend(isLocal: false)),
            subscriptionBackendProvider.overrideWithValue(FakeSubscriptionBackend(available: false)),
            providerKeyVaultProvider.overrideWithValue(MemoryProviderKeyVault()),
            settingsProvider.overrideWith(FakeSettings.new),
            accountProvider.overrideWith(() => FixedAccount(signedInAccount)),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
            ),
            defaultHostProvider.overrideWithValue(HostRef.thisComputer),
            activeHostProvider.overrideWith(() => _FixedHost(host)),
            activeConnectionProvider.overrideWithValue(AsyncData(conn)),
            modelCatalogProvider.overrideWith((ref) async => null),
          ],
        ),
      );
      await settle(tester);
    }

    testWidgets('treats thisComputer as local DeepSeek account and opens AccountPage', (tester) async {
      final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:45123')));
      addTearDown(client.close);
      final conn = HostConnection(
        client: client,
        label: '这台电脑',
        isLocal: false,
        kind: HostKind.computer,
        hostId: HostRef.thisComputer.id,
        hasDsh: true,
      );

      await pumpProviders(tester, conn, HostRef.thisComputer);
      expect(find.text('账号 · 雾蓝'), findsOneWidget);
      expect(find.text('4 个渠道 · 2 个可用'), findsOneWidget);

      await tester.tap(find.text('DeepSeek'));
      await settle(tester);
      expect(find.byType(AccountPage), findsOneWidget);
    });

    testWidgets('keeps paired remote computer isolated as remote host', (tester) async {
      final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:45124')));
      addTearDown(client.close);
      const other = HostRef.computer('paired-mac');
      final conn = HostConnection(
        client: client,
        label: '家里的 Mac',
        isLocal: false,
        kind: HostKind.computer,
        hostId: other.id,
        hasDsh: true,
      );

      await pumpProviders(tester, conn, other);
      expect(find.text('账号 · 雾蓝'), findsNothing);
      expect(find.text('家里的 Mac · 4 个渠道 · 1 个可用'), findsOneWidget);
      expect(tester.widget<ListPageRow>(find.widgetWithText(ListPageRow, 'DeepSeek')).onTap, isNull);
    });
  });
}

class _FixedHost extends ActiveHostController {
  _FixedHost(this._host);

  final HostRef _host;

  @override
  HostRef build() => _host;
}
