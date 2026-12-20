import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:dsh_remote/src/transport/rtc_chunking.dart';
import 'package:dsh_remote/src/util/bytes.dart';
import 'package:test/test.dart';

import 'support/gateway_peer.dart';

/// Deterministic in-memory peer connection for testing [WebRtcGatewayChannel] and
/// [upgradeGatewayToP2p] without native libwebrtc.
class _FakePeerConnection implements RemotePeerConnection {
  _FakePeerConnection(this.handlers, {this.onSend, this.onOffer, this.onSetAnswer, this.onClose});

  final RemotePeerHandlers handlers;
  final Future<void> Function(Uint8List data)? onSend;
  final Future<String> Function(String label, _FakePeerConnection peer)? onOffer;
  final Future<void> Function(String sdp, _FakePeerConnection peer)? onSetAnswer;
  final void Function()? onClose;

  final List<Uint8List> sentFrames = [];
  final List<JsonMap> receivedRemoteIce = [];
  String? channelLabel;
  String? remoteAnswer;
  bool closed = false;

  @override
  Future<String> createOffer(String channelLabel) async {
    this.channelLabel = channelLabel;
    if (onOffer != null) return onOffer!(channelLabel, this);
    return 'v=0\r\ns=offer\r\n';
  }

  @override
  Future<void> setAnswer(String sdp) async {
    remoteAnswer = sdp;
    if (onSetAnswer != null) await onSetAnswer!(sdp, this);
  }

  @override
  Future<void> addIceCandidate(JsonMap candidate) async {
    receivedRemoteIce.add(candidate);
  }

  @override
  Future<void> send(Uint8List data) async {
    if (closed) throw StateError('peer closed');
    final copy = Uint8List.fromList(data);
    sentFrames.add(copy);
    if (onSend != null) await onSend!(copy);
  }

  @override
  Future<List<JsonMap>> stats() async => const [];

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    onClose?.call();
  }
}

/// Host-side bridge wrapping a raw binary DataChannel message stream into a
/// [GatewayByteChannel] using the same `RTCH` chunking codec so a real [GatewayPeer]
/// can run a Noise IK session over the fake DataChannel.
class _HostRtcChannel implements GatewayByteChannel {
  _HostRtcChannel(this._sendToClient);

  final void Function(Uint8List frame) _sendToClient;
  final RtcChunkCodec _outgoing = RtcChunkCodec();
  final RtcChunkCodec _incoming = RtcChunkCodec();
  final StreamController<List<int>> _controller = StreamController<List<int>>();
  bool closed = false;

  void receiveFromClient(Uint8List frame) {
    if (closed) return;
    final assembled = _incoming.decode(frame);
    if (assembled != null && !_controller.isClosed) {
      _controller.add(assembled);
    }
  }

  @override
  Stream<List<int>> get input => _controller.stream;

  @override
  void write(List<int> bytes) {
    if (closed || bytes.isEmpty) return;
    for (final frame in _outgoing.encode(Uint8List.fromList(bytes))) {
      _sendToClient(frame);
    }
  }

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    if (!_controller.isClosed) await _controller.close();
  }

  @override
  void destroy() {
    if (closed) return;
    closed = true;
    if (!_controller.isClosed) unawaited(_controller.close());
  }
}

/// Minimal loopback `dsh-go-relay/1` server supporting `iceServers` in `ready`.
class _IceLoopbackRelay {
  _IceLoopbackRelay._(this._server);

  final HttpServer _server;
  GatewayPeer? peer;
  List<Map<String, Object?>>? readyIceServers;

  String get url => 'http://127.0.0.1:${_server.port}';

  static Future<_IceLoopbackRelay> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final relay = _IceLoopbackRelay._(server);
    server.listen(relay._handle);
    return relay;
  }

  Future<void> _handle(HttpRequest request) async {
    if (request.uri.path != '/v1/dial' || !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final ws = await WebSocketTransformer.upgrade(request);
    late final StreamSubscription<Object?> sub;
    final bridged = StreamController<List<int>>();
    var isReady = false;
    sub = ws.listen(
      (Object? event) {
        if (!isReady) {
          if (event is! String) return;
          isReady = true;
          ws.add(
            jsonEncode({
              'type': 'ready',
              'streamId': 'relay-ice-1',
              if (readyIceServers != null) 'iceServers': readyIceServers,
            }),
          );
          peer?.attach(_WsServerChannel(ws, bridged.stream, sub));
          return;
        }
        if (event is List<int> && !bridged.isClosed) {
          bridged.add(Uint8List.fromList(event));
        }
      },
      onDone: () {
        if (!bridged.isClosed) unawaited(bridged.close());
      },
      onError: (_) {
        if (!bridged.isClosed) unawaited(bridged.close());
      },
    );
  }

  Future<void> close() => _server.close(force: true);
}

