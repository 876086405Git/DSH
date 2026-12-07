// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/tavern/tavern_settings.dart';
import 'package:dsh_app/ui/plugins/islands/island_platform.dart';
import 'package:dsh_app/ui/tavern/tavern_canvas_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../chat/support/harness.dart';
import '../web/support/fake_webview.dart';

class _Settings extends TavernSettingsController {
  @override
  TavernSettings build() => const TavernSettings(loaded: true, islandNoScripts: true);
}

class _UnavailableWebViewPlatform extends WebViewPlatform {}

void main() {
  testWidgets('history stays locked through the prepend draw and unlocks after an empty read', (tester) async {
    final previous = WebViewPlatform.instance;
    final previousIslands = IslandPlatform.instance;
    final web = FakeWebViewPlatform();
    IslandPlatform.instance = FakeIslandPlatform();
    WebViewPlatform.instance = web;
    addTearDown(() {
      WebViewPlatform.instance = previous ?? _UnavailableWebViewPlatform();
      IslandPlatform.instance = previousIslands;
    });
    SharedPreferences.setMockInitialValues({});
    final stream = ValueNotifier<(String, String)?>(null);
    addTearDown(stream.dispose);
    const tail = TavernCanvasEntry(mesid: 1, nodeId: 'tail', name: '', html: 'end');
    const first = TavernCanvasEntry(mesid: 0, nodeId: 'first', name: '', html: 'older');
    var entries = const [tail];
    late StateSetter rebuild;
    var available = true;
    var requested = false;
    final gate = Completer<void>();
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: StatefulBuilder(
            builder: (context, set) {
              rebuild = set;
              return TavernCanvasView(
                entries: entries,
                streaming: stream,
                onMenu: (_) {},
                onOlder: !available
                    ? null
                    : () async {
                        if (requested) return;
                        requested = true;
                        await gate.future;
                        set(() => entries = const [first, tail]);
                      },
              );
            },
          ),
        ),
        overrides: [
          tavernProvider.overrideWith((_) => PreviewTavern(tick: Duration.zero)),
          tavernSettingsProvider.overrideWith(_Settings.new),
          tavernCanvasLibrariesProvider.overrideWith((_) async => const []),
          tavernSPresetRuntimeProvider.overrideWith((_) async => ''),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final controller = web.controllers.single;
    controller.results = (script) {
      controller.scripts.add(script);
      return true;
    };
    controller.post('DshTavern', '{"page":1,"type":"ready"}');
    await tester.pumpAndSettle();
    controller.scripts.clear();
    controller.post('DshTavern', '{"page":1,"type":"older"}');
    rebuild(() => available = false);
    await tester.pump();
    controller.post('DshTavern', '{"page":1,"type":"older"}');
    await tester.pump();
    expect(controller.scripts.where((s) => s.contains('dsh.setOlder(') && s.endsWith(',true)')), isEmpty);
    rebuild(() => available = true);
    await tester.pump();
    gate.complete();
    await tester.pump();
    await tester.pumpAndSettle();

    final render = controller.scripts.indexWhere((s) => s.contains('dsh.render(') && s.contains('"first"'));
    final unlock = controller.scripts.indexWhere((s) => s.contains('dsh.setOlder(') && s.endsWith(',true)'));
    expect(render, greaterThanOrEqualTo(0));
    expect(unlock, greaterThan(render));
    controller.scripts.clear();
    controller.post('DshTavern', '{"page":1,"type":"older"}');
    await tester.pump();
    await tester.pumpAndSettle();
    expect(controller.scripts.where((s) => s.contains('dsh.setOlder(true') && s.endsWith(',true)')), hasLength(1));
    // A page click can arrive after Flutter disabled paging but before
    // the outgoing hide command ran in the page.
    rebuild(() => available = false);
    await tester.pump();
    controller.scripts.clear();
    controller.post('DshTavern', '{"page":1,"type":"older"}');
    await tester.pump();
    expect(controller.scripts.where((s) => s.contains('dsh.setOlder(false') && s.endsWith(',true)')), hasLength(1));
    rebuild(() => available = true);
    await tester.pump();
    controller.scripts.clear();
    controller.post('DshTavern', '{"page":1,"type":"older"}');
    await tester.pumpAndSettle();
    expect(controller.scripts.where((s) => s.contains('dsh.setOlder(true') && s.endsWith(',true)')), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });
}
