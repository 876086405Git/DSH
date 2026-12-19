part of 'agent_backends_api.dart';

/// Sessions read as feeds over this channel's link to the Host ([HiveNode]).
/// What was read stays here, so coming back after a dropped socket brings only
/// what was missed, and a slow line is sent what still matters.
class _AgentFeeds {
  _AgentFeeds(this._push, HiveNode? node) : node = node ?? HiveNode(newHiveId());

  static const _keep = 4; // sessions left behind, in case they are opened again

  final void Function(AgentChannelPush push) _push;
  final HiveNode node;
  HiveLink? _link;

  /// The Host's node, as it named itself when this link began.
  String? host;
  final _early = <List<Object?>>[]; // frames ahead of the answer that names the Host
  final _sessions = <String, _SessionFeed>{};

  void linked(String host, void Function(List<Object?> frame) write) {
    this.host = host;
    _link = node.link(host, write);
    _early
      ..forEach(_link!.receive)
      ..clear();
  }

  void receive(List<Object?> frame) => _link == null ? _early.add(frame) : _link!.receive(frame);

  void down() {
    _early.clear();
    _link?.down();
    _link = null;
    for (final session in _sessions.values) {
      session.pause();
    }
  }

  /// [view] is the Host's answer to `attach` or `open`: all but the events.
  Future<AgentAttachment> follow(JsonMap view, Duration timeout) async {
    final key = asString(view['key']) ?? '', feed = asString(view['feed']) ?? '';
    var session = _sessions.remove(key);
    if (session?.feed != feed) {
      session?.leave();
      session = _SessionFeed(node, key, feed, _push);
    }
    _sessions[key] = session!;
    for (final old in _sessions.values.where((s) => !s.followed).take(math.max(0, _sessions.length - _keep)).toList()) {
      _sessions.remove(old.key);
    }
    await session.follow().timeout(
      timeout,
      onTimeout: () => throw const DshTransportException('agent session did not answer'),
    );
    return session.attachment(view);
  }

  void leave(String key) => _sessions[key]?.leave();

  void dispose() {
    for (final session in _sessions.values) {
      session.leave();
    }
    _sessions.clear();
    _link?.down();
  }
}

class _SessionFeed {
  _SessionFeed(this._node, this.key, this.feed, this._push);

  final HiveNode _node;
  final String key;
  final String feed;
  final void Function(AgentChannelPush push) _push;
  final _copy = Feed(epoch: '', maxEntries: 20001); // Host MAX_LOG + 1 host.state slot
  FeedSubscription? _sub;
  Completer<void>? _ready;

  /// Where the Host's feed stood when it first answered on this link.
  int? _aim;

  /// How far whoever attached has been told; null while nobody listens.
  int? _told;
  bool _resetPending = false;
  JsonMap? _state;

  bool get followed => _sub != null;

  /// Completes once everything up to the Host's answer is here.
  Future<void> follow() {
    _sub ??= _node.subscribe(
      feed,
      _take,
      from: FeedPosition(epoch: _copy.epoch.isEmpty ? null : _copy.epoch, after: _copy.head),
      onGone: _gone,
    );
    final ready = _ready ??= Completer<void>()..future.ignore();
    _settle();
    return ready.future;
  }

  /// The link went away: the subscription goes on where it was once there is
  /// another, but says nothing until somebody attaches again.
  void pause() {
    _told = _aim = null;
    _resetPending = false;
    if (_ready?.isCompleted ?? false) _ready = null;
  }

  void leave() {
    pause();
    _sub?.close();
    _sub = null;
  }

  void _take(List<FeedEntry> entries, FeedChange change) {
    if (change.reset) {
      _copy.restart(change.epoch, change.floor ?? 0);
      _state = null;
      if (_told == null) _resetPending = true;
    }
    _copy.accept(entries);
    _aim ??= change.head;
    for (final entry in entries) {
      if (asMap(entry.body) case final event? when event['type'] == 'host.state') _state = event;
    }
    _settle();
    if (_told != null) _tell(reset: change.reset);
  }

  void _settle() {
    final aim = _aim, ready = _ready;
    if (aim != null && _copy.head >= aim && ready != null && !ready.isCompleted) ready.complete();
  }

  void _gone() {
    const gone = DshRemoteException('agent-backends/not-live', 'this session is no longer running on the Host');
    if (_ready case final ready? when !ready.isCompleted) ready.completeError(gone);
    if (_told != null) _push(AgentClosedPush(key, 'ended'));
    _told = null;
    _sub = null;
  }

  List<JsonMap> _eventsAfter(int pos) => [
    for (final entry in _copy.after(pos))
      if (asMap(entry.body) case final event? when !(asString(event['type']) ?? '').startsWith('host.')) event,
  ];

  AgentAttachment attachment(JsonMap view) {
    // Seed state from the attach view when a trimmed feed predates `host.state`
    // so subsequent delta pushes keep the active turn target for cancel.
    _state ??= {
      if (view.containsKey('instanceId')) 'instanceId': view['instanceId'],
      if (view.containsKey('activeTurn')) 'activeTurn': view['activeTurn'],
      if (view.containsKey('cost')) 'cost': view['cost'],
    };
    final at = _copy.head;
    _resetPending = false;
    // Whoever attached takes the log in before it is told what came since.
    Timer.run(() {
      if (_sub == null || _aim == null) return;
      final reset = _resetPending;
      _resetPending = false;
      _told = at;
      _tell(reset: reset);
    });
    return AgentAttachment.fromJson({...view, ...?_state, 'events': _eventsAfter(0)});
  }

  void _tell({bool reset = false}) {
    final from = reset ? 0 : _told!;
    if (!reset && from >= _copy.head) return;
    final closed = _copy
        .after(from)
        .map((entry) => asMap(entry.body))
        .where((event) => event?['type'] == 'host.closed')
        .firstOrNull;
    _told = _copy.head;
    final state = _state ?? const {};
    _push(
      AgentEventsPush(
        key,
        _eventsAfter(from),
        turn: _turnOf(state),
        cost: AgentSessionCost.fromJson(state['cost']),
        reset: reset,
      ),
    );
    if (closed != null) {
      _push(AgentClosedPush(key, asString(closed['reason']) ?? 'closed'));
      leave();
    }
  }
}
