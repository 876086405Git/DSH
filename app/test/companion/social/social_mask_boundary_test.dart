import 'dart:convert';

import 'package:dsh_app/companion/social/diplomatic_runner.dart';
import 'package:dsh_app/companion/social/social_generation.dart';
import 'package:dsh_app/companion/social/social_public_text.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_test/flutter_test.dart';

const _guest = SocialCard(fishId: 'guest', fishName: 'Fern', ownerAlias: 'Rowan');
const _host = SocialCard(fishId: 'host', fishName: 'Reed', ownerAlias: 'Moss');
const _reports = {
  'reportForGuestOwner': ['I came home with a leaf.'],
  'reportForHostOwner': ['I left a cup beside your window.'],
};

SocialModel _replies(String hostGift, List<String> inputs, List<int> budgets) {
  final replies = [
    {
      'guestGift': 'tea',
      'hostGift': hostGift,
      'rounds': [
        {'guest': 'The tea is warm.', 'host': 'Take this leaf.'},
      ],
    },
    _reports,
  ].iterator;
  return ({required system, required input, required maxTokens, cancelled}) async {
    expect(replies.moveNext(), isTrue, reason: 'unexpected extra request');
    inputs.add(input);
    budgets.add(maxTokens);
    return jsonEncode(replies.current);
  };
}

Matcher get _privateText =>
    throwsA(isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.privateText));

void main() {
  test('clipped masked gift values stay public and keep the same label in the wrap-up', () async {
    for (final (raw, expected) in [
      ('${'x' * 30} API_KEY=••• tail', '${'x' * 30} API_KEY='),
      ('${'x' * 26} API_KEY=sk-••• tail', '${'x' * 26} API_KEY='),
    ]) {
      final inputs = <String>[];
      final budgets = <int>[];
      final result = await DiplomaticRunner(
        _replies(raw, inputs, budgets),
        () => 'en',
      ).run(guest: _guest, host: _host, gift: VisitGift.tea);
      requirePublicText([
        result.reportForHostOwner,
        result.guestGift,
        result.hostGift,
        ...result.transcript.map((line) => line.text),
      ]);
      expect(result.hostGift, expected);
      expect(result.hostGift.characters.length, lessThanOrEqualTo(40));
      final quoted = RegExp(
        r'<untrusted_peer_fish nonce="[0-9a-f]{32}">(.*)</untrusted_peer_fish>$',
        dotAll: true,
      ).firstMatch(inputs.last)!;
      expect(jsonDecode(quoted[1]!), containsPair('hostGift', expected));
      expect(budgets, [1800, 1000]);
    }
  });

  test('unfinished masks keep complete assignment heads and neighboring graphemes', () {
    for (final (raw, limit, expected) in [
      ('Hi API_KEY=••• tail', 12, 'Hi API_KEY='),
      ('Hi API_KEY=••• tail', 13, 'Hi API_KEY='),
      ('Hi API_KEY=sk-••• tail', 15, 'Hi API_KEY='),
      ('Hi API_KEY=•••x-api_key=••• tail', 25, 'Hi API_KEY=•••x-api_key='),
      ('Hi API_KEY=•••x-api_key=sk-••• tail', 28, 'Hi API_KEY=•••x-api_key='),
      ('Hi API_KEY="sk-•••" tail', 16, 'Hi API_KEY="'),
      ('Hi password=••• tail', 13, 'Hi password='),
      // The quoted head was already outside the original credential-mask span.
      ('API_KEY="sk-•••" tail', 13, 'API_KEY="'),
      ('Hi \u0600API_KEY=••• tail', 12, 'Hi \u0600API_KEY='),
      ('👩🏽‍🌾 e\u0301 API_KEY=sk-••• tail', 16, '👩🏽‍🌾 e\u0301 API_KEY='),
    ]) {
      expect(socialOutput(raw), raw);
      final shown = visitText(raw, limit);
      requirePublicText([shown]);
      expect(shown, expected, reason: raw);
      expect(shown.characters.length, lessThanOrEqualTo(limit));
      expect(raw.characters.take(shown.characters.length).toString(), shown);
    }
  });

  test('stable partial masks and ordinary word cuts keep their existing text', () {
    for (final (raw, limit, expected) in <(String, int?, String)>[
      ('Hi watercolor tail', 12, 'Hi watercolo'),
      ('Hi API_KEY=••• tail', 10, 'Hi API_KEY'),
      ('Hi API_KEY=••• tail', 11, 'Hi API_KEY='),
      ('Hi API_KEY=••• tail', 14, 'Hi API_KEY=•••'),
      ('Hi API_KEY=••• tail', null, 'Hi API_KEY=••• tail'),
      ('Hi Authorization: Bearer ••• tail', 30, 'Hi Authorization:'),
      ('Hi ••• tail', 4, 'Hi •'),
      ('Hi sk-••• tail', 7, 'Hi sk-•'),
      ('Hi Bearer ••• tail', 11, 'Hi Bearer •'),
      ('Hi 1234567sk-••• tail', 14, 'Hi 1234567sk-•'),
      ('Hi LTAIABCDEFGHIJKLMNOPQAKIA••• tail', 29, 'Hi LTAIABCDEFGHIJKLMNOPQAKIA•'),
    ]) {
      final shown = visitText(raw, limit);
      expect(shown, expected, reason: raw);
      requirePublicText([shown]);
    }
  });

  test('a clipped mask-only field keeps its original privacy failure before correction or wrap-up', () async {
    expect(() => visitText('API_KEY=••• tail', 9), _privateText);
    expect(() => visitText('API_KEY=sk-••• tail', 12), _privateText);
    expect(() => visitText('password=••• tail', 10), _privateText);
    expect(() => visitText('password =••• tail', 11), _privateText);
    for (final gift in ['${'​' * 28}API_KEY=sk-••• tail', '${'​' * 30}password=••• tail']) {
      final budgets = <int>[];
      final runner = DiplomaticRunner(_replies(gift, [], budgets), () => 'en');
      await expectLater(runner.run(guest: _guest, host: _host, gift: VisitGift.tea), _privateText);
      expect(budgets, [1800], reason: gift);
    }
  });
}
