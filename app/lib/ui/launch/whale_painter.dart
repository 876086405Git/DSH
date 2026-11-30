// The whale launch (lib/launch/whale_motion.dart has its story and timeline), painted.
//
// Everything is drawn straight onto the canvas each frame: gradients, a few paths, no layers but
// a letter's fade. The one blur (the shadow under the water) is a mask filter on a single path.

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
/// wordmark's letters laid out once. [dispose] when the launch screen goes.
class WhaleScene {
  WhaleScene({required this.dark, this.icon})
    : colours = dark ? WhaleColours.dark : WhaleColours.light,
      _letters = [
        for (final ch in AppInfo.name.split(''))
          TextPainter(
            text: TextSpan(
              text: ch,
              style: AppType.wordmark(
                size: WhaleMotion.wordmarkSize,
                color: dark ? LaunchColors.paper : LaunchColors.ink,
              ),
            ),
            textDirection: TextDirection.ltr,
            textScaler: TextScaler.noScaling,
          )..layout(),
      ];

  final bool dark;

  /// The icon as the system's launch window drew it (with its plate), or null when it drew none.
  final ui.Image? icon;

  final WhaleColours colours;
  final List<TextPainter> _letters;

  void dispose() {
    for (final letter in _letters) {
      letter.dispose();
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

    _water(canvas, t, w);
    _ripple(canvas, t, _W.plop, _W.cx, 60, 800, 0.45);
    _ripple(canvas, t, _W.plop + 140, _W.cx, 38, 700, 0.25);
    _ripple(canvas, t, _W.breach, _W.leapStart.dx + 8, 50, 700, 0.45);
    _ripple(canvas, t, _W.breach + 170, _W.leapStart.dx + 8, 80, 900, 0.25);
    _foam(canvas, t, _W.plop - 10, _W.cx, 14, 13, 520, 0.5);
    _foam(canvas, t, _W.breach - 20, _W.leapStart.dx + 10, 22, 20, 760, 0.65);
    _underwater(canvas, t, below);

    // The lockup (mark, bead, waterline, wordmark) rises and draws in at the end.
    final s = _W.settleCurve.transform(span(t, _W.settle));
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
    _waterline(canvas, t, w);
    _wordmark(canvas, t);
    canvas.restore();

    // Over everything: the splashes, the whale in the air, the blow.
    _splash(canvas, t, _W.plop, _W.cx, _W.plopDrops);
    _splash(canvas, t, _W.breach, _W.leapStart.dx + 8, _W.breachDrops);
    _whaleInAir(canvas, t, above);
    _blow(canvas, t);
  }

  // ── The icon: the system's, with its plate, gives way to the plain mark, which hops in ──

  void _hop(Canvas canvas, double t, Path above, double coverSide) {
    if (t >= _W.hop.$2) return;
    final g = span(t, _W.gather), h = span(t, _W.hop);
    final squash = 0.08 * math.sin(math.pi * g) * (1 - h);
    final dy = h < 0.35 ? -22 * _W.outCurve.transform(h / 0.35) : -22 + 140 * easeInQuad((h - 0.35) / 0.65);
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
      ..translate(pivot.dx, pivot.dy + dy)
      ..rotate(0.32 * easeInQuad(h))
      ..scale(1 + squash * 0.6, 1 - squash)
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

  // ── The mark, as the curled whale becomes it: a breath of light, a soft landing ──

  void _mark(Canvas canvas, double t) {
    final become = span(t, _W.become);
    if (become <= 0) return;
    final tauLand = (t - _W.land) / 1000;
    final land = tauLand > 0 ? spring(tauLand, -0.05, 0.12, 0.24) : 1 + 0.06 * (1 - become);
    final at = _W.markAt;
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..scale(land, 2 - land)
      ..translate(-at.dx, -at.dy);
    // Solid underneath almost at once; the whale dissolves on top of it.
    _glyph(canvas, _W.k, smooth(clamp01(become / 0.35)), ball: false, flick: _flick(t));
    canvas.restore();
    final gl = math.sin(math.pi * clamp01((t - _W.become.$1 + 40) / (_W.become.$2 - _W.become.$1 + 140)));
    if (gl > 0.01) {
      canvas.drawCircle(
        at,
        70,
        Paint()
          ..shader = ui.Gradient.radial(at, 70, [
            _c.glow.withValues(alpha: _c.glowPeak * gl),
            _c.glow.withValues(alpha: 0),
          ]),
      );
    }
  }

  /// The small fin flicking as the bead lands against it.
  static double _flick(double t) {
    final tau = (t - WhaleMotion.bead.$2) / 1000;
    return tau > 0 ? -0.3 * math.exp(-tau / 0.16) * math.sin(2 * math.pi * tau / 0.3) : 0;
  }

  // ── The bead: flung from the spout, floating over, coming to rest against the mark ──

  void _bead(Canvas canvas, double t) {
    if (t < _W.bead.$1) return;
    Offset at;
    double size, sx, sy;
    if (t < _W.bead.$2) {
      final p = span(t, _W.bead);
      at = _W.beadAt(t);
      size = lerp(0.3, 1, easeOutCubic(p));
      final wob = 0.09 * math.sin(t * 0.045) * (1 - p);
      sx = 1 + wob;
      sy = 1 - wob;
    } else {
      at = _W.ballAt;
      size = 1;
      sy = spring((t - _W.bead.$2) / 1000, 0.18, 0.08, 0.17);
      sx = 2 - sy;
    }
    // A clear drop at first, then the mark's colour.
    final water = 1 - smooth(span(t, (_W.bead.$1 + 200, _W.bead.$2 - 100)));
    final ball = _W.ballAt;
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..scale(size * sx, size * sy)
      ..translate(-ball.dx, -ball.dy);
    _glyph(canvas, _W.k, 1 - water * 0.55, body: false);
    if (water > 0) {
      canvas.drawCircle(ball.translate(-3.5, -4), 3, Paint()..color = Color.fromRGBO(255, 255, 255, 0.7 * water));
    }
    canvas.restore();
  }

  // ── The light crossing the mark once ──

  void _sweep(Canvas canvas, double t) {
    final sw = span(t, _W.sweep);
    if (sw <= 0 || sw >= 1) return;
    final x = 26 + _W.sweepCurve.transform(sw) * 74 - 9;
    const white = Color(0xFFFFFFFF);
    canvas
      ..save()
      ..translate(_W.cx - 54 * _W.k, _W.cy - 54 * _W.k)
      ..scale(_W.k)
      ..clipPath(_markInk)
      ..translate(x, 54)
      ..rotate(0.32)
      ..drawRect(
        const Rect.fromLTWH(-9, -60, 18, 120),
        Paint()
          ..shader = ui.Gradient.linear(
            const Offset(-9, 0),
            const Offset(9, 0),
            [white.withValues(alpha: 0), white.withValues(alpha: _c.sweep), white.withValues(alpha: 0)],
            const [0, 0.5, 1],
          ),
      )
      ..restore();
  }

  static final _markInk = Path()
    ..addPath(BrandGlyph.body, Offset.zero)
    ..addPath(BrandGlyph.bubble, Offset.zero);

  // ── The water's surface closing into a thin line that rises into place: the wordmark's ──

  void _waterline(Canvas canvas, double t, WaterState w) {
    final alpha = w.grow * (1 - span(t, _W.lineOut));
    if (alpha <= 0) return;
    final y0 = lerp(_W.waterY, _W.baseline + 5, smooth(span(t, (_W.waterNarrow.$1 + 150, _W.settle.$2))));
    final path = Path();
    var first = true;
    for (var x = _W.cx - w.half; x <= _W.cx + w.half; x += 3) {
      final y = _W.surfaceY(x, t, w.amp, y0);
      first ? path.moveTo(x, y) : path.lineTo(x, y);
      first = false;
    }
    final line = _c.water.withValues(alpha: _c.waterLine * alpha);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = lerp(1.4, 1.1, w.narrow)
        ..shader = ui.Gradient.linear(
          Offset(_W.cx - w.half, 0),
          Offset(_W.cx + w.half, 0),
          [line.withValues(alpha: 0), line, line, line.withValues(alpha: 0)],
          const [0, 1 / 3, 2 / 3, 1],
        ),
    );
  }

  // ── The wordmark's letters coming up through the line, one by one ──

  void _wordmark(Canvas canvas, double t) {
    if (t < _W.letters) return;
    final letters = scene._letters;
    final total = letters.fold<double>(0, (sum, l) => sum + l.width);
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(-1e4, -1e4, 1e4, _W.baseline + 5.5));
    var x = _W.cx - total / 2;
    for (var i = 0; i < letters.length; i++) {
      final letter = letters[i];
      final at = _W.letters + i * _W.letterGap;
      final p = span(t, (at, at + 460));
      if (p > 0 && AppInfo.name[i] != ' ') {
        final top =
            _W.baseline +
            30 * (1 - easeOutBack(p, 2.2)) -
            letter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
        final alpha = clamp01(p * 3);
        if (alpha < 1) {
          canvas.saveLayer(
            Rect.fromLTWH(x - 2, top - 2, letter.width + 4, letter.height + 4),
            Paint()..color = Color.fromRGBO(0, 0, 0, alpha),
          );
        }
        letter.paint(canvas, Offset(x, top));
        if (alpha < 1) canvas.restore();
      }
      x += letter.width;
    }
    canvas.restore();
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
      if (flick != 0) {
        canvas
          ..save()
          ..clipPath(_notFin)
          ..drawPath(BrandGlyph.body, fill(dark ? BrandGlyph.tailDark : BrandGlyph.tailLight))
          ..restore();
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

  /// The body of water: brightest at the surface in the middle, fading down and to both sides.
  void _water(Canvas canvas, double t, WaterState w) {
    final alpha = w.grow * (1 - w.narrow);
    if (alpha <= 0 || w.half <= 0) return;
    final path = Path()..moveTo(_W.cx - w.half, _W.surfaceY(_W.cx - w.half, t, w.amp));
    for (var x = _W.cx - w.half + 3; x <= _W.cx + w.half; x += 3) {
      path.lineTo(x, _W.surfaceY(x, t, w.amp));
    }
    path
      ..lineTo(_W.cx + w.half, _W.waterY + 86)
      ..lineTo(_W.cx - w.half, _W.waterY + 86)
      ..close();
    const centre = Offset(_W.cx, _W.waterY - 4);
    final depth = 90 / w.half;
    final fill = _c.water.withValues(alpha: _c.waterFill * alpha);
    canvas.drawPath(
      path,
      Paint()
        ..shader = ui.Gradient.radial(
          centre,
          w.half,
          [fill, fill.withValues(alpha: fill.a * 0.55), fill.withValues(alpha: 0)],
          const [0, 0.45, 1],
          TileMode.clamp,
          // An ellipse: as wide as the water, 90 deep.
          Float64List.fromList([1, 0, 0, 0, 0, depth, 0, 0, 0, 0, 1, 0, 0, centre.dy * (1 - depth), 0, 1]),
        ),
    );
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
        ..strokeWidth = lerp(1.3, 0.5, tau)
        ..color = _c.water.withValues(alpha: a0 * math.pow(1 - tau, 1.6).toDouble()),
    );
  }

  /// White water: soft puffs that swell along the surface where it broke, and melt away.
  void _foam(Canvas canvas, double t, double at, double x0, double spread, double size, double life, double a0) {
    final tau = (t - at) / life;
    if (tau <= 0 || tau >= 1) return;
    for (var i = 0; i < 5; i++) {
      final off = (i - 2) / 2;
      final local = clamp01(tau * (1 + off.abs() * 0.4));
      if (local >= 1) continue;
      final rx = size * (0.55 + 0.45 * easeOutCubic(local)) * (1 - 0.25 * off.abs());
      final alpha = a0 * math.pow(1 - local, 1.4).toDouble() * math.min(1.0, local / 0.08);
      final x = x0 + off * spread * (0.6 + 0.4 * easeOutCubic(local));
      canvas
        ..save()
        ..translate(x, WhaleMotion.waterY)
        ..scale(1, 0.42)
        ..drawCircle(Offset.zero, rx, _puff(Offset.zero, rx, alpha))
        ..restore();
    }
  }

  Paint _puff(Offset centre, double r, double alpha) => Paint()
    ..shader = ui.Gradient.radial(
      centre,
      r,
      [_c.mist.withValues(alpha: alpha), _c.mist.withValues(alpha: alpha * 0.55), _c.mist.withValues(alpha: 0)],
      const [0, 0.45, 1],
    );

  /// Under the surface: bubbles rising, and the whale's soft shadow gliding left.
  void _underwater(Canvas canvas, double t, Path below) {
    final un = span(t, _W.under);
    if (un <= 0 || un >= 1) return;
    canvas
      ..save()
      ..clipPath(below);
    const bubbles = [(0, -6.0), (1, 5.0), (2, -2.0), (3, -30.0), (4, -56.0)];
    for (final (i, dx) in bubbles) {
      final p = clamp01((t - _W.under.$1 - i * 90) / 340);
      if (p <= 0 || p >= 1) continue;
      final centre = Offset(_W.cx + dx + 4 * math.sin(p * 9), _W.waterY + 46 - 44 * p);
      final r = 1.5 + (i % 3) * 0.7 + p * 0.6;
      canvas
        ..drawCircle(centre, r, Paint()..color = _c.water.withValues(alpha: 0.12 * (1 - p)))
        ..drawCircle(
          centre,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.8
            ..color = _c.water.withValues(alpha: 0.6 * (1 - p)),
        );
    }
    // The shadow: the whale's silhouette alone, upside down, blurred.
    final x = lerp(_W.cx + 10, _W.leapStart.dx - 6, _W.outCurve.transform(un));
    final sp = Spine(0, 0.009, t * 0.016);
    canvas
      ..translate(x, _W.waterY + 30)
      ..rotate(math.pi + 0.08)
      ..scale(0.44, -0.44)
      ..translate(-WhaleBody.pivot, 0)
      ..drawPath(
        _silhouette(sp, 0.3 * math.sin(t * 0.02)),
        Paint()
          ..color = _c.back[1].withValues(alpha: 0.22 * math.sin(math.pi * un))
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.6),
      )
      ..restore();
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
      ..addPath(WhaleBody.dorsal.path(sp.map), Offset.zero)
      ..addPath(WhaleBody.fluke, Offset.zero, matrix4: hinge(WhaleBody.flukeAt, flap))
      ..addPath(WhaleBody.flipper, Offset.zero, matrix4: hinge(WhaleBody.flipperAt, 0));
  }

