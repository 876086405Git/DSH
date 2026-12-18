// Pairing a computer by its `dshgo://pair` code: the flow, the page that needs no account, and
// the link that opens it.

import 'dart:io';

import 'package:dsh_app/links/computer_links.dart';
import 'package:dsh_app/links/link_router.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/account_state.dart';
import 'package:dsh_app/state/computers_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/remote_pairing_state.dart';
import 'package:dsh_app/ui/remote/pairing_page.dart';
import 'package:dsh_remote/dsh_remote.dart' show GatewayDialer, GatewayPairLink, X25519KeyPair;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../account/support.dart' show FixedAccount;
import '../chat/support/harness.dart';

String _link({List<String> addresses = const ['10.0.0.9:47116']}) => GatewayPairLink(
  key: X25519KeyPair.generate().publicKeyBase64Url,
  secret: 'c2VjcmV0',
  name: 'Desk',
  addresses: addresses,
).toUri().toString();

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
