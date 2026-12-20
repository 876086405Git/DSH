// One encrypted gateway connection to a computer (docs/design/desktop.md): the Noise IK
// handshake, then streams with credit, and ping.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart' show GatewayPath;

import '../crypto/noise_ik.dart';
import '../transport/peer_connection.dart';
import '../util/bytes.dart';
import 'channel.dart';

const _prologue = 'dsh-go-gateway/1';
final _iceServerScheme = RegExp(r'^(stuns?|turns?):', caseSensitive: false);

/// Parses a JSON `iceServers` array (`[{urls: string|string[], username?, credential?}]`)
/// into [RemoteIceServer] entries, skipping malformed items.
List<RemoteIceServer> parseGatewayIceServers(Object? raw) {
  if (raw is! List) return const [];
  final result = <RemoteIceServer>[];
  for (final item in raw) {
    final map = asMap(item);
    if (map == null) continue;
    final rawUrls = map['urls'];
    final List<String> urls;
    if (rawUrls is String) {
      final trimmed = rawUrls.trim();
      urls = _iceServerScheme.hasMatch(trimmed) ? [trimmed] : const [];
    } else if (rawUrls is List) {
      urls = [
        for (final entry in rawUrls)
          if (entry is String && _iceServerScheme.hasMatch(entry.trim())) entry.trim(),
      ];
    } else {
      continue;
    }
    if (urls.isEmpty) continue;
    final username = asString(map['username']);
    final credential = asString(map['credential']);
    result.add(
      RemoteIceServer(
        List<String>.unmodifiable(urls),
        username: username != null && username.isNotEmpty ? username : null,
        credential: credential != null && credential.isNotEmpty ? credential : null,
      ),
    );
  }
  return result.isEmpty ? const [] : List<RemoteIceServer>.unmodifiable(result);
}

final Expando<GatewayPath> _sessionInitialPath = Expando<GatewayPath>('gatewaySessionInitialPath');
final Expando<List<RemoteIceServer>> _sessionRelayIceServers = Expando<List<RemoteIceServer>>(
  'gatewaySessionRelayIceServers',
);

/// Records the transport metadata for [session] without adding members to the [GatewaySession]
/// interface (preserving lightweight test doubles that `implement GatewaySession`).
void attachGatewaySessionMetadata(
  GatewaySession session, {
  GatewayPath? initialPath,
  List<RemoteIceServer>? relayIceServers,
}) {
  if (initialPath != null) _sessionInitialPath[session] = initialPath;
  if (relayIceServers != null && relayIceServers.isNotEmpty) {
    _sessionRelayIceServers[session] = List<RemoteIceServer>.unmodifiable(relayIceServers);
  }
}

/// Transport path and relay-provided ICE servers associated with a [GatewaySession].
extension GatewaySessionMetadata on GatewaySession {
  /// Transport path (`lan`, `p2p`, or `relay`) that established this session, when known.
  GatewayPath? get initialPath => _sessionInitialPath[this];

  /// Optional STUN/TURN servers received from the relay `ready` frame for this session.
  List<RemoteIceServer> get relayIceServers => _sessionRelayIceServers[this] ?? const [];
}

/// A refusal or a break: [code] is `unknown`, `expired`, `version` (the host said so),
/// or `handshake`, `closed`, `timeout`, `reset`.
class GatewayException implements Exception {
  const GatewayException(this.code, [this.message = '']);

  final String code;
  final String message;

  @override
  String toString() => 'GatewayException($code${message.isEmpty ? '' : ': $message'})';
}

/// This device's long-term key: its identity.
class GatewayIdentity {
  const GatewayIdentity({required this.privateKey, required this.publicKey});

  factory GatewayIdentity.generate() {
    final pair = X25519KeyPair.generate();
    return GatewayIdentity(privateKey: pair.privateKeyBase64Url, publicKey: pair.publicKeyBase64Url);
  }

  /// base64url.
  final String privateKey;
  final String publicKey;
}

/// What the host says of itself in its handshake answer.
class GatewayHostInfo {
  const GatewayHostInfo({
    required this.name,
    required this.id,
    required this.platform,
    required this.version,
    required this.token,
    this.caps = const [],
    this.iceServers = const [],
  });

