import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart' show DshHttpException;

import 'link_status.dart';
import 'ssh/ssh_host_config.dart';
import 'ssh/ssh_transport.dart';

enum ExecHostBridgePhase { connecting, preparing, ready, error }

class ExecHostBridgeStatus {
  const ExecHostBridgeStatus(this.phase, {this.code, this.message});
  final ExecHostBridgePhase phase;
  final String? code;
  final String? message;
}

/// Phone-owned SSH sessions for the local engine. Only saved-host metadata and
/// command bytes cross this socket; credentials are loaded immediately before
/// authentication and stay with the App's existing SSH transport.
class ExecHostBridge {
  ExecHostBridge({
    required this.connect,
    required this.loadSecrets,
    required this.transportFactory,
    this.onStatus,
    this.ackTimeout = const Duration(seconds: 30),
    this.openTimeout = const Duration(seconds: 30),
  });

  static const path = '/dsh-go/v1/exec-hosts/channel';
  static const chunkSize = 32768;
  final Future<WebSocket> Function() connect;
  final Future<SshSecrets> Function(String id) loadSecrets;
  final SshTransportFactory transportFactory;
  final void Function(Map<String, ExecHostBridgeStatus>)? onStatus;
  final Duration ackTimeout;
  final Duration openTimeout;

  Map<String, SshHostConfig>? _hosts;
  final _owners = <String, _SshOwner>{};
  final _jobs = <String, _ExecJob>{};
  final _statuses = <String, ExecHostBridgeStatus>{};
  WebSocket? _socket;
  StreamSubscription<dynamic>? _messages;
  Timer? _retry;
  Timer? _readyDeadline;
  int _generation = 0;
  int? _opening;
  int _failures = 0;
  bool _ready = false;
  bool _foreground = true;
  bool _unsupported = false;
  bool _closed = false;

  bool get _wanted => !_closed && _foreground && _hosts != null && _hosts!.isNotEmpty;

  /// null means the saved list could not be read, rather than an empty list.
  void updateHosts(List<SshHostConfig>? hosts) {
    final nextHosts = hosts == null ? null : {for (final host in hosts) host.id: host};
    if (!_sameHosts(_hosts, nextHosts)) {
      _unsupported = false;
      _failures = 0;
    }
    _hosts = nextHosts;
    for (final owner in _owners.values.toList()) {
      final next = _hosts?[owner.config.id];
      if (next == null || _connectionKey(next) != _connectionKey(owner.config)) {
        _retire(owner, next == null ? _hostRemoved : _channelClosed);
      }
    }
    _statuses.removeWhere((id, _) => !(_hosts?.containsKey(id) ?? false));
    _publishStatus();
    if (!_wanted) {
      unawaited(_disconnect(retry: false));
    } else if (_ready) {
      _sendHosts();
    } else {
      kick();
    }
  }

