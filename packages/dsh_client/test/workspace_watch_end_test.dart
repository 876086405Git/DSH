import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

// Only the transport is controlled. Logical end and loss pass through the real
// mux before reaching watchWorkspace, as they do when a Host service unloads.
class _Carrier extends DshCarrier {
  final links = <_Link>[];
  var closed = false;

  @override
  String get kind => 'memory';
  @override
  DshTracer? get tracer => null;
  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async =>
      throw StateError('unexpected RPC: $endpoint');
  @override
  Future<DshMuxLink> openLink(MuxOptions options) async {
    final link = _Link();
    links.add(link);
    return link;
  }

  @override
  Future<void> close() async => closed = true;
}

class _Link implements DshMuxLink {
  late DshMuxFrameHandler frame;
  late DshMuxLossHandler lost;
  final opened = <(String, String)>[];
  final cancelled = <String>[];
  var closed = false;

  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) {
    frame = onFrame;
    lost = onLost;
  }

  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) => opened.add((streamId, endpoint));
  String idOf(String endpoint) => opened.lastWhere((entry) => entry.$2 == endpoint).$1;
  void ready() => item(idOf(r'$events'), {
    'type': 'ready',
    'clientId': 'memory-client',
    'host': {'home': '/memory'},
  });
  void item(String id, Object? value) => frame({'type': 'item', 'streamId': id, 'value': value});
  void end(String id) => frame({'type': 'end', 'streamId': id});
  void refuse(String id) => frame({
    'type': 'error',
    'streamId': id,
    'error': {'code': 'workspace-file/watch-unsupported', 'message': 'watch unavailable'},
  });
  void lose() => lost(const DshCarrierLostException('memory link lost'), null);
  @override
  void cancel(String streamId) => cancelled.add(streamId);
  @override
  void sendItem(String streamId, Object? value) => throw StateError('unexpected uplink');
  @override
  void endUplink(String streamId) => throw StateError('unexpected half-close');
  @override
  Future<void> close(int code, String reason) async => closed = true;
}

Future<void> _drain() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

Future<_Link> _connect(DshClient client, _Carrier carrier) async {
  final ready = client.mux.ready();
  await _drain();
  final link = carrier.links.single;
  link.ready();
  await ready;
  await _drain();
  return link;
}

void main() {
  test('normal workspace end completes its owner without closing the shared mux', () async {
    final carrier = _Carrier();
    final client = DshClient.withCarrier(carrier);
    final frames = <DshWorkspaceWatchFrame>[];
    final errors = <Object>[];
    var done = 0;
    StreamSubscription<DshWorkspaceWatchFrame>? watch;
    StreamSubscription<DshWorkspaceWatchFrame>? next;
    try {
      final link = await _connect(client, carrier);
      watch = client.watchWorkspace('session-1', '').listen(frames.add, onError: errors.add, onDone: () => done++);
      final id = link.idOf('workspaceFiles/changes');
      link.item(id, {'kind': 'ready'});
      link.end(id);
      await _drain();
      print('normal end: frames=${frames.length}, errors=${errors.length}, done=$done');
      expect(frames, [isA<DshWorkspaceWatchReady>()]);
      expect(errors, isEmpty);
      expect(done, 1, reason: 'the App owner needs done to start its existing polling fallback');
      expect(client.mux.state, DshConnectionState.connected);
      expect(link.closed, isFalse);
      expect(carrier.closed, isFalse);

      final nextFrames = <DshWorkspaceWatchFrame>[];
      next = client.watchWorkspace('session-1', 'next').listen(nextFrames.add, onError: errors.add);
      final nextId = link.idOf('workspaceFiles/changes');
      expect(nextId, isNot(id));
      link.item(nextId, {'kind': 'ready'});
      await _drain();
      expect(nextFrames, [isA<DshWorkspaceWatchReady>()]);
      expect(errors, isEmpty);
      expect(link.cancelled, isEmpty);
    } finally {
      await next?.cancel();
      await watch?.cancel();
      await client.close();
      await _drain();
    }
  });

  test('loss reopens on the next generation and closed keeps its existing error path', () async {
    final carrier = _Carrier();
    final client = DshClient.withCarrier(carrier, muxOptions: const MuxOptions(retryCaps: [Duration.zero]));
    final frames = <DshWorkspaceWatchFrame>[];
    final errors = <Object>[];
    var done = 0;
    StreamSubscription<DshWorkspaceWatchFrame>? watch;
    try {
      final link = await _connect(client, carrier);
      watch = client.watchWorkspace('session-1', '.').listen(frames.add, onError: errors.add, onDone: () => done++);
      link.item(link.idOf('workspaceFiles/changes'), {'kind': 'ready'});
      await _drain();
      link.lose();
      await _drain();
      expect(done, 0);
      expect(errors, isEmpty);
      expect(carrier.links, hasLength(2));
      final successor = carrier.links.last;
      successor.ready();
      await _drain();
      successor.item(successor.idOf('workspaceFiles/changes'), {'kind': 'ready'});
      await _drain();
      expect(frames, [isA<DshWorkspaceWatchReady>(), isA<DshWorkspaceWatchReady>()]);
      expect(done, 0);
      expect(errors, isEmpty);
      await client.close();
      await _drain();
      print('loss/closed: frames=${frames.length}, errors=${errors.length}, done=$done, links=${carrier.links.length}');
      expect(done, 0, reason: 'DshClosedException must not be treated as a normal logical end');
      expect(errors, isEmpty);
    } finally {
      await watch?.cancel();
      await client.close();
      await _drain();
    }
  });

  test('Host refusal still forwards its error and completes the workspace watch', () async {
    final carrier = _Carrier();
    final client = DshClient.withCarrier(carrier);
    final errors = <Object>[];
    var done = 0;
    StreamSubscription<DshWorkspaceWatchFrame>? watch;
    try {
      final link = await _connect(client, carrier);
      watch = client.watchWorkspace('session-1', '.').listen((_) {}, onError: errors.add, onDone: () => done++);
      link.refuse(link.idOf('workspaceFiles/changes'));
      await _drain();
      print('Host refusal: errors=${errors.length}, done=$done');
      expect(
        errors.single,
        isA<DshRemoteException>().having((e) => e.code, 'code', 'workspace-file/watch-unsupported'),
      );
      expect(done, 1);
      expect(client.mux.state, DshConnectionState.connected);
    } finally {
      await watch?.cancel();
      await client.close();
      await _drain();
    }
  });
}
