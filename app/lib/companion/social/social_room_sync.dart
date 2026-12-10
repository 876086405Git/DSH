import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The ordinary room watches the controller even when its porch is closed.
void syncWhenRoomReopens(Ref ref, void Function() sync) {
  var queued = false;
  ref.onResume(() {
    if (queued) return;
    queued = true;
    // Riverpod implements read() with a temporary subscription. By the next
    // microtask that subscription has closed, while a mounted room still watches.
    scheduleMicrotask(() {
      queued = false;
      if (ref.mounted && !ref.isPaused) sync();
    });
  });
}
