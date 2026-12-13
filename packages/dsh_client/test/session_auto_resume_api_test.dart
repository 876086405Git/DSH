import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fake_dsh.dart';

const _mux = MuxOptions(readyTimeout: Duration(seconds: 2), retryCaps: [Duration(milliseconds: 5)]);

Map<String, Object?> _view({String status = 'awaiting-decision'}) => {
  'previousRun': 'unsettled',
  'selectionLimit': 10,
  'items': [
    {'sessionId': 'interrupted', 'title': 'Finish review', 'status': status},
  ],
  'earlierRuns': [
    {
      'runId': 'old-run',
      'startedAt': 123456789,
      'items': [
        {
          'sessionId': 'previous',
          'status': 'resumed',
          'error': 'Continuation persistence was not acknowledged',
          'errorCode': 'SESSION_AUTO_RESUME_UNFLUSHED',
        },
      ],
    },
  ],
};

void main() {
  late FakeDsh host;
  setUp(() async => host = await FakeDsh.start());
  tearDown(() async => host.close());

  Future<DshClient> connect() async {
    final client = await DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token, muxOptions: _mux);
    addTearDown(client.close);
    return client;
  }

  test('watch uses its own stream, preserves earlier-run diagnostics and replaces complete views', () async {
    host.onOpen = (socket, id, endpoint, payload) {
      expect(endpoint, 'sessionAutoResume/watch');
      expect(payload, {'args': {}});
      socket.item(id, _view());
      socket.item(id, {..._view(status: 'queued'), 'earlierRuns': []});
    };
    final client = await connect();
    final views = await client.watchSessionAutoResume().take(2).toList().timeout(const Duration(seconds: 3));
    expect(views.first!.items.single.status, 'awaiting-decision');
    expect(views.first!.earlierRuns.single.startedAt.millisecondsSinceEpoch, 123456789);
    expect(views.first!.earlierRuns.single.items.single.errorCode, 'SESSION_AUTO_RESUME_UNFLUSHED');
    expect(views.last!.items.single.status, 'queued');
    expect(views.last!.earlierRuns, isEmpty);
    expect(host.rpcCalls, isEmpty);
  });

  test('decide sends exact ids once and void means accepted, not resumed', () async {
    host.handlers['sessionAutoResume/decide'] = (args) {
      expect(args, {
        'decision': {
          'resume': ['a'],
          'dismiss': ['b'],
          'acknowledge': ['run'],
        },
      });
      return {'ok': true};
    };
    final client = await connect();
    expect(
      await client.decideSessionAutoResume(
        const SessionAutoResumeDecision(resume: ['a'], dismiss: ['b'], acknowledge: ['run']),
      ),
      isTrue,
    );
    expect(host.rpcCalls, hasLength(1));
    expect(host.rpcCalls.single['method'], 'sessionAutoResume/decide');
  });

  test('precise endpoint absence is nullable but a business refusal still throws', () async {
    host.onOpen = (socket, id, endpoint, _) => socket.send({
      'type': 'error',
      'streamId': id,
      'error': {
        'code': 'gateway/invocation-unavailable',
        'message': 'absent',
        'details': {'endpoint': endpoint},
      },
    });
    final client = await connect();
    expect(await client.watchSessionAutoResume().toList().timeout(const Duration(seconds: 3)), [null]);
    expect(await client.decideSessionAutoResume(const SessionAutoResumeDecision()), isNull);
    host.handlers['sessionAutoResume/decide'] = (_) => {
      'ok': false,
      'error': {'code': 'RECOVERY_DENIED', 'message': 'denied', 'details': {}},
    };
    await expectLater(
      client.decideSessionAutoResume(const SessionAutoResumeDecision()),
      throwsA(isA<DshRemoteException>()),
    );
    host.onOpen = (socket, id, _, _) => socket.send({
      'type': 'error',
      'streamId': id,
      'error': {
        'code': 'gateway/invocation-unavailable',
        'message': 'other call failed',
        'details': {'endpoint': 'different/watch'},
      },
    });
    await expectLater(client.watchSessionAutoResume().toList(), throwsA(isA<DshRemoteException>()));
  });

  test('cancelling an idle watch sends cancel without waiting for another item', () async {
    String? streamId;
    host.onOpen = (socket, id, _, _) {
      streamId = id;
      socket.item(id, _view());
    };
    final client = await connect();
    final first = Completer<void>();
    final subscription = client.watchSessionAutoResume().listen((_) => first.complete());
    await first.future.timeout(const Duration(seconds: 3));
    await subscription.cancel().timeout(const Duration(milliseconds: 300));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(
      host.sockets.single.received.where((frame) => frame['type'] == 'cancel' && frame['streamId'] == streamId),
      hasLength(1),
    );
  });

  test('a carrier loss reopens only the read stream, with the new whole view', () async {
    var opens = 0;
    host.onOpen = (socket, id, _, _) {
      opens++;
      socket.item(id, _view(status: opens == 1 ? 'awaiting-decision' : 'resumed'));
    };
    final client = await connect();
    final statuses = <String>[];
    final done = Completer<void>();
    final subscription = client.watchSessionAutoResume().listen((view) {
      statuses.add(view!.items.single.status);
      if (statuses.length == 1) unawaited(host.sockets.single.ws.close());
      if (statuses.length == 2) done.complete();
    });
    addTearDown(subscription.cancel);
    await done.future.timeout(const Duration(seconds: 3));
    expect(statuses, ['awaiting-decision', 'resumed']);
    expect(host.rpcCalls, isEmpty);
  });

  test('a refused carrier does no I/O and a future status is preserved', () async {
    final client = DshClient.withCarrier(_BlockedCarrier());
    addTearDown(client.close);
    expect(await client.watchSessionAutoResume().toList(), [null]);
    expect(await client.decideSessionAutoResume(const SessionAutoResumeDecision(resume: ['a'])), isNull);
    expect(SessionAutoResumeView.fromJson(_view(status: 'future-state')).items.single.status, 'future-state');
  });
}

final class _BlockedCarrier extends DshCarrier {
  @override
  String get kind => 'blocked-test';
  @override
  DshTracer? get tracer => null;
  @override
  bool allowsEndpoint(String endpoint) => false;
  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) =>
      throw StateError('unexpected call');
  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw StateError('unexpected stream');
  @override
  Future<void> close() async {}
}
