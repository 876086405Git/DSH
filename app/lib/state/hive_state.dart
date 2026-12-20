// The hive as the phone sees it: the Hosts it is connected to, the agents on them,
// what they say to each other and the rooms they work in. Everything the hive page
// and the room pages show is worked out here from what [HiveWatch] brings, now or at
// an earlier moment, so playing the last hour again needs nothing more than a time.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show GatewayPairLink, RemoteDshClient;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../desktop/platform.dart';
import '../desktop/this_computer.dart';
import '../l10n/l10n.dart';
import 'agent_backend_state.dart' show agentBackendsRefreshProvider;
import 'agent_host_state.dart' show agentHostProvider;
import 'agent_settings_state.dart';
import 'computer_introductions.dart' show ComputerIntroducer, computerIntroducerProvider;
import 'computers_state.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'settings_state.dart';
import 'unified_hosts.dart';

/// This phone among the Hosts. What it passes on from one to another: who is there, the
/// rooms, and what they say to each other; never a person's chats.
final _hiveNodeProvider = Provider.autoDispose<HiveNode?>((ref) {
  final across = ref.watch(settingsProvider.select((settings) => settings.loaded && settings.hiveAcross));
  if (!across) return null;
  return HiveNode(newHiveId(), may: (_, feed) => _passed.hasMatch(feed));
});

final _passed = RegExp(r'^[^/]+/(hive$|talk$|t/|to/)');

/// A Host's hive, followed while something shows it. The stream starts with an
/// empty view: the device is there before its agents are known.
final hiveWatchProvider = Provider.autoDispose.family<HiveWatch, DshClient>((ref, client) {
  final watch = HiveWatch(client.openAgentChannel(node: ref.watch(_hiveNodeProvider)));
  ref.onDispose(() => unawaited(watch.dispose()));
  return watch;
});

final _hiveViewProvider = StreamProvider.autoDispose.family<HiveHostView, DshClient>((ref, client) {
  final watch = ref.watch(hiveWatchProvider(client));
  final changes = StreamController<HiveHostView>();
  changes.add(watch.view);
  final heard = watch.changes.listen(changes.add);
  ref.onDispose(() {
    unawaited(heard.cancel());
    unawaited(changes.close());
  });
  // Older Hosts keep no rooms: their device stays empty.
  unawaited(watch.start().then((_) {}, onError: (Object _) {}));
  return changes.stream;
});

typedef _HiveHostClient = ({HostRef host, DshClient client});

/// Tells each Host the person's picks for new chats with each agent on that Host
/// once local preferences have loaded, so sessions agents open for each other
/// start the same way, and again whenever a pick changes.
final _hiveDefaultsProvider = Provider.autoDispose.family<void, _HiveHostClient>((ref, target) {
  final agents = ref.watch(
    _hiveViewProvider(target.client).select((view) => [...?view.value?.agents.map((agent) => agent.id)].join('\n')),
  );
  if (agents.isEmpty) return;
  final defaults = <String, ({String? model, String? mode, String? effort})>{};
  var allLoaded = true;
  for (final id in agents.split('\n')) {
    final picked = ref.watch(
      agentHostDefaultsProvider((host: target.host, backend: id))
          .select((d) => (loaded: d.loaded, model: d.model, mode: d.mode, effort: d.effort)),
    );
    if (!picked.loaded) {
      allLoaded = false;
    } else {
      defaults[id] = (model: picked.model, mode: picked.mode, effort: picked.effort);
    }
  }
  if (!allLoaded) return;
  unawaited(ref.read(hiveWatchProvider(target.client)).keepDefaults(defaults).then((_) {}, onError: (Object _) {}));
});

/// Keeps this phone's cross-device [HiveNode] bridge alive while connected to a paired
/// computer, relay, or agent-host/joinHive SSH host with [AppSettings.hiveAcross] enabled,
/// so both sides keep seeing each other in Hive even when [HivePage] is not open on the phone.
final hiveAcrossBridgeProvider = Provider.autoDispose<void>((ref) {
  if (isDesktop) return;
  final across = ref.watch(settingsProvider.select((s) => s.loaded && s.hiveAcross));
  if (!across) return;
  final active = ref.watch(activeHostProvider);
  final activeConn = ref.watch(activeConnectionProvider.select((c) => c.value));
  final remote = activeConn?.client;
  if (remote == null || activeConn!.isLocal || !remote.canReachAgentBackends) return;
  if (active.kind == HostKind.computer && !active.isThisComputer) {
    if (activeConn.kind != HostKind.computer) return;
  } else if (active.kind == HostKind.relay) {
    if (activeConn.kind != HostKind.relay) return;
  } else if (active.kind == HostKind.ssh) {
    if (activeConn.kind != HostKind.ssh) return;
    final sshConfig = ref.watch(hostsProvider.select((s) => s.sshById(active.id)));
    final explicitJoinOrAgentsOnly = sshConfig != null && (sshConfig.joinHive || sshConfig.dshMode == SshDshMode.none);
    final sshOn =
        explicitJoinOrAgentsOnly ||
        (remote.agentHost != null &&
            ((ref.watch(_hiveSshAgentHostIdsProvider).value?.contains(active.id) ?? false) ||
                (ref.exists(agentHostProvider(active)) &&
                    ref.watch(agentHostProvider(active).select((v) => v.on || v.service != null)))));
    if (!sshOn) return;
  } else {
    return;
  }
  // Listen (not watch) so view ticks do not rebuild the shell or bridge provider.
  ref.listen(_hiveViewProvider(remote), (_, _) {});
  final local = ref.watch(localConnectionProvider.select((c) => c.value?.client));
  if (local != null && local.canReachAgentBackends) {
    ref.listen(_hiveViewProvider(local), (_, _) {});
  }
});

/// Managed SSH host ids observed with `agent-host` running in this app session
/// (covers SSH hosts where `agent-host` was already installed externally without toggling the switch).
class _ObservedSshAgentHosts extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void mark(String id) {
    if (!state.contains(id)) state = {...state, id};
  }
}

final _observedSshAgentHostsProvider = NotifierProvider<_ObservedSshAgentHosts, Set<String>>(
  _ObservedSshAgentHosts.new,
);

bool _isPinnedJoinHiveSsh(SshHostConfig h) =>
    h.joinHive && h.hostKeyFingerprint != null && h.hostKeyFingerprint!.isNotEmpty;

