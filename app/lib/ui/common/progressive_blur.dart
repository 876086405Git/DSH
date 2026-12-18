import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../desktop/platform.dart';
import '../theme/motion.dart';
import '../theme/surfaces.dart';
import 'ui_trace.dart';

/// 边缘渐进模糊原语：
/// - **Impeller 路径（Android / iOS 真机）**：使用单 Pass 逐像素变量模糊片段着色器
///   （`shaders/fx/progressive_blur.frag` + `ui.ImageFilter.shader`）直接采样背景，
///   在清晰外边缘处模糊半径数学上连续收敛至 `0.0`，彻底消除阶梯横线与硬边界。
/// - **Skia / 测试回退路径**：使用 7 层 `t^2.2` 缓入阶梯裁剪 [BackdropFilter]（最外层
///   起始 σ 仅约 `0.11dp`），同样不包 [ShaderMask] / 外层 [Opacity] 以免离屏隔离背景采样。
///
/// 性能与降级约定：
/// - 滚动淡入通过 [intensity]（0..1）直接缩放模糊半径，不使用外层 `Opacity`；
/// - 当 [enabled] 为 false、等效 σ ≤ 0.08、主题模糊关闭（`!DshSurfaces.of(context).blurEnabled`）、
///   系统高对比度、`uiTraceNoBlur`、`AppMotion.reduced(context)` 或 `!AppMotion.progressiveBlur(context)` 时，
///   不创建任何模糊层，直接透传 [child]（无 [child] 时返回空盒）。
class ProgressiveBlur extends StatelessWidget {
  const ProgressiveBlur({
    super.key,
    required this.direction,
    required this.height,
    this.maxSigma = 8,
    this.layers = maxFallbackLayers,
    this.intensity = 1,
    this.occludedEdge = 0,
    this.enabled = true,
    this.child,
  });

  /// Skia/OHOS 回退路径最多叠加的阶梯 [BackdropFilter] 层数（保持与既有 7 层渐进曲线一致）。
  static const maxFallbackLayers = 7;

  /// 模糊增强的方向：
  /// - [AxisDirection.up]：靠近顶边最模糊、向下渐清（用于顶栏）；
  /// - [AxisDirection.down]：靠近底边最模糊、向上渐清（用于底栏）；
  /// - [AxisDirection.left] / [AxisDirection.right]：向左右边缘渐增。
  final AxisDirection direction;

  /// 渐进模糊带的厚度（垂直方向为高度，水平方向为宽度）。
  final double height;

  /// 最贴边处叠加后的目标等效模糊半径 σ（逻辑像素）。
  final double maxSigma;

  /// Skia 回退路径的阶梯模糊层数（默认 7 层，受 [maxFallbackLayers] 封顶，与着色器共用 `t^2.2` 缓入曲线）。
  final int layers;

  /// 模糊强度（0..1），供滚动状态平滑驱动，避免外包 `Opacity` 切断背景采样。
  final double intensity;

  /// 贴边侧已被完全不透明遮罩盖住的逻辑像素厚度：裁出绘制区域以跳过被挡住的重采样像素，
  /// 同时保持整条渐进模糊带的 `t^2.2` 起止坐标不变。
  final double occludedEdge;

  /// 调用方按滚动状态动态启停（如列表未滚到栏下时传 false 避免额外离屏层）。
  final bool enabled;

  /// 可选被遮罩内容；传入时将渐进模糊叠在其对应边缘之上，否则作为独立贴边带渲染。
  final Widget? child;

  static const _shaderAsset = 'shaders/fx/progressive_blur.frag';
  static const _rampExponent = 2.2;
  static final Map<int, ui.ImageFilter> _filterCache = <int, ui.ImageFilter>{};
  static final ValueNotifier<ui.FragmentProgram?> _shaderProgram = ValueNotifier<ui.FragmentProgram?>(null);
  static bool _shaderRequested = false;

  /// 启动阶段预热片段着色器，避免首次滚动才加载时短暂回退到多层 [BackdropFilter]。
  static void warmUp() => _ensureShaderLoaded();

