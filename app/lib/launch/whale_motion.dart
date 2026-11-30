// 默认启动画面：小鲸鱼跳进图标。这里是时间线和运动，画在 lib/ui/launch/whale_painter.dart。
//
// 舞台是一部 390 × 844 的竖屏手机，系统的启动图标 160 × 160 在正中（195, 422）。整个舞台按系统
// 图标的大小等比缩放、以它为中心摆到屏幕上，所以这里的数都是舞台上的逻辑像素；图形用启动图标的
// 108 网格（BrandGlyph），落定时一格 = 160 / 108。
//
//   0–220      系统画的圆图标：圆底淡出、退开，露出没有底板的鲸尾图形（系统没画图标时它直接淡入）
//   0–520      它蹲一下、弹起来，扑通落进下面铺开的水里（430）
//   540–990    水下一道模糊的鲸影往左游，冒一串气泡
//   1000       座头鲸从左边跃出：一圈水沫、带尾巴的水滴，身上的水往下淌
//   1380       到最高点喷一口气，甩出一颗水珠
//   1540–1900  往下落时蜷成图形的姿势；1720–1950 花纹褪掉、换成图形的颜色
//   1940–2010  一闪变成图形（1920 落定，轻轻一弹）
//   1420–2250  水珠飘过来落成小球，小鳍甩一下接住
//   2100–2950  水面收成一道细线，随图形一起上移、缩到 0.8，成了字标的水线
//   2800…      「DSH Go」一个字母一个字母从水线里冒出来
//   3300–4000  一道光扫过图形；3350–3700 水线淡去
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
  static const gather = (0.0, 140.0);
  static const hop = (140.0, 520.0);
  static const plop = 430.0;
  static const water = (60.0, 380.0);
  static const under = (540.0, 990.0);
  static const breach = 1000.0;
  static const spout = 1380.0;
  static const curl = (1540.0, 1900.0);
  static const flat = (1720.0, 1950.0);
  static const land = 1920.0;
  static const become = (1940.0, 2010.0);
  static const bead = (1420.0, 2250.0);
  static const waterNarrow = (2100.0, 2650.0);
  static const settle = (2400.0, 2950.0);
  static const letters = 2800.0;
  static const letterGap = 85.0;
  static const lineOut = (3350.0, 3700.0);
  static const sweep = (3300.0, 4000.0);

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

  /// The wordmark's baseline in the lockup's own frame (before it rises and scales).
  static const baseline = cy + (80 - 54) * k + 30 + 24;

  // The leap: a cubic from the breach to the mark, nose down at the end.
  static const leapStart = Offset(cx - 0.82 * icon, waterY + 46);
  static final _leap = [
    leapStart,
    const Offset(cx - 0.62 * icon, cy - 1.75 * icon),
    const Offset(cx + 0.12 * icon, cy - 1.55 * icon),
    Offset(markAt.dx + 2, markAt.dy - 4),
  ];

  // The curled whale in the mark's pose: a C, belly outward; tail up, head low right.
  static const curlBend = -0.025;
  static const curlAngle = 0.52;
  static const curlScale = 0.56;
  static const curlOffset = Offset(-15, 14);

  static const settleCurve = Cubic(0.4, 0, 0.2, 1);
  static const outCurve = Cubic(0.2, 0, 0, 1);
  static const sweepCurve = Cubic(0.45, 0, 0.55, 1);

  /// The whale at [t] ms: where, which way, how big, how curled.
  static WhalePose pose(double t) {
    final u = clamp01((t - breach + 60) / (land - breach + 60));
    final e = u < 0.5 ? u * (1 - 0.08 * (1 - 2 * u)) : u; // a touch quicker off the water
    final at = _cubic(_leap, e);
    final dir = _cubicDir(_leap, e);
    final c = smooth(span(t, curl));
    return WhalePose(
      u: u,
      at: at + curlOffset * c,
      angle: lerpAngle(math.atan2(dir.dy, dir.dx), curlAngle, c),
      scale: lerp(0.5, curlScale, smooth(span(t, (curl.$1 - 200, curl.$2)))),
      spine: Spine(curlBend * c + 0.0024 * (1 - c) * math.sin(math.pi * u), 0.006 * (1 - c), t * 0.014),
      curl: c,
      flap: 0.3 * math.sin(t * 0.022) * (1 - 0.5 * u) * (1 - c) - 0.5 * c,
      row: lerp(-0.12 + 0.24 * math.sin(t * 0.012 + 1), -0.9, c),
    );
  }

  /// The bead flung from the spout: ballistic, slow and floaty, landing on [ballAt].
  static Offset beadAt(double t) {
    final from = _beadFrom;
    final tau = (t - bead.$1) / 1000;
    return Offset(from.x + from.vx * tau, from.y + from.vy * tau + 0.5 * _beadG * tau * tau);
  }

  static const _beadG = 260.0;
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

  /// The water at [t]: how far it has spread and closed, how much it moves.
  static WaterState waterAt(double t) {
    final grow = easeOutCubic(span(t, water));
    final narrow = smooth(span(t, waterNarrow));
    return WaterState(grow: grow, narrow: narrow, half: lerp(1.32 * icon * grow, 52, narrow), amp: 1.8 * (1 - narrow));
  }

  /// The surface's height at [x], [t]: two slow waves, and a lift where something broke through.
  static double surfaceY(double x, double t, double amp, [double y0 = waterY]) {
    var y = y0 + amp * math.sin(x * 0.045 - t * 0.0042) + amp * 0.5 * math.sin(x * 0.11 + t * 0.003);
    for (final (lx, at, h) in _lifts) {
      y -= h * math.exp(-math.pow((x - lx) / 26, 2)) * math.exp(-math.pow((t - at) / 130, 2));
    }
    return y;
  }

  static const _lifts = [(cx, plop, -5.0), (cx - 0.82 * icon, breach + 30, 8.0)];

  // Particles, from fixed seeds: the same splash every launch.
  static final plopDrops = _fan(3, 8, 1.5, 150, 280);
  static final breachDrops = [for (final d in _fan(7, 11, 1.2, 260, 440)) d.shift(50)];
  static final mist = () {
    final r = _Rng(31);
    return [
      for (var i = 0; i < 9; i++)
        Puff(
          angle: (r() - 0.5) * 0.55,
          speed: 80 + (i / 8) * 90 + r() * 30,
          size: 2.2 + r() * 1.6,
          grow: 1.6 + r() * 1.2,
          life: 380 + r() * 160,
          delay: i * 7 + r() * 12,
        ),
    ];
  }();
  static final spray = () {
    final r = _Rng(57);
    return [
      for (var i = 0; i < 6; i++)
        Spray(angle: (r() - 0.5) * 0.8, speed: 140 + r() * 90, radius: 0.8 + r() * 0.7, delay: r() * 40),
    ];
  }();

  static List<Drop> _fan(int seed, int n, double spread, double vmin, double vmax) {
    final r = _Rng(seed);
    return [
      for (var i = 0; i < n; i++)
        () {
          final a = -math.pi / 2 + spread * (i / (n - 1) - 0.5) + (r() - 0.5) * 0.3;
          final v = vmin + r() * (vmax - vmin);
          return Drop(vx: math.cos(a) * v, vy: math.sin(a) * v, radius: 1.1 + r() * 1.9, delay: r() * 50);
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
    required this.angle,
    required this.scale,
    required this.spine,
    required this.curl,
    required this.flap,
    required this.row,
  });

  /// 0 → 1 along the leap.
  final double u;
  final Offset at;
  final double angle;
  final double scale;
  final Spine spine;

  /// 0 → 1 as it curls into the mark's pose.
  final double curl;

  /// The fluke's and the flipper's beat (radians).
  final double flap;
  final double row;

  /// A point of the whale's own body ([WhaleBody] coordinates) on the stage.
  Offset point(double x, double y) {
    final p = spine.map(x, y);
    final lx = (p.dx - WhaleBody.pivot) * scale, ly = p.dy * scale;
    final c = math.cos(angle), s = math.sin(angle);
    return Offset(at.dx + lx * c - ly * s, at.dy + lx * s + ly * c);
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
}

/// The water at one moment.
class WaterState {
  const WaterState({required this.grow, required this.narrow, required this.half, required this.amp});

  /// 0 → 1 as it spreads out under the icon.
  final double grow;

  /// 0 → 1 as it closes into the wordmark's line.
  final double narrow;

  /// Half its width.
  final double half;

  /// The waves' height.
  final double amp;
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