/// Saved SSH hosts whose standalone `agent-host` is enabled (`agent_host.on.<id>`
/// in SharedPreferences, pinned `joinHive` hosts, or discovered active in this
/// session and not explicitly turned off). Unpinned SSH hosts are never auto-dialed
/// for `joinHive`.
final _hiveSshAgentHostIdsProvider = FutureProvider.autoDispose<List<String>>((ref) async {
  final sshHosts = ref.watch(
    hostsProvider.select(
      (s) => [
        for (final h in s.ssh) '${h.id}\t${_isPinnedJoinHiveSsh(h) ? 1 : 0}',
      ].join('\n'),
    ),
  );
  if (sshHosts.isEmpty) return const [];
  ref.watch(agentBackendsRefreshProvider);
  final observed = ref.watch(_observedSshAgentHostsProvider);
  SharedPreferences? prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (_) {
    prefs = null;
  }
  final enabled = <String>[];
  for (final line in sshHosts.split('\n')) {
    final parts = line.split('\t');
    final id = parts[0];
    final joinedPinned = parts.length > 1 && parts[1] == '1';
    final pref = prefs?.getBool('agent_host.on.$id');
    // On desktop, SshHostConfig.joinHive is the explicit Hive toggle so leaving Hive
    // removes the host even if agent_host.on.<id> was previously true or observed.
    if (joinedPinned || (!isDesktop && (pref == true || (pref == null && observed.contains(id))))) {
      enabled.add(id);
    }
  }
  return enabled;
});

/// Whether any cross-device host (paired computer, online relay host, or Hive-enabled SSH host) is configured.
final hiveHasCrossDeviceHostsProvider = Provider.autoDispose<bool>((ref) {
  final computers = ref.watch(computersProvider.select((s) => s.computers));
  if (computers.isNotEmpty) return true;
  final hasJoinSsh = ref.watch(hostsProvider.select((s) => s.ssh.any(_isPinnedJoinHiveSsh)));
  if (hasJoinSsh) return true;
  if (!isDesktop) {
    final relayHosts = ref.watch(
      relayAccountProvider.select((a) => a.value?.signedIn == true ? a.value!.hosts : const <RelayHost>[]),
    );
    if (unmergedRelayHosts(relayHosts, computers).isNotEmpty) return true;
  }
  final sshIds = ref.watch(_hiveSshAgentHostIdsProvider).value ?? const <String>[];
  return sshIds.isNotEmpty;
});

/// Serializes introduction batches onto [ComputerIntroducer] so a late-connecting SSH
/// `agent-host` is merged and run after an in-flight batch instead of being dropped.
class _HiveIntroQueue {
  _HiveIntroQueue(this._introducer);

  final ComputerIntroducer _introducer;
  Map<String, DshConnection>? _queued;
  Future<void>? _active;

  void submit(Map<String, DshConnection> agents) {
    if (agents.length < 2) return;
    _queued = {...?_queued, ...agents};
    _active ??= _drain();
  }

  Future<void> _drain() async {
    try {
      while (_queued != null) {
        final batch = _queued!;
        _queued = null;
        await _introducer.run(batch);
      }
    } finally {
      _active = null;
    }
  }
}

final _hiveIntroQueueProvider = Provider<_HiveIntroQueue>(
  (ref) => _HiveIntroQueue(ref.watch(computerIntroducerProvider)),
);

/// Introduces connected paired computers and SSH `agent-host` gateways in a single pass
/// when cross-device Hive is enabled, so paired computers and SSH nodes never race on
/// [ComputerIntroducer] and drop each other.
final _hiveIntroductionsProvider = Provider.autoDispose<void>((ref) {
  final across = ref.watch(settingsProvider.select((s) => s.loaded && s.hiveAcross));
  if (!across) return;
  final sshIdsAsync = ref.watch(_hiveSshAgentHostIdsProvider);
  if (sshIdsAsync.isLoading) return;
  final sshIds = sshIdsAsync.value ?? const <String>[];
  final active = ref.watch(activeHostProvider);
  final computerOpeners = <String, Future<DshConnection?> Function()>{};
  for (final computer in ref.watch(computersProvider.select((s) => s.computers.map((c) => c.id).toList()))) {
    final refHost = HostRef.computer(computer);
    final conn = refHost == active
        ? ref.watch(activeConnectionProvider).value
        : ref.watch(remoteConnectionProvider(refHost)).value;
    if (conn?.client.agentHost case final host?) computerOpeners[computer] = host;
  }
  final sshOpeners = <Future<DshConnection?> Function()>[];
  for (final sshId in sshIds) {
    final refHost = HostRef.ssh(sshId);
    final conn = refHost == active
        ? ref.watch(activeConnectionProvider).value
        : ref.watch(remoteConnectionProvider(refHost)).value;
    if (conn?.client.agentHost case final host?) sshOpeners.add(host);
  }
  if (computerOpeners.length + sshOpeners.length < 2) return;
  final queue = ref.read(_hiveIntroQueueProvider);
  unawaited(() async {
    final agents = <String, DshConnection>{};
    for (final MapEntry(:key, :value) in computerOpeners.entries) {
      if (!ref.mounted) return;
      try {
        final conn = await value();
        if (!ref.mounted) return;
        if (conn != null) agents[key] = conn;
      } on Object {
        // Not reachable now: met when it is.
      }
    }
    for (final open in sshOpeners) {
      if (!ref.mounted) return;
      try {
        final conn = await open();
        if (!ref.mounted) return;
        if (conn == null) continue;
        final gw = await conn.gatewayState();
        if (!ref.mounted) return;
        if (gw.id.isNotEmpty) agents[gw.id] = conn;
      } on Object {
        // Unreachable or older host without gateway: phone HiveNode relay still connects them.
      }
    }
    if (!ref.mounted || agents.length < 2) return;
    queue.submit(agents);
  }());
});

/// One device of the hive and what is known of it. [watch] is null where nothing can
/// be asked of it.
@immutable
class HiveSource {
  const HiveSource({
    required this.host,
    required this.name,
    required this.phone,
    required this.view,
    this.client,
    this.watch,
    this.defaultModes = const {},
    this.direct = true,
    this.mobileDevice,
  });

  final HostRef host;
  final String name;

  /// This app's own device (this phone on mobile, this computer on desktop).
  final bool phone;
  final HiveHostView view;
  final DshClient? client;
  final HiveWatch? watch;

  /// Saved new-chat permission mode on this Host, by agent id.
  final Map<String, String> defaultModes;

  /// False for a mesh neighbour or gateway-only paired device that has no direct [DshClient]
  /// from this app (its chat cannot be switched to directly, though rooms reach its agents via [watch]).
  final bool direct;

