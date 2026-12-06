// True 3D Voxel Metal & Enamel Nameplate ("像素立体金属铭牌") with neighbor-culled
// quad meshing, perspective camera projection, backface culling, cavity AO, and
// Blinn-Phong metallic specular shading.
//
// Front (+Z): Recessed dark gunmetal dish framed by a stepped brushed-metal
//             bezel, punch-through lanyard slot, raised 2-step 3D voxel
//             `deepy-whale` relief, and an inlaid 24K gold voxel star (or an
//             empty star-shaped keyhole recess before verification).
// Back  (-Z): Recessed brushed backplate stamped with 3×5 pixel-font `DSH`,
//             the verified GitHub handle (up to 5 chars), and the star year.

import 'dart:math' as math;

import 'package:flutter/material.dart';

enum _Mat {
  empty,
  rimGold, // Lit outer chamfered brass/champagne-titanium frame
  rimSteel, // Unlit bead-blasted titanium frame
  plateDark, // Recessed dark anodized gunmetal front dish
  plateBack, // Recessed brushed titanium/bronze backplate
  socketHole, // Unlit recessed star socket floor
  stampInk, // Laser-etched / stamped pixel characters on backplate & micro-label
  whaleDeep, // Whale outline / shadow blue
  whaleBlue, // Whale royal-cobalt body
  whaleLight, // Whale upper highlight blue
  whaleBelly, // Whale snowy-white belly
  whaleEye, // Dark obsidian pixel eye
  whaleBlush, // Coral-pink pixel cheek
  spoutDrop, // Icy cyan water spout pixel
  starGold, // 24K gold voxel star body
  starCore, // Bright champagne-white star apex
  ledOn, // Verified status indicator pixel
}

class _MatProps {
  const _MatProps(this.color, {this.metallic = 0.25, this.shininess = 18, this.specStrength = 0.22});
  final Color color;
  final double metallic;
  final double shininess;
  final double specStrength;
}

const Map<_Mat, _MatProps> _palette = {
  _Mat.rimGold: _MatProps(Color(0xFFD6B87C), metallic: 0.75, shininess: 28, specStrength: 0.44),
  _Mat.rimSteel: _MatProps(Color(0xFF94A3B8), metallic: 0.65, shininess: 24, specStrength: 0.34),
  _Mat.plateDark: _MatProps(Color(0xFF1E2636), metallic: 0.20, shininess: 14, specStrength: 0.14),
  _Mat.plateBack: _MatProps(Color(0xFF2B3548), metallic: 0.45, shininess: 20, specStrength: 0.24),
  _Mat.socketHole: _MatProps(Color(0xFF111722), metallic: 0.10, shininess: 10, specStrength: 0.08),
  _Mat.stampInk: _MatProps(Color(0xFFE2C792), metallic: 0.55, shininess: 24, specStrength: 0.32),
  _Mat.whaleDeep: _MatProps(Color(0xFF1D4ED8), metallic: 0.15, shininess: 18, specStrength: 0.18),
  _Mat.whaleBlue: _MatProps(Color(0xFF3B82F6), metallic: 0.18, shininess: 22, specStrength: 0.24),
  _Mat.whaleLight: _MatProps(Color(0xFF60A5FA), metallic: 0.20, shininess: 24, specStrength: 0.26),
  _Mat.whaleBelly: _MatProps(Color(0xFFF1F5F9), metallic: 0.10, shininess: 16, specStrength: 0.16),
  _Mat.whaleEye: _MatProps(Color(0xFF0F172A), metallic: 0.30, shininess: 32, specStrength: 0.35),
  _Mat.whaleBlush: _MatProps(Color(0xFFFB7185), metallic: 0.10, shininess: 14, specStrength: 0.15),
  _Mat.spoutDrop: _MatProps(Color(0xFF7DD3FC), metallic: 0.30, shininess: 28, specStrength: 0.32),
  _Mat.starGold: _MatProps(Color(0xFFFACC15), metallic: 0.85, shininess: 36, specStrength: 0.58),
  _Mat.starCore: _MatProps(Color(0xFFFEF9C3), metallic: 0.90, shininess: 42, specStrength: 0.65),
  _Mat.ledOn: _MatProps(Color(0xFF34D399), metallic: 0.40, shininess: 30, specStrength: 0.40),
};

