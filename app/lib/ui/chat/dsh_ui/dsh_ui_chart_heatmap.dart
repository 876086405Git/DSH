// A heatmap: a grid of cells coloured on an even scale from the card to the
// theme's primary (through a neutral middle from the second chart colour when
// the values straddle zero), a scale bar under it, a readout on touch.

part of 'dsh_ui_chart.dart';

/// [lo, hi] of the colour scale: the model's `min` / `max`, else the data's;
/// data on both sides of zero is centred on it.
List<double> _heatScale(DshUiChart chart) {
  var lo = double.infinity;
  var hi = double.negativeInfinity;
  for (final row in chart.heatmap!.values) {
    for (final v in row) {
      if (v == null) continue;
      lo = math.min(lo, v);
      hi = math.max(hi, v);
    }
  }
  if (lo > hi) (lo, hi) = (0.0, 1.0);
  if (chart.min == null && chart.max == null && lo < 0 && hi > 0) {
    final m = math.max(-lo, hi);
    (lo, hi) = (-m, m);
  }
  lo = chart.min ?? lo;
  hi = chart.max ?? hi;
  if (hi <= lo) hi = lo + 1;
  return [lo, hi];
}

extension on _DshUiChartViewState {
  Widget _heatmap(BuildContext context, _Styles styles) {
    final chart = _chart;
    final h = chart.heatmap!;
    return LayoutBuilder(
      builder: (context, box) {
        final geo = _cached(
          Size(box.maxWidth, widget.height ?? -1),
          styles,
          () => _HeatGeometry(chart, box.maxWidth, widget.height, styles),
        );
        return SizedBox(
          height: geo.height,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _toggle(geo.cellAt(d.localPosition)),
            onHorizontalDragStart: (d) => _select(geo.cellAt(d.localPosition) ?? _active),
            onHorizontalDragUpdate: (d) => _select(geo.cellAt(d.localPosition) ?? _active),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(child: CustomPaint(painter: _HeatPainter(geo, styles, _active, _motion))),
                ),
                if (_active case final index?)
                  () {
                    final (r, c) = (index ~/ geo.columns, index % geo.columns);
                    final cell = geo.cell(r, c);
                    final v = h.values[r][c];
                    return _tooltip(
                      context,
                      anchor: cell.center.dx,
                      below: cell.bottom + 6,
                      above: cell.top - 6,
                      width: box.maxWidth,
                      title: [h.rows[r], h.columns[c]].where((s) => s.isNotEmpty).join(' · '),
                      rows: [
                        _TipRow(
                          color: v == null ? null : geo.colorOf(v, geo.scale),
                          shape: _KeyShape.square,
                          value: v == null ? context.l10n.viewChartNoData : dshUiWithUnit(v, chart.unit),
                        ),
                      ],
                    );
                  }(),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The scale bar's colours (every fourth of [ramp], its ends included) and
/// where each sits along it: in step with the cells' colours, the neutral
/// middle over [zero] (0..1 along the bar) when the bounds sit off-centre.
@visibleForTesting
(List<Color>, List<double>) dshUiHeatLegend(List<Color> ramp, double zero) {
  final last = ramp.length - 1;
  final picks = [for (var i = 0; i < last; i += 4) i, last];
  return (
    [for (final i in picks) ramp[i]],
    [
      for (final i in picks)
        () {
          final t = i / last;
          return t < 0.5 ? t * 2 * zero : zero + (t - 0.5) * 2 * (1 - zero);
        }(),
    ],
  );
}

class _HeatGeometry implements _Disposable {
  _HeatGeometry(this.chart, double width, double? fill, _Styles styles) {
    final h = chart.heatmap!;
    scale = _heatScale(chart);
    rows = h.rows.length;
    columns = h.columns.length;
    rowLabels = [for (final r in h.rows) r.isEmpty ? null : styles.text(r, styles.category, maxWidth: width * 0.28)];
    final rowWidth = rowLabels.fold<double>(0, (w, p) => math.max(w, p?.width ?? 0));
    left = rowWidth > 0 ? rowWidth + 6 : 0;
    final columnPainters = [
      for (final c in h.columns) c.isEmpty ? null : styles.text(c, styles.category, maxWidth: 72),
    ];
    // l10n:keep font height measurement sample
    final lineHeight = styles.textHeight('国', styles.category);
    top = columnPainters.any((p) => p != null) ? lineHeight + 4 : 0;
    final legendHeight = lineHeight + 10;
    cellWidth = (width - left) / columns;
    // Square cells (up to 36) unless the drawing has a set height to fill.
    cellHeight = fill == null ? math.min(cellWidth, 36.0) : math.max(4.0, (fill - top - legendHeight) / rows);
    height = top + rows * cellHeight + legendHeight;
    final side = math.min(cellWidth, cellHeight);
    gap = side >= 12 ? 2 : 1;
    radius = side >= 12 ? 3 : 1.5;

    final neutral = Color.lerp(styles.surface, styles.ink, styles.dark ? 0.07 : 0.05)!;
    empty = Color.lerp(styles.surface, styles.ink, styles.dark ? 0.035 : 0.025)!;
    diverging = scale[0] < 0 && scale[1] > 0;
    ramp = diverging
        ? [
            for (var i = 0; i < _steps; i++)
              i < _steps ~/ 2
                  ? _oklabMix(styles.palette[1 % styles.palette.length], neutral, i / (_steps ~/ 2))
                  : _oklabMix(neutral, styles.primary, (i - _steps ~/ 2) / (_steps - 1 - _steps ~/ 2)),
          ]
        : [
            for (var i = 0; i < _steps; i++)
              _oklabMix(_oklabMix(neutral, styles.primary, 0.1), styles.primary, i / (_steps - 1)),
          ];

    // Labels where they fit: a column's from its cell's left (a calendar's
    // month over its first week), one after another without touching.
    columnLabels = List.filled(columns, null);
    var after = double.negativeInfinity;
    for (var c = 0; c < columns; c++) {
      final p = columnPainters[c];
      if (p == null) continue;
      final x0 = left + cellWidth * c;
      final x = (p.width > cellWidth ? x0 + gap / 2 : x0 + (cellWidth - p.width) / 2)
          .clamp(0.0, math.max(0.0, width - p.width))
          .toDouble();
      if (x < after + 6) {
        p.dispose();
        continue;
      }
      columnLabels[c] = (p, x);
      after = x + p.width;
    }
    rowShown = List.filled(rows, false);
    var below = double.negativeInfinity;
    for (var r = 0; r < rows; r++) {
      final p = rowLabels[r];
      if (p == null) continue;
      final y = top + cellHeight * r + (cellHeight - p.height) / 2;
      if (y < below + 1) continue;
      rowShown[r] = true;
      below = y + p.height;
    }

    // Numbers in the cells when they are roomy enough to read.
    final numbered = cellWidth >= 30 && cellHeight >= 18 && rows * columns <= 100;
    cellText = [
      for (var r = 0; r < rows; r++)
        for (var c = 0; c < columns; c++)
          if (h.values[r][c] case final v? when numbered)
            styles.text(
              formatDshUiCompact(v),
              styles.tick.copyWith(color: _readableOn(colorOf(v, scale), styles)),
              maxWidth: cellWidth - 4,
            )
          else
            null,
    ];

    final low = styles.text(formatDshUiCompact(scale[0]), styles.tick);
    final high = styles.text(formatDshUiCompact(scale[1]), styles.tick);
    final barWidth = math.min(96.0, width * 0.3);
    final y = top + rows * cellHeight + legendHeight / 2 + 2;
    final barLeft = width - high.width - 6 - barWidth;
    legendBar = Rect.fromLTWH(barLeft, y - 3, barWidth, 6);
    legendLow = (low, Offset(barLeft - 6 - low.width, y - low.height / 2));
    legendHigh = (high, Offset(width - high.width, y - high.height / 2));
    final (colors, stops) = dshUiHeatLegend(ramp, diverging ? -scale[0] / (scale[1] - scale[0]) : 0.5);
    legendShader = LinearGradient(colors: colors, stops: stops).createShader(legendBar);
  }

  static const _steps = 65;

  final DshUiChart chart;

  /// [lo, hi] of the colours.
  late final List<double> scale;
  late final int rows;
  late final int columns;
  late final List<TextPainter?> rowLabels;
  late final List<bool> rowShown;
  late final List<(TextPainter, double)?> columnLabels;
  late final List<TextPainter?> cellText;
  late final double left;
  late final double top;
  late final double cellWidth;
  late final double cellHeight;
  late final double height;
  late final double gap;
  late final double radius;
  late final bool diverging;
  late final List<Color> ramp;
  late final Color empty;
  late final Rect legendBar;
  late final (TextPainter, Offset) legendLow;
  late final (TextPainter, Offset) legendHigh;
  late final Shader legendShader;

  Rect cell(int r, int c) =>
      Rect.fromLTWH(left + c * cellWidth + gap / 2, top + r * cellHeight + gap / 2, cellWidth - gap, cellHeight - gap);

  Color colorOf(double v, List<double> scale) {
    final (lo, hi) = (scale[0], scale[1]);
    final double t;
    if (diverging && lo < 0 && hi > 0) {
      // Zero is the neutral middle; each sign spreads over its own half.
      t = v < 0 ? 0.5 * ((v - lo) / -lo).clamp(0.0, 1.0) : 0.5 + 0.5 * (v / hi).clamp(0.0, 1.0);
    } else {
      final span = hi - lo;
      t = span > 0 ? ((v - lo) / span).clamp(0.0, 1.0) : 0.0;
    }
    return ramp[(t * (ramp.length - 1)).round()];
  }

  /// The cell under [p], counted row by row.
  int? cellAt(Offset p) {
    final c = ((p.dx - left) / cellWidth).floor();
    final r = ((p.dy - top) / cellHeight).floor();
    if (c < 0 || c >= columns || r < 0 || r >= rows) return null;
    return r * columns + c;
  }

  @override
  void dispose() {
    _disposePainters(rowLabels);
    for (final label in columnLabels) {
      label?.$1.dispose();
    }
    _disposePainters(cellText);
    legendLow.$1.dispose();
    legendHigh.$1.dispose();
    legendShader.dispose();
  }
}

class _HeatPainter extends CustomPainter {
  _HeatPainter(this.geo, this.styles, this.active, this.motion) : super(repaint: motion.listenable);

  final _HeatGeometry geo;
  final _Styles styles;
  final int? active;
  final _Motion motion;

  @override
  void paint(Canvas canvas, Size size) {
    final (chart, scale) = motion.at(geo.chart, geo.scale);
    final values = chart.heatmap!.values;
    final grow = motion.grow.value;
    final corner = Radius.circular(geo.radius);
    final fill = Paint();
    // The first draw sweeps in from the top-left corner.
    final diagonal = math.max(1, geo.rows + geo.columns - 2);
    for (var r = 0; r < geo.rows; r++) {
      for (var c = 0; c < geo.columns; c++) {
        final shown = grow >= 1 ? 1.0 : ((grow - (r + c) / diagonal * 0.5) / 0.5).clamp(0.0, 1.0);
        if (shown <= 0) continue;
        final v = values[r][c];
        final color = v == null ? geo.empty : geo.colorOf(v, scale);
        final rect = geo.cell(r, c);
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, corner),
          fill..color = shown < 1 ? color.withValues(alpha: color.a * shown) : color,
        );
        final text = shown >= 1 ? geo.cellText[r * geo.columns + c] : null;
        text?.paint(canvas, rect.center - Offset(text.width / 2, text.height / 2));
      }
    }
    if (active case final index?) {
      final rect = geo.cell(index ~/ geo.columns, index % geo.columns).inflate(1);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(geo.radius + 1)),
        Paint()
          ..color = styles.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
    for (final label in geo.columnLabels) {
      if (label == null) continue;
      final (text, x) = label;
      text.paint(canvas, Offset(x, 0));
    }
    for (var r = 0; r < geo.rows; r++) {
      final text = geo.rowLabels[r];
      if (text == null || !geo.rowShown[r]) continue;
      text.paint(canvas, Offset(0, geo.top + geo.cellHeight * r + (geo.cellHeight - text.height) / 2));
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(geo.legendBar, const Radius.circular(3)),
      Paint()..shader = geo.legendShader,
    );
    geo.legendLow.$1.paint(canvas, geo.legendLow.$2);
    geo.legendHigh.$1.paint(canvas, geo.legendHigh.$2);
  }

  @override
  bool shouldRepaint(_HeatPainter old) =>
      old.geo != geo || old.active != active || old.styles != styles || !old.motion.same(motion);
}

/// Ink or card colour, whichever reads better on [background].
Color _readableOn(Color background, _Styles styles) {
  final l = background.computeLuminance();
  final ink = (styles.ink.computeLuminance() - l).abs();
  final card = (styles.surface.computeLuminance() - l).abs();
  return ink >= card ? styles.ink : styles.surface;
}

/// [a] → [b] by [t] in Oklab, where equal steps look equal.
Color _oklabMix(Color a, Color b, double t) {
  final x = _oklab(a);
  final y = _oklab(b);
  return _fromOklab(
    x.$1 + (y.$1 - x.$1) * t,
    x.$2 + (y.$2 - x.$2) * t,
    x.$3 + (y.$3 - x.$3) * t,
    a.a + (b.a - a.a) * t,
  );
}

double _linear(double c) => c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _gamma(double c) => c <= 0.0031308 ? 12.92 * c : 1.055 * math.pow(c, 1 / 2.4).toDouble() - 0.055;

double _cbrt(double v) => v < 0 ? -math.pow(-v, 1 / 3).toDouble() : math.pow(v, 1 / 3).toDouble();

(double, double, double) _oklab(Color c) {
  final r = _linear(c.r);
  final g = _linear(c.g);
  final b = _linear(c.b);
  final l = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  final m = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  final s = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  return (
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
  );
}

Color _fromOklab(double lightness, double a, double b, double alpha) {
  final l = math.pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3).toDouble();
  final m = math.pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3).toDouble();
  final s = math.pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3).toDouble();
  return Color.from(
    alpha: alpha.clamp(0.0, 1.0),
    red: _gamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s).clamp(0.0, 1.0),
    green: _gamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s).clamp(0.0, 1.0),
    blue: _gamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s).clamp(0.0, 1.0),
  );
}

String _heatSemantics(DshUiChart chart) {
  final h = chart.heatmap!;
  (int, int)? high;
  (int, int)? low;
  for (var r = 0; r < h.rows.length; r++) {
    for (var c = 0; c < h.columns.length; c++) {
      final v = h.values[r][c];
      if (v == null) continue;
      if (high == null || v > h.values[high.$1][high.$2]!) high = (r, c);
      if (low == null || v < h.values[low.$1][low.$2]!) low = (r, c);
    }
  }
  String at((int, int)? cell) {
    if (cell == null) return '—';
    final (r, c) = cell;
    final where = [h.rows[r], h.columns[c]].where((s) => s.isNotEmpty).join(' ');
    final value = dshUiWithUnit(h.values[r][c], chart.unit);
    return where.isEmpty ? value : '$where $value';
  }

  return appL10n.viewChartHeatSemantics(h.rows.length, h.columns.length, at(high), at(low));
}
