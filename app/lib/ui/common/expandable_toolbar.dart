import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/glass.dart';
import '../theme/motion.dart';
import '../theme/shapes.dart';
import '../theme/surfaces.dart';
import 'smooth_size.dart';

/// 浮动工具栏弹簧浮现与尺寸平滑过渡原语（受 `AppMotion.dynamicToolbar` 门控）。
///
/// - 首次浮现：从 [initialScale]（默认 0.92，严禁 0）+ 轻微位移 [slideOffset]（默认 4dp）
///   沿 [AppMotion.popCurve] 弹入；透明度独立走单调曲线 [AppMotion.enter]，绝不喂入回弹曲线；
/// - 内容切换：[animateSize] 为 true 时经 [SmoothSize] 横向/纵向平滑过渡尺寸；
/// - 当 `!AppMotion.dynamicToolbar(context)`（含系统关闭动画）时直接透传 [child]，零动画开销。
class DynamicToolbar extends StatefulWidget {
  const DynamicToolbar({
    super.key,
    required this.child,
    this.alignment = Alignment.center,
    this.slideOffset = const Offset(0, 4),
    this.initialScale = 0.92,
    this.animateEntrance = true,
    this.animateSize = true,
    this.clipBehavior = Clip.hardEdge,
  }) : assert(initialScale > 0 && initialScale <= 1);

  final Widget child;
  final AlignmentGeometry alignment;
  final Offset slideOffset;
  final double initialScale;
  final bool animateEntrance;
  final bool animateSize;
  final Clip clipBehavior;

  @override
  State<DynamicToolbar> createState() => _DynamicToolbarState();
}

class _DynamicToolbarState extends State<DynamicToolbar> with SingleTickerProviderStateMixin {
  AnimationController? _entrance;
  bool _played = false;

  void _sync() {
    final enabled = AppMotion.dynamicToolbar(context);
    if (!enabled || !widget.animateEntrance) {
      _entrance?.stop();
      if (_entrance != null && _entrance!.value != 1) _entrance!.value = 1;
      return;
    }
    if (_played) return;
    _played = true;
    _entrance ??= AnimationController(vsync: this, duration: AppMotion.popCurve.duration);
    unawaited(_entrance!.forward(from: 0));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(DynamicToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animateEntrance != widget.animateEntrance) _sync();
  }

  @override
  void dispose() {
    _entrance?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = AppMotion.dynamicToolbar(context);
    if (!enabled) return widget.child;

    final body = widget.animateSize
        ? SmoothSize(
            duration: AppMotion.standard,
            curve: AppMotion.glide,
            alignment: widget.alignment,
            clipBehavior: widget.clipBehavior,
            child: widget.child,
          )
        : widget.child;

    final entrance = _entrance;
    if (!widget.animateEntrance || entrance == null) return body;

    final scaleOrigin = widget.alignment.resolve(Directionality.maybeOf(context));
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: entrance,
        child: body,
        builder: (context, child) {
          final raw = entrance.value.clamp(0.0, 1.0);
          final springT = AppMotion.popCurve.transform(raw);
          final scale = lerpDouble(widget.initialScale, 1.0, springT)!;
          final offset = Offset.lerp(widget.slideOffset, Offset.zero, springT)!;
          final opacity = AppMotion.enter.transform((raw / 0.55).clamp(0.0, 1.0));
          return Opacity(
            opacity: opacity,
            child: Transform.translate(
              offset: offset,
              child: Transform.scale(scale: scale, alignment: scaleOrigin, child: child),
            ),
          );
        },
      ),
    );
  }
}

