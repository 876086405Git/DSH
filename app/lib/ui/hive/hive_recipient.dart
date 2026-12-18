// Whom the next words are for, picked on a dial: the room's members key at the top right,
// held, opens a quarter circle out of the corner. It has two rings: the marks on the inner
// one, the names along the outer one. The finger slides along it and a lit sector follows,
// leaning to whoever is nearest; lifting the finger picks. A plain tap on the key stays what
// it was (the members). Held and let go without sliding, the dial stays open to be tapped.
//
// ```
//                         (✳ ◉ ◌)   the key
//        大    ◌   ·
//      家   ✳        ·
//    C   ╭───╮
//   o    │ ◉ │                      the sector under the finger
//  d  e x╰───╯
// ```

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';

import '../../feel/feel.dart';
import '../chat/agent/agent_mark.dart';
import '../common/progressive_blur.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_map.dart' show HiveTint;

/// One who can be spoken to; [id] null is everybody.
typedef HiveRecipient = ({String? id, String agent, String name});

/// Where the lit sector is, and how lit.
typedef _Focus = ({double angle, double lit});

class HiveDial extends StatefulWidget {
  const HiveDial({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    required this.child,
    this.onTap,
    this.semanticLabel,
    this.most = 5,
    this.onMore,
    this.moreLabel = '',
  });

  /// Everybody first, then each member.
  final List<HiveRecipient> options;
  final String? selected;
  final ValueChanged<String?> onChanged;

  /// A plain tap on the key.
  final VoidCallback? onTap;

  /// How many places the dial has. With more to choose from than that, its last place is
  /// "more" ([moreLabel]), which leads to [onMore]: everybody, with room for what each is at.
  final int most;
  final VoidCallback? onMore;
  final String moreLabel;
  final String? semanticLabel;
  final Widget child;

  @override
  State<HiveDial> createState() => _HiveDialState();
}

class _HiveDialState extends State<HiveDial> with TickerProviderStateMixin {
  static const _item = 38.0;

  /// Half the width of the ring the marks are on, and of the ring the names are on.
  static const _marks = 23.0, _names = 12.0;

  /// From the line to the left of the key round to the line under it, a little short of both.
  static const _from = 4 * math.pi / 180, _to = 86 * math.pi / 180;

  /// How long a press is a tap; after it the finger is choosing.
  static const _hold = Duration(milliseconds: 180);

