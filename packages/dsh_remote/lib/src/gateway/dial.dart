// Reaching a computer: its addresses in turn, a search of the local network when they
// are stale, and a zero-knowledge relay fallback when configured (docs/design/desktop.md).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart' show GatewayPath;

import '../transport/peer_connection.dart';
import '../util/bytes.dart';
import 'channel.dart';
import 'p2p_upgrade.dart';
import 'pair_link.dart';
import 'relay_channel.dart';
import 'session.dart';

/// Opens the byte stream to one address; tests give it a stand-in.
typedef GatewayConnector = Future<GatewayByteChannel> Function(String host, int port, Duration timeout);

/// Looks for a computer by its key on the local network and gives the addresses that answered.
typedef GatewayFinder = Future<List<String>> Function(String publicKey);

const gatewayDiscoveryPort = 47115;

const _hostDefinitive = {'unknown', 'expired', 'version'};
const _relayPriority = {'relay-auth', 'busy'};

typedef _DialWin = ({GatewaySession session, GatewayPath path, String? address});

/// What a computer is: who it is, where it was last seen, and its optional relay.
class GatewayTarget {
  const GatewayTarget({required this.key, this.addresses = const [], this.relay, this.relayToken});

  final String key;
  final List<String> addresses;
  final String? relay;
  final String? relayToken;
}

/// Detailed result of [GatewayDialer.dialWithInfo], including the winning path and any
/// ICE servers returned by the relay `ready` frame.
class GatewayDialOutcome {
  const GatewayDialOutcome({
    required this.session,
    required this.path,
    this.address,
    this.relayIceServers = const [],
  });

  final GatewaySession session;
  final GatewayPath path;
  final String? address;
  final List<RemoteIceServer> relayIceServers;
}

class GatewayDialer {
  GatewayDialer({
    required this.identity,
    required this.name,
    required this.platform,
    GatewayConnector? connector,
    GatewayFinder? finder,
    GatewayRelayConnector? relayConnector,
    this.peerConnector,
    this.defaultIceServers,
    this.connectTimeout = const Duration(seconds: 3),
    this.relayTimeout = const Duration(seconds: 10),
    this.lanHeadStart = const Duration(milliseconds: 800),
    this.timings = const GatewayTimings(),
  }) : _connector = connector ?? ((host, port, timeout) => SocketGatewayChannel.connect(host, port, timeout: timeout)),
       _finder = finder ?? findOnLocalNetwork,
       _relayConnector = relayConnector ?? connectRelayGatewayChannel;

  final GatewayIdentity identity;
  final String name;
  final String platform;
  final RemotePeerConnector? peerConnector;
  final List<RemoteIceServer> Function()? defaultIceServers;
  final Duration connectTimeout;
  final Duration relayTimeout;
  final Duration lanHeadStart;
  final GatewayTimings timings;
  final GatewayConnector _connector;
  final GatewayFinder _finder;
  final GatewayRelayConnector _relayConnector;

  List<String> get _caps => peerConnector != null ? const ['p2p'] : const [];

  /// A session with [target]. An answer from the computer itself (unknown, expired, a
  /// different key) ends it; an unreachable address goes on to the next. [onAddress] is told
  /// the LAN address that worked; [onPath] is told whether LAN or Relay won.
  Future<GatewaySession> dial(
    GatewayTarget target, {
    String? pair,
    void Function(String address)? onAddress,
    void Function(GatewayPath path)? onPath,
  }) async {
    final relay = target.relay?.trim();
    final hasRelay = relay != null && relay.isNotEmpty;

    if (!hasRelay) {
      final win = await _dialLan(target, pair: pair, isCancelled: () => false);
      if (win == null) throw const GatewayException('unreachable', 'no address answered');
      attachGatewaySessionMetadata(win.session, initialPath: GatewayPath.lan);
      if (win.address != null) onAddress?.call(win.address!);
      onPath?.call(GatewayPath.lan);
      return win.session;
    }

    if (target.addresses.isEmpty) {
      final session = await _dialRelayOnly(target, relay, pair: pair);
      attachGatewaySessionMetadata(session, initialPath: GatewayPath.relay);
      onPath?.call(GatewayPath.relay);
      return session;
    }

    // One-time pairing secret: never race LAN and Relay simultaneously or one path
    // could consume the secret and break the other. Try LAN sequentially first.
    if (pair != null) {
      try {
        final win = await _dialLan(target, pair: pair, isCancelled: () => false);
        if (win != null) {
          attachGatewaySessionMetadata(win.session, initialPath: GatewayPath.lan);
          if (win.address != null) onAddress?.call(win.address!);
          onPath?.call(GatewayPath.lan);
          return win.session;
        }
      } on GatewayException catch (error) {
        if (_hostDefinitive.contains(error.code)) rethrow;
      } on Object {
        // Fall through to relay when LAN addresses are unreachable.
      }
      final session = await _dialRelayOnly(target, relay, pair: pair);
      attachGatewaySessionMetadata(session, initialPath: GatewayPath.relay);
      onPath?.call(GatewayPath.relay);
      return session;
    }

    final win = await _dialLanThenRaceRelay(target, relay);
    attachGatewaySessionMetadata(win.session, initialPath: win.path);
    if (win.address != null) onAddress?.call(win.address!);
    onPath?.call(win.path);
    return win.session;
  }

