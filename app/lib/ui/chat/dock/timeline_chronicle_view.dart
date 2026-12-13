part of 'timeline_sheet.dart';

// The chronicle tab: days down a slim axis, each entry a mark on it (a dot
// for a report, a square for task updates, a ring for a discussion) with its
// time beside the mark and its card under the time, so the cards keep the
// phone's width. Cards open in place; their headers and rows lead to the
// report's or task's own page.

/// The axis column, the space after it, the time line's height and the gap
/// under it; the mark sits on the time line.
const _axis = 14.0;
const _axisGap = 8.0;
const _timeLine = 18.0;
const _markY = _timeLine / 2;

/// An entry still this fresh breathes on the axis.
const _live = Duration(minutes: 20);

String _clock(L10n l10n, int ms) => DateFormat.Hm(l10n.localeName).format(DateTime.fromMillisecondsSinceEpoch(ms));

String _dayLabel(L10n l10n, int ms, DateTime now) {
  final day = DateTime.fromMillisecondsSinceEpoch(ms);
  if (DateUtils.isSameDay(day, now)) return l10n.shellToday;
  if (DateUtils.isSameDay(day, DateTime(now.year, now.month, now.day - 1))) return l10n.commonYesterday;
  return (day.year == now.year ? DateFormat.MMMEd(l10n.localeName) : DateFormat.yMMMEd(l10n.localeName)).format(day);
}

/// 「15m」「1h」「4h」「1d」: a period on a badge.
String _periodBadge(int ms) {
  final (unit, size) = ms >= 86400000
      ? ('d', 86400000)
      : ms >= 3600000
      ? ('h', 3600000)
      : ms >= 60000
      ? ('m', 60000)
      : ('s', 1000);
  final value = ms / size;
  return '${value == value.roundToDouble() ? value.round() : value.toStringAsFixed(1)}$unit';
}

/// 「58s」「12m」「1h5m」: work time small enough for the gutter.
String _compactSpan(int ms) {
  final s = (ms / 1000).round();
  if (s < 60) return '${s}s';
  final m = s ~/ 60;
  if (m < 60) return '${m}m';
  final h = m ~/ 60;
  return h < 10 && m % 60 > 0 ? '${h}h${m % 60}m' : '${h}h';
}

/// 「7 天 10 小时」「17 小时」「3 小时 05 分」「45 分钟」: a long stretch, to the
/// minute only while it is under a day.
String _longSpan(L10n l10n, int ms) {
  final minutes = ms ~/ 60000;
  final hours = minutes ~/ 60;
  if (hours >= 24) {
    return hours % 24 == 0
        ? l10n.chatTimelineSpanDaysOnly(hours ~/ 24)
        : l10n.chatTimelineSpanDays(hours ~/ 24, hours % 24);
  }
  if (hours == 0) return l10n.chatTimelineReportMinutes(minutes);
  return minutes % 60 == 0 ? l10n.chatTimelineReportHours(hours) : formatSpan(Duration(minutes: minutes));
}

/// 「15 分钟」「4 小时」: the cadence in words.
String _periodWords(L10n l10n, int ms) {
  final minutes = (ms / 60000).round();
  return minutes >= 60 && minutes % 60 == 0
      ? l10n.chatTimelineReportHours(minutes ~/ 60)
      : l10n.chatTimelineReportMinutes(minutes);
}

/// 「周期报告 · 15 分钟」.
String _reportName(L10n l10n, TimelineReport report) =>
    [l10n.chatTimelineChronicleReports, if (report.periodMs case final period?) _periodWords(l10n, period)].join(' · ');

/// 「12/2 20:40 – 21:05」, the date once when both ends share it.
String _range(L10n l10n, int start, int end) {
  final a = DateTime.fromMillisecondsSinceEpoch(start);
  final b = DateTime.fromMillisecondsSinceEpoch(end);
  final day = DateFormat.Md(l10n.localeName);
  final clock = DateFormat.Hm(l10n.localeName);
  return DateUtils.isSameDay(a, b)
      ? '${day.format(a)} ${clock.format(a)} – ${clock.format(b)}'
      : '${day.format(a)} ${clock.format(a)} – ${day.format(b)} ${clock.format(b)}';
}