  void foreground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    if (value) {
      kick();
    } else {
      unawaited(_disconnect(retry: false));
    }
  }

  void kick({bool retryUnsupported = false}) {
    if (retryUnsupported) {
      _unsupported = false;
      _failures = 0;
    }
    _retry?.cancel();
    _retry = null;
    if (!_unsupported && _wanted && _socket == null && _opening == null) unawaited(_connect());
  }

  Future<void> _connect() async {
    final generation = _generation;
    _opening = generation;
    try {
      final socket = await connect();
      if (!_wanted || generation != _generation) {
        await socket.close();
        return;
      }
      _socket = socket;
      socket.pingInterval = const Duration(seconds: 15);
      _readyDeadline = Timer(openTimeout, () => unawaited(_disconnect(generation: generation)));
      _messages = socket.listen(
        (message) => _receive(message, generation),
        onError: (Object _) => unawaited(_disconnect(generation: generation)),
        onDone: () => unawaited(_disconnect(generation: generation)),
      );
    } catch (error) {
      if (generation == _generation) {
        _offline();
        if (_isPermanentUpgradeRefusal(error)) {
          _unsupported = true;
        } else {
          _scheduleRetry();
        }
      }
    } finally {
      if (_opening == generation) _opening = null;
    }
  }

  void _scheduleRetry() {
    if (_unsupported || !_wanted || _retry != null) return;
    final seconds = math.min(10, 1 << math.min(_failures++, 4));
    _retry = Timer(Duration(seconds: seconds), () {
      _retry = null;
      kick();
    });
  }

  bool _send(Map<String, Object?> message, {int? generation}) {
    final socket = _socket;
    if (socket == null || (generation != null && generation != _generation)) return false;
    try {
      socket.add(jsonEncode(message));
      return true;
    } catch (_) {
      unawaited(_disconnect());
      return false;
    }
  }

  void _sendHosts() => _send({
    'v': 1,
    'type': 'hosts',
    'hosts': [
      for (final h in _hosts!.values)
        {
          'id': h.id,
          'name': h.name,
          'host': h.host,
          'port': h.port,
          'user': h.user,
          'hostKeyType': h.hostKeyType,
          'hostKeyFingerprint': h.hostKeyFingerprint,
        },
    ],
  });

  void _receive(dynamic raw, int generation) {
    if (generation != _generation) return;
    try {
      if (raw is! String) throw const FormatException();
      final message = jsonDecode(raw);
      if (message is! Map<String, dynamic>) throw const FormatException();
      if (!_ready) {
        if (message['type'] != 'ready' || message['v'] != 1) throw const FormatException();
        _ready = true;
        _readyDeadline?.cancel();
        _failures = 0;
        _sendHosts();
        return;
      }
      if (message['type'] == 'status') {
        _status(message);
        return;
      }
      final id = message['id'];
      if (id is! String || id.isEmpty) throw const FormatException();
      if (message['type'] == 'open') {
        final hostId = message['hostId'];
        final command = message['command'];
        if (hostId is! String || command is! String || _jobs[id]?.generation == generation) {
          throw const FormatException();
        }
        final job = _ExecJob(id, hostId, generation);
        _jobs[id] = job;
        job.finished = _run(job, command);
        return;
      }
      final job = _jobs[id];
      if (job == null || job.stopped) return;
      switch (message['type']) {
        case 'cancel':
          _stop(job, _channelClosed);
        case 'ack':
          final stream = message['stream'];
          if (stream != 'stdout' && stream != 'stderr') throw const FormatException();
          final pending = job.outputAcks[stream];
          if (pending == null || message['seq'] != job.outputSeq[stream]) throw const FormatException();
          job.outputAcks.remove(stream)?.complete(true);
        case 'stdin':
          if (job.channel == null || job.inputBusy || job.inputEnded || message['seq'] != job.inputSeq) {
            throw const FormatException();
          }
          final encoded = message['data'];
          if (encoded is! String || encoded.length > ((chunkSize + 2) ~/ 3) * 4) throw const FormatException();
          final bytes = base64Decode(encoded);
          if (bytes.length > chunkSize) throw const FormatException();
          job.inputBusy = true;
          unawaited(_write(job, bytes));
        case 'eof':
          if (job.channel == null || job.inputBusy || job.inputEnded) throw const FormatException();
          job.inputEnded = true;
          unawaited(job.channel!.endStdin().catchError((Object _) => _stop(job, _channelClosed)));
        default:
          throw const FormatException();
      }
    } catch (_) {
      // A desynchronised sequence cannot be resumed or replayed safely.
      unawaited(_disconnect(generation: generation));
    }
  }

  Future<void> _write(_ExecJob job, Uint8List bytes) async {
    try {
      await job.channel!.write(bytes);
      if (!job.stopped) {
        job.inputBusy = false;
        _send({'type': 'ack', 'id': job.id, 'stream': 'stdin', 'seq': job.inputSeq++}, generation: job.generation);
      }
    } catch (_) {
      _stop(job, _channelClosed);
    } finally {
      job.inputBusy = false;
    }
  }

  Future<void> _run(_ExecJob job, String command) async {
    try {
      final host = _hosts?[job.hostId];
      if (host == null) throw _hostRemoved;
      if (host.hostKeyFingerprint == null || host.hostKeyFingerprint!.isEmpty) throw _untrusted;
      final owner = job.owner = _owners[host.id] ?? _newOwner(host);
      final transport = await Future.any<SshTransport>([
        owner.ready,
        job.cancelled.future.then<SshTransport>((_) => throw _channelClosed),
      ]);
      if (job.stopped) return;
      if (transport is! SshExecTransport) throw _connectFailed;
      // SshExecTransport is not a subtype of SshTransport, so the check above does not promote.
      final channel = job.channel = await (transport as SshExecTransport).execute(command, timeout: openTimeout);
      if (job.stopped) return;
      _send({'type': 'opened', 'id': job.id}, generation: job.generation);
      await Future.wait([
        channel.done,
        _output(job, 'stdout', channel.stdout),
        _output(job, 'stderr', channel.stderr),
      ], eagerError: true);
    } catch (error) {
      _stop(job, job.channel == null ? _failure(error) : _channelClosed);
    } finally {
      try {
        await job.channel?.close();
      } catch (_) {
        job.failure ??= _channelClosed;
      }
      job.settled = true;
      if (identical(_jobs[job.id], job)) _jobs.remove(job.id);
      final failure = job.failure;
      if (failure != null) {
        _send({'type': 'error', 'id': job.id, 'code': failure.code, 'message': failure.message}, generation: job.generation);
      } else if (job.channel != null) {
        _send({
          'type': 'exit',
          'id': job.id,
          'code': job.channel!.exitCode,
          'signal': job.channel!.exitSignal,
        }, generation: job.generation);
      }
    }
  }

  Future<void> _output(_ExecJob job, String stream, Stream<Uint8List> source) async {
    await for (final bytes in source) {
      for (var start = 0; start < bytes.length; start += chunkSize) {
        if (job.stopped) return;
        final ack = Completer<bool>();
        job.outputAcks[stream] = ack;
        final data = Uint8List.sublistView(bytes, start, math.min(start + chunkSize, bytes.length));
        _send({
          'type': stream,
          'id': job.id,
          'seq': job.outputSeq[stream],
          'data': base64Encode(data),
        }, generation: job.generation);
        if (!await ack.future.timeout(ackTimeout, onTimeout: () => false)) throw _channelClosed;
        job.outputSeq[stream] = job.outputSeq[stream]! + 1;
      }
    }
  }

  _SshOwner _newOwner(SshHostConfig host) {
    final owner = _SshOwner(host);
    _owners[host.id] = owner;
    owner.ready = _authenticate(owner);
    return owner;
  }

  Future<SshTransport> _authenticate(_SshOwner owner) async {
    final config = owner.config;
    final SshSecrets secrets;
    try {
      secrets = await Future.any<SshSecrets>([
        loadSecrets(config.id).timeout(const Duration(seconds: 30)),
        owner.cancelled.future.then<SshSecrets>((_) => throw _channelClosed),
      ]);
    } catch (_) {
      throw owner.retired ? _channelClosed : _connectFailed;
    }
    if (owner.retired) throw _channelClosed;
    final transport = await transportFactory(SshConnectParams.of(config, secrets, cancelled: owner.cancelled.future), (key) {
      if (owner.retired) throw const HostLinkError(HostLinkErrorKind.hostKeyRejected, 'SSH connection closed.');
      if (key.fingerprint != config.hostKeyFingerprint ||
          (config.hostKeyType != null && key.type != config.hostKeyType)) {
        throw const HostLinkError(HostLinkErrorKind.hostKeyMismatch, 'SSH host key changed.');
      }
      return true;
    });
    owner.transport = transport;
    if (owner.retired) {
      transport.close();
      await transport.done;
      throw _channelClosed;
    }
    unawaited(transport.done.then<void>((_) => _retire(owner, _channelClosed)));
    return transport;
  }

  void _stop(_ExecJob job, _ExecFailure failure) {
    if (job.stopped) return;
    job.failure = failure;
    job.cancelled.complete();
    for (final ack in job.outputAcks.values) {
      if (!ack.isCompleted) ack.complete(false);
    }
    job.outputAcks.clear();
    unawaited(job.channel?.close().catchError((Object _) {}));
    final owner = job.owner;
    if (job.channel == null && owner != null && !_jobs.values.any((other) => other.owner == owner && !other.stopped)) {
      _retire(owner, failure);
    }
  }

  Future<void> _retire(_SshOwner owner, _ExecFailure failure) {
    if (owner.retired) return owner.closing!;
    owner.retired = true;
    owner.cancelled.complete();
    final closing = owner.closing = owner.ready.then<void>((transport) async {
      transport.close();
      await transport.done;
    }, onError: (Object _) {}).catchError((Object _) {});
    if (identical(_owners[owner.config.id], owner)) _owners.remove(owner.config.id);
    owner.transport?.close();
    for (final job in _jobs.values.toList()) {
      if (job.owner == owner) _stop(job, failure);
    }
    return closing;
  }

  void _status(Map<String, dynamic> message) {
    final id = message['hostId'];
    if (id is! String || !(_hosts?.containsKey(id) ?? false)) return;
    final phase = switch (message['phase']) {
      'connecting' => ExecHostBridgePhase.connecting,
      'preparing' => ExecHostBridgePhase.preparing,
      'ready' => ExecHostBridgePhase.ready,
      'error' => ExecHostBridgePhase.error,
      _ => throw const FormatException(),
    };
    final error = message['error'];
    _statuses[id] = ExecHostBridgeStatus(
      phase,
      code: error is Map && error['code'] is String ? error['code'] as String : null,
      message: error is Map && error['message'] is String ? error['message'] as String : null,
    );
    _publishStatus();
  }

  void _publishStatus() => onStatus?.call(Map.unmodifiable(_statuses));

  void _offline() {
    for (final id in _hosts?.keys ?? <String>[]) {
      _statuses[id] = const ExecHostBridgeStatus(
        ExecHostBridgePhase.error,
        code: 'EXEC_HOST_APP_OFFLINE',
        message: 'The phone SSH bridge is offline.',
      );
    }
    _publishStatus();
  }

  Future<void> _disconnect({int? generation, bool retry = true}) async {
    if (generation != null && generation != _generation) return;
    _generation++;
    _opening = null;
    _ready = false;
    _readyDeadline?.cancel();
    _readyDeadline = null;
    _retry?.cancel();
    _retry = null;
    final socket = _socket;
    final messages = _messages;
    _socket = null;
    _messages = null;
    final jobs = _jobs.values.toList();
    final owners = _owners.values.toList();
    for (final job in jobs) {
      _stop(job, _channelClosed);
    }
    final closingOwners = [for (final owner in owners) _retire(owner, _channelClosed)];
    _offline();
    if (retry) _scheduleRetry();
    await Future.wait<void>([
      if (messages != null) messages.cancel(),
      if (socket != null) socket.close().then<void>((_) {}, onError: (Object _) {}),
      for (final job in jobs) job.finished,
      ...closingOwners,
    ].map((pending) => pending.catchError((Object _) {})));
  }

  Future<void> close() {
    _closed = true;
    return _disconnect(retry: false);
  }
}