  /// Out in one breath, landing softly.
  static final _spring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 360),
    bounce: 0.22,
  );

  final _portal = OverlayPortalController();
  late final _open = AnimationController.unbounded(vsync: this, value: 0);

  /// The sector follows the finger a breath behind it, so it glides where the finger jumps.
  late final Ticker _follow = createTicker(_ease);
  final _focus = ValueNotifier<_Focus>((angle: 0, lit: 0));
  Duration _last = Duration.zero;

  /// Where the sector is drawn to; null with the finger off the dial.
  double? _aim;
  Timer? _holding;
  Offset? _downAt;
  bool _down = false;
  bool _sliding = false;
  bool _moved = false;
  int? _over;
  final _glyphs = <String, List<TextPainter>>{};

  /// The names or the type may have changed: laid out anew when the dial is next built.
  bool _stale = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _stale = true;
  }

  @override
  void didUpdateWidget(HiveDial old) {
    super.didUpdateWidget(old);
    _stale = true;
  }

  @override
  void dispose() {
    _holding?.cancel();
    _follow.dispose();
    _open.dispose();
    _focus.dispose();
    _forgetGlyphs();
    super.dispose();
  }

  void _forgetGlyphs() {
    for (final glyph in _glyphs.values.expand((each) => each)) {
      glyph.dispose();
    }
    _glyphs.clear();
  }

  /// The last place when not everybody has one.
  static const _more = '\u0000more';

  /// Who is on the dial: all, or the first of them, whoever is picked now, and "more".
  List<HiveRecipient> get _shown {
    final all = widget.options;
    if (all.length <= widget.most || widget.onMore == null) return all;
    final on = all.take(widget.most - 1).toList();
    if (all.skip(widget.most - 1).where((each) => each.id == widget.selected).firstOrNull case final picked?) {
      on.last = picked;
    }
    return [...on, (id: _more, agent: '', name: widget.moreLabel)];
  }

  int get _count => _shown.length;

  /// Wide enough that neighbours do not touch, and no wider.
  double get _radius => math.max(78, (_count - 1) * (_item + 4) / (_to - _from));

  /// The outer edge of the whole dial.
  double get _reach => _radius + _marks + _names * 2;

  /// The angle between two neighbours.
  double get _step => _count == 1 ? _to - _from : (_to - _from) / (_count - 1);

  double _angleOf(int index) => _count == 1 ? (_from + _to) / 2 : _from + _step * index;

  Offset _centre({RenderObject? ancestor}) {
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(box.size.center(Offset.zero), ancestor: ancestor);
  }

  void _show() {
    if (_portal.isShowing && _open.value > 0.5) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _portal.show();
    if (AppMotion.reduced(context)) {
      _open.value = 1;
    } else {
      unawaited(_open.animateWith(SpringSimulation(_spring, _open.value, 1, 0)));
    }
  }

  /// Away; after a pick it waits a moment first, so the eye sees where the sector landed.
  void _hide({bool picked = false}) {
    _aim = picked ? _aim : null;
    _over = null;
    _sliding = false;
    if (!_portal.isShowing) return;
    if (!picked) _wake();
    if (AppMotion.reduced(context)) {
      _open.value = 0;
      return _gone();
    }
    _open
        .animateBack(
          0,
          duration: picked ? const Duration(milliseconds: 280) : AppMotion.quick,
          curve: picked ? const Interval(0.4, 1, curve: AppMotion.exit) : AppMotion.exit,
        )
        .whenCompleteOrCancel(_gone);
  }

  void _gone() {
    if (!mounted || _open.value > 0.01) return;
    _portal.hide();
    _aim = null;
    _focus.value = (angle: _focus.value.angle, lit: 0);
  }

  void _pick(int index) {
    final id = _shown[index].id;
    _aim = _angleOf(index);
    _wake();
    if (id == _more) {
      Feel.tap();
      _hide(picked: true);
      return widget.onMore!();
    }
    if (id != widget.selected) {
      Feel.tap();
      widget.onChanged(id);
    }
    _hide(picked: true);
  }

  /// Who is at [at] on the dial; null off it.
  int? _hit(Offset at) {
    final off = at - _centre(), far = off.distance;
    // 0 to the left of the key, a quarter turn straight under it.
    final angle = math.atan2(off.dy, -off.dx);
    if (far < _radius - _marks - 22 || far > _reach + 44 || angle < _from - 0.4 || angle > _to + 0.4) return null;
    return _count == 1 ? 0 : ((angle - _from) / _step).round().clamp(0, _count - 1);
  }

  void _slide(Offset at) {
    final over = _hit(at), off = at - _centre();
    if (over == null) {
      _aim = null;
    } else {
      // Half way between the finger and whoever is nearest: it follows, and it settles.
      final angle = math.atan2(off.dy, -off.dx).clamp(_from, _to);
      _aim = angle + (_angleOf(over) - angle) * 0.5;
    }
    _wake();
    if (over != _over) {
      _over = over;
      if (over != null) Feel.tick();
    }
  }

  void _wake() {
    if (_follow.isActive) return;
    _last = Duration.zero;
    unawaited(_follow.start());
  }

  void _ease(Duration elapsed) {
    final dt = ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = elapsed;
    final aim = _aim, now = _focus.value;
    final lit = now.lit + ((aim == null ? 0 : 1) - now.lit) * (1 - math.exp(-dt / 0.06));
    // Coming up, it is under the finger at once; after that it travels.
    final angle = aim == null
        ? now.angle
        : now.lit < 0.04
        ? aim
        : now.angle + (aim - now.angle) * (1 - math.exp(-dt / 0.045));
    final still = (aim == null || (aim - angle).abs() < 0.002) && (lit - (aim == null ? 0 : 1)).abs() < 0.01;
    _focus.value = still ? (angle: aim ?? angle, lit: aim == null ? 0 : 1) : (angle: angle, lit: lit);
    if (still) _follow.stop();
  }

  void _pointerDown(PointerDownEvent event) {
    setState(() => _down = true);
    _downAt = event.position;
    _moved = false;
    _holding?.cancel();
    if (_portal.isShowing) {
      _sliding = true;
      return _slide(event.position);
    }
    _holding = Timer(_hold, () {
      _holding = null;
      if (!mounted || !_down) return;
      Feel.press();
      _show();
      _sliding = true;
    });
  }

  void _pointerMove(PointerMoveEvent event) {
    if ((event.position - (_downAt ?? event.position)).distance > 10) _moved = true;
    if (_sliding && _moved) _slide(event.position);
  }

  void _pointerUp(PointerUpEvent event) {
    setState(() => _down = false);
    if (_holding != null) {
      _holding!.cancel();
      _holding = null;
      if (!_moved) widget.onTap?.call();
      return;
    }
    if (!_sliding) return;
    _sliding = false;
    // Held and let go where it was: the dial stays, to be tapped.
    if (!_moved) return;
    final over = _over;
    over == null ? _hide() : _pick(over);
  }

  /// [name] letter by letter, as it goes along the ring; cut short where it would run into its neighbour.
  List<TextPainter> _letters(String name, TextStyle style, double room) {
    final key = '$name ${style.color?.toARGB32()} ${room.round()}';
    return _glyphs[key] ??= () {
      TextPainter letter(String text) => TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      final letters = [for (final each in name.characters) letter(each)];
      double width() => letters.fold(0, (sum, each) => sum + each.width);
      if (width() <= room) return letters;
      final dots = letter('…');
      while (letters.length > 1 && width() + dots.width > room) {
        letters.removeLast().dispose();
      }
      return letters..add(dots);
    }();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.semanticLabel,
    onTap: widget.onTap,
    onLongPress: _show,
    child: OverlayPortal(
      controller: _portal,
      overlayChildBuilder: _dial,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _pointerDown,
        onPointerMove: _pointerMove,
        onPointerUp: _pointerUp,
        onPointerCancel: (_) {
          _holding?.cancel();
          _holding = null;
          setState(() => _down = false);
          _hide();
        },
        child: AnimatedScale(
          scale: _down ? 0.94 : 1,
          duration: AppMotion.of(context, AppMotion.press),
          curve: AppMotion.std,
          // The key's own tap is taken here: a press may turn into a slide.
          child: IgnorePointer(child: widget.child),
        ),
      ),
    ),
  );

  Widget _dial(BuildContext overlayContext) {
    final theme = Theme.of(overlayContext), scheme = theme.colorScheme, tint = HiveTint.of(overlayContext);
    final radius = _radius, reach = _reach;
    if (_stale) {
      _stale = false;
      _forgetGlyphs();
    }
    final fill = tint.dark ? scheme.surfaceContainerHigh : scheme.surfaceContainerLowest;
    // Real glass where the theme blurs; the plain surface where it does not.
    final glass =
        DshSurfaces.of(overlayContext).blurEnabled && !(MediaQuery.maybeHighContrastOf(overlayContext) ?? false);
    final name = theme.textTheme.labelMedium!.copyWith(
      fontWeight: FontWeight.w600,
      fontSize: 12 * MediaQuery.textScalerOf(overlayContext).scale(1).clamp(1.0, 1.2),
      letterSpacing: 0,
      height: 1,
    );
    // What each name has of the outer ring, less a little air.
    final room = _step * (radius + _marks + _names) - 8;
    final names = [
      for (final option in _shown)
        (
          plain: _letters(
            option.name,
            name.copyWith(color: option.id == widget.selected ? scheme.primary : scheme.onSurfaceVariant),
            room,
          ),
          lit: _letters(option.name, name.copyWith(color: scheme.onSurface), room),
        ),
    ];
    return LayoutBuilder(
      builder: (layoutContext, constraints) {
        // OverlayPortal lays out inside the nearest Overlay (a nested pane Navigator on desktop),
        // so convert the key centre into that Overlay's coordinate space rather than root globals.
        final overlayBox = Overlay.of(context).context.findRenderObject() as RenderBox?;
        final hasOverlay = overlayBox != null && overlayBox.hasSize;
        final centre = _centre(ancestor: hasOverlay ? overlayBox : null);
        final biggest = constraints.biggest;
        final size = biggest.isFinite && !biggest.isEmpty
            ? biggest
            : (hasOverlay && !overlayBox.size.isEmpty ? overlayBox.size : MediaQuery.sizeOf(layoutContext));
        _DialPainter layer(_DialLayer which) => _DialPainter(
          layer: which,
          centre: centre,
          radius: radius,
          marks: _marks,
          names: _names,
          from: _from,
          to: _to,
          step: _step,
          angles: [for (var i = 0; i < _count; i++) _angleOf(i)],
          letters: names,
          open: _open.value,
          focus: _focus.value,
          fill: fill,
          rim: Colors.white.withValues(alpha: tint.dark ? 0.16 : 0.7),
          line: scheme.onSurface.withValues(alpha: tint.dark ? 0.1 : 0.07),
          thumb: scheme.primary,
        );
        return Stack(
          children: [
            // The page steps back where the dial is: blurred and dimmed out of the corner, clear again
            // further off. A tap on a name picks as a tap on its mark does; anywhere else puts the dial away.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  final at = _hit(details.globalPosition);
                  at == null ? _hide() : _pick(at);
                },
                child: AnimatedBuilder(
                  animation: _open,
                  builder: (context, _) {
                    final shown = _open.value.clamp(0.0, 1.0);
                    return Stack(
                      children: [
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: centre.dy + reach + 110,
                          child: ProgressiveBlur(
                            direction: AxisDirection.up,
                            height: centre.dy + reach + 110,
                            maxSigma: 12,
                            intensity: shown,
                          ),
                        ),
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: Alignment(centre.dx / size.width * 2 - 1, centre.dy / size.height * 2 - 1),
                                radius: (reach + 190) / size.shortestSide,
                                colors: [
                                  Colors.black.withValues(alpha: (tint.dark ? 0.5 : 0.24) * shown),
                                  Colors.black.withValues(alpha: (tint.dark ? 0.26 : 0.1) * shown),
                                  Colors.black.withValues(alpha: 0),
                                ],
                                stops: const [0, 0.6, 1],
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            // The dial: its shadow, glass over the blurred page, then its rim, the lit sector and the names.
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_open, _focus]),
                  builder: (context, _) => Stack(
                    fit: StackFit.expand,
                    children: [
                      CustomPaint(painter: layer(_DialLayer.shadow)),
                      if (glass)
                        ClipPath(
                          clipper: _BandClipper(layer(_DialLayer.fill)),
                          child: BackdropFilter(
                            filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                            child: ColoredBox(
                              color: fill.withValues(alpha: (tint.dark ? 0.62 : 0.72) * _open.value.clamp(0.0, 1.0)),
                            ),
                          ),
                        )
                      else
                        CustomPaint(painter: layer(_DialLayer.fill)),
                      CustomPaint(painter: layer(_DialLayer.over)),
                    ],
                  ),
                ),
              ),
            ),
            for (final (index, option) in _shown.indexed)
              AnimatedBuilder(
                animation: Listenable.merge([_open, _focus]),
                builder: (context, child) {
                  final out = _DialPainter.outAt(_open.value), focus = _focus.value;
                  // They ride the dial's leading edge out of the key, each stopping at its own place.
                  final angle = math.min(_angleOf(index), _from + (_to - _from) * out.sweep);
                  final near = focus.lit * math.exp(-math.pow((focus.angle - _angleOf(index)) / (_step * 0.6), 2));
                  final spot = centre + Offset(-math.cos(angle), math.sin(angle)) * radius * out.grown;
                  return Positioned(
                    left: spot.dx - _item / 2,
                    top: spot.dy - _item / 2,
                    child: Opacity(
                      opacity: out.shown,
                      child: Transform.scale(scale: (0.7 + 0.3 * out.grown) * (1 + 0.16 * near), child: child),
                    ),
                  );
                },
                child: _Choice(
                  option: option,
                  size: _item,
                  selected: option.id == widget.selected,
                  onTap: () => _pick(index),
                ),
              ),
          ],
        );
      },
    );
  }
}

