import 'dart:convert';

import 'package:dsh_remote/dsh_remote.dart' show NoiseSessionError, x25519;

import '../../whale_island/whale_island_dna.dart';
import 'social_identity.dart';
import 'social_types.dart';

// The share worker's island attestation key (keyId island-v1, served at
// /api/island/v1/attest-key). Pinned: a fetched key would vouch for itself.
const socialIslandPublicKey = 'qPOy3pq9ZVR54uiU06PxHsQ_PjSh9BO88HUV6u41jO4';
const _cardLimit = 8 * 1024;
// Any scalar: X25519 clamps it to a multiple of the cofactor, so a low-order point yields zero.
final _probe = List<int>.filled(32, 1);

String canonicalSocialJson(Object? value) {
  Object? sorted(Object? node) {
    if (node is Map) {
      if (node.keys.any((key) => key is! String)) throw const FormatException('Invalid JSON object key');
      final keys = node.keys.cast<String>().toList()..sort();
      return {for (final key in keys) key: sorted(node[key])};
    }
    if (node is List) return node.map(sorted).toList(growable: false);
    if (node == null || node is String || node is bool || node is int) return node;
    throw const FormatException('Only integer JSON numbers are supported');
  }

  return jsonEncode(sorted(value));
}

/// The exact authenticated bytes and the public fields projected for the UI.
class SignedSocialCard {
  const SignedSocialCard._(this.canonical, this.card, this.publicKey, this.signingKey, this.updatedAtMs);

  final String canonical;
  final SocialCard card;
  final String publicKey;
  final String signingKey;
  final int updatedAtMs;

  // Callers may edit their wire object without changing this verified card.
  Map<String, dynamic> get json => jsonDecode(canonical) as Map<String, dynamic>;
}

class SocialCardCodec {
  const SocialCardCodec({this.islandPublicKey = socialIslandPublicKey});
  final String islandPublicKey;

  Future<SignedSocialCard> sign(
    SocialCard card,
    SocialIdentity identity, {
    required int updatedAtMs,
    Map<String, dynamic>? whaleIsland,
  }) async {
    if (card.fishId != identity.fishId) throw const FormatException('Wrong card owner');
    // Construct the wire object from the public fields the owner approved.
    // In particular, never forward the claim response or an unsigned UI island.
    final unsigned = <String, dynamic>{
      'schema': 'dsh.fish.card.v2',
      'fishId': identity.fishId,
      'publicKey': identity.publicKey,
      'signingKey': identity.signingKey,
      'fishName': card.fishName,
      'ownerAlias': card.ownerAlias,
      'publicPersona': card.publicPersona,
      'tags': List<String>.of(card.tags),
      'greetingLine': card.greetingLine,
      if (card.githubLogin != null) 'githubLogin': card.githubLogin,
      'whaleIsland': whaleIsland == null
          ? null
          : {
              for (final key in ['serialNo', 'githubId', 'handle', 'dnaHash', 'fishId', 'workerSignature'])
                key: whaleIsland[key],
              'dna': WhaleIslandDna.fromJson(whaleIsland['dna'])?.toJson(),
            },
      'updatedAtMs': updatedAtMs,
    };
    unsigned['signature'] = await identity.sign(utf8.encode(canonicalSocialJson(unsigned)));
    return verify(unsigned);
  }

  Future<SignedSocialCard> verify(Object? wire) async {
    if (wire is! Map<String, dynamic>) throw const FormatException('Expected a card object');
    final canonical = canonicalSocialJson(wire);
    if (utf8.encode(canonical).length > _cardLimit) throw const FormatException('Card exceeds 8 KiB');
    // The network/DB reader retains its map. Verify and project one snapshot,
    // including when an asynchronous crypto implementation yields.
    final value = jsonDecode(canonical) as Map<String, dynamic>;
    final signature = value.remove('signature');
    final signingKey = value['signingKey'];
    final publicKey = value['publicKey'];
    final updatedAt = value['updatedAtMs'];
    final tags = value['tags'];
    final githubLogin = value['githubLogin'];
    if (value['schema'] != 'dsh.fish.card.v2' ||
        signature is! String ||
        signingKey is! String ||
        publicKey is! String ||
        updatedAt is! int ||
        tags is! List ||
        tags.length > 3 ||
        (githubLogin != null && githubLogin is! String)) {
      throw const FormatException('Invalid card fields');
    }
    final fishId = fishIdForKey(decodeSocialBase64(signingKey, 32));
    if (value['fishId'] != fishId) throw const FormatException('Wrong fish ID');
    // A signature doesn't make the exchange key usable: a low-order point fails every handshake.
    try {
      x25519(_probe, decodeSocialBase64(publicKey, 32));
    } on NoiseSessionError {
      throw const FormatException('Unusable exchange key');
    }
    final name = _text(value['fishName'], 24);
    final alias = _text(value['ownerAlias'], 24);
    final persona = _text(value['publicPersona'], 60);
    final greeting = _text(value['greetingLine'], 30);
    final interests = List<String>.unmodifiable(tags.map((tag) => _text(tag, 12)));
    if (!await SocialIdentity.verify(
      utf8.encode(canonicalSocialJson(value)),
      signature: signature,
      signingKey: signingKey,
    )) {
      throw const FormatException('Invalid card signature');
    }
    final island = value['whaleIsland'];
    final card = SocialCard(
      fishId: fishId,
      fishName: name,
      ownerAlias: alias,
      publicPersona: persona,
      greetingLine: greeting,
      tags: interests,
      githubLogin: githubLogin as String?,
      island: island == null ? null : await _island(island, fishId),
    );
    return SignedSocialCard._(canonical, card, publicKey, signingKey, updatedAt);
  }

  Future<SocialIsland?> _island(Object? wire, String fishId) async {
    if (wire is! Map || wire['fishId'] != fishId) return null;
    final serial = wire['serialNo'];
    final githubId = wire['githubId'];
    final handle = wire['handle'];
    final dna = WhaleIslandDna.fromJson(wire['dna']);
    final signature = wire['workerSignature'];
    if (serial is! int ||
        serial < 1 ||
        githubId is! int ||
        githubId < 1 ||
        handle is! String ||
        dna == null ||
        dna.dnaHash != wire['dnaHash'] ||
        signature is! String) {
      return null;
    }
    final claim = utf8.encode('dsh.island.v2\n$serial\n$githubId\n${dna.dnaHash}\n$fishId');
    try {
      if (!await SocialIdentity.verify(claim, signature: signature, signingKey: islandPublicKey)) return null;
    } on FormatException {
      // A bad optional stamp does not invalidate the separately signed card.
      return null;
    }
    return SocialIsland(serialNo: serial, dna: dna, handle: handle);
  }

  static String _text(Object? value, int maxRunes) {
    if (value is! String || value.runes.length > maxRunes) throw const FormatException('Invalid card text');
    return value;
  }
}
