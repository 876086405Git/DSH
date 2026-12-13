import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

const endpoint = 'deepseekChatImport/limits';
Map<String, Object?> done({bool reused = false}) => {
  'type': 'outcome',
  'outcome': {
    'ok': true,
    'value': {
      'workspaceId': 'space / 中文', 'workspacePath': '/workspace/中文',
      'sessionIds': ['s-2', 's-1'], 'conversationCount': 4, 'omittedByLimit': 1,
      'skipped': [
        {'conversationId': 'bad-json', 'title': null, 'reason': 'invalid JSON'},
        {'conversationId': 'bad-tree', 'title': '不完整🙂', 'reason': 'missing parent'},
      ],
    },
    if (reused) 'reusedExportAt': 1700000000123,
  },
};
String line(Object? value) => '${jsonEncode(value)}\n';

Future<DshClient> serverClient(Future<void> Function(HttpRequest) handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    try { await handler(request); }
    on SocketException { /* Deliberate cancellation may close a response while sending it. */ }
    on HttpException { /* The same cancellation can be an HTTP write failure. */ }
  });
  addTearDown(() => server.close(force: true));
  final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:${server.port}/host')));
  addTearDown(client.close);
  return client;
}

Future<void> replyLines(HttpRequest request, Iterable<Object?> events, {bool splitUtf8 = false}) async {
  request.response.headers.contentType = ContentType('application', 'x-ndjson', charset: 'utf-8');
  request.response.bufferOutput = false;
  final body = utf8.encode(events.map(line).join());
  if (splitUtf8) {
    for (final byte in body) { request.response.add([byte]); await request.response.flush(); }
  } else { request.response.add(body); }
  await request.response.close();
}

class Relay extends DshCarrier {
  int calls = 0;
  @override
  String get kind => 'remote-relay';
  @override
  DshTracer? get tracer => null;
  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    calls++;
    return const RpcOk({'maxUploadBytes': 100, 'maxSessions': 1, 'account': true});
  }
  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw StateError('no mux needed');
  @override
  Future<void> close() async {}
}

class PendingConnection extends DshConnection {
  PendingConnection() : super(Uri.parse('http://127.0.0.1'));
  final opened = Completer<void>();
  final headers = Completer<DshHttpStreamResponse>();
  DshHttpAbort? owner;
  @override
  Future<DshHttpStreamResponse> postJsonStream(String path, Object? body, {
    required DshHttpAbort abort, Duration? headerTimeout, Duration? idleTimeout = const Duration(seconds: 20),
  }) { owner = abort; opened.complete(); return headers.future; }
}

