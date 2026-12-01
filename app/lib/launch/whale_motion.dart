// 默认启动画面：小鲸鱼跳进图标（第五版）。这里是时间线和运动，画在 lib/ui/launch/whale_painter.dart。
//
// 舞台是一部 390 × 844 的竖屏手机，系统的启动图标 160 × 160 在正中（195, 422）。整个舞台按系统
// 图标的大小等比缩放、以它为中心摆到屏幕上，所以这里的数都是舞台上的逻辑像素；图形用启动图标的
// 108 网格（BrandGlyph），落定时一格 = 160 / 108。
//
//   0–220      系统画的圆图标：圆底淡出、退开，露出没有底板的鲸尾图形（系统没画图标时它直接淡入）
//   0–520      它蹲一下、拉长弹起，扑通落进下面铺开的水里（430）
//   540–990    水下的鲸影先往下潜、再抬头冲向左边，沿路冒一串气泡
//   1000       座头鲸从左边跃出：一圈水沫，身上、鳍上、尾巴上的水一路往下甩
//   1380       到最高点喷两股水雾，甩出一颗水珠
//   1440–1560  过了最高点胸鳍顺着肚子收起、背鳍抹平；1540–1860 花纹褪掉
//   1460–1980  往下落时慢慢蜷成图形的姿势；1560–2050 轮廓一点点变成图形的轮廓，2050 落定
//   1935–2170  一圈柔光沿着轮廓亮一下（和弦响起），落定后轻轻一弹
//   1420–2250  水珠高高飞过来、拖着一点微光，落进怀里成了小球：鲸身一沉、小鳍甩一下接住，溅起几点水
//   2100–2460  水体收拢；2400–2950 水面那道线随图形一起上移、缩到 0.8，成了字标的水线
//   2800…      「DSH Go」一个字母一个字母从水线里冒出来，水线上泛开一圈小涟漪
//   3300–4020  两道光扫过图形，字标也跟着亮一下；3350–3700 水线淡去
//   4300       结束
//
// 声音和触感（lib/feel/）跟着这条时间线：落水、破水、落定、小球。系统要求减少动画时没有这段，
// 只有静止的图标（launch_overlay.dart）。

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Path;

import 'package:flutter/animation.dart';

abstract final class WhaleMotion {
  static const total = Duration(milliseconds: 4300);

  // The stage.
  static const cx = 195.0;
  static const cy = 422.0;

  /// The system's launch icon square on the stage.
  static const icon = 160.0;

  /// The mark's grid unit at rest (before the lockup's 0.8).
  static const k = icon / 108;

  /// The visible 72 of the launcher's 108 grid fill the system's icon square.
  static const iconGrid = 72.0;

  static const waterY = cy + 66;

  // The timeline, ms.
  static const plate = (0.0, 220.0);
  static const gather = (0.0, 145.0);
  static const hop = (145.0, 520.0);
  static const plop = 430.0;
  static const water = (60.0, 380.0);
  static const under = (540.0, 990.0);
  static const breach = 1000.0;
  static const spout = 1380.0;

  /// The water still on its back catches the light, until just after the blow.
  static const wet = (breach + 120, spout + 160);

  /// Past the top: the flipper folds along the belly, the dorsal nub smooths into the back, the
  /// fluke's pale underside goes, and the markings dissolve.
  static const tuck = (1440.0, 1560.0);
  static const dorsalHide = (1450.0, 1555.0);
  static const flukeUnder = (1470.0, 1560.0);
  static const detailFade = (1540.0, 1860.0);

  /// On the way down it curls into the mark's pose while its outline becomes the mark's; the
  /// outline's centre closes on the mark's only at the end, when the glide has all but arrived.
  static const curl = (1460.0, 1980.0);
  static const morph = (1560.0, 2050.0);
  static const morphCentre = (1780.0, 2050.0);
  static const land = 2050.0;

  /// The warm chord: a breath of light along the outline; the mark's soft settle from [rest].
  static const become = (1935.0, 2170.0);
  static const rest = 1950.0;

  /// The bead's flight, landing in the mark's cradle; a clear drop until just after.
  static const bead = (1420.0, 2250.0);
  static const beadClear = (1660.0, 2470.0);

  static const waterNarrow = (2100.0, 2460.0);
  static const waterFade = (2100.0, 2440.0);
  static const settle = (2400.0, 2950.0);
  static const letters = 2800.0;
  static const letterGap = 85.0;
  static const lineOut = (3350.0, 3700.0);
  static const sweep = (3300.0, 4020.0);

  /// The wordmark's sheen, following the light across the mark.
  static const sheen = (3520.0, 4080.0);

  /// The wordmark: AppType.wordmark at this size, on the stage.
  static const wordmarkSize = 26.0;

