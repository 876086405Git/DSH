// SPDX-FileCopyrightText: 2026 DeepSeek
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Local changes: one forward pass over the whole text; Flutter rendering (an
// inline mono chip per value, marks painted at the middle of the line).

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../diagnostics/secret_mask.dart';
import '../../l10n/l10n.dart';
import '../theme/theme.dart';

export '../../diagnostics/secret_mask.dart';

// ---------------------------------------------------------------------------
// 显示

/// 用户文本,可识别的凭据遮挡显示;没有凭据时就是一个 [Text]。
///
/// 每段遮挡值用等宽字体画成一个行内块,显示 / 隐藏都不挪动周围文字。
/// [interactive](已发送的消息)时值后面带一个眼睛,点一下显示 / 隐藏这一段;
/// 每次挂载都从遮挡开始,同一位置换成另一个值也重新遮挡。乐观回显(发送中、
/// 排队中)只遮挡,不带控件。
class SecretText extends StatefulWidget {
  const SecretText(this.text, {super.key, required this.style, this.interactive = false});

  final String text;
  final TextStyle style;
  final bool interactive;

  @override
  State<SecretText> createState() => _SecretTextState();
}

class _SecretTextState extends State<SecretText> {
  late List<SecretSpan> _secrets = findSecrets(widget.text);

  /// 已显示的值:起点 → 当时的原文。记原文而不是开关,同一位置换了值就
  /// 从遮挡开始。
  final _revealed = <int, String>{};

  @override
  void didUpdateWidget(SecretText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _secrets = findSecrets(widget.text);
  }

  void _toggle(int start, String raw) {
    setState(() {
      if (_revealed[start] == raw) {
        _revealed.remove(start);
      } else {
        _revealed[start] = raw;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    if (_secrets.isEmpty) return Text(text, style: widget.style);
    final interactive = widget.interactive;
    final children = <InlineSpan>[];
    var at = 0;
    for (final secret in _secrets) {
      if (secret.start > at) {
        children.add(TextSpan(text: text.substring(at, secret.start)));
      }
      final raw = text.substring(secret.start, secret.end);
      children.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: _SecretValue(
            raw: raw,
            masked: secret.masked,
            revealed: interactive && _revealed[secret.start] == raw,
            onToggle: interactive ? () => _toggle(secret.start, raw) : null,
            style: widget.style,
          ),
        ),
      );
      at = secret.end;
    }
    if (at < text.length) children.add(TextSpan(text: text.substring(at)));
    return Text.rich(TextSpan(children: children), style: widget.style);
  }
}

/// 一段遮挡值:等宽,字号是正文的 0.875,行高与正文同一个像素值;交互时
/// 最后一个字符后面跟着眼睛。
class _SecretValue extends StatelessWidget {
  const _SecretValue({
    required this.raw,
    required this.masked,
    required this.revealed,
    required this.onToggle,
    required this.style,
  });

  final String raw;
  final String masked;
  final bool revealed;
  final VoidCallback? onToggle;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final bodySize = style.fontSize ?? 16;
    final line = bodySize * (style.height ?? 1.6);
    final size = bodySize * 0.875;
    final onToggle = this.onToggle;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: _MaskedValue(
        text: revealed ? raw : masked,
        masked: !revealed,
        style: AppType.mono(size: size, color: style.color, height: line / size),
        // 图标一个字高;点按区域左右各留 3,上下占满一行。
        eye: onToggle == null ? null : Size(size + 6, line),
        child: onToggle == null ? null : _EyeButton(revealed: revealed, size: size, onTap: onToggle),
      ),
    );
  }
}

/// 眼睛:显示 / 隐藏这一段。
class _EyeButton extends StatelessWidget {
  const _EyeButton({required this.revealed, required this.size, required this.onTap});

  final bool revealed;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Semantics(
      container: true,
      button: true,
      label: revealed ? l10n.activitySecretHide : l10n.activitySecretShow,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: CustomPaint(
            size: Size.square(size),
            painter: _EyePainter(color, crossed: revealed),
          ),
        ),
      ),
    );
  }
}

class _EyePainter extends CustomPainter {
  _EyePainter(this.color, {required this.crossed});

  final Color color;

  /// 显示中:划掉的眼睛,去掉瞳孔,小字号下才分得清。
  final bool crossed;

