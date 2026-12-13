// `plot`: y = f(x) curves, points and marks, drawn natively. When a live
// card's inputs move, the curves glide to their new shape (the axes too,
// continuously: ticks slide instead of jumping); a finger on the plot reads
// every curve at that x. Full screen, [DshUiPlotZoom]
// (dsh_ui_fullscreen_plot.dart) draws a window of the same plot with the same
// painter, the formulas sampled again for whatever the fingers show.

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../theme/theme.dart';
import 'dsh_ui_chart.dart' show dshUiNiceTicks;
import 'dsh_ui_fullscreen_fill.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_style.dart';

part 'dsh_ui_fullscreen_plot.dart';

class DshUiPlotView extends StatefulWidget {
  const DshUiPlotView({super.key, required this.node, this.animate = false, this.height});

  final DshUiPlot node;

  /// Curves draw themselves in once, right after the reply finished.
  final bool animate;

  /// The plot with its tick labels (not the legend or the axis names); null
  /// is a card's [DshUiMetrics.chartHeight].
  final double? height;

  @override
  State<DshUiPlotView> createState() => _DshUiPlotViewState();
}

class _DshUiPlotViewState extends State<DshUiPlotView> with TickerProviderStateMixin {
  late final AnimationController _draw = AnimationController(
    vsync: this,
    duration: AppMotion.slow,
    value: widget.animate ? 0 : 1,
  );
  late final Animation<double> _drawn = CurvedAnimation(parent: _draw, curve: Curves.easeOutCubic);
  late final AnimationController _morph = AnimationController(vsync: this, duration: AppMotion.standard, value: 1);
  late final Animation<double> _morphed = CurvedAnimation(parent: _morph, curve: AppMotion.glide);

  /// The shape the curves glide from; null at rest.
  _Frame? _from;

  /// Where the finger reads the curves (in x units); null when not touching.
  double? _scrub;

