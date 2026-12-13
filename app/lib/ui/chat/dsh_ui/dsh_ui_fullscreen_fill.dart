// The height a full-screen chart or plot draws at: whatever the page leaves
// once what goes round the drawing (key, unit, axis names, caption, hint) is
// laid out, or, where that leaves too little (a phone on its side, large
// text, a long caption), a least height and the page scrolls.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// Builds a piece with [builder], given the drawing's height, so that all
/// it builds fills the height this is given: what goes round the drawing is
/// measured after a layout and taken off. Where that would leave the drawing
/// under [least], it gets [least] and the page scrolls. Two corrections at a
/// size at most, so a piece that keeps a size of its own cannot make it hunt.
class DshUiFullscreenFill extends StatefulWidget {
  const DshUiFullscreenFill({super.key, required this.builder, this.least = 160});

  final Widget Function(double height) builder;
  final double least;

  @override
  State<DshUiFullscreenFill> createState() => _DshUiFullscreenFillState();
}

class _DshUiFullscreenFillState extends State<DshUiFullscreenFill> {
  double _around = 0;
  double _asked = 0;
  int _corrections = 0;
  Size? _box;

  /// The piece runs past the page (say it grew again once the corrections
  /// had run out): the page scrolls rather than clip it.
  bool _over = false;

  void _measured(Size size) {
    if (!mounted) return;
    final box = _box;
    final over = box != null && size.height > box.height + 0.5;
    if (over != _over) setState(() => _over = over);
    if (_corrections >= 2) return;
    final around = size.height - _asked;
    if ((around - _around).abs() <= 0.5) return;
    setState(() {
      _corrections++;
      _around = math.max(0, around);
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        if (box.biggest != _box) {
          _box = box.biggest;
          _corrections = 0;
        }
        final room = box.maxHeight - _around;
        final fits = room >= widget.least;
        final height = _asked = fits ? room : widget.least;
        // One tree either way, so the piece keeps its state when the page
        // turns. Fitting, nothing scrolls: until measured it may run over by
        // what goes round the drawing, clipped (not an overflow) and
        // corrected before the page has faded in; scrolled back to the top
        // if it was scrolled before. (No scroll bar: its fade would run on
        // every page that fits.)
        return SingleChildScrollView(
          physics: fits && !_over ? const NeverScrollableScrollPhysics(parent: ClampingScrollPhysics()) : null,
          child: _Measured(onSize: _measured, child: widget.builder(height)),
        );
      },
    );
  }
}

class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onSize, super.child});

  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasured(onSize);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured renderObject) => renderObject.onSize = onSize;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onSize);

  ValueChanged<Size> onSize;
  Size? _reported;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _reported) return;
    final measured = _reported = size;
    SchedulerBinding.instance.addPostFrameCallback((_) => onSize(measured));
  }
}
