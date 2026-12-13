// A closed ```dsh-app fence in the reply: the card that runs the app inline.
//
// The WebView is made only near the screen, and only while the budget has
// room (DshAppBudget: two at once); others show 「点按运行」. Off screen it is
// paused; far off screen, or closed for another app, it goes (its height is
// remembered, so the list doesn't jump when it comes back). Full screen takes
// the same WebView (DshAppPage) and gives it back.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../l10n/l10n.dart';
import '../../common/smooth_size.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../../web/web_view_page.dart' show RendererGone;
import 'dsh_ui_app_budget.dart';
import 'dsh_ui_app_document.dart';
import 'dsh_ui_app_frame.dart';
import 'dsh_ui_app_page.dart';
import 'dsh_ui_app_session.dart';
import 'dsh_ui_scope.dart';
import 'dsh_ui_style.dart';

/// Inline, the chat keeps vertical drags (it scrolls over the card); the app
/// gets taps and sideways drags, and vertical ones too once its page scrolls
/// inside the card.
final _inlineGestures = <Factory<OneSequenceGestureRecognizer>>{
  Factory<OneSequenceGestureRecognizer>(HorizontalDragGestureRecognizer.new),
};
final _scrollingGestures = <Factory<OneSequenceGestureRecognizer>>{
  ..._inlineGestures,
  Factory<OneSequenceGestureRecognizer>(VerticalDragGestureRecognizer.new),
};

class DshAppLive extends StatefulWidget {
  const DshAppLive({super.key, required this.source, required this.title, this.html = false, this.onSource});

  final String source;
  final String title;

  /// A plain ```html block (see [DshAppSession.html]).
  final bool html;

  /// Shows the source in place of the card; null: the source opens in a sheet.
  final VoidCallback? onSource;

  @override
  State<DshAppLive> createState() => _DshAppLiveState();
}

class _DshAppLiveState extends State<DshAppLive> {
  /// Heights apps were last shown at (per source, this run): a card that
  /// comes back starts at it.
  static final _heights = <int, double>{};

  DshAppSession? _session;

  /// Wants to run, no room (or closed for another): 「点按运行」.
  bool _waiting = false;

  /// Within half a screen of the viewport / overlapping it.
  bool _near = false;
  bool _onScreen = false;

  /// Started (or tried to) since it came near.
  bool _tried = false;

  /// In a chat message ([DshUiScope]): starts by itself near the screen.
  /// Elsewhere (a character card's notes, a preview) it runs only on a tap:
  /// nobody chose to run that page.
  bool _auto = false;

  /// What the running app was last told: on screen, or paused.
  bool? _visible;

  /// The route is drawn (not under an opaque page) and the app in front.
  bool _routeVisible = true;
  bool _foreground = true;

  /// The WebView is being dropped here so the full-screen page can take it.
  bool _opening = false;
  bool _errorsOpen = false;

  late double _height = _heights[widget.source.hashCode] ?? DshAppLimits.placeholderHeight;
  double? _pendingHeight;
  Timer? _heightTimer;
  bool _ghostGone = false;
  ScrollPosition? _position;

  /// The list is being dragged or flung: cards it passes don't start (a
  /// WebView made and dropped for each would stutter the fling); the ones
  /// near the screen once it settles do.
  ValueListenable<bool>? _scrolling;
  bool _checkQueued = false;
  late final AppLifecycleListener _lifecycle;
  late DshAppLook _look;
  Widget? _web;
  (WebViewController, bool)? _webFor;

  @override
  void initState() {
    super.initState();
    DshAppBudget.instance.addListener(_onBudget);
    _lifecycle = AppLifecycleListener(onHide: () => _setForeground(false), onShow: () => _setForeground(true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible = TickerMode.valuesOf(context).enabled;
    _auto = DshUiScope.maybeOf(context) != null;
    _look = DshAppLook.of(context, background: context.dshUiCardSurface, well: context.dshUiWell);
    // Full screen has its own look; the card's comes back with the WebView.
    if (_session case final session? when !session.fullscreen && !_opening) session.setLook(_look);
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_scheduleCheck);
      _scrolling?.removeListener(_onScrolling);
      _position = position?..addListener(_scheduleCheck);
      _scrolling = position?.isScrollingNotifier?..addListener(_onScrolling);
    }
    _scheduleCheck();
  }

