import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

class _Carrier extends DshCarrier {
  final links = <_Link>[];
  final opens = <(String, String)>[];
  final cancels = <String>[];
  int unaryCalls = 0;

  @override
  String get kind => 'memory';
  @override
  DshTracer? get tracer => null;
  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    unaryCalls++;
    throw StateError('unexpected RPC: $endpoint');
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async {
    final link = _Link(this);
    links.add(link);
    return link;
  }

  @override
  Future<void> close() async {}
}

class _Link implements DshMuxLink {
  _Link(this.carrier);
  final _Carrier carrier;
  late DshMuxFrameHandler frame;
  String? eventsId;
  int readyFrames = 0;

  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) {
    frame = Zone.current.bindUnaryCallback(onFrame);
  }

  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) {
    carrier.opens.add((streamId, endpoint));
    if (endpoint == r'$events') eventsId = streamId;
  }

  void ready() {
    expect(readyFrames++, 0);
    item(eventsId!, {
      'type': 'ready',
      'clientId': 'memory-client',
      'host': {'home': '/memory'},
    });
  }

  void item(String id, Object? value) => frame({'type': 'item', 'streamId': id, 'value': value});
  @override
  void cancel(String streamId) => carrier.cancels.add(streamId);
  @override
  void sendItem(String streamId, Object? value) => throw StateError('unexpected uplink');
  @override
  void endUplink(String streamId) => throw StateError('unexpected half-close');
  @override
  Future<void> close(int code, String reason) async {}
}

class _Microtasks {
  _Microtasks() {
    zone = Zone.current.fork(
      specification: ZoneSpecification(
        scheduleMicrotask: (self, parent, target, callback) {
          final counted = active;
          if (counted) scheduled++;
          parent.scheduleMicrotask(target, () {
            if (counted) executed++;
            callback();
          });
        },
      ),
    );
  }

  late final Zone zone;
  bool active = false;
  int scheduled = 0;
  int executed = 0;

  void begin() {
    scheduled = executed = 0;
    active = true;
  }
}

// The observer stays outside the measured SDK Zone. An event-queue turn lets
// the preceding microtasks drain without counting the observer's continuations.
Future<void> _eventTurn() {
  final done = Completer<void>();
  Timer.run(done.complete);
  return done.future;
}

Future<int> _readyCost(int canceledCount) async {
  final meter = _Microtasks();
  meter.begin();
  meter.zone.run(() => scheduleMicrotask(() {}));
  await _eventTurn();
  meter.active = false;
  expect((meter.scheduled, meter.executed), (1, 1), reason: 'validate the Zone hook before measuring');

  final carrier = _Carrier();
  final client = meter.zone.run(() => DshClient.withCarrier(carrier));
  StreamSubscription<JobFrame>? sentinel;
  final errors = <Object>[];
  var canceledEvents = 0;
  try {
    // Keep the shared connection alive independently of the output-page owners.
    final anchor = meter.zone.run(() => client.mux.ready());
    await _eventTurn();
    expect(carrier.links, hasLength(1));
    final link = carrier.links.single;
    expect(link.eventsId, isNotNull);
    for (var i = 0; i < canceledCount; i++) {
      final sub = meter.zone.run(
        () => client.followJob('session-1', 'job-1').listen((_) => canceledEvents++, onError: errors.add),
      );
      await meter.zone.run(sub.cancel);
    }
    await _eventTurn();
    await _eventTurn();
    expect(client.mux.generation, isNull);
    expect(link.readyFrames, 0);
    expect(carrier.opens.map((open) => open.$2), [r'$events']);

    // Count only ready release and stable drain, after cancellation has settled.
    meter.begin();
    link.ready();
    await _eventTurn();
    final firstDrain = (meter.scheduled, meter.executed);
    await _eventTurn();
    meter.active = false;
    expect((meter.scheduled, meter.executed), firstDrain, reason: 'the ready work must have drained');
    expect(meter.executed, meter.scheduled);
    final count = meter.scheduled;
    expect((await anchor).number, 1);
    expect(carrier.opens.map((open) => open.$2), [r'$events'], reason: 'no canceled output page may open late');
    expect(canceledEvents, 0);
    expect(errors, isEmpty);
    expect(carrier.cancels, isEmpty);

    // A later output page still follows the same job through the shared mux.
    final values = <JobFrame>[];
    sentinel = meter.zone.run(() => client.followJob('session-1', 'job-1').listen(values.add, onError: errors.add));
    await _eventTurn();
    expect(carrier.opens.map((open) => open.$2), [r'$events', 'job/follow']);
    final id = carrier.opens.last.$1;
    link.item(id, {
      'type': 'opened',
      'job': {'id': 'job-1', 'kind': 'bash', 'label': 'memory job', 'status': 'running'},
    });
    await _eventTurn();
    expect(values, [isA<JobOpened>().having((frame) => frame.job.id, 'job id', 'job-1')]);
    await meter.zone.run(sentinel!.cancel);
    sentinel = null;
    await _eventTurn();
    expect(carrier.cancels, [id]);
    expect(carrier.opens, hasLength(2));
    expect(carrier.links, hasLength(1));
    expect(link.readyFrames, 1);
    expect(carrier.unaryCalls, 0);
    expect(errors, isEmpty);
    return count;
  } finally {
    meter.active = false;
    if (sentinel != null) await meter.zone.run(sentinel.cancel);
    await meter.zone.run(client.close);
    await _eventTurn();
  }
}

void main() {
  test('canceling a job output watch retires its own ready work', () async {
    final baseline = await _readyCost(0);
    final canceled = await _readyCost(32);
    print('job/follow ready microtasks: 0 canceled=$baseline; 32 canceled=$canceled');
    expect(canceled, baseline, reason: 'ready must not resume already canceled output-page owners');
  });
}
