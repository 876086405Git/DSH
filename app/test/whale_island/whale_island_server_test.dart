import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/whale_island/whale_island_server.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestAssets extends CachingAssetBundle {
  _TestAssets({this.html = '<!doctype html><html><body>whale-island</body></html>'});

  final String? html;

  @override
  Future<ByteData> load(String key) async {
    if (key == whaleIslandAssetPath && html != null) {
      return ByteData.sublistView(utf8.encode(html!));
    }
    throw FlutterError('missing $key');
  }
}

class _DelayedAssets extends _TestAssets {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<ByteData> load(String key) async {
    if (!entered.isCompleted) entered.complete();
    await release.future;
    return super.load(key);
  }
}

void main() {
  late WhaleIslandServer server;
  late HttpClient client;

  Future<(int, String, HttpHeaders)> fetch(Uri uri, {String method = 'GET'}) async {
    final req = await client.openUrl(method, uri);
    final res = await req.close();
    return (res.statusCode, await utf8.decodeStream(res), res.headers);
  }

  setUp(() async {
    server = await WhaleIslandServer.start(_TestAssets());
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await server.close();
  });

  test('serves assets/whale_island/index.html only on loopback with valid token', () async {
    final page = server.pageUrl();
    expect(page.host, '127.0.0.1');
    expect(server.ownsUrl(page.toString()), isTrue);
    expect(server.ownsUrl('https://example.com/'), isFalse);
    expect(server.ownsUrl('http://127.0.0.1:${page.port}/wrong/index.html'), isFalse);

    final (status, body, headers) = await fetch(page);
    expect(status, 200);
    expect(body, contains('whale-island'));
    expect(headers.contentType?.mimeType, 'text/html');
    expect(headers.value('x-content-type-options'), 'nosniff');
    expect(headers.value(HttpHeaders.cacheControlHeader), 'no-store');

    final (headStatus, headBody, _) = await fetch(page, method: 'HEAD');
    expect(headStatus, 200);
    expect(headBody, isEmpty);
  });

  test('rejects bad token, unknown path, traversal, and write methods with 404', () async {
    final page = server.pageUrl();
    final token = page.pathSegments.first;
    for (final raw in [
      'http://127.0.0.1:${page.port}/',
      'http://127.0.0.1:${page.port}/index.html',
      'http://127.0.0.1:${page.port}/wrong/index.html',
      'http://127.0.0.1:${page.port}/$token/other.js',
      'http://127.0.0.1:${page.port}/$token/%2e%2e/index.html',
    ]) {
      expect((await fetch(Uri.parse(raw))).$1, 404, reason: raw);
    }
    expect((await fetch(page, method: 'POST')).$1, 404);
    expect((await fetch(page, method: 'DELETE')).$1, 404);
  });

  test('missing asset returns 404 cleanly and close awaits in-flight handlers', () async {
    await server.close();
    final missingServer = await WhaleIslandServer.start(_TestAssets(html: null));
    try {
      expect((await fetch(missingServer.pageUrl())).$1, 404);
    } finally {
      await missingServer.close();
    }

    final delayed = _DelayedAssets();
    server = await WhaleIslandServer.start(delayed);
    final req = await client.getUrl(server.pageUrl());
    final pendingRes = req.close().then<void>((_) {}, onError: (Object _) {});
    await delayed.entered.future;
    var closed = false;
    final closing = server.close().then((_) => closed = true);
    await Future<void>.delayed(Duration.zero);
    expect(closed, isFalse);
    delayed.release.complete();
    await closing;
    await pendingRes;
    expect(closed, isTrue);
    await server.close(); // Idempotent.
  });
}