  /// Explicit phone/computer override for devices discovered over the mesh or gateway;
  /// null falls back to [phone] on mobile and computer on desktop.
  final bool? mobileDevice;

  /// Whether this device is a phone (used for its icon on the map and room picker).
  bool get mobile => mobileDevice ?? (phone && !isDesktop);
}

/// The phone first, then the Host the App works with when that is another device.
final hiveSourcesProvider = Provider.autoDispose<List<HiveSource>>((ref) => _hiveSources(ref, across: true));

/// The same without the paired computers: nothing is connected for it that the chat does
/// not hold already. What the key in the chat's header goes by.
final hiveNearProvider = Provider.autoDispose<HiveModel>((ref) => HiveModel.of(_hiveSources(ref, across: false)));

List<GatewayDevice> _gatewayDevices(Ref ref) {
  if (!isDesktop) return const [];
  try {
    return ref.watch(thisComputerProvider.select((c) => c.gateway?.devices)) ?? const [];
  } on UnimplementedError {
    return const [];
  }
}

List<HiveSource> _hiveSources(Ref ref, {required bool across}) {
  HiveSource source(HostRef host, HostConnection? connection, {required bool phone}) {
    final client = connection?.client, reach = client != null && client.canReachAgentBackends;
    if (reach) ref.watch(_hiveDefaultsProvider((host: host, client: client)));
    final view = reach ? ref.watch(_hiveViewProvider(client)).value : null;
    final defaultModes = <String, String>{
      for (final agent in view?.agents ?? const <({String id, String label})>[])
        agent.id: ?ref.watch(agentHostDefaultsProvider((host: host, backend: agent.id)).select((d) => d.mode)),
    };
    return HiveSource(
      host: host,
      // The App's own device: on a computer, the computer.
      name: phone
          ? (isDesktop ? appL10n.desktopThisComputer : appL10n.commonThisPhone)
          : connection?.name ?? connection?.label ?? view?.name ?? ref.watch(hostNameProvider(host)) ?? '',
      phone: phone,
      view: view ?? HiveHostView.empty,
      client: client,
      watch: reach ? ref.watch(hiveWatchProvider(client)) : null,
      defaultModes: defaultModes,
    );
  }

  final active = ref.watch(activeHostProvider), connection = ref.watch(activeConnectionProvider).value;
  if (active.kind == HostKind.ssh && connection != null && ref.exists(agentHostProvider(active))) {
    ref.listen(agentHostProvider(active).select((v) => v.on || v.service != null), (_, next) {
      if (next && !ref.read(_observedSshAgentHostsProvider).contains(active.id)) {
        Future.microtask(() {
          if (ref.mounted) ref.read(_observedSshAgentHostsProvider.notifier).mark(active.id);
        });
      }
    }, fireImmediately: true);
  }
  // The App's own device: the phone's engine, or on a computer that computer's host.
  final here = isDesktop ? const HostRef.computer('this') : HostRef.local;
  final own = !isDesktop
      ? ref.watch(localConnectionProvider).value
      : (ref.watch(thisHostAgentsConnectionProvider) ??
            (active == here ? connection : ref.watch(remoteConnectionProvider(here)).value));
  final remote = active != here && active.kind != HostKind.local && connection != null && !connection.isLocal;
  final near = [source(here, own, phone: true), if (remote) source(active, connection, phone: false)];
  if (!across) return near;
  // Paired computers and agent-host-enabled SSH hosts are devices of the hive too,
  // connected for as long as it is shown.
  final hiveAcross = ref.watch(settingsProvider.select((s) => s.loaded && s.hiveAcross));
  if (!hiveAcross) return near;
  ref.watch(_hiveIntroductionsProvider);
  final computers = ref.watch(computersProvider.select((s) => s.computers));
  final sshHosts = ref.watch(hostsProvider.select((s) => s.ssh));
  final relayHosts = isDesktop
      ? const <RelayHost>[]
      : ref.watch(
          relayAccountProvider.select((a) => a.value?.signedIn == true ? a.value!.hosts : const <RelayHost>[]),
        );
  final otherComputers = [
    for (final computer in computers)
      if (HostRef.computer(computer.id) != active && HostRef.computer(computer.id) != here)
        HostRef.computer(computer.id),
  ];
  final otherRelays = [
    for (final relay in unmergedRelayHosts(relayHosts, computers))
      if (relay.online && HostRef.relay(relay.id, name: relay.name) != active)
        HostRef.relay(relay.id, name: relay.name),
  ];
  // Strictly enforce TOFU for concurrent joinHive auto-dial: unpinned SSH hosts never auto-connect.
  final pinnedJoinSsh = [
    for (final ssh in sshHosts)
      if (_isPinnedJoinHiveSsh(ssh) && HostRef.ssh(ssh.id) != active && HostRef.ssh(ssh.id) != here)
        HostRef.ssh(ssh.id),
  ];
  final pinnedJoinSshSet = pinnedJoinSsh.toSet();
  final otherSsh = [
    for (final sshId in ref.watch(_hiveSshAgentHostIdsProvider).value ?? const <String>[])
      if (HostRef.ssh(sshId) != active &&
          HostRef.ssh(sshId) != here &&
          !pinnedJoinSshSet.contains(HostRef.ssh(sshId)))
        HostRef.ssh(sshId),
  ];

  // Guard against duplicate HiveSources when a paired computer, relay host, or SSH host
  // reaches the same underlying host (matching view.id or gatewayId).
  final seenDirectIds = <String>{};
  void markDirect(HiveSource s) {
    if (s.view.id.isNotEmpty) seenDirectIds.add(s.view.id);
    final gatewayId = s.client?.remoteCarrier?.gatewayId;
    if (gatewayId != null && gatewayId.isNotEmpty) seenDirectIds.add(gatewayId);
    if (s.host.kind == HostKind.computer && !s.host.isThisComputer && s.host.id.isNotEmpty) {
      seenDirectIds.add(s.host.id);
    }
  }

  bool isDuplicateDirect(HiveSource s) {
    if (s.view.id.isNotEmpty && seenDirectIds.contains(s.view.id)) return true;
    final gatewayId = s.client?.remoteCarrier?.gatewayId;
    if (gatewayId != null && gatewayId.isNotEmpty && seenDirectIds.contains(gatewayId)) return true;
    if (s.host.kind == HostKind.computer && !s.host.isThisComputer && seenDirectIds.contains(s.host.id)) {
      return true;
    }
    return false;
  }

  final direct = <HiveSource>[];
  for (final s in near) {
    if (direct.isNotEmpty && isDuplicateDirect(s)) continue;
    markDirect(s);
    direct.add(s);
  }
  void addDirect(HostRef host, HostConnection? conn, {required bool requireConnected}) {
    if (requireConnected && conn == null) return;
    final candidate = source(host, conn, phone: false);
    if (requireConnected && candidate.view.id.isEmpty) return;
    if (isDuplicateDirect(candidate)) return;
    markDirect(candidate);
    direct.add(candidate);
  }

  for (final host in otherComputers) {
    addDirect(host, ref.watch(remoteConnectionProvider(host)).value, requireConnected: false);
  }
  for (final host in otherRelays) {
    addDirect(host, ref.watch(remoteConnectionProvider(host)).value, requireConnected: false);
  }
  for (final host in pinnedJoinSsh) {
    addDirect(host, ref.watch(remoteConnectionProvider(host)).value, requireConnected: false);
  }
  for (final host in otherSsh) {
    addDirect(host, ref.watch(remoteConnectionProvider(host)).value, requireConnected: true);
  }

  // Collect reachable mesh neighbours discovered behind any directly watched Host,
  // deduplicated against direct sources and matched with online gateway devices on desktop.
  final gatewayDevices = _gatewayDevices(ref);
  final seenHostIds = <String>{
    ...seenDirectIds,
    for (final s in direct)
      if (s.view.id.isNotEmpty) s.view.id,
  };
  final rawNeighbours = <({HiveHostView view, HiveWatch watch})>[];
  for (final s in direct) {
    final watch = s.watch;
    if (watch == null) continue;
    for (final neighbour in s.view.neighbours) {
      if (neighbour.id.isEmpty || !seenHostIds.add(neighbour.id)) continue;
      rawNeighbours.add((view: neighbour, watch: watch));
    }
  }

  final directComputerNames = {
    for (final s in direct)
      if (!s.phone && s.name.isNotEmpty) s.name.trim().toLowerCase(),
  };
  final unmatchedPhones = [
    for (final d in gatewayDevices)
      if (!d.computer && d.online) d,
  ];
  final unmatchedComputers = [
    for (final d in gatewayDevices)
      if (d.computer && d.online && !directComputerNames.contains(d.name.trim().toLowerCase())) d,
  ];

  GatewayDevice? takeByName(List<GatewayDevice> pool, String name) {
    final lower = name.trim().toLowerCase();
    if (lower.isEmpty) return null;
    for (var i = 0; i < pool.length; i++) {
      if (pool[i].name.trim().toLowerCase() == lower) return pool.removeAt(i);
    }
    return null;
  }

  // Two-pass match so explicitly phone-like neighbours (or exact name matches) claim
  // online phones first before falling back by pool emptiness, avoiding duplicates.
  final matched = List<({GatewayDevice? device, bool mobile})?>.filled(rawNeighbours.length, null);
  for (var i = 0; i < rawNeighbours.length; i++) {
    final neighbour = rawNeighbours[i].view;
    if (takeByName(unmatchedPhones, neighbour.name) case final phone?) {
      matched[i] = (device: phone, mobile: true);
    } else if (takeByName(unmatchedComputers, neighbour.name) case final computer?) {
      matched[i] = (device: computer, mobile: false);
    } else if (neighbour.isPhone ||
        neighbour.name.trim().toLowerCase() == 'localhost' ||
        neighbour.agents.any((a) => a.id == 'dsh')) {
      final phone = unmatchedPhones.isNotEmpty ? unmatchedPhones.removeAt(0) : null;
      if (neighbour.isPhone || phone != null) matched[i] = (device: phone, mobile: true);
    }
  }
  for (var i = 0; i < rawNeighbours.length; i++) {
    if (matched[i] != null) continue;
    if (unmatchedComputers.isEmpty && unmatchedPhones.isNotEmpty) {
      matched[i] = (device: unmatchedPhones.removeAt(0), mobile: true);
    } else if (unmatchedPhones.isEmpty && unmatchedComputers.isNotEmpty) {
      matched[i] = (device: unmatchedComputers.removeAt(0), mobile: false);
    } else {
      matched[i] = (device: null, mobile: false);
    }
  }

  final discovered = <HiveSource>[
    for (var i = 0; i < rawNeighbours.length; i++)
      () {
        final (:view, :watch) = rawNeighbours[i];
        final info = matched[i]!;
        final pairedName = info.device?.name.trim() ?? '';
        final rawName = view.name.trim();
        return HiveSource(
          host: HostRef.computer(view.id),
          name: pairedName.isNotEmpty ? pairedName : (rawName.isNotEmpty ? rawName : view.id),
          phone: false,
          mobileDevice: info.mobile,
          direct: false,
          view: view,
          watch: watch,
        );
      }(),
  ];

  // Online paired phones that have not published a hive feed yet (older APK, engine stopped,
  // or cross-device Hive disabled on the phone) still appear as connected devices on desktop.
  final gatewayOnlyPhones = [
    for (final device in unmatchedPhones)
      HiveSource(
        host: HostRef.computer('device:${device.id}'),
        name: device.name.trim().isNotEmpty ? device.name : appL10n.commonThisPhone,
        phone: false,
        mobileDevice: true,
        direct: false,
        view: HiveHostView.empty,
      ),
  ];

  return [...direct, ...discovered, ...gatewayOnlyPhones];
}

