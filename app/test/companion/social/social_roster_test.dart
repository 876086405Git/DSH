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
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';

class _Drafter implements SocialCardDrafter {
  final variants = <int>[];
  Completer<void>? wait;
  final started = Completer<void>();

  @override
  Future<SocialCard> draft({required SocialCard base, required String persona, required int variant}) async {
    variants.add(variant);
    final gate = wait;
    if (gate != null) {
      wait = null;
      started.complete();
      await gate.future;
    }
    return base.copyWith(publicPersona: '在雨中散步');
  }
}

class _HandoffDisk extends InMemorySharedPreferencesStore {
  _HandoffDisk() : super.empty();

  bool rejectNameRemoval = false;

  @override
  Future<bool> remove(String key) {
    if (key == 'flutter.companion_name' && rejectNameRemoval) {
      rejectNameRemoval = false;
      return Future.value(false);
    }
    return super.remove(key);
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

  for (final waitForName in [true, false]) {
    for (final interrupted in [true, false]) {
      final waitingFor = waitForName ? 'its pack name' : 'its model result';
      final outcome = interrupted ? 'stops after an unreconciled handoff' : 'survives a sharing preference change';
      testWidgets('a draft waiting for $waitingFor $outcome', (tester) async {
        final previous = SharedPreferencesStorePlatform.instance;
        final disk = _HandoffDisk();
        SharedPreferencesStorePlatform.instance = disk;
        SharedPreferences.resetStatic();
        addTearDown(() {
          SharedPreferences.resetStatic();
          SharedPreferencesStorePlatform.instance = previous;
        });

        final root = Directory.systemTemp.createTempSync('social-draft-resumption-');
        final store = SocialStore.open(root.path);
        final db = sqlite3.open('${root.path}/social.sqlite', mode: OpenMode.readOnly);
        addTearDown(() {
          db.close();
          store.close();
          root.deleteSync(recursive: true);
        });
        int variant() => db.select('SELECT draft_variant FROM settings').single['draft_variant'] as int;
        final client = MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, endsWith('/mail'));
          return http.Response('{"frames":[]}', 200);
        });
        addTearDown(client.close);
        late final _Drafter drafter;
        late final Completer<void> readingName;
        late final Completer<String?> name;
        final container = ProviderContainer(
          overrides: [
            socialStoreProvider.overrideWith((_) async => store),
            socialIdentityStoreProvider.overrideWithValue(MemorySecretStore()),
            workshopAccountStoreProvider.overrideWithValue(MemorySecretStore()),
            companionPackNameProvider.overrideWith((_) {
              if (!readingName.isCompleted) readingName.complete();
              return name.future;
            }),
            socialCardDrafterProvider.overrideWith((_) => drafter),
            socialClientProvider.overrideWithValue(
              SocialClient(origin: Uri.parse('https://relay.invalid'), httpClient: client),
            ),
          ],
        );
        addTearDown(container.dispose);
        late WidgetRef room;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: Consumer(
              builder: (context, ref, _) {
                room = ref;
                return const SizedBox.shrink();
              },
            ),
          ),
        );