void main() {
  test('new Host limits preserve values and use the exact endpoint with no arguments', () async {
    final client = await serverClient((request) async {
      expect(request.method, 'POST');
      expect(request.uri.path, '/host/api/$endpoint');
      final body = jsonDecode(await request.cast<List<int>>().transform(utf8.decoder).join()) as Map<String, dynamic>;
      expect(body['method'], endpoint);
      expect(body['payload'], {'args': <String, Object?>{}});
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'type': 'server-response', 'rpcId': body['rpcId'], 'result': {
        'ok': true, 'value': {'maxUploadBytes': 5368709120, 'maxSessions': 1000, 'account': false},
      }}));
      await request.response.close();
    });
    final limits = await client.deepSeekImportLimits();
    expect(limits?.maxUploadBytes, 5368709120);
    expect(limits?.maxSessions, 1000);
    expect(limits?.account, isFalse);
  });

  for (final refusal in ['http-404', 'exact', 'other-endpoint', 'permission', 'busy', 'http-401']) {
    test('limits absence only: $refusal', () async {
      final client = await serverClient((request) async {
        final body = jsonDecode(await request.cast<List<int>>().transform(utf8.decoder).join()) as Map<String, dynamic>;
        if (refusal.startsWith('http-')) {
          request.response.statusCode = int.parse(refusal.substring(5));
          request.response.write('not served');
        } else {
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({'type': 'server-response', 'rpcId': body['rpcId'], 'result': {
            'ok': false, 'error': {
              'code': switch (refusal) { 'permission' => 'deepseekChatImport/owner-only', 'busy' => 'gateway/service-unavailable', _ => 'gateway/invocation-unavailable' },
              'message': 'refused', 'details': {'endpoint': refusal == 'other-endpoint' ? 'other/limits' : endpoint},
            },
          }}));
        }
        await request.response.close();
      });
      if (refusal == 'http-404' || refusal == 'exact') { expect(await client.deepSeekImportLimits(), isNull); }
      else { await expectLater(client.deepSeekImportLimits(), throwsA(isA<DshException>())); }
    });
  }

  test('relay hides capability and refuses attempts without consuming upload bytes', () async {
    final relay = Relay();
    final client = DshClient.withCarrier(relay);
    addTearDown(client.close);
    expect(await client.deepSeekImportLimits(), isNull);
    expect(relay.calls, 0);
    var consumed = false;
    final bytes = Stream<List<int>>.multi((controller) { consumed = true; controller.add([1]); controller.close(); });
    for (final stream in [client.importDeepSeekFromAccount(workspaceId: 'w'), client.importDeepSeekArchive(workspaceId: 'w', bytes: bytes, length: 1)]) {
      await expectLater(stream.toList(), throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'deepseekChatImport/unsupported')));
    }
    expect(consumed, isFalse);
    expect(relay.calls, 0);
  });

  test('account metadata and byte-split progress preserve every outcome field', () async {
    final client = await serverClient((request) async {
      expect(request.uri.path, '/host/api/deepseek-chat-import/account');
      expect(request.headers.contentType?.mimeType, 'application/json');
      final body = jsonDecode(await request.cast<List<int>>().transform(utf8.decoder).join()) as Map<String, dynamic>;
      expect(body['workspaceId'], 'space / 中文');
      final metadata = body['client'] as Map<String, dynamic>;
      const version = String.fromEnvironment('DSH_APP_VERSION', defaultValue: '0.1.0');
      expect(metadata['version'], version.split('+').first);
      expect(metadata['locale'], matches(RegExp(r'^[\x20-\x7e]{1,64}$')));
      expect(metadata['timezoneOffsetSeconds'], DateTime.now().timeZoneOffset.inSeconds);
      await replyLines(request, [
        {'type': 'export', 'state': 'requesting'}, {'type': 'export', 'state': 'waiting'},
        {'type': 'download', 'received': 4, 'total': null}, {'type': 'download', 'received': 8, 'total': 8},
        {'type': 'progress', 'done': 2, 'total': 3}, done(reused: true),
      ], splitUtf8: true);
    });
    final events = await client.importDeepSeekFromAccount(workspaceId: 'space / 中文').toList();
    expect(events, hasLength(6));
    expect((events[0] as DeepSeekImportExport).state, 'requesting');
    expect((events[1] as DeepSeekImportExport).state, 'waiting');
    expect((events[2] as DeepSeekImportDownload).received, 4);
    expect((events[2] as DeepSeekImportDownload).total, isNull);
    expect((events[3] as DeepSeekImportDownload).total, 8);
    expect((events[4] as DeepSeekImportProgress).done, 2);
    expect((events[4] as DeepSeekImportProgress).total, 3);
    final result = events.last as DeepSeekImportDone;
    expect(result.workspaceId, 'space / 中文'); expect(result.workspacePath, '/workspace/中文');
    expect(result.sessionIds, ['s-2', 's-1']); expect(result.conversationCount, 4);
    expect(result.omittedByLimit, 1); expect(result.reusedExportAt, 1700000000123);
    expect(result.skipped.map((s) => [s.conversationId, s.title, s.reason]), [
      ['bad-json', null, 'invalid JSON'], ['bad-tree', '不完整🙂', 'missing parent'],
    ]);
  });

  test('archive sends an encoded workspace query and a streamed binary body', () async {
    final client = await serverClient((request) async {
      expect(request.uri.path, '/host/api/deepseek-chat-import/archive');
      expect(request.uri.queryParameters, {'workspaceId': 'space / 中文'});
      expect(request.headers.contentType?.mimeType, 'application/octet-stream'); expect(request.contentLength, 5);
      expect(await request.expand((chunk) => chunk).toList(), [0, 255, 1, 2, 3]);
      await replyLines(request, [done()]);
    });
    final events = await client.importDeepSeekArchive(workspaceId: 'space / 中文', bytes: Stream.fromIterable([[0, 255], [1], [2, 3]]), length: 5).toList();
    expect(events.single, isA<DeepSeekImportDone>());
    expect((events.single as DeepSeekImportDone).reusedExportAt, isNull);
  });

  test('failed outcome is a terminal typed event, including future reason strings', () async {
    final client = await serverClient((request) async {
      await request.drain<void>();
      await replyLines(request, [
        {'type': 'progress', 'done': 1, 'total': 3},
        {'type': 'outcome', 'outcome': {'ok': false, 'error': {'reason': 'future-reason', 'message': 'partial import remains'}}},
      ]);
    });
    final events = await client.importDeepSeekFromAccount(workspaceId: 'w').toList();
    expect(events, hasLength(2));
    final failure = events.last as DeepSeekImportFailed;
    expect(failure.reason, 'future-reason'); expect(failure.message, 'partial import remains');
  });

  for (final status in [400, 415, 401, 403]) {
    test('HTTP $status remains an ordinary HTTP error', () async {
      final client = await serverClient((request) async {
        await request.drain<void>(); request.response.statusCode = status;
        request.response.write('refused $status'); await request.response.close();
      });
      await expectLater(client.importDeepSeekFromAccount(workspaceId: 'w').toList(), throwsA(
        isA<DshHttpException>().having((e) => e.statusCode, 'status', status).having((e) => e.body, 'body', 'refused $status'),
      ));
    });
  }

  for (final answer in ['', line({'type': 'progress', 'done': 1, 'total': 2}), '{"type":"outcome"']) {
    test('EOF before outcome is interrupted: ${answer.length} bytes', () async {
      final client = await serverClient((request) async {
        await request.drain<void>(); request.response.headers.contentType = ContentType('application', 'x-ndjson');
        request.response.write(answer); await request.response.close();
      });
      await expectLater(client.importDeepSeekFromAccount(workspaceId: 'w').toList(), throwsA(isA<DeepSeekImportInterrupted>()));
    });
  }
  for (final answer in ['not-json\n', line({'type': 'progress', 'done': 0.5, 'total': 1}), line({'type': 'unknown'})]) {
    test('a complete malformed line is a protocol failure: $answer', () async {
      final client = await serverClient((request) async {
        await request.drain<void>(); request.response.headers.contentType = ContentType('application', 'x-ndjson');
        request.response.write(answer); await request.response.close();
      });
      await expectLater(client.importDeepSeekFromAccount(workspaceId: 'w').toList(), throwsA(isA<DshProtocolException>()));
    });
  }
  test('a complete terminal outcome without newline is accepted', () async {
    final client = await serverClient((request) async {
      await request.drain<void>(); request.response.headers.contentType = ContentType('application', 'x-ndjson');
      request.response.add(utf8.encode(jsonEncode(done()))); await request.response.close();
    });
    expect((await client.importDeepSeekFromAccount(workspaceId: 'w').toList()).single, isA<DeepSeekImportDone>());
  });

  test('cancellation while waiting for headers owns a late response', () async {
    final connection = PendingConnection(); addTearDown(connection.close);
    final client = DshClient(connection);
    final values = <DeepSeekImportEvent>[];
    final subscription = client.importDeepSeekFromAccount(workspaceId: 'w').listen(values.add);
    await connection.opened.future; await subscription.cancel();
    expect(connection.owner?.isAborted, isTrue);
    final cancelled = Completer<void>();
    connection.headers.complete(DshHttpStreamResponse(200, 'application/x-ndjson', const Stream.empty(), () async { cancelled.complete(); }));
    await cancelled.future; expect(values, isEmpty);
  });
  test('cancel after progress retires the body without an interruption event', () async {
    final connection = PendingConnection(); addTearDown(connection.close);
    final client = DshClient(connection);
    final body = StreamController<Uint8List>();
    var retired = false;
    final received = Completer<void>(); final errors = <Object>[];
    final subscription = client.importDeepSeekFromAccount(workspaceId: 'w').listen((event) {
      expect(event, isA<DeepSeekImportProgress>()); received.complete();
    }, onError: errors.add);
    await connection.opened.future;
    connection.headers.complete(DshHttpStreamResponse(200, 'application/x-ndjson', body.stream, () async { retired = true; }));
    body.add(Uint8List.fromList(utf8.encode(line({'type': 'progress', 'done': 1, 'total': 3}))));
    await received.future; await subscription.cancel();
    expect(connection.owner?.isAborted, isTrue); expect(body.hasListener, isFalse);
    expect(retired, isTrue); expect(errors, isEmpty); await body.close();
  });
}
