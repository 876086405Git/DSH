// Pairing a computer by its `dshgo://pair` code: the flow, the page that needs no account, and
// the link that opens it.

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/links/computer_links.dart';
import 'package:dsh_app/links/link_router.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/account_state.dart';
import 'package:dsh_app/state/computers_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/remote_pairing_state.dart';
import 'package:dsh_app/ui/remote/pairing_page.dart';
import 'package:dsh_client/dsh_client.dart' show GatewayPath;
import 'package:dsh_remote/dsh_remote.dart'
    show GatewayDialer, GatewayException, GatewayHostInfo, GatewayPairLink, GatewaySession, GatewayStream, GatewayTarget, X25519KeyPair;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../account/support.dart' show FixedAccount;
import '../chat/support/harness.dart';

String _link({List<String> addresses = const ['10.0.0.9:47116'], String? relay}) => GatewayPairLink(
  key: X25519KeyPair.generate().publicKeyBase64Url,
  secret: 'c2VjcmV0',
  name: 'Desk',
  addresses: addresses,
  relay: relay,
).toUri().toString();

class _StubSession implements GatewaySession {
  _StubSession(this.host);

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

class _ScriptedDialer extends GatewayDialer {
  _ScriptedDialer({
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

/// Phones that cannot get through to anything.
final _unreachable = gatewayDialerFactoryProvider.overrideWithValue(
  (identity, device) => GatewayDialer(
    identity: identity,
    name: device.name,
    platform: device.platform,
    connector: (host, port, timeout) async => throw const SocketException('no route'),
    finder: (_) async => const [],
  ),
);

List<Override> _overrides() => [
  secretStoreProvider.overrideWithValue(MemorySecretStore()),
  gatewayDeviceProvider.overrideWithValue((name: 'Phone', platform: 'android')),
  _unreachable,
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('flow', () {
    late ProviderContainer container;
    PairingFlowState state() => container.read(remotePairingProvider);
    PairingFlowController flow() => container.read(remotePairingProvider.notifier);

    setUp(() {
      container = ProviderContainer(overrides: _overrides());
      addTearDown(container.dispose);
      container.listen(remotePairingProvider, (_, _) {}, fireImmediately: true);
    });

    test('a computer link is offered for confirming without asking the network', () async {
      await flow().scanned(_link());
      expect(state().step, PairingStep.confirming);
      expect(state().link!.name, 'Desk');
      expect(state().offer!.hostName, 'Desk');
      expect(state().offer!.server, '10.0.0.9:47116');
    });

    test('confirming a computer that is not there says so and keeps nothing', () async {
      await flow().scanned(_link());
      await flow().confirm();
      expect(state().step, PairingStep.failed);
      expect(state().error!.message, contains('同一个网络'));
      expect(container.read(computersProvider).computers, isEmpty);
    });

    test('the page for computers refuses anything but a computer link', () async {
      await flow().scannedComputer('https://dsh.r2049.cn/pair#v1.AAAA');
      expect(state().step, PairingStep.failed);
      expect(state().error!.message, contains('不是电脑'));
    });

    test('scanning again starts over', () async {
      await flow().scanned(_link());
      flow().restart();
      expect(state().step, PairingStep.scanning);
      expect(state().link, isNull);
    });
  });

  group('page', () {
    const signedOut = AccountState(phase: AccountPhase.signedOut);
    Widget app({String? link}) => testApp(
      RemotePairingPage(computers: true, link: link),
      overrides: [
        ..._overrides(),
        accountProvider.overrideWith(() => FixedAccount(signedOut)),
        pairingScannerProvider.overrideWithValue(
          (context, onCode) => Center(
            child: TextButton(onPressed: () => onCode(_link()), child: const Text('stand-in camera')),
          ),
        ),
      ],
    );

    testWidgets('needs no DeepSeek account: the camera is there, and its code is confirmed', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('先登录 DeepSeek 账号'), findsNothing);
      await tester.tap(find.text('stand-in camera'));
      await tester.pumpAndSettle();
      expect(find.text('Desk'), findsOneWidget);
      expect(find.text('10.0.0.9:47116'), findsOneWidget);
      expect(find.text('仅局域网'), findsOneWidget);
      expect(find.byKey(const ValueKey('pairing-computer-scope-note')), findsOneWidget);
      expect(find.textContaining('自建中继（免登录）'), findsOneWidget);
      expect(find.textContaining('只配对你自己的电脑'), findsOneWidget);
      expect(find.textContaining('指纹'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a link that arrived by itself is offered at once', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(app(link: _link()));
      await tester.pumpAndSettle();
      expect(find.text('Desk'), findsOneWidget);
      expect(find.text('stand-in camera'), findsNothing);
    });

    testWidgets('relay-only link shows relay URL and handles relay-auth token prompt & retry without re-scanning', (
      tester,
    ) async {
      usePhoneView(tester);
      final secrets = MemorySecretStore();
      final seenTokens = <String?>[];
      const relayUrl = 'https://relay.example.com/gw';
      final relayLink = _link(addresses: const [], relay: relayUrl);

      await tester.pumpWidget(
        testApp(
          RemotePairingPage(computers: true, link: relayLink),
          overrides: [
            secretStoreProvider.overrideWithValue(secrets),
            gatewayDeviceProvider.overrideWithValue((name: 'Phone', platform: 'android')),
            accountProvider.overrideWith(() => FixedAccount(signedOut)),
            gatewayDialerFactoryProvider.overrideWithValue(
              (identity, device) => _ScriptedDialer(
                identity: identity,
                name: device.name,
                platform: device.platform,
                onDial: (target, pair) async {
                  seenTokens.add(target.relayToken);
                  if (target.relayToken != 'right-token') {
                    throw const GatewayException('relay-auth', 'invalid relay token');
                  }
                  return _StubSession(
                    const GatewayHostInfo(
                      name: 'Desk',
                      id: 'host-1',
                      platform: 'windows',
                      version: '2.1.0',
                      token: 'http-tok',
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Confirm screen displays relay URL and cross-network scope without an empty address row.
      expect(find.text('Desk'), findsOneWidget);
      expect(find.text('中继'), findsOneWidget);
      expect(find.text(relayUrl), findsOneWidget);
      expect(find.text('支持跨网 · 自建中继'), findsOneWidget);
      expect(find.text('地址'), findsNothing);

      // Confirm without token -> relay-auth transitions cleanly into token prompt keeping the scanned link.
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(seenTokens, [null]);
      expect(find.text('需要中继访问令牌'), findsOneWidget);
      expect(find.byKey(const ValueKey('pairing-relay-token-input')), findsOneWidget);

      // Wrong token stays on token prompt with inline error and never loses the link.
      await tester.enterText(find.byKey(const ValueKey('pairing-relay-token-input')), 'wrong-token');
      await tester.tap(find.byKey(const ValueKey('pairing-relay-token-submit')));
      await tester.pumpAndSettle();
      expect(seenTokens, [null, 'wrong-token']);
      expect(find.text('中继访问令牌无效，请检查后重试。'), findsOneWidget);

      // Right token succeeds and saves relay + token in SecretStore.
      await tester.enterText(find.byKey(const ValueKey('pairing-relay-token-input')), 'right-token');
      await tester.tap(find.byKey(const ValueKey('pairing-relay-token-submit')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(seenTokens, [null, 'wrong-token', 'right-token']);

      final container = ProviderScope.containerOf(tester.element(find.byType(RemotePairingPage)));
      final paired = container.read(computersProvider).computers.single;
      expect(paired.relay, relayUrl);
      expect(await secrets.read(ComputersController.relayTokenKey(paired.id)), 'right-token');
      final prefsRaw = (await SharedPreferences.getInstance()).getString(ComputersController.prefsKey)!;
      expect(prefsRaw, isNot(contains('right-token')));
    });
  });

  group('the link', () {
    testWidgets('dshgo://pair opens the page, and only for a real code', (tester) async {
      usePhoneView(tester);
      final router = LinkRouter(const Stream.empty());
      addTearDown(router.dispose);
      late VoidCallback off;
      await tester.pumpWidget(
        testApp(
          Builder(
            builder: (context) {
              router.attach(context, toast: (_) {});
              return const SizedBox();
            },
          ),
          overrides: [..._overrides(), accountProvider.overrideWith(() => FixedAccount(const AccountState()))],
        ),
      );
      off = registerComputerLinks(router);
      addTearDown(off);
      expect(await router.open(Uri.parse('dshgo://pair?v=1&k=junk&s=x')), isFalse);
      expect(find.byType(RemotePairingPage), findsNothing);
      expect(await router.open(Uri.parse(_link())), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(RemotePairingPage), findsOneWidget);
      expect(find.text('Desk'), findsOneWidget);
    });
  });

  group('hosts', () {
    test('a computer is kept as a host, and this one is told from the others', () {
      const paired = HostRef.computer('abc');
      expect(HostRef.decode(paired.encode()), paired);
      expect(HostRef.decode(HostRef.thisComputer.encode()).isThisComputer, isTrue);
      expect(paired.kind, HostKind.computer);
      expect(paired.isThisComputer, isFalse);
      expect(paired, isNot(HostRef.ssh('abc')));
      expect(HostRef.decode('{"kind":"nonsense","id":"x"}', paired), paired);
    });

    test('the desktop gives its own default host, and falls back to it', () async {
      final container = ProviderContainer(overrides: [defaultHostProvider.overrideWithValue(HostRef.thisComputer)]);
      addTearDown(container.dispose);
      expect(container.read(activeHostProvider), HostRef.thisComputer);
      container.read(activeHostProvider.notifier).select(HostRef.computer('abc'));
      await container.read(activeHostProvider.notifier).forget((host) => host == HostRef.computer('abc'));
      expect(container.read(activeHostProvider), HostRef.thisComputer);
    });
  });
}
