import 'dart:async';
import 'dart:convert';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

const _call = 'agentBackends/call';
const _watch = 'agentBackends/watch';
const _image = 'agentBackends/image';
const _key = 'codex/live';
const _instance = 'host-process-1';

void main() {
  test('existing client API lists, opens, receives events and submits through the Remote carrier', () async {
    final f = _Fixture();
    expect(f.client.canReachAgentBackends, isTrue);
    expect((await f.client.agentBackends()).backends.single.id, 'codex');
    expect((await f.client.agentBackendSessions('codex')).single.id, 'saved');
    final pushes = <AgentChannelPush>[];
    final sub = f.channel.pushes.listen(pushes.add);
    addTearDown(sub.cancel);
    f.host.afterOpen = () => f.host.log.add({'type': 'notice', 'text': 'between open and watch'});
    final opened = await f.channel.create('codex', cwd: '/work');
    expect(opened.session.key, _key);
    expect(opened.events.last['text'], 'between open and watch');
    expect(f.host.opens, 1);
    final receipt = await f.channel.submit(_key, 'once', clientMessageId: 'input-1');
    expect(receipt.accepted, isTrue);
    await _turn();
    expect(pushes.whereType<AgentEventsPush>().single.events.single['id'], 'input-1');
    expect(f.host.submissions, 1);
    expect(f.rpcs.single.requests.where((request) => request.$1 == 'harness.remote.call')
        .map((request) => ((request.$2['payload'] as Map<String, Object?>)['args'] as Map<String, Object?>)['request'])
        .whereType<Map<String, Object?>>().map((request) => request['op']), ['list', 'sessions', 'open', 'submit']);
    await f.channel.detach(_key);
    expect(f.rpcs.single.linkProbes, hasLength(1));
    expect(f.rpcs.single.closedStreams.where((id) => !f.rpcs.single.linkProbes.contains(id)), hasLength(1));
    expect(f.host.closes, 0);
  });

  test('a lost link is followed by explicit attach of the same session, without reopening or resubmitting', () async {
    final f = _Fixture();
    await f.channel.create('codex', cwd: '/work');
    await f.channel.submit(_key, 'once', clientMessageId: 'input-1');
    final down = f.channel.pushes.firstWhere((push) => push is AgentChannelDown);
    final next = f.client.mux.generations.firstWhere((generation) => generation.number > 1);
    await f.rpcs.single.drop();
    await down.timeout(const Duration(seconds: 2));
    await next.timeout(const Duration(seconds: 2));
    final again = await f.channel.attach(_key);
    expect(again.events.where((event) => event['type'] == 'user.message').single['id'], 'input-1');
    expect(f.host.opens, 1);
    expect(f.host.submissions, 1);
    expect(f.rpcs, hasLength(2));
    expect(f.rpcs.last.requests.where((request) => request.$1 == 'harness.remote.call'), isEmpty);
    expect(f.rpcs.last.watches.values.single, _key);
  });

  test('disposing one channel only detaches its watches, and another channel keeps receiving', () async {
    final f = _Fixture();
    final other = f.client.openAgentChannel();
    addTearDown(other.dispose);
    await f.channel.create('codex', cwd: '/work');
    await other.attach(_key);
    final seen = other.pushes.where((push) => push is AgentEventsPush).first;
    await f.channel.dispose();
    await other.submit(_key, 'other observer', clientMessageId: 'other');
    expect((await seen as AgentEventsPush).events.single['id'], 'other');
    expect(f.host.closes, 0);
    expect(f.rpcs.single.watches, hasLength(1));
  });

  test('snapshot and event turns preserve the explicit cancel target chosen by the caller', () async {
    final f = _Fixture();
    f.host.activeTurn = 7;
    final attached = await f.channel.attach(_key);
    expect(attached.session.turn, (instanceId: _instance, turnToken: 7));
    final seen = f.channel.pushes.where((push) => push is AgentEventsPush).first;
    f.host.activeTurn = 8;
    await f.channel.submit(_key, 'next', clientMessageId: 'input-next');
    expect((await seen as AgentEventsPush).turn, (instanceId: _instance, turnToken: 8));
    await f.channel.cancel(_key, turn: attached.session.turn);
    expect(f.host.calls.singleWhere((request) => request['op'] == 'cancel')['target'],
        {'instanceId': _instance, 'turnToken': 7});
    final ended = f.channel.pushes.where((push) => push is AgentEventsPush).first;
    f.host.activeTurn = null;
    await f.channel.submit(_key, 'idle', clientMessageId: 'input-idle');
    expect((await ended as AgentEventsPush).turn, isNull);
  });

  test('explicit close removes the requesting attachment before notifying other observers', () async {
    final f = _Fixture(), ownPushes = <AgentChannelPush>[], otherPushes = <AgentChannelPush>[];
    final other = f.client.openAgentChannel();
    addTearDown(other.dispose);
    final ownSub = f.channel.pushes.listen(ownPushes.add), otherSub = other.pushes.listen(otherPushes.add);
    addTearDown(ownSub.cancel);
    addTearDown(otherSub.cancel);
    await f.channel.attach(_key);
    await other.attach(_key);
    await _turn();
    await f.channel.close(_key);
    await _turn();
    expect(ownPushes, isEmpty);
    expect(otherPushes.whereType<AgentClosedPush>().single.key, _key);
    expect(otherPushes.whereType<AgentClosedPush>().single.reason, 'closed');
    expect(f.host.closes, 1);
    expect(f.host.calls.where((request) => request['op'] == 'close'), hasLength(1));
    expect(f.rpcs.single.watches, isEmpty);
  });

  test('an external Host allowlist refusal reads as no agent backends, with no alternate endpoint', () async {
    final f = _Fixture(allowed: false);
    await expectLater(f.client.agentBackends(), throwsA(isA<DshRemoteException>()
        .having((error) => error.code, 'code', 'agent-backends/unsupported')));
    expect(f.host.calls, isEmpty);
    expect(f.rpcs.single.requests.map((request) => request.$1), ['harness.remote.call']);
    expect(f.rpcs.single.requests.single.$2['endpoint'], _call);
  });

  for (final transfer in [false, true]) {
    test('a submit response over the limit never repeats dispatch: transfer=$transfer', () async {
      final f = _Fixture(transfer: transfer);
      await f.channel.create('codex', cwd: '/work');
      f.host.failure = const RemoteRpcException('RESPONSE_TOO_LARGE', 'result exceeded the Host limit after dispatch');
      await expectLater(f.channel.submit(_key, 'once', clientMessageId: 'input-1'), throwsA(isA<DshRemoteException>()
          .having((error) => error.code, 'code', 'RESPONSE_TOO_LARGE')));
      expect(f.host.submissions, 1);
      expect(f.rpcs.single.requests.any((request) => request.$1.startsWith('harness.remote.transfer.')), isFalse);
    });
  }

  for (final code in ['RPC_TIMEOUT', 'TRANSPORT_CLOSED']) {
    test('a local $code leaves submit unknown and dispatches only once', () async {
      final f = _Fixture();
      await f.channel.create('codex', cwd: '/work');
      f.host.failure = RemoteRpcException(code, 'outcome unknown', isLocal: true);
      await expectLater(f.channel.submit(_key, 'once', clientMessageId: 'input-1'), throwsA(isA<DshTransportException>()));
      expect(f.host.submissions, 1);
      expect(f.host.calls.where((request) => request['op'] == 'submit'), hasLength(1));
    });
  }

  test('watch is stream-only and call cannot be opened as a stream', () async {
    final f = _Fixture();
    final result = await f.client.rpc.callResult(_watch, const {'request': {'key': _key}});
    expect(result, isA<RpcError>().having((result) => result.error.code, 'code', 'METHOD_NOT_ALLOWED'));
    expect(f.rpcs, isEmpty);
    await expectLater(f.client.mux.open(_call, const {'request': {'op': 'list'}}).items.drain<void>(),
        throwsA(isA<DshRemoteException>().having((error) => error.code, 'code', 'METHOD_NOT_ALLOWED')));
    expect(f.rpcs.single.requests.where((request) => request.$2['endpoint'] == _call), isEmpty);
  });

  test('same-turn increments are delivered only after create returns its attachment', () async {
    final f = _Fixture(), order = <String>[];
    final sub = f.channel.pushes.listen((push) { if (push is AgentEventsPush) order.add('events'); });
    addTearDown(sub.cancel);
    f.host.afterWatch = (rpc, id) => rpc.item(id, {'op': 'events', 'key': _key, 'events': [{'type': 'notice', 'text': 'next'}]});
    await f.channel.create('codex', cwd: '/work');
    order.add('attachment');
    expect(order, ['attachment']);
    await _turn();
    expect(order, ['attachment', 'events']);
  });

  test('an open accepted before a watch refusal is attached later without opening again', () async {
    final f = _Fixture();
    f.host.watchFailure = const RemoteRpcException('METHOD_NOT_ALLOWED', 'watch endpoint is unavailable');
    await expectLater(f.channel.create('codex', cwd: '/work'), throwsA(isA<DshRemoteException>()));
    expect(f.host.opens, 1);
    f.host.watchFailure = null;
    expect((await f.channel.attach(_key)).session.key, _key);
    expect(f.host.opens, 1);
  });

  test('replaced watch late snapshots and deltas cannot reach the new observer', () async {
    final f = _Fixture(), hold = _Gate();
    f.host.holdWatch = hold;
    final seen = <String>[];
    final sub = f.channel.pushes.listen((push) {
      if (push is AgentEventsPush) seen.add(push.events.single['text']! as String);
    });
    addTearDown(sub.cancel);
    f.host.afterWatch = (rpc, id) => rpc.item(id, {'op': 'events', 'key': _key,
      'events': [{'type': 'notice', 'text': id == hold.id ? 'late' : 'current'}]});
    final first = f.channel.attach(_key);
    final rejected = expectLater(first, throwsA(isA<DshClosedException>()));
    await hold.entered.future;
    await f.channel.attach(_key);
    await rejected;
    hold.release.complete();
    await _turn();
    expect(seen, ['current']);
    expect(f.rpcs.single.watches, hasLength(1));
  });

  test('disposing during a pending watch prevents any late attachment', () async {
    final f = _Fixture(), hold = _Gate();
    f.host.holdWatch = hold;
    final pending = f.channel.attach(_key);
    final rejected = expectLater(pending, throwsA(isA<DshClosedException>()));
    await hold.entered.future;
    await f.channel.dispose();
    await rejected;
    hold.release.complete();
    await _turn();
    expect(f.rpcs.single.watches, isEmpty);
    expect(f.host.closes, 0);
  });

  for (final nextKey in [_key, 'codex/next']) {
    test('a new attachment waits for the pending channel loss notification: $nextKey', () async {
      final f = _Fixture(), order = <String>[];
      await f.channel.attach(_key);
      await f.channel.attach('codex/other');
      await _turn();
      final sub = f.channel.pushes.listen((push) {
        if (push is AgentChannelDown) order.add('down');
      });
      addTearDown(sub.cancel);
      final next = Completer<AgentAttachment>();
      // Losing one attached stream retires the other. Start the next attach
      // in that cleanup's microtask, before the deferred Down event.
      f.host.afterClose = () => scheduleMicrotask(() {
        unawaited(f.channel.attach(nextKey).then<void>((attachment) {
          order.add('attachment');
          next.complete(attachment);
        }, onError: (Object error, StackTrace stack) => next.completeError(error, stack)));
      });
      final rpc = f.rpcs.single;
      rpc.failWatch(rpc.watches.entries.singleWhere((entry) => entry.value == _key).key);
      expect((await next.future).session.key, nextKey);
      await _turn();
      expect(order, ['down', 'attachment']);
      expect(rpc.watches.values, [nextKey]);
      expect(f.host.opens, 0);
      expect(f.host.submissions, 0);
    });
  }

  test('detach invalidates an attach waiting for the channel loss notification', () async {
    final f = _Fixture();
    await f.channel.attach(_key);
    await f.channel.attach('codex/other');
    await _turn();
    final finished = Completer<void>();
    f.host.afterClose = () => scheduleMicrotask(() {
      final pending = f.channel.attach(_key);
      final rejected = expectLater(pending, throwsA(isA<DshClosedException>()));
      unawaited(() async {
        try {
          await f.channel.detach(_key);
          await rejected;
          finished.complete();
        } catch (error, stack) {
          finished.completeError(error, stack);
        }
      }());
    });
    final rpc = f.rpcs.single;
    rpc.failWatch(rpc.watches.entries.singleWhere((entry) => entry.value == _key).key);
    await finished.future;
    await _turn();
    expect(rpc.watches, isEmpty);
    expect(
      rpc.requests.where((request) =>
          request.$1 == 'harness.remote.stream.open' &&
          request.$2['endpoint'] == _watch &&
          !rpc.linkProbes.contains(request.$2['streamId'])),
      hasLength(2),
    );
    expect(f.host.opens, 0);
    expect(f.host.submissions, 0);
  });

  test('disposing while open is in flight does not start a late watch or repeat open', () async {
    final f = _Fixture(), hold = _Gate();
    f.host.holdReply = hold;
    final pending = f.channel.create('codex', cwd: '/work');
    final rejected = expectLater(pending, throwsA(isA<DshClosedException>()));
    await hold.entered.future;
    await f.channel.dispose();
    await rejected;
    hold.release.complete();
    await _turn();
    expect(f.host.opens, 1);
    expect(f.rpcs.single.watches, isEmpty);
    expect(
      f.rpcs.single.requests
          .where((request) =>
              request.$1 == 'harness.remote.call' ||
              (request.$1 == 'harness.remote.stream.open' &&
                  request.$2['endpoint'] == _watch &&
                  !f.rpcs.single.linkProbes.contains(request.$2['streamId'])))
          .map((request) => request.$1),
      ['harness.remote.call'],
    );
  });

  test('the existing agentImage API reads exact bytes by session key and image id', () async {
    final f = _Fixture();
    expect(await f.client.agentImage(_key, 'image-1'), [1, 3, 5, 7]);
    expect(f.host.imageReads, 1);
    expect(f.rpcs.single.requests.single.$2, {
      'endpoint': _image, 'payload': {'args': {'request': {'key': _key, 'id': 'image-1'}}},
    });
    expect(f.host.calls, isEmpty);
  });

  test('only the explicit image read can repeat through transfer after a Host size refusal', () async {
    final f = _Fixture(transfer: true);
    f.host.imageFailureOnce = const RemoteRpcException('RESPONSE_TOO_LARGE', 'read result exceeded direct transport');
    expect(await f.client.agentImage(_key, 'image-1'), [1, 3, 5, 7]);
    expect(f.host.imageReads, 2);
    expect(f.rpcs.single.requests.map((request) => request.$1), [
      'harness.remote.call', 'harness.remote.transfer.open', 'harness.remote.transfer.chunk',
      'harness.remote.transfer.commit', 'harness.remote.transfer.close',
    ]);
    expect(f.host.opens, 0);
    expect(f.host.submissions, 0);
  });

  test('image decoding rejects invalid base64 and both encoded and decoded oversize replies', () async {
    final f = _Fixture();
    const maxEncoded = ((25 * 1024 * 1024 + 2) ~/ 3) * 4;
    for (final encoded in ['!', 'A' * (maxEncoded + 4), 'A' * maxEncoded]) {
      f.host.imagePayload = encoded;
      await expectLater(f.client.agentImage(_key, 'image-1'), throwsA(isA<DshProtocolException>()));
    }
    expect(f.host.imageReads, 3);
  });
}

