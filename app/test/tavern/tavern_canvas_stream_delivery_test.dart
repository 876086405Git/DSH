import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/tavern/tavern_settings.dart';
import 'package:dsh_app/ui/plugins/islands/island_platform.dart';
import 'package:dsh_app/ui/tavern/tavern_canvas_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../chat/support/harness.dart';
import '../web/support/fake_webview.dart';

class _Settings extends TavernSettingsController {
  @override
  TavernSettings build() => const TavernSettings(loaded: true, islandNoScripts: true);

  void changeDocument() => state = state.copyWith(lowPower: !state.lowPower);
}

class _NoWeb extends WebViewPlatform {}

void main() {
  testWidgets('queued draft and cancel commands affect only the canvas document that sent them', (tester) async {
    final previousWeb = WebViewPlatform.instance;
    final previousIslands = IslandPlatform.instance;
    final web = FakeWebViewPlatform();
    WebViewPlatform.instance = web;
    IslandPlatform.instance = FakeIslandPlatform();
    addTearDown(() {
      WebViewPlatform.instance = previousWeb ?? _NoWeb();
      IslandPlatform.instance = previousIslands;
    });
    final stream = ValueNotifier<(String, String)?>(null);
    addTearDown(stream.dispose);
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: TavernCanvasView(entries: const [], streaming: stream, onMenu: (_) {}),
        ),
        overrides: [
          tavernSettingsProvider.overrideWith(_Settings.new),
          tavernProvider.overrideWithValue(PreviewTavern()),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final controller = web.controller;
    controller.results = (_) => true;
    Future<void> ready(int page) async {
      controller.post('DshTavern', jsonEncode({'type': 'ready', 'page': page}));
      await tester.pump(const Duration(milliseconds: 50));
      controller.scripts.clear();
    }

    Future<String> send((String, String)? value) async {
      stream.value = value;
      await tester.pump(const Duration(milliseconds: 50));
      return controller.scripts.removeLast();
    }

    await ready(1);
    final draft = await send(('旧"名', '<p>旧楼</p>'));
    final cancel = await send(null);
    final scope = ProviderScope.containerOf(tester.element(find.byType(TavernCanvasView)));
    (scope.read(tavernSettingsProvider.notifier) as _Settings).changeDocument();
    await tester.pumpAndSettle();
    expect(web.controllers, hasLength(1));
    expect(controller.calls.where((s) => s == 'loadHtmlString'), hasLength(2));
    await ready(2);
    final next = await send(('新名', '<p>新楼</p>'));
    final end = await send(null);
    final result = await tester.runAsync(
      () => Process.run('node', [
        '-e',
        r'''
const vm = require('node:vm');
const calls = [];
const context = vm.createContext({dsh: {page: 1, stream: (name, html) => calls.push([name, html])}});
context.window = context;
const [draft, cancel, next, end] = process.argv.slice(1);
for (const cmd of [draft, cancel]) vm.runInContext(cmd, context);
context.dsh.page = 2;
for (const cmd of [next, draft, cancel, end]) vm.runInContext(cmd, context);
console.log(JSON.stringify(calls));
''',
        draft,
        cancel,
        next,
        end,
      ], stdoutEncoding: utf8, stderrEncoding: utf8),
    );
    expect(result!.exitCode, 0, reason: result.stderr.toString());
    expect(jsonDecode(result.stdout as String), [
      ['旧"名', '<p>旧楼</p>'],
      ['', null],
      ['新名', '<p>新楼</p>'],
      ['', null],
    ]);
    await tester.pumpWidget(const SizedBox());
  });
}
