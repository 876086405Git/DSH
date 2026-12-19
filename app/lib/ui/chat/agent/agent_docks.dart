// The strips above an external agent's composer: the todo list, Codex's goal,
// background tasks, a compaction under way, a usage-limit warning and the run
// strip, as cards of DSH's deck (dock_stack.dart); above them, the messages
// waiting for the running turn. Same make-up as DSH's dock (dock_pill.dart).

import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../common/app_dialog.dart';
import '../../common/app_sheet.dart';
import '../../common/expand_reveal.dart';
import '../../common/overscroll_forwarder.dart';
import '../../common/sheet_title_bar.dart';
import '../../common/smooth_size.dart';
import '../../common/status_chip.dart' show AnimatedStatusDot;
import '../../common/status_dot.dart';
import '../../features/feature_format.dart' show formatWhen;
import '../../plugins/native/native_dock_slot.dart';
import '../../providers/provider_widgets.dart' show FormSmallButton;
import '../../settings/settings_widgets.dart' show settingsTitleStyle;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../dock/dock_pill.dart';
import '../dock/dock_stack.dart';
import '../dock/goal_bar.dart' show goalHeadline;
import '../dock/goal_sheet.dart' show showGoalEditor;
import '../dock/todo_bar.dart';
import '../render/ansi_text.dart' show AnsiText;
import '../run_info.dart' show formatClock, formatSpan;
import '../usage_sheet.dart' show formatPercent, formatTokens;
import '../widgets/live_clock.dart';
import 'agent_usage_sheet.dart';

/// A task's name: the first line of its description, else its command.
String _taskName(AgentTask task) {
  final description = goalHeadline(task.description);
  return description.isNotEmpty ? description : task.command ?? task.kind;
}

/// The strips above an external agent's composer, top to bottom, as DSH's
/// deck ([DockStack]: folded into the front card's row or spread, swiped):
///
/// ```
/// ( ☑  正在：跑测试                              3/5 )
/// ( ⚑  目标  把登录迁到新接口…                受阻  ˄ )
/// ( ●  2 个后台任务运行中 · npm run dev            ⋯ )
/// ( ●  正在压缩上下文…                              )
/// ( ⚠  5 小时额度已用 86% · 重置于 今天 18:00       › )
/// ( 🐋 跑  flutter test                     0:19 )  [accessory]
/// ```
///
/// Each strip grows in and folds away in its own slot ([DockSlot]); with
/// nothing to show the deck is zero high. Keep it mounted: a strip only
/// animates in a slot that was already there.
class AgentDocks extends ConsumerWidget {
  const AgentDocks({super.key, required this.view, required this.strip, this.accessory});

  final AgentChatView view;

  /// The run strip: the deck's lowest card.
  final Widget strip;

  /// Right of the front card, as high as it (the mode beside the run strip).
  final Widget? accessory;

  /// A usage window this full warns above the composer.
  static const limitWarning = 0.8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transcript = view.transcript;
    // Running ones, and those that ended since the last turn began.
    final since = view.turns.lastOrNull?.start;
    final tasks = [
      for (final task in transcript.tasks)
        if (task.background && (task.live || (since != null && !(task.ended?.isBefore(since) ?? true)))) task,
    ];
    AgentRateWindow? limit;
    for (final window in transcript.rateLimits) {
      if (window.utilization >= limitWarning && window.utilization > (limit?.utilization ?? 0)) limit = window;
    }
    final goal = transcript.goal;
    final todos = TodoDockSummary.of([
      for (final todo in transcript.todos) TodoItem(todo.content, todo.status),
    ], running: view.running);
    final extSessionId = view.sessionId == null || view.sessionId!.isEmpty
        ? null
        : 'ext:${view.backendId}:${view.sessionId}';
    return DockStack(
      cards: [
        ...nativeDockSlots(sessionId: extSessionId, backend: view.backendId),
        DockSlot(
          key: const ValueKey('todo'),
          child: todos == null ? null : TodoBar(key: ValueKey(view.session?.key), summary: todos),
        ),
        DockSlot(
          key: const ValueKey('agent-goal'),
          child: goal == null ? null : _GoalStrip(goal: goal, controls: view.capabilities.goals),
        ),
        DockSlot(
          key: const ValueKey('agent-tasks'),
          child: tasks.isEmpty ? null : _TasksStrip(tasks: tasks),
        ),
        DockSlot(
          key: const ValueKey('agent-compaction'),
          child: transcript.compacting == null ? null : const _CompactingStrip(),
        ),
        DockSlot(
          key: const ValueKey('agent-limit'),
          child: limit == null ? null : _LimitStrip(window: limit),
        ),
        strip,
      ],
      accessory: accessory,
    );
  }
}

