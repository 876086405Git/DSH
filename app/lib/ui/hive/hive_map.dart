// The hive, drawn: every device a few cells of one honeycomb, every agent a cell. What
// is going on is read off it without words. A light runs round the cell of an agent at
// work and the cell fills as its task gets done; dots mean it was asked something; a
// mark in the corner, that it waits for the person. What agents say travels along the
// gaps to whoever it is for, and the ring where it arrives is the only big movement.
//
// Three layers: what stays, under the marks, and over them. Only the last two are
// painted again, and only while something moves.

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../chat/agent/agent_mark.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_doing.dart';
import 'hive_layout.dart';
import 'hive_motion.dart';

/// The few colours of the hive. Honey is its only one of its own: work and words.
class HiveTint {
  HiveTint._(this.dark, ThemeData theme)
    : honey = dark ? const Color(0xFFF0B548) : const Color(0xFFD9931A),
      accent = theme.colorScheme.primary,
      ink = theme.colorScheme.onSurfaceVariant,
      ghost = dark ? const Color(0xFFBECDFF) : const Color(0xFF425AA0),
      cell = dark ? const Color(0xF53E465E) : const Color(0xF7FFFFFF),
      plate = Colors.white.withValues(alpha: dark ? 0.055 : 0.5),
      rim = dark ? const Color(0x1FFFFFFF) : const Color(0x295064A0),
      shadow = dark ? const Color(0x59000000) : const Color(0x29324690),
      solid = dark ? const Color(0xFF262A36) : const Color(0xFFFBFCFF);

  factory HiveTint.of(BuildContext context) {
    final theme = Theme.of(context);
    return HiveTint._(theme.brightness == Brightness.dark, theme);
  }

  final bool dark;
  final Color honey;

  /// The person's: what is picked, what waits for them.
  final Color accent;
  final Color ink;
  final Color ghost;
  final Color cell;
  final Color plate;
  final Color rim;
  final Color shadow;

  /// Under words that float over the map.
  final Color solid;

  @override
  bool operator ==(Object other) =>
      other is HiveTint && other.dark == dark && other.accent == accent && other.ink == ink;

  @override
  int get hashCode => Object.hash(dark, accent, ink);
}

class HiveMap extends StatefulWidget {
  const HiveMap({
    super.key,
    required this.model,
    required this.height,
    this.picked,
    this.onPick,
    this.onPickDevice,
    this.roomy = false,
  });

  /// A wide window's map: bigger cells, the devices kept together in its middle.
  final bool roomy;

  final HiveModel model;
  final double height;

  /// The cell whose company stands out.
  final String? picked;
  final ValueChanged<String?>? onPick;
  final ValueChanged<int>? onPickDevice;

  /// Placeholder cell key for a connected device that currently reports zero agents.
  static String emptyCell(int deviceIndex) => '\x00empty:$deviceIndex';

  @override
  State<HiveMap> createState() => _HiveMapState();
}

class _HiveMapState extends State<HiveMap> with SingleTickerProviderStateMixin {
  final _motion = HiveMotion();
  late final Ticker _ticker = createTicker(_tick);
  var _seen = <String>{};
  Duration _since = Duration.zero;

  /// Cells settle for a moment after anything changed.
  double _settled = 900;
  HiveLayout? _layout;
  Object? _laidOut;

  @override
  void initState() {
    super.initState();
    _seen = {for (final event in widget.model.events) event.id};
    _ticker.start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion.still = AppMotion.reduced(context);
  }

  @override
  void didUpdateWidget(HiveMap old) {
    super.didUpdateWidget(old);
    if (identical(old.model, widget.model) && old.picked == widget.picked) return;
    final events = widget.model.events,
        fresh = [
          for (final event in events)
            if (!_seen.contains(event.id)) event,
        ];
    final back = events.length < _seen.length;
    if (back) _motion.clear();
    // A page full of news (it was away) is read from the list, not flown in.
    if (!back && fresh.length <= 6 && _layout != null) {
      for (final event in fresh) {
        _motion.show(event, _layout!);
      }
    }
    if (!back) {
      for (final cell in widget.model.cells.values) {
        final doing = cell.doing;
        if (doing == null || doing == old.model.cells[cell.id]?.doing || !hiveDoingShows(doing)) continue;
        _motion.note(cell.id, hiveDoingText(doing));
      }
    }
    if (back || fresh.isNotEmpty) _seen = {for (final event in events) event.id};
    if (widget.picked case final picked? when picked != old.picked) _motion.touch(picked);
    _wake();
  }