  final String name;
  final String id;
  final String platform;
  final String version;

  /// For the host's HTTP interface; it only travels inside the encrypted connection.
  final String token;

  /// Capabilities advertised by the host in its handshake reply (e.g. `['p2p']`).
  final List<String> caps;

  /// Optional STUN/TURN servers advertised by the host for WebRTC P2P upgrade.
  final List<RemoteIceServer> iceServers;

  bool get supportsP2p => caps.contains('p2p');
}

class GatewayTimings {
  const GatewayTimings({
    this.handshake = const Duration(seconds: 10),
    this.pingAfter = const Duration(seconds: 20),
    this.deadAfter = const Duration(seconds: 20),
  });

  final Duration handshake;

  /// Without any message for this long a ping goes out.
  final Duration pingAfter;

  /// Without any answer to it for this long the connection is given up.
  final Duration deadAfter;
}

enum _Frame { open, data, end, reset, credit, ping, pong }

const _initialCredit = 256 << 10;
const _chunk = 16 << 10;
const _creditBatch = 32 << 10;

class GatewaySession {
  GatewaySession._(this._channel, this._noise, this._timings, this.host);

  final GatewayByteChannel _channel;
  final NoiseIkSession _noise;
  final GatewayTimings _timings;
  final GatewayHostInfo host;
  final _streams = <int, GatewayStream>{};
  final _incoming = StreamController<GatewayStream>.broadcast();
  final _done = Completer<void>();
  StreamSubscription<List<int>>? _subscription;
  Timer? _idle, _dead;
  int _nextId = 1;
  bool _closed = false;

  /// Streams the host opens (even numbers).
  Stream<GatewayStream> get incoming => _incoming.stream;

  /// Completes when the connection is over, with the reason as an error when it broke.
  Future<void> get done => _done.future;
  bool get closed => _closed;

  /// Connects over [channel]: the handshake, and the host's answer. [hostKey] is the public key
  /// the host is known by; a different host fails it. [pair] is a pairing secret on first contact.
  ///
  /// When [canCommit] is provided, it is invoked synchronously right before the activating ping
  /// frame is sent; returning `false` aborts and destroys [channel] without sending the ping.
  static Future<GatewaySession> connect(
    GatewayByteChannel channel, {
    required GatewayIdentity identity,
    required String hostKey,
    required String name,
    required String platform,
    String? pair,
    List<String> caps = const [],
    GatewayTimings timings = const GatewayTimings(),
    bool Function()? canCommit,
  }) async {
    final noise = NoiseIkSession(
      role: NoiseRole.initiator,
      localPrivateKey: identity.privateKey,
      localPublicKey: identity.publicKey,
      remotePublicKey: hostKey,
      prologue: utf8.encode(_prologue),
    );
    final answer = Completer<Uint8List>();
    answer.future.ignore();
    final reader = GatewayFrameReader();
    GatewaySession? session;
    final subscription = channel.input.listen(
      (chunk) {
        for (final message in reader.add(chunk)) {
          if (session == null) {
            if (!answer.isCompleted) answer.complete(message);
          } else {
            session._onMessage(message);
          }
        }
      },
      onDone: () {
        if (!answer.isCompleted) answer.completeError(const GatewayException('closed', 'closed during handshake'));
        session?._finish(const GatewayException('closed'));
      },
      onError: (Object error) {
        if (!answer.isCompleted) answer.completeError(GatewayException('closed', '$error'));
        session?._finish(GatewayException('closed', '$error'));
      },
      cancelOnError: true,
    );
    try {
      channel.write(
        gatewayFrame(
          noise.writeHandshake(
            utf8.encode(
              jsonEncode({
                'v': 1,
                'name': name,
                'platform': platform,
                'pair': ?pair,
                if (caps.isNotEmpty) 'caps': caps,
              }),
            ),
          ),
        ),
      );
      final reply = await answer.future.timeout(
        timings.handshake,
        onTimeout: () => throw const GatewayException('timeout', 'no answer to the handshake'),
      );
      final Object? json;
      try {
        json = jsonDecode(utf8.decode(noise.readHandshake(reply)));
      } on NoiseSessionError catch (error) {
        throw GatewayException('handshake', error.code);
      } on FormatException {
        throw const GatewayException('handshake', 'unreadable answer');
      }
      final info = asMapOrEmpty(json);
      if (asString(info['error']) case final error?) throw GatewayException(error);
      if (info['v'] != 1) throw const GatewayException('version');
      if (canCommit != null && !canCommit()) {
        throw const GatewayException('cancelled', 'session superseded before activation');
      }
      final rawCaps = info['caps'];
      final hostCaps = rawCaps is List
          ? List<String>.unmodifiable(rawCaps.whereType<String>().where((cap) => cap.isNotEmpty))
          : const <String>[];
      final host = GatewayHostInfo(
        name: asString(info['name']) ?? '',
        id: asString(info['id']) ?? '',
        platform: asString(info['platform']) ?? '',
        version: asString(info['version']) ?? '',
        token: asString(info['token']) ?? '',
        caps: hostCaps,
        iceServers: parseGatewayIceServers(info['iceServers']),
      );
      final ready = GatewaySession._(channel, noise, timings, host).._subscription = subscription;
      session = ready;
      ready._watch();
      // The host counts the connection as up once a message decrypts: a replayed hello cannot.
      ready._send(_Frame.ping, 0);
      return ready;
    } on Object {
      noise.destroy();
      unawaited(subscription.cancel());
      channel.destroy();
      rethrow;
    }
  }

