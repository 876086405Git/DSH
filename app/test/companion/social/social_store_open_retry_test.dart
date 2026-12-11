import 'dart:async';
import 'dart:io';

import 'package:dsh_app/companion/social/companion_social_controller.dart';
import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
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

final class _StoreFailure extends ProviderObserver {
  final reached = Completer<Object>();

  @override
  void didUpdateProvider(ProviderObserverContext context, Object? previousValue, Object? newValue) {
    if (context.provider == socialStoreProvider &&
        newValue is AsyncValue<SocialStore> &&
        newValue.hasError &&
        !reached.isCompleted) {
      reached.complete(newValue.error!);
    }
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root;
  late Database writer;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('social-store-open-');
    final dir = Directory('${root.path}/companion')..createSync();
    SocialStore.open(dir.path).close();
    writer = sqlite3.open('${dir.path}/social.sqlite');
    writer.execute('BEGIN IMMEDIATE');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      paths,
      (call) async => switch (call.method) {
        'getApplicationSupportDirectory' => root.path,
        _ => throw StateError('Unexpected path method ${call.method}'),
      },
    );
  });
  tearDown(() {
    if (!writer.autocommit) writer.execute('ROLLBACK');
    writer.close();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    root.deleteSync(recursive: true);
  });

  test('a failed local store open completes the unwatched future', () async {
    final observer = _StoreFailure();
    final container = ProviderContainer(
      observers: [observer],
      overrides: [socialIdentityStoreProvider.overrideWithValue(MemorySecretStore())],
      // Bound a regression's automatic retry without waiting for real backoff.
      retry: (count, _) => count < 1 ? Duration.zero : null,
    );
    try {
      var completed = false;
      Object? failure;
      unawaited(
        container
            .read(socialStoreProvider.future)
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
      expect(failure, isA<SqliteException>().having((e) => e.resultCode, 'resultCode', 5));
    } finally {
      container.dispose();
    }
  });

  test('the same controller reopens the local store after an opening failure', () async {
    var inboxGets = 0;
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, matches(r'^/api/fish/v1/[0-9a-f]{20}/mail$'));
      inboxGets++;
      return http.Response('{"frames":[]}', 200);
    });
    final container = ProviderContainer(
      // Isolate recovery of a completed error from the pending-future case.
      retry: (_, _) => null,
      overrides: [
        socialIdentityStoreProvider.overrideWithValue(MemorySecretStore()),
        socialClientProvider.overrideWithValue(
          SocialClient(origin: Uri.parse('https://worker.invalid'), httpClient: client),
        ),
      ],
    );
    try {
      final controller = container.read(companionSocialProvider.notifier);
      await expectLater(controller.sync(), throwsA(isA<SqliteException>()));
      expect(inboxGets, 0);
      writer.execute('ROLLBACK');

      await controller.sync().timeout(const Duration(seconds: 5));
      expect(container.read(companionSocialProvider).ready, isTrue);
      expect(inboxGets, 1);
    } finally {
      container.dispose();
      client.close();
    }
  });
}