Future<void> _turn() => Future<void>.delayed(Duration.zero);

class _Gate {
  final entered = Completer<void>();
  final release = Completer<void>();
  String? id;
}

class _Fixture {
  _Fixture({bool allowed = true, bool transfer = false}) {
    final carrier = RemoteTunnelCarrier(hostId: 'one-host', open: (_) async {
      final rpc = _Rpc(host, allowed: allowed);
      rpcs.add(rpc);
      return RemoteHostSession(rpc: rpc, capabilities: [if (transfer) 'harness.remote.transfer.v1'],
          harnessVersion: '0.3.0-rc.1');
    });
    client = DshClient.withCarrier(carrier, muxOptions: const MuxOptions(
        readyTimeout: Duration(seconds: 2), retryCaps: [Duration(milliseconds: 1)]));
    channel = client.openAgentChannel();
    addTearDown(() async { await channel.dispose(); await client.close(); });
  }

  final host = _Host();
  final rpcs = <_Rpc>[];
  late final DshClient client;
  late final AgentChannel channel;
}

// A protocol-level Host sink. Real Gateway integration is in the Node engine
// fixture; this measures the actual Dart carrier and public AgentChannel.
class _Host {
  final calls = <Map<String, Object?>>[];
  final log = <Map<String, Object?>>[{'type': 'session.ready', 'sessionId': 'live'}];
  var opens = 0;
  var submissions = 0;
  var closes = 0;
  int? activeTurn;
  var imageReads = 0;
  String imagePayload = 'AQMFBw==';
  void Function()? afterOpen;
  void Function()? afterClose;
  void Function(_Rpc, String)? afterWatch;
  _Gate? holdWatch;
  _Gate? holdReply;
  RemoteRpcException? failure;
  RemoteRpcException? watchFailure;
  RemoteRpcException? imageFailureOnce;

