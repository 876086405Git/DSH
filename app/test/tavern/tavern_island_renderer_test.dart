// ignore_for_file: depend_on_referenced_packages

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/tavern/tavern_settings.dart';
import 'package:dsh_app/ui/plugins/islands/island_platform.dart';
import 'package:dsh_app/ui/tavern/tavern_island.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../chat/support/harness.dart';
import '../web/support/fake_webview.dart';

class _Settings extends TavernSettingsController {
  @override
  TavernSettings build() => const TavernSettings(loaded: true);
}

class _UnavailableWebViewPlatform extends WebViewPlatform {}

void main() {
  testWidgets('a shared renderer loss waits for the reader to reopen each island', (tester) async {
    final previousWeb = WebViewPlatform.instance;
    final previousIslands = IslandPlatform.instance;
    final web = FakeWebViewPlatform();
    final islands = FakeIslandPlatform();
    WebViewPlatform.instance = web;
    IslandPlatform.instance = islands;
    addTearDown(() {
      WebViewPlatform.instance = previousWeb ?? _UnavailableWebViewPlatform();
      IslandPlatform.instance = previousIslands;
    });

    const firstKey = ValueKey('first island');
    const secondKey = ValueKey('second island');
    await tester.pumpWidget(
      testApp(
        const Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TavernHtmlIsland(key: firstKey, html: '<p>First</p>'),
              TavernHtmlIsland(key: secondKey, html: '<p>Second</p>'),
            ],
          ),
        ),
        overrides: [tavernSettingsProvider.overrideWith(_Settings.new)],
      ),
    );
    await tester.pumpAndSettle();
    // A queued island can be waiting on the 48 ms timer with no frame pending.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    final first = web.controllers.first;
    final second = web.controllers.last;
    expect(web.controllers, hasLength(2));
    first.post('TavernIsland', '150');
    second.post('TavernIsland', '100');
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(firstKey)).height, 150);

    islands.gone(webViewId: second.webViewIdentifier);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text(appL10n.webPageClosed), findsNWidgets(2));
    expect(find.byKey(fakeWebViewKey), findsNothing);
    expect(islands.destroyed, unorderedEquals([first.webViewIdentifier, second.webViewIdentifier]));
    expect(tester.getSize(find.byKey(firstKey)).height, 150);
    expect(tester.getSize(find.byKey(secondKey)).height, 100);
    await tester.pump(const Duration(seconds: 1));
    expect(web.controllers, hasLength(2));

    await tester.tap(find.descendant(of: find.byKey(firstKey), matching: find.text(appL10n.webReopen)));
    await tester.pumpAndSettle();
    expect(web.controllers, hasLength(3));
    expect(find.text(appL10n.webReopen), findsOneWidget);
    final replacement = web.controllers.last;
    expect(replacement.calls.where((c) => c == 'loadHtmlString'), hasLength(1));
    expect(islands.attached.last.id, replacement.webViewIdentifier);
    first.post('TavernIsland', '390');
    first.delegate!.onPageFinished!('about:blank');
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(firstKey)).height, 150);
    expect(replacement.scripts, isEmpty);
    replacement.post('TavernIsland', '120');
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(firstKey)).height, 120);

    islands.gone(webViewId: replacement.webViewIdentifier, crashed: false);
    await tester.pump();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(web.controllers, hasLength(3));
    expect(find.text(appL10n.webReopen), findsNWidgets(2));
    expect(islands.destroyed, hasLength(3));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    expect(islands.destroyed, hasLength(3));
  });
}
