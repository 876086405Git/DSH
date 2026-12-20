import 'dart:async';
import 'dart:collection';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show GatewayException, GatewaySession, RemoteDshClient;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../desktop/dsh_presence.dart' show dshPresenceProvider;
import '../l10n/l10n.dart';
import '../remote/computer/computer_link.dart';
import '../remote/computer/computer_road.dart';
import '../remote/computer/unified_computer_link.dart';
import '../remote/link_status.dart';
import '../remote/network_watch.dart';
import '../remote/relay/relay_backend.dart';
import '../remote/ssh/ssh_link.dart';
import '../remote/ssh/ssh_transport.dart';
import '../runtime/runtime_bridge.dart';
import '../runtime/container_paths.dart';
import 'workspaces_state.dart';
import '../runtime/runtime_state.dart';
import '../usage/usage_stats.dart';
import 'agent_backend_state.dart' show agentBackendChoiceProvider;
import 'agent_host_state.dart';
import 'computers_state.dart';
import 'hosts_state.dart';
import 'permission_default_repair.dart';
import 'provider_backend.dart';
import 'provider_keys.dart';
import 'settings_state.dart';
import 'unified_hosts.dart';

/// A connected DSH host: the on-device engine, an SSH host or a relay device.
class HostConnection {
  const HostConnection({
    required this.client,
    this._label,
    required this.isLocal,
    this.kind = HostKind.local,
    this.hostId,
    this.name,
    this.workingDirectory,
    this.hasDsh = true,
  });

  final DshClient client;

  /// False for a computer that has agents but no DSH: [client] then reaches its agents alone, and
  /// what needs DSH (conversations, files) says so.
  final bool hasDsh;

  /// A fixed label (tests); null builds it from [kind] and [name].
  final String? _label;

  /// The host's own name (SSH / relay); null for 本机 or when not known.
  final String? name;

  /// Shown in the chat header: "本机", "电脑 · SSH", "家里的 Mac · 远程".
  /// Built on read, so it follows a language switch on a live connection.
  String get label => _label ?? hostLabel(kind, name);
  final bool isLocal;
  final HostKind kind;
  final String? hostId;

  /// This computer's own host on the desktop app (`HostRef.thisComputer`).
  bool get isThisComputer => kind == HostKind.computer && hostId == HostRef.thisComputer.id;

  /// On-device engine: the phone's local runtime, or this computer's own host.
  bool get isThisDevice => isLocal || isThisComputer;

  /// Default cwd for new sessions on a remote host (absolute, `~` resolved);
  /// null lets the remote DSH pick.
  final String? workingDirectory;
}

typedef LocalClientConnector = Future<DshClient> Function({required Uri baseUri, required String token});

/// [DshClient.connect]; tests swap it to decide when a connect finishes.
final localClientConnectorProvider = Provider<LocalClientConnector>(
  (ref) =>
      ({required baseUri, required token}) =>
          DshClient.connect(baseUri: baseUri, token: token, backgroundLists: true, startMux: false),
);