/// 贴合胶囊锚点的就地可展开紧凑工具栏（受 `AppMotion.dynamicToolbar` 门控）。
///
/// 在锚点工具条（[bar]，可选）上方（或下方，由 [expandUpward] 控制）平滑撑开紧凑面板 [panel]：
/// - 展开走 [AppMotion.layoutSpring] 弹簧仿真（全程可打断、接管初速度），收起走 [AppMotion.quick]
///   + [AppMotion.exit]（退场快于进场）；
/// - 展开态自动接入 `TapRegion`（点击外部收起）与 `Esc` 快捷键收起；
/// - 面板内容切换时经 [SmoothSize] + 交叉淡变平滑调整尺寸；
/// - 当 `!AppMotion.dynamicToolbar(context)`（含系统关闭动画）时零动画直接展开/收起；
/// - 完全收起后移出面板子树，零离屏模糊与命中开销。
class ExpandableToolbar extends StatefulWidget {
  const ExpandableToolbar({
    super.key,
    required this.expanded,
    required this.panel,
    this.bar,
    this.onDismiss,
    this.expandUpward = true,
    this.gap = 8,
    this.panelKey,
    this.tapGroupId,
    this.decoratePanel = true,
    this.panelPadding = const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    this.borderRadius,
    this.deferEscapeToFocus,
  });

  final bool expanded;

  /// 展开时显示的紧凑内容；收起动画期间保留上一份非空内容以防内容骤然消失。
  final Widget? panel;

  /// 可选锚点底栏/顶栏，与展开面板共享同一个 `TapRegion` 分组。
  final Widget? bar;

  /// 点击外部区域或按下 `Esc` 时触发的收起回调。
  final VoidCallback? onDismiss;

  /// true：在 [bar] 上方撑开（如输入条上方）；false：在 [bar] 下方撑开。
  final bool expandUpward;

  /// 展开面板与 [bar] 之间的间距（仅当提供 [bar] 时生效）。
  final double gap;

  /// 用于在保持展开状态下切换不同面板内容时的交叉淡变键。
  final Key? panelKey;

  /// 自定义 `TapRegion` 分组 ID，便于与外部独立挂载的胶囊锚点共享区域。
  final Object? tapGroupId;

  /// 是否由原语自动套上 `GlassSurface(tier: GlassTier.chrome)` 外壳。
  final bool decoratePanel;

  /// [decoratePanel] 为 true 时的内边距。
  final EdgeInsetsGeometry panelPadding;

  /// [decoratePanel] 为 true 时的圆角，默认 `AppShape.radiusXl`。
  final BorderRadiusGeometry? borderRadius;

  /// 当该 [FocusNode] 拥有焦点时，把 `Esc` 留给焦点树自身消费（例如输入条先拦截 `Esc`
  /// 关闭面板，避免硬件键回调与焦点树快捷键双重触发）。
  final FocusNode? deferEscapeToFocus;

  @override
  State<ExpandableToolbar> createState() => _ExpandableToolbarState();
}

