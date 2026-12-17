import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../desktop/platform.dart';
import '../../feel/feel.dart';
import '../common/pressable.dart';
import '../common/ui_trace.dart';

import 'motion.dart';
import 'shapes.dart';
import 'surfaces.dart';
import 'theme_style.dart';

/// Shared by the normal surface and cropped glass that samples its backdrop separately.
typedef GlassFinish = ({
  ShapeBorder shape,
  GlassStyle style,
  TextDirection? direction,
  Color fill,
  ImageFilterConfig? filter,
});

extension GlassFinishPainters on GlassFinish {
  CustomPainter get edge => _GlassEdgePainter(
    shape: shape,
    hairline: style.hairline,
    hairlineWidth: style.hairlineWidth,
    rim: style.rim,
    textDirection: direction,
  );

  CustomPainter? get shadow => style.shadows.isEmpty
      ? null
      : _GlassShadowPainter(shape: shape, shadows: style.shadows, textDirection: direction);
}

/// 玻璃表面:**模糊背后的内容 → 叠半透明填充 → 发丝描边 + 顶边高光 → 外投影**。
///
/// ```dart
/// GlassSurface(
///   tier: GlassTier.chrome,
///   stadium: true,
///   onTap: openSessions,
///   padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
///   child: Text('修复登录重复提交'),
/// )
/// ```
///
/// ## 性能约定
///
/// - 只有 [GlassTier.chrome] / [GlassTier.sheet] 默认真模糊;同屏真模糊的
///   元素控制在 3 个以内(顶栏、输入条、弹层)。
/// - 同屏多个**互不重叠**的模糊件(顶栏左圆钮 + 标题胶囊 + 右圆钮)放进同一个
///   `BackdropGroup`,并传 [grouped] = true,引擎只采一次背景。
/// - 模糊用 `ImageFilterConfig.blur(bounded: true)`:采样不越出形状边界,
///   边缘不会被外面的颜色"渗"进来(iOS 同款)。
/// - 降级:主题里 `DshSurfaces.blurEnabled == false`(设置"减少透明效果"/
///   低端机)或系统高对比度时,不创建 `BackdropFilter`,改用近乎不透明的
///   `fallbackFill` —— 观感是"磨砂纸",可读性不降。
///
/// ## 为什么阴影要单独画
///
/// 玻璃内部是半透明的,普通 `BoxShadow` 画在形状下方会透过玻璃、又被模糊
/// 一次,玻璃中间发灰。这里用 even-odd 裁剪,只在形状**外部**画投影。
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    this.tier = GlassTier.card,
    this.borderRadius,
    this.circle = false,
    this.stadium = false,
    this.padding,
    this.blur,
    this.grouped = false,
    this.settled,
    this.style,
    this.onTap,
    this.onLongPress,
    this.child,
  }) : assert(!(circle && stadium), 'circle 与 stadium 只能二选一' /* l10n:keep developer-only assertion */);

  /// 材质层级,决定默认的填充 / 模糊 / 阴影 / 圆角。
  final GlassTier tier;

  /// 连续圆角半径。缺省按层级:chrome / sheet 用 xl(28)、card 用 md(14)、
  /// pill 用胶囊。
  final BorderRadiusGeometry? borderRadius;

  /// 圆形(顶栏圆钮、发送键底座)。
  final bool circle;

  /// 胶囊(半径永远等于高度一半)。
  final bool stadium;

  final EdgeInsetsGeometry? padding;

  /// 强制开 / 关模糊。null = 跟随层级默认值与主题总开关。
  final bool? blur;

  /// 与同一 `BackdropGroup` 下的其他玻璃共享一次背景采样。
  final bool grouped;

  /// 会动的玻璃(升起、被拖动的弹层)。0 = 在动:不采样背景,用不透明填充。
  /// 停稳后走向 1:模糊立刻开,藏在近乎不透明的填充后面,填充渐变回玻璃,所以
  /// 模糊出现时不跳。和 `blur: false` 不同,切换时模糊层留在树里,子树不重建。
  /// null = 一直是玻璃。
  final double? settled;

  /// 覆盖主题给的材质(极少用;例如审批卡要换警示色描边)。
  final GlassStyle? style;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? child;

  BorderRadiusGeometry get _radius =>
      borderRadius ??
      switch (tier) {
        GlassTier.chrome || GlassTier.sheet => AppShape.radiusXl,
        GlassTier.card => AppShape.radiusMd,
        GlassTier.pill => AppShape.radiusLg,
      };

  bool get _isStadium => stadium || (!circle && borderRadius == null && tier == GlassTier.pill);

  ShapeBorder _shapeFor(DshThemeStyle themeStyle, TextDirection? textDirection) {
    if (circle) return const CircleBorder();
    if (_isStadium) return const StadiumBorder();
    if (themeStyle.pack == null) return RoundedSuperellipseBorder(borderRadius: _radius);
    final resolved = _radius.resolve(textDirection);
    final scaled = borderRadius == null && tier == GlassTier.card
        ? BorderRadius.all(Radius.circular(themeStyle.cardRadius))
        : resolved;
    return themeStyle.shapeFor(scaled);
  }

  GlassFinish resolveFinish(BuildContext context) {
    final surfaces = DshSurfaces.of(context);
    final themeStyle = DshThemeStyle.of(context);
    final s = style ?? surfaces.glass(tier);
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final reduce = !surfaces.blurEnabled || highContrast || uiTraceNoBlur;
    final useBlur = !reduce && (blur ?? s.blurs);
    if (uiTraceEnabled) {
      uiTrace('glass', 'build', {'tier': tier.name, 'blur': useBlur, 'grouped': grouped});
    }
    final fill = useBlur
        ? Color.lerp(s.fallbackFill, s.fill, settled ?? 1)!
        : (reduce || s.blurs ? s.fallbackFill : s.fill);
    final textDirection = Directionality.maybeOf(context);
    return (
      shape: _shapeFor(themeStyle, textDirection),
      style: s,
      direction: textDirection,
      fill: fill,
      filter: useBlur ? _filterFor(s.blurs ? s.blurSigma : 14, s.saturation) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final finish = resolveFinish(context);
    final shape = finish.shape;
    final config = finish.filter;
    final useBlur = config != null;
    final tappable = onTap != null || onLongPress != null;

    Widget content = child ?? const SizedBox.shrink();
    if (padding != null) content = Padding(padding: padding!, child: content);
    if (tappable) {
      // Press feedback on the content when blurring: scaling a surface that
      // blurs would re-sample what is behind it at a new size every frame.
      // Non-blurring cards and pills scale as a whole shell below.
      content = Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: shape,
          // A tap felt light, a long press firmer, unless the handler feels its own way.
          onTap: feelTap(onTap),
          onLongPress: feelPress(onLongPress),
          // InkWell's own long-press buzz would come on top of it.
          enableFeedback: onLongPress == null,
          child: useBlur ? Pressable(behavior: HitTestBehavior.translucent, child: content) : content,
        ),
      );
    }

    content = CustomPaint(
      foregroundPainter: finish.edge,
      child: DecoratedBox(
        decoration: ShapeDecoration(shape: shape, color: finish.fill),
        child: content,
      ),
    );

    if (config != null) {
      final sampling = settled != 0;
      content = grouped
          ? BackdropFilter.grouped(filterConfig: config, enabled: sampling, child: content)
          : BackdropFilter(filterConfig: config, enabled: sampling, child: content);
      content = _clip(content, shape);
    }

    if (finish.shadow case final painter?) {
      content = CustomPaint(painter: painter, child: content);
    }
    if (tappable && !useBlur) {
      content = Pressable(behavior: HitTestBehavior.translucent, child: content);
    }
    return content;
  }

  Widget _clip(Widget child, ShapeBorder shape) {
    if (circle) return ClipOval(child: child);
    if (_isStadium) {
      return ClipRRect(borderRadius: const BorderRadius.all(Radius.circular(999)), child: child);
    }
    if (shape is RoundedSuperellipseBorder) {
      return ClipRSuperellipse(borderRadius: shape.borderRadius, child: child);
    }
    return ClipPath(clipper: ShapeBorderClipper(shape: shape), child: child);
  }

  /// Maximum Gaussian blur sigma used on desktop Skia (20px physical radius at 2x DPR),
  /// keeping frosted glass crisp while cutting wide-kernel GPU bandwidth.
  static const double desktopSkiaMaxBlurSigma = 10.0;

  static bool get _useDesktopSkiaFilter => isDesktop && !ui.ImageFilter.isShaderFilterSupported;

  static final _filters = <(double, double, bool), ImageFilterConfig>{};

  static ImageFilterConfig _filterFor(double sigma, double saturation) {
    final desktopSkia = _useDesktopSkiaFilter;
    final effectiveSigma = desktopSkia ? math.min(sigma, desktopSkiaMaxBlurSigma) : sigma;
    final effectiveSaturation = desktopSkia ? 1.0 : saturation;
    final key = (effectiveSigma, effectiveSaturation, desktopSkia);
    final cached = _filters[key];
    if (cached != null) return cached;
    if (_filters.length >= 32) _filters.clear();
    // On desktop Skia, bounded per-pill blurs prevent BackdropGroup pass sharing
    // and the saturation ColorFilter adds a second offscreen FBO pass per surface.
    final blur = desktopSkia
        ? ImageFilterConfig(
            ui.ImageFilter.blur(sigmaX: effectiveSigma, sigmaY: effectiveSigma, tileMode: ui.TileMode.clamp),
          )
        : ImageFilterConfig.blur(sigmaX: effectiveSigma, sigmaY: effectiveSigma, bounded: true);
    final config = effectiveSaturation == 1
        ? blur
        : ImageFilterConfig.compose(
            outer: ImageFilterConfig(ColorFilter.matrix(_saturate(effectiveSaturation))),
            inner: blur,
          );
    return _filters[key] = config;
  }

  /// 保亮度的饱和度矩阵(Rec. 709 权重)。
  static List<double> _saturate(double s) {
    final r = 0.2126 * (1 - s);
    final g = 0.7152 * (1 - s);
    final b = 0.0722 * (1 - s);
    return <double>[
      r + s, g, b, 0, 0, //
      r, g + s, b, 0, 0, //
      r, g, b + s, 0, 0, //
      0, 0, 0, 1, 0, //
    ];
  }
}