/// Connects to the local `dsh web` once the native runtime reports it running.
class LocalConnectionController extends AsyncNotifier<HostConnection?> {
  @override
  Future<HostConnection?> build() async {
    // This build's ref: `ref` always points at the newest build, so only
    // `r.mounted` tells that a token change superseded this one.
    final r = ref;
    // Riverpod's own retries give up after a while; resume and network
    // changes try a failed connect again.
    final kicks = r.read(networkKicksProvider).listen((_) {
      if (!r.mounted) return;
      final mux = state.value?.client.mux;
      if (state.hasError && !state.isLoading) {
        r.invalidateSelf();
      } else if (mux?.state == DshConnectionState.reconnecting) {
        // Back on screen (after a phone task, say) while the link waits out a
        // backoff of up to 10 s: try now, on the same client, so the chat and
        // her room just catch up instead of sitting on 「重新连接中」.
        mux!.reconnect();
      }
    });
    r.onDispose(() => unawaited(kicks.cancel()));
    final endpoint = r.watch(
      localRuntimeProvider.select((s) {
        final st = s.status;
        return st.phase == RuntimePhase.running ? (st.baseUrl, st.token) : (null, null);
      }),
    );
    final (baseUrl, token) = endpoint;
    if (baseUrl == null || token == null) return null;

    if (ContainerPaths.enabled) {
      final paths = await ContainerPaths.refresh();
      if (!r.mounted) return null;
      if (r.read(activeHostProvider).isLocal) {
        await r.read(workspacePrefsProvider.notifier).relocate(paths);
      }
      if (!r.mounted) return null;
    }

    final client = await r.read(localClientConnectorProvider)(baseUri: Uri.parse(baseUrl), token: token);
    if (!r.mounted) {
      await client.close();
      return null;
    }
    r.onDispose(() => unawaited(client.close()));
    (Object, StackTrace)? readyFailure;
    final ready = client.mux.ready(timeout: const Duration(seconds: 20));
    unawaited(
      ready.then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          readyFailure = (error, stack);
          // Error/retry states retain their previous value. Retire our published
          // connection before closing it, without changing an unpublished build.
          if (r.mounted && identical(state.value?.client, client)) {
            state = const AsyncData(null);
          }
          unawaited(client.close());
        },
      ),
    );

    // Keep DSH's own credential store in sync with the key saved in the app.
    r.listen(settingsProvider.select((s) => s.apiKey), (prev, next) {
      if (next == prev) return;
      if (next.isNotEmpty) {
        unawaited(_pushKey(client, next));
      } else if (prev != null && prev.isNotEmpty) {
        unawaited(client.clearProviderKey().catchError((_) {}));
      }
    });
    final apiKey = r.read(settingsProvider).apiKey;
    if (apiKey.isNotEmpty) await _pushKey(client, apiKey);
    if (!r.mounted) return null;
    if (readyFailure case final failure?) Error.throwWithStackTrace(failure.$1, failure.$2);
    final connection = HostConnection(client: client, isLocal: true);
    // HTTP is usable now; keep build pending so ready failures retain Riverpod's retry policy.
    state = AsyncData(connection);
    await ready;
    if (!r.mounted) return null;
    // Custom providers' keys kept on the phone go back in where the engine
    // lost them; never awaited (the catalog refreshes when they land).
    unawaited(
      healProviderKeys(
        ClientProviderBackend(client, isLocal: true, hostLabel: appL10n.commonThisPhone),
        r.read(providerKeyVaultProvider),
      ).catchError((_) => const <String>[]),
    );
    // An Auto default an older app saved keeps DSH's permission presets from
    // starting; it comes out once, with a restart.
    unawaited(clearAutoDefaultPreset(r.container));

    return connection;
  }

  Future<void> _pushKey(DshClient client, String key) async {
    try {
      await client.setProviderKey(key);
    } catch (_) {
      // Rejected when the launch environment already provides the key; harmless.
    }
  }
}

final localConnectionProvider = AsyncNotifierProvider<LocalConnectionController, HostConnection?>(
  LocalConnectionController.new,
);

// ── Remote links ─────────────────────────────────────────────────────────────

/// Network changes and app resumes; remote links re-check on each.
final networkKicksProvider = Provider<Stream<void>>((ref) => networkKicks());

/// Opens SSH connections (dartssh2); tests swap in a fake server.
final sshTransportFactoryProvider = Provider<SshTransportFactory>((ref) => DartSshTransport.connect);

/// Builds the link for one remote host. Overridable so tests can inject fake
/// transports.
typedef SshLinkFactory = SshHostLink Function(Ref ref, SshHostConfig config);

final sshLinkFactoryProvider = Provider<SshLinkFactory>(
  (ref) => (ref, config) {
    final hosts = ref.read(hostsProvider.notifier);
    return SshHostLink(
      config: config,
      loadSecrets: () => hosts.loadSecrets(config.id),
      pinHostKey: (key) => hosts.pinHostKey(config.id, key),
      transportFactory: ref.read(sshTransportFactoryProvider),
      // No prompt here: a host becomes active only after its key was
      // confirmed in the UI (test connection / host sheet), so an unknown key
      // at this point fails closed.
      kicks: ref.read(networkKicksProvider),
    );
  },
);

