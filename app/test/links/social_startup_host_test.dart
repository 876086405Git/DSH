import 'dart:convert';

import 'package:dsh_app/companion/social/companion_social_controller.dart';
import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_mail.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/links/app_links.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/ui_mode_state.dart';
import 'package:dsh_app/ui/web/mode_home.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import '../chat/support/harness.dart' show FixedSession, testApp;

/// Observe completion of production syncs without asking for one from the test.
class _ObservedSocial extends RealCompanionSocialController {
  _ObservedSocial() : super(socialCardDrafterProvider, visitRunnerProvider);

  var pending = 0;

  @override
  Future<void> sync() {
    pending++;
    return super.sync().whenComplete(() {
      pending--;
    });
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final saved = MemorySecretStore();
  late final SocialIdentity self;
  late final SignedSocialCard neighbor;
  late final SignedSocialCard renamed;
  late final String incoming;

  setUpAll(() async {
    self = await SocialIdentity.load(saved);
    final sender = await SocialIdentity.load(MemorySecretStore());
    const codec = SocialCardCodec();
    final recipient = await codec.sign(
      SocialCard(fishId: self.fishId, fishName: '河', ownerAlias: ''),
      self,
      updatedAtMs: 1,
    );
    neighbor = await codec.sign(
      SocialCard(fishId: sender.fishId, fishName: '星', ownerAlias: ''),
      sender,
      updatedAtMs: 1,
    );
    renamed = await codec.sign(neighbor.card.copyWith(fishName: '月'), sender, updatedAtMs: 2);
    incoming = encodeSocialBase64(
      sealSocialMail(self: sender, from: renamed, to: recipient, kind: 'card', at: 2, body: const {}),
    );
  });

  for (final scenario in ['existing identity', 'no identity', 'initial HTTP failure']) {
    testWidgets('startup LinkHost across interface modes: $scenario', (tester) async {
      SharedPreferences.setMockInitialValues({UiModeController.key: UiMode.native.name});
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final fresh = scenario == 'no identity';
      var failNext = scenario == 'initial HTTP failure';
      final secrets = MemorySecretStore(fresh ? null : saved.values);
      final db = SocialStore(sqlite3.openInMemory());
      addTearDown(db.close);
      if (!fresh) db.addNeighbor(neighbor.card, neighbor.json, DateTime(2026, 12, 9));
      final controller = _ObservedSocial();
      final requests = <String>[];
      final ackIds = <Object?>[];
      var delivered = false;
      final mail = '/api/fish/v1/${self.fishId}/mail';
      final transport = MockClient((request) async {
        requests.add('${request.method} ${request.url.path}');
        if (request.method == 'GET' && request.url.path == mail) {
          if (failNext) {
            failNext = false;
            return http.Response('offline', 503);
          }
          return http.Response(
            jsonEncode({
              'frames': [
                if (!delivered) {'id': 'first', 'body': incoming, 'at': 2},
              ],
            }),
            200,
          );
        }
        if (request.method == 'POST' && request.url.path == '$mail/ack') {
          ackIds.addAll((jsonDecode(request.body) as Map)['ids'] as List);
          delivered = true;
          return http.Response('{}', 200);
        }
        return http.Response('unexpected route', 404);
      });
      addTearDown(transport.close);
      Widget shell(String name) => Scaffold(body: Column(children: [Text(name), const LinkHost()]));
      await tester.pumpWidget(
        testApp(
          ModeHome(native: shell('native home'), web: (_) => shell('web home')),
          overrides: [
            currentSessionProvider.overrideWith(() => FixedSession(null)),
            socialIdentityStoreProvider.overrideWithValue(secrets),
            companionSocialProvider.overrideWith(() => controller),
            socialStoreProvider.overrideWith((_) async => db),
            socialClientProvider.overrideWithValue(
              SocialClient(origin: Uri.parse('https://worker.invalid'), httpClient: transport),
            ),
          ],
        ),
      );
      Future<void> settle() async {
        await tester.pumpAndSettle();
        expect(controller.pending, 0, reason: 'the previous poll must complete before sampling or switching');
      }

      await settle();
      expect(find.text('native home'), findsOneWidget);
      final container = ProviderScope.containerOf(tester.element(find.text('native home')));
      int gets() => requests.where((request) => request == 'GET $mail').length;
      final cold = gets();
      if (fresh) {
        expect(secrets.values, isEmpty);
        expect(container.exists(companionSocialProvider), isFalse);
      } else if (scenario == 'initial HTTP failure') {
        expect(cold, 1);
        expect(ackIds, isEmpty);
        expect(db.neighborWire(neighbor.card.fishId), neighbor.json);
      } else {
        expect(ackIds, ['first']);
        expect(db.neighborWire(neighbor.card.fishId), renamed.json);
      }

      Future<void> switchTo(UiMode mode, String label) async {
        await container.read(uiModeProvider.notifier).set(mode);
        await settle();
        expect(find.text(label), findsOneWidget);
        expect(find.byType(LinkHost), findsOneWidget);
      }

      await switchTo(UiMode.web, 'web home');
      final web = gets();
      await switchTo(UiMode.native, 'native home');
      final native = gets();
      if (fresh) {
        expect(requests, isEmpty);
        expect(secrets.values, isEmpty);
        expect(container.exists(companionSocialProvider), isFalse);
        return;
      }

      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle();
      final resumed = gets();
      expect(resumed, native + 1);
      expect(ackIds, ['first']);
      expect(db.neighborWire(neighbor.card.fishId), renamed.json);

      final room = container.listen(companionSocialProvider, (_, _) {});
      try {
        await settle();
      } finally {
        room.close();
      }
      await settle();
      final beforeReopen = gets();
      final reopened = container.listen(companionSocialProvider, (_, _) {});
      try {
        await settle();
        expect(gets(), beforeReopen + 1);
      } finally {
        reopened.close();
        await settle();
      }
      expect([cold, web, native], [1, 1, 1], reason: 'same-process mode remounts did not open the social room');
    });
  }
}
