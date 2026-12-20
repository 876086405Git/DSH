import 'dart:async';

import 'package:dsh_client/dsh_client.dart';

import '../../l10n/l10n.dart';
import '../link_status.dart';
import 'local_forward.dart';
import 'remote_bootstrap.dart';
import 'ssh_host_config.dart';
import 'ssh_transport.dart';

/// What the person is asked on first contact with a host.
class HostKeyPrompt {
  const HostKeyPrompt({required this.hostName, required this.address, required this.key});

  final String hostName;
  final String address;
  final PresentedHostKey key;
}

/// Shows the "trust this host?" question; true to pin and continue.
typedef HostKeyPrompter = Future<bool> Function(HostKeyPrompt prompt);

/// Persists a newly trusted key for the host.
typedef HostKeyPinner = Future<void> Function(PresentedHostKey key);

/// Logs in to the `dsh web` behind the tunnel.
typedef DshClientConnector = Future<DshClient> Function({
  required Uri baseUri,
  required String token,
  required String hostHeader,
});

Future<DshClient> _defaultConnector({required Uri baseUri, required String token, required String hostHeader}) =>
    DshClient.connect(baseUri: baseUri, token: token, hostHeader: hostHeader);

/// Trust-on-first-use check against the pinned fingerprint.
enum HostKeyVerdict { trusted, unknown, mismatch }

HostKeyVerdict checkHostKey(SshHostConfig config, PresentedHostKey key) {
  final pinned = config.hostKeyFingerprint;
  if (pinned == null || pinned.isEmpty) return HostKeyVerdict.unknown;
  return pinned == key.fingerprint ? HostKeyVerdict.trusted : HostKeyVerdict.mismatch;
}

HostLinkError hostKeyMismatchError(SshHostConfig config, PresentedHostKey key) => HostLinkError(
  HostLinkErrorKind.hostKeyMismatch,
  appL10n.remoteErrFingerprintChanged,
  detail: appL10n.remoteHostKeyMismatchDetail(config.hostKeyFingerprint.toString(), key.fingerprint, key.shortType),
);

/// SSH remote host: connect → verify host key → start/reuse `dsh web` →
/// local forward → DshClient login; then keepalive and reconnect.
///
/// The remote server binds 127.0.0.1 only, the token comes from its log, and
/// the client presents `Host: 127.0.0.1:<remote port>` so DSH's Host fence
/// accepts requests that arrive through the tunnel.
class SshHostLink implements HostLink {
  SshHostLink({
    required this._config,
    required this._loadSecrets,
    this.promptHostKey,
    this.pinHostKey,
    SshTransportFactory? transportFactory,
    DshClientConnector? connectClient,
    Stream<void>? kicks,
    Backoff? backoff,
    this.remoteEnvironment = const {},
    this.keepAliveInterval = const Duration(seconds: 15),
    this.keepAliveTimeout = const Duration(seconds: 10),
    this.tunnelProbeTimeout = const Duration(seconds: 10),
    this.retryFirstOpen = true,
  }) : _transportFactory = transportFactory ?? DartSshTransport.connect,
       _connectClient = connectClient ?? _defaultConnector,
       _backoff = backoff ?? Backoff() {
    _kickSub = kicks?.listen((_) => kick());
  }

  SshHostConfig _config;
  final Future<SshSecrets> Function() _loadSecrets;
  final HostKeyPrompter? promptHostKey;
  final HostKeyPinner? pinHostKey;
  final SshTransportFactory _transportFactory;
  final DshClientConnector _connectClient;
  final Backoff _backoff;
  final Map<String, String> remoteEnvironment;
  final Duration keepAliveInterval;
  final Duration keepAliveTimeout;

  /// Bounds the initial probe and subsequent forwarded channel opens.
  final Duration tunnelProbeTimeout;

  /// False for "测试连接": report the first failure instead of retrying.
  final bool retryFirstOpen;

  final _statuses = StreamController<HostLinkStatus>.broadcast(sync: true);
  final _clients = StreamController<DshClient>.broadcast();
  final _delay = InterruptibleDelay();
  StreamSubscription<void>? _kickSub;
  StreamSubscription<DshConnectionState>? _muxSub;
  HostLinkStatus _status = HostLinkStatus.idle;

  SshTransport? _transport;
  Completer<SshTransport> _ready = Completer<SshTransport>();
  LocalForwarder? _forwarder;
  RemoteDshEndpoint? _endpoint;
  DshClient? _client;
  Future<DshClient>? _opening;
  Timer? _keepAlive;
  int _missedPings = 0;
  bool _closed = false;
  Future<DshClient>? _recovery;
  bool _needsRelogin = false;
  bool _forceRestart = false;