/// 「67→65%」 when a task's completion moved, else its state in a word.
String _moveLabel(L10n l10n, ChronicleTaskEvent e) => e.moved
    ? '${(e.from! * 100).round()}→${_pct(e.to)}'
    : e.from == null && e.status != 'done' && e.to > 0
    ? _pct(e.to)
    : timelineStatusLabel(l10n, e.status);

/// Reports are blue: the short ones sky, roll-ups the theme's own blue.
Color _levelColor(BuildContext context, TimelineReport report) {
  final short = report.periodMs == null ? report.level == 0 : report.periodMs! <= 15 * 60 * 1000;
  return short ? DshColors.of(context).info : Theme.of(context).colorScheme.primary;
}

/// Discussions take the theme's third colour (dusk violet by default).
Color _talkColor(BuildContext context) => Theme.of(context).colorScheme.tertiary;

Color _statusColor(BuildContext context, String status) {
  final dsh = DshColors.of(context);
  return switch (status) {
    'done' => dsh.success,
    'active' => Theme.of(context).colorScheme.primary,
    'blocked' => dsh.warning,
    _ => dsh.textTertiary,
  };
}

/// Whether [text] runs past [maxLines] at [width].
bool _overflows(BuildContext context, String text, TextStyle style, double width, int maxLines) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: maxLines,
  )..layout(maxWidth: width);
  final cut = painter.didExceedMaxLines;
  painter.dispose();
  return cut;
}

sealed class _ChronicleRow {
  const _ChronicleRow();
}

final class _ChronicleDayRow extends _ChronicleRow {
  const _ChronicleDayRow(this.label, {required this.top});
  final String label;
  final double top;
}

final class _ChronicleEntryRow extends _ChronicleRow {
  const _ChronicleEntryRow({
    required this.entry,
    required this.index,
    required this.above,
    required this.below,
    required this.live,
  });
  final ChronicleEntry entry;
  final int index;
  final bool above;
  final bool below;
  final bool live;
}

final class _ChronicleGapRow extends _ChronicleRow {
  const _ChronicleGapRow(this.gapMs);
  final int gapMs;
}

class _ChronicleView extends StatefulWidget {
  const _ChronicleView({
    super.key,
    required this.view,
    required this.allChronicle,
    required this.sessionId,
    required this.memory,
  });

  final TimelineView view;
  final Chronicle allChronicle;
  final String sessionId;
  final _Memory memory;

  @override
  State<_ChronicleView> createState() => _ChronicleViewState();
}

class _ChronicleViewState extends State<_ChronicleView> {
  TimelineView? _cachedView;
  ChronicleFilter? _cachedFilter;
  Chronicle? _cachedChronicle;

  _Memory get _m => widget.memory;

  Chronicle _chronicleFor(TimelineView view, ChronicleFilter filter) {
    if (filter == ChronicleFilter.all) return widget.allChronicle;
    if (identical(_cachedView, view) && _cachedFilter == filter && _cachedChronicle != null) {
      return _cachedChronicle!;
    }
    _cachedView = view;
    _cachedFilter = filter;
    return _cachedChronicle = buildChronicle(view, filter);
  }

