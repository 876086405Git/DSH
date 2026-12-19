// The phone's Root unlocks only from its own native gate: Android, not in safe
// mode, gate open. Nothing on the active (possibly remote) Host counts.

import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/plugins_state.dart' show localSafeModeProvider;
import 'package:dsh_app/state/root_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

class _NoLocal extends LocalConnectionController {
  @override
  Future<HostConnection?> build() async => null;
}

class _SafeMode extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

final _safeMode = NotifierProvider<_SafeMode, bool>(_SafeMode.new);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer container(FakeRootChannel channel, {String os = 'android'}) {
    final c = ProviderContainer(
      overrides: [
        operatingSystemProvider.overrideWithValue(os),
        rootChannelProvider.overrideWithValue(channel),
        localSafeModeProvider.overrideWith((ref) => ref.watch(_safeMode)),
        localConnectionProvider.overrideWith(_NoLocal.new),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('off Android nothing is asked and Root stays locked', () async {
    final channel = FakeRootChannel();
    final c = container(channel, os: 'ohos');
    c.listen(localRootSyncProvider, (_, _) {});
    await pumpEventQueue();
    expect(channel.calls, isEmpty);
    expect(c.read(localRootUnlockedProvider), isFalse);
  });

  test('locked until the native gate answers; its answer decides', () async {
    final channel = FakeRootChannel();
    final c = container(channel);
    expect(c.read(localRootUnlockedProvider), isFalse);
    c.listen(localRootSyncProvider, (_, _) {});
    await pumpEventQueue();
    expect(channel.calls, ['refreshGate']);
    expect(c.read(localRootUnlockedProvider), isTrue);
    expect(c.read(localRootStateProvider)?.providers, ['@acme/dsh-root']);

    channel.emit({'kind': 'gate', ...gateMap(unlocked: false, revision: 2)});
    await pumpEventQueue();
    expect(c.read(localRootUnlockedProvider), isFalse);
  });

  test('safe mode locks at once and asks the gate to look again', () async {
    final channel = FakeRootChannel();
    final c = container(channel);
    c.listen(localRootSyncProvider, (_, _) {});
    await pumpEventQueue();
    expect(c.read(localRootUnlockedProvider), isTrue);
    c.read(_safeMode.notifier).set(true);
    expect(c.read(localRootUnlockedProvider), isFalse);
    await pumpEventQueue();
    expect(channel.calls, ['refreshGate', 'refreshGate']);
  });

  test('a gate the native side marks safe-mode blocked never unlocks', () async {
    final channel = FakeRootChannel(gate: gateMap(unlocked: true, safeModeBlocked: true));
    final c = container(channel);
    c.listen(localRootSyncProvider, (_, _) {});
    await pumpEventQueue();
    expect(c.read(localRootUnlockedProvider), isFalse);
  });

  test('an older revision never replaces a newer one; pty events are ignored', () async {
    final channel = FakeRootChannel()..gate = null;
    final c = container(channel);
    c.listen(localRootSyncProvider, (_, _) {});
    await pumpEventQueue();
    expect(c.read(localRootStateProvider), isNull);
    channel.emit({'kind': 'gate', ...gateMap(unlocked: false, revision: 5)});
    channel.emit({'kind': 'gate', ...gateMap(unlocked: true, revision: 4)});
    channel.emit({'kind': 'pty', 'type': 'closed', 'id': 't1', 'reason': 'revoked'});
    await pumpEventQueue();
    expect(c.read(localRootStateProvider)?.revision, 5);
    expect(c.read(localRootUnlockedProvider), isFalse);
    // Same revision, newer details (policy, pty count) still land.
    channel.emit({'kind': 'gate', ...gateMap(unlocked: false, revision: 5, activePtyCount: 0, policy: 'askForWrites')});
    await pumpEventQueue();
    expect(c.read(localRootStateProvider)?.policy, RootApprovalPolicy.askForWrites);
  });
}
