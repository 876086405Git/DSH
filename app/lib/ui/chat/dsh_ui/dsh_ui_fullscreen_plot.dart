// A `plot` full screen: a window onto the curves that the fingers move. The
// formulas are sampled again for the window, a little past it on both sides
// (about one sample per point), so a pan of under half a screen draws what is
// already there; while the fingers move, sampling again waits at least
// [_DshUiPlotZoomState._sampleGap] after the last time, and once they lift
// the window is sampled exactly.

part of 'dsh_ui_plot.dart';

/// Lets the full-screen page show a reset key while a [DshUiPlotZoom] is away
/// from the plot's own range, and take it back.
class DshUiPlotZoomController extends ChangeNotifier {
  bool _moved = false;
  _DshUiPlotZoomState? _view;

  /// The window is not the plot's own range.
  bool get moved => _moved;

  /// Back to the plot's own range, gliding.
  void reset() => _view?._reset();

  /// The ranges shown.
  @visibleForTesting
  ({double x0, double x1, double y0, double y1})? get window => _view?._view.value;

  /// The x range the curves were last sampled over.
  @visibleForTesting
  (double, double)? get sampled => switch (_view?._samples) {
    final s? => (s.from, s.to),
    null => null,
  };

  void _setMoved(bool moved) {
    if (moved == _moved) return;
    _moved = moved;
    notifyListeners();
  }
}

/// A [DshUiPlot] full screen. Pinch to zoom: fingers side by side zoom x
/// only, one above the other y only, slanted both. Drag to pan (a flick
/// carries on), double-tap to go back. A tap or a long press reads every
/// curve there, evaluated exactly; a tap on that line again puts it away.
class DshUiPlotZoom extends StatefulWidget {
  const DshUiPlotZoom({super.key, required this.node, this.controller});

  final DshUiPlot node;
  final DshUiPlotZoomController? controller;

  @override
  State<DshUiPlotZoom> createState() => _DshUiPlotZoomState();
}

typedef _Window = ({double x0, double x1, double y0, double y1});

_Window _lerpWindow(_Window a, _Window b, double t) => (
  x0: lerpDouble(a.x0, b.x0, t)!,
  x1: lerpDouble(a.x1, b.x1, t)!,
  y0: lerpDouble(a.y0, b.y0, t)!,
  y1: lerpDouble(a.y1, b.y1, t)!,
);

/// Which axes a pinch scales.
enum _Zoom { both, x, y }

/// Every curve sampled [count] times, evenly from [from] to [to].
final class _Samples {
  const _Samples(this.from, this.to, this.count, this.ys);

  final double from;
  final double to;
  final int count;
  final List<List<double?>> ys;
}

class _DshUiPlotZoomState extends State<DshUiPlotZoom> with SingleTickerProviderStateMixin {
  /// While the window moves, sampling again waits this long after the last.
  static const _sampleGap = Duration(milliseconds: 32);

  late final _Window _home = (x0: widget.node.xMin, x1: widget.node.xMax, y0: widget.node.yMin, y1: widget.node.yMax);
  late final ValueNotifier<_Window> _view = ValueNotifier(_home);
  final _sampleSignal = ValueNotifier<int>(0);
  late final Listenable _repaint = Listenable.merge([_view, _sampleSignal]);
  final _textCache = _PlotTextCache();

