// Zero-knowledge WebSocket relay transport (`dsh-go-relay/1`) for the desktop gateway:
// normalizes relay URLs, performs the dial handshake, and exposes the paired binary stream
// as a [GatewayByteChannel] for Noise IK and stream multiplexing above it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashes;

import '../transport/peer_connection.dart';
import '../util/bytes.dart';
import 'channel.dart';
import 'session.dart';

/// Opens a byte stream to a host through a gateway relay; tests give it a stand-in.
typedef GatewayRelayConnector =
    Future<GatewayByteChannel> Function(String relayUrl, String hostKey, {String? auth, required Duration timeout});

/// Relay routing identifier for [publicKey]: unpadded base64url of SHA-256 over the
/// 32-byte raw X25519 public key (43 URL-safe characters).
///
/// Distinct from [gatewayKeyHash] (16 hex digits used for UDP LAN discovery).
String gatewayRelayKeyHash(String publicKey) {
  final Uint8List raw;
  try {
    raw = fromBase64Url(publicKey);
  } on FormatException {
    throw ArgumentError.value(publicKey, 'publicKey', 'must be valid base64url');
  }
  if (raw.length != 32) {
    throw ArgumentError.value(publicKey, 'publicKey', 'must decode to 32 bytes');
  }
  return toBase64Url(hashes.sha256.convert(raw).bytes);
}

/// Normalizes a gateway relay URL to canonical `http(s)://...` without trailing slash,
/// preserving an optional subpath (e.g. `https://example.com/relay`).
///
/// Accepts `https://` and `wss://` for any host; `http://` and `ws://` are permitted only
/// for loopback and private-network hosts (matching `normalizeServerUrl`).
String normalizeGatewayRelayUrl(String input) {
  final text = input.trim();
  if (text.isEmpty || RegExp(r'[\u0000-\u001f\u007f]').hasMatch(text)) {
    throw ArgumentError.value(input, 'relayUrl', 'is empty or contains control characters');
  }
  final uri = Uri.tryParse(text);
  if (uri == null || !uri.hasScheme || !uri.hasAuthority || uri.host.isEmpty) {
    throw ArgumentError.value(input, 'relayUrl', 'is not a valid URL');
  }
  final schemeEnd = text.indexOf('://');
  final rawAuthority = schemeEnd < 0 ? '' : text.substring(schemeEnd + 3).split(RegExp(r'[/?#]')).first;
  if (uri.userInfo.isNotEmpty || rawAuthority.contains('@') || uri.hasQuery || uri.hasFragment) {
    throw ArgumentError.value(input, 'relayUrl', 'must not include userInfo, query or fragment');
  }
  if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
    throw ArgumentError.value(input, 'relayUrl', 'has an invalid port');
  }
  final rawScheme = uri.scheme.toLowerCase();
  final String scheme;
  switch (rawScheme) {
    case 'https' || 'wss':
      scheme = 'https';
    case 'http' || 'ws':
      if (!_isPrivateHost(uri.host)) {
        throw ArgumentError.value(input, 'relayUrl', 'must use HTTPS/WSS (HTTP/WS only for local/private hosts)');
      }
      scheme = 'http';
    default:
      throw ArgumentError.value(input, 'relayUrl', 'unsupported scheme "$rawScheme"');
  }
  var path = uri.normalizePath().path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  final port = uri.hasPort ? uri.port : null;
  final defaultPort = scheme == 'https' ? 443 : 80;
  return Uri(scheme: scheme, host: uri.host, port: port == defaultPort ? null : port, path: path).toString();
}

bool _isPrivateHost(String host) {
  final literal = host.startsWith('[') && host.endsWith(']') ? host.substring(1, host.length - 1) : host;
  final address = InternetAddress.tryParse(literal);
  if (address == null) {
    final lower = host.toLowerCase();
    return lower == 'localhost' || lower.endsWith('.local') || lower.endsWith('.test') || lower.endsWith('.localhost');
  }
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv6) {
    return (bytes[0] & 0xfe) == 0xfc ||
        (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) ||
        (bytes.last == 1 && bytes.take(15).every((byte) => byte == 0));
  }
  final a = bytes[0];
  final b = bytes[1];
  return a == 10 ||
      a == 127 ||
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 192 && b == 168) ||
      (a == 169 && b == 254) ||
      (a == 100 && b >= 64 && b <= 127);
}

