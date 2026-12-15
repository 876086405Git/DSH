// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Local changes: moved out of chat_list.dart's state so another list of chat
// rows ([ChatRowList]) follows the bottom with the same code.

part of 'chat_list.dart';

/// Following the bottom: [ChatList]'s, and every list that is to follow like
/// it ([ChatRowList]). The list is a centre-anchored [CustomScrollView] on
/// [_scroll] with [_physics]; it listens with [_onMetrics] and [_onScroll],
/// counts fingers on it ([_fingers], [_onFingerUp]) and sets [_fluid] and
/// [_held] as it builds; [_jumpButtonFor] floats over it.
///
/// Pinned to the bottom ([_pinned]), new content is followed in the layout it
/// arrives in ([_FollowPhysics]), or glided to on the fluid tier; a finger on
/// the list, or the list moving on its own, makes following wait.
mixin _Following<T extends StatefulWidget> on State<T>, TickerProvider {
  // The list's own.
  _TopBoundedScrollController get _scroll;
  GlobalKey get _centerKey;
  double get _anchorPixels;

  /// The header's height: what an inline editor is revealed below.
  double get _topInset;

  /// What the list shows (a conversation): metrics held for after a frame are
  /// dropped once it is another.
  Object? get _shownList => null;

  /// Set to how far content has scrolled under the top bar (0..1).
  ValueNotifier<double>? get _scrolledUnder => null;

  /// The person moved the list, or asked for the bottom: where the list was
  /// about to take them on its own no longer counts.
  void _userTookOver() {}

  /// After every scroll: near the top, older history can be loaded.
  void _maybeLoadOlder(ScrollMetrics metrics) {}

  /// 视口贴在底部(决定流式时是否跟随)。
  bool _pinned = true;

  /// 手指刚点过列表里的东西(展开一组工具、一段思考):这之后行自己长高
  /// 不算"新内容",不去追底,点开的标题留在原处。新数据到来或开始拖动时
  /// 解除。
  bool _held = false;

  late final _physics = _FollowPhysics(() => _pinned && !_held && _fingers == 0, glides: () => _glidable);

  /// Fingers on the list. Any `jumpTo` ends the drag under them for good (it goes idle,
  /// and the rest of that gesture moves nothing), so while one rests here or the list is
  /// moving on its own, following waits: the list is the user's.
  int _fingers = 0;

  bool get _userHasList => _fingers > 0 || (_scroll.hasClients && _scroll.position.isScrollingNotifier.value);

  /// Heading up, by finger or fling: however near the bottom, that is not "at the bottom".
  bool _goingUp = false;

  /// Following waited for the user; it picks up when they let go.
  bool _followWaiting = false;

  /// The next follow overrides the user: they asked for the bottom, or just sent something.
  bool _followNow = false;

  /// The fluid tier: following glides to a new line instead of snapping to it. Real
  /// scrolling, so everything else about the list is as it was; the new line only starts
  /// a little lower, behind the composer.
  bool _fluid = false;

  /// The glide is ours: its scroll updates say nothing about what the user wants.
  bool _gliding = false;
  bool _snapNext = false;
  late final Ticker _glide = createTicker(_onGlide);
  Duration _glideLast = Duration.zero;

  /// Time constant of the glide: a line (about 28) lands in some 150ms, and lines
  /// arriving faster than that blend into one steady motion.
  static const _glideSeconds = 0.07;

  /// Further than this is not a next line: a jump, as before.
  static const _glideReach = 240.0;

  bool get _glidable => _fluid && !_snapNext;

  void _startGlide() {
    _gliding = true;
    if (_glide.isActive) return;
    _glideLast = Duration.zero;
    _glide.start();
  }

  void _stopGlide() {
    _gliding = false;
    if (_glide.isActive) _glide.stop();
  }

  /// The rows above are measured as they come into view, so the top can turn out nearer or further
  /// than it first looked: stop on arriving, and go on if it's further. A finger takes over.
  Future<void> _runToTop() async {
    if (!_scroll.hasClients) return;
    _stopGlide();
    _pinned = false;
    final position = _scroll.position;
    final duration = AppMotion.of(context, const Duration(milliseconds: 600));
    void stopAtTop() {
      if (position.pixels < position.minScrollExtent) position.jumpTo(position.minScrollExtent);
    }

    _scroll.addListener(stopAtTop);
    for (
      var tries = 0;
      tries < 3 && mounted && _fingers == 0 && position.pixels > position.minScrollExtent + 1;
      tries++
    ) {
      if (duration == Duration.zero) {
        position.jumpTo(position.minScrollExtent);
      } else {
        await position.animateTo(position.minScrollExtent, duration: duration, curve: AppMotion.glide);
      }
    }
    if (mounted) _scroll.removeListener(stopAtTop);
  }

  void _onGlide(Duration elapsed) {
    if (!mounted || !_scroll.hasClients || !_pinned || _held) return _stopGlide();
    if (_userHasList) {
      _followWaiting = true;
      return _stopGlide();
    }
    final seconds = (elapsed - _glideLast).inMicroseconds / Duration.microsecondsPerSecond;
    _glideLast = elapsed;
    final p = _scroll.position;
    final gap = p.maxScrollExtent - p.pixels;
    if (gap <= 0.5 || gap > _glideReach) {
      if (gap != 0) p.jumpTo(p.maxScrollExtent);
      return _stopGlide();
    }
    p.jumpTo(p.pixels + gap * (1 - math.exp(-seconds / _glideSeconds)));
  }

  /// 回到底部按钮 / 新内容角标与未读数。用 notifier 而不是 setState:
  /// 显隐翻转与未读累加不该重建整个列表。
  final _showJump = ValueNotifier<bool>(false);
  final _hasNew = ValueNotifier<bool>(false);
  final _newCount = ValueNotifier<int>(0);

  _JumpToBottom? _jump;

  /// The floating button for [waiting] approvals and questions; the same one
  /// while that count stays.
  _JumpToBottom _jumpButtonFor(int waiting) {
    final button = _jump;
    if (button != null && button.waiting == waiting) return button;
    return _jump = _JumpToBottom(
      visible: _showJump,
      hasNew: _hasNew,
      newCount: _newCount,
      waiting: waiting,
      onTap: jumpToBottom,
    );
  }

  bool _followScheduled = false;

  bool _atBottom([double slop = 24]) {
    if (!_scroll.hasClients) return true;
    final p = _scroll.position;
    return p.maxScrollExtent - p.pixels <= slop;
  }

  /// 下一帧贴到底;max 在新内容布局后可能再变,最多追几帧。
  void _follow() {
    if (_followScheduled) return;
    _followScheduled = true;
    var attempts = 0;
    void step(Duration _) {
      if (!mounted || !_scroll.hasClients || !_pinned) {
        _followScheduled = false;
        return;
      }
      final p = _scroll.position;
      if (_followNow) {
        _followNow = false;
        // Ends a fling or a drag in progress.
        p.jumpTo(p.pixels);
      } else if (_userHasList) {
        _followScheduled = false;
        _followWaiting = true;
        return;
      }
      if (uiTraceEnabled && p.pixels != p.maxScrollExtent) {
        uiTrace('chat-list', 'follow', {'from': p.pixels, 'to': p.maxScrollExtent, 'held': _held, 'attempt': attempts});
      }
      final gap = p.maxScrollExtent - p.pixels;
      if (_glidable && gap > 0 && gap <= _glideReach) {
        _followScheduled = false;
        _startGlide();
        return;
      }
      _snapNext = false;
      if (p.pixels != p.maxScrollExtent) p.jumpTo(p.maxScrollExtent);
      attempts++;
      if (attempts < 4 && _scroll.position.pixels < p.maxScrollExtent - 0.5) {
        WidgetsBinding.instance.addPostFrameCallback(step);
      } else {
        _followScheduled = false;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback(step);
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _resumeFollow() {
    if (!_followWaiting || _userHasList) return;
    _followWaiting = false;
    if (!_pinned) return;
    _held = false;
    _follow();
  }

  void _onFingerUp() {
    if (_fingers > 0) _fingers--;
    _resumeFollow();
  }

  void jumpToBottom() {
    _userTookOver();
    _pinned = true;
    _goingUp = false;
    _followNow = true;
    _snapNext = true;
    _stopGlide();
    _hasNew.value = false;
    _newCount.value = 0;
    _showJump.value = false;
    _follow();
  }

  void _reportScrolledUnder(ScrollMetrics m) {
    final target = _scrolledUnder;
    if (target == null) return;
    target.value = (m.extentBefore / 24).clamp(0.0, 1.0);
  }

  /// A dimension correction can end a ballistic activity during layout.
  /// Publish notifier/provider changes only after that frame, using the
  /// final geometry rather than a snapshot from an intermediate layout pass.
  void _consumeScrollMetrics(ScrollMetrics metrics, void Function(ScrollMetrics) consume) {
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      final shown = _shownList;
      final position = _scroll.hasClients ? _scroll.position : null;
      _afterFrame(() {
        if (_scroll.hasClients && _shownList == shown && identical(_scroll.position, position)) {
          consume(_scroll.position);
        }
      });
    } else {
      consume(metrics);
    }
  }

  bool _onMetrics(ScrollMetricsNotification n) {
    if (n.depth != 0) return false;
    _consumeScrollMetrics(n.metrics, _applyMetrics);
    return false;
  }

  void _applyMetrics(ScrollMetrics metrics) {
    _reportScrolledUnder(metrics);
    // The reveal grows the reply between state updates.
    if (_glidable && _pinned && !_held && _scroll.hasClients && !_atBottom(0.5) && _atBottom(_glideReach)) {
      if (_userHasList) {
        _followWaiting = true;
      } else {
        _startGlide();
      }
    } else if (_glidable && _pinned && !_held && _scroll.hasClients && !_atBottom(_glideReach)) {
      // Too far to glide, with no new state to set off a follow: the jump it would do.
      if (_userHasList) {
        _followWaiting = true;
      } else {
        _follow();
      }
    }
    // 点开的内容往下长出了视口:不再算贴底,之后的新内容不把它顶走。
    if (_held && _pinned && !_atBottom()) {
      _pinned = false;
      if (!_showJump.value && !_atBottom(160)) _showJump.value = true;
    }
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is UserScrollNotification && n.direction != ScrollDirection.idle) _userTookOver();
    // Dismiss the keyboard only for this list's own drag and a focused text
    // input in its scope. SelectionArea also takes focus, but losing it clears
    // the message's selection.
    if (n is ScrollUpdateNotification && n.dragDetails != null && FocusScope.of(context).hasFocus) {
      final focus = FocusManager.instance.primaryFocus;
      final focusContext = focus?.context;
      if (focusContext != null && focusContext.mounted) {
        final editor = focusContext.findAncestorStateOfType<EditableTextState>();
        if (editor != null && !editor.widget.readOnly && identical(editor.widget.focusNode, focus)) {
          editor.widget.focusNode.unfocus();
        }
      }
    }
    _consumeScrollMetrics(n.metrics, (metrics) => _applyScroll(n, metrics));
    return false;
  }

  void _applyScroll(ScrollNotification n, ScrollMetrics metrics) {
    _reportScrolledUnder(metrics);
    if (n is UserScrollNotification) _held = false;
    if (n is UserScrollNotification && n.direction == ScrollDirection.forward) {
      // 手指往下拖 = 往回看:立刻停止跟随,别和用户抢。
      _pinned = false;
      _goingUp = true;
    } else if (n is UserScrollNotification && n.direction == ScrollDirection.reverse) {
      _goingUp = false;
    } else if (_gliding) {
      // Our own motion: still following, however far behind it is for now.
    } else if (n is ScrollEndNotification) {
      _goingUp = false;
      // Behind only because following waited: that isn't the user leaving.
      if (!_followWaiting || !_pinned) _pinned = _atBottom();
      // The activity that ended is still being replaced.
      scheduleMicrotask(() {
        if (mounted) _resumeFollow();
      });
    } else if (n is ScrollUpdateNotification && !_goingUp && !_followWaiting) {
      _pinned = _atBottom();
    }
    // Show only after leaving the bottom area; once shown, keep it until
    // the list is pinned again. A single threshold reverses the fade on
    // every tiny scroll/layout oscillation around 160.
    final far = !_atBottom(_showJump.value ? 24 : 160);
    if (_showJump.value != far) _showJump.value = far;
    if (!far) {
      _hasNew.value = false;
      _newCount.value = 0;
    }
    _maybeLoadOlder(metrics);
  }

  /// EditableText's reveal request includes its caret padding. The centered
  /// viewport's getOffsetToReveal omits the anchor, so use the actual rectangle
  /// in this viewport instead. Other reveal requests keep Flutter's behavior.
  bool _revealInlineEditor(RenderObject target, Rect? rect, Duration duration, Curve curve) {
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus == null || !focus.mounted || focus.findAncestorStateOfType<_Following>() != this) return false;
    final editor = focus.findAncestorStateOfType<EditableTextState>();
    if (editor == null || editor.widget.readOnly) return false;
    RenderObject? ancestor = editor.renderEditable;
    while (ancestor != null && ancestor != target) {
      ancestor = ancestor.parent;
    }
    if (ancestor == null || !_scroll.hasClients) return false;
    final viewport = _centerKey.currentContext?.findRenderObject()?.parent;
    if (viewport is! RenderViewport || !viewport.hasSize) return false;
    final position = _scroll.position;
    // Do not interrupt a finger or the fling it started. A previous implicit
    // caret animation has an idle user direction and may be superseded.
    if (_fingers > 0 || position.userScrollDirection != ScrollDirection.idle || !position.allowImplicitScrolling) {
      return true;
    }
    final revealed = MatrixUtils.transformRect(target.getTransformTo(viewport), rect ?? target.paintBounds);
    final leading = revealed.top - _topInset;
    final trailing = revealed.bottom - _anchorPixels;
    // When the requested area is taller than the viewport and already spans
    // it, neither edge is preferable (the same rule as showInViewport).
    if (leading < 0 && trailing > 0) return true;
    final shift = trailing > 0 ? trailing : math.min(0.0, leading);
    if (shift.abs() > precisionErrorTolerance) {
      unawaited(position.moveTo(position.pixels + shift, duration: duration, curve: curve));
    }
    return true;
  }

  /// build 期间不能改 notifier(会在同一帧标脏别的元素):挪到帧后。
  void _afterFrame(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) action();
    });
  }
}
