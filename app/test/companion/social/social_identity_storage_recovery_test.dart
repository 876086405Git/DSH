import 'dart:io';

import 'package:dsh_app/companion/social/companion_social_controller.dart';
import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_mail.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final now = DateTime(2026, 12, 10, 10);
  late Directory root;
  late File legacy;
  late MemorySecretStore oldKeys;
  late SocialIdentity oldIdentity;
  late SocialCard neighbor;
  late MockClient client;
  late List<http.Request> requests;

  ProviderContainer open(MemorySecretStore keys) => ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      socialIdentityStoreProvider.overrideWithValue(keys),
      socialNowProvider.overrideWithValue(() => now),
      socialClientProvider.overrideWithValue(
        SocialClient(origin: Uri.parse('https://worker.invalid'), httpClient: client),
      ),
    ],
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('social-identity-recovery-');
    final dir = Directory('${root.path}/companion')..createSync();
    legacy = File('${dir.path}/social.sqlite');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      paths,
      (call) async => switch (call.method) {
        'getApplicationSupportDirectory' => root.path,
        _ => throw StateError('Unexpected path method ${call.method}'),
      },
    );
    requests = [];
    client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET') return http.Response('{"frames":[]}', 200);
      return http.Response('', 204);
    });
    oldKeys = MemorySecretStore();
    oldIdentity = await SocialIdentity.load(oldKeys);
    final peer = await SocialIdentity.load(MemorySecretStore());
    final own = SocialCard(fishId: oldIdentity.fishId, fishName: '小蓝', ownerAlias: '岛主');
    neighbor = SocialCard(fishId: peer.fishId, fishName: '小鲸', ownerAlias: '屋主');
    const codec = SocialCardCodec();
    final ownWire = await codec.sign(own, oldIdentity, updatedAtMs: now.millisecondsSinceEpoch);
    final peerWire = await codec.sign(neighbor, peer, updatedAtMs: now.millisecondsSinceEpoch);
    final store = SocialStore.open(dir.path);
    try {
      store.bindIdentity(oldIdentity.fishId);
      store.savePublished(own, ownWire.json);
      store.hostingApplied(store.pendingHosting!);
      store.addNeighbor(neighbor, peerWire.json, now);
      store.setPace(const SocialPace(pace: VisitPace.weekly));
      store.setSharePulse(false);
      store.finishVisit(
        VisitPostcard(
          id: 'saved-visit',
          kind: PostcardKind.sent,
          guest: own,
          host: neighbor,
          at: now,
          report: '在邻居家喝了茶。',
          guestGift: '茶',
          hostGift: '石子',
          read: true,
          kept: true,
        ),
        sealSocialMail(
          self: oldIdentity,
          from: ownWire,
          to: peerWire,
          kind: 'postcard',
          at: now.millisecondsSinceEpoch,
          body: {
            'id': 'saved-visit',
            'at': now.millisecondsSinceEpoch,
            'reportForHostOwner': '邻居来喝了茶。',
            'guestGift': '茶',
            'hostGift': '石子',
            'transcript': <Object?>[],
          },
        ),
      );
    } finally {
      store.close();
    }
  });

  tearDown(() {
    client.close();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    root.deleteSync(recursive: true);
  });

  test('lost keys open a fresh space and restoring the old keys restores its journal', () async {
    final original = legacy.readAsBytesSync();
    final newKeys = MemorySecretStore();
    var container = open(newKeys);
    try {
      var controller = container.read(companionSocialProvider.notifier);
      await controller.sync();
      final replacement = await container.read(socialIdentityProvider.future);
      expect(replacement.fishId, isNot(oldIdentity.fishId));
      final state = container.read(companionSocialProvider);
      expect(state.ready, isTrue);
      expect(state.card, isNull);
      expect(state.neighbors, isEmpty);
      expect(state.postcards, isEmpty);
      expect(state.pace.pace, VisitPace.manual);
      expect(state.sharePulse, isTrue);
      expect(requests, isNotEmpty);
      expect(
        requests.every((r) => r.method == 'GET' && r.url.path == '/api/fish/v1/${replacement.fishId}/mail'),
        isTrue,
      );
      await controller.setPace(const SocialPace(pace: VisitPace.custom, customDays: 5));

      container.dispose();
      container = open(newKeys);
      controller = container.read(companionSocialProvider.notifier);
      await controller.sync();
      expect((await container.read(socialIdentityProvider.future)).fishId, replacement.fishId);
      expect(container.read(companionSocialProvider).pace.customDays, 5);
      expect(legacy.readAsBytesSync(), original);

      container.dispose();
      requests.clear();
      container = open(oldKeys);
      controller = container.read(companionSocialProvider.notifier);
      await controller.sync();
      final restored = container.read(companionSocialProvider);
      expect(restored.card!.fishId, oldIdentity.fishId);
      expect(restored.neighbors.single.card.fishId, neighbor.fishId);
      expect(restored.neighbors.single.visitsToday, 1);
      expect(restored.postcards.single.id, 'saved-visit');
      expect(restored.postcards.single.kept, isTrue);
      expect(restored.pace.pace, VisitPace.weekly);
      expect(restored.sharePulse, isFalse);
      expect(requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/mail')), hasLength(1));
    } finally {
      container.dispose();
    }
  });

  test('a different identity leaves an older live database connection and its write lock alone', () async {
    final writer = sqlite3.open(legacy.path);
    writer.execute('BEGIN IMMEDIATE');
    final container = open(MemorySecretStore());
    try {
      await container.read(companionSocialProvider.notifier).sync();
      expect(container.read(companionSocialProvider).ready, isTrue);
      expect(container.read(companionSocialProvider).neighbors, isEmpty);
      expect(writer.autocommit, isFalse);
      expect(writer.select('SELECT owner_fish FROM roster').single['owner_fish'], oldIdentity.fishId);
      writer.execute('UPDATE settings SET days=7');
      writer.execute('COMMIT');
      expect(writer.select('SELECT COUNT(*) AS n FROM postcards').single['n'], 1);
      expect(writer.select('SELECT COUNT(*) AS n FROM outbox').single['n'], 1);
    } finally {
      container.dispose();
      if (!writer.autocommit) writer.execute('ROLLBACK');
      writer.close();
    }
  });

  test('a legacy journal without a roster binding still belongs to its signed card', () async {
    final db = sqlite3.open(legacy.path);
    db.execute('DROP TABLE roster');
    db.close();
    final original = legacy.readAsBytesSync();
    var container = open(MemorySecretStore());
    try {
      await container.read(companionSocialProvider.notifier).sync();
      expect(container.read(companionSocialProvider).card, isNull);
      expect(container.read(companionSocialProvider).postcards, isEmpty);
      expect(legacy.readAsBytesSync(), original);
      container.dispose();
      container = open(oldKeys);
      await container.read(companionSocialProvider.notifier).sync();
      expect(container.read(companionSocialProvider).card!.fishId, oldIdentity.fishId);
      expect(container.read(companionSocialProvider).postcards.single.id, 'saved-visit');
    } finally {
      container.dispose();
    }
  });

  test('a damaged database is reported without silently opening an empty replacement', () async {
    legacy.writeAsStringSync('damaged local database');
    final original = legacy.readAsBytesSync();
    final container = open(MemorySecretStore());
    try {
      await expectLater(container.read(companionSocialProvider.notifier).sync(), throwsA(isA<SqliteException>()));
      expect(container.read(companionSocialProvider).ready, isFalse);
      expect(requests, isEmpty);
      expect(legacy.readAsBytesSync(), original);
      expect(legacy.parent.listSync().whereType<File>().map((f) => f.uri.pathSegments.last), ['social.sqlite']);
    } finally {
      container.dispose();
    }
  });

  for (final field in ['owner_fish', 'wire']) {
    test('invalid stored $field cannot claim or bypass an existing journal', () async {
      final db = sqlite3.open(legacy.path);
      if (field == 'owner_fish') {
        db.execute("UPDATE roster SET owner_fish='invalid-owner'");
      } else {
        db.execute('UPDATE roster SET owner_fish=NULL');
        db.execute("UPDATE settings SET wire='{}'");
      }
      db.close();
      final original = legacy.readAsBytesSync();
      final container = open(MemorySecretStore());
      try {
        await expectLater(container.read(companionSocialProvider.notifier).sync(), throwsFormatException);
        expect(container.read(companionSocialProvider).ready, isFalse);
        expect(requests, isEmpty);
        expect(legacy.readAsBytesSync(), original);
        expect(legacy.parent.listSync().whereType<File>().map((f) => f.uri.pathSegments.last), ['social.sqlite']);
      } finally {
        container.dispose();
      }
    });
  }
}
