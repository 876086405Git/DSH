// 整页画布 (tavern_canvas.dart): one web view for the whole story, loaded
// once; messages go in through render(), the reply being written through
// stream() at most every 50 ms. A long press on a message opens the app's own
// message menu. If the web view's renderer goes, it loads again and says so.
// Tests swap the builder (no platform web view there).

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dsh_tavern/dsh_tavern.dart' show TavernPersona, TavernSPresetPageLifecycle;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../l10n/l10n.dart';
import '../../tavern/tavern_canvas.dart';
import '../../tavern/tavern_canvas_answer.dart';
import '../../tavern/tavern_canvas_audio.dart';
import '../../tavern/tavern_canvas_calls.dart';
import '../../tavern/tavern_canvas_helpers.dart' show tavernMvuIssueText;
import '../../tavern/tavern_islands.dart' show TavernOptionalLibraries, tavernFrameBaseUrl, tavernPageColorsJs;
import '../../tavern/tavern_page_perf.dart';
import '../../tavern/tavern_card_scripts.dart';
import '../../tavern/tavern_provider.dart';
import '../../tavern/tavern_settings.dart';
import '../../tavern/tavern_st_theme.dart';
import '../common/brief_notice.dart';
import '../theme/theme.dart';
import '../web/web_view_guard.dart';
import 'tavern_ink.dart';
import 'tavern_toasts.dart';

/// What the canvas is handed: the shown messages; the reply being written
/// (its speaker's name and its HTML, null when none) as it changes; what to
/// do when a message is held; and who answers the page's dsh.call, and
/// brings the engine's deliveries back to it, if anyone.
typedef TavernCanvasBuilder = Widget Function({
  required List<TavernCanvasEntry> entries,
  required ValueListenable<(String, String)?> streaming,
  required void Function(String nodeId) onMenu,
  double topInset,
  Future<void> Function()? onOlder,
  TavernCanvasCalls? calls,
});

/// WebView has one zoom percentage. Use the scale of the document's body
/// text; a nonlinear system scaler may leave large sizes unchanged.
int tavernWebViewTextZoom(TextScaler scaler, double bodySize) =>
    (100 * scaler.scale(bodySize) / bodySize).round().clamp(50, 300);

/// The libraries card scripts find on the canvas page, as 酒馆助手's pages
/// give them: jQuery, lodash, zod (`z`) and `YAML` (bundled; licences in
/// THIRD_PARTY_NOTICES.md). Islands get them too.
final tavernLibrarySourceProvider = FutureProvider.family<String, String>((ref, path) => rootBundle.loadString(path));

final tavernLibrariesProvider = FutureProvider.family<List<String>, TavernOptionalLibraries>(
  (ref, needs) => Future.wait([
    ref.watch(tavernLibrarySourceProvider('assets/tavern/jquery-3.7.1.min.js').future),
    ref.watch(tavernLibrarySourceProvider('assets/tavern/lodash-4.17.21.min.js').future),
    if (needs.zod) ref.watch(tavernLibrarySourceProvider('assets/tavern/zod-4.6.7.min.js').future),
    if (needs.yaml) ref.watch(tavernLibrarySourceProvider('assets/tavern/yaml-2.9.1.min.js').future),
  ]),
);

final tavernCanvasLibrariesProvider = tavernLibrariesProvider((zod: true, yaml: true));

/// SPreset's page side, for the canvas only: a preset's SPreset functions
/// are evaluated with it where the preset's scripts run.
final tavernSPresetRuntimeProvider = tavernLibrarySourceProvider('packages/dsh_tavern/assets/spreset_page_runtime.js');

/// Wait for the persisted script choice before starting any asset reads. The
/// two groups can still fail independently, as when opening the original page.
final tavernCanvasAssetsProvider = Provider<List<String>?>((ref) {
  final enabled = ref.watch(tavernSettingsProvider.select((s) => s.loaded && !s.islandNoScripts));
  if (!enabled) return null;
  final libraries = ref.watch(tavernCanvasLibrariesProvider);
  final spreset = ref.watch(tavernSPresetRuntimeProvider);
  if (libraries.isLoading || spreset.isLoading) return null;
  return [...?libraries.value, ?spreset.value];
});

/// Builds the canvas. Tests swap it.
final tavernCanvasBuilderProvider = Provider<TavernCanvasBuilder>(
  (ref) =>
      ({required entries, required streaming, required onMenu, double topInset = 0, onOlder, calls}) =>
          TavernCanvasView(entries: entries, streaming: streaming, onMenu: onMenu, topInset: topInset, onOlder: onOlder, calls: calls),
);

class TavernCanvasView extends StatelessWidget {
  const TavernCanvasView({
    super.key,
    required this.entries,
    required this.streaming,
    required this.onMenu,
    this.topInset = 0,
    this.onOlder,
    this.calls,
  });

  final List<TavernCanvasEntry> entries;
  final ValueListenable<(String, String)?> streaming;
  final void Function(String nodeId) onMenu;
  final double topInset;
  final Future<void> Function()? onOlder;
  final TavernCanvasCalls? calls;

