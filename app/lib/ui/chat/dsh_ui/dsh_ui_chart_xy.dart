// Bars, lines and areas over categories (stacked, or lines over bars on a
// second axis), and horizontal bars.

part of 'dsh_ui_chart.dart';

/// Left and right ticks. A stack reaches its sum; the right axis has as many
/// ticks as the left, so both read off the same grid lines.
(List<double>, List<double>?) _xyAxes(DshUiChart chart) {
  final left = <double>[];
  final right = <double>[];
  var stacking = false;
  for (var s = 0; s < chart.series.length; s++) {
    if (_stacks(chart, s)) {
      stacking = true;
      continue;
    }
    (chart.series[s].right ? right : left).addAll(chart.series[s].values.whereType<double>());
  }
  if (stacking) {
    for (var i = 0; i < chart.categories.length; i++) {
      var up = 0.0;
      var down = 0.0;
      for (var s = 0; s < chart.series.length; s++) {
        final v = chart.series[s].values[i];
        if (v == null || !_stacks(chart, s)) continue;
        if (v >= 0) {
          up += v;
        } else {
          down += v;
        }
      }
      left
        ..add(up)
        ..add(down);
    }
  }
  // Bars and areas stand on zero (a bar chart's lines with them).
  final ticks = dshUiValueAxis(left, zero: chart.kind != DshUiChartKind.line);
  if (right.isEmpty) return (ticks, null);
  final rightBars = chart.kind == DshUiChartKind.bar && chart.series.any((s) => s.right && !s.line);
  final rightZero = rightBars || chart.kind == DshUiChartKind.area;
  return (ticks, _alignedTicks(right, ticks.length, zero: rightZero));
}

/// Where a stacked area's edges may bend, as (category, fraction of the way
/// to the next): every category, and every point where a stacked series
/// crosses zero between two.
List<(int, double)> _areaStops(DshUiChart chart) {
  final n = chart.categories.length;
  final stops = <(int, double)>[];
  for (var i = 0; i < n; i++) {
    stops.add((i, 0));
    if (i == n - 1) break;
    final cuts = <double>[];
    for (var s = 0; s < chart.series.length; s++) {
      if (!_stacks(chart, s)) continue;
      final a = chart.series[s].values[i] ?? 0;
      final b = chart.series[s].values[i + 1] ?? 0;
      if ((a > 0 && b < 0) || (a < 0 && b > 0)) {
        final gap = a - b;
        // Values of opposite sign as large as a double holds: in halves.
        cuts.add(gap.isFinite ? a / gap : (a / 2) / (a / 2 - b / 2));
      }
    }
    cuts.sort();
    for (final t in cuts) {
      if (t - stops.last.$2 > 1e-9) stops.add((i, t));
    }
  }
  return stops;
}

/// [series] at [stop], straight between two categories (a gap counts as 0).
double _areaValue(DshUiSeries series, (int, double) stop) {
  final (i, t) = stop;
  final a = series.values[i] ?? 0;
  return t == 0 ? a : a * (1 - t) + (series.values[i + 1] ?? 0) * t;
}

List<double> _xyScale(DshUiChart chart) {
  final (left, right) = _xyAxes(chart);
  return [left.first, left.last, right?.first ?? 0, right?.last ?? 1];
}

/// [count] evenly stepped nice ticks covering [values].
List<double> _alignedTicks(List<double> values, int count, {required bool zero}) {
  var lo = values.reduce(math.min);
  var hi = values.reduce(math.max);
  if (zero) {
    lo = math.min(0, lo);
    hi = math.max(0, hi);
  } else {
    var pad = (hi - lo) * 0.1;
    if (pad == 0 || !pad.isFinite) pad = hi.abs() * 0.1;
    if (pad == 0 || !pad.isFinite) pad = 1;
    lo -= pad;
    hi += pad;
  }
  if (lo == hi) hi = lo + 1;
  final steps = math.max(1, count - 1);
  var step = _niceStep((hi - lo) / steps);
  for (var tries = 0; tries < 8 && step.isFinite && step > 0; tries++) {
    final start = (lo / step + 1e-9).floorToDouble() * step;
    if (start + step * steps >= hi - step * 1e-9) {
      return [for (var i = 0; i <= steps; i++) _tidy(start + step * i, step)];
    }
    step = _niceStep(step * 1.0001);
  }
  return dshUiNiceTicks(lo, hi);
}

