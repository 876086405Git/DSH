import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/motion.dart';
import '../theme/surfaces.dart';
import 'ui_trace.dart';

/// 边缘渐进模糊原语：在贴边窄带内直接叠加多层阶梯裁剪 [BackdropFilter]，按等比递增的
/// 增量 σ 从清晰侧平滑累积至边缘，避免使用 [ShaderMask] 或外层 [Opacity] 开启离屏
/// `saveLayer` 隔离背景采样，确保 Impeller/Skia 下都能真实模糊背后滚动内容。
///
/// 性能与降级约定：
/// - 默认叠 4 层阶梯模糊并限制在 [height] 窄带内，滚动淡入通过 [intensity]（0..1）
///   直接缩放 σ，不使用外层 `Opacity`；
/// - 当 [enabled] 为 false、[intensity] ≤ 0.01、主题模糊关闭（`!DshSurfaces.of(context).blurEnabled`）、
///   系统高对比度、`uiTraceNoBlur`、`AppMotion.reduced(context)` 或 `!AppMotion.progressiveBlur(context)` 时，
///   不创建任何 [BackdropFilter]，直接透传 [child]（无 [child] 时返回空盒）。
class ProgressiveBlur extends StatelessWidget {
  const ProgressiveBlur({
    super.key,
    required this.direction,
    required this.height,
    this.maxSigma = 8,
    this.layers = 4,
    this.intensity = 1,
    this.enabled = true,
    this.child,
  });

  /// 模糊增强的方向：
  /// - [AxisDirection.up]：靠近顶边最模糊、向下渐清（用于顶栏）；
  /// - [AxisDirection.down]：靠近底边最模糊、向上渐清（用于底栏）；
  /// - [AxisDirection.left] / [AxisDirection.right]：向左右边缘渐增。
  final AxisDirection direction;

  /// 渐进模糊带的厚度（垂直方向为高度，水平方向为宽度）。
  final double height;

  /// 最贴边处叠加后的目标等效模糊半径 σ。
  final double maxSigma;

  /// 阶梯模糊层数（默认 4 层，无离屏遮罩隔离，兼顾平顺过渡与帧率）。
  final int layers;

  /// 模糊强度（0..1），供滚动状态平滑驱动，避免外包 `Opacity` 切断背景采样。
  final double intensity;

  /// 调用方按滚动状态动态启停（如列表未滚到栏下时传 false 避免额外离屏层）。
  final bool enabled;

  /// 可选被遮罩内容；传入时将渐进模糊叠在其对应边缘之上，否则作为独立贴边带渲染。
  final Widget? child;

  static final Map<int, ui.ImageFilter> _filterCache = <int, ui.ImageFilter>{};

  static ui.ImageFilter _filterFor(double sigma) {
    final key = (sigma * 100).round();
    final cached = _filterCache[key];
    if (cached != null) return cached;
    if (_filterCache.length >= 64) _filterCache.clear();
    return _filterCache[key] = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp);
  }

  /// 计算第 [index] 层（从最宽最浅的 0 到最窄最深的 [count]-1）的增量模糊 σ，
  /// 使逐层叠加后的等效半径 `sqrt(Σ σ_k²)` 按 `t^1.5` 平滑增至 [maxSigma]。
  @visibleForTesting
  static double layerSigma(int index, int count, double maxSigma) {
    final prevTarget = index == 0 ? 0.0 : maxSigma * math.pow(index / count, 1.5).toDouble();
    final nextTarget = maxSigma * math.pow((index + 1) / count, 1.5).toDouble();
    return math.sqrt(math.max(0.0, nextTarget * nextTarget - prevTarget * prevTarget));
  }

  /// 计算第 [index] 层占整条模糊带的长度比例（1.0 递减至 1/[count]）。
  @visibleForTesting
  static double layerFraction(int index, int count) => 1.0 - (index / count);

  @override
  Widget build(BuildContext context) {
    final blurEnabled = Theme.of(context).extension<DshSurfaces>()?.blurEnabled ?? true;
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final clampedIntensity = intensity.clamp(0.0, 1.0);
    final effectiveSigma = maxSigma * clampedIntensity;
    final active =
        enabled &&
        height > 0 &&
        effectiveSigma > 0.08 &&
        layers > 0 &&
        blurEnabled &&
        !highContrast &&
        !uiTraceNoBlur &&
        !AppMotion.reduced(context) &&
        AppMotion.progressiveBlur(context);
    final inner = child;
    if (!active) {
      if (inner == null) return const SizedBox.shrink();
      return Stack(fit: StackFit.passthrough, children: [inner]);
    }

    final strip = ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (var i = 0; i < layers; i++)
            _positionLayer(
              extent: height * layerFraction(i, layers),
              child: ClipRect(
                child: BackdropFilter(
                  filter: _filterFor(layerSigma(i, layers, effectiveSigma)),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
        ],
      ),
    );

    if (inner == null) {
      final vertical = direction == AxisDirection.up || direction == AxisDirection.down;
      return IgnorePointer(
        child: SizedBox(
          width: vertical ? double.infinity : height,
          height: vertical ? height : double.infinity,
          child: strip,
        ),
      );
    }

    return Stack(
      fit: StackFit.passthrough,
      children: [
        inner,
        _positionLayer(
          extent: height,
          child: IgnorePointer(child: strip),
        ),
      ],
    );
  }

  Widget _positionLayer({required double extent, required Widget child}) => switch (direction) {
    AxisDirection.up => Positioned(top: 0, left: 0, right: 0, height: extent, child: child),
    AxisDirection.down => Positioned(bottom: 0, left: 0, right: 0, height: extent, child: child),
    AxisDirection.left => Positioned(left: 0, top: 0, bottom: 0, width: extent, child: child),
    AxisDirection.right => Positioned(right: 0, top: 0, bottom: 0, width: extent, child: child),
  };
}
