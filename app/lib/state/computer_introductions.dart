// Two computers this device is connected to meet through it, once (docs/design/desktop.md):
// the first gives a pairing link, the second joins with it, and after that they reach each other
// without the phone. Only with the hive across devices on; they are told nothing else.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'computers_state.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'settings_state.dart';

class ComputerIntroducer {
  static const prefsKey = 'computers_introduced';

  final _failed = <String>{};
  bool _running = false;

  static String _pair(String a, String b) => a.compareTo(b) < 0 ? '$a|$b' : '$b|$a';

  /// Introduces every two of [agents] (paired computers' agent hosts by id) that have not met.
  /// A pair that failed is not tried again until the app restarts. Returns the pairs introduced.
  Future<List<String>> run(Map<String, DshConnection> agents) async {
    if (_running || agents.length < 2) return const [];
    _running = true;
    final done = <String>[];
    try {
      final prefs = await SharedPreferences.getInstance();
      final introduced = {...?prefs.getStringList(prefsKey)};
      final ids = agents.keys.toList()..sort();
      for (var i = 0; i < ids.length; i++) {
        for (var j = i + 1; j < ids.length; j++) {
          final key = _pair(ids[i], ids[j]);
          if (introduced.contains(key) || _failed.contains(key)) continue;
          try {
            await _introduce(agents[ids[i]]!, ids[j], agents[ids[j]]!);
            introduced.add(key);
            done.add(key);
            await prefs.setStringList(prefsKey, introduced.toList());
          } on Object {
            _failed.add(key);
          }
        }
      }
    } finally {
      _running = false;
    }
    return done;
  }

  /// [first] makes (or still has) a pairing, [second] joins it. Nothing when they know each other.
  Future<void> _introduce(DshConnection first, String secondId, DshConnection second) async {
    var state = await first.gatewayState();
    if (state.devices.any((device) => device.id == secondId)) return;
    state = await first.gatewayDo('pair');
    final link = state.pairing?.link ?? (throw StateError('no pairing link'));
    await second.gatewayDo('join', link: link);
  }
}

final computerIntroducerProvider = Provider<ComputerIntroducer>((ref) => ComputerIntroducer());

/// Connects every paired computer while something watches it (the hive page) and introduces
/// those that meet there.
final computerIntroductionsProvider = Provider.autoDispose<void>((ref) {
  final across = ref.watch(settingsProvider.select((s) => s.loaded && s.hiveAcross));
  if (!across) return;
  final hosts = <String, Future<DshConnection?> Function()>{};
  for (final computer in ref.watch(computersProvider.select((s) => s.computers.map((c) => c.id).toList()))) {
    final connection = ref.watch(remoteConnectionProvider(HostRef.computer(computer))).value;
    if (connection?.client.agentHost case final host?) hosts[computer] = host;
  }
  if (hosts.length < 2) return;
  unawaited(() async {
    final agents = <String, DshConnection>{};
    for (final MapEntry(:key, :value) in hosts.entries) {
      try {
        if (await value() case final connection?) agents[key] = connection;
      } on Object {
        // Not reachable now: met when it is.
      }
    }
    await ref.read(computerIntroducerProvider).run(agents);
  }());
});