  @override
  Widget build(BuildContext context) => _ChatCanvas(this, key: ValueKey(calls?.chatId));
}

// The WebView, pending startup and host audio controls belong to one chat.
// A parent can reuse its public view when switching to another group.
class _ChatCanvas extends ConsumerStatefulWidget {
  const _ChatCanvas(this.view, {super.key});
  final TavernCanvasView view;
  List<TavernCanvasEntry> get entries => view.entries;
  ValueListenable<(String, String)?> get streaming => view.streaming;
  void Function(String nodeId) get onMenu => view.onMenu;
  double get topInset => view.topInset;
  Future<void> Function()? get onOlder => view.onOlder;
  TavernCanvasCalls? get calls => view.calls;

  @override
  ConsumerState<_ChatCanvas> createState() => _TavernCanvasViewState();
}

class _TavernCanvasViewState extends ConsumerState<_ChatCanvas> {
  WebViewController? _controller;
  late WebViewGuard _guard = WebViewGuard(onGone: _onGone);
  bool _ready = false;
  int? _starting;
  bool _audioWritable = false;
  int? _olderDocument;
  Object? _loaded;

  /// Which document the page is: one asked by a page since reloaded is not
  /// answered into the new one (its call ids start again).
  int _document = 0;
  List<TavernCanvasEntry>? _rendered;
  bool _rendering = false;
  Map<String, Object>? _reading, _resumeReading;
  Timer? _streamTimer;
  (String, String)? _streamSent;
  final _toasts = TavernToasts();

  @override
  void initState() {
    super.initState();
    _lifecycle = switch (ref.read(tavernProvider)) {
      final TavernSPresetPageLifecycle page => page,
      _ => null,
    };
    widget.streaming.addListener(_onStream);
    widget.calls?.deliver = _deliver;
    _audioLifecycle = TavernCanvasAudioLifecycle(_suspendAudio);
    if (widget.calls?.chatId case final chat?) {
      final audio = ref.read(tavernCanvasAudioProvider(chat).notifier);
      audio.attach(_sendAudio, restore: _restorePanelAudio);
      _audio = audio;
    }
  }

  /// The chat's player in the app (舞台 › 会话): what this page's players
  /// are doing goes there, and what the person does there comes here.
  TavernCanvasAudio? _audio;

  /// The app out of sight: the card's music waits for it to be back.
  late final TavernCanvasAudioLifecycle _audioLifecycle;

  /// Whether the app is out of sight: a page that comes up meanwhile is told
  /// so before anything on it plays.
  bool _hidden = false;
  bool _routeVisible = true;
  bool _noScripts = false;
  bool _audioSuspended = false;
  bool _guardPaused = false;
  bool _pausePending = false;
  bool _helperGenerationsActive = false;
  int _inFlightDeliveries = 0;
  int _inFlightAnswers = 0;
  int _inFlightAudioCalls = 0;
  final _pendingAcks = <String>{};
  final _pendingInvokes = <String>{};
  final _pendingSpresets = <String>{};
  Timer? _pendingTimer;
  ({Set<String> acks, Set<String> invokes, Set<String> spresets})? _pendingSnapshot;
  int _pauseSeq = 0;

  static const _pendingGrace = Duration(seconds: 65);

  bool get _wantPause => !_routeVisible || _hidden;

  bool get _hasPendingRequests =>
      _pendingAcks.isNotEmpty || _pendingInvokes.isNotEmpty || _pendingSpresets.isNotEmpty;

  /// Never pause the native WebView while page bootstrap, rendering, or audio
  /// bridge calls are running, nor (with scripts enabled) while streaming,
  /// helper generations, deliveries, filters, or SPreset evaluations are active.
  bool get _canvasBusy {
    if (_starting != null || _rendering || _inFlightAudioCalls > 0) return true;
    if (_noScripts) return false;
    return widget.streaming.value != null ||
        _helperGenerationsActive ||
        _inFlightDeliveries > 0 ||
        _inFlightAnswers > 0 ||
        _hasPendingRequests;
  }

  void _cancelPendingTimer() {
    _pendingTimer?.cancel();
    _pendingTimer = null;
    _pendingSnapshot = null;
  }

  /// Bounds how long unanswered lifecycle/invoke/SPreset IDs can block pausing
  /// when hidden (for instance after a host-side cancellation with a hung
  /// handler). Only armed while hidden with pending IDs; zero timers in foreground.
  void _syncPendingTimer() {
    if (!_wantPause || _noScripts || !_hasPendingRequests) {
      _cancelPendingTimer();
      return;
    }
    final current = _pendingSnapshot;
    if (current != null &&
        (current.acks.any(_pendingAcks.contains) ||
            current.invokes.any(_pendingInvokes.contains) ||
            current.spresets.any(_pendingSpresets.contains))) {
      return;
    }
    _cancelPendingTimer();
    final snapshot = (
      acks: Set<String>.of(_pendingAcks),
      invokes: Set<String>.of(_pendingInvokes),
      spresets: Set<String>.of(_pendingSpresets),
    );
    _pendingSnapshot = snapshot;
    _pendingTimer = Timer(_pendingGrace, () {
      _pendingTimer = null;
      _pendingSnapshot = null;
      if (!mounted) return;
      _pendingAcks.removeAll(snapshot.acks);
      _pendingInvokes.removeAll(snapshot.invokes);
      _pendingSpresets.removeAll(snapshot.spresets);
      _syncPause();
    });
  }

