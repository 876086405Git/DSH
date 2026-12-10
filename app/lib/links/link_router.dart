// Incoming app links (`dshgo://…`, the https landing
// links once App Links are verified) and files opened with / shared to the
// app, routed to the feature that owns them. Native side:
// android/.../links/LinksPlugin.kt (MethodChannel `dsh/links`).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'share_consumption.dart';

/// Scheme of the app's own links.
const appLinkScheme = 'dshgo';

/// The native bridge: a broadcast stream of incoming links.
class AppLinks {
  AppLinks({MethodChannel? channel}) : _channel = channel ?? const MethodChannel('dsh/links') {
    _controller = StreamController<Uri>.broadcast(onListen: _flush);
    _channel.setMethodCallHandler(_onCall);
    unawaited(_ready());
  }

  /// Scheme of the placeholder for a file the native side couldn't read (too
  /// large, unreadable); its path is the file's name.
  static const unreadableScheme = 'x-dshgo-unreadable';

  final MethodChannel _channel;
  late final StreamController<Uri> _controller;
  final _held = <Uri>[];
  bool _disposed = false;

  /// Incoming links, `file://` URIs of opened / shared files (copied into the
  /// app cache, named as the sender named them) and [unreadableScheme]
  /// placeholders. What arrives while nobody listens is held for the next
  /// listener — so the cold-start link reaches the first one, exactly once.
  Stream<Uri> get links => _controller.stream;

  Future<void> _ready() async {
    try {
      await _channel.invokeMethod<bool>('ready');
    } on MissingPluginException {
      // No native side (widget tests, desktop): no links.
    } on PlatformException {
      // Same: nothing to listen to.
    }
  }

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method != 'link') throw MissingPluginException(call.method);
    final uri = parseNativeLink(call.arguments);
    if (uri != null) add(uri);
    return null;
  }

  /// Delivers [uri] as if it had come from the platform (tests, in-app scans).
  void add(Uri uri) {
    if (_disposed) return;
    if (_controller.hasListener) {
      _controller.add(uri);
    } else {
      _held.add(uri);
    }
  }

  void _flush() {
    final held = List.of(_held);
    _held.clear();
    held.forEach(_controller.add);
  }

  /// One `link` call's arguments → its URI; null for anything malformed.
  static Uri? parseNativeLink(Object? raw) {
    if (raw is! Map) return null;
    final uri = raw['uri'];
    if (uri is String && uri.isNotEmpty && uri.length <= 64 * 1024) return Uri.tryParse(uri);
    if (raw['error'] is String) {
      final name = raw['name'];
      return Uri(scheme: unreadableScheme, path: name is String ? name : '');
    }
    return null;
  }

  void dispose() {
    _disposed = true;
    _channel.setMethodCallHandler(null);
    _held.removeWhere(_finishSharedFile);
    unawaited(_controller.close());
  }
}

bool _finishSharedFile(Uri uri) {
  final consumption = ShareConsumption.forUri(uri);
  if (consumption == null) return false;
  unawaited(consumption.finishPath(uri.toFilePath()));
  return true;
}

/// Takes a link; true when handled.
typedef LinkHandler = Future<bool> Function(Uri uri);

class _Route {
  _Route(this.host, this.prefix, this.handle);

  final String host;
  final String prefix;
  final LinkHandler handle;

  bool matches(Uri uri) {
    if (uri.host.toLowerCase() != host) return false;
    if (prefix.isEmpty) return true;
    final path = uri.path;
    return path == prefix || path.startsWith('$prefix/');
  }
}

/// Sends each incoming link to the feature registered for it.
class LinkRouter {
  LinkRouter(Stream<Uri> links, {this.grace = const Duration(seconds: 4)}) {
    _sub = links.listen(_arrive);
  }

  /// How long, after `LinkHost` first appears, a link waits for its handler.
  final Duration grace;

  late final StreamSubscription<Uri> _sub;
  final _routes = <_Route>[];
  final _files = <String, LinkHandler>{};
  LinkHandler? _fileFallback;
  final _pending = <Uri>[];
  BuildContext? _context;
  void Function(String message)? _toast;
  Stopwatch? _since;
  Timer? _graceTimer;
  bool _graceOver = false;

  /// Under the home route while `LinkHost` is mounted; null otherwise.
  BuildContext? get context {
    final c = _context;
    return c != null && c.mounted ? c : null;
  }

  /// Routes links whose host is [host] — optionally `host/path/prefix`, the
  /// longest registered match wins — to [handle]. For https links the host is
  /// the URL's. Returns the unregister function.
  VoidCallback registerLinkHandler(String host, LinkHandler handle) {
    final key = host.toLowerCase();
    final slash = key.indexOf('/');
    final route = slash < 0
        ? _Route(key, '', handle)
        : _Route(key.substring(0, slash), _trimSlash(key.substring(slash)), handle);
    _routes.add(route);
    // Longest prefix first, so the first match is the most specific.
    _routes.sort((a, b) => b.prefix.length.compareTo(a.prefix.length));
    scheduleMicrotask(_flush);
    return () => _routes.remove(route);
  }

