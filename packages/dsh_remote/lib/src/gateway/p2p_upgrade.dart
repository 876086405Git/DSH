// Encrypted in-band WebRTC P2P upgrade (`relay → p2p`) for `dsh-go-gateway/1`:
// negotiates offer/answer/trickle-ICE over a `p2p` stream inside an active relay
// [GatewaySession], wraps the resulting ordered `dsh-gw` DataChannel with `RTCH`
// 8 KiB chunking, and runs a full Noise IK [GatewaySession.connect] over it.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart' show GatewayPath;

import '../transport/peer_connection.dart';
import '../transport/rtc_chunking.dart';
import '../util/bytes.dart';
import 'channel.dart';
import 'session.dart';

/// Ordered binary DataChannel label used by `dsh-go-gateway/1` over WebRTC.
const String gatewayDataChannelLabel = 'dsh-gw';

/// Fallback STUN servers used when neither the relay nor the host advertises ICE servers.
const List<RemoteIceServer> defaultGatewayStunServers = [
  RemoteIceServer(['stun:stun.cloudflare.com:3478']),
  RemoteIceServer(['stun:stun.l.google.com:19302']),
];

const int _maxSignalLineBytes = 128 * 1024;
const int _maxIceCandidates = 64;

/// Reliable byte stream backed by an open [RemotePeerConnection] DataChannel (`dsh-gw`),
/// applying `RTCH` 8 KiB chunking in both directions.
class WebRtcGatewayChannel implements GatewayByteChannel {
  WebRtcGatewayChannel(this._peer, {Iterable<Uint8List> bufferedMessages = const []}) {
    for (final message in bufferedMessages) {
      onMessage(message);
    }
  }

  final RemotePeerConnection _peer;
  final RtcChunkCodec _outgoing = RtcChunkCodec();
  final RtcChunkCodec _incoming = RtcChunkCodec();
  final StreamController<Uint8List> _controller = StreamController<Uint8List>();
  Future<void> _writeTail = Future<void>.value();
  Future<void>? _closingPeer;
  bool _closing = false;
  bool _closed = false;

  @override
  Stream<Uint8List> get input => _controller.stream;

  /// Feeds one binary DataChannel message from [RemotePeerHandlers.onMessage].
  void onMessage(Uint8List data) {
    if (_closed) return;
    final Uint8List? assembled;
    try {
      assembled = _incoming.decode(data);
    } on RtcChunkError catch (error) {
      _fail(error);
      return;
    }
    if (assembled != null && !_controller.isClosed) {
      _controller.add(assembled);
    }
  }

  /// Notifies the channel that the underlying peer or DataChannel closed.
  void onClosed([String reason = '']) {
    if (_closed) return;
    _closed = true;
    _closing = true;
    _incoming.reset();
    _outgoing.reset();
    if (!_controller.isClosed) unawaited(_controller.close());
  }