class _QuadFace {
  const _QuadFace({
    required this.v0,
    required this.v1,
    required this.v2,
    required this.v3,
    required this.nx,
    required this.ny,
    required this.nz,
    required this.mat,
    required this.ao,
  });

  final int v0, v1, v2, v3;
  final double nx, ny, nz;
  final _Mat mat;

  /// Ambient occlusion multiplier (`0.76..1.0`) for recessed steps & cavities.
  final double ao;
}

/// Pre-meshed 3D voxel solid ready for fast 120fps projection.
class VoxelTagMesh {
  const VoxelTagMesh._(this.vertices, this._faces);

  /// Flat `[x0, y0, z0, x1, y1, z1, ...]` centered around `(0, 0, 0)`.
  final List<double> vertices;
  final List<_QuadFace> _faces;

  static final Map<String, VoxelTagMesh> _cache = {};

  static VoxelTagMesh obtain({
    required bool lit,
    required String handle,
    required String year,
  }) {
    final cleanHandle = _sanitizeStamp(handle, maxLen: 5, fallback: lit ? 'STAR' : '-----');
    final cleanYear = _sanitizeStamp(year, maxLen: 4, fallback: '----');
    final key = '$lit|$cleanHandle|$cleanYear';
    return _cache.putIfAbsent(key, () => _build(lit: lit, handle: cleanHandle, year: cleanYear));
  }

  static String _sanitizeStamp(String raw, {required int maxLen, required String fallback}) {
    final buf = StringBuffer();
    for (final code in raw.toUpperCase().codeUnits) {
      final ch = String.fromCharCode(code);
      if (_glyphs3x5.containsKey(ch) && ch != ' ') {
        buf.write(ch);
        if (buf.length >= maxLen) break;
      }
    }
    final out = buf.toString();
    return out.isEmpty ? fallback : out;
  }

  static const int _w = 23;
  static const int _h = 28;
  static const int _d = 6; // z = 0..5

