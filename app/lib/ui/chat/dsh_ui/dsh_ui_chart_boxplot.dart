// A box plot: per group, a box from the lower to the upper quartile with the
// median across it, whiskers out to the furthest values within 1.5 IQR, the
// rest as open dots. Upright over categories, or lying across rows.

part of 'dsh_ui_chart.dart';

/// A lying box's row, when the card picks the size.
const _boxRow = 36.0;

List<double> _boxTicks(DshUiChart chart) => dshUiValueAxis([
  for (final b in chart.boxplot!.boxes) ...[b.min, b.max, ...b.outliers],
], zero: false);

List<double> _boxScale(DshUiChart chart) {
  final ticks = _boxTicks(chart);
  return [ticks.first, ticks.last];
}

class _BoxGeometry implements _Disposable {
  _BoxGeometry(this.text, Size size, _Styles styles) : horizontal = text.chart.boxplot!.horizontal {
    final ticks = text.frame.ticks;
    scale = [ticks.first, ticks.last];
    if (!horizontal) {
      frame = _Frame(text.frame, size, styles);
      plot = frame!.plot;
      band = frame!.band;
      return;
    }
    // Lying: names on the left, the value axis along the bottom.
    frame = null;
    names = [for (final c in chart.categories) styles.text(c, styles.label, maxWidth: size.width * 0.3)];
    final nameWidth = names.fold<double>(0, (w, p) => math.max(w, p.width));
    final first = text.frame.tickLabels.first.width / 2;
    final last = text.frame.tickLabels.last.width / 2;
    plot = Rect.fromLTRB(
      math.max(nameWidth + 12, first),
      0,
      size.width - math.max(4, last),
      size.height - text.frame.categoryHeight - 8,
    );
    band = plot.height / chart.categories.length;
  }

  final _BoxText text;
  final bool horizontal;
  late final _Frame? frame;
  late final List<double> scale;
  late final Rect plot;

  /// Room per box, across.
  late final double band;
  List<TextPainter> names = const [];

  DshUiChart get chart => text.chart;

  /// Centre of box [i], across the value axis.
  double at(int i) => horizontal ? plot.top + band * i + band / 2 : frame!.x(i);

  /// Values along the axis.
  _Scale along(List<double> scale) => horizontal
      ? _Scale(scale[0], scale[1], plot.left, plot.right)
      : _Scale(scale[0], scale[1], plot.bottom, plot.top);

  double get thickness => (band * 0.5).clamp(6.0, 40.0).toDouble();

  int? indexAt(Offset p) {
    final n = chart.categories.length;
    if (n == 0 || band <= 0) return null;
    final along = horizontal ? p.dy - plot.top : p.dx - plot.left;
    return (along / band).floor().clamp(0, n - 1);
  }

  @override
  void dispose() {
    frame?.dispose();
    _disposePainters(names);
  }
}

/// What does not change with the size: the axis.
class _BoxText implements _Disposable {
  _BoxText(this.chart, _Styles styles) : frame = _FrameText(_boxTicks(chart), chart.categories, styles);

  final DshUiChart chart;
  final _FrameText frame;

  @override
  void dispose() => frame.dispose();
}

extension on _DshUiChartViewState {
  Widget _boxplot(BuildContext context, _Styles styles) {
    final chart = _chart;
    final plot = chart.boxplot!;
    final n = chart.categories.length;
    final text = _measured(styles, () => _BoxText(chart, styles));
    final height =
        widget.height ?? (plot.horizontal ? _boxRow * n + text.frame.categoryHeight + 8 : DshUiMetrics.chartHeight);
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, box) {
          final geo = _cached(box.biggest, styles, () => _BoxGeometry(text, box.biggest, styles));
          int? hit(Offset p) => geo.indexAt(p);
          final drag = !plot.horizontal;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _toggle(hit(d.localPosition)),
            onHorizontalDragStart: drag ? (d) => _select(hit(d.localPosition)) : null,
            onHorizontalDragUpdate: drag ? (d) => _select(hit(d.localPosition)) : null,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(child: CustomPaint(painter: _BoxPainter(geo, styles, _active, _motion))),
                ),
                if (_active case final index?)
                  () {
                    final b = plot.boxes[index];
                    final scale = geo.along(geo.scale);
                    return _tooltip(
                      context,
                      anchor: plot.horizontal ? scale(b.median) : geo.at(index),
                      below: plot.horizontal ? geo.at(index) + geo.band / 2 : 0,
                      above: plot.horizontal ? geo.at(index) - geo.band / 2 : 0,
                      avoid: plot.horizontal ? null : scale(b.max),
                      width: box.maxWidth,
                      title: chart.categories[index],
                      rows: _boxRows(context, index),
                    );
                  }(),
              ],
            ),
          );
        },
      ),
    );
  }

  List<_TipRow> _boxRows(BuildContext context, int index) {
    final chart = _chart;
    final b = chart.boxplot!.boxes[index];
    String v(double x) => dshUiWithUnit(x, chart.unit);
    String between(double a, double b) => '${formatDshUiNumber(a)}–${v(b)}';
    final l10n = context.l10n;
    // Five rows at most: a readout that fits over a short chart.
    return [
      _TipRow(value: v(b.median), name: l10n.viewChartMedian),
      _TipRow(value: between(b.q1, b.q3), name: l10n.viewChartQuartiles),
      _TipRow(value: between(b.min, b.max), name: l10n.viewChartWhiskers),
      if (b.outlierCount > 0) _TipRow(value: '${b.outlierCount}', name: l10n.viewChartOutliersName),
      if (b.count case final count?) _TipRow(value: '$count', name: l10n.viewChartCountName),
    ];
  }
}

