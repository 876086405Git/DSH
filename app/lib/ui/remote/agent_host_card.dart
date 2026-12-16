// 电脑上的 Agent 服务: the host that runs this computer's agents, apart from
// DSH (docs/design/agent-host.md). Off, it is one switch; on, what the user
// may decide about it.
//
// ```
//     电脑上的 Agent 服务
//   ╭ 在这台电脑上运行 Agent                          (●) ╮
//   │ 运行中 · 2.0.0                                      │
//   │ 开机自动启动                                    (○) │
//   │ 自动更新                                        (●) │
//   ╰ 从电脑上移除                                        ╯
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../remote/ssh/agent_host_link.dart';
import '../../state/agent_host_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/hosts_state.dart';
import '../common/app_dialog.dart';
import '../common/list_page_row.dart';
import '../theme/theme.dart';

String _failureText(L10n l10n, Object error) => switch (error) {
  AgentHostException(kind: AgentHostFailure.noNode) => l10n.agentHostNoNode,
  AgentHostException(kind: AgentHostFailure.oldNode, :final detail) => l10n.agentHostOldNode(detail ?? ''),
  AgentHostException(kind: AgentHostFailure.noShell) => l10n.agentHostNoShell,
  _ => l10n.agentHostFailed,
};

/// The last line the computer printed, where it says more than [_failureText].
String? _failureDetail(Object error) => switch (error) {
  AgentHostException(kind: AgentHostFailure.failed || AgentHostFailure.noShell, :final detail?) when detail.isNotEmpty =>
    detail,
  _ => null,
};

class AgentHostCard extends ConsumerStatefulWidget {
  const AgentHostCard({super.key, required this.host});

  final HostRef host;

  @override
  ConsumerState<AgentHostCard> createState() => _AgentHostCardState();
}

class _AgentHostCardState extends ConsumerState<AgentHostCard> {
  Timer? _poll;

  AgentHostController get _controller => ref.read(agentHostProvider(widget.host).notifier);

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) _controller.refresh();
    });
    // An update changes over on its own time.
    _poll = Timer.periodic(const Duration(seconds: 10), (_) {
      if (ref.read(agentHostProvider(widget.host)).service?.updating ?? false) _controller.refresh();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<bool> _confirm({required String title, required String body, required String action}) async =>
      await showAppDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(dialog.l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  Future<void> _setOn(bool on) async {
    final l10n = context.l10n;
    if (!on) {
      final live = ref.read(agentLiveProvider).value ?? const [];
      if (live.any((s) => s.status != 'idle') &&
          !await _confirm(title: l10n.agentHostStopTitle, body: l10n.agentHostStopBody, action: l10n.agentHostStopAction)) {
        return;
      }
    }
    if (!mounted) return;
    Feel.tick();
    await _controller.setOn(on);
  }

  Future<void> _setAutostart(bool on) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    Feel.tick();
    final failure = await _controller.setAutostart(on);
    if (failure == null) return;
    final reason = failure is DshHttpException ? failure.message : '$failure';
    messenger?.showSnackBar(SnackBar(content: Text(l10n.agentHostChangeFailed(reason))));
  }

  Future<void> _remove() async {
    final l10n = context.l10n;
    if (await _confirm(title: l10n.agentHostRemoveTitle, body: l10n.agentHostRemoveBody, action: l10n.agentHostRemoveAction) &&
        mounted) {
      await _controller.remove();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final view = ref.watch(agentHostProvider(widget.host));
    if (!view.supported) return const SizedBox.shrink();
    final service = view.service, installed = view.installed;
    final busy = view.work != null;
    // "2.0.0" of "2.0.0+12161200".
    final version = installed?.id.split('+').first ?? '';
    final (status, failed) = switch (view) {
      AgentHostView(work: AgentHostWork.installing) => (l10n.agentHostInstalling, false),
      AgentHostView(work: AgentHostWork.starting) => (l10n.agentHostStarting, false),
      AgentHostView(work: AgentHostWork.stopping) => (l10n.agentHostStopping, false),
      AgentHostView(work: AgentHostWork.removing) => (l10n.agentHostRemoving, false),
      AgentHostView(:final error?) => (_failureText(l10n, error), true),
      _ when !view.on || service == null => (l10n.agentHostUseHint, false),
      _ when service.updating => (l10n.agentHostUpdating, false),
      _ when installed?.failed != null => (l10n.agentHostRolledBack(version), false),
      _ => (l10n.agentHostRunning(version), false),
    };
    final detail = view.error == null ? null : _failureDetail(view.error!);
    return Padding(
      padding: EdgeInsets.only(top: view.on && service != null ? 24 : 0),
      child: ListPageCard(
        title: view.on && service != null ? l10n.agentHostTitle : null,
        children: [
          ListPageRow(
            title: l10n.agentHostUse,
            subtitle: detail == null ? status : '$status\n$detail',
            subtitleMaxLines: detail == null ? 3 : 8,
            subtitleColor: failed ? DshColors.of(context).danger : null,
            trailing: Switch(value: view.on, onChanged: busy ? null : _setOn),
            onTap: busy ? null : () => _setOn(!view.on),
          ),
          if (view.on && view.error != null && !busy)
            ListPageRow(title: l10n.commonRetry, chevron: false, onTap: () => _controller.setOn(true)),
          if (view.on && service != null) ...[
            ListPageRow(
              title: l10n.agentHostAutostart,
              subtitle: !service.autostartSupported
                  ? l10n.agentHostAutostartUnsupported
                  : service.autostartNeedsLogin
                  ? l10n.agentHostAutostartLogin
                  : l10n.agentHostAutostartHint,
              subtitleMaxLines: 2,
              trailing: Switch(
                value: service.autostart,
                onChanged: busy || !service.autostartSupported ? null : _setAutostart,
              ),
              onTap: busy || !service.autostartSupported ? null : () => _setAutostart(!service.autostart),
            ),
            ListPageRow(
              title: l10n.agentHostAutoUpdate,
              subtitle: l10n.agentHostAutoUpdateHint,
              subtitleMaxLines: 2,
              trailing: Switch(value: view.autoUpdate, onChanged: busy ? null : _controller.setAutoUpdate),
              onTap: busy ? null : () => _controller.setAutoUpdate(!view.autoUpdate),
            ),
            if (view.updateReady)
              ListPageRow(title: l10n.agentSettingsUpdate, onTap: busy ? null : _controller.update, chevron: false),
          ],
          if (installed != null && !busy)
            ListPageRow(title: l10n.agentHostRemove, danger: true, chevron: false, onTap: _remove),
        ],
      ),
    );
  }
}
