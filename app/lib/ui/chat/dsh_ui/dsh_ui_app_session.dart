// One running mini app: its WebView and what it has said. Outlives the view
// that shows it while it moves into the full-screen page and back (the same
// WebView, so a game keeps its state); disposed when the last holder lets go.

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../../l10n/l10n.dart';
import '../../web/web_file_chooser.dart';
import '../../web/web_view_guard.dart';
import 'dsh_ui_app_budget.dart';
import 'dsh_ui_app_document.dart';
import 'dsh_ui_app_prompts.dart';
import 'dsh_ui_scope.dart' show DshUiSend;

enum DshAppPhase {
  /// Loading under the skeleton (laid out, see-through).
  loading,

  /// Drawn.
  ready,

  /// The renderer died (every WebView of the app shares it): reopen.
  gone,
}

abstract final class DshAppTiming {
  /// Reveal anyway this long after load (a CDN that never answers).
  static const revealAtMost = Duration(seconds: 8);

  /// Reveal this long after the page finished loading, where no console
  /// signal comes (a platform without the callback).
  static const revealAfterLoad = Duration(milliseconds: 800);

  /// A dialog asked for this soon after the last one closed (or was
  /// dropped, the card hidden) mutes the page's dialogs until it reloads
  /// (`while (true) alert()`).
  static const dialogGap = Duration(milliseconds: 500);

  /// A muted dialog answers after this: the page's loop waits instead of
  /// spinning over the platform channel.
  static const mutedAnswer = Duration(seconds: 1);

  /// A link is offered only this soon after the person touched the app
  /// (a page can navigate on a timer).
  static const linkTouch = Duration(milliseconds: 1500);

  /// Two documents from elsewhere this close together: the app is stopped
  /// instead of loaded again.
  static const leaveGap = Duration(seconds: 3);

  /// The App's theme cross-fades: only its last frame reaches the page.
  static const lookSettle = Duration(milliseconds: 160);
}

/// How the WebView is drawn before it is ready. Fully see-through would mean
/// not drawn at all, and on iOS a platform view that isn't drawn has no size
/// to lay the page out for.
double get dshAppHiddenOpacity => defaultTargetPlatform == TargetPlatform.iOS ? 0.01 : 0;

/// Whether this platform has a WebView (Android, iOS, HarmonyOS through the
/// fork); desktop builds and tests have none. Tests set
/// [debugDshAppWebView] (with a fake `WebViewPlatform` when true): the
/// platform instance can't be unset, and bundled test files share it.
bool get dshAppWebViewSupported => debugDshAppWebView ?? WebViewPlatform.instance != null;

@visibleForTesting
bool? debugDshAppWebView;

class DshAppSession extends ChangeNotifier {
  DshAppSession({
    required this.source,
    required this.title,
    required this.ticket,
    required DshAppLook look,
    this.html = false,
  }) : origin = dshAppOrigin(source),
       _look = look; // ignore: prefer_initializing_formals

  final String source;
  final String title;

  /// A plain ```html block rather than a ```dsh-app: asking for a fix asks
  /// for the whole HTML again.
  final bool html;
  final Uri origin;
  final DshAppTicket ticket;

  WebViewController get controller => _controller!;
  WebViewController? _controller;
  WebViewGuard? _guard;
  WebFileChooser? _files;

  DshAppPhase get phase => _phase;
  DshAppPhase _phase = DshAppPhase.loading;

  /// The page's content height (CSS px = logical px), once reported.
  double? get contentHeight => _contentHeight;
  double? _contentHeight;

  /// The platform passes console lines, so height and errors are reported.
  /// Not on a WebView without the callback: the app gets the card's full
  /// height and scrolls inside, and its errors go unseen.
  bool get measures => _measures;
  bool _measures = false;

  /// Errors of this load, oldest first, at most [DshAppLimits.maxErrors].
  List<String> get errors => List.unmodifiable(_errors);
  final _errors = <String>[];

  /// In the full-screen page (the inline card shows a placeholder).
  bool get fullscreen => _fullscreen;
  bool _fullscreen = false;

  /// Where dialogs and link questions are asked: the view showing the app.
  /// Null: the page's alerts go unanswered (confirm is false).
  BuildContext? Function()? host;

