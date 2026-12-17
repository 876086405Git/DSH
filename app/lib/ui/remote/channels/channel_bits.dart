// Pieces the channel pages, the quick sheet, the chat and the sidebar share:
// the quiet tags after a channel's name, the official sign-in's dot and word,
// a channel's one-line summary, and what an agent runs on in a few words.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/model_channels_state.dart';
import '../../common/status_chip.dart';
import '../../theme/theme.dart';

/// A small tag after a channel's name (「网关」「直连」「使用中」); [accent]
/// tints it with the primary colour for what is in use.
class ChannelTag extends StatelessWidget {
  const ChannelTag(this.text, {super.key, this.accent = false});

  final String text;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: accent
            ? scheme.primary.withValues(alpha: dark ? 0.18 : 0.10)
            : scheme.onSurface.withValues(alpha: dark ? 0.09 : 0.06),
        shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusXs),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          text,
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: theme.textTheme.labelSmall?.copyWith(
            color: accent ? scheme.primary : DshColors.of(context).textTertiary,
            fontWeight: accent ? FontWeight.w500 : null,
            height: 1.2,
          ),
        ),
      ),
    );
  }
}

/// A few tags in a row, for a row's badge slot.
class ChannelTags extends StatelessWidget {
  const ChannelTags(this.tags, {super.key});

  final List<ChannelTag> tags;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: tags);
}

String channelTransportLabel(L10n l10n, String transport) =>
    transport == 'direct' ? l10n.channelTransportDirect : l10n.channelTransportGateway;

/// The official sign-in's dot and word.
(StatusTone, String) channelOauthState(L10n l10n, String oauth) => switch (oauth) {
  'ok' => (StatusTone.ok, l10n.channelOauthSignedIn),
  'missing' => (StatusTone.warn, l10n.channelOauthMissing),
  _ => (StatusTone.idle, l10n.channelOauthUnknown),
};

/// Where the Host found the official sign-in, in words; null for what it
/// reports that has no words here (the row says what the sign-in is instead).
String? channelOauthSource(L10n l10n, String? detail) => switch (detail) {
  'credentials-file' || 'oauth-file' || 'auth-file' => l10n.channelOauthFromFile,
  'oauth-env' => l10n.channelOauthFromEnv,
  'keychain' || 'keyring' => l10n.channelOauthFromKeychain,
  'cli-status' => l10n.channelOauthFromCli,
  _ => null,
};

/// A channel's second line: where it answers, on what, its key's tail and note.
String channelSummary(ModelChannel channel) => [
  ?channelHostOf(channel.endpoints),
  channel.endpoints.keys.map(channelProtocolLabel).join(' / '),
  if (channel.keyTail case final tail? when tail.isNotEmpty) '…$tail',
  if (channel.note.trim().isNotEmpty) channel.note.trim(),
].join(' · ');

/// Whether the Host can switch [backend] between its sign-in and channels: a
/// Host that has channels says which one an agent runs on, or its OAuth state.
/// DSH's own ACP adapter is not one of the agents a channel goes to.
bool agentHasChannels(AgentBackendInfo? backend) =>
    backend != null && backend.id != 'acp:dsh' && (backend.activeChannel != null || backend.oauth != null);

/// What an agent runs on, in a few words: its official sign-in, or the
/// channel's name and how it is reached.
String agentRouteLabel(L10n l10n, AgentActiveChannelSummary? active) =>
    active == null ? l10n.channelOfficial : '${active.name} · ${channelTransportLabel(l10n, active.transport)}';

/// What a probe found, in a line: 「128 ms · /models」, or why it failed.
String channelProbeLine(L10n l10n, ModelChannelTestResult result) {
  if (!result.ok) {
    return [
      result.error?.trim().isNotEmpty == true ? result.error!.trim() : l10n.channelProbeFailed,
      if (result.hint case final hint? when hint.trim().isNotEmpty) hint.trim(),
    ].join(' · ');
  }
  return [
    if (result.latencyMs case final ms?) '$ms ms',
    switch (result.method) {
      'chat' => l10n.channelProbeChat,
      'models' => result.modelCount == null ? '/models' : l10n.channelProbeModels(result.modelCount!),
      _ => l10n.channelProbeOk,
    },
  ].join(' · ');
}
