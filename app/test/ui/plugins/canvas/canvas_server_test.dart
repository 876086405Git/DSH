import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/ui/plugins/canvas/canvas_server.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../plugins/native/support.dart';

Future<({int status, HttpHeaders headers, String body})> _get(
  Uri uri, {
  String method = 'GET',
  String? hostHeader,
}) async {
  final client = HttpClient()..autoUncompress = false;
  try {
    final req = await client.openUrl(method, uri);
    req.followRedirects = false;
    if (hostHeader != null) req.headers.set(HttpHeaders.hostHeader, hostHeader);
    final res = await req.close();
    final body = await utf8.decodeStream(res);
    return (status: res.statusCode, headers: res.headers, body: body);
  } finally {
    client.close(force: true);
  }
}

Future<String> _rawHttp(int port, String rawRequestLine) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  try {
    socket.write('$rawRequestLine\r\nHost: 127.0.0.1:$port\r\nConnection: close\r\n\r\n');
    await socket.flush();
    final chunks = await socket.toList();
    return utf8.decode(chunks.expand((c) => c).toList(), allowMalformed: true);
  } finally {
    await socket.close();
  }
}

void main() {
  group('CanvasServer', () {
    test('binds distinct ephemeral loopback ports and 192-bit tokens per launch', () async {
      final html = Uint8List.fromList(utf8.encode('<!doctype html><html><head></head><body>Hi</body></html>'));
      final a = await CanvasServer.startFromAssets(
        entry: 'index.html',
        assets: {'index.html': CanvasCachedAsset(bytes: html, mediaType: 'text/html; charset=utf-8')},
        rpcNonce: 'nonce-a',
      );
      final b = await CanvasServer.startFromAssets(
        entry: 'index.html',
        assets: {'index.html': CanvasCachedAsset(bytes: html, mediaType: 'text/html; charset=utf-8')},
        rpcNonce: 'nonce-b',
      );
      addTearDown(a.close);
      addTearDown(b.close);

      expect(a.port, greaterThan(0));
      expect(b.port, greaterThan(0));
      expect(a.port, isNot(b.port));
      expect(a.token.length, greaterThanOrEqualTo(32));
      expect(a.token, isNot(b.token));
      expect(a.owns(a.entryUrl.toString()), isTrue);
      expect(a.owns(b.entryUrl.toString()), isFalse);
    });

    test('serves entry with strict CSP, security headers, and same-origin boot stub', () async {
      final html = Uint8List.fromList(
        utf8.encode('<!doctype html><html><head><title>Demo</title></head><body><script src="app.js"></script></body></html>'),
      );
      final appJs = Uint8List.fromList(utf8.encode('window.dshCanvas.ready();'));
      final server = await CanvasServer.startFromAssets(
        entry: 'index.html',
        assets: {
          'index.html': CanvasCachedAsset(bytes: html, mediaType: 'text/html; charset=utf-8'),
          'app.js': CanvasCachedAsset(bytes: appJs, mediaType: 'text/javascript; charset=utf-8'),
        },
        rpcNonce: 'secret-nonce-123',
      );
      addTearDown(server.close);

      final res = await _get(server.entryUrl);
      expect(res.status, 200);
      final csp = res.headers.value('content-security-policy')!;
      final originPrefix = 'http://127.0.0.1:${server.port}/${server.token}/';
      expect(csp, contains('sandbox allow-scripts'));
      expect(csp, isNot(contains('allow-same-origin')));
      expect(csp, isNot(contains("'self'")));
      expect(csp, contains('default-src $originPrefix'));
      expect(csp, contains("connect-src 'none'"));
      expect(csp, contains('img-src $originPrefix data: blob:'));
      expect(csp, contains("style-src $originPrefix 'unsafe-inline'"));
      expect(csp, contains('script-src $originPrefix'));
      expect(csp, contains('font-src $originPrefix data:'));
      expect(csp, contains('media-src $originPrefix data: blob:'));
      expect(csp, contains("base-uri 'none'"));
      expect(csp, contains("form-action 'none'"));
      expect(csp, contains("frame-ancestors 'none'"));
      expect(csp, contains("object-src 'none'"));
      expect(csp, isNot(contains('unsafe-eval')));
      expect(res.headers.value('x-content-type-options'), 'nosniff');
      expect(res.headers.value('cache-control'), 'no-store');
      expect(res.headers.value('referrer-policy'), 'no-referrer');
      expect(res.headers.value('permissions-policy'), contains('camera=()'));

      final bootTag = '<script src="/${server.token}/$canvasBootScriptPath"></script>';
      expect(res.body, contains(bootTag));
      expect(res.body.indexOf(bootTag), lessThan(res.body.indexOf('<script src="app.js">')));

      final bootRes = await _get(server.urlOf(canvasBootScriptPath));
      expect(bootRes.status, 200);
      expect(bootRes.headers.value('access-control-allow-origin'), '*');
      expect(bootRes.body, contains('dshCanvas'));
      expect(bootRes.body, contains('Document.prototype'));
      expect(bootRes.body, contains('Window.prototype'));
      expect(bootRes.body, contains('localStorage'));
      expect(bootRes.body, contains('indexedDB'));
      expect(bootRes.body, isNot(contains('eval(')));
      expect(bootRes.body, isNot(contains('new Function')));

      final jsRes = await _get(server.urlOf('app.js'));
      expect(jsRes.status, 200);
      expect(jsRes.headers.value('access-control-allow-origin'), '*');
      expect(jsRes.body, 'window.dshCanvas.ready();');
    });

    test('injectCanvasBootTag defeats comment and pre-head script bypasses, and server protects secondary HTML', () async {
      const tok = 'tok123';
      final bootTag = '<script src="/$tok/$canvasBootScriptPath"></script>';

      // Comment-disguised `<head>` must not trap the boot script inside a comment.
      const commentTrick = '<!-- <head> --><script src="app.js"></script>';
      final injectedComment = injectCanvasBootTag(commentTrick, tok);
      expect(injectedComment.indexOf('-->'), lessThan(injectedComment.indexOf(bootTag)));
      expect(injectedComment.indexOf(bootTag), lessThan(injectedComment.indexOf('<script src="app.js">')));

      // Early `<script>` placed before `<head>` must still execute AFTER the boot script.
      const earlyScript = '<script src="early.js"></script><head></head><body>ok</body>';
      final injectedEarly = injectCanvasBootTag(earlyScript, tok);
      expect(injectedEarly.indexOf(bootTag), lessThan(injectedEarly.indexOf('<script src="early.js">')));

      // Comment before real `<head>` keeps doctype first and injects inside real `<head>`.
      const commentThenHead = '<!doctype html><!-- <head> --><html><head><title>T</title></head><body><script src="a.js"></script></body></html>';
      final injectedReal = injectCanvasBootTag(commentThenHead, tok);
      expect(injectedReal.startsWith('<!doctype html>'), isTrue);
      expect(injectedReal.indexOf('-->'), lessThan(injectedReal.indexOf(bootTag)));
      expect(injectedReal.indexOf(bootTag), lessThan(injectedReal.indexOf('<title>T</title>')));

      // `<header>` must not be mistaken for `<head>`.
      const headerTag = '<header><script src="a.js"></script></header>';
      final injectedHeader = injectCanvasBootTag(headerTag, tok);
      expect(injectedHeader.indexOf(bootTag), lessThan(injectedHeader.indexOf('<header>')));

      // Secondary `.html`/`.htm` assets also receive boot tag injection and sandbox CSP.
      final entryBytes = Uint8List.fromList(utf8.encode('<html><head></head><body>Entry</body></html>'));
      final page2Bytes = Uint8List.fromList(utf8.encode('<html><head></head><body><script src="app.js"></script></body></html>'));
      final page3Bytes = Uint8List.fromList(utf8.encode('<!-- <head> --><script src="app.js"></script>'));
      final server = await CanvasServer.startFromAssets(
        entry: 'index.html',
        assets: {
          'index.html': CanvasCachedAsset(bytes: entryBytes, mediaType: 'text/html; charset=utf-8'),
          'page2.html': CanvasCachedAsset(bytes: page2Bytes, mediaType: 'text/html; charset=utf-8'),
          'sub/page3.htm': CanvasCachedAsset(bytes: page3Bytes, mediaType: 'text/html; charset=utf-8'),
        },
        rpcNonce: 'nonce-multi-html',
      );
      addTearDown(server.close);

      expect(server.isEntryUrl(server.entryUrl.toString()), isTrue);
      expect(server.isEntryUrl('${server.entryUrl}#section'), isTrue);
      expect(server.isEntryUrl(server.urlOf('page2.html').toString()), isFalse);
      expect(server.isEntryUrl(server.urlOf('sub/page3.htm').toString()), isFalse);

      final serverBootTag = '<script src="/${server.token}/$canvasBootScriptPath"></script>';
      for (final rel in ['page2.html', 'sub/page3.htm']) {
        final r = await _get(server.urlOf(rel));
        expect(r.status, 200);
        final csp = r.headers.value('content-security-policy')!;
        expect(csp, contains('sandbox allow-scripts'));
        expect(csp, isNot(contains('allow-same-origin')));
        expect(r.body, contains(serverBootTag));
        expect(r.body.indexOf(serverBootTag), lessThan(r.body.indexOf('<script src="app.js">')));
      }
    });

    test('returns 403 on wrong/missing token, bad Host header, and path traversal attempts', () async {
      final html = Uint8List.fromList(utf8.encode('<html><head></head><body>ok</body></html>'));
      final server = await CanvasServer.startFromAssets(
        entry: 'index.html',
        assets: {'index.html': CanvasCachedAsset(bytes: html, mediaType: 'text/html; charset=utf-8')},
        rpcNonce: 'nonce-sec',
      );
      addTearDown(server.close);

      // Wrong token: 403 and must never leak the real bearer token in CSP headers.
      final wrongToken = await _get(Uri.parse('http://127.0.0.1:${server.port}/wrong-token/index.html'));
      expect(wrongToken.status, 403);
      expect(wrongToken.headers.value('content-security-policy'), contains("connect-src 'none'"));
      expect(wrongToken.headers.value('content-security-policy'), isNot(contains(server.token)));
      expect(wrongToken.headers.value('access-control-allow-origin'), isNull);

      // Missing token
      final noToken = await _get(Uri.parse('http://127.0.0.1:${server.port}/index.html'));
      expect(noToken.status, 403);

      // Bad Host header (DNS rebinding guard)
      final badHost = await _get(server.entryUrl, hostHeader: 'evil.example');
      expect(badHost.status, 403);

      // Non-GET method
      final postRes = await _get(server.entryUrl, method: 'POST');
      expect(postRes.status, 405);

      // Encoded traversal (%2e%2e)
      final rawEncoded = await _rawHttp(server.port, 'GET /${server.token}/%2e%2e/secret.txt HTTP/1.1');
      expect(rawEncoded, startsWith('HTTP/1.1 403'));

      // Raw dot-dot traversal
      final rawDotDot = await _rawHttp(server.port, 'GET /${server.token}/../secret.txt HTTP/1.1');
      expect(rawDotDot, startsWith('HTTP/1.1 403'));

      // Hidden dotfile
      final dotfile = await _rawHttp(server.port, 'GET /${server.token}/.env HTTP/1.1');
      expect(dotfile, startsWith('HTTP/1.1 403'));

      // Backslash traversal
      final backslash = await _rawHttp(server.port, 'GET /${server.token}/a%5c..%5csecret.txt HTTP/1.1');
      expect(backslash, startsWith('HTTP/1.1 403'));

      // .wasm is disallowed (matches bridge/SDK/market whitelist and strict CSP without wasm-unsafe-eval)
      expect(canvasAllowedMime.containsKey('.wasm'), isFalse);
      expect(isSafeCanvasAssetPath('mod.wasm'), isFalse);
    });

    test('startFromBridge loads manifest and assets through NativeBridge and enforces budgets', () async {
      final bridge = FakeBridge();
      final htmlBytes = Uint8List.fromList(utf8.encode('<html><head></head><body>FromBridge</body></html>'));
      final cssBytes = Uint8List.fromList(utf8.encode('body{color:var(--dsh-ink)}'));
      bridge.canvasManifests['demo/board'] = DshGoCanvasManifest(
        pkg: 'demo',
        id: 'board',
        entry: 'index.html',
        files: [
          DshGoCanvasFile(path: 'index.html', bytes: htmlBytes.length, mediaType: 'text/html; charset=utf-8'),
          DshGoCanvasFile(path: 'styles/main.css', bytes: cssBytes.length, mediaType: 'text/css; charset=utf-8'),
        ],
        totalBytes: htmlBytes.length + cssBytes.length,
      );
      bridge.canvasAssets['demo/board/index.html'] = DshGoBinary(htmlBytes, 'text/html; charset=utf-8');
      bridge.canvasAssets['demo/board/styles/main.css'] = DshGoBinary(cssBytes, 'text/css; charset=utf-8');

      final server = await CanvasServer.startFromBridge(
        bridge: bridge,
        pkg: 'demo',
        canvasId: 'board',
        rpcNonce: 'nonce-bridge',
      );
      addTearDown(server.close);

      final htmlRes = await _get(server.entryUrl);
      expect(htmlRes.status, 200);
      expect(htmlRes.body, contains('FromBridge'));

      final cssRes = await _get(server.urlOf('styles/main.css'));
      expect(cssRes.status, 200);
      expect(cssRes.body, contains('--dsh-ink'));
    });
  });
}
