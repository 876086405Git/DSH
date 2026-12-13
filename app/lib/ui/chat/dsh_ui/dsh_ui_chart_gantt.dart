// A gantt chart: a row per task with its name on the left and a bar over a
// time axis (its done part solid, the rest faint), milestones as diamonds, a
// line at today. The axis picks hours, days, weeks, months or years for the
// room it has; many rows scroll under it.

part of 'dsh_ui_chart.dart';

/// A task's row, when the card picks the size.
const _ganttRow = 28.0;

/// Rows a card shows before the rest scroll.
const _ganttVisible = 10;

const _hourMs = 3.6e6;
const _dayMs = 8.64e7;

double _ms(DateTime t) => t.millisecondsSinceEpoch.toDouble();

DateTime _at(double ms) => DateTime.fromMillisecondsSinceEpoch(ms.round(), isUtc: true);

/// [from, to] drawn, in milliseconds: the first start to the last end with a
/// little room either side.
List<double> _ganttScale(DshUiChart chart) {
  final g = chart.gantt!;
  var lo = double.infinity;
  var hi = double.negativeInfinity;
  for (final t in g.tasks) {
    lo = math.min(lo, _ms(t.start));
    hi = math.max(hi, _ms(t.end));
  }
  if (hi <= lo) hi = lo + (g.timed ? _hourMs : _dayMs);
  final pad = (hi - lo) * 0.03;
  return [lo - pad, hi + pad];
}

/// How wide a gantt chart reads well at, for a page that can scroll it:
/// hours, days or weeks given room enough to tell apart.
double dshUiGanttWidth(DshUiChart chart, double viewport) {
  final scale = _ganttScale(chart);
  final days = (scale[1] - scale[0]) / _dayMs;
  final perDay = chart.gantt!.timed && days <= 3 ? 24 * 24.0 : (days <= 45 ? 20.0 : (days <= 120 ? 8.0 : 3.0));
  return math.max(viewport, viewport * 0.3 + days * perDay);
}

DateFormat? _format(String pattern) {
  try {
    return DateFormat(pattern, appL10n.localeName);
  } on Object {
    return null;
  }
}

/// Ticks over [lo]..[hi] (milliseconds) at least [gap] pixels apart over
/// [width]: on the hour, at midnight, on Mondays, on the first of a month or
/// of a year, each with its name.
List<(double, String)> _timeTicks(double lo, double hi, double width, {required bool timed, double gap = 52}) {
  final perMs = width / math.max(1, hi - lo);
  // (step in ms, roughly), kind, count.
  const units = [
    (_hourMs, 'h', 1),
    (2 * _hourMs, 'h', 2),
    (3 * _hourMs, 'h', 3),
    (6 * _hourMs, 'h', 6),
    (12 * _hourMs, 'h', 12),
    (_dayMs, 'd', 1),
    (2 * _dayMs, 'd', 2),
    (7 * _dayMs, 'w', 1),
    (14 * _dayMs, 'w', 2),
    (30.44 * _dayMs, 'm', 1),
    (91.3 * _dayMs, 'm', 3),
    (182.6 * _dayMs, 'm', 6),
    (365.25 * _dayMs, 'y', 1),
    (5 * 365.25 * _dayMs, 'y', 5),
  ];
  var (_, kind, count) = units.last;
  for (final (ms, k, n) in units) {
    if (k == 'h' && !timed) continue;
    if (ms * perMs >= gap) {
      (kind, count) = (k, n);
      break;
    }
  }
  final first = _at(lo);
  var t = switch (kind) {
    'h' => DateTime.utc(first.year, first.month, first.day, first.hour - first.hour % count),
    'd' => DateTime.utc(first.year, first.month, first.day),
    'w' => DateTime.utc(first.year, first.month, first.day - (first.weekday - 1)),
    'm' => DateTime.utc(first.year, first.month - (first.month - 1) % count),
    _ => DateTime.utc(first.year - first.year % count),
  };
  final month = _format('MMM');
  final ticks = <(double, String)>[];
  for (var i = 0; i < 400 && _ms(t) <= hi; i++) {
    if (_ms(t) >= lo) {
      final label = switch (kind) {
        'h' when t.hour == 0 => dshUiDateLabel(t),
        'h' => '${t.hour.toString().padLeft(2, '0')}:00',
        'd' || 'w' => dshUiDateLabel(t),
        'm' when t.month == 1 => '${t.year}',
        'm' => month?.format(t) ?? '${t.month}',
        _ => '${t.year}',
      };
      ticks.add((_ms(t), label));
    }
    t = switch (kind) {
      'h' => t.add(Duration(hours: count)),
      'd' => DateTime.utc(t.year, t.month, t.day + count),
      'w' => DateTime.utc(t.year, t.month, t.day + 7 * count),
      'm' => DateTime.utc(t.year, t.month + count),
      _ => DateTime.utc(t.year + count),
    };
  }
  return ticks;
}