/// Where the app reaches this computer's own host (desktop; its app overrides it).
final thisHostPlaceProvider = Provider<Future<AgentHostPlace> Function()?>((ref) => null);

/// Direct connection to this computer's own agent host (desktop only), so external agent
/// scanning and installs do not wait for `dsh web` to boot.
final thisHostAgentsConnectionProvider = Provider<HostConnection?>((ref) => null);

/// The way to a computer: its loopback for this one, its gateway for a paired one; null for one
/// that is not known.
final computerRoadProvider = Provider.autoDispose.family<ComputerRoad?, HostRef>((ref, host) {
  ComputerRoad? road;
  if (host.isThisComputer) {
    final place = ref.watch(thisHostPlaceProvider);
    if (place != null) road = LoopbackRoad(place);
  } else {
    final (key, _) = ref.watch(computersProvider.select((s) => (s.byId(host.id)?.key, s.relayRevision(host.id))));
    if (key != null) {
      final computers = ref.read(computersProvider.notifier);
      road = GatewayRoad(
        () {
          final computer = ref.read(computersProvider).byId(host.id);
          if (computer == null) throw const GatewayException('unknown');
          return computers.dial(computer);
        },
        upgradeToP2p: (relaySession) {
          if (!ref.mounted) return Future<GatewaySession?>.value(null);
          final computer = ref.read(computersProvider).byId(host.id);
          if (computer == null) return Future<GatewaySession?>.value(null);
          return computers.upgradeToP2p(computer, relaySession);
        },
      );
    }
  }
  return road;
});

