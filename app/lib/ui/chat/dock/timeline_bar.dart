// The Timeline bar above the composer, after DSH 0.3's experimental
// `dsh-timeline` progress bar: the plan the agent keeps for a long task, what
// it is on now, how far it has got, and a tap for the whole tree and reports.
// Also the pieces the sheet shares: the rolling percentage, the four-part bar
// and the four-part ring.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/session_detail_state.dart';
import '../../../state/timeline_state.dart';
import '../../common/sliding_number.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'dock_pill.dart';
import 'timeline_sheet.dart';

/// The Timeline bar's slot: 0 high while the session has no task tree.
class TimelineDockSlot extends ConsumerWidget {
  const TimelineDockSlot({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tree = ref.watch(sessionPanelsProvider(sessionId).select((p) => p.timeline?.shown));
    return DockSlot(
      key: const ValueKey('timeline'),
      child: tree == null
          ? null
          : TimelineBar(
              tree: tree,
              onTap: () {
                Feel.tick();
                showTimelineSheet(context, sessionId);
              },
            ),
    );
  }
}

/// 「◔ 时间线 错误码映射 34% ⋯」: a small ring of the four parts, the task
/// being worked on (else the plan's title) and the weighted completion. A
/// finished plan turns its ring into a check.
class TimelineBar extends StatelessWidget {
  const TimelineBar({super.key, required this.tree, this.onTap});

  final TimelineTree tree;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final measure = measureTimeline(tree)[null];
    final progress = measure?.progress ?? 0;
    final finished = progress >= 1;
    final now = tree.working.firstOrNull?.title ?? tree.title;
    return Semantics(
      button: onTap != null,
      label: l10n.chatTimelineSemantics(now, '${timelinePercent(progress)}%'),
      excludeSemantics: true,
      onTap: onTap,
      child: GlassSurface(
        tier: GlassTier.chrome,
        borderRadius: DockMetrics.shape,
        grouped: true,
        onTap: onTap,
        child: DockRow(
          leading: DockGlyph(
            child: AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.standard),
              transitionBuilder: (child, animation) => ScaleTransition(
                scale: Tween(
                  begin: 0.5,
                  end: 1.0,
                ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutBack)),
                child: FadeTransition(opacity: animation, child: child),
              ),
              child: finished
                  ? Icon(AppIcons.done, key: const ValueKey(true), size: DockGlyph.iconSize, color: dsh.success)
                  : TimelineRing(key: const ValueKey(false), parts: measure?.parts ?? const {}, size: 16, stroke: 2.4),
            ),
          ),
          content: Row(
            children: [
              Text(l10n.chatTimeline, style: DockText.title(context)),
              const SizedBox(width: 6),
              Flexible(
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.standard),
                  switchInCurve: AppMotion.enter,
                  switchOutCurve: AppMotion.exit,
                  layoutBuilder: (current, previous) =>
                      Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                  // The next task rises into place.
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween(begin: const Offset(0, 0.4), end: Offset.zero).animate(animation),
                      child: child,
                    ),
                  ),
                  child: Text(
                    now,
                    key: ValueKey(now),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: DockText.detail(context),
                  ),
                ),
              ),
            ],
          ),
          accessory: TimelinePercent(
            progress: progress,
            style: DockText.detail(context, color: finished ? dsh.success : dsh.textTertiary),
          ),
          trailing: DockGlyph(
            child: Icon(AppIcons.more, size: DockGlyph.iconSize, color: dsh.textTertiary),
          ),
        ),
      ),
    );
  }
}

/// A whole percent: under 1% of real work still reads 1, and only a finished
/// plan reads 100 (the plugin caps unfinished work below it).
int timelinePercent(double progress) {
  if (progress >= 1) return 100;
  if (progress <= 0) return 0;
  return (progress * 100).floor().clamp(1, 99);
}

/// 「42%」 whose digits roll to each new value; the sign is set smaller.
class TimelinePercent extends StatelessWidget {
  const TimelinePercent({super.key, required this.progress, this.style, this.signScale = 1});

  final double progress;
  final TextStyle? style;

  /// The `%` against the digits (0.55 for a large figure).
  final double signScale;

  @override
  Widget build(BuildContext context) {
    final style = this.style ?? DefaultTextStyle.of(context).style;
    final size = style.fontSize ?? 14;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        SlidingNumber(timelinePercent(progress), style: style),
        Text(
          '%',
          style: style.copyWith(fontSize: size * signScale, fontWeight: FontWeight.w500),
        ),
      ],
    );
  }
}

/// The colour each of the four parts is drawn in; the legends use the same.
Color timelinePartColor(BuildContext context, String part, {bool finished = false}) {
  final colors = Theme.of(context).colorScheme;
  final dsh = DshColors.of(context);
  return switch (part) {
    'done' => finished ? dsh.success : colors.primary,
    'active' => colors.primary.withValues(alpha: 0.42),
    'blocked' => dsh.warning,
    _ => colors.onSurface.withValues(alpha: 0.10),
  };
}

List<double> _ordered(Map<String, double> parts) => [for (final part in timelineSegments) parts[part] ?? 0.0];

List<Color> _palette(BuildContext context, Map<String, double> parts) {
  final finished = (parts['done'] ?? 0) >= 1;
  return [for (final part in timelineSegments) timelinePartColor(context, part, finished: finished)];
}

