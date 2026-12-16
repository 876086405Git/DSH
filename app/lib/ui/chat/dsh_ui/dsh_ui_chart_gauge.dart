// A gauge: one number on a 240° arc open at the bottom, with optional
// target and good / warn / bad bands. In a live card the arc glides and the
// number rolls to a new value.

part of 'dsh_ui_chart.dart';

/// Room for the arc and its end labels, when the card picks the size.
const _gaugeHeight = 172.0;

/// Starts at lower left (150°) and sweeps clockwise over the top.
const _gaugeStart = 5 * math.pi / 6;
const _gaugeSweep = 4 * math.pi / 3;

extension on _DshUiChartViewState {
  Widget _gauge(BuildContext context, _Styles styles) {
    final chart = _chart;
    final gauge = chart.gauge!;
    final theme = Theme.of(context);
    return SizedBox(
      height: widget.height ?? _gaugeHeight,
      child: LayoutBuilder(
        builder: (context, box) {
          final geo = _cached(box.biggest, styles, () => _GaugeGeometry(chart, box.biggest, styles));
          final inner = geo.radius - geo.stroke;
          final size = (geo.radius * 0.34).clamp(22.0, 56.0);
          return Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(child: CustomPaint(painter: _GaugePainter(geo, styles, _motion))),
              ),
              Positioned.fromRect(
                rect: Rect.fromCenter(
                  center: geo.center + Offset(0, inner * 0.1),
                  width: inner * 1.7,
                  height: inner * 1.3,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: DshUiRollingValue(
                        dshUiWithUnit(gauge.value, chart.unit),
                        number: theme.textTheme.headlineMedium!.copyWith(
                          color: theme.colorScheme.onSurface,
                          fontSize: size,
                          height: 1.1,
                        ),
                        unit: theme.textTheme.titleSmall!.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w400,
                          fontSize: math.max(12, size * 0.45),
                        ),
                      ),
                    ),
                    if (gauge.label case final label?)
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _GaugeGeometry implements _Disposable {
  _GaugeGeometry(this.chart, Size size, _Styles styles) {
    final g = chart.gauge!;
    minLabel = styles.text(formatDshUiCompact(g.min), styles.tick);
    maxLabel = styles.text(formatDshUiCompact(g.max), styles.tick);
    targetLabel = g.target == null ? null : styles.text(formatDshUiCompact(g.target!), styles.tick);
    final lineHeight = minLabel.height;
    // 240° of a circle: 2r wide and 1.5r tall; the end labels hang under it.
    stroke = (math.min(size.width / 2, size.height / 1.6) * 0.075).clamp(7.0, 14.0);
    final pad = stroke / 2 + (targetLabel == null ? 2 : lineHeight + 4);
    final below = stroke / 2 + 4 + lineHeight;
    radius = math.max(16.0, math.min(size.width / 2 - pad, (size.height - pad - below) / 1.5));
    final used = pad + radius * 1.5 + below;
    center = Offset(size.width / 2, math.max(0.0, (size.height - used) / 2) + pad + radius);
  }

  final DshUiChart chart;
  late final TextPainter minLabel;
  late final TextPainter maxLabel;
  late final TextPainter? targetLabel;
  late final double stroke;
  late final double radius;
  late final Offset center;

  Offset at(double angle, double r) => center + Offset(math.cos(angle), math.sin(angle)) * r;

  @override
  void dispose() {
    minLabel.dispose();
    maxLabel.dispose();
    targetLabel?.dispose();
  }
}

class _GaugePainter extends CustomPainter {
  _GaugePainter(this.geo, this.styles, this.motion) : super(repaint: motion.listenable);

  final _GaugeGeometry geo;
  final _Styles styles;
  final _Motion motion;

  @override
  void paint(Canvas canvas, Size size) {
    final (chart, _) = motion.at(geo.chart, const []);
    final g = chart.gauge!;
    final lo = g.min;
    final span = g.max - lo;
    double angle(double v) => _gaugeStart + _gaugeSweep * (span > 0 ? ((v - lo) / span).clamp(0.0, 1.0) : 0);
    final rect = Rect.fromCircle(center: geo.center, radius: geo.radius);
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = geo.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      rect,
      _gaugeStart,
      _gaugeSweep,
      false,
      arc..color = Color.lerp(styles.surface, styles.ink, styles.dark ? 0.12 : 0.08)!,
    );
    // Bands: a thin ring inside the track, a hair apart.
    if (g.bands.isNotEmpty) {
      final inner = geo.radius - geo.stroke / 2 - 5;
      final ring = Rect.fromCircle(center: geo.center, radius: inner);
      final gap = 2 / inner;
      final band = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3;
      var from = lo;
      for (final b in g.bands) {
        final a0 = angle(from);
        final sweep = angle(b.to) - a0 - gap;
        if (sweep > 0.002) {
          canvas.drawArc(ring, a0 + gap / 2, sweep, false, band..color = styles.tone(b.tone).withValues(alpha: 0.8));
        }
        from = b.to;
      }
    }
    final value = lo + (g.value - lo) * motion.grow.value;
    final sweep = angle(value) - _gaugeStart;
    if (sweep > 0.001) {
      canvas.drawArc(rect, _gaugeStart, sweep, false, arc..color = _gaugeColor(g, value, styles));
    }
    if (g.target case final target?) {
      final a = angle(target);
      canvas.drawLine(
        geo.at(a, geo.radius - geo.stroke / 2 - 2),
        geo.at(a, geo.radius + geo.stroke / 2 + 2),
        Paint()
          ..color = styles.ink
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round,
      );
      if (geo.targetLabel case final label?) {
        final d = Offset(math.cos(a), math.sin(a));
        final anchor = geo.at(a, geo.radius + geo.stroke / 2 + 5);
        final dx = d.dx > 0.3 ? anchor.dx : (d.dx < -0.3 ? anchor.dx - label.width : anchor.dx - label.width / 2);
        final dy = d.dy > 0.3 ? anchor.dy : (d.dy < -0.3 ? anchor.dy - label.height : anchor.dy - label.height / 2);
        label.paint(canvas, Offset(dx, dy));
      }
    }
    for (final (a, label) in [(_gaugeStart, geo.minLabel), (_gaugeStart + _gaugeSweep, geo.maxLabel)]) {
      final end = geo.at(a, geo.radius);
      label.paint(canvas, Offset(end.dx - label.width / 2, end.dy + geo.stroke / 2 + 4));
    }
  }

  @override
  bool shouldRepaint(_GaugePainter old) => old.geo != geo || old.styles != styles || !old.motion.same(motion);
}

/// The band [value] falls in, or the first series colour.
Color _gaugeColor(DshUiGauge g, double value, _Styles styles) {
  for (final b in g.bands) {
    if (value <= b.to) return styles.tone(b.tone);
  }
  return styles.series(0);
}

String _gaugeSemantics(DshUiChart chart) {
  final g = chart.gauge!;
  final text = appL10n.viewChartGaugeSemantics(
    dshUiWithUnit(g.value, chart.unit),
    formatDshUiNumber(g.min),
    formatDshUiNumber(g.max),
  );
  final withTarget = g.target == null
      ? text
      : text + appL10n.viewListSeparator + appL10n.viewChartTarget(dshUiWithUnit(g.target, chart.unit));
  return g.label == null ? withTarget : appL10n.viewLabeledValue(g.label!, withTarget);
}
