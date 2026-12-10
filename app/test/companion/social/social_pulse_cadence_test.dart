import 'package:dsh_app/companion/social/social_pulse_cadence.dart';
import 'package:dsh_app/companion/social/social_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late SocialStore store;
  setUp(() {
    store = SocialStore(sqlite3.openInMemory());
    addTearDown(store.close);
  });

  test('reopening after a forward wall-clock jump respects elapsed time since the previous POST', () {
    var elapsed = Duration.zero;
    var wall = DateTime.utc(2026, 12, 9);
    final cadence = SocialPulseCadence(() => elapsed);
    bool reserve() => cadence.reserveFor(store, wall);

    expect(reserve(), isTrue);
    elapsed = const Duration(seconds: 1);
    wall = wall.add(const Duration(hours: 3));
    expect(reserve(), isFalse);
    expect(cadence.remaining, const Duration(seconds: 179));
    // Nineteen seconds spent receiving a GET are already part of the interval.
    elapsed = const Duration(seconds: 20);
    expect(cadence.remaining, const Duration(seconds: 160));
    elapsed = const Duration(milliseconds: 179999);
    expect(reserve(), isFalse);
    expect(cadence.remaining, const Duration(milliseconds: 1));
    elapsed = const Duration(seconds: 180);
    expect(reserve(), isTrue);
    expect(cadence.remaining, SocialStore.pulseInterval);
  });

  test('restart requires monotonic evidence even when the persisted wall time is 90 seconds old', () {
    var wall = DateTime.utc(2026, 12, 9);
    expect(store.reservePulse(wall), Duration.zero);
    wall = wall.add(const Duration(seconds: 90));
    var elapsed = Duration.zero;
    final restarted = SocialPulseCadence(() => elapsed);
    bool reserve() => restarted.reserveFor(store, wall);
    expect(reserve(), isFalse);
    expect(restarted.remaining, const Duration(seconds: 180));
    wall = wall.add(const Duration(days: 1));
    elapsed = const Duration(seconds: 179);
    expect(reserve(), isFalse);
    expect(restarted.remaining, const Duration(seconds: 1));
    elapsed = const Duration(seconds: 180);
    expect(reserve(), isTrue);
  });

  test('persisted privacy settings never grant a heartbeat slot', () {
    var elapsed = Duration.zero;
    final cadence = SocialPulseCadence(() => elapsed);
    bool reserve() => cadence.reserveFor(store, DateTime.utc(2026, 12, 9).add(elapsed));
    store.setHidden(true);
    expect(reserve(), isFalse);
    store.setSharePulse(false);
    store.setHidden(false);
    elapsed += SocialStore.pulseInterval;
    expect(reserve(), isFalse);
    store.setSharePulse(true);
    elapsed += SocialStore.pulseInterval;
    expect(reserve(), isTrue);
  });
}
