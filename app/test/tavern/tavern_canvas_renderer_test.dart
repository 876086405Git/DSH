// ignore_for_file: depend_on_referenced_packages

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

/// Count stream deliveries before any check inside the widget's callback.
class _Islands extends FakeIslandPlatform {
  int deliveries = 0;

  @override
  Stream<IslandPlatformEvent> get events => super.events.map((event) {
    deliveries++;
    return event;
  });
}

void main() {
  testWidgets('exactly one live guard reopens the canvas for each renderer loss', (tester) async {
    final previousWeb = WebViewPlatform.instance;
    final previousIslands = IslandPlatform.instance;
    final web = FakeWebViewPlatform();
    final islands = _Islands();
    WebViewPlatform.instance = web;
    IslandPlatform.instance = islands;
    addTearDown(() {
      WebViewPlatform.instance = previousWeb ?? _UnavailableWebViewPlatform();
      IslandPlatform.instance = previousIslands;
    });
    SharedPreferences.setMockInitialValues({});
    final stream = ValueNotifier<(String, String)?>(null);
    addTearDown(stream.dispose);
    await tester.pumpWidget(
      testApp(
        Scaffold(body: TavernCanvasView(entries: const [], streaming: stream, onMenu: (_) {})),
        overrides: [
          tavernProvider.overrideWith((_) => PreviewTavern(tick: Duration.zero)),
          tavernSettingsProvider.overrideWith(_Settings.new),
          tavernSPresetRuntimeProvider.overrideWith((_) async => ''),
          tavernCanvasLibrariesProvider.overrideWith((_) async => const []),
        ],
      ),
    );
    await tester.pumpAndSettle();

    for (var loss = 1; loss <= 3; loss++) {
      expect(web.controllers, hasLength(loss));
      final old = web.controllers.last;
      islands.gone(webViewId: old.webViewIdentifier);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(islands.deliveries, loss);
      expect(web.controllers, hasLength(loss + 1));
      expect(islands.destroyed, hasLength(loss));
      expect(islands.destroyed.last, old.webViewIdentifier);
      expect(islands.attached.last.id, web.controllers.last.webViewIdentifier);
      expect(web.controllers.last.calls.where((call) => call == 'loadHtmlString'), hasLength(1));
    }

    await tester.pumpWidget(const SizedBox());
    final count = islands.deliveries;
    islands.gone();
    await tester.pump();
    expect(islands.deliveries, count, reason: 'Disposed guards release their listener, even with no mounted widget.');
    expect(islands.destroyed, orderedEquals(web.controllers.map((c) => c.webViewIdentifier)));
  });
}
