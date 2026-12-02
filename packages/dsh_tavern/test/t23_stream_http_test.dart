import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:http/http.dart' as http;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'p2_script_test_support.dart' show ScriptHost;
import 'support/t24_engine_harness.dart' show t24Card, t24Preset;

void main() {
  test('a failed body checkpoint aborts the open HTTP response and keeps the original failure', () async {
    final h = await _Harness.open();
    addTearDown(h.close);
    final db = sqlite3.open('${h.root.path}/tavern.sqlite3');
    try {
      db.execute('''CREATE TRIGGER reject_checkpoint BEFORE UPDATE OF stream_text ON nodes
        WHEN NEW.stream_text IS NOT NULL BEGIN SELECT RAISE(ABORT, 'fixture_checkpoint'); END''');
    } finally {
      db.close();
    }

    final events = await h.engine.send(h.chat, 'question').toList();
    expect(events.whereType<TavernTurnDone>(), isEmpty);
    final failure = events.whereType<TavernTurnFailed>().single;
    expect(failure.kind, TavernFailure.server);
    expect(failure.partial!.text, 'partial');
    final ended = (await h.ended.future).args.single as Map<String, Object?>;
    expect(ended['status'], 'failed');
    expect(ended['modelFailure'], 'server');
    expect(ended['cancelled'], isFalse);
    expect(h.host.deliveries.where((event) => event.name == 'GENERATION_STOPPED'), isEmpty);
    await h.endpoint.barrier();
    expect(h.endpoint.finished.isCompleted, isFalse);
    expect(h.clients.single.aborted, isTrue);
    await h.clients.single.closed.future;
    await h.endpoint.peerClosed.future;
    expect(h.endpoint.requests, 1);
    await h.engine.close();
    h.engine = await TavernEngine.openDirectory(h.root);
    expect((await h.engine.path(h.chat)).last.text, 'partial');
    final stored = (await h.engine.inspectTurn(h.chat))!;
    expect(stored.status, TavernInspectionStatus.failed);
    expect(stored.failure, TavernFailure.server);
  });

  test('stopping after HTTP text still aborts the request and preserves the partial', () async {
    final h = await _Harness.open();
    addTearDown(h.close);
    final received = Completer<void>();
    final events = <TavernEvent>[];
    final done = h.engine.send(h.chat, 'question').forEach((event) {
      events.add(event);
      if (event is TavernTextDelta && !received.isCompleted) received.complete();
    });
    await received.future;
    await h.endpoint.barrier();
    h.engine.stop(h.chat);
    await done;
    final failure = events.whereType<TavernTurnFailed>().single;
    expect(failure.kind, TavernFailure.cancelled);
    expect(failure.partial!.text, 'partial');
    final ended = (await h.ended.future).args.single as Map<String, Object?>;
    expect(ended['status'], 'cancelled');
    expect(ended['cancelled'], isTrue);
    expect(h.host.deliveries.where((event) => event.name == 'GENERATION_STOPPED'), hasLength(1));
    expect(h.endpoint.finished.isCompleted, isFalse);
    expect(h.clients.single.aborted, isTrue);
    await h.clients.single.closed.future;
    await h.endpoint.peerClosed.future;
    expect(h.endpoint.requests, 1);
  });

  test('a normal finish closes HTTP without aborting the request or reporting a stop', () async {
    final h = await _Harness.open();
    addTearDown(h.close);
    final received = Completer<void>();
    final events = <TavernEvent>[];
    final done = h.engine.send(h.chat, 'question').forEach((event) {
      events.add(event);
      if (event is TavernTextDelta && !received.isCompleted) received.complete();
    });
    await received.future;
    h.endpoint.finishNormally = true;
    h.endpoint.finished.complete();
    await done;
    expect(events.whereType<TavernTurnFailed>(), isEmpty);
    expect(events.whereType<TavernTurnDone>().single.message.text, 'partial');
    final ended = (await h.ended.future).args.single as Map<String, Object?>;
    expect(ended['status'], 'completed');
    expect(ended['cancelled'], isFalse);
    expect(h.host.deliveries.where((event) => event.name == 'GENERATION_STOPPED'), isEmpty);
    await h.clients.single.closed.future;
    expect(h.clients.single.aborted, isFalse);
    expect(h.endpoint.requests, 1);
  });
}

