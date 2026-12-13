// A candlestick (K-line) chart: per period a body from open to close and a
// wick from low to high, rises red and falls green (or the other way round,
// as the card says), volume as faint bars along the bottom.

part of 'dsh_ui_chart.dart';

List<double> _candleTicks(DshUiChart chart) => dshUiValueAxis([
  for (final c in chart.candles!.candles) ...[c.low, c.high],
], zero: false);

/// [price lo, price hi, largest volume].
List<double> _candleScale(DshUiChart chart) {
  final ticks = _candleTicks(chart);
  final volume = chart.candles!.candles.fold<double>(0, (m, c) => math.max(m, c.volume ?? 0));
  return [ticks.first, ticks.last, volume];
}

/// Times as short axis names (`12/1`, `09:30`, with the seconds where two
/// neighbours would read the same); anything else as written.
@visibleForTesting
List<String> dshUiShortTimes(List<String> labels) {
  final parsed = [for (final l in labels) dshUiParseDate(l)?.$1];
  if (parsed.isEmpty || parsed.any((p) => p == null)) return labels;
  final times = [for (final p in parsed) p!];
  final timed = labels.indexed.any((e) => dshUiParseDate(e.$2)!.$2);
  final first = times.first;
  final oneDay = timed && times.every((t) => t.year == first.year && t.month == first.month && t.day == first.day);
  String two(int n) => n.toString().padLeft(2, '0');
  List<String> names({required bool seconds}) => [
    for (final t in times)
      if (!timed)
        dshUiDateLabel(t)
      else
        [
          if (!oneDay) dshUiDateLabel(t),
          '${two(t.hour)}:${two(t.minute)}${seconds ? ':${two(t.second)}' : ''}',
        ].join(' '),
  ];
  final short = names(seconds: false);
  for (var i = 0; i + 1 < times.length; i++) {
    if (short[i] == short[i + 1] && times[i] != times[i + 1]) return names(seconds: true);
  }
  return short;
}

class _CandleGeometry implements _Disposable {
  _CandleGeometry(this.text, Size size, _Styles styles) : frame = _Frame(text, size, styles) {
    scale = _candleScale(chart);
    final plot = frame.plot;
    volume = chart.candles!.volume && scale[2] > 0;
    priceBottom = volume ? plot.top + plot.height * 0.74 : plot.bottom;
    volumeTop = plot.bottom - plot.height * 0.2;
    final c = chart.candles!;
    final neutral = Color.lerp(styles.surface, styles.ink, 0.55)!;
    final (red, green) = (styles.tones[2], styles.tones[0]);
    colors = c.riseRed ? (red, green, neutral) : (green, red, neutral);
  }

  final _CandleText text;
  final _Frame frame;
  late final List<double> scale;
  late final bool volume;
  late final double priceBottom;
  late final double volumeTop;

  /// Rise, fall, unchanged.
  late final (Color, Color, Color) colors;

  DshUiChart get chart => text.chart;

  _Scale price(List<double> scale) => _Scale(scale[0], scale[1], priceBottom, frame.plot.top);

  Color colorOf(DshUiCandle c) => c.close > c.open ? colors.$1 : (c.close < c.open ? colors.$2 : colors.$3);

  @override
  void dispose() => frame.dispose();
}

/// A [_FrameText] that remembers its chart.
class _CandleText extends _FrameText {
  _CandleText(this.chart, _Styles styles) : super(_candleTicks(chart), dshUiShortTimes(chart.categories), styles);

  final DshUiChart chart;
}

