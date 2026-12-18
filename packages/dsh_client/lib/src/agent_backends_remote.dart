part of 'agent_backends_api.dart';

Future<List<int>> _agentRemoteImage(DshClient client, String key, String id) async {
  const maxBytes = 25 * 1024 * 1024;
  const maxBase64 = ((maxBytes + 2) ~/ 3) * 4;
  final result = asMap(await client.rpc.call(agentBackendsImageEndpoint, {'request': {'key': key, 'id': id}},
      const Duration(seconds: 60)));
  final encoded = asString(result?['base64']);
  if (encoded == null) throw const DshProtocolException('agent image returned no base64 data');
  if (encoded.length > maxBase64) throw const DshProtocolException('agent image exceeds its encoded byte budget');
  try {
    final bytes = base64Decode(encoded);
    if (bytes.length > maxBytes) throw const DshProtocolException('agent image exceeds its byte budget');
    return bytes;
  } on FormatException {
    throw const DshProtocolException('agent image contains invalid base64');
  }
}

Future<Object?> _agentRemoteCall(DshClient client, Map<String, Object?> request, Duration timeout) async {
  if (!client.supportsEndpoint(agentBackendsCallEndpoint)) {
    throw const DshRemoteException('agent-backends/unsupported', 'This connection cannot reach agent backends');
  }
  final Object? value;
  try {
    value = await client.rpc.call(agentBackendsCallEndpoint, {'request': request}, timeout);
  } on DshRemoteException catch (error) {
    // A Host plugin whose allowlist predates these endpoints refuses them:
    // that Host has no agent backends, as before.
    if (error.code == 'METHOD_NOT_ALLOWED' || error.code == 'gateway/invocation-unavailable') {
      throw DshRemoteException('agent-backends/unsupported', error.message);
    }
    rethrow;
  }
  final reply = asMapOrEmpty(value);
  if (reply['ok'] == true) return reply['result'];
  final error = asMapOrEmpty(reply['error']);
  throw DshRemoteException('agent-backends/${asString(error['code']) ?? 'failed'}', asString(error['message']) ?? '');
}

class _AgentRemoteOperation {
  final reply = Completer<Object?>();
  bool current = true;
  String? attachmentKey;
  _AgentRemoteWatch? watch;
}

class _AgentRemoteWatch {
  _AgentRemoteWatch(this.key, this.stream);
  final String key;
  final MuxStream stream;
  final first = Completer<Object?>();
  StreamSubscription<Object?>? subscription;
  bool attached = false;
  bool readyForPush = false;
  bool terminal = false;
  Timer? deliver;
  final deferred = <AgentChannelPush>[];
}

/// One logical channel over the existing RPC/mux carrier. Each watch belongs
/// to this instance; the shared mux and Host process survive its disposal.
class _AgentRemoteChannel {
  _AgentRemoteChannel(this.client);
  final DshClient client;
  final _pushes = StreamController<AgentChannelPush>.broadcast();
  final _watches = <String, _AgentRemoteWatch>{};
  final _attaching = <String, _AgentRemoteOperation>{};
  final _pending = <_AgentRemoteOperation>{};
  bool _closed = false;
  Future<void>? _pendingDown;
  Stream<AgentChannelPush> get pushes => _pushes.stream;

  /// The link's frames come as a watch and go out as `frames` calls, one at a
  /// time so they keep their order; what gathers meanwhile goes together.
  StreamSubscription<Object?>? _linkWatch;
  void Function()? _abortLink;
  void Function()? _onUnlinked;