/// The four-part bar (done, in progress, not started, blocked) with hairline
/// gaps. Each change glides; with fluid motion on, the part in progress
/// breathes softly.
class TimelineSegments extends StatefulWidget {
  const TimelineSegments({super.key, required this.parts, this.width, this.height = 4, this.breathe = false});

  final Map<String, double> parts;

  /// Null fills the width given.
  final double? width;
  final double height;
  final bool breathe;

  @override
  State<TimelineSegments> createState() => _TimelineSegmentsState();
}

class _TimelineSegmentsState extends State<TimelineSegments> with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(vsync: this, duration: AppMotion.breath);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncBreath();
  }

  @override
  void didUpdateWidget(TimelineSegments oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncBreath();
  }

  void _syncBreath() {
    final on = widget.breathe && (widget.parts['active'] ?? 0) > 0 && AppMotion.fluid(context);
    if (on && !_breath.isAnimating) {
      _breath.repeat(reverse: true);
    } else if (!on && _breath.isAnimating) {
      _breath
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = _palette(context, widget.parts);
    return TweenAnimationBuilder<List<double>>(
      tween: _PartsTween(end: _ordered(widget.parts)),
      duration: AppMotion.of(context, AppMotion.emphasized),
      curve: AppMotion.glide,
      builder: (context, values, _) => CustomPaint(
        size: Size(widget.width ?? double.infinity, widget.height),
        painter: _SegmentsPainter(values: values, palette: palette, breath: _breath),
      ),
    );
  }
}

/// The same four parts as a ring from twelve o'clock, with a small gap
/// between parts. [reveal] sweeps it in from nothing when it first shows.
class TimelineRing extends StatelessWidget {
  const TimelineRing({
    super.key,
    required this.parts,
    required this.size,
    required this.stroke,
    this.reveal = false,
    this.child,
  });

  final Map<String, double> parts;
  final double size;
  final double stroke;
  final bool reveal;

  /// Drawn in the middle (the percentage, on the sheet).
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final palette = _palette(context, parts);
    final track = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.06);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: reveal ? 0 : 1, end: 1),
      duration: AppMotion.of(context, const Duration(milliseconds: 900)),
      curve: AppMotion.glide,
      builder: (context, sweep, child) => TweenAnimationBuilder<List<double>>(
        tween: _PartsTween(end: _ordered(parts)),
        duration: AppMotion.of(context, AppMotion.emphasized),
        curve: AppMotion.glide,
        builder: (context, values, child) => CustomPaint(
          size: Size.square(size),
          painter: _RingPainter(values: values, palette: palette, track: track, stroke: stroke, sweep: sweep),
          child: child,
        ),
        child: child,
      ),
      child: SizedBox.square(
        dimension: size,
        child: Center(child: child),
      ),
    );
  }
}

class _PartsTween extends Tween<List<double>> {
  _PartsTween({required List<double> super.end});

  @override
  List<double> lerp(double t) {
    final from = begin ?? end!;
    return [for (var i = 0; i < end!.length; i++) from[i] + (end![i] - from[i]) * t];
  }
}

class _SegmentsPainter extends CustomPainter {
  _SegmentsPainter({required this.values, required this.palette, required this.breath}) : super(repaint: breath);

  final List<double> values;
  final List<Color> palette;
  final Animation<double> breath;

  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold(0.0, (a, b) => a + b);
    final radius = Radius.circular(size.height / 2);
    if (total < 1e-3) {
      canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, radius), Paint()..color = palette.last);
      return;
    }
    final gap = size.height >= 5 ? 2.0 : 1.5;
    final shown = [
      for (var i = 0; i < values.length; i++)
        if (values[i] / total > 1e-3) i,
    ];
    var x = 0.0;
    for (final (k, i) in shown.indexed) {
      final width = values[i] / total * size.width;
      final left = x + (k > 0 ? gap / 2 : 0);
      final right = x + width - (k < shown.length - 1 ? gap / 2 : 0);
      x += width;
      if (right <= left) continue;
      var color = palette[i];
      // The part in progress breathes between a lighter and a fuller tint.
      if (i == 1) color = color.withValues(alpha: color.a * (0.75 + 0.45 * breath.value));
      canvas.drawRRect(RRect.fromLTRBR(left, 0, right, size.height, radius), Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_SegmentsPainter old) => old.values != values || old.palette != palette;
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.values,
    required this.palette,
    required this.track,
    required this.stroke,
    required this.sweep,
  });

  final List<double> values;
  final List<Color> palette;
  final Color track;
  final double stroke;

  /// How much of the circle is drawn so far, 0–1.
  final double sweep;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = (size.shortestSide - stroke) / 2;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: radius);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(rect.center, radius, paint..color = track);
    final total = values.fold(0.0, (a, b) => a + b);
    if (total < 1e-3 || sweep <= 0) return;
    final shown = [
      for (var i = 0; i < values.length; i++)
        if (values[i] / total > 1e-3) i,
    ];
    const full = 2 * math.pi;
    // Round caps reach past an arc's ends by half the stroke: leave room for both, and a hair more.
    final gap = shown.length > 1 ? stroke / radius + 0.10 : 0.0;
    final limit = -math.pi / 2 + full * sweep;
    var start = -math.pi / 2;
    for (final i in shown) {
      final span = values[i] / total * full;
      final from = start + gap / 2;
      final to = math.min(start + span - gap / 2, limit);
      start += span;
      if (from >= limit) break;
      canvas.drawArc(rect, from, math.max(to - from, 0.001), false, paint..color = palette[i]);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.values != values || old.palette != palette || old.sweep != sweep || old.track != track;
}
