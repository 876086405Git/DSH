// Where everything on the hive map is. The whole map is one honeycomb: a device is a
// few cells side by side, a link runs in the gaps between cells, and so does whatever
// is said. Pure geometry, worked out once for a size and a set of devices.

import 'dart:math';
import 'dart:ui';

/// A way along the gaps, as points with how far each is from the start.
class HivePath {
  HivePath._(this.points, this.links) : _at = [0] {
    for (var i = 1; i < points.length; i++) {
      _at.add(_at.last + (points[i] - points[i - 1]).distance);
    }
  }

  /// [corners] with every turn rounded.
  factory HivePath._through(List<Offset> corners, Set<int> links) {
    final points = [corners.first];
    for (var i = 1; i < corners.length - 1; i++) {
      final at = corners[i], from = Offset.lerp(at, corners[i - 1], 0.42)!, to = Offset.lerp(at, corners[i + 1], 0.42)!;
      for (var k = 0; k <= 5; k++) {
        final t = k / 5;
        points.add(Offset.lerp(Offset.lerp(from, at, t), Offset.lerp(at, to, t), t)!);
      }
    }
    if (corners.length > 1) points.add(corners.last);
    return HivePath._(points, links);
  }

  final List<Offset> points;
  final List<double> _at;

  /// The links it goes along.
  final Set<int> links;

  double get length => _at.last;

  Offset at(double distance) {
    if (points.length < 2) return points.first;
    final d = distance.clamp(0.0, length);
    var i = 1;
    while (i < points.length - 1 && _at[i] < d) {
      i++;
    }
    final span = _at[i] - _at[i - 1];
    return Offset.lerp(points[i - 1], points[i], span == 0 ? 0 : (d - _at[i - 1]) / span)!;
  }

  late final Path whole = part(0, length);

  Path part(double from, double to) {
    final start = at(from), path = Path()..moveTo(start.dx, start.dy);
    for (var i = 0; i < points.length; i++) {
      if (_at[i] > from && _at[i] < to) path.lineTo(points[i].dx, points[i].dy);
    }
    final end = at(to);
    return path..lineTo(end.dx, end.dy);
  }
}

/// A cell nobody is in; [fade] is how much of it shows this far from anybody.
typedef HiveGhost = ({Offset at, double fade, double edge});

/// One corner of the honeycomb.
class _Corner {
  _Corner(this.at);
  final Offset at;
  final next = <int>{};
  final devices = <int>{};
}

class HiveLayout {
  HiveLayout._(this.size, this.radius, [this._spread = 1]);

  final double _spread;

  final Size size;

  /// From a cell's middle to its corners.
  final double radius;
  final cells = <String, Offset>{};

  /// Where each device's name goes.
  final names = <Offset>[];
  final links = <HivePath>[];
  final ghosts = <HiveGhost>[];

  final _corners = <int, _Corner>{};
  final _cornersOf = <String, List<int>>{};
  final _deviceOf = <String, int>{};
  final _linkOf = <(int, int), int>{};
  final _routes = <(String, String), HivePath>{};

  static final _sqrt3 = sqrt(3);

  /// Where devices go, by how many there are, as parts of the map.
  static const _places = [
    [Offset(0.5, 0.44)],
    [Offset(0.3, 0.74), Offset(0.64, 0.26)],
    [Offset(0.24, 0.76), Offset(0.34, 0.3), Offset(0.78, 0.5)],
    [Offset(0.22, 0.8), Offset(0.32, 0.38), Offset(0.8, 0.56), Offset(0.72, 0.1)],
    [Offset(0.2, 0.82), Offset(0.3, 0.42), Offset(0.8, 0.66), Offset(0.78, 0.22), Offset(0.36, 0.06)],
    [
      Offset(0.18, 0.84),
      Offset(0.26, 0.46),
      Offset(0.62, 0.86),
      Offset(0.8, 0.5),
      Offset(0.72, 0.1),
      Offset(0.26, 0.08),
    ],
  ];

  /// A device's cells round its first one, as steps along the honeycomb.
  static const _comb = [(0, 0), (1, 0), (0, 1), (1, 1), (-1, 1), (2, 0), (1, -1), (0, -1), (2, -1), (-1, 0)];
  static const most = 10;

