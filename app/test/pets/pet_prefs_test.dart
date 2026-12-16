import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cold load retains the chosen pet when numeric settings are stored as ints', () async {
    const keys = PetPrefsController.keys;
    SharedPreferences.setMockInitialValues({
      keys.pack: 'user-test-pet',
      keys.size: 'custom',
      keys.customHeight: 48,
      keys.position: 1,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.listen(petPrefsProvider, (_, _) {});
    await pumpEventQueue();

    final prefs = container.read(petPrefsProvider);
    expect(prefs.loaded, isTrue);
    expect(prefs.packId, 'user-test-pet');
    expect(prefs.size, PetSize.custom);
    expect(prefs.bodyHeight, 48.0);
    expect(prefs.position, 1.0);
  });

  test('闲着时变淡 is on until turned off, and stays off', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.listen(petPrefsProvider, (_, _) {});
    await pumpEventQueue();
    expect(container.read(petPrefsProvider).fade, isTrue);
    await container.read(petPrefsProvider.notifier).setFade(false);
    expect(container.read(petPrefsProvider).fade, isFalse);

    final again = ProviderContainer();
    addTearDown(again.dispose);
    again.listen(petPrefsProvider, (_, _) {});
    await pumpEventQueue();
    expect(again.read(petPrefsProvider).fade, isFalse);
  });
}
