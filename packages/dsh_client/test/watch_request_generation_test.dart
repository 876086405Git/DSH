import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

// Synthetic protocol frames on a controlled carrier. The real SDK owns ready,
// loss, pending requests, watch delivery and transcript reduction. Fake time
// advances the default three-second request grace, not a shortened deadline.
class _Carrier extends DshCarrier {
  final links = <_Link>[];

  @override
  String get kind => 'controlled-request-generation';
  @override
  DshTracer? get tracer => null;
  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) =>
      throw StateError('unexpected unary call: $endpoint');
  @override
  Future<DshMuxLink> openLink(MuxOptions options) async {
    final link = _Link(links.length + 1);
    links.add(link);
    return link;
  }

  @override
  Future<void> close() async {}
}

class _Link implements DshMuxLink {
  _Link(this.number);
  final int number;
  late DshMuxFrameHandler frame;
  late DshMuxLossHandler lost;
  String? eventsId;
  bool closed = false;

  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) {
    frame = onFrame;
    lost = onLost;
  }

  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) {
    if (endpoint == r'$events') {
      eventsId = streamId;
      return;
    }
    expect(endpoint, 'session/follow');
    frame({
      'type': 'item',
      'streamId': streamId,
      'value': {
        'type': 'snapshot',
        'header': {'id': 'session-1', 'version': 4, 'createdAt': 0, 'isSeeded': false, 'depth': 0},
        'cursor': -1,
        'records': <Object?>[],
        'hasMore': false,
        'projections': <String, Object?>{},
      },
    });
  }

  void host(Object? value) {
    expect(closed, isFalse, reason: 'a retired physical link sends no more frames');
    frame({'type': 'item', 'streamId': eventsId!, 'value': value});
  }

  void ready() => host({
    'type': 'ready',
    'clientId': 'client-$number',
    'host': {'home': '/synthetic'},
  });

  void approval(String eventId) => host({
    'type': 'waterfall',
    'event': 'approval/request',
    'eventId': eventId,
    'agentId': 'session-1',
    'request': {'toolName': 'synthetic-tool', 'reason': 'test request'},
  });

  void lose() {
    expect(closed, isFalse);
    closed = true;
    lost(const DshCarrierLostException('physical link dropped'), null);
  }

  @override
  void cancel(String streamId) {}
  @override
  Future<void> close(int code, String reason) async => closed = true;
  @override
  void sendItem(String streamId, Object? value) {}
  @override
  void endUplink(String streamId) {}
}

// Broadcast cancellation can use a Future cached in the outer zone. Drain
// both zones, as the existing watch generation regressions do.
Future<void> _pump(FakeAsync clock) async {
  for (var turn = 0; turn < 32; turn++) {
    clock.elapse(Duration.zero);
    await Future<void>.value();
  }
}

void main() {
  for (final includeConnectionEvents in [true, false]) {
    test('a retired ready cannot retract a request (connection events: $includeConnectionEvents)', () async {
      final clock = FakeAsync();
      final carrier = _Carrier();
      final client = clock.run(
        (_) => DshClient.withCarrier(carrier, muxOptions: const MuxOptions(retryCaps: [Duration(hours: 1)])),
      );
      final transcript = ChatTranscript();
      final cancellations = <String>[];
      final errors = <Object>[];
      final sub = clock.run(
        (_) => client
            .watch('session-1', options: WatchOptions(includeConnectionEvents: includeConnectionEvents))
            .listen((event) {
              transcript.apply(event);
              if (event is HostRequestCancelledEvent) cancellations.add(event.eventId);
            }, onError: errors.add),
      );
      try {
        await _pump(clock);
        clock.run((_) {
          carrier.links.single.ready();
          carrier.links.single.approval('approval-a');
        });
        await _pump(clock);
        expect(transcript.pendingApprovals.keys, ['approval-a']);

        clock.run((_) => client.mux.reconnect());
        await _pump(clock);
        clock.run((_) {
          carrier.links.last.ready();
          carrier.links.last.approval('approval-a');
        });
        await _pump(clock);
        expect(client.mux.generation!.number, 2);
        expect(client.mux.pendingRequests, hasLength(1));

        clock.elapse(const Duration(seconds: 1));
        clock.run((_) => carrier.links.last.lose());
        await _pump(clock);
        expect(client.mux.generation, isNull);
        expect(client.mux.pendingRequests, isEmpty);
        // The request was redelivered; only its physical link was lost.
        // Its Host waterfall has not sent cancel or accepted a response.
        clock.elapse(const Duration(seconds: 3));
        await _pump(clock);
        expect(cancellations, isEmpty, reason: 'the old ready no longer proves which requests are pending');
        expect(transcript.pendingApprovals.keys, ['approval-a']);

        // A later stable generation still gets its own grace. This time the
        // Host no longer redelivers the request, so it must be retracted.
        clock.run((_) => client.mux.reconnect());
        await _pump(clock);
        clock.run((_) => carrier.links.last.ready());
        await _pump(clock);
        expect(client.mux.generation!.number, 3);
        clock.elapse(const Duration(milliseconds: 2999));
        await _pump(clock);
        expect(cancellations, isEmpty);
        clock.elapse(const Duration(milliseconds: 1));
        await _pump(clock);
        expect(cancellations, ['approval-a']);
        expect(transcript.pendingApprovals, isEmpty);
        expect(errors, isEmpty);
      } finally {
        unawaited(sub.cancel());
        unawaited(client.close());
        await _pump(clock);
      }
    });
  }

  test('a stable ready keeps redelivery and retracts only the absent request after its grace', () async {
    final clock = FakeAsync();
    final carrier = _Carrier();
    final client = clock.run(
      (_) => DshClient.withCarrier(carrier, muxOptions: const MuxOptions(retryCaps: [Duration(hours: 1)])),
    );
    final transcript = ChatTranscript();
    final cancellations = <String>[];
    final errors = <Object>[];
    final sub = clock.run(
      (_) => client.watch('session-1').listen((event) {
        transcript.apply(event);
        if (event is HostRequestCancelledEvent) cancellations.add(event.eventId);
      }, onError: errors.add),
    );
    try {
      await _pump(clock);
      clock.run((_) {
        carrier.links.single.ready();
        carrier.links.single.approval('still-pending');
        carrier.links.single.approval('settled-elsewhere');
      });
      await _pump(clock);
      clock.run((_) => client.mux.reconnect());
      await _pump(clock);
      clock.run((_) {
        carrier.links.last.ready();
        carrier.links.last.approval('still-pending');
      });
      await _pump(clock);
      clock.elapse(const Duration(milliseconds: 2999));
      await _pump(clock);
      expect(cancellations, isEmpty);
      clock.elapse(const Duration(milliseconds: 1));
      await _pump(clock);
      expect(cancellations, ['settled-elsewhere']);
      expect(transcript.pendingApprovals.keys, ['still-pending']);
      expect(errors, isEmpty);
    } finally {
      unawaited(sub.cancel());
      unawaited(client.close());
      await _pump(clock);
    }
  });
}
