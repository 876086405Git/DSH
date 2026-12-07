// Serves `assets/whale_island/index.html` to the 3D WebView over a per-launch
// token-gated 127.0.0.1 loopback HTTP server (same paradigm as CompanionServer).
//
// Keeps Android, HarmonyOS, and iOS on one shared WebView protocol with zero
// platform-specific hacks, and closes immediately when the stage sheet leaves.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

const whaleIslandAssetPath = 'assets/whale_island/index.html';

class WhaleIslandServer {
  WhaleIslandServer._(this._server, this._token, this._assets);

  static Future<WhaleIslandServer> start(AssetBundle assets) async {
    final random = Random.secure();
    final token = base64Url.encode(List.generate(24, (_) => random.nextInt(256))).replaceAll('=', '');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return WhaleIslandServer._(server, token, assets).._listen();
  }

  final HttpServer _server;
  final String _token;
  final AssetBundle _assets;
  final _requests = <Future<void>>{};
  bool _closed = false;
  Future<void>? _closing;

  int get port => _server.port;

  Uri pageUrl({Map<String, String> query = const {}}) => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    pathSegments: [_token, 'index.html'],
    queryParameters: query.isEmpty ? null : query,
  );

  bool ownsUrl(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        uri.scheme == 'http' &&
        uri.host == '127.0.0.1' &&
        uri.port == _server.port &&
        uri.pathSegments.length == 2 &&
        _same(uri.pathSegments[0], _token) &&
        uri.pathSegments[1] == 'index.html';
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    await _server.close(force: true);
    await Future.wait(List.of(_requests));
  }

  void _listen() {
    _server.listen((request) {
      late final Future<void> pending;
      pending = _handle(request).catchError((Object _) {
          // The WebView closed mid-response.
        }).whenComplete(() => _requests.remove(pending));
      _requests.add(pending);
    });
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    if (_closed) return response.close();

    final List<String> segments;
    try {
      segments = request.uri.pathSegments;
    } on FormatException {
      return _refuse(response);
    }

    if (request.method != 'GET' && request.method != 'HEAD') return _refuse(response);
    if (segments.length != 2 || !_same(segments[0], _token) || segments[1] != 'index.html') {
      return _refuse(response);
    }

    final ByteData asset;
    try {
      asset = await _assets.load(whaleIslandAssetPath);
    } on Object {
      return _refuse(response);
    }
    if (_closed) return response.close();

    final bytes = Uint8List.sublistView(asset);
    response.headers
      ..set(HttpHeaders.contentTypeHeader, 'text/html; charset=utf-8')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set(HttpHeaders.cacheControlHeader, 'no-store');
    response.contentLength = bytes.length;
    if (request.method == 'GET') response.add(bytes);
    await response.close();
  }

  Future<void> _refuse(HttpResponse response) async {
    response.statusCode = HttpStatus.notFound;
    await response.close();
  }
}

/// Constant-time string comparison for the loopback token.
bool _same(String a, String b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return difference == 0;
}
