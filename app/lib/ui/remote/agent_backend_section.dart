import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_install_state.dart';
import '../../state/agent_known_state.dart';
import '../../state/connection_state.dart';
import '../chat/agent/agent_mark.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../common/status_chip.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import 'agent_custom_page.dart';
import 'agent_scan_widgets.dart';
import 'agent_settings_page.dart';
import 'agent_sign_in_page.dart';
import 'agents_page.dart';

/// 「Agent 引擎」 in the host sheet: which agent chats run on, DSH or one the
/// Host has, each with what detection found. Everything else about them
/// (other agents, sign-in, keys, defaults) is one row away, on [AgentsPage].
/// Absent when the Host cannot run external agents.
class AgentBackendSection extends ConsumerWidget {
  const AgentBackendSection({super.key, this.title = true});

  /// The group's own heading; off where the sheet around it already says it.
  final bool title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final snapshot = ref.watch(agentBackendsProvider);
    if (snapshot case AsyncData(value: null)) return const SizedBox.shrink();
    final choice = ref.watch(agentBackendChoiceProvider);
    final backends = snapshot.value?.backends ?? const <AgentBackendInfo>[];
    final hasNativeDsh = hostHasNativeDsh(
      connectionHasDsh: ref.watch(activeConnectionProvider.select((c) => c.value?.hasDsh)),
    );
    final acpDshInstalled = backends.any((b) => b.id == acpDshBackendId && b.installed);
    final showNativeDsh = hasNativeDsh || !acpDshInstalled;
    // Native adapters and agy always show (they explain how to get them);
    // other ACP agents only once installed, the rest fold under 「更多」.
    final shown = [
      for (final b in backends)
        if ((!showNativeDsh || b.id != acpDshBackendId) && (!b.acp || b.id == 'acp:agy' || b.installed || b.id == choice))
          b,
    ];
    final installs = ref.watch(agentInstallsProvider);

    return SheetGroup(
      title: title ? l10n.agentBackendGroup : null,
      margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
      children: [
        if (showNativeDsh)
          _row(
            context,
            leading: const AgentMark.dsh(),
            title: l10n.agentBackendDsh,
            subtitle: l10n.agentBackendDshSubtitle,
            selected: choice == null,
            onTap: () => _choose(context, ref, null),
          ),
        if (snapshot.isLoading && backends.isEmpty)
          SettingsTile(
            leading: const SizedBox.square(dimension: 16, child: CircularProgressIndicator.adaptive(strokeWidth: 2)),
            title: l10n.agentBackendDetecting,
          )
        else if (snapshot.hasError && backends.isEmpty) ...[
          SettingsTile(
            key: const ValueKey('agent-detect-failed-tile'),
            icon: AppIcons.refresh,
            tinted: false,
            title: l10n.agentBackendDetectFailed,
            subtitle: agentDetectErrorReason(l10n, snapshot.error!),
            onTap: () => ref.read(agentBackendsRefreshProvider.notifier).refresh(),
          ),
          SettingsTile(
            key: const ValueKey('agent-detect-failed-manual-path'),
            leading: const AgentMark.icon(AppIcons.enterPath),
            title: l10n.agentScanManualConfig,
            subtitle: l10n.agentScanManualConfigHint,
            onTap: () => unawaited(showManualAgentPathSheet(context, ref)),
          ),
          SettingsTile(
            key: const ValueKey('agent-detect-failed-custom-agent'),
            leading: const AgentMark.icon(AppIcons.add),
            title: l10n.agentCustomTitle,
            subtitle: l10n.agentCustomEntryHint,
            onTap: () => _open(context, AgentCustomAgentsPage.route()),
          ),
        ],
        for (final backend in shown) _backendRow(context, ref, backend, choice, installs[backend.id]),
        if (backends.isNotEmpty || snapshot.hasError)
          SettingsTile(
            key: const ValueKey('agent-backend-manage-tile'),
            leading: const AgentMark.icon(AppIcons.configure),
            title: l10n.agentsManage,
            subtitle: l10n.agentsManageHint,
            onTap: () => _open(context, AgentsPage.route()),
          ),
      ],
    );
  }

  Widget _backendRow(BuildContext context, WidgetRef ref, AgentBackendInfo backend, String? choice, String? progress) {
    final l10n = context.l10n;
    final installing = progress != null;
    final (tone, state) = agentBackendStatus(l10n, backend, installing: installing);
    final subtitle = installing && progress.isNotEmpty
        ? progress
        : [
            if (backend.version != null) backend.version!,
            if (backend.acp) l10n.agentBackendAcp,
            if (backend.apiKey case final key?) 'API Key · ${key.name}',
          ].join(' · ');
    return _row(
      context,
      leading: AgentMark(id: backend.id, label: backend.label),
      title: backend.label,
      subtitle: subtitle.isEmpty ? null : subtitle,
      status: (tone, state),
      selected: choice == backend.id,
      onTap: installing ? null : () => _tap(context, ref, backend),
      // Its own page without choosing it.
      onSettings: installing ? null : () => _open(context, AgentSettingsPage.route(backend.id)),
    );
  }

  Widget _row(
    BuildContext context, {
    required Widget leading,
    required String title,
    String? subtitle,
    (StatusTone, String)? status,
    required bool selected,
    VoidCallback? onTap,
    VoidCallback? onSettings,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final check = selected ? Icon(AppIcons.selected, size: 20, color: scheme.primary) : const SizedBox(width: 20);
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      onLongPressHint: onSettings == null ? null : context.l10n.agentSettingsTitle,
      child: SettingsTile(
        leading: leading,
        title: title,
        subtitle: subtitle,
        onTap: onTap,
        onLongPress: onSettings,
        value: status == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedStatusDot(tone: status.$1, size: 7),
                  const SizedBox(width: 6),
                  Text(status.$2),
                ],
              ),
        trailing: check,
      ),
    );
  }

  /// Leaves the sheet for a page.
  void _open(BuildContext context, Route<void> route) {
    final navigator = Navigator.of(context);
    navigator.pop();
    unawaited(navigator.push(route));
  }

  Future<void> _choose(BuildContext context, WidgetRef ref, String? backend) async {
    final navigator = Navigator.of(context);
    await ref.read(agentBackendChoiceProvider.notifier).select(backend);
    if (navigator.mounted) navigator.pop();
  }

  Future<void> _tap(BuildContext context, WidgetRef ref, AgentBackendInfo backend) async {
    if (backend.isChecking) return _open(context, AgentSettingsPage.route(backend.id));
    if (backend.stale) {
      if (agentBackendCanInstall(backend)) return installAgentWithNotice(context, ref, backend);
      return _open(context, AgentSettingsPage.route(backend.id));
    }
    if (backend.isBroken) return _open(context, AgentSettingsPage.route(backend.id));
    if (!backend.installed && backend.installVersion != null) return installAgentWithNotice(context, ref, backend);
    // How to get it, on its own page.
    if (!backend.installed) return _open(context, AgentSettingsPage.route(backend.id));
    // Signing in first; the page chooses it once it can run, or on 「仍然使用」.
    if (backend.signInMissing) return _open(context, AgentSignInPage.route(backend.id, choose: true));
    await _choose(context, ref, backend.id);
  }
}
