import 'dart:async';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../remote/exec_host_bridge.dart';
import 'connection_state.dart';
import 'hosts_state.dart';

export '../remote/exec_host_bridge.dart' show ExecHostBridgePhase, ExecHostBridgeStatus;

/// Per saved SSH id, for the execution-host sheet. This backend follows only
/// the phone's engine; selecting a remote DSH Host cannot receive these hosts.
final execHostBridgeStatusProvider =
    NotifierProvider<ExecHostBridgeController, Map<String, ExecHostBridgeStatus>>(ExecHostBridgeController.new);

class ExecHostBridgeController extends Notifier<Map<String, ExecHostBridgeStatus>> {
  @override
  Map<String, ExecHostBridgeStatus> build() {
    final local = ref.watch(localConnectionProvider.select((value) => value.isLoading || value.hasError ? null : value.value));
    final carrier = local?.client.carrier;
    if (local?.isLocal != true || carrier is! DshHttpCarrier) return const {};
    final connection = carrier.connection;
    if (InternetAddress.tryParse(connection.baseUri.host)?.isLoopback != true) return const {};

    final owner = ref;
    var alive = true;
    final bridge = ExecHostBridge(
      connect: () => connection.connectWebSocket(ExecHostBridge.path),
      loadSecrets: (id) => owner.read(hostsProvider.notifier).loadSecrets(id, throwOnReadError: true),
      transportFactory: owner.read(sshTransportFactoryProvider),
      onStatus: (value) {
        if (alive && owner.mounted) state = value;
      },
    );
    void updateHosts(HostsState hosts) => bridge.updateHosts(hosts.loaded && hosts.readError == null ? hosts.ssh : null);
    void follow(AppLifecycleState? lifecycle) {
      switch (lifecycle) {
        case AppLifecycleState.resumed:
          bridge.foreground(true);
        case AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached:
          bridge.foreground(false);
        case AppLifecycleState.inactive || null:
          break;
      }
    }

    final lifecycle = AppLifecycleListener(onStateChange: follow);
    final kicks = owner.read(networkKicksProvider).listen((_) => bridge.kick());
    final generations = local!.client.mux.generations.listen((_) => bridge.kick(retryUnsupported: true));
    owner.listen(hostsProvider, (_, value) => updateHosts(value));
    owner.onDispose(() {
      alive = false;
      lifecycle.dispose();
      unawaited(kicks.cancel());
      unawaited(generations.cancel());
      unawaited(bridge.close());
    });
    // Publish only after this provider has returned its initial state.
    scheduleMicrotask(() {
      if (!alive || !owner.mounted) return;
      follow(WidgetsBinding.instance.lifecycleState);
      updateHosts(owner.read(hostsProvider));
    });
    return const {};
  }
}