  _Frame get _shown {
    final to = _Frame.of(widget.node);
    final from = _from;
    return from == null ? to : _Frame.lerp(from, to, _morphed.value);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_draw.value >= 1 || _draw.isAnimating) return;
    if (AppMotion.reduced(context)) {
      _draw.value = 1;
    } else {
      _draw.forward();
    }
  }

  @override
  void didUpdateWidget(DshUiPlotView old) {
    super.didUpdateWidget(old);
    // A live card parsed again with nothing changed draws the same: no
    // glide, and a finger's readout stays.
    if (identical(old.node, widget.node) || _sameDrawing(old.node, widget.node)) return;
    if (AppMotion.reduced(context)) {
      _from = null;
      return;
    }
    // Interruptible: glide on from wherever the last glide had got to.
    final from = _from;
    _from = from == null ? _Frame.of(old.node) : _Frame.lerp(from, _Frame.of(old.node), _morphed.value);
    _morph.forward(from: 0);
  }

  @override
  void dispose() {
    _draw.dispose();
    _morph.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final styles = _Styles.of(context);
    return Semantics(
      container: true,
      label: _semantics(node),
      child: ExcludeSemantics(
        child: _Framed(
          node: node,
          plot: SizedBox(
            height: widget.height ?? DshUiMetrics.chartHeight,
            child: LayoutBuilder(
              builder: (context, box) => AnimatedBuilder(
                animation: Listenable.merge([_drawn, _morphed]),
                builder: (context, _) {
                  final frame = _shown;
                  final geo = _Geometry(frame, box.biggest, styles);
                  final scrub = _scrub;
                  final ys = scrub == null ? null : [for (var i = 0; i < frame.curves.length; i++) frame.yAt(i, scrub)];
                  void read(Offset at) {
                    final x = geo.xAt(at.dx);
                    if (x != _scrub) setState(() => _scrub = x);
                  }

                  void leave() {
                    if (_scrub != null) setState(() => _scrub = null);
                  }

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) => read(d.localPosition),
                    onTapUp: (_) => leave(),
                    // A scroll that wins over the touch takes the readout away too.
                    onTapCancel: leave,
                    onHorizontalDragStart: (d) => read(d.localPosition),
                    onHorizontalDragUpdate: (d) => read(d.localPosition),
                    onHorizontalDragEnd: (_) => leave(),
                    onHorizontalDragCancel: leave,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: CustomPaint(painter: _PlotPainter(geo, styles, _drawn.value, scrub, ys)),
                          ),
                        ),
                        if (scrub != null) _readout(context, geo, scrub, ys!, box.maxWidth),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [a] and [b] draw the same: ranges, every curve's samples, points, marks.
bool _sameDrawing(DshUiPlot a, DshUiPlot b) {
  if (a.xMin != b.xMin || a.xMax != b.xMax || a.yMin != b.yMin || a.yMax != b.yMax) return false;
  if (a.curves.length != b.curves.length || a.marks.length != b.marks.length) return false;
  for (var i = 0; i < a.curves.length; i++) {
    if (!listEquals(a.curves[i].ys, b.curves[i].ys)) return false;
  }
  for (var i = 0; i < a.marks.length; i++) {
    final (m, n) = (a.marks[i], b.marks[i]);
    if (m.x != n.x || m.y != n.y || m.label != n.label) return false;
  }
  return listEquals(a.points, b.points);
}

String _semantics(DshUiPlot node) {
  final names = [for (final c in node.curves) ?c.name].join(appL10n.viewListSeparator);
  return appL10n.viewUiSummaryPlot(
    '${names.isEmpty ? '' : '$names, '}x ${formatDshUiNumber(node.xMin)}–${formatDshUiNumber(node.xMax)}',
  );
}

/// The plot with what goes round it: the key (two curves or more), the axis
/// names and the caption. [plot] has a height of its own.
class _Framed extends StatelessWidget {
  const _Framed({required this.node, required this.plot, this.footer});

  final DshUiPlot node;
  final Widget plot;

  /// Under the caption (full screen: how to zoom).
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final palette = DshUiPalette.of(context);
    // One curve needs no key: its name is in what the plot reads out.
    final legend = node.curves.length > 1;
    final label = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontSize: 12);
    final axisLabel = theme.textTheme.labelSmall?.copyWith(color: dsh.textTertiary, fontSize: 11);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (legend) ...[
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              for (var i = 0; i < node.curves.length; i++)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 12,
                      height: 2,
                      decoration: BoxDecoration(
                        color: palette[i % palette.length],
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(node.curves[i].name ?? context.l10n.viewChartSeries(i + 1), style: label),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (node.yLabel case final y?) ...[Text(y, style: axisLabel), const SizedBox(height: 4)],
        plot,
        if (node.xLabel case final x?) ...[
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerRight,
            child: Text(x, style: axisLabel),
          ),
        ],
        if (node.caption case final caption?) ...[
          const SizedBox(height: 8),
          Text(caption, style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary)),
        ],
        ?footer,
      ],
    );
  }
}

/// The values under the finger ([_readoutBox]) over the line, kept inside
/// [width].
Widget _readout(BuildContext context, _Geometry geo, double x, List<double?> ys, double width) {
  final left = (geo.xOf(x) - 56).clamp(0.0, math.max(0.0, width - 112)).toDouble();
  return Positioned(
    left: left,
    top: 0,
    child: IgnorePointer(child: _readoutBox(context, x, ys)),
  );
}

/// x, then each curve's y there ([ys], null where a curve has none); to
/// [digits] decimals (x, y) at most, or as a card writes numbers.
Widget _readoutBox(BuildContext context, double x, List<double?> ys, {(int, int)? digits}) {
  String number(double v, int? at) => at == null ? formatDshUiNumber(v) : _tickLabel(v, at);
  final theme = Theme.of(context);
  final dsh = DshColors.of(context);
  final palette = DshUiPalette.of(context);
  final value = AppType.tabular(theme.textTheme.labelLarge!.copyWith(color: theme.colorScheme.onSurface));
  final rows = <Widget>[
    for (var i = 0; i < ys.length; i++)
      if (ys[i] case final y?)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: palette[i % palette.length], shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text(number(y, digits?.$2), style: value),
            ],
          ),
        ),
  ];
  return GlassSurface(
    tier: GlassTier.sheet,
    blur: false,
    borderRadius: const BorderRadius.all(Radius.circular(12)),
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'x = ${number(x, digits?.$1)}',
          style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary)),
        ),
        ...rows,
      ],
    ),
  );
}

/// What is drawn, in data units: a [DshUiPlot] or a point of a glide between
/// two, or (full screen) a window onto one. Each curve's samples are evenly
/// spaced from [sampleFrom] to [sampleTo]; in a card that is the x range,
/// full screen it reaches past the window on both sides.
final class _Frame {
  _Frame(
    this.xMin,
    this.xMax,
    this.yMin,
    this.yMax,
    this.curves,
    this.points,
    this.marks, {
    double? sampleFrom,
    double? sampleTo,
  }) : sampleFrom = sampleFrom ?? xMin,
       sampleTo = sampleTo ?? xMax;