Uri _relayDialUri(String canonicalRelayUrl, String keyHash) {
  final base = Uri.parse(canonicalRelayUrl);
  return base.replace(
    scheme: base.scheme == 'https' ? 'wss' : 'ws',
    path: '${base.path}/v1/dial',
    queryParameters: {'id': keyHash},
  );
}

// Isolate untrusted blind-relay errors so a relay can never spoof authenticated Host
// refusal codes (`unknown`, `expired`, `version`) before the Noise handshake finishes.
String _mapRelayErrorCode(String? code) => switch (code) {
  'host-offline' || 'offline' || 'unreachable' || 'timeout' || null || '' => 'unreachable',
  'unauthorized' || 'relay-auth' => 'relay-auth',
  'busy' || 'rate-limit' => 'busy',
  'bad-request' => 'relay-error',
  _ => 'relay-error',
};

/// Paired binary WebSocket stream for `dsh-go-relay/1` after receiving `ready`.
class RelayGatewayChannel implements GatewayByteChannel {
  RelayGatewayChannel._(
    this._socket,
    this._controller,
    this._subscription, {
    required this.streamId,
    this.iceServers = const [],
  });

  final WebSocket _socket;
  final StreamController<Uint8List> _controller;
  final StreamSubscription<Object?> _subscription;
  final String streamId;

  /// Optional STUN/TURN servers provided by the relay in its `ready` frame.
  final List<RemoteIceServer> iceServers;
  bool _closed = false;

  @override
  Stream<Uint8List> get input => _controller.stream;

  static const _maxWriteChunk = 64 << 10;

  @override
  void write(List<int> bytes) {
    if (_closed || _socket.readyState != WebSocket.open || bytes.isEmpty) return;
    if (bytes.length <= _maxWriteChunk) {
      _socket.add(Uint8List.fromList(bytes));
      return;
    }
    for (var offset = 0; offset < bytes.length; offset += _maxWriteChunk) {
      final end = offset + _maxWriteChunk > bytes.length ? bytes.length : offset + _maxWriteChunk;
      _socket.add(Uint8List.fromList(bytes.sublist(offset, end)));
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _socket.close(WebSocketStatus.normalClosure).timeout(const Duration(seconds: 2));
    } on Object {
      // Best-effort close on an already-broken or stalled WebSocket.
    } finally {
      unawaited(_subscription.cancel());
      if (!_controller.isClosed) unawaited(_controller.close());
    }
  }

  @override
  void destroy() {
    if (_closed) return;
    _closed = true;
    unawaited(_subscription.cancel());
    if (!_controller.isClosed) unawaited(_controller.close());
    unawaited(_socket.close(WebSocketStatus.goingAway).catchError((Object _) {}));
  }
}

