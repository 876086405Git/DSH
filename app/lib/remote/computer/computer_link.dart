import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show GatewayException;

import '../../l10n/l10n.dart';
import '../link_status.dart';
import 'computer_road.dart';

/// Logs in to a DSH behind a forwarded port.
typedef ComputerClientConnector = Future<DshClient> Function({
  required Uri baseUri,
  required String token,
  required String hostHeader,
});

Future<DshClient> _defaultConnector({required Uri baseUri, required String token, required String hostHeader}) =>
    DshClient.connect(baseUri: baseUri, token: token, hostHeader: hostHeader);

/// A computer with an agent host: this one, or a paired one through its gateway. It gives the
/// client of the DSH there, and where the computer has none, a client of its agents alone: their
/// interface is the same, and [hasDsh] tells which it is (docs/design/desktop.md).
///
/// Reconnects as [SshHostLink] does: statuses, kicks, backoff.
class ComputerLink implements HostLink {
  ComputerLink({
    required ComputerRoad road,
    this.name = '',
    ComputerClientConnector? connectClient,
    Stream<void>? kicks,
    Backoff? backoff,
    this.probeEvery = const Duration(seconds: 15),
    this.retryFirstOpen = true,
    this.autoStartDsh = true,
    this.shouldStartDsh,
  }) : _road = road,
       _connectClient = connectClient ?? _defaultConnector,
       _backoff = backoff ?? Backoff() {
    road.onBroken = (reason) => _lost(_roadError(reason));
    _kickSub = kicks?.listen((_) => kick());
  }

  final ComputerRoad _road;
  final ComputerClientConnector _connectClient;
  final Backoff _backoff;
  final Duration probeEvery;

  /// False for "test the connection": report the first failure instead of retrying.
  final bool retryFirstOpen;

  /// False when opening for external agents only: probe DSH presence and reuse
  /// a running instance, without starting `dsh web` until [useDsh] is called.
  final bool autoStartDsh;

  /// Optional live predicate overriding [autoStartDsh] on each connect/reconnect
  /// so switching to DSH mid-connect starts `dsh web` without waiting for a second toggle.
  final bool Function()? shouldStartDsh;

  bool get _shouldStartDsh => shouldStartDsh?.call() ?? autoStartDsh;

  /// The computer's own name, for messages.
  final String name;

  final _statuses = StreamController<HostLinkStatus>.broadcast(sync: true);
  final _clients = StreamController<DshClient>.broadcast();
  final _delay = InterruptibleDelay();
  StreamSubscription<void>? _kickSub;
  StreamSubscription<DshConnectionState>? _muxSub;
  HostLinkStatus _status = HostLinkStatus.idle;

  DshConnection? _agents;
  AgentsAddress? _address;
  DshClient? _client;
  String? _clientKey;
  bool _hasDsh = false;
  bool _dshInstalled = false;
  bool _dshStartSkipped = false;
  Future<DshClient>? _opening, _recovery;
  Future<void>? _dshRecovery, _usingDsh;
  Timer? _probe;
  int _missed = 0;
  bool _closed = false;
  bool _needsRelogin = false;

  /// The computer has a DSH and the client is of it.
  bool get hasDsh => _hasDsh;

  /// A DSH is on the computer, whether or not it runs.
  bool get dshInstalled => _dshInstalled;

  /// True when the latest connect left an installed DSH stopped because [shouldStartDsh] was false.
  bool get dshStartSkipped => _dshStartSkipped;

  /// Where the agents of that computer are, once reachable (independent of DSH).
  DshConnection? get agents => _closed ? null : _agents;

  /// For [DshClient.agentHost].
  Future<DshConnection?> agentHost() async =>
      agents ?? (throw const DshTransportException('the computer is not connected'));

  @override
  HostLinkStatus get status => _status;

  @override
  DshClient? get currentClient => _status.isConnected ? _client : null;

  @override
  Stream<HostLinkStatus> get statuses => _statuses.stream;

  @override
  Stream<DshClient> get clients => _clients.stream;

