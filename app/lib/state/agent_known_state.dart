// The agents the active Host was last seen to have, kept on the phone. The
// places that only name them (the drawer's engine bar) read this instead of
// asking the Host: asking detects every agent again, and detecting an ACP
// agent starts it.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hosts_state.dart';

/// The ACP wrapper id that agent-host exposes for DSH when running without a bridge.
const acpDshBackendId = 'acp:dsh';

/// Whether the active host offers native DSH web (local/SSH/relay, or a computer
/// whose active connection includes DSH). Falls back to true while disconnected.
bool hostHasNativeDsh({required bool? connectionHasDsh}) => connectionHasDsh ?? true;

/// One engine capsule in the switcher (DSH or an installed external agent).
@immutable
class AgentEngineOption {
  const AgentEngineOption({
    required this.backendId,
    required this.iconId,
    required this.label,
    this.signInMissing = false,
  });

  /// Passed to `agentBackendChoiceProvider.notifier.select`; null is native DSH.
  final String? backendId;

  /// Passed to `AgentGlyph` / `AgentMark` (`'dsh'`, `'claude'`, `'acp:agy'`, ...).
  final String iconId;
  final String label;
  final bool signInMissing;

  @override
  bool operator ==(Object other) =>
      other is AgentEngineOption &&
      other.backendId == backendId &&
      other.iconId == iconId &&
      other.label == label &&
      other.signInMissing == signInMissing;

  @override
  int get hashCode => Object.hash(backendId, iconId, label, signInMissing);
}

/// Converts a detection snapshot's installed backends into [KnownAgent] entries.
List<KnownAgent> knownAgentsFromBackends(Iterable<AgentBackendInfo> backends) => [
  for (final b in backends)
    if (b.installed) KnownAgent(id: b.id, label: b.label, signInMissing: b.signInMissing),
];

/// Builds the deduplicated switcher list: one DSH entry plus each non-DSH known agent.
///
/// When native DSH web is present (`hasNativeDsh`), `acp:dsh` is omitted so DSH never
/// appears twice. When native DSH is unavailable on a computer and `acp:dsh` is
/// installed, the single DSH entry targets `acp:dsh` directly.
List<AgentEngineOption> resolveAgentEngineOptions({
  required List<KnownAgent> known,
  required String dshLabel,
  required bool hasNativeDsh,
}) {
  if (known.isEmpty) return const [];
  KnownAgent? acpDsh;
  final others = <KnownAgent>[];
  for (final agent in known) {
    if (agent.id == acpDshBackendId) {
      acpDsh ??= agent;
    } else {
      others.add(agent);
    }
  }
  if (others.isEmpty && (hasNativeDsh || acpDsh == null)) return const [];
  return [
    if (!hasNativeDsh && acpDsh != null)
      AgentEngineOption(
        backendId: acpDsh.id,
        iconId: acpDsh.id,
        label: dshLabel,
        signInMissing: acpDsh.signInMissing,
      )
    else
      AgentEngineOption(backendId: null, iconId: 'dsh', label: dshLabel),
    for (final agent in others)
      AgentEngineOption(
        backendId: agent.id,
        iconId: agent.id,
        label: agent.label,
        signInMissing: agent.signInMissing,
      ),
  ];
}

@immutable
class KnownAgent {
  const KnownAgent({required this.id, required this.label, this.signInMissing = false});

  final String id;
  final String label;
  final bool signInMissing;

  @override
  bool operator ==(Object other) =>
      other is KnownAgent && other.id == id && other.label == label && other.signInMissing == signInMissing;

  @override
  int get hashCode => Object.hash(id, label, signInMissing);
}

/// The installed agents of the active Host, as of the last detection.
class KnownAgents extends Notifier<List<KnownAgent>> {
  late HostRef _host;

  static String _key(HostRef host) => 'agent_known.${host.kind.name}.${host.id}';

  @override
  List<KnownAgent> build() {
    final host = _host = ref.watch(activeHostProvider);
    unawaited(() async {
      try {
        final stored = (await SharedPreferences.getInstance()).getString(_key(host));
        if (stored == null || !ref.mounted || _host != host) return;
        state = [
          for (final row in jsonDecode(stored) as List)
            KnownAgent(
              id: (row as Map)['id'] as String,
              label: row['label'] as String,
              signInMissing: row['signInMissing'] == true,
            ),
        ];
      } catch (_) {}
    }());
    return const [];
  }

  /// What a detection just found.
  void keep(List<AgentBackendInfo> backends) {
    final next = knownAgentsFromBackends(backends);
    if (listEquals(next, state)) return;
    state = next;
    final host = _host;
    unawaited(() async {
      try {
        await (await SharedPreferences.getInstance()).setString(
          _key(host),
          jsonEncode([
            for (final a in next) {'id': a.id, 'label': a.label, if (a.signInMissing) 'signInMissing': true},
          ]),
        );
      } catch (_) {}
    }());
  }
}

final knownAgentsProvider = NotifierProvider<KnownAgents, List<KnownAgent>>(KnownAgents.new);
