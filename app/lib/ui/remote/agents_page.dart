// Agent: every agent the active Host can run, on one page, laid out like
// 模型渠道. A row opens that agent's own page (sign-in, API keys, new-chat
// defaults, permissions, extensions); one the Host can install itself carries
// 「安装」.
//
// ```
//   Agent
//   本机 · 2 个可用
//     正在运行                     (agent_live_card.dart, when any session is alive)
//   ╭ [🐋] DSH  [使用中]                                 › ╮
//   │      DSH Go 自带                                     │
//   │ [✳]  Claude Agent                                ● › │
//   │      2.1.346 · API Key · DeepSeek                    │
//   │ [◎]  Codex                                       ◐ › │
//   │      0.177.4 · 还没登录                              │
//   │ [A]  Antigravity                              [安装] │
//   ╰      未安装                                          ╯
//     更多 Agent
//   ╭ [O]  OpenCode                                      › ╮
//   ╰ [⚙]  自定义 Agent                                  › ╯
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_host_state.dart';
import '../../state/agent_install_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../../state/model_channels_state.dart';
import '../bots/bots_page.dart' show BotTag;
import '../chat/agent/agent_mark.dart';
import '../common/list_page_row.dart';
import '../common/status_chip.dart';
import '../features/feature_widgets.dart';
import '../providers/provider_widgets.dart' show FormSmallButton, ProviderDot;
import '../providers/providers_page.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'agent_custom_page.dart';
import 'agent_host_card.dart';
import 'agent_live_card.dart';
import 'agent_settings_page.dart';
import 'model_channels_page.dart';
import 'agent_sign_in_page.dart' show AgentRowSpinner, agentSignInSummary;

class AgentsPage extends ConsumerWidget {
  const AgentsPage({super.key});

  static Route<void> route() => MaterialPageRoute<void>(builder: (_) => const AgentsPage());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final connection = ref.watch(activeConnectionProvider).value;
    final snapshot = ref.watch(agentBackendsProvider);
    final backends = snapshot.value?.backends;
    final host = ref.watch(activeHostProvider);
    final hostView = ref.watch(agentHostProvider(host));
    // A computer where agents are off, being set up, or could not be: the switch says it.
    if (connection != null && hostView.supported && (!hostView.on && backends == null || hostView.service == null && hostView.on)) {
      return AppPage.list(
        title: l10n.agentsTitle,
        subtitle: Text(connection.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        children: [AgentHostCard(host: host)],
      );
    }
    if (connection == null || backends == null) {
      return AppPage.list(
        title: l10n.agentsTitle,
        children: [
          if (connection == null)
            const FeatureOffline()
          else if (snapshot.isLoading)
            const FeatureLoading()
          else if (snapshot.hasError)
            FeatureMessage.error(
              title: l10n.agentBackendDetectFailed,
              error: snapshot.error!,
              onRetry: () => ref.read(agentBackendsRefreshProvider.notifier).refresh(),
            )
          else
            FeatureMessage(icon: AppIcons.unsupported, title: l10n.agentSettingsUnavailable),
        ],
      );
    }

    final choice = ref.watch(agentBackendChoiceProvider);
    final installs = ref.watch(agentInstallsProvider);
    // The host sheet's split: the native adapters and agy first, other ACP
    // agents with them once installed.
    final main = [
      for (final b in backends)
        if (!b.acp || b.id == 'acp:agy' || b.installed || b.id == choice) b,
    ];
    final more = [
      for (final b in backends)
        if (!main.contains(b)) b,
    ];
    final ready = main.where((b) => agentBackendStatus(l10n, b).$1 == StatusTone.ok).length;
    void push(Route<void> route) => unawaited(Navigator.of(context).push(route));

    Widget row(AgentBackendInfo backend) {
      final progress = installs[backend.id];
      final installing = progress != null;
      final (tone, state) = agentBackendStatus(l10n, backend, installing: installing);
      final signIn = agentSignInSummary(l10n, backend);
      final about = installing
          ? (progress.isEmpty ? state : progress)
          : !backend.installed
          ? state
          : [
              ?backend.version,
              // What it runs on once that is known; else what is in its way.
              if (signIn.tone != StatusTone.idle) signIn.text else if (tone != StatusTone.ok) state,
            ].join(' · ');
      return ListPageRow(
        leading: AgentMark(id: backend.id, label: backend.label),
        title: backend.label,
        subtitle: about,
        badge: choice == backend.id ? BotTag(l10n.agentsInUse) : null,
        trailing: installing
            ? const AgentRowSpinner()
            : !backend.installed && backend.installVersion != null
            ? FormSmallButton(
                label: l10n.agentSettingsInstall,
                onPressed: () => unawaited(installAgentWithNotice(context, ref, backend)),
              )
            : ProviderDot(tone),
        chevron: !installing && (backend.installed || backend.installVersion == null),
        onTap: () => push(AgentSettingsPage.route(backend.id)),
      );
    }

    return AppPage.list(
      title: l10n.agentsTitle,
      subtitle: Text(
        [connection.label, if (ready > 0) l10n.agentsReady(ready)].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      children: [
        AgentLiveCard(
          live: ref.watch(agentLiveProvider).value ?? snapshot.value?.live ?? const [],
          labelOf: (id) => backends.where((b) => b.id == id).firstOrNull?.label ?? id,
        ),
        if (ref.watch(modelChannelsProvider).value case final channels?) ...[
          ListPageCard(
            children: [
              ListPageRow(
                leading: const AgentMark.icon(AppIcons.apiKey),
                title: l10n.modelChannelsTitle,
                subtitle: channels.channels.isEmpty
                    ? l10n.modelChannelsSubtitle
                    : channels.channels.map((channel) => channel.name).join('、'),
                onTap: () => push(ModelChannelsPage.route()),
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],
        ListPageCard(
          children: [
            ListPageRow(
              leading: const AgentMark.dsh(),
              title: l10n.agentBackendDsh,
              subtitle: l10n.agentBackendDshSubtitle,
              badge: choice == null ? BotTag(l10n.agentsInUse) : null,
              // DSH's own accounts and keys are the model channels.
              onTap: () => push(MaterialPageRoute<void>(builder: (_) => const ProvidersPage())),
            ),
            for (final backend in main) row(backend),
          ],
        ),
        const SizedBox(height: 24),
        ListPageCard(
          title: l10n.agentBackendMore,
          children: [
            for (final backend in more) row(backend),
            ListPageRow(
              leading: const AgentMark.icon(AppIcons.configure),
              title: l10n.agentCustomTitle,
              subtitle: l10n.agentCustomEntryHint,
              onTap: () => push(AgentCustomAgentsPage.route()),
            ),
          ],
        ),
        FeatureNote(l10n.agentsNote),
        const AgentHostLimitsCard(),
        if (hostView.on) AgentHostCard(host: host),
      ],
    );
  }
}
