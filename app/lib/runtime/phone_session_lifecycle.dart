import 'dart:async';

import 'package:dsh_client/dsh_client.dart';

/// Local mux receipts are tied to the native launch observed for that mux generation.
void Function() observePhoneSessionLifecycle(
  DshMux mux,
  Future<int?> Function() readLaunch,
  Future<void> Function(int launch, String session, bool removed) report,
) {
  var disposed = false;
  MuxGeneration? generation;
  Future<int?>? launch;
  final running = <String>{};

  void sync() {
    final now = mux.generation;
    if (identical(now, generation)) return;
    generation = now;
    running.clear();
    launch = now == null ? null : readLaunch();
  }

  final states = mux.states.listen((_) => sync());
  final events = mux.hostEventReceipts.listen((receipt) async {
    if (!receipt.provenance.current) return;
    sync();
    final original = generation;
    final String session;
    final bool removed;
    switch (receipt.event) {
      case SessionStatusEvent(:final sessionId, running: final active):
        if (!active) {
          running.remove(sessionId);
          return;
        }
        if (!running.add(sessionId)) return;
        session = sessionId;
        removed = false;
      case SessionRemovedEvent(:final sessionId):
        running.remove(sessionId);
        session = sessionId;
        removed = true;
      default:
        return;
    }
    final expected = await launch;
    if (expected == null ||
        session.isEmpty ||
        disposed ||
        !identical(mux.generation, original) ||
        !receipt.provenance.current) {
      return;
    }
    await report(expected, session, removed);
  });
  sync();
  return () {
    disposed = true;
    unawaited(events.cancel());
    unawaited(states.cancel());
  };
}