enum _DialLayer { shadow, fill, over }

/// The dial: a quarter of two rings out of the corner. Painted in layers, so glass can lie
/// between its shadow and what is drawn on it.
class _DialPainter extends CustomPainter {
  _DialPainter({
    required this.layer,
    required this.centre,
    required this.radius,
    required this.marks,
    required this.names,
    required this.from,
    required this.to,
    required this.step,
    required this.angles,
    required this.letters,
    required this.open,
    required this.focus,
    required this.fill,
    required this.rim,
    required this.line,
    required this.thumb,
  });

  final _DialLayer layer;
  final Offset centre;
  final double radius;
  final double marks;
  final double names;
  final double from;
  final double to;
  final double step;
  final List<double> angles;
  final List<({List<TextPainter> plain, List<TextPainter> lit})> letters;
  final double open;
  final _Focus focus;
  final Color fill;
  final Color rim;
  final Color line;
  final Color thumb;

  /// How far out the dial is at [open]: how much of its size it has, how much of the quarter
  /// it sweeps, how much of it shows.
  static ({double grown, double sweep, double shown}) outAt(double open) => (
    grown: 0.62 + 0.38 * open,
    sweep: Curves.easeOut.transform(open.clamp(0.0, 1.0)) * 0.72 + open.clamp(0.0, 1.0) * 0.28,
    shown: Curves.easeOut.transform((open * 1.6).clamp(0.0, 1.0)),
  );

