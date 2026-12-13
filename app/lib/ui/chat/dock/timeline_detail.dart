part of 'timeline_sheet.dart';

// A task's or a report's own page inside the Timeline sheet: everything the
// Host keeps on it, live, with the way back at the top left.

/// 「12/2 20:40」, or just the time today.
String _stamp(L10n l10n, int ms) {
  final at = DateTime.fromMillisecondsSinceEpoch(ms);
  final clock = DateFormat.Hm(l10n.localeName).format(at);
  return DateUtils.isSameDay(at, DateTime.now()) ? clock : '${DateFormat.Md(l10n.localeName).format(at)} $clock';
}

/// The page frame: the title bar (back goes to the sheet's last page, close
/// shuts the sheet), the sections rising in, and a bar of actions under them.
class _DetailPage extends StatelessWidget {
  const _DetailPage({required this.page, required this.title, required this.sections, this.actions = const []});

  /// Which page this is, so its scroll offset survives a visit deeper.
  final String page;
  final String title;
  final List<Widget> sections;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) SheetNavigator.of(context).pop();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetTitleBar(title, maxLines: 2, onClose: () => Navigator.of(context).pop()),
          Expanded(
            child: ScrollEdgeFade(
              child: ListView(
                key: PageStorageKey('timeline-detail-$page'),
                padding: const EdgeInsets.fromLTRB(_inset, 0, _inset, 32),
                children: [for (final (i, section) in sections.indexed) FadeSlideIn(index: i, child: section)],
              ),
            ),
          ),
          if (actions.isNotEmpty)
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5), width: 0.6)),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(_inset, 10, _inset, 12),
                  child: Wrap(spacing: 8, runSpacing: 8, children: actions),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// What is shown when the task or report has left the Timeline meanwhile.
class _Gone extends StatelessWidget {
  const _Gone();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _DetailPage(
      page: 'gone',
      title: l10n.chatTimeline,
      sections: [
        Padding(
          padding: const EdgeInsets.only(top: 48),
          child: Center(
            child: Text(l10n.chatTimelineGone, style: TextStyle(color: DshColors.of(context).textTertiary)),
          ),
        ),
      ],
    );
  }
}

/// A titled part of a page, with a count beside its title.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.count});

  final String title;
  final int? count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                title,
                style: theme.textTheme.labelLarge!.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (count case final count?) ...[
                const SizedBox(width: 6),
                Text('$count', style: AppType.tabular(theme.textTheme.labelMedium!.copyWith(color: dsh.textTertiary))),
              ],
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

/// Label-over-value pairs, two to a row.
class _Facts extends StatelessWidget {
  const _Facts(this.facts);

  final List<(String, String)> facts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final half = (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            for (final (label, value) in facts)
              SizedBox(
                width: half,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary)),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      style: AppType.tabular(
                        theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.onSurface, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The raised panel a page opens with.
class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.45), width: 0.6),
      ),
      child: child,
    );
  }
}

/// Text the agent wrote, folded at [lines] with a toggle when it runs on.
class _LongText extends StatefulWidget {
  const _LongText(this.text, {this.lines = 8, this.style});

  final String text;
  final int lines;
  final TextStyle? style;

  @override
  State<_LongText> createState() => _LongTextState();
}

