part of '../artifact_preview.dart';

// Web pages and SVG drawings rendered, sound played, a ZIP's contents
// browsed, a video in the player: what used to be source text or 「无法预览」.

/// A web page is read up to this size; each file it asks for, up to the next.
const _pageBytes = 32 * 1024 * 1024;
const _pageAssetBytes = 128 * 1024 * 1024;

/// Sound files are downloaded for playback up to this size.
const _audioBytes = 256 * 1024 * 1024;

/// Whether this platform plays sound and video in the app (`dsh/media_video`).
bool get _playsMedia => defaultTargetPlatform != TargetPlatform.iOS;

// ── Web pages and SVG ───────────────────────────────────────────────────────

enum _Backdrop { light, dark, checker }

/// The page around an SVG: drawn as large as fits (it is vector), over a
/// backdrop that shows what is transparent. Zooms with two fingers.
@visibleForTesting
String svgPreviewHtml(Uri svg) {
  final src = const HtmlEscape(HtmlEscapeMode.attribute).convert(svg.toString());
  return '''
<!doctype html>
<html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, minimum-scale=1, maximum-scale=10, user-scalable=yes">
<style>
html,body{margin:0;height:100%;}
body{display:flex;align-items:center;justify-content:center;background:#fff;}
body.dark{background:#16171a;}
body.checker{background-color:#fff;background-image:linear-gradient(45deg,#e4e4e7 25%,transparent 25%),linear-gradient(-45deg,#e4e4e7 25%,transparent 25%),linear-gradient(45deg,transparent 75%,#e4e4e7 75%),linear-gradient(-45deg,transparent 75%,#e4e4e7 75%);background-size:16px 16px;background-position:0 0,0 8px,8px -8px,-8px 0;}
img{width:100%;height:100%;object-fit:contain;box-sizing:border-box;padding:24px;}
</style></head>
<body class="light"><img src="$src" alt=""></body></html>''';
}

class _WebPreview extends ConsumerStatefulWidget {
  const _WebPreview({
    super.key,
    required this.sessionId,
    required this.artifact,
    required this.svg,
    required this.revision,
    this.onOpen,
  });

  final String sessionId;
  final Artifact artifact;
  final bool svg;
  final int revision;
  final VoidCallback? onOpen;

  @override
  ConsumerState<_WebPreview> createState() => _WebPreviewState();
}

class _WebPreviewState extends ConsumerState<_WebPreview> {
  PageServer? _server;
  Uri? _url;
  WebViewController? _controller;
  late final WebViewGuard _guard = WebViewGuard(onGone: _onRendererGone);
  Object? _error;
  bool _loading = true;

  /// 0–100 while the WebView loads; null before it starts.
  int? _progress;