  void _wake() {
    _settled = _motion.now + 900;
    if (!_ticker.isActive) {
      _since = Duration(microseconds: (_motion.now * 1000).round());
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _motion.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    final picked = widget.picked, cells = widget.model.cells;
    _motion.tick((_since + elapsed).inMicroseconds / 1000, {
      for (final cell in cells.values) cell.id: _fill(cell),
    }, picked == null ? null : {picked, ...widget.model.matesOf(picked)});
    // Nobody at work and nothing on its way: the map rests.
    final works = !_motion.still && cells.values.any((cell) => cell.busy || cell.waiting || cell.asked);
    if (!works && picked == null && !_motion.moving && _motion.now > _settled) _ticker.stop();
  }

  static double _fill(HiveCell cell) => switch (cell.task) {
    null => 0,
    final task => (task.step + 0.35) / (max(1, task.steps.length) + 0.35),
  };

  HiveLayout _layOut(Size size) {
    final model = widget.model;
    final devices = [
      for (final index in Iterable<int>.generate(model.devices.length))
        [
          for (final cell in model.cells.values)
            if (cell.device == index) cell.id,
        ],
    ];
    final key = '$size ${widget.roomy} ${devices.join('|')}';
    if (_laidOut != key) {
      _laidOut = key;
      final shown = [
        for (final (index, ids) in devices.indexed) ids.isEmpty ? [HiveMap.emptyCell(index)] : ids,
      ];
      _layout = HiveLayout.of(
        size,
        shown,
        [for (var i = 1; i < devices.length; i++) (0, i)],
        // A few cells have the map to themselves: they are drawn larger.
        largest: widget.roomy
            ? 50
            : switch (model.cells.length) {
                <= 8 => 40,
                <= 14 => 35,
                _ => 31,
              },
        spread: widget.roomy ? 0.62 : 1,
        across: widget.roomy || model.cells.length > 14 ? 15.2 : 11.6,
      );
    }
    return _layout!;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), tint = HiveTint.of(context), model = widget.model;
    return SizedBox(
      height: widget.height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final layout = _layOut(Size(constraints.maxWidth, widget.height)), radius = layout.radius;
          // Where each device's cells lie, and how far they reach: the ground it stands on.
          final nests = <({Offset at, double reach})>[
            for (final index in Iterable<int>.generate(model.devices.length))
              if ([
                    for (final cell in model.cells.values)
                      if (cell.device == index) ?layout.cells[cell.id],
                    ?layout.cells[HiveMap.emptyCell(index)],
                  ]
                  case final spots when spots.isNotEmpty)
                () {
                  final at = spots.reduce((a, b) => a + b) / spots.length.toDouble();
                  return (at: at, reach: spots.map((spot) => (spot - at).distance).reduce(max) + radius * 2.3);
                }(),
          ];
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: RepaintBoundary(child: CustomPaint(painter: _Ground(layout, tint, nests))),
              ),
              Positioned.fill(
                child: RepaintBoundary(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onPick?.call(null),
                    child: CustomPaint(painter: _Under(layout, tint, _motion, model, widget.picked)),
                  ),
                ),
              ),
              for (final cell in model.cells.values)
                if (layout.cells[cell.id] case final at?)
                  Positioned(
                    left: at.dx - radius,
                    top: at.dy - radius,
                    width: radius * 2,
                    height: radius * 2,
                    child: _Mark(
                      cell: cell,
                      motion: _motion,
                      size: radius * 0.92,
                      label: hiveCellLabel(l10n, model, cell),
                      onTap: () => widget.onPick?.call(cell.id),
                    ),
                  ),
              for (var index = 0; index < model.devices.length; index++)
                if (layout.cells[HiveMap.emptyCell(index)] case final at?)
                  Positioned(
                    left: at.dx - radius,
                    top: at.dy - radius,
                    width: radius * 2,
                    height: radius * 2,
                    child: Semantics(
                      button: true,
                      label: '${model.devices[index].name}，${l10n.hiveConnected}',
                      excludeSemantics: true,
                      onTap: () => widget.onPickDevice?.call(index),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => widget.onPickDevice?.call(index),
                        child: Center(
                          child: Icon(
                            model.devices[index].mobile ? AppIcons.thisPhone : AppIcons.computer,
                            size: radius * 0.72,
                            color: tint.ink.withValues(alpha: 0.72),
                          ),
                        ),
                      ),
                    ),
                  ),
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(painter: _Over(layout, tint, _motion, model, theme.textTheme.labelSmall!)),
                  ),
                ),
              ),
              for (final (index, at) in layout.names.indexed)
                Positioned(
                  left: at.dx - 110,
                  top: at.dy - 13 + (radius - 31).clamp(0.0, 20.0) * 0.3,
                  width: 220,
                  height: 28,
                  child: Center(
                    child: _DeviceTag(
                      device: model.devices[index],
                      busy: model.cells.values.where((cell) => cell.device == index && cell.busy).length,
                      waiting: model.cells.values.any((cell) => cell.device == index && cell.waiting),
                      tint: tint,
                      onTap: () => widget.onPickDevice?.call(index),
                    ),
                  ),
                ),
              Positioned.fill(
                child: IgnorePointer(
                  child: ValueListenableBuilder(
                    valueListenable: _motion.captions,
                    builder: (context, captions, _) => Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (final caption in captions)
                          if (layout.cells[caption.cell] case final at?)
                            _Caption(key: ValueKey(caption.id), caption: caption, at: at, layout: layout, tint: tint),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A device's name under its cells, as a tag: what kind it is, what it is called, and how many
/// of its agents are at work.
class _DeviceTag extends StatelessWidget {
  const _DeviceTag({
    required this.device,
    required this.busy,
    required this.waiting,
    required this.tint,
    required this.onTap,
  });

  final HiveSource device;
  final int busy;
  final bool waiting;
  final HiveTint tint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context);
    final name = theme.textTheme.labelMedium?.copyWith(color: tint.ink, fontWeight: FontWeight.w600);
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: tint.plate,
            shape: StadiumBorder(side: BorderSide(color: tint.rim, width: 0.5)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 5,
              children: [
                Icon(device.mobile ? AppIcons.thisPhone : AppIcons.computer, size: 13, color: tint.ink),
                Flexible(
                  child: Text(
                    device.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                    style: name,
                  ),
                ),
                if (busy > 0)
                  Text(
                    '$busy ${l10n.hiveBusy}',
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                    style: AppType.tabular(name!.copyWith(color: tint.honey)),
                  ),
                // Somebody there waits for the person.
                if (waiting)
                  DecoratedBox(
                    decoration: ShapeDecoration(shape: const CircleBorder(), color: tint.accent),
                    child: const SizedBox.square(dimension: 6),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A cell in words, for a screen reader and the panel: who, where, doing what.
String hiveCellLabel(L10n l10n, HiveModel model, HiveCell cell) =>
    [cell.name, if (!cell.isYou) model.devices[cell.device].name, hiveCellState(l10n, cell)].join('，');

String hiveCellState(L10n l10n, HiveCell cell) {
  if (cell.isYou) return l10n.hiveOnline;
  if (cell.waiting) return l10n.hiveWaitsForYou;
  if (cell.task case final task?) return task.title;
  return cell.busy ? l10n.hiveBusy : l10n.hiveIdle;
}

class _Mark extends StatelessWidget {
  const _Mark({required this.cell, required this.motion, required this.size, required this.label, required this.onTap});

  final HiveCell cell;
  final HiveMotion motion;
  final double size;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: ListenableBuilder(
          listenable: motion,
          builder: (context, child) => Opacity(opacity: motion.shown(cell.id), child: child),
          child: AnimatedSlide(
            // Up a little, to make room for the dots.
            offset: Offset(0, cell.asked ? -0.18 : 0),
            duration: AppMotion.of(context, AppMotion.quick),
            curve: AppMotion.std,
            child: cell.isYou
                ? Icon(AppIcons.account, size: size, color: Theme.of(context).colorScheme.onSurfaceVariant)
                : AgentGlyph(id: cell.agent, label: cell.name, size: size),
          ),
        ),
      ),
    ),
  );
}

/// What never moves: the honeycomb, the links, the ground under each device.
class _Ground extends CustomPainter {
  _Ground(this.layout, this.tint, this.nests);

  final HiveLayout layout;
  final HiveTint tint;
  final List<({Offset at, double reach})> nests;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = layout.radius, line = Paint()..style = PaintingStyle.stroke;
    // A warm light under every device, so its cells are a place and not marks adrift.
    for (final nest in nests) {
      canvas.drawCircle(
        nest.at,
        nest.reach,
        Paint()
          ..shader = RadialGradient(
            colors: [
              tint.honey.withValues(alpha: tint.dark ? 0.13 : 0.17),
              tint.honey.withValues(alpha: tint.dark ? 0.05 : 0.07),
              tint.honey.withValues(alpha: 0),
            ],
            stops: const [0, 0.55, 1],
          ).createShader(Rect.fromCircle(center: nest.at, radius: nest.reach)),
      );
    }
    for (final ghost in layout.ghosts) {
      final alpha = (tint.dark ? 0.085 : 0.11) * ghost.fade;
      if (alpha <= 0.01) continue;
      canvas.drawPath(hiveHexagon(ghost.at, radius - 3), line..color = tint.ghost.withValues(alpha: alpha));
    }
    line
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = tint.ghost.withValues(alpha: tint.dark ? 0.22 : 0.24);
    for (final link in layout.links) {
      canvas.drawPath(link.whole, line);
    }
    final plate = Paint()..color = tint.plate;
    final shadow = Paint()
      ..color = tint.shadow
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5);
    for (final at in layout.cells.values) {
      canvas
        ..drawPath(hiveHexagon(at, radius + 2.5, soft: 0.2), plate)
        ..drawPath(hiveHexagon(at + const Offset(0, 3), radius - 3), shadow);
    }
  }

  @override
  bool shouldRepaint(_Ground old) => old.layout != layout || old.tint != tint;
}

class _Under extends CustomPainter {
  _Under(this.layout, this.tint, this.motion, this.model, this.picked) : super(repaint: motion);

  final HiveLayout layout;
  final HiveTint tint;
  final HiveMotion motion;
  final HiveModel model;
  final String? picked;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = layout.radius, now = motion.now;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    _rings(canvas, radius, now);
    motion.heat.forEach((index, heat) {
      if (heat > 0.02 && index < layout.links.length) {
        canvas.drawPath(layout.links[index].whole, line..color = tint.honey.withValues(alpha: heat * 0.55));
      }
    });
    if (picked case final picked? when layout.cells.containsKey(picked)) {
      line.color = tint.honey.withValues(alpha: 0.5);
      for (final mate in model.matesOf(picked)) {
        if (!layout.cells.containsKey(mate)) continue;
        final way = layout.route(picked, mate), shift = motion.still ? 0.0 : (now / 60) % 9;
        for (var at = shift; at < way.length; at += 9) {
          canvas.drawPath(way.part(at, min(at + 2, way.length)), line);
        }
      }
    }
    for (final cell in model.cells.values) {
      if (layout.cells[cell.id] case final at?) _cell(canvas, cell, at, radius, now);
    }
    for (var index = 0; index < model.devices.length; index++) {
      if (layout.cells[HiveMap.emptyCell(index)] case final at?) {
        final shape = hiveHexagon(at, radius - 3);
        canvas
          ..drawPath(shape, Paint()..color = tint.cell.withValues(alpha: tint.cell.a * 0.92))
          ..drawPath(
            shape,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeWidth = 0.8
              ..color = tint.rim,
          );
      }
    }
  }

  /// Words that arrived go out through the cells around, one ring after another.
  void _rings(Canvas canvas, double radius, double now) {
    if (motion.rings.isEmpty || motion.still) return;
    final fill = Paint(), line = Paint()..style = PaintingStyle.stroke;
    for (final ghost in layout.ghosts) {
      var glow = 0.0;
      for (final ring in motion.rings) {
        final from = layout.cells[ring.cell];
        if (from == null) continue;
        final age = (now - ring.start) / HiveMotion.ringSpan,
            off = ((ghost.at - from).distance - age * radius * 6) / radius;
        glow += exp(-off * off) * (1 - age) * 0.55 * ghost.edge;
      }
      if (glow < 0.02) continue;
      final path = hiveHexagon(ghost.at, radius - 3);
      canvas
        ..drawPath(path, fill..color = tint.honey.withValues(alpha: min(1, glow * 0.22)))
        ..drawPath(path, line..color = tint.honey.withValues(alpha: min(0.7, glow * 0.8)));
    }
  }

  void _cell(Canvas canvas, HiveCell cell, Offset at, double radius, double now) {
    final clear = motion.shown(cell.id), mine = picked == cell.id;
    final outer = radius - 3 + motion.kick(cell.id) * 2.6 + (mine ? 1.5 : 0), shape = hiveHexagon(at, outer);
    Color faded(Color color, [double alpha = 1]) => color.withValues(alpha: color.a * alpha * clear);
    canvas.drawPath(shape, Paint()..color = faded(tint.cell));

    final level = motion.level(cell.id), full = motion.finish(cell.id);
    if (level > 0.01 || full > 0) {
      canvas
        ..save()
        ..clipPath(shape);
      if (level > 0.01) {
        final top = at.dy + outer - level * outer * 2, honey = Path()..moveTo(at.dx - outer, at.dy + outer);
        for (var x = -outer; x <= outer; x += 4) {
          final wave = motion.still ? 0 : sin(x / 8 + now / 520 + at.dx) * 1.5;
          honey.lineTo(at.dx + x, top + wave);
        }
        honey
          ..lineTo(at.dx + outer, at.dy + outer)
          ..close();
        canvas.drawPath(honey, Paint()..color = faded(tint.honey, 0.28));
      }
      if (full > 0) canvas.drawPath(shape, Paint()..color = faded(tint.honey, 0.75 * full));
      canvas.restore();
    }

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = mine ? 2 : 0.8
      ..color = mine ? tint.accent : faded(tint.rim);
    canvas.drawPath(shape, line);
    if (cell.busy && !cell.waiting) {
      // At work: a light goes round the rim.
      final rim = shape.computeMetrics().first, length = rim.length, from = motion.still ? 0.0 : (now / 26) % length;
      line
        ..strokeWidth = 2
        ..color = faded(tint.honey, 0.95);
      canvas.drawPath(rim.extractPath(from, min(length, from + length * 0.2)), line);
      if (from > length * 0.8) canvas.drawPath(rim.extractPath(0, from - length * 0.8), line);
    }
  }

  @override
  bool shouldRepaint(_Under old) =>
      old.layout != layout || old.tint != tint || old.model != model || old.picked != picked;
}