class _LongTextState extends State<_LongText> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final style =
        widget.style ?? theme.textTheme.bodyMedium!.copyWith(color: theme.colorScheme.onSurface, height: 1.55);
    return LayoutBuilder(
      builder: (context, constraints) {
        final long = _overflows(context, widget.text, style, constraints.maxWidth, widget.lines);
        return SmoothSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.glide,
          alignment: Alignment.topCenter,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_open || !long)
                SelectableText(widget.text, style: style)
              else
                Text(widget.text, maxLines: widget.lines, overflow: TextOverflow.ellipsis, style: style),
              if (long)
                _MoreToggle(
                  open: _open,
                  label: _open ? l10n.chatTimelineShowLess : l10n.chatTimelineReadMore,
                  onTap: () {
                    Feel.tick();
                    setState(() => _open = !_open);
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}

// ── A task ───────────────────────────────────────────────────────────────────

/// A task's page: where it sits in the plan, how far it has got and by what
/// measure, its note, description and details, its subtasks, every saved
/// change, the reports that cover it and its discussion; and what you can
/// ask of it.
class _TaskDetail extends ConsumerStatefulWidget {
  const _TaskDetail({required this.sessionId, required this.treeId, required this.taskId});

  final String sessionId;
  final String treeId;
  final String taskId;

  @override
  ConsumerState<_TaskDetail> createState() => _TaskDetailState();
}

class _TaskDetailState extends ConsumerState<_TaskDetail> {
  bool _allHistory = false;

  static const _history = 6;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final view = ref.watch(sessionPanelsProvider(widget.sessionId).select((p) => p.timeline));
    final tree = view?.tree(widget.treeId);
    final task = tree?.task(widget.taskId);
    if (view == null || tree == null || task == null) return const _Gone();
    final editable = ref.watch(timelineEditableProvider);
    final measures = measureTimeline(tree);
    final m = measures[task.id];
    final status = m?.status ?? task.status;
    final progress = m?.progress ?? (status == 'done' ? 1.0 : (task.done / task.total).clamp(0.0, 1.0));
    final finished = status == 'done';
    final group = tree.isGroup(task.id);
    final children = tree.childrenOf(task.id);
    final share = _shares(tree)[task.id] ?? 0;
    final path = tree.pathTo(task);
    final notes = view.notesOn(tree.id, task.id);
    final reports = reportsForTask(task, view.reports);
    final history = task.history.reversed.toList();
    final leaves = m?.leaves.values.fold(0, (a, b) => a + b) ?? 0;
    final small = theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary, height: 1.45);
    final noteColor = switch (status) {
      'blocked' => dsh.warning,
      'paused' => dsh.textTertiary,
      _ => colors.primary,
    };

    void act([_Choice? choice]) => _act(context, ref, widget.sessionId, tree, task, status, choice);

    return _DetailPage(
      page: 'task-${tree.id}-${task.id}',
      title: task.title,
      sections: [
        _Crumbs(
          plan: tree.title,
          path: path,
          onTap: (group) => _openTask(context, widget.sessionId, tree.id, group.id),
        ),
        const SizedBox(height: 10),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  TimelineRing(
                    parts: m?.parts ?? const {},
                    size: 58,
                    stroke: 5,
                    reveal: true,
                    child: TimelinePercent(
                      progress: progress,
                      signScale: 0.55,
                      style: AppType.tabular(
                        theme.textTheme.titleMedium!.copyWith(
                          fontWeight: FontWeight.w600,
                          color: finished ? dsh.success : colors.onSurface,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            _Badge(timelineStatusLabel(l10n, status), color: _statusColor(context, status)),
                            if (task.priority case final priority?) _PriorityTag(priority),
                            if (group)
                              _Badge(
                                task.parallel ? l10n.chatTimelineParallel : l10n.chatTimelineSerial,
                                color: dsh.textTertiary,
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TimelineSegments(parts: m?.parts ?? const {}, height: 5),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _Facts([
                if (group)
                  (l10n.chatTimelineUnits, '${m?.leaves['done'] ?? 0} / $leaves')
                else
                  (l10n.chatTimelineUnits, '${_count(finished ? task.total : task.done)} / ${_count(task.total)}'),
                (
                  l10n.chatTimelineWeight,
                  share > 0 && share < 1
                      ? '${_count(task.timeShare)} · ${l10n.chatTimelineShare(_pct(share))}'
                      : _count(task.timeShare),
                ),
                if (task.createdAt > 0) (l10n.chatTimelineCreated, _stamp(l10n, task.createdAt)),
                if (task.updatedAt > 0) (l10n.chatTimelineLastUpdate, _stamp(l10n, task.updatedAt)),
              ]),
            ],
          ),
        ),
        if (task.note.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Callout(
            label: status == 'blocked' ? l10n.chatTimelineBlocked : l10n.chatTimelineLatestNote,
            lines: [task.note],
            color: noteColor,
            fill: status == 'blocked' ? dsh.warningContainer.withValues(alpha: 0.55) : null,
          ),
        ],
        if (task.description.isNotEmpty)
          _Section(title: l10n.chatTimelineDescription, child: _LongText(task.description, lines: 6)),
        if (task.details.isNotEmpty) _Section(title: l10n.chatTimelineDetailsText, child: _LongText(task.details)),
        if (children.isNotEmpty)
          _Section(
            title: l10n.chatTimelineSubtasks,
            count: children.length,
            child: Column(
              children: [
                for (final child in children)
                  _SubtaskRow(
                    task: child,
                    measure: measures[child.id],
                    onTap: () => _openTask(context, widget.sessionId, tree.id, child.id),
                  ),
              ],
            ),
          ),
        if (history.isNotEmpty)
          _Section(
            title: l10n.chatTimelineHistory,
            count: history.length,
            child: SmoothSize(
              duration: AppMotion.of(context, AppMotion.standard),
              curve: AppMotion.glide,
              alignment: Alignment.topCenter,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, r) in (_allHistory ? history : history.take(_history)).indexed)
                    _RevisionRow(
                      revision: r,
                      task: task,
                      first: i == 0,
                      last: i == (_allHistory ? history.length : _history.clamp(0, history.length)) - 1,
                    ),
                  if (history.length > _history)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _MoreToggle(
                        open: _allHistory,
                        label: _allHistory
                            ? l10n.chatTimelineShowLess
                            : l10n.chatTimelineShowMore(history.length - _history),
                        onTap: () {
                          Feel.tick();
                          setState(() => _allHistory = !_allHistory);
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (reports.isNotEmpty)
          _Section(
            title: l10n.chatTimelineRelatedReports,
            count: reports.length,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final r in reports) _ReportLine(r, onTap: () => _openReport(context, widget.sessionId, r.id)),
              ],
            ),
          ),
        if (notes.isNotEmpty)
          _Section(
            title: l10n.chatTimelineChronicleDiscussions,
            count: notes.length,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [for (final note in notes) _Thread(note: note)],
            ),
          ),
        if (history.isEmpty && task.updatedAt > 0)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(l10n.chatTimelineUpdated(_ago(task.updatedAt)), style: small),
          ),
      ],
      actions: [
        if (editable && !finished && status != 'retired') ...[
          _ActionChip(
            icon: status == 'paused' ? AppIcons.play : AppIcons.pause,
            label: status == 'paused' ? l10n.chatTimelineResume : l10n.chatTimelinePause,
            onTap: () => act(_Control(status == 'paused' ? TimelineIntent.resume : TimelineIntent.pause)),
          ),
        ],
        if (editable && status != 'retired') ...[
          _ActionChip(icon: AppIcons.chat, label: l10n.chatTimelineDiscuss, onTap: () => act(const _Note())),
          _ActionChip(icon: AppIcons.more, label: l10n.chatTimelinePriority, onTap: act),
        ],
      ],
    );
  }
}