/// The smallest 1, 2, 2.5 or 5 × 10ⁿ at or above [raw]; NaN for nonsense.
double _niceStep(double raw) {
  if (!raw.isFinite || raw <= 0) return double.nan;
  final magnitude = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  for (final scale in const [1.0, 2.0, 2.5, 5.0]) {
    if (scale * magnitude >= raw * (1 - 1e-12)) return scale * magnitude;
  }
  return 10 * magnitude;
}

/// What does not change with the width: the axes, every label measured once
/// (a pinch on a wide chart lays out none of them again) and the bar slots.
class _XYText implements _Disposable {
  _XYText(this.chart, _Styles styles) {
    final (left, right) = _xyAxes(chart);
    ticks = left;
    rightTicks = right ?? const [];
    scale = [left.first, left.last, right?.first ?? 0, right?.last ?? 1];
    tickLabels = [for (final label in dshUiAxisLabels(ticks)) styles.text(label, styles.tick)];
    rightLabels = [for (final label in dshUiAxisLabels(rightTicks)) styles.text(label, styles.tick)];
    // l10n:keep font height measurement sample
    categoryHeight = styles.textHeight('国', styles.category);
    categories = [for (final c in chart.categories) styles.text(c, styles.category)];
    widest = categories.fold<double>(0, (w, p) => math.max(w, p.width));
    // A bar chart's bars side by side; a stack is one slot, a line none.
    var slots = 0;
    int? stackSlot;
    slotOf = [
      for (var s = 0; s < chart.series.length; s++)
        if (chart.kind != DshUiChartKind.bar || chart.series[s].line)
          -1
        else if (_stacks(chart, s))
          stackSlot ??= slots++
        else
          slots++,
    ];
    slotCount = slots;
  }

  final DshUiChart chart;
  late final List<double> ticks;
  late final List<double> rightTicks;

  /// [left lo, left hi, right lo, right hi].
  late final List<double> scale;
  late final List<TextPainter> tickLabels;
  late final List<TextPainter> rightLabels;
  late final double categoryHeight;

  /// Each category's name at its own width.
  late final List<TextPainter> categories;
  late final double widest;
  late final List<int> slotOf;
  late final int slotCount;

  @override
  void dispose() {
    _disposePainters(tickLabels);
    _disposePainters(rightLabels);
    _disposePainters(categories);
  }
}

class _XYGeometry implements _Disposable {
  _XYGeometry(this.text, Size size, _Styles styles) {
    final labelWidth = text.tickLabels.fold<double>(0, (w, p) => math.max(w, p.width));
    final rightWidth = text.rightLabels.isEmpty
        ? 0.0
        : text.rightLabels.fold<double>(0, (w, p) => math.max(w, p.width)) + 8;
    plot = Rect.fromLTRB(labelWidth + 8, 8, size.width - rightWidth, size.height - text.categoryHeight - 8);
    band = plot.width / chart.categories.length;
    // 类别标签放不下就隔几个画一个；只有比留给它的还宽的才另量一次（截断）。
    // 没有画图的宽度时一个也不画。
    final every = band > 0 ? math.max(1, ((math.min(text.widest, 72) + 8) / band).ceil()) : 0;
    final room = math.max(8.0, band * every - 4);
    categoryLabels = [
      for (var i = 0; i < chart.categories.length; i++)
        every == 0 || i % every != 0
            ? null
            : text.categories[i].width <= room
            ? text.categories[i]
            : styles.text(chart.categories[i], styles.category, maxWidth: room),
    ];
  }

  final _XYText text;
  late final List<TextPainter?> categoryLabels;
  late final Rect plot;
  late final double band;

