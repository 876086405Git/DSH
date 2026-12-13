// One island (tavern_islands.dart): a message's HTML in a sandboxed web view,
// see-through and as tall as its content, under 酒馆设置 › 安全's choices.
// Links open outside; the page itself never navigates away. Tests swap the
// builder (no platform web view there).

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dsh_tavern/dsh_tavern.dart' show TavernMessage, TavernRole;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../l10n/l10n.dart';
import '../../tavern/tavern_island_story.dart';
import '../../tavern/tavern_islands.dart';
import '../../tavern/tavern_page_perf.dart';
import '../../tavern/tavern_provider.dart' show tavernPersonaSelectionProvider;
import '../../tavern/tavern_settings.dart';
import '../web/web_view_guard.dart';
import '../web/web_view_page.dart' show RendererGone;
import 'tavern_canvas_view.dart' show tavernLibrariesProvider, tavernWebViewTextZoom;
import 'tavern_toasts.dart';

/// Builds the island for a part's HTML. Tests swap it.
final tavernIslandBuilderProvider = Provider<Widget Function(String html)>(
  (ref) =>
      (html) => TavernHtmlIsland(key: ValueKey(html), html: html),
);

typedef _IslandInputs = (String, String, String, String, TavernRole, bool);

/// The message the islands under it are in: what their scripts read of the
/// story starts there (its floor, its variables).
class TavernIslandMessage extends InheritedWidget {
  const TavernIslandMessage({super.key, required this.chatId, required this.message, this.part = 0, required super.child});

  final String chatId;
  final TavernMessage message;
  final int part;

  _IslandInputs get _storyInputs =>
      (chatId, message.nodeId, message.text, message.speaker, message.role, message.hidden);

  static TavernIslandMessage? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TavernIslandMessage>();

  @override
  bool updateShouldNotify(TavernIslandMessage old) => old._storyInputs != _storyInputs || old.part != part;
}

/// The story owns a WebView for each visible island, plus up to two nearby
/// blocks. The list can lay out cached messages using lightweight placeholders.
class TavernIslandViewport extends StatefulWidget {
  const TavernIslandViewport({super.key, required this.child});

  final Widget child;

  @override
  State<TavernIslandViewport> createState() => _IslandViewportState();
}

class _IslandViewportState extends State<TavernIslandViewport> {
  final slots = <_IslandSlotState>{};
  bool _queued = false;

  void schedule() {
    if (_queued || slots.isEmpty) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted) return;
      final visible = <_IslandSlotState>{};
      final nearby = <(_IslandSlotState, double)>[];
      for (final slot in slots) {
        final distance = slot.distance();
        if (distance < 0) {
          visible.add(slot);
        } else if (distance <= 160) {
          nearby.add((slot, distance));
        }
      }
      nearby.sort((a, b) => a.$2.compareTo(b.$2));
      visible.addAll(nearby.take(2).map((candidate) => candidate.$1));
      for (final slot in slots) {
        slot.show(visible.contains(slot));
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    schedule();
    return _IslandViewportScope(
      viewport: this,
      child: NotificationListener<Notification>(
        onNotification: (n) {
          if (n is SizeChangedLayoutNotification ||
              (n is ScrollNotification && n.depth == 0) ||
              (n is ScrollMetricsNotification && n.depth == 0)) {
            schedule();
          }
          return false;
        },
        child: widget.child,
      ),
    );
  }
}

class _IslandViewportScope extends InheritedWidget {
  const _IslandViewportScope({required this.viewport, required super.child});

  final _IslandViewportState viewport;

  @override
  bool updateShouldNotify(_IslandViewportScope old) => viewport != old.viewport;
}

class TavernHtmlIsland extends StatefulWidget {
  const TavernHtmlIsland({super.key, required this.html});

  final String html;

  static const minHeight = 24.0;
  static const maxHeight = 4000.0;

  @override
  State<TavernHtmlIsland> createState() => _IslandSlotState();
}