  /// Same as [dial], returning the winning [GatewayPath], address, and relay ICE servers together.
  Future<GatewayDialOutcome> dialWithInfo(GatewayTarget target, {String? pair}) async {
    String? address;
    GatewayPath? path;
    final session = await dial(
      target,
      pair: pair,
      onAddress: (value) => address = value,
      onPath: (value) => path = value,
    );
    return GatewayDialOutcome(
      session: session,
      path: path ?? session.initialPath ?? GatewayPath.lan,
      address: address,
      relayIceServers: session.relayIceServers,
    );
  }

  /// Attempts an in-band WebRTC P2P upgrade for an active relay [relaySession].
  /// Returns `null` when [peerConnector] is unset, the host does not advertise `p2p`,
  /// [relaySession] is not on the relay path, or negotiation fails/times out.
  Future<GatewaySession?> tryUpgradeToP2p(
    GatewaySession relaySession, {
    required String hostKey,
    List<RemoteIceServer> iceServers = const [],
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final connector = peerConnector;
    if (connector == null) return null;
    if (relaySession.closed || !relaySession.host.supportsP2p) return null;
    final initialPath = relaySession.initialPath;
    if (initialPath != null && initialPath != GatewayPath.relay) return null;
    final combined = <RemoteIceServer>[
      ...iceServers,
      ...relaySession.relayIceServers,
      ...?defaultIceServers?.call(),
    ];
    return upgradeGatewayToP2p(
      relaySession: relaySession,
      identity: identity,
      hostKey: hostKey,
      name: name,
      platform: platform,
      peerConnector: connector,
      iceServers: combined,
      timings: timings,
      timeout: timeout,
    );
  }

  Future<_DialWin?> _dialLan(
    GatewayTarget target, {
    required String? pair,
    required bool Function() isCancelled,
    void Function(GatewayByteChannel channel)? onChannelOpen,
    void Function(GatewayByteChannel channel)? onChannelSettled,
    bool Function(GatewayByteChannel channel)? canCommit,
  }) async {
    final tried = <String>{};
    Object? last;

    Future<_DialWin?> through(String address) async {
      if (isCancelled() || !tried.add(address)) return null;
      final parsed = parseGatewayAddress(address);
      if (parsed == null) return null;
      GatewayByteChannel? channel;
      var committed = false;
      try {
        channel = await _connector(parsed.host, parsed.port, connectTimeout);
        if (isCancelled()) {
          channel.destroy();
          return null;
        }
        final openChannel = channel;
        onChannelOpen?.call(openChannel);
        final session = await GatewaySession.connect(
          openChannel,
          identity: identity,
          hostKey: target.key,
          name: name,
          platform: platform,
          pair: pair,
          caps: _caps,
          timings: timings,
          canCommit: canCommit == null
              ? null
              : () {
                  committed = canCommit(openChannel);
                  return committed;
                },
        );
        if (canCommit == null && isCancelled()) {
          unawaited(session.close());
          return null;
        }
        return (session: session, path: GatewayPath.lan, address: address);
      } on GatewayException catch (error) {
        if (committed) rethrow;
        if (error.code == 'cancelled') return null;
        // Another process on that address, or one that does not know us any more: not a
        // matter of the road.
        if (_hostDefinitive.contains(error.code)) rethrow;
        last = error;
      } on Object catch (error) {
        if (committed) rethrow;
        last = error;
      } finally {
        if (channel != null) onChannelSettled?.call(channel);
      }
      return null;
    }

    for (final address in target.addresses) {
      if (isCancelled()) return null;
      if (await through(address) case final win?) return win;
    }
    // A secret is for one use: do not spend the rest of it on guesses.
    if (pair == null && !isCancelled()) {
      for (final address in await _finder(target.key).catchError((Object _) => const <String>[])) {
        if (isCancelled()) return null;
        if (await through(address) case final win?) return win;
      }
    }
    if (isCancelled()) return null;
    throw GatewayException('unreachable', '$last');
  }

  Future<GatewaySession?> _dialRelay(
    GatewayTarget target,
    String relayUrl, {
    required String? pair,
    required bool Function() isCancelled,
    void Function(GatewayByteChannel channel)? onChannelOpen,
    void Function(GatewayByteChannel channel)? onChannelSettled,
    bool Function(GatewayByteChannel channel)? canCommit,
  }) async {
    if (isCancelled()) return null;
    final channel = await _relayConnector(relayUrl, target.key, auth: target.relayToken, timeout: relayTimeout);
    if (isCancelled()) {
      channel.destroy();
      return null;
    }
    onChannelOpen?.call(channel);
    var committed = false;
    try {
      final session = await GatewaySession.connect(
        channel,
        identity: identity,
        hostKey: target.key,
        name: name,
        platform: platform,
        pair: pair,
        caps: _caps,
        timings: timings,
        canCommit: canCommit == null
            ? null
            : () {
                committed = canCommit(channel);
                return committed;
              },
      );
      if (canCommit == null && isCancelled()) {
        unawaited(session.close());
        return null;
      }
      if (channel is RelayGatewayChannel && channel.iceServers.isNotEmpty) {
        attachGatewaySessionMetadata(session, relayIceServers: channel.iceServers);
      }
      return session;
    } on GatewayException catch (error) {
      if (!committed && error.code == 'cancelled') return null;
      rethrow;
    } finally {
      onChannelSettled?.call(channel);
    }
  }

  Future<GatewaySession> _dialRelayOnly(GatewayTarget target, String relayUrl, {required String? pair}) async {
    try {
      final session = await _dialRelay(target, relayUrl, pair: pair, isCancelled: () => false);
      if (session != null) return session;
      throw const GatewayException('unreachable', 'relay did not answer');
    } on GatewayException catch (error) {
      if (_hostDefinitive.contains(error.code) || _relayPriority.contains(error.code)) rethrow;
      throw GatewayException('unreachable', error.message.isEmpty ? error.code : error.message);
    } on Object catch (error) {
      throw GatewayException('unreachable', '$error');
    }
  }

  Future<_DialWin> _dialLanThenRaceRelay(GatewayTarget target, String relayUrl) {
    final winner = Completer<_DialWin>();
    final inFlightChannels = <GatewayByteChannel>{};
    GatewayByteChannel? committedChannel;
    var aborted = false;
    var lanDone = false;
    var relayStarted = false;
    var relayDone = false;
    GatewayException? relayError;
    Object? lastError;
    Timer? headStartTimer;

    bool isCancelled() => aborted || committedChannel != null;

    void destroyOtherChannels([GatewayByteChannel? keep]) {
      for (final channel in [...inFlightChannels]) {
        if (!identical(channel, keep)) channel.destroy();
      }
      inFlightChannels.removeWhere((channel) => !identical(channel, keep));
    }

    // Atomically claims victory before GatewaySession sends its activating PING, so at most
    // one racing path can ever trigger host-side #adopt / replacement.
    bool tryCommit(GatewayByteChannel channel) {
      if (isCancelled()) return false;
      committedChannel = channel;
      headStartTimer?.cancel();
      destroyOtherChannels(channel);
      return true;
    }

    void finishIfAllDone() {
      if (isCancelled() || !lanDone || !relayDone) return;
      aborted = true;
      if (relayError != null) {
        winner.completeError(relayError!);
      } else {
        winner.completeError(GatewayException('unreachable', '$lastError'));
      }
    }

    void completeWin(_DialWin win) {
      if (winner.isCompleted) {
        unawaited(win.session.close());
        return;
      }
      headStartTimer?.cancel();
      winner.complete(win);
    }

    void failDefinitive(GatewayException error) {
      if (isCancelled()) return;
      aborted = true;
      headStartTimer?.cancel();
      destroyOtherChannels();
      if (!winner.isCompleted) winner.completeError(error);
    }

    void startRelay() {
      if (isCancelled() || relayStarted) return;
      relayStarted = true;
      headStartTimer?.cancel();
      GatewayByteChannel? relayChannel;
      unawaited(
        _dialRelay(
              target,
              relayUrl,
              pair: null,
              isCancelled: isCancelled,
              onChannelOpen: (channel) {
                relayChannel = channel;
                inFlightChannels.add(channel);
              },
              onChannelSettled: inFlightChannels.remove,
              canCommit: tryCommit,
            )
            .then(
              (session) {
                if (session != null) {
                  completeWin((session: session, path: GatewayPath.relay, address: null));
                }
              },
              onError: (Object error) {
                if (relayChannel != null && identical(committedChannel, relayChannel) && !winner.isCompleted) {
                  winner.completeError(error);
                } else if (error is GatewayException && _hostDefinitive.contains(error.code)) {
                  failDefinitive(error);
                } else if (error is GatewayException && _relayPriority.contains(error.code)) {
                  relayError = error;
                  lastError = error;
                } else {
                  lastError = error;
                }
              },
            )
            .whenComplete(() {
              relayDone = true;
              finishIfAllDone();
            }),
      );
    }

    headStartTimer = Timer(lanHeadStart, startRelay);

    GatewayByteChannel? activeLanChannel;
    unawaited(
      _dialLan(
            target,
            pair: null,
            isCancelled: isCancelled,
            onChannelOpen: (channel) {
              activeLanChannel = channel;
              inFlightChannels.add(channel);
            },
            onChannelSettled: inFlightChannels.remove,
            canCommit: tryCommit,
          )
          .then(
            (win) {
              if (win != null) completeWin(win);
            },
            onError: (Object error) {
              if (activeLanChannel != null && identical(committedChannel, activeLanChannel) && !winner.isCompleted) {
                winner.completeError(error);
              } else if (error is GatewayException && _hostDefinitive.contains(error.code)) {
                failDefinitive(error);
              } else {
                lastError = error;
              }
            },
          )
          .whenComplete(() {
            lanDone = true;
            if (!isCancelled()) {
              if (!relayStarted) {
                startRelay();
              } else {
                finishIfAllDone();
              }
            }
          }),
    );

    return winner.future;
  }
}

/// Broadcasts the question for [publicKey] and collects the answers for [wait]. An answer is only
/// a hint; the handshake decides who it is.
Future<List<String>> findOnLocalNetwork(
  String publicKey, {
  Duration wait = const Duration(seconds: 2),
  int port = gatewayDiscoveryPort,
  InternetAddress? to,
}) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final hash = gatewayKeyHash(publicKey), found = <String>[];
  final listening = socket.listen((_) {
    // Events do not come per datagram, and a write event may be the one that finds one waiting.
    for (var datagram = socket.receive(); datagram != null; datagram = socket.receive()) {
      final json = asMapOrEmpty(tryDecodeJson(utf8.decode(datagram.data, allowMalformed: true)));
      final answered = json['dshgo'] == 1 && json['here'] == hash, at = json['port'];
      if (answered && at is int) {
        final address = '${datagram.address.address}:$at';
        if (!found.contains(address)) found.add(address);
      }
    }
  });
  try {
    socket.broadcastEnabled = true;
    // Datagrams get lost: ask twice.
    for (var ask = 0; ask < 2; ask++) {
      socket.send(gatewayFindRequest(publicKey), to ?? InternetAddress('255.255.255.255'), port);
      await Future<void>.delayed(wait ~/ 2);
    }
    return found;
  } finally {
    await listening.cancel();
    socket.close();
  }
}
