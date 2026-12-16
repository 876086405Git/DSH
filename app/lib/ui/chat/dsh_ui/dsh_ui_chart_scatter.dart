// Points on two numeric axes; with sizes, bubbles (sized by area); with
// `trend`, a least-squares line per series.

part of 'dsh_ui_chart.dart';

(List<double>, List<double>, double) _scatterAxes(DshUiChart chart) {
  final xs = <double>[];
  final ys = <double>[];
  var size = 0.0;
  for (final s in chart.series) {
    for (final p in s.points) {
      xs.add(p.x);
      ys.add(p.y);
      if (p.size case final z?) size = math.max(size, z);
    }
  }
  return (dshUiValueAxis(xs, zero: false), dshUiValueAxis(ys, zero: false), size);
}

/// [x lo, x hi, y lo, y hi, largest size].
List<double> _scatterScale(DshUiChart chart) {
  final (x, y, size) = _scatterAxes(chart);
  return [x.first, x.last, y.first, y.last, size];
}

/// Least squares: (slope, intercept); null when x does not vary.
(double, double)? _fit(List<DshUiPoint> points) {
  if (points.length < 2 || points.every((p) => p.x == points.first.x)) return null;
  var sx = 0.0;
  var sy = 0.0;
  for (final p in points) {
    sx += p.x;
    sy += p.y;
  }
  final mx = sx / points.length;
  final my = sy / points.length;
  var sxx = 0.0;
  var sxy = 0.0;
  for (final p in points) {
    final dx = p.x - mx;
    sxx += dx * dx;
    sxy += dx * (p.y - my);
  }
  if (sxx <= 0 || !sxx.isFinite || !sxy.isFinite) return null;
  final slope = sxy / sxx;
  return (slope, my - slope * mx);
}

extension on _DshUiChartViewState {
  Widget _scatter(BuildContext context, _Styles styles) {
    final chart = _chart;
    final axisStyle = Theme.of(context).textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary);
    final yTitle = _axisTitle(chart.yLabel, chart.unit);
    final xTitle = _axisTitle(chart.xLabel, chart.xUnit);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (yTitle != null) ...[
          Text(yTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: axisStyle),
          const SizedBox(height: 4),
        ],
        SizedBox(
          height: widget.height ?? DshUiMetrics.chartHeight,
          child: LayoutBuilder(
            builder: (context, box) {
              final geo = _cached(box.biggest, styles, () => _ScatterGeometry(chart, box.biggest, styles));
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => _toggle(geo.pointAt(d.localPosition, _motion)),
                // Sliding a finger walks from point to point; between them
                // the last one stays.
                onHorizontalDragStart: (d) => _select(geo.pointAt(d.localPosition, _motion, reach: 48) ?? _active),
                onHorizontalDragUpdate: (d) => _select(geo.pointAt(d.localPosition, _motion, reach: 48) ?? _active),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: CustomPaint(painter: _ScatterPainter(geo, styles, _active, _motion)),
                      ),
                    ),
                    if (_active case final index?) _scatterTip(context, geo, index, box.maxWidth),
                  ],
                ),
              );
            },
          ),
        ),
        if (xTitle != null) ...[
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerRight,
            child: Text(xTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: axisStyle),
          ),
        ],
      ],
    );
  }

  Widget _scatterTip(BuildContext context, _ScatterGeometry geo, int index, double width) =>
      AnimatedBuilder(animation: _morphed, builder: (context, _) => _scatterTipAt(context, geo, index, width));

  /// The readout of point [index] (its final values), held to where the
  /// point is drawn now (it moves in a glide).
  Widget _scatterTipAt(BuildContext context, _ScatterGeometry geo, int index, double width) {
    final chart = _chart;
    final (s, p) = geo.locate(index);
    final (shown, scale) = _motion.at(chart, geo.scale);
    final (_, now) = geo.locate(index, shown);
    final c = geo.center(now, scale);
    final r = geo.radius(now, scale[4]);
    final many = chart.series.length > 1;
    final name = chart.series[s].name ?? (many ? context.l10n.viewChartSeries(s + 1) : null);
    return _tooltip(
      context,
      anchor: c.dx,
      below: c.dy + r + 10,
      above: c.dy - r - 10,
      width: width,
      title: p.label ?? name,
      rows: [
        _TipRow(
          color: many ? DshUiPalette.of(context)[s % DshUiPalette.of(context).length] : null,
          shape: _KeyShape.dot,
          value: dshUiWithUnit(p.x, chart.xUnit),
          name: chart.xLabel ?? context.l10n.viewChartX,
        ),
        _TipRow(value: dshUiWithUnit(p.y, chart.unit), name: chart.yLabel ?? context.l10n.viewChartY),
        if (p.size case final size?) _TipRow(value: formatDshUiNumber(size), name: context.l10n.viewChartSize),
      ],
    );
  }
}