class _IslandSlotState extends State<TavernHtmlIsland> {
  _IslandViewportState? _viewport;
  (String, String, int)? _slotKey;
  double _height = 48;
  bool _visible = false;
  bool _gone = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final viewport = context.dependOnInheritedWidgetOfExactType<_IslandViewportScope>()?.viewport;
    if (_viewport != viewport) {
      _viewport?.slots.remove(this);
      _viewport?.schedule();
      _viewport = viewport;
      viewport?.slots.add(this);
    }
    final at = TavernIslandMessage.maybeOf(context);
    final key = at == null ? null : (at.chatId, at.message.nodeId, at.part);
    if (key != _slotKey) {
      _slotKey = key;
      final saved = key == null ? null : PageStorage.maybeOf(context)?.readState(context, identifier: key);
      if (saved is (int, double, bool) && saved.$1 == widget.html.hashCode) {
        _height = saved.$2;
        _gone = saved.$3;
      } else {
        _height = 48;
        _gone = false;
      }
    }
    viewport?.schedule();
  }

  @override
  void didUpdateWidget(TavernHtmlIsland old) {
    super.didUpdateWidget(old);
    if (old.html != widget.html) {
      _height = 48;
      _gone = false;
      _saveSlot();
    }
  }

  void _saveSlot() {
    final key = _slotKey;
    if (key != null) {
      PageStorage.maybeOf(context)?.writeState(context, (widget.html.hashCode, _height, _gone), identifier: key);
    }
  }

  // Measured in the scrolling viewport's coordinates, including reverse lists.
  double distance() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return double.infinity;
    if (RenderAbstractViewport.maybeOf(box) case final RenderBox viewport) {
      final rect = MatrixUtils.transformRect(box.getTransformTo(viewport), Offset.zero & box.size);
      if (rect.isEmpty || !rect.isFinite) return double.infinity;
      return max(-rect.bottom, rect.top - viewport.size.height);
    }
    return -1;
  }

  void show(bool visible) {
    if (visible != _visible) setState(() => _visible = visible);
  }

  void _measure(double height) {
    _height = height;
    _saveSlot();
  }

  void _markGone() {
    if (_gone || !mounted) return;
    setState(() => _gone = true);
    _saveSlot();
  }

  void _reopen() {
    if (!_gone) return;
    setState(() => _gone = false);
    _saveSlot();
  }

  @override
  void dispose() {
    _viewport?.slots.remove(this);
    _viewport?.schedule();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizeChangedLayoutNotifier(
    child: _viewport != null && !_visible
        ? SizedBox(height: _height)
        : _gone
        ? ConstrainedBox(
            constraints: BoxConstraints(minHeight: _height),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [RendererGone(label: context.l10n.webPageClosed, onReopen: _reopen)],
            ),
          )
        : _IslandPage(html: widget.html, height: _height, onHeight: _measure, onGone: _markGone),
  );
}

class _IslandPage extends ConsumerStatefulWidget {
  const _IslandPage({required this.html, required this.height, required this.onHeight, required this.onGone});

  final String html;
  final double height;
  final ValueChanged<double> onHeight;
  final VoidCallback onGone;

  @override
  ConsumerState<_IslandPage> createState() => _IslandPageState();
}

class _IslandPageState extends ConsumerState<_IslandPage> {
  WebViewController? _controller;
  late final WebViewGuard _guard = WebViewGuard(onGone: _onGone);
  late double _height = widget.height;
  bool _gone = false;
  int _generation = 0;
  (String, bool, bool, bool, int, String?)? _loaded;

  /// Its turn to load came ([_IslandQueue]).
  bool _turn = false;

  /// What its scripts get (build works it out): jQuery, lodash, zod and
  /// YAML, what they may read of the story; not loaded while either is on
  /// its way.
  List<String> _libraries = const [];
  ({TavernOptionalLibraries? libraries, bool readsStory})? _needs;
  Map<String, Object?>? _story;

  /// What of [_story] is this island's own (its floor, its words): the
  /// floor variables, the latest floor's and the chat's go along but, as in
  /// 酒馆助手, an island already drawn is not loaded again for them — its
  /// page is told them (dshStoryUpdate), and MVU's update events fire.
  String? _storyKey;
  (TavernIslandStory?, _IslandInputs?, String?, bool)? _storyFrom;
  bool _waiting = true;

  /// The page's script has run (it reported a height): it can be told the
  /// story; [_untold] is a newer one that came before.
  bool _live = false;
  bool _untold = false;

