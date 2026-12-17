// The reliable byte stream the gateway runs over (docs/design/desktop.md): a TCP socket on
// the local network now, a P2P or relay stream later. Everything above it stays the same.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

abstract interface class GatewayByteChannel {
  Stream<List<int>> get input;
  void write(List<int> bytes);

  /// Sends what is written, then ends the stream.
  Future<void> close();
  void destroy();
}

class SocketGatewayChannel implements GatewayByteChannel {
  SocketGatewayChannel(this._socket) {
    _socket.setOption(SocketOption.tcpNoDelay, true);
  }

  final Socket _socket;

  static Future<SocketGatewayChannel> connect(String host, int port, {required Duration timeout}) async =>
      SocketGatewayChannel(await Socket.connect(host, port, timeout: timeout));

  @override
  Stream<List<int>> get input => _socket;

  @override
  void write(List<int> bytes) => _socket.add(bytes);

  @override
  Future<void> close() async {
    try {
      await _socket.flush();
      await _socket.close();
    } on Object {
      _socket.destroy();
    }
  }

  @override
  void destroy() => _socket.destroy();
}

/// Cuts a byte stream into the `u16` big-endian length prefixed messages the gateway sends.
class GatewayFrameReader {
  final _pending = BytesBuilder(copy: false);
  int _have = 0;

  /// Adds [chunk] and returns the messages it completes.
  List<Uint8List> add(List<int> chunk) {
    _pending.add(chunk);
    _have += chunk.length;
    if (_have < 2) return const [];
    final bytes = _pending.takeBytes();
    final out = <Uint8List>[];
    var at = 0;
    while (bytes.length - at >= 2) {
      final length = (bytes[at] << 8) | bytes[at + 1];
      if (bytes.length - at - 2 < length) break;
      out.add(Uint8List.sublistView(bytes, at + 2, at + 2 + length));
      at += 2 + length;
    }
    _pending.add(Uint8List.sublistView(bytes, at));
    _have = bytes.length - at;
    return out;
  }
}

/// [message] with its length in front.
Uint8List gatewayFrame(List<int> message) {
  final out = Uint8List(message.length + 2);
  out[0] = message.length >> 8;
  out[1] = message.length & 0xff;
  out.setRange(2, out.length, message);
  return out;
}
