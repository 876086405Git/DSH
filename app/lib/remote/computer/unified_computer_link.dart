// Unified link for a paired computer: prefers Gateway (LAN -> dsh-go-relay/1 + P2P)
// and falls back automatically to the same-key DSH Remote host when Gateway is
// unreachable (e.g. off-LAN without a custom relay).

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show RemoteDshClient;

import '../../l10n/l10n.dart';
import '../link_status.dart';
import '../relay/relay_backend.dart';
import 'computer_link.dart';

/// Fallback DSH Remote target resolved for a paired computer.
typedef FallbackRelayTarget = ({RelayBackend backend, RelayHost host});

/// Smart-routing [HostLink] for a paired computer:
/// 1. Primary: [ComputerLink] (`Gateway`: LAN -> `dsh-go-relay/1` + P2P).
/// 2. Fallback: when primary fails its first or reconnect attempt with
///    [HostLinkErrorKind.unreachable] and the signed-in DSH Remote account has an
///    online [RelayHost] with the exact same 32-byte `identityKey` as [computerKey],
///    auto-approves the pin (never bypassing [RelayTrust.keyChanged]) and connects
///    over [RelayHostLink].
class UnifiedComputerLink implements HostLink, NetworkInspectableHostLink {
  UnifiedComputerLink({
    required this.primary,
    required this.computerKey,
    required this.resolveFallback,
    Stream<void>? kicks,
    Backoff? backoff,
  }) : _backoff = backoff ?? Backoff() {
    _primaryStatuses = primary.statuses.listen(_onPrimaryStatus);
    _primaryClients = primary.clients.listen(_onPrimaryClient);
    _kickSub = kicks?.listen((_) => kick());
  }

  /// Primary Gateway link. Should be constructed with `retryFirstOpen: false` so
  /// an off-LAN unreachable failure falls back promptly without waiting out backoff.
  final ComputerLink primary;

  /// Base64url 32-byte X25519 public key of the paired computer.
  final String computerKey;

  /// Looks up a matching online DSH Remote host for this computer on demand.
  final Future<FallbackRelayTarget?> Function() resolveFallback;

  final Backoff _backoff;
  final _statuses = StreamController<HostLinkStatus>.broadcast(sync: true);
  final _clients = StreamController<DshClient>.broadcast();
  final _delay = InterruptibleDelay();

  StreamSubscription<HostLinkStatus>? _primaryStatuses;
  StreamSubscription<DshClient>? _primaryClients;
  StreamSubscription<HostLinkStatus>? _fallbackStatuses;
  StreamSubscription<DshClient>? _fallbackClients;
  StreamSubscription<void>? _kickSub;

  HostLinkStatus _status = HostLinkStatus.idle;
  RelayHostLink? _fallback;
  DshClient? _client;
  bool _usingFallback = false;
  bool _published = false;
  bool _openingLoop = false;
  Future<DshClient>? _opening;
  bool _closed = false;

  /// Whether the currently connected transport is the DSH Remote fallback.
  bool get usingFallback => _usingFallback;

  /// Active [ComputerLink] when connected over Gateway; null while on DSH Remote fallback.
  ComputerLink? get activeComputerLink => !_usingFallback && _status.isConnected ? primary : null;

  /// Whether the active transport exposes DSH (`ComputerLink.hasDsh` vs
  /// `RemoteTunnelCarrier.hasDsh`, defaulting to `true` for non-remote test clients).
  bool get hasDsh {
    if (_usingFallback) return _client?.remoteCarrier?.hasDsh ?? true;
    return primary.hasDsh;
  }

  @override
  HostLinkStatus get status => _status;

  @override
  Stream<HostLinkStatus> get statuses => _statuses.stream;

  @override
  Stream<DshClient> get clients => _clients.stream;

  @override
  DshClient? get currentClient => _status.isConnected ? _client : null;

  void _emit(HostLinkStatus next) {
    if (_closed && next.phase != HostLinkPhase.idle) return;
    _status = next;
    if (!_statuses.isClosed) _statuses.add(next);
  }

  void _publishClient(DshClient client, {required bool fallback}) {
    final previous = _client;
    _client = client;
    _usingFallback = fallback;
    if (_published && !identical(previous, client) && !_clients.isClosed) {
      _clients.add(client);
    }
    _published = true;
  }