class _ScatterGeometry implements _Disposable {
  _ScatterGeometry(this.chart, Size size, _Styles styles) {
    final (xt, yt, maxSize) = _scatterAxes(chart);
    xTicks = xt;
    yTicks = yt;
    scale = [xt.first, xt.last, yt.first, yt.last, maxSize];
    yLabels = [for (final label in dshUiAxisLabels(yt)) styles.text(label, styles.tick)];
    xLabels = [for (final label in dshUiAxisLabels(xt)) styles.text(label, styles.tick)];
    final labelWidth = yLabels.fold<double>(0, (w, p) => math.max(w, p.width));
    plot = Rect.fromLTRB(labelWidth + 8, 8, size.width - 2, size.height - xLabels.first.height - 8);
    // x labels that would touch: every other one (or fewer).
    final widest = xLabels.fold<double>(0, (w, p) => math.max(w, p.width));
    final gap = plot.width / math.max(1, xt.length - 1);
    // No room to draw in: the first label only.
    xEvery = gap > 0 ? math.max(1, ((widest + 8) / gap).ceil()) : math.max(1, xt.length);
    count = chart.series.fold(0, (n, s) => n + s.points.length);
    // Many points: smaller and see-through, so where they crowd shows.
    dot = count <= 40 ? 4.0 : (count <= 120 ? 3.25 : 2.5);
    bubble = chart.bubble;
    maxRadius = (math.min(plot.width, plot.height) * 0.12).clamp(10.0, 32.0);
    final labelled = chart.series.fold(0, (n, s) => n + s.points.where((p) => p.label != null).length);
    pointLabels = labelled > 0 && labelled <= 16
        ? [
            for (final s in chart.series)
              for (final p in s.points) p.label == null ? null : styles.text(p.label!, styles.category, maxWidth: 96),
          ]
        : const [];
  }

  final DshUiChart chart;
  late final List<double> xTicks;
  late final List<double> yTicks;

  /// [x lo, x hi, y lo, y hi, largest size].
  late final List<double> scale;
  late final List<TextPainter> xLabels;
  late final List<TextPainter> yLabels;
  late final Rect plot;
  late final int xEvery;
  late final int count;
  late final double dot;
  late final bool bubble;
  late final double maxRadius;

  /// Each point's label (counted across series) when there are few.
  late final List<TextPainter?> pointLabels;

  _Scale xs(List<double> scale) => _Scale(scale[0], scale[1], plot.left, plot.right);
  _Scale ys(List<double> scale) => _Scale(scale[2], scale[3], plot.bottom, plot.top);

  Offset center(DshUiPoint p, List<double> scale) => Offset(xs(scale)(p.x), ys(scale)(p.y));

  /// A bubble's area grows with its size.
  double radius(DshUiPoint p, double largest) {
    final size = p.size;
    if (!bubble) return dot;
    if (size == null || largest <= 0) return 3;
    return math.max(3, maxRadius * math.sqrt(size / largest));
  }

