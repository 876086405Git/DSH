// Reaching a computer: its addresses in turn, then a search of the local network when they
// are all stale (docs/design/desktop.md).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../util/bytes.dart';
import 'channel.dart';
import 'pair_link.dart';
import 'session.dart';

/// Opens the byte stream to one address; tests give it a stand-in.
typedef GatewayConnector = Future<GatewayByteChannel> Function(String host, int port, Duration timeout);

/// Looks for a computer by its key on the local network and gives the addresses that answered.
typedef GatewayFinder = Future<List<String>> Function(String publicKey);

const gatewayDiscoveryPort = 47115;

/// What a computer is: who it is and where it was last seen.
class GatewayTarget {
  const GatewayTarget({required this.key, this.addresses = const []});

  final String key;
  final List<String> addresses;
}

class GatewayDialer {
  GatewayDialer({
    required this.identity,
    required this.name,
    required this.platform,
    GatewayConnector? connector,
    GatewayFinder? finder,
    this.connectTimeout = const Duration(seconds: 3),
    this.timings = const GatewayTimings(),
  }) : _connector = connector ?? ((host, port, timeout) => SocketGatewayChannel.connect(host, port, timeout: timeout)),
       _finder = finder ?? findOnLocalNetwork;

  final GatewayIdentity identity;
  final String name;
  final String platform;
  final Duration connectTimeout;
  final GatewayTimings timings;
  final GatewayConnector _connector;
  final GatewayFinder _finder;

  /// A session with [target]. An answer from the computer itself (unknown, expired, a
  /// different key) ends it; an unreachable address goes on to the next. [onAddress] is told
  /// the address that worked.
  Future<GatewaySession> dial(GatewayTarget target, {String? pair, void Function(String address)? onAddress}) async {
    final tried = <String>{};
    Object? last;
    Future<GatewaySession?> through(String address) async {
      if (!tried.add(address)) return null;
      final parsed = parseGatewayAddress(address);
      if (parsed == null) return null;
      try {
        final channel = await _connector(parsed.host, parsed.port, connectTimeout);
        final session = await GatewaySession.connect(
          channel,
          identity: identity,
          hostKey: target.key,
          name: name,
          platform: platform,
          pair: pair,
          timings: timings,
        );
        onAddress?.call(address);
        return session;
      } on GatewayException catch (error) {
        // Another process on that address, or one that does not know us any more: not a
        // matter of the road.
        if (const {'unknown', 'expired', 'version'}.contains(error.code)) rethrow;
        last = error;
      } on Object catch (error) {
        last = error;
      }
      return null;
    }

    for (final address in target.addresses) {
      if (await through(address) case final session?) return session;
    }
    // A secret is for one use: do not spend the rest of it on guesses.
    if (pair == null) {
      for (final address in await _finder(target.key).catchError((Object _) => const <String>[])) {
        if (await through(address) case final session?) return session;
      }
    }
    throw GatewayException('unreachable', '$last');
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