  /// How far the lockup (mark and wordmark) rises as it settles, and how small it ends.
  static const rise = (24 + wordmarkSize * 1.2) / 2;
  static const lockScale = 0.8;

  /// Where the stage's grid point ([gx], [gy]) is with the mark at grid unit [unit].
  static Offset grid(double gx, double gy, [double unit = k]) => Offset(cx + (gx - 54) * unit, cy + (gy - 54) * unit);

  /// The mark's centre of weight, its bubble, and the joint its small fin turns on (grid).
  static final markAt = grid(53.57, 57.73);
  static final ballAt = grid(72.14, 50.37);
  static const finJoint = Offset(40.4, 44.0);

  /// The low belly the landed mark dips and springs on.
  static final bellyPivot = grid(53.6, 76.0);

  /// The wordmark's baseline in the lockup's own frame (before it rises and scales).
  static const baseline = cy + (80 - 54) * k + 30 + 24;

  // The leap: a cubic from the breach to the mark, the nose curving into the cradle.
  static const leapX = cx - 0.82 * icon;
  static const leapStart = Offset(leapX, waterY + 46);
  static final _leap = [
    leapStart,
    const Offset(cx - 0.62 * icon, cy - 1.75 * icon),
    const Offset(cx + 0.12 * icon, cy - 1.55 * icon),
    Offset(markAt.dx + 2, markAt.dy - 4),
  ];

  // The curled whale in the mark's pose: a C, belly outward; tail up, head low right.
  static const curlBend = -0.025;
  static const curlAngle = 0.50;
  static const curlScale = 0.57;
  static const curlOffset = Offset(-14, 12);

  static const settleCurve = Cubic(0.4, 0, 0.2, 1);
  static const morphCurve = Cubic(0.35, 0.05, 0.65, 0.95);
  static const outCurve = Cubic(0.2, 0, 0, 1);
  static const underCurve = Cubic(0.24, 0.08, 0.32, 1);
  static const sweepCurve = Cubic(0.42, 0, 0.56, 1);

  /// The whale at [t] ms: where, which way, how big, how curled.
  static WhalePose pose(double t) {
    final u = clamp01((t - breach + 60) / (land - breach + 60));
    // Quick off the water, cresting at the blow, then a glide that slows to nothing at the mark.
    final e = 1 - math.pow(1 - u, 1.55).toDouble();
    final at = _cubic(_leap, e);
    final dir = _cubicDir(_leap, e);
    final c = smoother(span(t, curl));
    final tk = smooth(span(t, tuck));
    return WhalePose(
      u: u,
      at: at + curlOffset * c,
      dir: dir,
      angle: lerpAngle(math.atan2(dir.dy, dir.dx), curlAngle, c),
      scale: lerp(0.5, curlScale, smooth(span(t, (curl.$1 - 180, curl.$2)))),
      spine: Spine(curlBend * c + 0.0024 * (1 - c) * math.sin(math.pi * u), 0.006 * (1 - c), t * 0.014),
      curl: c,
      tuck: tk,
      flap: 0.3 * math.sin(t * 0.022) * (1 - 0.5 * u) * (1 - c) - 0.44 * c,
      // The flipper sweeps as it swims, then folds back flush along the belly.
      row: lerp(-0.10 + 0.24 * math.sin(t * 0.012 + 1), 0.38, tk),
    );
  }

  /// The blowhole at the top of the leap, where the blow comes from.
  static final spoutAt = pose(spout).blowhole();

  /// The bead flung from the spout: a high arc clearing the curling tail, landing on [ballAt].
  static Offset beadAt(double t) {
    final from = _beadFrom;
    final tau = (t - bead.$1) / 1000;
    return Offset(from.x + from.vx * tau, from.y + from.vy * tau + 0.5 * _beadG * tau * tau);
  }

  /// The bead's velocity at [t] (px/s).
  static Offset beadVelocity(double t) {
    final from = _beadFrom;
    return Offset(from.vx, from.vy + _beadG * (t - bead.$1) / 1000);
  }

  static const _beadG = 480.0;
  static final _beadFrom = () {
    final p = pose(bead.$1);
    final b = p.blowhole();
    final dur = (bead.$2 - bead.$1) / 1000;
    return (
      x: b.at.dx,
      y: b.at.dy,
      vx: (ballAt.dx - b.at.dx) / dur,
      vy: (ballAt.dy - b.at.dy - 0.5 * _beadG * dur * dur) / dur,
    );
  }();

  // ── The mark landing, and the bead landing in it ──

  /// The mark's soft breath of a settle: its width (its height the other way) at [t].
  static double landScale(double t) {
    final tau = (t - rest) / 1000;
    return tau > 0 ? spring(tau, -0.026, 0.16, 0.30) : 1;
  }

