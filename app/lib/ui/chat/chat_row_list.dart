// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Local changes: chat_list.dart's viewport, following and row frames for rows
// that are not a DSH session's (an external agent's conversation).

part of 'chat_list.dart';

/// Rows drawn, scrolled and animated the way [ChatList] does it, for a
/// conversation that is not a DSH session (an external agent's).
///
/// The same centre-anchored viewport: what was there when the list opened
/// grows up from the center, what arrives later grows down from it, so a reply
/// streaming in never moves what is being read further up. The same following
/// ([_Following]): pinned to the bottom, new content is followed in the layout
/// it arrives in (glided to on the fluid tier); a finger on the list makes it
/// wait; leaving the bottom brings the jump button with its unread count. The
/// same rows: [ChatList]'s frames, gaps and the pack's turn dividers, rows
/// fading in once as they arrive, and a turn ending in front of the reader
/// settling into its fold.
///
/// [rows] are [deriveRows]'s. Hand over the same list (identical) while
/// nothing they are made of changed, as [ChatList] does: then a tap that opens
/// a row is not taken for new content. [buildRow] draws a row's content; the
/// list frames it, and draws [TurnProcessRow]s itself (with [buildRow] for the
/// rows folded inside).
class ChatRowList extends ConsumerStatefulWidget {
  const ChatRowList({
    super.key,
    required this.rows,
    required this.buildRow,
    this.turns = const [],
    this.waiting = 0,
    this.topInset = 0,
    this.bottomInset = 0,
    this.scrolledUnder,
    this.scrollable = true,
    this.toTop,
  });

  final List<ChatRow> rows;
  final Widget Function(ChatRow row) buildRow;

  /// The conversation's turns: where the running one starts (it stays below
  /// the center), and which one just ended.
  final List<TurnTrace> turns;

  /// Approvals and questions waiting on the person: the jump button names them.
  final int waiting;

  /// As [ChatList.topInset]: the header's height.
  final double topInset;

  /// As [ChatList.bottomInset]: how far the viewport reaches below the
  /// composer's top edge.
  final double bottomInset;

  /// As [ChatList.scrolledUnder].
  final ValueNotifier<double>? scrolledUnder;

  /// False: a plain column of the same rows for a page that scrolls itself
  /// (no following, no insets).
  final bool scrollable;

  /// As [ChatList.toTop]: the status bar's tap goes to the top (iOS).
  final StatusBarTop? toTop;

  @override
  ConsumerState<ChatRowList> createState() => _ChatRowListState();
}

class _ChatRowListState extends ConsumerState<ChatRowList> with TickerProviderStateMixin, _Following<ChatRowList> {
  @override
  late final _scroll = _TopBoundedScrollController(_leadingBoundary, () => 0);
  @override
  final _centerKey = GlobalKey();
  final _beforeKey = GlobalKey();
  @override
  double _anchorPixels = 0;
  double? _lastViewport;

  /// [ChatRowList.rows] as last taken.
  List<ChatRow>? _taken;
  List<ChatRow> _rows = const [];
  Map<String, int> _index = const {};
  List<TurnTrace> _turns = const [];

  /// As [ChatList]'s: the last row before the center (null: none).
  String? _splitKey;
  bool _splitChosen = false;
  int _lastPendingCount = 0;

  /// As [ChatList]'s: fold rows to settle, rows to fade in (by their order).
  final Set<String> _settling = {};
  final Map<String, int> _fresh = {};

  @override
  double get _topInset => widget.topInset;

  @override
  ValueNotifier<double>? get _scrolledUnder => widget.scrolledUnder;

  /// See [ChatList]'s: the center's real leading edge for a short history.
  double? _leadingBoundary() {
    final before = _beforeKey.currentContext?.findRenderObject();
    if (before is! RenderSliver) return null;
    final rows = before.geometry?.scrollExtent;
    if (rows == null) return null;
    return _anchorPixels - rows - widget.topInset - AppSpace.sm;
  }

  void _goToTop() => unawaited(_runToTop());

  @override
  void initState() {
    super.initState();
    widget.toTop?.onTap = _goToTop;
  }

