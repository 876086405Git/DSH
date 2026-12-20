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
  const ThisComputer({
    this.phase = ThisComputerPhase.starting,
    this.gateway,
    this.remoteAccount,
    this.error,
    this.hostEpoch = 0,
  });

  final ThisComputerPhase phase;

  /// Null until the host answers.
  final GatewayState? gateway;

  /// Null until the host answers `/dsh-go/v1/remote-account` (or on older hosts).
  final RemoteAccountState? remoteAccount;
  final Object? error;

  /// Incremented whenever the local host restarts so listeners (e.g. DSH presence) notice a fresh host even if its gateway state matches.
  final int hostEpoch;

  @override
  bool operator ==(Object other) =>
      other is ThisComputer &&
      phase == other.phase &&
      gateway == other.gateway &&
      remoteAccount == other.remoteAccount &&
      error == other.error &&
      hostEpoch == other.hostEpoch;

  @override
  int get hashCode => Object.hash(phase, gateway, remoteAccount, error, hostEpoch);
}

abstract class ThisComputerController extends Notifier<ThisComputer> {
  /// Tries again after [ThisComputerPhase.failed].
  Future<void> retry();

  /// Asks for a link to pair with; it arrives in [GatewayState.pairing]. Asking again renews it.
  Future<void> pair();
  Future<void> cancelPairing();

  /// Pairs with the computer whose `dshgo://pair` link this is.
  Future<void> join(String link, {String? relayToken});
  Future<void> rename(String name);
  Future<void> remove(String deviceId);

  /// Updates this computer's self-hosted gateway relay configuration.
  Future<void> configureRelay({
    bool? enabled,
    String? url,
    bool clearUrl = false,
    String? token,
    bool clearToken = false,
  });

  /// Elevates (Windows UAC, after user consent) to add the Private-network inbound allow rule
  /// for the bundled `node.exe` and refreshes [GatewayState.firewall].
  Future<WindowsFirewallResult> allowFirewall() async => const WindowsFirewallResult.unavailable();

  /// Re-reads [GatewayState.firewall] from the host without elevating.
  Future<void> refreshFirewall() async {}

  // ── Built-in DSH Remote account (`/dsh-go/v1/remote-account`) ──────────────

  Future<({List<RemoteAccountProvider> providers, bool supportsPairing})> remoteAccountProviders({
    String? serverUrl,
  }) async => (providers: const <RemoteAccountProvider>[], supportsPairing: false);

  Future<void> remoteSetServer(String serverUrl) async {}

  Future<void> remoteOAuthStart(String providerId, {String? serverUrl}) async {}

  Future<void> remoteOAuthCancel() async {}

  Future<RemotePasswordLoginResult> remoteLoginPassword(
    String email,
    String password, {
    String? serverUrl,
  }) async => RemotePasswordSignedIn(state.remoteAccount ?? const RemoteAccountState());

  Future<void> remoteLogin2fa(String challengeToken, String code) async {}

  Future<void> remotePairStart({String? serverUrl}) async {}

  Future<void> remotePairConfirm(String code) async {}

  Future<void> remotePairCancel() async {}

  Future<void> remoteRefreshHosts() async {}

  Future<void> remoteConnectHost(String hostId) async {}

  Future<void> remoteDisconnectHost({String? hostId}) async {}

  Future<void> remoteRemoveHost(String hostId) async {}

  Future<void> remoteLogout() async {}
}

/// The desktop app gives the real one (app/lib/desktop/local_computer.dart); tests a fake.
final thisComputerProvider = NotifierProvider<ThisComputerController, ThisComputer>(
  () => throw UnimplementedError('only on a computer'),
);