  /// The bead's weight in the mark's cradle: the body dips and springs back (0 at rest).
  static double impact(double t) {
    final tau = (t - bead.$2) / 1000;
    return tau > 0 ? math.exp(-tau / 0.165) * math.sin(2 * math.pi * tau / 0.27) : 0;
  }

  /// The mark leaning with that weight, and its small fin flicking as it catches the bead.
  static double catchTilt(double t) {
    final tau = (t - bead.$2) / 1000;
    return tau > 0 ? 0.075 * math.exp(-tau / 0.175) * math.sin(2 * math.pi * tau / 0.29) : 0;
  }

  static double flick(double t) {
    final tau = (t - bead.$2) / 1000;
    return tau > 0 ? -0.44 * math.exp(-tau / 0.19) * math.sin(2 * math.pi * tau / 0.28) : 0;
  }

  /// The light along the outline as it becomes the mark, 0 → 1 → 0.
  static double seal(double t) {
    final p = span(t, become);
    return p > 0 && p < 1 ? math.pow(math.sin(math.pi * p), 1.3).toDouble() : 0;
  }

  // ── The water ──

  /// The water at [t]: how far it has spread and closed, how much it moves.
  static WaterState waterAt(double t) {
    final grow = easeOutCubic(span(t, water));
    final narrow = smoother(span(t, waterNarrow));
    return WaterState(
      grow: grow,
      narrow: narrow,
      half: lerp(1.32 * icon * grow, 54, narrow),
      amp: 1.9 * (1 - narrow),
      // The body of water is gone just before its surface line lifts.
      fill: 1 - smooth(span(t, waterFade)),
    );
  }

  /// The surface's height at [x], [t]: two slow waves, and a lift where something broke through.
  /// The lifts are the water's own: a line raised off it ([y0] elsewhere) has none.
  static double surfaceY(double x, double t, double amp, [double y0 = waterY]) {
    var y = y0 + amp * math.sin(x * 0.045 - t * 0.0042) + amp * 0.48 * math.sin(x * 0.11 + t * 0.003);
    if ((y0 - waterY).abs() < 0.5) {
      for (final (lx, at, h) in _lifts) {
        y -= h * math.exp(-math.pow((x - lx) / 28, 2)) * math.exp(-math.pow((t - at) / 135, 2));
      }
    }
    return y;
  }

  static const _lifts = [(cx, plop, -6.5), (leapX + 6, breach + 25, 9.5)];

  /// How far the lockup has risen and closed in, 0 → 1.
  static double settled(double t) => settleCurve.transform(span(t, settle));

  /// The surface line on the stage: on the water until the lockup lifts, then rising with it to
  /// sit under the wordmark, and as wide as the lockup's line by then; how strongly it shows.
  static ({double y, double half, double alpha}) waterline(double t, WaterState w) {
    final s = settled(t);
    final scale = 1 - (1 - lockScale) * s;
    final target = (baseline + 5 - cy) * scale + (cy - rise * s);
    return (
      y: lerp(waterY, target, s),
      half: lerp(w.half, 54 * scale, s),
      alpha: w.grow * (1 - smooth(span(t, lineOut))),
    );
  }

  /// The whale's shadow under the water at [t]: down, then up and left toward the breach,
  /// smaller in the deep.
  static ({Offset at, double angle, double scale}) shadowAt(double t) {
    final u = underCurve.transform(span(t, under));
    final dir = _cubicDir(underPath, u);
    return (
      at: _cubic(underPath, u),
      angle: math.atan2(dir.dy, dir.dx),
      scale: lerp(0.92, 1.06, u) - 0.06 * math.sin(math.pi * u),
    );
  }

  static const underPath = [
    Offset(cx + 6, waterY + 18),
    Offset(cx - 28, waterY + 48),
    Offset(leapX + 40, waterY + 52),
    Offset(leapX - 4, waterY + 26),
  ];

  // ── Particles, from fixed seeds: the same splash every launch ──

  static final plopDrops = _fan(3, 12, 1.55, 145, 295);
  static final breachDrops = [for (final d in _fan(7, 16, 1.35, 240, 450, -math.pi / 2 + 0.12)) d.shift(55)];

  /// Water shed off its body, flipper and flukes as it breaks out: each leaves the whale where it
  /// was a moment after the breach, carried a little along the leap.
  static final shedDrops = () {
    final r = _Rng(19);
    return [
      for (var i = 0; i < 14; i++)
        () {
          final at = breach + 25 + i * 24 + r() * 14;
          final along = -18 + (i % 5) * 28 + (r() - 0.5) * 14;
          final across = 12 + r() * 14;
          final radius = 0.95 + r() * 1.25;
          final vx = (r() - 0.35) * 55;
          final vy = (r() - 0.5) * 35;
          final life = 0.42 + r() * 0.2;
          final q = pose(at);
          return ShedDrop(
            at: at,
            from: q.point(along, across),
            vx: q.dir.dx * 0.16 + vx,
            vy: q.dir.dy * 0.12 + vy,
            radius: radius,
            life: life,
          );
        }(),
    ];
  }();

