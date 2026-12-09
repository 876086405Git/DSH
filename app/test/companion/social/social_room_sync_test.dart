import 'package:dsh_app/companion/social/companion_social_controller.dart';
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

/// Wait for the poll that production code actually requested. Waiting never
/// starts a poll on behalf of the room.
class _ObservedController extends RealCompanionSocialController {
  _ObservedController() : super(socialCardDrafterProvider, visitRunnerProvider);

  Future<void> lastSync = Future.value();

  @override
  Future<void> sync() => lastSync = super.sync();

  Future<void> settle() async {
    await Future<void>.delayed(Duration.zero);
    await lastSync;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the ordinary room fetches mail on opening and reopening without the porch', () async {
    SharedPreferences.setMockInitialValues({});
    var inboxGets = 0;
    final httpClient = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, matches(r'^/api/fish/v1/[0-9a-f]{20}/mail$'));
      inboxGets++;
      return http.Response('{"frames":[]}', 200);
    });
    addTearDown(httpClient.close);
    final controller = _ObservedController();
    final container = ProviderContainer(
      overrides: [
        companionSocialProvider.overrideWith(() => controller),
        socialIdentityStoreProvider.overrideWithValue(MemorySecretStore()),
        socialStoreProvider.overrideWith((ref) async {
          final store = SocialStore(sqlite3.openInMemory());
          ref.onDispose(store.close);
          return store;
        }),
        socialClientProvider.overrideWithValue(
          SocialClient(origin: Uri.parse('https://worker.invalid'), httpClient: httpClient),
        ),
      ],
    );
    addTearDown(container.dispose);

    // The home shell has initialized the controller; no room is mounted.
    container.read(companionSocialProvider.notifier);
    await controller.settle();
    expect(inboxGets, 1);
    container.read(companionSocialProvider.notifier);
    container.read(companionSocialProvider);
    await controller.settle();
    expect(inboxGets, 1);

    // CompanionPage watches state directly. Its porch is a separate tab.
    final room = container.listen(companionSocialProvider, (_, _) {});
    final secondView = container.listen(companionSocialProvider, (_, _) {});
    await controller.settle();
    expect(inboxGets, 2);
    await controller.setSharePulse(false);
    container.read(companionSocialProvider.notifier);
    await controller.settle();
    expect(inboxGets, 2, reason: 'a state notification or a read does not open another room');

    room.close();
    secondView.close();
    container.read(companionSocialProvider.notifier);
    await controller.settle();
    expect(inboxGets, 2);
    final reopened = container.listen(companionSocialProvider, (_, _) {});
    await controller.settle();
    expect(inboxGets, 3);
    reopened.pause();
    reopened.resume();
    await controller.settle();
    expect(inboxGets, 4);
    reopened.close();
    final transient = container.listen(companionSocialProvider, (_, _) {});
    transient.close();
    await controller.settle();
    expect(inboxGets, 4, reason: 'the room was removed before the scheduled check');
  });
}