  void _toggle(Set<String> set, String id) {
    Feel.tick();
    setState(() => set.contains(id) ? set.remove(id) : set.add(id));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final view = widget.view;
    var filter = _m.filter;
    var chronicle = _chronicleFor(view, filter);
    if (chronicle.entries.isEmpty && filter != ChronicleFilter.all) {
      filter = ChronicleFilter.all;
      chronicle = widget.allChronicle;
    }
    final kinds = [
      for (final f in ChronicleFilter.values.skip(1))
        if ((chronicle.counts[f] ?? 0) > 0) f,
    ];
    String name(ChronicleFilter f) => switch (f) {
      ChronicleFilter.all => l10n.chatTimelineChronicleAll,
      ChronicleFilter.reports => l10n.chatTimelineChronicleReports,
      ChronicleFilter.milestones => l10n.chatTimelineChronicleMilestones,
      ChronicleFilter.discussions => l10n.chatTimelineChronicleDiscussions,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (view.error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(_inset, 0, _inset, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(AppIcons.error, size: 13, color: dsh.warning),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    l10n.chatTimelineReportError(error),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall!.copyWith(color: dsh.warning),
                  ),
                ),
              ],
            ),
          ),
        if (kinds.length > 1)
          SizedBox(
            height: 34,
            child: HorizontalEdgeFade(
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: _inset),
                children: [
                  for (final f in [ChronicleFilter.all, ...kinds])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: CapsuleChoiceChip(
                        label: '${name(f)} ${chronicle.counts[f]}',
                        selected: f == filter,
                        onSelected: () {
                          if (f == filter) return;
                          Feel.tick();
                          setState(() => _m.filter = f);
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (kinds.length > 1) const SizedBox(height: 6),
        Expanded(
          child: AnimatedSwitcher(
            duration: AppMotion.of(context, AppMotion.standard),
            switchInCurve: AppMotion.enter,
            switchOutCurve: AppMotion.exit,
            child: KeyedSubtree(
              key: ValueKey(filter),
              child: chronicle.entries.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.timeline, size: 28, color: dsh.textTertiary.withValues(alpha: 0.6)),
                          const SizedBox(height: 10),
                          Text(l10n.chatTimelineChronicleEmpty, style: TextStyle(color: dsh.textTertiary)),
                        ],
                      ),
                    )
                  : _list(context, chronicle, filter),
            ),
          ),
        ),
      ],
    );
  }

  Widget _list(BuildContext context, Chronicle chronicle, ChronicleFilter filter) {
    final l10n = context.l10n;
    final now = DateTime.now();
    final entries = chronicle.entries;
    final days = [for (final e in entries) _dayLabel(l10n, e.at, now)];
    final rows = <_ChronicleRow>[];
    for (final (i, entry) in entries.indexed) {
      final first = i == 0 || days[i] != days[i - 1];
      if (first) rows.add(_ChronicleDayRow(days[i], top: i == 0 ? 2 : 14));
      final gap = chronicle.gaps[i];
      final sameDayNext = i + 1 < entries.length && days[i + 1] == days[i];
      final age = now.difference(DateTime.fromMillisecondsSinceEpoch(entry.at));
      final live = i == 0 && !age.isNegative && age < _live;
      rows.add(_ChronicleEntryRow(entry: entry, index: i, above: !first, below: gap > 0 || sameDayNext, live: live));
      if (gap > 0) rows.add(_ChronicleGapRow(gap));
    }
    return ScrollEdgeFade(
      child: ListView.builder(
        key: PageStorageKey('timeline-chronicle-${filter.name}'),
        padding: const EdgeInsets.fromLTRB(_inset, 0, _inset, 40),
        itemCount: rows.length,
        itemBuilder: (context, index) => switch (rows[index]) {
          _ChronicleDayRow(:final label, :final top) => _DayHeader(label, top: top),
          _ChronicleEntryRow(:final entry, index: final entryIndex, :final above, :final below, :final live) =>
            FadeSlideIn(
              key: ValueKey(entry.id),
              index: entryIndex,
              child: _entry(context, entry, above: above, below: below, live: live),
            ),
          _ChronicleGapRow(:final gapMs) => _GapRow(text: l10n.chatTimelineHiatus(_longSpan(l10n, gapMs))),
        },
      ),
    );
  }

  Widget _entry(
    BuildContext context,
    ChronicleEntry entry, {
    required bool above,
    required bool below,
    required bool live,
  }) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final sessionId = widget.sessionId;
    return switch (entry) {
      ChronicleReport(:final report) => _AxisRow(
        time: _clock(l10n, entry.at),
        sub: report.workedMs > 0 ? l10n.chatTimelineWorkedFor(_compactSpan(report.workedMs)) : null,
        mark: _Mark.dot(report.userActions.isNotEmpty ? dsh.warning : _levelColor(context, report), live: live),
        above: above,
        below: below,
        child: _ReportCard(
          entry: entry,
          view: widget.view,
          read: _m.read.contains(entry.id),
          rolledOut: _m.rollups.contains(report.id),
          onRead: () => _toggle(_m.read, entry.id),
          onRollups: () => _toggle(_m.rollups, report.id),
          onReport: (id) => _openReport(context, sessionId, id),
          onTask: (e) => _openTask(context, sessionId, e.treeId, e.taskId),
        ),
      ),
      ChronicleMilestone(:final events) => _AxisRow(
        time: _clock(l10n, entry.at),
        mark: _Mark.square(events.any((e) => e.status == 'blocked') ? dsh.warning : dsh.success, live: live),
        above: above,
        below: below,
        child: _MilestoneCard(
          entry: entry,
          read: _m.read.contains(entry.id),
          onRead: () => _toggle(_m.read, entry.id),
          onTask: (e) => _openTask(context, sessionId, e.treeId, e.taskId),
        ),
      ),
      ChronicleDiscussion(:final note) => _AxisRow(
        time: _clock(l10n, entry.at),
        mark: _Mark.ring(_talkColor(context).withValues(alpha: note.reply == null ? 1 : 0.5)),
        above: above,
        below: below,
        child: _DiscussionCard(
          note: note,
          view: widget.view,
          read: _m.read.contains(entry.id),
          onRead: () => _toggle(_m.read, entry.id),
          onTarget: switch (note.target) {
            final t when t.kind == 'report' && widget.view.report(t.reportId!) != null => () => _openReport(
              context,
              sessionId,
              t.reportId!,
            ),
            final t when t.kind == 'task' && widget.view.tree(t.treeId!)?.task(t.taskId!) != null => () => _openTask(
              context,
              sessionId,
              t.treeId!,
              t.taskId!,
            ),
            _ => null,
          },
        ),
      ),
    };
  }
}