  /// A piece of a ring from [inner] to [outer] between two angles, its corners rounded. Angles
  /// run from the left of the key down; the canvas counts from the right, clockwise.
  Path _sector(double inner, double outer, double a, double b, double corner) {
    corner = math.min(corner, math.min((outer - inner) / 2, (b - a) * inner / 2));
    Offset on(double r, double angle) => centre + Offset(-math.cos(angle), math.sin(angle)) * r;
    final round = Radius.circular(corner), out = corner / outer, into = corner / inner;
    return Path()
      ..moveTo(on(outer, a + out).dx, on(outer, a + out).dy)
      ..arcTo(Rect.fromCircle(center: centre, radius: outer), math.pi - a - out, -(b - a - out * 2), false)
      ..arcToPoint(on(outer - corner, b), radius: round, clockwise: false)
      ..lineTo(on(inner + corner, b).dx, on(inner + corner, b).dy)
      ..arcToPoint(on(inner, b - into), radius: round, clockwise: false)
      ..arcTo(Rect.fromCircle(center: centre, radius: inner), math.pi - b + into, b - a - into * 2, false)
      ..arcToPoint(on(inner + corner, a), radius: round, clockwise: false)
      ..lineTo(on(outer - corner, a).dx, on(outer - corner, a).dy)
      ..arcToPoint(on(outer, a + out), radius: round, clockwise: false)
      ..close();
  }