  /// Bubbles rising from points along the shadow's path.
  static final underBubbles = () {
    final r = _Rng(43);
    return [
      for (var i = 0; i < 11; i++)
        () {
          final u = 0.04 + (i / 11) * 0.84 + (r() - 0.5) * 0.04;
          return Bubble(
            from: _cubic(underPath, u),
            delay: i * 42 + r() * 24,
            life: 320 + r() * 140,
            radius: 1.3 + r() * 1.8,
            wobble: 7 + r() * 4,
            sway: 2.5 + r() * 3,
            phase: r() * 2 * math.pi,
          );
        }(),
    ];
  }();

  /// The blow: two plumes, one either side, and a puff up the middle.
  static final mist = () {
    final r = _Rng(31);
    return [
      for (var i = 0; i < 13; i++)
        () {
          final side = i == 0 ? 0 : (i.isEven ? 1 : -1);
          return Puff(
            angle: side * (0.14 + r() * 0.24) + (r() - 0.5) * 0.14,
            speed: 85 + (i / 12) * 105 + r() * 28,
            size: 2.3 + r() * 1.8,
            grow: 1.7 + r() * 1.3,
            life: 400 + r() * 170,
            delay: i * 6 + r() * 12,
          );
        }(),
    ];
  }();
  static final spray = () {
    final r = _Rng(57);
    return [
      for (var i = 0; i < 10; i++)
        Spray(angle: (r() - 0.5) * 0.85, speed: 135 + r() * 105, radius: 0.75 + r() * 0.75, delay: r() * 38),
    ];
  }();

  /// A few motes thrown off the bead's rim as it lands in the cradle.
  static const catchSparks = [
    Spark(angle: -2.25, from: 13, reach: 14, radius: 1.75, delay: 0),
    Spark(angle: -1.35, from: 13, reach: 16, radius: 1.55, delay: 14),
    Spark(angle: -0.52, from: 13, reach: 14, radius: 1.65, delay: 8),
    Spark(angle: 0.32, from: 13, reach: 12, radius: 1.35, delay: 20),
  ];

  // ── The morph: the whale's outline and the mark's, sampled to the same points ──
  //
  // Six stretches between the same landmarks on both, clockwise on screen: the tail's notch, the
  // upper fluke's tip, the waist behind the head, the snout, the waist under the tail, the left
  // fluke's tip. Each stretch has as many points on the whale as on the mark.

  static const _stretches = [20, 22, 40, 44, 20, 18];

  /// Where the left fluke's stretches begin on the outline: they become the mark's small fin.
  static final finFrom = _stretches.take(4).fold(0, (a, b) => a + b);

  /// The mark's outline on the stage.
  static final glyphLoop = [
    for (final (i, d) in const [
      'M41.533 42.237C44.542 35.225 52.318 30.559 59.471 28.765C60.371 28.538 62.707 28.015 63.555 28.015'
          'C64.422 28.015 64.421 28.514 64.421 29.29',
      'M64.421 29.29C64.421 31.68 63.303 34.553 62.143 36.621C55.998 47.579 48.019 44.056 43.838 46.999',
      'M43.838 46.999C43.15 47.483 42.766 48.054 42.766 48.912C42.766 50.39 43.965 52.011 44.897 53.082'
          'C45.928 54.267 47.16 55.238 48.469 56.094C55.176 60.483 63.472 60.609 71.206 61.347'
          'C74.082 61.621 79.534 62.636 79.534 66.422',
      'M79.534 66.422C79.534 68.215 78.222 70.141 77.075 71.438C71.344 77.92 61.895 80.004 53.58 80.004'
          'C44.713 80.004 35.314 77.576 31.142 68.924C30.012 66.582 29.365 64.181 29.365 61.571'
          'C29.365 55.356 33.535 50.83 37.86 46.956C38.345 46.522 38.831 46.123 39.305 45.676',
      'M39.305 45.676C38.855 45.728 38.235 45.778 37.786 45.778C33.274 45.778 29.511 43.364 27.53 39.337'
          'C27.273 38.812 26.75 37.645 26.75 37.084',
      'M26.75 37.084C26.75 36.858 26.762 36.709 26.938 36.537C27.598 35.893 30.489 35.739 31.449 35.739'
          'C34.863 35.739 39.247 36.73 40.913 40.064C41.275 40.789 41.476 41.422 41.533 42.237',
    ].indexed)
      for (final p in PathCommands.parse(d).sample(_stretches[i])) grid(p.dx, p.dy),
  ];
  static final glyphCentre = centre(glyphLoop);