/// 「12月2日周三 ─────────」
class _DayHeader extends StatelessWidget {
  const _DayHeader(this.label, {required this.top});

  final String label;
  final double top;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final today = label == context.l10n.shellToday;
    return Padding(
      padding: EdgeInsets.fromLTRB(0, top, 0, 8),
      child: Row(
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium!.copyWith(
              color: today ? colors.primary : colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Divider(height: 1, thickness: 0.6, color: colors.outlineVariant.withValues(alpha: 0.6))),
        ],
      ),
    );
  }
}

/// 「┊ 休止 7 天 10 小时」: an idle stretch, the axis dashed through it.
class _GapRow extends StatelessWidget {
  const _GapRow({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return CustomPaint(
      painter: _Axis(
        x: _axis / 2,
        y: 0,
        above: false,
        below: true,
        dashed: true,
        color: colors.outlineVariant.withValues(alpha: 0.8),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(_axis + _axisGap, 2, 0, 14),
        child: Text(
          text,
          style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: DshColors.of(context).textTertiary)),
        ),
      ),
    );
  }
}

/// The mark on the axis: a dot, a square or a ring, gliding between colours;
/// the newest entry, while fresh, sends out a slow ripple.
class _Mark extends StatelessWidget {
  const _Mark.dot(this.color, {this.live = false}) : _shape = 0;
  const _Mark.square(this.color, {this.live = false}) : _shape = 1;
  const _Mark.ring(this.color) : _shape = 2, live = false;

  final Color color;
  final bool live;
  final int _shape;

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.of(context, AppMotion.standard);
    final mark = switch (_shape) {
      0 => AnimatedContainer(
        duration: duration,
        width: 9,
        height: 9,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      ),
      1 => AnimatedContainer(
        duration: duration,
        width: 8,
        height: 8,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(2.5), color: color),
      ),
      _ => AnimatedContainer(
        duration: duration,
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: color, width: 1.6),
        ),
      ),
    };
    if (!live) return mark;
    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        _Pulse(size: 14, ripple: true, color: color),
        mark,
      ],
    );
  }
}

/// One entry on the axis: its mark with its time (and work time) beside it,
/// its card under them, the axis running on above and below as the day goes.
class _AxisRow extends StatelessWidget {
  const _AxisRow({
    required this.time,
    required this.mark,
    required this.above,
    required this.below,
    required this.child,
    this.sub,
  });

