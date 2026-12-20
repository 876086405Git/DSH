// Same-key device unification between paired Gateway computers and DSH Remote
// hosts: both share the computer's 32-byte X25519 Noise static public key so
// one physical machine never appears twice across Mobile UI or Hive.

import '../l10n/l10n.dart';
import '../remote/relay/relay_backend.dart';
import 'computers_state.dart';

/// Whether [computer] and [relayHost] carry the exact same non-empty 32-byte
/// base64url public key.
bool sameIdentityKey(PairedComputer computer, RelayHost relayHost) {
  final computerKey = computer.key.trim();
  final relayKey = relayHost.identityKey?.trim();
  return computerKey.isNotEmpty && relayKey != null && relayKey.isNotEmpty && relayKey == computerKey;
}

/// Returns the [RelayHost] sharing [computer]'s cryptographic identity key,
/// preferring an online entry if multiple descriptors ever share the key.
RelayHost? matchingRelayHost(PairedComputer computer, Iterable<RelayHost> relayHosts) {
  final key = computer.key.trim();
  if (key.isEmpty) return null;
  RelayHost? offlineMatch;
  for (final host in relayHosts) {
    final hostKey = host.identityKey?.trim();
    if (hostKey == null || hostKey != key) continue;
    if (host.online) return host;
    offlineMatch ??= host;
  }
  return offlineMatch;
}

/// Filters out any [RelayHost] whose `identityKey` already matches a
/// [PairedComputer], so unified computers render once with smart routing.
List<RelayHost> unmergedRelayHosts(List<RelayHost> relayHosts, List<PairedComputer> computers) {
  if (relayHosts.isEmpty || computers.isEmpty) return relayHosts;
  final keys = <String>{
    for (final computer in computers)
      if (computer.key.trim().isNotEmpty) computer.key.trim(),
  };
  if (keys.isEmpty) return relayHosts;
  return [
    for (final host in relayHosts)
      if (host.identityKey == null || !keys.contains(host.identityKey!.trim())) host,
  ];
}

/// Whether [computer] has a configured cross-network path (self-hosted relay or
/// matched same-key DSH Remote host).
bool computerHasCrossNetwork(PairedComputer computer, {RelayHost? matchingRelay}) =>
    (computer.relay != null && computer.relay!.trim().isNotEmpty) || matchingRelay != null;

/// Combined subtitle for a paired computer that explicitly marks whether it is
/// LAN-only or cross-network ready (via self-hosted relay and/or DSH Remote).
String unifiedComputerSubtitle(PairedComputer computer, {RelayHost? matchingRelay, L10n? l10n}) {
  final l = l10n ?? appL10n;
  final lan = computer.addresses.firstOrNull?.trim();
  final relay = computer.relay?.trim();
  final hasLan = lan != null && lan.isNotEmpty;
  final hasRelay = relay != null && relay.isNotEmpty;
  final hasRemote = matchingRelay != null;

  if (!hasRelay && !hasRemote) {
    return hasLan ? '${l.computerScopeLanOnly} · $lan' : l.computerScopeLanOnly;
  }
  if (hasRelay && hasRemote) {
    return '${l.computerScopeCrossNetwork} · ${l.computerScopeRelay} · DSH Remote';
  }
  if (hasRemote) {
    return hasLan
        ? '${l.computerScopeCrossNetwork} · DSH Remote · $lan'
        : '${l.computerScopeCrossNetwork} · DSH Remote';
  }
  if (hasLan) {
    return '${l.computerScopeCrossNetwork} · ${l.computerScopeRelay} · $lan';
  }
  final relayHost = Uri.tryParse(relay!)?.host;
  final relayLabel = relayHost != null && relayHost.isNotEmpty ? relayHost : relay;
  return '${l.computerScopeCrossNetwork} · $relayLabel';
}