/// The messages waiting for the running turn, above the deck:
///
/// ```
///                          ( 顺便把测试也补上 )
///                        ↳ 插话 · 下一步生效
/// ```
class AgentQueuedSlot extends ConsumerWidget {
  const AgentQueuedSlot({super.key, required this.view});

  final AgentChatView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queued = view.transcript.queued;
    return _QueuedSlot(
      child: queued.isEmpty
          ? null
          : _QueuedList(
              items: queued,
              onResend: (item) {
                Feel.tick();
                unawaited(ref.read(agentChatProvider.notifier).send(item.text, steer: item.placement == 'steer'));
              },
            ),
    );
  }
}

/// A strip's words, cross-faded when they change.
class _Fade extends StatelessWidget {
  const _Fade({required this.id, required this.child});

  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: AppMotion.of(context, AppMotion.quick),
    layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
    child: KeyedSubtree(key: ValueKey(id), child: child),
  );
}

/// 「⚑ 目标 把登录迁到新接口… 受阻 ˄」, Codex's goal in DSH's goal bar look; the
/// state word, or the token budget as a thin bar while it runs. Blocked, the
/// line says why. A tap unfolds the whole objective, the reason and the budget.
/// The goal editor, filled with the one in force; saving sets it.
Future<void> editAgentGoal(BuildContext context, WidgetRef ref) async {
  final controller = ref.read(agentChatProvider.notifier);
  final current = ref.read(agentChatProvider).transcript.goal;
  final text = await showGoalEditor(context, initial: current?.phase == 'complete' ? '' : current?.objective ?? '');
  if (text != null && text.trim().isNotEmpty) await controller.setGoal(text.trim());
}

class _GoalStrip extends ConsumerStatefulWidget {
  const _GoalStrip({required this.goal, required this.controls});

  final AgentGoal goal;

  /// The agent lets the person set, pause and clear it.
  final bool controls;

  @override
  ConsumerState<_GoalStrip> createState() => _GoalStripState();
}

class _GoalStripState extends ConsumerState<_GoalStrip> {
  var _open = false;

  void _toggle() {
    Feel.tick();
    setState(() => _open = !_open);
  }

