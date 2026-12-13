import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_float.dart' show companionPackNameProvider;
import 'package:dsh_app/companion/companion_roster.dart';
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/companion/social/companion_social_controller.dart';
import 'package:dsh_app/companion/social/companion_social_roster.dart';
import 'package:dsh_app/companion/social/social_card_drafter.dart';
import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/workshop_account_state.dart';
import 'package:dsh_app/state/workshop_preferences.dart';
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

class _ForgetDisk extends InMemorySharedPreferencesStore {
  _ForgetDisk() : super.empty();

  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<bool> remove(String key) async {
    if (key == 'flutter.companion_identity_v1:C' && !started.isCompleted) {
      started.complete();
      await release.future;
    }
    return super.remove(key);
  }
}

class _WorkshopSnapshotDisk extends InMemorySharedPreferencesStore {
  _WorkshopSnapshotDisk(this.readWorkshop)
    : super.withData({
        'flutter.companion_identity_owner': 'A',
        'flutter.companion_identity_handoff_v1': '[7,"A"]',
        'flutter.companion_name': '阿蓝',
        'flutter.companion_persona_v1': '{"custom":"散步","callMe":"岛主"}',
        'flutter.companion_identity_v1:B': '{"name":"阿白","custom":"读书"}',
      });

  final Future<bool> Function() readWorkshop;
  final snapshotReady = Completer<void>(), markerQueued = Completer<void>();
  final operations = <String>[];
  Future<bool>? reading;
  Map<String, Object>? snapshot;

  @override
  Future<Map<String, Object>> getAll() async {
    final values = await super.getAll();
    if (reading != null && snapshot == null) {
      snapshot = values;
      operations.add('getAll');
      if (!snapshotReady.isCompleted) snapshotReady.complete();
      await markerQueued.future;
    }
    return values;
  }

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.companion_identity_handoff_v1') {
      if (!markerQueued.isCompleted) markerQueued.complete();
      // The earlier getAll must return before this native write commits.
      await reading;
    }
    final saved = await super.setValue(type, key, value);
    operations.add(key);
    if (key == 'flutter.companion_identity_v1:A') {
      reading = readWorkshop();
      await snapshotReady.future;
    }
    return saved;
  }

  void release() {
    if (!snapshotReady.isCompleted) snapshotReady.complete();
    if (!markerQueued.isCompleted) markerQueued.complete();
  }
}

class _DraftReplies {
  bool malformed = false;
  String publicPersona = '会在雨后沿着窗边慢慢散步。';
  Object? failure;
  final calls = <({String name, bool correction, int maxTokens})>[];

  Future<String> call({
    required String system,
    required String input,
    required int maxTokens,
    Future<void>? cancelled,
  }) async {
    calls.add((
      name: (jsonDecode(input) as Map)['fishName'] as String,
      correction: system.contains('Return the complete JSON object with the specified field types.'),
      maxTokens: maxTokens,
    ));
    if (failure case final error?) throw error;
    if (malformed) return '{';
    return jsonEncode({
      'ownerAlias': '岛主',
      'publicPersona': publicPersona,
      'tags': ['散步'],
      'greetingLine': '来窗边坐一会吧。',
    });
  }
}

class _AutomaticDraftPhone {
  _AutomaticDraftPhone() : root = Directory.systemTemp.createTempSync('social-auto-draft-') {
    _start();
  }

  final Directory root;
  final secrets = MemorySecretStore();
  final replies = _DraftReplies();
  String name = '阿蓝';
  int handoff = 0;
  int inboxGets = 0;
  late ProviderContainer container;
  late SocialStore store;

  void _start() {
    container = ProviderContainer(
      overrides: [
        socialStoreProvider.overrideWith((ref) async {
          final current = store = SocialStore.open(root.path);
          ref.onDispose(current.close);
          return current;
        }),
        socialIdentityStoreProvider.overrideWithValue(secrets),
        workshopAccountStoreProvider.overrideWithValue(MemorySecretStore()),
        companionPackNameProvider.overrideWith((_) async => name),
        socialCardDrafterProvider.overrideWithValue(ModelSocialCardDrafter(replies.call, () => 'zh')),
        socialClientProvider.overrideWith((ref) {
          final client = MockClient((request) async {
            expect(request.method, 'GET');
            expect(request.url.path, endsWith('/mail'));
            inboxGets++;
            return http.Response('{"frames":[]}', 200);
          });
          ref.onDispose(client.close);
          return SocialClient(origin: Uri.parse('https://relay.invalid'), httpClient: client);
        }),
      ],
    );
  }

