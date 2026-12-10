import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const codec = SocialCardCodec();
  final fixture = jsonDecode(File('test/fixtures/social/fish_card_v2.json').readAsStringSync()) as Map<String, dynamic>;

  test('concurrent first use persists one identity, restored with the same keys', () async {
    final store = MemorySecretStore();
    final identities = await Future.wait([SocialIdentity.load(store), SocialIdentity.load(store)]);
    final restored = await SocialIdentity.load(MemorySecretStore(store.values));
    expect(store.values.keys, [socialIdentityKey]);
    for (final identity in [...identities, restored]) {
      expect(identity.fishId, identities.first.fishId);
      expect(identity.publicKey, identities.first.publicKey);
      expect(identity.signingKey, identities.first.signingKey);
      final signature = await identity.sign([1, 2]);
      expect(await SocialIdentity.verify([1, 2], signature: signature, signingKey: restored.signingKey), isTrue);
    }
    final differentPhone = await SocialIdentity.load(MemorySecretStore());
    expect(differentPhone.fishId, isNot(restored.fishId));
    expect(differentPhone.publicKey, isNot(restored.publicKey));
  });

  test('unreadable saved identity is preserved; loads recover when the store is repaired', () async {
    final store = MemorySecretStore({socialIdentityKey: 'incomplete'});
    await expectLater(SocialIdentity.load(store), throwsFormatException);
    expect(store.values[socialIdentityKey], 'incomplete');
    await store.delete(socialIdentityKey);
    final restored = await SocialIdentity.load(store);
    expect(restored.fishId.length, 20);
  });

  test('Node fixture and local signing agree on canonical bytes, identifiers and signature', () async {
    final wire = fixture['card'] as Map<String, dynamic>;
    final decoded = await codec.verify(wire);
    final unsigned = {...wire}..remove('signature');
    expect(canonicalSocialJson(unsigned), fixture['canonicalUnsigned']);
    expect(decoded.card.fishId, 'd7a11e555b7954378658');
    final synthetic = MemorySecretStore({
      socialIdentityKey: jsonEncode({
        'ed25519': encodeSocialBase64(List.generate(32, (i) => i)),
        'x25519': encodeSocialBase64(List.generate(32, (i) => i + 32)),
      }),
    });
    final signed = await codec.sign(
      decoded.card,
      await SocialIdentity.load(synthetic),
      updatedAtMs: decoded.updatedAtMs,
    );
    expect(signed.canonical, decoded.canonical);
    final copy = signed.json..['fishName'] = 'changed';
    await expectLater(codec.verify(copy), throwsFormatException);
    expect(signed.card.fishName, '小汐🐳');
    await expectLater(codec.verify({...wire, 'fishId': '00000000000000000000'}), throwsFormatException);
  });

  test('UTF-16 key order, standard escapes, non-ASCII and integers', () {
    expect(
      canonicalSocialJson({
        '\ue000': 2,
        '😀': 1,
        'a': [true, null, '"\n中'],
      }),
      '{"a":[true,null,"\\"\\n中"],"😀":1,"\ue000":2}',
    );
    expect(() => canonicalSocialJson({'at': 1.25}), throwsFormatException);
    expect(() => decodeSocialBase64('AA==', 1), throwsFormatException);
    expect(() => decodeSocialBase64('AB', 1), throwsFormatException);
  });

  test('wire limit includes the signature; text limits count Unicode code points', () async {
    final id = await SocialIdentity.load(MemorySecretStore());
    String whales(int count) => List.filled(count, '🐋').join();
    final base = SocialCard(fishId: id.fishId, fishName: whales(24), ownerAlias: whales(24));
    final boundary = base.copyWith(
      publicPersona: whales(60),
      greetingLine: whales(30),
      tags: List.filled(3, whales(12)),
    );
    expect((await codec.sign(boundary, id, updatedAtMs: 1)).card.tags.length, 3);
    for (final tooLong in [
      base.copyWith(fishName: whales(25)),
      base.copyWith(ownerAlias: whales(25)),
      base.copyWith(publicPersona: whales(61)),
      base.copyWith(greetingLine: whales(31)),
      base.copyWith(tags: [whales(13)]),
      base.copyWith(tags: List.filled(4, 'a')),
    ]) {
      await expectLater(codec.sign(tooLong, id, updatedAtMs: 1), throwsFormatException);
    }
    final normal = (await codec.sign(base, id, updatedAtMs: 1)).json;
    Future<Map<String, dynamic>> padded(int size) async {
      final wire = {...normal, 'githubLogin': ''};
      final pad = size - utf8.encode(canonicalSocialJson(wire)).length;
      wire['githubLogin'] = List.filled(pad, 'g').join();
      wire.remove('signature');
      wire['signature'] = await id.sign(utf8.encode(canonicalSocialJson(wire)));
      return wire;
    }

    expect((await codec.verify(await padded(8192))).card.fishName, whales(24));
    await expectLater(codec.verify(await padded(8193)), throwsFormatException);
  });

  test('island needs a v2 signature bound to this fish and the supplied DNA', () async {
    final issuer = await SocialIdentity.load(MemorySecretStore());
    final signer = await SocialIdentity.load(MemorySecretStore());
    final pinned = SocialCardCodec(islandPublicKey: issuer.signingKey);
    final base = SocialCard(fishId: signer.fishId, fishName: '鱼', ownerAlias: '');
    const dna = WhaleIslandDna.defaultPreview;
    final island = <String, dynamic>{
      'serialNo': 42,
      'githubId': 23,
      'handle': 'neighbor',
      'dna': dna.toJson(),
      'dnaHash': dna.dnaHash,
      'fishId': signer.fishId,
      'workerSignature': await issuer.sign(utf8.encode('dsh.island.v2\n42\n23\n${dna.dnaHash}\n${signer.fishId}')),
      'unpublished': 'claim metadata',
    };
    final signed = await pinned.sign(base, signer, updatedAtMs: 1, whaleIsland: island);
    expect(signed.card.island?.serialNo, 42);
    expect(signed.canonical, isNot(contains('claim metadata')));
    expect((signed.json['whaleIsland'] as Map)['fishId'], signer.fishId);
    final other = await SocialIdentity.load(MemorySecretStore());
    final second = SocialCard(fishId: other.fishId, fishName: '另一条鱼', ownerAlias: '');
    final borrowed = await pinned.sign(second, other, updatedAtMs: 2, whaleIsland: island);
    expect((await pinned.verify(borrowed.json)).card.island, isNull);
    expect(borrowed.card.fishId, other.fishId);
    final unbound = {...island}..remove('fishId');
    expect((await pinned.sign(base, signer, updatedAtMs: 3, whaleIsland: unbound)).card.island, isNull);
    final relabeled = await pinned.sign(
      second,
      other,
      updatedAtMs: 4,
      whaleIsland: {...island, 'fishId': other.fishId},
    );
    expect(relabeled.card.island, isNull);
    expect(relabeled.card.fishName, second.fishName);
    final rebound = {
      ...island,
      'fishId': other.fishId,
      'workerSignature': await issuer.sign(utf8.encode('dsh.island.v2\n42\n23\n${dna.dnaHash}\n${other.fishId}')),
    };
    final renewed = await pinned.sign(second, other, updatedAtMs: 5, whaleIsland: rebound);
    expect(renewed.card.island?.serialNo, signed.card.island?.serialNo);
    expect(renewed.card.island?.dna, signed.card.island?.dna);
    expect((await codec.verify(signed.json)).card.island, isNull);
    for (final invalid in [
      {...island, 'serialNo': 43},
      {...island, 'githubId': 25},
      {...island, 'dnaHash': 'wrong'},
      {...island, 'dna': WhaleIslandDna.fromSeed('other').toJson()},
      {...island, 'workerSignature': 'invalid'},
      {...island, 'workerSignature': await issuer.sign(utf8.encode('dsh.island.v1\n42\n23\n${dna.dnaHash}'))},
    ]) {
      final ordinary = await pinned.sign(base, signer, updatedAtMs: 1, whaleIsland: invalid);
      expect(ordinary.card.island, isNull);
      expect(ordinary.card.fishName, base.fishName);
    }
    final malformed = signed.json..['whaleIsland'] = 'invalid';
    malformed.remove('signature');
    malformed['signature'] = await signer.sign(utf8.encode(canonicalSocialJson(malformed)));
    expect((await pinned.verify(malformed)).card.island, isNull);
    await expectLater(pinned.verify({...signed.json, 'fishName': 'unsigned edit'}), throwsFormatException);
  });
}