/// A cell of the honeycomb: an agent, or the person.
@immutable
class HiveCell {
  const HiveCell({
    required this.id,
    required this.device,
    required this.agent,
    required this.name,
    this.session,
    this.busy = false,
    this.waiting = false,
    this.asked = false,
    this.task,
    this.room,
    this.doing,
    this.still,
    this.asks = const [],
    this.mode,
    this.syntheticBypass = false,
  });

  /// [HiveCell.id] of the person.
  static const you = 'you';

  final String id;

  /// Its place in [HiveModel.devices].
  final int device;

  /// The backend (`codex`); [you] for the person.
  final String agent;
  final String name;

  /// The session it works in, when it has one.
  final String? session;
  final bool busy;

  /// It cannot go on without the person.
  final bool waiting;

  /// Another agent waits for its answer.
  final bool asked;

  /// What it has in hand, and the room that is for.
  final RoomTask? task;
  final String? room;

  /// The call it makes right now.
  final HiveDoing? doing;

  /// Since when nothing was heard of it, once that is long.
  final int? still;

  /// What it waits for the person to decide in its own conversation, answered from here too.
  final List<HiveAsk> asks;

  /// Effective permission mode of this agent/session, when known.
  final String? mode;

  /// True when bypass runs via Host-side synthetic auto-approval.
  final bool syntheticBypass;