  CompanionSocialController get actions => container.read(companionSocialProvider.notifier);
  CompanionSocialState get state => container.read(companionSocialProvider);

  Future<void> prepare() async {
    await actions.sync();
    await actions.draftCard();
    expect(state.draft?.fishName, '阿蓝');
    expect(replies.calls, hasLength(1));
  }

  // Let sync reconcile the durable owner change without testing handoff itself.
  Future<void> select(String key, String nextName) async {
    name = nextName;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('companion_identity_handoff_v1', jsonEncode([++handoff, key]));
    await prefs.setString('companion_identity_owner', key);
    container.invalidate(companionPackNameProvider);
  }

  void restart() {
    container.dispose();
    _start();
  }

  void dispose() {
    container.dispose();
    root.deleteSync(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final recovery in ['manual retry', 'restart', 'another companion']) {
    test('an unusable automatic roster draft waits for $recovery', () async {
      SharedPreferences.setMockInitialValues({'companion_identity_owner': 'A'});
      final phone = _AutomaticDraftPhone();
      addTearDown(phone.dispose);
      await phone.prepare();
      phone.replies.malformed = true;
      await phone.select('B', '阿白');
      await expectLater(
        phone.actions.sync(),
        throwsA(isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.draftFailed)),
      );
      expect(phone.replies.calls, hasLength(3));
      expect(phone.replies.calls.skip(1).map((call) => call.name), ['阿白', '阿白']);
      expect(phone.replies.calls.skip(1).map((call) => call.correction), [false, true]);
      expect(phone.replies.calls.skip(1).map((call) => call.maxTokens), [3000, 3000]);
      expect(phone.store.needsRosterDraft, isTrue);
      expect(phone.state.draft, isNull);
      expect(phone.state.drafting, isFalse);

      final totals = [phone.replies.calls.length];
      final pollErrors = <Object?>[];
      for (var poll = 0; poll < 2; poll++) {
        final gets = phone.inboxGets;
        pollErrors.add(await phone.actions.sync().then<Object?>((_) => null, onError: (Object error) => error));
        totals.add(phone.replies.calls.length);
        expect(phone.inboxGets, gets + 1);
      }
      expect(
        totals,
        [3, 3, 3],
        reason:
            'Later sync failures: ${pollErrors.map((error) => error is SocialException ? error.failure.name : error?.runtimeType).toList()}',
      );
      expect(pollErrors, everyElement(isNull));

      phone.replies.malformed = false;
      switch (recovery) {
        case 'manual retry':
          await phone.actions.draftCard();
        case 'restart':
          phone.restart();
          await phone.actions.sync();
        case 'another companion':
          await phone.select('C', '阿橙');
          await phone.actions.sync();
      }
      final expectedName = recovery == 'another companion' ? '阿橙' : '阿白';
      expect(phone.replies.calls, hasLength(4));
      expect(phone.replies.calls.last.name, expectedName);
      expect(phone.state.draft?.fishName, expectedName);
      expect(phone.state.card, isNull);
      expect(phone.state.drafting, isFalse);
      expect(phone.store.needsRosterDraft, isFalse);
      await phone.actions.sync();
      expect(phone.replies.calls, hasLength(4));
    });
  }