  /// False from a Host that predates links.
  Future<bool> link(_AgentFeeds feeds) async {
    if (_closed) throw const DshClosedException('agent channel closed');
    final node = feeds.node.id, stream = client.mux.open(agentBackendsWatchEndpoint, {'request': {'node': node}});
    final answer = Completer<String?>();
    var outgoing = <List<Object?>>[];
    var sending = false, open = true;
    late final StreamSubscription<Object?> watch;
    void lost(Object error) {
      if (!open) return;
      open = false;
      unawaited(watch.cancel());
      unawaited(stream.cancel());
      if (!answer.isCompleted) { answer.completeError(error); return; }
      _onUnlinked?.call();
      if (!_closed) _pushes.add(const AgentChannelDown());
    }

    Future<void> send(List<Object?> frame) async {
      outgoing.add(frame);
      if (sending) return;
      sending = true;
      try {
        while (open && outgoing.isNotEmpty) {
          final frames = outgoing;
          outgoing = [];
          await _agentRemoteCall(client, {'op': 'frames', 'node': node, 'frames': frames}, const Duration(seconds: 30));
        }
      } catch (error) {
        lost(error);
      } finally {
        sending = false;
      }
    }

    watch = stream.items.listen((item) {
      final frame = asMapOrEmpty(item);
      if (!answer.isCompleted) return answer.complete(asString(frame['node']));
      for (final each in asListOrEmpty(frame['frames'])) {
        if (each is List<Object?>) feeds.receive(each);
      }
    }, onError: lost, onDone: () => lost(const DshTransportException('agent link ended')), cancelOnError: true);
    _linkWatch = watch;
    _abortLink = () => lost(const DshClosedException('agent channel closed'));
    final String? host;
    try {
      host = await answer.future;
    } finally {
      _abortLink = null;
    }
    if (host == null) return false;
    feeds.linked(host, (frame) => unawaited(send(frame)));
    return true;
  }

  Future<Object?> request(String op, Map<String, Object?> args, {required Duration timeout}) async {
    if (_closed) throw const DshClosedException('agent channel closed');
    final operation = _AgentRemoteOperation();
    _pending.add(operation);
    unawaited(_request(op, args, timeout, operation).then<void>(
      (value) { if (!operation.reply.isCompleted) operation.reply.complete(value); },
      onError: (Object error, StackTrace stack) {
        if (!operation.reply.isCompleted) operation.reply.completeError(error, stack);
      },
    ));
    try {
      return await operation.reply.future.timeout(timeout, onTimeout: () {
        operation.current = false;
        final watch = operation.watch;
        if (watch != null) unawaited(_remove(watch, const DshTransportException('agent attach timed out')));
        throw DshTransportException('agent channel: $op timed out');
      });
    } finally {
      operation.current = false;
      _pending.remove(operation);
      final key = operation.attachmentKey;
      if (key != null && identical(_attaching[key], operation)) _attaching.remove(key);
    }
  }

  Future<Object?> _request(String op, Map<String, Object?> args, Duration timeout, _AgentRemoteOperation operation) async {
    final key = asString(args['key']) ?? '';
    if (op == 'detach') { await _detach(key); return <String, Object?>{}; }
    if (op == 'attach' && args['feed'] != true) return _attach(key, operation);
    // Match the channel contract: close removes this observer before the
    // Host broadcasts its terminal event to the remaining observers.
    if (op == 'close') {
      await _detach(key);
      if (_closed || !operation.current) throw const DshClosedException('agent request is no longer current');
    }
    final result = await _agentRemoteCall(client, {'op': op, ...args}, timeout);
    if (_closed || !operation.current) throw const DshClosedException('agent request is no longer current');
    if (op == 'open' && args['feed'] != true) {
      // The watch snapshot also holds the events between open and watch.
      return _attach(asString(asMap(result)?['key']) ?? '', operation);
    }
    return result;
  }

  Future<Object?> _attach(String key, _AgentRemoteOperation operation) async {
    if (key.isEmpty) throw const DshRemoteException('agent-backends/bad-request', 'key is required');
    operation.attachmentKey = key;
    _attaching[key] = operation;
    // Existing attachment loss must reach listeners before a replacement
    // snapshot. A new key must also preserve the loss of other attachments.
    final pendingDown = _pendingDown;
    if (pendingDown != null) await pendingDown;
    if (_closed || !operation.current || !identical(_attaching[key], operation)) {
      throw const DshClosedException('agent attachment is no longer current');
    }
    final previous = _watches[key];
    if (previous != null) unawaited(_remove(previous, const DshClosedException('agent attachment replaced')));
    final watch = _AgentRemoteWatch(key, client.mux.open(agentBackendsWatchEndpoint, {'request': {'key': key}}));
    operation.watch = watch;
    _watches[key] = watch;
    watch.subscription = watch.stream.items.listen(
      (item) => _receive(watch, item),
      onError: (Object error) => _lost(watch, error),
      onDone: () { if (!watch.terminal) _lost(watch, const DshTransportException('agent watch ended')); },
      cancelOnError: true,
    );
    return watch.first.future;
  }

