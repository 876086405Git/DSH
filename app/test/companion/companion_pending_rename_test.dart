import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_keeper.dart';
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/companion/companion_chrome.dart';
import 'package:dsh_app/ui/companion/companion_page.dart';
import 'package:dsh_app/ui/companion/companion_room_panel.dart';
import 'package:dsh_app/ui/companion/companion_stage.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../workshop/support.dart' show workshopCharacter, workshopRuntime, workshopRuntimeDigest, workshopZip;
import 'companion_test_settle.dart';
import 'phone_keeper_fake.dart';

class _Settings extends SettingsController {
  @override
  AppSettings build() => const AppSettings(loaded: true, apiKey: 'offline-test');
}

// Real disk I/O can take several frames. Keep the animation clock still while
// waiting so that a slower machine exercises the same ordering.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  final wait = Stopwatch()..start();
  while (!done() && wait.elapsed < const Duration(seconds: 15)) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
  expect(done(), isTrue);
}

void main() {
  testWidgets('a delayed rename stays with the character who received it', (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'companion_touch_hint_done': true, 'companion_home_hint_done': true});
    final root = Directory.systemTemp.createTempSync('pending-rename');
    addTearDown(() => root.deleteSync(recursive: true));
    final pack = CompanionPackStore(root, expectedRuntime: workshopRuntimeDigest());
    for (final name in ['角色 B', '角色 A']) {
      final zip = workshopZip(root, {...workshopRuntime(), ...workshopCharacter(name: name)});
      await settleMixed(tester, pack.install(zip.path));
    }
    final roster = await settleMixed(tester, pack.roster());
    final aKey = roster.singleWhere((entry) => entry.active).key;
    final bKey = roster.singleWhere((entry) => !entry.active).key;
    final prefs = await SharedPreferences.getInstance();
    final chat = <Map<String, Object?>>[];
    final client = MockClient.streaming((request, body) async {
      final payload = jsonDecode(await body.bytesToString()) as Map<String, Object?>;
      if (!(payload['system']! as String).startsWith('你在为一个陪伴角色写')) {
        chat.add(payload);
      }
      const response =
          'event: content_block_delta\ndata: {"type":"content_block_delta","index":0,'
          '"delta":{"type":"text_delta","text":"在呢。"}}\n\n'
          'event: message_stop\ndata: {"type":"message_stop"}\n\n';
      return http.StreamedResponse(Stream.value(utf8.encode(response)), 200);
    });
    CompanionStageEvents? stage;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeConnectionProvider.overrideWithValue(const AsyncData(null)),
          companionPhoneKeeperProvider.overrideWithValue((_) => FakePhoneKeeper()),
          settingsProvider.overrideWith(_Settings.new),
          companionLightClientProvider.overrideWithValue(() => client),
        ],
        child: MaterialApp(
          theme: buildDarkTheme(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: CompanionPage(
            storeOverride: pack,
            sections: true,
            stageBuilder: (_, events) {
              stage = events;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 20));
    });
    await _until(tester, () => stage != null);
    stage!.onReady();
    await tester.pump();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    for (final switchRooms in [false, true]) {
      final name = switchRooms ? '给甲的第二个名字' : '给甲的第一个名字';
      final before = chat.length;
      await tester.tap(find.text('她').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('她的设定'));
      await tester.pumpAndSettle();
      final nameField = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == '角色 A');
      await tester.enterText(nameField, name);
      Navigator.of(tester.element(find.text('她怎么叫你'))).pop();
      await tester.pumpAndSettle();
      final renamedLine = '「$name」……好，以后我就叫这个名字啦。';
      expect(find.text(renamedLine), findsNothing, reason: 'the delayed acknowledgement has not run yet');
      if (switchRooms) {
        final row = find.byWidgetPredicate((w) => w is CompanionRosterRow && !w.active && w.name == '角色 B');
        await _until(tester, () => row.evaluate().isNotEmpty);
        await tester.ensureVisible(row);
        stage = null;
        await tester.tap(row);
        // B's actual handoff and stage rebuild must finish before its model reports ready.
        await _until(tester, () => stage != null && prefs.getString('companion_identity_owner') == bKey);
        await tester.pump();
        stage!.onReady();
        await _until(
          tester,
          () => find.byWidgetPredicate((w) => w is CompanionNamePlate && w.name == '角色 B').evaluate().isNotEmpty,
        );
      } else {
        await tester.tap(find.text('小屋').last);
      }
      await tester.pump(const Duration(milliseconds: 600));
      final showedRename = find.text(renamedLine).evaluate().isNotEmpty;
      await tester.pump(const Duration(seconds: 10));
      await tester.enterText(find.byType(TextField), '在吗');
      await tester.pump();
      await tester.tap(find.byIcon(AppIcons.send).last);
      await _until(tester, () => chat.length > before);
      expect(prefs.getString('companion_name'), switchRooms ? isNull : name);
      if (switchRooms) {
        final saved = jsonDecode(prefs.getString('companion_identity_v1:$aKey')!) as Map<String, Object?>;
        expect(saved['name'], name);
      }
      final request = chat.last;
      expect(request['system'], contains(switchRooms ? '角色 B' : name));
      final messages = (request['messages']! as List<Object?>).cast<Map<String, Object?>>();
      final parts = (messages.last['content']! as List<Object?>).cast<Map<String, Object?>>();
      const open = '<companion_context>';
      const close = '</companion_context>';
      final context = parts
          .map((p) => p['text'])
          .whereType<String>()
          .singleWhere((t) => t.startsWith(open) && t.endsWith(close));
      final fields = jsonDecode(context.substring(open.length, context.length - close.length)) as Map<String, Object?>;
      final events = (fields['events'] as List<Object?>? ?? const []).cast<Map<String, Object?>>();
      final caught = events.any((e) => e['kind'] == 'renamed' && (e['detail'] as String? ?? '').contains(name));
      expect((showedRename, caught), (!switchRooms, !switchRooms));
      await _until(tester, () => find.text('在呢。').evaluate().isNotEmpty);
    }
  });
}
