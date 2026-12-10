// The centrepiece of the first-run runtime setup screen: a 2.4 s breathing
// loop per direction (4.8 s round trip) that reads as "alive but quiet".

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../l10n/l10n.dart';
import '../theme/motion.dart';

/// 安静的进度光环:**细环 + 自带柔光的渐变弧 + 弧头一点光 + 背后一团缓慢呼吸的光**,
/// 都是同一个颜色。
///
/// 给首装解包(几百 MB、可能一两分钟)用:进度条会让人盯着数字焦虑,
/// 一个慢慢长满的环 + 每 2.4s 单向的呼吸(4.8s 一次完整来回),传达的是"在稳稳地进行"。
/// 背后的光、弧的柔光、弧头的光一起呼吸;环填满的那一下,一圈光往外散开一次。
///
/// - [value] 为 null 时是不确定态(短弧缓慢旋转,1.6s 一圈);
/// - 进度是一段一段报上来的(解包按数据块报,半秒到一秒一次、一次几个百分点):
///   环按最近的上涨速度匀速往前追,差不多在下一次报数时追到,看起来一直在走,
///   而不是「动一下、停一下」;只追到报上来的值,不会跑到前面;
/// - 到 1 时很快补满,往回(失败、重试)很快退回;
/// - [builder] 拿到的是环此刻画到的值:中间的百分比用它,数字和环一起走;
/// - 系统要求减少动画时:不呼吸、不旋转、不追、不散光,直接画到报上来的值,
///   不确定态显示静止的 1/4 弧。
class ProgressHalo extends StatefulWidget {
  const ProgressHalo({
    super.key,
    this.value,
    this.size = 168,
    this.strokeWidth = 4,
    this.color,
    this.child,
    this.builder,
  });

  /// 0–1;null = 不确定。
  final double? value;
  final double size;
  final double strokeWidth;

  /// 默认 `colorScheme.primary`。
  final Color? color;

  /// 环中间的内容(百分比、图标、阶段名)。
  final Widget? child;

  /// 环中间跟着进度走的内容:拿到环此刻画到的值(0–1)和 [child]。
  final ValueWidgetBuilder<double>? builder;

  @override
  State<ProgressHalo> createState() => _ProgressHaloState();
}

class _ProgressHaloState extends State<ProgressHalo> with TickerProviderStateMixin {
  /// 还没测出报数间隔时,按这么久(秒)追平一段。
  static const _defaultInterval = 0.5;

  /// 追的速度不低于最近上涨速度的这一成:略慢一点,环跟在报数后面一点点走,
  /// 而不是追上了停着等。
  static const _paceShare = 0.85;

  /// 到 1 时、往回时,大约这么久(秒)追平,每秒至少走 [_quickest]。
  static const _finish = 0.3;
  static const _back = 0.25;
  static const _quickest = 1.0;

  /// 平常每秒至少走这么多,尾巴不拖。
  static const _slowest = 0.05;

  late final AnimationController _breath = AnimationController(vsync: this, duration: AppMotion.breath);
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  /// 环填满时往外散开的那一圈光。
  late final AnimationController _burst = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  /// 环画到哪(0–1):一帧一帧追 [ProgressHalo.value]。
  late final ValueNotifier<double> _shown = ValueNotifier(_target);
  late final Ticker _follow = createTicker(_tick);
  Duration _lastTick = Duration.zero;

  /// 最近每秒涨多少、多久报一次(秒),都做了平滑;上一次报数的时刻。
  double _rate = 0;
  double _interval = _defaultInterval;
  Duration? _lastAt;

  double get _target => widget.value?.clamp(0.0, 1.0) ?? 0;

  /// 这一帧的时刻:和环走的是同一个钟。不在帧里时没有。
  Duration? get _frameTime {
    final binding = SchedulerBinding.instance;
    return binding.schedulerPhase == SchedulerPhase.idle ? null : binding.currentFrameTimeStamp;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(ProgressHalo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) _retarget(oldWidget.value?.clamp(0.0, 1.0));
    _sync();
  }