  @override
  void dispose() {
    if (widget.toTop?.onTap == _goToTop) widget.toTop?.onTap = null;
    _glide.dispose();
    _scroll.dispose();
    _showJump.dispose();
    _hasNew.dispose();
    _newCount.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ChatRowList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.toTop != widget.toTop) {
      if (oldWidget.toTop?.onTap == _goToTop) oldWidget.toTop?.onTap = null;
      widget.toTop?.onTap = _goToTop;
    }
    if (oldWidget.bottomInset != widget.bottomInset && _pinned) _follow();
  }

  int get _split {
    final key = _splitKey;
    if (key == null) return 0;
    final i = _index[key];
    return i == null ? 0 : i + 1;
  }

  /// [ChatList._deriveRows] for rows made elsewhere: what is new, what
  /// settles, where the center is, and whether to follow.
  void _take(List<ChatRow> rows, List<TurnTrace> turns) {
    if (identical(rows, _taken)) return;
    _taken = rows;
    _held = false;
    final previousRows = _rows;
    final previousKeys = _index;
    final previousTurns = _turns;
    final hadSplit = _splitChosen;
    final hadPending = previousRows.any((row) => row is PendingRow);
    _rows = rows;
    _turns = turns;
    _index = {for (var i = 0; i < rows.length; i++) rows[i].key: i};

    // Another conversation in the same place: it opens as if new.
    if (previousRows.isNotEmpty && rows.isNotEmpty && !previousRows.any((row) => _index.containsKey(row.key))) {
      _splitChosen = false;
      _splitKey = null;
      _fresh.clear();
      _settling.clear();
      _lastPendingCount = rows.whereType<PendingRow>().length;
      _stopGlide();
      _pinned = true;
      _goingUp = false;
      _followNow = true;
      _afterFrame(() {
        _showJump.value = false;
        _hasNew.value = false;
        _newCount.value = 0;
      });
    } else if (_pinned && hadSplit) {
      // 只在眼前这一轮结束时平滑收起。
      _settling.addAll(_ChatListState._turnsSettling(previousTurns, turns));
    }
    if (_settling.isNotEmpty) _ChatListState._settlePieces(_settling, _rows, _index, _afterFrame);

    _fresh.removeWhere((key, _) => !_index.containsKey(key));
    if (_splitChosen) _ChatListState._markFreshRows(_fresh, _rows, _split, previousKeys, hadPending: hadPending);

    final pending = rows.whereType<PendingRow>().length;
    if (pending > _lastPendingCount) {
      // 自己刚发了消息:无论之前翻到哪,都回到底部。
      _pinned = true;
      _goingUp = false;
      _followNow = true;
      _afterFrame(() {
        _hasNew.value = false;
        _newCount.value = 0;
      });
    }
    _lastPendingCount = pending;

    final last = turns.lastOrNull;
    final running = last != null && last.running ? last.startSeq : null;
    if (!_splitChosen) {
      _splitChosen = true;
      _splitKey = _ChatListState._lastStableKeyIn(_rows, beforeSeq: running);
      _snapNext = true;
    } else if (_splitKey != null && !_index.containsKey(_splitKey)) {
      // 锚点行被替换(重新同步后结构变了):重新分界,贴底时跟上。
      final folded = _rows.whereType<TurnProcessRow>().where((row) => row.rows.any((child) => child.key == _splitKey));
      _splitKey = folded.isEmpty ? _ChatListState._lastStableKeyIn(_rows, beforeSeq: running) : folded.first.key;
    }

    if (!widget.scrollable) return;
    if (_pinned) {
      _follow();
    } else {
      final added = hadSplit
          ? _ChatListState._addedRows(_rows, _split, previousKeys, previousRows: previousRows, hadPending: hadPending)
          : 0;
      if (added > 0 || _rows.length != previousRows.length || running != null) {
        _afterFrame(() {
          if (_pinned) return;
          _hasNew.value = true;
          if (added > 0) _newCount.value += added;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _take(widget.rows, widget.turns);
    _fluid = AppMotion.fluid(context);
    final style = DshThemeStyle.of(context);
    final shapes = style.shapes;
    final divider = style.components.turnDivider;
    final dividerColor = divider == ThemeTurnDivider.none ? null : Theme.of(context).colorScheme.outlineVariant;
    Widget frameAt(int index) {
      final row = _rows[index];
      final previous = index > 0 ? _rows[index - 1] : null;
      final divided =
          divider != ThemeTurnDivider.none &&
          previous != null &&
          _ChatListState._isUser(row) &&
          !_ChatListState._isUser(previous);
      return _chatRowFrame(
        context,
        row,
        gap: _ChatListState._gapBefore(row, previous, shapes),
        fresh: _fresh.remove(row.key),
        shapes: shapes,
        divider: divided ? divider : ThemeTurnDivider.none,
        dividerColor: dividerColor,
        child: _content(row, shapes),
      );
    }

    if (!widget.scrollable) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (var i = 0; i < _rows.length; i++) frameAt(i)],
      );
    }

    final headroom = ref.watch(petHeadroomProvider);
    ref.listen(petHeadroomProvider, (_, _) {
      if (_pinned) _follow();
    });
    final rows = _rows;
    final split = _split;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.maxHeight;
        if (_lastViewport != null && _lastViewport != viewport && _pinned) _follow();
        // The last line stops clear of the composer, and of a pet standing on it.
        final bottomPad = widget.bottomInset + AppSpace.sm + headroom;
        final anchor = viewport <= 0 ? 1.0 : ((viewport - bottomPad) / viewport).clamp(0.0, 1.0);
        final anchorPixels = viewport * anchor;
        if (_lastViewport != null && !_pinned && _scroll.hasClients) {
          // The composer can shrink when a turn ends: the same history stays in view.
          final shift = anchorPixels - _anchorPixels;
          if (shift != 0) _scroll.position.correctBy(shift);
        }
        _lastViewport = viewport;
        _anchorPixels = anchorPixels;

        return Stack(
          children: [
            Listener(
              onPointerDown: (_) {
                _fingers++;
                // The list stops where it is, under the finger.
                if (_gliding) {
                  _stopGlide();
                  _followWaiting = true;
                }
                _held = true;
              },
              onPointerUp: (_) => _onFingerUp(),
              onPointerCancel: (_) => _onFingerUp(),
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: _onMetrics,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: CustomScrollView(
                    controller: _scroll,
                    physics: _physics,
                    scrollBehavior: ScrollConfiguration.of(context).copyWith(overscroll: false),
                    center: _centerKey,
                    anchor: anchor,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
                    slivers: [
                      SliverToBoxAdapter(child: SizedBox(height: widget.topInset + AppSpace.sm)),
                      SliverList(
                        key: _beforeKey,
                        delegate: SliverChildBuilderDelegate(
                          (context, i) => frameAt(split - 1 - i),
                          childCount: split,
                          findChildIndexCallback: (key) {
                            final i = key is ValueKey<String> ? _index[key.value] : null;
                            return i == null || i >= split ? null : split - 1 - i;
                          },
                        ),
                      ),
                      SliverList(
                        key: _centerKey,
                        delegate: SliverChildBuilderDelegate(
                          (context, i) => frameAt(split + i),
                          childCount: rows.length - split,
                          findChildIndexCallback: (key) {
                            final i = key is ValueKey<String> ? _index[key.value] : null;
                            return i == null || i < split ? null : i - split;
                          },
                        ),
                      ),
                      SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              right: math.max(0.0, (constraints.maxWidth - AppSpace.readingWidth) / 2) + AppSpace.floatInset,
              bottom: widget.bottomInset + 12,
              child: _jumpButtonFor(widget.waiting),
            ),
          ],
        );
      },
    );
  }

  Widget _content(ChatRow row, ThemeShapeSpec shapes) => switch (row) {
    final TurnProcessRow row => TurnProcess(
      row: row,
      settle: _settling.remove(row.key),
      buildRow: widget.buildRow,
      gapBefore: (r, previous) => _ChatListState._gapBefore(r, previous, shapes),
    ),
    QuestionRow() => _InlineEditorReveal(onShow: _revealInlineEditor, child: widget.buildRow(row)),
    _ => widget.buildRow(row),
  };
}