  static VoxelTagMesh _build({
    required bool lit,
    required String handle,
    required String year,
  }) {
    final grid = List<_Mat>.filled(_w * _h * _d, _Mat.empty);
    int idx(int x, int y, int z) => (z * _h + y) * _w + x;
    void setV(int x, int y, int z, _Mat m) {
      if (x >= 0 && x < _w && y >= 0 && y < _h && z >= 0 && z < _d) {
        grid[idx(x, y, z)] = m;
      }
    }

    _Mat getV(int x, int y, int z) {
      if (x < 0 || x >= _w || y < 0 || y >= _h || z < 0 || z >= _d) return _Mat.empty;
      return grid[idx(x, y, z)];
    }

    bool inSilhouette(int x, int y) {
      // Punch-through lanyard slot at the top lug!
      if ((y == 2 || y == 3) && x >= 9 && x <= 13) return false;
      return switch (y) {
        0 => x >= 7 && x <= 15,
        1 => x >= 5 && x <= 17,
        2 => x >= 3 && x <= 19,
        3 => x >= 2 && x <= 20,
        4 => x >= 1 && x <= 21,
        >= 5 && <= 22 => x >= 0 && x <= 22,
        23 => x >= 1 && x <= 21,
        24 => x >= 1 && x <= 21,
        25 => x >= 2 && x <= 20,
        26 => x >= 3 && x <= 19,
        27 => x >= 5 && x <= 17,
        _ => false,
      };
    }

    bool isInnerDish(int x, int y) => y >= 6 && y <= 24 && x >= 2 && x <= 20 && inSilhouette(x, y) && inSilhouette(x - 1, y) && inSilhouette(x + 1, y) && inSilhouette(x, y - 1) && inSilhouette(x, y + 1);

    final rimMat = lit ? _Mat.rimGold : _Mat.rimSteel;

    // 1. Base CNC chassis & raised front/back bevel rim.
    for (var y = 0; y < _h; y++) {
      for (var x = 0; x < _w; x++) {
        if (!inSilhouette(x, y)) continue;
        if (isInnerDish(x, y)) {
          // Recessed dish core: z = 1 (back face) .. z = 2 (front face).
          setV(x, y, 1, _Mat.plateBack);
          setV(x, y, 2, _Mat.plateDark);
        } else {
          // Raised protective metallic bezel & lanyard collar: z = 0..3 (4 voxels thick!).
          for (var z = 0; z <= 3; z++) {
            setV(x, y, z, rimMat);
          }
        }
      }
    }

    // 2. Front Relief: Chubby Pixel Whale (`deepy-whale` in 2-step 3D voxel relief, z = 3..4).
    // Rows y = 13..21, x = 3..17.
    const whaleRows = <int, String>{
      13: '...B...........',
      14: '..BB...BBBB....',
      15: '...BB.BWWWWBB..', // W = upper light highlight, B = royal blue
      16: '....BBBBBBBBBB.',
      17: '....BBBBBBBBBBB',
      18: '.....BBBBBBBBBB',
      19: '.....BBBBWWWWW.',
      20: '......BWWWWWWW.',
      21: '.......WWWWWW..',
    };
    for (final entry in whaleRows.entries) {
      final y = entry.key;
      final pat = entry.value;
      for (var i = 0; i < pat.length; i++) {
        final ch = pat[i];
        if (ch == '.') continue;
        final x = 3 + i;
        final isBelly = y >= 19 && ch == 'W';
        final isHighlight = y <= 15 && ch == 'W';
        final mat = isBelly
            ? _Mat.whaleBelly
            : isHighlight
            ? _Mat.whaleLight
            : _Mat.whaleBlue;
        setV(x, y, 3, mat);
        // Chubby 2nd relief layer in the central body so the whale feels round in 3D!
        if (y >= 16 && y <= 20 && x >= 8 && x <= 15) {
          setV(x, y, 4, mat);
        }
      }
    }
    // Whale dark pixel eye & coral cheek blush on the top layer!
    setV(15, 17, 4, _Mat.whaleEye);
    setV(14, 18, 4, _Mat.whaleBlush);
    if (lit) {
      // Joyful water-spout droplets rising toward the gold star!
      setV(11, 12, 3, _Mat.spoutDrop);
      setV(10, 10, 3, _Mat.spoutDrop);
    }

    // 3. 7×5 Faceted 2-Step Pyramid Gold Pixel Star at upper-right (`center = (16, 9)`).
    //    `tier`: 1 = outer gold (`z=3`), 2 = raised inner gold (`z=4`), 3 = champagne apex (`z=4`).
    const starCoords = <(int, int, int)>[
      (16, 7, 1),
      (15, 8, 1),
      (16, 8, 2),
      (17, 8, 1),
      (13, 9, 1),
      (14, 9, 1),
      (15, 9, 2),
      (16, 9, 3),
      (17, 9, 2),
      (18, 9, 1),
      (19, 9, 1),
      (14, 10, 1),
      (15, 10, 1),
      (16, 10, 2),
      (17, 10, 1),
      (18, 10, 1),
      (14, 11, 1),
      (15, 11, 1),
      (17, 11, 1),
      (18, 11, 1),
    ];
    if (lit) {
      for (final (sx, sy, tier) in starCoords) {
        setV(sx, sy, 3, _Mat.starGold);
        if (tier >= 2) {
          setV(sx, sy, 4, tier == 3 ? _Mat.starCore : _Mat.starGold);
        }
      }
      // Subtle pixel starlight glint on the upper-left dark dish.
      setV(6, 9, 3, _Mat.starGold);
    } else {
      // Unlit: carve a physical recessed star-shaped socket into z = 2!
      for (final (sx, sy, _) in starCoords) {
        setV(sx, sy, 2, _Mat.empty);
        setV(sx, sy, 1, _Mat.socketHole);
      }
    }

    // 4. Minimalist bottom hardware pips & verified status indicator LED (`y = 23`).
    setV(4, 23, 3, lit ? _Mat.stampInk : _Mat.rimSteel);
    setV(6, 23, 3, lit ? _Mat.stampInk : _Mat.rimSteel);
    setV(17, 23, 3, lit ? _Mat.ledOn : _Mat.rimSteel);
    setV(18, 23, 3, lit ? _Mat.ledOn : _Mat.rimSteel);

    // 5. Backplate (-Z face): emboss 3D voxel `DSH`, verified `handle`, and `year` at z = 0
    //    inside the recessed z = 1 back dish (flush with the z = 0 outer bezel!).
    final backInk = lit ? _Mat.stampInk : _Mat.rimSteel;
    _stampBackText('DSH', topY: 7, setVoxel: (x, y) => setV(x, y, 0, backInk));
    _stampBackText(handle, topY: 13, setVoxel: (x, y) => setV(x, y, 0, backInk));
    _stampBackText(year, topY: 19, setVoxel: (x, y) => setV(x, y, 0, backInk));

    // 6. Build shared vertex table `(0.._w) × (0.._h) × (0.._d)` and emit only exposed faces!
    final vw = _w + 1;
    final vh = _h + 1;
    final vd = _d + 1;
    final vertices = List<double>.filled(vw * vh * vd * 3, 0);
    int vIdx(int ix, int iy, int iz) => (iz * vh + iy) * vw + ix;

    final cx = _w / 2.0;
    final cy = _h / 2.0;
    final cz = 2.2; // optical pivot inside chassis
    // Slightly thinner Z voxel pitch (0.72) for authentic machined metal plate proportions.
    const zScale = 0.72;

    for (var iz = 0; iz < vd; iz++) {
      for (var iy = 0; iy < vh; iy++) {
        for (var ix = 0; ix < vw; ix++) {
          final base = vIdx(ix, iy, iz) * 3;
          vertices[base] = ix - cx;
          vertices[base + 1] = iy - cy;
          vertices[base + 2] = (iz - cz) * zScale;
        }
      }
    }

    // Winding order ensures outward normal via `(v1 - v0) × (v2 - v0)` in screen space
    // (where +X is right, +Y is down, +Z is toward viewer -> left-handed screen coords:
    //  front +Z face: (0,0)->(0,1)->(1,1)->(1,0) gives cross.z < 0 or > 0; we check dot(normal, viewDir) directly!).
    final faces = <_QuadFace>[];

    double computeAo(int nx, int ny, int nz) {
      // Darken faces that sit inside a recessed step or adjacent to protruding neighbors.
      var occ = 0;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          if (getV(nx + dx, ny + dy, nz) != _Mat.empty) occ++;
        }
      }
      return (1.0 - occ * 0.032).clamp(0.74, 1.0);
    }

    for (var z = 0; z < _d; z++) {
      for (var y = 0; y < _h; y++) {
        for (var x = 0; x < _w; x++) {
          final m = getV(x, y, z);
          if (m == _Mat.empty) continue;

          // +Z (Front)
          if (getV(x, y, z + 1) == _Mat.empty) {
            faces.add(_QuadFace(
              v0: vIdx(x, y, z + 1),
              v1: vIdx(x + 1, y, z + 1),
              v2: vIdx(x + 1, y + 1, z + 1),
              v3: vIdx(x, y + 1, z + 1),
              nx: 0,
              ny: 0,
              nz: 1,
              mat: m,
              ao: computeAo(x, y, z + 1),
            ));
          }
          // -Z (Back)
          if (getV(x, y, z - 1) == _Mat.empty) {
            faces.add(_QuadFace(
              v0: vIdx(x + 1, y, z),
              v1: vIdx(x, y, z),
              v2: vIdx(x, y + 1, z),
              v3: vIdx(x + 1, y + 1, z),
              nx: 0,
              ny: 0,
              nz: -1,
              mat: m,
              ao: computeAo(x, y, z - 1),
            ));
          }
          // +X (Right)
          if (getV(x + 1, y, z) == _Mat.empty) {
            faces.add(_QuadFace(
              v0: vIdx(x + 1, y, z + 1),
              v1: vIdx(x + 1, y, z),
              v2: vIdx(x + 1, y + 1, z),
              v3: vIdx(x + 1, y + 1, z + 1),
              nx: 1,
              ny: 0,
              nz: 0,
              mat: m,
              ao: 0.92,
            ));
          }
          // -X (Left)
          if (getV(x - 1, y, z) == _Mat.empty) {
            faces.add(_QuadFace(
              v0: vIdx(x, y, z),
              v1: vIdx(x, y, z + 1),
              v2: vIdx(x, y + 1, z + 1),
              v3: vIdx(x, y + 1, z),
              nx: -1,
              ny: 0,
              nz: 0,
              mat: m,
              ao: 0.92,
            ));
          }
          // -Y (Top bevel — catches overhead key light!)
          if (getV(x, y - 1, z) == _Mat.empty) {
            faces.add(_QuadFace(
              v0: vIdx(x, y, z + 1),
              v1: vIdx(x + 1, y, z + 1),
              v2: vIdx(x + 1, y, z),
              v3: vIdx(x, y, z),
              nx: 0,
              ny: -1,
              nz: 0,
              mat: m,
              ao: 1.0,
            ));
          }
          // +Y (Bottom bevel)
          if (getV(x, y + 1, z) == _Mat.empty) {
            faces.add(_QuadFace(
              v0: vIdx(x, y + 1, z),
              v1: vIdx(x + 1, y + 1, z),
              v2: vIdx(x + 1, y + 1, z + 1),
              v3: vIdx(x, y + 1, z + 1),
              nx: 0,
              ny: 1,
              nz: 0,
              mat: m,
              ao: 0.80,
            ));
          }
        }
      }
    }

    return VoxelTagMesh._(vertices, faces);
  }

  static void _stampBackText(
    String text, {
    required int topY,
    required void Function(int x, int y) setVoxel,
  }) {
    if (text.isEmpty) return;
    final totalW = text.length * 4 - 1;
    // Centered on _w = 23, mirrored along X so viewing from -Z reads left-to-right!
    final rightStart = ((_w + totalW) ~/ 2) - 1;
    var cursor = rightStart;
    for (var i = 0; i < text.length; i++) {
      final rows = _glyphs3x5[text[i]] ?? _glyphs3x5['-']!;
      for (var r = 0; r < 5; r++) {
        final line = rows[r];
        for (var c = 0; c < 3; c++) {
          if (line[c] == '#') {
            setVoxel(cursor - c, topY + r);
          }
        }
      }
      cursor -= 4;
    }
  }
}

