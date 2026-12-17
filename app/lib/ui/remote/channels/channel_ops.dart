// What both views of the channel center do to one channel: open its form,
// test it, remove it (asking first).

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../../state/model_channels_state.dart';
import '../../bots/bot_sheets.dart' show confirmDelete;
import '../model_channel_page.dart';
import 'channel_bits.dart';

/// Opens the form for [channel], or for a new one ticked for [forBackend].
Future<void> openChannelForm(
  BuildContext context,
  WidgetRef ref,
  ModelChannels all, {
  ModelChannel? channel,
  String? forBackend,
}) async {
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ModelChannelPage(existing: channel, all: all, forBackend: forBackend),
    ),
  );
  if (context.mounted) ref.read(agentBackendsRefreshProvider.notifier).refresh();
}

/// Tests [channel] as saved; its line, good or bad.
Future<String> probeChannel(BuildContext context, WidgetRef ref, ModelChannel channel) async {
  final l10n = context.l10n;
  try {
    final result = await ref.read(modelChannelActionsProvider).test(channelId: channel.id);
    if (result.ok) Feel.tick();
    return channelProbeLine(l10n, result);
  } on DshException catch (error) {
    return error.message;
  }
}

/// Removes [channel] once the person says so; true when it went.
Future<bool> removeChannelWithConfirm(BuildContext context, WidgetRef ref, ModelChannel channel) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final sure = await confirmDelete(
    context,
    title: l10n.agentApiKeyRemoveTitle(channel.name),
    body: l10n.modelChannelRemoveBody,
  );
  if (!sure) return false;
  try {
    await ref.read(modelChannelActionsProvider).remove(channel);
    ref.read(agentBackendsRefreshProvider.notifier).refresh();
    Feel.thud();
    return true;
  } on Object catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.agentApiKeySaveFailed(error is DshException ? error.message : '$error'))),
    );
    return false;
  }
}