  void _tell(Future<void> Function(AgentChatController controller) action) {
    Feel.tick();
    unawaited(action(ref.read(agentChatProvider.notifier)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final goal = widget.goal;
    final (icon, iconColor, state, stateColor) = switch (goal.phase) {
      'blocked' => (AppIcons.error, dsh.warning, l10n.chatGoalBlocked, dsh.warning),
      'paused' => (AppIcons.paused, dsh.textTertiary, l10n.commonPaused, dsh.textTertiary),
      'complete' => (AppIcons.completed, dsh.success, l10n.commonCompleted, dsh.success),
      _ => (AppIcons.goal, scheme.onSurfaceVariant, null, null),
    };
    final reason = goal.phase == 'blocked' ? goal.blocked?.trim() ?? '' : '';
    final line = goalHeadline(reason.isNotEmpty ? reason : goal.objective);
    final budget = goal.tokenBudget;
    final used = goal.tokensUsed ?? 0;
    final meta = [
      if (budget != null && budget > 0) l10n.agentControlGoalBudget(formatTokens(used), formatTokens(budget)),
      if (goal.seconds case final seconds? when seconds > 0) formatSpan(Duration(seconds: seconds)),
    ];
    final small = theme.textTheme.bodySmall!.copyWith(height: 1.45);
    final objective = goalHeadline(goal.objective);
    return GlassSurface(
      tier: GlassTier.chrome,
      borderRadius: DockMetrics.shape,
      grouped: true,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: _open,
              label: state == null ? l10n.chatGoalSemantics(objective) : l10n.chatGoalStateSemantics(objective, state),
              onTapHint: _open ? l10n.commonCollapse : l10n.commonDetails,
              excludeSemantics: true,
              child: InkWell(
                onTap: _toggle,
                customBorder: const RoundedSuperellipseBorder(borderRadius: DockMetrics.shape),
                child: DockRow(
                  leading: DockGlyph.icon(icon, color: iconColor),
                  content: _Fade(
                    id: '$line\u0000$state',
                    child: Row(
                      children: [
                        Text(l10n.chatGoal, style: DockText.title(context)),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            line,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: DockText.detail(context, color: goal.phase == 'paused' ? dsh.textTertiary : null),
                          ),
                        ),
                      ],
                    ),
                  ),
                  accessory: state != null
                      ? Text(state, style: DockText.title(context, color: stateColor))
                      : budget != null && budget > 0
                      ? DockProgressLine(fraction: used / budget)
                      : null,
                  trailing: DockGlyph(
                    child: AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: AppMotion.of(context, AppMotion.standard),
                      curve: AppMotion.std,
                      child: Icon(AppIcons.collapse, size: DockGlyph.iconSize, color: dsh.textTertiary),
                    ),
                  ),
                ),
              ),
            ),
            ExpandReveal(
              open: _open,
              duration: AppMotion.standard,
              curve: AppMotion.std,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  DockMetrics.textStart,
                  0,
                  DockMetrics.textStart,
                  DockMetrics.edge + 4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      goal.objective.trim(),
                      maxLines: 8,
                      overflow: TextOverflow.ellipsis,
                      style: small.copyWith(color: scheme.onSurface),
                    ),
                    if (reason.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(reason, style: small.copyWith(color: dsh.warning)),
                    ],
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(meta.join(' · '), style: AppType.tabular(small.copyWith(color: dsh.textTertiary))),
                    ],
                    if (widget.controls)
                      Transform.translate(
                        // The buttons' own inset lines up with the text above.
                        offset: const Offset(-8, 0),
                        child: Wrap(
                          children: [
                            FormSmallButton(
                              label: l10n.commonEdit,
                              onPressed: () => unawaited(editAgentGoal(context, ref)),
                            ),
                            if (goal.phase == 'paused' || goal.phase == 'blocked')
                              FormSmallButton(label: l10n.commonContinue, onPressed: () => _tell((c) => c.resumeGoal()))
                            else if (goal.phase != 'complete')
                              FormSmallButton(label: l10n.agentGoalPause, onPressed: () => _tell((c) => c.pauseGoal())),
                            FormSmallButton(label: l10n.commonClear, onPressed: () => _tell((c) => c.clearGoal())),
                          ],
                        ),
                      ),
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

/// 「● 2 个后台任务运行中 · npm run dev ⋯」: the dot breathes while any runs;
/// once all ended (this turn) it settles to done, or to failed if one did. A
/// tap lists them.
class _TasksStrip extends StatelessWidget {
  const _TasksStrip({required this.tasks});

  final List<AgentTask> tasks;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final live = [
      for (final task in tasks)
        if (task.live) task,
    ];
    final tone = live.isNotEmpty
        ? StatusTone.busy
        : tasks.any((t) => t.status == 'failed')
        ? StatusTone.error
        : StatusTone.ok;
    final title = live.isNotEmpty
        ? l10n.agentControlTasksRunning(live.length)
        : l10n.agentControlTasksEnded(tasks.length);
    final detail = _taskName(live.firstOrNull ?? tasks.last);
    void open() =>
        unawaited(showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const _TasksSheet()));
    return Semantics(
      button: true,
      label: '$title${l10n.viewListSeparator}$detail',
      onTap: open,
      excludeSemantics: true,
      child: GlassSurface(
        tier: GlassTier.chrome,
        borderRadius: DockMetrics.shape,
        grouped: true,
        onTap: open,
        child: DockRow(
          leading: DockGlyph(child: AnimatedStatusDot(tone: tone)),
          content: _Fade(
            id: '$title\u0000$detail',
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: title, style: DockText.title(context)),
                  TextSpan(text: ' · $detail', style: DockText.detail(context)),
                ],
              ),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          trailing: DockGlyph.icon(AppIcons.more, color: DshColors.of(context).textTertiary),
        ),
      ),
    );
  }
}