  bool get isBypassMode => agentModeIsBypass(mode);
  bool get isYou => agent == you;
}

enum HiveEventKind { say, claim, step, done, need, back, trouble, afresh }

/// Something that happened, for the map, the list and the timeline alike.
@immutable
class HiveEvent {
  const HiveEvent({
    required this.id,
    required this.time,
    required this.kind,
    required this.from,
    required this.text,
    this.to = const [],
    this.all = false,
    this.ask = false,
    this.about,
    this.room,
    this.task,
  });

  final String id;
  final int time;
  final HiveEventKind kind;

  /// Cells.
  final String from;
  final List<String> to;

  /// Said to everybody in the room.
  final bool all;

  /// It wants an answer.
  final bool ask;

  /// The ask it is, or answers.
  final String? about;

  /// What was said, or the task's title; for a step, the step that comes next.
  final String text;
  final String? room;
  final RoomTask? task;

  /// What a glance shows.
  String get headline => headlineOf(text);
}

@immutable
class HiveRoom {
  const HiveRoom({
    required this.id,
    required this.source,
    required this.log,
    required this.view,
    required this.cells,
    this.places = const {},
  });

  final String id;

  /// The device through which the person takes part.
  final HiveSource source;
  final RoomLog log;
  final RoomView view;

  /// Where each seat is on the map; the person is [roomYou].
  final Map<String, String> cells;

  /// The names of the devices its members are on, by seat; null for one out of reach.
  final Map<String, String?> places;

  /// Its members are on more than one device.
  bool get spread => {for (final seat in view.seats.values) seat.node}.length > 1;

  /// Members whose device cannot be reached now.
  List<RoomSeat> get away => spread
      ? [
          for (final seat in view.seats.values)
            if (places[seat.id] == null) seat,
        ]
      : const [];

  bool get over => view.tasks.isNotEmpty && done == view.tasks.length;

  /// Every task is done and a closing review has been asked for all of them.
  bool get finished => view.allFinished;

  int get last => view.records.lastOrNull?.time ?? 0;
  int get done => view.tasks.values.where((task) => task.state == RoomTaskState.done).length;

  /// The first decision that waits for the person.
  RoomTask? get question => view.tasks.values.where((task) => task.state == RoomTaskState.need).firstOrNull;
}

@immutable
class HiveModel {
  const HiveModel({
    required this.devices,
    required this.cells,
    required this.rooms,
    required this.events,
    this.away = const {},
  });

  final List<HiveSource> devices;

  /// Cells by id: the person's first, then device by device.
  final Map<String, HiveCell> cells;

  /// Members of rooms whose device cannot be reached now. They are nowhere on the map, but
  /// what they said stays.
  final Map<String, HiveCell> away;

  /// Whoever [id] is, here or away.
  HiveCell? who(String? id) => cells[id] ?? away[id];

  /// The name of the device [cell] is on; null when that cannot be reached.
  String? placeOf(HiveCell cell) => cell.device < 0 ? null : devices[cell.device].name;

  /// The one last spoken in first.
  final List<HiveRoom> rooms;

  /// Oldest first.
  final List<HiveEvent> events;

  int get agents => cells.length - 1;
  int get busy => cells.values.where((cell) => cell.busy).length;

  HiveRoom? room(String? id) => rooms.where((room) => room.id == id).firstOrNull;

  /// Who in [room] stands still in its own conversation until the person allows something.
  List<HiveCell> heldUp(HiveRoom room) => [
    for (final id in room.cells.values)
      if (cells[id] case final cell?
          when cell.waiting && cell.task?.state != RoomTaskState.need && cell.room == room.id)
        cell,
  ];

  /// Where [room] stands still with work left: nobody is at it, and a word gets it going
  /// again. A moment between two turns is none.
  RoomTask? stuck(HiveRoom room, int now) {
    if (room.view.paused || now - room.last < 90_000 || room.question != null || heldUp(room).isNotEmpty) return null;
    if (room.cells.values.any((id) => cells[id]?.busy ?? false)) return null;
    // A member on a device out of reach works on there.
    final away = {for (final seat in room.away) seat.id};
    if (room.view.tasks.values.any((task) => task.state == RoomTaskState.doing && away.contains(task.who))) return null;
    return room.view.tasks.values.where((task) => task.state != RoomTaskState.done).firstOrNull;
  }

  /// The cells that work with [id] on something.
  Set<String> matesOf(String id) => {
    for (final room in rooms)
      if (room.cells.containsValue(id)) ...room.cells.values,
  }..remove(id);

