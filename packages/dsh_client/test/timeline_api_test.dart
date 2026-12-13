import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

const _noteId = 'note-0123456789abcdef';
const _annotation = {
  'id': _noteId,
  'target': {'kind': 'task', 'tree': 'tree-1', 'task': 'task-1'},
  'text': 'Please pause',
  'createdAt': 123456789,
  'reply': null,
  'control': {'action': 'pause', 'delivery': 'sending', 'outcome': null},
};

void main() {
  late _TimelineHost host;
  late DshClient client;
  setUp(() async {
    host = await _TimelineHost.start();
    client = DshClient(
      DshConnection(
        host.baseUri,
        hostHeader: 'owner.test:3080',
        cookie: const DshCookie(name: 'dsh-auth-fixture', value: 'synthetic', authority: 'owner.test:3080'),
      ),
    );
  });
  tearDown(() async {
    await client.close();
    await host.close();
  });

  test('all six edits use the authenticated custom channel with raw payload', () async {
    final imported = await client.importTimelineTree(
      's',
      id: 'import-id',
      content: '{}',
      copy: true,
      continueWork: true,
    );
    expect(imported!.tree, 'tree-1');
    expect(imported.notified, isTrue);
    expect(imported.reused, isFalse);
    final removed = await client.removeTimelineTree('s', 'tree-1', draft: true);
    expect(removed!.removed, isTrue);
    expect(removed.draft, isTrue);
    final control = await client.controlTimeline(
      's',
      target: const TimelineTarget.task('tree-1', 'task-1'),
      id: _noteId,
      intent: TimelineIntent.pause,
      text: 'Please pause',
    );
    expect(control!.dispatch, isTrue);
    expect(control.annotation.control!.delivery, 'sending');
    expect(control.context, {'task': 'context'});
    expect(await client.setTimelineDelivery('s', id: _noteId, delivery: TimelineDelivery.unknown), isTrue);
    final annotated = await client.annotateTimeline(
      's',
      target: const TimelineTarget.report('report-1'),
      id: _noteId,
      text: 'Discuss this',
    );
    expect(annotated!.annotation.id, _noteId);
    expect(await client.setTimelinePriority('s', tree: 'tree-1', task: 'task-1', priority: null), isTrue);
    expect(host.requests, hasLength(6));
    for (final request in host.requests) {
      expect(request['path'], '/mounted/timeline/edit');
      expect(request['host'], 'owner.test:3080');
      expect(request['cookie'], 'dsh-auth-fixture=synthetic');
      expect(request['contentType'], 'application/json');
      final envelope = request['body']! as Map;
      expect(envelope['type'], 'client-request');
      expect(envelope['method'], 'edit');
      expect(envelope['rpcId'], isNotEmpty);
      final payload = envelope['payload']! as Map;
      expect(payload['sessionId'], 's');
      expect(payload.containsKey('args'), isFalse);
    }
    final payloads = [for (final r in host.requests) (r['body']! as Map)['payload']! as Map];
    expect(payloads.map((p) => p['action']), ['import', 'remove', 'control', 'delivery', 'annotate', 'priority']);
    expect(payloads[0], {
      'action': 'import',
      'sessionId': 's',
      'id': 'import-id',
      'content': '{}',
      'copy': true,
      'continue': true,
    });
    expect(payloads[1], {'action': 'remove', 'sessionId': 's', 'tree': 'tree-1', 'draft': true});
    expect(payloads[2]['target'], {'kind': 'task', 'tree': 'tree-1', 'task': 'task-1'});
    expect(payloads[3]['delivery'], 'unknown');
    expect(payloads[4]['target'], {'kind': 'report', 'report': 'report-1'});
    expect(payloads[5].containsKey('priority'), isTrue);
    expect(payloads[5]['priority'], isNull);
  });

  test('control is a saved request; caller sees dispatch false without an extra prompt', () async {
    host.result = {
      'ok': true,
      'value': {'action': 'control', 'annotation': _annotation, 'dispatch': false, 'context': null},
    };
    final result = await client.controlTimeline(
      's',
      target: const TimelineTarget.tree('tree-1'),
      id: _noteId,
      intent: TimelineIntent.resume,
      text: 'Please resume',
    );
    expect(result!.dispatch, isFalse);
    expect(host.requests, hasLength(1));
    expect(((host.requests.single['body']! as Map)['payload']! as Map)['intent'], 'resume');
  });

  test('only an absent channel is nullable; authentication and business errors survive', () async {
    host.status = 404;
    expect(await client.removeTimelineTree('s', 'tree-1'), isNull);
    for (final status in [401, 403, 500]) {
      host.status = status;
      await expectLater(
        client.removeTimelineTree('s', 'tree-1'),
        throwsA(isA<DshHttpException>().having((e) => e.statusCode, 'status', status)),
      );
    }
    host.status = 200;
    host.result = {
      'ok': false,
      'error': {'code': 'timeline/forbidden', 'message': 'owner required', 'details': {}},
    };
    await expectLater(
      client.removeTimelineTree('s', 'tree-1'),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'timeline/forbidden')),
    );
  });

  test('mismatched rpc ids and wrong action results are protocol errors', () async {
    host.rpcId = 'wrong';
    await expectLater(client.removeTimelineTree('s', 'tree-1'), throwsA(isA<DshProtocolException>()));
    host.rpcId = null;
    host.result = {
      'ok': true,
      'value': {'action': 'priority'},
    };
    await expectLater(client.removeTimelineTree('s', 'tree-1'), throwsA(isA<DshProtocolException>()));
    host.result = {
      'ok': true,
      'value': {'action': 'remove', 'notified': true},
    };
    await expectLater(client.removeTimelineTree('s', 'tree-1'), throwsA(isA<DshProtocolException>()));
  });

  test('a report cannot be controlled and a non-HTTP carrier does not invent a Typert endpoint', () async {
    await expectLater(
      client.controlTimeline(
        's',
        target: const TimelineTarget.report('r'),
        id: _noteId,
        intent: TimelineIntent.pause,
        text: 'pause',
      ),
      throwsArgumentError,
    );
    expect(host.requests, isEmpty);
    final remote = DshClient.withCarrier(_NoChannelCarrier());
    addTearDown(remote.close);
    expect(remote.canEditTimeline, isFalse);
    expect(
      await remote.setTimelinePriority('s', tree: 'tree-1', task: 'task-1', priority: TimelinePriority.p1),
      isNull,
    );
  });
}