  /// The whale's outline in its own coordinates: true for a point on the fluke (hinged), false
  /// for one on the body (bent along the spine).
  static final whaleLoop = [
    for (final (i, (fluke, d)) in const [
      (true, 'M-14 1 C-18 -2 -21 -5 -24 -9 C-29 -16 -31 -24 -31 -31'),
      (true, 'M-31 -31 C-32 -36 -27 -37 -24 -33 C-15 -21 -6 -9 2 -1'),
      (false, 'M-1 -2 C7 -3 16 -6 26 -11 C36 -16 46 -23 58 -27 C80 -34 104 -36 122 -30 C141 -24 150 -10 150 6'),
      (false, 'M150 6 C150 17 138 24 122 28 C96 34 62 31 40 22 C24 15 10 8 -1 4'),
      (true, 'M2 3 C-6 10 -15 23 -24 35 C-27 39 -32 38 -31 33'),
      (true, 'M-31 33 C-31 26 -29 18 -24 11 C-21 7 -18 4 -14 1'),
    ].indexed)
      for (final p in PathCommands.parse(d).sample(_stretches[i])) (fluke, p),
  ];

  /// The pale crescent inside: the whale's belly and the mark's, both from the snout's end.
  static final glyphBelly = [
    for (final d in const [
      'M79.534 66.422C79.534 68.215 78.222 70.141 77.075 71.438C71.344 77.92 61.895 80.004 53.58 80.004'
          'C44.713 80.004 35.314 77.576 31.142 68.924C30.012 66.582 29.365 64.181 29.365 61.571'
          'C29.365 55.356 33.535 50.83 37.86 46.956',
      'M37.86 46.956C36.25 49.744 34.973 51.951 34.973 55.33C34.973 60.404 38.211 65.143 42.955 66.973'
          'C44.549 67.587 46.222 67.824 47.922 67.824C55.125 67.824 60.394 63.817 66.806 62.094'
          'C68.398 61.666 69.588 61.553 71.206 61.347C74.082 61.621 79.534 62.636 79.534 66.422',
    ])
      for (final p in PathCommands.parse(d).sample(32)) grid(p.dx, p.dy),
  ];
  static final whaleBelly = [
    for (final d in const [
      'M149 10 C147 18 137 24 122 28 C96 34 62 30 36 19',
      'M36 19 C48 22 62 23 80 23 C104 23 130 18 149 10',
    ])
      ...PathCommands.parse(d).sample(32),
  ];

  static Offset centre(List<Offset> points) {
    var sum = Offset.zero;
    for (final p in points) {
      sum += p;
    }
    return sum / points.length.toDouble();
  }

  static List<Drop> _fan(int seed, int n, double spread, double vmin, double vmax, [double dir = -math.pi / 2]) {
    final r = _Rng(seed);
    return [
      for (var i = 0; i < n; i++)
        () {
          final a = dir + spread * (i / math.max(1, n - 1) - 0.5) + (r() - 0.5) * 0.28;
          final v = vmin + r() * (vmax - vmin);
          return Drop(vx: math.cos(a) * v, vy: math.sin(a) * v, radius: 1.0 + r() * 2.0, delay: r() * 45);
        }(),
    ];
  }

  static Offset _cubic(List<Offset> p, double u) {
    final a = math.pow(1 - u, 3).toDouble(), b = 3 * u * (1 - u) * (1 - u), c = 3 * u * u * (1 - u), d = u * u * u;
    return p[0] * a + p[1] * b + p[2] * c + p[3] * d;
  }

  static Offset _cubicDir(List<Offset> p, double u) {
    final a = 3 * (1 - u) * (1 - u), b = 6 * u * (1 - u), c = 3 * u * u;
    return (p[1] - p[0]) * a + (p[2] - p[1]) * b + (p[3] - p[2]) * c;
  }
}

/// The whale at one moment.
class WhalePose {
  const WhalePose({
    required this.u,
    required this.at,
    required this.dir,
    required this.angle,
    required this.scale,
    required this.spine,
    required this.curl,
    required this.tuck,
    required this.flap,
    required this.row,
  });

  /// 0 → 1 along the leap.
  final double u;
  final Offset at;

  /// Which way (and how fast, along the leap's curve) it is going.
  final Offset dir;
  final double angle;
  final double scale;
  final Spine spine;

  /// 0 → 1 as it curls into the mark's pose.
  final double curl;

  /// 0 → 1 as the flipper folds away.
  final double tuck;

