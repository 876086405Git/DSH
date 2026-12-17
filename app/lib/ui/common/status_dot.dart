// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../desktop/platform.dart';
import '../../performance/refresh_rate.dart';
import '../theme/motion.dart';
import '../theme/semantic_colors.dart';

/// 状态语义。业务层把自己的枚举(引擎状态、远程连接状态)映射到这里。
enum StatusTone {
  /// 运行中 / 已连接。
  ok,

  /// 启动中 / 连接中 / 安装中(会呼吸)。
  busy,

  /// 降级、需要注意。
  warn,

  /// 失败 / 已崩溃。
  error,

  /// 已停止 / 未连接。
  idle,
}

/// 状态圆点。[StatusTone.busy] 时缓慢呼吸(透明度 1 ↔ 0.35)。
///
/// 颜色**不是唯一信号**:旁边总要配文字("运行中"/"已停止"),
/// 色弱用户和读屏都靠文字。
class StatusDot extends StatefulWidget {
  const StatusDot({super.key, required this.tone, this.size = 8, this.animateColor = false});

  final StatusTone tone;
  final double size;

  /// Smoothly glides the dot colour on tone changes (used by [AnimatedStatusDot]).
  final bool animateColor;

  static Color colorFor(BuildContext context, StatusTone tone) {
    final colors = DshColors.of(context);
    return switch (tone) {
      StatusTone.ok => colors.success,
      StatusTone.busy => Theme.of(context).colorScheme.primary,
      StatusTone.warn => colors.warning,
      StatusTone.error => colors.danger,
      StatusTone.idle => Theme.of(context).colorScheme.outline,
    };
  }

  @override
  State<StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<StatusDot> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  AnimationController? _pulse;
  _DesktopPulseAnimation? _desktopPulse;
  Animation<double>? _opacity;
  final _passive = PassiveMotionHandle();
  bool _appVisible = true;

  static bool _isVisibleState(AppLifecycleState? state) => switch (state) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    _appVisible = _isVisibleState(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = _isVisibleState(state);
    if (_appVisible == visible) return;
    _appVisible = visible;
    if (mounted) _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(StatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final tickersEnabled = TickerMode.valuesOf(context).enabled;
    final shouldPulse = widget.tone == StatusTone.busy && !AppMotion.reduced(context);
    if (shouldPulse && isDesktop) {
      // On desktop Skia, every vsync schedules a full-window swapchain present;
      // step the ambient 1.2s dot pulse at ~15 Hz instead of 120 Hz.
      final pulse = _desktopPulse ??= _DesktopPulseAnimation();
      _opacity = pulse;
      if (tickersEnabled && _appVisible) {
        pulse.start();
      } else {
        pulse.stop();
      }
      _passive.setActive(false);
    } else if (shouldPulse) {
      _desktopPulse?.stop();
      final pulse = _pulse ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1200),
      );
      _opacity = _opacity == null || identical(_opacity, _desktopPulse)
          ? pulse.drive(Tween(begin: 1.0, end: 0.35).chain(CurveTween(curve: AppMotion.std)))
          : _opacity;
      if (!pulse.isAnimating) pulse.repeat(reverse: true);
      _passive.setActive(tickersEnabled);
    } else {
      _desktopPulse?.stop();
      if (_pulse case final pulse?) {
        pulse
          ..stop()
          ..value = 0;
      }
      _passive.setActive(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _passive.dispose();
    _desktopPulse?.dispose();
    _pulse?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = StatusDot.colorFor(context, widget.tone);
    Widget dotFor(Color? c) {
      final circle = DecoratedBox(
        decoration: ShapeDecoration(color: c, shape: const CircleBorder()),
        child: SizedBox.square(dimension: widget.size),
      );
      final opacity = _opacity;
      return opacity == null ? circle : RepaintBoundary(child: FadeTransition(opacity: opacity, child: circle));
    }

    if (!widget.animateColor) return dotFor(color);
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: color),
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.std,
      builder: (context, c, _) => dotFor(c),
    );
  }
}

/// Low-frequency (15 Hz) smooth breathing [Animation] for desktop [StatusDot]s,
/// keeping a gentle 1.2s half-cycle while avoiding 120 Hz full-window presents.
class _DesktopPulseAnimation extends Animation<double>
    with AnimationEagerListenerMixin, AnimationLocalListenersMixin, AnimationLocalStatusListenersMixin {
  static const _stepInterval = Duration(milliseconds: 66);
  static const _halfCycleMs = 1200.0;
  static const _phaseStep = 66.0 / _halfCycleMs;

  Timer? _timer;
  double _phase = 0;

  @override
  double get value {
    final t = _phase <= 1.0 ? _phase : 2.0 - _phase;
    return 1.0 + (0.35 - 1.0) * AppMotion.std.transform(t.clamp(0.0, 1.0));
  }

  @override
  AnimationStatus get status =>
      _timer == null ? AnimationStatus.dismissed : (_phase <= 1.0 ? AnimationStatus.forward : AnimationStatus.reverse);

  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(_stepInterval, (_) {
      _phase = (_phase + _phaseStep) % 2.0;
      notifyListeners();
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    if (_phase != 0) {
      _phase = 0;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    clearListeners();
    clearStatusListeners();
    super.dispose();
  }
}
