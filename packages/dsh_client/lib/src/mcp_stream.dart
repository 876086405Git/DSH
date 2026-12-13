import 'dart:async';

import 'endpoint_compat.dart';
import 'session_api.dart';

/// A missing optional export is distinct from an empty, supported snapshot.
Stream<T?> watchMcpRemote<T>(DshClient client, String endpoint, T Function(Object?) read) {
  final controller = StreamController<T?>();
  void fail(Object error, StackTrace stack) {
    if (client.isOptionalEndpointAbsent(error, endpoint)) {
      controller.add(null);
    } else {
      controller.addError(error, stack);
    }
    unawaited(controller.close());
  }

  controller.onListen = () {
    try {
      if (!client.supportsEndpoint(endpoint)) {
        controller.add(null);
        unawaited(controller.close());
        return;
      }
      final subscription = client.mux
          .open(endpoint, const {})
          .items
          .map(read)
          .listen(controller.add, onError: fail, onDone: controller.close, cancelOnError: true);
      // Own the Mux subscription directly; an idle async* await-for cannot
      // observe cancellation until another snapshot wakes it.
      controller
        ..onPause = subscription.pause
        ..onResume = subscription.resume
        ..onCancel = subscription.cancel;
    } on Object catch (error, stack) {
      fail(error, stack);
    }
  };
  return controller.stream;
}
