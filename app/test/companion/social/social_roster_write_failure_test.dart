import 'package:dsh_app/companion/companion_roster.dart';
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/companion/social/companion_social_roster.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// Reject a single write without changing the platform's stored values.
class _Disk extends InMemorySharedPreferencesStore {
  _Disk() : super.empty();

  String? failNext;

  bool _failed(String operation) {
    if (failNext != operation) return false;
    failNext = null;
    return true;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      _failed('set $key') ? Future.value(false) : super.setValue(valueType, key, value);

  @override
  Future<bool> remove(String key) => _failed('remove $key') ? Future.value(false) : super.remove(key);
}

Future<WidgetRef> _restart(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  SharedPreferences.resetStatic();
  late WidgetRef ref;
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
  await ref.read(companionNameProvider.notifier).ready;
  await ref.read(companionPersonaProvider.notifier).ready;
  return ref;
}

const _name = 'flutter.companion_name';
const _persona = 'flutter.companion_persona_v1';
const _owner = 'flutter.companion_identity_owner';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferencesStorePlatform previous;
  late _Disk disk;
  setUp(() {
    previous = SharedPreferencesStorePlatform.instance;
    disk = _Disk();
    SharedPreferencesStorePlatform.instance = disk;
  });
  tearDown(() {
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = previous;
  });

  for (final operation in ['set $_name', 'remove $_name', 'set $_persona']) {
    testWidgets('rejected $operation leaves adoption pending and recoverable', (tester) async {
      var ref = await _restart(tester);
      final nextName = operation == 'remove $_name' ? null : '阿白';
      await companionAdoptIdentity(ref, 'B');
      await ref.read(companionNameProvider.notifier).set(nextName);
      await ref.read(companionPersonaProvider.notifier).set(const CompanionPersonaSettings(custom: '唱歌'));
      await companionAdoptIdentity(ref, 'A');
      await ref.read(companionNameProvider.notifier).set('阿蓝');
      await ref.read(companionPersonaProvider.notifier).set(const CompanionPersonaSettings(custom: '散步'));

      final before = ref.read(socialRosterChangeProvider);
      disk.failNext = operation;
      expect(await companionAdoptIdentity(ref, 'B'), isFalse);
      expect(disk.failNext, isNull);
      expect(ref.read(socialRosterChangeProvider), before);
      expect((await disk.getAll())[_owner], 'A');
      expect(await currentSocialRosterOwner(), isNull);

      ref = await _restart(tester);
      expect(await currentSocialRosterOwner(), isNull);
      expect(await companionAdoptIdentity(ref, 'B'), isTrue);
      ref = await _restart(tester);
      expect((await disk.getAll())[_owner], 'B');
      expect(ref.read(companionNameProvider), nextName);
      expect(ref.read(companionPersonaProvider).custom, '唱歌');
      expect(await currentSocialRosterOwner(), isNotNull);
    });
  }

  for (final operation in ['remove $_name', 'set $_persona']) {
    testWidgets('rejected $operation leaves forgetting recoverable', (tester) async {
      var ref = await _restart(tester);
      await companionAdoptIdentity(ref, 'A');
      await ref.read(companionNameProvider.notifier).set('阿蓝');
      await ref.read(companionPersonaProvider.notifier).set(const CompanionPersonaSettings(custom: '散步', callMe: '屋主'));
      final before = ref.read(socialRosterChangeProvider);
      disk.failNext = operation;
      await companionForgetIdentity(ref, 'A');
      expect(disk.failNext, isNull);
      expect(ref.read(socialRosterChangeProvider), before);
      expect((await disk.getAll())[_owner], 'A');

      ref = await _restart(tester);
      expect(await currentSocialRosterOwner(), isNull);
      await companionForgetIdentity(ref, 'A');
      ref = await _restart(tester);
      expect((await disk.getAll()).containsKey(_owner), isFalse);
      expect(ref.read(companionNameProvider), isNull);
      expect(ref.read(companionPersonaProvider).custom, isEmpty);
      expect(ref.read(companionPersonaProvider).callMe, '屋主');
    });
  }

  testWidgets('ordinary editor setters still finish and display the value on a false write', (tester) async {
    var ref = await _restart(tester);
    await ref.read(companionNameProvider.notifier).set('阿蓝');
    await ref.read(companionPersonaProvider.notifier).set(const CompanionPersonaSettings(custom: '散步'));
    disk.failNext = 'set $_name';
    await ref.read(companionNameProvider.notifier).set('阿白');
    expect(ref.read(companionNameProvider), '阿白');
    disk.failNext = 'set $_persona';
    await ref.read(companionPersonaProvider.notifier).set(const CompanionPersonaSettings(custom: '唱歌'));
    expect(ref.read(companionPersonaProvider).custom, '唱歌');

    ref = await _restart(tester);
    expect(ref.read(companionNameProvider), '阿蓝');
    expect(ref.read(companionPersonaProvider).custom, '散步');
  });
}