  static void _ensureShaderLoaded() {
    if (_shaderRequested || !ui.ImageFilter.isShaderFilterSupported) return;
    _shaderRequested = true;
    unawaited(
      ui.FragmentProgram.fromAsset(_shaderAsset)
          .then<void>((program) => _shaderProgram.value = program, onError: (Object _) {}),
    );
  }

  static ui.ImageFilter _filterFor(double sigma) {
    final key = (sigma * 100).round();
    final cached = _filterCache[key];
    if (cached != null) return cached;
    if (_filterCache.length >= 64) _filterCache.clear();
    return _filterCache[key] = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp);
  }

  /// 计算 Skia 回退路径中第 [index] 层（从最宽最浅的 0 到最窄最深的 [count]-1）的增量模糊 σ，
  /// 使逐层叠加后的等效半径 `sqrt(Σ σ_k²)` 按 `t^2.2` 从近零平滑缓入至 [maxSigma]。
  @visibleForTesting
  static double layerSigma(int index, int count, double maxSigma) {
    final prevTarget = index == 0 ? 0.0 : maxSigma * math.pow(index / count, _rampExponent).toDouble();
    final nextTarget = maxSigma * math.pow((index + 1) / count, _rampExponent).toDouble();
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

    final Widget strip;
    if (ui.ImageFilter.isShaderFilterSupported) {
      _ensureShaderLoaded();
      final dpr = MediaQuery.devicePixelRatioOf(context);
      strip = ValueListenableBuilder<ui.FragmentProgram?>(
        valueListenable: _shaderProgram,
        builder: (context, program, _) {
          if (program == null) return _buildSteppedStrip(effectiveSigma);
          return _ShaderProgressiveStrip(
            program: program,
            direction: direction,
            maxRadiusPx: effectiveSigma * 2.0 * dpr,
            dpr: dpr,
            occludedEdge: occludedEdge,
          );
        },
      );
    } else if (isDesktop) {
      // Desktop Skia lacks fragment-shader backdrop filters; stacking 7 full-width
      // BackdropFilters per edge (14 passes across top + bottom) stalls scrolling.
      // Use a single eased backdrop-tinted veil instead.
      strip = _buildDesktopSoftVeil(context, clampedIntensity);
    } else {
      strip = _buildSteppedStrip(effectiveSigma);
    }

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

  Widget _buildSteppedStrip(double effectiveSigma) {
    final count = math.min(layers, maxFallbackLayers);
    final trim = occludedEdge.clamp(0.0, height);
    if (trim >= height) return const SizedBox.shrink();
    final stack = Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < count; i++)
          _positionLayer(
            extent: height * layerFraction(i, count),
            child: ClipRect(
              child: BackdropFilter(
                filter: _filterFor(layerSigma(i, count, effectiveSigma)),
                child: const SizedBox.expand(),
              ),
            ),
          ),
      ],
    );
    return ClipRect(
      clipper: trim > 0 ? _OccludedEdgeClipper(direction, trim) : null,
      child: stack,
    );
  }

  Widget _buildDesktopSoftVeil(BuildContext context, double clampedIntensity) {
    final trim = occludedEdge.clamp(0.0, height);
    if (trim >= height) return const SizedBox.shrink();
    final surfaces = DshSurfaces.maybeOf(context);
    final base = switch (direction) {
      AxisDirection.up => surfaces?.backdropTop ?? Theme.of(context).colorScheme.surface,
      AxisDirection.down => surfaces?.backdropBottom ?? Theme.of(context).colorScheme.surface,
      AxisDirection.left || AxisDirection.right =>
        surfaces != null
            ? Color.lerp(surfaces.backdropTop, surfaces.backdropBottom, 0.5)!
            : Theme.of(context).colorScheme.surface,
    };
    final (begin, end) = switch (direction) {
      AxisDirection.up => (Alignment.bottomCenter, Alignment.topCenter),
      AxisDirection.down => (Alignment.topCenter, Alignment.bottomCenter),
      AxisDirection.left => (Alignment.centerRight, Alignment.centerLeft),
      AxisDirection.right => (Alignment.centerLeft, Alignment.centerRight),
    };
    final maxAlpha = 0.36 * clampedIntensity;
    final veil = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: begin,
          end: end,
          // Follows the same t^2.2 ease-in curve as the shader/stepped ramp so
          // scrolling text dissolves into the bar without a hard boundary.
          colors: [
            base.withValues(alpha: 0),
            base.withValues(alpha: maxAlpha * 0.10),
            base.withValues(alpha: maxAlpha * 0.46),
            base.withValues(alpha: maxAlpha),
          ],
          stops: const [0.0, 0.35, 0.70, 1.0],
        ),
      ),
      child: const SizedBox.expand(),
    );
    if (trim <= 0) return veil;
    return ClipRect(clipper: _OccludedEdgeClipper(direction, trim), child: veil);
  }

  Widget _positionLayer({required double extent, required Widget child}) => switch (direction) {
    AxisDirection.up => Positioned(top: 0, left: 0, right: 0, height: extent, child: child),
    AxisDirection.down => Positioned(bottom: 0, left: 0, right: 0, height: extent, child: child),
    AxisDirection.left => Positioned(left: 0, top: 0, bottom: 0, width: extent, child: child),
    AxisDirection.right => Positioned(right: 0, top: 0, bottom: 0, width: extent, child: child),
  };
}

