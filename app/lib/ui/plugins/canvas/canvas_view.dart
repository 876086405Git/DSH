// Cross-platform offline sandbox canvas host widget, opener, and signed entry card:
// - Uses existing webview_flutter on Android, iOS, and HarmonyOS (zero new deps).
// - Enforces 1500 ms real pointer gesture window via Listener before allowing
//   `invoke` or `openLink` side effects (blocks synthetic/timer calls).
// - Intercepts all non-canvas navigations (only confirmed public https links
//   open externally; origin escapes trip the 5-minute circuit breaker).
// - Seamlessly degrades to the canvas's declared `fallbackPanel` when WebView
//   is unsupported (Windows/Linux), offline, or circuit-broken.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshGoData, DshGoEvent, DshGoScope;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_capabilities.dart' show nativeCanvasWebViewSupported;
import '../../../plugins/native/native_icons.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../state/hosts_state.dart';
import '../../chat/dsh_ui/dsh_ui_app_session.dart' show dshAppHiddenOpacity;
import '../../common/app_sheet.dart';
import '../../common/empty_view.dart';
import '../../common/list_page_row.dart';
import '../../shell/page_frame.dart';
import '../../theme/app_icons.dart';
import '../../web/web_view_guard.dart';
import '../native/native_panel.dart';
import '../native/native_taps.dart';
import '../view/plugin_view.dart' show PluginFrame;
import 'canvas_host.dart';
import 'canvas_protocol.dart';
import 'canvas_server.dart';

/// Opens [canvas] in a full page or resizable bottom sheet (per `canvas.sheet`),
/// falling back immediately to its declared `fallbackPanel` when WebView is
/// unavailable on this platform or the canvas is currently circuit-broken.
Future<void> openNativeCanvasScreen(
  BuildContext context,
  WidgetRef ref,
  NativeCanvas canvas, {
  String? sessionId,
  String backend = 'dsh',
  Map<String, Object?> params = const {},
}) async {
  final plugin = ref.read(nativeContributionsProvider).plugin(canvas.package);
  final fallback = _fallbackPanelOf(plugin, canvas);
  final host = ref.read(canvasHostProvider);
  final circuitOpen = host.isCircuitOpen(canvas.package, canvas.id);

  if (!nativeCanvasWebViewSupported) {
    if (fallback != null) {
      await openNativePanel(context, fallback, sessionId: sessionId, backend: backend);
      return;
    }
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(context.l10n.plugslotsCanvasUnavailable)));
    }
    return;
  }

  if (circuitOpen && fallback != null) {
    final title = ref.read(nativePluginTitleProvider(canvas.package));
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(context.l10n.plugslotsCanvasCircuitOpen(title))));
      await openNativePanel(context, fallback, sessionId: sessionId, backend: backend);
    }
    return;
  }

  if (!context.mounted) return;
  if (canvas.sheet) {
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (_) => _NativeCanvasSheet(canvas: canvas, sessionId: sessionId, backend: backend, params: params),
    );
    return;
  }
  await Navigator.of(
    context,
  ).push(NativeCanvasPage.route(canvas: canvas, sessionId: sessionId, backend: backend, params: params));
}

NativePanel? _fallbackPanelOf(NativePlugin? plugin, NativeCanvas canvas) {
  final id = canvas.fallbackPanel;
  if (plugin == null || id == null || id.isEmpty) return null;
  return plugin.panels.where((p) => p.id == id).firstOrNull;
}

/// Compact signed card launching [canvas] without instantiating a WebView inline
/// (preserves the global 1-active-canvas budget across sheets and detail lists).
class NativeCanvasEntryCard extends ConsumerWidget {
  const NativeCanvasEntryCard({
    super.key,
    required this.canvas,
    this.sessionId,
    this.backend = 'dsh',
    this.params = const {},
  });

