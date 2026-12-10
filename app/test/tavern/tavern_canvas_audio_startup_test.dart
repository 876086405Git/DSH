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
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../chat/support/harness.dart';
import '../web/support/fake_webview.dart';

class _Settings extends TavernSettingsController {
  void enableLowPower() => state = state.copyWith(lowPower: true);

  @override
  TavernSettings build() => const TavernSettings(loaded: true);
}

class _RefusedRead extends InMemorySharedPreferencesStore {
  _RefusedRead() : super.withData({'flutter.tavern.audio.chat': jsonEncode(tracks)});
  var reads = 0;

  @override
  Future<Map<String, Object>> getAll() {
    if (++reads == 1) throw StateError('temporary preference read failure');
    return super.getAll();
  }
}

class _HeldWrite extends InMemorySharedPreferencesStore {
  _HeldWrite(this.accept) : super.withData({'flutter.tavern.audio.chat': jsonEncode(tracks)});
  final bool accept;
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (!entered.isCompleted) {
      entered.complete();
      await release.future;
      if (!accept) return false;
    }
    return super.setValue(type, key, value);
  }
}

class _Page extends FakeWebViewController {
  _Page(super.params);
  String html = '';
  Completer<void>? holdAudio;
  int failAudio = 0;

  @override
  Future<Object> runJavaScriptReturningResult(String script) async {
    if (!script.contains('dsh.setAudioState(')) return super.runJavaScriptReturningResult(script);
    scripts.add(script);
    if (failAudio > 0) {
      failAudio--;
      throw StateError('audio delivery failed');
    }
    await holdAudio?.future;
    return true;
  }

  @override
  Future<void> runJavaScript(String script) async {
    await super.runJavaScript(script);
    if (script.contains('dsh.setAudioState(')) await holdAudio?.future;
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) {
    this.html = html;
    return super.loadHtmlString(html, baseUrl: baseUrl);
  }
}

class _Web extends FakeWebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(PlatformWebViewControllerCreationParams params) {
    final page = _Page(params);
    controllers.add(page);
    return page;
  }
}

class _UnavailablePlatform extends WebViewPlatform {}

const tracks = {
  'bgm': {
    'list': [
      {'title': '曲', 'url': 'music.ogg'},
    ],
    'settings': {'volume': 62},
  },
  'ambient': {
    'list': [
      {'title': '雨', 'url': 'rain.ogg'},
    ],
    'settings': {'volume': 32},
  },
};
Future<(_Page, _Settings, ValueNotifier<String>, _Web)> _open(WidgetTester tester) async {
  final previous = WebViewPlatform.instance;
  final web = _Web();
  WebViewPlatform.instance = web;
  final previousNative = IslandPlatform.instance;
  IslandPlatform.instance = FakeIslandPlatform();
  addTearDown(() => IslandPlatform.instance = previousNative);
  addTearDown(() => WebViewPlatform.instance = previous ?? _UnavailablePlatform());
  SharedPreferences.setMockInitialValues({
    'tavern.audio.chat': jsonEncode(tracks),
    'tavern.audio.other': jsonEncode({
      'bgm': {
        'list': [
          {'url': 'other.ogg'},
        ],
      },
    }),
  });
  final tavern = PreviewTavern(tick: Duration.zero);
  final room = ValueNotifier('chat');
  addTearDown(room.dispose);
  final calls = {
    for (final id in ['chat', 'other']) id: TavernCanvasCalls(tavern.scripts, chatId: id, characterId: () => null),
  };
  final settings = _Settings();
  final stream = ValueNotifier<(String, String)?>(null);
  addTearDown(stream.dispose);
  await tester.pumpWidget(
    testApp(
      Scaffold(
        body: ValueListenableBuilder<String>(
          valueListenable: room,
          builder: (_, id, _) => TavernCanvasView(
            key: const ValueKey('same-view'),
            entries: const [TavernCanvasEntry(mesid: 0, nodeId: 'first', name: 'reader', html: '<p>story</p>')],
            streaming: stream,
            calls: calls[id],
            onMenu: (_) {},
          ),
        ),
      ),
      overrides: [
        tavernProvider.overrideWith((_) => tavern),
        tavernSettingsProvider.overrideWith(() => settings),
        tavernCanvasLibrariesProvider.overrideWith((_) async => const ['']),
        tavernSPresetRuntimeProvider.overrideWith((_) async => ''),
      ],
    ),
  );
  await tester.pumpAndSettle();
  final page = web.controllers.single as _Page;
  expect(page.html, contains('<!doctype html>'));
  return (page, settings, room, web);
}

