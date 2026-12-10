import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Forwards requests unchanged and observes the first real response as the app reads it.
class _ObservedClient extends http.BaseClient {
  final _io = IOClient(HttpClient()..findProxy = (_) => 'DIRECT');
  final firstChunk = Completer<void>();
  final firstEnd = Completer<void>();
  bool afterTimeout = false;
  int lateBytes = 0;
  int requests = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final first = ++requests == 1;
    final response = await _io.send(request);
    if (!first) return response;
    return http.StreamedResponse(
      _observe(response.stream),
      response.statusCode,
      headers: response.headers,
      contentLength: response.contentLength,
      request: response.request,
    );
  }

  Stream<List<int>> _observe(Stream<List<int>> source) async* {
    try {
      await for (final bytes in source) {
        if (!firstChunk.isCompleted) firstChunk.complete();
        if (afterTimeout) lateBytes += bytes.length;
        yield bytes;
      }
    } finally {
      firstEnd.complete();
    }
  }

  @override
  void close() => _io.close();
}

void main() {
  test('timing out a pulse releases its body reader and leaves the shared client usable', () async {
    const watchdog = Duration(seconds: 5);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final incoming = StreamIterator<HttpRequest>(server);
    final transport = _ObservedClient();
    final api = SocialClient(origin: Uri.http('127.0.0.1:${server.port}', ''), httpClient: transport);
    // Attach an error handler as soon as each request starts.
    Future<Object> pulse() => api.pulse().then<Object>((value) => value, onError: (Object error) => error);
    Future<HttpResponse> nextResponse() async {
      expect(await incoming.moveNext().timeout(watchdog), isTrue);
      final request = incoming.current;
      expect((request.method, request.uri.path), ('GET', '/api/ocean/v1/pulse'));
      return request.response..bufferOutput = false;
    }

    try {
      final first = pulse();
      final stalled = await nextResponse();
      stalled.done.ignore();
      final tail = utf8.encode('"today":4,"at":5}');
      stalled.add(utf8.encode('{"online":3,'));
      await stalled.flush();
      await transport.firstChunk.future.timeout(watchdog);
      final failure = await first.timeout(const Duration(seconds: 20));
      expect(
        failure,
        isA<SocialClientException>().having((e) => (e.failure, e.code), 'failure', (SocialFailure.offline, 'timeout')),
      );
      transport.afterTimeout = true;

      final second = pulse();
      final healthy = await nextResponse();
      healthy.write('{"online":7,"today":8,"at":9}');
      await healthy.close();
      final result = await second.timeout(watchdog);
      expect(result, isA<OceanPulse>().having((count) => (count.online, count.today), 'counts', (7, 8)));

      final endedBeforeTail = transport.firstEnd.isCompleted;
      try {
        stalled.add(tail);
        await stalled.close();
      } on IOException {
        // A cancelled reader may have disconnected before the server writes the tail.
      }
      await transport.firstEnd.future.timeout(watchdog);
      expect(transport.requests, 2);
      expect((transport.lateBytes, endedBeforeTail), (0, true));
    } finally {
      transport.close();
      try {
        await server.close(force: true);
      } finally {
        await incoming.cancel();
      }
    }
  }, timeout: const Timeout(Duration(seconds: 40)));
}
