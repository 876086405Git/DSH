// The agent host of a computer connected over SSH (docs/design/agent-host.md):
// whether this phone uses it, and keeping it installed, running and current.
// The phone's own engine and DSH Remote hosts have none.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../remote/ssh/agent_host_link.dart';
import '../remote/ssh/agent_host_package.dart';
import '../remote/ssh/ssh_link.dart';
import 'agent_backend_state.dart';
import 'app_info.dart';
import 'connection_state.dart';
import 'hosts_state.dart';

/// What is being done to the host, for the line that says so.
enum AgentHostWork { installing, starting, stopping, removing }

@immutable
class AgentHostView {
  const AgentHostView({
    this.supported = false,
    this.on = false,
    this.autoUpdate = true,
    this.work,
    this.service,
    this.installed,
    this.updateReady = false,
    this.error,
  });

  /// The app may set one up there: any SSH computer.
  final bool supported;
  final bool on;

  /// A newer version this app carries goes there by itself.
  final bool autoUpdate;
  final AgentHostWork? work;

  /// The host as last seen running.
  final AgentHostService? service;
  final AgentHostInstalled? installed;

  /// This app carries a newer version than the computer has, and [autoUpdate] is off.
  final bool updateReady;
  final Object? error;

  AgentHostView copyWith({
    bool? on,
    bool? autoUpdate,
    AgentHostWork? Function()? work,
    AgentHostService? Function()? service,
    AgentHostInstalled? Function()? installed,
    bool? updateReady,
    Object? Function()? error,
  }) => AgentHostView(
    supported: supported,
    on: on ?? this.on,
    autoUpdate: autoUpdate ?? this.autoUpdate,
    work: work == null ? this.work : work(),
    service: service == null ? this.service : service(),
    installed: installed == null ? this.installed : installed(),
    updateReady: updateReady ?? this.updateReady,
    error: error == null ? this.error : error(),
  );
}

/// The version this app carries; tests give a smaller one.
final agentHostPackageProvider = FutureProvider<AgentHostPackage>(
  (ref) => AgentHostPackage.load(rootBundle, id: AppInfo.version),
);

class AgentHostController extends Notifier<AgentHostView> {
  AgentHostController(this.host);

  final HostRef host;
  AgentHostLink? _link;

  /// This phone's choice; null until it has made one.
  bool? _wanted;
  Future<void>? _loaded;
  Future<DshConnection?>? _connecting;

  /// Looked once, with no choice made here, and found none.
  bool _absent = false;
  SshDshMode _dshMode = SshDshMode.managed;

  String get _onKey => 'agent_host.on.${host.id}';
  String get _updateKey => 'agent_host.auto_update.${host.id}';

