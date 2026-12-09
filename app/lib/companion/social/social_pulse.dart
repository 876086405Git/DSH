import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'companion_social_controller.dart';
import 'social_client.dart';
import 'social_pulse_cadence.dart';
import 'social_store.dart';
import 'social_types.dart';

/// The Ocean Pulse while [enabled]: a count every few minutes in the
/// foreground. It posts the anonymous heartbeat only while [heartbeat] holds;
/// otherwise it just reads the count.
Stream<OceanPulse?> watchSocialPulse(
  Ref ref, {
  required bool Function() enabled,
  bool Function() heartbeat = _always,
}) {
  final output = StreamController<OceanPulse?>();
  final client = ref.read(socialClientProvider);
  final store = ref.read(socialStoreProvider.future);
  final now = ref.read(socialNowProvider);
  final cadence = ref.read(socialPulseCadenceProvider);
  var active = true;
  var listening = true;
  var generation = 0;
  Timer? timer;
  bool foreground() {
    final phase = WidgetsBinding.instance.lifecycleState;
    return phase == null || phase == AppLifecycleState.resumed;
  }

  Future<void> refresh() async {
    final epoch = ++generation;
    timer?.cancel();
    bool current() => active && ref.mounted && listening && foreground() && epoch == generation && enabled();
    if (!current()) {
      if (active && listening && !foreground()) output.add(null);
      return;
    }
    var reserved = false;
    try {
      final db = await store;
      if (!current()) return;
      final beat = heartbeat();
      final post = beat && cadence.reserveFor(db, now());
      reserved = beat;
      final count = await client.pulse(heartbeat: post);
      if (current()) output.add(count);
    } on Object {
      if (current()) output.add(null);
    } finally {
      if (current()) timer = Timer(reserved ? cadence.remaining : SocialStore.pulseInterval, refresh);
    }
  }

  void pause() {
    generation++;
    timer?.cancel();
  }

  final lifecycle = AppLifecycleListener(
    onStateChange: (_) {
      if (foreground()) {
        unawaited(refresh());
      } else {
        pause();
        if (active) output.add(null);
      }
    },
  );
  ref.onCancel(() {
    listening = false;
    pause();
  });
  ref.onResume(() {
    listening = true;
    unawaited(refresh());
  });
  ref.onDispose(() {
    active = false;
    pause();
    lifecycle.dispose();
    unawaited(output.close());
  });
  unawaited(refresh());
  return output.stream;
}

bool _always() => true;
