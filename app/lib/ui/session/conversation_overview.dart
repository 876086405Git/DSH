// 信息: the conversation's basics first, all in view and the settable ones a tap from
// changing: the title, its figures (time, steps, changed files, output speed) and
// context use, then where and how it runs (workspace and its branch's pull request,
// model, thinking depth, permissions, plan mode, preset, host, version). Below them, a card for each thing
// it has going (progress, background jobs, subagents), only once there is one; a
// card's title opens the matching tab of 对话详情, which keeps the long lists.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../plugins/native/native_state.dart';
import '../../runtime/runtime_state.dart';
import '../../state/agents_state.dart' show selectSubagent, subagentLineageProvider, subagentParentProvider;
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
import '../chat/header_schedule.dart' show showHeaderSchedules;
import '../chat/header_schedule_format.dart' show scheduleStamp;
import '../chat/model_sheet.dart';
import '../chat/new_chat_options.dart' show presetIcon;
import '../chat/run_info.dart' show formatClock, speedFigure, tracesTokensPerSecond;
import '../chat/turn_summary.dart' show sessionChangesOf;
import '../chat/usage_sheet.dart';
import '../chat/widgets/live_clock.dart';
import '../chat/widgets/plus_panel.dart' show PlanModeRow, showPermissionSheet;
import '../common/app_sheet.dart' show groupTitleStyle;
import '../common/list_page_row.dart';
import '../common/page_hero.dart' show HeroStat;
import '../common/think_glyph.dart';
import '../features/feature_format.dart' show agentPresetName, permissionName;
import '../features/jobs_page.dart' show JobRow, openJobOutput;
import '../plugins/native/native_context_actions.dart' show NativeOverviewCards;
import '../plugins/native/native_taps.dart' show runNativeAction;
import '../shell/adaptive/adaptive_layout.dart' show DetailPresentation;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../workspace/text_prompt.dart';
import 'exec_host_sheet.dart';
import 'pull_request_panel.dart';
import 'session_detail_page.dart';

/// How many rows a card lists before 「还有 N 个」.
const panelCardRows = 3;

class ConversationOverview extends ConsumerWidget {
  const ConversationOverview({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(
      sessionsProvider.select((s) => s.value?.where((session) => session.sessionId == sessionId).firstOrNull),
    );
    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      children: [
        _Title(sessionId: sessionId, listed: summary?.title),
        _Figures(sessionId: sessionId),
        _Basics(sessionId: sessionId, cwd: summary?.cwd),
        NativeOverviewCards(sessionId: sessionId),
        _Progress(sessionId: sessionId),
        _Jobs(sessionId: sessionId),
        _Subagents(sessionId: sessionId),
      ],
    );
  }
}

/// How the side panel slides itself away, for what it opens in the window.
class ConversationPanelClose extends InheritedWidget {
  const ConversationPanelClose({super.key, required this.onClose, required super.child});

  final VoidCallback? onClose;

  static void of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ConversationPanelClose>()?.onClose?.call();

  @override
  bool updateShouldNotify(ConversationPanelClose old) => false;
}

/// Opens [tab] (null: the one last shown) of 对话详情 from the side panel. On a wide
/// window the details show beside the chat or as a sheet, under or over the panel:
/// it slides away. Over a page it stays, for back to land on.
void openConversationTab(BuildContext context, String sessionId, SessionTab? tab) {
  if (SessionDetailPage.open(context, sessionId, tab: tab) != DetailPresentation.page) {
    ConversationPanelClose.of(context);
  }
}

void _openTab(BuildContext context, String sessionId, SessionTab tab) => openConversationTab(context, sessionId, tab);

/// A card on the panel's 16 edge, rows touching, [title] (if any) small above it,
/// leading to the full tab.
class PanelCard extends StatelessWidget {
  const PanelCard({super.key, required this.children, this.title, this.summary, this.onMore});

  final String? title;