final _glassPaths = <(ShapeBorder, Rect, TextDirection?), Path>{};
final _glassShadowClips = <(ShapeBorder, Rect, int, TextDirection?), Path>{};
const _glassPathCacheLimit = 64;

/// Returns an exact [RRect] for shapes whose outline is a rounded rectangle (so Skia
/// can run analytic GPU RRect stroke/clip shaders), or null for superellipses/custom paths.
RRect? _exactRRectFor(ShapeBorder shape, Rect rect, TextDirection? textDirection) {
  if (shape is CircleBorder) {
    final diameter = rect.shortestSide;
    return RRect.fromRectAndRadius(
      Rect.fromCenter(center: rect.center, width: diameter, height: diameter),
      Radius.circular(diameter / 2),
    );
  }
  if (shape is StadiumBorder) {
    return RRect.fromRectAndRadius(rect, Radius.circular(rect.shortestSide / 2));
  }
  if (shape is RoundedRectangleBorder) {
    return shape.borderRadius.resolve(textDirection).toRRect(rect);
  }
  return null;
}

/// Returns an [RRect] suitable for Skia's GPU analytical nine-patch shadow blur shader.
/// For blurred shadows, approximating a superellipse with its matching RRect avoids CPU
/// software path-blur rasterization and is visually indistinguishable under MaskFilter.blur.
RRect? _shadowRRectFor(ShapeBorder shape, Rect rect, TextDirection? textDirection) {
  if (_exactRRectFor(shape, rect, textDirection) case final rrect?) return rrect;
  if (shape is RoundedSuperellipseBorder) {
    return shape.borderRadius.resolve(textDirection).toRRect(rect);
  }
  return null;
}

