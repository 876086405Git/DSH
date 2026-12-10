import 'dart:io';

import 'package:dsh_app/companion/social/companion_social_controller.dart';
import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_pulse.dart';
import 'package:dsh_app/companion/social/social_pulse_cadence.dart';
import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

// Exercise the room's production GET/POST dispatch with independently
// controlled wall and elapsed time. Each restart opens the same SQLite file.
final _feed = StreamProvider.autoDispose<OceanPulse?>((ref) => watchSocialPulse(ref, enabled: () => true));

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('an open foreground room refreshes its count on time and stops after closing', (tester) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final clock = tester.binding.clock;
    final started = clock.now();
    const post = 'POST /api/ocean/v1/pulse';
    final requests = <String>[];
    final counts = <int?>[];
    final store = SocialStore(sqlite3.openInMemory());
    final client = MockClient((request) async {
      requests.add('${request.method} ${request.url.path}');
      return http.Response('{"online":${requests.length},"today":7,"at":1}', 200);
    });
    final phone = ProviderContainer(
      overrides: [
        socialNowProvider.overrideWithValue(clock.now),
        socialPulseCadenceProvider.overrideWithValue(SocialPulseCadence(() => clock.now().difference(started))),
        socialStoreProvider.overrideWith((_) async => store),
        socialClientProvider.overrideWithValue(
          SocialClient(origin: Uri.parse('https://worker.invalid'), httpClient: client),
        ),
      ],
    );
    final room = phone.listen(_feed, (_, next) {
      if (next case AsyncData(:final value)) counts.add(value?.online);
    });
    try {
      await tester.pump(Duration.zero);
      expect(requests, [post]);
      expect(counts, [1]);

      await tester.pump(SocialStore.pulseInterval - const Duration(milliseconds: 1));
      expect(requests, [post]);
      await tester.pump(const Duration(milliseconds: 1));
      expect(requests, [post, post]);
      expect(counts, [1, 2]);

      room.close();
      await tester.pump(Duration.zero);
      await tester.pump(SocialStore.pulseInterval);
      expect(requests, [post, post]);
    } finally {
      phone.dispose();
      client.close();
      store.close();
    }
  });

  test('a fast wall clock and a process restart cannot shorten the heartbeat interval', () async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final root = Directory.systemTemp.createTempSync('social-pulse-restart-');
    addTearDown(() => root.deleteSync(recursive: true));
    final methods = <String>[];
    var wall = DateTime.utc(2026, 12, 9);
    var elapsed = Duration.zero;

    void advance(Duration by) {
      elapsed += by;
      wall = wall.add(by);
    }

    ProviderContainer start() {
      final started = elapsed;
      return ProviderContainer(
        overrides: [
          socialNowProvider.overrideWithValue(() => wall),
          socialPulseCadenceProvider.overrideWithValue(SocialPulseCadence(() => elapsed - started)),
          socialStoreProvider.overrideWith((ref) async {
            final store = SocialStore.open(root.path);
            ref.onDispose(store.close);
            return store;
          }),
          socialClientProvider.overrideWith((ref) {
            final client = MockClient((request) async {
              expect(request.url.path, '/api/ocean/v1/pulse');
              methods.add(request.method);
              return http.Response('{"online":2,"today":7,"at":${wall.millisecondsSinceEpoch}}', 200);
            });
            ref.onDispose(client.close);
            return SocialClient(origin: Uri.parse('https://worker.invalid'), httpClient: client);
          }),
        ],
      );
    }

    var phone = start();
    addTearDown(() => phone.dispose());
    Future<String> openRoom() async {
      final before = methods.length;
      final sub = phone.listen(_feed, (_, _) {});
      try {
        final count = await phone.read(_feed.future).timeout(const Duration(seconds: 5));
        expect(count?.today, 7);
        expect(methods.length, before + 1);
        return methods.last;
      } finally {
        sub.close();
        await phone.pump();
      }
    }

    expect(await openRoom(), 'POST'); // First install has no reservation.
    phone.dispose();
    advance(const Duration(seconds: 1));
    wall = wall.add(const Duration(hours: 6));
    phone = start();
    expect(await openRoom(), 'GET');
    advance(const Duration(milliseconds: 179999));
    expect(await openRoom(), 'GET');
    advance(const Duration(milliseconds: 1));
    expect(await openRoom(), 'POST');

    // A second short-lived process cannot transfer its elapsed clock to a third.
    phone.dispose();
    phone = start();
    advance(const Duration(seconds: 55));
    expect(await openRoom(), 'GET');
    phone.dispose();
    phone = start();
    advance(const Duration(seconds: 125));
    expect(await openRoom(), 'GET');
    advance(const Duration(seconds: 55));
    expect(await openRoom(), 'POST');

    // Moving the wall back also starts a fresh durable wall-time interval.
    phone.dispose();
    wall = wall.subtract(const Duration(days: 1));
    phone = start();
    expect(await openRoom(), 'GET');
    advance(const Duration(seconds: 179));
    expect(await openRoom(), 'GET');
    advance(const Duration(seconds: 1));
    expect(await openRoom(), 'POST');
  });
}