/// 「● 正在压缩上下文…」 while the backend compacts.
class _CompactingStrip extends StatelessWidget {
  const _CompactingStrip();

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: GlassSurface(
      tier: GlassTier.chrome,
      borderRadius: DockMetrics.shape,
      grouped: true,
      child: DockRow(
        leading: const DockGlyph(child: StatusDot(tone: StatusTone.busy)),
        content: Text(
          context.l10n.agentControlCompacting,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: DockText.title(context),
        ),
      ),
    ),
  );
}

/// 「⚠ 5 小时额度已用 86% · 重置于 今天 18:00 ›」 from [AgentDocks.limitWarning]
/// on; a tap opens the session sheet at its usage.
class _LimitStrip extends StatelessWidget {
  const _LimitStrip({required this.window});

  final AgentRateWindow window;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final name = agentRateWindowLabel(l10n, window.name);
    final title = window.utilization >= 1
        ? l10n.agentControlLimitReached(name)
        : l10n.agentControlLimitUsed(name, formatPercent(window.utilization));
    final reset = switch (window.resetsAt) {
      final at? => l10n.agentControlLimitResets(formatWhen(at)),
      null => null,
    };
    void open() => unawaited(showAgentUsageSheet(context));
    return Semantics(
      button: true,
      label: [title, ?reset].join(l10n.viewListSeparator),
      onTap: open,
      excludeSemantics: true,
      child: GlassSurface(
        tier: GlassTier.chrome,
        borderRadius: DockMetrics.shape,
        grouped: true,
        onTap: open,
        child: DockRow(
          leading: DockGlyph.icon(AppIcons.warning, color: dsh.warning),
          content: _Fade(
            id: '$title\u0000$reset',
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: title, style: DockText.title(context)),
                  if (reset != null) TextSpan(text: ' · $reset', style: DockText.detail(context)),
                ],
              ),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          trailing: DockGlyph.icon(AppIcons.disclosure, color: dsh.textTertiary),
        ),
      ),
    );
  }
}

/// The queued messages' place: grows in like a [DockSlot] (without the pet's
/// perch: these are bubbles, not glass), keeps the last list while it folds.
class _QueuedSlot extends StatefulWidget {
  const _QueuedSlot({this.child});

  final Widget? child;

  @override
  State<_QueuedSlot> createState() => _QueuedSlotState();
}

class _QueuedSlotState extends State<_QueuedSlot> {
  Widget? _last;

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    if (child != null) _last = child;
    final last = _last;
    if (last == null) return const SizedBox(width: double.infinity);
    return ExpandReveal(
      open: child != null,
      duration: AppMotion.standard,
      curve: AppMotion.std,
      child: Padding(
        padding: const EdgeInsets.only(bottom: DockMetrics.gap),
        child: SmoothSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          alignment: Alignment.bottomCenter,
          child: last,
        ),
      ),
    );
  }
}

class _QueuedList extends StatelessWidget {
  const _QueuedList({required this.items, required this.onResend});

  final List<AgentQueued> items;
  final ValueChanged<AgentQueued> onResend;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      for (final (index, item) in items.indexed) ...[
        if (index > 0) const SizedBox(height: 6),
        _QueuedRow(key: ValueKey(item.id), item: item, onResend: item.dropped ? () => onResend(item) : null),
      ],
    ],
  );
}