  void _emit(HostLinkStatus next) {
    if (_closed && next.phase != HostLinkPhase.idle) return;
    _status = next;
    _statuses.add(next);
  }

  void _checkOpen() {
    if (_closed) throw StateError('link closed');
  }

  @override
  Future<DshClient> open() {
    if (_closed) return Future.error(StateError('link closed'));
    final client = _client;
    if (client != null && _status.isConnected) return Future.value(client);
    final recovery = _recovery;
    if (recovery != null) return recovery;
    return _opening ??= _openFirst().whenComplete(() => _opening = null);
  }

  Future<DshClient> _openFirst() async {
    _backoff.reset();
    _emit(const HostLinkStatus(HostLinkPhase.connecting, step: HostLinkStep.connect));
    try {
      return await _connectOnce();
    } on HostLinkError catch (e) {
      if (!e.retryable || !retryFirstOpen) {
        _fail(e);
        rethrow;
      }
      return _recover(e);
    } catch (e) {
      final error = HostLinkError(
        HostLinkErrorKind.other,
        appL10n.commonConnectionFailed,
        detail: '$e',
        retryable: true,
      );
      if (!retryFirstOpen) {
        _fail(error);
        throw error;
      }
      return _recover(error);
    }
  }

  void _fail(HostLinkError error) {
    _teardown();
    _emit(HostLinkStatus(HostLinkPhase.failed, step: _status.step, completed: _status.completed, error: error));
  }

  String get _label => name.isEmpty ? appL10n.commonRemoteHost : name;

  HostLinkError _roadError(GatewayException error) => switch (error.code) {
    'unknown' => HostLinkError(HostLinkErrorKind.authFailed, appL10n.computerErrUnknown(_label)),
    'version' => HostLinkError(HostLinkErrorKind.other, appL10n.computerErrVersion(_label)),
    'relay-auth' => HostLinkError(HostLinkErrorKind.authFailed, appL10n.computerErrRelayAuth(_label)),
    'busy' => HostLinkError(
      HostLinkErrorKind.unavailable,
      appL10n.computerErrRelayBusy(_label),
      detail: error.message.isEmpty ? null : error.message,
      retryable: true,
    ),
    _ => HostLinkError(
      HostLinkErrorKind.unreachable,
      appL10n.computerErrUnreachable(_label),
      detail: error.toString(),
      retryable: true,
    ),
  };

  /// One full attempt: the way to the host, the host itself, then the DSH if there is one.
  Future<DshClient> _connectOnce() async {
    var step = _status.withStep(HostLinkStep.connect);
    void at(HostLinkStep s, {String? detail}) {
      step = step.withStep(s, detail: detail);
      _emit(step);
    }

    at(HostLinkStep.connect);
    final AgentsAddress address;
    try {
      address = await _road.connectAgents();
    } on GatewayException catch (e) {
      throw _roadError(e);
    }
    _checkOpen();
    final agents = address.connect();
    try {
      at(HostLinkStep.startDsh, detail: appL10n.remoteCheckingDsh);
      try {
        await agents.agentHostPing();
      } on DshException catch (e) {
        throw HostLinkError(
          HostLinkErrorKind.unreachable,
          appL10n.computerErrUnreachable(_label),
          detail: '$e',
          retryable: true,
        );
      }
      _checkOpen();
      // Expose the reachable agent host before probing/starting/logging into DSH.
      _swapAgents(agents, address);
      _dshStartSkipped = false;
      final startNow = _shouldStartDsh;
      var dsh = await _findDsh(agents, startIfStopped: startNow);
      _checkOpen();
      if (dsh == null && !startNow && _shouldStartDsh && _dshInstalled) {
        dsh = await _findDsh(agents, startIfStopped: true);
        _checkOpen();
      }
      _dshStartSkipped = dsh == null && !startNow && _dshInstalled;
      DshClient? client;
      if (dsh != null && dsh.usable) {
        try {
          at(HostLinkStep.tunnel, detail: '127.0.0.1:${dsh.port}');
          final base = await _road.dshAddress(dsh.port!);
          at(HostLinkStep.login);
          client = await _useDsh(base, dsh);
        } catch (_) {
          if (_closed) rethrow;
          // DSH failed to tunnel or sign in; keep the healthy agent host connected.
          _road.dropDsh();
        }
      }
      client ??= _useAgentsOnly(address);
      _checkOpen();
      _emit(HostLinkStatus(HostLinkPhase.connected, completed: HostLinkStep.values.toSet()));
      _road.onConnected();
      _startProbe();
      return client;
    } catch (e) {
      if (!identical(_agents, agents)) agents.close();
      rethrow;
    }
  }