  /// The fluke's and the flipper's beat (radians).
  final double flap;
  final double row;

  /// A point of the whale's frame (after the spine's bend) on the stage.
  Offset frame(double x, double y) {
    final lx = (x - WhaleBody.pivot) * scale, ly = y * scale;
    final c = math.cos(angle), s = math.sin(angle);
    return Offset(at.dx + lx * c - ly * s, at.dy + lx * s + ly * c);
  }

  /// A point of the whale's own body ([WhaleBody] coordinates) on the stage.
  Offset point(double x, double y) {
    final p = spine.map(x, y);
    return frame(p.dx, p.dy);
  }

  /// A point of the fluke (from its hinge, as [WhaleBody.fluke] is drawn) on the stage.
  Offset fluke(double x, double y) {
    final h = spine.map(WhaleBody.flukeAt.dx, WhaleBody.flukeAt.dy);
    final a = spine.angle(WhaleBody.flukeAt.dx) + flap, c = math.cos(a), s = math.sin(a);
    return frame(h.dx + x * c - y * s, h.dy + x * s + y * c);
  }

  /// Where the blowhole is on the stage, and which way is "up" from the back there.
  ({Offset at, double up}) blowhole() => (
    at: point(WhaleBody.blowhole.dx, WhaleBody.blowhole.dy),
    up: angle + spine.angle(WhaleBody.blowhole.dx) - math.pi / 2,
  );
}

/// The whale's backbone: its curvature along the body (a curl, and a swim wave travelling
/// tailward), integrated outward from [WhaleBody.pivot]. Its outline is drawn along it.
class Spine {
  Spine(double curl, double wave, double phase) {
    double kappa(double s) => curl + wave * math.sin(phase - s * 0.045) * clamp01((WhaleBody.pivot + 40 - s) / 110);
    const ip = WhaleBody.pivot - _s0;
    final i0 = ip.round();
    _x[i0] = WhaleBody.pivot;
    for (var i = i0 + 1; i < _n; i++) {
      _a[i] = _a[i - 1] + kappa(_s0 + i - 0.5);
      final a = (_a[i] + _a[i - 1]) / 2;
      _x[i] = _x[i - 1] + math.cos(a);
      _y[i] = _y[i - 1] + math.sin(a);
    }
    for (var i = i0 - 1; i >= 0; i--) {
      _a[i] = _a[i + 1] - kappa(_s0 + i + 0.5);
      final a = (_a[i] + _a[i + 1]) / 2;
      _x[i] = _x[i + 1] - math.cos(a);
      _y[i] = _y[i + 1] - math.sin(a);
    }
  }

  static const _s0 = -40.0;
  static const _n = 201;
  final _x = Float64List(_n);
  final _y = Float64List(_n);
  final _a = Float64List(_n);

  (double, double, double) _at(double x) {
    final f = (x - _s0).clamp(0.0, _n - 1.001);
    final i = f.floor();
    final u = f - i;
    return (_x[i] + (_x[i + 1] - _x[i]) * u, _y[i] + (_y[i + 1] - _y[i]) * u, _a[i] + (_a[i + 1] - _a[i]) * u);
  }

  /// The body point ([x] along, [y] across) bent along the spine.
  Offset map(double x, double y) {
    final (px, py, a) = _at(x);
    return Offset(px - y * math.sin(a), py + y * math.cos(a));
  }

  /// The spine's direction at [x].
  double angle(double x) => _at(x).$3;
}

/// A humpback in its own coordinates: nose at +x, about 190 long, the spine's pivot at x 70.
abstract final class WhaleBody {
  static const pivot = 70.0;
  static final body = PathCommands.parse(
    'M150 6 C150 -10 141 -24 122 -30 C104 -36 80 -34 58 -27 C46 -23 36 -16 26 -11 C16 -6 7 -3 -1 -2 L-4 -1.5 '
    'L-4 3 L-1 4 C10 8 24 15 40 22 C62 31 96 34 122 28 C138 24 150 17 150 6 Z',
  );
  static final dorsal = PathCommands.parse('M44 -21 C49 -27 54 -31 60 -29 C59 -26 60 -24 64 -22 Z');
  static final belly = PathCommands.parse(
    'M36 19 C62 30 96 34 122 28 C137 24 147 18 149 10 C130 18 104 23 80 23 C62 23 48 22 36 19 Z',
  );
  static final grooves = [
    for (final d in const [
      'M147 12 C134 19 114 23 92 24',
      'M144 16 C132 22 114 26 96 27',
      'M139 20 C128 25 114 28 100 29',
      'M132 23 C124 27 114 30 104 31',
    ])
      PathCommands.parse(d),
  ];
  static final mouth = PathCommands.parse('M150 7 C143 12 130 14 115 12');
  static final lid = PathCommands.parse('M112 -6 C115 -9 120 -9 123 -6');
  static final rim = PathCommands.parse('M60 -26 C82 -33 106 -34 126 -28');
  static const knobs = [
    (127.0, -28.0, 1.6),
    (134.0, -25.0, 1.5),
    (140.0, -20.0, 1.4),
    (145.0, -14.0, 1.2),
    (121.0, -30.0, 1.3),
  ];
  static const blowhole = Offset(114, -33);
  static const eye = Offset(117, -2);