  Future<void>? _audioSuspendOp;

  Future<void> _setAudioSuspended(bool on) async {
    final controller = _controller;
    if (!_ready || controller == null) return;
    if (_audioSuspended == on) {
      await _audioSuspendOp;
      return;
    }
    _audioSuspended = on;
    final previous = _audioSuspendOp;
    final op = () async {
      await previous;
      if (!mounted || !_ready || !identical(controller, _controller) || _audioSuspended != on) return;
      await controller.runJavaScript('window.dsh&&dsh.audioSuspend($on)').catchError((_) {});
    }();
    _audioSuspendOp = op;
    await op;
    if (identical(_audioSuspendOp, op)) _audioSuspendOp = null;
  }

  void _syncPause() {
    _syncPendingTimer();
    final shouldPause = _wantPause && !_canvasBusy;
    if (shouldPause) {
      if (_guardPaused || _pausePending) return;
      final seq = ++_pauseSeq;
      _pausePending = true;
      unawaited(_pauseWhenIdle(seq));
      return;
    }
    final wantAudioUnsuspend = !_hidden && _routeVisible && _audioSuspended;
    if (!_guardPaused && !_pausePending && !wantAudioUnsuspend) return;
    _pausePending = false;
    final seq = ++_pauseSeq;
    unawaited(_resumeNow(seq));
  }

  Future<void> _pauseWhenIdle(int seq) async {
    try {
      // Suspend card audio in JS before native WebView.onPause() freezes JS.
      await _setAudioSuspended(true);
      if (!mounted || seq != _pauseSeq || !_wantPause || _canvasBusy) return;
      _guardPaused = true;
      await _guard.pause().catchError((_) {});
    } finally {
      if (seq == _pauseSeq) _pausePending = false;
    }
  }

  Future<void> _resumeNow(int seq) async {
    if (_guardPaused) {
      _guardPaused = false;
      await _guard.resume().catchError((_) {});
      if (!mounted || seq != _pauseSeq) return;
      if (_ready) {
        unawaited(_render());
        if (widget.streaming.value != null || _streamSent != null) _onStream();
      }
    }
    if (!_hidden && _routeVisible) {
      await _setAudioSuspended(false);
    }
  }

  /// Wakes a paused WebView before running engine/script JS while hidden.
  Future<void> _ensureResumed() async {
    _pauseSeq++;
    _pausePending = false;
    if (_guardPaused) {
      _guardPaused = false;
      await _guard.resume().catchError((_) {});
    }
  }

  void _suspendAudio(bool on) {
    _hidden = on;
    if (on) {
      // Silence audio right away even when active script work defers onPause().
      unawaited(_setAudioSuspended(true));
    }
    _syncPause();
  }

  Future<void> _restorePanelAudio(Map<String, Object?> saved) async {
    final controller = _controller, document = _document;
    if (!mounted || !_ready || controller == null) throw StateError('Canvas is not ready');
    _inFlightAudioCalls++;
    try {
      await _ensureResumed();
      if (!mounted || !_ready || !identical(controller, _controller) || document != _document) {
        throw StateError('Audio state was not restored');
      }
      final accepted = await controller.runJavaScriptReturningResult(
        '!!window.dsh&&dsh.page===$document&&(dsh.setAudioState(${jsonEncode(saved)},true),true)',
      );
      if (!mounted || !identical(controller, _controller) || document != _document || !tavernCanvasAcknowledged(accepted)) {
        throw StateError('Audio state was not restored');
      }
      _audioWritable = true;
    } finally {
      _inFlightAudioCalls--;
      if (mounted) _syncPause();
    }
  }

  Future<void> _sendAudio(Map<String, Object?> command) async {
    final controller = _controller;
    if (!mounted || !_ready || controller == null) return;
    _inFlightAudioCalls++;
    try {
      await _ensureResumed();
      if (!mounted || !_ready || !identical(controller, _controller)) return;
      // Clear JS audioHidden when foregrounded (for example after route-cover
      // pausing) so audioControl('play') is not suppressed.
      if (!_hidden) await _setAudioSuspended(false);
      if (!mounted || !_ready || !identical(controller, _controller)) return;
      await controller.runJavaScript('window.dsh&&dsh.audioControl(${jsonEncode(command)})');
    } finally {
      _inFlightAudioCalls--;
      if (mounted) _syncPause();
    }
  }