  void _swapAgents(DshConnection next, AgentsAddress address) {
    final old = _agents;
    _agents = next;
    _address = address;
    if (old != null && !identical(old, next)) old.close();
  }

  /// The DSH of the computer, started when installed, stopped, and [startIfStopped];
  /// null when absent or left idle for lazy startup.
  Future<DshOnComputer?> _findDsh(DshConnection agents, {bool startIfStopped = true}) async {
    try {
      final seen = await agents.dshOnComputer();
      _dshInstalled = seen.installed;
      if (!seen.installed) return null;
      if (seen.usable) return seen;
      return startIfStopped ? await agents.startDshOnComputer() : null;
    } on DshException {
      // An older host that knows nothing of DSH, or a DSH that fails or times out: the agents are still there.
      return null;
    }
  }

  /// The client of the DSH at [dsh]; the one already there when nothing changed.
  Future<DshClient> _useDsh(Uri base, DshOnComputer dsh) async {
    final key = '$base ${dsh.token}';
    final existing = _client;
    if (existing != null && _hasDsh && _clientKey == key && !_needsRelogin) {
      // The same DSH behind the same port: its mux comes back through the same forward by itself.
      existing.mux.reconnect();
      return existing;
    }
    final DshClient client;
    try {
      client = await _connectClient(baseUri: base, token: dsh.token!, hostHeader: '127.0.0.1:${dsh.port}');
    } on DshHttpException catch (e) {
      throw HostLinkError(
        HostLinkErrorKind.loginFailed,
        e.statusCode == 401 ? appL10n.remoteErrDshTokenRejected : appL10n.remoteErrDshSignIn,
        detail: e.statusCode == 401 ? null : '$e',
        retryable: e.statusCode != 401,
      );
    } on DshException catch (e) {
      throw HostLinkError(HostLinkErrorKind.tunnelFailed, appL10n.remoteErrDshTunnel, detail: '$e', retryable: true);
    }
    if (_closed) {
      await client.close().catchError((_) {});
      throw StateError('link closed');
    }
    _needsRelogin = false;
    _publish(client, key, hasDsh: true);
    _watchMux(client);
    return client;
  }

  /// A client of the agent host alone, for a computer without DSH. Nothing of DSH is asked
  /// of it; its mux never starts.
  DshClient _useAgentsOnly(AgentsAddress address) {
    final key = 'agents ${address.uri}';
    final existing = _client;
    if (existing != null && !_hasDsh && _clientKey == key) return existing;
    unawaited(_muxSub?.cancel());
    _muxSub = null;
    final client = DshClient(address.connect());
    _publish(client, key, hasDsh: false);
    return client;
  }

  void _publish(DshClient client, String key, {required bool hasDsh}) {
    final old = _client;
    _client = client..agentHost = agentHost;
    _clientKey = key;
    _hasDsh = hasDsh;
    if (old != null) {
      _clients.add(client);
      unawaited(old.close().catchError((_) {}));
    }
  }

  void _watchMux(DshClient client) {
    unawaited(_muxSub?.cancel());
    _muxSub = client.mux.states.listen((state) {
      if (state == DshConnectionState.unauthorized && identical(client, _client)) {
        _needsRelogin = true;
        unawaited(_recoverDsh());
      }
    });
  }

  /// Reconnects or restarts DSH alone, leaving the healthy agent host connection untouched.
  Future<void> _recoverDsh() =>
      _dshRecovery ??= _runDshRecovery().whenComplete(() => _dshRecovery = null);