/// Now, as the wall-clock time the plan's times are kept in.
DateTime _wallNow() {
  final now = clock.now();
  return DateTime.utc(now.year, now.month, now.day, now.hour, now.minute);
}

class _GanttGeometry implements _Disposable {
  _GanttGeometry(this.chart, double width, this.row, this.axisHeight, _Styles styles, {double? viewport}) {
    final g = chart.gantt!;
    scale = _ganttScale(chart);
    // The names stay at the page's left edge as a wide plan scrolls: kept to
    // part of what shows at once (cut short), so the bars keep their room.
    final shown = math.min(width, viewport ?? width);
    names = [for (final t in g.tasks) styles.text(t.name, styles.label, maxWidth: math.min(width * 0.32, shown * 0.4))];
    final nameWidth = names.fold<double>(0, (w, p) => math.max(w, p.width));
    left = nameWidth > 0 ? nameWidth + 12 : 0;
    right = math.max(left + 24, width - 8);
    ticks = [
      for (final (at, label) in _timeTicks(scale[0], scale[1], right - left, timed: g.timed))
        (at, styles.text(label, styles.tick)),
    ];
    final groups = g.groups;
    final neutral = Color.lerp(styles.surface, styles.ink, 0.45)!;
    colors = [
      for (final t in g.tasks)
        groups.isEmpty ? styles.series(0) : (t.group == null ? neutral : styles.series(groups.indexOf(t.group!))),
    ];
    progress = [
      for (final t in g.tasks) t.progress == null ? null : styles.text(_percentText(t.progress!), styles.tick),
    ];
    // Today: as given, else now while the plan runs.
    final (from, to) = (_ms(dshUiGanttSpan(g).$1), scale[1]);
    final now = g.showToday ? _ms(g.today ?? _wallNow()) : null;
    today = now != null && (g.today != null || (now >= from && now <= to)) ? now : null;
    todayLabel = styles.text(
      appL10n.viewChartToday,
      styles.tick.copyWith(color: styles.primary, fontWeight: FontWeight.w600),
    );
  }

  final DshUiChart chart;
  final double row;
  final double axisHeight;
  late final List<double> scale;
  late final List<TextPainter> names;

  /// Where the time axis runs, across the width.
  late final double left;
  late final double right;
  late final List<(double, TextPainter)> ticks;
  late final List<Color> colors;
  late final List<TextPainter?> progress;
  late final double? today;
  late final TextPainter todayLabel;

  double get content => row * chart.gantt!.tasks.length;

  double get barHeight => math.min(row * 0.5, 14);

  double x(double ms, List<double> scale) {
    final span = scale[1] - scale[0];
    return span <= 0 ? left : left + (ms - scale[0]) / span * (right - left);
  }

  int? rowAt(double dy) {
    final n = chart.gantt!.tasks.length;
    if (n == 0) return null;
    return (dy / row).floor().clamp(0, n - 1);
  }

  @override
  void dispose() {
    _disposePainters(names);
    for (final (_, label) in ticks) {
      label.dispose();
    }
    _disposePainters(progress);
    todayLabel.dispose();
  }
}

/// How far the page has scrolled sideways (0 without a pinned scroll).
double _offsetOf(ScrollController? scroll, double width) {
  if (scroll == null || !scroll.hasClients || !scroll.position.hasPixels) return 0;
  return scroll.position.pixels.clamp(0.0, width);
}