class _Over extends CustomPainter {
  _Over(this.layout, this.tint, this.motion, this.model, this.letters) : super(repaint: motion);

  final HiveLayout layout;
  final HiveTint tint;
  final HiveMotion motion;
  final HiveModel model;
  final TextStyle letters;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = layout.radius, now = motion.now;
    for (final cell in model.cells.values) {
      final at = layout.cells[cell.id];
      if (at == null) continue;
      final clear = motion.shown(cell.id);
      if (cell.asked && !cell.waiting) {
        for (var i = 0; i < 3; i++) {
          final beat = (now / 1400 - i * 0.16) % 1, up = beat < 0.4 && !motion.still ? sin(beat / 0.4 * pi) : 0.0;
          canvas.drawCircle(
            at + Offset(-6.0 + i * 6, radius * 0.52 - up * 2),
            1.8,
            Paint()..color = tint.ink.withValues(alpha: clear * (0.5 + 0.5 * up)),
          );
        }
      }
      if (cell.waiting) {
        final corner = at + Offset(radius * 0.63, -radius * 0.53), beat = motion.still ? 1.0 : (now % 1800) / 1800;
        canvas
          ..drawCircle(corner, 6 + beat * 7, Paint()..color = tint.accent.withValues(alpha: clear * (1 - beat) * 0.35))
          ..drawCircle(corner, 6.5, Paint()..color = tint.accent.withValues(alpha: clear));
        final mark = TextPainter(
          text: TextSpan(
            text: '?',
            style: letters.copyWith(
              fontSize: 9.5,
              height: 1,
              fontWeight: FontWeight.w700,
              color: tint.solid.withValues(alpha: clear),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        mark
          ..paint(canvas, corner - Offset(mark.width / 2, mark.height / 2))
          ..dispose();
      }
    }
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final drop in motion.drops) {
      final at = drop.at(now), head = drop.path.at(at);
      for (var i = 0; i < 9; i++) {
        final to = max(0.0, at - i * 4.6);
        if (to <= 0) break;
        canvas.drawPath(
          drop.path.part(max(0, to - 4), to),
          line
            ..strokeWidth = 3.4 - i * 0.2
            ..color = tint.honey.withValues(alpha: 0.85 * pow(1 - i / 9, 1.5)),
        );
      }
      canvas
        ..drawCircle(
          head,
          6.5,
          Paint()
            ..color = tint.honey.withValues(alpha: 0.55)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        )
        ..drawCircle(head, 3.6, Paint()..color = Colors.white)
        ..drawCircle(
          head,
          3.6,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = tint.honey,
        );
    }
  }

  @override
  bool shouldRepaint(_Over old) => old.layout != layout || old.tint != tint || old.model != model;
}

/// What was just said, or the step just reached, over its cell for as long as it takes
/// to read.
class _Caption extends StatefulWidget {
  const _Caption({super.key, required this.caption, required this.at, required this.layout, required this.tint});