  Future<void> _runDshRecovery() async {
    final agents = _agents;
    final address = _address;
    if (_closed || agents == null || address == null || !_status.isConnected) return;
    _road.dropDsh();
    final dsh = await _findDsh(agents);
    if (_closed || !identical(agents, _agents) || !_status.isConnected) return;
    if (dsh != null && dsh.usable) {
      try {
        final base = await _road.dshAddress(dsh.port!);
        if (_closed || !identical(agents, _agents) || !_status.isConnected) return;
        await _useDsh(base, dsh);
        return;
      } catch (_) {
        if (_closed || !identical(agents, _agents) || !_status.isConnected) return;
      }
    }
    _road.dropDsh();
    _useAgentsOnly(address);
  }

  /// Starts the DSH of the computer, or installs it first, for what needs it. Throws what the host
  /// answers.
  Future<void> useDsh({bool install = false}) {
    if (!install && _hasDsh && _status.isConnected) return Future.value();
    final pending = _usingDsh;
    if (pending != null) {
      if (!install) return pending;
      // Serialize install after any in-flight start/probe so the two never overlap.
      late final Future<void> tracked;
      tracked = pending
          .catchError((_) {})
          .then((_) => _runUseDsh(install: true))
          .whenComplete(() {
            if (identical(_usingDsh, tracked)) _usingDsh = null;
          });
      _usingDsh = tracked;
      return tracked;
    }
    late final Future<void> tracked;
    tracked = _runUseDsh(install: install).whenComplete(() {
      if (identical(_usingDsh, tracked)) _usingDsh = null;
    });
    _usingDsh = tracked;
    return tracked;
  }

  Future<void> _runUseDsh({required bool install}) async {
    _dshStartSkipped = false;
    final agents = this.agents ?? (throw StateError('the computer is not connected'));
    bool stillActive() => !_closed && identical(agents, _agents);
    if (install) {
      _dshInstalled = true;
    } else if (!_dshInstalled) {
      // Re-probe when a prior cold-start probe failed or saw DSH absent so a
      // transient probe failure never strands lazy DSH startup.
      final seen = await agents.dshOnComputer();
      if (!stillActive()) return;
      _dshInstalled = seen.installed;
      if (!seen.installed) return;
      if (seen.usable) {
        final base = await _road.dshAddress(seen.port!);
        if (!stillActive()) return;
        await _useDsh(base, seen);
        if (!stillActive()) return;
        _emit(HostLinkStatus(HostLinkPhase.connected, completed: HostLinkStep.values.toSet()));
        return;
      }
    }
    var dsh = install ? await agents.installDshOnComputer() : await agents.startDshOnComputer();
    if (!stillActive()) return;
    if (!dsh.usable) dsh = await agents.startDshOnComputer();
    if (!stillActive()) return;
    if (!dsh.usable) throw StateError('the DSH did not start');
    final base = await _road.dshAddress(dsh.port!);
    if (!stillActive()) return;
    await _useDsh(base, dsh);
    if (!stillActive()) return;
    _emit(HostLinkStatus(HostLinkPhase.connected, completed: HostLinkStep.values.toSet()));
  }

  // ---------------------------------------------------------------------------

  void _startProbe() {
    _probe?.cancel();
    _missed = 0;
    _probe = Timer.periodic(probeEvery, (_) => unawaited(_probeTick()));
  }

  Future<bool> _ping(Duration timeout) async {
    final agents = _agents;
    if (agents == null || _closed) return false;
    try {
      await agents.agentHostPing(timeout: timeout);
      _missed = 0;
      return true;
    } catch (_) {
      _missed++;
      if (_missed >= 2 && identical(agents, _agents)) {
        _lost(HostLinkError(HostLinkErrorKind.unreachable, appL10n.computerErrUnreachable(_label), retryable: true));
      }
      return false;
    }
  }