extension on _DshUiChartViewState {
  Widget _gantt(BuildContext context, _Styles styles) {
    final chart = _chart;
    final n = chart.gantt!.tasks.length;
    // l10n:keep font height measurement sample
    final axisHeight = styles.textHeight('09', styles.tick) + 12;
    final fill = widget.height;
    final double row;
    final double body;
    if (fill == null) {
      row = _ganttRow;
      body = row * math.min(n, _ganttVisible);
    } else {
      final room = math.max(0.0, fill - axisHeight);
      row = (room / n).clamp(22.0, 40.0).toDouble();
      body = math.min(room, row * n);
    }
    return SizedBox(
      height: axisHeight + body,
      child: LayoutBuilder(
        builder: (context, box) {
          final geo = _cached(
            Size(box.maxWidth, row),
            styles,
            () => _GanttGeometry(chart, box.maxWidth, row, axisHeight, styles, viewport: widget.viewport),
          );
          final pinned = widget.pinned;
          final rows = SizedBox(
            height: geo.content,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => _toggle(geo.rowAt(d.localPosition.dy)),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(painter: _GanttPainter(geo, styles, _active, _motion, pinned)),
                    ),
                  ),
                  if (_active case final index?)
                    () {
                      final task = chart.gantt!.tasks[index];
                      final x0 = geo.x(_ms(task.start), geo.scale);
                      final x1 = geo.x(_ms(task.end), geo.scale);
                      return _tooltip(
                        context,
                        anchor: (x0 + x1) / 2,
                        below: (index + 1) * row,
                        above: index * row,
                        width: box.maxWidth,
                        title: [task.name, ?task.group].where((s) => s.isNotEmpty).join(' · '),
                        rows: _ganttRows(context, geo, index),
                      );
                    }(),
                ],
              ),
            ),
          );
          return Column(
            children: [
              SizedBox(
                height: axisHeight,
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: Size(box.maxWidth, axisHeight),
                    painter: _GanttAxisPainter(geo, styles, _motion, pinned),
                  ),
                ),
              ),
              SizedBox(
                height: body,
                child: geo.content > body + 0.5 ? SingleChildScrollView(child: rows) : rows,
              ),
            ],
          );
        },
      ),
    );
  }

  List<_TipRow> _ganttRows(BuildContext context, _GanttGeometry geo, int index) {
    final g = _chart.gantt!;
    final task = g.tasks[index];
    final l10n = context.l10n;
    final color = geo.colors[index];
    if (task.milestone) {
      return [
        _TipRow(
          color: color,
          shape: _KeyShape.square,
          value: dshUiDateLabel(task.start, timed: g.timed),
          name: l10n.viewChartMilestone,
        ),
      ];
    }
    // A plan of whole days ends on its last day, not at midnight after it.
    final end = dshUiGanttLastDay(g, task);
    final year = task.start.year != end.year;
    final length = task.end.difference(task.start);
    final duration = !g.timed || length.inMinutes % (24 * 60) == 0 && length.inDays >= 2
        ? l10n.viewChartDayCount(length.inDays)
        : l10n.viewChartHoursText(formatDshUiNumber(length.inMinutes / 60));
    return [
      _TipRow(
        color: color,
        shape: _KeyShape.square,
        value: l10n.viewChartDateRange(
          dshUiDateLabel(task.start, timed: g.timed, year: year),
          dshUiDateLabel(end, timed: g.timed, year: year),
        ),
        name: duration,
      ),
      if (task.progress case final p?) _TipRow(value: _percentText(p), name: l10n.viewChartProgress),
    ];
  }
}

class _GanttPainter extends CustomPainter {
  _GanttPainter(this.geo, this.styles, this.active, this.motion, this.pinned)
    : super(repaint: Listenable.merge([motion.listenable, ?pinned]));

  final _GanttGeometry geo;
  final _Styles styles;
  final int? active;
  final _Motion motion;
  final ScrollController? pinned;

  @override
  void paint(Canvas canvas, Size size) {
    final (chart, scale) = motion.at(geo.chart, geo.scale);
    final tasks = chart.gantt!.tasks;
    final row = geo.row;
    final grow = motion.grow.value;
    if (active case final a?) {
      canvas.drawRect(Rect.fromLTWH(0, row * a, size.width, row), Paint()..color = styles.guide.withValues(alpha: 0.1));
    }
    final grid = Paint()
      ..color = styles.grid
      ..strokeWidth = 0.5;
    for (final (at, _) in geo.ticks) {
      final x = geo.x(at, scale);
      if (x < geo.left - 0.5 || x > geo.right + 0.5) continue;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    final h = geo.barHeight;
    final paint = Paint();
    for (var i = 0; i < tasks.length; i++) {
      final task = tasks[i];
      final mid = row * i + row / 2;
      final dim = styles.fadeUnselected && active != null && active != i;
      final color = geo.colors[i].withValues(alpha: dim ? 0.3 : 1);
      final x0 = geo.x(_ms(task.start), scale);
      if (task.milestone) {
        final r = math.min(row * 0.24, 6.5) * grow;
        canvas.drawPath(
          Path()
            ..moveTo(x0, mid - r)
            ..lineTo(x0 + r, mid)
            ..lineTo(x0, mid + r)
            ..lineTo(x0 - r, mid)
            ..close(),
          paint..color = color,
        );
        continue;
      }
      // Drawn out from its start as the chart first grows.
      final x1 = x0 + math.max(2.0, geo.x(_ms(task.end), scale) - x0) * grow;
      final bar = RRect.fromLTRBR(x0, mid - h / 2, x1, mid + h / 2, Radius.circular(math.min(4, h / 2)));
      if (task.progress case final p?) {
        canvas.drawRRect(bar, paint..color = color.withValues(alpha: color.a * (styles.dark ? 0.32 : 0.26)));
        if (p > 0) {
          canvas.save();
          canvas.clipRect(Rect.fromLTRB(x0, mid - h, x0 + (x1 - x0) * p, mid + h));
          canvas.drawRRect(bar, paint..color = color);
          canvas.restore();
        }
        final label = geo.progress[i];
        if (label != null && grow >= 1 && x1 + 4 + label.width <= size.width) {
          label.paint(canvas, Offset(x1 + 4, mid - label.height / 2));
        }
      } else {
        canvas.drawRRect(bar, paint..color = color);
      }
    }
    if (geo.today case final today?) {
      final x = geo.x(today, scale);
      if (x >= geo.left && x <= geo.right) {
        canvas.drawLine(
          Offset(x, 0),
          Offset(x, size.height),
          Paint()
            ..color = styles.primary.withValues(alpha: 0.85)
            ..strokeWidth = 1.25,
        );
      }
    }
    // The names, over a strip of card at the page's left edge.
    final offset = _offsetOf(pinned, size.width);
    if (pinned != null) {
      canvas.drawRect(Rect.fromLTWH(offset, 0, geo.left, size.height), Paint()..color = styles.surface);
      if (active case final a?) {
        canvas.drawRect(
          Rect.fromLTWH(offset, row * a, geo.left, row),
          Paint()..color = styles.guide.withValues(alpha: 0.1),
        );
      }
    }
    for (var i = 0; i < geo.names.length; i++) {
      final name = geo.names[i];
      name.paint(canvas, Offset(offset, row * i + row / 2 - name.height / 2));
    }
  }

  @override
  bool shouldRepaint(_GanttPainter old) =>
      old.geo != geo ||
      old.active != active ||
      old.styles != styles ||
      old.pinned != pinned ||
      !old.motion.same(motion);
}

/// The time axis above the rows (it stays while they scroll).
class _GanttAxisPainter extends CustomPainter {
  _GanttAxisPainter(this.geo, this.styles, this.motion, this.pinned)
    : super(repaint: Listenable.merge([motion.listenable, ?pinned]));

