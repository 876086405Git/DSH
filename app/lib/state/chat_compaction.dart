part of 'chat_state.dart';

/// A Remote operation is not a native command id. In particular, do not
/// pair it by name with a concurrent command/run from another device.
class CompactNotice extends CommandNotice {
  CompactNotice(
    String requestId,
    String text, {
    bool done = false,
    bool success = false,
    this.neutral = false,
    this.action,
  }) : super(id: 'compact-$requestId', name: 'compact', text: text, done: done, success: success);

  final bool neutral;
  final ({String label, void Function() invoke})? action;
}

class _CompactAttempt {
  _CompactAttempt(this.requestId, this.updatedAt, this.state, [this.operationId]);

  factory _CompactAttempt.read(String value) {
    final data = jsonDecode(value) as Map;
    return _CompactAttempt(
      data['requestId'] as String,
      data['updatedAt'] as int,
      data['state'] as String,
      data['operationId'] as String?,
    );
  }

  final String requestId;
  final int updatedAt;
  String state;
  String? operationId;

  bool get recoverable {
    final age = clock.now().millisecondsSinceEpoch - updatedAt;
    return state == 'accepted' && requestId.isNotEmpty && age >= 0 && age <= 120000;
  }

  String encode() => jsonEncode({
    'requestId': requestId,
    'updatedAt': updatedAt,
    'state': state,
    'operationId': ?operationId,
  });
}

/// Owned by one chat build. Disconnecting only stops observation; only the
/// explicit action in the command row sends a cancellation to the Host.
class _RemoteCompaction {
  _RemoteCompaction(this.ref, this.carrier, this.sessionId, this.publish) {
    final sessions = carrier.sessions.listen((_) => run());
    ref.listen(appForegroundProvider, (_, visible) {
      _timer?.cancel();
      if (visible) unawaited(run());
    });
    ref.onDispose(() {
      _epoch++;
      _shown = null;
      _timer?.cancel();
      unawaited(sessions.cancel());
    });
    unawaited(run());
  }

  final Ref ref;
  final RemoteTunnelCarrier carrier;
  final String sessionId;
  final void Function(CompactNotice) publish;
  late final _store = ref.read(secretStoreProvider);
  Timer? _timer;
  RemoteHostSession? _session;
  Future<bool>? _flight;
  bool _start = false;
  int _epoch = 0;
  int _failures = 0;
  Future<void>? _saving;
  String? _key;
  _CompactAttempt? _pending;
  String? _shown;

  void disconnected() {
    if (supported) return;
    _timer?.cancel();
    if (_pending case final attempt?) {
      _shown = null;
      publish(CompactNotice(attempt.requestId, appL10n.chatCommandCompactionUnconfirmed, done: true, neutral: true));
    }
  }

  bool get supported {
    final session = carrier.session;
    return session != null && !session.isClosed && session.capabilities.contains('remote.compaction.async.v1');
  }

  Future<bool> run({bool start = false, bool cancel = false}) {
    if (!ref.mounted || !supported || !ref.read(appForegroundProvider)) return Future.value(false);
    final session = carrier.session!;
    if (!identical(session, _session)) {
      _session = session;
      if (_pending == null) _key = null;
      _shown = null;
      _flight = null;
      _start = false;
      _failures = 0;
    }
    _start |= start;
    // An explicit cancellation supersedes a slow status read. Its late
    // result must not switch the UI back from cancelling to running.
    if (!cancel && _flight != null) return _flight!;
    _timer?.cancel();
    if (cancel) _shown = null;
    final epoch = ++_epoch;
    return _flight = _step(session, epoch, cancel).whenComplete(() {
      if (_epoch == epoch) {
        _flight = null;
        _start = false;
      }
    });
  }

  Future<void> _save(Future<void> write) async {
    _saving = write;
    try {
      await write;
    } finally {
      _saving = null;
    }
  }