  /// Glides home and flicks; [_onMotion] turns its value into a window.
  late final AnimationController _motion = AnimationController.unbounded(vsync: this)
    ..addListener(() => _onMotion?.call(_motion.value))
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _rest();
    });
  void Function(double value)? _onMotion;

  _Samples? _samples;
  final _sampled = Stopwatch();
  bool _sampleQueued = false;

  /// Fingers or a motion are moving the window (sampling is throttled).
  bool _moving = false;

  /// Has been touched: the hint under the plot fades.
  bool _used = false;

  /// Cached fullscreen geometry and inputs so pan/pinch/flick repaint directly
  /// without widget rebuilds while keeping hit-testing up to date.
  _Geometry? _geo;
  _Window? _geoWindow;
  Size _lastSize = Size.zero;
  _Styles? _lastStyles;
  _Samples? _geoSamples;
  late final List<(double, double, String?)> _marks = [for (final m in widget.node.marks) (m.x, m.y, m.label)];

  final _pointers = <int, Offset>{};
  _Window? _gestureFrom;
  Offset _gestureFocal = Offset.zero;

  /// The scale gesture is running: between [_start] and [_end].
  bool _started = false;

  /// Two fingers were down at some point of this touch (first finger down
  /// to last up): lifting the last one does not flick.
  bool _pinched = false;
  _Zoom _zoom = _Zoom.both;

  /// The x the curves are read at (stays when the finger lifts); null: none.
  double? _scrub;
  double? _scrubBefore;

  @override
  void initState() {
    super.initState();
    widget.controller?._view = this;
  }

  @override
  void dispose() {
    if (widget.controller?._view == this) widget.controller!._view = null;
    _motion.dispose();
    _view.dispose();
    _sampleSignal.dispose();
    _textCache.dispose();
    super.dispose();
  }

  _Geometry _resolveGeo(Size size, _Styles styles) {
    final view = _view.value;
    final samples = _sampleFor(size.width);
    if (_geo != null &&
        _geoWindow == view &&
        _lastSize == size &&
        _lastStyles == styles &&
        identical(_geoSamples, samples)) {
      return _geo!;
    }
    _lastSize = size;
    _lastStyles = styles;
    _geoWindow = view;
    _geoSamples = samples;
    final frame = _Frame(
      view.x0,
      view.x1,
      view.y0,
      view.y1,
      samples.ys,
      widget.node.points,
      _marks,
      sampleFrom: samples.from,
      sampleTo: samples.to,
    );
    return _geo = _Geometry.full(frame, size, styles, textCache: _textCache);
  }

  _Geometry? _currentGeo() {
    final styles = _lastStyles;
    if (styles != null && !_lastSize.isEmpty) return _resolveGeo(_lastSize, styles);
    return _geo;
  }

  /// Shows [w]; one with an end past what a double holds is not taken.
  void _show(_Window w) {
    if (!(w.x0.isFinite && w.x1.isFinite && w.y0.isFinite && w.y1.isFinite)) return;
    // A window with no width or height left (the digits ran out) is not taken.
    if (!(w.x1 > w.x0 && w.y1 > w.y0)) return;
    _view.value = w;
    widget.controller?._setMoved(!_atHome(w));
    if (_scrub != null && mounted) setState(() {});
  }

  bool _atHome(_Window w) {
    final dx = (_home.x1 - _home.x0) * 1e-9;
    final dy = (_home.y1 - _home.y0) * 1e-9;
    return (w.x0 - _home.x0).abs() <= dx &&
        (w.x1 - _home.x1).abs() <= dx &&
        (w.y0 - _home.y0).abs() <= dy &&
        (w.y1 - _home.y1).abs() <= dy;
  }

  /// A span held between where the digits run out (or the window is
  /// nothing but a dot of the curve) and ten thousand times the plot's own;
  /// the plot's own span is always allowed, however thin (a range the model
  /// gave down at the last digits of a double).
  static double _span(double span, double home, double center) {
    final most = math.max(math.min(home * 1e4, 1e300), home);
    var least = math.min(math.max(home * 1e-6, center.abs() * 1e-9), home);
    // Down at the last digits of a double those round to nothing: the plot's
    // own span is the least then (a span of 0 is no window).
    if (!(least > 0)) least = home;
    return span.clamp(least, most).toDouble();
  }

  // ── Motion ─────────────────────────────────────────────

  void _run(void Function(double value) step) {
    _moving = true;
    _onMotion = step;
  }

  /// Still again: sample the window exactly.
  void _rest() {
    _onMotion = null;
    _moving = false;
    _samples = null;
    if (mounted) _sampleSignal.value++;
  }

  void _reset() {
    final from = _view.value;
    if (_atHome(from)) return;
    _motion.stop();
    _run((t) => _show(_lerpWindow(from, _home, t)));
    _motion.value = 0;
    if (_scrub != null) setState(() => _scrub = null);
    _motion.animateTo(1, duration: AppMotion.of(context, AppMotion.collapse), curve: AppMotion.glide);
  }

  void _flick(Offset velocity) {
    final geo = _currentGeo()!;
    final from = _view.value;
    final speed = velocity.distance;
    final direction = velocity / speed;
    final perX = (from.x1 - from.x0) / geo.plot.width;
    final perY = (from.y1 - from.y0) / geo.plot.height;
    _run((d) {
      // Content follows the finger: a flick to the right shows what is left.
      final dx = -direction.dx * d * perX;
      final dy = direction.dy * d * perY;
      _show((x0: from.x0 + dx, x1: from.x1 + dx, y0: from.y0 + dy, y1: from.y1 + dy));
    });
    // iOS's normal scroll deceleration, stopped once it no longer shows.
    _motion.animateWith(FrictionSimulation(0.135, 0, speed, tolerance: const Tolerance(distance: 0.5, velocity: 20)));
  }

  // ── Fingers ────────────────────────────────────────────

  void _pointer(PointerEvent e) {
    if (e is! PointerUpEvent && e is! PointerCancelEvent) {
      if (e is PointerDownEvent && _pointers.isEmpty) _pinched = false;
      _pointers[e.pointer] = e.localPosition;
      return;
    }
    _pointers.remove(e.pointer);
    // This sees a finger lift before the scale gesture does. Running, the
    // gesture ends itself ([_end]: rest or flick). After a finger lifted
    // from a pinch it waits for the other to move before it runs again,
    // and lifted without moving it does not end again: settle here.
    if (_pointers.isEmpty && !_started && _gestureFrom != null) {
      _gestureFrom = null;
      _rest();
    }
  }

  void _start(ScaleStartDetails d) {
    _motion.stop();
    _onMotion = null;
    _moving = true;
    _started = true;
    _gestureFrom = _view.value;
    _gestureFocal = d.localFocalPoint;
    if (d.pointerCount >= 2) _pinched = true;
    _zoom = _Zoom.both;
    if (d.pointerCount >= 2 && _pointers.length >= 2) {
      final [a, b, ...] = _pointers.values.toList();
      final apart = b - a;
      final angle = math.atan2(apart.dy.abs(), apart.dx.abs());
      if (angle < math.pi / 6) _zoom = _Zoom.x;
      if (angle > math.pi / 3) _zoom = _Zoom.y;
    }
    if (!_used || _scrub != null) {
      setState(() {
        _used = true;
        _scrub = null;
      });
    }
  }

  void _update(ScaleUpdateDetails d) {
    final from = _gestureFrom;
    final geo = _currentGeo();
    if (from == null || geo == null) return;
    final plot = geo.plot;
    final (sx, sy) = switch (_zoom) {
      _Zoom.x => (d.horizontalScale, 1.0),
      _Zoom.y => (1.0, d.verticalScale),
      _Zoom.both => (d.scale, d.scale),
    };
    if (sx <= 0 || sy <= 0) return;
    final spanX = _span((from.x1 - from.x0) / sx, _home.x1 - _home.x0, (from.x0 + from.x1) / 2);
    final spanY = _span((from.y1 - from.y0) / sy, _home.y1 - _home.y0, (from.y0 + from.y1) / 2);
    // What was under the fingers when they came down stays under them.
    final ax = from.x0 + (_gestureFocal.dx - plot.left) / plot.width * (from.x1 - from.x0);
    final ay = from.y0 + (plot.bottom - _gestureFocal.dy) / plot.height * (from.y1 - from.y0);
    final x0 = ax - (d.localFocalPoint.dx - plot.left) / plot.width * spanX;
    final y0 = ay - (plot.bottom - d.localFocalPoint.dy) / plot.height * spanY;
    _show((x0: x0, x1: x0 + spanX, y0: y0, y1: y0 + spanY));
  }

  void _end(ScaleEndDetails d) {
    _started = false;
    // A finger lifted from a pinch (or one more came down): a new start
    // follows once the fingers move.
    if (d.pointerCount > 0) return;
    _gestureFrom = null;
    final velocity = d.velocity.pixelsPerSecond;
    if (!_pinched && velocity.distance > 80 && !AppMotion.reduced(context)) {
      _flick(velocity);
    } else {
      _rest();
    }
  }

  /// Mouse wheel and trackpad scroll: zoom around the pointer.
  void _signal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final geo = _currentGeo();
      if (geo == null || event is! PointerScrollEvent) return;
      // A glide home or a flick under way would write over the zoom.
      if (_onMotion != null) {
        _motion.stop();
        _rest();
      }
      final v = _view.value;
      final factor = math.exp(event.scrollDelta.dy / 400);
      final plot = geo.plot;
      final fx = ((event.localPosition.dx - plot.left) / plot.width).clamp(0.0, 1.0);
      final fy = ((plot.bottom - event.localPosition.dy) / plot.height).clamp(0.0, 1.0);
      final ax = v.x0 + fx * (v.x1 - v.x0);
      final ay = v.y0 + fy * (v.y1 - v.y0);
      final spanX = _span((v.x1 - v.x0) * factor, _home.x1 - _home.x0, ax);
      final spanY = _span((v.y1 - v.y0) * factor, _home.y1 - _home.y0, ay);
      if (!_used) setState(() => _used = true);
      _show((x0: ax - fx * spanX, x1: ax + (1 - fx) * spanX, y0: ay - fy * spanY, y1: ay + (1 - fy) * spanY));
    });
  }

  void _read(Offset at) {
    final geo = _currentGeo();
    if (geo != null) setState(() => _scrub = geo.xAt(at.dx));
  }

  void _tapDown(TapDownDetails d) {
    _scrubBefore = _scrub;
    _read(d.localPosition);
  }

  void _tapUp(TapUpDetails d) {
    final before = _scrubBefore;
    final geo = _currentGeo();
    if (before != null && geo != null && (geo.xOf(before) - d.localPosition.dx).abs() < 24) {
      setState(() => _scrub = null);
    }
  }

  void _doubleTap() {
    if (_atHome(_view.value)) return;
    Feel.tick();
    _reset();
  }

  // ── Sampling ───────────────────────────────────────────

  /// Samples covering the window at about one per point of [width]. Kept
  /// while they still do; while the window moves, a new set at most every
  /// [_sampleGap] (the frames between draw the last one).
  _Samples _sampleFor(double width) {
    final view = _view.value;
    final span = view.x1 - view.x0;
    final count = (width * 2).round().clamp(64, 1600);
    if (_samples case final s?) {
      final covers = view.x0 >= s.from && view.x1 <= s.to;
      final fine = (s.to - s.from) / (s.count - 1) <= span / width * 1.5;
      if (covers && fine) return s;
      if (_moving && _sampled.elapsed < _sampleGap) {
        _queueSample();
        return s;
      }
    }
    final from = view.x0 - span / 2;
    final to = view.x1 + span / 2;
    final node = widget.node;
    _sampled
      ..reset()
      ..start();
    return _samples = _Samples(from, to, count, [
      for (var i = 0; i < node.curves.length; i++)
        [for (var k = 0; k < count; k++) node.yOf(i, from + (to - from) * (k / (count - 1)))],
    ]);
  }

  /// Repaints next frame (no timer, no widget rebuild), to sample once the gap has passed.
  void _queueSample() {
    if (_sampleQueued) return;
    _sampleQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sampleQueued = false;
      if (mounted) _sampleSignal.value++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final styles = _Styles.of(context);
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    return Semantics(
      container: true,
      label: _semantics(node),
      child: ExcludeSemantics(
        // The plot takes what the page leaves; on a short page (on its side,
        // large text, a long caption) a least height, and the page scrolls.
        child: DshUiFullscreenFill(
          builder: (height) => _Framed(
            node: node,
            footer: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: AnimatedOpacity(
                opacity: _used ? 0 : 1,
                duration: AppMotion.of(context, AppMotion.quick),
                child: Text(
                  context.l10n.viewFullPlotHint,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary, fontSize: 12),
                ),
              ),
            ),
            plot: SizedBox(
              height: height,
              child: LayoutBuilder(
                builder: (context, box) {
                  final geo = _resolveGeo(box.biggest, styles);
                  final view = _view.value;
                  final scrub = _scrub != null && _scrub! >= view.x0 && _scrub! <= view.x1 ? _scrub : null;
                  final ys = scrub == null ? null : [for (var i = 0; i < node.curves.length; i++) node.yOf(i, scrub)];
                  return Listener(
                    onPointerDown: _pointer,
                    onPointerMove: _pointer,
                    onPointerUp: _pointer,
                    onPointerCancel: _pointer,
                    onPointerSignal: _signal,
                    // A pan starts after a short move, not the scale gesture's
                    // double touch slop.
                    child: MediaQuery(
                      data: media.copyWith(
                        gestureSettings: DeviceGestureSettings(
                          touchSlop: math.min(media.gestureSettings.touchSlop ?? kTouchSlop, 8),
                        ),
                      ),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: _tapDown,
                        onTapUp: _tapUp,
                        onDoubleTap: _doubleTap,
                        onLongPressStart: (d) => _read(d.localPosition),
                        onLongPressMoveUpdate: (d) => _read(d.localPosition),
                        onScaleStart: _start,
                        onScaleUpdate: _update,
                        onScaleEnd: _end,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: _PlotPainter(
                                    resolveGeo: (size) => _resolveGeo(size, styles),
                                    styles: styles,
                                    scrub: scrub,
                                    scrubYs: ys,
                                    repaint: _repaint,
                                  ),
                                ),
                              ),
                            ),
                            if (scrub != null)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: CustomSingleChildLayout(
                                    delegate: _Beside(geo.xOf(scrub), geo.plot),
                                    // A digit finer than the ticks: what a zoom shows apart reads apart.
                                    child: _readoutBox(
                                      context,
                                      scrub,
                                      ys!,
                                      digits: (math.max(geo.xDigits, 0) + 1, math.max(geo.yDigits, 0) + 1),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The readout beside the line (right of it, or left where there is no
/// room), at the top: never over the dots it reads.
class _Beside extends SingleChildLayoutDelegate {
  const _Beside(this.line, this.plot);

  final double line;
  final Rect plot;

  static const _gap = 12.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    final right = line + _gap;
    final x = right + child.width <= plot.right ? right : math.max(plot.left, line - _gap - child.width);
    return Offset(x, plot.top + 4);
  }

  @override
  bool shouldRelayout(_Beside old) => old.line != line || old.plot != plot;
}