Path _cachedOuterPath(ShapeBorder shape, Rect rect, TextDirection? textDirection) {
  final key = (shape, rect, textDirection);
  final cached = _glassPaths.remove(key);
  if (cached != null) {
    _glassPaths[key] = cached;
    return cached;
  }
  final path = shape.getOuterPath(rect, textDirection: textDirection);
  if (_glassPaths.length >= _glassPathCacheLimit) _glassPaths.remove(_glassPaths.keys.first);
  _glassPaths[key] = path;
  return path;
}

Path _cachedShadowClipPath(ShapeBorder shape, Rect rect, double extent, TextDirection? textDirection) {
  final extentKey = (extent * 4).ceil();
  final key = (shape, rect, extentKey, textDirection);
  final cached = _glassShadowClips.remove(key);
  if (cached != null) {
    _glassShadowClips[key] = cached;
    return cached;
  }
  final outer = rect.inflate(extentKey / 4 + 2);
  final path = Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(outer);
  if (_exactRRectFor(shape, rect, textDirection) case final rrect?) {
    path.addRRect(rrect);
  } else {
    path.addPath(_cachedOuterPath(shape, rect, textDirection), Offset.zero);
  }
  if (_glassShadowClips.length >= _glassPathCacheLimit) _glassShadowClips.remove(_glassShadowClips.keys.first);
  _glassShadowClips[key] = path;
  return path;
}