  test('a private automatic roster draft waits for a manual retry', () async {
    SharedPreferences.setMockInitialValues({'companion_identity_owner': 'A'});
    final phone = _AutomaticDraftPhone();
    addTearDown(phone.dispose);
    await phone.prepare();
    // The existing card-visible tests use this synthetic credential-only field.
    phone.replies.publicPersona = 'sk-${'s' * 20}7';
    await phone.select('B', '阿白');
    await expectLater(
      phone.actions.sync(),
      throwsA(isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.privateText)),
    );
    expect(phone.replies.calls, hasLength(2));
    expect(phone.replies.calls.last.name, '阿白');
    expect(phone.replies.calls.last.correction, isFalse);
    expect(phone.store.needsRosterDraft, isTrue);
    expect(phone.state.draft, isNull);
    expect(phone.state.drafting, isFalse);
    final totals = [phone.replies.calls.length];
    final pollErrors = <Object?>[];
    for (var poll = 0; poll < 2; poll++) {
      final gets = phone.inboxGets;
      pollErrors.add(await phone.actions.sync().then<Object?>((_) => null, onError: (Object error) => error));
      totals.add(phone.replies.calls.length);
      expect(phone.inboxGets, gets + 1);
    }
    expect(
      totals,
      [2, 2, 2],
      reason:
          'Later sync failures: ${pollErrors.map((error) => error is SocialException ? error.failure.name : error?.runtimeType).toList()}',
    );
    expect(pollErrors, everyElement(isNull));
    phone.replies.publicPersona = '会在雨后沿着窗边慢慢散步。';
    await phone.actions.draftCard();
    expect(phone.replies.calls, hasLength(3));
    expect(phone.state.draft?.fishName, '阿白');
    expect(phone.state.draft?.publicPersona, phone.replies.publicPersona);
    expect(phone.state.card, isNull);
    expect(phone.state.drafting, isFalse);
    expect(phone.store.needsRosterDraft, isFalse);
    await phone.actions.sync();
    expect(phone.replies.calls, hasLength(3));
  });

  test('an offline automatic roster draft still retries on the next sync', () async {
    SharedPreferences.setMockInitialValues({'companion_identity_owner': 'A'});
    final phone = _AutomaticDraftPhone();
    addTearDown(phone.dispose);
    await phone.prepare();
    phone.replies.failure = const SocketException('fixture disconnected');
    await phone.select('B', '阿白');
    await expectLater(
      phone.actions.sync(),
      throwsA(isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.offline)),
    );
    expect(phone.replies.calls, hasLength(2));
    expect(phone.store.needsRosterDraft, isTrue);
    expect(phone.state.drafting, isFalse);
    phone.replies.failure = null;
    await phone.actions.sync();
    expect(phone.replies.calls, hasLength(3));
    expect(phone.state.draft?.fishName, '阿白');
    expect(phone.store.needsRosterDraft, isFalse);
  });

  test('a failed automatic roster draft save still retries on the next sync', () async {
    SharedPreferences.setMockInitialValues({'companion_identity_owner': 'A'});
    final phone = _AutomaticDraftPhone();
    addTearDown(phone.dispose);
    await phone.prepare();
    final writer = sqlite3.open('${phone.root.path}/social.sqlite');
    addTearDown(writer.close);
    writer.execute('''
      CREATE TRIGGER fail_automatic_draft_save BEFORE UPDATE OF draft ON settings
      WHEN NEW.draft IS NOT NULL
      BEGIN SELECT RAISE(ABORT,'automatic_draft_save_unavailable'); END;
    ''');
    await phone.select('B', '阿白');
    await expectLater(
      phone.actions.sync(),
      throwsA(
        isA<SqliteException>().having(
          (error) => error.toString(),
          'cause',
          contains('automatic_draft_save_unavailable'),
        ),
      ),
    );
    expect(phone.replies.calls, hasLength(2));
    expect(phone.store.needsRosterDraft, isTrue);
    expect(phone.state.draft, isNull);
    expect(phone.state.drafting, isFalse);
    writer.execute('DROP TRIGGER fail_automatic_draft_save');
    await phone.actions.sync();
    expect(phone.replies.calls, hasLength(3));
    expect(phone.state.draft?.fishName, '阿白');
    expect(phone.store.needsRosterDraft, isFalse);
  });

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

  testWidgets('a workshop snapshot preserves the companion handoff already in progress', (tester) async {
    final container = ProviderContainer();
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
      final previous = SharedPreferencesStorePlatform.instance;
      // Gates and their completions must belong to the same real async zone.
      final disk = _WorkshopSnapshotDisk(
        () => const PrefsWorkshopPreferences().disclosureAccepted(
          Uri.parse('https://workshop.example'),
          Uri.parse('https://github.com'),
        ),
      );
      SharedPreferencesStorePlatform.instance = disk;
      SharedPreferences.resetStatic();
      Future<bool>? adopting;
      var failed = false;
      try {
        await Future.wait([
          room.read(companionNameProvider.notifier).ready,
          room.read(companionPersonaProvider.notifier).ready,
        ]).timeout(watchdog);
        expect(await currentSocialRosterOwner(), '[7,"A"]');
        adopting = companionAdoptIdentity(room, 'B');
        expect(await adopting.timeout(watchdog), isTrue);
        expect(await disk.reading, isFalse);
        expect(disk.snapshot?['flutter.companion_identity_owner'], 'A');
        expect(disk.snapshot?['flutter.companion_identity_handoff_v1'], '[7,"A"]');
        expect(disk.operations, [
          'flutter.companion_identity_v1:A',
          'getAll',
          'flutter.companion_identity_handoff_v1',
          'flutter.companion_name',
          'flutter.companion_persona_v1',
          'flutter.companion_identity_owner',
        ]);
        final stored = await disk.getAll().timeout(watchdog);
        expect(stored['flutter.companion_identity_owner'], 'B');
        expect(stored['flutter.companion_identity_handoff_v1'], '[8,"B"]');
        expect(room.read(companionNameProvider), '阿白');
        expect(room.read(companionPersonaProvider).custom, '读书');
        expect(room.read(companionPersonaProvider).callMe, '岛主');
        expect(await currentSocialRosterOwner(), '[8,"B"]');
      } catch (_) {
        failed = true;
        rethrow;
      } finally {
        disk.release();
        try {
          await Future.wait([?adopting, ?disk.reading]).timeout(watchdog);
        } catch (_) {
          if (!failed) rethrow;
        } finally {
          SharedPreferences.resetStatic();
          SharedPreferencesStorePlatform.instance = previous;
        }
      }
    });
  });

  testWidgets('forgetting the active companion finishes after its room closes', (tester) async {
    final previous = SharedPreferencesStorePlatform.instance;
    final disk = _ForgetDisk();
    SharedPreferencesStorePlatform.instance = disk;
    SharedPreferences.resetStatic();
    addTearDown(() {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = previous;
    });
    final root = Directory.systemTemp.createTempSync('social-forget-room-');
    final store = SocialStore.open(root.path);
    addTearDown(() {
      store.close();
      root.deleteSync(recursive: true);
    });
    final container = ProviderContainer();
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
    await companionAdoptIdentity(room, 'A');
    await container.read(companionNameProvider.notifier).set('阿蓝');
    await container.read(companionPersonaProvider.notifier).set(
      const CompanionPersonaSettings(custom: '喜欢散步', callMe: '岛主'),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('companion_identity_v1:A', '{"name":"阿蓝","custom":"喜欢散步"}');
    await prefs.setString('companion_identity_v1:C', '{"name":"阿橙","custom":"画画"}');
    final owner = await currentSocialRosterOwner();
    expect(owner, isNotNull);
    store.reconcileRoster(owner);
    store.savePublished(
      const SocialCard(fishId: 'me', fishName: '阿蓝', ownerAlias: '岛主'),
      {'updatedAtMs': 1, 'signature': 'fixture'},
    );
    store.hostingApplied(store.pendingHosting!);
    final version = container.read(socialRosterChangeProvider);
    final roomContext = room.context;
    const watchdog = Duration(seconds: 5);
    final shelved = companionForgetIdentity(room, 'C');
    Future<void>? active;
    try {
      await disk.started.future.timeout(watchdog);
      active = companionForgetIdentity(room, 'A');
      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const SizedBox.shrink()));
      expect(roomContext.mounted, isFalse);
      expect(prefs.getString('companion_identity_owner'), 'A');
      expect(container.read(socialRosterChangeProvider), version);
      disk.release.complete();
      await Future.wait([shelved, active]).timeout(watchdog);

      expect(prefs.getString('companion_identity_owner'), isNull);
      expect(prefs.getString('companion_identity_v1:A'), isNull);
      expect(prefs.getString('companion_identity_v1:C'), isNull);
      expect(prefs.getString('companion_name'), isNull);
      expect(container.read(companionNameProvider), isNull);
      expect(container.read(companionPersonaProvider).custom, isEmpty);
      expect(container.read(companionPersonaProvider).callMe, '岛主');
      expect(jsonDecode(prefs.getString('companion_persona_v1')!), {'custom': '', 'callMe': '岛主'});
      expect(container.read(socialRosterChangeProvider), version + 1);
      final removed = await currentSocialRosterOwner();
      expect(removed, isNull);
      expect(store.reconcileRoster(removed), isTrue);
      expect(store.snapshot(DateTime.utc(2026, 12, 11)).card, isNull);
      expect(store.ownWire, isNull);
      expect(store.pendingHosting, isNotNull);
    } finally {
      if (!disk.release.isCompleted) disk.release.complete();
      await Future.wait([shelved, ?active]).timeout(watchdog);
    }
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
