// 过去一年的对话, under the month of bubbles in 来过的日子 (visit_calendar.dart):
// a square a day, deeper the more turns you had with DSH Go that day
// (lib/state/talk_days_state.dart), the way GitHub draws contributions — a
// column a week, the week's first day at the top, today at the foot of the
// right-hand column, the year scrolling back to the left.
//
// It opens on a ripple: the squares come up from today outwards, a stone
// dropped in the sea. Talked since you last looked, and today's square deepens
// in front of you while the year's count rolls on. Tap a square, or hold and
// slide across them, and the count above rolls to that day's. The first time,
// the turns from before counting began are read back (talk_backfill.dart) and
// the squares deepen as they come in.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../performance/refresh_rate.dart';
import '../../state/talk_backfill.dart';
import '../../state/talk_days_state.dart';
import '../../state/visit_days_state.dart';
import '../common/edge_fade.dart' show EdgeFadeMask;
import '../common/pressable.dart';
import '../common/sliding_number.dart';
import '../theme/theme.dart';

/// The year as GitHub lays it out: [weeks] columns of seven days, the week's
/// first day at the top, the last column holding today. Squares are numbered
/// down each column, then across.
@immutable
class HeatYear {
  factory HeatYear(DateTime today, {required int firstDayOfWeek, int weeks = 53}) {
    final row = (today.weekday % 7 - firstDayOfWeek) % 7;
    return HeatYear._(DateTime(today.year, today.month, today.day - row - (weeks - 1) * 7), weeks, (weeks - 1) * 7 + row);
  }

  const HeatYear._(this.start, this.weeks, this.today);

  /// The top left square's day.
  final DateTime start;
  final int weeks;

  /// Today's square, the last one drawn.
  final int today;

  DateTime dayAt(int square) => DateTime(start.year, start.month, start.day + square);
}

/// The turns that fill a square: the 90th percentile of the days talked, and
/// at least four, so a day of one turn stays pale. A day or two of long
/// sessions doesn't wash every other day out.
int heatCap(Iterable<int> turns) {
  final talked = [for (final n in turns) if (n > 0) n]..sort();
  if (talked.isEmpty) return 4;
  return math.max(4, talked[math.max(0, (talked.length * 0.9).ceil() - 1)]);
}

/// How deep a day's square is: 0 for no turns, then 1 to 4 against [cap].
int heatShade(int turns, int cap) => turns <= 0 ? 0 : math.min(4, (4 * turns / cap).ceil());

/// The five shades, palest (no turns) first: the theme's primary, deepening.
List<Color> heatColors(ColorScheme scheme) => [
  scheme.onSurface.withValues(alpha: scheme.brightness == Brightness.dark ? 0.09 : 0.065),
  for (final a in const [0.28, 0.5, 0.74, 1.0]) scheme.primary.withValues(alpha: a),
];

const _gap = 3.0;

/// The weekday letters' column, which stays put while the year scrolls.
const _dowWidth = 18.0;
const _monthRow = 18.0;

/// Room around the squares for a picked one to grow into.
const _pad = 4.0;

/// The ripple: how far behind its neighbour nearer today a square starts, and
/// how long one takes to come up.
const _step = 20.0;
const _rise = 520.0;

/// The whole ripple, ms: out to the far corner of the year, and up.
final _span = math.sqrt(53 * 53 + 7 * 7) * _step + _rise;

class TalkHeatmap extends ConsumerStatefulWidget {
  const TalkHeatmap({super.key});

  @override
  ConsumerState<TalkHeatmap> createState() => _TalkHeatmapState();
}

class _TalkHeatmapState extends ConsumerState<TalkHeatmap> with TickerProviderStateMixin {
  /// The squares coming up, 0 to 1 across [_span].
  late final _ripple = AnimationController(vsync: this, duration: Duration(milliseconds: _span.ceil()));

  /// Today's square deepening.
  late final _grow = AnimationController(vsync: this, duration: const Duration(milliseconds: 900), value: 1);

  /// A square picked, or let go.
  late final _pick = AnimationController(vsync: this, duration: AppMotion.thumbCurve.duration, value: 1);
  late final _picking = CurvedAnimation(parent: _pick, curve: AppMotion.thumbCurve);
  final _scroll = ScrollController();
  final _key = GlobalKey();