Future<String> _firstCard(WidgetTester tester, _Page controller, List<String> commands, {bool touched = false}) async {
  return (await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('dsh-first-audio-');
    try {
      final file = await File('${dir.path}/page.json')
          .writeAsString(jsonEncode({'html': controller.html, 'commands': commands, 'touched': touched}));
      final run = await Process.run('node', ['test/tavern/support/canvas_first_audio.mjs', file.path]);
      expect(run.exitCode, 0, reason: '${run.stderr}');
      return run.stdout as String;
    } finally {
      await dir.delete(recursive: true);
    }
  }))!;
}

void main() {
  for (final accept in [false, true]) {
    testWidgets('ready waits for the earlier same-chat platform write (accepted: $accept)', (tester) async {
      final (page, _, _, _) = await _open(tester);
      final original = SharedPreferencesStorePlatform.instance;
      final store = _HeldWrite(accept);
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = original;
      });

      final write = tavernSaveAudio('chat', {
        'channel': 'bgm',
        'list': [{'url': 'candidate.ogg'}],
      });
      final checked = accept ? write : expectLater(write, throwsStateError);
      await tester.pump();
      expect(store.entered.isCompleted, isTrue);
      var draws = 0;
      page.results = (script) {
        if (script.contains('dsh.render(')) draws++;
        return true;
      };
      page.post('DshTavern', '{"page":1,"type":"ready"}');
      await tester.pumpAndSettle();
      final premature = draws;
      store.release.complete();
      await tester.pumpAndSettle();
      await checked;
      final restores = page.scripts.where((s) => s.contains('dsh.setAudioState(')).toList();
      expect(premature, 0);
      expect(draws, 1);
      expect(restores, hasLength(1));
      final expectedUrl = accept ? 'candidate.ogg' : 'music.ogg';
      final rejectedUrl = accept ? 'music.ogg' : 'candidate.ogg';
      expect(restores.single, contains(expectedUrl));
      expect(restores.single, isNot(contains(rejectedUrl)));
      page.post('DshTavern', await _firstCard(tester, page, restores));
      await tester.pumpAndSettle();
      final players = await tavernLoadAudio('chat');
      expect(((players['bgm'] as Map)['list'] as List).single['url'], expectedUrl);
      expect((players['bgm'] as Map)['settings'], containsPair('volume', 20));
      expect((players['ambient'] as Map)['list'], tracks['ambient']!['list']);
    });
  }

  testWidgets('the first card can use the saved tracks before changing one player', (tester) async {
    final (controller, _, _, _) = await _open(tester);
    late List<String> beforeDraw;
    controller.results = (script) {
      if (script.contains('dsh.render(')) {
        beforeDraw = controller.scripts.where((s) => s.contains('dsh.setAudioState(')).toList();
      }
      return true;
    };
    controller.post('DshTavern', '{"page":1,"type":"ready"}');
    await tester.pumpAndSettle();

    // Use the first card's real save envelope, including its page identity.
    final update = await _firstCard(tester, controller, beforeDraw);
    controller.post('DshTavern', update);
    await tester.pump();
    final stored = await tavernLoadAudio('chat');
    final music = stored['bgm'] as Map, ambient = stored['ambient'] as Map;
    expect(music['list'], tracks['bgm']!['list']);
    expect((music['settings'] as Map)['volume'], 20);
    expect(ambient['list'], tracks['ambient']!['list']);
    expect((ambient['settings'] as Map)['volume'], 32);
  });
  testWidgets('a failed preference read keeps the first card from replacing saved tracks', (tester) async {
    final (page, _, _, _) = await _open(tester);
    final original = SharedPreferencesStorePlatform.instance;
    final store = _RefusedRead();
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = original;
    });

    page.results = (_) => true;
    page.post('DshTavern', '{"page":1,"type":"ready"}');
    await tester.pumpAndSettle();
    final commands = page.scripts.where((s) => s.contains('dsh.setAudioState(')).toList();
    final unsynced = await _firstCard(tester, page, commands);
    page.post('DshTavern', unsynced);
    await tester.pumpAndSettle();
    final kept = await tavernLoadAudio('chat');
    expect((kept['bgm'] as Map)['list'], tracks['bgm']!['list']);
    expect((kept['ambient'] as Map)['list'], tracks['ambient']!['list']);

    page.post('DshTavern', '{"page":1,"type":"ready"}');
    await tester.pumpAndSettle();
    final restored = page.scripts.lastWhere((s) => s.contains('dsh.setAudioState('));
    page.post('DshTavern', await _firstCard(tester, page, [restored], touched: true));
    await tester.pumpAndSettle();
    final saved = await tavernLoadAudio('chat');
    expect((saved['bgm'] as Map)['settings'], containsPair('volume', 20));
    expect((saved['ambient'] as Map)['list'], tracks['ambient']!['list']);
  });

  testWidgets('a replaced document cannot open the new page before its audio state is ready', (tester) async {
    final (controller, settings, _, _) = await _open(tester);
    final oldLoad = controller.holdAudio = Completer<void>();
    final draws = <String>[];
    controller.results = (script) {
      if (script.contains('dsh.render(')) draws.add(script);
      return true;
    };
    controller.post('DshTavern', '{"page":1,"type":"ready"}');
    await tester.pumpAndSettle();
    controller.post('DshTavern', '{"page":1,"type":"ready"}');
    await tester.pumpAndSettle();
    expect(controller.scripts.where((s) => s.contains('dsh.setAudioState(')), hasLength(1));
    settings.enableLowPower();
    await tester.pumpAndSettle();
    oldLoad.complete();
    await tester.pumpAndSettle();
    expect(draws, isEmpty);
    controller.holdAudio = null;
    controller.post('DshTavern', '{"page":2,"type":"ready"}');
    await tester.pumpAndSettle();
    expect(draws, hasLength(1));
    // A later engine reload may run the same host-supplied document again.
    controller.post('DshTavern', '{"page":2,"type":"ready"}');
    await tester.pumpAndSettle();
    expect(draws, hasLength(2));
  });
  for (final failures in [1, 2]) {
    testWidgets('a saved player survives failed startup delivery ($failures)', (tester) async {
      final (controller, _, _, _) = await _open(tester);
      controller.failAudio = failures;
      var draws = 0;
      controller.results = (script) {
        if (script.contains('dsh.render(')) draws++;
        return true;
      };
      controller.post('DshTavern', '{"page":1,"type":"ready"}');
      await tester.pumpAndSettle();
      expect(draws, 1);
      expect(controller.scripts.where((s) => s.contains('dsh.setAudioState(')), hasLength(2));
      if (failures == 2) {
        controller.post('DshTavern', '{"page":1,"type":"audio","state":{"bgm":{"list":[]},"ambient":{"list":[]}}}');
        await tester.pump();
        final beforeReload = await tavernLoadAudio('chat');
        expect((beforeReload['bgm'] as Map)['list'], tracks['bgm']!['list']);
        expect((beforeReload['ambient'] as Map)['list'], tracks['ambient']!['list']);
        controller.post('DshTavern', '{"page":1,"type":"ready"}');
        await tester.pumpAndSettle();
        expect(draws, 2);
        final restore = controller.scripts.lastWhere((s) => s.contains('dsh.setAudioState('));
        final changed = await _firstCard(tester, controller, [restore], touched: true);
        controller.post('DshTavern', changed);
        await tester.pump();
        final restored = await tavernLoadAudio('chat');
        expect((restored['bgm'] as Map)['list'], tracks['bgm']!['list']);
        expect((restored['ambient'] as Map)['list'], tracks['ambient']!['list']);
      }
      controller.post('DshTavern', '{"page":1,"type":"audio","state":{"bgm":{"list":[{"url":"user.ogg"}]}}}');
      await tester.pump();
      expect(((await tavernLoadAudio('chat'))['bgm'] as Map)['list'], [
        {'url': 'user.ogg', 'title': ''},
      ]);
    });
  }

  testWidgets('an old group cannot finish startup in another group on the same public view', (tester) async {
    final (first, _, room, web) = await _open(tester);
    final hold = first.holdAudio = Completer<void>();
    final oldDraws = <String>[];
    first.results = (script) {
      if (script.contains('dsh.render(')) oldDraws.add(script);
      return true;
    };
    first.post('DshTavern', '{"page":1,"type":"ready"}');
    await tester.pumpAndSettle();
    room.value = 'other';
    await tester.pumpAndSettle();
    final second = web.controllers.last as _Page;
    expect(second, isNot(same(first)));
    final draws = <String>[];
    second.results = (script) {
      if (script.contains('dsh.render(')) draws.add(script);
      return true;
    };
    second.post('DshTavern', '{"page":1,"type":"ready"}');
    await tester.pumpAndSettle();
    hold.complete();
    await tester.pumpAndSettle();
    expect(oldDraws, isEmpty);
    expect(draws, hasLength(1));
    final audio = second.scripts.singleWhere((s) => s.contains('dsh.setAudioState('));
    expect(audio, contains('other.ogg'));
    expect(audio, isNot(contains('rain.ogg')));
  });
}