  /// The renderer died: say so until the page is opened again (a new WebView).
  bool _gone = false;
  int _generation = 0;
  int _epoch = 0;
  bool _canGoBack = false;
  _Backdrop _backdrop = _Backdrop.light;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void didUpdateWidget(_WebPreview old) {
    super.didUpdateWidget(old);
    if (old.revision != widget.revision && _error == null && !_gone) {
      final controller = _controller;
      if (controller != null) unawaited(controller.reload().catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    _epoch++;
    _guard.dispose();
    if (!_gone) WebViewGuard.release(_controller);
    unawaited(_server?.close());
    super.dispose();
  }

  Future<void> _start() async {
    final epoch = ++_epoch;
    setState(() {
      _error = null;
      _loading = true;
      _progress = null;
    });
    // The Host this page was opened on, also for the files the page asks for later.
    final files = ref.read(artifactFilesProvider);
    final sessionId = widget.sessionId;
    final limit = widget.svg ? _remoteImageBytes : _pageBytes;
    try {
      final artifact = await _absolute(ref, sessionId, widget.artifact);
      // Problems with the page itself (gone, too large, offline) read as usual.
      await files.materialize(sessionId, artifact, maxBytes: limit);
      final server =
          _server ??
          await PageServer.start(
            (path) => path == artifact.path
                // The page as opened (an older drawing in the chat stays that version).
                ? files.materialize(sessionId, artifact, maxBytes: limit)
                // What it asks for, only if the conversation may read it.
                : files.materialize(
                    sessionId,
                    Artifact(path: path, origin: ArtifactOrigin.linked, turn: 0),
                    maxBytes: _pageAssetBytes,
                    asked: true,
                  ),
            siteRoot: _folderOf(artifact.path),
          );
      if (!mounted || epoch != _epoch) {
        if (_server != server) unawaited(server.close());
        return;
      }
      _server = server;
      _url = server.urlOf(artifact.path);
      _open();
    } catch (error) {
      if (mounted && epoch == _epoch) {
        setState(() {
          _error = error;
          _loading = false;
        });
      }
    }
  }

  void _open() {
    final server = _server!;
    final url = _url!;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final textZoom = MediaQuery.textScalerOf(context).scale(100).round().clamp(50, 300);
    final controller = _controller = WebViewController();
    setState(() {
      _loading = true;
      _progress = null;
      _canGoBack = false;
    });
    unawaited(() async {
      await Future.wait(
        [
          controller.setJavaScriptMode(JavaScriptMode.unrestricted),
          // What a browser shows under a page that sets no background.
          controller.setBackgroundColor(widget.svg ? theme.colorScheme.surface : Colors.white),
          controller.setNavigationDelegate(
            NavigationDelegate(
              onNavigationRequest: (request) => _navigate(server, request),
              onProgress: (value) {
                if (mounted && controller == _controller && _loading) setState(() => _progress = value);
              },
              onPageFinished: (_) => unawaited(_finished(controller)),
              onUrlChange: (_) => unawaited(_finished(controller, loaded: false)),
            ),
          ),
        ].map((f) => f.catchError((_) {})),
      );
      if (!mounted || controller != _controller) return;
      // After the navigation delegate: a dead renderer is reported, not fatal.
      await _guard.attach(controller, dark: dark, textZoom: textZoom);
      if (!mounted || controller != _controller) return;
      try {
        if (widget.svg) {
          await controller.loadHtmlString(svgPreviewHtml(url), baseUrl: url.toString());
        } else {
          await controller.loadRequest(url);
        }
      } catch (_) {
        // A page that can't load shows the WebView's own error page.
      }
    }());
  }

  Future<void> _finished(WebViewController controller, {bool loaded = true}) async {
    var back = false;
    try {
      back = await controller.canGoBack();
    } catch (_) {
      /* Unknown: no history then. */
    }
    if (!mounted || controller != _controller) return;
    if (widget.svg && loaded) {
      await _applyBackdrop(controller);
      if (!mounted || controller != _controller) return;
    }
    setState(() {
      if (loaded) _loading = false;
      _canGoBack = back;
    });
  }

  /// The page's own files stay in it; other sites open in the browser.
  NavigationDecision _navigate(PageServer server, NavigationRequest request) {
    final url = request.url;
    if (server.owns(url) || !request.isMainFrame) return NavigationDecision.navigate;
    if (url.startsWith('about:') || url.startsWith('data:') || url.startsWith('blob:')) {
      return NavigationDecision.navigate;
    }
    // A link from the site's root (/about.html, /): the same page, at its address here.
    if (server.rebase(url) case final page?) {
      unawaited(_controller?.loadRequest(page).catchError((_) {}));
      return NavigationDecision.prevent;
    }
    if (Uri.tryParse(url) case final uri?) {
      unawaited(launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false));
    }
    return NavigationDecision.prevent;
  }

  Future<void> _applyBackdrop(WebViewController controller) async {
    try {
      await controller.runJavaScript("document.body && (document.body.className = '${_backdrop.name}');");
    } catch (_) {
      /* Before the page is there: the next load applies it. */
    }
  }

  void _nextBackdrop() {
    setState(() => _backdrop = _Backdrop.values[(_backdrop.index + 1) % _Backdrop.values.length]);
    if (_controller case final controller?) unawaited(_applyBackdrop(controller));
  }

  void _onRendererGone(bool crashed) {
    if (_gone || !mounted) return;
    setState(() => _gone = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_guard.destroy()));
  }