  final String time;
  final String? sub;
  final Widget mark;
  final bool above;
  final bool below;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final sub = this.sub;
    return CustomPaint(
      painter: _Axis(
        x: _axis / 2,
        y: _markY,
        above: above,
        below: below,
        color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _axis,
            height: _timeLine,
            child: Center(child: mark),
          ),
          const SizedBox(width: _axisGap),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: _timeLine,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: time),
                            if (sub != null)
                              TextSpan(
                                text: '  ·  $sub',
                                style: TextStyle(color: dsh.textTertiary, fontWeight: FontWeight.w400),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        style: AppType.tabular(
                          theme.textTheme.labelMedium!.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  child,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The axis through a row: above the mark, below it, or (dashed) the whole
/// way down for an idle stretch.
class _Axis extends CustomPainter {
  const _Axis({
    required this.x,
    required this.y,
    required this.above,
    required this.below,
    required this.color,
    this.dashed = false,
  });

  final double x;
  final double y;
  final bool above;
  final bool below;
  final bool dashed;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    if (dashed) {
      for (var top = 2.0; top < size.height; top += 6) {
        canvas.drawLine(Offset(x, top), Offset(x, (top + 2.5).clamp(0, size.height)), paint);
      }
      return;
    }
    // The axis stops short of the mark, so a ring stays a ring.
    if (above) canvas.drawLine(Offset(x, 0), Offset(x, y - 8), paint);
    if (below) canvas.drawLine(Offset(x, y + 8), Offset(x, size.height), paint);
  }

  @override
  bool shouldRepaint(_Axis old) =>
      old.x != x ||
      old.y != y ||
      old.above != above ||
      old.below != below ||
      old.dashed != dashed ||
      old.color != color;
}

/// The card shell: [raised] for a report, quieter for the rest, with an
/// optional strip of colour down the left edge. A tap reads it in full; a
/// press sinks it a hair.
class _Card extends StatelessWidget {
  const _Card({required this.child, this.raised = false, this.accent, this.tint, this.onTap});

  final Widget child;
  final bool raised;
  final Color? accent;

  /// A breath of colour in the fill and edge, for the cards that aren't
  /// reports.
  final Color? tint;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final accent = this.accent;
    final tint = this.tint;
    final card = Material(
      color: raised
          ? colors.surfaceContainerLow
          : tint?.withValues(alpha: dark ? 0.09 : 0.055) ?? colors.onSurface.withValues(alpha: 0.025),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: tint?.withValues(alpha: dark ? 0.22 : 0.16) ?? colors.outlineVariant.withValues(alpha: 0.5),
          width: 0.6,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: accent == null ? null : Border(left: BorderSide(color: accent, width: 3)),
          ),
          child: Padding(padding: EdgeInsets.fromLTRB(accent == null ? 12 : 11, 10, 12, 10), child: child),
        ),
      ),
    );
    return onTap == null ? card : Pressable(scale: 0.985, child: card);
  }
}

/// Text whose line limit lifts when read in full, its height gliding there.
class _Clamped extends StatelessWidget {
  const _Clamped({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SmoothSize(
    duration: AppMotion.of(context, AppMotion.collapse),
    curve: AppMotion.collapseCurve,
    alignment: Alignment.topLeft,
    child: child,
  );
}

/// A card's top line: what it is, then what it holds on the right. A
/// [onTap] makes it the way to the full page, with a chevron to say so.
class _CardHeader extends StatelessWidget {
  const _CardHeader({required this.title, this.lead, this.trailing = const [], this.onTap});

  final String title;
  final Widget? lead;
  final List<Widget> trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final row = SizedBox(
      height: 22,
      child: Row(
        children: [
          if (lead case final lead?) ...[lead, const SizedBox(width: 7)],
          Text(title, style: theme.textTheme.titleSmall!.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(width: 8),
          const Spacer(),
          ...trailing,
          if (onTap != null) ...[
            const SizedBox(width: 2),
            Icon(AppIcons.disclosure, size: 12, color: dsh.textTertiary),
          ],
        ],
      ),
    );
    final tap = onTap;
    return tap == null ? row : GestureDetector(behavior: HitTestBehavior.opaque, onTap: tap, child: row);
  }
}

/// 「15m」「4h」: a report's cadence, deeper tints for longer periods.
class _LevelBadge extends StatelessWidget {
  const _LevelBadge(this.report, {this.small = false});

  final TimelineReport report;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = _levelColor(context, report);
    final text = report.periodMs == null ? 'L${report.level + 1}' : _periodBadge(report.periodMs!);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 5 : 6, vertical: small ? 0 : 1),
      decoration: BoxDecoration(
        color: primary.withValues(alpha: 0.09 + 0.05 * report.level.clamp(0, 3)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: AppType.tabular(
          theme.textTheme.labelSmall!.copyWith(color: primary, fontWeight: FontWeight.w600, height: 1.4),
        ),
      ),
    );
  }
}

/// A line of a report with a small round mark before it.
class _Bullet extends StatelessWidget {
  const _Bullet(this.text, {this.maxLines, this.mark});

  final String text;
  final int? maxLines;
  final Color? mark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.onSurface, height: 1.5);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 7, right: 8),
          child: Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: mark ?? theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
            ),
          ),
        ),
        Expanded(
          child: Text(
            text,
            maxLines: maxLines,
            overflow: maxLines == null ? null : TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ],
    );
  }
}

