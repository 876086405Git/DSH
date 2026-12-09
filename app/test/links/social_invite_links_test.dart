import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/links/app_links.dart';
import 'package:dsh_app/links/social_invite_links.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final fixture = jsonDecode(File('test/fixtures/social/fish_card_v2.json').readAsStringSync());
  final card = fixture['card'] as Map<String, dynamic>;
  Uri link(String scheme, String host, int byte) {
    final token = encodeSocialBase64(List.filled(16, byte));
    return Uri(
      scheme: scheme,
      host: host,
      path: '/f',
      fragment: 'v1.${card['fishId']}.${card['publicKey']}.${card['signingKey']}.$token',
    );
  }

  testWidgets('cold and warm delivery stage invites for confirmation, without creating an identity', (tester) async {
    final links = AppLinks();
    final store = MemorySecretStore();
    final container = ProviderContainer(
      overrides: [appLinksProvider.overrideWithValue(links), socialIdentityStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);
    addTearDown(links.dispose);
    final cold = link('dshgo', 'go.chimneys.ai', 1);
    links.add(cold);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: LinkHost())),
      ),
    );
    await tester.pump();
    expect(container.read(pendingSocialInviteProvider), cold);
    final router = container.read(linkRouterProvider);
    final pending = container.read(pendingSocialInviteProvider.notifier);
    for (final scheme in ['dshgo', 'https']) {
      for (final host in ['go.chimneys.ai', 'go.dshtui.com']) {
        final warm = link(scheme, host, 2);
        expect(await router.open(warm), isTrue);
        pending.clear(cold);
        expect(container.read(pendingSocialInviteProvider), warm);
        pending.clear(warm);
        expect(container.read(pendingSocialInviteProvider), isNull);
      }
    }
    expect(store.values, isEmpty);
  });

  test('invalid or unregistered links leave the pending confirmation alone', () async {
    final router = LinkRouter(const Stream<Uri>.empty());
    final container = ProviderContainer();
    addTearDown(router.dispose);
    addTearDown(container.dispose);
    final off = registerSocialInviteLinks(router, container.read(pendingSocialInviteProvider.notifier));
    final valid = link('dshgo', 'go.dshtui.com', 3);
    expect(await router.open(valid), isTrue);
    for (final uri in [
      valid.replace(scheme: 'http'),
      valid.replace(host: 'example.org'),
      valid.replace(path: '/f/other'),
      valid.replace(fragment: 'v1.invalid'),
      valid.replace(port: 333),
      valid.replace(userInfo: 'tom'),
    ]) {
      expect(await router.open(uri), isFalse);
      expect(container.read(pendingSocialInviteProvider), valid);
    }
    off();
    expect(await router.open(link('https', 'go.chimneys.ai', 7)), isFalse);
    expect(container.read(pendingSocialInviteProvider), valid);
  });
}