extension on _DshUiChartViewState {
  Widget _candlestick(BuildContext context, _Styles styles) {
    final chart = _chart;
    return SizedBox(
      height: widget.height ?? DshUiMetrics.chartHeight,
      child: LayoutBuilder(
        builder: (context, box) {
          final text = _measured(styles, () => _CandleText(chart, styles));
          final geo = _cached(box.biggest, styles, () => _CandleGeometry(text, box.biggest, styles));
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
                      painter: _CandlePainter(geo, styles, _active, _motion, pinned: widget.pinned != null),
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
                          ticks: text.ticks,
                          labels: text.tickLabels,
                          scaleAt: () => geo.price(_motion.at(chart, geo.scale).$2),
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
                    avoid: geo.price(geo.scale)(chart.candles!.candles[index].high),
                    width: box.maxWidth,
                    title: chart.categories[index],
                    rows: _candleRows(context, geo, index),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<_TipRow> _candleRows(BuildContext context, _CandleGeometry geo, int index) {
    final chart = _chart;
    final candles = chart.candles!;
    final c = candles.candles[index];
    String v(double x) => dshUiWithUnit(x, chart.unit);
    final l10n = context.l10n;
    return [
      _TipRow(value: v(c.open), name: l10n.viewChartOpen),
      _TipRow(value: v(c.high), name: l10n.viewChartHigh),
      _TipRow(value: v(c.low), name: l10n.viewChartLow),
      _TipRow(color: geo.colorOf(c), shape: _KeyShape.square, value: v(c.close), name: l10n.viewChartClose),
      _TipRow(value: dshUiSignedPercent(dshUiCandleChange(candles, index)), name: l10n.viewChartChange),
      if (c.volume case final volume?) _TipRow(value: formatDshUiCompact(volume), name: l10n.viewChartVolume),
    ];
  }
}

class _CandlePainter extends CustomPainter {
  _CandlePainter(this.geo, this.styles, this.active, this.motion, {this.pinned = false})
    : super(repaint: motion.listenable);

  final _CandleGeometry geo;
  final _Styles styles;
  final int? active;
  final _Motion motion;
  final bool pinned;

  @override
  void paint(Canvas canvas, Size size) {
    final (chart, scale) = motion.at(geo.chart, geo.scale);
    final frame = geo.frame;
    final plot = frame.plot;
    final price = geo.price(scale);
    frame.paintAxes(canvas, price, styles, numbers: !pinned, active: active, bottom: plot.bottom);
    final grow = motion.grow.value;
    final body = (frame.band * 0.64).clamp(1.0, 14.0).toDouble();
    final wick = Paint()..strokeWidth = frame.band >= 6 ? 1 : 0.75;
    final fill = Paint();
    final most = scale[2];
    final candles = chart.candles!.candles;
    for (var i = 0; i < candles.length; i++) {
      final c = candles[i];
      final x = frame.x(i);
      final dim = styles.fadeUnselected && active != null && active != i;
      final color = geo.colorOf(c).withValues(alpha: dim ? 0.3 : 1);
      if (geo.volume && most > 0 && c.volume != null) {
        final h = (plot.bottom - geo.volumeTop) * (c.volume! / most).clamp(0.0, 1.0) * grow;
        canvas.drawRect(
          Rect.fromLTRB(x - body / 2, plot.bottom - h, x + body / 2, plot.bottom),
          fill..color = color.withValues(alpha: color.a * (styles.dark ? 0.42 : 0.34)),
        );
      }
      // Grows out of the middle of its body (halves and weights: prices as
      // large as a double holds stay finite).
      final mid = c.open / 2 + c.close / 2;
      double y(double v) => price(mid * (1 - grow) + v * grow);
      canvas.drawLine(Offset(x, y(c.high)), Offset(x, y(c.low)), wick..color = color);
      final top = y(math.max(c.open, c.close));
      final bottom = math.max(y(math.min(c.open, c.close)), top + 1);
      canvas.drawRect(Rect.fromLTRB(x - body / 2, top, x + body / 2, bottom), fill..color = color);
    }
  }

  @override
  bool shouldRepaint(_CandlePainter old) =>
      old.geo != geo ||
      old.active != active ||
      old.styles != styles ||
      old.pinned != pinned ||
      !old.motion.same(motion);
}

String _candleSemantics(DshUiChart chart) {
  final candles = chart.candles!.candles;
  final high = candles.fold<double>(candles.first.high, (m, c) => math.max(m, c.high));
  final low = candles.fold<double>(candles.first.low, (m, c) => math.min(m, c.low));
  final open = candles.first.open;
  final change = open == 0 ? null : (candles.last.close - open) / open.abs();
  return appL10n.viewChartCandleSemantics(
    candles.length,
    chart.categories.first,
    chart.categories.last,
    dshUiWithUnit(high, chart.unit),
    dshUiWithUnit(low, chart.unit),
    dshUiWithUnit(candles.last.close, chart.unit),
    dshUiSignedPercent(change),
  );
}