/// 「待你处理：…」 in a line, the label in its colour.
class _Flagged extends StatelessWidget {
  const _Flagged({required this.label, required this.text, required this.color, this.maxLines});

  final String label;
  final String text;
  final Color color;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.onSurface, height: 1.5);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: context.l10n.localeName.startsWith('zh') ? '$label：' : '$label: ',
            style: style.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
          TextSpan(text: text),
        ],
      ),
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      style: style,
    );
  }
}

/// A tinted block of lines under a label: what needs you, what is unsure.
/// [fill] is the block's own container colour, else a wash of [color].
class _Callout extends StatelessWidget {
  const _Callout({required this.label, required this.lines, required this.color, this.fill});

  final String label;
  final List<String> lines;
  final Color color;
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(11, 8, 11, 9),
      decoration: BoxDecoration(
        color: fill ?? color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.2), width: 0.6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall!.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
          for (final line in lines) _Bullet(line, mark: color.withValues(alpha: 0.7)),
        ],
      ),
    );
  }
}

/// 「时间线功能演示 67→65%」: a task a report moved, a way to its page.
class _TaskLink extends StatelessWidget {
  const _TaskLink(this.event, {required this.onTap});

  final ChronicleTaskEvent event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final style = theme.textTheme.labelMedium!.copyWith(color: dsh.textTertiary);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 3),
        constraints: const BoxConstraints(maxWidth: 220),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(text: event.title),
              const TextSpan(text: ' '),
              TextSpan(
                text: _moveLabel(l10n, event),
                style: AppType.tabular(style.copyWith(color: _statusColor(context, event.status))),
              ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
    );
  }
}

/// One task in a burst of updates: its state, its title and what moved,
/// with its latest note under it.
class _EventRow extends StatelessWidget {
  const _EventRow(this.event, {required this.onTap, this.full = false});

  final ChronicleTaskEvent event;
  final VoidCallback onTap;

  /// The whole note, not its first line.
  final bool full;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final blocked = event.status == 'blocked';
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 18,
              height: 20,
              child: Center(
                child: _StatusGlyph(status: event.status, progress: event.to),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium!.copyWith(height: 1.4),
                  ),
                  if (event.note.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Text(
                        event.note,
                        maxLines: full ? 4 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall!.copyWith(
                          color: blocked ? dsh.warning : dsh.textTertiary,
                          height: 1.4,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                _moveLabel(l10n, event),
                style: AppType.tabular(
                  theme.textTheme.labelMedium!.copyWith(
                    color: event.moved && event.status == 'active'
                        ? dsh.textTertiary
                        : _statusColor(context, event.status),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A report under another: its cadence, when, its first line and how long
/// the agent worked; a tap opens it.
class _ReportLine extends StatelessWidget {
  const _ReportLine(this.report, {required this.onTap, this.depth = 0});

  final TimelineReport report;
  final VoidCallback onTap;
  final int depth;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final tiny = AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary));
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: EdgeInsets.fromLTRB(depth * 12.0, 6, 0, 6),
        child: Row(
          children: [
            _LevelBadge(report, small: true),
            const SizedBox(width: 7),
            Text(_clock(l10n, report.window.end), style: tiny),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                report.progress.firstOrNull ?? '—',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: 6),
            if (report.workedMs > 0) Text(_compactSpan(report.workedMs), style: tiny),
            const SizedBox(width: 2),
            Icon(AppIcons.disclosure, size: 11, color: dsh.textTertiary),
          ],
        ),
      ),
    );
  }
}

/// A report: its cadence and the calls it covered, the first two lines of
/// progress, what it asks of you, the tasks it moved, and below a fold the
/// reports it sums up. A tap reads it all in place; the header opens its page.
class _ReportCard extends StatelessWidget {
  const _ReportCard({
    required this.entry,
    required this.view,
    required this.read,
    required this.rolledOut,
    required this.onRead,
    required this.onRollups,
    required this.onReport,
    required this.onTask,
  });

  final ChronicleReport entry;
  final TimelineView view;
  final bool read;
  final bool rolledOut;
  final VoidCallback onRead;
  final VoidCallback onRollups;
  final ValueChanged<String> onReport;
  final ValueChanged<ChronicleTaskEvent> onTask;