  DshUiChart get chart => text.chart;
  List<double> get ticks => text.ticks;
  List<double> get rightTicks => text.rightTicks;
  List<double> get scale => text.scale;
  List<TextPainter> get tickLabels => text.tickLabels;
  List<TextPainter> get rightLabels => text.rightLabels;
  List<int> get slotOf => text.slotOf;
  int get slotCount => text.slotCount;

  double x(int index) => plot.left + band * index + band / 2;

  _Scale left(List<double> scale) => _Scale(scale[0], scale[1], plot.bottom, plot.top);

  _Scale right(List<double> scale) =>
      rightTicks.isEmpty ? left(scale) : _Scale(scale[2], scale[3], plot.bottom, plot.top);

  /// 这一类里最高的那个值的 y（提示框别盖住它）；没有值时为 null。
  double? topAt(int index) {
    final l = left(scale);
    final r = right(scale);
    double? top;
    var up = 0.0;
    var stacked = false;
    for (var s = 0; s < chart.series.length; s++) {
      final v = chart.series[s].values[index];
      if (v == null) continue;
      if (_stacks(chart, s)) {
        stacked = true;
        if (v > 0) up += v;
        continue;
      }
      final m = chart.series[s].right ? r : l;
      final at = slotOf[s] >= 0 ? math.min(m(v), m.zero) : m(v);
      top = top == null ? at : math.min(top, at);
    }
    if (stacked) top = math.min(top ?? double.infinity, l(up));
    return top;
  }

  int? indexAt(double dx) {
    if (chart.categories.isEmpty || band <= 0) return null;
    return ((dx - plot.left) / band).floor().clamp(0, chart.categories.length - 1);
  }

  @override
  void dispose() {
    for (var i = 0; i < categoryLabels.length; i++) {
      final label = categoryLabels[i];
      if (label != null && !identical(label, text.categories[i])) {
        label.dispose();
      }
    }
  }
}

class _XYPainter extends CustomPainter {
  _XYPainter(this.geo, this.styles, this.active, this.motion, {this.pinned = false})
    : super(repaint: motion.listenable);

  final _XYGeometry geo;
  final _Styles styles;
  final int? active;
  final _Motion motion;

  /// The axes' numbers are drawn at the page's edges ([_PinnedTicks]).
  final bool pinned;

  @override
  void paint(Canvas canvas, Size size) {
    final (chart, scale) = motion.at(geo.chart, geo.scale);
    final plot = geo.plot;
    final left = geo.left(scale);
    final right = geo.right(scale);
    final grid = Paint()
      ..color = styles.grid
      ..strokeWidth = 0.5;
    // Ticks slide with a glide; one outside the plot is not drawn.
    for (var i = 0; i < geo.ticks.length; i++) {
      final y = left(geo.ticks[i]);
      if (!left.shows(y)) continue;
      if (geo.ticks[i] != 0) {
        canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      }
      if (pinned) continue;
      final label = geo.tickLabels[i];
      label.paint(canvas, Offset(plot.left - 8 - label.width, y - label.height / 2));
    }
    for (var i = 0; i < (pinned ? 0 : geo.rightTicks.length); i++) {
      final y = right(geo.rightTicks[i]);
      if (!right.shows(y)) continue;
      final label = geo.rightLabels[i];
      label.paint(canvas, Offset(plot.right + 8, y - label.height / 2));
    }
    // 零线 / 底线稍重一点。
    final zero = left.zero;
    canvas.drawLine(
      Offset(plot.left, zero),
      Offset(plot.right, zero),
      Paint()
        ..color = styles.baseline
        ..strokeWidth = 1,
    );
    for (var i = 0; i < geo.categoryLabels.length; i++) {
      final label = geo.categoryLabels[i];
      if (label == null) continue;
      label.paint(canvas, Offset(geo.x(i) - label.width / 2, plot.bottom + 8));
    }
    if (chart.kind == DshUiChartKind.bar) _bars(canvas, chart, left, right);
    _lines(canvas, chart, left, right);
  }

