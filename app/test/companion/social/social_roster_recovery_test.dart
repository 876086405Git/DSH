import 'package:dsh_app/companion/companion_roster.dart';
import 'package:dsh_app/companion/companion_state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _Disk extends InMemorySharedPreferencesStore {
  _Disk() : super.empty();

  String? interruptBefore;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == interruptBefore) {
      interruptBefore = null;
      throw StateError('interrupted before write');
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  for (final field in ['companion_name', 'companion_persona_v1']) {
    testWidgets('restart while cancelling a handoff before restoring $field', (tester) async {
      final previous = SharedPreferencesStorePlatform.instance;
      final disk = _Disk();
      SharedPreferencesStorePlatform.instance = disk;
      addTearDown(() {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = previous;
      });

      late WidgetRef ref;
      Future<void> restart() async {
        await tester.pumpWidget(const SizedBox.shrink());
        SharedPreferences.resetStatic();
        await tester.pumpWidget(
          ProviderScope(
            child: Consumer(
              builder: (context, r, _) {
                ref = r;
                return const SizedBox.shrink();
              },
            ),
          ),
        );
      }

      await restart();
      await companionAdoptIdentity(ref, 'B');
      await ref.read(companionNameProvider.notifier).set('阿白');
      await ref.read(companionPersonaProvider.notifier).set(const CompanionPersonaSettings(custom: '唱歌'));
      expect(await companionAdoptIdentity(ref, 'A'), isTrue);
      await ref.read(companionNameProvider.notifier).set('阿蓝');
      await ref.read(companionPersonaProvider.notifier).set(const CompanionPersonaSettings(custom: '散步'));

      // B's two settings reach disk; the process stops before committing owner B.
      disk.interruptBefore = 'flutter.companion_identity_owner';
      expect(await companionAdoptIdentity(ref, 'B'), isFalse);
      await restart();
      expect(await currentSocialRosterOwner(), isNull);
      await ref.read(companionNameProvider.notifier).ready;
      expect(ref.read(companionNameProvider), '阿白');
      await ref.read(companionPersonaProvider.notifier).ready;
      expect(ref.read(companionPersonaProvider).custom, '唱歌');

      // The arriving pack is A. Interrupt the recovery itself, then reopen A.
      disk.interruptBefore = 'flutter.$field';
      expect(await companionAdoptIdentity(ref, 'A'), isFalse);
      await restart();
      expect(await currentSocialRosterOwner(), isNull);
      expect(await companionAdoptIdentity(ref, 'A'), isTrue);
      expect(ref.read(companionNameProvider), '阿蓝');
      expect(ref.read(companionPersonaProvider).custom, '散步');
      expect(await currentSocialRosterOwner(), isNotNull);
      expect(await companionAdoptIdentity(ref, 'A'), isFalse);
    });
  }
}