Object _connectionKey(SshHostConfig host) => (
  host.host, host.port, host.user, host.auth, host.compression, host.hostKeyType, host.hostKeyFingerprint,
);

bool _sameHosts(Map<String, SshHostConfig>? a, Map<String, SshHostConfig>? b) {
  if (a == null || b == null) return a == null && b == null;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    final other = b[entry.key];
    if (other == null || other.name != entry.value.name || _connectionKey(other) != _connectionKey(entry.value)) {
      return false;
    }
  }
  return true;
}

bool _isPermanentUpgradeRefusal(Object error) {
  final status = switch (error) {
    DshHttpException(:final statusCode) => statusCode,
    WebSocketException(:final httpStatusCode) => httpStatusCode,
    _ => null,
  };
  return status == 403 || status == 404;
}

class _SshOwner {
  _SshOwner(this.config);
  final SshHostConfig config;
  late final Future<SshTransport> ready;
  SshTransport? transport;
  final cancelled = Completer<void>();
  bool retired = false;
  Future<void>? closing;
}

class _ExecJob {
  _ExecJob(this.id, this.hostId, this.generation);
  final String id;
  final String hostId;
  final int generation;
  _SshOwner? owner;
  SshExecChannel? channel;
  late final Future<void> finished;
  _ExecFailure? failure;
  final cancelled = Completer<void>();
  bool settled = false;
  bool get stopped => failure != null || settled;
  bool inputBusy = false;
  bool inputEnded = false;
  int inputSeq = 0;
  final outputSeq = {'stdout': 0, 'stderr': 0};
  final outputAcks = <String, Completer<bool>>{};
}

