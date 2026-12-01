// The whale launch (lib/launch/whale_motion.dart has its story and timeline), painted.
//
// Everything is drawn straight onto the canvas each frame: gradients, a few paths and clips, no
// layers but a letter's fade. The one blur (the whale's shadow under the water) is a mask filter
// on a single path. The whale becoming the mark is a contour morph: both outlines sampled to the
// same points (whale_motion.dart) and blended, the fills clipped to the blend.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../launch/custom_launch.dart';
import '../../launch/whale_motion.dart';
import '../../state/app_info.dart';
import '../shell/brand_glyph.g.dart';
import '../theme/theme.dart';

typedef _W = WhaleMotion;

/// What the whale launch keeps between frames: its colours, the system's icon, and the
/// wordmark's letters laid out once, in [text]'s family (the theme's body style: what a Text
/// would inherit). [dispose] when the launch screen goes.
class WhaleScene {
  WhaleScene({required this.dark, this.icon, TextStyle? text})
    : colours = dark ? WhaleColours.dark : WhaleColours.light,
      _style = (text ?? const TextStyle()).merge(
        AppType.wordmark(size: WhaleMotion.wordmarkSize, color: dark ? LaunchColors.paper : LaunchColors.ink),
      ) {
    _letters = [for (final ch in AppInfo.name.split('')) _letter(ch, _style)..layout()];
    _sheened = List.filled(_letters.length, null);
  }

  final bool dark;

  /// The icon as the system's launch window drew it (with its plate), or null when it drew none.
  final ui.Image? icon;

  final WhaleColours colours;
  final TextStyle _style;
  late final List<TextPainter> _letters;

  /// The letters again, under the light that follows the sweep: laid out each frame it crosses.
  late final List<TextPainter?> _sheened;

  static TextPainter _letter(String ch, TextStyle style) => TextPainter(
    text: TextSpan(text: ch, style: style),
    textDirection: TextDirection.ltr,
    textScaler: TextScaler.noScaling,
  );

  /// Letter [i] with the sheen's centre [at] (from the letter's left) across it. Painted at its
  /// own origin, so the light falls in the same place however the engine places a shader on text.
  TextPainter _sheen(int i, double at) {
    final word = _style.color!;
    final light = Color.lerp(word, colours.sheen, colours.sheenMix)!;
    final style = _style.copyWith(
      foreground: Paint()
        ..shader = ui.Gradient.linear(Offset(at - 26, 0), Offset(at + 26, 0), [word, light, word], const [0, 0.5, 1]),
    );
    final letter = _sheened[i] ??= _letter(AppInfo.name[i], style);
    return letter
      ..text = TextSpan(text: AppInfo.name[i], style: style)
      ..layout();
  }

  void dispose() {
    for (final letter in [..._letters, ..._sheened]) {
      letter?.dispose();
    }
  }
}

/// The launch at [progress] (0 → 1 over [WhaleMotion.total]), the stage centred on [cover]:
/// the system's icon square on the screen.
class WhalePainter extends CustomPainter {
  WhalePainter({required this.scene, required this.cover, required this.progress}) : super(repaint: progress);

  final WhaleScene scene;
  final Rect cover;
  final Animation<double> progress;

  WhaleColours get _c => scene.colours;

  @override
  void paint(Canvas canvas, Size size) {
    final t = WhaleMotion.total.inMilliseconds * progress.value;
    // The stage at the system icon's size, smaller on a short (landscape) screen so the leap fits.
    final sc = math.min(cover.width / WhaleMotion.icon, size.height / 620);
    final view = Rect.fromLTRB(
      WhaleMotion.cx - cover.center.dx / sc,
      WhaleMotion.cy - cover.center.dy / sc,
      WhaleMotion.cx + (size.width - cover.center.dx) / sc,
      WhaleMotion.cy + (size.height - cover.center.dy) / sc,
    );
    canvas
      ..save()
      ..translate(cover.center.dx, cover.center.dy)
      ..scale(sc)
      ..translate(-WhaleMotion.cx, -WhaleMotion.cy);
    _scene(canvas, t, view, cover.width / sc);
    canvas.restore();
  }

  void _scene(Canvas canvas, double t, Rect view, double coverSide) {
    final w = WhaleMotion.waterAt(t);
    final above = _surface(t, w, view, down: false);
    final below = _surface(t, w, view, down: true);
    final line = WhaleMotion.waterline(t, w);

    _water(canvas, t, w);
    _ripple(canvas, t, _W.plop, _W.cx, 64, 820, 0.48);
    _ripple(canvas, t, _W.plop + 135, _W.cx, 40, 720, 0.28);
    _ripple(canvas, t, _W.breach, _W.leapX + 8, 56, 740, 0.5);
    _ripple(canvas, t, _W.breach + 165, _W.leapX + 8, 86, 920, 0.28);
    _foam(canvas, t, _W.plop - 8, _W.cx, 16, 14, 540, 0.55);
    _foam(canvas, t, _W.breach - 18, _W.leapX + 10, 26, 22, 800, 0.72);
    _underwater(canvas, t, below);
    _waterline(canvas, t, w, line);

    // The lockup (mark, bead, wordmark) rises and draws in at the end.
    final s = _W.settled(t);
    final lockScale = 1 - (1 - _W.lockScale) * s;
    canvas
      ..save()
      ..translate(_W.cx, _W.cy - _W.rise * s)
      ..scale(lockScale)
      ..translate(-_W.cx, -_W.cy);
    _hop(canvas, t, above, coverSide);
    _mark(canvas, t);
    _bead(canvas, t);
    _sweep(canvas, t);
    _wordmark(canvas, t, line.alpha);
    canvas.restore();

    // Over everything: the splashes, the whale in the air (and the water it sheds), the blow.
    _splash(canvas, t, _W.plop, _W.cx, _W.plopDrops);
    _splash(canvas, t, _W.breach, _W.leapX + 8, _W.breachDrops);
    _whaleInAir(canvas, t, above);
    _blow(canvas, t);
  }

  // ── The icon: the system's, with its plate, gives way to the plain mark, which hops in ──