  void _onPrimaryStatus(HostLinkStatus next) {
    if (_closed || _usingFallback) return;
    // While our own open/recovery loop owns the attempt, suppress `failed` (so the
    // UI does not flash red before fallback/backoff) and `connected` (so `_publishClient`
    // and `_emit(connected)` stay atomic and never expose a null/stale `currentClient`).
    if (_openingLoop) {
      if (next.phase == HostLinkPhase.connecting) {
        _emit(next);
      }
      return;
    }
    // Primary was live and its reconnect exhausted with unreachable -> hand off
    // seamlessly to fallback / unified recovery without flashing `failed`.
    if (next.phase == HostLinkPhase.failed && next.error?.kind == HostLinkErrorKind.unreachable) {
      _emit(HostLinkStatus(HostLinkPhase.reconnecting, attempt: 1, error: next.error));
      unawaited(_openFromFallbackThenRetry(next.error!).then((_) {}, onError: (_) {}));
      return;
    }
    if (next.phase == HostLinkPhase.connected) {
      final live = primary.currentClient;
      if (live != null) _publishClient(live, fallback: false);
    }
    _emit(next);
  }

  void _onPrimaryClient(DshClient client) {
    if (_closed || _usingFallback) return;
    _publishClient(client, fallback: false);
  }

  @override
  Future<DshClient> open() {
    if (_closed) return Future.error(StateError('link closed'));
    final live = currentClient;
    if (live != null) return Future.value(live);
    return _opening ??= _runOpen(skipFirstPrimary: false).whenComplete(() => _opening = null);
  }

  Future<DshClient> _openFromFallbackThenRetry(HostLinkError reason) {
    if (_closed) return Future.error(StateError('link closed'));
    return _opening ??= _runOpen(skipFirstPrimary: true, initialError: reason).whenComplete(() => _opening = null);
  }

  Future<DshClient> _runOpen({required bool skipFirstPrimary, HostLinkError? initialError}) async {
    _backoff.reset();
    _openingLoop = true;
    var last =
        initialError ?? HostLinkError(HostLinkErrorKind.other, appL10n.commonConnectionFailed, retryable: true);
    var first = true;
    try {
      while (!_closed) {
        final tryPrimary = !(first && skipFirstPrimary);
        first = false;

        if (tryPrimary) {
          await _disposeFallback();
          _usingFallback = false;
          try {
            final client = await primary.open();
            if (_closed) throw StateError('link closed');
            _publishClient(client, fallback: false);
            _emit(primary.status.isConnected ? primary.status : HostLinkStatus(HostLinkPhase.connected, completed: HostLinkStep.values.toSet()));
            return client;
          } on HostLinkError catch (e) {
            last = e;
          } catch (e) {
            last = HostLinkError(
              HostLinkErrorKind.other,
              appL10n.commonConnectionFailed,
              detail: '$e',
              retryable: true,
            );
          }
          if (_closed) throw StateError('link closed');
          if (!last.retryable) {
            _emit(HostLinkStatus(HostLinkPhase.failed, error: last));
            throw last;
          }
        }

        if (last.kind == HostLinkErrorKind.unreachable) {
          final fallbackClient = await _tryFallback();
          if (fallbackClient != null) return fallbackClient;
          if (_closed) throw StateError('link closed');
        }

        if (_backoff.exhausted) break;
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
      }
      if (_closed) throw StateError('link closed');
      _emit(HostLinkStatus(HostLinkPhase.failed, error: last));
      throw last;
    } finally {
      _openingLoop = false;
    }
  }