final class _TimelineHost {
  _TimelineHost(this.server);
  final HttpServer server;
  final requests = <Map<String, Object?>>[];
  int status = 200;
  Map<String, Object?>? result;
  String? rpcId;
  Uri get baseUri => Uri.parse('http://127.0.0.1:${server.port}/mounted');

  static Future<_TimelineHost> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final host = _TimelineHost(server);
    server.listen(host.handle);
    return host;
  }

  Future<void> handle(HttpRequest request) async {
    final body = jsonDecode(await utf8.decodeStream(request)) as Map<String, Object?>;
    requests.add({
      'path': request.uri.path,
      'host': request.headers.value('host'),
      'cookie': request.headers.value('cookie'),
      'contentType': request.headers.contentType?.mimeType,
      'body': body,
    });
    final payload = body['payload']! as Map;
    final action = payload['action'];
    final value = switch (action) {
      'import' => {'action': action, 'tree': 'tree-1', 'reused': false, 'notified': true},
      'remove' => {'action': action, 'removed': true, 'notified': true, 'draft': payload['draft'] ?? false},
      'control' => {
        'action': action,
        'annotation': _annotation,
        'dispatch': true,
        'context': {'task': 'context'},
      },
      'annotate' => {
        'action': action,
        'annotation': _annotation,
        'context': {'report': 'context'},
      },
      _ => {'action': action},
    };
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.json;
    request.response.write(
      jsonEncode({
        'type': 'server-response',
        'rpcId': rpcId ?? body['rpcId'],
        'result': result ?? {'ok': true, 'value': value},
      }),
    );
    await request.response.close();
  }

  Future<void> close() => server.close(force: true);
}

final class _NoChannelCarrier extends DshCarrier {
  @override
  String get kind => 'remote-test';
  @override
  DshTracer? get tracer => null;
  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) =>
      throw StateError('unexpected Typert call');
  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw StateError('unexpected stream');
  @override
  Future<void> close() async {}
}