  /// Routes `file://` URIs whose name ends in `.<extension>` to [handle].
  VoidCallback registerFileHandler(String extension, LinkHandler handle) {
    final key = extension.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    _files[key] = handle;
    scheduleMicrotask(_flush);
    return () {
      if (_files[key] == handle) _files.remove(key);
    };
  }

  /// Routes `file://` URIs that no [registerFileHandler] extension takes to
  /// [handle] (lib/ui/shell/system_entry_host.dart: into a new conversation).
  /// One at a time; the latest wins.
  VoidCallback registerFileFallback(LinkHandler handle) {
    _fileFallback = handle;
    scheduleMicrotask(_flush);
    return () {
      if (_fileFallback == handle) _fileFallback = null;
    };
  }

  static String _trimSlash(String path) => path.endsWith('/') ? path.substring(0, path.length - 1) : path;

  /// `LinkHost` is on screen: start dispatching, toasts through [toast].
  void attach(BuildContext context, {required void Function(String message) toast}) {
    _context = context;
    _toast = toast;
    _since ??= Stopwatch()..start();
    _flush();
  }

  void detach(BuildContext context) {
    if (!identical(_context, context)) return;
    _context = null;
    _toast = null;
  }

  /// Dispatches [uri] now (an in-app scan or paste): the toast when nobody
  /// takes it. True when handled.
  Future<bool> open(Uri uri) async {
    final handler = _handlerFor(uri);
    if (handler == null) {
      _finishSharedFile(uri);
      _unhandled(uri);
      return false;
    }
    return _run(uri, handler);
  }

  void _arrive(Uri uri) {
    _pending.add(uri);
    _flush();
  }

  void _flush() {
    if (context == null || _pending.isEmpty) return;
    final now = List.of(_pending);
    _pending.clear();
    for (final uri in now) {
      final handler = _handlerFor(uri);
      if (handler != null) {
        unawaited(_run(uri, handler));
      } else if (_settled || !_canWait(uri)) {
        _finishSharedFile(uri);
        _unhandled(uri);
      } else {
        _pending.add(uri);
      }
    }
    // A timer only while something waits: an idle router leaves no timer behind.
    if (_pending.isNotEmpty && !_settled) {
      _graceTimer ??= Timer(grace - _since!.elapsed, () {
        _graceOver = true;
        _flush();
      });
    }
  }

  /// The grace window after the first attach is over.
  bool get _settled => _graceOver || (_since?.elapsed ?? Duration.zero) >= grace;

  LinkHandler? _handlerFor(Uri uri) {
    switch (uri.scheme.toLowerCase()) {
      case appLinkScheme || 'https' || 'http':
        for (final route in _routes) {
          if (route.matches(uri)) return route.handle;
        }
        return null;
      case 'file':
        final name = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
        final dot = name.lastIndexOf('.');
        final byExtension = dot < 0 ? null : _files[name.substring(dot + 1).toLowerCase()];
        return byExtension ?? _fileFallback;
      default:
        return null;
    }
  }

  static bool _canWait(Uri uri) => switch (uri.scheme.toLowerCase()) {
    appLinkScheme || 'https' || 'http' || 'file' => true,
    _ => false,
  };

  Future<bool> _run(Uri uri, LinkHandler handler) async {
    final consumption = ShareConsumption.forUri(uri);
    var handled = false;
    try {
      handled = await handler(uri);
    } catch (error, stack) {
      debugPrint('link handler failed for ${uri.scheme}://${uri.host}: $error\n$stack');
    } finally {
      if (consumption != null) unawaited(consumption.finishPath(uri.toFilePath()));
    }
    if (!handled) _unhandled(uri);
    return handled;
  }

  /// Says [message] where the router's own toast goes, for a handler that took
  /// a link and has only this to say about it.
  void toast(String message) => _toast?.call(message);

  void _unhandled(Uri uri) {
    final file = uri.scheme == 'file' || uri.scheme == AppLinks.unreadableScheme;
    _toast?.call(file ? appL10n.stateFileOpenFailed : appL10n.stateLinkOpenFailed);
  }

  void dispose() {
    _pending.removeWhere(_finishSharedFile);
    _graceTimer?.cancel();
    unawaited(_sub.cancel());
  }
}

final appLinksProvider = Provider<AppLinks>((ref) {
  final links = AppLinks();
  ref.onDispose(links.dispose);
  return links;
});

final linkRouterProvider = Provider<LinkRouter>((ref) {
  final router = LinkRouter(ref.watch(appLinksProvider).links);
  ref.onDispose(router.dispose);
  return router;
});
