// The porch's own small drawings: the five things she can take on a visit,
// and the postage marks on a postcard. One hairline weight, the theme's ink,
// nothing filled, so they sit with the app's Phosphor glyphs.

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../../companion/social/social_models.dart';

/// A [VisitGift] drawn on a 24-unit grid with a 1.5-unit line.
class GiftGlyph extends StatelessWidget {
  const GiftGlyph(this.gift, {super.key, this.size = 24, required this.color});

  final VisitGift gift;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _GiftPainter(gift, color));
}

class _GiftPainter extends CustomPainter {
  _GiftPainter(this.gift, this.color);

  final VisitGift gift;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final path in _paths(gift)) {
      canvas.drawPath(path, line);
    }
  }

  static List<Path> _paths(VisitGift gift) => switch (gift) {
    VisitGift.tea => [
      // Cup, handle, saucer, two wisps of steam.
      Path()
        ..moveTo(4.5, 10)
        ..lineTo(15.5, 10)
        ..lineTo(15.5, 13.5)
        ..cubicTo(15.5, 16.5, 13, 19, 10, 19)
        ..cubicTo(7, 19, 4.5, 16.5, 4.5, 13.5)
        ..close(),
      Path()
        ..moveTo(15.5, 11.5)
        ..lineTo(16.8, 11.5)
        ..cubicTo(18.3, 11.5, 19.5, 12.6, 19.5, 14)
        ..cubicTo(19.5, 15.4, 18.3, 16.5, 16.8, 16.5)
        ..lineTo(15, 16.5),
      Path()
        ..moveTo(3.5, 21.25)
        ..lineTo(16.5, 21.25),
      _wisp(8, 7.25),
      _wisp(11.5, 7.25),
    ],
    VisitGift.pebble => [
      // A smooth stone with a wet sheen, under three drops.
      Path()
        ..moveTo(4.75, 15.75)
        ..cubicTo(4.75, 11.5, 8.25, 9, 12.5, 9)
        ..cubicTo(16.75, 9, 19.5, 11.25, 19.5, 14.5)
        ..cubicTo(19.5, 17.75, 16.75, 19.5, 13, 19.5)
        ..lineTo(8.75, 19.5)
        ..cubicTo(6.4, 19.5, 4.75, 18, 4.75, 15.75)
        ..close(),
      Path()
        ..moveTo(9, 13.25)
        ..cubicTo(10, 12.4, 11.4, 12, 12.75, 12),
      for (final (x, y) in const [(7.0, 3.5), (12.0, 2.5), (17.0, 3.75)])
        Path()
          ..moveTo(x, y)
          ..lineTo(x - 0.6, y + 2),
    ],
    VisitGift.bookmark => [
      // A ribbon bookmark with a pressed leaf on it.
      Path()
        ..moveTo(7, 3.5)
        ..lineTo(17, 3.5)
        ..lineTo(17, 20.5)
        ..lineTo(12, 17)
        ..lineTo(7, 20.5)
        ..close(),
      Path()
        ..moveTo(12, 13.5)
        ..lineTo(12, 8),
      Path()
        ..moveTo(12, 8.25)
        ..cubicTo(14.25, 8.5, 14.75, 10.5, 12, 11.75)
        ..cubicTo(9.25, 10.5, 9.75, 8.5, 12, 8.25),
    ],
    VisitGift.shell => [
      // A scallop: fan, ribs, hinge, and one small glint.
      Path()
        ..moveTo(12, 18)
        ..cubicTo(6.75, 18, 3.25, 14.75, 3.75, 10.75)
        ..cubicTo(4.25, 7.25, 7.75, 5, 12, 5)
        ..cubicTo(16.25, 5, 19.75, 7.25, 20.25, 10.75)
        ..cubicTo(20.75, 14.75, 17.25, 18, 12, 18)
        ..close(),
      for (final (x, y) in const [(6.25, 8.25), (9.25, 5.75), (12.0, 5.0), (14.75, 5.75), (17.75, 8.25)])
        Path()
          ..moveTo(12, 18)
          ..lineTo(x, y),
      Path()
        ..moveTo(9.75, 18)
        ..lineTo(9.25, 20.5)
        ..lineTo(14.75, 20.5)
        ..lineTo(14.25, 18),
      Path()
        ..moveTo(20.5, 1.75)
        ..lineTo(20.5, 4.25)
        ..moveTo(19.25, 3)
        ..lineTo(21.75, 3),
    ],
    VisitGift.none => [
      // Two footprints wandering off: empty-handed, just strolling.
      ..._foot(7.75, 9.5),
      ..._foot(15.75, 6.25),
    ],
  };

  static Path _wisp(double x, double bottom) => Path()
    ..moveTo(x, bottom)
    ..cubicTo(x, bottom - 1.1, x + 1, bottom - 1.4, x + 1, bottom - 2.5)
    ..cubicTo(x + 1, bottom - 3.5, x, bottom - 3.9, x, bottom - 4.9);

  static List<Path> _foot(double cx, double top) => [
    Path()..addOval(Rect.fromLTWH(cx - 2.25, top, 4.5, 6.5)),
    Path()..addOval(Rect.fromLTWH(cx - 1.6, top + 8, 3.2, 3.6)),
  ];

  @override
  bool shouldRepaint(_GiftPainter old) => old.gift != gift || old.color != color;
}