  void _hop(Canvas canvas, double t, Path above, double coverSide) {
    if (t >= _W.hop.$2) return;
    final g = span(t, _W.gather), h = span(t, _W.hop);
    // A crouch, a stretch as it springs, a lean back and then nose down into the water.
    final gather = 0.11 * math.sin(math.pi * g) * (1 - h);
    final stretch = h > 0 ? 0.085 * math.sin(math.pi * clamp01(h / 0.42)) : 0.0;
    final dx = -5 * easeOutCubic(h);
    final dy = h < 0.36 ? -28 * _W.outCurve.transform(h / 0.36) : -28 + 148 * easeInQuad((h - 0.36) / 0.64);
    final turn = -0.075 * math.sin(math.pi * g) * (1 - h) + 0.58 * easeInQuad(h);
    final icon = scene.icon;
    final p = smooth(span(t, _W.plate));
    // The system's icon fills its square with the visible 72 of the 108 grid; the plain mark is
    // smaller. The plate fades as the mark inside it shrinks to its own size.
    final unit = icon == null ? _W.k : lerp(coverSide / _W.iconGrid, _W.k, p);
    final glyphAlpha = icon == null ? smooth(span(t, (0, 200))) : smooth(clamp01(p * 2.5));
    final pivot = Offset(_W.cx, _W.cy + 26 * unit);
    canvas.save();
    if (t > _W.plop - 120) canvas.clipPath(above);
    canvas
      ..translate(pivot.dx + dx, pivot.dy + dy)
      ..rotate(turn)
      ..scale(1 + gather * 0.65 - stretch * 0.55, 1 - gather + stretch)
      ..translate(-pivot.dx, -pivot.dy);
    _glyph(canvas, unit, glyphAlpha);
    if (icon != null && p < 1) {
      canvas.drawImageRect(
        icon,
        Rect.fromLTWH(0, 0, icon.width.toDouble(), icon.height.toDouble()),
        Rect.fromCenter(center: const Offset(_W.cx, _W.cy), width: _W.iconGrid * unit, height: _W.iconGrid * unit),
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(255, 255, 255, 1 - p),
      );
    }
    canvas.restore();
  }

  // ── The mark, crisp once the outline has become it: a breath of light, the bead's weight ──

  void _mark(Canvas canvas, double t) {
    if (t < _W.morph.$2) return;
    final land = _W.landScale(t), impact = _W.impact(t);
    final sy = 1 - 0.105 * impact, sx = 1 / sy;
    final pivot = _W.bellyPivot;
    // It dips into the cushion of its belly and springs back up.
    canvas
      ..save()
      ..translate(pivot.dx, pivot.dy + 5.5 * impact)
      ..rotate(_W.catchTilt(t))
      ..scale(land * sx, (2 - land) * sy)
      ..translate(-pivot.dx, -pivot.dy);
    _glyph(canvas, _W.k, 1, ball: false, flick: _W.flick(t));
    final glow = _W.seal(t);
    if (glow > 0.01) {
      canvas
        ..save()
        ..translate(_W.cx - 54 * _W.k, _W.cy - 54 * _W.k)
        ..scale(_W.k);
      _edge(canvas, BrandGlyph.body, glow, 1);
      canvas
        ..clipPath(BrandGlyph.body)
        ..drawRect(const Rect.fromLTWH(20, 20, 70, 70), Paint()..color = _innerGlow(glow))
        ..restore();
    }
    canvas.restore();
  }