  static const _lines = 3;
  static const _shown = 2;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final report = entry.report;
    final tasks = entry.tasks;
    final tiny = AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary));
    final body = theme.textTheme.bodySmall!.copyWith(height: 1.5);
    final branches = entry.branch.children;
    final levels = {
      for (final r in entry.branch.descendants) r.periodMs == null ? 'L${r.level + 1}' : _periodBadge(r.periodMs!),
    }.join(' · ');

    return _Card(
      raised: true,
      onTap: onRead,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          // Whether a tap would show anything more.
          final more =
              report.progress.length > _shown ||
              report.userActions.length > 1 ||
              (report.uncertainties.isNotEmpty && (report.userActions.isNotEmpty || report.uncertainties.length > 1)) ||
              tasks.length > 2 ||
              report.progress.take(_shown).any((t) => _overflows(context, t, body, width - 12, _lines)) ||
              [
                ?report.userActions.firstOrNull,
                ?report.uncertainties.firstOrNull,
              ].any((t) => _overflows(context, '${l10n.chatTimelineAsk}: $t', body, width, 2));
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _CardHeader(
                lead: _LevelBadge(report),
                title: l10n.chatTimelineChronicleReports,
                trailing: [
                  Text(l10n.chatTimelineCalls(report.toolCount), style: tiny),
                  if (entry.notes > 0) ...[
                    const SizedBox(width: 6),
                    Icon(AppIcons.chat, size: 11, color: dsh.textTertiary),
                    const SizedBox(width: 2),
                    Text('${entry.notes}', style: tiny),
                  ],
                ],
                onTap: () => onReport(report.id),
              ),
              const SizedBox(height: 6),
              _Clamped(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final line in report.progress.take(_shown))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: _Bullet(line, maxLines: read ? null : _lines),
                      ),
                  ],
                ),
              ),
              // Read in full: the rest of the progress, and what is unsure
              // and what needs you in their own blocks, in place of the
              // one-line flag.
              ExpandReveal(
                open: read,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final line in report.progress.skip(_shown))
                      Padding(padding: const EdgeInsets.only(bottom: 3), child: _Bullet(line)),
                    if (report.uncertainties.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      _Callout(
                        label: l10n.chatTimelineUncertain,
                        lines: report.uncertainties,
                        color: dsh.info,
                        fill: dsh.infoContainer.withValues(alpha: 0.55),
                      ),
                    ],
                    if (report.userActions.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      _Callout(
                        label: l10n.chatTimelineForYou,
                        lines: report.userActions,
                        color: dsh.warning,
                        fill: dsh.warningContainer.withValues(alpha: 0.55),
                      ),
                    ],
                  ],
                ),
              ),
              if (report.userActions.firstOrNull case final ask?)
                ExpandReveal(
                  open: !read,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: _Flagged(label: l10n.chatTimelineAsk, text: ask, color: dsh.warning, maxLines: 2),
                  ),
                )
              else if (report.uncertainties.firstOrNull case final unsure?)
                ExpandReveal(
                  open: !read,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: _Flagged(label: l10n.chatTimelineUncertain, text: unsure, color: dsh.info, maxLines: 2),
                  ),
                ),
              if (tasks.isNotEmpty) ...[
                const SizedBox(height: 7),
                _Clamped(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final (i, task) in (read ? tasks : tasks.take(2)).indexed) ...[
                        if (i > 0) Text('·', style: tiny),
                        _TaskLink(task, onTap: () => onTask(task)),
                      ],
                      if (!read && tasks.length > 2) Text('+${tasks.length - 2}', style: tiny),
                    ],
                  ),
                ),
              ],
              if (more)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _MoreToggle(
                      open: read,
                      label: read ? l10n.chatTimelineShowLess : l10n.chatTimelineReadMore,
                      onTap: onRead,
                    ),
                  ),
                ),
              if (branches.isNotEmpty) ...[
                const SizedBox(height: 6),
                Divider(height: 1, thickness: 0.6, color: colors.outlineVariant.withValues(alpha: 0.5)),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _MoreToggle(
                    open: rolledOut,
                    label: rolledOut ? l10n.chatTimelineShowLess : l10n.chatTimelineInspectRollup(levels),
                    onTap: onRollups,
                  ),
                ),
                ExpandReveal(
                  open: rolledOut,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (branch, depth) in _flatten(branches, 0))
                        _ReportLine(branch.report, depth: depth, onTap: () => onReport(branch.report.id)),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  static Iterable<(ReportBranch, int)> _flatten(List<ReportBranch> branches, int depth) sync* {
    for (final branch in branches) {
      yield (branch, depth);
      yield* _flatten(branch.children, depth + 1);
    }
  }
}

