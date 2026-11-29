// 信息: the conversation at a glance. Its title and figures, then a card for each
// thing it has going (progress, background jobs, subagents, the context window,
// changed files) and the settings it runs with. A card shows only once there is
// something in it; its title opens the matching tab of 对话详情.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../plugins/native/native_state.dart';
import '../../state/agents_state.dart' show subagentLineageProvider, subagentParentProvider;
import '../../state/chat_state.dart';
import '../../state/connection_state.dart';
import '../../state/features_state.dart';
import '../../state/header_schedule_state.dart';
import '../../state/models_state.dart';
import '../../state/session_detail_state.dart';
import '../../state/session_modes.dart';
import '../../state/session_search.dart' show folderLabel;
import '../../state/sessions_state.dart';
import '../../state/usage_state.dart';
import '../agents/agent_widgets.dart';
import '../chat/diff_page.dart';
import '../chat/header_schedule.dart' show showHeaderSchedules;
import '../chat/header_schedule_format.dart' show scheduleStamp;
import '../chat/model_sheet.dart';
import '../chat/turn_summary.dart' show sessionChangesOf;
import '../chat/usage_sheet.dart';
import '../chat/widgets/change_card.dart' show DiffCounts;
import '../chat/widgets/plus_panel.dart' show showPermissionSheet;
import '../common/app_sheet.dart' show groupTitleStyle;
import '../common/list_page_row.dart';
import '../features/feature_format.dart' show permissionName;
import '../features/jobs_page.dart' show JobRow, openJobOutput;
import '../plugins/native/native_taps.dart' show runNativeAction;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'session_detail_page.dart';

/// How many rows a card lists before 「还有 N 个」.
const _rows = 3;

class ConversationOverview extends ConsumerWidget {
  const ConversationOverview({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final summary = ref.watch(
      sessionsProvider.select((s) => s.value?.where((session) => session.sessionId == sessionId).firstOrNull),
    );
    // The list knows the title before the conversation has loaded.
    final title = [
      ref.watch(chatProvider(sessionId).select((s) => s.title)),
      summary?.title,
    ].map((t) => t?.trim()).firstWhere((t) => t?.isNotEmpty ?? false, orElse: () => null);
    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Text(
            title ?? l10n.commonNewChat,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium,
          ),
        ),
        SessionHero(sessionId: sessionId, title: null),
        _Progress(sessionId: sessionId),
        _Jobs(sessionId: sessionId),
        _Subagents(sessionId: sessionId),
        _Context(sessionId: sessionId),
        _Changes(sessionId: sessionId),
        _ThisChat(sessionId: sessionId, cwd: summary?.cwd),
      ],
    );
  }
}

void _openTab(BuildContext context, String sessionId, SessionTab tab) =>
    SessionDetailPage.open(context, sessionId, tab: tab);

