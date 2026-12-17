// What the chat's agent runs on, as one small capsule wherever the agent is
// picked (the sidebar, the drawer, the model sheet): 「⚿ DeepSeek · 网关 ›」 or
// 「⚿ 官方登录 ›」. A tap opens the quick switch.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../common/pressable.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'agent_channel_sheet.dart';
import 'channel_bits.dart';

class AgentRouteChip extends ConsumerWidget {
  const AgentRouteChip({super.key, required this.backendId, this.height = 26});

  final String backendId;
  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final colors = DshColors.of(context);
    final active = ref.watch(
      agentBackendsProvider.select((s) => s.value?.backends.where((b) => b.id == backendId).firstOrNull?.activeChannel),
    );
    final label = agentRouteLabel(l10n, active);
    final ink = active == null ? colors.textTertiary : scheme.onSurfaceVariant;
    void open() => unawaited(showAgentChannelSheet(context, ref, backendId));
    return Semantics(
      button: true,
      label: l10n.channelCurrentLabel(label),
      excludeSemantics: true,
      onTap: open,
      child: Pressable(
        behavior: HitTestBehavior.translucent,
        child: Material(
          type: MaterialType.transparency,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('agent-route-$backendId'),
            onTap: open,
            child: Ink(
              height: height,
              padding: const EdgeInsets.only(left: 9, right: 6),
              decoration: ShapeDecoration(
                shape: const StadiumBorder(),
                color: active == null
                    ? scheme.onSurface.withValues(alpha: dark ? 0.06 : 0.04)
                    : scheme.primary.withValues(alpha: dark ? 0.14 : 0.08),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  Icon(active == null ? AppIcons.account : AppIcons.apiKey, size: 13, color: ink),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      softWrap: false,
                      style: theme.textTheme.labelMedium?.copyWith(color: ink, height: 1.2),
                    ),
                  ),
                  Icon(AppIcons.disclosure, size: 12, color: colors.textTertiary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
