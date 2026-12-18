// A paired computer through its gateway, against the real host on 127.0.0.1 with a home of its
// own: pairing, the link, the agents behind it, and what happens when it forgets this device.

@Timeout(Duration(minutes: 3))
library;

import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/computers_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show GatewayException, GatewayPairLink;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/real_host.dart';

void main() {
  final skip = missingForRealHost();

  late RealHost computer;
  late ProviderContainer phone;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    computer = await RealHost.start();
    phone = ProviderContainer(
      overrides: [
        secretStoreProvider.overrideWithValue(MemorySecretStore()),
        networkKicksProvider.overrideWithValue(const Stream<void>.empty()),
        gatewayDeviceProvider.overrideWithValue((name: 'Test phone', platform: 'android')),
      ],
    );
  });

  tearDown(() async {
    phone.dispose();
    await computer.stop();
  });

  /// Another device, paired too: with it the host keeps listening when the first one is removed.
  Future<ProviderContainer> otherPhone() async {
    final other = ProviderContainer(
      overrides: [
        secretStoreProvider.overrideWithValue(MemorySecretStore()),
        networkKicksProvider.overrideWithValue(const Stream<void>.empty()),
        gatewayDeviceProvider.overrideWithValue((name: 'Other phone', platform: 'android')),
      ],
    );
    addTearDown(other.dispose);
    return other;
  }

  Future<GatewayPairLink> pairingLink() async {
    final state = await computer.connection.gatewayDo('pair');
    return GatewayPairLink.tryParse(state.pairing!.link)!;
  }

  test('pairs once, keeps the computer, and shows it to the computer as a device', () async {
    final link = await pairingLink();
    final computers = phone.read(computersProvider.notifier);
    final paired = await computers.pair(link);
    expect(paired.id, matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(phone.read(computersProvider).byId(paired.id)?.key, link.key);
    expect(paired.addresses, isNotEmpty);

    final state = await computer.connection.gatewayState();
    expect(state.devices.map((d) => d.name), contains('Test phone'));
    expect(state.devices.single.computer, isFalse);

    // The secret is used up: another device cannot use it again.
    final other = await otherPhone();
    await expectLater(
      other.read(computersProvider.notifier).pair(link),
      throwsA(isA<GatewayException>().having((e) => e.code, 'code', 'expired')),
    );

    // It outlives the app: a new run reads it back.
    phone.dispose();
    phone = ProviderContainer(
      overrides: [
        secretStoreProvider.overrideWithValue(MemorySecretStore()),
        gatewayDeviceProvider.overrideWithValue((name: 'Test phone', platform: 'android')),
      ],
    );
    await phone.read(computersProvider.notifier).ready;
    expect(phone.read(computersProvider).computers.single.name, paired.name);
  }, skip: skip);

  test('the link brings up the agents of a computer that has no DSH, and says so', () async {
    final paired = await phone.read(computersProvider.notifier).pair(await pairingLink());
    final host = HostRef.computer(paired.id);
    phone.listen(remoteConnectionProvider(host), (_, _) {});
    final connection = (await phone.read(remoteConnectionProvider(host).future))!;
    expect(connection.kind, HostKind.computer);
    expect(connection.hasDsh, isFalse);
    expect(connection.isLocal, isFalse);
    final agents = (await connection.client.agentHost!.call())!;
    expect((await agents.agentHostService()).build, isNotNull);
    expect(phone.read(hostLinkProvider(host))!.status.isConnected, isTrue);
    expect(phone.read(hostNameProvider(host)), paired.name);
  }, skip: skip);

  test('a computer that removed this device ends the link without retrying for ever', () async {
    final paired = await phone.read(computersProvider.notifier).pair(await pairingLink());
    await (await otherPhone()).read(computersProvider.notifier).pair(await pairingLink());
    final host = HostRef.computer(paired.id);
    phone.listen(remoteConnectionProvider(host), (_, _) {});
    await phone.read(remoteConnectionProvider(host).future);
    final device = (await computer.connection.gatewayState()).devices.firstWhere((d) => d.name == 'Test phone');
    await computer.connection.gatewayDo('remove', id: device.id);
    final link = phone.read(hostLinkProvider(host))!;
    // The removal cuts the connection at once; the next attempts are refused as unknown.
    for (var i = 0; i < 100 && link.status.phase != HostLinkPhase.failed; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    expect(
      link.status.phase,
      HostLinkPhase.failed,
      reason: '${link.status.error?.detail} ${link.status.error?.message}',
    );
    expect(link.status.error?.kind, HostLinkErrorKind.authFailed);
  }, skip: skip);

  test('removing a computer here forgets it and leaves the host it was active on', () async {
    final paired = await phone.read(computersProvider.notifier).pair(await pairingLink());
    phone.read(activeHostProvider.notifier).select(HostRef.computer(paired.id));
    await phone.read(computersProvider.notifier).remove(paired.id);
    expect(phone.read(computersProvider).computers, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(phone.read(activeHostProvider), HostRef.local);
  }, skip: skip);
}
