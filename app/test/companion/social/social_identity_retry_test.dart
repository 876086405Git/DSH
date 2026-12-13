import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/secrets/secure_storage.dart';
import 'package:dsh_app/state/credential_recovery.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/stargazer_verify_state.dart';
import 'package:dsh_app/whale_island/whale_island_client.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// These saved synthetic seeds match test/fixtures/social/fish_card_v2.json.
const _fishId = 'd7a11e555b7954378658';

final class _ReadUnavailable implements Exception {
  const _ReadUnavailable();
}

final class _IdentityStore extends MemorySecretStore {
  _IdentityStore()
    : super({
        socialIdentityKey: jsonEncode({
          'ed25519': encodeSocialBase64(List.generate(32, (i) => i)),
          'x25519': encodeSocialBase64(List.generate(32, (i) => i + 32)),
        }),
      });

  bool unavailable = true;
  int writes = 0, deletes = 0;

  @override
  Future<String?> read(String key) async {
    if (unavailable) {
      throw const _ReadUnavailable();
    }
    return super.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    writes++;
    await super.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    deletes++;
    await super.delete(key);
  }
}

final class _EmptySettings extends SettingsController {
  @override
  AppSettings build() => const AppSettings(loaded: true);

  @override
  Future<void> reloadCredentials() async {}
}

final class _IdentityFailure extends ProviderObserver {
  final reached = Completer<void>();

  @override
  void didUpdateProvider(ProviderObserverContext context, Object? previousValue, Object? newValue) {
    if (context.provider == socialIdentityProvider &&
        newValue is AsyncValue<SocialIdentity> &&
        newValue.hasError &&
        !reached.isCompleted) {
      reached.complete();
    }
  }
}

// Supply an actual Ref without another FutureProvider caching the claim result.
final _claimEntryProvider = Provider<Future<WhaleIslandClaimResult> Function()>((ref) {
  return () => ref.read(whaleIslandClaimProvider)(ref, 'fixture-token');
});

const _dna = WhaleIslandDna(
  theme: WhaleIslandTheme.forestLetter,
  layout: WhaleIslandLayout.windowDesk,
  windowStyle: WhaleIslandWindowStyle.bayLattice,
  whalePalette: WhaleIslandWhalePalette.matchaMint,
  whaleAccessory: WhaleIslandWhaleAccessory.sproutLeaf,
  accentPalette: WhaleIslandAccentPalette.sageLinen,
  plantStyle: WhaleIslandPlantStyle.oliveTree,
  heroProp: WhaleIslandHeroProp.brassTelescope,
  defaultMood: WhaleIslandMood.morning,
);