  ({double grown, double sweep, double shown}) get _out => outAt(open);

  double get _edge => from + (to - from) * _out.sweep;

  /// The whole dial's outline as far as it is out.
  Path outline() {
    final far = radius * _out.grown, air = (19 + 7) / far;
    return _sector(far - marks, far + marks + names * 2, from - air, _edge + air, 18);
  }

  void _write(Canvas canvas, List<TextPainter> name, double at, double far) {
    final width = name.fold<double>(0, (sum, each) => sum + each.width);
    var along = -width / 2;
    for (final letter in name) {
      final angle = at + (along + letter.width / 2) / far;
      final spot = centre + Offset(-math.cos(angle), math.sin(angle)) * far;
      canvas
        ..save()
        ..translate(spot.dx, spot.dy)
        // Heads to the key, feet to the page: upright under the key, on its side to the left of it.
        ..rotate(math.pi / 2 - angle);
      letter.paint(canvas, Offset(-letter.width / 2, -letter.height / 2));
      canvas.restore();
      along += letter.width;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (open <= 0.01) return;
    final out = _out, path = outline(), far = radius * out.grown;
    switch (layer) {
      case _DialLayer.shadow:
        canvas.drawPath(
          path.shift(const Offset(0, 10)),
          Paint()
            ..color = Colors.black.withValues(alpha: 0.2 * out.shown)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22),
        );
      case _DialLayer.fill:
        canvas.drawPath(path, Paint()..color = fill.withValues(alpha: out.shown));
      case _DialLayer.over:
        final bounds = path.getBounds();
        // A lit edge, brighter where the light comes from.
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..shader = ui.Gradient.linear(bounds.topLeft, bounds.bottomRight, [
              rim.withValues(alpha: rim.a * out.shown),
              rim.withValues(alpha: rim.a * 0.25 * out.shown),
            ]),
        );
        canvas
          ..save()
          ..clipPath(path);
        // Between the marks and the names, a hair.
        canvas.drawCircle(
          centre,
          far + marks,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = line.withValues(alpha: line.a * out.shown),
        );
        if (focus.lit > 0.01) {
          final half = math.min(step / 2, 26 / far) - 1.5 / far;
          final lit = _sector(far - marks + 3, far + marks + names * 2 - 3, focus.angle - half, focus.angle + half, 11);
          canvas
            ..drawPath(lit, Paint()..color = thumb.withValues(alpha: 0.15 * focus.lit))
            ..drawPath(
              lit,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.2
                ..color = thumb.withValues(alpha: 0.4 * focus.lit),
            );
        }
        canvas.saveLayer(bounds, Paint()..color = Colors.white.withValues(alpha: out.shown));
        for (final (index, name) in letters.indexed) {
          final at = math.min(angles[index], _edge), ring = far + marks + names;
          final near = focus.lit * math.exp(-math.pow((focus.angle - angles[index]) / (step * 0.6), 2));
          _write(canvas, name.plain, at, ring);
          if (near > 0.02) {
            canvas.saveLayer(bounds, Paint()..color = Colors.white.withValues(alpha: near.clamp(0.0, 1.0)));
            _write(canvas, name.lit, at, ring);
            canvas.restore();
          }
        }
        canvas
          ..restore()
          ..restore();
    }
  }

  @override
  bool shouldRepaint(_DialPainter old) =>
      old.open != open ||
      old.focus != focus ||
      old.centre != centre ||
      old.radius != radius ||
      old.fill != fill ||
      old.letters != letters;
}

