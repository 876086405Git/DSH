// Serves a workspace web page to its preview's WebView from 127.0.0.1, so
// what the page asks for next to it (styles, scripts, pictures, data, other
// pages) comes from the same folder on the Host, as it would on the computer.
// Paths are the Host's own: http://127.0.0.1:port/<token>/home/me/site/a.css
// is /home/me/site/a.css, read through the conversation's file service, which
// keeps to what the conversation may read. Any app on the phone can reach a
// loopback port, so every path starts with a per-page random token; nothing
// else answers, and folders are never listed. Lives only as long as the page.
//
// A built site names its files from its root (/assets/app.js): asked by one
// of this page's own documents (its Referer carries the token), such a path
// is taken from the folder the opened page is in.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dsh_client/dsh_client.dart';

import '../../../state/artifact_files.dart' show ArtifactError;
import '../../../state/artifacts.dart';

/// Content types the browser needs exactly (module scripts, fonts, wasm);
/// everything else follows [mimeTypeOf].
const _types = {
  'html': 'text/html; charset=utf-8',
  'htm': 'text/html; charset=utf-8',
  'js': 'text/javascript; charset=utf-8',
  'mjs': 'text/javascript; charset=utf-8',
  'css': 'text/css; charset=utf-8',
  'json': 'application/json; charset=utf-8',
  'map': 'application/json; charset=utf-8',
  'txt': 'text/plain; charset=utf-8',
  'md': 'text/plain; charset=utf-8',
  'csv': 'text/csv; charset=utf-8',
  'xml': 'application/xml; charset=utf-8',
  'svg': 'image/svg+xml',
  'wasm': 'application/wasm',
  'woff': 'font/woff',
  'woff2': 'font/woff2',
  'ttf': 'font/ttf',
  'otf': 'font/otf',
};

String pageContentType(String path) {
  final name = baseName(path).toLowerCase();
  final dot = name.lastIndexOf('.');
  final ext = dot <= 0 ? '' : name.substring(dot + 1);
  return _types[ext] ?? mimeTypeOf(path);
}

/// A local copy of the Host file at an absolute path; throws as
/// [ArtifactFiles.materialize] does.
typedef PageFetch = Future<File> Function(String hostPath);

class PageServer {
  PageServer._(this._server, this._token, this._fetch, this._siteRoot);

  /// [siteRoot]: the Host folder a root path (`/assets/app.js`) is taken from.
  static Future<PageServer> start(PageFetch fetch, {String? siteRoot}) async {
    final random = Random.secure();
    final token = base64Url.encode(List.generate(24, (_) => random.nextInt(256))).replaceAll('=', '');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return PageServer._(server, token, fetch, siteRoot).._listen();
  }

  final HttpServer _server;
  final String _token;
  final PageFetch _fetch;
  final String? _siteRoot;
  final _requests = <Future<void>>{};
  Future<void>? _closing;