/// A message waiting for the turn, as the chat's not-yet-echoed bubble: the
/// user's bubble faded, two lines at most, and under it 「插话 · 下一步生效」
/// or 「排队中 · 本轮结束后发送」; one the backend let go reads 「未送达」 with
/// 「重发」.
class _QueuedRow extends StatelessWidget {
  const _QueuedRow({super.key, required this.item, this.onResend});

  final AgentQueued item;
  final VoidCallback? onResend;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final surfaces = DshSurfaces.of(context);
    final themeStyle = DshThemeStyle.of(context);
    final muted = DshColors.of(context).textTertiary;
    final (icon, label) = item.dropped
        ? (AppIcons.error, l10n.agentControlQueuedDropped)
        : item.placement == 'steer'
        ? (AppIcons.steer, l10n.chatSteerNextStep)
        : (AppIcons.queued, l10n.chatQueuedAfterTurn);
    final onResend = this.onResend;
    return FractionallySizedBox(
      widthFactor: 0.82,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Opacity(
            opacity: 0.72,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: surfaces.userBubble,
                shape: themeStyle.pack == null ? AppShape.bubble : themeStyle.bubbleShape(),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                child: Text(
                  item.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.chatBody(context, scale: 0.92, color: surfaces.onUserBubble),
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: onResend == null ? 4 : 0, right: onResend == null ? 8 : 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 12, color: muted),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(label, style: theme.textTheme.labelSmall?.copyWith(color: muted)),
                ),
                if (onResend != null)
                  TextButton(
                    onPressed: onResend,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tapTargetSize: MaterialTapTargetSize.padded,
                      visualDensity: VisualDensity.compact,
                      textStyle: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    child: Text(l10n.agentControlResend),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// ```
///                    ───
///   后台任务
///   ╭──────────────────────────────────────╮
///   │ ●  开发服务器                    停止 │
///   │    运行中 · 0:42                      │
///   │  ┌────────────────────────────────┐  │
///   │  │ $ npm run dev                   │  │
///   │  │   ready in 312 ms               │  │
///   │  └────────────────────────────────┘  │
///   ╰──────────────────────────────────────╯
/// ```
///
/// Running tasks first, then the ended ones, latest first.
class _TasksSheet extends ConsumerWidget {
  const _TasksSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(agentChatProvider);
    final tasks = [
      for (final task in view.transcript.tasks)
        if (task.background) task,
    ];
    final ordered = [...tasks.where((t) => t.live), ...tasks.where((t) => !t.live).toList().reversed];
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetTitleBar(context.l10n.agentControlTasks),
            for (final (index, task) in ordered.indexed) ...[
              if (index > 0) const SizedBox(height: 12),
              _TaskCard(key: ValueKey(task.id), task: task, canStop: view.capabilities.tasks),
            ],
          ],
        ),
      ),
    );
  }
}

/// One task: its state, name and time, a 「停止」 while it runs, and the end
/// of its output.
class _TaskCard extends ConsumerStatefulWidget {
  const _TaskCard({super.key, required this.task, required this.canStop});

  final AgentTask task;
  final bool canStop;

  @override
  ConsumerState<_TaskCard> createState() => _TaskCardState();
}

class _TaskCardState extends ConsumerState<_TaskCard> {
  /// The Host's copy of the output, asked for when none was streamed here.
  Future<String?>? _fetched;
  var _stopping = false;

  @override
  void initState() {
    super.initState();
    if (widget.task.output.isEmpty) _fetched = ref.read(agentChatProvider.notifier).taskOutput(widget.task.id);
  }