class _ExecFailure implements Exception {
  const _ExecFailure(this.code, this.message);
  final String code;
  final String message;
}

const _connectFailed = _ExecFailure('EXEC_HOST_SSH_CONNECT_FAILED', 'The SSH connection could not be opened.');
const _untrusted = _ExecFailure('EXEC_HOST_SSH_HOST_KEY_UNTRUSTED', 'Confirm this SSH host key in the saved host settings.');
const _keyChanged = _ExecFailure('EXEC_HOST_SSH_HOST_KEY_CHANGED', 'The saved SSH host key does not match.');
const _channelClosed = _ExecFailure('EXEC_HOST_SSH_CHANNEL_CLOSED', 'The SSH execution channel closed.');
const _hostRemoved = _ExecFailure('EXEC_HOST_SSH_HOST_REMOVED', 'The saved SSH host is no longer available.');

_ExecFailure _failure(Object error) {
  if (error is _ExecFailure) return error;
  if (error is SshExecClosed) return _channelClosed;
  if (error is HostLinkError) {
    return switch (error.kind) {
      HostLinkErrorKind.authFailed || HostLinkErrorKind.badPrivateKey =>
        const _ExecFailure('EXEC_HOST_SSH_AUTH_FAILED', 'SSH authentication failed.'),
      HostLinkErrorKind.hostKeyMismatch => _keyChanged,
      HostLinkErrorKind.hostKeyRejected || HostLinkErrorKind.hostKeyUnverified => _untrusted,
      _ => _connectFailed,
    };
  }
  return _connectFailed;
}