  /// The light running round [outline] ([unit] stage px a grid cell).
  void _edge(Canvas canvas, Path outline, double glow, double unit) {
    Paint line(Color colour, double alpha, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width * unit
      ..strokeJoin = StrokeJoin.round
      ..color = colour.withValues(alpha: alpha);
    canvas
      ..drawPath(outline, line(_c.glow, 0.2 * glow, 4.2))
      ..drawPath(outline, line(_c.glowInner, 0.34 * glow, 1.4));
  }

  Color _innerGlow(double glow) => _c.glowInner.withValues(alpha: _c.glowPeak * 0.42 * glow);

  // ── The bead: flung from the spout high over the tail, landing in the mark's cradle ──

  void _bead(Canvas canvas, double t) {
    if (t < _W.bead.$1) return;
    final ball = _W.ballAt;
    final p = span(t, _W.bead);
    Offset at;
    double size, sy, turn;
    if (t < _W.bead.$2) {
      at = _W.beadAt(t);
      size = lerp(0.42, 1, easeOutCubic(p));
      final v = _W.beadVelocity(t);
      final wob = 0.065 * math.sin(t * 0.045) * (1 - p);
      // A teardrop, drawn out along its way down into the cradle.
      final approach = smooth(clamp01((p - 0.52) / 0.48));
      sy = 1 - wob + 0.13 * approach;
      turn = (math.atan2(v.dy, v.dx) - math.pi / 2) * approach;
      // A faint wake behind it.
      final wake = 1 - smooth(clamp01((p - 0.72) / 0.25));
      if (wake > 0.02) {
        for (var i = 1; i <= 5; i++) {
          final tt = t - i * 26;
          if (tt <= _W.bead.$1) continue;
          final f = 1 - i / 6;
          canvas.drawCircle(
            _W.beadAt(tt),
            2.4 * f * size,
            Paint()..color = _c.drop.withValues(alpha: 0.34 * f * f * wake),
          );
        }
      }
    } else {
      // From the arriving stretch to a squash against the whale's back, and an elastic rebound.
      final tau = (t - _W.bead.$2) / 1000;
      final v = _W.beadVelocity(_W.bead.$2);
      final squash = math.exp(-tau / 0.14) * math.sin(2 * math.pi * tau / 0.215);
      final arrive = math.exp(-tau / 0.026);
      at = ball + Offset(1.6 * _W.impact(t), 6.2 * math.exp(-tau / 0.15) * math.sin(2 * math.pi * tau / 0.255));
      size = 1;
      sy = math.max(0.70, 1 + 0.13 * arrive - 0.34 * squash);
      turn = (math.atan2(v.dy, v.dx) - math.pi / 2) * arrive - 0.18 * squash;
    }
    // A clear drop at first, then the mark's colour.
    final water = 1 - smooth(span(t, _W.beadClear));
    canvas
      ..save()
      ..translate(at.dx, at.dy);
    if (water > 0.02) {
      final r = 13 * size;
      canvas.drawCircle(
        Offset.zero,
        r,
        Paint()
          ..shader = ui.Gradient.radial(
            Offset.zero,
            r,
            [Color.fromRGBO(255, 255, 255, 0.32 * water), const Color(0x00FFFFFF)],
            [2 / r, 1],
          ),
      );
    }
    canvas
      ..rotate(turn)
      ..scale(size / sy, size * sy)
      ..translate(-ball.dx, -ball.dy);
    _glyph(canvas, _W.k, 1 - water * 0.26, body: false);
    if (water > 0) {
      canvas
        ..drawCircle(ball.translate(-3.6, -4.2), 3.2, Paint()..color = Color.fromRGBO(255, 255, 255, 0.85 * water))
        ..drawCircle(ball.translate(4.4, 4), 1.4, Paint()..color = Color.fromRGBO(255, 255, 255, 0.45 * water));
    }
    canvas.restore();
    // Motes off its rim as it lands.
    final tau = (t - _W.bead.$2) / 1000;
    if (tau > 0 && tau < 0.3) {
      for (final s in _W.catchSparks) {
        final tp = (t - _W.bead.$2 - s.delay) / 250;
        if (tp <= 0 || tp >= 1) continue;
        final d = s.from + s.reach * easeOutCubic(tp);
        final m = ball + Offset(math.cos(s.angle) * d, math.sin(s.angle) * d);
        final alpha = 0.85 * math.pow(1 - tp, 1.35).toDouble() * math.min(1.0, tp / 0.08);
        final r = s.radius * (1 - 0.4 * tp);
        canvas
          ..drawCircle(m, r, Paint()..color = _c.drop.withValues(alpha: alpha))
          ..drawCircle(
            m.translate(-0.35, -0.35),
            r * 0.35,
            Paint()..color = Color.fromRGBO(255, 255, 255, 0.85 * alpha),
          );
      }
    }
  }

  // ── The light crossing the mark once, a fainter glint trailing it ──

  void _sweep(Canvas canvas, double t) {
    final sw = span(t, _W.sweep);
    if (sw <= 0 || sw >= 1) return;
    final x = 22 + _W.sweepCurve.transform(sw) * 82 - 10;
    Paint band(double from, double to, double alpha) => Paint()
      ..shader = ui.Gradient.linear(
        Offset(from, 0),
        Offset(to, 0),
        [const Color(0x00FFFFFF), Color.fromRGBO(255, 255, 255, alpha), const Color(0x00FFFFFF)],
        const [0, 0.5, 1],
      );
    canvas
      ..save()
      ..translate(_W.cx - 54 * _W.k, _W.cy - 54 * _W.k)
      ..scale(_W.k)
      ..clipPath(_markInk)
      ..translate(x, 54)
      ..rotate(0.32)
      ..drawRect(const Rect.fromLTWH(-10, -60, 20, 120), band(-10, 10, _c.sweep))
      ..drawRect(const Rect.fromLTWH(-17, -60, 6, 120), band(-17, -11, _c.sweep * 0.45))
      ..restore();
  }

  static final _markInk = Path()
    ..addPath(BrandGlyph.body, Offset.zero)
    ..addPath(BrandGlyph.bubble, Offset.zero);

  // ── The water's surface: on the water, then rising with the lockup as the wordmark's line ──

  void _waterline(Canvas canvas, double t, WaterState w, ({double y, double half, double alpha}) line) {
    if (line.alpha <= 0 || line.half <= 0.5) return;
    final path = Path();
    var first = true;
    for (var x = _W.cx - line.half; x <= _W.cx + line.half; x += 2.5) {
      final y = _W.surfaceY(x, t, w.amp, line.y);
      first ? path.moveTo(x, y) : path.lineTo(x, y);
      first = false;
    }
    final c = _c.water.withValues(alpha: _c.waterLine * line.alpha);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = lerp(1.45, 1.05, w.narrow)
        ..strokeCap = StrokeCap.round
        ..shader = ui.Gradient.linear(
          Offset(_W.cx - line.half, 0),
          Offset(_W.cx + line.half, 0),
          [c.withValues(alpha: 0), c, c, c.withValues(alpha: 0)],
          const [0, 1 / 3, 2 / 3, 1],
        ),
    );
  }

  // ── The wordmark's letters coming up through the line, one by one ──

