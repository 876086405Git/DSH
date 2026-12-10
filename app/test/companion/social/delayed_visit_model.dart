import 'dart:async';

import 'package:dsh_app/companion/social/diplomatic_runner.dart';

/// Holds the real diplomatic runner's first transport response past cancellation.
class DelayedVisitModel {
  final started = Completer<void>();
  final reply = Completer<String>();
  bool cancelled = false;
  int calls = 0;

  late final runner = DiplomaticRunner(({required system, required input, required maxTokens, cancelled}) {
    calls++;
    if (!started.isCompleted) started.complete();
    if (cancelled != null) {
      unawaited(cancelled.then<void>((_) => this.cancelled = true));
    }
    return reply.future;
  }, () => 'zh');
}