  void _reopen() {
    setState(() {
      _gone = false;
      _generation++;
    });
    _open();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    if (_error case final error?) {
      return _noticeFor(error, artifact: widget.artifact, onRetry: _start, onOpen: widget.onOpen);
    }
    final controller = _controller;
    final progress = _progress;
    return PopScope(
      // A page the preview went on to goes back to the one before it first
      // (while there is a page to go back in).
      canPop: !_canGoBack || _gone,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_gone) unawaited(_controller?.goBack().catchError((Object _) {}));
      },
      child: Stack(
        children: [
          if (controller != null && !_gone)
            Positioned.fill(
              child: WebViewWidget(key: ValueKey(_generation), controller: controller),
            ),
          if (_gone)
            Positioned.fill(
              child: ColoredBox(
                color: theme.colorScheme.surface,
                child: RendererGone(label: l10n.viewPageClosed, onReopen: _reopen),
              ),
            ),
          // A hairline under the bar, as a browser shows a page coming in.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AnimatedOpacity(
              opacity: _loading && !_gone ? 1 : 0,
              duration: const Duration(milliseconds: 240),
              child: LinearProgressIndicator(
                value: progress == null || progress <= 0 ? null : progress / 100,
                minHeight: 2,
                backgroundColor: Colors.transparent,
              ),
            ),
          ),
          if (widget.svg && !_gone)
            Positioned(
              right: 16,
              bottom: 16 + MediaQuery.paddingOf(context).bottom,
              child: GlassIconButton(
                key: const ValueKey('svg-backdrop'),
                icon: AppIcons.previewBackdrop,
                tooltip: l10n.viewPreviewBackdrop,
                onPressed: _nextBackdrop,
              ),
            ),
        ],
      ),
    );
  }
}

// ── Sound ───────────────────────────────────────────────────────────────────

/// How far the skip buttons go.
const _skipMs = 15000;

class _AudioPreview extends ConsumerStatefulWidget {
  const _AudioPreview({
    super.key,
    required this.sessionId,
    required this.artifact,
    required this.revision,
    this.onOpen,
  });

  final String sessionId;
  final Artifact artifact;
  final int revision;
  final VoidCallback? onOpen;

  @override
  ConsumerState<_AudioPreview> createState() => _AudioPreviewState();
}

class _AudioPreviewState extends ConsumerState<_AudioPreview> with WidgetsBindingObserver {
  late final MediaVideoChannel _player = ref.read(mediaVideoChannelProvider);
  final _playback = ValueNotifier((positionMs: 0, durationMs: 0, playing: false));
  MediaVideoHandle? _handle;
  Object? _error;
  double? _progress;