class _ExpandableToolbarState extends State<ExpandableToolbar> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.standard,
    value: widget.expanded ? 1 : 0,
  )..addStatusListener(_onStatus);

  final Object _ownTapGroup = Object();
  Widget? _heldPanel;
  Key? _heldKey;
  bool _listeningEscape = false;

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !widget.expanded && mounted) {
      setState(() {
        _heldPanel = null;
        _heldKey = null;
      });
    }
  }

  void _syncEscape() {
    final need = widget.expanded && widget.onDismiss != null;
    if (need == _listeningEscape) return;
    _listeningEscape = need;
    if (need) {
      HardwareKeyboard.instance.addHandler(_handleKey);
    } else {
      HardwareKeyboard.instance.removeHandler(_handleKey);
    }
  }

  bool _handleKey(KeyEvent event) {
    if (!widget.expanded || widget.onDismiss == null) return false;
    if (widget.deferEscapeToFocus?.hasFocus == true) return false;
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onDismiss!();
      return true;
    }
    return false;
  }

  void _animateTo(bool open, {required bool animated}) {
    if (!animated) {
      _controller.stop();
      _controller.value = open ? 1 : 0;
      if (!open) {
        _heldPanel = null;
        _heldKey = null;
      }
      return;
    }
    if (open) {
      unawaited(
        _controller.animateWith(AppMotion.settle(AppMotion.layoutSpring, _controller.value, 1, _controller.velocity)),
      );
    } else {
      unawaited(_controller.animateTo(0, duration: AppMotion.quick, curve: AppMotion.exit));
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.expanded && widget.panel != null) {
      _heldPanel = widget.panel;
      _heldKey = widget.panelKey;
    }
    _syncEscape();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!AppMotion.dynamicToolbar(context) && _controller.isAnimating) {
      _animateTo(widget.expanded, animated: false);
    }
  }

  @override
  void didUpdateWidget(ExpandableToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded && widget.panel != null) {
      _heldPanel = widget.panel;
      _heldKey = widget.panelKey;
    }
    _syncEscape();
    if (oldWidget.expanded != widget.expanded) {
      _animateTo(widget.expanded, animated: AppMotion.dynamicToolbar(context));
    }
  }

  @override
  void dispose() {
    if (_listeningEscape) HardwareKeyboard.instance.removeHandler(_handleKey);
    _controller.dispose();
    super.dispose();
  }

  Widget _buildPanel(BuildContext context, bool animated) {
    final content = widget.expanded ? (widget.panel ?? _heldPanel) : _heldPanel;
    if (content == null) return const SizedBox.shrink();

    final align = widget.expandUpward ? Alignment.bottomCenter : Alignment.topCenter;
    Widget inner = KeyedSubtree(key: widget.expanded ? widget.panelKey : _heldKey, child: content);
    if (animated) {
      inner = SmoothSize(
        duration: AppMotion.standard,
        curve: AppMotion.glide,
        alignment: align,
        child: AnimatedSwitcher(
          duration: AppMotion.quick,
          switchInCurve: AppMotion.enter,
          switchOutCurve: AppMotion.exit,
          child: inner,
        ),
      );
    }

    if (widget.decoratePanel) {
      inner = GlassSurface(
        tier: GlassTier.chrome,
        borderRadius: widget.borderRadius ?? AppShape.radiusXl,
        padding: widget.panelPadding,
        child: Material(type: MaterialType.transparency, child: inner),
      );
    }

    if (widget.bar != null && widget.gap > 0) {
      inner = Padding(
        padding: widget.expandUpward ? EdgeInsets.only(bottom: widget.gap) : EdgeInsets.only(top: widget.gap),
        child: inner,
      );
    }
    return inner;
  }

  @override
  Widget build(BuildContext context) {
    final animated = AppMotion.dynamicToolbar(context);
    final showPanel = widget.expanded || _controller.value > 0 || _controller.isAnimating;
    final align = widget.expandUpward ? Alignment.bottomCenter : Alignment.topCenter;

    Widget? animatedPanel;
    if (showPanel) {
      final panelWidget = _buildPanel(context, animated);
      if (!animated) {
        animatedPanel = widget.expanded ? panelWidget : null;
      } else {
        animatedPanel = RepaintBoundary(
          child: AnimatedBuilder(
            animation: _controller,
            child: panelWidget,
            builder: (context, child) {
              final t = _controller.value.clamp(0.0, 1.0);
              if (t <= 0) return const SizedBox.shrink();
              final opacity = AppMotion.enter.transform((t / 0.7).clamp(0.0, 1.0));
              final scale = 0.95 + 0.05 * t;
              final dy = (widget.expandUpward ? 6.0 : -6.0) * (1 - t);
              return ClipRect(
                clipBehavior: t < 0.999 ? Clip.hardEdge : Clip.none,
                child: Align(
                  alignment: align,
                  heightFactor: t,
                  child: Opacity(
                    opacity: opacity,
                    child: Transform.translate(
                      offset: Offset(0, dy),
                      child: Transform.scale(scale: scale, alignment: align, child: child),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      }
    }

    final bar = widget.bar;
    final body = bar == null
        ? (animatedPanel ?? const SizedBox.shrink())
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: widget.expandUpward ? [?animatedPanel, bar] : [bar, ?animatedPanel],
          );

    return TapRegion(
      groupId: widget.tapGroupId ?? _ownTapGroup,
      enabled: widget.expanded && widget.onDismiss != null,
      onTapOutside: (_) => widget.onDismiss?.call(),
      child: body,
    );
  }
}
