import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'hosts_state.dart';
import 'read_list_identity.dart';
import 'sessions_state.dart';

/// The drawer stays mounted when closed. Only the visible list subscribes;
/// ordinary search spans both partitions, so its view is null.
final sessionListRefreshProvider = Provider.autoDispose.family<void, SessionArchiveFilter?>((ref, view) {
  final connection = ref.watch(readListLiveConnectionProvider);
  if (connection == null || connection.kind != HostKind.relay) return;
  final client = connection.client;
  final ready = client.mux.generations.listen((_) => ref.invalidateSelf());
  ref.onDispose(() => unawaited(ready.cancel()));
  final generation = client.mux.generation;
  if (generation == null) return;

  final capabilities = client.carrier.peerCapabilities;
  final poll = capabilities?.contains('remote.session.events.v1') != true;
  final archived = view == SessionArchiveFilter.archived;
  if (!poll && !(archived && capabilities?.contains(SessionArchiveFilter.capability) == true)) return;
  // A full first read can be capped before it reaches the archived rows.
  if (archived && ref.watch(sessionsProvider.select((s) => s.isLoading))) return;

  Timer? timer;
  var listening = true;
  void refresh() {
    if (!ref.mounted || !listening || !identical(client.mux.generation, generation)) return;
    if (!identical(ref.read(readListLiveConnectionProvider), connection)) return;
    unawaited(ref.read(sessionsProvider.notifier).refreshVisible(view));
  }

  void sync() {
    timer?.cancel();
    if (!listening || WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    refresh();
    if (poll) timer = Timer.periodic(const Duration(seconds: 8), (_) => refresh());
  }

  final lifecycle = AppLifecycleListener(onStateChange: (_) => sync());
  ref.onCancel(() {
    listening = false;
    timer?.cancel();
  });
  ref.onResume(() {
    listening = true;
    scheduleMicrotask(sync);
  });
  ref.onDispose(() {
    listening = false;
    timer?.cancel();
    lifecycle.dispose();
  });
  scheduleMicrotask(sync);
});
