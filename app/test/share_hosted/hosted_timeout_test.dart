import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_app/share_hosted/hosted_client.dart';
import 'package:dsh_app/share_hosted/hosted_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  final key = Uint8List(hostedKeyLength);
  final url = 'https://go.example/c/A000000001#k=${encodeHostedKey(key)}';

  for (final bodyStarted in [false, true]) {
    testWidgets('timeout aborts a hosted request while waiting for ${bodyStarted ? 'body' : 'headers'}', (
      tester,
    ) async {
      final transport = _Client();
      final client = HostedShareClient(client: transport, origin: 'https://go.example');
      try {
        Object? error;
        final done = client
            .download(url)
            .then<void>(
              (_) => fail('download unexpectedly completed'),
              onError: (Object e) {
                error = e;
              },
            );
        await tester.pump();
        final pending = transport.requests.single;
        if (bodyStarted) {
          pending.startBody();
          pending.body.add(hostedMagic);
          await tester.pump();
        }

        await tester.pump(const Duration(seconds: 89));
        expect(error, isNull);
        expect(pending.aborted, isFalse);
        await tester.pump(const Duration(seconds: 1));
        await done;
        expect(error, isA<HostedShareException>().having((e) => e.kind, 'kind', HostedShareError.network));
        expect(pending.aborted, isTrue);
        if (bodyStarted) expect(pending.bodyCancelled, isTrue);
        expect(transport.closed, isFalse);
      } finally {
        client.close();
      }
    });
  }

  testWidgets('one hosted timeout leaves concurrent and later successful downloads usable', (tester) async {
    final transport = _Client();
    final client = HostedShareClient(client: transport, origin: 'https://go.example');
    final plain = Uint8List.fromList([1, 2, 3]);
    final blob = sealHosted(plain, key);
    try {
      Object? error;
      final stalled = client
          .download(url)
          .then<void>(
            (_) => fail('stalled download completed'),
            onError: (Object e) {
              error = e;
            },
          );
      await tester.pump();
      final first = transport.requests.single;
      first.startBody();
      first.body.add(hostedMagic);
      await tester.pump(const Duration(seconds: 30));

      final concurrent = client.download(url);
      await tester.pump();
      final second = transport.requests.last;
      second.startBody();
      second.body.add(blob.sublist(0, 4));
      await tester.pump(const Duration(seconds: 60));
      await stalled;
      expect(error, isA<HostedShareException>().having((e) => e.kind, 'kind', HostedShareError.network));
      expect(second.aborted, isFalse);
      expect(second.bodyCancelled, isFalse);
      expect(transport.closed, isFalse);

      second.body.add(blob.sublist(4));
      unawaited(second.body.close());
      await tester.pump();
      expect(await concurrent, plain);

      final later = client.download(url);
      await tester.pump();
      final third = transport.requests.last;
      third.startBody();
      third.body.add(blob);
      unawaited(third.body.close());
      await tester.pump();
      expect(await later, plain);
      await tester.pump(const Duration(seconds: 90));
      expect(first.aborted, isTrue);
      expect(second.aborted, isFalse);
      expect(third.aborted, isFalse);
      expect(transport.closed, isFalse);
      expect(transport.requests, hasLength(3));
    } finally {
      client.close();
    }
  });
}

// Controls the HTTP headers/body boundary and observes the transport's abort
// contract. WidgetTester's clock advances the unchanged 90-second timeout.
class _Client extends http.BaseClient {
  final requests = <_Pending>[];
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (closed) throw http.ClientException('client closed');
    final pending = _Pending(request);
    requests.add(pending);
    return pending.headers.future;
  }

  @override
  void close() {
    closed = true;
    for (final pending in requests) {
      pending.dispose();
    }
  }
}

class _Pending {
  _Pending(http.BaseRequest request) {
    if (request is http.Abortable) {
      unawaited(
        request.abortTrigger?.then((_) {
          aborted = true;
          final error = http.RequestAbortedException(request.url);
          if (!headers.isCompleted) {
            headers.completeError(error);
          } else if (!body.isClosed) {
            body.addError(error);
            unawaited(body.close());
          }
        }),
      );
    }
  }

  final headers = Completer<http.StreamedResponse>();
  late final body = StreamController<List<int>>(
    onCancel: () {
      bodyCancelled = true;
    },
  );
  bool aborted = false;
  bool bodyCancelled = false;

  void startBody() => headers.complete(http.StreamedResponse(body.stream, 200));

  void dispose() {
    if (!headers.isCompleted) headers.completeError(http.ClientException('client closed'));
    if (!body.isClosed) unawaited(body.close());
  }
}