  Map<String, Object?> snapshot([String key = _key]) => {
    'key': key, 'backendId': 'codex', 'sessionId': key.split('/').last, 'cwd': '/work',
    'status': activeTurn == null ? 'idle' : 'running', 'instanceId': _instance,
    'activeTurn': activeTurn == null ? null : {'turnToken': activeTurn},
    'capabilities': <String, Object?>{}, 'events': List<Map<String, Object?>>.of(log),
  };
}

class _Rpc implements RemoteRpcClient {
  _Rpc(this.host, {required this.allowed});
  final _Host host;
  final bool allowed;
  final requests = <(String, Map<String, Object?>)>[];
  final watches = <String, String>{};
  final linkProbes = <String>{};
  final closedStreams = <String>[];
  final _transferBytes = <int>[];
  final _done = Completer<SecureChannelClosed>();
  final _events = StreamController<RemoteEvent>.broadcast(sync: true);
  @override Future<SecureChannelClosed> get done => _done.future;
  @override Stream<RemoteEvent> get events => _events.stream;
  @override bool get isClosed => _done.isCompleted;

  void item(String id, Object? value) => _events.add(RemoteEvent('harness.remote.frame',
      {'streamId': id, 'hasValue': true, 'value': value}));

  void failWatch(String id) {
    watches.remove(id);
    _events.add(RemoteEvent('harness.remote.stream.closed', {
      'streamId': id, 'reason': 'failed', 'failure': {'code': 'watch-overflow', 'message': 'fixture watch ended'},
    }));
  }

