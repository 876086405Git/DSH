// Switching an agent between its official sign-in and a channel, and what
// follows from it: the channels and the agents' detection read again, a model
// picked for new chats on the old route forgotten (its id may mean nothing on
// the new one), and when asked, the conversation on screen started again on
// the new route with its history and folder.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_backend_state.dart';
import 'agent_live_state.dart';
import 'agent_settings_state.dart';
import 'model_channels_state.dart';

/// Switches [backend] to [channel], or back to its official sign-in when null.
/// [current]: the channel it is on now, for a Host from before the switch.
Future<ModelChannelUseResult> switchAgentChannel(
  WidgetRef ref, {
  required String backend,
  ModelChannel? channel,
  String? current,
}) async {
  final result = await ref
      .read(modelChannelActionsProvider)
      .switchChannel(backend: backend, channelId: channel?.id, current: current);
  await ref.read(agentChatDefaultsProvider(backend).notifier).pick(model: null);
  ref.read(agentBackendsRefreshProvider.notifier).refresh();
  return result;
}

/// [backend]'s sessions alive on the Host now: asked again, as a watcher
/// elsewhere may hold a list from before.
Future<List<AgentLiveSession>> agentLiveSessionsOf(WidgetRef ref, String backend) async {
  ref.invalidate(agentLiveProvider);
  return [
    for (final session in await ref.read(agentLiveProvider.future))
      if (session.backendId == backend) session,
  ];
}

/// Ends [sessions] so their next turn starts on the new route; the one on
/// screen starts again at once, its history and folder kept. Null when they
/// ended, else the first failure in a line.
Future<String?> restartAgentSessions(WidgetRef ref, List<AgentLiveSession> sessions) async {
  final onScreen = ref.read(agentChatProvider).session?.key;
  final failure = await endAgentSessions(ref, [for (final session in sessions) session.key]);
  if (failure != null) return failure;
  if (onScreen != null && sessions.any((session) => session.key == onScreen)) await _wakeOnceAsleep(ref, onScreen);
  return null;
}

/// The Host says a session ended with a push of its own: the chat is asleep
/// only once that has arrived, and only then can it be woken.
Future<void> _wakeOnceAsleep(WidgetRef ref, String key) async {
  final asleep = Completer<void>();
  final watch = ref.listenManual(agentChatProvider.select((view) => view.asleep && view.conversationKey == key), (
    _,
    now,
  ) {
    if (now && !asleep.isCompleted) asleep.complete();
  }, fireImmediately: true);
  try {
    await asleep.future.timeout(const Duration(seconds: 10));
  } on TimeoutException {
    // Left asleep: its next message starts it on the new route all the same.
    return;
  } finally {
    watch.close();
  }
  await ref.read(agentChatProvider.notifier).wake();
}