  /// Opens a stream to [service]: `agents`, `dsh` or `hive`.
  GatewayStream open(String service) {
    if (_closed) throw const GatewayException('closed');
    final stream = GatewayStream._(this, _nextId, service);
    _nextId += 2;
    _streams[stream.id] = stream;
    _send(_Frame.open, stream.id, utf8.encode(jsonEncode({'service': service})));
    return stream;
  }

  Future<void> close() async {
    if (_closed) return;
    _finish(null);
    await _channel.close();
  }

  // ---------------------------------------------------------------------------

  void _send(_Frame type, int stream, [List<int> content = const []]) {
    if (_closed) return;
    final plain = Uint8List(5 + content.length);
    plain[0] = type.index;
    ByteData.sublistView(plain).setUint32(1, stream);
    plain.setRange(5, plain.length, content);
    _channel.write(gatewayFrame(_noise.encrypt(plain)));
  }

  void _watch() {
    _idle?.cancel();
    _dead?.cancel();
    _dead = null;
    _idle = Timer(_timings.pingAfter, () {
      _send(_Frame.ping, 0);
      _dead = Timer(_timings.deadAfter, () => _finish(const GatewayException('timeout', 'the host went quiet')));
    });
  }

  void _onMessage(Uint8List message) {
    if (_closed) return;
    final Uint8List plain;
    try {
      plain = _noise.decrypt(message);
    } on NoiseSessionError catch (error) {
      _finish(GatewayException('handshake', error.code));
      return;
    }
    _watch();
    if (plain.length < 5 || plain[0] >= _Frame.values.length) return;
    final type = _Frame.values[plain[0]];
    final id = ByteData.sublistView(plain).getUint32(1);
    final content = Uint8List.sublistView(plain, 5);
    switch (type) {
      case _Frame.ping:
        _send(_Frame.pong, 0);
      case _Frame.pong:
        break;
      case _Frame.open:
        if (id.isOdd || _streams.containsKey(id)) return;
        final service = asString(asMapOrEmpty(tryDecodeJson(utf8.decode(content, allowMalformed: true)))['service']);
        final stream = GatewayStream._(this, id, service ?? '');
        _streams[id] = stream;
        _incoming.add(stream);
      case _Frame.data:
        _streams[id]?._received(content);
      case _Frame.end:
        _streams[id]?._remoteEnded();
      case _Frame.reset:
        _streams[id]?._remoteReset(utf8.decode(content, allowMalformed: true));
      case _Frame.credit:
        if (content.length == 4) _streams[id]?._credit(ByteData.sublistView(content).getUint32(0));
    }
  }