  /// The address of the Host file at [hostPath] (absolute).
  Uri urlOf(String hostPath) => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    pathSegments: [_token, ...hostPath.split('/').where((s) => s.isNotEmpty)],
  );

  /// The Host path [url] stands for; null when it isn't one of this page's.
  String? hostPathOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'http' || uri.host != '127.0.0.1' || uri.port != _server.port) return null;
    return _pathOf(uri.pathSegments);
  }

  bool owns(String url) => hostPathOf(url) != null;

  String? _pathOf(List<String> segments) {
    if (segments.isEmpty || segments.first != _token || segments.length < 2) return null;
    final rest = segments.sublist(1);
    if (!_plain(rest)) return null;
    return '/${rest.join('/')}';
  }

  /// Dot segments are resolved by the page before it asks; one that arrives
  /// anyway must not climb.
  static bool _plain(List<String> segments) =>
      !segments.any((s) => s.isEmpty || s == '.' || s == '..' || s.contains('\\') || s.contains('\u0000'));

  /// A link to a root path on this server ([url] without the token), as the
  /// page's own address for it; null for anything else.
  Uri? rebase(String url) {
    final uri = Uri.tryParse(url);
    final root = _siteRoot;
    if (root == null || uri == null || uri.scheme != 'http' || uri.host != '127.0.0.1' || uri.port != _server.port) {
      return null;
    }
    final path = _rootPath(uri.pathSegments, root);
    if (path == null) return null;
    return urlOf(path).replace(query: uri.hasQuery ? uri.query : null, fragment: uri.hasFragment ? uri.fragment : null);
  }

  /// [segments] under [root], unless they already are a token path.
  String? _rootPath(List<String> segments, String root) {
    if (segments.isEmpty || segments.first == _token || !_plain(segments)) return null;
    final base = root.endsWith('/') ? root.substring(0, root.length - 1) : root;
    return '$base/${segments.join('/')}';
  }

  /// What [request] asks for: a token path, or a root path asked by one of
  /// this page's own documents.
  String? _requested(HttpRequest request) {
    final segments = request.uri.pathSegments;
    if (_pathOf(segments) case final path?) return path;
    final root = _siteRoot;
    final referer = request.headers.value(HttpHeaders.refererHeader);
    if (root == null || referer == null || !owns(referer)) return null;
    return _rootPath(segments, root);
  }

  Future<void> close() => _closing ??= () async {
    await _server.close(force: true);
    await Future.wait(List.of(_requests));
  }();

  void _listen() {
    _server.listen((request) {
      final handling = _handle(request).catchError((Object _) {});
      _requests.add(handling);
      unawaited(handling.whenComplete(() => _requests.remove(handling)));
    });
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('X-Content-Type-Options', 'nosniff');
    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      return response.close();
    }
    final path = _requested(request);
    if (path == null) {
      response.statusCode = HttpStatus.notFound;
      return response.close();
    }
    final File file;
    try {
      file = await _fetch(path);
    } catch (error) {
      final code = switch (error) {
        DshRemoteException(:final code) || ArtifactError(:final code) => code,
        _ => '',
      };
      response.statusCode = switch (code) {
        'workspace-file/not-found' || 'missing' || 'workspace-file/not-regular-file' => HttpStatus.notFound,
        'workspace-file/too-large' => HttpStatus.requestEntityTooLarge,
        _ => HttpStatus.badGateway,
      };
      return response.close();
    }
    final length = await file.length();
    response.headers
      ..contentType = ContentType.parse(pageContentType(path))
      ..set(HttpHeaders.acceptRangesHeader, 'bytes');
    // A <video> or <audio> in the page seeks by range.
    final range = parseByteRange(request.headers.value(HttpHeaders.rangeHeader), length);
    var start = 0;
    var end = length;
    if (range != null) {
      if (range.start >= length) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
        return response.close();
      }
      (start, end) = (range.start, range.end);
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-${end - 1}/$length');
    }
    response.contentLength = end - start;
    if (request.method == 'HEAD') return response.close();
    await response.addStream(file.openRead(start, end));
    await response.close();
  }
}

/// One `bytes=` range of a [length]-byte file as [start, end); null for none
/// or one this doesn't take (several ranges): the whole file is sent then.
({int start, int end})? parseByteRange(String? header, int length) {
  if (header == null) return null;
  final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(header.trim());
  if (match == null) return null;
  final first = match.group(1)!;
  final last = match.group(2)!;
  if (first.isEmpty && last.isEmpty) return null;
  if (first.isEmpty) {
    // The last N bytes.
    final n = int.tryParse(last);
    if (n == null || n == 0) return null;
    return (start: max(0, length - n), end: length);
  }
  final start = int.tryParse(first);
  if (start == null) return null;
  final stop = last.isEmpty ? null : int.tryParse(last);
  if (last.isNotEmpty && (stop == null || stop < start)) return null;
  return (start: start, end: stop == null ? length : min(length, stop + 1));
}