  // viewBox 0 0 16 16,官方的 EYE_CONTOUR / EYE_PATH / EYE_OFF_PATH。
  static final _contour = Path()
    ..moveTo(1.5, 8)
    ..cubicTo(2.9, 5.25, 5.25, 3.5, 8, 3.5)
    ..cubicTo(10.75, 3.5, 13.1, 5.25, 14.5, 8)
    ..cubicTo(13.1, 10.75, 10.75, 12.5, 8, 12.5)
    ..cubicTo(5.25, 12.5, 2.9, 10.75, 1.5, 8)
    ..close();

  static final _eye = Path()
    ..addPath(_contour, Offset.zero)
    ..moveTo(10, 8)
    ..cubicTo(10, 9.1, 9.1, 10, 8, 10)
    ..cubicTo(6.9, 10, 6, 9.1, 6, 8)
    ..cubicTo(6, 6.9, 6.9, 6, 8, 6)
    ..cubicTo(9.1, 6, 10, 6.9, 10, 8)
    ..close();

  static final _eyeOff = Path()
    ..addPath(_contour, Offset.zero)
    ..moveTo(2.5, 2.5)
    ..lineTo(13.5, 13.5);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 16, size.height / 16);
    canvas.drawPath(
      crossed ? _eyeOff : _eye,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_EyePainter old) => old.color != color || old.crossed != crossed;
}

/// 遮挡值的文字,[child](眼睛)排在最后一个字符后面,跟着换行走。
///
/// `*` 照常排版(换行、宽度、读屏都和字符一致),但不画字体自带的星号(它
/// 贴着大写字母顶部),而是在每格画官方的六角标记,垂直居中。不读
/// [MediaQuery] 的字号缩放:[WidgetSpan] 已经把整块按外层字号缩放过。
class _MaskedValue extends SingleChildRenderObjectWidget {
  const _MaskedValue({required this.text, required this.masked, required this.style, this.eye, super.child})
    : assert((eye == null) == (child == null));

  final String text;
  final bool masked;
  final TextStyle style;

  /// [child] 占的格子;null = 没有眼睛。
  final Size? eye;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMaskedValue(text: text, masked: masked, style: style, eye: eye, textDirection: Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, _RenderMaskedValue render) {
    render
      ..textDirection = Directionality.of(context)
      ..update(text: text, masked: masked, style: style, eye: eye);
  }
}

class _RenderMaskedValue extends RenderBox with RenderObjectWithChildMixin<RenderBox> {
  _RenderMaskedValue({
    required this.text,
    required this.masked,
    required this.style,
    required this.eye,
    required TextDirection textDirection,
  }) : _painter = TextPainter(textDirection: textDirection) {
    _sync();
  }

  String text;
  bool masked;
  TextStyle style;
  Size? eye;
  final TextPainter _painter;

  /// `*` 连续段的位置,画标记用。
  List<TextRange> _runs = const [];

  set textDirection(TextDirection value) {
    if (_painter.textDirection == value) return;
    _painter.textDirection = value;
    markNeedsLayout();
  }

  void update({required String text, required bool masked, required TextStyle style, required Size? eye}) {
    if (text == this.text && masked == this.masked && style == this.style && eye == this.eye) {
      return;
    }
    this.text = text;
    this.masked = masked;
    this.style = style;
    this.eye = eye;
    _sync();
    markNeedsLayout();
    markNeedsSemanticsUpdate();
  }

