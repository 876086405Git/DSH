// The page server behind web previews: only its own token answers, paths
// are the Host's, nothing climbs out with dot segments, ranges for media.

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/state/artifact_files.dart' show ArtifactError;
import 'package:dsh_app/ui/chat/preview/page_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late PageServer server;
  late List<String> asked;
  final client = HttpClient();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('page-server');
    asked = [];
    server = await PageServer.start((path) async {
      asked.add(path);
      final file = File('${dir.path}/${path.split('/').last}');
      if (!file.existsSync()) throw const ArtifactError('missing');
      return file;
    });
  });

  tearDown(() async {
    await server.close();
    await dir.delete(recursive: true);
  });

  tearDownAll(() => client.close(force: true));

  Future<(int, String, HttpHeaders)> get(Uri url, {String? range}) async {
    final request = await client.getUrl(url);
    if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    return (response.statusCode, body, response.headers);
  }

  test('serves the Host file a page path names, with its type', () async {
    File('${dir.path}/app.css').writeAsStringSync('body{color:red}');
    final url = server.urlOf('/home/me/site/assets/app.css');
    expect(url.path, endsWith('/home/me/site/assets/app.css'));
    expect(server.hostPathOf(url.toString()), '/home/me/site/assets/app.css');
    final (status, body, headers) = await get(url);
    expect(status, 200);
    expect(body, 'body{color:red}');
    expect(headers.contentType?.mimeType, 'text/css');
    expect(asked, ['/home/me/site/assets/app.css']);
  });

  test('names with spaces and CJK survive the round trip', () async {
    File('${dir.path}/图 1.svg').writeAsStringSync('<svg/>');
    final url = server.urlOf('/home/me/出图/图 1.svg');
    final (status, _, headers) = await get(url);
    expect(status, 200);
    expect(headers.contentType?.mimeType, 'image/svg+xml');
    expect(asked, ['/home/me/出图/图 1.svg']);
  });

  test('anything without the token, or climbing, is not found', () async {
    File('${dir.path}/secret.txt').writeAsStringSync('no');
    final page = server.urlOf('/home/me/site/index.html');
    final other = page.replace(pathSegments: ['wrong-token', 'home', 'me', 'secret.txt']);
    expect((await get(other)).$1, 404);
    expect(server.owns(other.toString()), isFalse);
    // Resolved or not, dot segments never get past the token.
    final climbing = Uri.parse('${page.origin}/${page.pathSegments.first}/%2E%2E/home/me/secret.txt');
    expect((await get(climbing)).$1, 404);
    expect(asked, isEmpty);
  });

  test('a missing file is 404; a media range is 206', () async {
    expect((await get(server.urlOf('/home/me/gone.js'))).$1, 404);
    File('${dir.path}/clip.txt').writeAsStringSync('0123456789');
    final (status, body, headers) = await get(server.urlOf('/home/me/clip.txt'), range: 'bytes=2-5');
    expect(status, 206);
    expect(body, '2345');
    expect(headers.value(HttpHeaders.contentRangeHeader), 'bytes 2-5/10');
  });

  test('a built site’s root paths come from the opened page’s folder, for its own documents only', () async {
    await server.close();
    asked.clear();
    server = await PageServer.start((path) async {
      asked.add(path);
      return File('${dir.path}/${path.split('/').last}');
    }, siteRoot: '/home/me/site/dist');
    File('${dir.path}/app.js').writeAsStringSync('console.log(1)');
    final page = server.urlOf('/home/me/site/dist/index.html');
    final asset = Uri.parse('${page.origin}/assets/app.js');
    // Without the page as its referrer: nobody's.
    expect((await get(asset)).$1, 404);
    final request = await client.getUrl(asset)
      ..followRedirects = false;
    request.headers.set(HttpHeaders.refererHeader, page.toString());
    final response = await request.close();
    await response.drain<void>();
    // Sent on to its token address, so what that file asks for in turn
    // (a chunk, a font) carries the token too.
    expect(response.statusCode, 302);
    final to = response.headers.value(HttpHeaders.locationHeader)!;
    expect(server.hostPathOf(to), '/home/me/site/dist/assets/app.js');
    expect(asked, isEmpty);
    expect((await get(Uri.parse(to))).$1, 200);
    expect(asked, ['/home/me/site/dist/assets/app.js']);
    // A link to /about.html?x=1 is that page at its address here.
    final about = server.rebase('${page.origin}/about.html?x=1');
    expect(server.hostPathOf(about.toString()), '/home/me/site/dist/about.html');
    expect(about!.query, 'x=1');
    expect(server.rebase(page.toString()), isNull);
    expect(server.rebase('https://example.com/about.html'), isNull);
  });

  test('a folder is its index.html', () async {
    await server.close();
    server = await PageServer.start((path) async => throw const ArtifactError('missing'), siteRoot: '/home/me/site');
    final page = server.urlOf('/home/me/site/index.html');
    final token = page.pathSegments.first;
    expect(server.hostPathOf('${page.origin}/$token/home/me/site/docs/'), '/home/me/site/docs/index.html');
    // The site's home link (/).
    expect(server.hostPathOf(server.rebase('${page.origin}/').toString()), '/home/me/site/index.html');
  });

  test('byte ranges', () {
    expect(parseByteRange(null, 10), isNull);
    expect(parseByteRange('bytes=0-', 10), (start: 0, end: 10));
    expect(parseByteRange('bytes=4-99', 10), (start: 4, end: 10));
    expect(parseByteRange('bytes=-3', 10), (start: 7, end: 10));
    expect(parseByteRange('bytes=5-2', 10), isNull);
    expect(parseByteRange('bytes=0-1,4-5', 10), isNull);
  });

  test('content types', () {
    expect(pageContentType('/a/b.mjs'), startsWith('text/javascript'));
    expect(pageContentType('/a/b.wasm'), 'application/wasm');
    expect(pageContentType('/a/INDEX.HTM'), startsWith('text/html'));
    expect(pageContentType('/a/b.png'), 'image/png');
  });
}
