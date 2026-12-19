// Root 权限: what unlocked this phone's Root, whether the root manager has
// granted it, how plugin requests are confirmed, and the way out (end every
// Root process). Reachable only from a `host-root` plugin's tap: with no such
// plugin enabled nothing in the app leads here.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/root_state.dart';
import '../common/app_sheet.dart';
import '../common/list_page_row.dart';
import '../common/risk_notice.dart';
import '../common/sheet_title_bar.dart';
import '../terminal/terminal_open.dart';
import '../theme/app_icons.dart';

Future<void> showRootSettingsSheet(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const RootSettingsSheet());

String rootErrorText(L10n l10n, String code) => switch (code) {
  'denied' => l10n.rootTerminalDenied,
  'rootPluginRequired' || 'safeMode' || 'runtimeMaintenance' => l10n.rootTerminalRevokedTitle,
  _ => l10n.rootSettingsFailed(code),
};

/// Runs a native Root action and shows what came of it; the answer's status
/// replaces the shown one. Everything it needs is read before the call.
Future<bool> _runRootAction(
  BuildContext context,
  WidgetRef ref,
  Future<RootActionResult> Function(RootChannel channel) action, {
  String? done,
}) async {
  final channel = ref.read(rootChannelProvider);
  final root = ref.read(localRootStateProvider.notifier);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final l10n = context.l10n;
  final result = await action(channel);
  if (result.status case final status?) root.apply(status);
  final text = result.ok ? done : rootErrorText(l10n, result.errorCode ?? 'invalidResponse');
  if (text != null) messenger?.showSnackBar(SnackBar(content: Text(text)));
  return result.ok;
}

/// Asks the root manager for UID 0, after the high-risk notice.
Future<void> authorizeRoot(BuildContext context, WidgetRef ref) async {
  if (!ref.read(localRootUnlockedProvider)) return;
  final accepted = await confirmRisk(context, RiskNotices.rootAuthorize);
  if (!accepted || !context.mounted || !ref.read(localRootUnlockedProvider)) return;
  await _runRootAction(context, ref, (channel) => channel.authorize(), done: context.l10n.rootSettingsAuthorizedDone);
}

class RootSettingsSheet extends ConsumerStatefulWidget {
  const RootSettingsSheet({super.key});

  @override
  ConsumerState<RootSettingsSheet> createState() => _RootSettingsSheetState();
}

class _RootSettingsSheetState extends ConsumerState<RootSettingsSheet> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  /// Reads live PTY count, bridge listening state and timed-session expiry on open.
  Future<void> _refresh() async {
    final status = await ref.read(rootChannelProvider).status();
    if (mounted && status != null) ref.read(localRootStateProvider.notifier).apply(status);
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setPolicy(RootApprovalPolicy next) => _run(() async {
    if (next != RootApprovalPolicy.askEveryTime && !await confirmRisk(context, RiskNotices.rootPolicyLoosen)) return;
    if (!mounted) return;
    await _runRootAction(context, ref, (channel) => channel.setPolicy(next));
  });

  Future<void> _setBridge(bool enabled) => _run(() async {
    if (enabled && !await confirmRisk(context, RiskNotices.rootAuthorize)) return;
    if (!mounted) return;
    await _runRootAction(context, ref, (channel) => channel.setBridgeEnabled(enabled));
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final status = ref.watch(localRootStateProvider);
    final unlocked = ref.watch(localRootUnlockedProvider);
    final children = <Widget>[SheetTitleBar(l10n.rootSettingsTitle)];
    if (!unlocked || status == null) {
      children.add(
        Padding(
          key: const ValueKey('root-settings-locked'),
          padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 8, SheetTitleBar.inset, 32),
          child: Text(l10n.rootTerminalRevokedBody, style: Theme.of(context).textTheme.bodyLarge),
        ),
      );
    } else {
      children.addAll(_unlocked(context, l10n, status));
    }
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          children.first,
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children.skip(1).toList()),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _unlocked(BuildContext context, L10n l10n, RootGateStatus status) {
    const gap = EdgeInsets.fromLTRB(16, 12, 16, 0);
    final until = status.sessionExpiresAt;
    String policyTitle(RootApprovalPolicy policy) => switch (policy) {
      RootApprovalPolicy.askEveryTime => l10n.rootPolicyAskEveryTime,
      RootApprovalPolicy.askForWrites => l10n.rootPolicyAskForWrites,
      RootApprovalPolicy.timedSession => l10n.rootPolicyTimedSession,
    };
    return [
      ListPageCard(
        margin: gap,
        children: [
          ListPageRow(
            key: const ValueKey('root-settings-providers'),
            icon: AppIcons.plugin,
            title: l10n.rootSettingsProviders,
            subtitle: status.providers.join(' · '),
            subtitleMaxLines: 3,
          ),
          ListPageRow(
            key: const ValueKey('root-settings-authorized'),
            icon: status.authorized ? AppIcons.lockActive : AppIcons.lock,
            title: l10n.rootSettingsAuthorized,
            value: status.authorized ? l10n.rootSettingsAuthorizedYes : l10n.rootSettingsAuthorizedNo,
            onTap: status.authorized || _busy ? null : () => unawaited(_run(() => authorizeRoot(context, ref))),
          ),
          ListPageRow(
            key: const ValueKey('root-settings-pty'),
            icon: AppIcons.terminal,
            title: l10n.rootSettingsActivePty,
            value: '${status.activePtyCount}',
          ),
        ],
      ),
      ListPageCard(
        margin: gap,
        title: l10n.rootSettingsPolicy,
        children: [
          for (final policy in RootApprovalPolicy.values)
            Semantics(
              selected: status.policy == policy,
              inMutuallyExclusiveGroup: true,
              child: ListPageRow(
                key: ValueKey('root-policy-${policy.name}'),
                leading: Icon(status.policy == policy ? AppIcons.radioOn : AppIcons.radioOff),
                title: policyTitle(policy),
                titleMaxLines: 2,
                subtitle: policy == RootApprovalPolicy.timedSession && status.policy == policy && until != null
                    ? l10n.rootPolicyTimedSessionUntil(TimeOfDay.fromDateTime(until).format(context))
                    : null,
                onTap: _busy || status.policy == policy ? null : () => unawaited(_setPolicy(policy)),
              ),
            ),
        ],
      ),
      ListPageCard(
        margin: gap,
        children: [
          ListPageRow(
            title: l10n.rootSettingsBridge,
            titleMaxLines: 2,
            subtitle: l10n.rootSettingsBridgeHint,
            subtitleMaxLines: 4,
            trailing: Switch(
              key: const ValueKey('root-settings-bridge'),
              value: status.bridgeEnabled,
              onChanged: feelToggle(_busy ? null : (value) => unawaited(_setBridge(value))),
            ),
          ),
        ],
      ),
      ListPageCard(
        margin: gap,
        children: [
          ListPageRow(
            key: const ValueKey('root-settings-terminal'),
            icon: AppIcons.terminal,
            title: l10n.rootSettingsOpenTerminal,
            onTap: () => unawaited(openRootTerminal(context, ref)),
          ),
          ListPageRow(
            key: const ValueKey('root-settings-revoke'),
            icon: AppIcons.stop,
            title: l10n.rootSettingsRevokeAll,
            danger: true,
            chevron: false,
            onTap: _busy
                ? null
                : () => unawaited(
                    _run(() => _runRootAction(context, ref, (channel) => channel.revokeAll(), done: l10n.rootSettingsRevoked)),
                  ),
          ),
        ],
      ),
    ];
  }
}