  void _retarget(double? previous) {
    final now = _frameTime;
    final next = widget.value?.clamp(0.0, 1.0);
    if (next == null || previous == null || next < previous) {
      // 不确定态、刚有进度、或重新开始:速度从头测。
      _rate = 0;
      _interval = _defaultInterval;
      if (next == null) _shown.value = 0;
    } else if ((_lastAt, now) case (final at?, final now?)) {
      final seconds = (now - at).inMicroseconds / Duration.microsecondsPerSecond;
      // 同一帧里连着来的、或隔了很久才来的,不拿来算速度。
      if (seconds > 0.05 && seconds < 5) {
        final pace = (next - previous) / seconds;
        _rate = _rate == 0 ? pace : _rate + 0.3 * (pace - _rate);
        _interval += 0.3 * (seconds.clamp(0.2, 1.2) - _interval);
      }
    }
    _lastAt = now;
  }

  void _sync() {
    final reduced = AppMotion.reduced(context);
    if (reduced) {
      _breath
        ..stop()
        ..value = 0.5;
      _spin.stop();
      _follow.stop();
      _shown.value = _target;
      return;
    }
    if (!_breath.isAnimating) _breath.repeat(reverse: true);
    if (widget.value == null) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      _spin.stop();
    }
    if (widget.value != null && _shown.value != _target && !_follow.isActive) {
      _lastTick = Duration.zero;
      _follow.start();
    }
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / Duration.microsecondsPerSecond;
    _lastTick = elapsed;
    final target = _target;
    final gap = target - _shown.value;
    if (widget.value == null || gap == 0) {
      _follow.stop();
      return;
    }
    final double speed;
    if (gap < 0) {
      speed = math.max(-gap / _back, _quickest);
    } else if (target >= 1) {
      speed = math.max(gap / _finish, _quickest);
    } else {
      // 大约一个报数间隔追平这一段,但不慢于最近的上涨速度。
      speed = math.max(math.max(_rate * _paceShare, gap / _interval), _slowest);
    }
    final step = speed * dt;
    _shown.value = gap > 0 ? math.min(target, _shown.value + step) : math.max(target, _shown.value - step);
    // Just filled: one ring of light goes out.
    if (_shown.value >= 1) _burst.forward(from: 0);
  }

  @override
  void dispose() {
    _follow.dispose();
    _shown.dispose();
    _breath.dispose();
    _spin.dispose();
    _burst.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final color = widget.color ?? scheme.primary;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final builder = widget.builder;
    return Semantics(
      label: l10n.botsProgress,
      value: widget.value == null ? null : '${(widget.value!.clamp(0.0, 1.0) * 100).round()}%',
      // 呼吸和追进度每帧都在画:单独一层,不连带整页重画。
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: CustomPaint(
            painter: _HaloPainter(
              value: widget.value == null ? null : _shown,
              spin: _spin,
              breath: _breath,
              burst: _burst,
              color: color,
              glowAlpha: isDark ? 0.20 : 0.24,
              strokeWidth: widget.strokeWidth,
            ),
            child: Center(
              child: builder == null
                  ? widget.child
                  : ValueListenableBuilder<double>(valueListenable: _shown, builder: builder, child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

class _HaloPainter extends CustomPainter {
  _HaloPainter({
    required this.value,
    required this.spin,
    required this.breath,
    required this.burst,
    required this.color,
    required this.glowAlpha,
    required this.strokeWidth,
  }) : super(repaint: Listenable.merge([breath, spin, burst, ?value]));

  /// 环画到哪;null = 不确定态。
  final ValueListenable<double>? value;
  final Animation<double> spin;
  final Animation<double> breath;

  /// 填满时散开的那圈光:0–1 走一次,不在走时不画。
  final Animation<double> burst;
  final Color color;
  final double glowAlpha;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - strokeWidth) / 2 - 8;
    final breath = Curves.easeInOut.transform(this.breath.value);
    final bursting = burst.value > 0 && burst.value < 1;
    final out = bursting ? Curves.easeOutCubic.transform(burst.value) : 1.0;

    // 背后的光:半径与亮度随呼吸起伏(±3% / 一半到满),散光时亮一下再退回。
    final glowRadius = radius * (1.30 + 0.08 * breath);
    final glow = glowAlpha * (0.5 + 0.5 * breath + 0.6 * (1 - out));
    canvas.drawCircle(
      center,
      glowRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: glow),
            color.withValues(alpha: glow * 0.55),
            color.withValues(alpha: 0),
          ],
          stops: const [0, 0.55, 1],
        ).createShader(Rect.fromCircle(center: center, radius: glowRadius)),
    );

    // 填满的那一下:一圈细光从环上往外散开、淡掉。
    if (bursting) {
      canvas.drawCircle(
        center,
        radius * (1 + 0.32 * out),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(strokeWidth * (1.5 - out), 0.5)
          ..color = color.withValues(alpha: 0.45 * (1 - out))
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
      );
    }

    final ring = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..color = color.withValues(alpha: 0.14),
    );

    final double start;
    final double sweep;
    if (value case final v?) {
      start = -math.pi / 2;
      sweep = 2 * math.pi * v.value;
    } else {
      start = -math.pi / 2 + 2 * math.pi * spin.value;
      sweep = math.pi / 2;
    }
    if (sweep <= 0) return;
    // Clear at the tail, full at the head, the arc and its glow alike: the
    // arc comes up out of the track, with no lit edge where it starts. The
    // gradient begins [pad] radians before the arc, so the round end and the
    // glow that reach back past the start are clear too (a gradient that
    // began at the start would wrap round to the head's colour there). Over
    // the last stretch the tail comes up to the head, so a full ring is even
    // all round.
    const turn = 2 * math.pi;
    final whole = Curves.easeIn.transform(((sweep / turn - 0.93) / 0.07).clamp(0.0, 1.0));
    Shader along(double head, double pad) {
      // Never more than half the gap between head and tail, so the place
      // where the gradient wraps round stays in the gap, off the arc.
      final from = math.min(pad, (turn - sweep) / 2) / turn;
      final length = math.max(sweep, 0.05 * turn) / turn;
      final tail = color.withValues(alpha: head * whole);
      return SweepGradient(
        colors: [tail, tail, color.withValues(alpha: head * (0.6 + 0.4 * whole)), color.withValues(alpha: head)],
        stops: [0, from, math.min(from + 0.3 * length, 1), math.min(from + length, 1)],
        transform: GradientRotation(start - from * turn),
      ).createShader(ring);
    }

    // 弧自己的柔光,随呼吸明暗。
    final blur = strokeWidth * 1.4 + 1.5 * breath;
    canvas.drawArc(
      ring,
      start,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth * 2
        ..strokeCap = StrokeCap.round
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur)
        ..shader = along(0.18 + 0.16 * breath, (strokeWidth + 3 * blur) / radius),
    );
    canvas.drawArc(
      ring,
      start,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..shader = along(1, strokeWidth / radius),
    );

    // 弧头的光:随呼吸胀缩、明暗,像彗星的头。环满了就不要了。
    if (sweep >= 2 * math.pi) return;
    final head = center + Offset(math.cos(start + sweep), math.sin(start + sweep)) * radius;
    canvas.drawCircle(
      head,
      strokeWidth * (1.6 + 0.6 * breath),
      Paint()
        ..color = color.withValues(alpha: 0.30 + 0.25 * breath)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, strokeWidth * 1.4),
    );
  }

  @override
  bool shouldRepaint(_HaloPainter old) =>
      old.value != value ||
      old.spin != spin ||
      old.breath != breath ||
      old.burst != burst ||
      old.color != color ||
      old.glowAlpha != glowAlpha ||
      old.strokeWidth != strokeWidth;
}