  /// The hive now, or as it was at [until] (milliseconds).
  factory HiveModel.of(List<HiveSource> sources, {int? until}) {
    final cells = <String, HiveCell>{
      HiveCell.you: HiveCell(id: HiveCell.you, device: 0, agent: HiveCell.you, name: appL10n.hiveYou),
    };
    final rooms = <HiveRoom>[], events = <HiveEvent>[];
    final devices = [for (final (index, source) in sources.indexed) _Device(index, source)];
    _Device? deviceOf(String host) =>
        host.isEmpty ? null : devices.where((device) => device.source.view.id == host).firstOrNull;

    // Every Host a room is on keeps all of it, as far as it has heard.
    final copies = <String, List<(_Device, RoomLog)>>{};
    final deletedRoomIds = <String>{
      for (final device in devices) ...device.source.view.deletedRooms,
    };
    for (final device in devices) {
      device.source.view.rooms.forEach((id, log) => (copies[id] ??= []).add((device, log)));
    }
    final held = <String, ({RoomTask task, String room})>{}, away = <String, HiveCell>{};
    // A cell that is a member's session goes by that member's name.
    final named = <String, String>{};
    final seatModes = <(String, String), String>{};
    String absent(RoomSeat seat, {String? key}) {
      final id = key ?? 'away:${seat.node}/${seat.agent}';
      away[id] = HiveCell(id: id, device: -1, agent: seat.agent, name: hiveSeatName(seat), mode: seat.mode);
      return id;
    }

    copies.forEach((id, copies) {
      if (deletedRoomIds.contains(id)) return;
      final log = RoomLog.merged([for (final (_, log) in copies) log]), shown = log.view(until: until);
      if (shown.records.isEmpty || shown.deleted) return;
      if (shown.each) {
        for (final task in shown.tasks.values) {
          if (shown.seats[task.who] ?? shown.formerSeats[task.who] case final seat?) {
            task.title = appL10n.hiveViewOf(hiveSeatName(seat));
          }
        }
      }
      final homes = {for (final seat in shown.seats.values) seat.id: deviceOf(seat.node)};
      final seats = {
        roomYou: HiveCell.you,
        for (final seat in shown.seats.values) seat.id: homes[seat.id]?.cellOfSeat(id, seat) ?? absent(seat),
      };
      final eventCells = {
        ...seats,
        for (final seat in shown.formerSeats.values) seat.id: absent(seat, key: 'former:$id/${seat.id}'),
      };
      // Prefer a directly watched Host holding a copy of this room; a room seen only on a
      // remote mesh neighbour is kept read-only so RPCs are not sent to the wrong Host.
      final directHolder = [
        for (final (device, _) in copies)
          if (device.source.direct && device.source.watch != null) device,
      ].firstOrNull;
      final firstSource = copies.first.$1.source;
      final roomSource =
          directHolder?.source ??
          (firstSource.direct
              ? firstSource
              : HiveSource(
                  host: firstSource.host,
                  name: firstSource.name,
                  phone: firstSource.phone,
                  mobileDevice: firstSource.mobile,
                  direct: false,
                  view: firstSource.view,
                ));
      rooms.add(
        HiveRoom(
          id: id,
          source: roomSource,
          log: log,
          view: shown,
          cells: seats,
          places: {for (final seat in shown.seats.values) seat.id: deviceOf(seat.node)?.source.name},
        ),
      );
      for (final seat in shown.seats.values) {
        final cellId = seats[seat.id]!;
        if (shown.held(seat.id) case final task?) held[cellId] = (task: task, room: id);
        if (seat.name.isNotEmpty && (homes[seat.id]?.sits(id, seat) ?? false)) named[cellId] = seat.name;
        if (seat.mode case final mode?) seatModes[(id, cellId)] = mode;
      }
      events.addAll(_eventsOf(id, shown, eventCells));
    });

    // An ask between devices goes by one name on both: `a7@host`.
    String? askOf(_Device device, HiveTalk talk) =>
        talk.ask == null || talk.ask!.contains('@') ? talk.ask : '${device.at}:${talk.ask}';
    final answered = {
      for (final device in devices)
        for (final talk in device.source.view.talk)
          if (talk.kind == PeerMessageKind.answer || talk.kind == PeerMessageKind.noAnswer) askOf(device, talk),
    };
    final asked = <String>{};
    for (final device in devices) {
      // `codex/<session>@host` is on another device.
      String? cellOf(String key) => switch (key.split('@')) {
        [final there, final host] => deviceOf(host)?.cellOf(there),
        _ => device.cellOf(key),
      };
      for (final (n, talk) in device.source.view.talk.indexed) {
        if (until != null && talk.time > until) continue;
        final from = cellOf(talk.from), to = cellOf(talk.to), wants = talk.kind == PeerMessageKind.ask;
        if (from == null || to == null) continue;
        if (wants && until == null && !answered.contains(askOf(device, talk))) asked.add(to);
        if (talk.text.isEmpty) continue;
        events.add(
          HiveEvent(
            id: '${device.at}#${talk.time}#$n',
            time: talk.time,
            kind: HiveEventKind.say,
            from: from,
            to: [to],
            ask: wants,
            about: askOf(device, talk),
            text: talk.text,
          ),
        );
      }
    }
    for (final device in devices) {
      device.found.forEach((id, cell) {
        final (:task, :room) = held[id] ?? (task: null, room: cell.session?.room);
        // An earlier moment is known by what was in hand, not by what ran.
        final now = until == null, session = now ? cell.session : null;
        final seatMode = room == null ? null : seatModes[(room, id)];
        cells[id] = HiveCell(
          id: id,
          device: device.index,
          agent: cell.agent,
          name: named[id] ?? cell.name,
          session: cell.session?.key,
          busy: now ? session?.busy ?? false : task?.state == RoomTaskState.doing,
          waiting: task?.state == RoomTaskState.need || (session?.waiting ?? false),
          asked: asked.contains(id) && (session?.busy ?? false),
          task: task,
          room: room,
          doing: session?.doing,
          still: session?.still,
          asks: device.source.direct ? (session?.asks ?? const []) : const [],
          mode: session?.mode ?? seatMode ?? device.source.defaultModes[cell.agent],
          syntheticBypass: session?.syntheticBypass ?? false,
        );
      });
    }
    rooms.sort((a, b) => b.last - a.last);
    events
      ..removeWhere((event) => !cells.containsKey(event.from) && !away.containsKey(event.from))
      ..sort((a, b) => a.time - b.time);
    return HiveModel(devices: sources, cells: cells, rooms: rooms, events: events, away: away);
  }

  static Iterable<HiveEvent> _eventsOf(String room, RoomView view, Map<String, String> cells) sync* {
    for (final record in view.records) {
      final from = cells[record.by];
      if (from == null) continue;
      HiveEvent event(
        HiveEventKind kind,
        String text, {
        List<String> to = const [],
        bool ask = false,
        RoomTask? task,
      }) => HiveEvent(
        id: record.id,
        time: record.time,
        kind: kind,
        from: from,
        to: to.isNotEmpty || kind != HiveEventKind.say
            ? to
            : [
                for (final cell in {...cells.values})
                  if (cell != from) cell,
              ],
        all: kind == HiveEventKind.say && to.isEmpty,
        ask: ask,
        about: kind == HiveEventKind.say ? record.ask : null,
        text: text,
        room: room,
        task: task,
      );
      if (record.say case final say? when say.isNotEmpty) {
        yield event(
          HiveEventKind.say,
          say,
          to: [for (final seat in record.to) ?cells[seat]],
          ask: record.kind == 'ask',
        );
        continue;
      }
      if (record.trouble case final why?) yield event(HiveEventKind.trouble, why);
      if (record.afresh) yield event(HiveEventKind.afresh, '');
      final change = record.change, task = view.tasks[record.task];
      if (change == null || task == null) continue;
      final who = cells[change['who'] ?? task.who] ?? from;
      HiveEvent at(String cell, HiveEventKind kind, String text) =>
          HiveEvent(id: record.id, time: record.time, kind: kind, from: cell, text: text, room: room, task: task);
      switch (change['state']) {
        // Everybody was given the same, and what came of it are their own words.
        case 'doing' when view.each:
          break;
        case 'done' when view.each:
          yield HiveEvent(
            id: record.id,
            time: record.time,
            kind: HiveEventKind.say,
            from: from,
            to: const [HiveCell.you],
            text: task.result ?? '',
            room: room,
          );
        case 'doing' when change['who'] != null:
          yield at(who, HiveEventKind.claim, task.title);
        case 'done':
          yield at(from, HiveEventKind.done, task.title);
        case 'need':
          yield at(from, HiveEventKind.need, '${change['question'] ?? task.title}');
        case 'open':
          yield at(from, HiveEventKind.back, task.title);
        case null when change['step'] is int:
          final step = change['step'] as int;
          yield at(from, HiveEventKind.step, step < task.steps.length ? task.steps[step] : task.title);
      }
    }
  }
}

