// 「历史会话」: the external agent's saved sessions on this Host, in every
// folder; a pick opens it in the chat. The drawer's list (its kept copy at
// once, the Host's behind it), newest first.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../common/app_sheet.dart';
import '../../common/empty_view.dart';
import '../../common/sheet_title_bar.dart';
import '../../common/status_dot.dart';
import '../../settings/settings_widgets.dart' show SettingsTile;
import '../../shell/drawer/agent_session_list.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

/// The history of the agent on screen, [label] its name. [onPicked] runs once a
/// session is picked and the sheet has closed.
Future<void> showAgentHistorySheet(BuildContext context, {required String label, VoidCallback? onPicked}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(activeAgentBackendProvider) == null) return;
  await showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (sheet) => AgentHistorySheet(
      label: label,
      onPick: (summary) {
        Navigator.of(sheet).pop();
        unawaited(container.read(agentChatProvider.notifier).resume(summary));
        onPicked?.call();
      },
    ),
  );
}

class AgentHistorySheet extends ConsumerStatefulWidget {
  const AgentHistorySheet({super.key, required this.label, required this.onPick});

  final String label;
  final ValueChanged<AgentSessionSummary> onPick;

  @override
  ConsumerState<AgentHistorySheet> createState() => _AgentHistorySheetState();
}

class _AgentHistorySheetState extends ConsumerState<AgentHistorySheet> {
  @override
  void initState() {
    super.initState();
    // What is kept shows at once; the Host's list comes in behind it.
    final sessions = ref.read(agentSessionsProvider(null).notifier);
    scheduleMicrotask(() {
      if (mounted) sessions.refreshIfStale();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final list = ref.watch(agentSessionsProvider(null));
    final rows = ref.watch(agentSessionRowsProvider(null));
    final Widget body;
    if (rows.isNotEmpty) {
      body = SingleChildScrollView(
        child: SheetGroup(
          margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
          children: [
            for (final row in rows)
              SettingsTile(
                key: ValueKey(row.session.id),
                title: row.session.title.isEmpty ? l10n.commonNewChat : row.session.title,
                titleMaxLines: 2,
                subtitle: switch (agentSessionDetail(row.session, path: true)) {
                  '' => null,
                  final detail => detail,
                },
                value: row.running ? const StatusDot(tone: StatusTone.busy, size: 7) : null,
                onTap: () => widget.onPick(row.session),
              ),
          ],
        ),
      );
    } else if (!list.loaded && !list.failed) {
      body = const AgentSessionSkeleton(shrinkWrap: true);
    } else if (list.failed) {
      body = Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: EmptyView(
          compact: true,
          icon: AppIcons.offline,
          title: l10n.agentBackendHistoryFailed,
          actionLabel: l10n.commonRetry,
          onAction: () => unawaited(ref.read(agentSessionsProvider(null).notifier).refresh()),
        ),
      );
    } else {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
        child: Text(
          l10n.agentBackendHistoryEmpty,
          textAlign: TextAlign.center,
          style: TextStyle(color: colors.textTertiary),
        ),
      );
    }
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.agentBackendHistoryTitle(widget.label)),
            Flexible(child: body),
          ],
        ),
      ),
    );
  }
}
