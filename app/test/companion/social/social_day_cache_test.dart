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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final before in ['America/Denver', 'America/Phoenix']) {
    final after = before == 'America/Denver' ? 'America/Phoenix' : 'America/Denver';
    final initialCount = before == 'America/Denver' ? 1 : 0;
    final finalCount = 1 - initialCount;
    test('an unchanged journal follows the local day when moving from $before to $after', () async {
      final originalZone = Platform.environment['TZ'];
      addTearDown(() => _setTimeZone(originalZone));
      _setTimeZone(before);
      SharedPreferences.setMockInitialValues({});
      final now = DateTime.utc(2026, 11, 1, 18);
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
      final controller = container.read(companionSocialProvider.notifier);
      await controller.sync();
      final initial = container.read(companionSocialProvider);
      final revision = store.revision;
      expect(initial.neighbors.single.visitsToday, initialCount);
      expect(now.toLocal().timeZoneOffset, const Duration(hours: -7));
      await controller.sync();
      expect(container.read(companionSocialProvider), same(initial));

      _setTimeZone(after);
      expect(now.toLocal().timeZoneOffset, const Duration(hours: -7));
      expect(store.snapshot(now).neighbors.single.visitsToday, finalCount);
      expect(store.revision, revision);
      await controller.sync();
      final refreshed = container.read(companionSocialProvider);
      expect(refreshed.neighbors.single.visitsToday, finalCount);
      expect(refreshed.postcards.single.id, 'completed-before-the-zone-change');
      await controller.sync();
      expect(container.read(companionSocialProvider), same(refreshed));

      _setTimeZone(before);
      await controller.sync();
      expect(container.read(companionSocialProvider).neighbors.single.visitsToday, initialCount);
      expect(store.revision, revision);
    }, skip: !Platform.isLinux && !Platform.isMacOS);
  }
}
