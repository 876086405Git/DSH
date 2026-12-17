// The last hour as a row of bars: how much was going on when. Dragging along it shows
// the hive as it was; let go and it plays on from there, up to now.

import 'dart:math';

import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../theme/theme.dart';
import 'hive_bits.dart';
import 'hive_map.dart' show HiveTint;

class HiveTimeline extends StatelessWidget {
  const HiveTimeline({
    super.key,
    required this.times,
    required this.now,
    required this.head,
    required this.span,
    required this.onSeek,
    required this.onRelease,
    required this.onLive,
  });

  /// When things happened, in milliseconds.
  final List<int> times;
  final int now;

  /// The moment shown; null: now.
  final int? head;

  /// How far back it reaches.
  final int span;

  /// 0 to 1 along it.
  final ValueChanged<double> onSeek;
  final VoidCallback onRelease;
  final VoidCallback onLive;

  static const height = 38.0;
  static const _bars = 44;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), tint = HiveTint.of(context), head = this.head;
    final counts = List.filled(_bars, 0);
    for (final time in times) {
      final bar = _bars - 1 - ((now - time) / span * _bars).floor();
      if (bar >= 0 && bar < _bars) counts[bar]++;
    }
    final part = head == null ? 1.0 : 1 - (now - head) / span;
    int moment(double by) => now - ((1 - (part + by).clamp(0.0, 1.0)) * span).round();
    void step(double by) {
      onSeek((part + by).clamp(0.0, 1.0));
      onRelease();
    }

    // The hour as a thing of its own: what it is, how much went on in it, and the bars to drag along.
    return HivePane(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 9, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 28,
              child: Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: Text(
                      l10n.hiveLastHour,
                      style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (head == null)
                    Text(
                      l10n.hiveLastHourCount(counts.fold(0, (sum, count) => sum + count)),
                      style: AppType.tabular(
                        theme.textTheme.labelMedium!.copyWith(color: DshColors.of(context).textTertiary),
                      ),
                    )
                  else
                    HiveKey(label: l10n.hiveBackToNow(hiveAgo(l10n, head, now)), onTap: onLive, on: true, height: 26),
                ],
              ),
            ),
            SizedBox(
              height: height,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  void seek(double x) => onSeek((x / constraints.maxWidth).clamp(0.0, 1.0));
                  return Semantics(
                    slider: true,
                    label: l10n.hiveLastHour,
                    value: hiveAgo(l10n, head ?? now, now),
                    increasedValue: hiveAgo(l10n, moment(1 / 12), now),
                    decreasedValue: hiveAgo(l10n, moment(-1 / 12), now),
                    onDecrease: () => step(-1 / 12),
                    onIncrease: () => step(1 / 12),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragStart: (details) {
                        Feel.tick();
                        seek(details.localPosition.dx);
                      },
                      onHorizontalDragUpdate: (details) => seek(details.localPosition.dx),
                      onHorizontalDragEnd: (_) => onRelease(),
                      onHorizontalDragCancel: onRelease,
                      onTapUp: (details) {
                        seek(details.localPosition.dx);
                        onRelease();
                      },
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: _Bars(counts, head == null ? null : part, tint, theme.colorScheme.onSurface),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bars extends CustomPainter {
  _Bars(this.counts, this.head, this.tint, this.ink);

  final List<int> counts;
  final double? head;
  final HiveTint tint;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 2.0, foot = 7.0, round = Radius.circular(2);
    final width = (size.width - gap * (counts.length - 1)) / counts.length, paint = Paint();
    final most = counts.fold(4, max), room = size.height - foot - 9;
    for (final (index, count) in counts.indexed) {
      final left = index * (width + gap), tall = count == 0 ? 3.0 : 5 + count / most * room;
      // What is yet to come, seen from an earlier moment, waits in grey.
      final past = head == null || (index + 0.5) / counts.length <= head!;
      paint.color = count == 0 || !past
          ? tint.ghost.withValues(alpha: 0.2)
          : tint.honey.withValues(alpha: head != null || index >= counts.length - 4 ? 1 : 0.5);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(left, size.height - foot - tall, width, tall), round),
        paint,
      );
    }
    if (head case final head?) {
      final left = (head * size.width - 1.5).clamp(0.0, size.width - 3);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(left, 3, 3, size.height - 6), round), paint..color = ink);
    }
  }

  @override
  bool shouldRepaint(_Bars old) => old.head != head || old.tint != tint || '${old.counts}' != '$counts';
}