  /// The series and point at [index], in [shown] (a frame of a glide) or
  /// in the chart.
  (int, DshUiPoint) locate(int index, [DshUiChart? shown]) {
    final series = (shown ?? chart).series;
    var i = index;
    for (var s = 0; s < series.length; s++) {
      final points = series[s].points;
      if (i < points.length) return (s, points[i]);
      i -= points.length;
    }
    throw RangeError.index(index, this);
  }

  /// The point under [at] (counted across series), where [motion] draws it
  /// now: the nearest within [reach] of its edge.
  int? pointAt(Offset at, _Motion motion, {double reach = 20}) {
    final (shown, scale) = motion.at(chart, this.scale);
    int? best;
    var bestDistance = reach;
    var i = 0;
    for (final s in shown.series) {
      for (final p in s.points) {
        final d = (center(p, scale) - at).distance - radius(p, scale[4]);
        if (d < bestDistance) {
          best = i;
          bestDistance = d;
        }
        i++;
      }
    }
    return best;
  }

  @override
  void dispose() {
    _disposePainters(xLabels);
    _disposePainters(yLabels);
    _disposePainters(pointLabels);
  }
}

class _ScatterPainter extends CustomPainter {
  _ScatterPainter(this.geo, this.styles, this.active, this.motion) : super(repaint: motion.listenable);

  final _ScatterGeometry geo;
  final _Styles styles;
  final int? active;
  final _Motion motion;