  void _sync() {
    final runs = <TextRange>[];
    if (masked) {
      var start = -1;
      for (var i = 0; i <= text.length; i++) {
        final star = i < text.length && text.codeUnitAt(i) == 0x2A;
        if (star && start < 0) start = i;
        if (!star && start >= 0) {
          runs.add(TextRange(start: start, end: i));
          start = -1;
        }
      }
    }
    _runs = runs;
    // 星号本身透明:保留它的排版,标记另外画。
    final hidden = style.copyWith(color: const Color(0x00000000));
    final children = <InlineSpan>[];
    var at = 0;
    for (final run in runs) {
      if (run.start > at) {
        children.add(TextSpan(text: text.substring(at, run.start)));
      }
      children.add(TextSpan(text: run.textInside(text), style: hidden));
      at = run.end;
    }
    if (at < text.length) children.add(TextSpan(text: text.substring(at)));
    final eye = this.eye;
    if (eye != null) {
      // 占位与一行等高、按文字中线对齐:正好填满这一行,不撑高。
      children.add(const WidgetSpan(alignment: PlaceholderAlignment.middle, child: SizedBox.shrink()));
    }
    _painter.text = TextSpan(style: style, children: children);
    if (eye != null) {
      _painter.setPlaceholderDimensions([PlaceholderDimensions(size: eye, alignment: PlaceholderAlignment.middle)]);
    }
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! BoxParentData) child.parentData = BoxParentData();
  }

  @override
  void dispose() {
    _painter.dispose();
    super.dispose();
  }

  void _layoutText(double maxWidth) => _painter.layout(maxWidth: maxWidth.isFinite ? maxWidth : double.infinity);

  @override
  double computeMinIntrinsicWidth(double height) {
    _layoutText(double.infinity);
    return _painter.minIntrinsicWidth;
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    _layoutText(double.infinity);
    return _painter.maxIntrinsicWidth;
  }

  @override
  double computeMinIntrinsicHeight(double width) {
    _layoutText(width);
    return _painter.height;
  }

  @override
  double computeMaxIntrinsicHeight(double width) => computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    _layoutText(constraints.maxWidth);
    return constraints.constrain(_painter.size);
  }

  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline baseline) {
    _layoutText(constraints.maxWidth);
    return _painter.computeDistanceToActualBaseline(baseline);
  }

  @override
  void performLayout() {
    _layoutText(constraints.maxWidth);
    size = constraints.constrain(_painter.size);
    final child = this.child;
    final eye = this.eye;
    if (child != null && eye != null) {
      child.layout(BoxConstraints.tight(eye));
      final box = _painter.inlinePlaceholderBoxes!.single;
      (child.parentData! as BoxParentData).offset = Offset(box.left, box.top);
    }
    _layoutMarks();
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    _layoutText(constraints.maxWidth);
    return _painter.computeDistanceToActualBaseline(baseline);
  }

  /// 标记中心在基线以上多高(em):小写字母的中部,和官方相同。
  static const _markLift = 0.25;

  /// 所有标记,相对本框左上角;每次排版后重算,绘制时只画这一条路径。
  Path _marks = Path();
  double _markStroke = 0;

  /// 官方 SVG 标记:视图框 12×20,`M6 5.6v8.8 M2.19 7.8l7.62 4.4
  /// M2.19 12.2l7.62-4.4`,线宽 1.5;一格(一个字符宽)是 12 个单位。
  void _layoutMarks() {
    final marks = Path();
    if (_runs.isNotEmpty) {
      final em = style.fontSize ?? 14;
      final lines = _painter.computeLineMetrics();
      for (final run in _runs) {
        final boxes = _painter.getBoxesForSelection(TextSelection(baseOffset: run.start, extentOffset: run.end));
        // 等宽字体:每个 `*` 一格,格宽 = 总宽 / 个数。
        var width = 0.0;
        for (final box in boxes) {
          width += box.right - box.left;
        }
        final cell = width / (run.end - run.start);
        if (cell <= 0) continue;
        final u = cell / 12;
        _markStroke = 1.5 * u;
        for (final box in boxes) {
          final middle = (box.top + box.bottom) / 2;
          final line = lines.firstWhere((l) => middle <= l.baseline + l.descent, orElse: () => lines.last);
          final cy = line.baseline - em * _markLift;
          final count = ((box.right - box.left) / cell).round();
          for (var i = 0; i < count; i++) {
            final cx = box.left + (i + 0.5) * cell;
            marks
              ..moveTo(cx, cy - 4.4 * u)
              ..lineTo(cx, cy + 4.4 * u)
              ..moveTo(cx - 3.81 * u, cy - 2.2 * u)
              ..lineTo(cx + 3.81 * u, cy + 2.2 * u)
              ..moveTo(cx - 3.81 * u, cy + 2.2 * u)
              ..lineTo(cx + 3.81 * u, cy - 2.2 * u);
          }
        }
      }
    }
    _marks = marks;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _layoutText(constraints.maxWidth);
    final canvas = context.canvas;
    _painter.paint(canvas, offset);
    if (_runs.isNotEmpty) {
      canvas
        ..save()
        ..translate(offset.dx, offset.dy)
        ..drawPath(
          _marks,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = _markStroke
            ..color = style.color ?? const Color(0xFF000000)
            ..isAntiAlias = true,
        )
        ..restore();
    }
    final child = this.child;
    if (child != null) {
      context.paintChild(child, offset + (child.parentData! as BoxParentData).offset);
    }
  }

  @override
  bool hitTestSelf(Offset position) => false;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    final offset = (child.parentData! as BoxParentData).offset;
    return result.addWithPaintOffset(
      offset: offset,
      position: position,
      hitTest: (result, transformed) => child.hitTest(result, position: transformed),
    );
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..explicitChildNodes = true
      ..label = text
      ..textDirection = _painter.textDirection;
  }
}
