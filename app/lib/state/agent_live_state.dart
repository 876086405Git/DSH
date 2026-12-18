// What runs on the active Host right now, and ending it. A session's process
// starts only when a chat needs it and stops when it idles there; this is the
// person looking at that, and stopping one themselves.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_backend_state.dart';
import 'connection_state.dart';

/// The agent sessions alive on the active Host. Read without detecting any
/// agent (detecting one may start it), so it is cheap to ask again; watched
/// only by what is on screen.
final agentLiveProvider = FutureProvider.autoDispose<List<AgentLiveSession>>((ref) async {
  final connection = ref.watch(activeConnectionProvider).value;
  if (connection == null || !connection.client.canReachAgentBackends) return const [];
  // A turn starting or ending here changes a row.
  ref.watch(agentChatProvider.select((v) => (v.session?.key, v.running)));
  return (await connection.client.agentBackends(only: const [])).live;
});

/// The Host's own limits on sessions; null where it has none to set (an
/// older Host).
final agentHostSettingsProvider = FutureProvider.autoDispose<AgentHostSettings?>((ref) async {
  final connection = ref.watch(activeConnectionProvider).value;
  if (connection == null || !connection.client.canReachAgentBackends) return null;
  final channel = connection.client.openAgentChannel();
  try {
    return await channel.settings();
  } on DshException {
    return null;
  } finally {
    unawaited(channel.dispose());
  }
});

/// Sets one of the Host's limits or scan toggles. Null when set, else what went wrong.
Future<String?> setAgentHostSettings(WidgetRef ref, {int? idleMinutes, int? maxLive, bool? scanWsl}) async {
  final connection = ref.read(activeConnectionProvider).value;
  if (connection == null) return '';
  final channel = connection.client.openAgentChannel();
  try {
    await channel.settings(idleMinutes: idleMinutes, maxLive: maxLive, scanWsl: scanWsl);
    ref.invalidate(agentHostSettingsProvider);
    return null;
  } on DshException catch (error) {
    return error.message;
  } finally {
    unawaited(channel.dispose());
  }
}

/// Ends the sessions [keys] on the Host, or every one when [all] (each
/// process stops; what was said stays, and a later message picks it up
/// again). Null when they ended, else the first failure in a line.
Future<String?> endAgentSessions(WidgetRef ref, Iterable<String> keys, {bool all = false}) async {
  final connection = ref.read(activeConnectionProvider).value;
  if (connection == null) return '';
  final channel = connection.client.openAgentChannel();
  String? failure;
  try {
    if (all) {
      try {
        await channel.closeAll();
        return null;
      } on DshRemoteException {
        // A Host without it: one by one, below.
      }
    }
    for (final key in keys) {
      try {
        await channel.close(key);
      } on DshRemoteException catch (error) {
        // Already gone is what was asked for.
        if (error.code != 'agent-backends/not-live') failure ??= error.message;
      } on DshException catch (error) {
        failure ??= error.message;
      }
    }
  } on DshException catch (error) {
    failure ??= error.message;
  } finally {
    unawaited(channel.dispose());
    ref.invalidate(agentLiveProvider);
  }
  return failure;
}