/// 发丝描边 + 顶边高光。描边画在形状内侧,裁剪时不会被切掉一半。
class _GlassEdgePainter extends CustomPainter {
  _GlassEdgePainter({
    required this.shape,
    required this.hairline,
    required this.hairlineWidth,
    required this.rim,
    required this.textDirection,
  });

  final ShapeBorder shape;
  final Color hairline;
  final double hairlineWidth;
  final Color rim;
  final TextDirection? textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final width = math.max(hairlineWidth, 0.5);
    final insetRect = rect.deflate(width / 2);
    final desktopSkia = GlassSurface._useDesktopSkiaFilter;
    final exactRRect = desktopSkia ? _exactRRectFor(shape, insetRect, textDirection) : null;
    final path = exactRRect == null ? _cachedOuterPath(shape, insetRect, textDirection) : null;
    if (hairline.a > 0) {
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = hairline;
      if (exactRRect != null) {
        canvas.drawRRect(exactRRect, stroke);
      } else {
        canvas.drawPath(path!, stroke);
      }
    }
    if (rim.a > 0) {
      final highlight = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(width, 0.8)
        ..shader = desktopSkia
            ? ui.Gradient.linear(
                Offset(0, rect.top),
                Offset(0, rect.top + rect.height * 0.45),
                [rim, rim.withValues(alpha: 0)],
              )
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [rim, rim.withValues(alpha: 0)],
                stops: const [0, 0.45],
              ).createShader(rect);
      if (exactRRect != null) {
        canvas.drawRRect(exactRRect, highlight);
      } else {
        canvas.drawPath(path!, highlight);
      }
    }
  }

  @override
  bool shouldRepaint(_GlassEdgePainter old) =>
      old.shape != shape ||
      old.hairline != hairline ||
      old.hairlineWidth != hairlineWidth ||
      old.rim != rim ||
      old.textDirection != textDirection;
}

/// 只在形状外部画的投影。
class _GlassShadowPainter extends CustomPainter {
  _GlassShadowPainter({required this.shape, required this.shadows, required this.textDirection});

