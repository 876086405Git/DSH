part of 'chat_list.dart';

/// 「跳到这一轮」 (a turn picked in 对话详情's trajectory) and the times a tap on
/// a message shows.
///
/// A landing puts the prompt's row just under the header, its turn reading
/// down from there, and lights it up ([LandingGlow]):
///
/// - Laid out already (on screen or just off it): the list glides there.
/// - Further: rows that were never laid out have estimated heights, so no
///   offset to them is exact. The list fades a little toward where it is going,
///   makes the prompt the first row after the center (where offsets are exact),
///   and fades back in, arriving from that side.
mixin _Landing on ConsumerState<ChatList>, TickerProvider {
  /// The message whose time line is open; one at a time.
  final _stamp = ValueNotifier<String?>(null);

  /// The prompt just landed on.
  final _glow = ValueNotifier<String?>(null);

  /// The list's opacity while a far landing swaps what it shows; it shifts by
  /// [_veilShift] at 0.
  late final _veil = AnimationController(vsync: this, value: 1);
  double _veilShift = 0;

  /// Counts landings: a newer one ends an older one's remaining steps.
  int _landings = 0;

  // The list's own.
  _TopBoundedScrollController get _scroll;
  List<ChatRow> get _rows;
  Map<String, int> get _index;
  int get _split;
  double get _anchorPixels;
  GlobalKey get _beforeKey;
  GlobalKey get _centerKey;

  /// Stops following the bottom: the landing moves the list.
  void _leaveBottom();

  /// Makes row [index] the first after the center.
  void _startAt(int index);

  void _disposeLanding() {
    _stamp.dispose();
    _glow.dispose();
    _veil.dispose();
  }

  void _toggleStamp(String id) => _stamp.value = _stamp.value == id ? null : id;

  /// The line under a reply: when it was answered and by which model. None
  /// while it is written.
  static String Function()? _replyStamp(AssistantChatItem item) {
    final time = item.time;
    if (time == null || item.streaming || item.text.trim().isEmpty) return null;
    final model = item.model;
    return () => [formatWhen(time), if (model != null && model.isNotEmpty) shortModelName(model)].join(' · ');
  }

  /// The list fading for a far landing.
  Widget _veiled(Widget list) => FadeTransition(
    opacity: _veil,
    child: AnimatedBuilder(
      animation: _veil,
      builder: (context, child) => Transform.translate(offset: Offset(0, (1 - _veil.value) * _veilShift), child: child),
      child: list,
    ),
  );

  /// The rows laid out now: their index in [_rows], their top in the viewport.
  Iterable<({int index, double top})> _laidOutRows() sync* {
    final viewport = _centerKey.currentContext?.findRenderObject()?.parent;
    if (viewport is! RenderViewport || !viewport.hasSize) return;
    final split = _split;
    for (final (key, forward) in [(_beforeKey, false), (_centerKey, true)]) {
      final sliver = key.currentContext?.findRenderObject();
      if (sliver is! RenderSliverMultiBoxAdaptor) continue;
      for (RenderBox? child = sliver.firstChild; child != null; child = sliver.childAfter(child)) {
        final slot = (child.parentData! as SliverMultiBoxAdaptorParentData).index;
        if (slot == null || !child.hasSize) continue;
        final index = forward ? split + slot : split - 1 - slot;
        if (index < 0 || index >= _rows.length) continue;
        yield (index: index, top: child.localToGlobal(Offset.zero, ancestor: viewport).dy);
      }
    }
  }

  Future<void> _frame() {
    final done = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) => done.complete());
    WidgetsBinding.instance.ensureVisualUpdate();
    return done.future;
  }

  Future<void> _landOn(String key) async {
    final index = _index[key];
    if (!mounted || index == null || !_scroll.hasClients) return;
    final landing = ++_landings;
    bool current() => mounted && landing == _landings && _scroll.hasClients;
    final glide = AppMotion.of(context, AppMotion.slow);
    final leave = AppMotion.of(context, AppMotion.quick);
    final arrive = AppMotion.of(context, AppMotion.standard);
    _leaveBottom();
    // The row's top (its gap above the bubble included) meets the header's
    // bottom edge.
    final top = widget.topInset;
    final position = _scroll.position;
    final laidOut = _laidOutRows().toList();
    if (laidOut.where((row) => row.index == index).firstOrNull case final row?) {
      // Taking over from a far landing: bring the list back in (this stops
      // that one's fade, and with it the rest of its steps).
      if (_veil.value < 1 || _veil.isAnimating) {
        _veilShift = 0;
        unawaited(_veil.animateTo(1, duration: arrive, curve: AppMotion.enter));
      }
      final to = (position.pixels + row.top - top).clamp(position.minScrollExtent, position.maxScrollExtent);
      if (glide == Duration.zero) {
        position.jumpTo(to);
      } else {
        await position.animateTo(to, duration: glide, curve: AppMotion.glide);
      }
      if (current()) _lightUp(key);
      return;
    }

    // Going up (to an earlier turn) the list leaves downward and the new place
    // comes down from above; going down, the other way.
    final up = laidOut.isEmpty || index < laidOut.map((row) => row.index).reduce(math.min);
    _veilShift = up ? 8 : -8;
    await _veil.animateTo(0, duration: leave, curve: AppMotion.exit);
    final at = _index[key];
    if (current() && at != null) {
      _startAt(at);
      await _frame();
      if (current()) {
        final p = _scroll.position;
        p.jumpTo((_anchorPixels - top).clamp(p.minScrollExtent, p.maxScrollExtent));
        await _frame();
        // The rows below were estimates until laid out: the end can be nearer.
        if (current() && p.pixels > p.maxScrollExtent) p.jumpTo(p.maxScrollExtent);
      }
    }
    // A newer landing has the veil now.
    if (!mounted || landing != _landings) return;
    _veilShift = up ? -12 : 12;
    _lightUp(key);
    await _veil.animateTo(1, duration: arrive, curve: AppMotion.enter);
  }

  void _lightUp(String key) {
    _glow.value = null;
    _glow.value = key;
  }
}
