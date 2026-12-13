// A waterfall: each step a bar from the running total before it to the one
// after it (a rise in the good tone, a fall in the bad), a total from zero
// in a neutral grey, dashed steps between them.

part of 'dsh_ui_chart.dart';

List<double> _waterfallTicks(DshUiChart chart) => dshUiValueAxis([
  for (final (a, b) in dshUiWaterfallBars(chart)) ...[a, b],
], zero: true);

List<double> _waterfallScale(DshUiChart chart) {
  final ticks = _waterfallTicks(chart);
  return [ticks.first, ticks.last];
}

String _signedText(double? v, String? unit) {
  if (v == null) return '—';
  final text = dshUiWithUnit(v.abs(), unit);
  return v > 0 ? '+$text' : (v < 0 ? '−$text' : text);
}

/// What does not change with the width: the axis and every number.
class _WaterfallText implements _Disposable {
  _WaterfallText(this.chart, _Styles styles) : frame = _FrameText(_waterfallTicks(chart), chart.categories, styles) {
    final bars = dshUiWaterfallBars(chart);
    final values = chart.series.first.values;
    valueLabels = [
      for (var i = 0; i < bars.length; i++)
        styles.text(_isTotal(chart, i) ? formatDshUiCompact(bars[i].$2) : _signedText(values[i], null), styles.value),
    ];
  }

  final DshUiChart chart;
  final _FrameText frame;
  late final List<TextPainter> valueLabels;

  @override
  void dispose() {
    frame.dispose();
    _disposePainters(valueLabels);
  }
}

bool _isTotal(DshUiChart chart, int i) => i < chart.totals.length && chart.totals[i];

class _WaterfallGeometry implements _Disposable {
  _WaterfallGeometry(this.text, Size size, _Styles styles) : frame = _Frame(text.frame, size, styles) {
    scale = [text.frame.ticks.first, text.frame.ticks.last];
    final neutral = Color.lerp(styles.surface, styles.ink, styles.dark ? 0.42 : 0.38)!;
    colors = (styles.tones[0], styles.tones[2], neutral);
  }

  final _WaterfallText text;
  final _Frame frame;
  late final List<double> scale;

  /// Rise, fall, total.
  late final (Color, Color, Color) colors;

  DshUiChart get chart => text.chart;

  double get barWidth => (frame.band * 0.62).clamp(2.0, 36.0).toDouble();

  Color colorOf(DshUiChart chart, int i, (double, double) bar) =>
      _isTotal(chart, i) ? colors.$3 : (bar.$2 >= bar.$1 ? colors.$1 : colors.$2);

  /// The top of step [index]'s bar (a tooltip keeps off it).
  double topAt(int index) {
    final (a, b) = dshUiWaterfallBars(chart)[index];
    return frame.y(scale)(math.max(a, b));
  }

  @override
  void dispose() => frame.dispose();
}

extension on _DshUiChartViewState {
  Widget _waterfall(BuildContext context, _Styles styles) {
    final chart = _chart;
    return SizedBox(
      height: widget.height ?? DshUiMetrics.chartHeight,
      child: LayoutBuilder(
        builder: (context, box) {
          final text = _measured(styles, () => _WaterfallText(chart, styles));
          final geo = _cached(box.biggest, styles, () => _WaterfallGeometry(text, box.biggest, styles));
          int? hit(Offset p) => geo.frame.indexAt(p.dx);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _toggle(hit(d.localPosition)),
            onHorizontalDragStart: (d) => _select(hit(d.localPosition)),
            onHorizontalDragUpdate: (d) => _select(hit(d.localPosition)),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _WaterfallPainter(geo, styles, _active, _motion, pinned: widget.pinned != null),
                    ),
                  ),
                ),
                if (widget.pinned case final scroll?)
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _PinnedTicks(
                          scroll: scroll,
                          styles: styles,
                          left: geo.frame.plot.left,
                          ticks: text.frame.ticks,
                          labels: text.frame.tickLabels,
                          scaleAt: () => geo.frame.y(_motion.at(chart, geo.scale).$2),
                          motion: _motion.listenable,
                        ),
                      ),
                    ),
                  ),
                if (_active case final index?)
                  _tooltip(
                    context,
                    anchor: geo.frame.x(index),
                    below: 0,
                    above: 0,
                    avoid: geo.topAt(index),
                    width: box.maxWidth,
                    title: chart.categories[index],
                    rows: _waterfallRows(context, geo, index),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<_TipRow> _waterfallRows(BuildContext context, _WaterfallGeometry geo, int index) {
    final chart = _chart;
    final bar = dshUiWaterfallBars(chart)[index];
    final color = geo.colorOf(chart, index, bar);
    if (_isTotal(chart, index)) {
      return [
        _TipRow(
          color: color,
          shape: _KeyShape.square,
          value: dshUiWithUnit(bar.$2, chart.unit),
          name: context.l10n.viewChartTotal,
        ),
      ];
    }
    return [
      _TipRow(color: color, shape: _KeyShape.square, value: _signedText(chart.series.first.values[index], chart.unit)),
      _TipRow(value: dshUiWithUnit(bar.$2, chart.unit), name: context.l10n.viewChartRunningTotal),
    ];
  }
}

