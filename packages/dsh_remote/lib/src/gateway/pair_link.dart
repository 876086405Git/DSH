// The `dshgo://pair` link a computer shows to pair with (docs/design/desktop.md): the QR
// code and the copyable link are the same text.

import 'dart:convert';

import 'package:crypto/crypto.dart' as hashes;

import '../util/bytes.dart';
import 'relay_channel.dart';

/// The host's key, one-time secret, name and the addresses or relay to try.
class GatewayPairLink {
  const GatewayPairLink({
    required this.key,
    required this.secret,
    this.name = '',
    this.addresses = const [],
    this.relay,
  });

  /// The host's X25519 public key, base64url.
  final String key;

  /// The pairing secret, base64url.
  final String secret;
  final String name;

  /// `ip:port`, in the order to try them.
  final List<String> addresses;

  /// Optional canonical `http(s)://...` relay URL (query parameter `r`).
  final String? relay;

  /// Null for anything that is not a version 1 pair link.
  static GatewayPairLink? tryParse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'dshgo' || uri.host.toLowerCase() != 'pair') return null;
    final query = uri.queryParameters, key = query['k'], secret = query['s'];
    if (query['v'] != '1' || key == null || secret == null || secret.isEmpty) return null;
    if (!isCanonicalBase64Url(key) || fromBase64Url(key).length != 32 || !isCanonicalBase64Url(secret)) return null;
    final addresses = [
      for (final each in (query['a'] ?? '').split(','))
        if (parseGatewayAddress(each.trim()) != null) each.trim(),
    ];
    String? relay;
    if (query.containsKey('r')) {
      final rawRelay = query['r'];
      if (rawRelay == null || rawRelay.isEmpty) return null;
      try {
        relay = normalizeGatewayRelayUrl(rawRelay);
      } on ArgumentError {
        return null;
      }
    }
    if (addresses.isEmpty && relay == null) return null;
    return GatewayPairLink(key: key, secret: secret, name: query['n'] ?? '', addresses: addresses, relay: relay);
  }

  Uri toUri() => Uri(
    scheme: 'dshgo',
    host: 'pair',
    queryParameters: {
      'v': '1',
      'k': key,
      's': secret,
      if (name.isNotEmpty) 'n': name,
      if (addresses.isNotEmpty) 'a': addresses.join(','),
      if (relay != null) 'r': normalizeGatewayRelayUrl(relay!),
    },
  );
}

/// `ip:port` or `[ipv6]:port`.
({String host, int port})? parseGatewayAddress(String text) {
  final match = RegExp(r'^(?:\[([^\]]+)\]|([^:\[\]]+)):(\d{1,5})$').firstMatch(text);
  if (match == null) return null;
  final port = int.parse(match[3]!);
  return port < 1 || port > 65535 ? null : (host: match[1] ?? match[2]!, port: port);
}

/// What a computer is called on the network search: the first 16 hex digits of SHA-256 of its key.
String gatewayKeyHash(String publicKey) => hashes.sha256.convert(fromBase64Url(publicKey)).toString().substring(0, 16);

/// `{"dshgo":1,"find":…}`, the question a lost computer is looked for with.
List<int> gatewayFindRequest(String publicKey) =>
    utf8.encode(jsonEncode({'dshgo': 1, 'find': gatewayKeyHash(publicKey)}));