  @override
  void dispose() {
    DshAppBudget.instance.removeListener(_onBudget);
    _position?.removeListener(_scheduleCheck);
    _scrolling?.removeListener(_onScrolling);
    _lifecycle.dispose();
    _heightTimer?.cancel();
    _stop();
    super.dispose();
  }

  bool get _flinging => _scrolling?.value ?? false;

  /// The list came to rest: start here if it is near, or take a place freed
  /// while it moved.
  void _onScrolling() {
    if (_flinging) return;
    _scheduleCheck();
    _onBudget();
  }

  /// The App went to the background or came back. No frame comes while it
  /// is away, so the app hears it now, from where the card last was; the
  /// check after the next frame only corrects that.
  void _setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    _applyVisible();
    _scheduleCheck();
  }

  /// After layout: where the card is now. From build, the frame being built
  /// is the one to wait for.
  void _scheduleCheck({bool frame = true}) {
    if (_checkQueued) return;
    _checkQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkQueued = false;
      if (mounted) _check();
    });
    if (frame) WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// How far the card is from the viewport (logical px; negative: on it),
  /// and the viewport's extent. On screen when there is no viewport.
  (double, double) _distance() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return (double.infinity, 0);
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport is! RenderBox) return (-1, 0);
    final rect = MatrixUtils.transformRect(box.getTransformTo(viewport), Offset.zero & box.size);
    final size = (viewport as RenderBox).size;
    if (!rect.isFinite) return (double.infinity, size.height);
    final vertical = (_position?.axis ?? Axis.vertical) == Axis.vertical;
    return vertical
        ? (math.max(-rect.bottom, rect.top - size.height), size.height)
        : (math.max(-rect.right, rect.left - size.width), size.width);
  }

  void _check() {
    final (distance, extent) = _distance();
    _onScreen = distance < 0;
    _near = distance < extent * 0.5;
    final session = _session;
    if (session == null) {
      // One try each time it comes near; after that only a free place
      // ([_onBudget]) or a tap starts it, so two apps never take turns
      // closing each other.
      if (!_near) {
        _tried = false;
      } else if (!_tried && _auto && _routeVisible && _foreground && DshAppBudget.instance.ready && !_flinging) {
        _tried = true;
        _run(user: false);
      }
      return;
    }
    if (session.fullscreen || _opening) return;
    if (distance > math.max(extent, 400) * 3) {
      setState(_stop);
      return;
    }
    _applyVisible();
  }

  /// Tells the running app whether it can be seen (on screen, its page on
  /// top, the App in front); only a change reaches it.
  void _applyVisible() {
    final session = _session;
    if (session == null || session.fullscreen) return;
    final visible = _onScreen && _routeVisible && _foreground;
    // Opening full screen (the page takes it after the next frame): still
    // this card's to pause if the App goes away first, as no frame comes
    // then; the page wakes it as it takes over.
    if (_opening && _foreground) return;
    if (visible == _visible) return;
    _visible = visible;
    session.ticket.visible = visible;
    session.shown = visible;
    visible ? session.resume() : session.pause();
  }

  /// Another app stopped: one waiting on screen takes its place. Or the
  /// phone's size came in: one near the screen starts now.
  void _onBudget() {
    if (!mounted || !_auto || _session != null || !_near || !_routeVisible || !_foreground || _flinging) return;
    if (_waiting) {
      _run(user: false, evict: false);
    } else if (!_tried) {
      _scheduleCheck();
    }
  }

  /// Starts the app if the budget lets it; [user]: the person tapped run.
  void _run({required bool user, bool evict = true}) {
    final ticket = DshAppBudget.instance.request(onEvict: _onEvicted, user: user, evict: evict);
    if (ticket == null) {
      if (!_waiting) setState(() => _waiting = true);
      return;
    }
    ticket.visible = _onScreen;
    _visible = null;
    _phase = null;
    _fullscreen = false;
    _errorCount = 0;
    _fix = null;
    _scrolls = true;
    setState(() {
      _waiting = false;
      _ghostGone = false;
      _session =
          DshAppSession(source: widget.source, title: widget.title, ticket: ticket, look: _look, html: widget.html)
            ..host = _host
            ..shown = _onScreen
            ..addListener(_onSession)
            ..start();
    });
  }

  void _onEvicted() {
    if (!mounted) return;
    setState(() {
      _stop();
      _waiting = true;
    });
  }

  void _stop() {
    final session = _session;
    if (session == null) return;
    _session = null;
    _web = null;
    _webFor = null;
    _errorsOpen = false;
    session.removeListener(_onSession);
    if (!session.fullscreen) session.host = null;
    session.release();
  }

  BuildContext? _host() => mounted ? context : null;

  DshAppPhase? _phase;
  bool? _fullscreen;
  int _errorCount = 0;
  (bool, bool)? _fix;

  /// The page is taller than the card: it scrolls inside and takes vertical
  /// drags. Tracked apart from the shown height, which stops at the cap
  /// while the page goes on growing. Unknown (no console on this platform):
  /// it may scroll.
  bool _scrolls = true;

  void _onSession() {
    final session = _session;
    if (session == null || !mounted) return;
    final fix = (session.fixing, session.fixed);
    final scrolls = (session.contentHeight ?? double.infinity) > DshAppLimits.maxHeight + 1;
    final changed =
        session.phase != _phase ||
        session.fullscreen != _fullscreen ||
        session.errors.length != _errorCount ||
        fix != _fix ||
        scrolls != _scrolls;
    _scrolls = scrolls;
    // Sent: the panel has done its job.
    if (session.fixed && _fix?.$2 == false) _errorsOpen = false;
    _fix = fix;
    if (session.fullscreen != _fullscreen && !session.fullscreen) {
      // Back from full screen: the card shows it again, in the card's look.
      session
        ..host = _host
        ..setLook(_look);
      _visible = null;
      _scheduleCheck();
    }
    if (session.phase != _phase && session.phase == DshAppPhase.loading) _ghostGone = false;
    _phase = session.phase;
    _fullscreen = session.fullscreen;
    _errorCount = session.errors.length;
    if (session.errors.isEmpty) _errorsOpen = false;
    if (changed) setState(() {});
    if (session.phase == DshAppPhase.ready && !session.fullscreen) {
      _measured(session.contentHeight ?? (session.measures ? null : DshAppLimits.maxHeight));
    }
  }

  /// The page's height, at most every 120 ms (a page that animates its
  /// height would otherwise resize the WebView every frame).
  void _measured(double? content) {
    if (content == null) return;
    final height = content.clamp(DshAppLimits.minHeight, DshAppLimits.maxHeight).toDouble();
    if (_heightTimer?.isActive ?? false) {
      _pendingHeight = height;
      return;
    }
    _applyHeight(height);
    _heightTimer = Timer(const Duration(milliseconds: 120), () {
      final pending = _pendingHeight;
      _pendingHeight = null;
      if (pending != null && mounted) _applyHeight(pending);
    });
  }

  void _applyHeight(double height) {
    if ((height - _height).abs() < 1) return;
    setState(() => _height = height);
    _heights.remove(widget.source.hashCode);
    _heights[widget.source.hashCode] = height;
    if (_heights.length > 64) _heights.remove(_heights.keys.first);
  }

  void _openFullscreen() {
    final session = _session;
    if (session == null || _opening || session.fullscreen) return;
    // Drop the WebView here first: one WebView, one platform view at a time.
    setState(() => _opening = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _opening = false;
      if (!mounted) return;
      if (_session != session) {
        setState(() {});
        return;
      }
      session.beginFullscreen();
      CardOrigin.remember(context);
      unawaited(Navigator.of(context).push(DshAppPage.route(session, reply: dshAppReplyOf(context))));
    });
  }

  /// How 「让 AI 修复」 is sent: only while the reply can be answered.
  DshUiSend? _fixSend() {
    final scope = DshUiScope.maybeOf(context);
    return scope != null && scope.state.canAnswer ? scope.onAskResend : null;
  }

  Widget _webView(DshAppSession session) {
    final scrolls = _scrolls;
    final key = (session.controller, scrolls);
    if (_webFor != key) {
      _webFor = key;
      _web = WebViewWidget(
        key: ObjectKey(session.controller),
        controller: session.controller,
        gestureRecognizers: scrolls ? _scrollingGestures : _inlineGestures,
      );
    }
    return _web!;
  }

  Widget _live(DshAppSession session) {
    final ready = session.phase == DshAppPhase.ready;
    final duration = AppMotion.of(context, AppMotion.standard);
    return SizedBox(
      height: _height,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          // Laid out at the tallest the card allows while hidden: the page
          // measures itself there, then the card takes its height.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: ready ? _height : DshAppLimits.maxHeight,
            child: IgnorePointer(
              ignoring: !ready,
              child: AnimatedOpacity(
                opacity: ready ? 1 : dshAppHiddenOpacity,
                duration: duration,
                curve: AppMotion.std,
                child: Listener(onPointerDown: (_) => session.touched(), child: _webView(session)),
              ),
            ),
          ),
          if (!_ghostGone)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: ready ? 0 : 1,
                  duration: duration,
                  curve: AppMotion.std,
                  onEnd: () {
                    if (mounted && _session?.phase == DshAppPhase.ready) setState(() => _ghostGone = true);
                  },
                  child: Semantics(
                    label: context.l10n.viewAppStarting,
                    child: DshAppGhost(height: _height),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The card may have moved without a scroll (the reply above grew).
    _scheduleCheck(frame: false);
    final l10n = context.l10n;
    final session = _session;
    final Widget body;
    if (session == null) {
      // Not near the screen yet: a still skeleton (nothing ticks off screen).
      body = _waiting || !_auto
          ? DshAppStill(
              height: _height,
              icon: AppIcons.play,
              label: l10n.viewAppTapToRun,
              onTap: () => _run(user: true),
            )
          : DshAppGhost(height: _height, breathing: false);
    } else if (session.fullscreen || _opening) {
      body = DshAppStill(height: _height, icon: AppIcons.fullscreen, label: l10n.viewAppInFullscreen);
    } else if (session.phase == DshAppPhase.gone) {
      body = SizedBox(
        height: _height,
        child: RendererGone(label: l10n.viewAppClosed, onReopen: session.reload),
      );
    } else {
      body = _live(session);
    }
    final errors = session?.errors ?? const <String>[];
    final send = _fixSend();
    final duration = AppMotion.of(context, AppMotion.standard);
    return DshAppFrame(
      header: DshAppHeader(
        title: widget.title,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (errors.isNotEmpty)
              DshAppErrorPill(
                count: errors.length,
                open: _errorsOpen,
                onTap: () => setState(() => _errorsOpen = !_errorsOpen),
              ),
            DshAppAction(
              icon: AppIcons.code,
              tooltip: l10n.viewAppSource,
              onPressed: widget.onSource ?? () => showDshAppSource(context, title: widget.title, source: widget.source),
            ),
            if (session != null) ...[
              DshAppAction(
                icon: AppIcons.refresh,
                tooltip: l10n.viewAppReload,
                onPressed: session.fullscreen ? null : session.reload,
              ),
              DshAppAction(
                icon: AppIcons.fullscreen,
                tooltip: l10n.viewAppFullscreen,
                onPressed: session.phase == DshAppPhase.gone || session.fullscreen ? null : _openFullscreen,
              ),
            ],
          ],
        ),
      ),
      panel: SmoothSize(
        duration: duration,
        curve: AppMotion.std,
        alignment: Alignment.topCenter,
        child: _errorsOpen && errors.isNotEmpty
            ? DshAppErrorPanel(
                errors: errors,
                busy: session!.fixing,
                onFix: send == null || session.fixed ? null : () => session.askFix(send),
              )
            : const SizedBox(width: double.infinity),
      ),
      body: SmoothSize(duration: duration, curve: AppMotion.std, alignment: Alignment.topCenter, child: body),
    );
  }
}
