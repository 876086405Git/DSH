import 'dart:async';
import 'dart:io';

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/session_control_stream.dart';
import 'package:dsh_app/state/session_detail_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/dsh_client/test/support/fake_dsh.dart';
import 'support/session_sync_host.dart' show HeldReplyCarrier, RealSyncHttp, ReplyHold, waitSync;

Map<String, Object?> projection(int seq, int? ending, {bool absent = false}) => {
  'asOfSeq': seq,
  'values': {if (!absent) 'conversationContinuation': ending},
};

Map<String, Object?> snapshot(String id, Map<String, Object?> projections) => {
  'type': 'snapshot',
  'header': {'version': 4, 'id': id, 'createdAt': 1000, 'cwd': '/probe', 'isSeeded': false},
  'cursor': 1,
  'records': <Object?>[],
  'hasMore': false,
  'projections': projections,
  'assistantStream': {'revision': 0},
};

const _muxOptions = MuxOptions(
  readyTimeout: Duration(seconds: 2),
  retryCaps: [Duration(milliseconds: 20)],
);

// Only the normal-done case retires the public control stream through this
// passive lifecycle wrapper. Its frames still use the real HTTP/Mux client.
class _CompletableControlClient extends DshClient {
  _CompletableControlClient(super.carrier) : super.withCarrier(muxOptions: _muxOptions);
  bool finishControl = false;
  @override
  Stream<SessionControlUpdate> watchSessionControl() =>
    super.watchSessionControl().takeWhile((_) => !finishControl);
}

class _Peer {
  _Peer(this.host, this.client, this.hold);
  final FakeDsh host;
  final DshClient client;
  final ReplyHold hold;
  final controls = <({FakeMuxSocket socket, String id})>[];
  final follows = <({FakeMuxSocket socket, String id, String sessionId})>[];
  final seeds = <String, Map<String, Object?>>{
    'S': projection(10, 10),
    'fork': projection(0, null, absent: true),
  };
  final residents = <String, Map<String, Object?>>{
    'S': projection(10, 10),
    'fork': projection(0, null, absent: true),
  };
  bool automaticBaseline = true;
  bool automaticFollow = true;

  static Future<_Peer> start({bool completableControl = false}) async {
    final host = await FakeDsh.start();
    final connection = DshConnection(host.baseUri);
    await connection.login(FakeDsh.token);
    final hold = ReplyHold();
    final transport = HeldReplyCarrier(DshHttpCarrier(connection), hold);
    final client = completableControl
      ? _CompletableControlClient(transport)
      : DshClient.withCarrier(transport, muxOptions: _muxOptions);
    final peer = _Peer(host, client, hold);
    host.handlers['session/projections'] = (args) => {
      'ok': true,
      'value': peer.seeds[(args['request'] as Map)['sessionId']],
    };
    host.handlers['session/page'] = (_) => {
      'ok': true, 'value': {'records': <Object?>[], 'hasMore': false},
    };
    host.handlers['session/prompt'] = (_) => {'ok': true, 'value': {'accepted': true}};
    host.handlers['session/fork'] = (_) => {'ok': true, 'value': {'sessionId': 'fork'}};
    host.onOpen = (socket, id, endpoint, payload) {
      if (endpoint == 'job/list') return;
      if (endpoint == 'session/control') {
        peer.controls.add((socket: socket, id: id));
        if (peer.automaticBaseline) {
          socket.item(id, {'type': 'baseline', 'value': {'projections': peer.residents}});
        }
        return;
      }
      if (endpoint == 'session/follow') {
        final address = ((payload['args'] as Map)['request'] as Map)['address'] as Map;
        final sessionId = address['sessionId']! as String;
        peer.follows.add((socket: socket, id: id, sessionId: sessionId));
        if (peer.automaticFollow) socket.item(id, snapshot(sessionId, projection(1, 1)));
        return;
      }
      throw StateError('Unexpected stream $endpoint');
    };
    await client.mux.ready();
    return peer;
  }

  void baseline(Map<String, Map<String, Object?>> values) {
    final stream = controls.last;
    stream.socket.item(stream.id, {'type': 'baseline', 'value': {'projections': values}});
  }

  void changes(int seq, List<Map<String, Object?>> changes, {String sessionId = 'S'}) {
    final stream = controls.last;
    stream.socket.item(stream.id, {
      'type': 'projection', 'sessionId': sessionId, 'seq': seq, 'changes': changes,
    });
  }

  void ending(int seq, int? value, {String sessionId = 'S'}) =>
    changes(seq, [{'key': 'conversationContinuation', 'val': value}], sessionId: sessionId);