  factory _Frame.of(DshUiPlot p) => _Frame(
    p.xMin,
    p.xMax,
    p.yMin,
    p.yMax,
    [for (final c in p.curves) c.ys],
    p.points,
    [for (final m in p.marks) (m.x, m.y, m.label)],
  );

  final double xMin;
  final double xMax;
  final double yMin;
  final double yMax;
  final double sampleFrom;
  final double sampleTo;
  final List<List<double?>> curves;
  final List<(double, double)> points;
  final List<(double, double, String?)> marks;

  /// Same counts glide value by value; anything new simply is there.
  static _Frame lerp(_Frame a, _Frame b, double t) {
    double l(double x, double y) => lerpDouble(x, y, t)!;
    return _Frame(
      l(a.xMin, b.xMin),
      l(a.xMax, b.xMax),
      l(a.yMin, b.yMin),
      l(a.yMax, b.yMax),
      [
        for (var i = 0; i < b.curves.length; i++)
          i < a.curves.length
              ? [
                  for (var s = 0; s < b.curves[i].length; s++)
                    switch ((a.curves[i][s], b.curves[i][s])) {
                      (final from?, final to?) => l(from, to),
                      (_, final to) => to,
                    },
                ]
              : b.curves[i],
      ],
      a.points.length == b.points.length
          ? [
              for (var i = 0; i < b.points.length; i++)
                (l(a.points[i].$1, b.points[i].$1), l(a.points[i].$2, b.points[i].$2)),
            ]
          : b.points,
      a.marks.length == b.marks.length
          ? [
              for (var i = 0; i < b.marks.length; i++)
                (l(a.marks[i].$1, b.marks[i].$1), l(a.marks[i].$2, b.marks[i].$2), b.marks[i].$3),
            ]
          : b.marks,
      sampleFrom: l(a.sampleFrom, b.sampleFrom),
      sampleTo: l(a.sampleTo, b.sampleTo),
    );
  }

  /// Where sample [s] of [count] falls (as [dshUiPlotX] does for a card).
  double sampleX(int s, int count) => sampleFrom + (sampleTo - sampleFrom) * (s / (count - 1));

  /// Curve [i] at [x], read between its samples; null in a gap. Across a
  /// break the painter leaves (an asymptote) it takes the nearer sample
  /// instead of a value from the jump.
  double? yAt(int i, double x) {
    final ys = curves[i];
    final last = ys.length - 1;
    final at = (x - sampleFrom) / (sampleTo - sampleFrom) * last;
    if (!at.isFinite || at < 0 || at > last) return null;
    final s = at.floor().clamp(0, last - 1);
    final a = ys[s];
    final b = ys[s + 1];
    final near = (at - s) < 0.5 ? a : b;
    if (a == null || b == null || (b - a).abs() > (yMax - yMin) * dshUiPlotBreak) return near;
    return a + (b - a) * (at - s);
  }
}

class _Styles {
  const _Styles({
    required this.tick,
    required this.grid,
    required this.axis,
    required this.guide,
    required this.surface,
    required this.ink,
    required this.accent,
    required this.dark,
    required this.palette,
    required this.markLabel,
    required this.scaler,
  });

