import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/companion/social/companion_social_controller.dart';
import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

// Use the host's IANA rules in one live controller. These two locations have
// the same current offset after Denver's autumn transition, but different
// midnight instants. Restore the process setting before another test runs.
void _setTimeZone(String? name) {
  final library = DynamicLibrary.process();
  final allocate = library.lookupFunction<Pointer<Uint8> Function(IntPtr), Pointer<Uint8> Function(int)>('malloc');
  final free = library.lookupFunction<Void Function(Pointer<Uint8>), void Function(Pointer<Uint8>)>('free');
  final set = library
      .lookupFunction<
        Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Int32),
        int Function(Pointer<Uint8>, Pointer<Uint8>, int)
      >('setenv');
  final unset = library.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('unsetenv');
  final refresh = library.lookupFunction<Void Function(), void Function()>('tzset');
  Pointer<Uint8> string(String text) {
    final bytes = utf8.encode('$text\u0000');
    final pointer = allocate(bytes.length);
    pointer.asTypedList(bytes.length).setAll(0, bytes);
    return pointer;
  }

  final key = string('TZ');
  final value = name == null ? nullptr.cast<Uint8>() : string(name);
  try {
    expect(name == null ? unset(key) : set(key, value, 1), 0);
    refresh();
  } finally {
    free(key);
    free(value);
  }
}

(int, int, int) _dateParts(DateTime at) => (at.year, at.month, at.day);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  for (final (before, day) in [
    ('America/Denver', 1),
    ('America/Phoenix', 1),
    ('America/Denver', 2),
    ('America/Phoenix', 2),
  ]) {
    final after = before == 'America/Denver' ? 'America/Phoenix' : 'America/Denver';
    final initialCount = day == 1 && before == 'America/Denver' ? 1 : 0;
    final finalCount = day == 1 ? 1 - initialCount : 0;
    test('an unchanged journal follows local dates from $before to $after on November $day', () async {
      final originalZone = Platform.environment['TZ'];
      addTearDown(() => _setTimeZone(originalZone));
      _setTimeZone(before);
      SharedPreferences.setMockInitialValues({});
      final now = DateTime.utc(2026, 11, day, 18);
      final visitedAt = DateTime.utc(2026, 11, 1, 6, 30);
      final secrets = MemorySecretStore();
      final self = await SocialIdentity.load(secrets);
      final peer = await SocialIdentity.load(MemorySecretStore());
      const codec = SocialCardCodec();
      final own = await codec.sign(
        SocialCard(fishId: self.fishId, fishName: '小鱼', ownerAlias: '屋主'),
        self,
        updatedAtMs: now.millisecondsSinceEpoch,
      );
      final friend = await codec.sign(
        SocialCard(fishId: peer.fishId, fishName: '小鲸', ownerAlias: '邻居'),
        peer,
        updatedAtMs: now.millisecondsSinceEpoch,
      );
      final store = SocialStore(sqlite3.openInMemory());
      addTearDown(store.close);
      store.savePublished(own.card, own.json);
      store.addNeighbor(friend.card, friend.json, visitedAt);
      store.finishVisit(
        VisitPostcard(
          id: 'completed-before-the-zone-change',
          kind: PostcardKind.sent,
          guest: own.card,
          host: friend.card,
          at: visitedAt,
          report: '聊了会儿天。',
          guestGift: '茶',
          hostGift: '贝壳',
        ),
        Uint8List.fromList([1]),
      );
      final transport = MockClient((request) async {
        final body = request.method == 'GET' && request.url.path.endsWith('/mail') ? '{"frames":[]}' : '{}';
        return http.Response(body, request.method == 'POST' && request.url.path.endsWith('/mail') ? 202 : 200);
      });
      addTearDown(transport.close);
      final container = ProviderContainer(
        overrides: [
          socialIdentityStoreProvider.overrideWithValue(secrets),
          socialStoreProvider.overrideWith((_) async => store),
          socialNowProvider.overrideWithValue(() => now),
          socialClientProvider.overrideWithValue(
            SocialClient(origin: Uri.parse('https://worker.invalid'), httpClient: transport, now: () => now),
          ),
        ],
      );
      addTearDown(container.dispose);
      if (day == 2) binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final controller = container.read(companionSocialProvider.notifier);
      await controller.sync();
      final initial = container.read(companionSocialProvider);
      final revision = store.revision;
      expect(initial.neighbors.single.visitsToday, initialCount);
      expect(now.toLocal().timeZoneOffset, const Duration(hours: -7));
      await controller.sync();
      expect(container.read(companionSocialProvider), same(initial));

      final initialDay = SocialStore.localDay(now);
      if (day == 2) {
        for (final phase in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
          binding.handleAppLifecycleStateChanged(phase);
        }
      }
      _setTimeZone(after);
      if (day == 2) {
        // Today's bounds can agree while the same historical instant changes date.
        expect(SocialStore.localDay(now), initialDay);
        for (final phase in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
          binding.handleAppLifecycleStateChanged(phase);
        }
      }
      expect(now.toLocal().timeZoneOffset, const Duration(hours: -7));
      final fresh = store.snapshot(now);
      expect(fresh.neighbors.single.visitsToday, finalCount);
      expect(store.revision, revision);
      await controller.sync();
      final refreshed = container.read(companionSocialProvider);
      expect(refreshed.neighbors.single.visitsToday, finalCount);
      expect(refreshed.postcards.single.id, 'completed-before-the-zone-change');
      expect(_dateParts(refreshed.postcards.single.at), _dateParts(fresh.postcards.single.at));
      expect(_dateParts(refreshed.neighbors.single.pairedAt), _dateParts(fresh.neighbors.single.pairedAt));
      expect(_dateParts(refreshed.neighbors.single.lastVisitAt!), _dateParts(fresh.neighbors.single.lastVisitAt!));
      await controller.sync();
      expect(container.read(companionSocialProvider), same(refreshed));

      if (day == 1) {
        _setTimeZone(before);
        await controller.sync();
        expect(container.read(companionSocialProvider).neighbors.single.visitsToday, initialCount);
        expect(store.revision, revision);
      }
    }, skip: !Platform.isLinux && !Platform.isMacOS);
  }
}
