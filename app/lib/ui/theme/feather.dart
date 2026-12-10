import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'backdrop.dart';

/// A feathered top fade: fully [color] down to [solidUntil], then eases out to
/// transparent at [height] along an ease-in-out curve, so neither end of the
/// transition shows a crease (a linear ramp reads as a hard edge).
///
/// Used behind floating chrome (chat header, web controls) instead of a divider.
LinearGradient featherFade({
  required Color color,
  required double height,
  required double solidUntil,
  int samples = 8,
}) {
  final solid = (solidUntil / height).clamp(0.0, 1.0);
  final colors = <Color>[color, color];
  final stops = <double>[0, solid];
  for (var i = 1; i <= samples; i++) {
    final t = i / samples;
    final keep = 1 - Curves.easeInOutCubic.transform(t);
    colors.add(color.withValues(alpha: color.a * keep));
    stops.add(solid + (1 - solid) * t);
  }
  return LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors, stops: stops);
}

/// Page-coloured fade under the status bar and floating top buttons.
///
/// Shared by every top bar (secondary pages, chat) so they read the same: no
/// slab, no divider; the page's own backdrop, solid behind the buttons and
/// feathered out over the last 16dp.
/// Callers fade it in only once content has scrolled under the bar, so at rest
/// the page is one uninterrupted surface.
class TopFade extends StatelessWidget {
  const TopFade({super.key, required this.height, this.feather = 16, this.progressiveBlur = false, this.blurSigma = 8});

  final double height;

  /// 底部羽化过渡高度（默认 16dp，聊天顶栏等可加宽以消除硬分界）。
  final double feather;

  /// 是否在羽化过渡区叠加渐进模糊（受 `AppMotion.progressiveBlur` 门控）。
  final bool progressiveBlur;

  /// [progressiveBlur] 开启时的最贴边最大模糊半径 σ。
  final double blurSigma;

  @override
  Widget build(BuildContext context) {
    final effectiveFeather = math.min(feather, height);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: BackdropVeil.top(
        height: math.max(0.0, height - effectiveFeather),
        feather: effectiveFeather,
        progressiveBlur: progressiveBlur,
        blurSigma: blurSigma,
      ),
    );
  }
}
