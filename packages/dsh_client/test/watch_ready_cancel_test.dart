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

Stream<Object?> _watch(DshClient client, String endpoint) =>
    endpoint == 'session/follow' ? client.watch('session-1') : client.watchWorkspaces();

Future<int> _readyCost(String endpoint, int canceledCount) async {
  final meter = _Microtasks();
  meter.begin();
  meter.zone.run(() => scheduleMicrotask(() {}));
  await _eventTurn();
  meter.active = false;
  expect((meter.scheduled, meter.executed), (1, 1), reason: 'validate the Zone hook before measuring');

  final carrier = _Carrier();
  final client = meter.zone.run(() => DshClient.withCarrier(carrier));
  StreamSubscription<Object?>? sentinel;
  final errors = <Object>[];
  var canceledEvents = 0;
  try {
    // The same public anchor starts the mux for both 0 and 32 canceled watches.
    final anchor = meter.zone.run(() => client.mux.ready());
    await _eventTurn();
    expect(carrier.links, hasLength(1));
    final link = carrier.links.single;
    expect(link.eventsId, isNotNull);
    for (var i = 0; i < canceledCount; i++) {
      final sub = meter.zone.run(() => _watch(client, endpoint).listen((_) => canceledEvents++, onError: errors.add));
      await meter.zone.run(sub.cancel);
    }
    await _eventTurn();
    await _eventTurn();
    expect(client.mux.generation, isNull);
    expect(link.readyFrames, 0);
    expect(carrier.opens.map((open) => open.$2), [r'$events']);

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
    expect(carrier.opens.map((open) => open.$2), [r'$events'], reason: 'no canceled watch may open late');
    expect(canceledEvents, 0);
    expect(errors, isEmpty);
    expect(carrier.cancels, isEmpty);

    // A later live owner must still use the same shared mux successfully.
    final values = <Object?>[];
    sentinel = meter.zone.run(() => _watch(client, endpoint).listen(values.add, onError: errors.add));
    await _eventTurn();
    expect(carrier.opens.map((open) => open.$2), [r'$events', endpoint]);
    final id = carrier.opens.last.$1;
    link.item(
      id,
      endpoint == 'session/follow'
          ? {
              'type': 'snapshot',
              'header': {'version': 4, 'id': 'session-1', 'createdAt': 0, 'cwd': '/memory'},
              'cursor': -1,
              'records': <Object?>[],
              'hasMore': false,
              'projections': {'asOfSeq': -1, 'values': <String, Object?>{}},
              'assistantStream': {'revision': 0},
            }
          : {
              'type': 'baseline',
              'value': {'items': <Object?>[], 'archivedSessionIds': <String>[], 'pinnedSessionIds': <String>[]},
            },
    );
    await _eventTurn();
    expect(values, hasLength(1));
    expect(values.single, endpoint == 'session/follow' ? isA<SessionSnapshotEvent>() : isA<WorkspaceBaseline>());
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
  for (final endpoint in ['session/follow', 'workspace/follow']) {
    test('$endpoint cancellation retires pending ready work without stopping the shared mux', () async {
      final baseline = await _readyCost(endpoint, 0);
      final canceled = await _readyCost(endpoint, 32);
      print('$endpoint ready microtasks: 0 canceled=$baseline; 32 canceled=$canceled');
      expect(canceled, baseline, reason: 'ready must not resume already canceled watches');
    });
  }
}