  @override
  AgentHostView build() {
    final link = ref.watch(hostLinkProvider(host));
    if (link is! SshHostLink) return const AgentHostView();
    final hostLink = _link = AgentHostLink(() => link.transport);
    _dshMode = link.config.dshMode;
    _connecting = null;
    _absent = false;
    ref.onDispose(() {
      _link = null;
      unawaited(hostLink.close());
    });
    _loaded = _load();
    return const AgentHostView(supported: true);
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      _wanted = prefs.getBool(_onKey);
      state = state.copyWith(on: _wanted ?? false, autoUpdate: prefs.getBool(_updateKey) ?? true);
    } catch (_) {
      // Unreadable: as on a phone that has made no choice yet.
    }
  }

  Future<void> _save(String key, bool value) async {
    try {
      await (await SharedPreferences.getInstance()).setBool(key, value);
    } catch (_) {
      // The choice holds until the app closes.
    }
  }

  /// Where this computer's agents are; null when it is off here, and DSH's
  /// bridge is asked instead. Starts the host when it does not run.
  Future<DshConnection?> connect() async {
    final link = _link;
    if (link == null) return null;
    await _loaded;
    if (!ref.mounted || _wanted == false || _wanted == null && _absent) return null;
    return link.connection ?? await (_connecting ??= _bringUp(link).whenComplete(() => _connecting = null));
  }

  Future<DshConnection?> _bringUp(AgentHostLink link) async {
    try {
      var (:installed, :service) = await link.find();
      if (!_current(link)) return null;
      // Another phone set it up there, or someone at the computer did: it is there to use.
      // Pure-agents SSH hosts have no DSH bridge fallback, so auto-bring up unless opted out.
      if (_wanted == null && service == null && _dshMode != SshDshMode.none) {
        _absent = true;
        state = state.copyWith(installed: () => installed);
        return null;
      }
      final package = await ref.read(agentHostPackageProvider.future);
      final newer = _newer(package, installed);
      if (service == null) {
        if (installed == null || newer) {
          _set(work: AgentHostWork.installing);
          await link.install(package);
          installed = AgentHostInstalled(id: package.id, hash: package.hash);
        }
        _set(work: AgentHostWork.starting);
        service = await link.start(installed.hash);
      } else if (newer && state.autoUpdate) {
        // Meanwhile the one that runs does the work; it changes over when idle.
        unawaited(_update(link, package));
      }
      if (!_current(link)) return null;
      state = state.copyWith(
        on: true,
        work: () => null,
        error: () => null,
        service: () => service,
        installed: () => installed,
        updateReady: newer && !state.autoUpdate && installed?.hash != package.hash,
      );
      return link.connection;
    } catch (error) {
      if (_current(link)) state = state.copyWith(work: () => null, service: () => null, error: () => error);
      // What the callers of an agent request know how to take.
      if (error is DshException) rethrow;
      throw DshTransportException('agent host: $error');
    }
  }

  static bool _newer(AgentHostPackage package, AgentHostInstalled? installed) =>
      installed != null &&
      installed.hash != package.hash &&
      installed.failed != package.hash &&
      package.isNewerThan(installed.id);

  Future<void> _update(AgentHostLink link, AgentHostPackage package) async {
    try {
      await link.install(package);
      if (!_current(link)) return;
      state = state.copyWith(
        updateReady: false,
        installed: () => AgentHostInstalled(id: package.id, hash: package.hash),
      );
      await refresh();
    } catch (error) {
      // What runs keeps running; the next connection tries again.
      debugPrint('agent host update: $error');
    }
  }

  bool _current(AgentHostLink link) => ref.mounted && identical(link, _link);

  void _set({AgentHostWork? work}) => state = state.copyWith(work: () => work, error: () => null);

  /// Reads the running host again (its page is on screen).
  Future<void> refresh() async {
    final link = _link;
    if (link?.connection == null) return;
    try {
      final service = await link!.service();
      if (_current(link)) state = state.copyWith(service: () => service);
    } catch (_) {
      // Restarting, or the connection dropped: the next request brings it back.
    }
  }

  Future<void> setOn(bool on) async {
    final link = _link;
    await _loaded;
    if (link == null || !_current(link) || state.work != null) return;
    _wanted = on;
    state = state.copyWith(
      on: on ? true : null,
      work: () => on ? AgentHostWork.starting : AgentHostWork.stopping,
      error: () => null,
    );
    await _save(_onKey, on);
    if (!_current(link)) return;
    if (on) {
      link.forget(); // look again: it may have ended since
      await connect().then((_) {}, onError: (_) {}); // in [AgentHostView.error]
    } else {
      await _ending(link, AgentHostWork.stopping, () async {
        // Off is off after a reboot too.
        if (state.service?.autostart == true) await link.setAutostart(false);
        if (link.connection != null) await link.stop();
      });
    }
    _agentsChanged();
  }

  /// Takes it off the computer; what its agents keep there stays.
  Future<void> remove() async {
    final link = _link, installed = state.installed;
    if (link == null || installed == null || state.work != null) return;
    _wanted = false;
    _set(work: AgentHostWork.removing);
    await _save(_onKey, false);
    if (!_current(link)) return;
    await _ending(link, AgentHostWork.removing, () => link.uninstall(installed.hash));
    if (_current(link) && state.error == null) state = state.copyWith(installed: () => null);
    _agentsChanged();
  }

  Future<void> _ending(AgentHostLink link, AgentHostWork work, Future<void> Function() end) async {
    _set(work: work);
    Object? failure;
    try {
      await end();
    } catch (error) {
      failure = error;
    }
    if (!_current(link)) return;
    state = state.copyWith(
      on: false,
      work: () => null,
      error: () => failure,
      service: () => failure == null ? null : state.service,
    );
  }

  /// Null when done, else why not.
  Future<Object?> setAutostart(bool on) async {
    final link = _link;
    if (link == null) return null;
    try {
      final service = await link.setAutostart(on);
      if (_current(link)) state = state.copyWith(service: () => service);
      return null;
    } catch (error) {
      return error;
    }
  }

  Future<void> setAutoUpdate(bool on) async {
    state = state.copyWith(autoUpdate: on);
    await _save(_updateKey, on);
    if (on && state.updateReady) await update();
  }

  Future<void> update() async {
    final link = _link;
    if (link == null || state.work != null) return;
    final package = await ref.read(agentHostPackageProvider.future);
    if (!_current(link)) return;
    _set(work: AgentHostWork.installing);
    await _update(link, package);
    if (_current(link)) state = state.copyWith(work: () => null);
  }

  void _agentsChanged() {
    if (ref.mounted) ref.read(agentBackendsRefreshProvider.notifier).refresh();
  }
}

final agentHostProvider = NotifierProvider.autoDispose.family<AgentHostController, AgentHostView, HostRef>(
  AgentHostController.new,
);