  SshHostConfig get config => _config;

  /// Takes a rename, Hive toggle, a new working directory or a re-pinned key without
  /// touching the SSH session (a new address or login needs a new link).
  void updateConfig(SshHostConfig next) {
    _config = _config.copyWith(
      name: next.name,
      joinHive: next.joinHive,
      workingDirectory: () => next.workingDirectory,
      hostKeyType: () => next.hostKeyType,
      hostKeyFingerprint: () => next.hostKeyFingerprint,
    );
  }

  /// False for [SshDshMode.none]: this SSH host runs agents without DSH.
  bool get hasDsh => _config.dshMode != SshDshMode.none;

  RemoteDshEndpoint? get endpoint => _endpoint;

  /// The live SSH connection, for what else runs on that computer; waits a
  /// while for a reconnect.
  Future<SshTransport> get transport async {
    _checkOpen();
    return _transport ?? await _ready.future.timeout(const Duration(seconds: 20));
  }

  /// The local forward port (null before the first tunnel).
  int? get localPort => _forwarder?.port;

  /// Configured working directory with `~` resolved on the remote.
  String? get resolvedWorkingDirectory => RemoteDshBootstrap.absolutePath(_config.workingDirectory, _endpoint?.home);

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
    if (retryFirstOpen && _transport != null && !_transport!.isClosed && _isDshOnlyFailure(error)) {
      _teardownDsh();
    } else {
      _teardownTransport();
    }
    _emit(HostLinkStatus(HostLinkPhase.failed, step: _status.step, completed: _status.completed, error: error));
  }

  static bool _isDshOnlyFailure(HostLinkError error) => switch (error.kind) {
    HostLinkErrorKind.dshNotFound ||
    HostLinkErrorKind.dshStartFailed ||
    HostLinkErrorKind.dshTimeout ||
    HostLinkErrorKind.loginFailed => true,
    HostLinkErrorKind.tunnelFailed => error.diagnosticCode != HostLinkDiagnosticCode.sshTunnelTimedOut,
    _ => false,
  };

  void _checkOpen() {
    if (_closed) throw StateError('link closed');
  }

  /// One full attempt. Reuses the forwarder and, when the remote endpoint is
  /// unchanged, the existing DshClient.
  Future<DshClient> _connectOnce() async {
    final restart = _forceRestart;
    _forceRestart = false; // One explicit action authorizes only this attempt, even if SSH fails.
    var step = _status.withStep(HostLinkStep.connect);
    void at(HostLinkStep s, {String? detail}) {
      step = step.withStep(s, detail: detail);
      _emit(step);
    }

    final existing = _transport;
    final SshTransport transport;
    SshSecrets? secrets;
    if (existing != null && !existing.isClosed) {
      transport = existing;
    } else {
      if (existing != null) _clearTransport(existing);
      at(HostLinkStep.connect, detail: _config.address);
      secrets = await _loadSecrets();
      _checkOpen();
      transport = await _transportFactory(SshConnectParams.of(_config, secrets), (key) async {
        if (_closed) return false;
        at(HostLinkStep.verifyHostKey, detail: '${key.shortType} ${key.fingerprint}');
        switch (checkHostKey(_config, key)) {
          case HostKeyVerdict.trusted:
            return true;
          case HostKeyVerdict.mismatch:
            throw hostKeyMismatchError(_config, key);
          case HostKeyVerdict.unknown:
            final prompt = promptHostKey;
            if (prompt == null) {
              throw HostLinkError(
                HostLinkErrorKind.hostKeyUnverified,
                appL10n.remoteErrFingerprintUnconfirmed,
                detail: '${key.shortType} ${key.fingerprint}',
              );
            }
            final ok = await prompt(HostKeyPrompt(hostName: _config.name, address: _config.address, key: key));
            if (_closed) return false;
            if (!ok) {
              throw HostLinkError(HostLinkErrorKind.hostKeyRejected, appL10n.remoteHostTrustCancelled);
            }
            _config = _config.copyWith(hostKeyType: () => key.type, hostKeyFingerprint: () => key.fingerprint);
            await pinHostKey?.call(key);
            if (_closed) return false;
            return true;
        }
      });
      if (_closed) {
        transport.close();
        throw StateError('link closed');
      }
      // Publish the verified SSH connection immediately so AgentHostLink does not wait on DSH.
      _installTransport(transport);
    }
    if (_config.dshMode == SshDshMode.none) {
      _endpoint = null;
      final client = _ensureAgentsOnlyClient();
      _checkOpen();
      _emit(
        HostLinkStatus(
          HostLinkPhase.connected,
          completed: HostLinkStep.values.toSet(),
          detail: appL10n.remoteAgentsOnlyConnected,
        ),
      );
      _startKeepAlive();
      return client;
    }
    at(HostLinkStep.startDsh, detail: appL10n.remoteCheckingDsh);
    try {
      final RemoteDshEndpoint endpoint;
      if (_config.dshMode == SshDshMode.attachOnly) {
        final token = (secrets ?? await _loadSecrets()).attachToken?.trim();
        _checkOpen();
        if (_config.remotePort < 1 || _config.remotePort > 65535 || token == null || token.isEmpty) {
          throw HostLinkError(HostLinkErrorKind.loginFailed, appL10n.remoteErrAttachSettings);
        }
        // Attach-only never runs DSH bootstrap commands or touches managed DSH state.
        endpoint = RemoteDshEndpoint(port: _config.remotePort, token: token, reused: true);
      } else {
        endpoint = await RemoteDshBootstrap(
          transport,
          launchCommand: _config.launchCommand,
          workingDirectory: _config.workingDirectory,
          environment: remoteEnvironment,
        ).ensureRunning(
          forceRestart: restart,
          onDetail: (d) => at(HostLinkStep.startDsh, detail: d),
        );
      }
      _checkOpen();

      at(HostLinkStep.tunnel, detail: '127.0.0.1:${endpoint.port}');
      try {
        // Destroy a late channel too: Future.timeout does not cancel the
        // underlying SSH channel-open request.
        await transport
            .openTunnel('127.0.0.1', endpoint.port)
            .then((channel) => channel.destroy())
            .timeout(tunnelProbeTimeout);
      } catch (e) {
        throw HostLinkError(
          HostLinkErrorKind.tunnelFailed,
          appL10n.remoteErrDshPort,
          detail: '$e',
          retryable: _config.dshMode == SshDshMode.managed,
          diagnosticCode: e is TimeoutException
              ? HostLinkDiagnosticCode.sshTunnelTimedOut
              : e is TunnelRefused
              ? HostLinkDiagnosticCode.sshTunnelRefused
              : HostLinkDiagnosticCode.sshTunnelFailed,
        );
      }
      _checkOpen();
      final previous = _endpoint;
      _endpoint = endpoint;
      if (_forwarder == null) {
        final forwarder = await LocalForwarder.bind(_openChannel);
        if (_closed) {
          await forwarder.close();
          throw StateError('link closed');
        }
        _forwarder = forwarder;
      }

      at(HostLinkStep.login);
      final client = await _ensureClient(endpoint, previous);
      _checkOpen();
      _emit(
        HostLinkStatus(
          HostLinkPhase.connected,
          completed: HostLinkStep.values.toSet(),
          detail: _config.dshMode == SshDshMode.attachOnly
              ? appL10n.remoteDshAttached
              : endpoint.reused ? appL10n.remoteDshReused : appL10n.remoteDshStarted,
        ),
      );
      _startKeepAlive();
      return client;
    } catch (e) {
      if (e is HostLinkError && _isDshOnlyFailure(e) && !_closed && !transport.isClosed) {
        _forwarder?.dropConnections();
      } else if (identical(_transport, transport)) {
        _teardownTransport();
      } else {
        transport.close();
      }
      rethrow;
    }
  }

  DshClient _ensureAgentsOnlyClient() {
    final existing = _client;
    if (existing != null) return existing;
    // Agents-only SSH hosts have no DSH HTTP endpoint; requests route via `client.agentHost`.
    final client = DshClient(DshConnection(Uri(scheme: 'http', host: '127.0.0.1', port: 0)));
    _client = client;
    return client;
  }

  Future<DshClient> _ensureClient(RemoteDshEndpoint endpoint, RemoteDshEndpoint? previous) async {
    final existing = _client;
    final sameServer = previous != null && previous.port == endpoint.port && previous.token == endpoint.token;
    if (existing != null && sameServer && !_needsRelogin) {
      // Same process behind the same port: the cookie still works and the mux
      // reconnects through the forwarder by itself. Skip its backoff.
      existing.mux.reconnect();
      return existing;
    }
    final DshClient client;
    try {
      client = await _connectClient(
        baseUri: Uri(scheme: 'http', host: '127.0.0.1', port: _forwarder!.port),
        token: endpoint.token,
        hostHeader: endpoint.authority,
      );
    } on DshHttpException catch (e) {
      throw HostLinkError(
        HostLinkErrorKind.loginFailed,
        e.statusCode == 401 ? appL10n.remoteErrDshTokenRejected : appL10n.remoteErrDshSignIn,
        detail: e.statusCode == 401 ? null : '$e',
        retryable: _config.dshMode == SshDshMode.managed && e.statusCode != 401,
      );
    } on DshException catch (e) {
      throw HostLinkError(
        HostLinkErrorKind.tunnelFailed, appL10n.remoteErrDshTunnel, detail: '$e',
        retryable: _config.dshMode == SshDshMode.managed,
      );
    }
    if (_closed) {
      await client.close().catchError((_) {});
      throw StateError('link closed');
    }
    _needsRelogin = false;
    _client = client;
    _watchMux(client);
    if (existing != null) {
      _clients.add(client);
      unawaited(existing.close().catchError((_) {}));
    }
    return client;
  }

  void _watchMux(DshClient client) {
    unawaited(_muxSub?.cancel());
    _muxSub = client.mux.states.listen((state) {
      if (state == DshConnectionState.unauthorized && identical(client, _client)) {
        _needsRelogin = true;
        _lostDsh(HostLinkError(HostLinkErrorKind.loginFailed, appL10n.remoteErrDshSignInExpired, retryable: true));
      }
    });
  }

  /// SSH answers but the mux cannot get through: reconnect if the DSH port
  /// stops answering. Managed mode can replace a dead process; attach-only
  /// reconnects to the same endpoint without starting anything.
  Future<void> _probeDsh() async {
    final transport = _transport;
    final endpoint = _endpoint;
    if (transport == null || endpoint == null || !_status.isConnected) return;
    try {
      // A channel that opens after the timeout is still closed.
      final probe = transport.openTunnel('127.0.0.1', endpoint.port).then((channel) => channel.destroy());
      await probe.timeout(const Duration(seconds: 5));
    } catch (_) {
      if (!identical(transport, _transport)) return;
      _backoff.reset();
      _lostDsh(HostLinkError(HostLinkErrorKind.dshStartFailed, appL10n.remoteErrDshStopped, retryable: true));
    }
  }

  void _installTransport(SshTransport transport) {
    _transport = transport;
    if (!_ready.isCompleted) _ready.complete(transport);
    unawaited(
      transport.done.then((_) {
        if (!identical(_transport, transport)) return;
        if (_status.phase == HostLinkPhase.connected) {
          _lost(
            HostLinkError(
              HostLinkErrorKind.unreachable,
              appL10n.remoteErrSshDisconnected,
              retryable: true,
              diagnosticCode: HostLinkDiagnosticCode.sshTransportEnded,
            ),
          );
        } else {
          _clearTransport(transport);
        }
      }),
    );
  }

  void _teardownDsh() {
    _keepAlive?.cancel();
    _keepAlive = null;
    _forwarder?.dropConnections();
  }

  void _clearTransport(SshTransport transport) {
    if (!identical(_transport, transport)) return;
    _transport = null;
    if (_ready.isCompleted) _ready = Completer<SshTransport>();
    transport.close();
  }

  void _teardownTransport() {
    _teardownDsh();
    final transport = _transport;
    if (transport != null) _clearTransport(transport);
  }

  /// Channels for the forwarder: waits (bounded) for a live SSH connection.
  Future<TunnelChannel> _openChannel() async {
    _checkOpen();
    final transport = _transport ?? await _ready.future.timeout(const Duration(seconds: 20));
    _checkOpen();
    final port = _endpoint?.port;
    if (port == null) throw StateError('no remote endpoint yet');
    var abandoned = false;
    try {
      return await transport
          .openTunnel('127.0.0.1', port)
          .then((channel) {
            if (abandoned || _closed || !identical(transport, _transport)) {
              channel.destroy();
              throw StateError('SSH channel no longer active');
            }
            return channel;
          })
          .timeout(tunnelProbeTimeout);
    } catch (_) {
      // A timeout does not cancel the SSH request: dispose a late success.
      abandoned = true;
      rethrow;
    }
  }

  void _startKeepAlive() {
    _keepAlive?.cancel();
    _missedPings = 0;
    _keepAlive = Timer.periodic(keepAliveInterval, (_) => unawaited(_keepAliveTick()));
  }

  Future<void> _keepAliveTick() async {
    if (!await _ping(keepAliveTimeout)) return;
    if (!hasDsh) return;
    final mux = _client?.mux.state;
    if (mux == DshConnectionState.connecting || mux == DshConnectionState.reconnecting) await _probeDsh();
  }

  Future<bool> _ping(Duration timeout) async {
    final transport = _transport;
    if (transport == null || _closed) return false;
    try {
      await transport.ping(timeout: timeout);
      _missedPings = 0;
      return true;
    } catch (_) {
      _missedPings++;
      if (_missedPings >= 2 && identical(transport, _transport)) {
        _lost(
          HostLinkError(
            HostLinkErrorKind.unreachable,
            appL10n.remoteErrSshUnresponsive,
            retryable: true,
            diagnosticCode: HostLinkDiagnosticCode.sshKeepaliveMissed,
          ),
        );
      }
      return false;
    }
  }

  void _lost(HostLinkError reason) {
    if (_closed || _recovery != null || _status.phase == HostLinkPhase.failed) return;
    if (_status.phase != HostLinkPhase.connected) return;
    _teardownTransport();
    unawaited(_recover(reason).then((_) {}, onError: (_) {}));
  }

  void _lostDsh(HostLinkError reason) {
    if (_closed || _recovery != null || _status.phase == HostLinkPhase.failed) return;
    if (_status.phase != HostLinkPhase.connected) return;
    _teardownDsh();
    unawaited(_recover(reason).then((_) {}, onError: (_) {}));
  }

  /// Reconnect loop with backoff. Resolves with the (possibly new) client.
  Future<DshClient> _recover(HostLinkError reason) {
    final pending = _recovery;
    if (pending != null) return pending;
    // Status listeners can call open() as soon as the retry loop emits.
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
            diagnosticCode: last.diagnosticCode,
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

  /// Explicitly replaces the managed process, after the UI has asked for consent.
  Future<DshClient> restartManaged() {
    if (_config.dshMode != SshDshMode.managed) {
      return Future.error(StateError('non-managed SSH host cannot restart DSH'));
    }
    if (_opening != null || _recovery != null) return Future.error(StateError('link is busy'));
    _forceRestart = true;
    _needsRelogin = true;
    _teardownDsh();
    _emit(HostLinkStatus.idle);
    return open();
  }

  /// Kills the current SSH connection as if the network dropped (live tests).
  void debugDropTransport() => _transport?.close();

  @override
  void kick() {
    if (_closed) return;
    switch (_status.phase) {
      case HostLinkPhase.connected:
        // Network changed under us: a quick ping tells whether the socket
        // survived; a dead one triggers reconnect without waiting for the
        // regular keepalive.
        unawaited(() async {
          final alive = await _ping(const Duration(seconds: 5));
          if (!alive) {
            _backoff.reset();
            _lost(
              HostLinkError(
                HostLinkErrorKind.unreachable,
                appL10n.remoteErrSshNetworkChanged,
                retryable: true,
                diagnosticCode: HostLinkDiagnosticCode.sshKickProbeFailed,
              ),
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
    if (_status.phase == HostLinkPhase.connected && hasDsh) unawaited(_probeDsh());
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
    await _kickSub?.cancel();
    await _muxSub?.cancel();
    _teardownTransport();
    await _forwarder?.close();
    _forwarder = null;
    final client = _client;
    _client = null;
    if (client != null) await client.close().catchError((_) {});
    await _statuses.close();
    await _clients.close();
  }
}

/// Connects just far enough to read the server's host key, without logging
/// in: used to ask "trust this host?" before a host becomes active.
Future<PresentedHostKey> fetchHostKey(SshHostConfig config, {SshTransportFactory? transportFactory}) async {
  PresentedHostKey? seen;
  // A dummy password: verification happens before authentication, and the
  // verifier refuses, so nothing is ever sent.
  final params = SshConnectParams(
    host: config.host.trim(),
    port: config.port,
    username: config.user.trim(),
    auth: SshAuthMethod.password,
    secrets: const SshSecrets(password: 'x'),
  );
  try {
    final transport = await (transportFactory ?? DartSshTransport.connect)(params, (key) {
      seen = key;
      return false;
    });
    transport.close();
  } catch (e) {
    if (seen != null) return seen!;
    if (e is HostLinkError) rethrow;
    throw HostLinkError(HostLinkErrorKind.unreachable, appL10n.remoteErrReadFingerprint, detail: '$e', retryable: true);
  }
  if (seen != null) return seen!;
  throw HostLinkError(HostLinkErrorKind.other, appL10n.remoteErrNoFingerprint);
}