/// A burst of task updates: the first three, the rest on a tap.
class _MilestoneCard extends StatelessWidget {
  const _MilestoneCard({required this.entry, required this.read, required this.onRead, required this.onTask});

  final ChronicleMilestone entry;
  final bool read;
  final VoidCallback onRead;
  final ValueChanged<ChronicleTaskEvent> onTask;

  static const _shown = 3;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final events = entry.events;
    final hidden = events.length - _shown;
    return _Card(
      tint: dsh.success,
      onTap: hidden > 0 || events.any((e) => e.note.isNotEmpty) ? onRead : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            title: l10n.chatTimelineChronicleMilestones,
            trailing: [
              Text(
                l10n.chatTimelineMoved(events.length),
                style: theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary),
              ),
            ],
          ),
          const SizedBox(height: 4),
          _Clamped(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final e in events.take(_shown)) _EventRow(e, full: read, onTap: () => onTask(e))],
            ),
          ),
          if (hidden > 0)
            ExpandReveal(
              open: read,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final e in events.skip(_shown)) _EventRow(e, full: true, onTap: () => onTask(e))],
              ),
            ),
          if (hidden > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: _MoreToggle(
                open: read,
                label: read ? l10n.chatTimelineShowLess : l10n.chatTimelineShowMore(hidden),
                onTap: onRead,
              ),
            ),
        ],
      ),
    );
  }
}

/// What a discussion is about, in a few words.
String _targetLabel(L10n l10n, TimelineView view, TimelineAnnotation note) {
  final target = note.target;
  if (target.kind == 'report') {
    final report = view.report(target.reportId!);
    return report == null ? l10n.chatTimelineChronicleReports : _reportName(l10n, report);
  }
  final tree = view.tree(target.treeId!);
  if (target.kind == 'tree') return tree?.title ?? l10n.chatTimelineMsgPlan;
  return tree?.task(target.taskId!)?.title ?? l10n.chatTimelineMsgTask;
}

/// Where a discussion stands: a pause or resume's receipt, answered, or
/// waiting for the agent.
class _NoteState extends StatelessWidget {
  const _NoteState(this.note);

  final TimelineAnnotation note;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (note.control case final control?) return _Receipt(control: control);
    return note.reply == null
        ? _Badge(l10n.chatTimelineAwaitingReply, color: _talkColor(context))
        : _Badge(l10n.chatTimelineOutcomeAnswered, color: DshColors.of(context).success);
  }
}

/// A discussion: what it is about and where it stands, your words, and the
/// agent's reply; the whole of both on a tap.
class _DiscussionCard extends StatelessWidget {
  const _DiscussionCard({
    required this.note,
    required this.view,
    required this.read,
    required this.onRead,
    this.onTarget,
  });

  final TimelineAnnotation note;
  final TimelineView view;
  final bool read;
  final VoidCallback onRead;

  /// Opens the task or report it is about.
  final VoidCallback? onTarget;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final reply = note.reply;
    final body = theme.textTheme.bodyMedium!.copyWith(height: 1.45);
    final answer = theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary, height: 1.5);
    return _Card(
      tint: _talkColor(context),
      accent: _talkColor(context).withValues(alpha: reply == null ? 0.75 : 0.3),
      onTap: onRead,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 22,
            child: Row(
              children: [
                Icon(AppIcons.chat, size: 13, color: _talkColor(context)),
                const SizedBox(width: 5),
                Text(
                  l10n.chatTimelineChronicleDiscussions,
                  style: theme.textTheme.titleSmall!.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onTarget,
                    child: Text(
                      _targetLabel(l10n, view, note),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall!.copyWith(
                        color: onTarget == null ? dsh.textTertiary : colors.primary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _NoteState(note),
              ],
            ),
          ),
          const SizedBox(height: 6),
          _Clamped(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(note.text, maxLines: read ? null : 3, overflow: read ? null : TextOverflow.ellipsis, style: body),
                if (reply != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Transform.flip(
                          flipX: true,
                          child: Icon(AppIcons.reply, size: 12, color: dsh.textTertiary),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          reply.text,
                          maxLines: read ? null : 2,
                          overflow: read ? null : TextOverflow.ellipsis,
                          style: answer,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