  void _bars(Canvas canvas, DshUiChart chart, _Scale left, _Scale right) {
    final series = chart.series;
    final k = geo.slotCount;
    if (k == 0) return;
    var gap = 2.0;
    final group = geo.band * 0.72;
    var room = (group - gap * (k - 1)) / k;
    // More bars than the band has room for: thinner bars and gaps, the
    // group still inside its category.
    if (room < 2) {
      gap = math.min(gap, group / k * 0.25);
      room = (group - gap * (k - 1)) / k;
    }
    final barWidth = math.max(0.5, math.min(chart.stacked ? 28.0 : 24.0, room));
    final used = barWidth * k + gap * (k - 1);
    final grow = motion.grow.value;
    final paint = Paint();
    for (var i = 0; i < chart.categories.length; i++) {
      final left0 = geo.plot.left + geo.band * i + (geo.band - used) / 2;
      final dim = styles.fadeUnselected && active != null && active != i;
      // The outermost part of each stack gets the rounded end.
      int? lastUp;
      int? lastDown;
      if (chart.stacked) {
        for (var s = 0; s < series.length; s++) {
          final v = series[s].values[i];
          if (v == null || v == 0 || !_stacks(chart, s)) continue;
          if (v > 0) {
            lastUp = s;
          } else {
            lastDown = s;
          }
        }
      }
      var up = 0.0;
      var down = 0.0;
      for (var s = 0; s < series.length; s++) {
        final slot = geo.slotOf[s];
        final value = series[s].values[i];
        if (slot < 0 || value == null) continue;
        final m = series[s].right ? right : left;
        final zero = m.zero;
        var from = 0.0;
        var to = value;
        var end = true;
        final stacked = _stacks(chart, s);
        if (stacked) {
          if (value >= 0) {
            from = up;
            to = up += value;
            end = s == lastUp;
          } else {
            from = down;
            to = down += value;
            end = s == lastDown;
          }
        }
        final y0 = zero + (m(from) - zero) * grow;
        final y1 = zero + (m(to) - zero) * grow;
        var top = math.min(y0, y1);
        var bottom = math.max(y0, y1);
        // A hairline of card between the parts of a stack.
        if (stacked && from != 0) {
          if (value >= 0) {
            bottom -= 1;
          } else {
            top += 1;
          }
        }
        if (bottom - top < 0.5) continue;
        final x0 = left0 + slot * (barWidth + gap);
        final rect = Rect.fromLTRB(x0, top, x0 + barWidth, bottom);
        final r = end ? Radius.circular(math.min(4, math.min(barWidth / 2, rect.height))) : Radius.zero;
        final upward = value >= 0;
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            rect,
            topLeft: upward ? r : Radius.zero,
            topRight: upward ? r : Radius.zero,
            bottomLeft: upward ? Radius.zero : r,
            bottomRight: upward ? Radius.zero : r,
          ),
          paint..color = styles.series(s).withValues(alpha: dim ? 0.3 : 1),
        );
      }
    }
  }

  void _lines(Canvas canvas, DshUiChart chart, _Scale left, _Scale right) {
    final series = chart.series;
    final n = chart.categories.length;
    final grow = motion.grow.value;
    final bar = chart.kind == DshUiChartKind.bar;
    if (bar && !series.any((s) => s.line)) return;
    if (active case final a?) {
      canvas.drawLine(
        Offset(geo.x(a), geo.plot.top),
        Offset(geo.x(a), geo.plot.bottom),
        Paint()
          ..color = styles.guide
          ..strokeWidth = 1,
      );
    }
    final area = chart.kind == DshUiChartKind.area;
    // A stacked area stacks the way bars do: what lies above zero on what
    // lies above, what lies below on what lies below. Its edges bend only at
    // [stops], so between two stops every edge is straight.
    final stops = area && chart.stacked ? _areaStops(chart) : const <(int, double)>[];
    final ups = List<double>.filled(stops.length, 0);
    final downs = List<double>.filled(stops.length, 0);
    double xAt((int, double) stop) {
      final (i, t) = stop;
      final x = geo.x(i);
      return t == 0 ? x : x + (geo.x(i + 1) - x) * t;
    }

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final dot = Paint();
    for (var s = 0; s < series.length; s++) {
      if (bar && !series[s].line) continue;
      final m = series[s].right ? right : left;
      final base = m.zero;
      double yOf(double v) => base + (m(v) - base) * grow;
      final color = styles.series(s);
      final stacked = stops.isNotEmpty && _stacks(chart, s);
      final path = Path();
      // The value each category's dot sits at, for a stacked series.
      var tops = const <double>[];
      if (stacked) {
        final values = [for (final stop in stops) _areaValue(series[s], stop)];
        // Which side of zero each stretch between two stops lies on; one at
        // zero all along goes with the stretch before it (or after it).
        final sides = [for (var j = 0; j + 1 < stops.length; j++) (values[j] + values[j + 1]).sign.toInt()];
        var carry = 0;
        for (var j = 0; j < sides.length; j++) {
          if (sides[j] == 0) sides[j] = carry;
          carry = sides[j];
        }
        carry = 1;
        for (var j = sides.length - 1; j >= 0; j--) {
          if (sides[j] == 0) sides[j] = carry;
          carry = sides[j];
        }
        int sideAt(int j) => values[j] > 0
            ? 1
            : values[j] < 0
            ? -1
            : sides.isEmpty
            ? 1
            : sides[math.max(0, j - 1)];
        double edge(int j, int side) => side > 0 ? ups[j] + math.max(values[j], 0) : downs[j] + math.min(values[j], 0);
        // Each run of stretches on one side is a band of its own; where the
        // series crosses zero its line breaks and goes on from the other side.
        final runs = <(int, int, int)>[];
        if (sides.isEmpty) {
          runs.add((0, 0, sideAt(0)));
        } else {
          var first = 0;
          for (var j = 1; j <= sides.length; j++) {
            if (j < sides.length && sides[j] == sides[first]) continue;
            runs.add((first, j, sides[first]));
            first = j;
          }
        }
        final band = Path();
        for (final (first, last, side) in runs) {
          for (var j = first; j <= last; j++) {
            final p = Offset(xAt(stops[j]), yOf(edge(j, side)));
            if (j == first) {
              path.moveTo(p.dx, p.dy);
              band.moveTo(p.dx, p.dy);
            } else {
              path.lineTo(p.dx, p.dy);
              band.lineTo(p.dx, p.dy);
            }
          }
          for (var j = last; j >= first; j--) {
            band.lineTo(xAt(stops[j]), yOf(side > 0 ? ups[j] : downs[j]));
          }
          band.close();
        }
        canvas.drawPath(band, Paint()..color = color.withValues(alpha: styles.dark ? 0.30 : 0.24));
        tops = [
          for (var j = 0; j < stops.length; j++)
            if (stops[j].$2 == 0) edge(j, sideAt(j)),
        ];
        for (var j = 0; j < stops.length; j++) {
          ups[j] += math.max(values[j], 0);
          downs[j] += math.min(values[j], 0);
        }
      } else {
        var open = false;
        // Each unbroken run of an area is filled down to the baseline.
        final fills = <Path>[];
        Path? fill;
        double? runStart;
        double? runEnd;
        void closeRun() {
          final run = fill;
          final start = runStart;
          final end = runEnd;
          if (run != null && start != null && end != null) {
            fills.add(
              run
                ..lineTo(end, base)
                ..lineTo(start, base)
                ..close(),
            );
          }
          fill = null;
        }

        for (var i = 0; i < n; i++) {
          final v = series[s].values[i];
          if (v == null) {
            open = false;
            closeRun();
            continue;
          }
          final p = Offset(geo.x(i), yOf(v));
          if (open) {
            path.lineTo(p.dx, p.dy);
            fill?.lineTo(p.dx, p.dy);
          } else {
            path.moveTo(p.dx, p.dy);
            if (area) {
              fill = Path()..moveTo(p.dx, p.dy);
              runStart = p.dx;
            }
          }
          runEnd = p.dx;
          open = true;
        }
        closeRun();
        if (fills.isNotEmpty) {
          // Several series overlap: each a little fainter, so lower ones show.
          final top = series.length > 1 ? 0.16 : 0.24;
          final shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              color.withValues(alpha: top),
              color.withValues(alpha: 0.02),
            ],
          ).createShader(Rect.fromLTRB(geo.plot.left, geo.plot.top, geo.plot.right, base));
          for (final f in fills) {
            canvas.drawPath(f, Paint()..shader = shader);
          }
        }
      }
      canvas.drawPath(path, stroke..color = color);
      // 点少时每点一个小圆；点多时只画选中的和孤立的点（前后都断开，
      // 否则这一点在线上看不见）。
      for (var i = 0; i < n; i++) {
        final v = series[s].values[i];
        if (v == null && !stacked) continue;
        final lonely =
            !stacked && (i == 0 || series[s].values[i - 1] == null) && (i == n - 1 || series[s].values[i + 1] == null);
        final isActive = active == i;
        // A stack's dots would crowd where its bands run thin.
        if (!(isActive || lonely || (n <= 12 && !stacked))) continue;
        final c = Offset(geo.x(i), yOf(stacked ? tops[i] : v!));
        final r = isActive ? 4.5 : 3.0;
        canvas.drawCircle(c, r + 2, dot..color = styles.surface);
        canvas.drawCircle(c, r, dot..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_XYPainter old) =>
      old.geo != geo ||
      old.active != active ||
      old.styles != styles ||
      old.pinned != pinned ||
      !old.motion.same(motion);
}