void _expectPreserved(_IdentityStore source, String saved) {
  expect(source.values, {socialIdentityKey: saved});
  expect(source.writes, 0);
  expect(source.deletes, 0);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('identity-retry-');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      paths,
      (call) async => switch (call.method) {
        'getApplicationSupportDirectory' => root.path,
        _ => throw StateError('Unexpected path method ${call.method}'),
      },
    );
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    root.deleteSync(recursive: true);
  });

  test('a failed identity read completes the unwatched future', () async {
    final source = _IdentityStore();
    final saved = source.values[socialIdentityKey]!;
    final observer = _IdentityFailure();
    final container = ProviderContainer(
      // Bound a regression's retry without waiting for real backoff.
      retry: (count, _) => count < 1 ? Duration.zero : null,
      observers: [observer],
      overrides: [socialIdentityStoreProvider.overrideWithValue(source)],
    );
    try {
      var completed = false;
      Object? failure;
      unawaited(
        container
            .read(socialIdentityProvider.future)
            .then<void>(
              (_) => completed = true,
              onError: (Object error) {
                completed = true;
                failure = error;
              },
            ),
      );
      await observer.reached.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(Duration.zero);
      await container.pump();
      expect(completed, isTrue);
      expect(failure, isA<_ReadUnavailable>());
      _expectPreserved(source, saved);
    } finally {
      container.dispose();
    }
  });

  test('the same controller retries identity loading after a read failure', () async {
    final source = _IdentityStore();
    final saved = source.values[socialIdentityKey]!;
    var gets = 0;
    final httpClient = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/fish/v1/$_fishId/mail');
      gets++;
      return http.Response('{"frames":[]}', 200);
    });
    final container = ProviderContainer(
      // Isolate retry of a completed error from the pending-future case.
      retry: (_, _) => null,
      overrides: [
        socialIdentityStoreProvider.overrideWithValue(source),
        socialClientProvider.overrideWithValue(
          SocialClient(origin: Uri.parse('https://worker.invalid'), httpClient: httpClient),
        ),
      ],
    );
    try {
      final controller = container.read(companionSocialProvider.notifier);
      await expectLater(controller.sync(), throwsA(isA<_ReadUnavailable>()));
      expect(gets, 0);
      source.unavailable = false;

      await controller.sync().timeout(const Duration(seconds: 5));
      expect(container.read(companionSocialProvider).ready, isTrue);
      expect(gets, 1);
      _expectPreserved(source, saved);
    } finally {
      container.dispose();
      httpClient.close();
    }
  });

  test('credential recovery retires an invitation waiting on old hosting', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final source = _IdentityStore()..unavailable = false;
    final oldPutEntered = Completer<void>();
    final releaseOldPut = Completer<void>();
    var puts = 0;
    final httpClient = MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/mail')) {
        return http.Response('{"frames":[]}', 200);
      }
      expect(request.method, 'PUT');
      expect(request.url.path, '/api/fish/v1/$_fishId/card');
      if (++puts == 1) return http.Response('{"error":"internal"}', 503);
      oldPutEntered.complete();
      await releaseOldPut.future;
      return http.Response('', 204);
    });
    const vault = MethodChannel('dsh/secrets');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(vault, (call) async {
      expect(call.method, 'recover');
      expect(call.arguments, {'confirmed': true});
      source.values.clear();
      return null;
    });
    final container = ProviderContainer(
      overrides: [
        socialIdentityStoreProvider.overrideWithValue(source),
        socialClientProvider.overrideWithValue(
          SocialClient(origin: Uri.parse('https://worker.invalid'), httpClient: httpClient),
        ),
        credentialStorageProvider.overrideWithValue(const AppSecureStorage.forPlatform('ohos')),
        settingsProvider.overrideWith(_EmptySettings.new),
      ],
    );
    final subscription = container.listen(companionSocialProvider, (_, _) {});
    try {
      final controller = container.read(companionSocialProvider.notifier);
      await controller.sync();
      await expectLater(
        controller.publishCard(const SocialCard(fishId: _fishId, fishName: '小鱼', ownerAlias: '屋主')),
        throwsA(isA<SocialException>()),
      );
      final invitation = controller.createInvite();
      await oldPutEntered.future.timeout(const Duration(seconds: 5));

      await container.read(credentialRecoveryProvider).recover();
      container.read(companionSocialProvider); // Rebuild while the old PUT is still pending.
      releaseOldPut.complete();
      expect(await invitation.timeout(const Duration(seconds: 5)), isNull);

      await container.read(companionSocialProvider.notifier).sync();
      final current = await container.read(socialIdentityProvider.future);
      expect(current.fishId, isNot(_fishId));
      expect(container.read(companionSocialProvider).ready, isTrue);
      expect(container.read(companionSocialProvider).card, isNull);
    } finally {
      if (!releaseOldPut.isCompleted) releaseOldPut.complete();
      subscription.close();
      container.dispose();
      httpClient.close();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(vault, null);
    }
  });

  test('the real claim retries identity loading after a read failure', () async {
    final source = _IdentityStore();
    final saved = source.values[socialIdentityKey]!;
    var posts = 0;
    final httpClient = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/island/claim');
      expect(jsonDecode(request.body), {'fishId': _fishId});
      posts++;
      return http.Response(
        jsonEncode({
          'schemaVersion': 1,
          'fishId': _fishId,
          'serialNo': 1,
          'githubId': 1,
          'handle': 'fixture',
          'dnaHash': 'fixture',
          'dna': _dna.toJson(),
          'claimedAt': '2026-12-09T00:00:00Z',
          'totalClaimed': 1,
        }),
        200,
      );
    });
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        socialIdentityStoreProvider.overrideWithValue(source),
        whaleIslandClientProvider.overrideWithValue(
          WhaleIslandClient(baseUrl: Uri.parse('https://island.invalid'), client: httpClient),
        ),
      ],
    );
    try {
      final claim = container.read(_claimEntryProvider);
      await expectLater(claim(), throwsA(isA<_ReadUnavailable>()));
      expect(posts, 0);
      source.unavailable = false;

      final result = await claim().timeout(const Duration(seconds: 5));
      expect(result.fishId, _fishId);
      expect(posts, 1);
      _expectPreserved(source, saved);
    } finally {
      container.dispose();
      httpClient.close();
    }
  });
}