class _Harness {
  _Harness(this.root, this.endpoint, this.clients, this.engine, this.chat, this.host, this.ended);

  final Directory root;
  final _Endpoint endpoint;
  final List<_Client> clients;
  TavernEngine engine;
  final String chat;
  final ScriptHost host;
  final Completer<TavernScriptDispatch> ended;

  static Future<_Harness> open() async {
    final root = await Directory.systemTemp.createTemp('dsh-stream-http-');
    final endpoint = _Endpoint(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    final clients = <_Client>[];
    final engine = await TavernEngine.openDirectory(
      root,
      config: TavernModelConfig(
        apiKey: () async => 'loopback-fixture',
        baseUrl: 'http://127.0.0.1:${endpoint.server.port}/v1',
        model: 'fixture',
        deepseek: false,
      ),
      modelClient: TavernModelClient(
        clientFactory: () {
          final client = _Client();
          clients.add(client);
          return client;
        },
      ),
    );
    await engine.setPreset(t24Preset());
    final card = await engine.importCard(t24Card());
    final chat = await engine.createChat(card.id);
    await engine.scripts.openContext(
      TavernScriptContextSpec(instanceId: 'stream-http', chatId: chat, characterId: card.id),
    );
    final ended = Completer<TavernScriptDispatch>();
    final host = ScriptHost();
    host.onDispatch = (event, cancellation) async {
      if (event.name == 'GENERATION_ENDED' && !ended.isCompleted) ended.complete(event);
      return TavernScriptDispatchAck(eventId: event.eventId);
    };
    engine.scripts.attachHost(host);
    return _Harness(root, endpoint, clients, engine, chat, host, ended);
  }

  Future<void> close() async {
    await engine.close();
    await endpoint.close();
    await Future.wait(clients.map((client) => client.closed.future));
    await root.delete(recursive: true);
  }
}

class _Client extends http.BaseClient {
  final inner = http.Client();
  final closed = Completer<void>();
  bool aborted = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final abort = (request as http.AbortableRequest).abortTrigger!;
    unawaited(
      abort.then((_) {
        aborted = true;
      }),
    );
    return inner.send(request);
  }

  @override
  void close() {
    inner.close();
    if (!closed.isCompleted) closed.complete();
  }
}

class _Endpoint {
  _Endpoint(this.server) {
    server.listen((request) {
      pending.add(handle(request));
    });
  }

  final HttpServer server;
  final pending = <Future<void>>[];
  final finished = Completer<void>();
  final peerClosed = Completer<void>();
  int requests = 0;
  bool finishNormally = false;

  Future<void> handle(HttpRequest request) async {
    await request.drain<void>();
    if (request.method == 'GET') {
      request.response.write('barrier');
      await request.response.close();
      return;
    }
    requests++;
    // Observe a real client disconnect independently of the server's EOF.
    final socket = await request.response.detachSocket(writeHeaders: false);
    socket.listen(
      (_) {},
      onDone: () {
        if (!peerClosed.isCompleted) peerClosed.complete();
      },
      onError: (Object _) {
        if (!peerClosed.isCompleted) peerClosed.complete();
      },
    );
    final frame = utf8.encode(
      'data: ${jsonEncode({
        'choices': [
          {
            'delta': {'role': 'assistant', 'content': 'partial'},
          },
        ],
      })}\n\n',
    );
    socket.add(
      ascii.encode('HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n'),
    );
    socket.add(ascii.encode('${frame.length.toRadixString(16)}\r\n'));
    socket.add(frame);
    socket.add([13, 10]);
    await socket.flush();
    await finished.future;
    try {
      if (finishNormally) {
        final finish = utf8.encode('data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
        socket.add(ascii.encode('${finish.length.toRadixString(16)}\r\n'));
        socket.add(finish);
        socket.add([13, 10]);
      }
      socket.add(ascii.encode('0\r\n\r\n'));
      await socket.flush();
    } catch (_) {
      // The request was aborted while this response was held open.
    } finally {
      socket.destroy();
    }
  }

  Future<void> barrier() async {
    await http.get(Uri.parse('http://127.0.0.1:${server.port}/barrier'));
  }

  Future<void> close() async {
    if (!finished.isCompleted) finished.complete();
    await Future.wait(pending);
    await server.close(force: true);
  }
}