  @override
  Future<Object?> call(String method, Object? params, {Duration? timeout}) async {
    final p = (params! as Map<String, Object?>).cast<String, Object?>();
    requests.add((method, p));
    if (method == 'harness.remote.transfer.open' || method == 'harness.remote.transfer.close') return null;
    if (method == 'harness.remote.transfer.chunk') {
      _transferBytes.addAll(base64Decode(p['data']! as String));
      return null;
    }
    if (method == 'harness.remote.transfer.commit') {
      final request = jsonDecode(utf8.decode(_transferBytes)) as Map<String, Object?>;
      expect(request['endpoint'], _image);
      return {'kind': 'inline', 'response': _imageResponse()};
    }
    if (method == 'harness.remote.stream.close') {
      final id = p['streamId']! as String;
      closedStreams.add(id); watches.remove(id);
      final afterClose = host.afterClose;
      host.afterClose = null;
      afterClose?.call();
      return null;
    }
    if (method == 'harness.remote.stream.open') {
      final id = p['streamId']! as String;
      if (p['endpoint'] == r'$events') {
        item(id, {'type': 'ready', 'clientId': 'client', 'host': {'home': '/home/host'}});
      } else {
        expect(p['endpoint'], _watch);
        if (host.watchFailure case final failure?) throw failure;
        final request = (((p['payload'] as Map<String, Object?>)['args'] as Map<String, Object?>)['request'] as Map<String, Object?>);
        final key = request['key'] as String?;
        if (key == null) {
          linkProbes.add(id);
          throw const RemoteRpcException('BAD_REQUEST', 'key is required');
        }
        watches[id] = key;
        final hold = host.holdWatch;
        host.holdWatch = null;
        if (hold != null) { hold.id = id; hold.entered.complete(); await hold.release.future; }
        item(id, {'op': 'attached', ...host.snapshot(key)});
        host.afterWatch?.call(this, id);
      }
      return null;
    }
    expect(method, 'harness.remote.call');
    if (p['endpoint'] == _image) return _imageResponse();
    expect(p['endpoint'], _call);
    if (!allowed) throw const RemoteRpcException('METHOD_NOT_ALLOWED', 'This Host does not expose the endpoint.');
    final request = (((p['payload'] as Map<String, Object?>)['args'] as Map<String, Object?>)['request'] as Map<String, Object?>).cast<String, Object?>();
    host.calls.add(request);
    final Object? result;
    switch (request['op']) {
      case 'list':
        result = {'backends': [{'id': 'codex', 'label': 'Codex', 'installed': true}], 'live': []};
      case 'sessions':
        result = {'sessions': [{'id': 'saved', 'title': 'Saved', 'cwd': '/work'}]};
      case 'open':
        host.opens++; result = host.snapshot(); host.afterOpen?.call();
      case 'submit':
        host.submissions++;
        final input = request['input']! as Map<String, Object?>;
        final event = <String, Object?>{'type': 'user.message', 'id': input['clientMessageId'], 'text': input['text'], 'source': 'user'};
        host.log.add(event);
        for (final id in watches.keys.toList()) {
          item(id, {'op': 'events', 'key': _key, 'events': [event], 'instanceId': _instance,
            'activeTurn': host.activeTurn == null ? null : {'turnToken': host.activeTurn}});
        }
        result = {'accepted': true};
      case 'cancel':
        result = {
          'cancelId': 'cancel-1',
          'target': request['target'],
          'outcome': 'skipped',
          'reason': 'target-no-longer-active',
        };
      case 'close':
        host.closes++; result = <String, Object?>{};
        for (final entry in watches.entries.toList()) {
          if (entry.value == request['key']) item(entry.key, {'op': 'closed', 'key': entry.value, 'reason': 'closed'});
        }
      default:
        throw StateError('unexpected command ${request['op']}');
    }
    if (host.failure case final failure?) throw failure;
    final hold = host.holdReply;
    host.holdReply = null;
    if (hold != null) { hold.entered.complete(); await hold.release.future; }
    return {'ok': true, 'value': {'ok': true, 'result': result}};
  }

  Object _imageResponse() {
    if (!allowed) throw const RemoteRpcException('METHOD_NOT_ALLOWED', 'This Host does not expose the endpoint.');
    host.imageReads++;
    final failure = host.imageFailureOnce;
    host.imageFailureOnce = null;
    if (failure != null) throw failure;
    return {'ok': true, 'value': {'base64': host.imagePayload}};
  }

  Future<void> drop() async {
    if (isClosed) return;
    _done.complete(const SecureChannelClosed('TRANSPORT_CLOSED', 'test link lost', retryable: true));
    await _events.close();
  }
  @override Future<void> close() async {
    if (isClosed) return;
    _done.complete(const SecureChannelClosed('CLIENT_CLOSED', 'test finished', retryable: false));
    await _events.close();
  }
  @override dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