  /// [devices]: the cells of each, in order. [joined]: which devices are linked.
  ///
  /// [largest]: the biggest a cell gets; [spread]: how much of the map the devices are
  /// placed over, round its middle (a wide window keeps them together); [across]: how many
  /// cells' radii the map is wide, fewer for a hive of few cells so they are drawn larger.
  factory HiveLayout.of(
    Size size,
    List<List<String>> devices,
    List<(int, int)> joined, {
    double largest = 31,
    double spread = 1,
    double across = 15.2,
  }) {
    // A crowded hive has smaller cells.
    final most = min(size.width / across, largest > 31 ? size.height / 10 : double.infinity).clamp(22.0, largest);
    late HiveLayout layout;
    for (var part = 1.0; part > 0.5; part -= 0.08) {
      layout = HiveLayout._(size, most * part, spread).._grid();
      if (layout._place(devices)) break;
    }
    layout
      .._haunt()
      .._join(joined);
    return layout;
  }

  Offset _cell(int q, int r) => Offset(_sqrt3 * radius * (q + r / 2), 1.5 * radius * r);

  Offset _corner(Offset cell, int k) => cell + Offset.fromDirection(pi / 180 * (60 * k - 90), radius);

  /// Two names for the same corner never differ by more than a rounding.
  int _key(Offset at) => (at.dx + 0.013).round() * 100000 + (at.dy + 0.013).round();

  final _grounds = <Offset>[];

  void _grid() {
    final rows = (size.height / (1.5 * radius)).ceil() + 1;
    for (var r = -1; r <= rows; r++) {
      final shift = (r / 2).floor(), across = (size.width / (_sqrt3 * radius)).ceil() + 1;
      for (var c = -1; c <= across; c++) {
        final at = _cell(c - shift, r);
        _grounds.add(at);
        final keys = [for (var k = 0; k < 6; k++) _key(_corner(at, k))];
        for (var k = 0; k < 6; k++) {
          (_corners[keys[k]] ??= _Corner(_corner(at, k))).next
            ..add(keys[(k + 1) % 6])
            ..add(keys[(k + 5) % 6]);
        }
      }
    }
  }

  /// False when somebody had to be put where there was no room.
  bool _place(List<List<String>> devices) {
    final places = _places[min(devices.length, _places.length) - 1];
    final taken = <Offset>[];
    var fits = true;
    for (final (index, ids) in devices.indexed) {
      final steps = _comb.take(min(ids.length, most)).map((step) => _cell(step.$1, step.$2)).toList();
      final middle = steps.reduce((a, b) => a + b) / steps.length.toDouble();
      final place = places[index % places.length];
      final aim =
          Offset((0.5 + (place.dx - 0.5) * _spread) * size.width, (0.5 + (place.dy - 0.5) * _spread) * size.height) -
          middle;
      bool inside(Offset at) =>
          at.dx > radius + 4 &&
          at.dx < size.width - radius - 4 &&
          at.dy > radius + 2 &&
          at.dy < size.height - radius - 30;
      bool free(Offset at) => taken.every((other) {
        final apart = at - other;
        // Room for a name under whatever is above.
        return apart.distance > radius * 2.6 && (apart.dy.abs() > radius * 2.5 || apart.dx.abs() > radius * 3);
      });
      final order = [..._grounds]..sort((a, b) => (a - aim).distanceSquared.compareTo((b - aim).distanceSquared));
      Offset? pick(bool Function(Offset) suits) =>
          order.where((at) => steps.every((step) => suits(at + step))).firstOrNull;
      final fit = pick((each) => inside(each) && free(each)), at = fit ?? pick(inside) ?? order.first;
      if (fit == null) fits = false;
      final own = [for (final step in steps) at + step];
      for (final (n, id) in ids.take(most).indexed) {
        cells[id] = own[n];
        _deviceOf[id] = index;
        _cornersOf[id] = [for (var k = 0; k < 6; k++) _key(_corner(own[n], k))];
        for (final key in _cornersOf[id]!) {
          _corners[key]?.devices.add(index);
        }
      }
      taken.addAll(own);
      final low = own.map((each) => each.dy).reduce(max), bottom = own.where((each) => each.dy > low - 1);
      names.add(Offset(bottom.map((each) => each.dx).reduce((a, b) => a + b) / bottom.length, low + radius + 14));
    }
    return fits;
  }

  void _haunt() {
    for (final at in _grounds) {
      final near = cells.values.map((cell) => (cell - at).distance).fold(double.infinity, min);
      if (near < 1) continue;
      final edge = ((at.dy + 6) / 60).clamp(0.0, 1.0) * ((size.height + 4 - at.dy) / 60).clamp(0.0, 1.0);
      ghosts.add((at: at, fade: max(0.0, 1 - near / (radius * 6)) * edge, edge: edge));
    }
  }