  /// Where the thumb is held (a drag, or a seek on its way).
  double? _seeking;
  bool _commanding = false;
  bool _polling = false;
  double _speed = 1;
  bool _canSpeed = true;
  Timer? _poller;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_AudioPreview old) {
    super.didUpdateWidget(old);
    if (old.revision != widget.revision) unawaited(_load());
  }

  @override
  void dispose() {
    ++_generation;
    _poller?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_close(_handle));
    _playback.dispose();
    super.dispose();
  }

  Future<void> _close(MediaVideoHandle? handle) async {
    if (handle == null) return;
    try {
      await _player.close(handle.texture);
    } catch (_) {
      /* Already released. */
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    _poller?.cancel();
    final previous = _handle;
    setState(() {
      _handle = null;
      _error = null;
      _progress = null;
      _seeking = null;
    });
    await _close(previous);
    if (!mounted || generation != _generation) return;
    final files = ref.read(artifactFilesProvider);
    try {
      final artifact = await _absolute(ref, widget.sessionId, widget.artifact);
      final file = await files.materialize(
        widget.sessionId,
        artifact,
        maxBytes: _audioBytes,
        onProgress: (value) {
          if (mounted && generation == _generation) setState(() => _progress = value);
        },
      );
      if (!mounted || generation != _generation) return;
      final handle = await _player.open(file.path, audio: true);
      if (!mounted || generation != _generation) {
        await _close(handle);
        return;
      }
      setState(() {
        _handle = handle;
        _playback.value = (positionMs: 0, durationMs: handle.durationMs, playing: false);
        _speed = 1;
      });
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _startPolling();
        await _command((texture) => _player.play(texture));
      }
    } catch (error) {
      if (mounted && generation == _generation) _fail(error);
    }
  }

  void _fail(Object error) {
    _poller?.cancel();
    final handle = _handle;
    setState(() {
      _error = error;
      _handle = null;
    });
    unawaited(_close(handle));
  }

  Future<void> _poll() async {
    final handle = _handle;
    if (handle == null || _polling) return;
    _polling = true;
    try {
      final state = await _player.state(handle.texture);
      if (!mounted || !identical(_handle, handle)) return;
      _playback.value = (positionMs: state.positionMs, durationMs: state.durationMs, playing: state.playing);
    } catch (error) {
      if (mounted && identical(_handle, handle)) _fail(error);
    } finally {
      _polling = false;
    }
  }

  Future<void> _command(Future<void> Function(int texture) command) async {
    final handle = _handle;
    if (handle == null || _commanding) return;
    setState(() => _commanding = true);
    try {
      await command(handle.texture);
      await _poll();
    } catch (error) {
      // Not in the foreground any more: it just doesn't start.
      if (error is PlatformException && error.code == 'background') return;
      if (mounted && identical(_handle, handle)) _fail(error);
    } finally {
      if (mounted) setState(() => _commanding = false);
    }
  }

  /// Seeks go out whatever else is under way; the thumb stays where it was
  /// put until the player is there.
  Future<void> _seekTo(int positionMs) async {
    final handle = _handle;
    if (handle == null) return;
    setState(() => _seeking = positionMs.toDouble());
    try {
      await _player.seek(handle.texture, positionMs);
      await _poll();
    } catch (error) {
      if (mounted && identical(_handle, handle)) _fail(error);
    } finally {
      if (mounted && _seeking == positionMs.toDouble()) setState(() => _seeking = null);
    }
  }

  void _skip(int byMs) {
    final state = _playback.value;
    final from = _seeking?.toInt() ?? state.positionMs;
    unawaited(_seekTo((from + byMs).clamp(0, state.durationMs)));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The player pauses itself in the background; the controls catch up on return.
    if (state == AppLifecycleState.resumed) {
      if (_handle != null) _startPolling();
    } else {
      _poller?.cancel();
      _poller = null;
    }
  }

  /// The position, a few times a second, while the page is in front.
  void _startPolling() {
    _poller?.cancel();
    _poller = Timer.periodic(const Duration(milliseconds: 250), (_) => unawaited(_poll()));
    unawaited(_poll());
  }

  void _toggle() {
    final state = _playback.value;
    unawaited(
      _command((texture) async {
        if (state.playing) {
          await _player.pause(texture);
        } else {
          await _player.play(texture);
        }
      }),
    );
  }

  void _nextSpeed() {
    final next = nextMediaSpeed(_speed);
    unawaited(
      _command((texture) async {
        final changed = await _player.speed(texture, next);
        if (!mounted) return;
        setState(() {
          if (changed) {
            _speed = next;
          } else {
            _canSpeed = false;
          }
        });
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    if (_error case final error?) {
      final unsupported =
          (error is PlatformException && (error.code == 'unsupported' || error.code == 'invalid')) ||
          error is MissingPluginException;
      if (unsupported) {
        return PreviewNotice(
          glyph: FileGlyph(name: widget.artifact.name, size: 56),
          title: l10n.viewArtifactNoPreview,
          message: l10n.viewAudioUnsupported,
          actionLabel: l10n.commonOpenWith,
          onAction: widget.onOpen,
        );
      }
      return _noticeFor(error, artifact: widget.artifact, onRetry: _load, onOpen: widget.onOpen);
    }
    final handle = _handle;
    final ready = handle != null;
    final title = handle?.title ?? _stemOf(widget.artifact.name);
    final artist = handle?.artist;
    final mono = AppType.monoLabel(color: dsh.textTertiary);
    return LayoutBuilder(
      builder: (context, box) {
        // As large as the page allows, leaving room for the controls below.
        final byWidth = box.maxWidth - 96;
        final byHeight = box.maxHeight - 340;
        final cover = (byWidth < byHeight ? byWidth : byHeight).clamp(120.0, 280.0);
        return Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(32, 16, 32, 32 + MediaQuery.paddingOf(context).bottom),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: ValueListenableBuilder(
                valueListenable: _playback,
                builder: (context, state, _) {
                  final duration = state.durationMs.clamp(0, 1 << 53).toDouble();
                  final position = (_seeking ?? state.positionMs.toDouble()).clamp(0.0, duration);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _AudioCover(size: cover, artwork: handle?.artwork, playing: state.playing),
                      const SizedBox(height: 32),
                      Text(
                        title,
                        key: const ValueKey('audio-title'),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600, height: 1.3),
                      ),
                      if (artist != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          artist,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                      const SizedBox(height: 28),
                      SizedBox(
                        height: 28,
                        child: ready
                            ? SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 4,
                                  activeTrackColor: scheme.onSurface,
                                  inactiveTrackColor: scheme.onSurface.withValues(alpha: 0.12),
                                  thumbColor: scheme.onSurface,
                                  overlayColor: scheme.onSurface.withValues(alpha: 0.08),
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 7,
                                    elevation: 0,
                                    pressedElevation: 0,
                                  ),
                                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                                  trackShape: const RoundedRectSliderTrackShape(),
                                  showValueIndicator: ShowValueIndicator.never,
                                ),
                                child: Slider(
                                  key: const ValueKey('audio-position'),
                                  value: position,
                                  max: duration > 0 ? duration : 1,
                                  onChanged: duration > 0 ? (value) => setState(() => _seeking = value) : null,
                                  onChangeEnd: duration > 0 ? (value) => unawaited(_seekTo(value.toInt())) : null,
                                ),
                              )
                            : Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                child: Center(
                                  child: LinearProgressIndicator(
                                    value: _progress,
                                    minHeight: 4,
                                    borderRadius: BorderRadius.circular(2),
                                    color: scheme.onSurface,
                                    backgroundColor: scheme.onSurface.withValues(alpha: 0.12),
                                  ),
                                ),
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(ready ? mediaVideoTime(position.toInt()) : '--:--', style: mono),
                            Text(ready ? '-${mediaVideoTime((duration - position).toInt())}' : '--:--', style: mono),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _SkipButton(
                            key: const ValueKey('audio-back'),
                            forward: false,
                            tooltip: l10n.viewAudioBack,
                            onPressed: ready ? () => _skip(-_skipMs) : null,
                          ),
                          const SizedBox(width: 28),
                          _PlayButton(
                            playing: state.playing,
                            tooltip: state.playing ? l10n.mediaVideoPause : l10n.mediaVideoPlay,
                            onPressed: ready && !_commanding ? _toggle : null,
                          ),
                          const SizedBox(width: 28),
                          _SkipButton(
                            key: const ValueKey('audio-forward'),
                            forward: true,
                            tooltip: l10n.viewAudioForward,
                            onPressed: ready ? () => _skip(_skipMs) : null,
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        height: 32,
                        child: _canSpeed
                            ? Tooltip(
                                message: l10n.viewPlaybackSpeed,
                                child: TextButton(
                                  key: const ValueKey('media-speed'),
                                  style: TextButton.styleFrom(
                                    shape: const StadiumBorder(),
                                    minimumSize: const Size(60, 32),
                                    padding: const EdgeInsets.symmetric(horizontal: 14),
                                    foregroundColor: scheme.onSurfaceVariant,
                                    backgroundColor: scheme.onSurface.withValues(alpha: 0.06),
                                    textStyle: theme.textTheme.labelLarge?.copyWith(
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                  onPressed: ready && !_commanding ? _nextSpeed : null,
                                  child: Text(mediaSpeedLabel(_speed)),
                                ),
                              )
                            : null,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A name without its extension (「录音 3.m4a」 → 「录音 3」).
String _stemOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

/// The file's own cover, or a quiet glass square with a note; it settles in
/// a little while paused, as a record player's would.
class _AudioCover extends StatelessWidget {
  const _AudioCover({required this.size, required this.artwork, required this.playing});

  final double size;
  final Uint8List? artwork;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(size * 0.1);
    final placeholder = GlassSurface(
      tier: GlassTier.card,
      borderRadius: radius,
      child: Center(child: Icon(AppIcons.audio, size: size * 0.3, color: dsh.textTertiary)),
    );
    final picture = artwork;
    return AnimatedScale(
      scale: playing ? 1 : 0.92,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      child: SizedBox.square(
        dimension: size,
        child: picture == null
            ? placeholder
            : DecoratedBox(
                decoration: ShapeDecoration(
                  shape: RoundedSuperellipseBorder(borderRadius: radius),
                  shadows: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? 0.45 : 0.16),
                      blurRadius: 32,
                      offset: const Offset(0, 14),
                    ),
                  ],
                ),
                child: ClipRSuperellipse(
                  borderRadius: radius,
                  child: Image.memory(
                    picture,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => placeholder,
                  ),
                ),
              ),
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.playing, required this.tooltip, required this.onPressed});

  final bool playing;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton.filled(
      key: const ValueKey('audio-toggle'),
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: 30,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(72),
        backgroundColor: scheme.onSurface,
        foregroundColor: scheme.surface,
        disabledBackgroundColor: scheme.onSurface.withValues(alpha: 0.12),
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
      ),
      icon: AnimatedSwitcher(
        duration: const Duration(milliseconds: 160),
        transitionBuilder: (child, animation) => ScaleTransition(
          scale: Tween(begin: 0.7, end: 1.0).animate(animation),
          child: FadeTransition(opacity: animation, child: child),
        ),
        child: Icon(playing ? AppIcons.mediaPause : AppIcons.mediaPlay, key: ValueKey(playing)),
      ),
    );
  }
}

/// A turning arrow with the seconds it skips inside.
class _SkipButton extends StatelessWidget {
  const _SkipButton({super.key, required this.forward, required this.tooltip, required this.onPressed});

  final bool forward;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = onPressed == null ? scheme.onSurface.withValues(alpha: 0.38) : scheme.onSurface;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(fixedSize: const Size.square(52)),
      icon: Stack(
        alignment: Alignment.center,
        children: [
          Icon(forward ? AppIcons.skipForward : AppIcons.skipBack, size: 32, color: color),
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(
              '${_skipMs ~/ 1000}',
              style: TextStyle(fontSize: 9.5, height: 1, fontWeight: FontWeight.w700, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Video ───────────────────────────────────────────────────────────────────

/// The chat's video player for a workspace file (its path made absolute first).
class _VideoPreview extends ConsumerStatefulWidget {
  const _VideoPreview({
    super.key,
    required this.sessionId,
    required this.artifact,
    required this.frame,
    this.actions = const [],
  });

  final String sessionId;
  final Artifact artifact;

  /// The page around a problem or the wait.
  final Widget Function(Widget body) frame;

  /// The player's own, after 保存到相册.
  final List<Widget> actions;

  @override
  ConsumerState<_VideoPreview> createState() => _VideoPreviewState();
}

class _VideoPreviewState extends ConsumerState<_VideoPreview> {
  // Captured once: the player keeps to the Host it was opened on.
  late final ArtifactFiles _files = ref.read(artifactFilesProvider);
  Artifact? _resolved;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_resolve());
  }

  Future<void> _resolve() async {
    setState(() => _error = null);
    try {
      final artifact = await _absolute(ref, widget.sessionId, widget.artifact);
      if (mounted) setState(() => _resolved = artifact);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_resolved case final artifact?) {
      return MediaVideoViewerPage(
        sessionId: widget.sessionId,
        item: MediaItem(path: artifact.path, bytes: artifact.bytes),
        files: _files,
        video: ref.read(mediaVideoChannelProvider),
        gallery: ref.read(mediaChannelProvider),
        actions: widget.actions,
      );
    }
    if (_error case final error?) {
      return widget.frame(_noticeFor(error, artifact: widget.artifact, onRetry: _resolve));
    }
    return widget.frame(const _Spinner());
  }
}

// ── ZIP ─────────────────────────────────────────────────────────────────────

/// One level of an archive: its folders (with what is directly in each) and
/// its files, by name.
@visibleForTesting
({List<({String name, int items})> folders, List<ZipEntry> files}) zipLevel(List<ZipEntry> entries, String folder) {
  final prefix = folder.isEmpty ? '' : '$folder/';
  final folders = <String, Set<String>>{};
  final files = <ZipEntry>[];
  for (final entry in entries) {
    final path = entry.folder ? entry.path.substring(0, entry.path.length - 1) : entry.path;
    if (!path.startsWith(prefix) || path.length == prefix.length) continue;
    final rest = path.substring(prefix.length);
    final cut = rest.indexOf('/');
    if (cut < 0) {
      if (entry.folder) {
        folders.putIfAbsent(rest, () => {});
      } else {
        files.add(entry);
      }
      continue;
    }
    final inside = rest.substring(cut + 1);
    final next = inside.indexOf('/');
    (folders[rest.substring(0, cut)] ??= {}).add(next < 0 ? inside : inside.substring(0, next));
  }
  int byName(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
  return (
    folders: [for (final name in folders.keys.toList()..sort(byName)) (name: name, items: folders[name]!.length)],
    files: files..sort((a, b) => byName(a.name, b.name)),
  );
}

class _ZipPreview extends ConsumerStatefulWidget {
  const _ZipPreview({super.key, required this.sessionId, required this.artifact, required this.revision, this.onOpen});

  final String sessionId;
  final Artifact artifact;
  final int revision;
  final VoidCallback? onOpen;

  @override
  ConsumerState<_ZipPreview> createState() => _ZipPreviewState();
}

class _ZipPreviewState extends ConsumerState<_ZipPreview> {
  final _search = TextEditingController();

  /// Files and folders, without macOS's `__MACOSX/` shadow copies.
  List<ZipEntry>? _entries;
  Object? _error;
  String _query = '';

  /// The folder on screen, '' at the top.
  String _folder = '';
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_ZipPreview old) {
    super.didUpdateWidget(old);
    if (old.revision != widget.revision) unawaited(_load());
  }

  @override
  void dispose() {
    _epoch++;
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final epoch = ++_epoch;
    _search.clear();
    setState(() {
      _error = null;
      _entries = null;
      _query = '';
    });
    try {
      final source = ref.read(workspaceSourceProvider(widget.sessionId));
      if (source == null) throw const ArtifactError('offline');
      final path = widget.artifact.path;
      final stat = await source.stat(path);
      final size = stat.bytes;
      if (size == null) throw const ZipListingException('not-zip');
      final entries = await readZipListing(
        (offset, length) async => (await source.readWindow(path, offset: offset, length: length)).data,
        size,
      );
      if (!mounted || epoch != _epoch) return;
      final kept = [for (final e in entries) if (!e.path.startsWith('__MACOSX/')) e];
      setState(() {
        _entries = kept;
        // A new version may not have the folder any more.
        if (_folder.isNotEmpty && !kept.any((e) => e.path.startsWith('$_folder/'))) _folder = '';
      });
    } catch (error) {
      if (mounted && epoch == _epoch) setState(() => _error = error);
    }
  }

  void _go(String folder) {
    if (folder == _folder) return;
    Feel.tick();
    setState(() => _folder = folder);
  }

  void _clearSearch() {
    _search.clear();
    setState(() => _query = '');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    if (_error case final error?) {
      if (error is ZipListingException) {
        return PreviewNotice(
          glyph: FileGlyph(name: widget.artifact.name, size: 56),
          title: l10n.viewZipUnreadable,
          actionLabel: l10n.commonOpenWith,
          onAction: widget.onOpen,
        );
      }
      return _noticeFor(error, artifact: widget.artifact, onRetry: _load, onOpen: widget.onOpen);
    }
    final entries = _entries;
    if (entries == null) return const _Spinner();
    final files = [for (final e in entries) if (!e.folder) e];
    if (files.isEmpty) return PreviewNotice(icon: AppIcons.zip, title: l10n.viewZipEmpty);
    final query = _query.trim().toLowerCase();
    final searching = query.isNotEmpty;
    final footStyle = theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary);

    final List<Widget> rows;
    final String foot;
    if (searching) {
      final found = [for (final e in files) if (e.path.toLowerCase().contains(query)) e];
      rows = [
        for (final e in found)
          _ZipFileRow(entry: e, subtitle: e.parent.isEmpty ? widget.artifact.name : e.parent),
      ];
      foot = found.isEmpty ? '' : l10n.botsFileCount(found.length);
    } else {
      final level = zipLevel(entries, _folder);
      rows = [
        for (final f in level.folders)
          ListPageRow(
            leading: FileGlyph(name: f.name, directory: true),
            title: f.name,
            subtitle: l10n.commonItemCount(f.items),
            chevron: true,
            onTap: () => _go(_folder.isEmpty ? f.name : '$_folder/${f.name}'),
          ),
        for (final e in level.files) _ZipFileRow(entry: e),
      ];
      foot = _folder.isEmpty
          ? l10n.viewZipSummary(files.length, formatBytes(files.fold<int>(0, (sum, e) => sum + e.size)))
          : [
              if (level.folders.isNotEmpty) l10n.botsFolderCount(level.folders.length),
              if (level.files.isNotEmpty) l10n.botsFileCount(level.files.length),
            ].join(l10n.botsListSeparator);
    }
    final parts = _folder.isEmpty ? const <String>[] : _folder.split('/');
    final up = parts.isEmpty ? '' : parts.take(parts.length - 1).join('/');
    return PopScope(
      // Back climbs out of a folder before it leaves the archive.
      canPop: _folder.isEmpty || searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(up);
      },
      child: CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          if (files.length > 8 || searching)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: WorkspaceSearchField(
                  key: const ValueKey('zip-filter'),
                  controller: _search,
                  hint: l10n.viewZipFilter,
                  onChanged: (value) => setState(() => _query = value),
                  onClear: _clearSearch,
                ),
              ),
            ),
          if (!searching && parts.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: BreadcrumbRow.gap),
                child: BreadcrumbRow(
                  crumbs: [
                    (label: widget.artifact.name, path: ''),
                    for (final (i, part) in parts.indexed) (label: part, path: parts.take(i + 1).join('/')),
                  ],
                  onTap: _go,
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 12)),
          if (rows.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(32, 36, 32, 24),
                child: Text(
                  searching ? l10n.viewZipNoMatch : l10n.commonItemCount(0),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: dsh.textTertiary),
                ),
              ),
            )
          else
            WorkspaceCardSliver(
              key: ValueKey((_folder, searching)),
              count: rows.length,
              itemBuilder: (context, i) => rows[i],
            ),
          if (foot.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
                child: Text(foot, key: const ValueKey('zip-summary'), style: footStyle),
              ),
            ),
          SliverToBoxAdapter(child: SizedBox(height: 24 + MediaQuery.paddingOf(context).bottom)),
        ],
      ),
    );
  }
}

/// A file in an archive: what it is, how big unpacked; [subtitle] says where
/// it is when the list mixes folders (a search).
class _ZipFileRow extends StatelessWidget {
  const _ZipFileRow({required this.entry, this.subtitle});

  final ZipEntry entry;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    return ListPageRow(
      leading: FileGlyph(name: entry.name),
      title: entry.name,
      subtitle: subtitle,
      badge: entry.encrypted
          ? Icon(AppIcons.lock, size: 14, color: dsh.textTertiary, semanticLabel: context.l10n.viewZipEncrypted)
          : null,
      meta: formatBytes(entry.size),
    );
  }
}