class _BoxPainter extends CustomPainter {
  _BoxPainter(this.geo, this.styles, this.active, this.motion) : super(repaint: motion.listenable);

  final _BoxGeometry geo;
  final _Styles styles;
  final int? active;
  final _Motion motion;

  @override
  void paint(Canvas canvas, Size size) {
    final (chart, scale) = motion.at(geo.chart, geo.scale);
    final axis = geo.along(scale);
    final h = geo.horizontal;
    if (geo.frame case final frame?) {
      frame.paintAxes(canvas, axis, styles, numbers: true, active: active);
    } else {
      _lyingAxes(canvas, axis);
    }
    final grow = motion.grow.value;
    final t = geo.thickness;
    final color = styles.series(0);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round;
    final fill = Paint();
    // (along, across) in the plot's orientation.
    Offset p(double along, double across) => h ? Offset(along, across) : Offset(across, along);
    final boxes = chart.boxplot!.boxes;
    for (var i = 0; i < boxes.length; i++) {
      final b = boxes[i];
      final dim = styles.fadeUnselected && active != null && active != i;
      final c = color.withValues(alpha: dim ? 0.3 : 1);
      // Grows out of its median.
      double v(double x) => axis(b.median * (1 - grow) + x * grow);
      final mid = geo.at(i);
      line.color = c.withValues(alpha: c.a * 0.8);
      canvas.drawLine(p(v(b.min), mid), p(v(b.q1), mid), line);
      canvas.drawLine(p(v(b.q3), mid), p(v(b.max), mid), line);
      for (final end in [b.min, b.max]) {
        canvas.drawLine(p(v(end), mid - t / 4), p(v(end), mid + t / 4), line);
      }
      final box = Rect.fromPoints(p(v(b.q1), mid - t / 2), p(v(b.q3), mid + t / 2));
      final r = RRect.fromRectAndRadius(box, const Radius.circular(3));
      canvas.drawRRect(r, fill..color = c.withValues(alpha: c.a * (styles.dark ? 0.24 : 0.16)));
      canvas.drawRRect(r, line..color = c);
      canvas.drawLine(
        p(v(b.median), mid - t / 2),
        p(v(b.median), mid + t / 2),
        Paint()
          ..color = c
          ..strokeWidth = 2.25,
      );
      if (grow < 1) continue;
      line.color = c.withValues(alpha: c.a * 0.8);
      for (final o in b.outliers) {
        canvas.drawCircle(p(axis(o), mid), 2.5, line);
      }
    }
  }

  /// A lying plot's names, upright grid lines, and numbers along the bottom.
  void _lyingAxes(Canvas canvas, _Scale x) {
    final plot = geo.plot;
    final text = geo.text.frame;
    final grid = Paint()
      ..color = styles.grid
      ..strokeWidth = 0.5;
    for (var i = 0; i < text.ticks.length; i++) {
      final at = x(text.ticks[i]);
      if (!x.shows(at)) continue;
      canvas.drawLine(Offset(at, plot.top), Offset(at, plot.bottom), grid);
      final label = text.tickLabels[i];
      label.paint(canvas, Offset(at - label.width / 2, plot.bottom + 8));
    }
    canvas.drawLine(
      Offset(plot.left, plot.bottom),
      Offset(plot.right, plot.bottom),
      Paint()
        ..color = styles.baseline
        ..strokeWidth = 1,
    );
    for (var i = 0; i < geo.names.length; i++) {
      final name = geo.names[i];
      name.paint(canvas, Offset(0, geo.at(i) - name.height / 2));
    }
    if (active case final a?) {
      canvas.drawRect(
        Rect.fromLTRB(plot.left, geo.at(a) - geo.band / 2, plot.right, geo.at(a) + geo.band / 2),
        Paint()..color = styles.guide.withValues(alpha: 0.12),
      );
    }
  }

  @override
  bool shouldRepaint(_BoxPainter old) =>
      old.geo != geo || old.active != active || old.styles != styles || !old.motion.same(motion);
}

String _boxSemantics(DshUiChart chart) {
  String v(double x) => dshUiWithUnit(x, chart.unit);
  final boxes = chart.boxplot!.boxes;
  return [
    for (var i = 0; i < boxes.length; i++)
      [
        appL10n.viewChartBoxSemantics(
          chart.categories[i],
          v(boxes[i].min),
          v(boxes[i].q1),
          v(boxes[i].median),
          v(boxes[i].q3),
          v(boxes[i].max),
        ),
        if (boxes[i].outlierCount > 0) appL10n.viewChartOutliers(boxes[i].outlierCount),
      ].join(appL10n.viewListSeparator),
  ].join(appL10n.viewSemicolonSeparator);
}
