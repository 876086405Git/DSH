// A touch on the floating pet out of the app counts as one on the chat page's
// pet: it wakes it, and its nap waits again (PetOverlay.touched).

import 'package:dsh_app/pets/pet_overlay_actions.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a touch on the floating pet is the pet touched', () async {
    var now = DateTime(2026, 12, 14, 9);
    final container = ProviderContainer(overrides: [petClockProvider.overrideWithValue(() => now)]);
    addTearDown(container.dispose);
    expect(container.read(petInteractionProvider), now);
    now = now.add(const Duration(minutes: 3));
    expect(await container.read(petOverlayActionsProvider).handle(const MethodCall('touch')), isNull);
    expect(container.read(petInteractionProvider), now);
  });
}
