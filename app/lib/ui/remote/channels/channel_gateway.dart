// The Host's local gateway, quietly: one row under the channels when it has
// anything to say (where it listens, how many agents go through it, how many
// of them are translated or failed over), and on a tap each agent's route.
//
// ```
//   ╭ ⌘  本地网关                                ● › ╮
//   ╰    127.0.0.1:47821 · 3 条路由 · 跨协议 1        ╯
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/model_channels_state.dart';
import '../../common/app_sheet.dart';
import '../../common/list_page_row.dart';
import '../../common/sheet_title_bar.dart';
import '../../common/status_chip.dart';
import '../../providers/provider_widgets.dart' show ProviderDot;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../agent_sign_in_page.dart' show AgentRowSpinner;

/// The gateway's row; nothing while it is off and no channel goes through it.
class GatewayStatusCard extends StatelessWidget {
  const GatewayStatusCard({super.key, required this.all});

  final ModelChannels all;

  @override
  Widget build(BuildContext context) {
    final gateway = all.gateway;
    if (gateway == null) return const SizedBox.shrink();
    if (!gateway.running && !all.channels.any((channel) => channel.transport == 'gateway')) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    final labels = {for (final target in all.targets) target.backend: target.label};
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: ListPageCard(
        children: [
          ListPageRow(
            key: const ValueKey('channel-gateway'),
            icon: AppIcons.diagram,
            title: l10n.channelGateway,
            subtitle: gatewaySummary(l10n, gateway),
            subtitleMaxLines: 2,
            trailing: ProviderDot(gateway.running ? StatusTone.ok : StatusTone.idle),
            chevron: true,
            onTap: () => unawaited(showGatewaySheet(context, labels)),
          ),
        ],
      ),
    );
  }
}

/// 「127.0.0.1:47821 · 3 条路由 · 跨协议 1 · 故障转移 2」, or that it is off.
String gatewaySummary(L10n l10n, AgentGatewayStatus gateway) {
  if (!gateway.running) return l10n.channelGatewayOff;
  final translated = gateway.routes.where((route) => route.translated).length;
  final failovers = gateway.routes.fold(0, (sum, route) => sum + route.failovers);
  return [
    '${gateway.host}:${gateway.port}',
    l10n.channelGatewayRoutes(gateway.routes.length),
    if (translated > 0) l10n.channelGatewayTranslated(translated),
    if (failovers > 0) l10n.channelGatewayFailovers(failovers),
  ].join(' · ');
}

/// Each agent's route through the gateway, asked fresh.
Future<void> showGatewaySheet(BuildContext context, Map<String, String> labels) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => _GatewaySheet(labels: labels));

class _GatewaySheet extends ConsumerStatefulWidget {
  const _GatewaySheet({required this.labels});

  final Map<String, String> labels;

  @override
  ConsumerState<_GatewaySheet> createState() => _GatewaySheetState();
}

class _GatewaySheetState extends ConsumerState<_GatewaySheet> {
  late final Future<AgentGatewayStatus> _status = ref.read(modelChannelActionsProvider).gatewayStatus();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.channelGateway),
            FutureBuilder<AgentGatewayStatus>(
              future: _status,
              builder: (context, snapshot) {
                final gateway = snapshot.data;
                if (snapshot.hasError) {
                  return ListPageCard(
                    children: [ListPageRow(icon: AppIcons.error, title: '${snapshot.error}', titleMaxLines: 3)],
                  );
                }
                if (gateway == null) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: AgentRowSpinner()),
                  );
                }
                return ListPageCard(
                  title: gatewaySummary(l10n, gateway),
                  children: [
                    if (gateway.routes.isEmpty) ListPageRow(icon: AppIcons.info, title: l10n.channelGatewayIdle),
                    for (final route in gateway.routes)
                      ListPageRow(
                        icon: route.lastError == null ? AppIcons.link : AppIcons.warning,
                        iconColor: route.lastError == null ? null : colors.warning,
                        title: widget.labels[route.backend] ?? route.backend,
                        subtitle: [
                          route.channelName ?? route.channelId ?? l10n.channelOfficial,
                          if (route.translated) l10n.channelTranslated,
                          if (route.lastLatencyMs case final ms?) '$ms ms',
                          if (route.failovers > 0) l10n.channelGatewayFailovers(route.failovers),
                          ?route.lastError,
                        ].join(' · '),
                        subtitleMaxLines: 3,
                        meta: l10n.channelGatewayRequests(route.requests),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
