import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:flutter_test/flutter_test.dart';

/// Read the very same files the relay tests use.
Object? fixture(String name) =>
    jsonDecode(File('../services/share-worker/test/fixtures/fish-card/$name').readAsStringSync());

void main() {
  const codec = SocialCardCodec();
  test('public cards match the relay byte for byte and produce the same verdict', () async {
    for (final vector in (fixture('vectors.json')! as List).cast<Map<String, dynamic>>()) {
      final filename = vector['file'] as String;
      final card = fixture(filename)! as Map<String, dynamic>;
      final unsigned = Map.of(card)..remove('signature');
      final text = canonicalSocialJson(unsigned);
      expect(text, vector['canonicalUnsigned'], reason: filename);
      expect(sha256.convert(utf8.encode(text)).toString(), vector['sha256'], reason: filename);
      if (vector['valid'] == true) {
        expect((await codec.verify(card)).card.fishId, card['fishId'], reason: filename);
      } else {
        await expectLater(codec.verify(card), throwsFormatException, reason: filename);
      }
    }
  });

  test('keys, escapes, integer boundaries and nested values match the relay', () {
    for (final vector in (fixture('canonical-boundaries.json')! as List).cast<Map<String, dynamic>>()) {
      final text = canonicalSocialJson(vector['value']);
      expect(text, vector['canonical'], reason: vector['name'] as String);
      expect(sha256.convert(utf8.encode(text)).toString(), vector['sha256'], reason: vector['name'] as String);
    }
  });
}
