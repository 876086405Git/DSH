// How full the context is, as a ring along the edge of the composer's ＋ key:
// what goes in through the key fills it, and the key's panel has the figures.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/theme.dart';
import '../usage_sheet.dart' show contextTone;

/// Draws the ring over [child], just inside its box, following the theme's
/// key shape. [fraction] null: no ring.
class ContextRing extends StatefulWidget {
  const ContextRing({super.key, required this.fraction, required this.child});

  final double? fraction;
  final Widget child;

  static const _stroke = 2.5;

  @override
  State<ContextRing> createState() => _ContextRingState();
}

class _ContextRingState extends State<ContextRing> {
  /// Still drawn while it fades out.
  late double _last = widget.fraction ?? 0;

  @override
  Widget build(BuildContext context) {
    if (widget.fraction case final fraction?) _last = fraction.clamp(0.0, 1.0);
    final duration = AppMotion.of(context, AppMotion.slow);
    final tone = contextTone(context, _last);
    final track = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.1);
    final shape = DshThemeStyle.of(context).keyShape;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: widget.fraction == null ? 0 : 1),
      duration: duration,
      curve: AppMotion.std,
      child: widget.child,
      builder: (context, shown, child) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: _last),
        duration: duration,
        curve: AppMotion.std,
        child: child,
        builder: (context, fraction, child) => TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: tone),
          duration: duration,
          curve: AppMotion.std,
          child: child,
          builder: (context, fill, child) => CustomPaint(
            foregroundPainter: shown == 0
                ? null
                : _RingPainter(fraction: fraction, shown: shown, track: track, fill: fill ?? tone, shape: shape),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.fraction,
    required this.shown,
    required this.track,
    required this.fill,
    required this.shape,
  });

  final double fraction;

  /// 0 → 1 as the ring comes in.
  final double shown;
  final Color track;
  final Color fill;

  /// The key's shape; null is a circle.
  final OutlinedBorder? shape;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(ContextRing._stroke / 2);
    // A visible sliver even at <1%: the ring should say "in use", not "empty".
    final part = math.max(fraction, 0.02);
    Color faded(Color color) => color.withValues(alpha: color.a * shown);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ContextRing._stroke
      ..strokeCap = StrokeCap.round
      ..color = faded(track);
    final shape = this.shape;
    if (shape == null) {
      canvas.drawOval(rect, paint);
      canvas.drawArc(rect, -math.pi / 2, part * math.pi * 2, false, paint..color = faded(fill));
      return;
    }
    final outline = (shape.scale(rect.width / size.width) as OutlinedBorder).getOuterPath(rect);
    canvas.drawPath(outline, paint);
    final metric = outline.computeMetrics().first;
    // From the top, clockwise, wherever the shape's path begins.
    const steps = 96;
    var start = 0.0;
    var nearest = double.infinity;
    for (var i = 0; i < steps; i++) {
      final at = metric.length * i / steps;
      final away = (metric.getTangentForOffset(at)!.position - rect.topCenter).distanceSquared;
      if (away < nearest) (start, nearest) = (at, away);
    }
    final end = start + metric.length * part;
    final arc = metric.extractPath(start, math.min(end, metric.length));
    if (end > metric.length) arc.extendWithPath(metric.extractPath(0, end - metric.length), Offset.zero);
    canvas.drawPath(arc, paint..color = faded(fill));
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction || old.shown != shown || old.track != track || old.fill != fill || old.shape != shape;
}