  /// The flipper, hinged at [flipperAt]; the fluke, at [flukeAt]. Rigid: not bent by the spine.
  static const flipperAt = Offset(100, 19);
  static final flipper = PathCommands.parse(
    'M6 -3 C-2 9 -14 20 -32 28 C-38 31 -45 31 -44 27 C-43 24 -39 22 -35 19 C-22 9 -12 1 -4 -6 Z',
  ).path();
  static final flipperUnder = PathCommands.parse(
    'M4 1 C-4 12 -17 22 -33 28 C-39 31 -45 31 -44 27 C-30 22 -16 12 -2 -2 Z',
  ).path();
  static const flukeAt = Offset(-3, 1);
  static final fluke = PathCommands.parse(
    'M2 -1 C-6 -9 -15 -21 -24 -33 C-27 -37 -32 -36 -31 -31 C-31 -24 -29 -16 -24 -9 C-21 -5 -18 -2 -14 1 '
    'C-18 4 -21 7 -24 11 C-29 18 -31 26 -31 33 C-32 38 -27 39 -24 35 C-15 23 -6 10 2 3 Z',
  ).path();
  static final flukeUnder = PathCommands.parse(
    'M-24 -33 C-27 -37 -32 -36 -31 -31 C-31 -24 -29 -16 -24 -9 C-21 -5 -18 -2 -14 1 C-18 4 -21 7 -24 11 '
    'C-29 18 -31 26 -31 33 C-32 38 -27 39 -24 35 C-27 28 -26 19 -21 11 C-18 6 -17 -3 -21 -9 '
    'C-26 -17 -27 -25 -24 -33 Z',
  ).path();
}

/// An outline as absolute M / L / C / Z commands, to be laid along a spine.
class PathCommands {
  const PathCommands._(this._ops, this._points);

  static PathCommands parse(String d) {
    final ops = <String>[];
    final points = <double>[];
    final tokens = RegExp(r'[MCLZ]|-?\d*\.?\d+').allMatches(d).map((m) => m.group(0)!).toList();
    var i = 0;
    while (i < tokens.length) {
      final op = tokens[i++];
      final n = switch (op) {
        'M' || 'L' => 2,
        'C' => 6,
        _ => 0,
      };
      ops.add(op);
      for (var j = 0; j < n; j++) {
        points.add(double.parse(tokens[i++]));
      }
    }
    return PathCommands._(ops, points);
  }

  final List<String> _ops;
  final List<double> _points;

  /// The outline with every point passed through [map].
  Path path([Offset Function(double x, double y)? map]) {
    final f = map ?? (double x, double y) => Offset(x, y);
    final p = Path();
    var j = 0;
    for (final op in _ops) {
      switch (op) {
        case 'M':
          final a = f(_points[j], _points[j + 1]);
          p.moveTo(a.dx, a.dy);
          j += 2;
        case 'L':
          final a = f(_points[j], _points[j + 1]);
          p.lineTo(a.dx, a.dy);
          j += 2;
        case 'C':
          final a = f(_points[j], _points[j + 1]),
              b = f(_points[j + 2], _points[j + 3]),
              c = f(_points[j + 4], _points[j + 5]);
          p.cubicTo(a.dx, a.dy, b.dx, b.dy, c.dx, c.dy);
          j += 6;
        default:
          p.close();
      }
    }
    return p;
  }

  /// [count] points evenly spaced along the (open) outline by length, from its start; its end
  /// is left for the next stretch to begin with.
  List<Offset> sample(int count) {
    final raw = <Offset>[];
    var x = 0.0, y = 0.0, j = 0;
    for (final op in _ops) {
      switch (op) {
        case 'M' || 'L':
          x = _points[j];
          y = _points[j + 1];
          raw.add(Offset(x, y));
          j += 2;
        case 'C':
          for (var s = 1; s <= 20; s++) {
            final u = s / 20, m = 1 - u;
            final a = m * m * m, b = 3 * m * m * u, c = 3 * m * u * u, d = u * u * u;
            raw.add(
              Offset(
                a * x + b * _points[j] + c * _points[j + 2] + d * _points[j + 4],
                a * y + b * _points[j + 1] + c * _points[j + 3] + d * _points[j + 5],
              ),
            );
          }
          x = _points[j + 4];
          y = _points[j + 5];
          j += 6;
      }
    }
    final along = [0.0];
    for (var i = 1; i < raw.length; i++) {
      along.add(along[i - 1] + (raw[i] - raw[i - 1]).distance);
    }
    final length = along.last == 0 ? 1.0 : along.last;
    final out = <Offset>[];
    var i = 0;
    for (var n = 0; n < count; n++) {
      final target = n / count * length;
      while (i < along.length - 2 && along[i + 1] < target) {
        i++;
      }
      final step = along[i + 1] - along[i] == 0 ? 1.0 : along[i + 1] - along[i];
      out.add(Offset.lerp(raw[i], raw[i + 1], (target - along[i]) / step)!);
    }
    return out;
  }
}