  // ── Splashes ──

  /// Drops thrown up from the surface; each is gone the moment it falls back in.
  void _splash(Canvas canvas, double t, double at, double x0, List<Drop> drops) {
    const g = 1500.0;
    for (final d in drops) {
      final tau = (t - at - d.delay) / 1000;
      if (tau <= 0) continue;
      final x = x0 + d.vx * tau, y = WhaleMotion.waterY - 2 + d.vy * tau + 0.5 * g * tau * tau;
      final vy = d.vy + g * tau;
      if (vy > 0 && y > WhaleMotion.waterY - 1) continue;
      _drop(canvas, Offset(x, y), d.vx, vy, d.radius, math.min(1.0, tau / 0.03) * (1 - clamp01((tau - 0.3) / 0.25)));
    }
  }

  /// A drop in flight: a bead with a tail tapering back along its path, longer the faster it goes.
  void _drop(Canvas canvas, Offset at, double vx, double vy, double r, double alpha) {
    if (alpha <= 0) return;
    final v = math.max(math.sqrt(vx * vx + vy * vy), 1e-6);
    final len = math.min(r * 3.2, v * 0.011);
    final paint = Paint()..color = _c.drop.withValues(alpha: alpha);
    if (len <= r * 1.2) {
      canvas.drawCircle(at, r, paint);
      return;
    }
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

  // ── The whale in the air ──

  void _whaleInAir(Canvas canvas, double t, Path above) {
    if (t < _W.breach - 60 || t >= _W.become.$2) return;
    final pose = _W.pose(t);
    // Water streaming off it just after it breaks the surface.
    for (final (i, along) in const [(0, 30.0), (1, 60.0), (2, 95.0)]) {
      final at = _W.breach + 90 + i * 60, tau = (t - at) / 1000;
      if (tau <= 0 || tau > 0.5) continue;
      final from = _W.pose(at).point(along, 18);
      final y = from.dy + 0.5 * 1400 * tau * tau;
      if (y > _W.waterY) continue;
      _drop(canvas, Offset(from.dx, y), 0, 1400 * tau, 1.4, 1 - tau / 0.5);
    }
    canvas.save();
    if (pose.u < 0.4) canvas.clipPath(above);
    _whale(canvas, pose, alpha: 1 - smooth(span(t, _W.become)), tuck: pose.curl, flat: smooth(span(t, _W.flat)));
    canvas.restore();
  }

  void _whale(Canvas canvas, WhalePose pose, {required double alpha, double tuck = 0, double flat = 0}) {
    if (alpha <= 0) return;
    final sp = pose.spine;
    final c = _c.toward(flat);
    Paint fill(Shader shader, [double a = 1]) => Paint()
      ..shader = shader
      ..color = Color.fromRGBO(0, 0, 0, alpha * a);
    Paint stroke(Color colour, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..color = colour.withValues(alpha: colour.a * alpha);
    Shader linear(double x0, double y0, double x1, double y1, List<Color> colours) => ui.Gradient.linear(
      Offset(x0, y0),
      Offset(x1, y1),
      colours,
      [for (var i = 0; i < colours.length; i++) i / (colours.length - 1)],
    );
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
      canvas
        ..drawPath(WhaleBody.fluke, fill(linear(0, -36, 0, 36, [c.back[0], c.back[1], c.back[0]])))
        ..drawPath(WhaleBody.flukeUnder, fill(linear(-30, 0, -14, 0, c.under), 0.9));
    });
    final back = linear(0, -36, 0, 30, c.back);
    final body = WhaleBody.body.path(sp.map);
    canvas
      ..drawPath(WhaleBody.dorsal.path(sp.map), fill(back))
      ..drawPath(body, fill(back))
      ..save()
      ..clipPath(body)
      ..drawPath(WhaleBody.belly.path(sp.map), fill(linear(0, 14, 0, 34, c.belly)));
    for (final groove in WhaleBody.grooves) {
      canvas.drawPath(groove.path(sp.map), stroke(c.groove, 0.9));
    }
    canvas.drawPath(WhaleBody.rim.path(sp.map), stroke(c.rim, 4.5));
    for (final (x, y, r) in WhaleBody.knobs) {
      canvas.drawCircle(sp.map(x, y), r, Paint()..color = c.knob.withValues(alpha: c.knob.a * alpha));
    }
    canvas
      ..restore()
      ..drawPath(WhaleBody.mouth.path(sp.map), stroke(c.mouth, 1.5))
      ..drawPath(WhaleBody.lid.path(sp.map), stroke(c.mouth, 1.1));
    final eye = sp.map(WhaleBody.eye.dx, WhaleBody.eye.dy);
    final eyeAlpha = alpha * c.eyeAlpha;
    canvas
      ..drawCircle(eye, 3.1, Paint()..color = c.eye.withValues(alpha: eyeAlpha))
      ..drawCircle(eye.translate(1, -1.1), 1.1, Paint()..color = Color.fromRGBO(255, 255, 255, 0.92 * eyeAlpha));
    attach(WhaleBody.flipperAt, pose.row, () {
      if (tuck > 0) canvas.scale(1 - 0.7 * tuck);
      canvas
        ..drawPath(WhaleBody.flipper, fill(linear(0, 0, -40, 26, [c.back[1], c.back[2]])))
        ..drawPath(WhaleBody.flipperUnder, fill(linear(0, 0, -40, 26, c.under)));
    });
    canvas.restore();
  }