/// A perforated postage stamp outline: [child] sits inside the frame.
class PostageStamp extends StatelessWidget {
  const PostageStamp({super.key, required this.ink, required this.child, this.paper, this.tilt = 0});

  final Color ink;

  /// Fills the stamp so it reads as laid on top of whatever is under it.
  final Color? paper;

  /// Radians; a stamp is never stuck on quite straight.
  final double tilt;
  final Widget child;

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: tilt,
    child: CustomPaint(
      painter: _StampPainter(ink, paper),
      child: Padding(padding: const EdgeInsets.all(_StampPainter.edge + 5), child: child),
    ),
  );
}

class _StampPainter extends CustomPainter {
  _StampPainter(this.ink, this.paper);

  final Color ink;
  final Color? paper;

  /// Depth of the perforated margin.
  static const edge = 4.0;
  static const _hole = 1.6;

  @override
  void paint(Canvas canvas, Size size) {
    final outer = Offset.zero & size;
    final perforated = Path()..addRect(outer);
    final holes = Path();
    void row(Offset from, Offset to) {
      final length = (to - from).distance;
      final count = math.max(2, (length / (_hole * 3.2)).round());
      for (var i = 0; i <= count; i++) {
        holes.addOval(Rect.fromCircle(center: Offset.lerp(from, to, i / count)!, radius: _hole));
      }
    }

    row(outer.topLeft, outer.topRight);
    row(outer.bottomLeft, outer.bottomRight);
    row(outer.topLeft, outer.bottomLeft);
    row(outer.topRight, outer.bottomRight);
    final sheet = Path.combine(PathOperation.difference, perforated, holes);
    if (paper case final paper?) canvas.drawPath(sheet, Paint()..color = paper);
    final line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75;
    canvas.drawPath(sheet, line);
    canvas.drawRect(outer.deflate(edge + 1.5), line);
  }

  @override
  bool shouldRepaint(_StampPainter old) => old.ink != ink || old.paper != paper;
}

/// The round cancellation mark with its wavy lines, as a post office leaves
/// it across a stamp. [label] runs along the ring's top, [center] in the middle.
class Postmark extends StatelessWidget {
  const Postmark({super.key, required this.ink, required this.center, required this.label, this.size = 64});

  final Color ink;
  final String center;
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(size * 1.9, size),
    painter: _PostmarkPainter(ink, center, label, DefaultTextStyle.of(context).style),
  );
}

class _PostmarkPainter extends CustomPainter {
  _PostmarkPainter(this.ink, this.center, this.label, this.base);

  final Color ink;
  final String center;
  final String label;
  final TextStyle base;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.height / 2;
    final c = Offset(size.width - r, r);
    final line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9;
    canvas.drawCircle(c, r - 0.5, line);
    canvas.drawCircle(c, r * 0.62, line..strokeWidth = 0.6);
    // Wavy cancellation lines off to the left of the ring.
    line.strokeWidth = 0.9;
    for (var i = -1; i <= 1; i++) {
      final y = c.dy + i * r * 0.36;
      final wave = Path()..moveTo(0, y);
      const steps = 4;
      final span = (size.width - r * 2 - 4) / steps;
      for (var s = 0; s < steps; s++) {
        final x0 = s * span;
        wave.quadraticBezierTo(x0 + span / 4, y - 2.2, x0 + span / 2, y);
        wave.quadraticBezierTo(x0 + span * 3 / 4, y + 2.2, x0 + span, y);
      }
      canvas.drawPath(wave, line);
    }
    // The date in the middle.
    final mid = TextPainter(
      text: TextSpan(
        text: center,
        style: base.copyWith(color: ink, fontSize: r * 0.3, height: 1),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: r * 1.2);
    mid.paint(canvas, c - Offset(mid.width / 2, mid.height / 2));
    // The town along the ring, letter by letter.
    final style = base.copyWith(color: ink, fontSize: r * 0.2, height: 1, letterSpacing: 0);
    final glyphs = [
      for (final ch in label.characters)
        TextPainter(
          text: TextSpan(text: ch, style: style),
          textDirection: TextDirection.ltr,
        )..layout(),
    ];
    final radius = r * 0.81;
    final total = glyphs.fold<double>(0, (sum, g) => sum + g.width + r * 0.05);
    var angle = -math.pi / 2 - total / radius / 2;
    for (final g in glyphs) {
      final half = (g.width + r * 0.05) / 2 / radius;
      angle += half;
      canvas.save();
      canvas.translate(c.dx + radius * math.cos(angle), c.dy + radius * math.sin(angle));
      canvas.rotate(angle + math.pi / 2);
      g.paint(canvas, Offset(-g.width / 2, -g.height / 2));
      canvas.restore();
      angle += half;
    }
  }

  @override
  bool shouldRepaint(_PostmarkPainter old) =>
      old.ink != ink || old.center != center || old.label != label || old.base != base;
}