  Future<void> _stop() async {
    final l10n = context.l10n;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.featuresJobStopTitle),
        content: Text(_taskName(widget.task), maxLines: 4, overflow: TextOverflow.ellipsis),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DshColors.of(dialog).danger,
              foregroundColor: DshColors.of(dialog).onDanger,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.commonStop),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Feel.tick();
    setState(() => _stopping = true);
    await ref.read(agentChatProvider.notifier).stopTask(widget.task.id);
    if (mounted) setState(() => _stopping = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final task = widget.task;
    final name = _taskName(task);
    final named = goalHeadline(task.description).isNotEmpty;
    final small = theme.textTheme.bodySmall!;
    final (tone, status) = switch (task.status) {
      'running' => (StatusTone.busy, l10n.commonRunning),
      'pending' => (StatusTone.idle, l10n.agentControlTaskPending),
      'failed' => (StatusTone.error, l10n.commonFailed),
      'stopped' => (StatusTone.idle, l10n.commonStopped),
      _ => (StatusTone.ok, l10n.commonCompleted),
    };
    final statusStyle = AppType.tabular(small.copyWith(color: task.status == 'failed' ? dsh.danger : dsh.textTertiary));
    final started = task.started;
    final ended = task.ended;
    final Widget statusLine = task.live && started != null
        ? LiveElapsed(
            since: started,
            builder: (context, elapsed) =>
                Text('$status · ${formatClock(elapsed ?? Duration.zero)}', style: statusStyle),
          )
        : Text(
            [
              status,
              if (started != null && ended != null) l10n.featuresJobDuration(formatSpan(ended.difference(started))),
            ].join(' · '),
            style: statusStyle,
          );
    final command = named ? task.command : null;
    Widget well(String text, {bool loading = false}) => _OutputWell(
      command: command,
      text: text,
      note: loading || task.live ? l10n.featuresJobOutputWaiting : l10n.featuresJobOutputEmpty,
    );
    return SheetGroup(
      margin: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  AnimatedStatusDot(tone: tone),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: named
                              ? settingsTitleStyle(context)?.copyWith(color: theme.colorScheme.onSurface)
                              : AppType.monoLabel(color: theme.colorScheme.onSurface).copyWith(fontSize: 13),
                        ),
                        const SizedBox(height: 2),
                        statusLine,
                      ],
                    ),
                  ),
                  if (task.live && widget.canStop)
                    TextButton(onPressed: _stopping ? null : () => unawaited(_stop()), child: Text(l10n.commonStop)),
                ],
              ),
              if (task.error?.trim() case final error? when error.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(error, style: small.copyWith(color: dsh.danger)),
              ],
              if (task.progress?.trim() case final progress? when progress.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(progress, style: small.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
              const SizedBox(height: 10),
              if (task.output.isNotEmpty || _fetched == null)
                well(task.output)
              else
                FutureBuilder<String?>(
                  future: _fetched,
                  builder: (context, snapshot) => well(
                    task.output.isNotEmpty ? task.output : snapshot.data ?? '',
                    loading: snapshot.connectionState != ConnectionState.done,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The command and the last lines of its output in a code well, held at the
/// end like a terminal; [note] when there is no output.
class _OutputWell extends StatelessWidget {
  const _OutputWell({required this.text, required this.note, this.command});

  final String text;
  final String note;
  final String? command;

  static const _maxLines = 80;
  static const _maxHeight = 220.0;

  /// The last lines, each as a terminal leaves it (a bare CR redraws the line).
  static String _tail(String text) {
    final lines = text.trimRight().split('\n');
    return [
      for (final line in lines.skip(math.max(0, lines.length - _maxLines)))
        line.substring(line.lastIndexOf('\r', math.max(0, line.length - 2)) + 1).replaceAll('\r', ''),
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final wallpaper = DshSurfaces.maybeOf(context)?.hasWallpaper ?? false;
    final mono = AppType.monoSmall(color: dsh.codeWellFg);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: wallpaper ? dsh.codeWellBg.withValues(alpha: 0.72) : dsh.codeWellBg,
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusMd,
          side: BorderSide(color: dsh.codeWellBorder, width: 0.5),
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: _maxHeight),
        child: OverscrollForwarder(
          child: SingleChildScrollView(
            reverse: true,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (command case final command?)
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: r'$ ',
                          style: TextStyle(color: dsh.lineNumberFg),
                        ),
                        TextSpan(text: command),
                      ],
                    ),
                    style: mono,
                  ),
                if (text.trim().isNotEmpty)
                  AnsiText(text: _tail(text), style: mono)
                else
                  Text(note, style: mono.copyWith(color: dsh.textTertiary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
