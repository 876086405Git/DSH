// Whether this phone's Root is unlocked: only by a plugin enabled on the
// phone's own engine, never by the active (possibly remote) Host. The native
// gate scans the engine's profile on disk and is the only source of truth;
// Flutter just asks it to look again when something may have changed.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../root/root_channel.dart';
import 'android_features.dart';
import 'connection_state.dart';
import 'plugins_state.dart' show localSafeModeProvider;

export '../root/root_channel.dart'
    show RootActionResult, RootApprovalPolicy, RootAuditEntry, RootChannel, RootGateStatus;

final rootChannelProvider = Provider<RootChannel>((ref) => const RootChannel());

/// The latest native gate status; null until the first answer (locked).
final localRootStateProvider = NotifierProvider<LocalRootController, RootGateStatus?>(LocalRootController.new);

class LocalRootController extends Notifier<RootGateStatus?> {
  @override
  RootGateStatus? build() => null;

  /// An answer older than the one shown (a slow `refreshGate` overtaken by
  /// an event) is dropped.
  void apply(RootGateStatus next) {
    final current = state;
    if (current != null && next.revision < current.revision) return;
    state = next;
  }
}

/// Android, not in safe mode, and the native gate says a `host-root` plugin
/// is enabled. False until the gate has answered.
final localRootUnlockedProvider = Provider<bool>((ref) {
  if (ref.watch(operatingSystemProvider) != 'android' || ref.watch(localSafeModeProvider)) return false;
  final status = ref.watch(localRootStateProvider);
  return status != null && status.unlocked && !status.safeModeBlocked;
});

/// Keeps [localRootStateProvider] current: native gate events, plus a rescan
/// when the phone's engine reports a plugin change or comes up, safe mode
/// flips, or the app returns to the foreground. Mounted on Android only.
final localRootSyncProvider = Provider<void>((ref) {
  if (ref.watch(operatingSystemProvider) != 'android') return;
  final channel = ref.watch(rootChannelProvider);
  final root = ref.read(localRootStateProvider.notifier);
  var alive = true;
  Future<void> refresh() async {
    final status = await channel.refreshGate();
    if (alive && status != null) root.apply(status);
  }

  final gate = channel.events.listen((event) {
    if (event['kind'] == 'gate') root.apply(RootGateStatus.fromMap(event));
  }, onError: (Object _) {});
  // The phone's own engine only: a remote Host's plugins never unlock this phone.
  final client = ref.watch(localConnectionProvider.select((c) => c.value?.client));
  final host = client?.hostEvents.listen((event) {
    if (event is HostReadyEvent || PluginManagerEvent.fromHostEvent(event) is PluginManagerChangedEvent) {
      unawaited(refresh());
    }
  });
  ref.listen(localSafeModeProvider, (_, _) => unawaited(refresh()));
  final lifecycle = AppLifecycleListener(onResume: () => unawaited(refresh()));
  ref.onDispose(() {
    alive = false;
    lifecycle.dispose();
    unawaited(gate.cancel());
    unawaited(host?.cancel());
  });
  unawaited(refresh());
});