/// The cells of one device: one for every agent, and one more for each further session of
/// it at work.
class _Device {
  _Device(this.index, this.source) : at = '${source.host.kind.name}:${source.host.id}' {
    for (final agent in source.view.agents) {
      final working = [
        for (final session in source.view.sessions)
          if (session.agent == agent.id && (session.busy || session.waiting || session.room != null)) session,
      ];
      final name = hiveAgentName(agent.id, agent.label);
      found['$at/${agent.id}'] = (agent: agent.id, name: name, session: working.firstOrNull);
      for (final (n, session) in working.indexed) {
        final id = n == 0 ? '$at/${agent.id}' : '$at/${session.key}';
        _bySession[session.key] = id;
        found[id] = (agent: agent.id, name: name, session: session);
      }
    }
  }

  final int index;
  final HiveSource source;
  final String at;
  final found = <String, ({String agent, String name, HiveSession? session})>{};
  final _bySession = <String, String>{};

  String cellOf(String key) => _bySession[key] ?? '$at/${key.split('/').first}';

  /// [seat] of [room] has a session here.
  bool sits(String room, RoomSeat seat) => source.view.sessions.any((s) => s.room == room && s.seat == seat.id);

  String cellOfSeat(String room, RoomSeat seat) {
    final session = source.view.sessions.where((s) => s.room == room && s.seat == seat.id).firstOrNull;
    return session == null ? '$at/${seat.agent}' : cellOf(session.key);
  }
}

/// What people call a member of a room: its own name, else its agent's.
String hiveSeatName(RoomSeat seat) => seat.name.isEmpty ? hiveAgentName(seat.agent, seat.label) : seat.name;

/// What people call an agent.
String hiveAgentName(String id, String label) => switch (id) {
  'dsh' || 'acp:dsh' => 'DSH',
  'claude' => 'Claude',
  'codex' => 'Codex',
  _ => label,
};

/// Grace window bridging the short gap between a cross-device `#finish` record (or
/// direct ask handoff) and the remote host reporting `busy`, without permanently leaking
/// the relay when no closing reply follows.
const _relayGrace = Duration(seconds: 15);

enum _RelayNeed { none, grace, hold }

_RelayNeed _relayNeed(HiveModel model) {
  var need = _RelayNeed.none;

  bool roomActive(HiveRoom room) => room.cells.entries.any((entry) {
    if (entry.key == roomYou) return false;
    final cell = model.cells[entry.value];
    return cell != null && cell.room == room.id && (cell.busy || cell.asked || cell.waiting);
  });

  for (final room in model.rooms) {
    if (!room.spread || room.view.paused) continue;
    if (roomActive(room)) return _RelayNeed.hold;
    if (room.view.tasks.isNotEmpty && !room.finished) return _RelayNeed.hold;
    if (!room.view.settled) need = _RelayNeed.grace;
  }

  final byHost = {
    for (final source in model.devices)
      if (source.view.id.isNotEmpty) source.view.id: source.view,
  };
  String? askKey(HiveSource source, HiveTalk talk) =>
      talk.ask == null || talk.ask!.contains('@') ? talk.ask : '${source.host.kind.name}:${source.host.id}:${talk.ask}';
  final answered = {
    for (final source in model.devices)
      for (final talk in source.view.talk)
        if (talk.kind == PeerMessageKind.answer || talk.kind == PeerMessageKind.noAnswer) ?askKey(source, talk),
  };

  (HiveHostView?, String, String) resolve(HiveSource source, String address) {
    final at = address.lastIndexOf('@');
    if (at < 0) return (source.view, source.view.id, address);
    final host = address.substring(at + 1);
    return (byHost[host], host, address.substring(0, at));
  }

  bool sessionActive(HiveHostView? view, String key) {
    if (view == null) return false;
    if (key.startsWith('room/')) {
      final parts = key.split('/');
      if (parts.length >= 3) {
        return view.sessions.any(
          (session) => (session.busy || session.waiting) && session.room == parts[1] && session.seat == parts[2],
        );
      }
    }
    final hasSession = key.contains('/');
    return view.sessions.any(
      (session) => (session.busy || session.waiting) && (hasSession ? session.key == key : session.agent == key),
    );
  }

  for (final source in model.devices) {
    for (final talk in source.view.talk) {
      if (talk.kind != PeerMessageKind.ask) continue;
      final ask = askKey(source, talk);
      if (ask == null || answered.contains(ask)) continue;
      if (!talk.from.contains('@') && !talk.to.contains('@')) continue;
      final (fromView, fromHost, fromKey) = resolve(source, talk.from);
      final (toView, toHost, toKey) = resolve(source, talk.to);
      if (fromHost == toHost) continue;
      if (sessionActive(fromView, fromKey) || sessionActive(toView, toKey)) return _RelayNeed.hold;
      if (fromView != null && toView != null) need = _RelayNeed.grace;
    }
  }

  return need;
}

/// Keeps an active container-level subscription to [hiveSourcesProvider] while cross-device
/// work is in flight so Riverpod does not pause [_hiveViewProvider] streams or drop the
/// phone's relay [_hiveNodeProvider] when no hive page is open, and releases it once every
/// cross-device room settles and every cross-device direct ask closes.
final _hiveRelayProvider = Provider<_HiveRelay>((ref) {
  final relay = _HiveRelay(ref.container);
  ref.onDispose(relay.dispose);
  return relay;
});

class _HiveRelay {
  _HiveRelay(this._container);

  final ProviderContainer _container;
  ProviderSubscription<List<HiveSource>>? _hold;
  Timer? _grace;
  bool _disposed = false;