class _WaterfallPainter extends CustomPainter {
  _WaterfallPainter(this.geo, this.styles, this.active, this.motion, {this.pinned = false})
    : super(repaint: motion.listenable);

  final _WaterfallGeometry geo;
  final _Styles styles;
  final int? active;
  final _Motion motion;
  final bool pinned;

  @override
  void paint(Canvas canvas, Size size) {
    final (chart, scale) = motion.at(geo.chart, geo.scale);
    final frame = geo.frame;
    final y = frame.y(scale);
    frame.paintAxes(canvas, y, styles, numbers: !pinned, active: active);
    final bars = dshUiWaterfallBars(chart);
    final grow = motion.grow.value;
    final w = geo.barWidth;
    final paint = Paint();
    final step = Paint()
      ..color = styles.baseline
      ..strokeWidth = 1;
    for (var i = 0; i < bars.length; i++) {
      final (from, to) = bars[i];
      final x = frame.x(i);
      final y0 = y(from);
      final y1 = y(from * (1 - grow) + to * grow);
      final dim = styles.fadeUnselected && active != null && active != i;
      final color = geo.colorOf(chart, i, bars[i]).withValues(alpha: dim ? 0.3 : 1);
      // No change still shows, as a hairline at its level.
      final rect = Rect.fromLTRB(
        x - w / 2,
        math.min(y0, y1),
        x + w / 2,
        math.max(math.max(y0, y1), math.min(y0, y1) + 1),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(math.min(3, math.min(w / 2, rect.height / 2)))),
        paint..color = color,
      );
      if (grow < 1) continue;
      if (i + 1 < bars.length) {
        final at = y(to);
        final end = frame.x(i + 1) - w / 2;
        for (var dx = x + w / 2 + 2; dx < end - 1; dx += 6) {
          canvas.drawLine(Offset(dx, at), Offset(math.min(dx + 3, end - 1), at), step);
        }
      }
      final label = geo.text.valueLabels[i];
      if (label.width > frame.band - 2) continue;
      final up = _isTotal(chart, i) ? to >= 0 : to >= from;
      final dy = up ? rect.top - 3 - label.height : rect.bottom + 3;
      if (dy < 0 || dy + label.height > frame.plot.bottom + 2) continue;
      label.paint(canvas, Offset(x - label.width / 2, dy));
    }
  }

  @override
  bool shouldRepaint(_WaterfallPainter old) =>
      old.geo != geo ||
      old.active != active ||
      old.styles != styles ||
      old.pinned != pinned ||
      !old.motion.same(motion);
}

String _waterfallSemantics(DshUiChart chart) {
  final bars = dshUiWaterfallBars(chart);
  final values = chart.series.first.values;
  return [
    for (var i = 0; i < bars.length; i++)
      _isTotal(chart, i)
          ? appL10n.viewChartTotalSemantics(chart.categories[i], dshUiWithUnit(bars[i].$2, chart.unit))
          : appL10n.viewChartStepSemantics(
              chart.categories[i],
              _signedText(values[i], chart.unit),
              dshUiWithUnit(bars[i].$2, chart.unit),
            ),
  ].join(appL10n.viewListSeparator);
}
