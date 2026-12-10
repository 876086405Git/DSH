// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:dsh_app/tavern/tavern_canvas_audio.dart';
import 'package:dsh_app/tavern/tavern_canvas_calls.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/tavern/tavern_settings.dart';
import 'package:dsh_app/ui/plugins/islands/island_platform.dart';
import 'package:dsh_app/ui/tavern/tavern_canvas_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../chat/support/harness.dart';
import '../web/support/fake_webview.dart';

class _Settings extends TavernSettingsController {
  @override
  TavernSettings build() => const TavernSettings(loaded: true);
}

class _UnavailablePlatform extends WebViewPlatform {}

const _saved = {
  'bgm': {
    'list': [
      {'title': 'Rain', 'url': 'rain.ogg'},
    ],
    'settings': {'volume': 80},
  },
  'ambient': {
    'list': [
      {'title': 'Wind', 'url': 'wind.ogg'},
    ],
    'settings': {'volume': 35},
  },
};

Future<Map<String, dynamic>> _players(WidgetTester tester, {String? restore, String? command}) async {
  return (await tester.runAsync(() async {
    const ink = Color(0xff112233);
    final html = tavernCanvasDocument(
      text: ink,
      accent: ink,
      muted: ink,
      quote: ink,
      emphasis: ink,
      userTint: ink,
      fontSize: 15,
      lineHeight: 1.6,
      nonce: 'audio',
      page: 1,
    );
    final dir = await Directory.systemTemp.createTemp('dsh-return-audio-');
    try {
      final file = await File('${dir.path}/commands.json')
          .writeAsString(jsonEncode({'html': html, 'saved': _saved, 'restore': restore, 'command': command}));
      final run = await Process.run(
        'node',
        ['test/tavern/support/canvas_audio_return.mjs', file.path],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      expect(run.exitCode, 0, reason: '${run.stderr}');
      return jsonDecode(run.stdout as String) as Map<String, dynamic>;
    } finally {
      await dir.delete(recursive: true);
    }
  }))!;
}

void main(){
  testWidgets('a returned confirmed player may persist edits after its startup restores failed', (tester) async {
    final oldWeb = WebViewPlatform.instance;
    final web = FakeWebViewPlatform();
    WebViewPlatform.instance = web;
    addTearDown(() => WebViewPlatform.instance = oldWeb ?? _UnavailablePlatform());
    final oldIslands = IslandPlatform.instance;
    IslandPlatform.instance = FakeIslandPlatform();
    addTearDown(() => IslandPlatform.instance = oldIslands);
    SharedPreferences.setMockInitialValues({});
    final tavern = PreviewTavern(tick: Duration.zero);
    final chat = await tavern.createChat('sample-innkeeper');
    await tavernSaveAudio(chat, _saved);
    final stream = ValueNotifier<(String, String)?>(null);
    addTearDown(stream.dispose);
    Widget page() => Scaffold(
      body: TavernCanvasView(
        entries: const [],
        streaming: stream,
        onMenu: (_) {},
        calls: TavernCanvasCalls(tavern.scripts, chatId: chat, characterId: () => null),
      ),
    );

    await tester.pumpWidget(
      testApp(
        page(),
        overrides: [
          tavernProvider.overrideWith((_) => tavern),
          tavernSettingsProvider.overrideWith(_Settings.new),
          tavernCanvasLibrariesProvider.overrideWith((_) async => const ['']),
          tavernSPresetRuntimeProvider.overrideWith((_) async => ''),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(TavernCanvasView));
    final container = ProviderScope.containerOf(context, listen: false);
    final navigator = Navigator.of(context);
    final provider = tavernCanvasAudioProvider(chat);
    final first = web.controller;
    var failures = 0;
    first.results = (script) {
      if (script.contains('dsh.setAudioState(')){
        failures++;
        throw StateError('simulated first restore refusal');
      }
      return true;
    };
    first.post('DshTavern', '{"page":1,"type":"ready"}');
    await tester.pumpAndSettle();
    expect(failures,2);
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => page())));
    await tester.pumpAndSettle();
    final second=web.controllers.last;
    second.results=(_)=>true;
    second.post('DshTavern','{"page":1,"type":"ready"}');
    await tester.pumpAndSettle();
    final upstairs=await _players(tester);
    for(final write in upstairs['newer'] as List) {
      second.post('DshTavern',jsonEncode(write));
    }
    await tester.pump();
    String? restore;
    first.results=(script){
      if(script.contains('dsh.setAudioState('))restore=script;
      return true;
    };
    navigator.pop();
    await tester.pumpAndSettle();
    expect(restore,isNotNull);
    await container.read(provider.notifier).settle('bgm',{'volume':40});
    final command=first.scripts.lastWhere((s)=>s.contains('dsh.audioControl('));
    final returned=await _players(tester,restore:restore,command:command);
    final envelope=returned['returned'] as Map;
    expect(envelope['state'],{'channel':'bgm','settings':{'volume':40}});
    first.post('DshTavern',jsonEncode(envelope));
    await tester.pumpAndSettle();
    final stored=(await tavernLoadAudio(chat))['bgm'] as Map;
    expect((stored['list'] as List).map((v)=>v['url']),['rain.ogg','forest.ogg']);
    expect(stored['settings'],containsPair('volume',40));
  });
}
