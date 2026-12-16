// A funnel: one centred bar per stage, as wide as its value, joined to the
// next by a faint band, with what share of the stage before it reached the
// next. One colour, lighter stage by stage.

part of 'dsh_ui_chart.dart';

/// A stage's row, when the card picks the size.
const _funnelRow = 40.0;

String _percentText(double fraction) => '${formatDshUiNumber(fraction * 100)}%';

/// [value] of [before] as a fraction; null without both, or from nothing.
double? _rate(double? value, double? before) => value == null || before == null || before <= 0 ? null : value / before;

extension on _DshUiChartViewState {
  Widget _funnel(BuildContext context, _Styles styles) {
    final chart = _chart;
    final n = chart.categories.length;
    final row = widget.height == null ? _funnelRow : widget.height! / n;
    return SizedBox(
      height: row * n,
      child: LayoutBuilder(
        builder: (context, box) {
          final geo = _cached(box.biggest, styles, () => _FunnelGeometry(chart, box.biggest, row, styles));
          int? hit(Offset p) => (p.dy / row).floor().clamp(0, n - 1);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _toggle(hit(d.localPosition)),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(child: CustomPaint(painter: _FunnelPainter(geo, styles, _active, _motion))),
                ),
                if (_active case final index?)
                  _tooltip(
                    context,
                    anchor: geo.center,
                    below: (index + 1) * row,
                    above: index * row,
                    width: box.maxWidth,
                    title: chart.categories[index],
                    rows: _funnelRows(context, geo, index),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<_TipRow> _funnelRows(BuildContext context, _FunnelGeometry geo, int index) {
    final chart = _chart;
    final values = chart.series.first.values;
    final share = index == 0 ? null : _rate(values[index], values.first);
    final rate = index == 0 ? null : _rate(values[index], values[index - 1]);
    return [
      _TipRow(color: geo.colors[index], shape: _KeyShape.square, value: dshUiWithUnit(values[index], chart.unit)),
      if (rate != null) _TipRow(value: _percentText(rate), name: context.l10n.viewChartConversion),
      if (share != null && index > 1) _TipRow(value: _percentText(share), name: context.l10n.viewChartShareOfFirst),
    ];
  }
}

class _FunnelGeometry implements _Disposable {
  _FunnelGeometry(this.chart, Size size, this.row, _Styles styles) {
    final values = chart.series.first.values;
    final n = values.length;
    names = [for (final c in chart.categories) styles.text(c, styles.label, maxWidth: size.width * 0.3)];
    final nameWidth = names.fold<double>(0, (w, p) => math.max(w, p.width));
    valueLabels = [for (final v in values) styles.number(dshUiWithUnit(v, chart.unit))];
    final valueWidth = valueLabels.fold<double>(0, (w, p) => math.max(w, p.width));
    final barLeft = nameWidth > 0 ? nameWidth + 12 : 0.0;
    final barRight = math.max(barLeft + 24, size.width - valueWidth - 8);
    center = (barLeft + barRight) / 2;
    half = (barRight - barLeft) / 2;
    rates = [
      for (var i = 0; i < n; i++)
        if (_rate(values[i], i > 0 ? values[i - 1] : null) case final r?)
          styles.text(_percentText(r), styles.tick)
        else
          null,
    ];
    // Later stages a little lighter, so the eye runs down the funnel.
    colors = [for (var i = 0; i < n; i++) _oklabMix(styles.series(0), styles.surface, n <= 1 ? 0 : 0.42 * i / (n - 1))];
  }

  final DshUiChart chart;
  final double row;
  late final List<TextPainter> names;
  late final List<TextPainter> valueLabels;

  /// The conversion from the stage before, under each stage but the first.
  late final List<TextPainter?> rates;
  late final List<Color> colors;
  late final double center;
  late final double half;

  double get barHeight => math.min(row * 0.62, 28);

  @override
  void dispose() {
    _disposePainters(names);
    _disposePainters(valueLabels);
    _disposePainters(rates);
  }
}

class _FunnelPainter extends CustomPainter {
  _FunnelPainter(this.geo, this.styles, this.active, this.motion) : super(repaint: motion.listenable);

  final _FunnelGeometry geo;
  final _Styles styles;
  final int? active;
  final _Motion motion;

  @override
  void paint(Canvas canvas, Size size) {
    final (chart, _) = motion.at(geo.chart, const []);
    final values = chart.series.first.values;
    final top = values.fold<double>(0, (m, v) => math.max(m, v ?? 0));
    final grow = motion.grow.value;
    final row = geo.row;
    final h = geo.barHeight;
    double halfOf(int i) {
      final v = values[i];
      if (v == null) return 0;
      // v / top first: both may be as large as a double holds.
      return math.max(top > 0 ? geo.half * (v / top) : 0, 1.5) * grow;
    }

    final paint = Paint();
    for (var i = 0; i < values.length; i++) {
      final mid = row * i + row / 2;
      final w = halfOf(i);
      final dim = styles.fadeUnselected && active != null && active != i;
      final color = geo.colors[i].withValues(alpha: dim ? 0.3 : 1);
      // The band down to the next stage.
      if (i + 1 < values.length) {
        final next = halfOf(i + 1);
        final y0 = mid + h / 2;
        final y1 = mid + row - h / 2;
        canvas.drawPath(
          Path()
            ..moveTo(geo.center - w, y0)
            ..lineTo(geo.center + w, y0)
            ..lineTo(geo.center + next, y1)
            ..lineTo(geo.center - next, y1)
            ..close(),
          paint..color = geo.colors[i].withValues(alpha: styles.dark ? 0.16 : 0.12),
        );
        final rate = geo.rates[i + 1];
        if (rate != null && grow >= 1 && y1 - y0 >= rate.height - 2) {
          rate.paint(canvas, Offset(geo.center - rate.width / 2, (y0 + y1) / 2 - rate.height / 2));
        }
      }
      if (values[i] != null) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(geo.center - w, mid - h / 2, geo.center + w, mid + h / 2),
            Radius.circular(math.min(4, w)),
          ),
          paint..color = color,
        );
      }
      final name = geo.names[i];
      name.paint(canvas, Offset(0, mid - name.height / 2));
      final value = geo.valueLabels[i];
      value.paint(canvas, Offset(geo.center + w + 6, mid - value.height / 2));
    }
  }

  @override
  bool shouldRepaint(_FunnelPainter old) =>
      old.geo != geo || old.active != active || old.styles != styles || !old.motion.same(motion);
}

String _funnelSemantics(DshUiChart chart) {
  final values = chart.series.first.values;
  return [
    for (var i = 0; i < values.length; i++)
      if (_rate(values[i], i > 0 ? values[i - 1] : null) case final r?)
        appL10n.viewChartStageSemantics(chart.categories[i], dshUiWithUnit(values[i], chart.unit), _percentText(r))
      else
        '${chart.categories[i]} ${dshUiWithUnit(values[i], chart.unit)}',
  ].join(appL10n.viewListSeparator);
}
