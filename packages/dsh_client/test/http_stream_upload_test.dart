import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/src/connection.dart';
import 'package:dsh_client/src/errors.dart';
import 'package:test/test.dart';

Future<HttpServer> serve(Future<void> Function(HttpRequest) handle) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    try {
      await handle(request);
    } on HttpException {
      // The client deliberately retires uploads in cancellation cases.
    } on SocketException {
      // Socket closure is the cancellation observed by this real server.
    }
  });
  addTearDown(() => server.close(force: true));
  return server;
}

DshConnection connection(HttpServer server, {HttpClient? http}) {
  final result = DshConnection(
    Uri.parse('http://127.0.0.1:${server.port}/mount'),
    httpClient: http,
    hostHeader: '127.0.0.1:3080',
    cookie: const DshCookie(name: 'dsh-auth-test', value: 'synthetic', authority: '127.0.0.1:3080'),
  );
  addTearDown(() => result.close(force: true));
  return result;
}

void main() {
  test('known-length upload streams bytes with the same mount, Host, cookie and client', () async {
    final chunks = <List<int>>[];
    final received = Completer<void>();
    final finish = Completer<void>();
    final server = await serve((request) async {
      expect(request.method, 'POST');
      expect(request.uri.path, '/mount/archive');
      expect(request.uri.queryParameters, {'workspaceId': 'space/a & 中'});
      expect(request.headers.value('host'), '127.0.0.1:3080');
      expect(request.headers.value('cookie'), 'dsh-auth-test=synthetic');
      expect(request.headers.value('origin'), isNull);
      expect(request.headers.contentType?.mimeType, 'application/octet-stream');
      expect(request.contentLength, 6);
      await for (final bytes in request) {
        chunks.add(bytes);
      }
      received.complete();
      request.response.bufferOutput = false;
      request.response.headers.contentType = ContentType('application', 'x-ndjson');
      request.response.write('first\n');
      await request.response.flush();
      await finish.future;
      request.response.write('last\n');
      await request.response.close();
    });
    final http = HttpClient();
    addTearDown(() => http.close(force: true));
    final client = connection(server, http: http);
    var cancelled = false;
    final source = StreamController<List<int>>(
      onCancel: () {
        cancelled = true;
      },
    );
    addTearDown(source.close);
    final pending = client.postStream(
      '/archive',
      source.stream,
      length: 6,
      abort: DshHttpAbort(),
      query: {'workspaceId': 'space/a & 中'},
    );
    source.add([0, 1]);
    source.add([2, 3, 4, 5]);
    final response = await pending;
    await received.future;
    expect(chunks.expand((chunk) => chunk), [0, 1, 2, 3, 4, 5]);
    expect(cancelled, isTrue, reason: 'declared bytes suffice; a source need not close first');
    final body = StreamIterator<String>(response.body.cast<List<int>>().transform(utf8.decoder));
    expect(await body.moveNext(), isTrue);
    expect(body.current, 'first\n');
    finish.complete();
    expect(await body.moveNext(), isTrue);
    expect(body.current, 'last\n');
    expect(await body.moveNext(), isFalse);
    await body.cancel();
  });

  for (final data in [
    [1],
    [1, 2, 3],
  ]) {
    test('declared length mismatch retires the source (${data.length} for 2)', () async {
      final server = await serve((request) async {
        await request.drain<void>();
        await request.response.close();
      });
      final client = connection(server);
      await expectLater(
        client.postStream('/archive', Stream.value(data), length: 2, abort: DshHttpAbort()),
        throwsA(isA<DshProtocolException>()),
      );
    });
  }

  for (final closeConnection in [false, true]) {
    test('${closeConnection ? 'connection close' : 'owner abort'} cancels a stalled source', () async {
      final entered = Completer<void>();
      final server = await serve((request) async {
        if (request.uri.path.endsWith('/barrier')) {
          request.response.write('still usable');
          await request.response.close();
          return;
        }
        await for (final _ in request) {
          if (!entered.isCompleted) entered.complete();
        }
        await request.response.close();
      });
      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      final client = connection(server, http: http);
      var cancelled = false;
      final source = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
        },
      );
      addTearDown(source.close);
      final abort = DshHttpAbort();
      final pending = client.postStream('/archive', source.stream, length: 1000, abort: abort);
      final refused = expectLater(pending, throwsA(isA<DshClosedException>()));
      source.add([1, 2, 3]);
      await entered.future;
      if (closeConnection) {
        client.close();
      } else {
        abort.abort();
      }
      await refused;
      expect(cancelled, isTrue);
      if (!closeConnection) expect((await client.get('/barrier')).text, 'still usable');
    });
  }

  test('an HTTP 400 response is kept and the known-length source is cancelled', () async {
    final server = await serve((request) async {
      // Refuse from headers without first draining the upload.
      request.response.statusCode = 400;
      request.response.write('workspaceId is required');
      await request.response.close();
    });
    final client = connection(server);
    var cancelled = false;
    final source = StreamController<List<int>>(
      onCancel: () {
        cancelled = true;
      },
    );
    addTearDown(source.close);
    final pending = client.postStream('/archive', source.stream, length: 1, abort: DshHttpAbort());
    source.add([42]);
    final response = await pending;
    expect(response.statusCode, 400);
    expect(await response.body.cast<List<int>>().transform(utf8.decoder).join(), 'workspaceId is required');
    expect(cancelled, isTrue);
  });

  test('abort while queued cannot send a late upload or consume its source', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final paths = <String>[];
    final server = await serve((request) async {
      paths.add(request.uri.path);
      if (request.uri.path == '/occupied') {
        entered.complete();
        await release.future;
      }
      request.response.write('ok');
      await request.response.close();
    });
    final http = HttpClient()..maxConnectionsPerHost = 1;
    addTearDown(() => http.close(force: true));
    final client = connection(server, http: http);
    final uri = Uri.parse('http://127.0.0.1:${server.port}/occupied');
    final first = await http.getUrl(uri);
    final drained = first.close().then((response) => response.drain<void>());
    await entered.future;
    var listened = false;
    final source = StreamController<List<int>>(
      onListen: () {
        listened = true;
      },
    );
    final abort = DshHttpAbort();
    final pending = client.postStream('/archive', source.stream, length: 1, abort: abort);
    final refused = expectLater(pending, throwsA(isA<DshClosedException>()));
    abort.abort();
    await refused;
    release.complete();
    await drained;
    expect((await client.get('/barrier')).statusCode, 200);
    expect(paths, ['/occupied', '/mount/barrier']);
    expect(listened, isFalse);
    unawaited(source.close());
  });

  test('active upload outlives the header budget without losing its response', () async {
    final received = <int>[];
    final server = await serve((request) async {
      await for (final chunk in request) {
        received.addAll(chunk);
      }
      request.response.write('complete');
      await request.response.close();
    });
    final client = connection(server);
    Stream<List<int>> bytes() async* {
      for (var value = 0; value < 5; value++) {
        await Future<void>.delayed(const Duration(milliseconds: 80));
        yield [value];
      }
    }
    final response = await client.postStream(
      '/archive',
      bytes(),
      length: 5,
      abort: DshHttpAbort(),
      headerTimeout: const Duration(milliseconds: 150),
      uploadIdleTimeout: const Duration(seconds: 1),
    );
    expect(received, [0, 1, 2, 3, 4]);
    expect(response.statusCode, 200);
    expect(await response.body.cast<List<int>>().transform(utf8.decoder).join(), 'complete');
  });

  for (final firstChunk in [false, true]) {
    test('upload idle budget cancels a source ${firstChunk ? 'after progress' : 'before its first byte'}', () async {
      final entered = Completer<void>();
      final server = await serve((request) async {
        await for (final _ in request) {
          if (!entered.isCompleted) entered.complete();
        }
        await request.response.close();
      });
      final client = connection(server);
      var cancelled = false;
      final source = StreamController<List<int>>(onCancel: () { cancelled = true; });
      addTearDown(source.close);
      final pending = client.postStream(
        '/archive',
        source.stream,
        length: 2,
        abort: DshHttpAbort(),
        headerTimeout: const Duration(seconds: 2),
        uploadIdleTimeout: const Duration(milliseconds: 150),
      );
      final failed = expectLater(pending, throwsA(isA<DshTransportException>().having(
        (error) => error.toString(), 'stage', contains('upload stalled'))));
      if (firstChunk) {
        source.add([1]);
        await entered.future;
      }
      await failed;
      expect(cancelled, isTrue);
    });
  }

  test('response header budget starts after the last uploaded byte', () async {
    final received = Completer<void>();
    final release = Completer<void>();
    final server = await serve((request) async {
      await request.drain<void>();
      received.complete();
      await release.future;
      await request.response.close();
    });
    addTearDown(() { if (!release.isCompleted) release.complete(); });
    final client = connection(server);
    final pending = client.postStream(
      '/archive',
      Stream.value([1]),
      length: 1,
      abort: DshHttpAbort(),
      headerTimeout: const Duration(milliseconds: 150),
      uploadIdleTimeout: const Duration(seconds: 2),
    );
    final failed = expectLater(pending, throwsA(isA<DshTransportException>().having(
      (error) => error.toString(), 'stage', contains('headers timed out'))));
    await received.future;
    await failed;
    release.complete();
  });
}