class _OccludedEdgeClipper extends CustomClipper<Rect> {
  const _OccludedEdgeClipper(this.direction, this.trim);

  final AxisDirection direction;
  final double trim;

  @override
  Rect getClip(Size size) => _visibleRect(size, direction, trim);

  @override
  bool shouldReclip(_OccludedEdgeClipper old) => old.direction != direction || old.trim != trim;
}

Rect _visibleRect(Size size, AxisDirection direction, double occludedEdge) {
  final vertical = direction == AxisDirection.up || direction == AxisDirection.down;
  final trim = occludedEdge.clamp(0.0, vertical ? size.height : size.width);
  if (trim <= 0) return Offset.zero & size;
  return switch (direction) {
    AxisDirection.up => Rect.fromLTRB(0, trim, size.width, size.height),
    AxisDirection.down => Rect.fromLTRB(0, 0, size.width, size.height - trim),
    AxisDirection.left => Rect.fromLTRB(trim, 0, size.width, size.height),
    AxisDirection.right => Rect.fromLTRB(0, 0, size.width - trim, size.height),
  };
}

/// Impeller 单 Pass 逐像素渐进模糊渲染层：在 `paint` 阶段按实时全局物理坐标更新
/// 着色器起止边界，确保键盘弹起、输入栏增高与滚动过渡时外缘始终严格从 `radius = 0` 缓入。
class _ShaderProgressiveStrip extends SingleChildRenderObjectWidget {
  const _ShaderProgressiveStrip({
    required this.program,
    required this.direction,
    required this.maxRadiusPx,
    required this.dpr,
    required this.occludedEdge,
  }) : super(child: const SizedBox.expand());

  final ui.FragmentProgram program;
  final AxisDirection direction;
  final double maxRadiusPx;
  final double dpr;
  final double occludedEdge;

  @override
  _RenderShaderProgressiveStrip createRenderObject(BuildContext context) =>
      _RenderShaderProgressiveStrip(program, direction, maxRadiusPx, dpr, occludedEdge);

  @override
  void updateRenderObject(BuildContext context, _RenderShaderProgressiveStrip renderObject) {
    renderObject
      ..program = program
      ..direction = direction
      ..maxRadiusPx = maxRadiusPx
      ..dpr = dpr
      ..occludedEdge = occludedEdge;
  }
}

class _RenderShaderProgressiveStrip extends RenderProxyBox {
  _RenderShaderProgressiveStrip(this._program, this._direction, this._maxRadiusPx, this._dpr, this._occludedEdge);