/// Connects to [relayUrl], runs the `dsh-go-relay/1` dial handshake for [hostKey], and returns
/// a [RelayGatewayChannel] ready for binary pass-through.
Future<RelayGatewayChannel> connectRelayGatewayChannel(
  String relayUrl,
  String hostKey, {
  String? auth,
  Duration timeout = const Duration(seconds: 10),
  Future<WebSocket> Function(String url)? webSocketConnect,
}) async {
  final canonical = normalizeGatewayRelayUrl(relayUrl);
  final keyHash = gatewayRelayKeyHash(hostKey);
  final dialUri = _relayDialUri(canonical, keyHash);
  final deadline = Stopwatch()..start();

  final openSocket = webSocketConnect ?? WebSocket.connect;
  var timedOut = false;
  // Close any socket that finishes opening after the caller has already timed out.
  final opening = openSocket(dialUri.toString()).then((ws) {
    if (timedOut) unawaited(ws.close(WebSocketStatus.normalClosure).catchError((Object _) {}));
    return ws;
  });

  final WebSocket socket;
  try {
    socket = await opening.timeout(timeout);
  } on TimeoutException {
    timedOut = true;
    opening.ignore();
    throw const GatewayException('unreachable', 'relay connect timed out');
  } on SocketException catch (error) {
    throw GatewayException('unreachable', 'relay connect failed: ${error.message}');
  } on WebSocketException catch (error) {
    throw GatewayException('unreachable', 'relay handshake failed: ${error.message}');
  } on HandshakeException catch (error) {
    throw GatewayException('unreachable', 'relay TLS failed: ${error.message}');
  } on HttpException catch (error) {
    throw GatewayException('unreachable', 'relay HTTP failed: ${error.message}');
  }

  late final StreamSubscription<Object?> subscription;
  final controller = StreamController<Uint8List>(
    onPause: () => subscription.pause(),
    onResume: () => subscription.resume(),
  );
  final ready = Completer<({String streamId, List<RemoteIceServer> iceServers})>();
  ready.future.ignore();
  var isReady = false;

  subscription = socket.listen(
    (Object? event) {
      if (!isReady) {
        if (event is! String) {
          if (!ready.isCompleted) {
            ready.completeError(const GatewayException('unreachable', 'unexpected binary frame before relay ready'));
          }
          return;
        }
        final frame = asMap(tryDecodeJson(event));
        if (frame == null) {
          if (!ready.isCompleted) {
            ready.completeError(const GatewayException('unreachable', 'invalid JSON from relay'));
          }
          return;
        }
        switch (asString(frame['type'])) {
          case 'ready':
            final streamId = asString(frame['streamId']);
            if (streamId == null || streamId.isEmpty) {
              if (!ready.isCompleted) {
                ready.completeError(const GatewayException('unreachable', 'missing streamId in relay ready frame'));
              }
              return;
            }
            final iceServers = parseGatewayIceServers(frame['iceServers']);
            isReady = true;
            if (!ready.isCompleted) ready.complete((streamId: streamId, iceServers: iceServers));
          case 'error':
            final rawCode = asString(frame['code']);
            final message = asString(frame['message']) ?? rawCode ?? '';
            if (!ready.isCompleted) {
              ready.completeError(GatewayException(_mapRelayErrorCode(rawCode), message));
            }
          case final other:
            if (!ready.isCompleted) {
              ready.completeError(GatewayException('unreachable', 'unexpected relay frame "$other"'));
            }
        }
        return;
      }

      if (event is Uint8List) {
        if (!controller.isClosed) controller.add(event);
      } else if (event is List<int>) {
        if (!controller.isClosed) controller.add(Uint8List.fromList(event));
      }
      // Ignore unexpected text frames after switching to binary pass-through mode.
    },
    onError: (Object error) {
      if (!ready.isCompleted) {
        ready.completeError(GatewayException('unreachable', 'relay socket error: $error'));
      }
      if (isReady && !controller.isClosed) {
        controller.addError(error);
      }
      if (!controller.isClosed) unawaited(controller.close());
    },
    onDone: () {
      if (!ready.isCompleted) {
        final code = socket.closeCode;
        ready.completeError(
          GatewayException('unreachable', 'relay closed before ready${code == null ? '' : ' ($code)'}'),
        );
      }
      if (!controller.isClosed) unawaited(controller.close());
    },
    cancelOnError: true,
  );

  try {
    socket.add(
      jsonEncode(<String, Object?>{
        'type': 'dial',
        'v': 1,
        'target': keyHash,
        if (auth != null && auth.isNotEmpty) 'auth': auth,
      }),
    );
    final remaining = timeout - deadline.elapsed;
    final wait = remaining > Duration.zero ? remaining : const Duration(milliseconds: 1);
    final info = await ready.future.timeout(
      wait,
      onTimeout: () => throw const GatewayException('unreachable', 'relay dial timed out'),
    );
    return RelayGatewayChannel._(
      socket,
      controller,
      subscription,
      streamId: info.streamId,
      iceServers: info.iceServers,
    );
  } on Object {
    unawaited(subscription.cancel());
    if (!controller.isClosed) unawaited(controller.close());
    unawaited(socket.close(WebSocketStatus.normalClosure).catchError((Object _) {}));
    rethrow;
  }
}
