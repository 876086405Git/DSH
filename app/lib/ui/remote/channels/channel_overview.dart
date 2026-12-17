// 「全部渠道」: every channel the Host keeps, entered once and reused by any
// agent (one aggregator with several protocol addresses counts once), then
// what each agent runs on now, then the gateway when it has news.
//
// ```
//     API 渠道
//   ╭ D  DeepSeek  [网关]                          › ╮
//   │    api.deepseek.com · …9f3c · Claude Code、Pi   │
//   │ +  添加渠道                                     │
//   ╰─────────────────────────────────────────────────╯
//     各 Agent 走哪条路
//   ╭ ✳  Claude Code                              ● › ╮
//   ╰    DeepSeek · 网关                               ╯
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../chat/agent/agent_mark.dart';
import '../../common/fade_in.dart';
import '../../common/list_page_row.dart';
import '../../common/status_chip.dart';
import '../../features/feature_widgets.dart';
import '../../providers/provider_widgets.dart' show Monogram, ProviderDot;
import '../../providers/providers_page.dart';
import '../../theme/app_icons.dart';
import '../agent_settings_page.dart';
import 'channel_bits.dart';
import 'channel_gateway.dart';
import 'channel_ops.dart';

class ChannelOverview extends ConsumerWidget {
  const ChannelOverview({super.key, required this.all, required this.onPickAgent});

  final ModelChannels all;

  /// Shows one agent's route choice in place.
  final ValueChanged<String> onPickAgent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    void push(Route<void> route) => unawaited(Navigator.of(context).push(route));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListPageCard(
          title: l10n.modelChannelsKeys,
          children: [
            for (final (index, channel) in all.channels.indexed)
              FadeSlideIn(
                key: ValueKey(channel.id),
                index: index,
                child: ListPageRow(
                  key: ValueKey('channel-all-${channel.id}'),
                  leading: Monogram(channel.name),
                  title: channel.name,
                  badge: ChannelTags([
                    ChannelTag(channelTransportLabel(l10n, channel.transport)),
                    if (channel.endpoints.length > 1) ChannelTag(l10n.channelProtocolCount(channel.endpoints.length)),
                  ]),
                  subtitle: _about(l10n, channel),
                  subtitleMaxLines: 2,
                  chevron: true,
                  onTap: () => unawaited(openChannelForm(context, ref, all, channel: channel)),
                ),
              ),
            ListPageRow(
              key: const ValueKey('channel-add'),
              icon: AppIcons.add,
              iconColor: scheme.primary,
              title: l10n.modelChannelsAdd,
              subtitle: all.channels.isEmpty ? l10n.modelChannelsAddHint : null,
              subtitleMaxLines: 2,
              chevron: false,
              onTap: () => unawaited(openChannelForm(context, ref, all)),
            ),
          ],
        ),
        const SizedBox(height: 24),
        ListPageCard(
          title: l10n.modelChannelsAccounts,
          children: [
            for (final target in all.targets)
              ListPageRow(
                key: ValueKey('channel-target-${target.backend}'),
                leading: AgentMark(id: target.backend, label: target.label),
                title: target.label,
                subtitle: _route(l10n, target),
                trailing: ProviderDot(_tone(l10n, target)),
                chevron: true,
                // One not on the Host yet: how to get it, on its own page.
                onTap: target.installed
                    ? () => onPickAgent(target.backend)
                    : () => push(AgentSettingsPage.route(target.backend)),
              ),
            ListPageRow(
              leading: const AgentMark.dsh(),
              title: 'DSH',
              subtitle: l10n.modelChannelsDshHint,
              chevron: true,
              onTap: () => push(MaterialPageRoute<void>(builder: (_) => const ProvidersPage())),
            ),
          ],
        ),
        FeatureNote(l10n.channelAccountsNote),
        GatewayStatusCard(all: all),
      ],
    );
  }

  /// A channel's summary and who runs on it.
  String _about(L10n l10n, ModelChannel channel) {
    final users = [
      for (final target in all.targets)
        if (channel.uses.contains(target.backend)) target.label,
      if (channel.dsh != null) 'DSH',
    ];
    return [channelSummary(channel), users.isEmpty ? l10n.modelChannelsUnused : users.join('、')].join(' · ');
  }

  ModelChannel? _active(ModelChannelTarget target) =>
      all.channels.where((channel) => channel.id == target.active).firstOrNull ?? all.usedBy(target.backend);

  /// What new chats with [target] run on, in a few words.
  String _route(L10n l10n, ModelChannelTarget target) {
    if (!target.installed) return l10n.agentBackendNotInstalled;
    if (target.many) {
      final used = all.channels.where((channel) => channel.uses.contains(target.backend)).length;
      return [
        if (target.oauth == 'ok') l10n.channelOfficial,
        if (used > 0) l10n.modelChannelsCount(used),
        if (target.oauth != 'ok' && used == 0) l10n.agentSignInMissing,
      ].join(' · ');
    }
    if (_active(target) case final channel?) {
      return '${channel.name} · ${channelTransportLabel(l10n, channel.transport)}';
    }
    return '${l10n.channelOfficial} · ${channelOauthState(l10n, target.oauth).$2}';
  }

  StatusTone _tone(L10n l10n, ModelChannelTarget target) {
    if (!target.installed) return StatusTone.idle;
    if (_active(target) != null || all.channels.any((c) => c.uses.contains(target.backend))) return StatusTone.ok;
    return channelOauthState(l10n, target.oauth).$1;
  }
}