// ───────────────────────── 横向柱状 ─────────────────────────

/// [lo, hi] of the bars; a stack reaches its sum.
List<double> _hbarScale(DshUiChart chart) {
  final values = <double>[];
  for (var i = 0; i < chart.categories.length; i++) {
    var up = 0.0;
    var down = 0.0;
    for (final s in chart.series) {
      final v = s.values[i];
      if (v == null) continue;
      if (!chart.stacked) {
        values.add(v);
      } else if (v >= 0) {
        up += v;
      } else {
        down += v;
      }
    }
    if (chart.stacked) values.addAll([up, down]);
  }
  final lo = values.isEmpty ? 0.0 : math.min(0.0, values.reduce(math.min));
  var hi = values.isEmpty ? 1.0 : math.max(0.0, values.reduce(math.max));
  if (lo == hi) hi = lo + 1;
  return [lo, hi];
}

class _HBarGeometry implements _Disposable {
  _HBarGeometry(this.chart, Size size, this.rowHeight, _Styles styles) {
    scale = _hbarScale(chart);
    final labelMax = math.max(48.0, size.width * 0.32);
    labels = [for (final c in chart.categories) styles.text(c, styles.label, maxWidth: labelMax)];
    final labelWidth = labels.fold<double>(0, (w, p) => math.max(w, p.width));
    // One series, or a stack: the number (its total) at the end of the bar.
    valued = chart.series.length == 1 || chart.stacked;
    totals = [
      for (var i = 0; i < chart.categories.length; i++)
        chart.series.every((s) => s.values[i] == null)
            ? null
            : chart.series.fold<double>(0, (sum, s) => sum + (s.values[i] ?? 0)),
    ];
    valueLabels = valued ? [for (final v in totals) styles.number(dshUiWithUnit(v, chart.unit))] : const [];
    // A total sits past its bar's end: right of zero, or left for a loss.
    var right = 0.0;
    var left = 0.0;
    for (var i = 0; i < valueLabels.length; i++) {
      final w = valueLabels[i].width;
      if ((totals[i] ?? 0) < 0) {
        left = math.max(left, w);
      } else {
        right = math.max(right, w);
      }
    }
    barLeft = labelWidth + 12 + (left > 0 ? left + 8 : 0);
    barWidth = math.max(24, size.width - barLeft - (valued ? right + 8 : 0));
  }