/// A card with a small title over it; the title row leads to the full tab.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.summary, this.onMore});

  final String title;

  /// A word or a figure at the title row's end.
  final Widget? summary;
  final VoidCallback? onMore;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final head = Row(
      children: [
        Expanded(
          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: groupTitleStyle(context)),
        ),
        if (summary case final summary?)
          DefaultTextStyle.merge(
            maxLines: 1,
            style: AppType.tabular(Theme.of(context).textTheme.bodySmall!.copyWith(color: dsh.textTertiary)),
            child: summary,
          ),
        if (onMore != null) Icon(AppIcons.disclosure, size: 16, color: dsh.textTertiary),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            header: true,
            button: onMore != null,
            child: InkWell(
              onTap: onMore,
              customBorder: Squircle.border(AppShape.sm),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 36),
                child: Padding(padding: const EdgeInsets.fromLTRB(8, 4, 6, 4), child: head),
              ),
            ),
          ),
          const SizedBox(height: 2),
          GlassSurface(
            tier: GlassTier.card,
            borderRadius: AppShape.radiusLg,
            child: Material(
              type: MaterialType.transparency,
              clipBehavior: Clip.antiAlias,
              shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusLg),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: children,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 「还有 N 个」 at a card's foot, to the full tab.
class _More extends StatelessWidget {
  const _More({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            ListPageRow.horizontal + ListPageRow.glyphSlot + ListPageRow.gap,
            8,
            ListPageRow.trailingPad,
            8,
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.primary)),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 进度: the goal, plan mode, and what is left on the to-do list.

class _Progress extends ConsumerWidget {
  const _Progress({required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final panels = ref.watch(sessionPanelsProvider(sessionId));
    final logged = ref.watch(chatProvider(sessionId).select((s) => s.todos));
    final todos = panels.todos ?? logged ?? const <TodoItem>[];
    final goal = panels.goal;
    if (goal == null && todos.isEmpty && !panels.planActive) return const SizedBox.shrink();
    final done = todos.where((t) => t.status == 'completed').length;
    final open = [...todos.where((t) => t.status != 'completed')];
    void more() => _openTab(context, sessionId, SessionTab.progress);
    return _Section(
      title: l10n.hubTabProgress,
      onMore: more,
      children: [
        if (goal != null)
          ListPageRow(
            icon: goalIcon(goal),
            iconColor: goalColor(context, goal),
            title: goal.objective,
            titleMaxLines: 2,
            subtitle: '${goalState(goal)} · ${goalRounds(goal)}',
            onTap: more,
            chevron: false,
          ),
        if (panels.planActive)
          ListPageRow(icon: AppIcons.planMode, iconColor: colors.primary, title: l10n.hubSessionPlanMode),
        if (todos.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(ListPageRow.horizontal, 12, ListPageRow.horizontal, 8),
            child: Row(
              children: [
                Text(l10n.hubSessionTodos, style: theme.textTheme.bodyMedium),
                const SizedBox(width: 12),
                Expanded(
                  child: UsageBar(
                    fraction: done / todos.length,
                    color: done == todos.length ? dsh.success : colors.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '$done/${todos.length}',
                  style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.onSurfaceVariant)),
                ),
              ],
            ),
          ),
          for (final todo in open.take(_rows))
            ListPageRow(
              icon: todo.status == 'in_progress' ? AppIcons.inProgress : AppIcons.pending,
              iconColor: todo.status == 'in_progress' ? colors.primary : dsh.textTertiary,
              title: todo.content,
              titleMaxLines: 2,
            ),
          if (open.length > _rows) _More(label: l10n.shellPanelTodosLeft(open.length - _rows), onTap: more),
        ],
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 后台任务: dev servers, watchers — what keeps running after the turn ends.

class _Jobs extends ConsumerWidget {
  const _Jobs({required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final jobs = ref.watch(jobsProvider(sessionId)).value ?? const <JobInfo>[];
    if (jobs.isEmpty) return const SizedBox.shrink();
    final live = jobs.where((job) => job.live).length;
    void more() => _openTab(context, sessionId, SessionTab.jobs);
    return _Section(
      title: l10n.featuresJobs,
      summary: live > 0 ? Text(l10n.botsRunningCount(live)) : null,
      onMore: more,
      children: [
        for (final job in jobs.take(_rows))
          JobRow(
            key: ValueKey('overview-job|${job.id}'),
            job: job,
            onTap: () => openJobOutput(context, sessionId, job),
          ),
        if (jobs.length > _rows) _More(label: l10n.shellPanelMore(jobs.length - _rows), onTap: more),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 子代理: who this conversation sent out, and how each is doing.

class _Subagents extends ConsumerWidget {
  const _Subagents({required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final nodes = ref.watch(subagentLineageProvider(sessionId));
    if (nodes.isEmpty) return const SizedBox.shrink();
    void more() => _openTab(context, sessionId, SessionTab.subagents);
    return _Section(
      title: l10n.hubTabSubagents,
      summary: Text(lineageSubtitle(nodes) ?? lineageTitle(nodes)),
      onMore: more,
      children: [
        for (final node in nodes.take(_rows)) SubagentRow(node: node, onOpen: (_) => more()),
        if (nodes.length > _rows) _More(label: l10n.shellPanelMore(nodes.length - _rows), onTap: more),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 上下文: how full the window is, and how much of the input the cache served.

class _Context extends ConsumerWidget {
  const _Context({required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final usage = ref.watch(sessionUsageProvider(sessionId));
    final fraction = usage.contextFraction;
    final window = usage.contextWindow;
    final small = theme.textTheme.bodySmall!;
    void more() => _openTab(context, sessionId, SessionTab.context);
    final facts = [
      usage.projectedTokens != null ? l10n.activityUsageProjected : l10n.activityUsageLastRequest,
      if (usage.cacheHitRate case final rate?) l10n.hubSessionCacheHit(formatPercent(rate)),
    ];
    return _Section(
      title: l10n.hubTabContext,
      onMore: more,
      children: [
        InkWell(
          key: const ValueKey('overview-context'),
          onTap: more,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: fraction == null || window == null
                ? Text(
                    usage.hasTokens ? l10n.activityUsageWaiting : l10n.activityUsageAfterMessage,
                    style: theme.textTheme.bodyMedium?.copyWith(color: dsh.textTertiary),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          UsageFigure(
                            formatPercent(fraction),
                            style: theme.textTheme.titleLarge!.copyWith(fontWeight: FontWeight.w500, height: 1.2),
                            color: fraction >= 0.6 ? contextTone(context, fraction) : colors.onSurface,
                          ),
                          const Spacer(),
                          Text(
                            '${formatTokens(usage.contextTokens ?? 0)} / ${formatTokens(window)}',
                            style: AppType.tabular(small.copyWith(color: colors.onSurfaceVariant)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      UsageBar(fraction: fraction, color: contextTone(context, fraction)),
                      const SizedBox(height: 8),
                      Text(
                        fraction > 0.85 ? l10n.activityUsageContextFull : facts.join(' · '),
                        style: AppType.tabular(small.copyWith(color: fraction > 0.85 ? dsh.warning : dsh.textTertiary)),
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 改动: the files the conversation changed, the most recent first.

class _Changes extends ConsumerWidget {
  const _Changes({required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final files = sessionChangesOf(watchToolItems(ref, sessionId));
    if (files.isEmpty) return const SizedBox.shrink();
    void more() => _openTab(context, sessionId, SessionTab.changes);
    return _Section(
      title: l10n.hubTabChanges,
      summary: DiffCounts(
        added: files.fold(0, (sum, f) => sum + f.added),
        removed: files.fold(0, (sum, f) => sum + f.removed),
      ),
      onMore: more,
      children: [
        for (final (i, file) in files.take(_rows).indexed)
          ListPageRow(
            icon: file.created ? AppIcons.fileNew : AppIcons.document,
            iconColor: file.created ? dsh.success : null,
            title: file.fileName,
            subtitle: file.directory.isEmpty ? null : file.directory,
            trailing: DiffCounts(added: file.added, removed: file.removed),
            chevron: true,
            onTap: () =>
                Navigator.of(context).push(ChangeDiffPage.route(files, initialIndex: i, title: l10n.hubSessionChanges)),
          ),
        if (files.length > _rows) _More(label: l10n.shellPanelMore(files.length - _rows), onTap: more),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 本对话: where it runs, with which model and permissions, what is scheduled for
// it, and what plugins can do to it.

class _ThisChat extends ConsumerWidget {
  const _ThisChat({required this.sessionId, required this.cwd});

  final String sessionId;
  final String? cwd;

  void _pickModel(BuildContext context, WidgetRef ref, ModelSelection? current) {
    // Picked for this conversation on this connection, or for neither.
    final scope = ref.read(modelSelectionScopeProvider);
    final client = ref.read(activeConnectionProvider).value?.client;
    showModelSheet(
      context,
      current: current,
      onSelected: (selection) {
        if (!identical(ref.read(modelSelectionScopeProvider), scope) ||
            !identical(ref.read(activeConnectionProvider).value?.client, client) ||
            ref.read(currentSessionProvider) != sessionId ||
            // The list can learn what kind of subagent this is while the sheet is open.
            ref.read(subagentParentProvider(sessionId))?.address.mode == SubagentMode.oneShot) {
          return;
        }
        ref.read(chatProvider(sessionId).notifier).setModel(selection);
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // A one-shot subagent takes no messages, nor another model or permissions.
    final readOnly = ref.watch(
      subagentParentProvider(sessionId).select((p) => p?.address.mode == SubagentMode.oneShot),
    );
    final model = ref.watch(chatProvider(sessionId).select((s) => s.model));
    final catalog = ref.watch(currentModelCatalogProvider);
    final effective = model ?? catalog?.defaultSelection;
    final effort = effective?.reasoningEffort;
    final preset = ref.watch(sessionModesProvider(sessionId).select((m) => m.preset));
    final host = ref.watch(activeConnectionProvider.select((c) => c.value?.label));
    final workspace = folderLabel(cwd);
    final schedules = ref.watch(sessionSchedulesProvider(sessionId)).value ?? const <ScheduleTask>[];
    final next = schedules.firstOrNull?.scheduledAt;
    return _Section(
      title: l10n.nearbyThisChat,
      children: [
        if (workspace != null)
          ListPageRow(
            key: const ValueKey('overview-workspace'),
            icon: AppIcons.workspace,
            title: l10n.shellPanelWorkspace,
            value: workspace,
            onTap: () => _openTab(context, sessionId, SessionTab.files),
          ),
        ListPageRow(
          key: const ValueKey('overview-model'),
          icon: AppIcons.model,
          title: l10n.shellPanelModel,
          value: [modelShortName(effective, catalog), if (effort != null) effortLabel(effort)].join(' · '),
          onTap: readOnly ? null : () => _pickModel(context, ref, effective),
        ),
        if (preset != null)
          ListPageRow(
            key: const ValueKey('overview-permission'),
            icon: AppIcons.permissions,
            title: l10n.featuresPermissions,
            value: permissionName(preset),
            onTap: readOnly ? null : () => showPermissionSheet(context, sessionId),
          ),
        ListPageRow(icon: AppIcons.remoteHosts, title: l10n.shellPanelHost, value: host ?? l10n.commonThisPhone),
        if (schedules.isNotEmpty)
          ListPageRow(
            key: const ValueKey('overview-schedules'),
            icon: AppIcons.automation,
            title: l10n.catalogSchedules,
            value: next == null
                ? '${schedules.length}'
                : l10n.viewScheduleNext(scheduleStamp(next, ref.read(scheduleClockProvider)())),
            onTap: () => showHeaderSchedules(context, sessionId: sessionId, tasks: schedules),
          ),
        // What plugins can do to this conversation, each signed with whose it is.
        for (final action in ref.watch(nativeSessionActionsProvider))
          ListPageRow(
            key: ValueKey('overview-action|${action.package}|${action.id}'),
            icon: action.icon ?? AppIcons.plugin,
            title: action.label,
            value: ref.watch(nativePluginTitleProvider(action.package)),
            onTap: () => runNativeAction(context, ref, action, scope: DshGoScope(sessionId: sessionId)),
          ),
      ],
    );
  }
}