  Future<bool> _step(RemoteHostSession session, int epoch, bool cancel) async {
    bool current() => epoch == _epoch && ref.mounted && identical(carrier.session, session);
    final peer = session.rpc.channel.info;
    final scope = jsonEncode([peer.localDeviceId, peer.remoteDeviceId, sessionId]);
    final key = 'compact.${sha256.convert(utf8.encode(scope))}';
    try {
      // Finish a previous state transition (not its RPC) before a cancel or
      // reconnect can update that record again.
      if (_saving case final write?) {
        await write;
        if (!current()) return false;
      }
      if (_key != key) {
        final raw = await _store.read(key);
        if (!current()) return false;
        _pending = raw == null ? null : _CompactAttempt.read(raw);
        _key = key;
      }
      if (_pending == null) {
        if (!_start || cancel) return false;
        final fresh = _CompactAttempt(_requestId(), clock.now().millisecondsSinceEpoch, 'accepted');
        await _save(_store.write(key, fresh.encode()));
        if (!current()) return false;
        _pending = fresh;
      }
    } catch (_) {
      if (current() && _start) {
        publish(CompactNotice(_requestId(), appL10n.chatCommandCompactionStorage, done: true));
      }
      return false;
    }

    final attempt = _pending!;
    final id = attempt.requestId;
    void progress(bool stopping) {
      final text = stopping ? appL10n.chatCommandCompactionCancelling : appL10n.chatCommandCompactionRunning;
      if (_shown == text) return;
      _shown = text;
      void stop() {
        if (ref.mounted && identical(session, carrier.session) && identical(_pending, attempt) && _shown == text) {
          unawaited(run(cancel: true));
        }
      }

      publish(CompactNotice(id, text, action: stopping ? null : (label: appL10n.commonCancel, invoke: stop)));
    }

    void again(Duration after) {
      if (ref.read(appForegroundProvider)) _timer = Timer(after, () => run());
    }

    Future<bool> finish(CompactNotice notice) async {
      _shown = null;
      try {
        await _save(_store.delete(key));
      } catch (_) {
        // A failed local cleanup cannot change a confirmed Host outcome.
        // Load the retained key before allowing another submission.
        _key = null;
      }
      if (!current()) return false;
      _pending = null;
      publish(notice);
      return notice.success;
    }

    const interval = Duration(seconds: 2);
    try {
      if (attempt.operationId == null) {
        if (cancel) return false;
        // Timed-out submissions keep the original timestamp. A Host restart
        // can erase its dedupe ledger, so never extend this window.
        if (!attempt.recoverable) {
          return await finish(CompactNotice(id, appL10n.chatCommandCompactionPrevious, done: true, neutral: true));
        }
        if (!ref.read(appForegroundProvider)) return false;
        publish(CompactNotice(id, appL10n.chatSending));
        final reply = await session.rpc.call('harness.remote.compaction.submit', {
          'sessionId': sessionId,
          'requestId': id,
        });
        if (!current()) return false;
        if (reply is! Map) throw const FormatException('Invalid compaction receipt');
        final operationId = reply['operationId'];
        if (operationId is! String || operationId.isEmpty) {
          throw const FormatException('Missing compaction operation id');
        }
        attempt.operationId = operationId;
        attempt.state = reply['state'] as String? ?? 'accepted';
        await _save(_store.write(key, attempt.encode()));
        _failures = 0;
      }

      if (!current() || !ref.read(appForegroundProvider)) return false;
      progress(cancel || attempt.state == 'cancelling');
      final method = cancel ? 'cancel' : 'status';
      final response = await session.rpc.call('harness.remote.compaction.$method', {
        'sessionId': sessionId,
        'operationId': attempt.operationId,
      });
      if (!current()) return false;
      if (response is! Map || response['sessionId'] != sessionId || response['operationId'] != attempt.operationId) {
        throw const FormatException('Wrong compaction operation');
      }
      final state = response['state'] as String;
      final message = (response['message'] as String?)?.trim();
      _failures = 0;
      switch (state) {
        case 'accepted' || 'running' || 'cancelling':
          if (attempt.state != state) {
            attempt.state = state;
            await _save(_store.write(key, attempt.encode()));
            if (!current()) return false;
          }
          progress(state == 'cancelling');
          again(interval);
          return true;
        case 'succeeded' || 'failed':
          final success = state == 'succeeded';
          final fallback = success ? appL10n.commonCompleted : appL10n.chatCommandCompactionFailed;
          final text = message == null || message.isEmpty ? fallback : message;
          return await finish(CompactNotice(id, text, done: true, success: success));
        case 'cancelled':
          return await finish(CompactNotice(id, appL10n.chatCommandCompactionCancelled, done: true, neutral: true));
        case 'unconfirmed' || 'interrupted':
          return await finish(CompactNotice(id, appL10n.chatCommandCompactionPrevious, done: true, neutral: true));
        default:
          throw const FormatException('Unknown compaction state');
      }
    } catch (error) {
      if (!current()) return false;
      final submitting = attempt.operationId == null;
      if (submitting && error is RemoteRpcException && !error.isLocal && _rejected.contains(error.code)) {
        final text = error.code == 'AGENT_BUSY' ? appL10n.chatCommandCompactionBusy : appL10n.stateCommandFailed;
        return finish(CompactNotice(id, text, done: true));
      }
      _shown = null;
      publish(CompactNotice(
        id,
        appL10n.chatCommandCompactionUnconfirmed,
        done: true,
        neutral: true,
        action: (
          label: submitting ? appL10n.chatCommandCompactionResume : appL10n.chatCommandCompactionCheck,
          invoke: () {
            if (current()) unawaited(run());
          },
        ),
      ));
      if (error is RemoteRpcException && error.retryable && !session.isClosed && ++_failures < 3) {
        again(submitting ? Duration(milliseconds: 500 * _failures) : interval * _failures);
      }
      return false;
    }
  }

  static const _rejected = {
    'AGENT_BUSY',
    'FEATURE_NOT_SUPPORTED',
    'METHOD_NOT_ALLOWED',
    'METHOD_NOT_FOUND',
    'INVALID_MESSAGE',
    'PERMISSION_DENIED',
    'SESSION_NOT_FOUND',
    'UNSUPPORTED',
  };
}
