// Phone relay keep-alive: keeps cross-device rooms alive past `room.over` until `#finish`
// settles (and cross-device direct `talk` asks until answered), while releasing cleanly so
// connections never leak permanently.
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'hive_sample.dart';

class _Sources extends Notifier<List<HiveSource>> {
  _Sources(this._initial);

  final List<HiveSource> _initial;

  @override
  List<HiveSource> build() => _initial;

  void set(List<HiveSource> next) => state = next;
}

/// Mirrors the real dependency chain: `hiveProvider -> hiveSourcesProvider -> _hiveNodeProvider`,
/// letting tests observe whether the relay node stays continuously mounted without ever tearing down.
class _RelayHarness {
  _RelayHarness(List<HiveSource> initial) {
    holder = NotifierProvider<_Sources, List<HiveSource>>(() => _Sources(initial));
    relayNode = Provider.autoDispose<Object>((ref) {
      nodeCreates++;
      ref.onDispose(() => nodeDisposes++);
      return Object();
    });
    container = ProviderContainer(
      overrides: [
        hiveSourcesProvider.overrideWith((ref) {
          ref.watch(relayNode);
          return ref.watch(holder);
        }),
      ],
    );
  }

  late final NotifierProvider<_Sources, List<HiveSource>> holder;
  late final Provider<Object> relayNode;
  late final ProviderContainer container;
  var nodeCreates = 0;
  var nodeDisposes = 0;

  bool get relayAlive => nodeCreates > 0 && nodeDisposes == 0 && container.exists(relayNode);

  void update(List<HiveSource> next) => container.read(holder.notifier).set(next);

  void dispose() => container.dispose();
}

RoomLog _spreadEachLog({
  bool allDone = true,
  bool finished = false,
  bool closingReply = false,
  bool closingBeforeFinished = false,
  bool paused = false,
  bool spread = true,
}) {
  final log = RoomLog();
  var clock = 0;
  String put(Map<String, Object?> body) {
    final id = '${++clock}.pc.$clock';
    log.know(
      RoomRecord.fromJson({
        'id': id,
        'at': [clock, 'pc'],
        'time': hiveNow + clock * 1000,
        ...body,
      })!,
    );
    return id;
  }

  put({
    'by': 'you',
    'open': {'title': 'sync check', 'cwd': '/w', 'each': true},
  });
  put({
    'by': 'you',
    'seat': {'id': 'claude', 'agent': 'claude', 'node': 'pc', 'label': 'Claude'},
  });
  put({
    'by': 'you',
    'seat': {'id': 'dsh', 'agent': 'dsh', 'node': spread ? 'phone' : 'pc', 'label': 'DSH'},
  });
  final t1 = put({
    'by': 'you',
    'add': {'id': 't1', 'title': 'Claude', 'for': 'claude'},
  });
  final t2 = put({
    'by': 'you',
    'add': {'id': 't2', 'title': 'DSH', 'for': 'dsh'},
  });
  put({
    'by': 'claude',
    'task': 't1',
    'on': t1,
    'change': {'state': 'done', 'who': 'claude', 'result': 'pc view'},
  });
  put({
    'by': 'dsh',
    'task': 't2',
    'on': t2,
    'change': allDone ? {'state': 'done', 'who': 'dsh', 'result': 'phone view'} : {'state': 'doing', 'who': 'dsh'},
  });
  if (closingBeforeFinished) {
    if (closingReply) {
      put({
        'by': 'claude',
        'say': 'combined conclusion',
        'to': ['you'],
      });
    }
    if (finished) put({'by': 'claude', 'finished': 2});
  } else {
    if (finished) put({'by': 'claude', 'finished': 2});
    if (closingReply) {
      put({
        'by': 'claude',
        'say': 'combined conclusion',
        'to': ['you'],
      });
    }
  }
  if (paused) put({'by': 'you', 'paused': true});
  return log;
}

