// 「模型渠道」: the channel center. A row of capsules on top picks the view:
// 「全部渠道」 (every channel the Host keeps, what each agent runs on, the
// gateway) or one agent (its official sign-in first, then the channels that
// fit it). Opened for one agent, it starts on that agent.
//
// ```
//   Claude Code 的模型渠道
//   ( 全部渠道 ) ( Claude Code ) ( Codex ) ( Antigravity ) …
//     官方登录
//   ╭ ◎  官方登录（OAuth）                ● 已登录  ✓ ╮
//     自定义与第三方渠道
//   ╭ D  DeepSeek  [网关]                       ⋯  ◯ │
//   ╰ +  添加渠道                                     ╯
// ```

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart' show agentBackendsConnectionProvider;
import '../../state/model_channels_state.dart';
import '../common/capsule_chip.dart';
import '../features/feature_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'channels/channel_agent_view.dart';
import 'channels/channel_overview.dart';

class ModelChannelsPage extends ConsumerStatefulWidget {
  const ModelChannelsPage({super.key, this.backendId});

  static Route<void> route([String? backendId]) =>
      MaterialPageRoute<void>(builder: (_) => ModelChannelsPage(backendId: backendId));

  /// The agent to start on; null: all channels.
  final String? backendId;

  @override
  ConsumerState<ModelChannelsPage> createState() => _ModelChannelsPageState();
}

class _ModelChannelsPageState extends ConsumerState<ModelChannelsPage> {
  late String? _backend = widget.backendId;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final async = ref.watch(modelChannelsProvider);
    final connected = ref.watch(agentBackendsConnectionProvider.select((c) => c != null));
    final target = async.value?.targets.where((t) => t.backend == _backend).firstOrNull;
    return AppPage.list(
      title: target == null ? l10n.modelChannelsTitle : l10n.modelChannelsOf(target.label),
      subtitle: Text(
        target == null
            ? l10n.modelChannelsSubtitle
            : target.many
            ? l10n.modelChannelsManyHint
            : l10n.channelAgentSubtitle,
      ),
      children: [
        switch (async) {
          AsyncValue(value: final all?) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ViewPicker(all: all, selected: _backend, onChanged: (backend) => setState(() => _backend = backend)),
              const SizedBox(height: 16),
              if (_backend == null)
                ChannelOverview(all: all, onPickAgent: (backend) => setState(() => _backend = backend))
              else if (target == null)
                FeatureMessage(icon: AppIcons.unsupported, title: l10n.modelChannelsUnsupported)
              else
                ChannelAgentView(key: ValueKey(target.backend), all: all, target: target),
            ],
          ),
          AsyncError(:final error) => FeatureMessage.error(
            title: l10n.modelChannelsLoadFailed,
            error: error,
            onRetry: () => ref.invalidate(modelChannelsProvider),
          ),
          AsyncData() when !connected => const FeatureOffline(),
          AsyncData() => FeatureMessage(icon: AppIcons.unsupported, title: l10n.modelChannelsUnsupported),
          _ => const FeatureLoading(),
        },
      ],
    );
  }
}

/// 「全部渠道」 and each agent on the Host, one capsule each, scrolled sideways.
class _ViewPicker extends StatelessWidget {
  const _ViewPicker({required this.all, required this.selected, required this.onChanged});

  final ModelChannels all;
  final String? selected;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final targets = [
      for (final target in all.targets)
        if (target.installed || target.backend == selected) target,
    ];
    return SingleChildScrollView(
      key: const ValueKey('channel-view-picker'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        spacing: 8,
        children: [
          CapsuleChoiceChip(
            label: context.l10n.channelAllView,
            selected: selected == null,
            onSelected: () => onChanged(null),
          ),
          for (final target in targets)
            CapsuleChoiceChip(
              key: ValueKey('channel-view-${target.backend}'),
              label: target.label,
              selected: selected == target.backend,
              onSelected: () => onChanged(target.backend),
            ),
        ],
      ),
    );
  }
}