/// The live link to a remote host; null for 本机 or an unknown host. Kept while
/// something watches it (the active connection, a status row); closed after.
final hostLinkProvider = Provider.autoDispose.family<HostLink?, HostRef>((ref, host) {
  switch (host.kind) {
    case HostKind.local:
      return null;
    case HostKind.ssh:
      // Reconnect only for changes that matter to the session (not a rename
      // or a freshly pinned key).
      final key = ref.watch(hostsProvider.select((s) => s.sshById(host.id)?.connectionKey));
      if (key == null) return null;
      final config = ref.read(hostsProvider).sshById(host.id)!;
      final link = ref.read(sshLinkFactoryProvider)(ref, config);
      // Renames, cwd and re-pinned keys apply in place.
      ref.listen(hostsProvider.select((s) => s.sshById(host.id)), (_, next) {
        if (next != null && next.connectionKey == link.config.connectionKey) link.updateConfig(next);
      });
      _observeRemoteLink(ref, link, host.kind);
      ref.onDispose(() => unawaited(link.close()));
      return link;
    case HostKind.computer:
      final road = ref.watch(computerRoadProvider(host));
      if (road == null) return null;
      if (host.isThisComputer) {
        final link = ComputerLink(
          road: road,
          name: ref.read(hostNameProvider(host)) ?? '',
          kicks: ref.read(networkKicksProvider),
          autoStartDsh: ref.read(agentBackendChoiceProvider) == null,
          shouldStartDsh: () => ref.read(agentBackendChoiceProvider) == null,
        );
        void maybeStartDsh({required bool onlyIfSkipped}) {
          if (ref.read(agentBackendChoiceProvider) == null &&
              link.status.isConnected &&
              !link.hasDsh &&
              (!onlyIfSkipped || link.dshStartSkipped)) {
            unawaited(link.useDsh().catchError((_) {}));
          }
        }

        ref.listen(agentBackendChoiceProvider, (_, next) {
          if (next == null) maybeStartDsh(onlyIfSkipped: false);
        });
        final dshStartSub = link.statuses.listen((status) {
          if (status.isConnected) maybeStartDsh(onlyIfSkipped: true);
        });
        _observeRemoteLink(ref, link, host.kind);
        ref.onDispose(() {
          unawaited(dshStartSub.cancel());
          unawaited(link.close());
        });
        return link;
      }
      final computerKey = ref.read(computersProvider).byId(host.id)?.key ?? '';
      final primary = ComputerLink(
        road: road,
        name: ref.read(hostNameProvider(host)) ?? '',
        retryFirstOpen: false,
        backoff: Backoff(maxAttempts: 1),
      );
      final link = UnifiedComputerLink(
        primary: primary,
        computerKey: computerKey,
        resolveFallback: () async {
          if (!ref.mounted) return null;
          final computer = ref.read(computersProvider).byId(host.id);
          if (computer == null) return null;
          final backend = ref.read(relayBackendProvider);
          if (!backend.available) return null;
          final RelayAccountState account;
          if (ref.read(relayAccountProvider).value case final loaded?) {
            account = loaded;
          } else {
            account = await ref
                .read(relayAccountProvider.future)
                .timeout(const Duration(seconds: 5), onTimeout: () => const RelayAccountState())
                .catchError((Object _) => const RelayAccountState());
          }
          if (!ref.mounted || !account.signedIn) return null;
          final cached = matchingRelayHost(computer, account.hosts);
          if (cached != null && cached.online && cached.trust != RelayTrust.keyChanged) {
            return (backend: backend, host: cached);
          }
          try {
            final fresh = matchingRelayHost(computer, await backend.listHosts(refresh: true));
            if (fresh != null && fresh.online) return (backend: backend, host: fresh);
          } catch (_) {}
          if (cached != null && cached.online) return (backend: backend, host: cached);
          return null;
        },
        kicks: ref.read(networkKicksProvider),
      );
      _observeRemoteLink(ref, link, host.kind);
      ref.onDispose(() => unawaited(link.close()));
      return link;
    case HostKind.relay:
      final backend = ref.watch(relayBackendProvider);
      final link = RelayHostLink(
        backend: backend,
        hostId: host.id,
        // Fresh presence straight from the server (the account list on the
        // remote page refreshes on its own).
        resolveHost: () async {
          final hosts = await backend.listHosts(refresh: true);
          for (final h in hosts) {
            if (h.id == host.id) return h;
          }
          return null;
        },
        kicks: ref.read(networkKicksProvider),
      );
      _observeRemoteLink(ref, link, host.kind);
      final statuses = link.statuses.listen((status) {
        if (status.phase == HostLinkPhase.failed && status.error?.kind == HostLinkErrorKind.notLoggedIn) {
          unawaited(ref.read(relayAccountProvider.notifier).recheck());
        }
      });
      ref.onDispose(() {
        unawaited(statuses.cancel());
        unawaited(link.close());
      });
      return link;
  }
});

// One connection episode includes its backoff and retries. A successful
// application handshake closes it; native reconnects start a new episode.
void _observeRemoteLink(Ref ref, HostLink link, HostKind kind) {
  var reachedReady = false;
  void Function(UsageOutcome, {UsageOperation? actual})? settle;
  final sub = link.statuses.listen((status) {
    switch (status.phase) {
      case HostLinkPhase.connecting:
      case HostLinkPhase.reconnecting:
        settle ??= ref.read(usageStatsProvider.notifier).beginOperation(switch ((kind, reachedReady)) {
          (HostKind.ssh, false) => UsageOperation.sshInitial,
          (HostKind.ssh, true) => UsageOperation.sshReconnect,
          (_, false) => UsageOperation.relayInitial,
          (_, true) => UsageOperation.relayReconnect,
        });
      case HostLinkPhase.connected:
        reachedReady = true;
        settle?.call(UsageOutcome.ready);
        settle = null;
      case HostLinkPhase.failed:
        settle?.call(
          status.error?.kind == HostLinkErrorKind.hostKeyRejected ? UsageOutcome.cancelled : UsageOutcome.failed,
        );
        settle = null;
      case HostLinkPhase.idle:
        settle?.call(UsageOutcome.unknown);
        settle = null;
    }
  });
  ref.onDispose(() {
    settle?.call(UsageOutcome.cancelled);
    unawaited(sub.cancel());
  });
}