/// The water at one moment.
class WaterState {
  const WaterState({
    required this.grow,
    required this.narrow,
    required this.half,
    required this.amp,
    required this.fill,
  });

  /// 0 → 1 as it spreads out under the icon.
  final double grow;

  /// 0 → 1 as it closes into the wordmark's line.
  final double narrow;

  /// Half its width.
  final double half;

  /// The waves' height.
  final double amp;

  /// 1 → 0 as the body of water under the surface goes.
  final double fill;
}

/// A drop thrown up from the surface (px/s).
class Drop {
  const Drop({required this.vx, required this.vy, required this.radius, required this.delay});

  final double vx;
  final double vy;
  final double radius;
  final double delay;

  Drop shift(double dvx) => Drop(vx: vx + dvx, vy: vy, radius: radius, delay: delay);
}

/// A drop shed off the whale at [at] ms, from [from] (px/s, seconds).
class ShedDrop {
  const ShedDrop({
    required this.at,
    required this.from,
    required this.vx,
    required this.vy,
    required this.radius,
    required this.life,
  });

  final double at;
  final Offset from;
  final double vx;
  final double vy;
  final double radius;
  final double life;
}

/// A bubble rising from the shadow's path, swaying as it goes.
class Bubble {
  const Bubble({
    required this.from,
    required this.delay,
    required this.life,
    required this.radius,
    required this.wobble,
    required this.sway,
    required this.phase,
  });

  final Offset from;
  final double delay;
  final double life;
  final double radius;
  final double wobble;
  final double sway;
  final double phase;
}

/// A puff of the blow's mist.
class Puff {
  const Puff({
    required this.angle,
    required this.speed,
    required this.size,
    required this.grow,
    required this.life,
    required this.delay,
  });

  final double angle;
  final double speed;
  final double size;
  final double grow;
  final double life;
  final double delay;
}

/// A fine droplet thrown higher than the mist.
class Spray {
  const Spray({required this.angle, required this.speed, required this.radius, required this.delay});

  final double angle;
  final double speed;
  final double radius;
  final double delay;
}

/// A mote thrown off the bead's rim: out along [angle] from [from] to [from] + [reach] (stage px).
class Spark {
  const Spark({
    required this.angle,
    required this.from,
    required this.reach,
    required this.radius,
    required this.delay,
  });

  final double angle;
  final double from;
  final double reach;
  final double radius;
  final double delay;
}

/// Park–Miller: a tiny generator with a fixed sequence per seed.
class _Rng {
  _Rng(this._seed);

  int _seed;

  double call() {
    _seed = (_seed * 16807) % 2147483647;
    return (_seed - 1) / 2147483646;
  }
}

double clamp01(double x) => x < 0 ? 0 : (x > 1 ? 1 : x);

/// Where [t] is through the span [s], 0 → 1.
double span(double t, (double, double) s) => clamp01((t - s.$1) / (s.$2 - s.$1));

double smooth(double x) => x * x * (3 - 2 * x);
double smoother(double x) => x * x * x * (x * (x * 6 - 15) + 10);
double lerp(double a, double b, double t) => a + (b - a) * t;
double easeOutCubic(double x) => 1 - math.pow(1 - x, 3).toDouble();
double easeInQuad(double x) => x * x;
double easeOutBack(double x, [double s = 1.7]) =>
    1 + (s + 1) * math.pow(x - 1, 3).toDouble() + s * math.pow(x - 1, 2).toDouble();

/// A damped spring around 1, [tau] seconds after it was struck.
double spring(double tau, double amount, double decay, double period) =>
    1 - amount * math.exp(-tau / decay) * math.cos(2 * math.pi * tau / period);

double lerpAngle(double a, double b, double t) {
  var d = b - a;
  while (d > math.pi) {
    d -= 2 * math.pi;
  }
  while (d < -math.pi) {
    d += 2 * math.pi;
  }
  return a + d * t;
}