  final NativeCanvas canvas;
  final String? sessionId;
  final String backend;
  final Map<String, Object?> params;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final plugin = ref.watch(nativeContributionsProvider.select((c) => c.plugin(canvas.package)));
    final pluginTitle = ref.watch(nativePluginTitleProvider(canvas.package));
    final pluginIcon = plugin?.icon;
    final icon = nativeIcon(canvas.icon) ?? AppIcons.browser;
    final fallback = _fallbackPanelOf(plugin, canvas);
    final subtitle = nativeCanvasWebViewSupported
        ? l10n.plugslotsSurfaceCanvases
        : (fallback != null ? fallback.title : l10n.plugslotsCanvasUnavailable);
    return PluginFrame(
      pluginName: pluginTitle,
      icon: pluginIcon,
      child: ListPageRow(
        key: ValueKey('native-canvas-entry|${canvas.package}|${canvas.id}'),
        icon: icon,
        title: canvas.title,
        subtitle: subtitle,
        chevron: true,
        onTap: plugin == null
            ? null
            : () => unawaited(
                openNativeCanvas(context, ref, plugin, canvas, sessionId: sessionId, backend: backend, params: params),
              ),
      ),
    );
  }
}

/// Dedicated full-screen page hosting one [NativeCanvasView].
class NativeCanvasPage extends StatelessWidget {
  const NativeCanvasPage({
    super.key,
    required this.canvas,
    this.sessionId,
    this.backend = 'dsh',
    this.params = const {},
  });

  final NativeCanvas canvas;
  final String? sessionId;
  final String backend;
  final Map<String, Object?> params;

  static Route<void> route({
    required NativeCanvas canvas,
    String? sessionId,
    String backend = 'dsh',
    Map<String, Object?> params = const {},
  }) => MaterialPageRoute<void>(
    builder: (_) => NativeCanvasPage(canvas: canvas, sessionId: sessionId, backend: backend, params: params),
  );

  @override
  Widget build(BuildContext context) => AppPage(
    title: canvas.title,
    showLargeTitle: false,
    padBottom: false,
    slivers: [
      SliverFillRemaining(
        hasScrollBody: true,
        child: NativeCanvasView(canvas: canvas, sessionId: sessionId, backend: backend, params: params),
      ),
    ],
  );
}

/// Resizable modal bottom sheet hosting a `presentation: "sheet"` canvas.
class _NativeCanvasSheet extends StatefulWidget {
  const _NativeCanvasSheet({
    required this.canvas,
    this.sessionId,
    this.backend = 'dsh',
    this.params = const {},
  });

  final NativeCanvas canvas;
  final String? sessionId;
  final String backend;
  final Map<String, Object?> params;

  @override
  State<_NativeCanvasSheet> createState() => _NativeCanvasSheetState();
}