  factory _Styles.of(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final small = theme.textTheme.labelSmall!.copyWith(fontSize: 11);
    return _Styles(
      tick: AppType.tabular(small.copyWith(color: dsh.textTertiary)),
      grid: theme.colorScheme.outlineVariant.withValues(alpha: 0.55),
      axis: theme.colorScheme.outlineVariant,
      guide: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.35),
      surface: context.dshUiCardSurface,
      ink: theme.colorScheme.onSurface,
      accent: theme.colorScheme.primary,
      dark: theme.brightness == Brightness.dark,
      palette: DshUiPalette.of(context),
      markLabel: AppType.tabular(
        theme.textTheme.labelSmall!.copyWith(
          color: theme.colorScheme.primary,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
      scaler: MediaQuery.textScalerOf(context),
    );
  }

  final TextStyle tick;
  final Color grid;
  final Color axis;
  final Color guide;
  final Color surface;
  final Color ink;
  final Color accent;
  final bool dark;
  final List<Color> palette;
  final TextStyle markLabel;
  final TextScaler scaler;

  TextPainter text(String s, TextStyle style) => TextPainter(
    text: TextSpan(text: s, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
}

class _Geometry {
  _Geometry(this.frame, Size size, _Styles styles) : inside = false {
    // Ticks inside the range only, so a gliding range slides its lines
    // along instead of snapping to rounder ends.
    yTicks = [
      for (final t in dshUiNiceTicks(frame.yMin, frame.yMax))
        if (t >= frame.yMin && t <= frame.yMax) t,
    ];
    xTicks = [
      for (final t in dshUiNiceTicks(frame.xMin, frame.xMax))
        if (t >= frame.xMin && t <= frame.xMax) t,
    ];
    yLabels = [for (final t in yTicks) styles.text(formatDshUiCompact(t), styles.tick)];
    xLabels = [for (final t in xTicks) styles.text(formatDshUiCompact(t), styles.tick)];
    final labelWidth = yLabels.fold<double>(0, (w, p) => math.max(w, p.width));
    final labelHeight = styles.text('0', styles.tick).height;
    plot = Rect.fromLTRB(labelWidth + 8, labelHeight / 2, size.width - 4, size.height - labelHeight - 8);
  }

  /// Full screen: the y labels sit inside the plot, on their lines, so the
  /// plot never shifts sideways as they change under the fingers; ticks come
  /// about every 64 (y) and 56 (x) points, written to the decimals their
  /// step needs.
  _Geometry.full(this.frame, Size size, _Styles styles) : inside = true {
    final labelHeight = styles.text('0', styles.tick).height;
    plot = Rect.fromLTRB(0, 0, size.width, size.height - labelHeight - 8);
    final (ys, yAt) = _ticksWithin(frame.yMin, frame.yMax, (plot.height / 64).round().clamp(2, 12));
    final (xs, xAt) = _ticksWithin(frame.xMin, frame.xMax, (plot.width / 56).round().clamp(2, 12));
    yTicks = ys;
    xTicks = xs;
    yDigits = yAt;
    xDigits = xAt;
    yLabels = [for (final t in ys) styles.text(_tickLabel(t, yDigits), styles.tick)];
    xLabels = [for (final t in xs) styles.text(_tickLabel(t, xDigits), styles.tick)];
  }

  final _Frame frame;
  final bool inside;

  /// Decimals of the tick labels (full screen); under 0 for steps of
  /// tens or more ([_tickLabel]).
  int xDigits = 0;
  int yDigits = 0;
  late final List<double> yTicks;
  late final List<double> xTicks;
  late final List<TextPainter> yLabels;
  late final List<TextPainter> xLabels;
  late final Rect plot;

  double xOf(double x) => plot.left + (x - frame.xMin) / (frame.xMax - frame.xMin) * plot.width;
  double yOf(double y) => plot.bottom - (y - frame.yMin) / (frame.yMax - frame.yMin) * plot.height;
  double xAt(double dx) => frame.xMin + ((dx - plot.left) / plot.width).clamp(0.0, 1.0) * (frame.xMax - frame.xMin);
}

/// Round ticks (1, 2, 2.5 or 5 × 10ⁿ apart, about [segments] gaps) inside
/// [lo]..[hi], and the decimals that step needs (under 0: a step of tens,
/// hundreds…). At most 64.
(List<double>, int) _ticksWithin(double lo, double hi, int segments) {
  final raw = (hi - lo) / segments;
  if (!raw.isFinite || raw <= 0) return (const <double>[], 0);
  final exponent = (math.log(raw) / math.ln10).floor();
  final magnitude = math.pow(10, exponent).toDouble();
  var (scale, extra) = (10.0, -1);
  for (final (s, e) in const [(1.0, 0), (2.0, 0), (2.5, 1), (5.0, 0)]) {
    if (s * magnitude >= raw * (1 - 1e-12)) {
      (scale, extra) = (s, e);
      break;
    }
  }
  final step = scale * magnitude;
  // A step down among the last digits of a double rounds to nothing (10ⁿ
  // underflows): no ticks rather than NaN ones.
  if (!step.isFinite || step <= 0) return (const <double>[], 0);
  final first = (lo / step - 1e-9).ceilToDouble();
  if (!first.isFinite) return (const <double>[], 0);
  final ticks = <double>[];
  for (var i = 0; i < 64; i++) {
    final t = (first + i) * step;
    if (t > hi + step * 1e-9) break;
    ticks.add(t);
  }
  return (ticks, extra - exponent);
}

/// [t] to [digits] decimals, less any trailing zeros (0.5, 1, 1.5). Past
/// what that writes apart (a step under 10⁻¹², a number past 10¹⁵): as
/// m.mm…e±n, to as many digits as the step needs.
String _tickLabel(double t, int digits) {
  if (!t.isFinite) return '—';
  if (digits > 12 || t.abs() >= 1e15) {
    if (t == 0) return '0';
    final exponent = (math.log(t.abs()) / math.ln10).floor();
    return t.toStringAsExponential((exponent + digits).clamp(2, 20));
  }
  final fixed = formatDshUiFixed(t, math.max(digits, 0));
  return fixed.contains('.') ? fixed.replaceFirst(RegExp(r'\.?0+$'), '') : fixed;
}

class _PlotPainter extends CustomPainter {
  _PlotPainter(this.geo, this.styles, this.drawn, this.scrub, this.scrubYs);

  final _Geometry geo;
  final _Styles styles;

  /// How much of each curve is drawn in (0..1), left to right.
  final double drawn;
  final double? scrub;

  /// Each curve's y at [scrub].
  final List<double?>? scrubYs;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = geo.plot;
    final frame = geo.frame;
    final grid = Paint()
      ..color = styles.grid
      ..strokeWidth = 0.5;
    for (var i = 0; i < geo.yTicks.length; i++) {
      final y = geo.yOf(geo.yTicks[i]);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      if (geo.inside) continue;
      final label = geo.yLabels[i];
      label.paint(canvas, Offset(plot.left - 8 - label.width, y - label.height / 2));
    }
    var lastRight = double.negativeInfinity;
    for (var i = 0; i < geo.xTicks.length; i++) {
      final x = geo.xOf(geo.xTicks[i]);
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), grid);
      final label = geo.xLabels[i];
      // A label wider than the whole plot (huge text scale) is left out.
      if (label.width > size.width) continue;
      final left = (x - label.width / 2).clamp(0.0, size.width - label.width);
      // Labels that would touch the one before are left out.
      if (left < lastRight + 6) continue;
      label.paint(canvas, Offset(left, plot.bottom + 6));
      lastRight = left + label.width;
    }
    // The axes themselves, where they cross the view, a little firmer.
    final axis = Paint()
      ..color = styles.axis
      ..strokeWidth = 1;
    if (frame.yMin <= 0 && frame.yMax >= 0) {
      canvas.drawLine(Offset(plot.left, geo.yOf(0)), Offset(plot.right, geo.yOf(0)), axis);
    }
    if (frame.xMin <= 0 && frame.xMax >= 0) {
      canvas.drawLine(Offset(geo.xOf(0), plot.top), Offset(geo.xOf(0), plot.bottom), axis);
    }

    canvas.save();
    canvas.clipRect(plot.inflate(2));
    final span = frame.yMax - frame.yMin;
    // A lone curve is shaded down to its baseline (y = 0, or the bottom).
    final shade = frame.curves.length == 1;
    final base = geo.yOf(frame.yMin <= 0 && frame.yMax >= 0 ? 0 : frame.yMin);
    for (var c = 0; c < frame.curves.length; c++) {
      final ys = frame.curves[c];
      final count = ys.length;
      final last = drawn * (count - 1);
      final path = Path();
      final runs = <List<Offset>>[];
      var open = false;
      double? previous;
      for (var s = 0; s < count && s <= last.ceil(); s++) {
        final sample = ys[s];
        if (sample == null) {
          open = false;
          previous = null;
          continue;
        }
        // A jump far off the chart (an asymptote): break the line rather
        // than draw a wall from top to bottom.
        if (previous != null && (sample - previous).abs() > span * dshUiPlotBreak) open = false;
        previous = sample;
        var y = sample;
        var x = frame.sampleX(s, count);
        if (s > last && s > 0 && ys[s - 1] != null) {
          // The tip of a curve still drawing in: part of the way to this sample.
          final f = last - (s - 1);
          x = frame.sampleX(s - 1, count) + (x - frame.sampleX(s - 1, count)) * f;
          y = ys[s - 1]! + (y - ys[s - 1]!) * f;
        }
        final p = Offset(geo.xOf(x), geo.yOf(y.clamp(frame.yMin - span * 2, frame.yMax + span * 2)));
        if (open) {
          path.lineTo(p.dx, p.dy);
          runs.last.add(p);
        } else {
          path.moveTo(p.dx, p.dy);
          runs.add([p]);
        }
        open = true;
      }
      final color = styles.palette[c % styles.palette.length];
      if (shade) {
        final shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: styles.dark ? 0.26 : 0.18),
            color.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTRB(plot.left, plot.top, plot.right, plot.bottom));
        for (final run in runs.where((r) => r.length > 1)) {
          final fill = Path()..moveTo(run.first.dx, base);
          for (final p in run) {
            fill.lineTo(p.dx, p.dy);
          }
          fill
            ..lineTo(run.last.dx, base)
            ..close();
          canvas.drawPath(fill, Paint()..shader = shader);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    final pointColor = styles.palette[frame.curves.length % styles.palette.length];
    final reveal = Curves.easeOut.transform(drawn);
    for (final (x, y) in frame.points) {
      final c = Offset(geo.xOf(x), geo.yOf(y));
      canvas.drawCircle(c, 3 * reveal + 1.5, Paint()..color = styles.surface);
      canvas.drawCircle(c, 3 * reveal, Paint()..color = pointColor);
    }
    canvas.restore();

    if ((scrub, scrubYs) case (final x?, final ys?)) {
      final at = geo.xOf(x);
      canvas.drawLine(
        Offset(at, plot.top),
        Offset(at, plot.bottom),
        Paint()
          ..color = styles.guide
          ..strokeWidth = 1,
      );
      for (var c = 0; c < ys.length; c++) {
        final y = ys[c];
        if (y == null || y < frame.yMin || y > frame.yMax) continue;
        final p = Offset(at, geo.yOf(y));
        canvas.drawCircle(p, 6.5, Paint()..color = styles.surface);
        canvas.drawCircle(p, 4.5, Paint()..color = styles.palette[c % styles.palette.length]);
      }
    }

    for (final (x, y, label) in frame.marks) {
      if (x < frame.xMin || x > frame.xMax || y < frame.yMin || y > frame.yMax) continue;
      final c = Offset(geo.xOf(x), geo.yOf(y));
      // A soft halo, a ring of the card's own colour, the dot.
      canvas.drawCircle(c, 10 * reveal, Paint()..color = styles.accent.withValues(alpha: styles.dark ? 0.22 : 0.14));
      canvas.drawCircle(c, 6 * reveal, Paint()..color = styles.surface);
      canvas.drawCircle(c, 4 * reveal, Paint()..color = styles.accent);
      if (label == null || reveal < 0.5) continue;
      final text = styles.text(label, styles.markLabel);
      // Above the mark (below when there is no room), kept inside the plot.
      const padX = 7.0;
      const padY = 3.0;
      final width = text.width + padX * 2;
      final height = text.height + padY * 2;
      final left = (c.dx - width / 2).clamp(plot.left, math.max(plot.left, plot.right - width)).toDouble();
      final above = c.dy - 12 - height;
      final top = above >= plot.top ? above : math.min(c.dy + 12, plot.bottom - height);
      final box = RRect.fromRectAndRadius(Rect.fromLTWH(left, top, width, height), Radius.circular(height / 2));
      canvas.drawRRect(box, Paint()..color = styles.surface);
      canvas.drawRRect(box, Paint()..color = styles.accent.withValues(alpha: styles.dark ? 0.22 : 0.12));
      text.paint(canvas, Offset(left + padX, top + padY));
    }

    if (geo.inside) {
      // On top of the curves, each on a wash of the surface so a curve
      // passing under it does not cut through the digits.
      final wash = Paint()..color = styles.surface.withValues(alpha: 0.78);
      for (var i = 0; i < geo.yTicks.length; i++) {
        final label = geo.yLabels[i];
        final y = geo.yOf(geo.yTicks[i]);
        final top = y - label.height - 3 >= plot.top ? y - label.height - 3 : y + 3;
        final at = Offset(plot.left + 6, top);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(at.dx - 3, at.dy - 1, label.width + 6, label.height + 2),
            const Radius.circular(4),
          ),
          wash,
        );
        label.paint(canvas, at);
      }
    }
  }

  @override
  bool shouldRepaint(_PlotPainter old) =>
      old.geo.frame != geo.frame ||
      old.geo.plot != geo.plot ||
      old.drawn != drawn ||
      old.scrub != scrub ||
      old.styles != styles;
}