  final HiveCaption caption;
  final Offset at;
  final HiveLayout layout;
  final HiveTint tint;

  @override
  State<_Caption> createState() => _CaptionState();
}

class _CaptionState extends State<_Caption> with SingleTickerProviderStateMixin {
  static const _width = 168.0;
  late final _life = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: widget.caption.note ? 2200 : 3000),
  )..forward();
  late final _in = CurvedAnimation(
    parent: _life,
    curve: const Interval(0, 0.1, curve: AppMotion.enter),
  );
  late final _out = CurvedAnimation(parent: _life, curve: const Interval(0.88, 1));

  @override
  void dispose() {
    _in.dispose();
    _out.dispose();
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), tint = widget.tint, note = widget.caption.note, radius = widget.layout.radius;
    // On the side where it covers nobody.
    bool crowded(double side) => widget.layout.cells.values.any((other) {
      final apart = other - widget.at;
      return apart.dx.abs() < _width / 2 + radius * 0.6 &&
          apart.dy * side > radius * 0.5 &&
          apart.dy * side < radius * 3;
    });
    final below = widget.at.dy < radius * 2.6 || (crowded(-1) && !crowded(1));
    final left = (widget.at.dx - _width / 2).clamp(4.0, max(4.0, widget.layout.size.width - _width - 4)).toDouble();
    final words = AnimatedBuilder(
      animation: _life,
      builder: (context, child) => Opacity(
        opacity: (_in.value - _out.value).clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, (1 - _in.value) * 8 - _out.value * 4),
          child: Transform.scale(scale: 0.88 + 0.12 * _in.value, child: child),
        ),
      ),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: tint.solid,
          shape: RoundedSuperellipseBorder(
            borderRadius: const BorderRadius.all(Radius.circular(13)),
            side: BorderSide(color: tint.rim, width: 0.5),
          ),
          shadows: [BoxShadow(color: tint.shadow, blurRadius: 18, offset: const Offset(0, 6))],
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 10, vertical: note ? 4 : 6),
          child: Text(
            widget.caption.text,
            maxLines: note ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: note
                ? theme.textTheme.labelSmall?.copyWith(color: tint.honey, fontWeight: FontWeight.w600)
                : theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface, height: 1.35),
          ),
        ),
      ),
    );
    return Positioned(
      left: left,
      width: _width,
      top: below ? widget.at.dy + radius + 5 : null,
      bottom: below ? null : widget.layout.size.height - widget.at.dy + radius + 3,
      child: Align(alignment: Alignment(((widget.at.dx - left) / _width * 2 - 1).clamp(-1.0, 1.0), 0), child: words),
    );
  }
}