  void sync(HiveModel model) {
    if (_disposed) return;
    switch (_relayNeed(model)) {
      case _RelayNeed.hold:
        _grace?.cancel();
        _grace = null;
        _ensureHeld();
      case _RelayNeed.grace:
        _ensureHeld();
        _grace ??= Timer(_relayGrace, _release);
      case _RelayNeed.none:
        _release();
    }
  }

  void _ensureHeld() {
    _hold ??= _container.listen(hiveSourcesProvider, (_, next) => sync(HiveModel.of(next)));
  }

  void _release() {
    _grace?.cancel();
    _grace = null;
    _hold?.close();
    _hold = null;
  }

  void dispose() {
    _disposed = true;
    _release();
  }
}

/// The hive now. While agents on several devices work together it stays, with no page open
/// too: they hear each other through this phone.
final hiveProvider = Provider.autoDispose<HiveModel>((ref) {
  final model = HiveModel.of(ref.watch(hiveSourcesProvider));
  ref.read(_hiveRelayProvider).sync(model);
  return model;
});

/// Changes [seatId]'s permission mode in [room] (persisted in the room log and
/// applied to its live session). Throws when the room's Host is unreachable.
Future<void> setHiveSeatMode(HiveRoom room, String seatId, String mode) async {
  final watch = room.source.watch;
  if (watch == null) throw const DshClosedException('room host is not connected');
  await watch.setSeatMode(room.id, seatId, mode);
}

/// Removes [seatId] from [room], freeing any tasks it currently holds.
Future<void> removeHiveSeat(HiveRoom room, String seatId) async {
  final watch = room.source.watch;
  if (watch == null) throw const DshClosedException('room host is not connected');
  await watch.removeSeat(room.id, seatId);
}

/// Renames [seatId] in [room] without resetting its session; an empty [name] restores the default name.
Future<void> renameHiveSeat(HiveRoom room, String seatId, String name) async {
  final watch = room.source.watch;
  if (watch == null) throw const DshClosedException('room host is not connected');
  await watch.renameSeat(room.id, seatId, name);
}

/// Rebinds [seatId] in [room] to a fresh session, another [session] handle, or another [agent].
Future<void> rebindHiveSeat(
  HiveRoom room,
  String seatId, {
  String? agent,
  String? session,
  String? cwd,
  String? mode,
}) async {
  final watch = room.source.watch;
  if (watch == null) throw const DshClosedException('room host is not connected');
  await watch.rebindSeat(room.id, seatId, agent: agent, session: session, cwd: cwd, mode: mode);
}

/// Permanently deletes [room] on its Host and stops active work in it.
Future<void> deleteHiveRoom(HiveRoom room) async {
  final watch = room.source.watch;
  if (watch == null) throw const DshClosedException('room host is not connected');
  await watch.deleteRoom(room.id);
}

/// Pairs an SSH host's running `agent-host` directly as a [PairedComputer] via its gateway.
Future<PairedComputer> pairSshHiveSource(WidgetRef ref, HiveSource source) async {
  final computers = ref.read(computersProvider.notifier);
  final open = source.client?.agentHost;
  if (open == null) throw const DshClosedException('SSH agent host is not connected');
  final conn = await open();
  if (conn == null) throw const DshClosedException('SSH agent host is not running');
  final state = await conn.gatewayDo('pair');
  final rawLink = state.pairing?.link;
  final parsed = rawLink == null ? null : GatewayPairLink.tryParse(rawLink);
  if (parsed == null) throw const DshProtocolException('agent host did not return a pairing link');
  return computers.pair(parsed);
}

/// Effective permission mode of [seat] in [room]: uses [cell.mode] only when
/// [cell] has a live session in [room], otherwise prefers the room's recorded
/// [seat.mode] so global defaults or another room's session never shadow it.
String? hiveSeatEffectiveMode(HiveRoom room, RoomSeat seat, HiveCell? cell) {
  if (cell != null && cell.session != null && cell.room == room.id && cell.mode != null) {
    return cell.mode;
  }
  return seat.mode ?? cell?.mode;
}

/// Whether [cell] is running Host-side synthetic bypass specifically for [room].
bool hiveSeatSyntheticBypass(HiveRoom room, HiveCell? cell) =>
    cell != null && cell.session != null && cell.room == room.id && cell.syntheticBypass;

/// Escalates [cell] to its backend's bypass mode (per-seat in [room] when it
/// sits in [room], else on its live session), falling back to answering [ask]
/// once on older Hosts that predate seat/session mode switching.
Future<void> allowHiveCellForRoom(HiveRoom? room, HiveSource source, HiveCell cell, HiveAsk ask) async {
  final bypassMode = agentBypassModeFor(cell.agent);
  final allowOnce = ask.options.where((o) => o.kind == 'allow-once').firstOrNull?.id;
  final seatId = room?.cells.entries.where((e) => e.key != roomYou && e.value == cell.id).firstOrNull?.key;
  if (room != null && seatId != null && room.source.watch != null) {
    try {
      await setHiveSeatMode(room, seatId, bypassMode);
      return;
    } on DshRemoteException catch (error) {
      if (!agentOpUnsupported(error)) rethrow;
    }
  }
  final session = cell.session;
  if (session != null && source.client != null && source.client!.canReachAgentBackends) {
    final channel = source.client!.openAgentChannel();
    try {
      await channel.setMode(session, bypassMode);
      if (allowOnce != null && source.watch != null) {
        await source.watch!.answerAsk(session, ask.id, option: allowOnce);
      }
      return;
    } on DshRemoteException catch (error) {
      if (!agentOpUnsupported(error) && error.code != 'agent-backends/not-live') rethrow;
    } finally {
      unawaited(channel.dispose());
    }
  }
  if (session != null && allowOnce != null && source.watch != null) {
    await source.watch!.answerAsk(session, ask.id, option: allowOnce);
  }
}

/// Answers every pending permission ask in [items] with its `allow-once`
/// option; question asks are left untouched.
Future<void> approveAllHiveAsksOnce(List<({HiveSource source, HiveCell cell, HiveAsk ask})> items) async {
  final pending = <Future<void>>[];
  for (final (:source, :cell, :ask) in items) {
    if (ask.kind != 'permission') continue;
    final watch = source.watch;
    final session = cell.session;
    final allowOnce = ask.options.where((o) => o.kind == 'allow-once').firstOrNull?.id;
    if (watch == null || session == null || allowOnce == null) continue;
    pending.add(watch.answerAsk(session, ask.id, option: allowOnce));
  }
  if (pending.isNotEmpty) await Future.wait(pending);
}
