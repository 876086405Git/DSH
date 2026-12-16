import 'dart:async';

import 'package:dsh_app/companion/companion_float.dart' show companionPackNameProvider;
import 'package:dsh_app/companion/social/companion_social_controller.dart';
import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/companion/social/social_pulse_cadence.dart';
import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/workshop_account_state.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import 'social_fakes.dart';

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

class _CountingController extends FakeSocialController {
  _CountingController() : super(const CompanionSocialState(ready: true));

  int syncs = 0;

  @override
  Future<void> sync() async {
    syncs++;
  }
}

ProviderContainer _roomContainer(CompanionSocialController controller, http.Client httpClient) => ProviderContainer(
  overrides: [
    companionSocialProvider.overrideWith(() => controller),
    socialIdentityStoreProvider.overrideWithValue(MemorySecretStore()),
    socialPulseCadenceProvider.overrideWithValue(SocialPulseCadence(() => Duration.zero)),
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

class _HeldDrafter implements SocialCardDrafter {
  final entered = Completer<void>();
  final release = Completer<void>();
  int calls = 0;

  @override
  Future<SocialCard> draft({required SocialCard base, required String persona, required int variant}) async {
    calls++;
    entered.complete();
    await release.future;
    return base.copyWith(publicPersona: '在雨中散步');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('overlapping syncs share a draft while a later sync can still fetch mail', () async {
    SharedPreferences.setMockInitialValues({'companion_identity_owner': 'A'});
    final now = DateTime(2026, 12, 9, 10);
    final store = SocialStore(sqlite3.openInMemory());
    addTearDown(store.close);
    final drafter = _HeldDrafter();
    addTearDown(() {
      if (!drafter.release.isCompleted) drafter.release.complete();
    });
    var inboxGets = 0;
    Completer<void>? enteredMail;
    Completer<void>? holdMail;
    final httpClient = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, matches(r'^/api/fish/v1/[0-9a-f]{20}/mail$'));
      inboxGets++;
      final hold = holdMail;
      holdMail = null;
      enteredMail?.complete();
      enteredMail = null;
      if (hold != null) await hold.future;
      return http.Response('{"frames":[]}', 200);
    });
    addTearDown(httpClient.close);
    final controller = _ObservedController();
    final container = ProviderContainer(
      overrides: [
        companionSocialProvider.overrideWith(() => controller),
        socialIdentityStoreProvider.overrideWithValue(MemorySecretStore()),
        socialStoreProvider.overrideWith((_) async => store),
        workshopAccountStoreProvider.overrideWithValue(MemorySecretStore()),
        companionPackNameProvider.overrideWith((_) async => '阿白'),
        socialCardDrafterProvider.overrideWithValue(drafter),
        socialNowProvider.overrideWithValue(() => now),
        socialClientProvider.overrideWithValue(
          SocialClient(origin: Uri.parse('https://worker.invalid'), httpClient: httpClient, now: () => now),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(companionSocialProvider.notifier);
    await controller.settle();

    store.saveDraft(const SocialCard(fishId: 'old', fishName: '阿蓝', ownerAlias: ''));
    await (await SharedPreferences.getInstance()).setString('companion_identity_owner', 'B');
    inboxGets = 0;
    final firstMail = enteredMail = Completer<void>();
    final release = holdMail = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    var completed = 0;
    Future<void> sync() => controller.sync().whenComplete(() => completed++);
    final first = sync();
    await firstMail.future.timeout(const Duration(seconds: 5));
    final second = sync();
    final third = sync();
    expect(inboxGets, 1);
    release.complete();
    await drafter.entered.future.timeout(const Duration(seconds: 5));
    expect(completed, 0);

    final laterMail = enteredMail = Completer<void>();
    final fourth = sync();
    await laterMail.future.timeout(const Duration(seconds: 5));
    expect(inboxGets, 2);
    expect(drafter.calls, 1);
    expect(completed, 0, reason: 'each caller still waits for the draft it joined');
    drafter.release.complete();
    await Future.wait([first, second, third, fourth]);
    expect(completed, 4);
    expect(container.read(companionSocialProvider).draft?.publicPersona, '在雨中散步');
  });

  test('sharing the ocean count does not poll the mailbox again while the porch stays open', () async {
    TestWidgetsFlutterBinding.ensureInitialized().handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    SharedPreferences.setMockInitialValues({});
    var inboxGets = 0;
    final pulseMethods = <String>[];
    final httpClient = MockClient((request) async {
      if (request.url.path == '/api/ocean/v1/pulse') {
        pulseMethods.add(request.method);
        return http.Response('{"online":2,"today":3,"at":1}', 200);
      }
      expect(request.method, 'GET');
      expect(request.url.path, matches(r'^/api/fish/v1/[0-9a-f]{20}/mail$'));
      inboxGets++;
      return http.Response('{"frames":[]}', 200);
    });
    addTearDown(httpClient.close);
    final controller = _ObservedController();
    final container = _roomContainer(controller, httpClient);
    addTearDown(container.dispose);
    final room = container.listen(companionSocialProvider, (_, _) {});
    addTearDown(room.close);
    await controller.settle();
    final beforeOpening = inboxGets;

    final porch = container.listen(oceanPulseProvider, (_, _) {});
    addTearDown(porch.close);
    expect((await container.read(oceanPulseProvider.future))?.online, 2);
    await controller.settle();
    final afterOpening = inboxGets;
    await controller.setSharePulse(false);
    await container.pump();
    expect(await container.read(oceanPulseProvider.future), isNull);
    await controller.settle();
    final afterDisabling = inboxGets;
    final pulsesWhileDisabled = List.of(pulseMethods);

    await controller.setSharePulse(true);
    await container.pump();
    expect((await container.read(oceanPulseProvider.future))?.online, 2);
    await controller.settle();
    expect(pulsesWhileDisabled, ['POST']);
    expect(pulseMethods, ['POST', 'GET']);
    expect([afterOpening - beforeOpening, afterDisabling - afterOpening, inboxGets - afterDisabling], [1, 0, 0]);
  });

  for (final closeOnResume in [false, true]) {
    testWidgets('the shared ocean count ${closeOnResume ? 'stays closed' : 'refreshes'} after porch resume', (
      tester,
    ) async {
      TestWidgetsFlutterBinding.ensureInitialized().handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final methods = <String>[];
      final paths = <String>[];
      final httpClient = MockClient((request) async {
        paths.add(request.url.path);
        methods.add(request.method);
        return http.Response('{"online":2,"today":${methods.length},"at":1}', 200);
      });
      final controller = _CountingController();
      final container = _roomContainer(controller, httpClient);
      final room = container.listen(companionSocialProvider, (_, _) {});
      final porch = container.listen(oceanPulseProvider, (_, _) {});
      try {
        await tester.pump(Duration.zero);
        expect(methods, ['POST']);
        porch.pause();
        await tester.pump(Duration.zero);
        porch.resume();
        if (closeOnResume) porch.close();
        await tester.pump(Duration.zero);
        expect(tester.takeException(), isNull);
        expect(methods, closeOnResume ? ['POST'] : ['POST', 'GET']);
        expect(paths, everyElement('/api/ocean/v1/pulse'));
        if (!closeOnResume) expect(container.read(oceanPulseProvider).value?.today, 2);
      } finally {
        if (!closeOnResume) porch.close();
        room.close();
        container.dispose();
        httpClient.close();
      }
    });
  }

  testWidgets('the porch keeps its mail tick across a sharing change and stops it on disposal', (tester) async {
    final controller = _CountingController();
    final httpClient = MockClient((_) async => http.Response('{"online":2,"today":3,"at":1}', 200));
    final container = _roomContainer(controller, httpClient);
    final room = container.listen(companionSocialProvider, (_, _) {});
    final porch = container.listen(oceanPulseProvider, (_, _) {});
    try {
      await tester.pump(Duration.zero);
      final afterOpening = controller.syncs;
      await tester.pump(const Duration(seconds: 90));
      await controller.setSharePulse(false);
      await tester.pump(Duration.zero);
      final afterDisabling = controller.syncs;
      await tester.pump(const Duration(seconds: 89));
      final beforeTick = controller.syncs;
      await tester.pump(const Duration(seconds: 1));
      final onTick = controller.syncs;

      porch.pause();
      await tester.pump(Duration.zero);
      // While offstage/paused, the 180s mail timer stays stopped.
      await tester.pump(const Duration(seconds: 360));
      final whilePaused = controller.syncs;
      porch.resume();
      await tester.pump(Duration.zero);
      final afterResume = controller.syncs;

      // While backgrounded, the 180s mail timer stays stopped and resumes on foreground.
      for (final phase in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(phase);
      }
      await tester.pump(const Duration(seconds: 360));
      final whileBackgrounded = controller.syncs;
      for (final phase in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(phase);
      }
      await tester.pump(Duration.zero);
      final afterForeground = controller.syncs;

      porch.close();
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(seconds: 180));
      expect(
        [afterOpening, afterDisabling, beforeTick, onTick, whilePaused, afterResume, whileBackgrounded, afterForeground, controller.syncs],
        [1, 1, 1, 2, 2, 3, 3, 4, 4],
      );
    } finally {
      if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
        for (final phase in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
          tester.binding.handleAppLifecycleStateChanged(phase);
        }
      }
      room.close();
      container.dispose();
      httpClient.close();
    }
  });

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
    final container = _roomContainer(controller, httpClient);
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
