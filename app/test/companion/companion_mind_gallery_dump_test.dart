// A screenshot tool, not a test: 她 with another service's model, 她的模型 and
// 别的模型, light and dark, as PNGs to be judged by eye.
//
//   DSH_TEST_FONT_DIR=<fonts> DSH_COMPANION_MIND_OUT=<folder> \
//     flutter test --no-pub test/companion/companion_mind_gallery_dump_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/companion/companion_keeper.dart';
import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/companion_agent_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/companion/companion_page.dart';
import 'package:dsh_app/ui/companion/companion_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import 'companion_mind_sheet_test.dart' show companionMindSamples;
import 'phone_keeper_fake.dart';

final _out = Platform.environment['DSH_COMPANION_MIND_OUT'];

class _Settings extends SettingsController {
  @override
  AppSettings build() => AppSettings(loaded: true, apiKey: 'sk-old', companionPicked: companionMindSamples.first);
}

void main() {
  group('companion mind gallery', skip: _out == null ? 'set DSH_COMPANION_MIND_OUT=<folder>' : false, () {
    setUpAll(() async {
      await loadTestFonts();
      Directory(_out!).createSync(recursive: true);
    });

    for (final brightness in Brightness.values) {
      testWidgets(brightness.name, (tester) async {
        usePhoneView(tester);
        mockClipboard(tester);
        SharedPreferences.setMockInitialValues({
          'companion_mode': 'light',
          'companion_touch_hint_done': true,
          'companion_home_hint_done': true,
        });
        final root = Directory.systemTemp.createTempSync('companion-mind-gallery');
        for (final (path, text) in [
          ('runtime/live2dcubismcore.min.js', 'core'),
          ('character/index.json', '[]'),
          ('character/character.json', '{"name":"鲸鱼娘"}'),
        ]) {
          File('${root.path}/pack/$path')
            ..createSync(recursive: true)
            ..writeAsStringSync(text);
        }
        final shot = GlobalKey();
        Future<void> settle([int rounds = 8]) async {
          for (var i = 0; i < rounds; i++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
            await tester.pump(const Duration(milliseconds: 120));
          }
        }

        Future<void> dump(String name) async {
          final boundary = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            await File('$_out/$name-${brightness.name}.png').writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
          });
        }

        CompanionStageEvents? events;
        http.Response? answer;
        await tester.pumpWidget(
          RepaintBoundary(
            key: shot,
            child: testApp(
              CompanionPage(
                storeOverride: CompanionPackStore(root),
                sections: true,
                stageBuilder: (controller, e) {
                  events = e;
                  return const SizedBox.expand();
                },
              ),
              brightness: brightness,
              overrides: [
                activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
                localConnectionProvider.overrideWith(NoLocalEngine.new),
                companionPhoneKeeperProvider.overrideWithValue((_) => FakePhoneKeeper()),
                settingsProvider.overrideWith(_Settings.new),
                androidSystemFeaturesProvider.overrideWithValue(true),
                companionProviderMindsProvider.overrideWith((ref) async => companionMindSamples),
                companionLightClientProvider.overrideWithValue(() => MockClient((_) async => answer!)),
              ],
            ),
          ),
        );
        for (var i = 0; i < 100 && events == null; i++) {
          await settle(4);
        }
        events!.onReady();
        await settle(16);
        await tester.tap(find.text('她').last);
        await settle();
        await tester.scrollUntilVisible(find.text('她的模型'), 200, scrollable: find.byType(Scrollable).last);
        await settle(4);
        await dump('1-her');
        await tester.tap(find.text('她的模型'));
        await settle();
        await dump('2-model');
        Finder at(String key) => find.byKey(ValueKey('companion-mind-$key'));
        await tester.tap(at('other'));
        await settle();
        await dump('3-other');
        await tester.enterText(at('url'), 'https://openrouter.ai/api/v1');
        await tester.enterText(at('key'), 'sk-or-0123456789abcdef');
        await tester.enterText(at('model'), 'qwen/qwen4-max');
        answer = http.Response('{"error":{"message":"Insufficient credits"}}', 402);
        await tester.tap(at('try'));
        await settle();
        await dump('4-other-failed');
        answer = http.Response(
          'data: {"choices":[{"delta":{"content":"Hi"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n',
          200,
        );
        await tester.tap(at('try'));
        await settle();
        await dump('5-other-works');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 20));
      });
    }
  });
}