const Map<String, List<String>> _glyphs3x5 = {
  'A': ['.#.', '#.#', '###', '#.#', '#.#'],
  'B': ['##.', '#.#', '##.', '#.#', '##.'],
  'C': ['.##', '#..', '#..', '#..', '.##'],
  'D': ['##.', '#.#', '#.#', '#.#', '##.'],
  'E': ['###', '#..', '##.', '#..', '###'],
  'F': ['###', '#..', '##.', '#..', '#..'],
  'G': ['.##', '#..', '#.#', '#.#', '.##'],
  'H': ['#.#', '#.#', '###', '#.#', '#.#'],
  'I': ['###', '.#.', '.#.', '.#.', '###'],
  'J': ['..#', '..#', '..#', '#.#', '.#.'],
  'K': ['#.#', '#.#', '##.', '#.#', '#.#'],
  'L': ['#..', '#..', '#..', '#..', '###'],
  'M': ['#.#', '###', '#.#', '#.#', '#.#'],
  'N': ['###', '#.#', '#.#', '#.#', '#.#'],
  'O': ['.#.', '#.#', '#.#', '#.#', '.#.'],
  'P': ['##.', '#.#', '##.', '#..', '#..'],
  'Q': ['.#.', '#.#', '#.#', '.##', '..#'],
  'R': ['##.', '#.#', '##.', '#.#', '#.#'],
  'S': ['.##', '#..', '.#.', '..#', '##.'],
  'T': ['###', '.#.', '.#.', '.#.', '.#.'],
  'U': ['#.#', '#.#', '#.#', '#.#', '###'],
  'V': ['#.#', '#.#', '#.#', '.#.', '.#.'],
  'W': ['#.#', '#.#', '#.#', '###', '#.#'],
  'X': ['#.#', '#.#', '.#.', '#.#', '#.#'],
  'Y': ['#.#', '#.#', '.#.', '.#.', '.#.'],
  'Z': ['###', '..#', '.#.', '#..', '###'],
  '0': ['###', '#.#', '#.#', '#.#', '###'],
  '1': ['.#.', '##.', '.#.', '.#.', '###'],
  '2': ['###', '..#', '###', '#..', '###'],
  '3': ['###', '..#', '.##', '..#', '###'],
  '4': ['#.#', '#.#', '###', '..#', '..#'],
  '5': ['###', '#..', '###', '..#', '###'],
  '6': ['###', '#..', '###', '#.#', '###'],
  '7': ['###', '..#', '.#.', '.#.', '.#.'],
  '8': ['###', '#.#', '###', '#.#', '###'],
  '9': ['###', '#.#', '###', '..#', '###'],
  '-': ['...', '...', '###', '...', '...'],
  '_': ['...', '...', '...', '...', '###'],
};