List<HiveSource> _twoDeviceSources({
  Map<String, RoomLog> rooms = const {},
  bool claudeBusy = false,
  bool claudeWaiting = false,
  bool dshBusy = false,
  List<HiveTalk> pcTalk = const [],
  List<HiveTalk> phoneTalk = const [],
  String? roomId,
}) => [
  HiveSource(
    host: HostRef.local,
    name: 'Phone',
    phone: true,
    view: HiveHostView(
      id: 'phone',
      name: 'Phone',
      agents: const [(id: 'dsh', label: 'DSH')],
      sessions: [hiveSession('dsh/1', room: roomId, busy: dshBusy)],
      rooms: rooms,
      talk: phoneTalk,
    ),
  ),
  HiveSource(
    host: const HostRef.ssh('pc'),
    name: 'PC',
    phone: false,
    view: HiveHostView(
      id: 'pc',
      name: 'PC',
      agents: const [(id: 'claude', label: 'Claude'), (id: 'codex', label: 'Codex')],
      sessions: [hiveSession('claude/1', room: roomId, busy: claudeBusy, waiting: claudeWaiting)],
      rooms: rooms,
      talk: pcTalk,
    ),
  ),
];

void main() {
  testWidgets(
    'cross-device each room stays kept alive across room.over -> #finish -> synthesis, then releases on closing reply',
    (tester) async {
      final h = _RelayHarness(_twoDeviceSources(rooms: {'r1': _spreadEachLog()}, roomId: 'r1'));
      addTearDown(h.dispose);

      // Open then leave the hive page: all tasks are done (room.over == true), but #finish has not fired yet.
      final sub = h.container.listen(hiveProvider, (_, _) {});
      expect(sub.read().room('r1')!.over, isTrue);
      expect(sub.read().room('r1')!.finished, isFalse);
      sub.close();
      await tester.pump(const Duration(minutes: 2));
      expect(h.relayAlive, isTrue, reason: 'must stay alive past room.over until #finish runs');

      // #finish record arrives before claude reports busy (120ms look debounce / remote wake handoff).
      h.update(_twoDeviceSources(rooms: {'r1': _spreadEachLog(finished: true)}, roomId: 'r1'));
      await tester.pump(const Duration(seconds: 2));
      expect(h.relayAlive, isTrue, reason: 'grace window bridges the gap before reviewer reports busy');

      // Reviewer reports busy during synthesis: held unconditionally even past grace duration.
      h.update(_twoDeviceSources(rooms: {'r1': _spreadEachLog(finished: true)}, roomId: 'r1', claudeBusy: true));
      await tester.pump(const Duration(minutes: 5));
      expect(h.relayAlive, isTrue, reason: 'must stay alive while reviewer is busy synthesizing');

      // Closing reply arrives and reviewer is idle: relay releases immediately.
      h.update(_twoDeviceSources(rooms: {'r1': _spreadEachLog(finished: true, closingReply: true)}, roomId: 'r1'));
      await tester.pump(const Duration(milliseconds: 1));
      expect(h.nodeDisposes, 1, reason: 'settled finished room with no active members must release relay');
      expect(h.container.exists(h.relayNode), isFalse);
    },
  );

  testWidgets('finished cross-device room with no closing reply releases after grace instead of leaking forever', (
    tester,
  ) async {
    final h = _RelayHarness(_twoDeviceSources(rooms: {'r1': _spreadEachLog(finished: true)}, roomId: 'r1'));
    addTearDown(h.dispose);

    final sub = h.container.listen(hiveProvider, (_, _) {});
    sub.close();
    await tester.pump(const Duration(seconds: 5));
    expect(h.relayAlive, isTrue);

    await tester.pump(const Duration(seconds: 15));
    expect(h.nodeDisposes, 1, reason: 'grace timer prevents permanent relay leak when reviewer says nothing');
    expect(h.container.exists(h.relayNode), isFalse);
  });

  testWidgets('paused spread room and single-device room do not hold relay keep-alive', (tester) async {
    for (final log in [_spreadEachLog(allDone: false, paused: true), _spreadEachLog(allDone: false, spread: false)]) {
      final h = _RelayHarness(_twoDeviceSources(rooms: {'r1': log}, roomId: 'r1', claudeBusy: true));
      addTearDown(h.dispose);

      final sub = h.container.listen(hiveProvider, (_, _) {});
      sub.close();
      await tester.pump(const Duration(milliseconds: 1));
      expect(h.nodeDisposes, 1);
      expect(h.container.exists(h.relayNode), isFalse);
    }
  });

  testWidgets('open cross-device talk ask keeps relay alive until answered or silent, and never leaks if withdrawn', (
    tester,
  ) async {
    const openAsk = (
      time: hiveNow,
      from: 'claude/1',
      to: 'dsh@phone',
      kind: PeerMessageKind.ask,
      text: 'check phone status',
      ask: 'a1@pc',
    );
    const reply = (
      time: hiveNow + 1000,
      from: 'dsh/1',
      to: 'claude/1@pc',
      kind: PeerMessageKind.answer,
      text: 'all green',
      ask: 'a1@pc',
    );

    final active = _RelayHarness(_twoDeviceSources(pcTalk: const [openAsk], dshBusy: true));
    addTearDown(active.dispose);

    // Leave hive page while remote agent answers cross-device talk ask: held past grace.
    final sub1 = active.container.listen(hiveProvider, (_, _) {});
    sub1.close();
    await tester.pump(const Duration(minutes: 5));
    expect(active.relayAlive, isTrue, reason: 'open cross-device talk ask with active peer must keep relay alive');

    // Once answered and both idle, relay disposes immediately.
    active.update(_twoDeviceSources(pcTalk: const [openAsk], phoneTalk: const [reply]));
    await tester.pump(const Duration(milliseconds: 1));
    expect(active.nodeDisposes, 1, reason: 'answered cross-device talk ask must release relay');
    expect(active.container.exists(active.relayNode), isFalse);

    // Withdrawn/stale cross-device ask with neither side active holds briefly for handoff then releases.
    const staleAsk = (
      time: hiveNow,
      from: 'claude/1',
      to: 'dsh/1@phone',
      kind: PeerMessageKind.ask,
      text: 'withdrawn',
      ask: 'a2@pc',
    );
    final stale = _RelayHarness(_twoDeviceSources(pcTalk: const [staleAsk]));
    addTearDown(stale.dispose);

    final sub2 = stale.container.listen(hiveProvider, (_, _) {});
    sub2.close();
    await tester.pump(const Duration(seconds: 5));
    expect(stale.relayAlive, isTrue);

    await tester.pump(const Duration(seconds: 15));
    expect(stale.nodeDisposes, 1, reason: 'stale/withdrawn cross-device talk ask must not leak forever');

    // Same-device talk ask does not need cross-device relay keep-alive.
    const localAsk = (
      time: hiveNow,
      from: 'claude/1',
      to: 'codex/1',
      kind: PeerMessageKind.ask,
      text: 'local question',
      ask: 'a9',
    );
    final local = _RelayHarness(_twoDeviceSources(pcTalk: const [localAsk], claudeBusy: true));
    addTearDown(local.dispose);

    final sub3 = local.container.listen(hiveProvider, (_, _) {});
    sub3.close();
    await tester.pump(const Duration(milliseconds: 1));
    expect(local.nodeDisposes, 1, reason: 'same-device talk ask should not hold cross-device relay');
  });

  testWidgets('unmounting a widget watching hiveProvider keeps relay alive until settled', (tester) async {
    final h = _RelayHarness(_twoDeviceSources(rooms: {'r1': _spreadEachLog()}, roomId: 'r1'));
    addTearDown(h.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: Consumer(
          builder: (_, ref, _) {
            ref.watch(hiveProvider);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(h.relayAlive, isTrue);

    // Navigate away (unmount widget watching hiveProvider) while room.over == true and #finish pending.
    await tester.pumpWidget(UncontrolledProviderScope(container: h.container, child: const SizedBox.shrink()));
    await tester.pump(const Duration(minutes: 1));
    expect(h.relayAlive, isTrue);

    // #finish completes with closing reply before finished (rooms.js order): relay disposes immediately without grace wait.
    h.update(
      _twoDeviceSources(
        rooms: {'r1': _spreadEachLog(finished: true, closingReply: true, closingBeforeFinished: true)},
        roomId: 'r1',
      ),
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(h.nodeDisposes, 1);
    expect(h.container.exists(h.relayNode), isFalse);
  });
}
