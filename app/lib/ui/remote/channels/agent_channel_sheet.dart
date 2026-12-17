// The quick route switch, from wherever the chat is: the agent's official
// sign-in on top with its real state, then the channels it can run on; one
// tap switches (and says whether it took at once or needs a restart), and
// 「管理与新增渠道」 opens the channel center on this agent.
//
// ```
//                    ───
//   Claude Code 走哪条路                     (×)
//   ╭ ◎  官方登录（OAuth）                ● 已登录  ✓ ╮
//     自定义与第三方渠道
//   ╭ D  DeepSeek  [网关]                          ◯ ╮
//   ╰ K  Kimi  [直连]                              ◯ ╯
//              管理与新增渠道 ›
// ```

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/model_channels_state.dart';
import '../../common/app_sheet.dart';
import '../../common/sheet_title_bar.dart';
import '../../features/feature_widgets.dart';
import '../../theme/app_icons.dart';
import '../agent_sign_in_page.dart' show AgentRowSpinner;
import '../model_channels_page.dart';
import 'channel_agent_view.dart';

/// Opens the quick switch for [backendId], read fresh from the Host.
Future<void> showAgentChannelSheet(BuildContext context, WidgetRef ref, String backendId) {
  ref.invalidate(modelChannelsProvider);
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (_) => _AgentChannelSheet(backendId: backendId),
  );
}

class _AgentChannelSheet extends ConsumerWidget {
  const _AgentChannelSheet({required this.backendId});

  final String backendId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final async = ref.watch(modelChannelsProvider);
    final target = async.value?.targets.where((t) => t.backend == backendId).firstOrNull;
    void manage() {
      final navigator = Navigator.of(context);
      navigator.pop();
      unawaited(navigator.push(ModelChannelsPage.route(backendId)));
    }

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(target == null ? l10n.channelSheetTitle : l10n.channelSheetTitleOf(target.label)),
            switch (async) {
              AsyncValue(value: final all?) when target != null => ChannelAgentView(
                all: all,
                target: target,
                compact: true,
                onSwitched: () {
                  if (context.mounted) Navigator.of(context).maybePop();
                },
              ),
              AsyncError(:final error) => FeatureMessage.error(
                title: l10n.modelChannelsLoadFailed,
                error: error,
                onRetry: () => ref.invalidate(modelChannelsProvider),
              ),
              AsyncData() => FeatureMessage(icon: AppIcons.unsupported, title: l10n.modelChannelsUnsupported),
              _ => const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: AgentRowSpinner()),
              ),
            },
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                key: const ValueKey('channel-sheet-manage'),
                onPressed: manage,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.channelManage),
                    const SizedBox(width: 2),
                    const Icon(AppIcons.disclosure, size: 14),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