  void _wordmark(Canvas canvas, double t, double lineAlpha) {
    if (t < _W.letters) return;
    final letters = scene._letters;
    final total = letters.fold<double>(0, (sum, l) => sum + l.width);
    final sh = span(t, _W.sheen);
    final sheen = sh > 0 && sh < 1 ? _W.cx - total * 0.78 + _W.sweepCurve.transform(sh) * total * 1.56 : null;
    final rings = <(double, double)>[];
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(-1e4, -1e4, 1e4, _W.baseline + 5.2));
    var x = _W.cx - total / 2;
    for (var i = 0; i < letters.length; i++) {
      final letter = letters[i];
      final at = _W.letters + i * _W.letterGap;
      if (AppInfo.name[i] != ' ') {
        rings.add((x + letter.width / 2, at));
        final p = span(t, (at, at + 460));
        if (p > 0) {
          final top =
              _W.baseline +
              30 * (1 - easeOutBack(p, 2.15)) -
              letter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
          final alpha = clamp01(p * 3.2);
          if (alpha < 1) {
            canvas.saveLayer(
              Rect.fromLTWH(x - 2, top - 2, letter.width + 4, letter.height + 4),
              Paint()..color = Color.fromRGBO(0, 0, 0, alpha),
            );
          }
          if (sheen != null) {
            canvas
              ..save()
              ..translate(x, top);
            scene._sheen(i, sheen - x).paint(canvas, Offset.zero);
            canvas.restore();
          } else {
            letter.paint(canvas, Offset(x, top));
          }
          if (alpha < 1) canvas.restore();
        }
      }
      x += letter.width;
    }
    canvas.restore();
    // A small ring on the line where each letter breaks through.
    if (lineAlpha <= 0.02) return;
    for (final (rx, at) in rings) {
      final tp = (t - at) / 280;
      if (tp <= 0 || tp >= 1) continue;
      final r = 2 + 12 * easeOutCubic(tp);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(rx, _W.baseline + 5), width: 2 * r, height: 2 * r * 0.22),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = _c.water.withValues(alpha: 0.55 * math.pow(1 - tp, 1.5).toDouble() * lineAlpha),
      );
    }
  }

  // ── The mark (in the launcher's 108 grid, centred on the stage at [unit] a cell) ──

  void _glyph(Canvas canvas, double unit, double alpha, {bool body = true, bool ball = true, double flick = 0}) {
    if (alpha <= 0) return;
    final dark = scene.dark;
    Paint fill(Shader shader) => Paint()
      ..shader = shader
      ..color = Color.fromRGBO(0, 0, 0, alpha);
    canvas
      ..save()
      ..translate(_W.cx - 54 * unit, _W.cy - 54 * unit)
      ..scale(unit);
    if (body) {
      final wags = flick.abs() > 0.002;
      if (wags) {
        canvas
          ..save()
          ..clipPath(_notFin)
          ..drawPath(BrandGlyph.body, fill(dark ? BrandGlyph.tailDark : BrandGlyph.tailLight))
          ..restore()
          // A soft fillet at the joint: no hairline gap while the fin wags.
          ..drawCircle(
            WhaleMotion.finJoint.translate(0, -0.2),
            1.9,
            Paint()..color = _c.finJoint.withValues(alpha: alpha),
          );
      } else {
        canvas.drawPath(BrandGlyph.body, fill(dark ? BrandGlyph.tailDark : BrandGlyph.tailLight));
      }
      const j = WhaleMotion.finJoint;
      canvas
        ..save()
        ..translate(j.dx, j.dy)
        ..rotate(flick)
        ..translate(-j.dx, -j.dy)
        ..drawPath(BrandGlyph.fin, fill(dark ? BrandGlyph.finDark : BrandGlyph.finLight))
        ..restore()
        ..drawPath(BrandGlyph.belly, fill(dark ? BrandGlyph.bellyDark : BrandGlyph.bellyLight));
    }
    if (ball) canvas.drawPath(BrandGlyph.bubble, fill(dark ? BrandGlyph.bubbleDark : BrandGlyph.bubbleLight));
    canvas.restore();
  }

  static final _notFin = Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(const Rect.fromLTWH(0, 0, 108, 108))
    ..addPath(BrandGlyph.fin, Offset.zero);

  // ── Water ──

  /// Above ([down] false) or below the surface, across the whole visible stage.
  Path _surface(double t, WaterState w, Rect view, {required bool down}) {
    final path = Path()..moveTo(view.left - 4, down ? view.bottom : view.top);
    for (var x = view.left - 4; x <= view.right + 4; x += 3) {
      path.lineTo(x, WhaleMotion.surfaceY(x, t, w.amp));
    }
    return path
      ..lineTo(view.right + 4, down ? view.bottom : view.top)
      ..close();
  }

  /// The body of water: deepening downward from the surface, fading out to both sides, and a few
  /// faint bright ribbons just under the surface.
  void _water(Canvas canvas, double t, WaterState w) {
    final alpha = w.grow * w.fill;
    if (alpha <= 0 || w.half <= 0) return;
    final path = Path()..moveTo(_W.cx - w.half, _W.surfaceY(_W.cx - w.half, t, w.amp));
    for (var x = _W.cx - w.half + 3; x <= _W.cx + w.half; x += 3) {
      path.lineTo(x, _W.surfaceY(x, t, w.amp));
    }
    path
      ..lineTo(_W.cx + w.half, _W.waterY + 90)
      ..lineTo(_W.cx - w.half, _W.waterY + 90)
      ..close();
    canvas
      ..save()
      ..clipPath(path);
    // Fading out to both sides over the outer thirds (the shader), and downward (thin bands, each
    // as strong as its depth): 94 deep from just over the surface.
    final c = _c.water;
    final sides = ui.Gradient.linear(
      Offset(_W.cx - w.half, 0),
      Offset(_W.cx + w.half, 0),
      [c.withValues(alpha: 0), c, c, c.withValues(alpha: 0)],
      const [0, 1 / 3, 2 / 3, 1],
    );
    const top = _W.waterY - 4, depth = 94.0, bands = 32;
    for (var i = 0; i < bands; i++) {
      final v = (i + 0.5) / bands;
      final down = v < 0.5 ? lerp(1, 0.38, v * 2) : lerp(0.38, 0, v * 2 - 1);
      canvas.drawRect(
        Rect.fromLTRB(_W.cx - w.half, top + depth * i / bands, _W.cx + w.half, top + depth * (i + 1) / bands),
        Paint()
          ..isAntiAlias = false
          ..shader = sides
          ..color = Color.fromRGBO(0, 0, 0, _c.waterFill * down * alpha),
      );
    }
    for (var i = 0; i < 3; i++) {
      final y = _W.waterY + 12 + i * 13;
      final x = _W.cx + (i - 1) * 48 + math.sin(t * 0.0022 + i * 2.1) * 18;
      final half = (36 - i * 7) * (w.half / (1.32 * _W.icon));
      canvas.drawPath(
        Path()
          ..moveTo(x - half, y)
          ..quadraticBezierTo(x, y + math.sin(t * 0.004 + i) * 2.2, x + half, y),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = c.withValues(alpha: (0.11 - i * 0.025) * alpha * alpha),
      );
    }
    canvas.restore();
  }

  /// A ring spreading on the surface, thinning as it goes.
  void _ripple(Canvas canvas, double t, double at, double x, double maxR, double life, double a0) {
    final tau = (t - at) / life;
    if (tau <= 0 || tau >= 1) return;
    final r = maxR * easeOutCubic(tau);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(x, WhaleMotion.waterY), width: 2 * r, height: 2 * r * 0.18),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = lerp(1.35, 0.45, tau)
        ..color = _c.water.withValues(alpha: a0 * math.pow(1 - tau, 1.65).toDouble()),
    );
  }

  /// White water: soft puffs that swell along the surface where it broke, and melt away.
  void _foam(Canvas canvas, double t, double at, double x0, double spread, double size, double life, double a0) {
    final tau = (t - at) / life;
    if (tau <= 0 || tau >= 1) return;
    for (var i = 0; i < 6; i++) {
      final off = (i - 2.5) / 2.5;
      final local = clamp01(tau * (1 + off.abs() * 0.38));
      if (local >= 1) continue;
      final rx = size * (0.52 + 0.48 * easeOutCubic(local)) * (1 - 0.22 * off.abs());
      final alpha = a0 * math.pow(1 - local, 1.38).toDouble() * math.min(1.0, local / 0.08);
      final x = x0 + off * spread * (0.55 + 0.45 * easeOutCubic(local));
      canvas
        ..save()
        ..translate(x, WhaleMotion.waterY)
        ..scale(1, 0.44)
        ..drawCircle(Offset.zero, rx, _puff(Offset.zero, rx, alpha))
        ..restore();
    }
  }

  Paint _puff(Offset centre, double r, double alpha) => Paint()
    ..shader = ui.Gradient.radial(
      centre,
      r,
      [_c.mist.withValues(alpha: alpha), _c.mist.withValues(alpha: alpha * 0.52), _c.mist.withValues(alpha: 0)],
      const [0, 0.45, 1],
    );

  /// Under the surface: the whale's soft shadow diving and turning up toward the breach, and
  /// bubbles rising from where it passed.
  void _underwater(Canvas canvas, double t, Path below) {
    final un = span(t, _W.under);
    if (un <= 0 || un >= 1) return;
    canvas
      ..save()
      ..clipPath(below);
    // The shadow: the whale's silhouette alone, upside down along its way, blurred.
    final sh = _W.shadowAt(t);
    final phase = t * 0.0175;
    final c = _c.back;
    canvas
      ..save()
      ..translate(sh.at.dx, sh.at.dy)
      ..rotate(sh.angle)
      ..scale(0.44 * sh.scale, -0.44 * sh.scale)
      ..translate(-WhaleBody.pivot, 0)
      ..drawPath(
        _silhouette(Spine(0, 0.009, phase), 0.3 * math.sin(phase - 0.9)),
        Paint()
          ..shader = ui.Gradient.linear(const Offset(0, -36), const Offset(0, 30), c, const [0, 0.5, 1])
          ..color = Color.fromRGBO(0, 0, 0, 0.25 * math.pow(math.sin(math.pi * un), 0.85).toDouble())
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.7 / 0.44),
      )
      ..restore();
    for (final b in _W.underBubbles) {
      final p = (t - _W.under.$1 - b.delay) / b.life;
      if (p <= 0 || p >= 1) continue;
      final centre = Offset(
        b.from.dx + b.sway * math.sin(p * b.wobble + b.phase),
        b.from.dy - (b.from.dy - _W.waterY + 4) * easeOutCubic(p),
      );
      final r = b.radius * (0.75 + 0.35 * p);
      final a = math.min(1.0, p / 0.12) * (1 - p);
      canvas
        ..drawCircle(centre, r, Paint()..color = _c.water.withValues(alpha: 0.16 * a))
        ..drawCircle(
          centre,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.85
            ..color = _c.water.withValues(alpha: 0.65 * a),
        );
      if (r > 1.7) {
        canvas.drawCircle(
          centre.translate(-r * 0.32, -r * 0.32),
          r * 0.28,
          Paint()..color = Color.fromRGBO(255, 255, 255, 0.55 * a),
        );
      }
    }
    canvas.restore();
  }

  /// Body, fin, fluke and flipper as one outline (one paint: no darker overlaps).
  static Path _silhouette(Spine sp, double flap) {
    Float64List hinge(Offset at, double extra) {
      final a = sp.map(at.dx, at.dy);
      final r = sp.angle(at.dx) + extra, c = math.cos(r), s = math.sin(r);
      return Float64List.fromList([c, s, 0, 0, -s, c, 0, 0, 0, 0, 1, 0, a.dx, a.dy, 0, 1]);
    }

    return Path()
      ..addPath(WhaleBody.body.path(sp.map), Offset.zero)
      ..addPath(_dorsalTurned.path(sp.map), Offset.zero)
      ..addPath(WhaleBody.fluke, Offset.zero, matrix4: hinge(WhaleBody.flukeAt, flap))
      ..addPath(_flipperTurned, Offset.zero, matrix4: hinge(WhaleBody.flipperAt, 0));
  }

  // The dorsal nub and the flipper are drawn the other way round from the body and the fluke:
  // reversed here, so where they overlap the body the silhouette's windings add up, not cancel.
  static final _dorsalTurned = PathCommands.parse('M44 -21 L64 -22 C60 -24 59 -26 60 -29 C54 -31 49 -27 44 -21 Z');
  static final _flipperTurned = PathCommands.parse(
    'M6 -3 L-4 -6 C-12 1 -22 9 -35 19 C-39 22 -43 24 -44 27 C-45 31 -38 31 -32 28 C-14 20 -2 9 6 -3 Z',
  ).path();

  // ── Splashes ──

  /// Drops thrown up from the surface; each is gone the moment it falls back in.
  void _splash(Canvas canvas, double t, double at, double x0, List<Drop> drops) {
    const g = 1480.0;
    for (final d in drops) {
      final tau = (t - at - d.delay) / 1000;
      if (tau <= 0) continue;
      final x = x0 + d.vx * tau, y = WhaleMotion.waterY - 2 + d.vy * tau + 0.5 * g * tau * tau;
      final vy = d.vy + g * tau;
      if (vy > 0 && y > WhaleMotion.waterY - 1) continue;
      _drop(canvas, Offset(x, y), d.vx, vy, d.radius, math.min(1.0, tau / 0.028) * (1 - clamp01((tau - 0.32) / 0.26)));
    }
  }

  /// A drop in flight: a bead with a tail tapering back along its path, longer the faster it goes;
  /// a big one catches the light.
  void _drop(Canvas canvas, Offset at, double vx, double vy, double r, double alpha) {
    if (alpha <= 0) return;
    final v = math.max(math.sqrt(vx * vx + vy * vy), 1e-6);
    final len = math.min(r * 3.4, v * 0.0115);
    final paint = Paint()..color = _c.drop.withValues(alpha: alpha);
    if (len <= r * 1.15) {
      canvas.drawCircle(at, r, paint);
    } else {
      final ux = vx / v, uy = vy / v, a = math.atan2(uy, ux);
      final x = at.dx, y = at.dy;
      final path = Path()
        ..moveTo(x + uy * r, y - ux * r)
        ..arcTo(Rect.fromCircle(center: at, radius: r), a - math.pi / 2, math.pi, false)
        ..quadraticBezierTo(
          x - ux * len * 0.45 - uy * r * 0.5,
          y - uy * len * 0.45 + ux * r * 0.5,
          x - ux * len,
          y - uy * len,
        )
        ..quadraticBezierTo(
          x - ux * len * 0.45 + uy * r * 0.5,
          y - uy * len * 0.45 - ux * r * 0.5,
          x + uy * r,
          y - ux * r,
        )
        ..close();
      canvas.drawPath(path, paint);
    }
    if (r >= 1.45) {
      canvas.drawCircle(
        at.translate(-r * 0.25, -r * 0.28),
        r * 0.32,
        Paint()..color = Color.fromRGBO(255, 255, 255, 0.55 * alpha),
      );
    }
  }

  // ── The whale in the air, and as it becomes the mark ──

  void _whaleInAir(Canvas canvas, double t, Path above) {
    if (t < _W.breach - 60 || t >= _W.morph.$2) return;
    // Water streaming off it as it breaks out, falling back into the sea.
    const g = 1280.0;
    for (final d in _W.shedDrops) {
      final tau = (t - d.at) / 1000;
      if (tau <= 0 || tau > d.life || d.from.dy > _W.waterY + 4) continue;
      final y = d.from.dy + d.vy * tau + 0.5 * g * tau * tau;
      if (y > _W.waterY) continue;
      _drop(
        canvas,
        Offset(d.from.dx + d.vx * tau, y),
        d.vx,
        d.vy + g * tau,
        d.radius,
        math.min(1.0, tau / 0.03) * (1 - tau / d.life),
      );
    }
    final pose = _W.pose(t);
    final detail = 1 - smooth(span(t, _W.detailFade));
    canvas.save();
    if (pose.u < 0.4) canvas.clipPath(above);
    if (t < _W.morph.$1) {
      _whale(
        canvas,
        pose,
        detail: detail,
        dorsal: 1 - smooth(span(t, _W.dorsalHide)),
        flukeUnder: 1 - smooth(span(t, _W.flukeUnder)),
        wet: 1 - smooth(span(t, _W.wet)),
      );
    } else {
      if (t > _W.rest) {
        final land = _W.landScale(t), pivot = _W.bellyPivot;
        canvas
          ..translate(pivot.dx, pivot.dy)
          ..scale(land, 2 - land)
          ..translate(-pivot.dx, -pivot.dy);
      }
      _morph(
        canvas,
        pose,
        shape: _W.morphCurve.transform(span(t, _W.morph)),
        centre: smoother(span(t, _W.morphCentre)),
        detail: detail,
        glow: _W.seal(t),
      );
    }
    canvas.restore();
  }

  void _whale(
    Canvas canvas,
    WhalePose pose, {
    required double detail,
    required double dorsal,
    required double flukeUnder,
    required double wet,
  }) {
    final sp = pose.spine;
    final c = _c.toward(0, detail);
    void attach(Offset at, double extra, void Function() draw) {
      final a = sp.map(at.dx, at.dy);
      canvas
        ..save()
        ..translate(a.dx, a.dy)
        ..rotate(sp.angle(at.dx) + extra);
      draw();
      canvas.restore();
    }

    canvas
      ..save()
      ..translate(pose.at.dx, pose.at.dy)
      ..rotate(pose.angle)
      ..scale(pose.scale)
      ..translate(-WhaleBody.pivot, 0);
    attach(WhaleBody.flukeAt, pose.flap, () {
      canvas.drawPath(WhaleBody.fluke, _fill(_linear(0, -36, 0, 36, [c.back[0], c.back[1], c.back[0]])));
      if (flukeUnder > 0.01) {
        canvas.drawPath(WhaleBody.flukeUnder, _fill(_linear(-30, 0, -14, 0, c.under), 0.9 * flukeUnder));
      }
    });
    final back = _linear(0, -36, 0, 30, c.back);
    // The dorsal nub smooths down into the back.
    if (dorsal > 0.01) canvas.drawPath(WhaleBody.dorsal.path((x, y) => sp.map(x, lerp(-20, y, dorsal))), _fill(back));
    final body = WhaleBody.body.path(sp.map);
    canvas
      ..drawPath(body, _fill(back))
      ..save()
      ..clipPath(body)
      ..drawPath(WhaleBody.belly.path(sp.map), _fill(_linear(0, 14, 0, 34, c.belly)));
    if (detail > 0.01) {
      _markings(canvas, sp, c);
      if (wet > 0.01) {
        canvas.drawPath(WhaleBody.rim.path(sp.map), _stroke(Color.fromRGBO(255, 255, 255, 0.32 * wet), 3.2));
      }
      _knobs(canvas, sp, c);
    }
    canvas.restore();
    if (detail > 0.01) _face(canvas, sp, c);
    // The flipper folds back along the belly and is gone before the outline turns.
    if (pose.tuck < 0.99) {
      attach(WhaleBody.flipperAt, pose.row, () {
        final a = 1 - smooth(clamp01((pose.tuck - 0.35) / 0.65));
        if (pose.tuck > 0) canvas.scale(1 - smoother(pose.tuck));
        canvas
          ..drawPath(WhaleBody.flipper, _fill(_linear(0, 0, -40, 26, [c.back[1], c.back[2]]), a))
          ..drawPath(WhaleBody.flipperUnder, _fill(_linear(0, 0, -40, 26, c.under), a));
      });
    }
    canvas.restore();
  }

  /// The whale's outline turning into the mark's ([shape] of the way), its centre gliding onto the
  /// mark's ([centre] of the way): the whale's colours under the mark's, which come up through it,
  /// its markings fading inside the blend, and the light along the edge as the chord sounds.
  void _morph(
    Canvas canvas,
    WhalePose pose, {
    required double shape,
    required double centre,
    required double detail,
    required double glow,
  }) {
    final whale = [for (final (fluke, p) in _W.whaleLoop) fluke ? pose.fluke(p.dx, p.dy) : pose.point(p.dx, p.dy)];
    final wc = WhaleMotion.centre(whale), gc = _W.glyphCentre;
    final ac = Offset.lerp(wc, gc, centre)!;
    // Blended around the moving centre, so the shape opens out on the whale's own glide.
    Offset blend(Offset w, Offset g) => ac + Offset.lerp(w - wc, g - gc, shape)!;
    final points = [for (var i = 0; i < whale.length; i++) blend(whale[i], _W.glyphLoop[i])];
    final outline = Path()..addPolygon(points, true);
    final belly = Path()
      ..addPolygon([
        for (var i = 0; i < _W.whaleBelly.length; i++)
          blend(pose.point(_W.whaleBelly[i].dx, _W.whaleBelly[i].dy), _W.glyphBelly[i]),
      ], true);
    final fin = Path()..addPolygon([...points.skip(_W.finFrom), points.first], true);
    final c = _c.toward(shape * 0.5, detail);
    final markIn = smooth(shape), finIn = smooth(clamp01((shape - 0.12) / 0.88));
    final dark = scene.dark;
    final drift = ac - wc, shift = ac - gc;
    void inWhale() => canvas
      ..translate(pose.at.dx + drift.dx, pose.at.dy + drift.dy)
      ..rotate(pose.angle)
      ..scale(pose.scale)
      ..translate(-WhaleBody.pivot, 0);
    void inGrid() => canvas
      ..translate(shift.dx + _W.cx - 54 * _W.k, shift.dy + _W.cy - 54 * _W.k)
      ..scale(_W.k);

    canvas
      ..save()
      ..clipPath(outline)
      ..save();
    inWhale();
    canvas
      ..drawPaint(_fill(_linear(0, -36, 0, 30, c.back)))
      ..restore();
    if (markIn > 0.005) {
      canvas.save();
      inGrid();
      canvas
        ..drawRect(_grid, _fill(dark ? BrandGlyph.tailDark : BrandGlyph.tailLight, markIn))
        ..restore();
    }
    // The left fluke flushes with the small fin's colours.
    if (finIn > 0.005) {
      canvas
        ..save()
        ..clipPath(fin);
      inGrid();
      canvas
        ..drawRect(_grid, _fill(dark ? BrandGlyph.finDark : BrandGlyph.finLight, finIn))
        ..restore();
    }
    canvas
      ..save()
      ..clipPath(belly)
      ..save();
    inWhale();
    canvas
      ..drawPaint(_fill(_linear(0, 14, 0, 34, c.belly)))
      ..restore();
    if (markIn > 0.005) {
      canvas.save();
      inGrid();
      canvas
        ..drawPaint(_fill(dark ? BrandGlyph.bellyDark : BrandGlyph.bellyLight, markIn))
        ..restore();
    }
    canvas.restore();
    if (detail > 0.01) {
      canvas.save();
      inWhale();
      final sp = pose.spine;
      _markings(canvas, sp, c);
      _knobs(canvas, sp, c);
      _face(canvas, sp, c);
      canvas.restore();
    }
    if (glow > 0.01) canvas.drawPaint(Paint()..color = _innerGlow(glow));
    canvas.restore();
    if (glow > 0.01) _edge(canvas, outline, glow, _W.k);
  }

  static const _grid = Rect.fromLTWH(0, 0, 108, 108);

  /// The throat grooves and the pale rim along the back.
  void _markings(Canvas canvas, Spine sp, WhaleColours c) {
    for (final groove in WhaleBody.grooves) {
      canvas.drawPath(groove.path(sp.map), _stroke(c.groove, 0.9));
    }
    canvas.drawPath(WhaleBody.rim.path(sp.map), _stroke(c.rim, 4.5));
  }

  void _knobs(Canvas canvas, Spine sp, WhaleColours c) {
    for (final (x, y, r) in WhaleBody.knobs) {
      canvas.drawCircle(sp.map(x, y), r, Paint()..color = c.knob);
    }
  }

  /// The mouth, the lid, the eye and its glint, as strong as the markings.
  void _face(Canvas canvas, Spine sp, WhaleColours c) {
    canvas
      ..drawPath(WhaleBody.mouth.path(sp.map), _stroke(c.mouth, 1.5))
      ..drawPath(WhaleBody.lid.path(sp.map), _stroke(c.mouth, 1.1));
    final eye = sp.map(WhaleBody.eye.dx, WhaleBody.eye.dy);
    canvas
      ..drawCircle(eye, 3.1, Paint()..color = c.eye.withValues(alpha: c.eye.a * c.eyeAlpha))
      ..drawCircle(eye.translate(1, -1.1), 1.1, Paint()..color = Color.fromRGBO(255, 255, 255, 0.92 * c.eyeAlpha));
  }

  static Paint _fill(Shader shader, [double alpha = 1]) => Paint()
    ..shader = shader
    ..color = Color.fromRGBO(0, 0, 0, alpha);

  static Paint _stroke(Color colour, double width) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..color = colour;

  static Shader _linear(double x0, double y0, double x1, double y1, List<Color> colours) => ui.Gradient.linear(
    Offset(x0, y0),
    Offset(x1, y1),
    colours,
    [for (var i = 0; i < colours.length; i++) i / (colours.length - 1)],
  );

  // ── The blow: two plumes of mist shot up out of the blowhole, slowed by the air; fine spray ──

  void _blow(Canvas canvas, double t) {
    final since = (t - _W.spout) / 1000;
    if (since <= 0 || since >= 0.98) return;
    final b = _W.spoutAt;
    for (final puff in _W.mist) {
      final tm = (t - _W.spout - puff.delay) / 1000, life = puff.life / 1000;
      if (tm <= 0 || tm > life) continue;
      final a = b.up + puff.angle, reach = puff.speed * 0.21 * (1 - math.exp(-tm / 0.21));
      final centre = Offset(b.at.dx + math.cos(a) * reach + 10 * tm, b.at.dy + math.sin(a) * reach + 8 * tm * tm);
      final r = puff.size * (0.62 + puff.grow * math.sqrt(tm / life));
      final alpha = 0.62 * math.pow(1 - tm / life, 1.55).toDouble() * math.min(1.0, tm / 0.03);
      canvas.drawCircle(centre, r, _puff(centre, r, alpha));
    }
    for (final d in _W.spray) {
      final tm = (t - _W.spout - d.delay) / 1000;
      if (tm <= 0 || tm > 0.62) continue;
      final a = b.up + d.angle, vx = math.cos(a) * d.speed, vy = math.sin(a) * d.speed;
      _drop(
        canvas,
        Offset(b.at.dx + vx * tm, b.at.dy + vy * tm + 0.5 * 520 * tm * tm),
        vx,
        vy + 520 * tm,
        d.radius,
        0.85 * (1 - tm / 0.62),
      );
    }
  }

  @override
  bool shouldRepaint(WhalePainter old) => old.scene != scene || old.cover != cover || old.progress != progress;
}

