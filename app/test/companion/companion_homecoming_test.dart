// When her room tells the owner about a trip that just ended.
import 'dart:async';
import 'dart:io';

import 'package:dsh_app/companion/companion_keeper.dart';
import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/ui/companion/companion_page.dart';
import 'package:dsh_app/ui/companion/companion_stage.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phone_keeper_fake.dart';
import 'social/social_fakes.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('companion-homecoming'));
  tearDown(() => root.deleteSync(recursive: true));

  CompanionPackStore installedStore() {
    Directory('${root.path}/pack/runtime').createSync(recursive: true);
    Directory('${root.path}/pack/character').createSync(recursive: true);
    File('${root.path}/pack/runtime/live2dcubismcore.min.js').writeAsStringSync('core');
    File('${root.path}/pack/character/index.json').writeAsStringSync('[]');
    File('${root.path}/pack/character/character.json').writeAsStringSync('{"name":"鲸鱼娘"}');
    return CompanionPackStore(root);
  }

  testWidgets('her trip report waits while another page covers the room', (tester) async {
    SharedPreferences.setMockInitialValues({'companion_touch_hint_done': true, 'companion_home_hint_done': true});
    final social = FakeSocialController(sampleSocialState());
    CompanionStageEvents? events;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
          companionPhoneKeeperProvider.overrideWithValue((_) => FakePhoneKeeper()),
          companionSocialProvider.overrideWith(() => social),
        ],
        child: MaterialApp(
          theme: buildDarkTheme(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: CompanionPage(
            storeOverride: installedStore(),
            stageBuilder: (_, next) {
              events = next;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    // Real file work (the pack check) takes longer on a busy machine.
    for (var i = 0; i < 100 && events == null; i++) {
      await _settle(tester);
    }
    events!.onReady();
    await _settle(tester);
    final room = find.byType(CompanionPage, skipOffstage: false);
    unawaited(Navigator.of(tester.element(room)).push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
    await _settle(tester);

    social.comeHome(samplePostcards.firstWhere((p) => p.kind == PostcardKind.sent));
    tester.element(room).markNeedsBuild();
    await _settle(tester);
    expect(social.state.homecoming, isNotNull);

    Navigator.of(tester.element(room)).pop();
    await _settle(tester);
    expect(social.state.homecoming, isNull);
  });
}