/// Status of a host's link for the UI (idle for 本机).
final hostLinkStatusProvider = StreamProvider.autoDispose.family<HostLinkStatus, HostRef>((ref, host) {
  final link = ref.watch(hostLinkProvider(host));
  if (link == null) return Stream.value(HostLinkStatus.idle);
  return Stream.multi((controller) {
    // Subscribe before sampling so a broadcast cannot slip between them.
    // Deliver asynchronously: opening a link can emit during another provider's build.
    final sub = link.statuses.listen(controller.add, onError: controller.addError, onDone: controller.close);
    controller.add(link.status);
    controller.onCancel = sub.cancel;
  });
});

/// Display name of a host as currently known.
final hostNameProvider = Provider.autoDispose.family<String?, HostRef>((ref, host) {
  return switch (host.kind) {
    HostKind.local => appL10n.commonThisPhone,
    HostKind.ssh => ref.watch(hostsProvider.select((s) => s.sshById(host.id)?.name)),
    HostKind.relay => ref.watch(relayAccountProvider.select((a) => a.value?.hostById(host.id)?.name)) ?? host.name,
    HostKind.computer =>
      host.isThisComputer
          ? appL10n.computerThisComputer
          : ref.watch(computersProvider.select((s) => s.byId(host.id)?.name)),
  };
});

/// Connection to a remote host, following its link through reconnects.
class RemoteConnectionController extends AsyncNotifier<HostConnection?> {
  RemoteConnectionController(this.host);

  final HostRef host;

  @override
  Future<HostConnection?> build() async {
    final r = ref;
    final link = r.watch(hostLinkProvider(host));
    if (link == null) return null;
    var name = r.read(hostNameProvider(host));

    HostConnection wrap(DshClient client) => HostConnection(
      client: link is SshHostLink ? (client..agentHost = r.read(agentHostProvider(host).notifier).connect) : client,
      name: name,
      isLocal: false,
      kind: host.kind,
      hostId: host.id,
      workingDirectory: link is SshHostLink ? link.resolvedWorkingDirectory : null,
      hasDsh: switch (link) {
        UnifiedComputerLink() => link.hasDsh,
        ComputerLink() => link.hasDsh,
        SshHostLink() => link.hasDsh,
        _ when host.kind == HostKind.relay => client.remoteCarrier?.hasDsh ?? true,
        _ => true,
      },
    );

    Future<void> pushKey(DshClient client, String key) async {
      try {
        await client.setProviderKey(key);
      } catch (_) {
        // Rejected when the launch environment already provides the key; harmless.
      }
    }

    if (host.isThisComputer) {
      // Keep this computer's DSH credential store in sync with the API key saved
      // in the app, matching LocalConnectionController without touching remote hosts.
      r.listen(settingsProvider.select((s) => s.apiKey), (prev, next) {
        if (next == prev || state.hasError) return;
        final current = state.value;
        if (current == null || !current.hasDsh) return;
        if (next.isNotEmpty) {
          unawaited(pushKey(current.client, next));
        } else if (prev != null && prev.isNotEmpty) {
          unawaited(current.client.clearProviderKey().catchError((_) {}));
        }
      });
    }

    r.listen(hostNameProvider(host), (_, next) {
      name = next;
      // A label change keeps the current client; it must not revive a previous one.
      if (!state.isLoading && !state.hasError) {
        if (state.value case final connection?) state = AsyncData(wrap(connection.client));
      }
    });

    if (link is SshHostLink) {
      r.listen(hostsProvider.select((s) => s.sshById(host.id)), (previous, next) {
        if (next == null || next.connectionKey != link.config.connectionKey) return;
        // hostLinkProvider does this too; doing it here first keeps wrap() current.
        link.updateConfig(next);
        if (next.workingDirectory != previous?.workingDirectory) {
          if (link.currentClient case final client?) state = AsyncData(wrap(client));
        }
        // A reset and re-pinned key: connect again instead of staying failed.
        if (next.hostKeyFingerprint != previous?.hostKeyFingerprint &&
            (state.hasError || link.status.phase == HostLinkPhase.failed)) {
          r.invalidateSelf();
        }
      });
    }
    final clients = link.clients.listen((client) {
      final connection = wrap(client);
      state = AsyncData(connection);
      if (host.isThisComputer && connection.hasDsh) {
        final apiKey = r.read(settingsProvider).apiKey;
        if (apiKey.isNotEmpty) unawaited(pushKey(client, apiKey));
      }
    });
    // Agents on a computer have a host of their own, as long as this connection is kept.
    if (link is SshHostLink) r.listen(agentHostProvider(host), (_, _) {});
    // After a failed first open, the link may still come back on its own
    // (network kick, "重试"): pick the client up then.
    final statuses = link.statuses.listen((s) {
      if (s.isConnected && state.hasError && !state.isLoading) r.invalidateSelf();
    });
    r.onDispose(() {
      unawaited(clients.cancel());
      unawaited(statuses.cancel());
    });
    final connection = wrap(await link.open());
    if (!r.mounted) return null;
    if (host.isThisComputer && connection.hasDsh) {
      final apiKey = r.read(settingsProvider).apiKey;
      if (apiKey.isNotEmpty) {
        await pushKey(connection.client, apiKey);
        if (!r.mounted) return null;
      }
    }
    return connection;
  }

