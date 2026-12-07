// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/tavern/tavern_canvas_audio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

Map<String, Object?> track(String url, int volume) => {
  'bgm': {
    'list': [
      {'url': url, 'title': url},
    ],
    'settings': {'volume': volume},
  },
};

class Gate extends InMemorySharedPreferencesStore {
  Gate(this.failure) : super.withData({'flutter.tavern.audio.red': jsonEncode(track('stable.ogg', 80))});
  final String failure;
  final entered = Completer<void>();
  final release = Completer<void>();
  int writes = 0;
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.tavern.audio.red' && writes++ == 0) {
      entered.complete();
      await release.future;
      if (failure == 'throw') throw StateError('platform write failed');
      if (failure == 'refuse') return false;
    }
    return super.setValue(type, key, value);
  }
}

void main() {
  for (final outcome in ['commit', 'refuse', 'throw']) {
    test('initial restore snapshots the committed FIFO position on $outcome', () async {
      final gate = Gate(outcome);
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesStorePlatform.instance = gate;
      final w1 = tavernSaveAudio('red', track('candidate.ogg', 20));
      final checkedWrite = outcome == 'commit' ? w1 : expectLater(w1, throwsStateError);
      await gate.entered.future;
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('tavern.audio.red'), contains('candidate.ogg'));
      bool r1Done = false;
      final r1 = tavernReadAudioForRestore('red').then((value) {
        r1Done = true;
        return value;
      });
      final w2 = tavernSaveAudio('red', {
        'channel': 'bgm',
        'settings': {'muted': true},
      });
      final r2 = tavernReadAudioForRestore('red');
      await tavernSaveAudio('blue', track('independent.ogg', 100));
      expect(await tavernReadAudioForRestore('blue'), track('independent.ogg', 100));
      final premature = r1Done;
      gate.release.complete();
      await checkedWrite;
      final beforeSecond = await r1;
      await w2;
      final afterSecond = await r2;
      final expected = outcome == 'commit' ? track('candidate.ogg', 20) : track('stable.ogg', 80);
      final channel = expected['bgm'] as Map;
      final expectedNext = {
        'bgm': {
          ...channel,
          'settings': {...(channel['settings'] as Map), 'muted': true},
        },
      };
      expect([premature, beforeSecond, afterSecond], [false, expected, expectedNext]);
    });
  }
  test('missing is confirmed, malformed is unconfirmed for startup and return', () async {
    SharedPreferences.setMockInitialValues({'tavern.audio.broken': '{'});
    expect(await tavernReadAudioForRestore('missing'), <String, Object?>{});
    expect(await tavernReadAudioForRestore('broken'), isNull);
    expect(await tavernLoadAudio('broken'), <String, Object?>{});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final panel = container.read(tavernCanvasAudioProvider('broken').notifier);
    final errors = <FlutterErrorDetails>[], restores = <Object?>[], commands = <Object?>[];
    final old = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = old);
    Future<void> page(Map<String, Object?> cmd) async {
      commands.add(cmd);
    }

    Future<void> cover(Map<String, Object?> _) async {}
    panel.attach(
      page,
      restore: (s) async {
        restores.add(s);
      },
    );
    panel.attach(cover);
    panel.detach(cover);
    await Future<void>.delayed(Duration.zero);
    expect(restores, isEmpty);
    expect(errors, hasLength(1));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('tavern.audio.broken', jsonEncode(track('fixed.ogg', 80)));
    await panel.settle('bgm', {'volume': 40});
    expect(restores, [track('fixed.ogg', 80)]);
    expect(commands, [
      {
        'type': 'bgm',
        'settings': {'volume': 40},
      },
    ]);
  });
}
