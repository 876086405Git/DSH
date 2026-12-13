// A radar: one spoke per category, rings for the scale, a soft polygon per
// series. The rings carry no numbers (they sat on the shapes): a touch on a
// spoke reads every series there.

part of 'dsh_ui_chart.dart';

/// Room for a radar and the names around it, when the card picks the size.
const _radarHeight = 248.0;

/// The rings: the model's `min` / `max` in four steps, or nice ticks over
/// the data (from 0).
List<double> _radarTicks(DshUiChart chart) {
  final values = [
    for (final s in chart.series)
      for (final v in s.values) ?v,
  ];
  final lo = chart.min ?? (values.isEmpty ? 0.0 : math.min(0.0, values.reduce(math.min)));
  var hi = chart.max ?? (values.isEmpty ? 1.0 : math.max(lo, values.reduce(math.max)));
  // A set min at or above every value: the rings still run up from it.
  if (chart.max == null && hi <= lo) hi = _finiteAbove(lo);
  if ((chart.min != null || chart.max != null) && hi > lo) {
    return [for (var i = 0; i <= 4; i++) _mix(lo, hi, i / 4)];
  }
  return dshUiNiceTicks(lo, hi);
}

List<double> _radarScale(DshUiChart chart) {
  final ticks = _radarTicks(chart);
  return [ticks.first, ticks.last];
}

extension on _DshUiChartViewState {
  Widget _radar(BuildContext context, _Styles styles) {
    final chart = _chart;
    return SizedBox(
      height: widget.height ?? _radarHeight,
      child: LayoutBuilder(
        builder: (context, box) {
          final geo = _cached(box.biggest, styles, () => _RadarGeometry(chart, box.biggest, styles));
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _toggle(geo.axisAt(d.localPosition)),
            onHorizontalDragStart: (d) => _select(geo.axisAt(d.localPosition) ?? _active),
            onHorizontalDragUpdate: (d) => _select(geo.axisAt(d.localPosition) ?? _active),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(child: CustomPaint(painter: _RadarPainter(geo, styles, _active, _motion))),
                ),
                if (_active case final index?)
                  _tooltip(
                    context,
                    anchor: geo.end(index).dx,
                    below: geo.end(index).dy + 14,
                    above: geo.end(index).dy - 14,
                    width: box.maxWidth,
                    title: chart.categories[index],
                    rows: _categoryRows(context, index),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _RadarGeometry implements _Disposable {
  _RadarGeometry(this.chart, Size size, _Styles styles) {
    ticks = _radarTicks(chart);
    scale = [ticks.first, ticks.last];
    final n = chart.categories.length;
    labels = [
      for (final c in chart.categories) styles.text(c, styles.category, maxWidth: math.max(40, size.width * 0.26)),
    ];
    final widest = labels.fold<double>(0, (w, p) => math.max(w, p.width));
    final lineHeight = labels.isEmpty ? 14.0 : labels.first.height;
    center = size.center(Offset.zero);
    radius = math.max(24.0, math.min(size.width / 2 - widest - 10, size.height / 2 - lineHeight - 8));
    directions = [
      for (var i = 0; i < n; i++)
        Offset(math.cos(-math.pi / 2 + 2 * math.pi * i / n), math.sin(-math.pi / 2 + 2 * math.pi * i / n)),
    ];
    // A name sits off its spoke's end, on the side the spoke points to.
    labelAt = [
      for (var i = 0; i < n; i++)
        () {
          final d = directions[i];
          final p = labels[i];
          final anchor = center + d * (radius + 8);
          final dx = d.dx > 0.25 ? anchor.dx : (d.dx < -0.25 ? anchor.dx - p.width : anchor.dx - p.width / 2);
          final dy = d.dy > 0.25 ? anchor.dy : (d.dy < -0.25 ? anchor.dy - p.height : anchor.dy - p.height / 2);
          return Offset(dx, dy);
        }(),
    ];
  }

  final DshUiChart chart;
  late final List<double> ticks;

  /// [lo, hi] of the rings.
  late final List<double> scale;
  late final List<TextPainter> labels;
  late final Offset center;
  late final double radius;
  late final List<Offset> directions;
  late final List<Offset> labelAt;

  Offset end(int i) => center + directions[i] * radius;

  /// The spoke nearest a touch on the radar.
  int? axisAt(Offset p) {
    final d = p - center;
    if (d.distance > radius + 32 || directions.isEmpty) return null;
    var angle = math.atan2(d.dy, d.dx) + math.pi / 2;
    if (angle < 0) angle += 2 * math.pi;
    return (angle / (2 * math.pi / directions.length)).round() % directions.length;
  }

  @override
  void dispose() {
    _disposePainters(labels);
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter(this.geo, this.styles, this.active, this.motion) : super(repaint: motion.listenable);

  final _RadarGeometry geo;
  final _Styles styles;
  final int? active;
  final _Motion motion;

  @override
  void paint(Canvas canvas, Size size) {
    final (chart, scale) = motion.at(geo.chart, geo.scale);
    final lo = scale[0];
    final center = geo.center;
    final dirs = geo.directions;
    final n = dirs.length;
    double reach(double v) => geo.radius * _fraction(v, lo, scale[1]).clamp(0.0, 1.05);
    final grid = Paint()
      ..color = styles.grid
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75;
    // The rings carry no numbers: they stay put while a range glides, the
    // outer one on the spokes' ends.
    final first = geo.ticks.first;
    final range = geo.ticks.last - first;
    for (var k = 1; k < geo.ticks.length; k++) {
      final r = range <= 0 ? 0.0 : geo.radius * _fraction(geo.ticks[k], first, geo.ticks.last);
      if (r <= 0) continue;
      final ring = Path()..moveTo(center.dx + dirs[0].dx * r, center.dy + dirs[0].dy * r);
      for (var i = 1; i < n; i++) {
        ring.lineTo(center.dx + dirs[i].dx * r, center.dy + dirs[i].dy * r);
      }
      canvas.drawPath(ring..close(), grid);
    }
    for (var i = 0; i < n; i++) {
      canvas.drawLine(center, geo.end(i), grid);
      geo.labels[i].paint(canvas, geo.labelAt[i]);
    }
    if (active case final a?) {
      canvas.drawLine(
        center,
        geo.end(a),
        Paint()
          ..color = styles.guide
          ..strokeWidth = 1,
      );
    }
    final grow = motion.grow.value;
    final fill = Paint();
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.75
      ..strokeJoin = StrokeJoin.round;
    final dot = Paint();
    // One series fills more; several stay light so each shows through.
    final alpha = chart.series.length == 1 ? 0.18 : 0.1;
    for (var s = 0; s < chart.series.length; s++) {
      final values = chart.series[s].values;
      final color = styles.series(s);
      final shape = Path();
      for (var i = 0; i < n; i++) {
        final p = center + dirs[i] * reach(values[i] ?? lo) * grow;
        if (i == 0) {
          shape.moveTo(p.dx, p.dy);
        } else {
          shape.lineTo(p.dx, p.dy);
        }
      }
      shape.close();
      canvas.drawPath(shape, fill..color = color.withValues(alpha: alpha));
      canvas.drawPath(shape, stroke..color = color);
      for (var i = 0; i < n; i++) {
        final v = values[i];
        if (v == null) continue;
        final p = center + dirs[i] * reach(v) * grow;
        final r = active == i ? 4.0 : 2.5;
        canvas.drawCircle(p, r + 1.5, dot..color = styles.surface);
        canvas.drawCircle(p, r, dot..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) =>
      old.geo != geo || old.active != active || old.styles != styles || !old.motion.same(motion);
}