/// 「时间线功能演示 › 字段清单」: where a task sits; a group above it opens
/// on a tap.
class _Crumbs extends StatelessWidget {
  const _Crumbs({required this.plan, required this.path, required this.onTap});

  final String plan;
  final List<TimelineTask> path;
  final ValueChanged<TimelineTask> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final style = theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(plan, style: style),
        for (final group in path) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Icon(AppIcons.disclosure, size: 10, color: dsh.textTertiary),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onTap(group),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(group.title, style: style.copyWith(color: theme.colorScheme.primary)),
            ),
          ),
        ],
      ],
    );
  }
}

/// A subtask on its parent's page: state, title, how far, and a way in.
class _SubtaskRow extends StatelessWidget {
  const _SubtaskRow({required this.task, required this.measure, required this.onTap});

  final TimelineTask task;
  final TimelineMeasure? measure;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final status = measure?.status ?? task.status;
    final progress = measure?.progress ?? 0;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              height: 20,
              child: Center(
                child: _StatusGlyph(status: status, progress: progress),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                task.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium!.copyWith(
                  color: status == 'done' ? dsh.textTertiary : theme.colorScheme.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (status != 'done')
              TimelinePercent(
                progress: progress,
                style: AppType.tabular(theme.textTheme.labelMedium!.copyWith(color: dsh.textTertiary)),
              ),
            const SizedBox(width: 4),
            Icon(AppIcons.disclosure, size: 12, color: dsh.textTertiary),
          ],
        ),
      ),
    );
  }
}

/// One saved change on the task's own little axis: when, the state it was
/// left in and how its completion moved, then what the agent wrote with it.
class _RevisionRow extends StatelessWidget {
  const _RevisionRow({required this.revision, required this.task, required this.first, required this.last});