  /// Gives up any backoff and connects again now.
  void retry() {
    if (host.kind == HostKind.ssh && !ref.read(hostsProvider).loaded) {
      // Loading the config makes the current observer build the matching link.
      unawaited(ref.read(hostsProvider.notifier).ready);
      return;
    }
    final link = ref.read(hostLinkProvider(host));
    if (link == null) return;
    final phase = link.status.phase;
    // A link still retrying on its own just skips its wait.
    if (phase != HostLinkPhase.reconnecting && (phase == HostLinkPhase.failed || state.hasError)) {
      ref.invalidateSelf();
    } else {
      link.retry();
    }
  }
}

final remoteConnectionProvider = AsyncNotifierProvider.autoDispose
    .family<RemoteConnectionController, HostConnection?, HostRef>(RemoteConnectionController.new);

/// Passive observations of the active connection. Exported values contain
/// enum names, booleans and numbers, never host identifiers or raw errors.
/// Reading a snapshot does not observe or rebuild any connection provider.
class ConnectionDiagnostics {
  static const _unobserved = <String, Object?>{'host': 'not_observed', 'state': 'not_observed'};
  static const _historyLimit = 40;
  Map<String, Object?> _value = _unobserved;
  final _changes = StreamController<void>.broadcast();
  final _history = Queue<Map<String, Object?>>();
  final _historyClock = Stopwatch();
  HostRef? _historyHost;
  HostLink? _historyLink;
  Object? _historyOwner;
  Object? _lastEvent;
  StreamSubscription<HostLinkStatus>? _linkSubscription;
  ProviderSubscription<HostRef>? _hostSubscription;
  Map<String, Object?>? _activeRemoteValue;
  int _sequence = 0;
  int _dropped = 0;

  Map<String, Object?> get snapshot => Map.unmodifiable(_value);

  /// Passive notifications from connections already observed by their normal
  /// callers. Subscribing never creates or retries a connection.
  Stream<void> get changes => _changes.stream;

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void dispose() {
    _value = _unobserved;
    _releaseHistory();
    _hostSubscription?.close();
    _hostSubscription = null;
    unawaited(_changes.close());
  }

  void _releaseHistory() {
    _historyOwner = null;
    _historyHost = null;
    _historyLink = null;
    _activeRemoteValue = null;
    final subscription = _linkSubscription;
    _linkSubscription = null;
    if (subscription != null) unawaited(subscription.cancel());
    _history.clear();
    _historyClock
      ..stop()
      ..reset();
    _lastEvent = null;
    _sequence = 0;
    _dropped = 0;
  }