/// The whale launch's colours, for the system's light or dark launch window.
class WhaleColours {
  const WhaleColours({
    required this.back,
    required this.belly,
    required this.under,
    required this.groove,
    required this.mouth,
    required this.eye,
    required this.rim,
    required this.knob,
    required this.markBack,
    required this.markBelly,
    required this.finJoint,
    required this.water,
    required this.waterLine,
    required this.waterFill,
    required this.drop,
    required this.mist,
    required this.sweep,
    required this.sheen,
    required this.sheenMix,
    required this.glow,
    required this.glowInner,
    required this.glowPeak,
    this.eyeAlpha = 1,
  });

  /// The whale: its back (top → flank), belly, the undersides of fluke and flipper, its markings.
  final List<Color> back;
  final List<Color> belly;
  final List<Color> under;
  final Color groove;
  final Color mouth;
  final Color eye;
  final Color rim;
  final Color knob;
  final double eyeAlpha;

  /// The mark's own tail and belly colours (brand_glyph.g.dart), which the whale's go halfway to
  /// as its outline becomes the mark's; the small fin's, where it joins the tail.
  final List<Color> markBack;
  final List<Color> markBelly;
  final Color finJoint;

  final Color water;
  final double waterLine;
  final double waterFill;
  final Color drop;
  final Color mist;
  final double sweep;

