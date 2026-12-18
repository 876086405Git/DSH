// How the app gets to the agent host of a computer (docs/design/desktop.md): straight to its
// loopback on this computer, or through its gateway on a paired one. Past this the two are the
// same HTTP and WebSocket interface.

import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_remote/dsh_remote.dart';

import '../ssh/local_forward.dart';
import '../ssh/ssh_transport.dart' show TunnelChannel;

/// Where the host answers, for the app: an address on this device, and the token it asks for.
class AgentsAddress {
  const AgentsAddress({required this.uri, required this.token});

  final Uri uri;
  final String token;

  /// A connection of its own: closing it closes nothing else.
  DshConnection connect() => DshConnection(
    uri,
    cookie: DshCookie(name: 'dsh-go-agents-auth', value: token, authority: '${uri.host}:${uri.port}'),
  );
}

abstract interface class ComputerRoad {
  /// Told when the way is gone while the link is up (a gateway session that ended).
  set onBroken(void Function(GatewayException reason)? listener);

  /// One attempt at the way to the host: [GatewayException] when the computer cannot be reached.
  Future<AgentsAddress> connectAgents();

  /// Where the DSH of that computer, at [port] on its loopback, answers on this device.
  Future<Uri> dshAddress(int port);

  /// Cuts what runs over the way now, so its readers notice and try again.
  void dropConnections();

  Future<void> close();
}

/// This computer: its host is on the loopback, [place] reads where.
class LoopbackRoad implements ComputerRoad {
  LoopbackRoad(this._place);

  final Future<AgentHostPlace> Function() _place;

  @override
  set onBroken(void Function(GatewayException reason)? listener) {}

  @override
  Future<AgentsAddress> connectAgents() async {
    final place = await _place();
    return AgentsAddress(uri: _loopback(place.port), token: place.token);
  }

  @override
  Future<Uri> dshAddress(int port) async => _loopback(port);

  @override
  void dropConnections() {}

  @override
  Future<void> close() async {}

  static Uri _loopback(int port) => Uri(scheme: 'http', host: '127.0.0.1', port: port);
}

/// A paired computer: a gateway session, and a local port for each service that ends in a stream
/// of it. The ports outlive sessions, so what is built on them stays across a reconnect.
class GatewayRoad implements ComputerRoad {
  GatewayRoad(this._dial);

  final Future<GatewaySession> Function() _dial;
  @override
  void Function(GatewayException reason)? onBroken;

  GatewaySession? _session;
  Completer<GatewaySession> _ready = Completer<GatewaySession>();
  LocalForwarder? _agents, _dsh;
  bool _closed = false;

  @override
  Future<AgentsAddress> connectAgents() async {
    final session = await _dial();
    if (_closed) {
      await session.close();
      throw const GatewayException('closed');
    }
    _session = session;
    if (!_ready.isCompleted) _ready.complete(session);
    unawaited(
      session.done.then(
        (_) => _ended(session, const GatewayException('closed')),
        onError: (Object error) =>
            _ended(session, error is GatewayException ? error : GatewayException('closed', '$error')),
      ),
    );
    final forwarder = _agents ??= await LocalForwarder.bind(() => _open('agents'));
    return AgentsAddress(
      uri: Uri(scheme: 'http', host: '127.0.0.1', port: forwarder.port),
      token: session.host.token,
    );
  }

  @override
  Future<Uri> dshAddress(int port) async {
    final forwarder = _dsh ??= await LocalForwarder.bind(() => _open('dsh'));
    return Uri(scheme: 'http', host: '127.0.0.1', port: forwarder.port);
  }

  void _ended(GatewaySession session, GatewayException reason) {
    if (!identical(_session, session) || _closed) return;
    _session = null;
    _ready = Completer<GatewaySession>();
    dropConnections();
    onBroken?.call(reason);
  }

  /// Waits (bounded) for a live session: the sockets a reader opens while it reconnects.
  Future<TunnelChannel> _open(String service) async {
    final session = _session ?? await _ready.future.timeout(const Duration(seconds: 20));
    if (session.closed) throw const GatewayException('closed');
    return GatewayTunnel(session.open(service));
  }

  @override
  void dropConnections() {
    _agents?.dropConnections();
    _dsh?.dropConnections();
  }

  @override
  Future<void> close() async {
    _closed = true;
    final session = _session;
    _session = null;
    await session?.close();
    await _agents?.close();
    await _dsh?.close();
  }
}

/// A gateway stream as the byte pipe the local forward expects.
class GatewayTunnel implements TunnelChannel {
  GatewayTunnel(this._stream) {
    _sink = _TunnelSink(_stream);
  }

  final GatewayStream _stream;
  late final _TunnelSink _sink;

  @override
  Stream<Uint8List> get stream => _stream.data;

  @override
  StreamSink<List<int>> get sink => _sink;

  @override
  void destroy() => _stream.reset();
}

/// Writes in order, each waiting for the credit the one before it needed.
class _TunnelSink implements StreamSink<List<int>> {
  _TunnelSink(this._stream);

  final GatewayStream _stream;
  Future<void> _tail = Future<void>.value();
  final _done = Completer<void>();

  @override
  void add(List<int> data) {
    _tail = _tail.then((_) => _stream.write(data)).catchError((Object _) {});
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.forEach(add);

  @override
  Future<void> close() {
    _tail = _tail.then((_) => _stream.end());
    if (!_done.isCompleted) _done.complete();
    return _tail;
  }

  @override
  Future<void> get done => _done.future;
}