  bool _current(_AgentRemoteWatch watch) => !_closed && identical(_watches[watch.key], watch);

  void _receive(_AgentRemoteWatch watch, Object? item) {
    if (!_current(watch) || watch.terminal) return;
    final frame = asMapOrEmpty(item);
    // The Host's first frame is the attachment snapshot.
    if (!watch.attached) {
      watch.attached = true;
      watch.first.complete(frame);
      // Await continuations adopt the snapshot before a same-turn delta.
      // No event is discarded or interpreted as a replay.
      watch.deliver = Timer(Duration.zero, () {
        if (!_current(watch)) return;
        watch.readyForPush = true;
        for (final push in watch.deferred) { _pushes.add(push); }
        watch.deferred.clear();
        if (watch.terminal) unawaited(_remove(watch));
      });
      return;
    }
    switch (frame['op']) {
      case 'events':
        _publish(watch, AgentEventsPush(watch.key,
            asListOrEmpty(frame['events']).map(asMapOrEmpty).toList(growable: false), turn: _turnOf(frame), cost: AgentSessionCost.fromJson(frame['cost'])));
      case 'closed':
        watch.terminal = true;
        _publish(watch, AgentClosedPush(watch.key, asString(frame['reason']) ?? 'closed'));
        if (watch.readyForPush) unawaited(_remove(watch));
    }
  }

  void _publish(_AgentRemoteWatch watch, AgentChannelPush push) {
    if (watch.readyForPush) { _pushes.add(push); } else { watch.deferred.add(push); }
  }

  void _lost(_AgentRemoteWatch watch, Object error) {
    if (!_current(watch)) return;
    if (!watch.attached) { unawaited(_remove(watch, error)); return; }
    // AgentChannelDown means all this channel's attachments were lost.
    // It never closes another AgentChannel or the shared mux.
    final delivered = Completer<void>();
    final pendingDown = delivered.future;
    _pendingDown = pendingDown;
    for (final current in _watches.values.toList()) { unawaited(_remove(current, error)); }
    Timer.run(() {
      if (!_closed) _pushes.add(const AgentChannelDown());
      if (identical(_pendingDown, pendingDown)) _pendingDown = null;
      delivered.complete();
    });
  }

  Future<void> _detach(String key) async {
    final pending = _attaching.remove(key);
    if (pending != null) {
      pending.current = false;
      if (!pending.reply.isCompleted) pending.reply.completeError(const DshClosedException('agent attachment detached'));
    }
    final watch = _watches[key];
    if (watch != null) await _remove(watch, const DshClosedException('agent attachment detached'));
  }

  Future<void> _remove(_AgentRemoteWatch watch, [Object? error]) async {
    if (identical(_watches[watch.key], watch)) _watches.remove(watch.key);
    watch.deliver?.cancel();
    watch.deferred.clear();
    if (!watch.first.isCompleted) watch.first.completeError(error ?? const DshClosedException('agent attachment ended'));
    await watch.subscription?.cancel();
    await watch.stream.cancel();
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    for (final operation in _pending) {
      operation.current = false;
      if (!operation.reply.isCompleted) operation.reply.completeError(const DshClosedException('agent channel closed'));
    }
    _abortLink?.call();
    await _linkWatch?.cancel();
    await Future.wait(_watches.values.toList().map((watch) => _remove(watch, const DshClosedException('agent channel closed'))));
    await _pushes.close();
  }
}
