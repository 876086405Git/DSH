// A gateway host stripped to the protocol, to test the client against: the Noise responder, the
// answer to the handshake, and raw frames in and out.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:dsh_remote/src/util/bytes.dart';

/// Two ends of an in-memory byte stream.
(GatewayByteChannel, GatewayByteChannel) memoryChannels() {
  final toB = StreamController<List<int>>(), toA = StreamController<List<int>>();
  return (_Memory(toA.stream, toB), _Memory(toB.stream, toA));
}

class _Memory implements GatewayByteChannel {
  _Memory(this.input, this._out);

  @override
  final Stream<List<int>> input;
  final StreamController<List<int>> _out;

  @override
  void write(List<int> bytes) {
    if (!_out.isClosed) _out.add(Uint8List.fromList(bytes));
  }

  @override
  Future<void> close() => _out.close();

  @override
  void destroy() => unawaited(_out.close());
}

class PeerFrame {
  PeerFrame(this.type, this.stream, this.content);

  /// 0 open, 1 data, 2 end, 3 reset, 4 credit, 5 ping, 6 pong.
  final int type;
  final int stream;
  final Uint8List content;

  Map<String, Object?> get json => asMapOrEmpty(tryDecodeJson(utf8.decode(content)));
}

class GatewayPeer {
  GatewayPeer({
    X25519KeyPair? keys,
    this.pairSecret,
    this.error,
    this.version = 1,
    this.caps = const [],
    this.iceServers = const [],
    Set<String>? knownDevices,
  }) : keys = keys ?? X25519KeyPair.generate(),
       knownDevices = knownDevices ?? {};

  final X25519KeyPair keys;

  /// Accepts a first contact that brings this.
  final String? pairSecret;

  /// Answers every handshake with this error.
  final String? error;
  final int version;

  /// Optional capabilities advertised in the handshake reply (e.g. `['p2p']`).
  final List<String> caps;

  /// Optional ICE servers advertised in the handshake reply.
  final List<RemoteIceServer> iceServers;

  /// Device keys (base64url) that are known; a pair secret adds to them.
  final Set<String> knownDevices;
  final received = <PeerFrame>[];
  final _frames = StreamController<PeerFrame>.broadcast();
  Map<String, Object?>? hello;
  NoiseIkSession? _noise;
  GatewayByteChannel? _channel;
  bool answerPings = true;

  Stream<PeerFrame> get frames => _frames.stream;

  /// The first frame of [type] that arrives, new or already there.
  Future<PeerFrame> next(int type, {int? stream}) async {
    for (final frame in received) {
      if (frame.type == type && (stream == null || frame.stream == stream)) {
        received.remove(frame);
        return frame;
      }
    }
    return _frames.stream.firstWhere((f) => f.type == type && (stream == null || f.stream == stream)).then((frame) {
      received.remove(frame);
      return frame;
    });
  }

  void attach(GatewayByteChannel channel) {
    _channel = channel;
    final reader = GatewayFrameReader();
    channel.input.listen((chunk) {
      for (final message in reader.add(chunk)) {
        _noise == null ? _handshake(message) : _transport(message);
      }
    }, onDone: () => unawaited(_frames.close()));
  }

  void _handshake(Uint8List message) {
    final prologue = utf8.encode('dsh-go-gateway/1');
    final NoiseIkSession noise;
    try {
      final opened = NoiseIkSession.openFirstMessage(recipient: keys, prologue: prologue, message: message);
      noise = NoiseIkSession(
        role: NoiseRole.responder,
        localPrivateKey: keys.privateKeyBase64Url,
        localPublicKey: keys.publicKeyBase64Url,
        remotePublicKey: toBase64Url(opened.senderPublicKey),
        prologue: prologue,
      );
      hello = asMapOrEmpty(tryDecodeJson(utf8.decode(noise.readHandshake(message))));
      final sender = toBase64Url(opened.senderPublicKey);
      var failure = error;
      if (failure == null && !knownDevices.contains(sender)) {
        failure = hello!['pair'] != null && hello!['pair'] == pairSecret ? null : 'unknown';
        if (failure == null) knownDevices.add(sender);
      }
      final answer = failure != null
          ? {'v': 1, 'error': failure}
          : {
              'v': version,
              'name': 'Desk',
              'id': 'desk-id',
              'platform': 'windows',
              'version': '2.0.0',
              'token': 'tok-1',
              if (caps.isNotEmpty) 'caps': caps,
              if (iceServers.isNotEmpty) 'iceServers': [for (final server in iceServers) server.toJson()],
            };
      _channel!.write(gatewayFrame(noise.writeHandshake(utf8.encode(jsonEncode(answer)))));
      if (failure != null) {
        unawaited(_channel!.close());
        return;
      }
      _noise = noise;
    } on Object {
      _channel!.destroy();
    }
  }

  void _transport(Uint8List message) {
    final plain = _noise!.decrypt(message);
    final frame = PeerFrame(plain[0], ByteData.sublistView(plain).getUint32(1), Uint8List.sublistView(plain, 5));
    if (frame.type == 5 && answerPings) send(6, 0);
    received.add(frame);
    _frames.add(frame);
  }

  void send(int type, int stream, [List<int> content = const []]) {
    final plain = Uint8List(5 + content.length);
    plain[0] = type;
    ByteData.sublistView(plain).setUint32(1, stream);
    plain.setRange(5, plain.length, content);
    _channel!.write(gatewayFrame(_noise!.encrypt(plain)));
  }

  void sendCredit(int stream, int bytes) => send(4, stream, (ByteData(4)..setUint32(0, bytes)).buffer.asUint8List());

  void close() => unawaited(_channel!.close());
}
