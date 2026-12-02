import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show MuxGeneration;

import 'phone_operator_loop.dart';

typedef PhoneOperatorTaskKey = ({MuxGeneration generation, String sessionId, String runId, String callId, int taskId});
typedef PhoneOperatorStepProgress = ({int ordinal, String action, PhoneOperatorOutcome? outcome});
typedef PhoneOperatorProgressEvent = ({PhoneOperatorTaskKey task, PhoneOperatorStepProgress? step});

/// Active steps from the local engine. Consumers can take a snapshot when opening an already running card.
class PhoneOperatorProgress {
  PhoneOperatorProgress(this.generation);
  final MuxGeneration generation;
  final _owners = <PhoneOperatorTaskKey, Object>{};
  final _active = <PhoneOperatorTaskKey, PhoneOperatorStepProgress>{};
  final _events = StreamController<PhoneOperatorProgressEvent>.broadcast();

  Map<PhoneOperatorTaskKey, PhoneOperatorStepProgress> get active => Map.unmodifiable(_active);
  Stream<PhoneOperatorProgressEvent> get events => _events.stream;

  /// Each admitted invocation gets its own updater. A null update releases only that invocation.
  void Function(PhoneOperatorStepProgress?)? bind(String sessionId, Object? runId, Object? callId, int taskId) {
    if (_events.isClosed ||
        taskId <= 0 ||
        sessionId.isEmpty ||
        runId is! String ||
        runId.isEmpty ||
        callId is! String ||
        callId.isEmpty) {
      return null;
    }
    final key = (generation: generation, sessionId: sessionId, runId: runId, callId: callId, taskId: taskId);
    final owner = Object();
    _clear(key);
    _owners[key] = owner;
    return (step) {
      if (!identical(_owners[key], owner)) return;
      if (step == null) {
        _owners.remove(key);
        _clear(key);
      } else {
        _active[key] = step;
        _events.add((task: key, step: step));
      }
    };
  }

  void _clear(PhoneOperatorTaskKey key) {
    if (_active.remove(key) != null) _events.add((task: key, step: null));
  }

  void dispose() {
    for (final key in _owners.keys) {
      _clear(key);
    }
    _owners.clear();
    unawaited(_events.close());
  }
}
