import 'package:dsh_app/state/notify_state.dart';
import 'package:dsh_app/state/visit_days_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('streaks run across months, and the month and longest run count what they say', () {
    const visits = VisitDays(days: {20261128, 20261130, 20261201, 20261202, 20261205}, loaded: true);
    expect(visits.streakTo(20261202), 3);
    expect(visits.streakTo(20261202, withDay: false), 2);
    expect(visits.streakTo(20261203), 3, reason: 'a day not yet opened ends nothing');
    expect(visits.streakTo(20261204), 0);
    expect(visits.inMonth(2026, 12), 3);
    expect(visits.inMonth(2026, 11), 2);
    expect(visits.longest, 3);
    expect(visits.first, 20261128);
  });

  test('each day the app is in front is kept, and so is the day its bubble was lit', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({
      'visits.days': ['20261207', '20261208'],
    });
    var now = DateTime(2026, 12, 9, 23, 50);
    final container = ProviderContainer(overrides: [visitClockProvider.overrideWithValue(() => now)]);
    addTearDown(container.dispose);
    container.listen(visitDaysProvider, (_, _) {});
    await pumpEventQueue();

    var visits = container.read(visitDaysProvider);
    expect(visits.days, {20261207, 20261208, 20261209});
    expect(visits.streakTo(20261209), 3);
    expect(visits.lit, isNull);

    await container.read(visitDaysProvider.notifier).light();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('visits.lit'), 20261209);

    // Past midnight, back in front: the new day counts too.
    now = DateTime(2026, 12, 10, 0, 5);
    container.read(appForegroundProvider.notifier).set(false);
    container.read(appForegroundProvider.notifier).set(true);
    await pumpEventQueue();
    visits = container.read(visitDaysProvider);
    expect(visits.days, contains(20261210));
    expect(prefs.getStringList('visits.days'), containsAll(['20261209', '20261210']));
  });

  testWidgets('left in front across midnight, the new day counts as it comes', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var now = DateTime(2026, 12, 9, 23, 59);
    final container = ProviderContainer(overrides: [visitClockProvider.overrideWithValue(() => now)]);
    container.listen(visitDaysProvider, (_, _) {});
    await tester.pump();
    expect(container.read(visitDaysProvider).days, {20261209});

    now = DateTime(2026, 12, 10, 0, 0, 2);
    await tester.pump(const Duration(seconds: 62));
    expect(container.read(visitDaysProvider).days, {20261209, 20261210});
    container.dispose(); // Its next midnight goes with it.
  });
}