  @override
  void paint(Canvas canvas, Size size) {
    final (chart, scale) = motion.at(geo.chart, geo.scale);
    final plot = geo.plot;
    final x = geo.xs(scale);
    final y = geo.ys(scale);
    final grid = Paint()
      ..color = styles.grid
      ..strokeWidth = 0.5;
    for (var i = 0; i < geo.yTicks.length; i++) {
      final at = y(geo.yTicks[i]);
      if (!y.shows(at)) continue;
      canvas.drawLine(Offset(plot.left, at), Offset(plot.right, at), grid);
      final label = geo.yLabels[i];
      label.paint(canvas, Offset(plot.left - 8 - label.width, at - label.height / 2));
    }
    for (var i = 0; i < geo.xTicks.length; i += geo.xEvery) {
      final at = x(geo.xTicks[i]);
      if (!x.shows(at)) continue;
      final label = geo.xLabels[i];
      final dx = (at - label.width / 2).clamp(0.0, math.max(0.0, size.width - label.width)).toDouble();
      label.paint(canvas, Offset(dx, plot.bottom + 8));
    }
    canvas.drawLine(
      Offset(plot.left, plot.bottom),
      Offset(plot.right, plot.bottom),
      Paint()
        ..color = styles.baseline
        ..strokeWidth = 1,
    );

    final grow = motion.grow.value;
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(plot.left - geo.dot, 0, size.width, plot.bottom + geo.dot));
    // Trend lines stay in the plot; bubbles and the focus ring show whole.
    if (chart.trend) {
      final line = Paint()
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round;
      for (var s = 0; s < chart.series.length; s++) {
        final points = chart.series[s].points;
        final fit = _fit(points);
        if (fit == null) continue;
        final (slope, intercept) = fit;
        var lo = points.first.x;
        var hi = lo;
        for (final p in points) {
          lo = math.min(lo, p.x);
          hi = math.max(hi, p.x);
        }
        // Drawn out from the left as the chart first grows.
        final end = lo + (hi - lo) * grow;
        _dashed(
          canvas,
          Offset(x(lo), y(slope * lo + intercept)),
          Offset(x(end), y(slope * end + intercept)),
          line..color = styles.series(s).withValues(alpha: 0.7),
        );
      }
    }
    canvas.restore();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    Offset? focus;
    double focusRadius = 0;
    if (active case final index?) {
      final (_, p) = geo.locate(index, chart);
      focus = geo.center(p, scale);
      focusRadius = geo.radius(p, scale[4]);
      final guide = Paint()
        ..color = styles.guide
        ..strokeWidth = 1;
      canvas.drawLine(focus, Offset(focus.dx, plot.bottom), guide);
      canvas.drawLine(focus, Offset(plot.left, focus.dy), guide);
    }
    final fill = Paint();
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25;
    final crowded = geo.count > 40;
    for (var s = 0; s < chart.series.length; s++) {
      final color = styles.series(s);
      for (final p in chart.series[s].points) {
        final r = geo.radius(p, scale[4]) * grow;
        if (r < 0.1) continue;
        final c = Offset(x(p.x), y(p.y));
        if (geo.bubble) {
          canvas.drawCircle(c, r, fill..color = color.withValues(alpha: 0.2));
          canvas.drawCircle(c, math.max(0.5, r - 0.6), ring..color = color.withValues(alpha: 0.85));
        } else if (crowded) {
          canvas.drawCircle(c, r, fill..color = color.withValues(alpha: 0.72));
        } else {
          canvas.drawCircle(c, r + 1.5, fill..color = styles.surface);
          canvas.drawCircle(c, r, fill..color = color);
        }
      }
    }
    if (focus != null) {
      canvas.drawCircle(
        focus,
        focusRadius + 3,
        ring
          ..color = styles.ink
          ..strokeWidth = 1.5,
      );
    }
    canvas.restore();
    if (geo.pointLabels.isNotEmpty && grow >= 1) {
      // In a bubble when it fits, else beside the point; a name that would
      // run into one already written is left to the tooltip.
      final taken = <Rect>[];
      var i = 0;
      for (final s in chart.series) {
        for (final p in s.points) {
          final label = geo.pointLabels[i++];
          if (label == null) continue;
          final c = Offset(x(p.x), y(p.y));
          final r = geo.radius(p, scale[4]);
          final inside = geo.bubble && label.width <= 2 * r - 6;
          final right = c.dx + r + 4;
          final at = inside
              ? c - Offset(label.width / 2, label.height / 2)
              : Offset(right + label.width <= size.width ? right : c.dx - r - 4 - label.width, c.dy - label.height / 2);
          final box = at & label.size;
          if (taken.any((t) => t.overlaps(box))) continue;
          taken.add(box);
          label.paint(canvas, at);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_ScatterPainter old) =>
      old.geo != geo || old.active != active || old.styles != styles || !old.motion.same(motion);
}

/// A 4-on, 4-off dashed line from [a] to [b].
void _dashed(Canvas canvas, Offset a, Offset b, Paint paint) {
  final d = b - a;
  final length = d.distance;
  if (length < 1 || !length.isFinite) return;
  final step = d / length;
  for (var t = 0.0; t < length; t += 8) {
    canvas.drawLine(a + step * t, a + step * math.min(t + 4, length), paint);
  }
}

String _scatterSemantics(DshUiChart chart) {
  final parts = <String>[];
  for (final s in chart.series) {
    if (s.points.isEmpty) continue;
    var (xLo, xHi, yLo, yHi) = (s.points.first.x, s.points.first.x, s.points.first.y, s.points.first.y);
    for (final p in s.points) {
      xLo = math.min(xLo, p.x);
      xHi = math.max(xHi, p.x);
      yLo = math.min(yLo, p.y);
      yHi = math.max(yHi, p.y);
    }
    var text = appL10n.viewChartPointsSemantics(
      s.points.length,
      dshUiWithUnit(xLo, chart.xUnit),
      dshUiWithUnit(xHi, chart.xUnit),
      dshUiWithUnit(yLo, chart.unit),
      dshUiWithUnit(yHi, chart.unit),
    );
    if (chart.trend) {
      if (_fit(s.points) case (final slope, _)) {
        text += appL10n.viewListSeparator + appL10n.viewChartTrendSemantics(formatDshUiNumber(slope));
      }
    }
    parts.add(s.name == null ? text : appL10n.viewLabeledValue(s.name!, text));
  }
  return parts.join(appL10n.viewSemicolonSeparator);
}