class _DrawnQuad {
  const _DrawnQuad(this.depth, this.v0, this.v1, this.v2, this.v3, this.color);
  final double depth;
  final int v0, v1, v2, v3;
  final Color color;
}

/// Renders the true 3D Voxel Nameplate at arbitrary `(yaw, pitch)` Euler angles.
class VoxelTagView extends StatelessWidget {
  const VoxelTagView({
    super.key,
    required this.size,
    required this.lit,
    this.yaw = -0.34,
    this.pitch = 0.14,
    this.handle = 'STAR',
    this.year = '2026',
    this.showShadow = true,
  });

  final double size;
  final bool lit;

  /// Horizontal turntable rotation in radians (`0` = front, `pi` = back).
  final double yaw;

  /// Vertical tilt in radians.
  final double pitch;

  final String handle;
  final String year;
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mesh = VoxelTagMesh.obtain(lit: lit, handle: handle, year: year);
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _VoxelTagPainter(
          mesh: mesh,
          yaw: yaw,
          pitch: pitch,
          dark: dark,
          showShadow: showShadow,
        ),
      ),
    );
  }
}

class _VoxelTagPainter extends CustomPainter {
  const _VoxelTagPainter({
    required this.mesh,
    required this.yaw,
    required this.pitch,
    required this.dark,
    required this.showShadow,
  });