  /// Shown on screen (file choosers only open then).
  bool shown = false;

  /// 「让 AI 修复」 is on its way / was sent (shared by the card and the
  /// full-screen page).
  bool get fixing => _fixing;
  bool _fixing = false;
  bool get fixed => _fixed;
  bool _fixed = false;

  DshAppLook _look;
  DshAppLook? _sentLook;
  String _nonce = '';
  Timer? _revealTimer;
  Timer? _loadedTimer;
  Timer? _lookTimer;
  DateTime? _dialogClosed;
  bool _dialogsMuted = false;
  bool _linkOpen = false;
  bool _linksMuted = false;
  DateTime? _touchedAt;
  DateTime? _leftAt;

  /// Paused: off screen, under another page or the App in the background.
  /// The page hears it ([dshAppQuietScript]); a new document starts so.
  bool _hidden = false;
  int _holders = 1;
  bool _disposed = false;

  static final _random = Random.secure();

  /// Creates the WebView and loads the app. [controller] exists on return.
  void start() => unawaited(_open());

  Future<void> _open() async {
    final controller = _controller = WebViewController(onPermissionRequest: (r) => unawaited(r.deny()));
    final guard = _guard = WebViewGuard(onGone: _onGone);
    final files = _files = WebFileChooser(canChoose: () => _phase == DshAppPhase.ready && shown);
    await Future.wait([
      _quiet(() => controller.setJavaScriptMode(JavaScriptMode.unrestricted)),
      _quiet(() => controller.setBackgroundColor(Colors.transparent)),
      _quiet(() => controller.enableZoom(false)),
      _quiet(() => controller.setOverScrollMode(WebViewOverScrollMode.never)),
      _quiet(() async {
        await controller.setOnConsoleMessage(_onConsole);
        _measures = true;
      }),
      _quiet(() => controller.setOnJavaScriptAlertDialog(_alert)),
      _quiet(() => controller.setOnJavaScriptConfirmDialog(_confirm)),
      _quiet(() => controller.setOnJavaScriptTextInputDialog(_prompt)),
      _quiet(() => files.attach(controller)),
      _quiet(
        () => controller.setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: _onNavigation,
            onPageStarted: (url) {
              files.invalidate();
              _onPageStarted(controller, url);
            },
            onPageFinished: (_) => _onLoaded(controller),
          ),
        ),
      ),
      if (controller.platform case final AndroidWebViewController android) ...[
        _quiet(() => android.setAllowFileAccess(false)),
        _quiet(() => android.setGeolocationEnabled(false)),
        // Content access stays on: the file chooser hands the page content://
        // URIs, and the content policy already keeps content: out of loads.
      ],
    ]);
    if (!_current(controller)) return;
    // After the navigation delegate: the guard wraps the client it set.
    final look = _look;
    await _quiet(() => guard.attach(controller, dark: look.dark, textZoom: look.textZoom));
    if (!_current(controller)) return;
    _sentLook = look;
    _load();
  }

  bool _current(WebViewController controller) => !_disposed && controller == _controller;

  static Future<void> _quiet(Future<void> Function() call) async {
    try {
      await call();
    } catch (_) {
      // Not on this platform (the HarmonyOS fork, a test's fake): it does without.
    }
  }

  void _load() {
    _nonce = List.generate(12, (_) => _random.nextInt(36).toRadixString(36)).join();
    _phase = DshAppPhase.loading;
    _errors.clear();
    _dialogsMuted = false;
    _linksMuted = false;
    _revealTimer?.cancel();
    _loadedTimer?.cancel();
    _revealTimer = Timer(DshAppTiming.revealAtMost, _reveal);
    final html = dshAppDocument(source, look: _look, nonce: _nonce, hidden: _hidden);
    unawaited(_quiet(() => controller.loadHtmlString(html, baseUrl: origin.toString())));
    notifyListeners();
  }

  /// A main-frame document that isn't the app's (Android starts a POST
  /// navigation without asking): the app comes back, under its policy. Twice
  /// in a row, it stops on a blank page instead.
  void _onPageStarted(WebViewController controller, String url) {
    if (!_current(controller) || !dshAppLeftOrigin(origin, url)) return;
    final now = DateTime.now();
    final left = _leftAt;
    _leftAt = now;
    if (left != null && now.difference(left) < DshAppTiming.leaveGap) {
      unawaited(_quiet(() => controller.loadHtmlString('<!doctype html>', baseUrl: origin.toString())));
      // Nothing to wait for: the card shows the blank page and the error.
      _reveal();
      return;
    }
    _load();
    _addError(appL10n.viewAppLeft);
  }

  void _onLoaded(WebViewController controller) {
    // A change while the document was replaced may have reached the old one.
    if (_current(controller)) unawaited(_quiet(() => controller.runJavaScript(dshAppQuietScript(_hidden))));
    if (!_current(controller) || _phase != DshAppPhase.loading) return;
    _loadedTimer?.cancel();
    _loadedTimer = Timer(DshAppTiming.revealAfterLoad, _reveal);
  }

  void _reveal() {
    if (_disposed || _phase != DshAppPhase.loading) return;
    _revealTimer?.cancel();
    _loadedTimer?.cancel();
    _phase = DshAppPhase.ready;
    notifyListeners();
  }

  void _onConsole(JavaScriptConsoleMessage message) {
    if (_disposed) return;
    switch (dshAppSignal(message.message, _nonce)) {
      case DshAppHeight(:final height):
        if (height == _contentHeight) return;
        _contentHeight = height;
        notifyListeners();
      case DshAppPainted():
        _reveal();
      case DshAppError(:final message):
        _addError(message);
      case DshAppStale():
        return;
      case null:
        if (message.level == JavaScriptLogLevel.error && !dshAppIgnoredConsole(message.message)) {
          _addError(message.message);
        }
    }
  }

  void _addError(String message) {
    final text = dshAppErrorText(message);
    if (text.isEmpty || _errors.contains(text) || _errors.length >= DshAppLimits.maxErrors) return;
    _errors.add(text);
    notifyListeners();
  }

  NavigationDecision _onNavigation(NavigationRequest request) {
    switch (dshAppNavigation(origin, request.url, isMainFrame: request.isMainFrame)) {
      case DshAppNavigation.stay:
        return NavigationDecision.navigate;
      case DshAppNavigation.external:
        unawaited(_openLink(Uri.parse(request.url)));
        return NavigationDecision.prevent;
      case DshAppNavigation.block:
        return NavigationDecision.prevent;
    }
  }

  /// The person touched the app (a link may follow).
  void touched() {
    _touchedAt = DateTime.now();
    ticket.touch();
  }

  Future<void> _openLink(Uri url) async {
    final touched = _touchedAt;
    if (_linkOpen || _linksMuted) return;
    if (touched == null || DateTime.now().difference(touched) > DshAppTiming.linkTouch) return;
    final context = _host();
    if (context == null) return;
    _linkOpen = true;
    try {
      // One "no" and the page asks no more until it reloads.
      if (!await dshAppOpenLink(context, url)) _linksMuted = true;
    } finally {
      _linkOpen = false;
      _touchedAt = null;
    }
  }

  BuildContext? _host() {
    final context = host?.call();
    return context != null && context.mounted && shown ? context : null;
  }

  Future<T> _dialog<T>(T fallback, Future<T> Function(BuildContext context) show) async {
    final closed = _dialogClosed;
    if (closed != null && DateTime.now().difference(closed) < DshAppTiming.dialogGap) _dialogsMuted = true;
    final context = _dialogsMuted ? null : _host();
    if (context == null) {
      // Not shown (or muted): dropped, and counted as closed just now, so a
      // loop of them mutes itself and then waits.
      _dialogClosed = DateTime.now();
      if (_dialogsMuted) await Future<void>.delayed(DshAppTiming.mutedAnswer);
      return fallback;
    }
    try {
      return await show(context);
    } finally {
      _dialogClosed = DateTime.now();
    }
  }

  Future<void> _alert(JavaScriptAlertDialogRequest request) =>
      _dialog<void>(null, (context) => dshAppAlert(context, title, request.message));

  Future<bool> _confirm(JavaScriptConfirmDialogRequest request) =>
      _dialog(false, (context) => dshAppConfirm(context, title, request.message));

  Future<String> _prompt(JavaScriptTextInputDialogRequest request) =>
      _dialog('', (context) async => await dshAppPrompt(context, title, request.message, request.defaultText) ?? '');

  /// Sends 「让 AI 修复」 with this load's errors, once.
  Future<void> askFix(DshUiSend send) async {
    if (_fixing || _fixed || _errors.isEmpty) return;
    _fixing = true;
    notifyListeners();
    var ok = false;
    try {
      final errors = _errors.map((e) => '- $e').join('\n');
      ok = await send(html ? appL10n.chatHtmlFixMessage(title, errors) : appL10n.viewAppFixMessage(title, errors));
    } catch (_) {
      ok = false;
    }
    if (_disposed) return;
    _fixing = false;
    _fixed = ok;
    notifyListeners();
  }

  /// The App's look changed: restyled in place, not reloaded.
  void setLook(DshAppLook look) {
    if (look == _look || _disposed) return;
    _look = look;
    _lookTimer?.cancel();
    _lookTimer = Timer(DshAppTiming.lookSettle, () => unawaited(_sendLook()));
  }

  Future<void> _sendLook() async {
    final look = _look;
    final sent = _sentLook;
    final guard = _guard;
    if (sent == null || sent == look || guard == null || _phase == DshAppPhase.gone) return;
    _sentLook = look;
    if (sent.dark != look.dark) await _quiet(() => guard.setDark(look.dark));
    if (sent.textZoom != look.textZoom) await _quiet(() => guard.setTextZoom(look.textZoom));
    if (_disposed) return;
    await _quiet(() => controller.runJavaScript(dshAppRestyleScript(look)));
  }

  /// Loads the app again from its source (a fresh document, the same
  /// WebView); a dead renderer gets a new WebView.
  void reload() {
    if (_disposed) return;
    if (_phase == DshAppPhase.gone) {
      _phase = DshAppPhase.loading;
      _errors.clear();
      notifyListeners();
      start();
      return;
    }
    _load();
  }

  /// Off screen: the page goes quiet first (its timers, frames and media),
  /// then the WebView pauses (frames, on Android).
  void pause() {
    _tellHidden(true);
    unawaited(_guard?.pause());
  }

  /// Shown: the WebView resumes, then the page.
  void resume() {
    unawaited(_guard?.resume());
    _tellHidden(false);
  }

  void _tellHidden(bool hidden) {
    if (_hidden == hidden) return;
    _hidden = hidden;
    final controller = _controller;
    if (_disposed || controller == null || _phase == DshAppPhase.gone) return;
    unawaited(_quiet(() => controller.runJavaScript(dshAppQuietScript(hidden))));
  }

  void _onGone(bool crashed) {
    if (_disposed || _phase == DshAppPhase.gone) return;
    _phase = DshAppPhase.gone;
    _revealTimer?.cancel();
    _loadedTimer?.cancel();
    final guard = _guard;
    _guard = null;
    _files?.dispose();
    _files = null;
    guard?.dispose();
    notifyListeners();
    // Once the views have dropped their WebViewWidget.
    SchedulerBinding.instance.addPostFrameCallback((_) => unawaited(guard?.destroy()));
  }

  /// The full-screen page takes the WebView; [end] gives it back after the
  /// page is gone (its WebViewWidget disposed).
  void beginFullscreen() {
    _fullscreen = true;
    ticket.pinned = true;
    _holders++;
    notifyListeners();
  }

  void endFullscreen() {
    _fullscreen = false;
    ticket.pinned = false;
    notifyListeners();
    release();
  }

  /// One holder (the card, the full-screen page) lets go; the last one
  /// disposes it.
  void release() {
    if (--_holders <= 0) dispose();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _revealTimer?.cancel();
    _loadedTimer?.cancel();
    _lookTimer?.cancel();
    _files?.dispose();
    final guard = _guard;
    guard?.dispose();
    // After the frame that drops the WebViewWidget.
    if (guard != null) WebViewGuard.release(_controller);
    ticket.release();
    super.dispose();
  }
}
