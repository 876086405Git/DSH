part of '../artifact_preview.dart';

// Web pages and SVG drawings rendered, sound played, a ZIP's contents
// listed, a video in the player: what used to be source text or 「无法预览」.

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
    if (old.revision != widget.revision && _error == null) unawaited(_controller?.reload());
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
    });
    // The Host this page was opened on, also for the files the page asks for later.
    final files = ref.read(artifactFilesProvider);
    final sessionId = widget.sessionId;
    try {
      final artifact = await _absolute(ref, sessionId, widget.artifact);
      // Problems with the page itself (gone, too large, offline) read as usual.
      await files.materialize(sessionId, artifact, maxBytes: widget.svg ? _remoteImageBytes : _pageBytes);
      final server =
          _server ??
          await PageServer.start(
            (path) => files.materialize(
              sessionId,
              Artifact(path: path, origin: ArtifactOrigin.linked, turn: 0),
              maxBytes: _pageAssetBytes,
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
    if (widget.svg && loaded) await _applyBackdrop(controller);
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
    // A link from the site's root (/about.html): the same page, at its address here.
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
    return PopScope(
      // A page the preview went on to goes back to the one before it first.
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_controller?.goBack());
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
            )
          else if (_loading)
            const Positioned.fill(child: _Spinner()),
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
  double? _seeking;
  bool _loading = true;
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
      _loading = true;
      _progress = null;
    });
    await _close(previous);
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
        _loading = false;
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
      _loading = false;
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
    final disc = SizedBox.square(
      dimension: 112,
      child: GlassSurface(
        tier: GlassTier.card,
        circle: true,
        child: Center(child: Icon(AppIcons.audio, size: 40, color: theme.colorScheme.onSurfaceVariant)),
      ),
    );
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            disc,
            const SizedBox(height: 28),
            SizedBox(
              width: 160,
              child: LinearProgressIndicator(value: _progress, minHeight: 3, borderRadius: BorderRadius.circular(2)),
            ),
          ],
        ),
      );
    }
    final mono = AppType.monoLabel(color: dsh.textTertiary);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 48),
          child: ValueListenableBuilder(
            valueListenable: _playback,
            builder: (context, state, _) {
              final duration = state.durationMs.clamp(0, 1 << 53).toDouble();
              final position = (_seeking ?? state.positionMs.toDouble()).clamp(0.0, duration);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  disc,
                  const SizedBox(height: 32),
                  Slider(
                    key: const ValueKey('audio-position'),
                    value: position,
                    max: duration > 0 ? duration : 1,
                    onChanged: duration > 0 ? (value) => setState(() => _seeking = value) : null,
                    onChangeEnd: (value) {
                      setState(() => _seeking = null);
                      unawaited(_command((texture) => _player.seek(texture, value.toInt())));
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(mediaVideoTime(position.toInt()), style: mono),
                        Text(mediaVideoTime(duration.toInt()), style: mono),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 72,
                        child: _canSpeed
                            ? TextButton(
                                key: const ValueKey('media-speed'),
                                onPressed: _commanding ? null : _nextSpeed,
                                child: Text(mediaSpeedLabel(_speed)),
                              )
                            : null,
                      ),
                      const SizedBox(width: 12),
                      IconButton.filled(
                        key: const ValueKey('audio-toggle'),
                        iconSize: 28,
                        style: IconButton.styleFrom(minimumSize: const Size.square(64)),
                        tooltip: state.playing ? l10n.mediaVideoPause : l10n.mediaVideoPlay,
                        onPressed: _commanding ? null : _toggle,
                        icon: Icon(state.playing ? AppIcons.mediaPause : AppIcons.mediaPlay),
                      ),
                      const SizedBox(width: 84),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

// ── Video ───────────────────────────────────────────────────────────────────

/// The chat's video player for a workspace file (its path made absolute first).
class _VideoPreview extends ConsumerStatefulWidget {
  const _VideoPreview({super.key, required this.sessionId, required this.artifact, required this.frame});

  final String sessionId;
  final Artifact artifact;

  /// The page around a problem or the wait.
  final Widget Function(Widget body) frame;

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
      );
    }
    if (_error case final error?) {
      return widget.frame(_noticeFor(error, artifact: widget.artifact, onRetry: _resolve));
    }
    return widget.frame(const _Spinner());
  }
}

// ── ZIP ─────────────────────────────────────────────────────────────────────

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
  List<ZipEntry>? _files;
  Object? _error;
  String _query = '';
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
    super.dispose();
  }

  Future<void> _load() async {
    final epoch = ++_epoch;
    setState(() {
      _error = null;
      _files = null;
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
      final files = entries.where((e) => !e.folder).toList()..sort((a, b) => a.path.compareTo(b.path));
      if (mounted && epoch == _epoch) setState(() => _files = files);
    } catch (error) {
      if (mounted && epoch == _epoch) setState(() => _error = error);
    }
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
    final files = _files;
    if (files == null) return const _Spinner();
    if (files.isEmpty) return PreviewNotice(icon: AppIcons.zip, title: l10n.viewZipEmpty);
    final query = _query.trim().toLowerCase();
    final shown = query.isEmpty ? files : files.where((e) => e.path.toLowerCase().contains(query)).toList();
    final unpacked = files.fold<int>(0, (sum, e) => sum + e.size);
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Text(
            l10n.viewZipSummary(files.length, formatBytes(unpacked)),
            key: const ValueKey('zip-summary'),
            style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
          ),
        ),
        if (files.length > 8)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              key: const ValueKey('zip-filter'),
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                isDense: true,
                hintText: l10n.viewZipFilter,
                prefixIcon: const Icon(AppIcons.search, size: 18),
              ),
            ),
          ),
        Expanded(
          child: shown.isEmpty
              ? PreviewNotice(icon: AppIcons.search, title: l10n.viewZipNoMatch)
              : ListView.builder(
                  padding: EdgeInsets.only(bottom: bottom + 24),
                  itemCount: shown.length,
                  itemBuilder: (context, index) {
                    final entry = shown[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                      child: Row(
                        children: [
                          FileGlyph(name: entry.name, size: 28),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium,
                                ),
                                if (entry.parent.isNotEmpty)
                                  Text(
                                    entry.parent,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppType.monoLabel(color: dsh.textTertiary),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          if (entry.encrypted)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: Icon(
                                AppIcons.lock,
                                size: 14,
                                color: dsh.textTertiary,
                                semanticLabel: l10n.viewZipEncrypted,
                              ),
                            ),
                          Text(formatBytes(entry.size), style: AppType.monoLabel(color: dsh.textTertiary)),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