  @override
  void write(List<int> bytes) {
    if (_closed || _closing || bytes.isEmpty) return;
    final payload = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    final List<Uint8List> frames;
    try {
      frames = _outgoing.encode(payload);
    } on RtcChunkError catch (error) {
      _fail(error);
      return;
    }
    // Enqueue all chunks of one message sequentially onto the same tail so concurrent
    // writes never interleave RTCH fragments on the ordered DataChannel.
    for (final frame in frames) {
      _writeTail = _writeTail.then((_) async {
        if (_closed) return;
        try {
          await _peer.send(frame);
        } on Object catch (error) {
          _fail(error);
        }
      });
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closing = true;
    try {
      await _writeTail.timeout(const Duration(seconds: 2));
    } on Object {
      // Best-effort drain when the DataChannel has already stalled or closed.
    }
    if (_closed) {
      await (_closingPeer ?? Future<void>.value());
      return;
    }
    _closed = true;
    _incoming.reset();
    _outgoing.reset();
    if (!_controller.isClosed) unawaited(_controller.close());
    await _closePeer();
  }

  @override
  void destroy() {
    if (_closed) return;
    _closed = true;
    _closing = true;
    _incoming.reset();
    _outgoing.reset();
    if (!_controller.isClosed) unawaited(_controller.close());
    unawaited(_closePeer());
  }

  void _fail(Object error) {
    if (_closed) return;
    _closed = true;
    _closing = true;
    _incoming.reset();
    _outgoing.reset();
    if (!_controller.isClosed) {
      _controller.addError(error);
      unawaited(_controller.close());
    }
    unawaited(_closePeer());
  }

  Future<void> _closePeer() => _closingPeer ??= _peer.close().catchError((Object _) {});
}

List<RemoteIceServer> _mergeIceServers(List<RemoteIceServer> primary, List<RemoteIceServer> secondary) {
  final merged = <RemoteIceServer>[];
  final seen = <String>{};
  void addAll(List<RemoteIceServer> list) {
    for (final server in list) {
      final urls = [
        for (final raw in server.urls)
          if (raw.trim().isNotEmpty) raw.trim(),
      ];
      if (urls.isEmpty) continue;
      final key = '${urls.join('\u0000')}\u0001${server.username ?? ''}\u0001${server.credential ?? ''}';
      if (seen.add(key)) {
        merged.add(
          RemoteIceServer(List<String>.unmodifiable(urls), username: server.username, credential: server.credential),
        );
      }
    }
  }

  addAll(primary);
  addAll(secondary);
  return merged.isEmpty ? defaultGatewayStunServers : List<RemoteIceServer>.unmodifiable(merged);
}

/// Attempts an encrypted in-band WebRTC P2P upgrade over an active [relaySession].
///
/// Opens a `p2p` stream on [relaySession], exchanges newline-delimited JSON signaling
/// (`offer` / `answer` / trickle `ice`), wraps the opened `dsh-gw` DataChannel in a
/// [WebRtcGatewayChannel], and completes a fresh Noise IK [GatewaySession.connect].
///
/// Returns `null` on any guard miss, negotiation error, remote abort, or timeout — never
/// throws and never closes or disturbs [relaySession].
Future<GatewaySession?> upgradeGatewayToP2p({
  required GatewaySession relaySession,
  required GatewayIdentity identity,
  required String hostKey,
  required String name,
  required String platform,
  required RemotePeerConnector peerConnector,
  List<RemoteIceServer> iceServers = const [],
  GatewayTimings timings = const GatewayTimings(),
  Duration timeout = const Duration(seconds: 15),
}) async {
  if (relaySession.closed || !relaySession.host.supportsP2p) return null;

  final servers = _mergeIceServers(iceServers, relaySession.host.iceServers);
  final GatewayStream signal;
  try {
    signal = relaySession.open('p2p');
  } on Object {
    return null;
  }

  final deadline = Stopwatch()..start();
  Duration remaining() {
    final left = timeout - deadline.elapsed;
    return left > Duration.zero ? left : Duration.zero;
  }

  final opened = Completer<void>();
  opened.future.ignore();

  RemotePeerConnection? peer;
  WebRtcGatewayChannel? activeChannel;
  String? closedAfterOpenReason;
  var settled = false;
  var aborted = false;
  var remoteAborted = false;
  var offerSent = false;
  var answered = false;
  var answering = false;
  var localIceCount = 0;
  var remoteIceCount = 0;
  final earlyLocalIce = <JsonMap>[];
  final bufferedRemoteIce = <JsonMap>[];
  final bufferedMessages = <Uint8List>[];
  Future<void> signalWriteTail = Future<void>.value();

  void sendSignal(JsonMap message) {
    if (aborted || relaySession.closed) return;
    final bytes = utf8.encode('${jsonEncode(message)}\n');
    signalWriteTail = signalWriteTail.then((_) async {
      if (aborted || relaySession.closed) return;
      try {
        await signal.write(bytes);
      } on Object {
        // Signaling failure surfaces through signal.data ending or timeout.
      }
    });
  }

  void failOpening(Object error) {
    if (!opened.isCompleted) opened.completeError(error);
  }

  Future<void> applyAnswer(RemotePeerConnection targetPeer, String sdp) async {
    try {
      await targetPeer.setAnswer(sdp);
    } on Object catch (error) {
      if (!settled) failOpening(StateError('invalid-answer: $error'));
      return;
    }
    if (settled) return;
    answered = true;
    final pending = [...bufferedRemoteIce];
    bufferedRemoteIce.clear();
    for (final candidate in pending) {
      if (settled) return;
      await targetPeer.addIceCandidate(candidate).catchError((Object _) {});
    }
  }

  void handleSignalLine(Uint8List lineBytes) {
    if (settled) return;
    var end = lineBytes.length;
    if (end > 0 && lineBytes[end - 1] == 0x0d) end--;
    if (end == 0) return;
    final String text;
    try {
      text = utf8.decode(Uint8List.sublistView(lineBytes, 0, end));
    } on FormatException {
      failOpening(StateError('invalid-utf8'));
      return;
    }
    final frame = asMap(tryDecodeJson(text));
    if (frame == null) {
      failOpening(StateError('invalid-json'));
      return;
    }
    switch (asString(frame['type'])) {
      case 'answer':
        if (answered || answering) return;
        final sdp = asString(frame['sdp']);
        final currentPeer = peer;
        if (sdp == null || sdp.isEmpty || currentPeer == null) {
          failOpening(StateError('invalid-answer'));
          return;
        }
        answering = true;
        unawaited(applyAnswer(currentPeer, sdp));
      case 'ice':
        if (remoteIceCount >= _maxIceCandidates) return;
        final candidate = asMap(frame['candidate']);
        if (candidate == null || candidate['candidate'] is! String) return;
        remoteIceCount++;
        final currentPeer = peer;
        if (answered && currentPeer != null) {
          unawaited(currentPeer.addIceCandidate(candidate).catchError((Object _) {}));
        } else {
          bufferedRemoteIce.add(candidate);
        }
      case 'abort':
        remoteAborted = true;
        final reason = asString(frame['reason']) ?? 'remote-abort';
        failOpening(StateError('remote-abort:$reason'));
      default:
        break;
    }
  }

  final lineBuffer = BytesBuilder(copy: false);
  var lineBytes = 0;

  void onSignalChunk(Uint8List chunk) {
    if (settled) return;
    var start = 0;
    for (var i = 0; i < chunk.length; i++) {
      if (chunk[i] == 0x0a) {
        final segmentLen = i - start;
        if (lineBytes + segmentLen > _maxSignalLineBytes) {
          failOpening(StateError('line-too-long'));
          return;
        }
        if (segmentLen > 0) lineBuffer.add(Uint8List.sublistView(chunk, start, i));
        final line = lineBuffer.takeBytes();
        lineBytes = 0;
        handleSignalLine(line);
        if (settled || opened.isCompleted && activeChannel == null && closedAfterOpenReason != null) return;
        start = i + 1;
      }
    }
    if (start < chunk.length) {
      final tailLen = chunk.length - start;
      if (lineBytes + tailLen > _maxSignalLineBytes) {
        failOpening(StateError('line-too-long'));
        return;
      }
      lineBuffer.add(Uint8List.sublistView(chunk, start));
      lineBytes += tailLen;
    }
  }

  signal.data.listen(
    onSignalChunk,
    onDone: () {
      // Once the host has sent an answer, it may cleanly END the signaling stream as soon as
      // its side of `dsh-gw` opens — a few ms before local `onOpen` fires. Let ICE/DTLS finish
      // under `peer.onClosed` and the overall timeout; still fail on EOF before any answer.
      if (!opened.isCompleted && !answered && !answering) {
        failOpening(StateError('signal-closed'));
      }
    },
    onError: (Object error) {
      if (!opened.isCompleted) failOpening(StateError('signal-error: $error'));
    },
    cancelOnError: true,
  );

  final handlers = RemotePeerHandlers(
    onIceCandidate: (candidate) {
      if (settled || localIceCount >= _maxIceCandidates) return;
      localIceCount++;
      if (!offerSent) {
        earlyLocalIce.add(candidate);
      } else {
        sendSignal({'type': 'ice', 'candidate': candidate});
      }
    },
    onOpen: () {
      if (settled) return;
      if (!opened.isCompleted) opened.complete();
    },
    onMessage: (data) {
      if (activeChannel case final channel?) {
        channel.onMessage(data);
      } else if (!settled) {
        bufferedMessages.add(data);
      }
    },
    onClosed: (reason) {
      if (activeChannel case final channel?) {
        channel.onClosed(reason);
      } else if (!opened.isCompleted) {
        failOpening(StateError('peer-closed: $reason'));
      } else {
        closedAfterOpenReason ??= reason;
      }
    },
  );

  try {
    final remConnect = remaining();
    if (remConnect <= Duration.zero) throw TimeoutException('p2p timeout');

    // Close a peer that finishes initializing after we already timed out or aborted.
    final creating = peerConnector(servers, handlers).then((created) {
      if (aborted) unawaited(created.close().catchError((Object _) {}));
      return created;
    });
    creating.ignore();
    peer = await creating.timeout(remConnect);

    final remOffer = remaining();
    if (remOffer <= Duration.zero) throw TimeoutException('p2p timeout');
    final offerSdp = await peer.createOffer(gatewayDataChannelLabel).timeout(remOffer);

    offerSent = true;
    sendSignal({
      'type': 'offer',
      'sdp': offerSdp,
      if (servers.isNotEmpty) 'iceServers': [for (final server in servers) server.toJson()],
    });
    final early = [...earlyLocalIce];
    earlyLocalIce.clear();
    for (final candidate in early) {
      sendSignal({'type': 'ice', 'candidate': candidate});
    }

    final remOpen = remaining();
    if (remOpen <= Duration.zero) throw TimeoutException('p2p timeout');
    await opened.future.timeout(remOpen);

    if (closedAfterOpenReason != null) {
      throw StateError('peer closed after open: $closedAfterOpenReason');
    }

    final rtcChannel = WebRtcGatewayChannel(peer, bufferedMessages: bufferedMessages);
    bufferedMessages.clear();
    activeChannel = rtcChannel;

    final remHandshake = remaining();
    if (remHandshake <= Duration.zero) throw TimeoutException('p2p handshake timeout');
    final handshakeBudget = timings.handshake < remHandshake ? timings.handshake : remHandshake;
    final p2pTimings = GatewayTimings(
      handshake: handshakeBudget,
      pingAfter: timings.pingAfter,
      deadAfter: timings.deadAfter,
    );

    final p2pSession = await GatewaySession.connect(
      rtcChannel,
      identity: identity,
      hostKey: hostKey,
      name: name,
      platform: platform,
      caps: const ['p2p'],
      timings: p2pTimings,
    ).timeout(remHandshake);

    attachGatewaySessionMetadata(p2pSession, initialPath: GatewayPath.p2p);
    settled = true;
    // End the signaling stream synchronously without awaiting so GatewayRoad can swap
    // sessions before any host-side relay replacement close arrives.
    try {
      signal.end();
    } on Object {
      // Relay session may already have been closed by host adoption.
    }
    return p2pSession;
  } on Object catch (error) {
    final reason = error is TimeoutException ? 'timeout' : 'failed';
    settled = true;
    aborted = true;
    final channel = activeChannel;
    activeChannel = null;
    if (channel != null) {
      channel.destroy();
    } else {
      unawaited(peer?.close().catchError((Object _) {}));
    }
    if (!remoteAborted && !relaySession.closed) {
      try {
        final abortBytes = utf8.encode('${jsonEncode({'type': 'abort', 'reason': reason})}\n');
        await signalWriteTail.timeout(const Duration(milliseconds: 50)).catchError((Object _) {});
        await signal.write(abortBytes).timeout(const Duration(milliseconds: 50)).catchError((Object _) {});
        signal.end();
      } on Object {
        try {
          signal.reset(reason);
        } on Object {
          // Best-effort cleanup; never disturb the active relay session.
        }
      }
    } else if (!relaySession.closed) {
      try {
        signal.end();
      } on Object {
        // Already closed or reset.
      }
    }
    return null;
  }
}