  final ShapeBorder shape;
  final List<BoxShadow> shadows;
  final TextDirection? textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    var extent = 0.0;
    for (final s in shadows) {
      extent = math.max(extent, s.blurRadius * 2 + s.spreadRadius.abs() + s.offset.distance);
    }
    final desktopSkia = GlassSurface._useDesktopSkiaFilter;
    final outside = desktopSkia
        ? _cachedShadowClipPath(shape, rect, extent, textDirection)
        : (Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(rect.inflate(extent + 2))
            ..addPath(_cachedOuterPath(shape, rect, textDirection), Offset.zero));
    canvas.save();
    canvas.clipPath(outside);
    for (final s in shadows) {
      final shadowRect = rect.shift(s.offset).inflate(s.spreadRadius);
      final paint = s.toPaint();
      final rrect = desktopSkia ? _shadowRRectFor(shape, shadowRect, textDirection) : null;
      if (rrect != null) {
        canvas.drawRRect(rrect, paint);
      } else {
        canvas.drawPath(_cachedOuterPath(shape, shadowRect, textDirection), paint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassShadowPainter old) =>
      old.shape != shape || !_sameShadows(old.shadows, shadows) || old.textDirection != textDirection;

  static bool _sameShadows(List<BoxShadow> a, List<BoxShadow> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// The glass of a panel that slides in and out on [motion] (0..1): an opaque fill while it
/// moves, since a moving blur re-samples what is behind it every frame, and glass at rest.
/// Once it stops, the opaque fill clears into glass over [AppMotion.glassIn]. Moving uses
/// the opaque fill immediately so disabling the blur cannot expose sharp background text.
/// The blur stays in the tree throughout, so the panel's content is not rebuilt either.
class SlidingGlass extends StatefulWidget {
  const SlidingGlass({
    super.key,
    required this.motion,
    required this.tier,
    required this.borderRadius,
    this.held,
    this.child,
  });

  final Animation<double> motion;

  /// Optional drag offset off rest (e.g. a sheet held under a finger): non-zero
  /// keeps the surface unsampled behind its opaque fill.
  final Animation<double>? held;
  final GlassTier tier;
  final BorderRadiusGeometry borderRadius;
  final Widget? child;

  @override
  State<SlidingGlass> createState() => _SlidingGlassState();
}

class _SlidingGlassState extends State<SlidingGlass> with SingleTickerProviderStateMixin {
  late final AnimationController _settled = AnimationController(
    vsync: this,
    duration: AppMotion.glassIn,
    value: _atRest ? 1 : 0,
  );

  bool get _atRest =>
      widget.motion.value == 1 &&
      widget.motion.status != AnimationStatus.reverse &&
      (widget.held?.value ?? 0) == 0;

  bool _instant(BuildContext context) =>
      AppMotion.reduced(context) ||
      !DshSurfaces.of(context).blurEnabled ||
      (MediaQuery.maybeHighContrastOf(context) ?? false) ||
      uiTraceNoBlur;

  @override
  void initState() {
    super.initState();
    widget.motion.addListener(_sync);
    widget.motion.addStatusListener(_onStatus);
    widget.held?.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(SlidingGlass old) {
    super.didUpdateWidget(old);
    final motionChanged = !identical(old.motion, widget.motion);
    final heldChanged = !identical(old.held, widget.held);
    if (motionChanged) {
      old.motion.removeListener(_sync);
      old.motion.removeStatusListener(_onStatus);
      widget.motion.addListener(_sync);
      widget.motion.addStatusListener(_onStatus);
    }
    if (heldChanged) {
      old.held?.removeListener(_sync);
      widget.held?.addListener(_sync);
    }
    if (motionChanged || heldChanged) _sync();
  }

  @override
  void dispose() {
    widget.motion.removeListener(_sync);
    widget.motion.removeStatusListener(_onStatus);
    widget.held?.removeListener(_sync);
    _settled.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus _) => _sync();

  void _sync() {
    final value = widget.motion.value;
    final atRest = _atRest;
    if (value == 0) {
      // Out of sight: nothing to fade, and no reason to keep sampling.
      if (_settled.value != 0) _settled.value = 0;
    } else if (_instant(context)) {
      final target = atRest ? 1.0 : 0.0;
      if (_settled.value != target || _settled.isAnimating) _settled.value = target;
    } else if (atRest) {
      if (!_settled.isForwardOrCompleted) _settled.forward();
    } else if (_settled.isForwardOrCompleted || _settled.value != 0) {
      _settled.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _settled,
    builder: (context, child) =>
        GlassSurface(tier: widget.tier, borderRadius: widget.borderRadius, settled: _settled.value, child: child),
    child: widget.child,
  );
}

/// [child]'s glass without its blur, for chrome floating over a web page: the page is a
/// native view, which a backdrop filter can't see. It would blur whatever Flutter drew
/// underneath instead, and show it through the key as a band.
class GlassOverNativeView extends StatelessWidget {
  const GlassOverNativeView({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaces = DshSurfaces.of(context);
    if (!surfaces.blurEnabled) return child;
    return Theme(
      data: theme.copyWith(
        extensions: [
          for (final e in theme.extensions.values)
            if (e is! DshSurfaces) e,
          surfaces.copyWith(blurEnabled: false),
        ],
      ),
      child: child,
    );
  }
}