  void _observe(Ref ref, HostRef host, AsyncValue<HostConnection?> connection) {
    // Install only from a normal observation, after activeHost is already in
    // use. Keep ownership changes visible across coalesced rebuilds and gaps;
    // reading a diagnostics snapshot alone never installs this listener.
    _hostSubscription ??= ref.container.listen(activeHostProvider, (previous, next) {
      if (previous == next) return;
      _releaseHistory();
      _value = _unobserved;
      _changed();
    });
    final error = connection.error;
    final value = <String, Object?>{
      'host': host.kind.name,
      'state': switch (connection) {
        AsyncData(:final value) => value == null ? 'disconnected' : 'connected',
        AsyncError() => 'failed',
        _ => 'connecting',
      },
      'observedAtEpochMs': DateTime.now().millisecondsSinceEpoch,
      if (error is HostLinkError) ...{
        'errorKind': error.kind.name,
        'retryable': error.retryable,
        if (error.diagnosticCode case final code?) 'reasonCode': code.name,
      },
    };
    _value = value;
    _changed();
    ref.onDispose(() {
      if (!identical(_value, value)) return;
      _value = _unobserved;
      if (identical(_activeRemoteValue, value)) _activeRemoteValue = null;
      _changed();
    });
    if (host.isLocal) {
      _releaseHistory();
      return;
    }

    // Called only by the normal active-connection flow, never by export.
    // Follow link identity even when its connection stays AsyncLoading.
    final link = ref.watch(hostLinkProvider(host));
    if (link == null) {
      _releaseHistory();
      return;
    }
    if (_historyHost != host || !identical(_historyLink, link)) {
      _releaseHistory();
      final owner = Object();
      _historyOwner = owner;
      _historyHost = host;
      _historyLink = link;
      _historyClock.start();
      // Keep this already-open source's done notification across provider
      // rebuilds. While unobserved, data is ignored and no history is exported.
      _linkSubscription = link.statuses.listen(
        (status) {
          if (identical(_historyOwner, owner)) _record(status);
        },
        onDone: () {
          if (!identical(_historyOwner, owner)) return;
          _releaseHistory();
          _value = _unobserved;
          _changed();
        },
      );
    }
    _activeRemoteValue = value;
    _record(link.status);
  }

  void _record(HostLinkStatus status) {
    final value = _activeRemoteValue;
    if (value == null || !identical(_value, value)) return;
    final at = DateTime.now().millisecondsSinceEpoch;
    value['observedAtEpochMs'] = at;
    value['link'] = Map<String, Object?>.unmodifiable({
      'phase': status.phase.name,
      if (status.step != null) 'step': status.step!.name,
      'attempt': status.attempt,
      if (status.path case final path?) 'transport': path.name,
      if (status.network case final network?) ...{
        if (network.connectDuration case final duration?) 'connectDurationMs': duration.inMilliseconds,
        if (network.roundTripTime case final duration?) 'roundTripTimeMs': duration.inMilliseconds,
        'fallbackReason': ?network.safeFallbackReason,
        if (network.localIpVersion case final version?) 'localIpVersion': version.name,
        if (network.remoteIpVersion case final version?) 'remoteIpVersion': version.name,
        if (network.iceProtocol case final protocol?) 'iceProtocol': protocol.name,
      },
      if (status.error case final error?) ...{
        'errorKind': error.kind.name,
        'retryable': error.retryable,
        if (error.diagnosticCode case final code?) 'reasonCode': code.name,
      },
    });
    // Measurements such as RTT can refresh the current snapshot without
    // evicting the transition that explains the last failure.
    final signature = (
      status.phase,
      status.step,
      status.attempt,
      status.path,
      status.network?.safeFallbackReason,
      status.error?.kind,
      status.error?.retryable,
      status.error?.diagnosticCode,
    );
    if (_lastEvent != signature) {
      _lastEvent = signature;
      if (_history.length == _historyLimit) {
        _history.removeFirst();
        _dropped++;
      }
      _history.add(
        Map<String, Object?>.unmodifiable({
          'sequence': ++_sequence,
          'observedAtEpochMs': at,
          'elapsedMs': _historyClock.elapsedMilliseconds,
          'phase': status.phase.name,
          if (status.step case final step?) 'step': step.name,
          'attempt': status.attempt,
          if (status.path case final path?) 'transport': path.name,
          'fallbackReason': ?status.network?.safeFallbackReason,
          if (status.error case final error?) ...{
            'errorKind': error.kind.name,
            'retryable': error.retryable,
            if (error.diagnosticCode case final code?) 'reasonCode': code.name,
          },
        }),
      );
    }
    value['history'] = Map<String, Object?>.unmodifiable({
      'events': List<Map<String, Object?>>.unmodifiable(_history),
      'dropped': _dropped,
    });
    _changed();
  }
}

