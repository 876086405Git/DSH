// A Control socket that breaks under the WebSocket (Wi-Fi ↔ cellular, a reset)
// is an outage the client keeps retrying. dart:io reports such a break as its
// own 1002 with no close reason; a Close frame the Server sent always carries a
// reason and keeps the Server's verdict.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dsh_remote/src/transport/relay_transport.dart';
import 'package:dsh_remote/src/transport/transport.dart';
import 'package:test/test.dart';

String _frame(String type, Map<String, Object?> payload) => jsonEncode({
  'v': 1,
  'id': 'f-$type',
  'type': type,
  'timestamp': DateTime.now().millisecondsSinceEpoch,
  'payload': payload,
});

const _ack = {
  'protocol': 1,
  'serverVersion': 'test',
  'connectionSessionId': 'cs1',
  'heartbeatIntervalMs': 25000,
  'maxControlFrameBytes': 65536,
  'maxRelayFrameBytes': 262144,
  'capabilities': ['transport.relay'],
};

/// One unmasked Server text frame (payloads here stay below 64 KiB).
List<int> _text(String text) {
  final payload = utf8.encode(text);
  final length = payload.length < 126 ? [payload.length] : [126, payload.length >> 8, payload.length & 0xff];
  return [0x81, ...length, ...payload];
}

/// Closing with SO_LINGER {on, 0 s} sends a TCP reset instead of a FIN.
void _reset(Socket socket) {
  final linger = Uint8List(Platform.isWindows ? 4 : 8)..[0] = 1;
  final option = Platform.isLinux || Platform.isAndroid ? 13 : 0x80;
  socket.setRawOption(RawSocketOption(RawSocketOption.levelSocket, option, linger));
  socket.destroy();
}

void main() {
  final servers = <HttpServer>[];
  tearDown(() async {
    for (final server in servers) {
      await server.close(force: true);
    }
    servers.clear();
  });

  /// Connects a relay tunnel over a raw upgraded socket, then lets [breakIt]
  /// act on that socket and returns why the tunnel closed.
  Future<RemoteTransportClosed> closedAfter(void Function(Socket socket) breakIt) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    servers.add(server);
    final accepted = Completer<Socket>();
    server.listen((request) async {
      final key = request.headers.value('sec-websocket-key')!;
      final accept = base64.encode(sha1.convert(utf8.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11')).bytes);
      request.response
        ..statusCode = HttpStatus.switchingProtocols
        ..headers.set(HttpHeaders.connectionHeader, 'Upgrade')
        ..headers.set(HttpHeaders.upgradeHeader, 'websocket')
        ..headers.set('Sec-WebSocket-Accept', accept)
        ..headers.contentLength = 0;
      final socket = await request.response.detachSocket();
      socket.listen((_) {
        if (accepted.isCompleted) return;
        socket
          ..add(_text(_frame('hello.ack', _ack)))
          ..add(_text(_frame('connect.accepted', {'connectionId': 'c1'})));
        accepted.complete(socket);
      }, onError: (Object _) {});
    });
    final transport = await RelayTransport.connect(
      url: Uri.parse('ws://127.0.0.1:${server.port}/ws/v1/connect'),
      deviceId: 'phone',
      accessToken: 'token',
      hostDeviceId: 'host',
      timeout: const Duration(seconds: 5),
    );
    addTearDown(transport.close);
    final closed = Completer<RemoteTransportClosed>();
    transport.listen(onData: (_, _) {}, onHandshake: (_, _) {}, onClosed: closed.complete);
    breakIt(await accepted.future);
    return closed.future.timeout(const Duration(seconds: 5));
  }

  test('a reset Control socket is retried', () async {
    final closed = await closedAfter(_reset);
    expect(closed.code, 'CONNECTION_FAILED');
    expect(closed.retryable, isTrue);
  });

  test('bytes that end the WebSocket without a Close frame are retried', () async {
    // A reserved opcode fails inside dart:io exactly like a socket error does.
    final closed = await closedAfter((socket) => socket.add(const [0x83, 0x00]));
    expect(closed.closeCode, WebSocketStatus.protocolError);
    expect(closed.code, 'CONNECTION_FAILED');
    expect(closed.retryable, isTrue);
  });

  test('a Close frame the Server sent keeps its classification', () async {
    final closed = await closedAfter((socket) => socket.add(const [0x88, 0x02, 0x03, 0xEA]));
    expect(closed.closeCode, WebSocketStatus.protocolError);
    expect(closed.code, 'CONNECTION_FAILED');
    expect(closed.retryable, isFalse);
  });
}
