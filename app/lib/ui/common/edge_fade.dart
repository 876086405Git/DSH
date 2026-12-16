// A paint-only fade on the edges of a horizontal scroll
// view, so wide tables, long code lines and formulas show there is more to
// swipe to. The child stays mounted (and keeps its scroll position) when the
// fade comes and goes; with nothing hidden it draws without a layer. And
// [RollFade]: the same idea for a character rolling through its place.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 横向滚动区域两端还有内容时,那一端淡出 24。
///
/// 只听自己那一层(depth 0)的滚动通知,不拦截,外层照常收到。
class HorizontalEdgeFade extends StatefulWidget {
  const HorizontalEdgeFade({super.key, required this.child});

  final Widget child;

  @override
  State<HorizontalEdgeFade> createState() => _HorizontalEdgeFadeState();
}

class _HorizontalEdgeFadeState extends State<HorizontalEdgeFade> {
  double _start = 0;
  double _end = 0;

  /// 不到 1 的余量是浮点误差,不算有内容。
  static double _edge(double extent) => extent < 1 ? 0 : math.min(extent / 24, 1);

  bool _onMetrics(ScrollMetrics metrics) {
    if (metrics.axis != Axis.horizontal) return false;
    final start = _edge(metrics.extentBefore);
    final end = _edge(metrics.extentAfter);
    if (start != _start || end != _end) {
      setState(() {
        _start = start;
        _end = end;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
    onNotification: (n) => n.depth == 0 && _onMetrics(n.metrics),
    child: NotificationListener<ScrollNotification>(
      onNotification: (n) => n.depth == 0 && _onMetrics(n.metrics),
      child: EdgeFadeMask(start: _start, end: _end, child: widget.child),
    ),
  );
}

/// Markdown 里的横向滚动(表格、成块公式)套上 [HorizontalEdgeFade];
/// 自己已经套好的(代码井、diff)不重复套。
class EdgeFadeScrollBehavior extends MaterialScrollBehavior {
  const EdgeFadeScrollBehavior();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    final result = super.buildScrollbar(context, child, details);
    if (axisDirectionToAxis(details.direction) != Axis.horizontal ||
        context.findAncestorWidgetOfExactType<HorizontalEdgeFade>() != null) {
      return result;
    }
    return HorizontalEdgeFade(child: result);
  }
}

/// Paint-only edge mask along [axis]. Allocates no [ShaderMaskLayer] when both
/// [start] and [end] are 0.
class EdgeFadeMask extends SingleChildRenderObjectWidget {
  const EdgeFadeMask({
    super.key,
    required this.start,
    required this.end,
    this.axis = Axis.horizontal,
    this.extent = 24.0,
    super.child,
  });

  final double start;
  final double end;
  final Axis axis;
  final double extent;

  @override
  RenderHorizontalEdgeFade createRenderObject(BuildContext context) =>
      RenderHorizontalEdgeFade(start, end, axis, extent);

  @override
  void updateRenderObject(BuildContext context, RenderHorizontalEdgeFade renderObject) =>
      renderObject.update(start, end, axis: axis, extent: extent);
}

class RenderHorizontalEdgeFade extends RenderProxyBox {
  RenderHorizontalEdgeFade(this._start, this._end, [this._axis = Axis.horizontal, this._extent = 24.0]);

  double _start;
  double _end;
  Axis _axis;
  double _extent;
  double get start => _start;
  double get end => _end;
  Axis get axis => _axis;
  double get extent => _extent;
  final _mask = LayerHandle<ShaderMaskLayer>();

  @override
  bool get alwaysNeedsCompositing => _start > 0 || _end > 0;

  void update(double start, double end, {Axis axis = Axis.horizontal, double extent = 24.0}) {
    if (start == _start && end == _end && axis == _axis && extent == _extent) return;
    final composited = alwaysNeedsCompositing;
    _start = start;
    _end = end;
    _axis = axis;
    _extent = extent;
    if (composited != alwaysNeedsCompositing) markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!alwaysNeedsCompositing || size.isEmpty) {
      _mask.layer = null;
      super.paint(context, offset);
      return;
    }
    final horizontal = _axis == Axis.horizontal;
    final span = horizontal ? size.width : size.height;
    final edge = span <= 0 ? 0.0 : math.min(_extent / span, 0.5);
    _mask.layer = (_mask.layer ?? ShaderMaskLayer())
      ..shader = LinearGradient(
        begin: horizontal ? Alignment.centerLeft : Alignment.topCenter,
        end: horizontal ? Alignment.centerRight : Alignment.bottomCenter,
        colors: [
          Colors.black.withValues(alpha: 1 - _start),
          Colors.black,
          Colors.black,
          Colors.black.withValues(alpha: 1 - _end),
        ],
        stops: [0, edge, 1 - edge, 1],
      ).createShader(Offset.zero & size)
      ..maskRect = offset & size
      ..blendMode = BlendMode.dstIn;
    context.pushLayer(_mask.layer!, super.paint, offset);
  }

  @override
  void dispose() {
    _mask.layer = null;
    super.dispose();
  }
}

/// Something rolling through its place (a digit, a count) while [active]:
/// drawn a little past its top and bottom edges ([bleed] of its height), with
/// both ends faded clear, so what rolls out fades away instead of being cut at
/// the edge. Paint only: the layout is the child's. Inactive (at rest) it
/// draws the child as it is, without a layer.
class RollFade extends SingleChildRenderObjectWidget {
  const RollFade({super.key, this.active = true, super.child});

  final bool active;

  /// How far past its edges, in heights, the roll is still drawn as it fades.
  static const bleed = 0.25;

  /// How far inside its edges the fade reaches: short of where a figure's ink
  /// starts, so a character in place is not dimmed.
  static const feather = 0.1;

  @override
  RenderRollFade createRenderObject(BuildContext context) => RenderRollFade(active);

  @override
  void updateRenderObject(BuildContext context, RenderRollFade renderObject) => renderObject.active = active;
}

class RenderRollFade extends RenderProxyBox {
  RenderRollFade(this._active);

  static const _stop = (RollFade.bleed + RollFade.feather) / (1 + 2 * RollFade.bleed);
  static const _fade = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x00FFFFFF), Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
    stops: [0, _stop, 1 - _stop, 1],
  );

  bool _active;
  final _clip = LayerHandle<ClipRectLayer>();
  final _mask = LayerHandle<ShaderMaskLayer>();

  bool get active => _active;
  set active(bool value) {
    if (value == _active) return;
    _active = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _active && child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!alwaysNeedsCompositing || size.isEmpty) {
      _clip.layer = null;
      _mask.layer = null;
      super.paint(context, offset);
      return;
    }
    final pad = size.height * RollFade.bleed;
    final band = Rect.fromLTRB(0, -pad, size.width, size.height + pad);
    _clip.layer = context.pushClipRect(needsCompositing, offset, band, (context, offset) {
      final mask = _mask.layer ??= ShaderMaskLayer();
      mask
        ..shader = _fade.createShader(Offset.zero & band.size)
        ..maskRect = band.shift(offset)
        ..blendMode = BlendMode.dstIn;
      context.pushLayer(mask, super.paint, offset);
    }, oldLayer: _clip.layer);
  }

  @override
  void dispose() {
    _clip.layer = null;
    _mask.layer = null;
    super.dispose();
  }
}