  void _finish(GatewayException? reason) {
    if (_closed) return;
    _closed = true;
    _idle?.cancel();
    _dead?.cancel();
    for (final stream in [..._streams.values]) {
      stream._broke(reason ?? const GatewayException('closed'), quietly: reason == null);
    }
    _streams.clear();
    unawaited(_subscription?.cancel());
    unawaited(_incoming.close());
    _noise.destroy();
    if (reason != null) _channel.destroy();
    if (reason == null) {
      _done.complete();
    } else {
      // Whoever does not wait for it should not be told by an uncaught error.
      _done.future.ignore();
      _done.completeError(reason);
    }
  }

  void _forget(GatewayStream stream) => _streams.remove(stream.id);
}

/// One logical connection inside a [GatewaySession], with its own flow control.
class GatewayStream {
  GatewayStream._(this._session, this.id, this.service) {
    _controller = StreamController<Uint8List>(
      onCancel: () {
        if (!_remoteDone) reset('cancelled');
      },
    );
    data = _controller.stream.map((chunk) {
      _consumed(chunk.length);
      return chunk;
    });
  }

  final GatewaySession _session;
  final int id;
  final String service;
  late final StreamController<Uint8List> _controller;

  /// What the other side sends; reading it gives credit back, so a slow reader slows the sender
  /// of this stream and no other.
  late final Stream<Uint8List> data;
  int _sendCredit = _initialCredit;
  int _unreturned = 0;
  Completer<void>? _waiting;
  bool _localDone = false, _remoteDone = false, _gone = false;
  final _ended = Completer<void>();

  /// Completes when both sides are finished, or errors when it was reset or the connection broke.
  Future<void> get done => _ended.future;

  void _credit(int more) {
    _sendCredit += more;
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }

  void _received(Uint8List bytes) {
    if (_remoteDone || _controller.isClosed) return;
    _controller.add(bytes);
  }

  void _consumed(int count) {
    _unreturned += count;
    if (_unreturned < _creditBatch || _gone) return;
    final back = Uint8List(4);
    ByteData.sublistView(back).setUint32(0, _unreturned);
    _unreturned = 0;
    _session._send(_Frame.credit, id, back);
  }

  /// Sends [bytes], waiting for credit when the other side has not taken what was sent.
  Future<void> write(List<int> bytes) async {
    var at = 0;
    while (at < bytes.length) {
      if (_gone || _localDone) throw const GatewayException('closed', 'stream closed');
      if (_sendCredit <= 0) {
        await (_waiting ??= Completer<void>()).future;
        continue;
      }
      final count = math.min(math.min(_chunk, _sendCredit), bytes.length - at);
      _sendCredit -= count;
      _session._send(_Frame.data, id, bytes.sublist(at, at + count));
      at += count;
    }
  }

  /// This side has nothing more to say.
  void end() {
    if (_gone || _localDone) return;
    _localDone = true;
    _session._send(_Frame.end, id);
    _settle();
  }

  /// Gives the stream up; [reason] goes to the other side.
  void reset([String reason = '']) {
    if (_gone) return;
    _session._send(_Frame.reset, id, utf8.encode(reason));
    _gone = true;
    _finish(null);
  }

  void _remoteEnded() {
    if (_remoteDone) return;
    _remoteDone = true;
    unawaited(_controller.close());
    _settle();
  }

  void _remoteReset(String reason) {
    if (_gone) return;
    _gone = true;
    _finish(GatewayException('reset', reason));
  }

  void _broke(GatewayException error, {required bool quietly}) {
    if (_gone) return;
    _gone = true;
    _finish(quietly ? null : error);
  }

  void _settle() {
    if (_localDone && _remoteDone && !_gone) {
      _gone = true;
      _finish(null);
    }
  }

  void _finish(GatewayException? error) {
    _session._forget(this);
    _waiting?.completeError(error ?? const GatewayException('closed', 'stream closed'));
    _waiting = null;
    if (!_controller.isClosed) {
      if (error != null) _controller.addError(error);
      unawaited(_controller.close());
    }
    if (error == null) {
      _ended.complete();
    } else {
      _ended.future.ignore();
      _ended.completeError(error);
    }
  }
}
