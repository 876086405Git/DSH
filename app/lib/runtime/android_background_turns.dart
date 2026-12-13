import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/android_features.dart';
import '../state/connection_state.dart';
import '../state/hosts_state.dart';
import '../state/phone_state.dart';
import 'phone_session_lifecycle.dart';
import 'runtime_state.dart';

/// Report live local turns to Android for DshService WakeLock gating and optional background protection.
final androidBackgroundTurnsProvider = Provider.autoDispose<void>((ref) {
  if (ref.watch(operatingSystemProvider) != 'android') return;
  // A local parked screen or in-flight local reply can outlive selecting another host in the shell.
  ref.watch(_phoneSessionLifecycleProvider);
  final client = ref.watch(localConnectionProvider.select((value) => value.value?.client));
  if (client == null) return;
  final bridge = ref.watch(runtimeBridgeProvider);
  var isLocal = ref.read(activeHostProvider).isLocal;

  Future<void> reportTurn(bool running) async {
    try {
      await bridge.setTurnRunning(running);
    } on MissingPluginException {
      // An older native host.
    } on PlatformException {
      // Without this signal, the native enhancement stays idle.
    }
  }

  Future<void> reportLocalWork(bool running) async {
    try {
      await bridge.setLocalWorkRunning(running);
    } on MissingPluginException {
      // An older native host.
    } on PlatformException {
      // Without this signal, the native enhancement stays idle.
    }
  }

  final mux = client.mux;
  MuxGeneration? generation;
  final running = <String>{};
  Set<String>? touched;
  var reportedTurn = false;
  var reportedLocalWork = false;
  void publish() {
    final hasWork = running.isNotEmpty;
    if (reportedLocalWork != hasWork) {
      reportedLocalWork = hasWork;
      unawaited(reportLocalWork(hasWork));
    }
    final nextTurn = isLocal && hasWork;
    if (reportedTurn != nextTurn) {
      reportedTurn = nextTurn;
      unawaited(reportTurn(nextTurn));
    }
  }

  Future<void> snapshot(MuxGeneration expected, Set<String> changes) async {
    try {
      final sessions = await client.listSessions();
      if (!ref.mounted || !identical(mux.generation, expected) || !identical(touched, changes)) return;
      running.addAll(sessions.where((s) => s.running && !changes.contains(s.sessionId)).map((s) => s.sessionId));
      publish();
    } on DshException {
      // Keep only live edges if the initial snapshot could not be read.
    } finally {
      if (identical(touched, changes)) touched = null;
    }
  }

  void refreshSnapshot() {
    final current = mux.generation;
    if (current == null) return;
    final changes = <String>{};
    touched = changes;
    unawaited(snapshot(current, changes));
  }

  void syncGeneration() {
    final current = mux.generation;
    if (identical(current, generation)) return;
    generation = current;
    running.clear();
    touched = null;
    publish();
    if (current != null) refreshSnapshot();
  }

  ref.listen<bool>(activeHostProvider.select((host) => host.isLocal), (_, next) {
    if (isLocal == next) return;
    isLocal = next;
    publish();
    if (isLocal) refreshSnapshot();
  });

  final states = mux.states.listen((_) => syncGeneration());
  final events = mux.hostEventReceipts.listen((receipt) {
    if (!receipt.provenance.current) return;
    syncGeneration();
    final (id, active) = switch (receipt.event) {
      SessionStatusEvent(:final sessionId, :final running) => (sessionId, running),
      SessionRemovedEvent(:final sessionId) => (sessionId, false),
      _ => (null, false),
    };
    if (id == null) return;
    touched?.add(id);
    if (active) {
      running.add(id);
    } else {
      running.remove(id);
    }
    publish();
  });
  ref.onDispose(() {
    unawaited(events.cancel());
    unawaited(states.cancel());
    if (reportedTurn) unawaited(reportTurn(false));
    if (reportedLocalWork) unawaited(reportLocalWork(false));
  });
  syncGeneration();
});

/// Consume only deletion receipts from the current local mux, including when background audio is off.
final _phoneSessionLifecycleProvider = Provider.autoDispose<void>((ref) {
  final client = ref.watch(localConnectionProvider.select((value) => value.value?.client));
  if (client == null) return;
  final channel = ref.watch(phoneChannelProvider);
  Future<void> signal(int launch, String session, bool removed) async {
    try {
      if (removed) {
        await channel.localSessionRemoved(launch, session);
      } else {
        await channel.localTurnStarted(launch, session);
      }
    } on MissingPluginException {
      // An older native host has no parked displays.
    } on PlatformException {
      // The native idle timer remains armed.
    }
  }
  ref.onDispose(observePhoneSessionLifecycle(client.mux,
      () async => (await channel.status()).callerCapability?.launch, signal));
});