  final VoxelTagMesh mesh;
  final double yaw;
  final double pitch;
  final bool dark;
  final bool showShadow;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height * (showShadow ? 0.47 : 0.50);
    final unitScale = size.shortestSide / 33.5;

    // Soft floating ground contact shadow underneath the 3D object.
    if (showShadow) {
      final edgeFactor = (0.35 + 0.65 * math.cos(yaw).abs()).clamp(0.35, 1.0);
      final shadowRect = Rect.fromCenter(
        center: Offset(cx, size.height * 0.93),
        width: size.width * 0.52 * edgeFactor,
        height: size.height * 0.055,
      );
      canvas.drawOval(
        shadowRect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.black.withValues(alpha: dark ? 0.42 : 0.18),
              Colors.black.withValues(alpha: 0),
            ],
          ).createShader(shadowRect),
      );
    }

    // Rotation matrix: R = Rx(pitch) * Ry(yaw)
    final cyaw = math.cos(yaw), syaw = math.sin(yaw);
    final cp = math.cos(pitch), sp = math.sin(pitch);

    // Ry(yaw): x' = x*cyaw + z*syaw, z' = -x*syaw + z*cyaw
    // Rx(pitch): y'' = y*cp - z'*sp, z'' = y*sp + z'*cp
    final r00 = cyaw, r01 = 0.0, r02 = syaw;
    final r10 = sp * syaw, r11 = cp, r12 = -sp * cyaw;
    final r20 = -cp * syaw, r21 = sp, r22 = cp * cyaw;

    const cameraDist = 68.0;
    final verts = mesh.vertices;
    final nVerts = verts.length ~/ 3;
    final sx = List<double>.filled(nVerts, 0);
    final sy = List<double>.filled(nVerts, 0);
    final vz = List<double>.filled(nVerts, 0);

    for (var i = 0; i < nVerts; i++) {
      final b = i * 3;
      final x = verts[b], y = verts[b + 1], z = verts[b + 2];
      final rx = r00 * x + r01 * y + r02 * z;
      final ry = r10 * x + r11 * y + r12 * z;
      final rz = r20 * x + r21 * y + r22 * z;
      final persp = cameraDist / (cameraDist - rz);
      sx[i] = cx + rx * unitScale * persp;
      sy[i] = cy + ry * unitScale * persp;
      vz[i] = rz;
    }

    // Key light from upper-left-front `(-0.42, -0.58, 0.70)`, rim fill from `(0.55, 0.25, 0.80)`.
    const lx = -0.42, ly = -0.58, lz = 0.70;
    // Halfway vector between key light and viewer `(0, 0, 1)`, normalized:
    const hx = -0.242, hy = -0.334, hz = 0.911;

    final visible = <_DrawnQuad>[];
    for (final f in mesh._faces) {
      // Rotate face normal into view space.
      final vnx = r00 * f.nx + r01 * f.ny + r02 * f.nz;
      final vny = r10 * f.nx + r11 * f.ny + r12 * f.nz;
      final vnz = r20 * f.nx + r21 * f.ny + r22 * f.nz;

      // Perspective backface culling: check screen-space signed area of `(v0, v1, v2)`.
      final ax = sx[f.v1] - sx[f.v0];
      final ay = sy[f.v1] - sy[f.v0];
      final bx = sx[f.v2] - sx[f.v0];
      final by = sy[f.v2] - sy[f.v0];
      if (ax * by - ay * bx <= 0) continue;

      final props = _palette[f.mat]!;
      final ndotl = math.max(0.0, vnx * lx + vny * ly + vnz * lz);
      final rim = math.max(0.0, vnx * 0.55 + vny * 0.20 + vnz * 0.45) * 0.18;
      final ndoth = math.max(0.0, vnx * hx + vny * hy + vnz * hz);
      final spec = math.pow(ndoth, props.shininess).toDouble() * props.specStrength;

      final diffuse = (0.48 + 0.54 * ndotl + rim) * f.ao;
      final base = props.color;
      final cr = ((base.r * diffuse + spec) * 255).round().clamp(0, 255);
      final cg = ((base.g * diffuse + spec * 0.97) * 255).round().clamp(0, 255);
      final cb = ((base.b * diffuse + spec * 0.90) * 255).round().clamp(0, 255);

      final avgZ = (vz[f.v0] + vz[f.v1] + vz[f.v2] + vz[f.v3]) * 0.25;
      visible.add(_DrawnQuad(avgZ, f.v0, f.v1, f.v2, f.v3, Color.fromARGB(255, cr, cg, cb)));
    }

    // Painter's algorithm: back-to-front by view-space Z.
    visible.sort((a, b) => a.depth.compareTo(b.depth));

    final fillPaint = Paint()..style = PaintingStyle.fill;
    final seamPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.55
      ..strokeJoin = StrokeJoin.round;

    final path = Path();
    for (final q in visible) {
      path
        ..reset()
        ..moveTo(sx[q.v0], sy[q.v0])
        ..lineTo(sx[q.v1], sy[q.v1])
        ..lineTo(sx[q.v2], sy[q.v2])
        ..lineTo(sx[q.v3], sy[q.v3])
        ..close();
      fillPaint.color = q.color;
      seamPaint.color = q.color;
      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, seamPaint);
    }
  }

  @override
  bool shouldRepaint(_VoxelTagPainter old) =>
      !identical(old.mesh, mesh) ||
      old.yaw != yaw ||
      old.pitch != pitch ||
      old.dark != dark ||
      old.showShadow != showShadow;
}
