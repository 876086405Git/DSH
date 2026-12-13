// Mini app cards (```dsh-app) in light and dark: being written, running (on a
// stand-in WebView) with its error panel open, waiting for a tap, and the
// fallbacks. Look at each image after regenerating (`--update-goldens`).

// ignore_for_file: depend_on_referenced_packages

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_block.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_budget.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_session.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../support/harness.dart';
import 'dsh_ui_app_test.dart' show AppWebPlatform, scoped, settle, snake;

/// Draws a stand-in page where the WebView would be.
class _PagePlatform extends AppWebPlatform {
  @override
  PlatformWebViewWidget createPlatformWebViewWidget(PlatformWebViewWidgetCreationParams params) => _Page(params);
}

class _Page extends PlatformWebViewWidget {
  _Page(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('得分 12 · 最高 31', style: theme.textTheme.bodyMedium?.copyWith(color: ink)),
          const SizedBox(height: 12),
          Expanded(
            child: DecoratedBox(
              decoration: ShapeDecoration(color: ink.withValues(alpha: 0.05), shape: Squircle.border(12)),
              child: const SizedBox.expand(),
            ),
          ),
        ],
      ),
    );
  }
}

final _writing = '${snake.split('\n').take(3).join('\n')}\n${List.generate(39, (i) => '  .c$i{x:$i}').join('\n')}';

Widget _sheet(List<Widget> children) => AppBackdrop(
  child: SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(16, 56, 16, 40),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 24), children[i]],
      ],
    ),
  ),
);

void main() {
  setUpAll(loadTestFonts);
  tearDown(() => debugDshAppWebView = null);

  for (final brightness in Brightness.values) {
    final suffix = brightness == Brightness.dark ? 'dark' : 'light';
    testWidgets('dsh-app states ($suffix)', (tester) async {
      debugDshAppWebView = true;
      final web = _PagePlatform();
      WebViewPlatform.instance = web;
      // One place: the second app waits for a tap.
      DshAppBudget.instance = DshAppBudget(max: 1);
      usePhoneView(tester);
      tester.view.physicalSize = const Size(780, 2960);
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: _sheet([
              DshUiAppBlock(source: _writing, streaming: true, closed: false),
              scoped(const DshUiAppBlock(source: snake)),
              const DshUiAppBlock(source: '<title>番茄钟</title><main>25:00</main>'),
              const DshUiAppBlock(
                source: '<!doctype html>\n<title>单位换算</title>\n<style>\n  body { display: grid',
                closed: false,
              ),
            ]),
          ),
          brightness: brightness,
        ),
      );
      await tester.pump();
      await tester.pump();
      web.apps.single
        ..say('h', 236)
        ..say('p', 1)
        ..error('Uncaught ReferenceError: highScore is not defined')
        ..say('e', 'Failed to load script https://cdn.jsdelivr.net/npm/chart.js@4');
      await settle(tester);
      await settle(tester);
      await tester.tap(find.text('2 个错误'));
      await settle(tester);
      await settle(tester);
      await expectLater(find.byType(Scaffold), matchesGoldenFile('goldens/dsh_ui_app_states_$suffix.png'));
    });
  }
}
