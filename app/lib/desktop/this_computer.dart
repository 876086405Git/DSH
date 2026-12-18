// This computer as the desktop app's screens see it (docs/design/desktop.md): its host, its
// gateway and what pairs a phone with it.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'windows_firewall.dart';

export 'windows_firewall.dart' show WindowsFirewallOutcome, WindowsFirewallResult;

enum ThisComputerPhase { starting, ready, failed }

@immutable
class ThisComputer {
  const ThisComputer({this.phase = ThisComputerPhase.starting, this.gateway, this.error, this.hostEpoch = 0});

  final ThisComputerPhase phase;

  /// Null until the host answers.
  final GatewayState? gateway;
  final Object? error;

  /// Incremented whenever the local host restarts so listeners (e.g. DSH presence) notice a fresh host even if its gateway state matches.
  final int hostEpoch;

  @override
  bool operator ==(Object other) =>
      other is ThisComputer &&
      phase == other.phase &&
      gateway == other.gateway &&
      error == other.error &&
      hostEpoch == other.hostEpoch;

  @override
  int get hashCode => Object.hash(phase, gateway, error, hostEpoch);
}

abstract class ThisComputerController extends Notifier<ThisComputer> {
  /// Tries again after [ThisComputerPhase.failed].
  Future<void> retry();

  /// Asks for a link to pair with; it arrives in [GatewayState.pairing]. Asking again renews it.
  Future<void> pair();
  Future<void> cancelPairing();

  /// Pairs with the computer whose `dshgo://pair` link this is.
  Future<void> join(String link);
  Future<void> rename(String name);
  Future<void> remove(String deviceId);

  /// Elevates (Windows UAC, after user consent) to add the Private-network inbound allow rule
  /// for the bundled `node.exe` and refreshes [GatewayState.firewall].
  Future<WindowsFirewallResult> allowFirewall() async => const WindowsFirewallResult.unavailable();

  /// Re-reads [GatewayState.firewall] from the host without elevating.
  Future<void> refreshFirewall() async {}
}

/// The desktop app gives the real one (app/lib/desktop/local_computer.dart); tests a fake.
final thisComputerProvider = NotifierProvider<ThisComputerController, ThisComputer>(
  () => throw UnimplementedError('only on a computer'),
);