  final _GanttGeometry geo;
  final _Styles styles;
  final _Motion motion;
  final ScrollController? pinned;

  @override
  void paint(Canvas canvas, Size size) {
    final (_, scale) = motion.at(geo.chart, geo.scale);
    final offset = _offsetOf(pinned, size.width);
    // Today's pill, where it goes: the dates give way to it.
    Rect? pill;
    if (geo.today case final today?) {
      final x = geo.x(today, scale);
      if (x >= geo.left && x <= geo.right) {
        final label = geo.todayLabel;
        final around = Rect.fromCenter(
          center: Offset(x, size.height / 2 - 1),
          width: label.width + 8,
          height: label.height + 2,
        );
        pill = around.translate(
          (around.left < geo.left ? geo.left - around.left : 0) +
              (around.right > size.width ? size.width - around.right : 0),
          0,
        );
      }
    }
    var after = double.negativeInfinity;
    for (final (at, label) in geo.ticks) {
      final x = geo.x(at, scale);
      if (x < geo.left - 0.5 || x > geo.right + 0.5) continue;
      // Each name just right of its line; one that would touch the last, run
      // off the end or run into today's pill is left out.
      final dx = x + 3;
      if (dx < after + 6 || dx + label.width > size.width) continue;
      if (pill != null && dx < pill.right + 4 && dx + label.width > pill.left - 4) continue;
      label.paint(canvas, Offset(dx, (size.height - label.height) / 2 - 1));
      after = dx + label.width;
    }
    canvas.drawLine(
      Offset(geo.left, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      Paint()
        ..color = styles.baseline
        ..strokeWidth = 1,
    );
    if (pill case final at?) {
      final round = RRect.fromRectAndRadius(at, Radius.circular(at.height / 2));
      canvas.drawRRect(round, Paint()..color = styles.surface);
      canvas.drawRRect(round, Paint()..color = styles.primary.withValues(alpha: 0.12));
      geo.todayLabel.paint(canvas, Offset(at.left + 4, at.top + 1));
    }
    if (pinned != null) {
      canvas.drawRect(Rect.fromLTWH(offset, 0, geo.left, size.height), Paint()..color = styles.surface);
    }
  }

  @override
  bool shouldRepaint(_GanttAxisPainter old) =>
      old.geo != geo || old.styles != styles || old.pinned != pinned || !old.motion.same(motion);
}

String _ganttSemantics(DshUiChart chart) {
  final g = chart.gantt!;
  return [
    for (final t in g.tasks)
      if (t.milestone)
        appL10n.viewChartMilestoneSemantics(t.name, dshUiDateLabel(t.start, timed: g.timed))
      else
        [
          appL10n.viewChartTaskSemantics(
            t.name,
            dshUiDateLabel(t.start, timed: g.timed),
            dshUiDateLabel(dshUiGanttLastDay(g, t), timed: g.timed),
          ),
          if (t.progress case final p?) appL10n.viewChartProgressSemantics(_percentText(p)),
        ].join(appL10n.viewListSeparator),
  ].join(appL10n.viewSemicolonSeparator);
}