  /// The wordmark's ink under the light: [sheenMix] of the way to [sheen].
  final Color sheen;
  final double sheenMix;

  /// The light along the mark's edge (outer, inner) and inside it at its brightest.
  final Color glow;
  final Color glowInner;
  final double glowPeak;

  /// [flat] of the way to the mark's colours, the markings at [keep] (by default, as much as the
  /// colours are left).
  WhaleColours toward(double flat, [double? keep]) {
    final k = keep ?? 1 - flat;
    if (flat <= 0 && k >= 1) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, flat)!;
    Color fade(Color c) => c.withValues(alpha: c.a * k);
    return WhaleColours(
      back: [mix(back[0], markBack[0]), mix(back[1], markBack[1]), mix(back[2], markBack[1])],
      belly: [mix(belly[0], markBelly[0]), mix(belly[1], markBelly[1])],
      under: [mix(under[0], markBack[1]), mix(under[1], markBack[1])],
      groove: fade(groove),
      mouth: fade(mouth),
      rim: fade(rim),
      knob: fade(knob),
      eye: eye,
      eyeAlpha: k,
      markBack: markBack,
      markBelly: markBelly,
      finJoint: finJoint,
      water: water,
      waterLine: waterLine,
      waterFill: waterFill,
      drop: drop,
      mist: mist,
      sweep: sweep,
      sheen: sheen,
      sheenMix: sheenMix,
      glow: glow,
      glowInner: glowInner,
      glowPeak: glowPeak,
    );
  }

  static const light = WhaleColours(
    back: [Color(0xFF2F4BB5), Color(0xFF4A72D4), Color(0xFF6A97E5)],
    belly: [Color(0xFFE4E9FB), Color(0xFFC3CEF4)],
    under: [Color(0xFFC9D4F6), Color(0xFFEEF1FD)],
    groove: Color.fromRGBO(118, 136, 212, 0.55),
    mouth: Color.fromRGBO(34, 46, 112, 0.5),
    eye: Color(0xFF141C52),
    rim: Color.fromRGBO(255, 255, 255, 0.48),
    knob: Color.fromRGBO(255, 255, 255, 0.55),
    markBack: [Color(0xFF4261CD), Color(0xFF5E93E1)],
    markBelly: [Color(0xFF7B8DE0), Color(0xFF7075D2)],
    finJoint: Color(0xFF4E68CE),
    water: Color.fromRGBO(123, 141, 224, 1),
    waterLine: 0.58,
    waterFill: 0.22,
    drop: Color(0xFF6B8EE0),
    mist: Color.fromRGBO(155, 180, 242, 1),
    sweep: 0.38,
    sheen: Color(0xFF6C84D8),
    sheenMix: 0.42,
    glow: Color.fromRGBO(112, 145, 232, 1),
    glowInner: Color(0xFFFFFFFF),
    glowPeak: 0.42,
  );

  static const dark = WhaleColours(
    back: [Color(0xFF7895EE), Color(0xFFA0BBF7), Color(0xFFCFE0FC)],
    belly: [Color(0xFFF5F6FF), Color(0xFFDCE3FB)],
    under: [Color(0xFFE6ECFD), Color(0xFFFFFFFF)],
    groove: Color.fromRGBO(140, 160, 230, 0.58),
    mouth: Color.fromRGBO(30, 42, 100, 0.52),
    eye: Color(0xFF1B2560),
    rim: Color.fromRGBO(255, 255, 255, 0.58),
    knob: Color.fromRGBO(255, 255, 255, 0.62),
    markBack: [Color(0xFF8FAFFA), Color(0xFFDDEEFD)],
    markBelly: [Color(0xFFCCD8FB), Color(0xFFECEAFE)],
    finJoint: Color(0xFF8EADFB),
    water: Color.fromRGBO(166, 195, 250, 1),
    waterLine: 0.54,
    waterFill: 0.16,
    drop: Color(0xFFB9CEFA),
    mist: Color.fromRGBO(205, 220, 255, 1),
    sweep: 0.48,
    sheen: Color(0xFFFFFFFF),
    sheenMix: 0.65,
    glow: Color.fromRGBO(175, 204, 255, 1),
    glowInner: Color.fromRGBO(235, 244, 255, 1),
    glowPeak: 0.30,
  );
}
