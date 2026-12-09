import 'dart:io';

import 'package:dsh_app/companion/social/companion_social_controller.dart';
import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/app_pulse_state.dart';
import 'package:dsh_app/usage/usage_stats.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../companion/social/social_fakes.dart';

class _Usage extends UsageStatsController {
  _Usage(this.on);

  final bool on;

  @override
  UsageStatsState build() => UsageStatsState(loaded: true, enabled: on);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  /// The first request the app's pulse makes: POST when it counts this phone.
  Future<String> firstRequest({required bool statistics, CompanionSocialState? porch, String os = 'android'}) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final root = Directory.systemTemp.createTempSync('app-pulse-');
    addTearDown(() => root.deleteSync(recursive: true));
    final methods = <String>[];
    final container = ProviderContainer(
      overrides: [
        usageStatsProvider.overrideWith(() => _Usage(statistics)),
        operatingSystemProvider.overrideWithValue(os),
        if (porch != null) companionSocialProvider.overrideWith(() => FakeSocialController(porch)),
        socialStoreProvider.overrideWith((ref) async {
          final store = SocialStore.open(root.path);
          ref.onDispose(store.close);
          return store;
        }),
        socialClientProvider.overrideWith((ref) {
          final client = MockClient((request) async {
            methods.add(request.method);
            return http.Response('{"online":3,"today":12,"at":0}', 200);
          });
          ref.onDispose(client.close);
          return SocialClient(origin: Uri.parse('https://worker.invalid'), httpClient: client);
        }),
      ],
    );
    addTearDown(container.dispose);
    if (porch != null) container.read(companionSocialProvider);
    final sub = container.listen(appPulseProvider, (_, _) {});
    addTearDown(sub.close);
    final pulse = await container.read(appPulseProvider.future).timeout(const Duration(seconds: 5));
    expect((pulse.online, pulse.today), (3, 12));
    return methods.single;
  }

  test('an open app is counted while usage statistics are on', () async {
    expect(await firstRequest(statistics: true), 'POST');
  });

  test('with usage statistics off it only reads the count', () async {
    expect(await firstRequest(statistics: false), 'GET');
  });

  test('HarmonyOS sends no usage statistics, so no heartbeat either', () async {
    expect(await firstRequest(statistics: true, os: 'ohos'), 'GET');
  });

  test('the porch keeps its own say: no heartbeat when its count is off or she is diving', () async {
    expect(await firstRequest(statistics: true, porch: const CompanionSocialState(ready: true, sharePulse: false)), 'GET');
    expect(await firstRequest(statistics: true, porch: const CompanionSocialState(ready: true, hidden: true)), 'GET');
    expect(await firstRequest(statistics: true, porch: const CompanionSocialState(ready: true)), 'POST');
  });
}