  /// What its toastr calls ask to show, as the app's own notice.
  final _toasts = TavernToasts();

  AppLifecycleListener? _lifecycle;
  bool _appHidden = false;
  bool _routeVisible = true;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _appHidden = true;
        _syncPause();
      },
      onShow: () {
        _appHidden = false;
        _syncPause();
      },
    );
  }

  void _syncPause() {
    final pause = !_routeVisible || _appHidden;
    unawaited(pause ? _guard.pause() : _guard.resume());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible = TickerMode.valuesOf(context).enabled && (ModalRoute.isCurrentOf(context) ?? true);
    _syncPause();
    _open();
  }

  @override
  void didUpdateWidget(_IslandPage old) {
    super.didUpdateWidget(old);
    if (old.html != widget.html) {
      _needs = null;
      _waiting = true; // _prepare selects this HTML's libraries before loading it.
    }
  }

  /// The theme's colours for the page, and the last set the loaded page was given.
  Map<String, Color> _colors = const {};
  Map<String, Color>? _shown;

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

  // Some platforms retain the navigation delegate across loads. A finish
  // notification may retry the current colors, but never establishes readiness.
  void _pushColors({bool finished = false}) {
    final controller = _controller;
    if (!mounted || controller == null || (!_live && !finished) || (_live && mapEquals(_shown, _colors))) return;
    if (_live) _shown = _colors;
    final script = tavernPageColorsJs(_colors);
    unawaited(controller.runJavaScript('if(window.dshIslandPage===$_generation){$script}').catchError((_) {}));
  }

  /// Loads the page, again when what it shows or how it is guarded changes.
  void _open() {
    if (_gone || _waiting) return;
    final theme = Theme.of(context);
    final (noScripts, offline, lowPower) = ref.read(
      tavernSettingsProvider.select((s) => (s.islandNoScripts, s.islandOffline, s.lowPower)),
    );
    // The colours are set in place on the loaded page (_pushColors), never by
    // loading it again: a theme's cross-fade would run the card's scripts, and
    // what they write, once per step.
    final (text, accent) = (theme.colorScheme.onSurface, theme.colorScheme.primary);
    _colors = {'text': text, 'accent': accent};
    final bodySize = theme.textTheme.bodyLarge?.fontSize ?? 15.0;
    _appearance = (
      dark: theme.brightness == Brightness.dark,
      zoom: tavernWebViewTextZoom(MediaQuery.textScalerOf(context), bodySize),
    );
    _syncAppearance();
    final key = (widget.html, noScripts, offline, lowPower, _libraries.length, _storyKey);
    if (key == _loaded) {
      _pushColors();
      return;
    }
    // Islands that come at once (a chat opened) load one after another.
    if (!_turn) {
      _IslandQueue.instance.wait(this);
      return;
    }
    _turn = false;
    _shown = null;
    _loaded = key;
    final generation = ++_generation;
    final document = tavernIslandDocument(
      widget.html,
      text: text,
      accent: accent,
      fontSize: bodySize,
      nonce: _nonce(),
      page: generation,
      noScripts: noScripts,
      offline: offline,
      libraries: _libraries,
      story: _story,
      lowPower: lowPower,
      perf: tavernPerfLog,
    );
    final controller = _controller ??= WebViewController();
    // Each mode loads into the same controller. Only the latest setup may
    // navigate after its platform calls return.
    bool current() => mounted && !_gone && generation == _generation && controller == _controller;
    _live = _untold = false;
    unawaited(() async {
      await Future.wait(
        [
          controller.setJavaScriptMode(JavaScriptMode.unrestricted),
          controller.setBackgroundColor(Colors.transparent),
          controller.addJavaScriptChannel(
            'TavernIsland',
            onMessageReceived: (m) {
              if (mounted && !_gone && controller == _controller) _onMessage(m.message);
            },
          ),
          controller.setNavigationDelegate(
            NavigationDelegate(
              onNavigationRequest: (request) =>
                  mounted && controller == _controller ? _onNavigation(request) : NavigationDecision.prevent,
              onPageFinished: (_) {
                if (!mounted || _gone || controller != _controller) return;
                _pushColors(finished: true);
              },
            ),
          ),
        ].map((f) => f.catchError((_) {})),
      );
      if (!current()) return;
      final appearance = _appearance;
      await _guard.attach(controller, dark: appearance.dark, textZoom: appearance.zoom).catchError((_) {});
      if (!current()) return;
      _sentAppearance = appearance;
      _syncAppearance();
      await controller.loadHtmlString(document, baseUrl: tavernFrameBaseUrl).catchError((_) {});
    }());
  }

  static final _random = Random.secure();
  static String _nonce() => List.generate(16, (_) => _random.nextInt(36).toRadixString(36)).join();

  /// The page's word: its height, or (JSON) a toastr notice.
  void _onMessage(String message) {
    if (!mounted) return;
    if (message.startsWith('{')) {
      final Object? data;
      try {
        data = jsonDecode(message);
      } on FormatException {
        return;
      }
      if (data is! Map) return;
      switch (data['type']) {
        case 'height':
          final h = data['height'];
          if (data['page'] != _generation || h is! num || !h.isFinite) return;
          if (!_live) {
            _live = true;
            _pushColors();
            if (_untold) _tell();
          }
          _resize(h.toDouble());
        case 'toast':
          final messenger = ScaffoldMessenger.maybeOf(context);
          if (messenger != null) _toasts.show(messenger, data);
        case 'toastClear':
          _toasts.clear(data);
        case 'perf':
          final id = (widget.html.hashCode & 0xffff).toRadixString(16).padLeft(4, '0');
          debugPrint(tavernPerfLine('island:$id', data, lowPower: ref.read(tavernSettingsProvider).lowPower));
      }
      return;
    }
    // An old card may post a bare number for its initial size. After a
    // navigation such a value cannot be attributed to the current document.
    final legacy = double.tryParse(message);
    if (_generation == 1 && legacy != null && legacy.isFinite) _resize(legacy);
  }

  void _resize(double h) {
    final height = h.clamp(TavernHtmlIsland.minHeight, TavernHtmlIsland.maxHeight).toDouble();
    if ((height - _height).abs() >= 1) {
      widget.onHeight(height);
      setState(() => _height = height);
    }
  }

  /// Tells the page the story as it is now.
  void _tell() {
    // The next physical message can be prepared before its turn in the load queue.
    if (_loaded?.$6 != _storyKey) return;
    _untold = false;
    final story = _story;
    final controller = _controller;
    if (story == null || controller == null) return;
    unawaited(controller.runJavaScript(tavernIslandStoryUpdateJs(_generation, story)).catchError((_) {}));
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

  /// Works out what its scripts get. A page that reads its own message
  /// must wait for that actual floor, even when an older story is ready.
  ({String chatId, Object? error})? _prepare() {
    final (loaded, noScripts) = ref.watch(tavernSettingsProvider.select((s) => (s.loaded, s.islandNoScripts)));
    final needs = !loaded || noScripts
        ? null
        : _needs ??= tavernIslandHasScript(widget.html)
            ? (libraries: tavernIslandOptionalLibraries(widget.html), readsStory: tavernIslandReadsStory(widget.html))
            : (libraries: null, readsStory: false);
    final selection = needs?.libraries;
    final libraries = selection == null ? null : ref.watch(tavernLibrariesProvider(selection));
    final at = (needs?.readsStory ?? false) ? TavernIslandMessage.maybeOf(context) : null;
    final story = at == null ? null : ref.watch(tavernIslandStoryProvider(at.chatId));
    // The reader's name (SillyTavern's name1).
    final persona = at == null ? null : ref.watch(tavernPersonaSelectionProvider(at.chatId));
    final libs = libraries?.value ?? const <String>[];
    final name1 = persona?.value?.persona?.name;
    final format = at != null && tavernIslandFormatsMessages(widget.html);
    final from = (story?.value, at?._storyInputs, name1, format);
    final read = from == _storyFrom
        ? _story
        : at == null
        ? null
        : story?.value?.forMessage(at.message, persona: name1 ?? '', chatId: at.chatId, format: format);
    final missing = at != null && (read == null || (story?.hasError ?? false))
        ? (chatId: at.chatId, error: story?.error)
        : null;
    final waiting =
        !loaded ||
        missing != null ||
        (libraries?.isLoading ?? false) ||
        (story?.isLoading ?? false) ||
        (persona?.isLoading ?? false);
    if (waiting == _waiting && identical(libs, _libraries) && from == _storyFrom) return missing;
    _storyFrom = from;
    // What else moves without loading the page again.
    const told = ['data', 'display', 'latest', 'chat', 'last', 'global', 'character', 'floors'];
    final own = read == null ? null : jsonEncode([at!.message.nodeId, {...read}..removeWhere((k, _) => told.contains(k))]);
    final moved = read != null && _loaded?.$6 == own;
    // Kept for whenever it loads again (a theme change), though not a reason to.
    _story = read;
    if (waiting == _waiting && identical(libs, _libraries) && own == _storyKey) {
      // The rest of the story moved: the page is told, not loaded again.
      if (moved) _live ? _tell() : _untold = true;
      return missing;
    }
    _storyKey = own;
    _waiting = waiting;
    _libraries = libs;
    // Built since: the page loads, and the view it is in is drawn.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(_open);
    });
    return missing;
  }

  void _onGone(bool crashed) {
    if (_gone || !mounted) return;
    _IslandQueue.instance.leave(this);
    _guard.dispose();
    // Release this specific native view after the frame that removes it.
    WebViewGuard.release(_controller);
    _gone = true;
    _controller = null;
    _loaded = null;
    _sentAppearance = null;
    _live = _turn = false;
    widget.onGone();
  }

  /// Its turn: it loads now.
  void _go() {
    _turn = true;
    setState(_open);
  }

  /// How far it is from the screen (logical px; 0 on it), for the queue.
  double _distance() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return double.infinity;
    final top = box.localToGlobal(Offset.zero).dy;
    final view = View.of(context);
    final screen = view.physicalSize.height / view.devicePixelRatio;
    final bottom = top + box.size.height;
    return bottom < 0 ? -bottom : max(0, top - screen);
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _IslandQueue.instance.leave(this);
    _guard.dispose();
    if (!_gone) WebViewGuard.release(_controller);
    _toasts.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Its guards or 省电渲染 changed: load again.
    ref.listen(
      tavernSettingsProvider.select((s) => (s.loaded, s.islandNoScripts, s.islandOffline, s.lowPower)),
      (previous, next) {
        if (previous?.$1 != next.$1 || previous?.$2 != next.$2) {
          // A queued load may run before the next build selects this mode's
          // libraries and story. _prepare will reopen once they have settled.
          _waiting = true;
        } else {
          _open();
        }
      },
    );
    final missing = _prepare();
    if (missing != null) {
      final l10n = context.l10n;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                missing.error == null
                    ? l10n.tavernIslandStoryWaiting
                    : l10n.tavernIslandStoryFailed(missing.error.toString()),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            TextButton(
              onPressed: () => ref.invalidate(tavernIslandStoryProvider(missing.chatId)),
              child: Text(l10n.commonRetry),
            ),
          ],
        ),
      );
    }
    final controller = _controller;
    if (_gone || controller == null) return SizedBox(height: _height);
    return AnimatedSize(
      duration: const Duration(milliseconds: 160),
      alignment: Alignment.topCenter,
      child: SizedBox(
        height: _height,
        child: WebViewWidget(controller: controller),
      ),
    );
  }
}

/// Islands waiting to load, started one at a time, the nearest the screen
/// first, a beat apart: islands that come at once (a chat opened) do not each
/// build a web view and parse their page, libraries and all, in the same
/// frames.
class _IslandQueue {
  _IslandQueue._();

  static final instance = _IslandQueue._();

  /// How long after one starts the next may.
  static const beat = Duration(milliseconds: 48);

  final _waiting = <_IslandPageState>{};
  Timer? _timer;

  /// [island] loads when its turn comes. Those that ask in the same frame
  /// are all there before the first is picked.
  void wait(_IslandPageState island) {
    _waiting.add(island);
    _timer ??= Timer(Duration.zero, _next);
  }

  void leave(_IslandPageState island) => _waiting.remove(island);

  void _next() {
    _timer = null;
    if (_waiting.isEmpty) return;
    final first = _waiting.reduce((a, b) => b._distance() < a._distance() ? b : a);
    _waiting.remove(first);
    first._go();
    _timer = Timer(beat, _next);
  }
}