class _NativeCanvasSheetState extends State<_NativeCanvasSheet> {
  double _height = 360;

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.sizeOf(context).height;
    final maxH = (screenH * 0.82).clamp(CanvasLimits.minSheetHeight, CanvasLimits.maxSheetHeight);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final height = _height.clamp(CanvasLimits.minSheetHeight, maxH);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(widget.canvas.title),
          SizedBox(
            height: height,
            child: Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, bottom + 12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: NativeCanvasView(
                  canvas: widget.canvas,
                  sessionId: widget.sessionId,
                  backend: widget.backend,
                  params: widget.params,
                  sheet: true,
                  onResize: (next) {
                    if (!mounted) return;
                    final clamped = next.clamp(CanvasLimits.minSheetHeight, maxH);
                    if ((clamped - _height).abs() >= 2) setState(() => _height = clamped);
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _CanvasPhase { loading, ready, offline, crashed, circuitOpen, unavailable }

/// Sandboxed offline canvas WebView widget with automatic fallback degradation.
class NativeCanvasView extends ConsumerStatefulWidget {
  const NativeCanvasView({
    super.key,
    required this.canvas,
    this.sessionId,
    this.backend = 'dsh',
    this.params = const {},
    this.embedded = false,
    this.sheet = false,
    this.onResize,
  });

  final NativeCanvas canvas;
  final String? sessionId;
  final String backend;
  final Map<String, Object?> params;
  final bool embedded;
  final bool sheet;
  final ValueChanged<double>? onResize;

  @override
  ConsumerState<NativeCanvasView> createState() => _NativeCanvasViewState();
}

class _NativeCanvasViewState extends ConsumerState<NativeCanvasView> {
  static const _themeDebounce = Duration(milliseconds: 160);

  _CanvasPhase _phase = _CanvasPhase.loading;
  bool _useFallback = false;
  CanvasServer? _server;
  CanvasLease? _lease;
  CanvasFrameGuard? _frameGuard;
  WebViewController? _controller;
  WebViewGuard? _guard;
  StreamSubscription<DshGoEvent>? _dataSub;
  Timer? _themeTimer;
  CanvasThemeTokens? _lastTheme;
  CanvasThemeTokens? _pendingTheme;
  Object? _latestData;
  String? _latestRev;
  DateTime? _lastPointerDown;
  int _generation = 0;
  bool _tickerVisible = true;
  bool _effectiveVisible = true;
  bool _linkOpen = false;
  late CanvasHost _host;

  DshGoScope get _scope => DshGoScope(sessionId: widget.sessionId, backend: widget.backend);

  @override
  void initState() {
    super.initState();
    _host = ref.read(canvasHostProvider);
    _effectiveVisible = _tickerVisible && !_host.isBackground;
    _host.addListener(_onHostChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _tickerVisible) {
      _tickerVisible = visible;
      final lease = _lease;
      if (lease != null && !lease.isReleased) {
        _host.setVisible(lease, visible);
      }
      _syncEffectiveVisibility();
    }
    final nextTheme = CanvasThemeTokens.fromTheme(
      Theme.of(context),
      textScale: MediaQuery.textScalerOf(context).scale(1),
    );
    if (_lastTheme != null && nextTheme != _lastTheme) {
      _pendingTheme = nextTheme;
      _themeTimer?.cancel();
      _themeTimer = Timer(_themeDebounce, () {
        if (!mounted || _phase != _CanvasPhase.ready) return;
        final theme = _pendingTheme;
        if (theme == null || theme == _lastTheme) return;
        _pushTheme(theme);
      });
    } else {
      _pendingTheme = nextTheme;
    }
  }

  @override
  void didUpdateWidget(NativeCanvasView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.canvas.package != widget.canvas.package ||
        oldWidget.canvas.id != widget.canvas.id ||
        oldWidget.sessionId != widget.sessionId ||
        oldWidget.backend != widget.backend) {
      _useFallback = false;
      _latestData = null;
      _latestRev = null;
      unawaited(_start());
    }
  }

  @override
  void dispose() {
    _generation++;
    _host.removeListener(_onHostChanged);
    unawaited(_teardown(releaseLease: true));
    super.dispose();
  }

  void _onHostChanged() {
    if (!mounted) return;
    _syncEffectiveVisibility();
    if (_host.isCircuitOpen(widget.canvas.package, widget.canvas.id) && _phase != _CanvasPhase.circuitOpen) {
      setState(() => _phase = _CanvasPhase.circuitOpen);
    }
  }

  void _syncEffectiveVisibility() {
    final next = _tickerVisible && !_host.isBackground;
    if (next == _effectiveVisible) return;
    _effectiveVisible = next;
    final controller = _controller;
    if (controller != null && _phase == _CanvasPhase.ready) {
      unawaited(_quiet(() => controller.runJavaScript(canvasDeliverScript('quiet', {'hidden': !next}))));
      if (next) {
        unawaited(_guard?.resume());
      } else {
        unawaited(_guard?.pause());
      }
    }
  }

  Future<void> _start() async {
    final gen = ++_generation;
    await _teardown(releaseLease: true);
    if (!mounted || gen != _generation) return;

    if (!nativeCanvasWebViewSupported) {
      setState(() => _phase = _CanvasPhase.unavailable);
      return;
    }
    if (_host.isCircuitOpen(widget.canvas.package, widget.canvas.id)) {
      setState(() => _phase = _CanvasPhase.circuitOpen);
      return;
    }
    final bridge = ref.read(nativeBridgeProvider);
    if (bridge == null) {
      setState(() => _phase = _CanvasPhase.offline);
      return;
    }

    setState(() => _phase = _CanvasPhase.loading);

    final clock = ref.read(nativeClockProvider);
    final rpcNonce = nextCanvasRpcNonce();
    final frameGuard = CanvasFrameGuard(nonce: rpcNonce, clock: clock);

    final CanvasServer server;
    try {
      server = await CanvasServer.startFromBridge(
        bridge: bridge,
        pkg: widget.canvas.package,
        canvasId: widget.canvas.id,
        rpcNonce: rpcNonce,
        initialHidden: !_effectiveVisible,
      );
    } catch (_) {
      if (!mounted || gen != _generation) return;
      final tripped = _host.recordFault(widget.canvas.package, widget.canvas.id, CanvasFaultKind.loadError);
      setState(() => _phase = tripped ? _CanvasPhase.circuitOpen : _CanvasPhase.offline);
      return;
    }

    if (!mounted || gen != _generation) {
      await server.close();
      return;
    }

    final lease = _host.acquire(
      package: widget.canvas.package,
      id: widget.canvas.id,
      onRelease: (reason) => _onHostReleased(gen, reason),
      onPing: (pingId) => _sendPing(gen, pingId),
    );
    _server = server;
    _lease = lease;
    _frameGuard = frameGuard;
    if (!_tickerVisible) _host.setVisible(lease, false);

    final controller = WebViewController(onPermissionRequest: (request) => unawaited(request.deny()));
    final guard = WebViewGuard(
      onGone: (_) {
        if (gen != _generation) return;
        final active = _lease;
        if (active != null && !active.isReleased) {
          _host.recordFault(widget.canvas.package, widget.canvas.id, CanvasFaultKind.rendererGone);
          unawaited(_host.release(active, reason: CanvasReleaseReason.rendererGone));
        } else {
          unawaited(_onHostReleased(gen, CanvasReleaseReason.rendererGone));
        }
      },
    );
    _controller = controller;
    _guard = guard;

    final theme = _pendingTheme ??
        CanvasThemeTokens.fromTheme(
          Theme.of(context),
          textScale: MediaQuery.textScalerOf(context).scale(1),
        );
    _lastTheme = theme;

    await Future.wait([
      _quiet(() => controller.setJavaScriptMode(JavaScriptMode.unrestricted)),
      _quiet(() => controller.setBackgroundColor(Colors.transparent)),
      _quiet(() => controller.enableZoom(false)),
      _quiet(() => controller.setOverScrollMode(WebViewOverScrollMode.never)),
      _quiet(() => controller.addJavaScriptChannel(canvasJsChannel, onMessageReceived: (m) => _onJsMessage(gen, m))),
      _quiet(
        () => controller.setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (req) => _onNavigation(gen, req),
            onPageStarted: (url) => _onPageStarted(gen, url),
            onWebResourceError: (err) {
              if (err.isForMainFrame == true) {
                unawaited(_onMainFrameError(gen));
              }
            },
          ),
        ),
      ),
      if (controller.platform case final AndroidWebViewController android) ...[
        _quiet(() => android.setAllowFileAccess(false)),
        _quiet(() => android.setAllowContentAccess(false)),
        _quiet(() => android.setGeolocationEnabled(false)),
      ],
    ]);

    if (!mounted || gen != _generation) return;
    await _quiet(() => guard.attach(controller, dark: theme.dark, textZoom: theme.textZoom));
    if (!mounted || gen != _generation) return;

    _subscribeLiveData(gen);
    await _quiet(() => controller.loadRequest(server.entryUrl));
    if (mounted && gen == _generation) setState(() {});
  }

  void _subscribeLiveData(int gen) {
    unawaited(_dataSub?.cancel());
    _dataSub = null;
    if (!widget.canvas.live) return;
    final stream = ref.read(nativeStreamProvider);
    if (stream == null) return;
    _dataSub = stream
        .subscribe(pkg: widget.canvas.package, id: widget.canvas.id, scope: _scope)
        .listen((event) {
          if (!mounted || gen != _generation) return;
          if (event case DshGoData(:final data, :final rev)) {
            _latestData = data;
            _latestRev = rev;
            if (_phase == _CanvasPhase.ready) {
              _deliver(gen, 'state.patch', {'rev': rev, 'data': data});
            }
          }
        });
  }

  Future<void> _onHostReleased(int gen, CanvasReleaseReason reason) async {
    if (gen != _generation) return;
    await _teardown(releaseLease: false);
    if (!mounted || gen != _generation) return;
    if (reason == CanvasReleaseReason.closed) return;
    final circuitOpen = _host.isCircuitOpen(widget.canvas.package, widget.canvas.id);
    setState(() => _phase = circuitOpen ? _CanvasPhase.circuitOpen : _CanvasPhase.crashed);
  }

  Future<void> _onMainFrameError(int gen) async {
    if (!mounted || gen != _generation || _phase == _CanvasPhase.ready) return;
    final tripped = _host.recordFault(widget.canvas.package, widget.canvas.id, CanvasFaultKind.loadError);
    await _teardown(releaseLease: true);
    if (!mounted || gen != _generation) return;
    setState(() => _phase = tripped ? _CanvasPhase.circuitOpen : _CanvasPhase.offline);
  }

  void _sendPing(int gen, int pingId) {
    if (!mounted || gen != _generation || _phase != _CanvasPhase.ready) return;
    _deliver(gen, 'ping', {'id': pingId});
  }

  void _pushTheme(CanvasThemeTokens theme) {
    _lastTheme = theme;
    _deliver(_generation, 'theme.tokens', theme.toJson());
    unawaited(_guard?.setDark(theme.dark));
    unawaited(_guard?.setTextZoom(theme.textZoom));
  }

  void _deliver(int gen, String type, Object? payload) {
    if (!mounted || gen != _generation) return;
    final controller = _controller;
    if (controller == null) return;
    unawaited(_quiet(() => controller.runJavaScript(canvasDeliverScript(type, payload))));
  }

  NavigationDecision _onNavigation(int gen, NavigationRequest request) {
    if (gen != _generation) return NavigationDecision.prevent;
    final server = _server;
    // Allow only the entry HTML document itself; reject navigations to secondary
    // `.html`/`.htm` assets or any external/bridge origin.
    if (server != null && server.isEntryUrl(request.url)) {
      return NavigationDecision.navigate;
    }
    if (!request.isMainFrame) return NavigationDecision.prevent;
    if (server != null && server.owns(request.url)) return NavigationDecision.prevent;
    final external = parseCanvasExternalLink(request.url);
    if (external != null) {
      unawaited(_handleExternalLink(gen, external));
    }
    return NavigationDecision.prevent;
  }

  void _onPageStarted(int gen, String url) {
    if (gen != _generation || url == 'about:blank') return;
    final server = _server;
    if (server == null || server.owns(url)) return;
    // Main-frame origin escape (e.g. form POST): kill immediately and trip circuit breaker.
    final controller = _controller;
    if (controller != null) {
      unawaited(_quiet(() => controller.loadRequest(Uri.parse('about:blank'))));
    }
    _host.recordFault(widget.canvas.package, widget.canvas.id, CanvasFaultKind.originEscape);
    final lease = _lease;
    if (lease != null && !lease.isReleased) {
      unawaited(_host.release(lease, reason: CanvasReleaseReason.originEscape));
    } else {
      unawaited(_onHostReleased(gen, CanvasReleaseReason.originEscape));
    }
  }

  void _onJsMessage(int gen, JavaScriptMessage raw) {
    if (!mounted || gen != _generation) return;
    final guard = _frameGuard;
    if (guard == null) return;
    final result = guard.parse(raw.message);
    if (!result.isOk) {
      if (result.rejectReason == 'rate-limited') {
        ref.read(nativeDiagnosticsProvider.notifier).report(widget.canvas.package, '/canvas/${widget.canvas.id}', [
          NativeIssue('', nativeIssueText('rate-limited'), code: 'rate-limited'),
        ]);
      }
      if (result.rejectedReqId case final reqId?) {
        _deliver(gen, 'invoke.result', {'reqId': reqId, 'ok': false, 'error': result.rejectReason ?? 'invoke-rejected'});
      }
      return;
    }
    switch (result.message!) {
      case CanvasReady(:final height):
        final lease = _lease;
        if (lease != null) _host.markReady(lease);
        if (height != null && widget.sheet) widget.onResize?.call(height);
        if (_phase != _CanvasPhase.ready) {
          setState(() => _phase = _CanvasPhase.ready);
        }
        final theme = _lastTheme ??
            CanvasThemeTokens.fromTheme(
              Theme.of(context),
              textScale: MediaQuery.textScalerOf(context).scale(1),
            );
        _deliver(gen, 'init', {
          'v': 1,
          'pkg': widget.canvas.package,
          'id': widget.canvas.id,
          'scope': _scope.toJson(),
          'params': widget.params,
          'theme': theme.toJson(),
          'data': _latestData,
          'rev': _latestRev,
          'locale': ref.read(nativeLocaleProvider),
        });
        if (!_effectiveVisible) {
          _deliver(gen, 'quiet', {'hidden': true});
          unawaited(_guard?.pause());
        }

      case CanvasPong(:final id):
        final lease = _lease;
        if (lease != null) _host.ackPong(lease, id);

      case CanvasResize(:final height):
        if (widget.sheet) widget.onResize?.call(height);

      case CanvasInvoke(:final reqId, :final actionId, :final payload):
        unawaited(_handleInvoke(gen, reqId: reqId, actionId: actionId, payload: payload));

      case CanvasOpenLink(:final url):
        unawaited(_handleExternalLink(gen, url));

      case CanvasErrorReport(:final message):
        if (message.isNotEmpty) {
          ref.read(nativeDiagnosticsProvider.notifier).report(widget.canvas.package, '/canvas/${widget.canvas.id}', [
            NativeIssue('', message, code: 'canvas-error'),
          ]);
        }
    }
  }

  bool _hasFreshPointerGesture() {
    final touched = _lastPointerDown;
    if (touched == null) return false;
    final elapsed = ref.read(nativeClockProvider)().difference(touched);
    return !elapsed.isNegative && elapsed <= CanvasLimits.gestureWindow;
  }

  Future<void> _handleInvoke(
    int gen, {
    required String reqId,
    required String actionId,
    Object? payload,
  }) async {
    if (!mounted || gen != _generation) return;
    if (!_hasFreshPointerGesture()) {
      ref.read(nativeDiagnosticsProvider.notifier).report(widget.canvas.package, '/canvas/${widget.canvas.id}', [
        NativeIssue('', context.l10n.plugInputGestureRequired, code: 'gesture-required'),
      ]);
      _deliver(gen, 'invoke.result', {'reqId': reqId, 'ok': false, 'error': 'gesture-required'});
      return;
    }
    final gestureAt = _lastPointerDown!;
    final ok = await runNativeTap(
      context,
      ref,
      package: widget.canvas.package,
      surface: NativeSurface.canvases,
      id: widget.canvas.id,
      scope: _scope,
      action: actionId,
      value: payload,
      userGesture: true,
      gestureAt: gestureAt,
      stillCurrent: () => mounted && gen == _generation,
    );
    if (!mounted || gen != _generation) return;
    _deliver(gen, 'invoke.result', {'reqId': reqId, 'ok': ok, if (!ok) 'error': 'invoke-failed'});
  }

  Future<void> _handleExternalLink(int gen, Uri url) async {
    if (!mounted || gen != _generation || _linkOpen) return;
    if (!_hasFreshPointerGesture()) return;
    _lastPointerDown = null;
    _linkOpen = true;
    try {
      await openConfirmedLink(context, url, stillCurrent: () => mounted && gen == _generation);
    } finally {
      _linkOpen = false;
    }
  }

  Future<void> _teardown({required bool releaseLease}) async {
    _themeTimer?.cancel();
    _themeTimer = null;
    unawaited(_dataSub?.cancel());
    _dataSub = null;

    final lease = _lease;
    _lease = null;
    if (releaseLease && lease != null && !lease.isReleased) {
      await _host.release(lease, reason: CanvasReleaseReason.closed);
    }

    final guard = _guard;
    final controller = _controller;
    _guard = null;
    _controller = null;
    _frameGuard = null;
    guard?.dispose();
    if (controller != null) WebViewGuard.release(controller);

    final server = _server;
    _server = null;
    if (server != null) await server.close();
  }

  static Future<void> _quiet(Future<void> Function() call) async {
    try {
      await call();
    } catch (_) {
      // Optional WebViewController callbacks unavailable on some forks/fakes.
    }
  }

  @override
  Widget build(BuildContext context) {
    // Reload when the active host switches so assets, token, and scope match the new host.
    ref.listen<HostRef>(activeHostProvider, (prev, next) {
      if (prev != null && prev != next) {
        _useFallback = false;
        _latestData = null;
        _latestRev = null;
        unawaited(_start());
      }
    });
    final l10n = context.l10n;
    final plugin = ref.watch(nativeContributionsProvider.select((c) => c.plugin(widget.canvas.package)));
    final fallback = _fallbackPanelOf(plugin, widget.canvas);
    final pluginTitle = ref.watch(nativePluginTitleProvider(widget.canvas.package));

    if (_useFallback && fallback != null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: NativePanelView(panel: fallback, sessionId: widget.sessionId, backend: widget.backend),
      );
    }

    if (_phase == _CanvasPhase.unavailable || !nativeCanvasWebViewSupported) {
      if (fallback != null) {
        return SingleChildScrollView(
          key: ValueKey('canvas-fallback|${widget.canvas.package}|${widget.canvas.id}'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: NativePanelView(panel: fallback, sessionId: widget.sessionId, backend: widget.backend),
        );
      }
      return Center(
        child: EmptyView(
          compact: widget.embedded || widget.sheet,
          icon: AppIcons.browser,
          title: l10n.plugslotsCanvasUnavailable,
        ),
      );
    }

    if (_phase == _CanvasPhase.circuitOpen) {
      return Center(
        child: EmptyView(
          key: ValueKey('canvas-circuit|${widget.canvas.package}|${widget.canvas.id}'),
          compact: widget.embedded || widget.sheet,
          icon: AppIcons.warning,
          title: l10n.plugslotsCanvasCircuitOpen(pluginTitle),
          actionLabel: fallback != null ? l10n.plugslotsCanvasFallbackAction : null,
          onAction: fallback != null ? () => setState(() => _useFallback = true) : null,
        ),
      );
    }

    if (_phase == _CanvasPhase.offline) {
      return Center(
        child: EmptyView(
          compact: widget.embedded || widget.sheet,
          icon: AppIcons.browser,
          title: l10n.plugslotsCanvasOffline,
          actionLabel: fallback != null ? l10n.plugslotsCanvasFallbackAction : l10n.plugslotsCanvasRetry,
          onAction: fallback != null ? () => setState(() => _useFallback = true) : () => unawaited(_start()),
        ),
      );
    }

    if (_phase == _CanvasPhase.crashed) {
      return Center(
        child: EmptyView(
          compact: widget.embedded || widget.sheet,
          icon: AppIcons.warning,
          title: l10n.plugslotsCanvasCrashed,
          actionLabel: l10n.plugslotsCanvasRetry,
          onAction: () => unawaited(_start()),
        ),
      );
    }

    final controller = _controller;
    return Listener(
      key: ValueKey('canvas-listener|${widget.canvas.package}|${widget.canvas.id}'),
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _lastPointerDown = ref.read(nativeClockProvider)(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (controller != null)
            Opacity(
              opacity: _phase == _CanvasPhase.ready ? 1.0 : dshAppHiddenOpacity,
              child: WebViewWidget(controller: controller),
            ),
          if (_phase == _CanvasPhase.loading)
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(height: 12),
                  Text(l10n.plugslotsCanvasLoading, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
