// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:dsh_app/tavern/tavern_canvas.dart';
import 'package:dsh_app/tavern/tavern_canvas_audio.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _SlowStore extends InMemorySharedPreferencesStore {
  _SlowStore() : super.empty();

  final started = Completer<void>(), release = Completer<void>();
  final calls = <String>[];

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    calls.add(key);
    if (!started.isCompleted) {
      started.complete();
      await release.future;
    }
    return super.setValue(type, key, value);
  }
}

class _FailOnce extends InMemorySharedPreferencesStore {
  _FailOnce(this.refuse, {Object? previous})
    : super.withData({
        'flutter.tavern.audio.one':
            previous ??
            jsonEncode({
              'bgm': {
                'list': [],
                'settings': {'volume': 80},
              },
            }),
      });

  final bool refuse;
  var failed = false;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (!failed) {
      failed = true;
      if (refuse) return false;
      throw StateError('failed');
    }
    return super.setValue(type, key, value);
  }
}

void main() {
  test('two pages open on the same chat save only their player changes', () async {
    final engine = PreviewTavern();
    final first = await engine.createChat('sample-innkeeper');
    final second = (await engine.watchChats(characterId: 'sample-innkeeper').first).single.id;
    final other = await engine.createChat('sample-navigator');
    expect(second, first);
    expect(other, isNot(first));
    const initial = {
      'bgm': {
        'list': [
          {'title': 'old', 'url': 'old.ogg'},
        ],
        'settings': {'volume': 70},
      },
      'ambient': {
        'list': [
          {'title': 'Forest Rain', 'url': 'rain.ogg'},
        ],
        'settings': {'volume': 30},
      },
    };
    SharedPreferences.setMockInitialValues({'tavern.audio.$first': jsonEncode(initial)});
    const color = Color(0xff112233);
    final page = tavernCanvasDocument(
      text: color,
      accent: color,
      muted: color,
      quote: color,
      emphasis: color,
      userTint: color,
      fontSize: 15,
      lineHeight: 1.6,
      nonce: 'audio-merge',
      page: 1,
    );
    final dir = await Directory.systemTemp.createTemp('dsh-audio-pages-');
    addTearDown(() => dir.delete(recursive: true));
    final fixture = await File('${dir.path}/page.json').writeAsString(
      jsonEncode({'html': page, 'initial': await tavernLoadAudio(first), 'other': await tavernLoadAudio(other)}),
    );
    final run = await Process.run('node', ['test/tavern/support/canvas_audio_changes.mjs', fixture.path]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    final events = jsonDecode(run.stdout as String) as List;
    expect(events, hasLength(14));
    final rooms = {'first': first, 'second': second, 'other': other};
    // The paged bridge accepts these messages without awaiting earlier writes.
    final writes = [for (final event in events) tavernSaveAudio(rooms[event['room']]!, event['state'])];
    await Future.wait(writes);
    final state = await tavernLoadAudio(first), separate = await tavernLoadAudio(other);
    final music = state['bgm'] as Map, ambient = state['ambient'] as Map;
    List<String> urls(Map channel) => [for (final v in channel['list'] as List) v['url'] as String];
    expect(urls(music), ['a.ogg', 'old.ogg', 'b.ogg', 'different-url.ogg']);
    expect(music['settings'], containsPair('muted', true));
    expect(music['settings'], containsPair('volume', 80));
    expect(urls(ambient), ['rain.ogg']);
    expect((ambient['list'] as List).single['title'], 'Forest Rain');
    expect(ambient['settings'], containsPair('volume', 24));
    expect(ambient['settings'], containsPair('muted', true));
    expect(urls(separate['ambient'] as Map), ['other.ogg']);
    expect(separate.containsKey('bgm'), isFalse);
  });
  for (final failed in [false, true]) {
    test('same-chat receipts keep their order across a slow provider (failure: $failed)', () async {
      final original = SharedPreferencesStorePlatform.instance;
      final store = _SlowStore();
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = original;
      });
      Map<String, Object> volume(int n) => {
        'channel': 'bgm',
        'settings': {'volume': n},
      };
      final first = tavernSaveAudio('one', volume(10));
      final checked = failed ? expectLater(first, throwsStateError) : first;
      await store.started.future;
      final latest = tavernSaveAudio('one', volume(80));
      final read = tavernLoadAudio('one');
      await tavernSaveAudio('two', volume(30));
      expect(store.calls, ['flutter.tavern.audio.one', 'flutter.tavern.audio.two']);
      if (failed) {
        store.release.completeError(StateError('first write failed'));
      } else {
        store.release.complete();
      }
      await checked;
      await latest;
      expect(((await read)['bgm'] as Map)['settings'], {'volume': 80});
      final committed = await store.getAll();
      expect(jsonDecode(committed['flutter.tavern.audio.one']! as String)['bgm']['settings'], {'volume': 80});
    });
  }
  for (final refusal in [false, true]) {
    test('a refused page append survives writes from both players (false result: $refusal)', () async {
      final original = SharedPreferencesStorePlatform.instance;
      final store = _FailOnce(refusal);
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = original;
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final audio = container.read(tavernCanvasAudioProvider('one').notifier);
      await expectLater(
        audio.save({
          'channel': 'bgm',
          'append': [
            {'url': 'forest.ogg'},
          ],
        }),
        throwsStateError,
      );
      expect(((await tavernLoadAudio('one'))['bgm'] as Map)['list'], isEmpty);
      await audio.save({
        'channel': 'ambient',
        'append': [
          {'url': 'birds.ogg'},
        ],
      });
      await audio.save({
        'channel': 'bgm',
        'settings': {'volume': 40},
      });
      final durable = jsonDecode((await store.getAll())['flutter.tavern.audio.one'] as String) as Map;
      expect(durable['bgm']['list'], [
        {'title': '', 'url': 'forest.ogg'},
      ]);
      expect(durable['bgm']['settings'], {'volume': 40});
      expect(durable['ambient']['list'], [
        {'title': '', 'url': 'birds.ogg'},
      ]);
    });
  }
  test('a refused edit restores a platform-decoded string-list preference', () async {
    const key = 'flutter.tavern.audio.one';
    final original = SharedPreferencesStorePlatform.instance;
    final previous = <Object?>['a', 'b'];
    final store = _FailOnce(true, previous: previous);
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = original;
    });
    await expectLater(tavernSaveAudio('one', const {}), throwsStateError);
    expect((await store.getAll())[key], previous);
    expect((await SharedPreferences.getInstance()).getStringList('tavern.audio.one'), previous);
  });

  for (final refusal in [false, true]) {
    test('a refused volume cannot return through a later mute edit (false result: $refusal)', () async {
      final original = SharedPreferencesStorePlatform.instance;
      final store = _FailOnce(refusal);
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = original;
      });
      await expectLater(
        tavernSaveAudio('one', {
          'channel': 'bgm',
          'settings': {'volume': 10},
        }),
        throwsStateError,
      );
      expect(((await tavernLoadAudio('one'))['bgm'] as Map)['settings'], {'volume': 80});
      await tavernSaveAudio('one', {
        'channel': 'bgm',
        'settings': {'muted': true},
      });
      final raw = (await store.getAll())['flutter.tavern.audio.one']! as String;
      expect(jsonDecode(raw)['bgm']['settings'], {'volume': 80, 'muted': true});
    });
  }
}