  Future<void> _probeTick() async {
    if (!await _ping(const Duration(seconds: 8))) return;
    final mux = _client?.mux.state;
    if (_hasDsh &&
        _dshRecovery == null &&
        (mux == DshConnectionState.connecting || mux == DshConnectionState.reconnecting)) {
      // The host answers and the DSH does not: restart/reattach DSH alone without dropping agents.
      final agents = _agents;
      try {
        final seen = await agents!.dshOnComputer().timeout(const Duration(seconds: 8));
        if (!seen.running && identical(agents, _agents) && !_closed) {
          _needsRelogin = true;
          unawaited(_recoverDsh());
        }
      } catch (_) {}
    }
  }

  void _teardown() {
    _probe?.cancel();
    _probe = null;
    _agents?.close();
    _agents = null;
    _address = null;
    _road.dropAgents();
    _road.dropDsh();
  }

  void _lost(HostLinkError reason) {
    if (_closed || _recovery != null || _status.phase != HostLinkPhase.connected) return;
    _teardown();
    unawaited(_recover(reason).then((_) {}, onError: (_) {}));
  }

  /// Reconnect loop with backoff. Resolves with the (possibly new) client.
  Future<DshClient> _recover(HostLinkError reason) {
    final pending = _recovery;
    if (pending != null) return pending;
    final result = Completer<DshClient>();
    _recovery = result.future;
    result.complete(_runRecovery(reason));
    return result.future;
  }

  Future<DshClient> _runRecovery(HostLinkError reason) async {
    var last = reason;
    try {
      while (!_closed) {
        if (_backoff.exhausted) {
          final error = HostLinkError(
            last.kind,
            last.message,
            detail: [if (last.detail != null) last.detail!, appL10n.remoteRetryCount(_backoff.attempt)].join('\n'),
            retryable: true,
          );
          _fail(error);
          throw error;
        }
        final delay = _backoff.next();
        _emit(
          HostLinkStatus(
            HostLinkPhase.reconnecting,
            attempt: _backoff.attempt,
            error: last,
            nextRetryAt: DateTime.now().add(delay),
          ),
        );
        await _delay.wait(delay);
        if (_closed) break;
        try {
          final client = await _connectOnce();
          _backoff.reset();
          return client;
        } on HostLinkError catch (e) {
          if (_closed) break;
          if (!e.retryable) {
            _fail(e);
            rethrow;
          }
          last = e;
        } catch (e) {
          if (_closed) break;
          last = HostLinkError(HostLinkErrorKind.other, appL10n.commonConnectionFailed, detail: '$e', retryable: true);
        }
      }
      throw StateError('link closed');
    } finally {
      _recovery = null;
    }
  }

  @override
  void kick() {
    if (_closed) return;
    switch (_status.phase) {
      case HostLinkPhase.connected:
        // The network may have changed under the gateway: a quick question tells whether it survived.
        unawaited(() async {
          if (!await _ping(const Duration(seconds: 5))) {
            _backoff.reset();
            _lost(
              HostLinkError(HostLinkErrorKind.unreachable, appL10n.computerErrUnreachable(_label), retryable: true),
            );
          }
        }());
      case HostLinkPhase.reconnecting:
        _backoff.reset();
        _delay.skip();
      case HostLinkPhase.failed:
        if (_status.error?.retryable ?? false) retry();
      case HostLinkPhase.idle || HostLinkPhase.connecting:
        break;
    }
  }

  @override
  void retry() {
    if (_closed || _status.isBusy && _status.phase != HostLinkPhase.reconnecting) return;
    if (_status.phase == HostLinkPhase.reconnecting) {
      _backoff.reset();
      _delay.skip();
      return;
    }
    if (_status.phase == HostLinkPhase.failed || _status.phase == HostLinkPhase.idle) {
      unawaited(open().then((_) {}, onError: (_) {}));
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _emit(HostLinkStatus.idle);
    _closed = true;
    _delay.cancel();
    _probe?.cancel();
    await _kickSub?.cancel();
    await _muxSub?.cancel();
    await _road.close();
    _agents?.close();
    _agents = null;
    final client = _client;
    _client = null;
    if (client != null) await client.close().catchError((_) {});
    await _statuses.close();
    await _clients.close();
  }
}