  /// The engine's delivery for this page's script context, into its copy;
  /// not before the page is ready (it takes a snapshot then anyway).
  Future<bool> _deliver(Map<String, Object?> delivery) async {
    final controller = _controller;
    if (!mounted || !_ready || controller == null) return false;
    final page = _document;
    final kind = delivery['kind'];
    if (kind == 'helperState') {
      _helperGenerationsActive = (delivery['activeIds'] as List?)?.isNotEmpty ?? false;
    }
    String? pendingAckId;
    String? pendingInvokeId;
    String? pendingSpresetId;
    if (kind == 'lifecycle' && delivery['eventId'] is String) {
      pendingAckId = delivery['eventId']! as String;
      _pendingAcks.add(pendingAckId);
    } else if (kind == 'invoke' && delivery['requestId'] is String) {
      pendingInvokeId = delivery['requestId']! as String;
      _pendingInvokes.add(pendingInvokeId);
    } else if (kind == 'spreset' && delivery['request'] is Map) {
      final id = (delivery['request']! as Map)['requestId'];
      if (id is String) {
        pendingSpresetId = id;
        _pendingSpresets.add(pendingSpresetId);
      }
    }
    _inFlightDeliveries++;
    var delivered = false;
    try {
      await _ensureResumed();
      if (!mounted || !_ready || !identical(controller, _controller) || page != _document) return false;
      delivered = await tavernCanvasDeliver(
        page,
        delivery,
        evaluate: controller.runJavaScriptReturningResult,
        current: () => mounted && _ready && identical(controller, _controller) && page == _document,
      );
      return delivered;
    } finally {
      _inFlightDeliveries--;
      if (!delivered) {
        if (pendingAckId != null) _pendingAcks.remove(pendingAckId);
        if (pendingInvokeId != null) _pendingInvokes.remove(pendingInvokeId);
        if (pendingSpresetId != null) _pendingSpresets.remove(pendingSpresetId);
      }
      if (mounted) _syncPause();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible = TickerMode.valuesOf(context).enabled && (ModalRoute.isCurrentOf(context) ?? true);
    _syncPause();
    _open();
  }

  @override
  void didUpdateWidget(_ChatCanvas old) {
    super.didUpdateWidget(old);
    if (old.calls?.chatId != widget.calls?.chatId) _reading = _resumeReading = null;
    if (!identical(old.calls, widget.calls)) {
      if (old.calls?.deliver == _deliver) old.calls?.deliver = null;
      widget.calls?.deliver = _deliver;
    }
    if (old.streaming != widget.streaming) {
      old.streaming.removeListener(_onStream);
      widget.streaming.addListener(_onStream);
      _syncPause();
    }
    // The chat's character came (its summary loaded) or went (a group): the
    // page is built again with its card and scripts, or without.
    if (widget.calls?.characterId() != _character) _open();
    _render();
    if ((old.onOlder == null) != (widget.onOlder == null) || old.topInset != widget.topInset) _pushOlder();
  }

  /// The character the page was last built for.
  String? _character;

  /// The theme's colours for the page, and the last set it was given.
  Map<String, Color> _colors = const {};
  Map<String, Color>? _pushed;

  /// The system text scale and the app's color scheme apply to the native
  /// WebView, including changes that arrived while its guard was attaching.
  late ({bool dark, int zoom}) _appearance;
  ({bool dark, int zoom})? _sentAppearance;

  void _syncAppearance() {
    final sent = _sentAppearance;
    if (sent == null || sent == _appearance) return;
    _sentAppearance = _appearance;
    if (sent.dark != _appearance.dark) unawaited(_guard.setDark(_appearance.dark).catchError((_) {}));
    if (sent.zoom != _appearance.zoom) unawaited(_guard.setTextZoom(_appearance.zoom).catchError((_) {}));
  }

  void _pushColors() {
    final controller = _controller;
    if (!_ready || controller == null || mapEquals(_pushed, _colors)) return;
    _pushed = _colors;
    unawaited(controller.runJavaScript(tavernPageColorsJs(_colors)).catchError((_) {}));
  }

  /// Loads the page, again when its look or its guards change.
  void _open() {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final ink = TavernInkScope.maybeOf(context);
    final settings = ref.read(tavernSettingsProvider);
    if (!settings.loaded) return;
    final (noScripts, offline) = (settings.islandNoScripts, settings.islandOffline);
    if (_noScripts != noScripts) {
      _noScripts = noScripts;
      _syncPause();
    }
    // An ST theme's custom CSS, with its colours chosen and its CSS kept on.
    final themeCss = ref.read(tavernSettingsProvider.select((s) => s.palette)) == TavernPalette.st
        ? ref.read(tavernStThemeProvider)?.canvasCss ?? ''
        : '';
    final reading = ref.read(tavernSettingsProvider.select((s) => (s.textSize, s.lineHeight)));
    // 省电渲染: the page is built again with it, the story drawn as it was.
    final lowPower = ref.read(tavernSettingsProvider.select((s) => s.lowPower));
    final text = theme.colorScheme.onSurface;
    // Card scripts get their libraries first; the page waits for them (and
    // goes without, should they not load) — not when scripts do not run.
    final String? jquery;
    final List<String> libraries;
    // And the card itself, for the scripts that ask about the character.
    final Map<String, Object?>? card;
    final character = widget.calls?.characterId();
    if (noScripts) {
      jquery = null;
      libraries = const [];
      card = null;
    } else {
      final loaded = ref.read(tavernCanvasAssetsProvider);
      // The chat's scripts are told to the page once it is up (_pushScripts),
      // but it waits for them, so they start with the story.
      final chat = widget.calls?.chatId;
      final scripts = chat == null ? null : ref.read(tavernChatScriptsProvider((chat, character)));
      final data = character == null ? null : ref.read(tavernCardDataProvider(character));
      if (loaded == null || (scripts?.isLoading ?? false) || (data?.isLoading ?? false)) return;
      final libs = ref.read(tavernCanvasLibrariesProvider).value;
      final spreset = ref.read(tavernSPresetRuntimeProvider).value;
      jquery = libs != null && libs.isNotEmpty ? libs.first : null;
      libraries = [...?libs?.skip(1), ?spreset];
      card = data?.value;
    }
    // The colours are set in place on the loaded page (_pushColors), never by
    // loading it again: that would start the card's scripts, and what they
    // write, once more on every step of a theme's cross-fade.
    _colors = {
      'text': text,
      'accent': theme.colorScheme.primary,
      'muted': dsh.textTertiary,
      'user': theme.colorScheme.primary.withValues(alpha: 0.12),
      'quote': ink?.dialogue ?? text,
      'emphasis': ink?.action ?? text,
    };
    _appearance = (
      dark: theme.brightness == Brightness.dark,
      zoom: tavernWebViewTextZoom(MediaQuery.textScalerOf(context), reading.$1),
    );
    _syncAppearance();
    final key = (noScripts, offline, reading, themeCss, card, character, lowPower);
    _character = character;
    if (key == _loaded) {
      _pushColors();
      return;
    }
    _loaded = key;
    // What the old page was running (events, filters, SPreset functions)
    // will not be answered by the new one.
    _pageGone();
    // A normal settings reload starts at the bottom. Only a lost controller
    // carries a checkpoint into the next document.
    if (_controller != null) _resumeReading = null;
    _reading = null;
    _document++;
    _ready = false;
    _rendering = false;
    _rendered = null;
    // The old page's script buttons go with it, now (a press could not reach
    // them); after this frame, as this can run while the chat page builds.
    if (widget.calls case final calls? when calls.hostButtons.value.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => calls.hostButtons.value = const []);
    }
    final document = tavernCanvasDocument(
      text: text,
      accent: theme.colorScheme.primary,
      muted: dsh.textTertiary,
      quote: ink?.dialogue ?? text,
      emphasis: ink?.action ?? text,
      userTint: theme.colorScheme.primary.withValues(alpha: 0.12),
      fontSize: reading.$1,
      lineHeight: reading.$2,
      nonce: _nonce(),
      page: _document,
      webKitTextZoom: defaultTargetPlatform == TargetPlatform.iOS,
      userLabel: context.l10n.tavernYou,
      labels: TavernCanvasLabels(
        older: context.l10n.companionLogOlder,
        letter: context.l10n.tavernLetter,
        letterFrom: context.l10n.tavernLetterFrom('{from}'),
        taken: context.l10n.tavernItemTaken,
        clue: context.l10n.tavernClue,
        phone: context.l10n.tavernPhoneMessage,
        phoneFrom: context.l10n.tavernPhoneFrom('{from}'),
        roll: context.l10n.tavernRoll,
        rollCheck: context.l10n.tavernRollCheck('{skill}'),
        success: context.l10n.tavernRollSuccess,
        failure: context.l10n.tavernRollFailure,
        game: context.l10n.tavernGameHere,
        replied: context.l10n.tavernCanvasReplied('{name}'),
      ),
      noScripts: noScripts,
      offline: offline,
      jquery: jquery,
      libraries: libraries,
      themeCss: themeCss,
      card: card,
      characterId: character,
      lowPower: lowPower,
      perf: tavernPerfLog,
    );
    // A controller made here (its libraries came later than the first
    // build) needs a build to be shown: now, or after this frame when this
    // runs while building.
    if (_controller == null) {
      if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
      } else {
        setState(() {});
      }
    }
    final controller = _controller ??= WebViewController();
    final generation = _document;
    unawaited(() async {
      await Future.wait(
        [
          controller.setJavaScriptMode(JavaScriptMode.unrestricted),
          controller.setBackgroundColor(Colors.transparent),
          controller.addJavaScriptChannel('DshTavern', onMessageReceived: (m) => _onMessage(controller, m.message)),
          controller.setNavigationDelegate(NavigationDelegate(onNavigationRequest: _onNavigation)),
          // A card's music starts when its script says, as in a browser tab
          // the page is already playing in.
          if (controller.platform case final AndroidWebViewController android)
            android.setMediaPlaybackRequiresUserGesture(false),
        ].map((f) => f.catchError((_) {})),
      );
      if (!mounted || controller != _controller) return;
      final appearance = _appearance;
      await _guard.attach(controller, dark: appearance.dark, textZoom: appearance.zoom).catchError((_) {});
      if (!mounted || controller != _controller) return;
      _sentAppearance = appearance;
      _syncAppearance();
      // A later _open has its own document to load; this one is not loaded.
      if (generation != _document) return;
      // Whatever came up meanwhile (a page still loading when _open ran) is
      // replaced now: what it was given is settled.
      _pageGone();
      await controller.loadHtmlString(document, baseUrl: tavernFrameBaseUrl).catchError((_) {});
    }());
  }

  /// The page (or document) is gone: what it was running is settled, and
  /// the engine forgets the chat's page state (SPreset entry decisions,
  /// PromptManager collections) before a new document comes.
  void _pageGone() {
    _audioSuspended = false;
    _helperGenerationsActive = false;
    _pendingAcks.clear();
    _pendingInvokes.clear();
    _pendingSpresets.clear();
    _cancelPendingTimer();
    widget.calls?.pageLost();
    if (widget.calls?.chatId case final chat?) _lifecycle?.resetSPresetPage(chat);
  }

  /// The engine's page lifecycle, read once (dispose cannot read providers).
  TavernSPresetPageLifecycle? _lifecycle;

  static final _random = Random.secure();
  static String _nonce() => List.generate(16, (_) => _random.nextInt(36).toRadixString(36)).join();

  void _onMessage(WebViewController controller, String message) {
    if (!mounted || !identical(controller, _controller)) return;
    final Object? data;
    try {
      data = jsonDecode(message);
    } on FormatException {
      return;
    }
    // A page since replaced says nothing more (its ready, its answers).
    if (data is! Map || !mounted || _controller == null || data['page'] != _document) return;
    switch (data['type']) {
      case 'ready':
        unawaited(_startPage());
      case 'older':
        if (!_ready || _olderDocument == _document) return;
        if (widget.onOlder case final load?) {
          unawaited(_older(load));
        } else {
          // Availability changed before the page received its hide update.
          _pushOlder(complete: true);
        }
      case 'reading':
        if (!_ready || _controller == null) return;
        if (data['node'] == null) {
          _reading = _resumeReading = null;
        } else if (data case {'node': final String node, 'top': final num top} when node.isNotEmpty && top.isFinite) {
          _reading = {'node': node, 'top': top};
        }
      case 'menu':
        if (data['node'] case final String node when node.isNotEmpty) widget.onMenu(node);
      case 'call':
        unawaited(_answer(data));
      case 'invoked':
        if (data['requestId'] case final String id) _pendingInvokes.remove(id);
        widget.calls?.invoked(data);
        _syncPause();
      case 'spreset':
        if (data['requestId'] case final String id) _pendingSpresets.remove(id);
        widget.calls?.spreset(data);
        _syncPause();
      case 'ack':
        if (data['eventId'] case final String id) _pendingAcks.remove(id);
        widget.calls?.acknowledge(data);
        _syncPause();
      case 'toast':
        final messenger = ScaffoldMessenger.maybeOf(context);
        if (messenger != null) _toasts.show(messenger, data);
      case 'toastClear':
        _toasts.clear(data);
      // A script's buttons changed: the composer's row shows them.
      case 'buttons':
        if (data case {'key': final String key, 'names': final List<Object?> names}) {
          widget.calls?.showButtons(key, [for (final n in names) '$n']);
        }
      // What scripts put in ST's places for buttons: the same row shows them.
      case 'hostButtons':
        if (data['buttons'] case final List<Object?> list) {
          widget.calls?.hostButtons.value = [
            for (final b in list)
              if (b case {'id': final String id, 'label': final String label}) (id: id, label: label),
          ];
        }
      // What the engine said went wrong with the card's variables (MVU),
      // said as a notice: the page went on.
      case 'issues':
        final messenger = ScaffoldMessenger.maybeOf(context);
        final issues = data['issues'];
        if (messenger != null && issues is List && issues.isNotEmpty) {
          _toasts.show(messenger, {
            'level': 'warning',
            'title': context.l10n.tavernMvuIssues,
            'message': tavernMvuIssueText(issues, unfinished: context.l10n.tavernMvuUnfinished),
          });
        }
      case 'audio':
        if (widget.calls?.chatId case final chat? when _ready && _audioWritable) {
          unawaited(
            ref.read(tavernCanvasAudioProvider(chat).notifier).save(data['state']).catchError((Object error) {
              debugPrint('tavern: canvas audio save failed (${error.runtimeType})');
            }),
          );
        }
      case 'audioNow':
        _audio?.report(data['now'], source: _sendAudio);
      case 'perf':
        debugPrint(tavernPerfLine('canvas', data, lowPower: ref.read(tavernSettingsProvider).lowPower));
    }
  }

  /// Apply the saved players before drawing a card that can immediately read
  /// them or save its own changes to this chat.
  Future<void> _startPage() async {
    final controller = _controller;
    final document = _document;
    if (controller == null || _starting == document) return;
    _starting = document;
    // A page allowed to draw after failed restoration may already have
    // touched an empty player. Its next successful restore must replace it.
    final restoreTouched = _ready && !_audioWritable;
    _ready = false;
    _audioWritable = false;
    _audioSuspended = false;
    _audio?.report(null, source: _sendAudio);
    bool current() => mounted && document == _document && identical(controller, _controller);
    if (widget.calls?.chatId case final chat?) {
      final state = await tavernReadAudioForRestore(chat);
      if (!current()) return;
      var restored = state?.isEmpty ?? false;
      if (state != null && !restored) {
        final command = '!!window.dsh&&dsh.page===$document&&(dsh.setAudioState(${jsonEncode(state)},$restoreTouched),true)';
        for (var attempt = 0; attempt < 2 && !restored; attempt++) {
          try {
            restored = tavernCanvasAcknowledged(await controller.runJavaScriptReturningResult(command));
          } on Object {
            // A failed bridge call may not have reached the player.
          }
          if (!current()) return;
        }
      }
      // The story can still open if native delivery failed. An empty player
      // from that document cannot overwrite the chat's saved tracks.
      _audioWritable = restored;
    }
    // A real reload can announce the same document again after startup.
    _starting = null;
    _ready = true;
    _pushed = null;
    _pushColors();
    _rendered = null;
    _streamSent = null;
    _avatars.reset();
    widget.calls?.hostButtons.value = const [];
    widget.calls?.pageReady();
    if (_hidden) unawaited(_setAudioSuspended(true));
    _pushPersonas();
    _pushScripts();
    _pushOlder(complete: _olderDocument != _document);
    _render();
    _onStream();
    _syncPause();
  }

  /// The chat's scripts (global, the current preset's, the card's), to who
  /// answers them and, once the page is up, to the page; not when scripts
  /// do not run.
  void _pushScripts() {
    final calls = widget.calls;
    if (calls == null || ref.read(tavernSettingsProvider).islandNoScripts) return;
    final chosen = ref.read(tavernChatScriptsProvider((calls.chatId, calls.characterId()))).value;
    if (chosen == null) return;
    calls.setScripts(chosen);
    final controller = _controller;
    if (!_ready || controller == null) return;
    final json = jsonEncode([for (final s in chosen.scripts) tavernScriptJson(s)]);
    unawaited(controller.runJavaScript('window.dsh&&dsh.setScripts($json)').catchError((_) {}));
  }

  /// A dsh.call from the page, answered to the page that asked (not to one
  /// built since, after the renderer went).
  Future<void> _answer(Map<Object?, Object?> request) async {
    final controller = _controller;
    final document = _document;
    final calls = widget.calls;
    final method = request['method'];
    _inFlightAnswers++;
    try {
      final reply = calls == null
          ? {
              'id': request['id'],
              'ok': false,
              'error': {'code': 'unsupportedCapability', 'message': 'Nothing answers here.', 'committed': false},
            }
          : await calls.handle(request);
      if (!mounted || controller == null || !identical(controller, _controller) || document != _document) return;
      await _ensureResumed();
      if (!mounted || !identical(controller, _controller) || document != _document) return;
      await controller.runJavaScript(tavernCanvasAnswerJs(method, reply)).catchError((_) {});
    } finally {
      _inFlightAnswers--;
      if (mounted) _syncPause();
    }
  }

  /// The user's personas and this chat's, for the card scripts that ask
  /// (getPersona …); once the page is ready, and again as they change.
  void _pushPersonas() {
    final controller = _controller;
    final chat = widget.calls?.chatId;
    if (!_ready || controller == null || chat == null) return;
    final personas = ref.read(tavernPersonasProvider).value ?? const <TavernPersona>[];
    final json = tavernCanvasPersonas(personas, ref.read(tavernPersonaSelectionProvider(chat)).value);
    final page = _document;
    final selection = controller.runJavaScript(tavernCanvasPersonasJs(page, json));
    unawaited(_pushAvatars(controller, page, personas, selection));
  }

  /// The personas' pictures the page does not have yet, each as it is read.
  final _avatars = TavernCanvasPersonaAvatars();

  Future<void> _pushAvatars(
    WebViewController controller,
    int page,
    List<TavernPersona> personas,
    Future<void> selection,
  ) async {
    for (final (id, url) in await _avatars.updates(personas, selection: selection)) {
      if (!mounted || !_ready || page != _document || !identical(controller, _controller)) return;
      await controller.runJavaScript(tavernCanvasPersonaAvatarJs(page, id, url)).catchError((_) {});
    }
  }

  void _pushOlder({bool complete = false}) {
    final controller = _controller;
    if (!mounted || !_ready || controller == null) return;
    final update = 'window.dsh&&dsh.setOlder(${widget.onOlder != null},${widget.topInset},$complete)';
    unawaited(controller.runJavaScript(update).catchError((_) {}));
  }

  Future<void> _older(Future<void> Function() load) async {
    final document = _olderDocument = _document;
    try {
      await load();
    } finally {
      // The parent publishes the prepended rows during its next build. Let
      // their render take the reading anchor before releasing the button.
      if (mounted && document == _document) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && document == _document) {
            _olderDocument = null;
            _pushOlder(complete: true);
          }
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }
  }

  /// The last successful draw is the base for the next patch. While the
  /// bridge is busy, the widget holds the latest list we still need to send.
  Future<void> _render() async {
    final controller = _controller;
    if (!_ready || controller == null || _rendering || _guardPaused) return;
    final entries = widget.entries;
    final previous = _rendered;
    final json = tavernCanvasUpdate(previous, entries);
    if (json == null) return;
    final document = _document;
    bool current() => mounted && document == _document && identical(controller, _controller);
    _rendering = true;
    _streamSent = null;
    try {
      final resume = _resumeReading;
      final position = resume == null || entries.isEmpty ? '' : ',${jsonEncode(resume)}';
      final applied = await controller.runJavaScriptReturningResult(
        '!!window.dsh&&dsh.page===$document&&(dsh.render($json$position),true)',
      );
      if (!current()) return;
      _rendered = tavernCanvasAcknowledged(applied) ? entries : null;
      if (_rendered != null && entries.isNotEmpty) _resumeReading = null;
    } catch (_) {
      if (!current()) return;
      // The page may have applied part of a draw. Recover with a full list.
      _rendered = null;
    } finally {
      if (current()) {
        _rendering = false;
        if (!identical(entries, widget.entries) || (previous != null && _rendered == null)) {
          unawaited(_render());
        }
        if (widget.streaming.value != null) _onStream();
        _syncPause();
      }
    }
  }

  /// The reply being written, at most every 50 ms (as ST reflows it).
  void _onStream() {
    _syncPause();
    if (_streamTimer?.isActive ?? false) return;
    _streamTimer = Timer(const Duration(milliseconds: 50), () {
      final controller = _controller;
      final now = widget.streaming.value;
      if (!mounted || !_ready || controller == null || _guardPaused || now == _streamSent) return;
      _streamSent = now;
      // A queued preview or cancellation belongs to the document that drew it.
      final call = 'window.dsh&&dsh.page===$_document&&dsh.stream(${jsonEncode(now?.$1 ?? '')},${jsonEncode(now?.$2)})';
      unawaited(controller.runJavaScript(call).catchError((_) {}));
    });
  }

  /// The page itself stays put; a link opens outside the app.
  NavigationDecision _onNavigation(NavigationRequest request) {
    final url = request.url;
    // Its own page, loaded from its base URL (WebKit asks for that load).
    if (url == 'about:blank' ||
        url == tavernFrameBaseUrl ||
        url.startsWith('data:') ||
        url.startsWith('about:srcdoc')) {
      return NavigationDecision.navigate;
    }
    if (!request.isMainFrame) return NavigationDecision.navigate;
    final uri = Uri.tryParse(url);
    if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
      unawaited(launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false));
    }
    return NavigationDecision.prevent;
  }

  /// The renderer went (a heavy card, memory): a new web view, the story
  /// drawn again, and a word that it happened.
  void _onGone(bool crashed) {
    if (!mounted) return;
    _resumeReading = _reading ?? _resumeReading;
    final old = _guard;
    old.dispose();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(old.destroy()));
    ScaffoldMessenger.maybeOf(context)?.showBriefNotice(context.l10n.tavernCanvasReloaded);
    // The handlers the lost page was running will not answer; its music
    // stopped with it.
    _pageGone();
    // Its script buttons too, even while the new page waits for what it loads.
    widget.calls?.hostButtons.value = const [];
    _audio?.report(null, source: _sendAudio);
    setState(() {
      _guard = WebViewGuard(onGone: _onGone);
      _guardPaused = false;
      _pausePending = false;
      _controller = null;
      _ready = false;
      _loaded = null;
      _sentAppearance = null;
    });
    _syncPause();
    _open();
  }

  @override
  void dispose() {
    if (widget.calls?.deliver == _deliver) {
      widget.calls?.deliver = null;
      _pageGone();
    }
    if (_audio case final audio?) {
      final send = _sendAudio;
      // Not while the tree is being taken down.
      scheduleMicrotask(() {
        try {
          audio.detach(send);
        } on Object {
          // The app's state went first: nothing to clear.
        }
      });
    }
    _audioLifecycle.dispose();
    widget.streaming.removeListener(_onStream);
    _streamTimer?.cancel();
    _cancelPendingTimer();
    _guard.dispose();
    WebViewGuard.release(_controller);
    _toasts.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      tavernSettingsProvider.select(
        (s) => (s.loaded, s.islandNoScripts, s.islandOffline, s.textSize, s.lineHeight, s.palette, s.lowPower),
      ),
      (_, _) => _open(),
    );
    ref.listen(tavernStThemeProvider, (_, _) => _open());
    // The user's personas, told to the page as they change (no reload).
    ref.listen(tavernPersonasProvider, (_, _) => _pushPersonas());
    if (widget.calls?.chatId case final chat?) {
      ref.listen(tavernPersonaSelectionProvider(chat), (_, _) => _pushPersonas());
    }
    if (widget.calls?.characterId() case final character?) {
      ref.listen(tavernCardDataProvider(character), (_, next) {
        if (!next.isLoading) _open();
      });
    }
    // The chat's scripts as they change: the page starts, keeps or stops
    // their frames itself, never reloading for them.
    if (widget.calls case final calls?) {
      ref.listen(tavernChatScriptsProvider((calls.chatId, calls.characterId())), (_, next) {
        if (next.isLoading) return;
        _open();
        _pushScripts();
      });
    }
    ref.listen(tavernCanvasAssetsProvider, (_, next) {
      if (next != null) _open();
    });
    final controller = _controller;
    if (controller == null) return const SizedBox.expand();
    return WebViewWidget(key: const ValueKey('tavern-canvas'), controller: controller);
  }
}