  /// A word or a figure at the title row's end.
  final Widget? summary;
  final VoidCallback? onMore;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title case final title?) ...[
            Semantics(
              header: true,
              button: onMore != null,
              child: InkWell(
                onTap: onMore,
                customBorder: Squircle.border(AppShape.sm),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 36),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: groupTitleStyle(context),
                          ),
                        ),
                        if (summary case final summary?)
                          Flexible(
                            child: DefaultTextStyle.merge(
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.tabular(
                                Theme.of(context).textTheme.bodySmall!.copyWith(color: dsh.textTertiary),
                              ),
                              child: summary,
                            ),
                          ),
                        if (onMore != null) Icon(AppIcons.disclosure, size: 16, color: dsh.textTertiary),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 2),
          ],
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
class PanelMore extends StatelessWidget {
  const PanelMore({super.key, required this.label, required this.onTap});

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
// The title (a tap renames it) and how far the conversation has come.

class _Title extends ConsumerWidget {
  const _Title({required this.sessionId, required this.listed});

  final String sessionId;

  /// The list's title, known before the conversation has loaded.
  final String? listed;

  Future<void> _rename(BuildContext context, WidgetRef ref, String current) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final sessions = ref.read(sessionsProvider.notifier);
    final next = (await showTextPrompt(
      context,
      title: l10n.shellRenameChat,
      initial: current,
      hint: l10n.shellChatTitle,
      maxLength: 80,
    ))?.trim();
    if (next == null || next.isEmpty || next == current) return;
    try {
      await sessions.rename(sessionId, next);
    } catch (_) {
      messenger?.showSnackBar(SnackBar(content: Text(l10n.shellRenameFailed)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final title = [
      ref.watch(chatProvider(sessionId).select((s) => s.title)),
      listed,
    ].map((t) => t?.trim()).firstWhere((t) => t?.isNotEmpty ?? false, orElse: () => null);
    // A one-shot subagent is named by the task it was given.
    final readOnly = ref.watch(
      subagentParentProvider(sessionId).select((p) => p?.address.mode == SubagentMode.oneShot),
    );
    final turns = ref.watch(chatProvider(sessionId).select((s) => s.turns));
    final running = turns.any((t) => t.running);
    final shown = title ?? l10n.commonNewChat;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Semantics(
        button: !readOnly,
        hint: readOnly ? null : l10n.shellRenameChat,
        child: InkWell(
          key: const ValueKey('overview-title'),
          onTap: readOnly ? null : () => unawaited(_rename(context, ref, title ?? '')),
          customBorder: Squircle.border(AppShape.md),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      child: Text(
                        shown,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    if (!readOnly)
                      Padding(
                        padding: const EdgeInsets.only(left: 6, top: 3),
                        child: Icon(AppIcons.rename, size: 16, color: dsh.textTertiary),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  turns.isEmpty
                      ? l10n.hubSessionNoTurns
                      : running
                      ? l10n.hubSessionTurnsRunning(turns.length)
                      : l10n.hubSessionTurns(turns.length),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// The figures: time, steps, changed files and output speed, then how full the
// context window is and the tokens spent. Each leads to its tab.

class _Figures extends ConsumerWidget {
  const _Figures({required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final turns = ref.watch(chatProvider(sessionId).select((s) => s.turns));
    final skew = ref.watch(chatProvider(sessionId).select((s) => s.clockSkew));
    final files = sessionChangesOf(watchToolItems(ref, sessionId)).length;
    final usage = ref.watch(sessionUsageProvider(sessionId));
    final running = turns.where((t) => t.running).lastOrNull;
    final finished = turns.fold(Duration.zero, (sum, t) => sum + (t.duration ?? Duration.zero));
    final steps = turns.fold(0, (sum, t) => sum + t.steps);
    final speed = speedFigure(tracesTokensPerSecond(turns));
    final fraction = usage.contextFraction;
    final window = usage.contextWindow;
    final small = theme.textTheme.bodySmall!;

    Widget stat(Key key, Widget figure, SessionTab tab) => Expanded(
      child: InkWell(
        key: key,
        onTap: () => _openTab(context, sessionId, tab),
        customBorder: Squircle.border(AppShape.sm),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6), child: figure),
      ),
    );

    final elapsed = HeroStat(value: formatClock(finished), label: l10n.hubSessionElapsed);
    final facts = [
      if (usage.hasTokens) l10n.shellPanelTokensUsed(formatTokens(usage.input + usage.output)),
      if (usage.cacheHitRate case final rate?) l10n.hubSessionCacheHit(formatPercent(rate)),
    ];
    final labels = [
      l10n.hubSessionElapsed,
      l10n.hubSessionSteps,
      l10n.hubSessionChangedFiles,
      l10n.hubSessionTokenSpeed,
    ];
    return PanelCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: PanelFigures(
            labels: labels,
            labelStyle: small,
            children: [
              stat(
                const ValueKey('overview-elapsed'),
                running == null
                    ? elapsed
                    : LiveElapsed(
                        since: running.start,
                        skew: skew,
                        builder: (context, live) => HeroStat(
                          value: formatClock(finished + (live ?? Duration.zero)),
                          label: l10n.hubSessionElapsed,
                        ),
                      ),
                SessionTab.trajectory,
              ),
              stat(
                const ValueKey('overview-steps'),
                HeroStat(value: '$steps', label: l10n.hubSessionSteps),
                SessionTab.trajectory,
              ),
              stat(
                const ValueKey('overview-files'),
                HeroStat(value: '$files', label: l10n.hubSessionChangedFiles),
                SessionTab.changes,
              ),
              stat(
                const ValueKey('overview-speed'),
                HeroStat(value: speed ?? '—', label: l10n.hubSessionTokenSpeed),
                SessionTab.context,
              ),
            ],
          ),
        ),
        PanelContextRow(
          fraction: fraction,
          used: usage.contextTokens,
          window: window,
          hasTokens: usage.hasTokens,
          facts: facts,
          onTap: () => _openTab(context, sessionId, SessionTab.context),
        ),
      ],
    );
  }
}

/// The figures card's 上下文 row: how full the window is, its bar, and under it the
/// tokens spent (or that it is nearly full, or still waiting for a figure).
class PanelContextRow extends StatelessWidget {
  const PanelContextRow({
    super.key,
    required this.fraction,
    required this.used,
    required this.window,
    required this.hasTokens,
    required this.facts,
    required this.onTap,
  });

  final double? fraction;
  final int? used;
  final int? window;

  /// Tokens have been counted: a missing [fraction] is on its way.
  final bool hasTokens;

  /// The line under the bar while the window has room.
  final List<String> facts;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final small = theme.textTheme.bodySmall!;
    final (fraction, window) = (this.fraction, this.window);
    return InkWell(
      key: const ValueKey('overview-context'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(l10n.hubTabContext, style: theme.textTheme.bodyMedium),
                const Spacer(),
                if (fraction != null && window != null)
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: formatPercent(fraction),
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: fraction >= 0.6 ? contextTone(context, fraction) : colors.onSurface,
                          ),
                        ),
                        TextSpan(text: '  ${formatTokens(used ?? 0)} / ${formatTokens(window)}'),
                      ],
                    ),
                    style: AppType.tabular(small.copyWith(color: colors.onSurfaceVariant)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            UsageBar(fraction: fraction ?? 0, color: contextTone(context, fraction ?? 0)),
            if (fraction == null || fraction > 0.85 || facts.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                fraction == null
                    ? (hasTokens ? l10n.activityUsageWaiting : l10n.activityUsageAfterMessage)
                    : fraction > 0.85
                    ? l10n.activityUsageContextFull
                    : facts.join(' · '),
                style: AppType.tabular(
                  small.copyWith(color: fraction != null && fraction > 0.85 ? dsh.warning : dsh.textTertiary),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Four figures in a row while the widest label fits a quarter of the card, two by
/// two when it doesn't (a narrow panel, large text, longer words).
class PanelFigures extends StatelessWidget {
  const PanelFigures({super.key, required this.labels, required this.labelStyle, required this.children});

  final List<String> labels;
  final TextStyle labelStyle;

  /// Four [Expanded] figures.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    var widest = scaler.scale(44);
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: labelStyle),
        textScaler: scaler,
        maxLines: 1,
        textDirection: Directionality.of(context),
      )..layout();
      if (painter.width > widest) widest = painter.width;
      painter.dispose();
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        // Each figure keeps 4 on either side.
        if (constraints.maxWidth / 4 - 8 >= widest) {
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: children);
        }
        return Column(
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: children.sublist(0, 2)),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: children.sublist(2)),
          ],
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// Where and how it runs: workspace, model, thinking depth, permissions, plan mode,
// preset, host and its version; what is scheduled for it, what plugins can do to it.

/// Narrow for the text size (the card is the panel less its 16 edges): a settings
/// row's value goes under its label, where both keep their words instead of squeezing.
bool panelValueUnder(BuildContext context, BoxConstraints constraints) =>
    constraints.maxWidth - 32 < MediaQuery.textScalerOf(context).scale(250);

class _Basics extends ConsumerWidget {
  const _Basics({required this.sessionId, required this.cwd});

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
    // A one-shot subagent takes no messages, nor another model or permissions.
    final readOnly = ref.watch(
      subagentParentProvider(sessionId).select((p) => p?.address.mode == SubagentMode.oneShot),
    );
    final model = ref.watch(chatProvider(sessionId).select((s) => s.model));
    final catalog = ref.watch(currentModelCatalogProvider);
    final effective = model ?? catalog?.defaultSelection;
    return LayoutBuilder(
      builder: (context, constraints) {
        final under = panelValueUnder(context, constraints);
        return _settings(context, ref, under: under, readOnly: readOnly, effective: effective, catalog: catalog);
      },
    );
  }

  Widget _settings(
    BuildContext context,
    WidgetRef ref, {
    required bool under,
    required bool readOnly,
    required ModelSelection? effective,
    required ModelCatalog? catalog,
  }) {
    final l10n = context.l10n;
    final effort = effective?.reasoningEffort;
    final modes = ref.watch(sessionModesProvider(sessionId));
    final presets = ref.watch(agentPresetsProvider).value;
    final presetId = modes.agentPreset;
    final preset = switch (presetId) {
      final id? => switch (presets?.where((p) => p.id == id).firstOrNull) {
        final known? => agentPresetName(known),
        null => id,
      },
      null => null,
    };
    final connection = ref.watch(activeConnectionProvider).value;
    final localVersion = ref.watch(localRuntimeProvider.select((r) => r.status.dshVersion));
    final version = (connection?.isLocal ?? true) ? localVersion : connection?.client.carrier.hostVersion;
    final workspace = folderLabel(cwd);
    final schedules = ref.watch(sessionSchedulesProvider(sessionId)).value ?? const <ScheduleTask>[];
    final next = schedules.firstOrNull?.scheduledAt;
    VoidCallback? pick() => readOnly ? null : () => _pickModel(context, ref, effective);
    ListPageRow setting({
      Key? key,
      IconData? icon,
      Widget? leading,
      required String title,
      required String? value,
      VoidCallback? onTap,
    }) => ListPageRow(
      key: key,
      icon: icon,
      leading: leading,
      title: title,
      value: under ? null : value,
      subtitle: under ? value : null,
      onTap: onTap,
    );
    return PanelCard(
      children: [
        if (workspace != null)
          setting(
            key: const ValueKey('overview-workspace'),
            icon: AppIcons.workspace,
            title: l10n.shellPanelWorkspace,
            value: workspace,
            onTap: () => _openTab(context, sessionId, SessionTab.files),
          ),
        // Its branch's pull request on GitHub, once there is one (or a way to see it).
        if (workspace != null) PullRequestRow(sessionId: sessionId, under: under),
        setting(
          key: const ValueKey('overview-model'),
          icon: AppIcons.model,
          title: l10n.shellPanelModel,
          value: modelShortName(effective, catalog),
          onTap: pick(),
        ),
        if (effort != null)
          setting(
            key: const ValueKey('overview-effort'),
            leading: ThinkGlyph(size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
            title: l10n.engineFieldReasoningEffort,
            value: effortLabel(effort),
            onTap: pick(),
          ),
        if (modes.preset case final permission?)
          setting(
            key: const ValueKey('overview-permission'),
            icon: AppIcons.permissions,
            title: l10n.featuresPermissions,
            value: permissionName(permission),
            onTap: readOnly ? null : () => unawaited(showPermissionSheet(context, sessionId)),
          ),
        if (!readOnly) PlanModeRow(key: const ValueKey('overview-plan'), sessionId: sessionId, icon: AppIcons.planMode),
        if (preset != null && presetId != null)
          setting(
            key: const ValueKey('overview-preset'),
            icon: presetIcon(presetId),
            title: l10n.catalogAgentPresets,
            value: preset,
          ),
        setting(
          icon: AppIcons.remoteHosts,
          title: l10n.shellPanelHost,
          value: connection?.label ?? l10n.commonThisPhone,
        ),
        ExecHostRow(sessionId: sessionId, under: under, readOnly: readOnly),
        if (version != null)
          setting(
            key: const ValueKey('overview-version'),
            icon: AppIcons.info,
            title: l10n.commonVersion,
            value: 'DSH v$version',
          ),
        if (schedules.isNotEmpty)
          setting(
            key: const ValueKey('overview-schedules'),
            icon: AppIcons.automation,
            title: l10n.catalogSchedules,
            value: next == null
                ? '${schedules.length}'
                : l10n.viewScheduleNext(scheduleStamp(next, ref.read(scheduleClockProvider)())),
            onTap: () => unawaited(showHeaderSchedules(context, sessionId: sessionId, tasks: schedules)),
          ),
        // What plugins can do to this conversation, each signed with whose it is.
        for (final action in ref.watch(nativeSessionActionsProvider))
          setting(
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

// -----------------------------------------------------------------------------
// 进度: the goal, plan mode, and what is left on the to-do list.

class _Progress extends ConsumerWidget {
  const _Progress({required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final panels = ref.watch(sessionPanelsProvider(sessionId));
    final logged = ref.watch(chatProvider(sessionId).select((s) => s.todos));
    final todos = panels.todos ?? logged ?? const <TodoItem>[];
    final goal = panels.goal;
    if (goal == null && todos.isEmpty) return const SizedBox.shrink();
    void more() => _openTab(context, sessionId, SessionTab.progress);
    return PanelCard(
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
        if (todos.isNotEmpty) ...panelTodoRows(context, todos, onMore: more),
      ],
    );
  }
}

/// The 进度 card's to-do list: 「待办 ▬▬▬ 2/5」, then the first open items and
/// 「还有 N 项待办」 ([onMore]). [todos] is not empty.
List<Widget> panelTodoRows(BuildContext context, List<TodoItem> todos, {required VoidCallback onMore}) {
  final l10n = context.l10n;
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final dsh = DshColors.of(context);
  final done = todos.where((t) => t.status == 'completed').length;
  final open = [...todos.where((t) => t.status != 'completed')];
  return [
    Padding(
      padding: const EdgeInsets.fromLTRB(ListPageRow.horizontal, 12, ListPageRow.horizontal, 8),
      child: Row(
        children: [
          Text(l10n.hubSessionTodos, style: theme.textTheme.bodyMedium),
          const SizedBox(width: 12),
          Expanded(
            child: UsageBar(fraction: done / todos.length, color: done == todos.length ? dsh.success : colors.primary),
          ),
          const SizedBox(width: 12),
          Text(
            '$done/${todos.length}',
            style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.onSurfaceVariant)),
          ),
        ],
      ),
    ),
    for (final todo in open.take(panelCardRows))
      ListPageRow(
        icon: todo.status == 'in_progress' ? AppIcons.inProgress : AppIcons.pending,
        iconColor: todo.status == 'in_progress' ? colors.primary : dsh.textTertiary,
        title: todo.content,
        titleMaxLines: 2,
      ),
    if (open.length > panelCardRows)
      PanelMore(label: l10n.shellPanelTodosLeft(open.length - panelCardRows), onTap: onMore),
  ];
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
    return PanelCard(
      title: l10n.featuresJobs,
      summary: live > 0 ? Text(l10n.botsRunningCount(live)) : null,
      onMore: more,
      children: [
        for (final job in jobs.take(panelCardRows))
          JobRow(
            key: ValueKey('overview-job|${job.id}'),
            job: job,
            onTap: () => openJobOutput(context, sessionId, job),
          ),
        if (jobs.length > panelCardRows)
          PanelMore(label: l10n.shellPanelMore(jobs.length - panelCardRows), onTap: more),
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
    return PanelCard(
      title: l10n.hubTabSubagents,
      summary: Text(lineageSubtitle(nodes) ?? lineageTitle(nodes)),
      onMore: more,
      children: [
        for (final node in nodes.take(panelCardRows))
          SubagentRow(
            node: node,
            onOpen: (node) {
              selectSubagent(ref, node.address);
              ConversationPanelClose.of(context);
            },
          ),
        if (nodes.length > panelCardRows)
          PanelMore(label: l10n.shellPanelMore(nodes.length - panelCardRows), onTap: more),
      ],
    );
  }
}