class _BandClipper extends CustomClipper<Path> {
  _BandClipper(this.band);

  final _DialPainter band;

  @override
  Path getClip(Size size) => band.open <= 0.01 ? Path() : band.outline();

  @override
  bool shouldReclip(_BandClipper old) => band.shouldRepaint(old.band);
}

/// Everybody, or one agent's mark: bare, without the tile it has elsewhere. On the ring a tile
/// would be a square in a round thing, and quarrel with the sector that lights up around it.
class _Face extends StatelessWidget {
  const _Face(this.who, {required this.size});

  final HiveRecipient who;
  final double size;

  @override
  Widget build(BuildContext context) => who.id == null || who.agent.isEmpty
      ? Icon(
          who.id == null ? AppIcons.team : AppIcons.more,
          size: size,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        )
      : AgentGlyph(id: who.agent, label: who.name, size: size);
}

class _Choice extends StatelessWidget {
  const _Choice({required this.option, required this.size, required this.selected, required this.onTap});

  final HiveRecipient option;
  final double size;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: option.name,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox.square(
          dimension: size,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              shape: CircleBorder(side: selected ? BorderSide(color: scheme.primary, width: 1.5) : BorderSide.none),
            ),
            child: Center(child: _Face(option, size: size * 0.63)),
          ),
        ),
      ),
    );
  }
}