        await tester.runAsync(() async {
          const watchdog = Duration(seconds: 5);
          drafter = _Drafter();
          readingName = Completer<void>();
          name = Completer<String?>();
          final releaseModel = Completer<void>();
          expect(await companionAdoptIdentity(room, 'A').timeout(watchdog), isFalse);
          expect(await currentSocialRosterOwner(), isNotNull);
          if (!waitForName) {
            await room.read(companionNameProvider.notifier).set('阿蓝');
            drafter.wait = releaseModel;
          }
          final actions = room.read(companionSocialProvider.notifier);
          await actions.sync().timeout(watchdog);
          expect(room.read(companionSocialProvider).draft, isNull);
          expect(room.read(companionSocialProvider).sharePulse, isTrue);
          expect((drafter.variants.length, variant()), (0, 0));
          final generation = store.rosterGeneration;
          final epoch = room.read(socialRosterChangeProvider);
          final pending = actions.draftCard().then<Object?>((_) => null, onError: (Object error) => error);
          try {
            await (waitForName ? readingName.future : drafter.started.future).timeout(watchdog);
            expect(room.read(companionSocialProvider).drafting, isTrue);
            final alreadyStarted = waitForName ? 0 : 1;
            expect((drafter.variants.length, variant()), (alreadyStarted, alreadyStarted));
            if (interrupted) {
              disk.rejectNameRemoval = true;
              expect(await companionAdoptIdentity(room, 'B').timeout(watchdog), isFalse);
              expect(disk.rejectNameRemoval, isFalse);
              expect(await currentSocialRosterOwner(), isNull);
              expect(room.read(socialRosterChangeProvider), epoch);
              // No controller action observes this durable handoff before resumption.
              expect(store.rosterGeneration, generation);
            } else {
              await actions.setSharePulse(false).timeout(watchdog);
              expect(room.read(companionSocialProvider).sharePulse, isFalse);
              expect(store.rosterGeneration, generation);
            }
            if (waitForName) {
              name.complete('阿蓝');
            } else {
              releaseModel.complete();
            }
            expect(await pending.timeout(watchdog), isNull);
            final saved = store.snapshot(DateTime(2026, 12, 9));
            final current = room.read(companionSocialProvider);
            expect(current.drafting, isFalse);
            if (interrupted) {
              expect((drafter.variants.length, variant()), (alreadyStarted, alreadyStarted));
              expect(saved.draft, isNull);
              expect(current.draft, isNull);
            } else {
              expect((drafter.variants.length, variant()), (1, 1));
              expect(saved.draft?.fishName, '阿蓝');
              expect(current.draft?.fishName, '阿蓝');
              expect(saved.sharePulse, isFalse);
              expect(store.rosterGeneration, generation);
            }
          } finally {
            if (!name.isCompleted) name.complete('阿蓝');
            if (!releaseModel.isCompleted) releaseModel.complete();
            await pending.timeout(watchdog);
          }
        });
      });
    }
  }

  testWidgets('a late draft stays withdrawn after the room reconciles an incomplete handoff', (tester) async {
    final previous = SharedPreferencesStorePlatform.instance;
    final disk = _HandoffDisk();
    SharedPreferencesStorePlatform.instance = disk;
    SharedPreferences.resetStatic();
    addTearDown(() {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = previous;
    });

    final root = Directory.systemTemp.createTempSync('social-draft-handoff-');
    final store = SocialStore.open(root.path);
    addTearDown(() {
      store.close();
      root.deleteSync(recursive: true);
    });
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, endsWith('/mail'));
      return http.Response('{"frames":[]}', 200);
    });
    addTearDown(client.close);
    late final _Drafter drafter;
    final container = ProviderContainer(
      overrides: [
        socialStoreProvider.overrideWith((_) async => store),
        socialIdentityStoreProvider.overrideWithValue(MemorySecretStore()),
        workshopAccountStoreProvider.overrideWithValue(MemorySecretStore()),
        socialCardDrafterProvider.overrideWith((_) => drafter),
        socialClientProvider.overrideWithValue(
          SocialClient(origin: Uri.parse('https://relay.invalid'), httpClient: client),
        ),
      ],
    );
    addTearDown(container.dispose);
    late WidgetRef room;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            room = ref;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    await tester.runAsync(() async {
      // Both model gates must deliver their completions in this real async zone.
      drafter = _Drafter();
      await companionAdoptIdentity(room, 'A');
      await room.read(companionNameProvider.notifier).set('阿蓝');
      final actions = room.read(companionSocialProvider.notifier);
      await actions.sync();
      await actions.draftCard();
      expect(room.read(companionSocialProvider).draft?.fishName, '阿蓝');
      final generation = store.rosterGeneration;
      final epoch = room.read(socialRosterChangeProvider);
      final release = drafter.wait = Completer<void>();
      final oldDraft = actions.draftCard();
      const watchdog = Duration(seconds: 5);
      try {
        await drafter.started.future.timeout(watchdog);
        disk.rejectNameRemoval = true;
        expect(await companionAdoptIdentity(room, 'B').timeout(watchdog), isFalse);
        expect(disk.rejectNameRemoval, isFalse);
        expect(await currentSocialRosterOwner(), isNull);
        expect(room.read(socialRosterChangeProvider), epoch);
        await actions.sync().timeout(watchdog);
        expect(store.rosterGeneration, generation + 1);
        expect(room.read(companionSocialProvider).draft, isNull);
      } finally {
        release.complete();
        await oldDraft.timeout(watchdog);
      }

      expect(store.snapshot(DateTime(2026, 12, 9)).draft, isNull);
      expect(room.read(companionSocialProvider).draft, isNull);
    });
  });

  testWidgets('a reconciled handoff skips a draft still waiting for its pack name', (tester) async {
    final previous = SharedPreferencesStorePlatform.instance;
    final disk = _HandoffDisk();
    SharedPreferencesStorePlatform.instance = disk;
    SharedPreferences.resetStatic();
    addTearDown(() {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = previous;
    });

    final root = Directory.systemTemp.createTempSync('social-draft-pack-name-');
    final store = SocialStore.open(root.path);
    final db = sqlite3.open('${root.path}/social.sqlite', mode: OpenMode.readOnly);
    addTearDown(() {
      db.close();
      store.close();
      root.deleteSync(recursive: true);
    });
    int variant() => db.select('SELECT draft_variant FROM settings').single['draft_variant'] as int;
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, endsWith('/mail'));
      return http.Response('{"frames":[]}', 200);
    });
    addTearDown(client.close);
    final drafter = _Drafter();
    late final Completer<void> readingName;
    late final Completer<String?> name;
    late WidgetRef room;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          socialStoreProvider.overrideWith((_) async => store),
          socialIdentityStoreProvider.overrideWithValue(MemorySecretStore()),
          workshopAccountStoreProvider.overrideWithValue(MemorySecretStore()),
          companionPackNameProvider.overrideWith((_) {
            if (!readingName.isCompleted) readingName.complete();
            return name.future;
          }),
          socialCardDrafterProvider.overrideWithValue(drafter),
          socialClientProvider.overrideWithValue(
            SocialClient(origin: Uri.parse('https://relay.invalid'), httpClient: client),
          ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            room = ref;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    await tester.runAsync(() async {
      const watchdog = Duration(seconds: 5);
      readingName = Completer<void>();
      name = Completer<String?>();
      await companionAdoptIdentity(room, 'A').timeout(watchdog);
      expect(await currentSocialRosterOwner(), isNotNull);
      expect(room.read(companionNameProvider), isNull);
      final actions = room.read(companionSocialProvider.notifier);
      await actions.sync().timeout(watchdog);
      final generation = store.rosterGeneration;
      final epoch = room.read(socialRosterChangeProvider);

      final oldDraft = actions.draftCard();
      try {
        await readingName.future.timeout(watchdog);
        expect(room.read(companionSocialProvider).drafting, isTrue);
        expect((drafter.variants.length, variant()), (0, 0));
        disk.rejectNameRemoval = true;
        expect(await companionAdoptIdentity(room, 'B').timeout(watchdog), isFalse);
        expect(disk.rejectNameRemoval, isFalse);
        expect(await currentSocialRosterOwner(), isNull);
        expect(room.read(socialRosterChangeProvider), epoch);
        await actions.sync().timeout(watchdog);
        expect(store.rosterGeneration, generation + 1);
        expect(room.read(companionSocialProvider).drafting, isFalse);
        expect((drafter.variants.length, variant()), (0, 0));
      } finally {
        name.complete('阿蓝');
        await oldDraft.timeout(watchdog);
      }
      expect(store.snapshot(DateTime(2026, 12, 9)).draft, isNull);
      expect(room.read(companionSocialProvider).draft, isNull);
      expect((drafter.variants.length, variant()), (0, 0));
    });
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
