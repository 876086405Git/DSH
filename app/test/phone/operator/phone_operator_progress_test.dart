import 'dart:async';

import 'package:dsh_app/phone/operator/phone_operator_progress.dart';
import 'package:dsh_client/dsh_client.dart' show MuxGeneration;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('all identity fields isolate active lines and late updaters cannot clear a replacement', () async {
    const generation = MuxGeneration(7, 'local', 'home');
    final progress = PhoneOperatorProgress(generation);
    final events = <PhoneOperatorProgressEvent>[];
    final closed = Completer<void>();
    progress.events.listen(events.add, onDone: closed.complete);
    final first = progress.bind('s', 'epochA:5', 'c', 31)!;
    final other = progress.bind('s', 'epochB:5', 'c', 31)!;
    const step = (ordinal: 2, action: 'read', outcome: null);
    first(step);
    other(step);
    final saved = progress.active;
    expect(saved, hasLength(2));
    final key = saved.keys.firstWhere((k) => k.runId == 'epochA:5');
    expect(key, (generation: generation, sessionId: 's', runId: 'epochA:5', callId: 'c', taskId: 31));
    for (final wrong in [
      (generation: const MuxGeneration(7, 'remote', 'home'), sessionId: 's', runId: key.runId, callId: 'c', taskId: 31),
      (generation: generation, sessionId: 'other', runId: key.runId, callId: 'c', taskId: 31),
      (generation: generation, sessionId: 's', runId: key.runId, callId: 'c:ptc:1', taskId: 31),
      (generation: generation, sessionId: 's', runId: key.runId, callId: 'c', taskId: 32),
    ]) {
      expect(saved[wrong], isNull);
    }
    final replacement = progress.bind('s', 'epochA:5', 'c', 31)!;
    final newStep = (ordinal: 1, action: 'tap', outcome: null);
    replacement(newStep);
    first(step);
    first(null);
    expect(progress.active[key], newStep);
    expect(saved[key], step);
    progress.dispose();
    replacement(step);
    other(step);
    await closed.future;
    expect(progress.active, isEmpty);
    expect(progress.bind('s', 'r', 'c', 1), isNull);
    expect(events.where((e) => e.step == null), hasLength(3));
  });
}
