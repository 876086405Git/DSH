import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/android_features.dart';
import '../state/connection_state.dart';
import '../state/hosts_state.dart';
import 'link_status.dart';

const _channel = MethodChannel('io.github.ccch1mneyyy.dsh_app/remote_background');

typedef RemoteBackgroundOptions = ({bool audio, bool location});

final remoteBackgroundOptionsProvider = AsyncNotifierProvider<RemoteBackgroundPreferences, RemoteBackgroundOptions>(
  RemoteBackgroundPreferences.new,
);

class RemoteBackgroundPreferences extends AsyncNotifier<RemoteBackgroundOptions> {
  static const _audioKey = 'remote_background_audio';
  static const _locationKey = 'remote_background_location';

  // HarmonyOS freezes the app seconds after it leaves the foreground unless a
  // continuous task holds it, and the audio task is the only one remote has.
  RemoteBackgroundOptions _read(SharedPreferences prefs) => (
    audio: prefs.getBool(_audioKey) ?? ref.read(operatingSystemProvider) == 'ohos',
    location: prefs.getBool(_locationKey) ?? false,
  );

  @override
  Future<RemoteBackgroundOptions> build() async => _read(await SharedPreferences.getInstance());

  Future<void> setAudio(bool enabled) => _set(_audioKey, enabled);
  Future<void> setLocation(bool enabled) => _set(_locationKey, enabled);

  Future<void> _set(String key, bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(key, enabled)) throw StateError('remote_background_preference_write_failed');
    if (ref.mounted) state = AsyncData(_read(prefs));
  }
}

Future<bool> requestRemoteBackgroundLocation() async =>
    await _channel.invokeMethod<bool>('requestRemoteLocation') ?? false;

final _remotePhaseProvider = Provider.autoDispose((ref) {
  final host = ref.watch(activeHostProvider);
  final phase = host.isLocal
      ? null
      : ref.watch(hostLinkStatusProvider(host).select((s) => s.isLoading || s.hasError ? null : s.value?.phase));
  return (host, phase);
});

final _remoteHostLinkProvider = Provider.autoDispose<HostLink?>((ref) {
  final host = ref.watch(activeHostProvider);
  return host.isLocal ? null : ref.watch(hostLinkProvider(host));
});

/// Reports the active link independently of the UI route and the local engine.
final remoteBackgroundProvider = Provider.autoDispose<void>((ref) {
  final os = ref.watch(operatingSystemProvider);
  if (os != 'android' && os != 'ohos') return;

  Future<void> report(String method, bool enabled) async {
    try {
      await _channel.invokeMethod<void>(method, enabled);
    } on MissingPluginException {
      // An older native host or platform without this optional signal.
    } on PlatformException catch (error) {
      debugPrint('Remote background protection: ${error.code}');
    }
  }

  ref.listen(remoteBackgroundOptionsProvider.select((s) => s.value?.audio ?? false), (previous, enabled) {
    if (previous != null || enabled) unawaited(report('setRemoteAudio', enabled));
  }, fireImmediately: true);
  if (os == 'android') {
    ref.listen(remoteBackgroundOptionsProvider.select((s) => s.value?.location ?? false), (previous, enabled) {
      if (previous != null || enabled) unawaited(report('setRemoteLocation', enabled));
    }, fireImmediately: true);
  }

  var active = false;
  HostLink? boundLink;
  StreamSubscription<DshClient>? linkClients;
  DshClient? boundClient;
  StreamSubscription<DshConnectionState>? muxStates;
  StreamSubscription<MuxEventReceipt>? muxEvents;
  MuxGeneration? generation;
  final running = <String>{};
  Set<String>? touched;
  var workReported = false;

  void publishWork() {
    final next = active && running.isNotEmpty;
    if (workReported == next) return;
    workReported = next;
    unawaited(report('setRemoteWorkActive', next));
  }

  Future<void> snapshot(DshClient expectedClient, MuxGeneration expected, Set<String> changes) async {
    try {
      final sessions = await expectedClient.listSessions();
      if (!ref.mounted ||
          !identical(boundClient, expectedClient) ||
          !identical(expectedClient.mux.generation, expected) ||
          !identical(touched, changes)) {
        return;
      }
      running.addAll(sessions.where((s) => s.running && !changes.contains(s.sessionId)).map((s) => s.sessionId));
      publishWork();
    } on DshException {
      // Keep only live edges if the initial snapshot could not be read.
    } finally {
      if (identical(touched, changes)) touched = null;
    }
  }

  void syncGeneration() {
    final client = boundClient;
    final current = client?.mux.generation;
    if (identical(current, generation)) return;
    generation = current;
    running.clear();
    touched = null;
    publishWork();
    if (client != null && current != null) {
      final changes = <String>{};
      touched = changes;
      unawaited(snapshot(client, current, changes));
    }
  }

  void bindClient(DshClient? next) {
    if (identical(boundClient, next)) return;
    boundClient = next;
    unawaited(muxStates?.cancel());
    unawaited(muxEvents?.cancel());
    muxStates = null;
    muxEvents = null;
    generation = null;
    running.clear();
    touched = null;
    publishWork();
    if (next == null) return;
    final mux = next.mux;
    muxStates = mux.states.listen((_) => syncGeneration());
    muxEvents = mux.hostEventReceipts.listen((receipt) {
      if (!receipt.provenance.current) return;
      syncGeneration();
      final (id, isRunning) = switch (receipt.event) {
        SessionStatusEvent(:final sessionId, :final running) => (sessionId, running),
        SessionRemovedEvent(:final sessionId) => (sessionId, false),
        _ => (null, false),
      };
      if (id == null) return;
      touched?.add(id);
      if (isRunning) {
        running.add(id);
      } else {
        running.remove(id);
      }
      publishWork();
    });
    syncGeneration();
  }

  void syncClient() => bindClient(active ? boundLink?.currentClient : null);

  if (os == 'android') {
    ref.listen(_remoteHostLinkProvider, (_, next) {
      if (identical(boundLink, next)) return;
      boundLink = next;
      unawaited(linkClients?.cancel());
      linkClients = next?.clients.listen((_) => syncClient());
      syncClient();
    }, fireImmediately: true);
  }

  ref.listen(_remotePhaseProvider, (previous, next) {
    final (host, phase) = next;
    // Keep protection through recovery on the same host, not through an initial dial.
    final armed =
        phase == HostLinkPhase.connected || phase == HostLinkPhase.reconnecting && active && previous?.$1 == host;
    if (active != armed) {
      active = armed;
      if (!active && os == 'android') syncClient();
      unawaited(report('setRemoteActive', active));
    }
    if (active && os == 'android') syncClient();
  }, fireImmediately: true);
  ref.onDispose(() {
    unawaited(linkClients?.cancel());
    unawaited(muxStates?.cancel());
    unawaited(muxEvents?.cancel());
    if (workReported) unawaited(report('setRemoteWorkActive', false));
    if (active) unawaited(report('setRemoteActive', false));
  });
});