  Future<DshClient?> _tryFallback() async {
    final target = await _verifiedFallbackTarget();
    if (target == null || _closed) return null;
    final (:backend, :host) = target;

    // Security invariant: auto-approve first-use pin ONLY when the RelayHost's
    // 32-byte public key matches the already-paired computer's key verbatim,
    // and never override a changed-key mismatch (fail closed).
    if (host.trust == RelayTrust.keyChanged) {
      final err = HostLinkError(HostLinkErrorKind.hostKeyMismatch, appL10n.remoteErrIdentityKeyChanged);
      _emit(HostLinkStatus(HostLinkPhase.failed, error: err));
      throw err;
    }
    backend.approveHost(host);

    await _disposeFallback();
    if (_closed) return null;

    final relayLink = RelayHostLink(
      backend: backend,
      hostId: host.id,
      resolveHost: () async {
        final refreshed = await _verifiedFallbackTarget();
        if (refreshed != null && refreshed.host.id == host.id) {
          if (refreshed.host.trust != RelayTrust.keyChanged) {
            refreshed.backend.approveHost(refreshed.host);
          }
          return refreshed.host;
        }
        return host;
      },
      backoff: Backoff(maxAttempts: 0),
    );
    _fallback = relayLink;
    _usingFallback = true;

    _fallbackStatuses = relayLink.statuses.listen((s) {
      if (_closed || !identical(_fallback, relayLink)) return;
      if (_openingLoop && (s.phase == HostLinkPhase.failed || s.phase == HostLinkPhase.connected)) return;
      if (s.phase == HostLinkPhase.connected) {
        final live = relayLink.currentClient;
        if (live != null) _publishClient(live, fallback: true);
      }
      _emit(s);
    });
    _fallbackClients = relayLink.clients.listen((client) {
      if (_closed || !identical(_fallback, relayLink)) return;
      _publishClient(client, fallback: true);
    });

    try {
      final client = await relayLink.open();
      if (_closed || !identical(_fallback, relayLink)) {
        await client.close().catchError((_) {});
        return null;
      }
      _publishClient(client, fallback: true);
      _emit(relayLink.status.isConnected ? relayLink.status : HostLinkStatus(HostLinkPhase.connected, completed: HostLinkStep.values.toSet()));
      return client;
    } on HostLinkError catch (e) {
      // Non-retryable trust/key mismatch must fail closed rather than silently spinning.
      if (e.kind == HostLinkErrorKind.hostKeyMismatch) {
        await _disposeFallback();
        _usingFallback = false;
        _emit(HostLinkStatus(HostLinkPhase.failed, error: e));
        rethrow;
      }
      await _disposeFallback();
      _usingFallback = false;
      return null;
    } catch (_) {
      await _disposeFallback();
      _usingFallback = false;
      return null;
    }
  }

  Future<FallbackRelayTarget?> _verifiedFallbackTarget() async {
    final expectedKey = computerKey.trim();
    if (expectedKey.isEmpty) return null;
    final candidate = await resolveFallback().catchError((Object _) => null);
    if (candidate == null) return null;
    final (:backend, :host) = candidate;
    final actualKey = host.identityKey?.trim();
    if (!backend.available || !host.online || actualKey == null || actualKey != expectedKey) return null;
    return candidate;
  }

  Future<void> _disposeFallback() async {
    final link = _fallback;
    _fallback = null;
    if (_usingFallback) {
      _client = null;
      _usingFallback = false;
    }
    await _fallbackStatuses?.cancel();
    _fallbackStatuses = null;
    await _fallbackClients?.cancel();
    _fallbackClients = null;
    if (link != null) await link.close().catchError((_) {});
  }

  @override
  Future<RemoteNetworkStatus?> inspectNetwork() {
    if (_closed || !_usingFallback) return Future.value(null);
    return _fallback?.inspectNetwork() ?? Future.value(null);
  }

  @override
  void kick() {
    if (_closed) return;
    if (_opening != null) {
      _backoff.reset();
      _delay.skip();
      return;
    }
    if (_status.phase == HostLinkPhase.failed && (_status.error?.retryable ?? false)) {
      retry();
      return;
    }
    if (_usingFallback) {
      _fallback?.kick();
      return;
    }
    primary.kick();
  }

  @override
  void retry() {
    if (_closed) return;
    if (_opening != null) {
      _backoff.reset();
      _delay.skip();
      return;
    }
    if (_usingFallback && _status.phase == HostLinkPhase.reconnecting) {
      _fallback?.retry();
      return;
    }
    if (_status.isBusy) return;
    unawaited(open().then((_) {}, onError: (_) {}));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _emit(HostLinkStatus.idle);
    _closed = true;
    _delay.cancel();
    await _kickSub?.cancel();
    await _primaryStatuses?.cancel();
    await _primaryClients?.cancel();
    await _disposeFallback();
    await primary.close().catchError((_) {});
    _client = null;
    await _statuses.close();
    await _clients.close();
  }
}
