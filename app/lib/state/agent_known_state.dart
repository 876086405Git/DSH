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
    final next = [
      for (final b in backends)
        if (b.installed) KnownAgent(id: b.id, label: b.label, signInMissing: b.signInMissing),
    ];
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