  final DshUiChart chart;
  final double rowHeight;

  /// [lo, hi].
  late final List<double> scale;
  late final List<TextPainter> labels;
  late final List<double?> totals;
  late final List<TextPainter> valueLabels;
  late final bool valued;
  late final double barLeft;
  late final double barWidth;

  _Scale x(List<double> scale) => _Scale(scale[0], scale[1], barLeft, barLeft + barWidth);

  @override
  void dispose() {
    _disposePainters(labels);
    _disposePainters(valueLabels);
  }
}

class _HBarPainter extends CustomPainter {
  _HBarPainter(this.geo, this.styles, this.active, this.motion) : super(repaint: motion.listenable);

  final _HBarGeometry geo;
  final _Styles styles;
  final int? active;
  final _Motion motion;

  @override
  void paint(Canvas canvas, Size size) {
    final (chart, scale) = motion.at(geo.chart, geo.scale);
    final x = geo.x(scale);
    final series = chart.series;
    final k = chart.stacked ? 1 : series.length;
    const gap = 2.0;
    final thickness = k == 1 ? 14.0 : math.min(10.0, (geo.rowHeight - 14 - gap * (k - 1)) / k);
    final used = thickness * k + gap * (k - 1);
    final zero = x.zero;
    final grow = motion.grow.value;
    final paint = Paint();
    if (scale[0] < 0) {
      canvas.drawLine(
        Offset(zero, 0),
        Offset(zero, size.height),
        Paint()
          ..color = styles.baseline
          ..strokeWidth = 1,
      );
    }
    for (var i = 0; i < chart.categories.length; i++) {
      final top = geo.rowHeight * i;
      final mid = top + geo.rowHeight / 2;
      final dim = styles.fadeUnselected && active != null && active != i;
      final label = geo.labels[i];
      label.paint(canvas, Offset(0, mid - label.height / 2));
      int? lastUp;
      int? lastDown;
      if (chart.stacked) {
        for (var s = 0; s < series.length; s++) {
          final v = series[s].values[i];
          if (v == null || v == 0) continue;
          if (v > 0) {
            lastUp = s;
          } else {
            lastDown = s;
          }
        }
      }
      var up = 0.0;
      var down = 0.0;
      // The far ends on each side: a total sits past the one of its sign.
      var upTip = zero;
      var downTip = zero;
      for (var s = 0; s < series.length; s++) {
        final value = series[s].values[i];
        if (value == null) continue;
        var from = 0.0;
        var to = value;
        var end = true;
        if (chart.stacked) {
          if (value >= 0) {
            from = up;
            to = up += value;
            end = s == lastUp;
          } else {
            from = down;
            to = down += value;
            end = s == lastDown;
          }
        }
        final x0 = zero + (x(from) - zero) * grow;
        final x1 = zero + (x(to) - zero) * grow;
        var l = math.min(x0, x1);
        var r = math.max(x0, x1);
        if (chart.stacked && from != 0) {
          if (value >= 0) {
            l += 1;
          } else {
            r -= 1;
          }
        }
        final y0 = mid - used / 2 + (chart.stacked ? 0 : s * (thickness + gap));
        final rect = Rect.fromLTRB(l, y0, r, y0 + thickness);
        if (value >= 0) {
          upTip = math.max(upTip, x1);
        } else {
          downTip = math.min(downTip, x1);
        }
        if (rect.width < 0.5) continue;
        final corner = end ? Radius.circular(math.min(4, math.min(thickness / 2, rect.width))) : Radius.zero;
        final rightward = value >= 0;
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            rect,
            topRight: rightward ? corner : Radius.zero,
            bottomRight: rightward ? corner : Radius.zero,
            topLeft: rightward ? Radius.zero : corner,
            bottomLeft: rightward ? Radius.zero : corner,
          ),
          paint..color = styles.series(s).withValues(alpha: dim ? 0.3 : 1),
        );
      }
      final total = geo.totals[i];
      if (geo.valued && total != null) {
        final value = geo.valueLabels[i];
        final dx = total < 0 ? downTip - 6 - value.width : upTip + 6;
        value.paint(canvas, Offset(dx, mid - value.height / 2));
      }
    }
  }

  @override
  bool shouldRepaint(_HBarPainter old) =>
      old.geo != geo || old.active != active || old.styles != styles || !old.motion.same(motion);
}