class _WsServerChannel implements GatewayByteChannel {
  _WsServerChannel(this._ws, this.input, this._sub);

  final WebSocket _ws;
  @override
  final Stream<List<int>> input;
  final StreamSubscription<Object?> _sub;

  @override
  void write(List<int> bytes) {
    if (_ws.readyState == WebSocket.open) _ws.add(Uint8List.fromList(bytes));
  }

  @override
  Future<void> close() async {
    await _sub.cancel();
    await _ws.close(WebSocketStatus.normalClosure);
  }

  @override
  void destroy() {
    unawaited(_sub.cancel());
    unawaited(_ws.close(WebSocketStatus.goingAway));
  }
}

void main() {
  group('WebRtcGatewayChannel with RTCH chunking', () {
    test('passes <= 8 KiB payloads raw and chunks > 8 KiB with serialized ordering', () async {
      final orderLog = <String>[];
      var sendCount = 0;
      final peer = _FakePeerConnection(
        RemotePeerHandlers(onIceCandidate: (_) {}, onOpen: () {}, onMessage: (_) {}, onClosed: (_) {}),
        onSend: (frame) async {
          final index = ++sendCount;
          // Delay earlier frames longer than later ones to prove write() serializes sends.
          await Future<void>.delayed(Duration(milliseconds: index == 1 ? 30 : 2));
          orderLog.add('$index:${frame.length}');
        },
      );
      final channel = WebRtcGatewayChannel(peer);

      final small = Uint8List.fromList(List<int>.generate(128, (i) => i & 0xff));
      final large = Uint8List.fromList(List<int>.generate(20 * 1024 + 17, (i) => (i * 7) & 0xff));

      // Fire back-to-back concurrent writes: small first, then large (3 RTCH chunks).
      channel.write(small);
      channel.write(large);
      await channel.close();

      expect(peer.sentFrames, hasLength(4));
      // Small payload sent raw (no RTCH header).
      expect(peer.sentFrames[0], small);
      // Large payload split into 3 RTCH frames: 8192 + 8192 + 4113 bytes + 12-byte headers.
      expect(peer.sentFrames[1].length, rtcChunkHeaderBytes + rtcChunkPayloadBytes);
      expect(peer.sentFrames[2].length, rtcChunkHeaderBytes + rtcChunkPayloadBytes);
      expect(peer.sentFrames[3].length, rtcChunkHeaderBytes + (20 * 1024 + 17 - 2 * rtcChunkPayloadBytes));

      // Exact 12-byte big-endian RTCH header check.
      for (var i = 0; i < 3; i++) {
        final f = peer.sentFrames[i + 1];
        expect(utf8.decode(f.sublist(0, 4)), 'RTCH');
        final view = ByteData.sublistView(f);
        expect(view.getUint32(4), 1);
        expect(view.getUint16(8), i);
        expect(view.getUint16(10), 3);
      }

      // Strictly serialized send order despite async send jitter.
      expect(orderLog, [
        '1:128',
        '2:${rtcChunkHeaderBytes + rtcChunkPayloadBytes}',
        '3:${rtcChunkHeaderBytes + rtcChunkPayloadBytes}',
        '4:${rtcChunkHeaderBytes + 4113}',
      ]);

      // Receiver codec reassembles exact payloads.
      final receiverCodec = RtcChunkCodec();
      expect(receiverCodec.decode(peer.sentFrames[0]), small);
      expect(receiverCodec.decode(peer.sentFrames[1]), isNull);
      expect(receiverCodec.decode(peer.sentFrames[2]), isNull);
      expect(receiverCodec.decode(peer.sentFrames[3]), large);
    });

    test('reassembles incoming buffered and live RTCH chunks and fails closed on RtcChunkError', () async {
      final codec = RtcChunkCodec();
      final payload = Uint8List.fromList(List<int>.generate(18 * 1024, (i) => i % 251));
      final chunks = codec.encode(payload);
      expect(chunks.length, 3);

      final peer = _FakePeerConnection(
        RemotePeerHandlers(onIceCandidate: (_) {}, onOpen: () {}, onMessage: (_) {}, onClosed: (_) {}),
      );
      // First two chunks arrive before channel is constructed (between onOpen and connect).
      final channel = WebRtcGatewayChannel(peer, bufferedMessages: [chunks[0], chunks[1]]);
      final received = <Uint8List>[];
      final errors = <Object>[];
      final done = Completer<void>();

      channel.input.listen(
        received.add,
        onError: errors.add,
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
      );

      channel.onMessage(chunks[2]);
      await Future<void>.delayed(Duration.zero);
      expect(received, [payload]);
      expect(peer.closed, isFalse);

      // Corrupt RTCH chunk (index 1 without index 0) must emit RtcChunkError and close peer.
      final bad = Uint8List(rtcChunkHeaderBytes + 4)..setAll(0, utf8.encode('RTCH'));
      ByteData.sublistView(bad)
        ..setUint32(4, 99)
        ..setUint16(8, 1)
        ..setUint16(10, 2);
      channel.onMessage(bad);
      await done.future.timeout(const Duration(seconds: 2));

      expect(errors, hasLength(1));
      expect(errors.single, isA<RtcChunkError>());
      expect(peer.closed, isTrue);
    });
  });

  group('Relay ready iceServers & Gateway handshake capabilities', () {
    test('RelayGatewayChannel parses optional iceServers from ready frame', () async {
      final relay = await _IceLoopbackRelay.start();
      addTearDown(relay.close);
      final host = GatewayPeer(pairSecret: 'sec');
      relay
        ..peer = host
        ..readyIceServers = [
          {
            'urls': ['stun:stun.example.com:3478'],
          },
          {
            'urls': ['turn:turn.example.com:3478?transport=udp', 'turns:turn.example.com:5349'],
            'username': '1700000000:abc',
            'credential': 'hmacBase64==',
          },
          {'urls': 'http://invalid.example.com'}, // skipped
          {'urls': []}, // skipped
        ];

      final channel = await connectRelayGatewayChannel(relay.url, host.keys.publicKeyBase64Url);
      expect(channel.iceServers, hasLength(2));
      expect(channel.iceServers[0].urls, ['stun:stun.example.com:3478']);
      expect(channel.iceServers[0].username, isNull);
      expect(channel.iceServers[1].urls, ['turn:turn.example.com:3478?transport=udp', 'turns:turn.example.com:5349']);
      expect(channel.iceServers[1].username, '1700000000:abc');
      expect(channel.iceServers[1].credential, 'hmacBase64==');
      await channel.close();

      // Omitted iceServers yields empty list.
      relay.readyIceServers = null;
      final plainChannel = await connectRelayGatewayChannel(relay.url, host.keys.publicKeyBase64Url);
      expect(plainChannel.iceServers, isEmpty);
      await plainChannel.close();
    });

    test('GatewaySession handshake exchanges caps and parses host iceServers', () async {
      final identity = GatewayIdentity.generate();
      final host = GatewayPeer(
        knownDevices: {identity.publicKey},
        caps: const ['p2p'],
        iceServers: const [RemoteIceServer(['stun:host-stun.example.com:3478'])],
      );
      final (mine, theirs) = memoryChannels();
      host.attach(theirs);

      final session = await GatewaySession.connect(
        mine,
        identity: identity,
        hostKey: host.keys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        caps: const ['p2p'],
      );
      expect(host.hello?['caps'], ['p2p']);
      expect(session.host.caps, ['p2p']);
      expect(session.host.supportsP2p, isTrue);
      expect(session.host.iceServers.single.urls, ['stun:host-stun.example.com:3478']);
      await session.close();

      // Default caps omits the key for backward compatibility.
      final legacyHost = GatewayPeer(knownDevices: {identity.publicKey});
      final (mine2, theirs2) = memoryChannels();
      legacyHost.attach(theirs2);
      final legacySession = await GatewaySession.connect(
        mine2,
        identity: identity,
        hostKey: legacyHost.keys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
      );
      expect(legacyHost.hello?.containsKey('caps'), isFalse);
      expect(legacySession.host.caps, isEmpty);
      expect(legacySession.host.supportsP2p, isFalse);
      expect(legacySession.host.iceServers, isEmpty);
      await legacySession.close();
    });
  });

  group('upgradeGatewayToP2p in-band signaling & handover', () {
    test('negotiates offer/answer/trickle ICE, opens dsh-gw, and authenticates P2P Noise IK session', () async {
      final identity = GatewayIdentity.generate();
      final hostKeys = X25519KeyPair.generate();
      final relayHost = GatewayPeer(
        keys: hostKeys,
        knownDevices: {identity.publicKey},
        caps: const ['p2p'],
        iceServers: const [RemoteIceServer(['stun:host.example.com:3478'])],
      );
      final p2pHost = GatewayPeer(keys: hostKeys, knownDevices: {identity.publicKey}, caps: const ['p2p']);

      final (mine, theirs) = memoryChannels();
      relayHost.attach(theirs);
      final relaySession = await GatewaySession.connect(
        mine,
        identity: identity,
        hostKey: hostKeys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        caps: const ['p2p'],
      );
      addTearDown(relaySession.close);

      final seenSignalMessages = <JsonMap>[];
      final seenIceServersPassedToConnector = <List<RemoteIceServer>>[];
      late _FakePeerConnection clientPeer;
      late _HostRtcChannel hostRtcChannel;
      final signalEnded = Completer<void>();

      // Listen on relayHost for incoming `p2p` stream frames and drive signaling.
      var p2pStreamId = 0;
      final signalLineBuf = StringBuffer();
      var answered = false;
      final hostSub = relayHost.frames.listen((frame) {
        if (frame.type == 0 && frame.json['service'] == 'p2p') {
          p2pStreamId = frame.stream;
          // Send a remote ICE candidate BEFORE the answer to verify client buffering!
          relayHost.send(
            1,
            p2pStreamId,
            utf8.encode(
              '${jsonEncode({
                'type': 'ice',
                'candidate': {'candidate': 'candidate:early-remote', 'sdpMid': '0', 'sdpMLineIndex': 0},
              })}\n',
            ),
          );
          return;
        }
        if (p2pStreamId != 0 && frame.stream == p2pStreamId && frame.type == 1) {
          signalLineBuf.write(utf8.decode(frame.content));
          final lines = signalLineBuf.toString().split('\n');
          signalLineBuf
            ..clear()
            ..write(lines.removeLast());
          for (final line in lines) {
            if (line.trim().isEmpty) continue;
            final msg = (jsonDecode(line) as Map).cast<String, Object?>();
            seenSignalMessages.add(msg);
            if (msg['type'] == 'offer' && !answered) {
              answered = true;
              // Send answer, then post-answer trickle ICE.
              relayHost.send(1, p2pStreamId, utf8.encode('${jsonEncode({'type': 'answer', 'sdp': 'v=0\r\ns=answer\r\n'})}\n'));
              relayHost.send(
                1,
                p2pStreamId,
                utf8.encode(
                  '${jsonEncode({
                    'type': 'ice',
                    'candidate': {'candidate': 'candidate:late-remote', 'sdpMid': '0', 'sdpMLineIndex': 0},
                  })}\n',
                ),
              );
            }
          }
        }
        if (p2pStreamId != 0 && frame.stream == p2pStreamId && frame.type == 2 && !signalEnded.isCompleted) {
          signalEnded.complete();
        }
      });
      addTearDown(hostSub.cancel);

      final relayIce = const [
        RemoteIceServer(['turn:turn.example.com:3478'], username: '123:sub', credential: 'tok'),
      ];

      final p2pSession = await upgradeGatewayToP2p(
        relaySession: relaySession,
        identity: identity,
        hostKey: hostKeys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        iceServers: relayIce,
        peerConnector: (servers, handlers) async {
          seenIceServersPassedToConnector.add(servers);
          hostRtcChannel = _HostRtcChannel((frame) => scheduleMicrotask(() => handlers.onMessage(frame)));
          p2pHost.attach(hostRtcChannel);
          clientPeer = _FakePeerConnection(
            handlers,
            onOffer: (label, peer) async {
              // Emit early local candidate BEFORE createOffer returns; must be buffered until after offer!
              handlers.onIceCandidate({'candidate': 'candidate:early-local', 'sdpMid': '0', 'sdpMLineIndex': 0});
              return 'v=0\r\ns=client-offer\r\n';
            },
            onSetAnswer: (sdp, peer) async {
              // Emit a post-offer local candidate, then open DataChannel once answer is applied.
              handlers.onIceCandidate({'candidate': 'candidate:post-local', 'sdpMid': '0', 'sdpMLineIndex': 0});
              scheduleMicrotask(handlers.onOpen);
            },
            onSend: (frame) async => hostRtcChannel.receiveFromClient(frame),
          );
          return clientPeer;
        },
      );

      expect(p2pSession, isNotNull);
      addTearDown(p2pSession!.close);
      await signalEnded.future.timeout(const Duration(seconds: 2));

      // DataChannel label must be `dsh-gw`.
      expect(clientPeer.channelLabel, gatewayDataChannelLabel);
      expect(gatewayDataChannelLabel, 'dsh-gw');

      // Merged ICE servers (relay + host) passed to both peerConnector and offer JSON.
      expect(seenIceServersPassedToConnector.single.map((s) => s.urls.single), [
        'turn:turn.example.com:3478',
        'stun:host.example.com:3478',
      ]);
      expect(seenSignalMessages.first['type'], 'offer');
      expect(seenSignalMessages.first['sdp'], 'v=0\r\ns=client-offer\r\n');
      expect((seenSignalMessages.first['iceServers'] as List), hasLength(2));

      // Early local ICE candidate arrived strictly AFTER offer.
      expect(seenSignalMessages[1], {
        'type': 'ice',
        'candidate': {'candidate': 'candidate:early-local', 'sdpMid': '0', 'sdpMLineIndex': 0},
      });

      // Both early (pre-answer) and late (post-answer) remote ICE candidates applied in order.
      expect(clientPeer.remoteAnswer, 'v=0\r\ns=answer\r\n');
      expect(clientPeer.receivedRemoteIce.map((c) => c['candidate']), [
        'candidate:early-remote',
        'candidate:late-remote',
      ]);

      // Authenticated P2P Noise IK session carries caps and large > 16 KiB RTCH-chunked streams!
      expect(p2pHost.hello?['caps'], ['p2p']);
      expect(p2pSession.initialPath, GatewayPath.p2p);

      final p2pStream = p2pSession.open('agents');
      final bigData = Uint8List.fromList(List<int>.generate(24 * 1024, (i) => i & 0xff));
      await p2pStream.write(bigData);
      final receivedByHost = BytesBuilder();
      while (receivedByHost.length < bigData.length) {
        receivedByHost.add((await p2pHost.next(1, stream: p2pStream.id)).content);
      }
      expect(receivedByHost.takeBytes(), bigData);

      // Host sends > 8 KiB response back over P2P DataChannel.
      final hostReply = Uint8List.fromList(List<int>.generate(14 * 1024, (i) => (255 - i) & 0xff));
      p2pHost.send(1, p2pStream.id, hostReply);
      expect(await p2pStream.data.first, hostReply);
    });

    test('falls back to defaultGatewayStunServers when relay and host advertise none', () async {
      final identity = GatewayIdentity.generate();
      final relayHost = GatewayPeer(knownDevices: {identity.publicKey}, caps: const ['p2p']);
      final (mine, theirs) = memoryChannels();
      relayHost.attach(theirs);
      final relaySession = await GatewaySession.connect(
        mine,
        identity: identity,
        hostKey: relayHost.keys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        caps: const ['p2p'],
      );
      addTearDown(relaySession.close);

      List<RemoteIceServer>? capturedServers;
      final result = await upgradeGatewayToP2p(
        relaySession: relaySession,
        identity: identity,
        hostKey: relayHost.keys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        timeout: const Duration(milliseconds: 120),
        peerConnector: (servers, handlers) async {
          capturedServers = servers;
          return _FakePeerConnection(handlers);
        },
      );

      expect(result, isNull);
      expect(capturedServers, isNotNull);
      expect(capturedServers!.expand((s) => s.urls).toList(), [
        'stun:stun.cloudflare.com:3478',
        'stun:stun.l.google.com:19302',
      ]);
      expect(relaySession.closed, isFalse);
    });

    test('returns null immediately for legacy host without p2p capability', () async {
      final identity = GatewayIdentity.generate();
      final legacyHost = GatewayPeer(knownDevices: {identity.publicKey});
      final (mine, theirs) = memoryChannels();
      legacyHost.attach(theirs);
      final relaySession = await GatewaySession.connect(
        mine,
        identity: identity,
        hostKey: legacyHost.keys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
      );
      addTearDown(relaySession.close);

      var connectorCalled = false;
      final result = await upgradeGatewayToP2p(
        relaySession: relaySession,
        identity: identity,
        hostKey: legacyHost.keys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        peerConnector: (_, _) async {
          connectorCalled = true;
          throw StateError('should not be called');
        },
      );
      expect(result, isNull);
      expect(connectorCalled, isFalse);
      expect(relaySession.closed, isFalse);
    });

    test('remote abort and timeout silently fall back without breaking active relay session', () async {
      final identity = GatewayIdentity.generate();
      final relayHost = GatewayPeer(knownDevices: {identity.publicKey}, caps: const ['p2p']);
      final (mine, theirs) = memoryChannels();
      relayHost.attach(theirs);
      final relaySession = await GatewaySession.connect(
        mine,
        identity: identity,
        hostKey: relayHost.keys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        caps: const ['p2p'],
      );
      addTearDown(relaySession.close);

      // Keep an active agents stream on relaySession to prove it survives P2P failures.
      final activeAgents = relaySession.open('agents');
      await relayHost.next(0, stream: activeAgents.id);

      // 1) Remote sends {"type":"abort","reason":"disabled"}.
      var peer1Closed = false;
      final abortSub = relayHost.frames.listen((frame) {
        if (frame.type == 0 && frame.json['service'] == 'p2p') {
          relayHost.send(1, frame.stream, utf8.encode('{"type":"abort","reason":"disabled"}\n'));
        }
      });
      final abortedResult = await upgradeGatewayToP2p(
        relaySession: relaySession,
        identity: identity,
        hostKey: relayHost.keys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        peerConnector: (servers, handlers) async => _FakePeerConnection(handlers, onClose: () => peer1Closed = true),
      );
      await abortSub.cancel();
      expect(abortedResult, isNull);
      expect(peer1Closed, isTrue);
      expect(relaySession.closed, isFalse);

      // 2) Host goes silent -> client times out, sends abort best-effort, closes peer.
      var peer2Closed = false;
      final seenOnTimeout = <JsonMap>[];
      int? timeoutStreamId;
      final timeoutSub = relayHost.frames.listen((frame) {
        if (frame.type == 0 && frame.json['service'] == 'p2p') {
          timeoutStreamId = frame.stream;
        } else if (timeoutStreamId != null && frame.stream == timeoutStreamId && frame.type == 1) {
          for (final line in utf8.decode(frame.content).split('\n')) {
            if (line.trim().isNotEmpty) seenOnTimeout.add((jsonDecode(line) as Map).cast<String, Object?>());
          }
        }
      });
      final timeoutResult = await upgradeGatewayToP2p(
        relaySession: relaySession,
        identity: identity,
        hostKey: relayHost.keys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        timeout: const Duration(milliseconds: 120),
        peerConnector: (servers, handlers) async => _FakePeerConnection(handlers, onClose: () => peer2Closed = true),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await timeoutSub.cancel();
      expect(timeoutResult, isNull);
      expect(peer2Closed, isTrue);
      expect(seenOnTimeout.any((m) => m['type'] == 'abort' && m['reason'] == 'timeout'), isTrue);
      expect(relaySession.closed, isFalse);

      // Active relay stream still works cleanly after both failed P2P attempts!
      await activeAgents.write(utf8.encode('still-alive'));
      expect(utf8.decode((await relayHost.next(1, stream: activeAgents.id)).content), 'still-alive');
    });

    test('caps local and remote ICE candidates at 64', () async {
      final identity = GatewayIdentity.generate();
      final relayHost = GatewayPeer(knownDevices: {identity.publicKey}, caps: const ['p2p']);
      final (mine, theirs) = memoryChannels();
      relayHost.attach(theirs);
      final relaySession = await GatewaySession.connect(
        mine,
        identity: identity,
        hostKey: relayHost.keys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        caps: const ['p2p'],
      );
      addTearDown(relaySession.close);

      var localIceSent = 0;
      late _FakePeerConnection peer;
      final sub = relayHost.frames.listen((frame) {
        if (frame.type == 0 && frame.json['service'] == 'p2p') {
          final id = frame.stream;
          relayHost.send(1, id, utf8.encode('{"type":"answer","sdp":"v=0"}\n'));
          final buf = StringBuffer();
          for (var i = 0; i < 80; i++) {
            buf.writeln(jsonEncode({'type': 'ice', 'candidate': {'candidate': 'c-$i', 'sdpMid': '0', 'sdpMLineIndex': 0}}));
          }
          relayHost.send(1, id, utf8.encode(buf.toString()));
        } else if (frame.type == 1) {
          for (final line in utf8.decode(frame.content).split('\n')) {
            if (line.trim().isEmpty) continue;
            final map = asMap(tryDecodeJson(line));
            if (map?['type'] == 'ice') localIceSent++;
          }
        }
      });
      addTearDown(sub.cancel);

      final result = await upgradeGatewayToP2p(
        relaySession: relaySession,
        identity: identity,
        hostKey: relayHost.keys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        timeout: const Duration(milliseconds: 250),
        peerConnector: (servers, handlers) async {
          peer = _FakePeerConnection(
            handlers,
            onOffer: (label, p) async {
              for (var i = 0; i < 80; i++) {
                handlers.onIceCandidate({'candidate': 'local-$i', 'sdpMid': '0', 'sdpMLineIndex': 0});
              }
              return 'v=0';
            },
          );
          return peer;
        },
      );

      expect(result, isNull);
      expect(localIceSent, 64);
      expect(peer.receivedRemoteIce.length, 64);
    });

    test('succeeds when host cleanly ends p2p signal after answer before local onOpen fires', () async {
      final identity = GatewayIdentity.generate();
      final hostKeys = X25519KeyPair.generate();
      final relayHost = GatewayPeer(keys: hostKeys, knownDevices: {identity.publicKey}, caps: const ['p2p']);
      final p2pHost = GatewayPeer(keys: hostKeys, knownDevices: {identity.publicKey}, caps: const ['p2p']);

      final (mine, theirs) = memoryChannels();
      relayHost.attach(theirs);
      final relaySession = await GatewaySession.connect(
        mine,
        identity: identity,
        hostKey: hostKeys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        caps: const ['p2p'],
      );
      addTearDown(relaySession.close);

      // 1) Host answers and immediately sends clean END (type 2) because Host's `dsh-gw`
      // opened first; client's `onOpen` arrives 80ms later.
      final sub = relayHost.frames.listen((frame) {
        if (frame.type == 1 && utf8.decode(frame.content).contains('"offer"')) {
          relayHost.send(1, frame.stream, utf8.encode('{"type":"answer","sdp":"v=0\\r\\ns=ans\\r\\n"}\n'));
          relayHost.send(2, frame.stream); // clean END right after answer
        }
      });

      late _HostRtcChannel hostRtcChannel;
      final p2pSession = await upgradeGatewayToP2p(
        relaySession: relaySession,
        identity: identity,
        hostKey: hostKeys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        peerConnector: (servers, handlers) async {
          hostRtcChannel = _HostRtcChannel((frame) => scheduleMicrotask(() => handlers.onMessage(frame)));
          p2pHost.attach(hostRtcChannel);
          return _FakePeerConnection(
            handlers,
            onSetAnswer: (_, _) async {
              // Simulate local onOpen lagging 80ms behind host's clean signaling END.
              unawaited(Future<void>.delayed(const Duration(milliseconds: 80), handlers.onOpen));
            },
            onSend: (frame) async => hostRtcChannel.receiveFromClient(frame),
          );
        },
      );
      await sub.cancel();

      expect(p2pSession, isNotNull);
      addTearDown(p2pSession!.close);
      expect(p2pSession.initialPath, GatewayPath.p2p);

      final stream = p2pSession.open('agents');
      await stream.write(utf8.encode('after-host-end'));
      expect(utf8.decode((await p2pHost.next(1, stream: stream.id)).content), 'after-host-end');

      // 2) Clean END *before* any answer must still abort immediately.
      final earlyEndSub = relayHost.frames.listen((frame) {
        if (frame.type == 0 && frame.json['service'] == 'p2p') {
          relayHost.send(2, frame.stream);
        }
      });
      final earlyEndWatch = Stopwatch()..start();
      final earlyEndResult = await upgradeGatewayToP2p(
        relaySession: relaySession,
        identity: identity,
        hostKey: hostKeys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        timeout: const Duration(seconds: 5),
        peerConnector: (servers, handlers) async => _FakePeerConnection(handlers),
      );
      await earlyEndSub.cancel();
      expect(earlyEndResult, isNull);
      expect(earlyEndWatch.elapsed, lessThan(const Duration(seconds: 2)));

      // 3) Stream RESET (type 3 -> onError) after answer before onOpen must still abort immediately.
      final resetSub = relayHost.frames.listen((frame) {
        if (frame.type == 1 && utf8.decode(frame.content).contains('"offer"')) {
          relayHost.send(1, frame.stream, utf8.encode('{"type":"answer","sdp":"v=0"}\n'));
          relayHost.send(3, frame.stream, utf8.encode('aborted'));
        }
      });
      final resetWatch = Stopwatch()..start();
      final resetResult = await upgradeGatewayToP2p(
        relaySession: relaySession,
        identity: identity,
        hostKey: hostKeys.publicKeyBase64Url,
        name: 'Phone',
        platform: 'android',
        timeout: const Duration(seconds: 5),
        peerConnector: (servers, handlers) async => _FakePeerConnection(handlers),
      );
      await resetSub.cancel();
      expect(resetResult, isNull);
      expect(resetWatch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  group('GatewayDialer P2P wiring', () {
    test('propagates relay ready iceServers into tryUpgradeToP2p and skips LAN sessions', () async {
      final relay = await _IceLoopbackRelay.start();
      addTearDown(relay.close);

      final identity = GatewayIdentity.generate();
      final hostKeys = X25519KeyPair.generate();
      final relayHost = GatewayPeer(keys: hostKeys, knownDevices: {identity.publicKey}, caps: const ['p2p']);
      relay
        ..peer = relayHost
        ..readyIceServers = [
          {
            'urls': ['turn:relay-turn.example.com:3478'],
            'username': 'u1',
            'credential': 'c1',
          },
        ];

      List<RemoteIceServer>? seenIceServers;
      final dialer = GatewayDialer(
        identity: identity,
        name: 'Phone',
        platform: 'android',
        peerConnector: (servers, handlers) async {
          seenIceServers = servers;
          return _FakePeerConnection(handlers);
        },
        connector: (host, port, timeout) async {
          final (mine, theirs) = memoryChannels();
          GatewayPeer(keys: hostKeys, knownDevices: {identity.publicKey}, caps: const ['p2p']).attach(theirs);
          return mine;
        },
      );

      // 1) Relay dial attaches relayIceServers and advertises caps: ['p2p'].
      final outcome = await dialer.dialWithInfo(
        GatewayTarget(key: hostKeys.publicKeyBase64Url, relay: relay.url),
      );
      addTearDown(outcome.session.close);
      expect(outcome.path, GatewayPath.relay);
      expect(relayHost.hello?['caps'], ['p2p']);
      expect(outcome.relayIceServers.single.urls, ['turn:relay-turn.example.com:3478']);
      expect(outcome.session.relayIceServers.single.username, 'u1');

      await dialer.tryUpgradeToP2p(
        outcome.session,
        hostKey: hostKeys.publicKeyBase64Url,
        timeout: const Duration(milliseconds: 100),
      );
      expect(seenIceServers?.single.urls, ['turn:relay-turn.example.com:3478']);

      // 2) LAN dial returns null from tryUpgradeToP2p without calling peerConnector.
      seenIceServers = null;
      final lanOutcome = await dialer.dialWithInfo(
        GatewayTarget(key: hostKeys.publicKeyBase64Url, addresses: const ['127.0.0.1:47116']),
      );
      addTearDown(lanOutcome.session.close);
      expect(lanOutcome.path, GatewayPath.lan);
      expect(
        await dialer.tryUpgradeToP2p(lanOutcome.session, hostKey: hostKeys.publicKeyBase64Url),
        isNull,
      );
      expect(seenIceServers, isNull);
    });
  });
}