  ui.FragmentProgram _program;
  set program(ui.FragmentProgram value) {
    if (identical(_program, value)) return;
    _program = value;
    _invalidateFilter();
    markNeedsPaint();
  }

  AxisDirection _direction;
  set direction(AxisDirection value) {
    if (_direction == value) return;
    _direction = value;
    markNeedsPaint();
  }

  double _maxRadiusPx;
  set maxRadiusPx(double value) {
    if ((_maxRadiusPx - value).abs() < 0.05) return;
    _maxRadiusPx = value;
    markNeedsPaint();
  }

  double _dpr;
  set dpr(double value) {
    if (_dpr == value) return;
    _dpr = value;
    markNeedsPaint();
  }

  double _occludedEdge;
  set occludedEdge(double value) {
    if ((_occludedEdge - value).abs() < 0.05) return;
    _occludedEdge = value;
    markNeedsPaint();
  }

  final LayerHandle<ClipRectLayer> _clipHandle = LayerHandle<ClipRectLayer>();
  final LayerHandle<BackdropFilterLayer> _filterHandle = LayerHandle<BackdropFilterLayer>();

  ui.FragmentShader? _shader;
  ui.ImageFilter? _cachedFilter;
  double? _lastStart;
  double? _lastEnd;
  double? _lastAxis;
  double? _lastRadius;

  void _invalidateFilter() {
    _shader?.dispose();
    _shader = null;
    _cachedFilter = null;
    _lastStart = null;
    _lastEnd = null;
    _lastAxis = null;
    _lastRadius = null;
  }

  ui.ImageFilter _resolveFilter(double startPx, double endPx, double axis, double radiusPx) {
    final existing = _cachedFilter;
    if (existing != null &&
        _lastStart != null &&
        (startPx - _lastStart!).abs() < 0.25 &&
        (endPx - _lastEnd!).abs() < 0.25 &&
        axis == _lastAxis &&
        (radiusPx - _lastRadius!).abs() < 0.08) {
      return existing;
    }
    final shader = (_shader ??= _program.fragmentShader())
      ..setFloat(2, startPx)
      ..setFloat(3, endPx)
      ..setFloat(4, axis)
      ..setFloat(5, radiusPx);
    _lastStart = startPx;
    _lastEnd = endPx;
    _lastAxis = axis;
    _lastRadius = radiusPx;
    return _cachedFilter = ui.ImageFilter.shader(shader);
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty || _maxRadiusPx <= 0.12) {
      _clipHandle.layer = null;
      _filterHandle.layer = null;
      return;
    }
    final topLeft = localToGlobal(Offset.zero) * _dpr;
    final bottomRight = localToGlobal(size.bottomRight(Offset.zero)) * _dpr;
    final (double startPx, double endPx, double axis) = switch (_direction) {
      AxisDirection.up => (bottomRight.dy, topLeft.dy, 0.0),
      AxisDirection.down => (topLeft.dy, bottomRight.dy, 0.0),
      AxisDirection.left => (bottomRight.dx, topLeft.dx, 1.0),
      AxisDirection.right => (topLeft.dx, bottomRight.dx, 1.0),
    };
    if ((endPx - startPx).abs() < 0.5) {
      _clipHandle.layer = null;
      _filterHandle.layer = null;
      return;
    }
    final clipRect = _visibleRect(size, _direction, _occludedEdge);
    if (clipRect.isEmpty) {
      _clipHandle.layer = null;
      _filterHandle.layer = null;
      return;
    }
    final filter = _resolveFilter(startPx, endPx, axis, _maxRadiusPx);
    _clipHandle.layer = context.pushClipRect(needsCompositing, offset, clipRect, (context, offset) {
      final layer = _filterHandle.layer ??= BackdropFilterLayer();
      layer.filter = filter;
      context.pushLayer(layer, super.paint, offset);
    }, oldLayer: _clipHandle.layer);
  }

  @override
  void dispose() {
    _clipHandle.layer = null;
    _filterHandle.layer = null;
    _invalidateFilter();
    super.dispose();
  }
}