  bool _named(Offset a, Offset b) => [0.0, 0.25, 0.5, 0.75, 1.0].any((t) {
    final at = Offset.lerp(a, b, t)!;
    return names.any((name) => (at.dx - name.dx).abs() < 42 && (at.dy - name.dy).abs() < 9);
  });

  void _join(List<(int, int)> joined) {
    Offset middle(int device) {
      final own = [
        for (final cell in cells.entries)
          if (_deviceOf[cell.key] == device) cell.value,
      ];
      return own.reduce((a, b) => a + b) / own.length.toDouble();
    }

    Set<int> comb(int device) => {
      for (final entry in _cornersOf.entries)
        if (_deviceOf[entry.key] == device) ...entry.value,
    };
    for (final (index, (a, b)) in joined.indexed) {
      final from = middle(a), line = middle(b) - from;
      final way = _walk(comb(a), comb(b), (v, w) {
        final corner = _corners[w]!, at = corner.at - from;
        final off = (line.dx * at.dy - line.dy * at.dx).abs() / max(1, line.distance);
        return 1 +
            off * 0.03 +
            (_named(_corners[v]!.at, corner.at) ? 30 : 0) +
            (_linkOf.containsKey(_edge(v, w)) ? 3 : 0) +
            (corner.devices.any((device) => device != a && device != b) ? 5 : 0) +
            (corner.at.dx < 6 || corner.at.dx > size.width - 6 || corner.at.dy < 2 || corner.at.dy > size.height - 2
                ? 20
                : 0);
      });
      for (var i = 1; i < way.length; i++) {
        _linkOf.putIfAbsent(_edge(way[i - 1], way[i]), () => index);
      }
      links.add(HivePath._through([for (final key in way) _corners[key]!.at], {index}));
    }
  }

  static (int, int) _edge(int a, int b) => a < b ? (a, b) : (b, a);

  /// The way from one cell to another: along the links, else round the cells between.
  HivePath route(String from, String to) => _routes[(from, to)] ??= () {
    final a = _cornersOf[from] ?? const [], b = _cornersOf[to] ?? const [];
    if (a.isEmpty || b.isEmpty) return HivePath._([cells[from] ?? cells[to] ?? Offset.zero], const {});
    final touching = a.any(b.contains);
    final way = _walk(
      touching ? {...a}.difference({...b}) : {...a},
      touching ? {...b}.difference({...a}) : {...b},
      (v, w) => _linkOf.containsKey(_edge(v, w))
          ? 0.25
          : _corners[v]!.devices.isNotEmpty && _corners[w]!.devices.isNotEmpty
          ? 1
          : 7,
    );
    return HivePath._through(
      [for (final key in way) _corners[key]!.at],
      {for (var i = 1; i < way.length; i++) ?_linkOf[_edge(way[i - 1], way[i])]},
    );
  }();

  /// The cheapest way from any of [from] to any of [to].
  List<int> _walk(Set<int> from, Set<int> to, double Function(int, int) cost) {
    final far = {for (final key in from) key: 0.0}, came = <int, int>{}, open = {...from};
    while (open.isNotEmpty) {
      final at = open.reduce((a, b) => far[a]! <= far[b]! ? a : b);
      if (to.contains(at)) {
        final way = [at];
        for (var before = came[at]; before != null; before = came[before]) {
          way.add(before);
        }
        return way.reversed.toList();
      }
      open.remove(at);
      for (final next in _corners[at]!.next) {
        if (!_corners.containsKey(next)) continue;
        final d = far[at]! + cost(at, next);
        if (d < (far[next] ?? double.infinity)) {
          far[next] = d;
          came[next] = at;
          open.add(next);
        }
      }
    }
    return [from.first];
  }

  String? hit(Offset at) => cells.entries.where((cell) => (cell.value - at).distance < radius).firstOrNull?.key;
}

/// A cell's outline, its corners rounded by [soft] of a side.
Path hiveHexagon(Offset at, double radius, {double soft = 0.26}) {
  final corners = [for (var k = 0; k < 6; k++) at + Offset.fromDirection(pi / 180 * (60 * k - 90), radius)];
  final path = Path();
  for (var k = 0; k < 6; k++) {
    final corner = corners[k], from = Offset.lerp(corner, corners[(k + 5) % 6], soft)!;
    final to = Offset.lerp(corner, corners[(k + 1) % 6], soft)!;
    k == 0 ? path.moveTo(from.dx, from.dy) : path.lineTo(from.dx, from.dy);
    path.quadraticBezierTo(corner.dx, corner.dy, to.dx, to.dy);
  }
  return path..close();
}
