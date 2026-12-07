import 'dart:async';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

class _Headers implements HttpHeaders {
  final values = <String, Object>{};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name] = value;
  }

  @override
  List<String>? operator [](String name) => null;

  @override
  ContentType? get contentType => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  @override
  final _Headers headers = _Headers();
  bool aborted = false;
  int added = 0, closed = 0;
  @override
  bool followRedirects = true;
  @override
  int contentLength = 0;
  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    aborted = true;
  }

  @override
  void add(List<int> data) {
    added += data.length;
  }

  @override
  Future<HttpClientResponse> get done => Future.error(const HttpException('test request has no server'));

  @override
  Future<HttpClientResponse> close() {
    closed++;
    return Future.error(const HttpException('test request has no server'));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DelayedClient implements HttpClient {
  final opened = Completer<void>();
  final gate = Completer<HttpClientRequest>();
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    opened.complete();
    return gate.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AcceptedRequest extends _Request {
  final response = Completer<HttpClientResponse>();

  @override
  Future<HttpClientResponse> get done => response.future;

  @override
  Future<HttpClientResponse> close() => response.future;
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, super.stream);

  @override
  final int statusCode;
  @override
  final headers = _Headers();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// The request, its response headers and its body each become ready separately.
class _Exchange {
  final request = _AcceptedRequest();
  final body = StreamController<List<int>>();
  final abort = DshHttpAbort();
  final delivered = <List<int>>[];
  Object? result;

  _Exchange() {
    final transport = _DelayedClient()..gate.complete(request);
    final connection = DshConnection(Uri.parse('http://localhost'), httpClient: transport);
    connection
        .postBytes('/preview', [1], abort: abort, timeout: const Duration(seconds: 1))
        .then<void>(
          (response) {
            result = response;
          },
          onError: (Object error) {
            result = error;
          },
        );
  }

  void headers(int status) {
    request.response.complete(
      _Response(
        status,
        body.stream.map((chunk) {
          delivered.add(chunk);
          return chunk;
        }),
      ),
    );
  }
}

void main() {
  for (final timeout in [false, true]) {
    test('${timeout ? 'timeout' : 'explicit abort'} before openUrl returns cannot send late headers or body', () async {
      final transport = _DelayedClient();
      final connection = DshConnection(
        Uri.parse('http://127.0.0.1:3080'),
        httpClient: transport,
        cookie: const DshCookie(name: 'dsh-auth-test', value: 'test-cookie', authority: '127.0.0.1:3080'),
      );
      final abort = DshHttpAbort();
      final pending = connection.postBytes(
        '/dsh-go/v1/phone/claim',
        [1, 2, 3],
        abort: abort,
        timeout: Duration(milliseconds: timeout ? 25 : 1000),
      );
      final expected = expectLater(
        pending,
        throwsA(timeout ? isA<DshTransportException>() : isA<DshClosedException>()),
      );
      await transport.opened.future;
      if (!timeout) abort.abort();
      await expected.timeout(const Duration(seconds: 2));
      final request = _Request();
      transport.gate.complete(request);
      await Future<void>.delayed(Duration.zero);
      print({
        'lateRequestAborted': request.aborted,
        'headerCount': request.headers.values.length,
        'bodyBytes': request.added,
        'closeCalls': request.closed,
      });
      expect(request.aborted, isTrue);
      expect(request.headers.values, isEmpty);
      expect(request.added, 0);
      expect(request.closed, 0);
      abort.abort();
      connection.close();
    });
  }
  for (final status in [200, 429]) {
    for (final prefix in [
      <int>[],
      [1, 2],
    ]) {
      test('abort after HTTP $status headers and ${prefix.length} bytes never returns a partial response', () {
        fakeAsync((clock) {
          final exchange = _Exchange()..headers(status);
          clock.flushMicrotasks();
          expect(exchange.body.hasListener, isTrue);
          if (prefix.isNotEmpty) exchange.body.add(prefix);
          clock.flushMicrotasks();
          expect(exchange.delivered.expand((chunk) => chunk), prefix);
          expect(exchange.result, isNull);

          exchange.abort.abort();
          clock.flushMicrotasks();
          expect(exchange.result, isA<DshClosedException>());
          expect(exchange.body.hasListener, isFalse);
        });
      });
    }
    test('a complete HTTP $status response keeps its status and all bytes', () {
      fakeAsync((clock) {
        final exchange = _Exchange()..headers(status);
        exchange.body
          ..add([1, 2])
          ..add([3, 4])
          ..close();
        clock.flushMicrotasks();
        exchange.abort.abort();
        clock.flushMicrotasks();
        final result = exchange.result! as DshHttpResponse;
        expect(result.statusCode, status);
        expect(result.body, [1, 2, 3, 4]);
      });
    });
  }
  for (final timeout in [false, true]) {
    test(
      'headers released after ${timeout ? 'deadline' : 'abort'} retire their response without consuming its body',
      () {
        fakeAsync((clock) {
          final exchange = _Exchange();
          var retired = false;
          exchange.body.onCancel = () {
            retired = true;
          };
          clock.flushMicrotasks();
          if (timeout) {
            clock.elapse(const Duration(seconds: 1));
          } else {
            exchange.abort.abort();
          }
          clock.flushMicrotasks();
          expect(exchange.result, timeout ? isA<DshTransportException>() : isA<DshClosedException>());

          exchange.body.add([7, 8]);
          exchange.headers(200);
          clock.flushMicrotasks();
          expect(retired, isTrue);
          expect(exchange.delivered, isEmpty);
        });
      },
    );
  }
}
