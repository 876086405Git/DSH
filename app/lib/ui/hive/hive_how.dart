// The two ways a room goes about something, as small pictures of cells: one job parted among
// three, or three full answers that run together into one.

import 'dart:math';

import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../chat/empty_actions.dart' show quietCardRim;
import '../common/pressable.dart';
import '../theme/theme.dart';
import 'hive_map.dart' show HiveTint;

class HiveHow extends StatelessWidget {
  const HiveHow({super.key, required this.each, required this.on, required this.onTap});

  /// Everybody answers on their own; else the job is split.
  final bool each;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, tint = HiveTint.of(context);
    final duration = AppMotion.of(context, AppMotion.emphasized);
    return Semantics(
      button: true,
      selected: on,
      child: Pressable(
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.quick),
          decoration: ShapeDecoration(
            color: on ? scheme.primary.withValues(alpha: 0.1) : Colors.white.withValues(alpha: tint.dark ? 0.05 : 0.5),
            shape: RoundedRectangleBorder(
              borderRadius: AppShape.radiusMd,
              side: BorderSide(
                color: on ? scheme.primary.withValues(alpha: 0.55) : quietCardRim(theme),
                width: on ? 1.2 : 0.5,
              ),
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: AppShape.radiusMd,
              onTap: feelTap(onTap),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 11),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TweenAnimationBuilder<double>(
                      tween: Tween(end: on ? 1 : 0),
                      duration: duration,
                      curve: Curves.easeInOutCubic,
                      builder: (context, t, _) => CustomPaint(
                        size: const Size(double.infinity, 46),
                        painter: _HowPainter(each: each, t: t, tint: tint, line: scheme.onSurfaceVariant),
                      ),
                    ),
                    const SizedBox(height: 9),
                    Text(
                      each ? l10n.hiveHowEach : l10n.hiveHowSplit,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: on ? scheme.primary : null,
                      ),
                    ),
                    Text(
                      each ? l10n.hiveHowEachAbout : l10n.hiveHowSplitAbout,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HowPainter extends CustomPainter {
  _HowPainter({required this.each, required this.t, required this.tint, required this.line});

  final bool each;

  /// 0: at rest; 1: the honey is where it goes.
  final double t;
  final HiveTint tint;
  final Color line;

  static Path _hex(Offset at, double r) =>
      Path()..addPolygon([for (var k = 0; k < 6; k++) at + Offset(sin(k * pi / 3), -cos(k * pi / 3)) * r], true);

  @override
  void paint(Canvas canvas, Size size) {
    const small = 9.0, large = 13.0;
    final mid = size.height / 2;
    final one = Offset(each ? 78 : large + 1, mid);
    final three = [for (var k = 0; k < 3; k++) Offset(each ? small + 1 : 70.0 + (k == 1 ? 14 : 0), 9 + k * 14.0)];
    if (each) three[1] = Offset(small + 15, three[1].dy);
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeJoin = StrokeJoin.round
      ..color = line.withValues(alpha: 0.35 + 0.25 * t);
    final honey = Paint()..color = tint.honey.withValues(alpha: 0.35 + 0.65 * t);

    // From where it is to where it goes, the honey in front.
    for (final cell in three) {
      final from = each ? cell : one, to = each ? one : cell;
      final way = to - from, unit = way / way.distance;
      final a = from + unit * ((each ? small : large) + 4), b = to - unit * ((each ? large : small) + 4);
      final gone = Offset.lerp(a, b, t)!;
      canvas.drawLine(a, b, rim..strokeWidth = 1);
      canvas.drawLine(
        a,
        gone,
        Paint()
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round
          ..color = tint.honey.withValues(alpha: t),
      );
    }
    rim.strokeWidth = 1.2;
    void cell(Offset at, double r, double full) {
      final path = _hex(at, r);
      if (full > 0) {
        canvas
          ..save()
          ..clipPath(path)
          ..drawRect(Rect.fromLTRB(at.dx - r, at.dy + r - 2 * r * full, at.dx + r, at.dy + r), honey)
          ..restore();
      }
      canvas.drawPath(path, rim);
    }

    for (final at in three) {
      // Each has the whole of it, or a part.
      cell(at, small, each ? 1 : 0.18 + 0.3 * t);
    }
    cell(one, large, each ? t : 1 - 0.82 * t);
  }

  @override
  bool shouldRepaint(_HowPainter old) => old.t != t || old.each != each || old.tint != tint || old.line != line;
}