  // ── The blow: mist shot up out of the blowhole, slowed by the air; a few fine droplets ──

  void _blow(Canvas canvas, double t) {
    final since = (t - _W.spout) / 1000;
    if (since <= 0 || since >= 0.95) return;
    final b = _W.pose(_W.spout).blowhole();
    for (final puff in _W.mist) {
      final tm = (t - _W.spout - puff.delay) / 1000, life = puff.life / 1000;
      if (tm <= 0 || tm > life) continue;
      final a = b.up + puff.angle, reach = puff.speed * 0.2 * (1 - math.exp(-tm / 0.2));
      final centre = Offset(b.at.dx + math.cos(a) * reach + 10 * tm, b.at.dy + math.sin(a) * reach + 8 * tm * tm);
      final r = puff.size * (0.6 + puff.grow * math.sqrt(tm / life));
      final alpha = 0.6 * math.pow(1 - tm / life, 1.6).toDouble() * math.min(1.0, tm / 0.03);
      canvas.drawCircle(centre, r, _puff(centre, r, alpha));
    }
    for (final d in _W.spray) {
      final tm = (t - _W.spout - d.delay) / 1000;
      if (tm <= 0 || tm > 0.6) continue;
      final a = b.up + d.angle, vx = math.cos(a) * d.speed, vy = math.sin(a) * d.speed;
      _drop(
        canvas,
        Offset(b.at.dx + vx * tm, b.at.dy + vy * tm + 0.5 * 520 * tm * tm),
        vx,
        vy + 520 * tm,
        d.radius,
        0.8 * (1 - tm / 0.6),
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
    required this.water,
    required this.waterLine,
    required this.waterFill,
    required this.drop,
    required this.mist,
    required this.sweep,
    required this.glow,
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

  /// The mark's own tail and belly colours (brand_glyph.g.dart), which the whale takes on as it
  /// curls into the mark's pose.
  final List<Color> markBack;
  final List<Color> markBelly;

  final Color water;
  final double waterLine;
  final double waterFill;
  final Color drop;
  final Color mist;
  final double sweep;
  final Color glow;
  final double glowPeak;

  /// [flat] of the way to the mark: the markings fade and it takes the mark's flat colours, so the
  /// hand-over is a change of light, not a double image.
  WhaleColours toward(double flat) {
    if (flat <= 0) return this;
    final keep = 1 - flat;
    Color mix(Color a, Color b) => Color.lerp(a, b, flat)!;
    Color fade(Color c) => c.withValues(alpha: c.a * keep);
    return WhaleColours(
      back: [mix(back[0], markBack[0]), mix(back[1], markBack[1]), mix(back[2], markBack[1])],
      belly: [mix(belly[0], markBelly[0]), mix(belly[1], markBelly[1])],
      under: [mix(under[0], markBack[1]), mix(under[1], markBack[1])],
      groove: fade(groove),
      mouth: fade(mouth),
      rim: fade(rim),
      knob: fade(knob),
      eye: eye,
      eyeAlpha: keep,
      markBack: markBack,
      markBelly: markBelly,
      water: water,
      waterLine: waterLine,
      waterFill: waterFill,
      drop: drop,
      mist: mist,
      sweep: sweep,
      glow: glow,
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
    rim: Color.fromRGBO(255, 255, 255, 0.45),
    knob: Color.fromRGBO(255, 255, 255, 0.55),
    markBack: [Color(0xFF4261CD), Color(0xFF5E93E1)],
    markBelly: [Color(0xFF7B8DE0), Color(0xFF7075D2)],
    water: Color.fromRGBO(123, 141, 224, 1),
    waterLine: 0.55,
    waterFill: 0.2,
    drop: Color(0xFF6F91E0),
    mist: Color.fromRGBO(160, 182, 240, 1),
    sweep: 0.26,
    glow: Color(0xFFFFFFFF),
    glowPeak: 0.5,
  );

  static const dark = WhaleColours(
    back: [Color(0xFF7895EE), Color(0xFFA0BBF7), Color(0xFFCFE0FC)],
    belly: [Color(0xFFF5F6FF), Color(0xFFDCE3FB)],
    under: [Color(0xFFE6ECFD), Color(0xFFFFFFFF)],
    groove: Color.fromRGBO(140, 160, 230, 0.6),
    mouth: Color.fromRGBO(30, 42, 100, 0.55),
    eye: Color(0xFF1B2560),
    rim: Color.fromRGBO(255, 255, 255, 0.55),
    knob: Color.fromRGBO(255, 255, 255, 0.6),
    markBack: [Color(0xFF8FAFFA), Color(0xFFDDEEFD)],
    markBelly: [Color(0xFFCCD8FB), Color(0xFFECEAFE)],
    water: Color.fromRGBO(166, 195, 250, 1),
    waterLine: 0.5,
    waterFill: 0.15,
    drop: Color(0xFFB7CCFA),
    mist: Color.fromRGBO(200, 216, 252, 1),
    sweep: 0.34,
    glow: Color.fromRGBO(210, 224, 255, 1),
    glowPeak: 0.26,
  );
}
