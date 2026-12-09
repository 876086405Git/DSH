import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_float.dart' show companionPackNameProvider;
import 'package:dsh_app/companion/companion_roster.dart';
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/companion/social/companion_social_controller.dart';
import 'package:dsh_app/companion/social/companion_social_roster.dart';
import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/workshop_account_state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Drafter implements SocialCardDrafter {
  Completer<void>? wait;
  final started = Completer<void>();

  @override
  Future<SocialCard> draft({required SocialCard base, required String persona, required int variant}) async {
    final gate = wait;
    if (gate != null) {
      wait = null;
      started.complete();
      await gate.future;
    }
    return base.copyWith(publicPersona: '在雨中散步');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('adoption restores the right settings and changes the durable binding on A → B → A', (tester) async {
    SharedPreferences.setMockInitialValues({'companion_name': '阿蓝'});
    late WidgetRef ref;
    await tester.pumpWidget(
      ProviderScope(
        child: Consumer(
          builder: (context, r, _) {
            ref = r;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(await companionAdoptIdentity(ref, 'A'), isFalse);
    final first = await currentSocialRosterOwner();
    expect(first, isNotNull);
    expect(await companionAdoptIdentity(ref, 'B'), isTrue);
    await ref.read(companionNameProvider.notifier).set('阿白');
    expect(await companionAdoptIdentity(ref, 'A'), isTrue);
    expect(ref.read(companionNameProvider), '阿蓝');
    expect(await currentSocialRosterOwner(), isNot(first));
    final version = ref.read(socialRosterChangeProvider);
    expect(await companionAdoptIdentity(ref, 'A'), isFalse);
    expect(ref.read(socialRosterChangeProvider), version);
    await companionForgetIdentity(ref, 'B');
    expect(ref.read(socialRosterChangeProvider), version);
    await companionForgetIdentity(ref, 'A');
    expect(await currentSocialRosterOwner(), isNull);
  });

  testWidgets('an interrupted handoff restores the original snapshot on cancellation', (tester) async {
    SharedPreferences.setMockInitialValues({
      'companion_identity_owner': 'A',
      'companion_identity_handoff_v1': '[7,"B"]',
      'companion_identity_v1:A': '{"name":"阿蓝","custom":"散步"}',
      'companion_name': '上一次切换留下的名字',
    });
    expect(await currentSocialRosterOwner(), isNull);
    late WidgetRef ref;
    await tester.pumpWidget(
      ProviderScope(
        child: Consumer(
          builder: (context, r, _) {
            ref = r;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await companionAdoptIdentity(ref, 'A');
    expect(ref.read(companionNameProvider), '阿蓝');
    expect(ref.read(companionPersonaProvider).custom, '散步');
    expect(await currentSocialRosterOwner(), isNotNull);
  });

  testWidgets('a damaged handoff marker can be replaced without losing the current profile', (tester) async {
    SharedPreferences.setMockInitialValues({
      'companion_identity_owner': 'A',
      'companion_identity_handoff_v1': 'broken',
      'companion_name': '阿蓝',
    });
    expect(await currentSocialRosterOwner(), isNull);
    late WidgetRef ref;
    await tester.pumpWidget(
      ProviderScope(
        child: Consumer(
          builder: (context, r, _) {
            ref = r;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await companionAdoptIdentity(ref, 'A');
    expect(await currentSocialRosterOwner(), isNotNull);
    expect(ref.read(companionNameProvider), '阿蓝');
  });

  test('late draft cannot cross a switch; offline withdrawal is retried before a fresh confirmation', () async {
    SharedPreferences.setMockInitialValues({'companion_identity_owner': 'A'});
    final prefs = await SharedPreferences.getInstance();
    final secrets = MemorySecretStore();
    final root = Directory.systemTemp.createTempSync('social-roster-');
    final drafter = _Drafter();
    String currentName = '阿蓝';
    String? hosted;
    var denyDelete = false;
    final deleted = Completer<void>();
    ProviderContainer phone() => ProviderContainer(
      overrides: [
        socialStoreProvider.overrideWith((ref) async {
          final db = SocialStore.open(root.path);
          ref.onDispose(db.close);
          return db;
        }),
        socialIdentityStoreProvider.overrideWithValue(secrets),
        workshopAccountStoreProvider.overrideWithValue(MemorySecretStore()),
        companionPackNameProvider.overrideWith((_) async => currentName),
        socialCardDrafterProvider.overrideWithValue(drafter),
        socialClientProvider.overrideWith((ref) {
          final client = MockClient((request) async {
            if (request.method == 'PUT') {
              hosted = utf8.decode(request.bodyBytes);
            } else if (request.method == 'DELETE') {
              if (!deleted.isCompleted) deleted.complete();
              if (denyDelete) throw http.ClientException('offline');
              hosted = null;
            } else if (request.url.path.endsWith('/mail')) {
              return http.Response('{"frames":[]}', 200);
            }
            return http.Response('{}', 200);
          });
          ref.onDispose(client.close);
          return SocialClient(origin: Uri.parse('https://worker.invalid'), httpClient: client);
        }),
      ],
    );
    var container = phone();
    addTearDown(() {
      container.dispose();
      root.deleteSync(recursive: true);
    });
    CompanionSocialController actions() => container.read(companionSocialProvider.notifier);
    CompanionSocialState state() => container.read(companionSocialProvider);
    await actions().sync();
    await actions().draftCard();
    final old = state().draft!;
    await actions().publishCard(old);
    expect((jsonDecode(hosted!) as Map)['fishName'], '阿蓝');
    final previouslyHosted = hosted;

    final wait = drafter.wait = Completer<void>();
    final staleAttempt = actions().draftCard();
    final finished = expectLater(staleAttempt, completes);
    await drafter.started.future;
    currentName = '阿白';
    denyDelete = true;
    await prefs.setString('companion_identity_owner', 'B');
    container.invalidate(companionPackNameProvider);
    container.read(socialRosterChangeProvider.notifier).changed();
    await deleted.future.timeout(const Duration(seconds: 10));
    wait.complete();
    await finished;
    expect(state().card, isNull);
    await actions().publishCard(old.copyWith(ownerAlias: '旧窗口'));
    expect(state().card, isNull);
    expect(state().visitFailure, isNull);
    expect(state().hostingPending, isTrue);
    expect(hosted, previouslyHosted);

    container.dispose();
    denyDelete = false;
    container = phone();
    await actions().sync();
    expect(hosted, isNull);
    expect(state().draft?.fishName, '阿白');
    final confirmed = state().draft!.copyWith(ownerAlias: '岛主');
    await actions().publishCard(confirmed);
    final wire = jsonDecode(hosted!) as Map;
    expect(wire['fishName'], '阿白');
    expect(wire['ownerAlias'], '岛主');
    expect(wire.containsKey('localDraftGeneration'), isFalse);
  });
}