  /// Each square's shade as drawn: it eases to the day's shade when that
  /// changes under it (turns read back, the shades rescaled).
  List<double> _drawn = const [];
  List<int> _aim = const [];
  late final Ticker _easing = createTicker(_ease);
  Duration _eased = Duration.zero;
  final _redraw = ValueNotifier(0);
  Timer? _wait;
  ScrollPosition? _sheet;

  /// Once the turns are in: the ripple waits for the sheet to rise and the
  /// squares to be in sight.
  bool _ready = false;
  bool _began = false;

  /// Today's turns when last looked at, if there have been more since: today's
  /// square deepens from there.
  int? _from;

  /// It has begun to: the year's count rolls on with it.
  bool _rolled = false;

  /// Today's turns, to be marked as seen once the squares are in sight.
  ({int day, int turns})? _today;

  /// The day picked, and the one let go (days, so they stay put if the week
  /// turns over while the sheet is open).
  DateTime? _picked;
  DateTime? _dropped;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.listenManual(talkDaysProvider, (_, talk) => _load(talk), fireImmediately: true);
      unawaited(ref.read(talkBackfillProvider).run());
    });
  }

  /// Draws [shades], easing there from what is drawn once the squares are up.
  List<double> _shadesFor(List<int> shades) {
    if (_drawn.length != shades.length || !_began || AppMotion.reduced(context)) {
      _aim = shades;
      _easing.stop();
      return _drawn = [for (final shade in shades) shade.toDouble()];
    }
    if (!listEquals(_aim, shades)) {
      _aim = shades;
      if (!_easing.isActive) {
        _eased = Duration.zero;
        unawaited(_easing.start());
      }
    }
    return _drawn;
  }

  void _ease(Duration elapsed) {
    final dt = (elapsed - _eased).inMicroseconds / Duration.microsecondsPerSecond;
    _eased = elapsed;
    final k = 1 - math.exp(-dt / 0.16);
    var moving = false;
    for (var i = 0; i < _drawn.length; i++) {
      final gap = _aim[i] - _drawn[i];
      if (gap.abs() < 0.01) {
        _drawn[i] = _aim[i].toDouble();
      } else {
        _drawn[i] += gap * k;
        moving = true;
      }
    }
    _redraw.value++;
    if (!moving) _easing.stop();
  }

  void _load(TalkDays talk) {
    if (!talk.loaded || _ready) return;
    _ready = true;
    final today = dayKey(ref.read(visitClockProvider)());
    final turns = talk.days[today] ?? 0;
    final seen = talk.seenDay == today ? talk.seenTurns : 0;
    _today = (day: today, turns: turns);
    if (AppMotion.reduced(context)) {
      // Everything at once, where it ends.
      _ripple.value = 1;
      setState(() => _began = true);
    } else if (turns > seen) {
      _grow.value = 0;
      setState(() => _from = seen);
    }
    // Once the sheet has risen, a beat after today's bubble starts to light.
    _wait = Timer(AppMotion.of(context, AppMotion.sheetIn + AppMotion.quick), () {
      if (!mounted) return;
      _sheet = Scrollable.maybeOf(context)?.position;
      _sheet?.addListener(_begin);
      _begin();
    });
  }

  /// Plays the ripple once the squares are in sight; today's turns have been
  /// seen then.
  void _begin() {
    final today = _today;
    if (today == null || !mounted || !_inSight()) return;
    _today = null;
    _sheet?.removeListener(_begin);
    unawaited(ref.read(talkDaysProvider.notifier).seen(today.day, today.turns));
    if (_began) return; // Reduced motion: already in place.
    setState(() => _began = true);
    if (AppMotion.reduced(context)) {
      _ripple.value = 1;
      _grow.value = 1;
      return;
    }
    unawaited(_ripple.forward(from: 0));
    if (_from == null) return;
    // Today's square has come up: it deepens.
    _wait = Timer(Duration(milliseconds: (_rise * 0.7).round()), () {
      if (!mounted) return;
      setState(() => _rolled = true);
      if (AppMotion.reduced(context)) {
        _grow.value = 1;
      } else {
        unawaited(_grow.forward(from: 0));
      }
    });
  }

  /// The squares are on screen, at least their top half.
  bool _inSight() {
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return false;
    if (RenderAbstractViewport.maybeOf(box) case final RenderBox viewport) {
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      return top + box.size.height / 2 <= viewport.size.height;
    }
    return true;
  }

  @override
  void dispose() {
    _wait?.cancel();
    _sheet?.removeListener(_begin);
    _easing.dispose();
    _redraw.dispose();
    _ripple.dispose();
    _grow.dispose();
    _picking.dispose();
    _pick.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _pickSquare(int? square, {bool scrub = false}) {
    var day = square == null ? null : _lastYear?.dayAt(square);
    if (day == _picked) {
      if (scrub || day == null) return;
      day = null;
    }
    if (day == null && scrub) return;
    Feel.tick();
    setState(() {
      _dropped = _picked;
      _picked = day;
    });
    if (AppMotion.reduced(context)) {
      _pick.value = 1;
    } else {
      unawaited(_pick.forward(from: 0));
    }
  }

  /// Picks [square] and brings it into view.
  void _show(int square, double pitch) {
    _pickSquare(square);
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    // Scrolled from the right: today's column is at 0.
    final col = square ~/ 7;
    final weeks = (_lastYear?.weeks ?? 53);
    final target = ((weeks - 1 - col) * pitch - position.viewportDimension / 2 + pitch / 2).clamp(0.0, position.maxScrollExtent);
    if (AppMotion.reduced(context)) {
      _scroll.jumpTo(target);
    } else {
      unawaited(_scroll.animateTo(target, duration: AppMotion.slow, curve: AppMotion.glide));
    }
  }

  HeatYear? _lastYear;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final local = MaterialLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final talk = ref.watch(talkDaysProvider);
    final now = ref.watch(visitClockProvider)();
    final year = _lastYear = HeatYear(now, firstDayOfWeek: local.firstDayOfWeekIndex);
    final turns = [for (var i = 0; i <= year.today; i++) talk.days[dayKey(year.dayAt(i))] ?? 0];
    final cap = heatCap(turns);
    final shades = _shadesFor([for (final n in turns) heatShade(n, cap)]);
    final colors = heatColors(scheme);
    var total = 0;
    var best = -1;
    for (var i = 0; i < turns.length; i++) {
      total += turns[i];
      if (turns[i] > 0 && (best < 0 || turns[i] >= turns[best])) best = i;
    }
    final from = _from;
    // A day picked, as a square of this year (none if it has left it).
    int? square(DateTime? day) {
      if (day == null) return null;
      final i = DateTime.utc(day.year, day.month, day.day)
          .difference(DateTime.utc(year.start.year, year.start.month, year.start.day))
          .inDays;
      return i >= 0 && i <= year.today ? i : null;
    }

    final picked = square(_picked);
    // Until today's square deepens, the count is what it was when last looked at.
    final shown = picked != null ? turns[picked] : total - (from == null || _rolled ? 0 : turns[year.today] - from);
    final label = picked == null ? l10n.talkHeatPastYear : DateFormat.MMMEd(locale).format(year.dayAt(picked));
    final muted = scheme.onSurfaceVariant;

    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - _dowWidth;
        final fits = (width - 2 * _pad + _gap) / year.weeks - _gap;
        // The whole year, if it fits at a size to read; else about twenty weeks in view.
        final whole = fits >= 10;
        final cell = whole ? math.min(fits, 14.0) : ((width - 2 * _pad + _gap) / 20 - _gap).clamp(10.0, 14.0);
        final pitch = cell + _gap;
        final gridHeight = 7 * pitch - _gap + 2 * _pad;

        int? squareAt(Offset at) {
          final col = ((at.dx - _pad) / pitch).floor();
          final row = ((at.dy - _pad) / pitch).floor().clamp(0, 6);
          if (col < 0 || col >= year.weeks) return null;
          final square = col * 7 + row;
          return square > year.today ? null : square;
        }

        final grid = SizedBox(
          width: year.weeks * pitch - _gap + 2 * _pad,
          height: _monthRow + gridHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final (col, month) in _months(year))
                Positioned(
                  left: _pad + col * pitch,
                  top: 0,
                  child: Text(
                    DateFormat.MMM(locale).format(month),
                    style: TextStyle(fontSize: 10.5, height: 1.2, color: muted),
                  ),
                ),
              Positioned.fill(
                top: _monthRow,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => _pickSquare(squareAt(d.localPosition)),
                  onLongPressStart: (d) => _pickSquare(squareAt(d.localPosition), scrub: true),
                  onLongPressMoveUpdate: (d) => _pickSquare(squareAt(d.localPosition), scrub: true),
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _HeatPainter(
                        shades: shades,
                        redraw: _redraw,
                        today: year.today,
                        cell: cell,
                        colors: colors,
                        ink: scheme.onSurface,
                        ripple: _ripple,
                        shown: _began,
                        grow: _grow,
                        growFrom: from == null ? null : heatShade(from, cap).toDouble(),
                        pick: _picking,
                        picked: picked,
                        dropped: square(_dropped),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              container: true,
              liveRegion: picked != null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Swap(label, style: AppType.eyebrow(color: muted)),
                  const SizedBox(height: 6),
                  MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.5,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        SlidingNumber(
                          shown,
                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w500, color: scheme.onSurface),
                        ),
                        const SizedBox(width: 4),
                        Text(l10n.talkHeatTurnsUnit(shown), style: TextStyle(fontSize: 12, color: muted)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Semantics(
              container: true,
              label: '${l10n.talkHeatPastYear} $total ${l10n.talkHeatTurnsUnit(total)}',
              child: ExcludeSemantics(
                child: Row(
                  key: _key,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: _dowWidth,
                      height: _monthRow + gridHeight,
                      child: Stack(
                        children: [
                          // Monday, Wednesday and Friday, as GitHub marks them.
                          for (final weekday in const [1, 3, 5])
                            Positioned(
                              left: 0,
                              top: _monthRow + _pad + (weekday - local.firstDayOfWeekIndex) % 7 * pitch,
                              height: cell,
                              child: Center(
                                child: Text(
                                  local.narrowWeekdays[weekday],
                                  style: TextStyle(fontSize: 10, height: 1, color: muted),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: _EdgeFade(
                        // The whole year in view: no edge to fade.
                        enabled: !whole,
                        child: SingleChildScrollView(
                          controller: _scroll,
                          scrollDirection: Axis.horizontal,
                          // Opens on today, at the right.
                          reverse: true,
                          physics: AppMotion.scrollPhysics(context),
                          child: grid,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: AnimatedSwitcher(
                    duration: AppMotion.of(context, AppMotion.standard),
                    layoutBuilder: (current, previous) =>
                        Stack(alignment: AlignmentDirectional.centerStart, children: [...previous, ?current]),
                    child: talk.filling
                        ? _Breathing(
                            key: const ValueKey('filling'),
                            child: Text(l10n.talkHeatFilling, style: TextStyle(fontSize: 12, color: muted)),
                          )
                        : best < 0
                        ? Text(l10n.talkHeatEmpty, key: const ValueKey('empty'), style: TextStyle(fontSize: 12, color: muted))
                        : Pressable(
                            key: const ValueKey('best'),
                            onTap: () => _show(best, pitch),
                            haptic: false,
                            child: Text(
                              l10n.talkHeatBest(turns[best]),
                              style: AppType.tabular(TextStyle(fontSize: 12, color: muted)),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                _Legend(colors: colors, cell: 10, muted: muted),
              ],
            ),
          ],
        );
      },
    );
  }

  /// Where the months start, as (column, month): the column holding each
  /// month's first day, and the year's first month at the left if it has room.
  static List<(int, DateTime)> _months(HeatYear year) {
    final out = <(int, DateTime)>[];
    for (var col = 0; col < year.weeks; col++) {
      for (var row = 0; row < 7; row++) {
        final day = year.dayAt(col * 7 + row);
        if (day.day == 1 && col * 7 + row <= year.today) out.add((col, day));
      }
    }
    if (out.isEmpty || out.first.$1 >= 3) out.insert(0, (0, DateTime(year.start.year, year.start.month)));
    return out;
  }
}

/// A line that slides up into place when it changes, the way the count rolls.
class _Swap extends StatelessWidget {
  const _Swap(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: AppMotion.of(context, AppMotion.quick),
    switchInCurve: AppMotion.enter,
    switchOutCurve: AppMotion.exit,
    transitionBuilder: (child, animation) => FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.35), end: Offset.zero).animate(animation),
        child: child,
      ),
    ),
    layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
    child: Text(text, key: ValueKey(text), style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
  );
}

/// Fades gently in and out while something is under way.
class _Breathing extends StatefulWidget {
  const _Breathing({super.key, required this.child});

  final Widget child;

  @override
  State<_Breathing> createState() => _BreathingState();
}

class _BreathingState extends State<_Breathing> with SingleTickerProviderStateMixin {
  late final _breath = AnimationController(vsync: this, duration: AppMotion.breath);
  final _passiveMotion = PassiveMotionHandle();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = AppMotion.reduced(context);
    if (reduced) {
      _breath.value = 1;
    } else if (!_breath.isAnimating) {
      unawaited(_breath.repeat(reverse: true));
    }
    _passiveMotion.setActive(!reduced && TickerMode.valuesOf(context).enabled);
  }

  @override
  void dispose() {
    _passiveMotion.dispose();
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _breath.drive(Tween(begin: 0.45, end: 1.0).chain(CurveTween(curve: Curves.easeInOut))),
    child: widget.child,
  );
}

/// The year runs off the left edge (and, scrolled back, the right): it fades
/// there via paint-only [EdgeFadeMask] rather than rebuilding a [ShaderMask]
/// on every scroll event.
class _EdgeFade extends StatefulWidget {
  const _EdgeFade({required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  State<_EdgeFade> createState() => _EdgeFadeState();
}

class _EdgeFadeState extends State<_EdgeFade> {
  static const _width = 18.0;

  late double _left = widget.enabled ? 1.0 : 0.0;
  double _right = 0.0;

  static double _edge(double extent) => extent < 1 ? 0.0 : math.min(extent / _width, 1.0);

  bool _onMetrics(ScrollMetrics metrics) {
    if (metrics.axis != Axis.horizontal) return false;
    final reversed = metrics.axisDirection == AxisDirection.left;
    final left = _edge(reversed ? metrics.extentAfter : metrics.extentBefore);
    final right = _edge(reversed ? metrics.extentBefore : metrics.extentAfter);
    if (left != _left || right != _right) {
      setState(() {
        _left = left;
        _right = right;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
    onNotification: (n) => n.depth == 0 && _onMetrics(n.metrics),
    child: NotificationListener<ScrollNotification>(
      onNotification: (n) => n.depth == 0 && _onMetrics(n.metrics),
      child: EdgeFadeMask(
        start: widget.enabled ? _left : 0.0,
        end: widget.enabled ? _right : 0.0,
        extent: _width,
        child: widget.child,
      ),
    ),
  );
}

class _Legend extends StatelessWidget {
  const _Legend({required this.colors, required this.cell, required this.muted});

  final List<Color> colors;
  final double cell;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final style = TextStyle(fontSize: 11, color: muted);
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.talkHeatLess, style: style),
          const SizedBox(width: 5),
          for (final color in colors)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1.5),
              child: DecoratedBox(
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(cell * 0.28)),
                child: SizedBox.square(dimension: cell),
              ),
            ),
          const SizedBox(width: 5),
          Text(l10n.talkHeatMore, style: style),
        ],
      ),
    );
  }
}

class _HeatPainter extends CustomPainter {
  _HeatPainter({
    required this.shades,
    required Listenable redraw,
    required this.today,
    required this.cell,
    required this.colors,
    required this.ink,
    required this.ripple,
    required this.shown,
    required this.grow,
    required this.growFrom,
    required this.pick,
    required this.picked,
    required this.dropped,
  }) : super(repaint: Listenable.merge([ripple, grow, pick, redraw]));

  /// Each square's shade as drawn, up to today's: whole numbers but while
  /// easing from one to another.
  final List<double> shades;
  final int today;
  final double cell;
  final List<Color> colors;

  /// Today's outline and the picked square's ring.
  final Color ink;

  final Animation<double> ripple;

  /// The ripple has begun: before it, nothing is drawn.
  final bool shown;

  final Animation<double> grow;

  /// Today's shade before it deepens, while it does (and after); null when it
  /// had nothing to.
  final double? growFrom;

  final Animation<double> pick;
  final int? picked;
  final int? dropped;

  @override
  void paint(Canvas canvas, Size size) {
    if (!shown) return;
    final pitch = cell + _gap;
    final ms = ripple.value * _span;
    final done = ripple.isCompleted;
    final tc = today ~/ 7;
    final tr = today % 7;
    final fill = Paint();
    final ring = Paint()..style = PaintingStyle.stroke;
    final radius = Radius.circular(cell * 0.28);

    RRect box(int i, double side, [double outset = 0]) => RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(_pad + i ~/ 7 * pitch + cell / 2, _pad + i % 7 * pitch + cell / 2),
        width: side,
        height: side,
      ),
      radius * (side / cell) + Radius.circular(outset),
    );

    Color tint(double shade) {
      final low = shade.floor().clamp(0, 4);
      return Color.lerp(colors[low], colors[math.min(4, low + 1)], shade - low)!;
    }

    /// How far [i] has come up in the ripple, 0 to 1.
    double up(int i) {
      if (done) return 1;
      final dx = (i ~/ 7 - tc).toDouble();
      final dy = (i % 7 - tr).toDouble();
      return ((ms - math.sqrt(dx * dx + dy * dy) * _step) / _rise).clamp(0.0, 1.0);
    }

    final g = grow.value;
    final from = growFrom;
    // Today deepening: a small squeeze, then up past full and back, the colour
    // coming in on the way up.
    final rise = const Interval(0.15, 0.8).transform(g);
    final todayScale = from == null
        ? 1.0
        : g < 0.15
        ? 1 - g
        : 0.85 + 0.15 * Curves.easeOut.transform(rise) + 0.3 * math.sin(math.pi * rise);

    /// [i]'s colour and size, as it comes up in the ripple.
    (Color, double) look(int i) {
      final e = up(i);
      if (e <= 0) return (Colors.transparent, 0);
      var shade = shades[i];
      var scale = 1.0;
      if (i == today && from != null) {
        shade = from + (shade - from) * const Interval(0.2, 0.55, curve: Curves.easeOut).transform(g);
        scale = todayScale;
      }
      var color = tint(shade);
      if (e >= 1) return (color, scale);
      // Comes up small and pale, swells a touch past its size, and its colour
      // washes in behind a passing glint.
      scale *= 0.35 + 0.65 * Curves.easeOutBack.transform(e);
      color = Color.lerp(colors[0], color, Curves.easeOutCubic.transform(((e - 0.15) / 0.85).clamp(0, 1)))!;
      if (shade > 0) color = Color.lerp(color, Colors.white, 0.18 * math.sin(math.pi * e))!;
      return (color.withValues(alpha: color.a * Curves.easeOut.transform(math.min(1, e * 1.8))), scale);
    }

    /// Draws [i], [lift]ed (picked) by 0 to 1.
    void draw(int i, [double lift = 0]) {
      final (color, size) = look(i);
      if (size <= 0) return;
      final side = cell * size * (1 + 0.32 * lift);
      canvas.drawRRect(box(i, side), fill..color = color);
      if (i == today) {
        ring
          ..strokeWidth = 1.2
          ..color = ink.withValues(alpha: 0.5 * up(i));
        canvas.drawRRect(box(i, side - 1.2), ring);
      }
      if (lift > 0) {
        ring
          ..strokeWidth = 1.5
          ..color = ink.withValues(alpha: 0.85 * math.min(1, lift));
        canvas.drawRRect(box(i, side + 5, 2.5), ring);
      }
    }

    final picked = this.picked;
    final dropped = this.dropped == picked ? null : this.dropped;
    for (var i = 0; i < shades.length; i++) {
      if (i != today && i != picked && i != dropped) draw(i);
    }
    // A ring goes out from today as it deepens.
    final wave = from == null ? 0.0 : const Interval(0.25, 1, curve: Curves.easeOutCubic).transform(g);
    if (wave > 0 && wave < 1) {
      ring
        ..strokeWidth = 1.4
        ..color = colors[4].withValues(alpha: 0.5 * (1 - wave));
      canvas.drawRRect(box(today, cell * (1 + 1.6 * wave)), ring);
    }
    if (today != picked && today != dropped) draw(today);
    // The square let go settles back; the one picked grows and takes a ring.
    final p = pick.value;
    if (dropped != null && dropped < shades.length) draw(dropped, 1 - p);
    if (picked != null && picked < shades.length) draw(picked, p);
  }

  @override
  bool shouldRepaint(_HeatPainter old) =>
      !identical(old.shades, shades) ||
      old.today != today ||
      old.cell != cell ||
      old.ink != ink ||
      old.shown != shown ||
      old.growFrom != growFrom ||
      old.picked != picked ||
      old.dropped != dropped ||
      !_sameColors(old.colors, colors);

  static bool _sameColors(List<Color> a, List<Color> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