  void failControl(String code) {
    final stream = controls.last;
    stream.socket.send({
      'type': 'error', 'streamId': stream.id,
      'error': {'code': code, 'message': 'controlled stream loss', 'details': {}},
    });
  }

  Future<void> close() async {
    hold.finish();
    await client.close();
    await host.close();
  }
}

class _Probe {
  _Probe(this.peer) : container = ProviderContainer(overrides: [
    activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: peer.client, isLocal: true))),
  ]) {
    container.listen(chatProvider('S'), (_, _) {}, fireImmediately: true);
  }
  final _Peer peer;
  final ProviderContainer container;
  ChatState get state => container.read(chatProvider('S'));
  ChatController get chat => container.read(chatProvider('S').notifier);
  int? get ending => state.conversationContinuation;

  Future<void> ready() => waitSync(() => state.controlReady, 'actual follow snapshot');
  Future<void> value(int? expected) => waitSync(() => ending == expected, 'live continuation $expected');

  Future<void> select(_Peer next) async {
    container.updateOverrides([
      activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: next.client, isLocal: true))),
    ]);
    container.read(chatProvider('S'));
    await container.pump();
    await ready();
  }

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
      await container.pump();
    }
  }

  void dispose() => container.dispose();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> scenario(Future<void> Function(_Peer, _Probe) body,
      {void Function(_Peer)? prepare, bool waitForSnapshot = true, bool completableControl = false}) =>
    HttpOverrides.runWithHttpOverrides(() async {
      final peer = await _Peer.start(completableControl: completableControl);
      prepare?.call(peer);
      final probe = _Probe(peer);
      try {
        await waitSync(() => peer.controls.isNotEmpty && peer.follows.isNotEmpty, 'real control and follow streams');
        if (waitForSnapshot) await probe.ready();
        await body(peer, probe);
      } finally {
        probe.dispose();
        await peer.close();
      }
    }, RealSyncHttp());

  test('live same-sequence keys update ChatState without restarting follow', () =>
    scenario((peer, probe) async {
      await probe.value(10);
      final opens = peer.follows.length;
      peer.changes(11, [
        {'key': 'plan', 'val': {'active': true, 'pending': false}},
        {'key': 'conversationContinuation', 'val': 11},
      ]);
      await probe.value(11);
      expect(probe.container.read(sessionPanelsProvider('S')).planActive, isTrue);
      peer.changes(12, [{'key': 'plan', 'val': {'active': false, 'pending': false}}]);
      await waitSync(() => !probe.container.read(sessionPanelsProvider('S')).planActive, 'unrelated delta');
      expect(probe.ending, 11, reason: 'an absent delta key is unchanged');
      peer.ending(13, null);
      await probe.value(null);
      peer.ending(12, 12);
      await probe.settle();
      expect(probe.ending, isNull, reason: 'an older delta cannot resurrect eligibility');
      expect(peer.follows, hasLength(opens));
      expect(peer.controls, hasLength(1));
    }));

  test('complete old-Host baselines and explicit null clear existing eligibility', () =>
    scenario((peer, probe) async {
      await probe.value(10);
      peer.baseline({'S': projection(14, null, absent: true)});
      await probe.value(null);
      peer.ending(15, 15);
      await probe.value(15);
      peer.baseline({'S': projection(16, null)});
      await probe.value(null);
      expect(probe.chat.projections.conversationContinuation, 1,
        reason: 'follow history is deliberately older; it is not the live action source');
    }));

  test('a delayed follow snapshot cannot overwrite newer control eligibility', () =>
    scenario((peer, probe) async {
      peer.ending(12, 12);
      await waitSync(() => probe.container.read(sessionPanelsProvider('S')).conversationContinuation == 12,
        'control delta before follow');
      expect(probe.ending, isNull, reason: 'the conversation is not yet synchronized');
      final follow = peer.follows.single;
      follow.socket.item(follow.id, snapshot('S', projection(1, 1)));
      await probe.ready();
      await probe.value(12);
      expect(probe.chat.projections.conversationContinuation, 1);
      expect(peer.follows, hasLength(1));
    }, prepare: (peer) => peer.automaticFollow = false, waitForSnapshot: false));

  test('a cold baseline clears retry eligibility before its current seed resolves', () =>
    scenario((peer, probe) async {
      await probe.value(10);
      peer.seeds['S'] = projection(20, 20);
      peer.hold.arm('session/projections');
      peer.baseline({});
      await peer.hold.received!.future;
      await probe.value(null);
      peer.hold.finish();
      await probe.value(20);
    }));

  for (final code in ['RPC_TIMEOUT', 'gateway/forbidden']) {
    test('control loss clears eligibility while the same mux remains connected: $code', () =>
      scenario((peer, probe) async {
        final originalDelay = SessionControlHub.retryBaseDelay;
        SessionControlHub.retryBaseDelay = const Duration(milliseconds: 50);
        try {
          await probe.value(10);
          final generation = peer.client.mux.generation;
          final followCount = peer.follows.length;
          peer.automaticBaseline = false;
          peer.failControl(code);
          await probe.value(null);
          expect(peer.client.mux.state, DshConnectionState.connected);
          expect(peer.client.mux.generation, same(generation));
          expect(peer.follows, hasLength(followCount));
          if (code == 'RPC_TIMEOUT') {
            await waitSync(() => peer.controls.length == 2, 'retried control on the same mux');
            peer.baseline({'S': projection(20, 20)});
            await probe.value(20);
            await probe.settle();
            expect(probe.ending, 20, reason: 'an old reset microtask cannot clear the new baseline');
          }
        } finally {
          SessionControlHub.retryBaseDelay = originalDelay;
        }
      }));
  }

  test('a high-sequence old-host seed cannot alter the replacement host with the same session id', () =>
    scenario((peer, probe) async {
      await peer.hold.received!.future;
      await probe.value(10);
      final next = await _Peer.start();
      addTearDown(next.close);
      next.seeds['S'] = next.residents['S'] = projection(3, 3);
      await probe.select(next);
      await probe.value(3);
      peer.hold.finish();
      await probe.settle();
      expect(probe.ending, 3);
    }, prepare: (peer) {
      peer.seeds['S'] = projection(100, 100);
      peer.hold.arm('session/projections');
    }));

  test('an old seed cannot fill the next mux generation before its baseline', () =>
    scenario((peer, probe) async {
      await peer.hold.received!.future;
      await probe.value(10);
      final generation = peer.client.mux.generation;
      peer.automaticBaseline = false;
      peer.seeds['S'] = projection(4, 4);
      await peer.host.sockets.last.ws.close(1001, 'controlled reconnect');
      await waitSync(() => peer.client.mux.generation != null &&
        !identical(peer.client.mux.generation, generation) && peer.controls.length == 2, 'new mux');
      await probe.ready();
      peer.hold.finish();
      await probe.settle();
      expect(probe.ending, isNull);
      peer.baseline({'S': projection(4, 4)});
      await probe.value(4);
    }, prepare: (peer) {
      peer.seeds['S'] = projection(100, 100);
      peer.hold.arm('session/projections');
    }));

  test('a fork uses its own controller and capability instead of the parent continuation', () =>
    scenario((peer, probe) async {
      await probe.value(10);
      final child = await peer.client.forkSession('S');
      final subscription = probe.container.listen(chatProvider(child), (_, _) {});
      try {
        await waitSync(() => probe.container.read(chatProvider(child)).controlReady, 'fork follow');
        await probe.settle();
        expect(probe.container.read(chatProvider(child)).conversationContinuation, isNull);
        expect(probe.ending, 10);
        expect(peer.controls, hasLength(1), reason: 'both sessions share the existing hub');
      } finally {
        subscription.close();
      }
    }));

  test('model copy and rollback paths keep the live continuation field', () =>
    scenario((peer, probe) async {
      await probe.value(10);
      peer.host.handlers['session/selectModel'] = (args) => {
        'ok': true, 'value': {'selected': (args['request'] as Map)},
      };
      expect(await probe.chat.setModel(const ModelSelection(provider: 'test', model: 'ok')), isTrue);
      expect(probe.ending, 10);
      peer.host.handlers['session/selectModel'] = (_) => {
        'ok': false, 'error': {'code': 'gateway/internal', 'message': 'controlled model refusal', 'details': {}},
      };
      expect(await probe.chat.setModel(const ModelSelection(provider: 'test', model: 'bad')), isFalse);
      expect(probe.ending, 10);
    }));

  test('one reset listener throwing does not retain another listener action state', () async {
    final finished = Completer<void>();
    final errors = <Object>[];
    runZonedGuarded(() {
      unawaited(() async {
        try {
          await scenario((peer, probe) async {
            await probe.value(10);
            final hub = probe.container.read(sessionControlHubProvider(peer.client));
            var healthyResets = 0;
            var retiredResets = 0;
            final retired = hub.subscribe('S', (_) {}, onReset: () { retiredResets++; });
            retired();
            final bad = hub.subscribe('S', (_) {}, onReset: () => throw StateError('controlled reset callback'));
            final healthy = hub.subscribe('S', (_) {}, onReset: () { healthyResets++; });
            try {
              peer.failControl('gateway/forbidden');
              await probe.value(null);
              await waitSync(() => healthyResets > 0 && errors.isNotEmpty, 'all reset listeners and zone report');
              expect(healthyResets, 1);
              expect(retiredResets, 0);
              expect(errors, hasLength(1));
              expect(errors.single, isA<StateError>());
            } finally {
              bad();
              healthy();
            }
          });
          finished.complete();
        } catch (error, stack) {
          finished.completeError(error, stack);
        }
      }());
    }, (error, _) { errors.add(error); });
    await finished.future;
  });

  test('WS refusal keeps read-only HTTP panels but cannot enable continuation', () =>
    scenario((peer, probe) async {
      await probe.value(10);
      peer.seeds['late'] = {
        'asOfSeq': 30,
        'values': {
          'conversationContinuation': 30,
          'goal': {'goal': {'objective': 'HTTP still works', 'phase': 'active'}},
          'plan': {'active': true, 'pending': false},
          'todos': [{'content': 'HTTP todo', 'status': 'pending'}],
        },
      };
      peer.host
        ..rejectWebSocket = true
        ..rejectedWebSocketStatus = 503;
      await peer.host.sockets.last.ws.close(1001, 'controlled WS refusal');
      await waitSync(() => peer.client.mux.state != DshConnectionState.connected, 'WS unavailable');
      final subscription = probe.container.listen(sessionPanelsProvider('late'), (_, _) {});
      try {
        await waitSync(() => probe.container.read(sessionPanelsProvider('late')).goal?.objective == 'HTTP still works',
          'read-only panel seed over the actual live HTTP carrier');
        final panels = probe.container.read(sessionPanelsProvider('late'));
        expect(panels.planActive, isTrue);
        expect(panels.todos!.single.content, 'HTTP todo');
        expect(panels.conversationContinuation, isNull);
      } finally {
        subscription.close();
      }
    }));

  test('a retired seed cannot clear a fresh first baseline after control loss', () =>
    scenario((peer, probe) async {
      await peer.hold.received!.future;
      final originalDelay = SessionControlHub.retryBaseDelay;
      SessionControlHub.retryBaseDelay = const Duration(milliseconds: 50);
      try {
        peer.failControl('RPC_TIMEOUT');
        await waitSync(() => peer.controls.length == 2, 'same-mux control reopened');
        peer.baseline({'S': projection(20, 20)});
        await probe.value(20);
        peer.hold.finish();
        await probe.settle();
        expect(probe.ending, 20, reason: 'a seed from the lost cut has no authority over the action field');
      } finally {
        SessionControlHub.retryBaseDelay = originalDelay;
      }
    }, prepare: (peer) {
      peer.automaticBaseline = false;
      peer.seeds['S'] = projection(100, 100);
      peer.hold.arm('session/projections');
    }));

  for (final ending in ['gateway/forbidden', 'normal-done', 'RPC_TIMEOUT']) {
    test('reset re-entry observes the committed blocked/backoff policy: $ending', () =>
      scenario((peer, probe) async {
        await probe.value(10);
        final originalDelay = SessionControlHub.retryBaseDelay;
        SessionControlHub.retryBaseDelay = const Duration(milliseconds: 250);
        final hub = probe.container.read(sessionControlHubProvider(peer.client));
        var resets = 0;
        void Function()? reentrant;
        final elapsed = Stopwatch();
        final cancel = hub.subscribe('S', (_) {}, onReset: () {
          if (resets++ > 0) return;
          elapsed.start();
          reentrant = hub.subscribe('S', (_) {});
        });
        try {
          peer.automaticBaseline = false;
          if (ending == 'normal-done') {
            (peer.client as _CompletableControlClient).finishControl = true;
            peer.changes(11, [{'key': 'plan', 'val': {'active': true, 'pending': false}}]);
          } else {
            peer.failControl(ending);
          }
          await waitSync(() => resets > 0, 'reset with one reentrant subscribe');
          await probe.value(null);
          expect(peer.client.mux.state, DshConnectionState.connected);
          if (ending == 'RPC_TIMEOUT') {
            await waitSync(() => peer.controls.length == 2, 'one retry after its backoff');
            expect(elapsed.elapsedMilliseconds, greaterThanOrEqualTo(200),
              reason: 'reentrant subscribe must not bypass the booked 250ms retry');
          } else {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            expect(peer.controls, hasLength(1), reason: 'the non-retryable control stream stays blocked');
          }
          expect(peer.follows, hasLength(1));
        } finally {
          cancel();
          reentrant?.call();
          SessionControlHub.retryBaseDelay = originalDelay;
        }
      }, completableControl: ending == 'normal-done'));
  }
}
