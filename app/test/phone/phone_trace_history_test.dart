import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_app/phone/trace/phone_trace.dart';
import 'package:dsh_app/phone/trace/phone_trace_channel.dart';

const _id = 'ac079df0-aab0-4a9b-95f7-85628e82d333-7';

PhoneTrace _trace({bool callsTruncated = false}) => PhoneTrace.fromMap({
  'schema_version': 1,
  'source': 'runtime_counter',
  'trace_id': _id,
  'task_id': 7,
  'session_id': 'session-fixture',
  'run_id': 'ac079df0-aab0-4a9b-95f7-85628e82d333:1',
  'start_ms': 100,
  'end_ms': 500,
  'completed': true,
  'call_count': callsTruncated ? 2 : 1,
  'calls_truncated': callsTruncated,
  'waits_truncated': false,
  'user_waits': [],
  'calls': [
    {
      'call_id': 'call-1',
      'tool': 'screen',
      'start_ms': 100,
      'end_ms': 200,
      'user_wait_ms': 0,
      'outcome': 'success',
      'response_chars': 50,
      'has_image': false,
      'steps_truncated': false,
      'steps': [],
    },
  ],
});

// Any attempt to consult the engine fails this export.
class _UnexpectedHistory extends Fake implements DshClient {}

class _NativeRead extends PhoneTraceChannel {
  _NativeRead(this.record);
  final Future<PhoneTrace?> record;

  @override
  Future<PhoneTrace?> read(String traceId) => record;
}

// Keep the real dart:io client even when a bundled widget test installed its
// HTTP override. No transport exceptions are synthesized by these tests.
class _RealHttp extends HttpOverrides {}

Future<void> _withHttp(Future<void> Function() run) => HttpOverrides.runWithHttpOverrides(run, _RealHttp());

void _expectNative(String? exported) {
  final value = jsonDecode(exported!) as Map<String, dynamic>;
  expect(value, PhoneTraceSummary(_trace()).toJson());
  expect(value['model_scope'], 'unknown');
  expect((value['metrics'] as Map).values, everyElement(isNull));
}

class _CloseAfterPage extends DshClient {
  _CloseAfterPage(super.connection);
  var historyCalls = 0;

  @override
  Future<HistoryPage> history(
    String sessionId, {
    required int throughSeq,
    int? beforeSeq,
    int? maxMessages,
    TurnWindow? turnWindow,
  }) async {
    historyCalls++;
    final page = await super.history(
      sessionId,
      throughSeq: throughSeq,
      beforeSeq: beforeSeq,
      maxMessages: maxMessages,
      turnWindow: turnWindow,
    );
    // Retire the actual client between a successful page and the next read.
    await close();
    return page;
  }
}

void main() {
  test('truncated native calls export without querying the engine', () async {
    final trace = _trace(callsTruncated: true);
    final exported = await _NativeRead(Future.value(trace)).exportJson(_id, localClient: _UnexpectedHistory());
    expect(jsonDecode(exported!), PhoneTraceSummary(trace).toJson());
  });

  test(
    'client close during native read preserves the native export',
    () => _withHttp(() async {
      final native = Completer<PhoneTrace?>();
      final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:1')));
      addTearDown(client.close);
      final export = _NativeRead(native.future).exportJson(_id, localClient: client);
      await client.close();
      native.complete(_trace());
      _expectNative(await export);
    }),
  );

  test(
    'concurrent close preserves export before the mux reports closed',
    () => _withHttp(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final opened = Completer<void>();
      final peers = <WebSocket>[];
      final subscription = server.listen((request) async {
        final peer = await WebSocketTransformer.upgrade(request);
        peers.add(peer);
        peer.listen((data) {
          final frame = jsonDecode(data as String) as Map;
          if (frame['type'] == 'open' && !opened.isCompleted) opened.complete();
          // The endpoint accepts the stream without sending its ready event.
        });
      });
      final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:${server.port}')));
      addTearDown(() async {
        await client.close();
        for (final peer in peers) {
          await peer.close();
        }
        await server.close(force: true);
        await subscription.cancel();
      });
      final native = Completer<PhoneTrace?>();
      final export = _NativeRead(native.future).exportJson(_id, localClient: client);
      final readyHandled = client.mux.ready().then<void>(
        (_) => fail('The fixture never sends ready'),
        onError: (Object error, StackTrace stack) async {
          expect(error, isA<DshClosedException>());
          await client.close();
          // The first close is still awaiting its real WebSocket teardown.
          expect(client.mux.state, DshConnectionState.connecting);
          native.complete(_trace());
          _expectNative(await export);
        },
      );
      await opened.future.timeout(const Duration(seconds: 5));
      final firstClose = client.close();
      try {
        await readyHandled.timeout(const Duration(seconds: 5));
      } finally {
        await firstClose;
      }
    }),
  );

  test(
    'client close between history pages preserves the native export',
    () => _withHttp(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <String>[];
      final subscription = server.listen((request) async {
        requests.add(request.uri.path);
        final envelope = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        final value = request.uri.path == '/api/session/projections'
            ? {'asOfSeq': 10, 'values': {}}
            : {
                'records': [
                  {
                    'event': {
                      'seq': 10,
                      'time': 100000,
                      'type': 'assistant/message',
                      'data': {
                        'turn': 1,
                        'step': 1,
                        'usage': {'inputTokens': 100, 'outputTokens': 10},
                      },
                    },
                  },
                ],
                'hasMore': true,
              };
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'type': 'server-response',
            'rpcId': envelope['rpcId'],
            'result': {'ok': true, 'value': value},
          }),
        );
        await request.response.close();
      });
      final client = _CloseAfterPage(DshConnection(Uri.parse('http://127.0.0.1:${server.port}')));
      addTearDown(() async {
        await client.close();
        await server.close(force: true);
        await subscription.cancel();
      });
      final export = await _NativeRead(Future.value(_trace())).exportJson(_id, localClient: client);
      _expectNative(export);
      expect(client.historyCalls, 2);
      expect(requests, ['/api/session/projections', '/api/session/page']);
    }),
  );
}