final connectionDiagnosticsProvider = Provider((ref) {
  final diagnostics = ConnectionDiagnostics();
  ref.onDispose(diagnostics.dispose);
  return diagnostics;
});

/// The host the chat UI talks to: the one picked in the host switcher.
///
/// `AsyncData(null)` while not connected, loading while connecting, the
/// [HostConnection] once ready.
final activeConnectionProvider = Provider<AsyncValue<HostConnection?>>((ref) {
  final host = ref.watch(activeHostProvider);
  final connection = _connectionForHost(ref, host);
  ref.read(connectionDiagnosticsProvider)._observe(ref, host, connection);
  // Rebuilds can retain the previous value after its client has been disposed.
  return connection;
});

/// Passively follows [activeConnectionProvider] without cold-booting `dsh web`
/// on pure agent-host desktop sessions (`HostRef.thisComputer` with an external
/// agent selected). Automatically refreshes once `dsh web` starts
/// (`dshPresenceProvider`) or another caller opens [activeConnectionProvider].
final passiveActiveConnectionProvider = Provider<HostConnection?>((ref) {
  final host = ref.watch(activeHostProvider);
  final fallback = ref.watch(defaultHostProvider);
  final onThisComputer = host.isThisComputer || (host.kind == HostKind.local && fallback.isThisComputer);
  if (onThisComputer && ref.watch(agentBackendChoiceProvider) != null) {
    final dshRunning = ref.watch(dshPresenceProvider.select((s) => s.value?.running == true));
    if (!dshRunning && !ref.exists(activeConnectionProvider)) {
      final diag = ref.read(connectionDiagnosticsProvider);
      final sub = diag.changes.listen((_) {
        if (ref.mounted && ref.exists(activeConnectionProvider)) ref.invalidateSelf();
      });
      ref.onDispose(() => unawaited(sub.cancel()));
      return null;
    }
  }
  return ref.watch(activeConnectionProvider.select((c) => c.value));
});

AsyncValue<HostConnection?> _connectionForHost(Ref ref, HostRef host) {
  final fallback = ref.watch(defaultHostProvider);
  AsyncValue<HostConnection?> defaultConnection() =>
      fallback.isThisComputer ? ref.watch(remoteConnectionProvider(fallback)) : ref.watch(localConnectionProvider);
  switch (host.kind) {
    case HostKind.local:
      return defaultConnection();
    case HostKind.ssh:
      final known = ref.watch(hostsProvider.select((s) => !s.loaded || s.sshById(host.id) != null));
      if (!known) return defaultConnection();
      final loaded = ref.watch(hostsProvider.select((s) => s.loaded));
      if (!loaded) return ref.watch(hostsProvider.select((s) => s.readError)) ?? const AsyncLoading();
      return ref.watch(remoteConnectionProvider(host));
    case HostKind.relay:
      return ref.watch(remoteConnectionProvider(host));
    case HostKind.computer:
      final known = ref.watch(
        computersProvider.select((s) => host.isThisComputer || !s.loaded || s.byId(host.id) != null),
      );
      if (!known) return defaultConnection();
      if (!host.isThisComputer && !ref.watch(computersProvider.select((s) => s.loaded))) return const AsyncLoading();
      return ref.watch(remoteConnectionProvider(host));
  }
}