  final TimelineRevision revision;
  final TimelineTask task;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final r = revision;
    final tiny = AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary));
    final from = r.previousProgress;
    final moved = from != null && (from * 100).round() != (r.progress * 100).round();
    final color = _statusColor(context, r.status);
    return CustomPaint(
      painter: _Axis(x: 4.5, y: 9, above: !first, below: !last, color: colors.outlineVariant.withValues(alpha: 0.7)),
      child: Padding(
        padding: EdgeInsets.only(bottom: last ? 0 : 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: first ? color : Colors.transparent,
                  border: Border.all(color: color, width: 1.6),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(_stamp(l10n, r.at), style: tiny),
                      const SizedBox(width: 8),
                      _Badge(timelineStatusLabel(l10n, r.status), color: color),
                      if (r.priority case final priority?) ...[const SizedBox(width: 6), _PriorityTag(priority)],
                      const Spacer(),
                      Text(
                        moved ? '${_pct(from)} → ${_pct(r.progress)}' : _pct(r.progress),
                        style: tiny.copyWith(color: moved ? colors.onSurfaceVariant : dsh.textTertiary),
                      ),
                    ],
                  ),
                  if (r.title.isNotEmpty && r.title != task.title)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(l10n.chatTimelineRenamed(r.title), style: tiny),
                    ),
                  if (r.note.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: SelectableText(
                        r.note,
                        style: theme.textTheme.bodySmall!.copyWith(color: colors.onSurface, height: 1.5),
                      ),
                    ),
                  if (r.details.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: _LongText(
                        r.details,
                        lines: 4,
                        style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary, height: 1.5),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── A report ─────────────────────────────────────────────────────────────────

/// A report's page: when the work happened and how much of it there was,
/// what needs you and what is unsure, all of its progress, the tasks it
/// moved, the reports it sums up, and its discussion.
class _ReportDetail extends ConsumerWidget {
  const _ReportDetail({required this.sessionId, required this.reportId});

  final String sessionId;
  final String reportId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final view = ref.watch(sessionPanelsProvider(sessionId).select((p) => p.timeline));
    final report = view?.report(reportId);
    if (view == null || report == null) return const _Gone();
    final editable = ref.watch(timelineEditableProvider);
    final window = report.window;
    final period = report.periodMs;
    final tasks = tasksInReport(view.trees, report);
    final children = [for (final id in report.children) ?view.report(id)]..sort((a, b) => b.end.compareTo(a.end));
    final notes = view.notesOnReport(report.id);
    return _DetailPage(
      page: 'report-${report.id}',
      title: _reportName(l10n, report),
      sections: [
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _LevelBadge(report),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _range(l10n, window.start, window.end),
                      style: AppType.tabular(
                        Theme.of(context).textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _Facts([
                (l10n.chatTimelineWorked, formatSpan(Duration(milliseconds: report.workedMs))),
                (l10n.chatTimelineToolCalls, l10n.chatTimelineCalls(report.toolCount)),
                if (window.burst && (window.start != report.start || window.end != report.end))
                  (l10n.chatTimelineCoverage, _range(l10n, report.start, report.end)),
                if (period != null) (l10n.chatTimelineCadence, _periodWords(l10n, period)),
              ]),
            ],
          ),
        ),
        if (report.userActions.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Callout(
            label: l10n.chatTimelineForYou,
            lines: report.userActions,
            color: dsh.warning,
            fill: dsh.warningContainer.withValues(alpha: 0.55),
          ),
        ],
        if (report.uncertainties.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Callout(
            label: l10n.chatTimelineUncertain,
            lines: report.uncertainties,
            color: dsh.info,
            fill: dsh.infoContainer.withValues(alpha: 0.55),
          ),
        ],
        if (report.progress.isNotEmpty)
          _Section(
            title: l10n.chatTimelineProgressLines,
            count: report.progress.length,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                for (final line in report.progress)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 9, right: 10),
                        child: Container(
                          width: 4,
                          height: 4,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
                          ),
                        ),
                      ),
                      Expanded(
                        child: SelectableText(
                          line,
                          style: Theme.of(context).textTheme.bodyMedium!.copyWith(height: 1.55),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        if (tasks.isNotEmpty)
          _Section(
            title: l10n.chatTimelineWindowTasks,
            count: tasks.length,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final e in tasks)
                  _EventRow(e, full: true, onTap: () => _openTask(context, sessionId, e.treeId, e.taskId)),
              ],
            ),
          ),
        if (children.isNotEmpty)
          _Section(
            title: l10n.chatTimelineChildReports,
            count: children.length,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final r in children) _ReportLine(r, onTap: () => _openReport(context, sessionId, r.id))],
            ),
          ),
        if (notes.isNotEmpty)
          _Section(
            title: l10n.chatTimelineChronicleDiscussions,
            count: notes.length,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [for (final note in notes) _Thread(note: note)],
            ),
          ),
      ],
      actions: [
        if (editable)
          _ActionChip(
            icon: AppIcons.chat,
            label: l10n.chatTimelineDiscuss,
            onTap: () => _noteOnReport(context, ref, sessionId, report),
          ),
      ],
    );
  }
}
