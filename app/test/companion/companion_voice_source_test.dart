// An external voice: what is sent, what comes back, how loud it is, and the
// order sentences play in (with the phone's voice standing in when one fails).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/speech/deepseek_speech.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_client/dsh_client.dart' show DshClient, DshConnection, DshHttpAbort, DshHttpCarrier;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/companion_notes_peer.dart';

/// Interleaved 16-bit PCM: silence followed by a tone at the given channel gains.
Uint8List _wav({int quiet = 200, int loud = 200, int rate = 16000, List<int> gains = const [1]}) {
  final samples = [
    for (var i = 0; i < rate * quiet ~/ 1000; i++) 0,
    for (var i = 0; i < rate * loud ~/ 1000; i++) (sin(2 * pi * 440 * i / rate) * 12000).round(),
  ];
  final stride = 2 * gains.length;
  final data = ByteData(44 + samples.length * stride);
  void text(int at, String s) => s.codeUnits.asMap().forEach((i, c) => data.setUint8(at + i, c));
  text(0, 'RIFF');
  data.setUint32(4, 36 + samples.length * stride, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, gains.length, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * stride, Endian.little);
  data.setUint16(32, stride, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, samples.length * stride, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    for (var channel = 0; channel < gains.length; channel++) {
      data.setInt16(44 + i * stride + channel * 2, samples[i] * gains[channel], Endian.little);
    }
  }
  return data.buffer.asUint8List();
}

class _PreviewSpeech implements DeepSeekSpeech {
  _PreviewSpeech(this.audio);
  final Stream<Uint8List> Function() audio;
  var starts = 0;
  var closes = 0;

  @override
  DeepSeekSpeechRoute get route => DeepSeekSpeechRoute.apiKey;

  @override
  Stream<Uint8List> synthesize(String text, {String voice = 'stella'}) {
    starts++;
    return audio();
  }

  @override
  Future<String> transcribe(Uint8List wav) => throw UnimplementedError();

  @override
  void close() => closes++;
}

class _PreviewSettings extends SettingsController {
  @override
  AppSettings build() => const AppSettings();
}

class _PreviewLoopback extends HttpOverrides {}

class _ObservedBridgeSpeech extends BridgeDeepSeekSpeech {
  _ObservedBridgeSpeech(DshConnection connection) : super(connection, DeepSeekSpeechRoute.hostKey);
  final ended = Completer<void>();

  @override
  Stream<Uint8List> synthesize(String text, {String voice = 'stella'}) async* {
    try {
      yield* super.synthesize(text, voice: voice);
    } finally {
      ended.complete();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('audio', () {
    test('kinds by their first bytes', () {
      expect(companionAudioKind(_wav()), 'wav');
      expect(companionAudioKind(Uint8List.fromList([...ascii.encode('ID3'), 3, 0])), 'mp3');
      expect(companionAudioKind(Uint8List.fromList([0xFF, 0xFB, 0x90, 0])), 'mp3');
      expect(companionAudioKind(Uint8List.fromList(ascii.encode('OggS....'))), 'ogg');
      expect(companionAudioKind(Uint8List.fromList(utf8.encode('{"error":1}'))), 'bin');
    });

    test('her mouth stays closed in silence and opens with the voice', () {
      final levels = companionLoudness(_wav())!;
      expect(levels, hasLength(10)); // 400 ms at 40 ms.
      expect(levels.take(5), everyElement(0));
      expect(levels.skip(5), everyElement(greaterThan(0.6)));
      expect(levels, everyElement(lessThanOrEqualTo(0.9)));
      expect(companionLoudness(Uint8List.fromList([0xFF, 0xFB, 0, 0])), isNull);
    });

    for (final (name, gains) in [
      ('left', [1, 0]), ('right', [0, 1]), ('opposite phase', [1, -1]),
    ]) {
      test('a stereo voice on $name keeps the same timing as mono', () {
        final mono = companionLoudness(_wav(quiet: 80, loud: 80))!;
        final stereo = companionLoudness(_wav(quiet: 80, loud: 80, gains: gains))!;
        expect(mono.take(2), everyElement(0));
        expect(mono.skip(2), everyElement(greaterThan(0.6)));
        expect(stereo, hasLength(mono.length));
        for (var i = 0; i < mono.length; i++) {
          expect(stereo[i], closeTo(mono[i], 1e-9));
        }
      });
    }

    test('one sounding channel is quieter than the same tone sounding in both', () {
      const rate = 16000;
      const frameBytes = rate * 40 ~/ 1000 * 4;
      final wav = _wav(quiet: 0, loud: 80, rate: rate, gains: [1, 1]);
      wav.setRange(44 + frameBytes, 44 + 2 * frameBytes, wav, 44);
      final data = ByteData.sublistView(wav);
      for (var at = 44; at < 44 + frameBytes; at += 4) {
        data.setInt16(at, 0, Endian.little);
      }
      final levels = companionLoudness(wav)!;
      expect(levels, hasLength(2));
      expect(levels.first, closeTo(0.9 * pow(sqrt(0.5), 0.7), 1e-9));
      expect(levels.last, closeTo(0.9, 1e-9));
    });

    test('a silent stereo recording keeps her mouth closed', () {
      expect(companionLoudness(_wav(quiet: 0, loud: 80, gains: [0, 0])), [0.0, 0.0]);
    });
  });

  group('fetch', () {
    test('OpenAI-compatible: the speech endpoint, the key, the voice, wav please', () async {
      late http.Request sent;
      final client = MockClient((request) async {
        sent = request;
        return http.Response.bytes(_wav(), 200);
      });
      const settings = CompanionVoiceSettings(
        source: CompanionVoiceSource.openai,
        openaiBase: 'https://api.siliconflow.cn/v1/',
        openaiKey: 'sk-test',
        openaiModel: 'FunAudioLLM/CosyVoice2-0.5B',
        openaiVoice: 'FunAudioLLM/CosyVoice2-0.5B:anna',
      );
      final audio = await fetchCompanionVoice(settings, '你好呀', client);
      expect(sent.url.toString(), 'https://api.siliconflow.cn/v1/audio/speech');
      expect(sent.headers['authorization'], 'Bearer sk-test');
      expect(jsonDecode(sent.body), {
        'model': 'FunAudioLLM/CosyVoice2-0.5B',
        'input': '你好呀',
        'voice': 'FunAudioLLM/CosyVoice2-0.5B:anna',
        'response_format': 'wav',
      });
      expect(audio.ext, 'wav');
    });

    test('custom POST: headers per line, the text escaped inside the template', () async {
      late http.Request sent;
      final client = MockClient((request) async {
        sent = request;
        return http.Response.bytes([0xFF, 0xFB, 0x90, 0x00], 200);
      });
      const settings = CompanionVoiceSettings(
        source: CompanionVoiceSource.custom,
        customUrl: 'http://192.168.1.5:9880/tts',
        customHeaders: 'X-Token: abc\nbroken line\nX-Speaker: 鲸鱼娘',
        customBody: '{"text": "{text}", "lang": "zh"}',
      );
      final audio = await fetchCompanionVoice(settings, '她说"你好"\n然后笑了', client);
      expect(sent.method, 'POST');
      expect(sent.headers['X-Token'], 'abc');
      expect(sent.headers['X-Speaker'], '鲸鱼娘');
      expect(jsonDecode(sent.body), {'text': '她说"你好"\n然后笑了', 'lang': 'zh'});
      expect(audio.ext, 'mp3');
    });

    test('custom GET with the text in the URL; JSON replies by field, base64 or link', () async {
      final wav = _wav(quiet: 0, loud: 40);
      final client = MockClient((request) async {
        if (request.url.path == '/speak') {
          expect(request.method, 'GET');
          expect(request.url.queryParameters['q'], '早上好');
          return http.Response(
            jsonEncode({
              'data': {'audio': base64.encode(wav)},
            }),
            200,
          );
        }
        if (request.url.path == '/link') {
          return http.Response(
            jsonEncode({
              'items': [
                {'url': 'https://cdn.example/a.wav'},
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'cdn.example') return http.Response.bytes(wav, 200);
        return http.Response('', 404);
      });
      final b64 = await fetchCompanionVoice(
        const CompanionVoiceSettings(
          source: CompanionVoiceSource.custom,
          customUrl: 'https://tts.example/speak?q={text}',
          customPost: false,
          customField: 'data.audio',
        ),
        '早上好',
        client,
      );
      expect(b64.bytes, wav);
      final link = await fetchCompanionVoice(
        const CompanionVoiceSettings(
          source: CompanionVoiceSource.custom,
          customUrl: 'https://tts.example/link',
          customField: 'items.0.url',
        ),
        '早上好',
        client,
      );
      expect(link.ext, 'wav');
    });

    test('failures say why', () async {
      Future<String> why(http.Response response, {String field = ''}) async {
        try {
          await fetchCompanionVoice(
            CompanionVoiceSettings(
              source: CompanionVoiceSource.custom,
              customUrl: 'https://x.example',
              customField: field,
            ),
            'hi',
            MockClient((_) async => response),
          );
          return 'no error';
        } on CompanionVoiceError catch (error) {
          return error.reason;
        }
      }

      expect(await why(http.Response('{"error":"bad key"}', 401)), startsWith('HTTP 401'));
      expect(await why(http.Response('{"error":"quota"}', 200)), 'not audio');
      expect(await why(http.Response('{"data":{}}', 200), field: 'data.audio'), 'no field data.audio');
      expect(await why(http.Response('<html>', 200), field: 'data'), 'reply is not JSON');
    });
  });

  group('presets', () {
    Future<http.Request> sentBy(CompanionVoiceSettings settings, http.Response Function(http.Request) reply) async {
      late http.Request sent;
      await fetchCompanionVoice(
        settings,
        '你好呀',
        MockClient((request) async {
          if (request.url.host == 'oss.example') return http.Response.bytes(_wav(quiet: 0, loud: 40), 200);
          sent = request;
          return reply(request);
        }),
      );
      return sent;
    }

    test('MiMo: chat completions, the line as the assistant, the style as the user, base64 WAV back', () async {
      const settings = CompanionVoiceSettings(
        source: CompanionVoiceSource.preset,
        presetKeys: {'mimo': 'mimo-key'},
        presetVoices: {'mimo': '茉莉'},
      );
      expect(settings.configured, isTrue);
      final sent = await sentBy(
        settings,
        (_) => http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'audio': {'data': base64.encode(_wav(quiet: 0, loud: 40))},
                },
              },
            ],
          }),
          200,
        ),
      );
      expect(sent.url.toString(), 'https://api.xiaomimimo.com/v1/chat/completions');
      expect(sent.headers['api-key'], 'mimo-key');
      expect(sent.headers['Authorization'], 'Bearer mimo-key');
      expect(jsonDecode(sent.body), {
        'model': 'mimo-v2.5-tts',
        'messages': [
          {'role': 'user', 'content': companionVoiceStyleDefault},
          {'role': 'assistant', 'content': '你好呀'},
        ],
        'audio': {'format': 'wav', 'voice': '茉莉'},
      });
    });

    test('OpenAI takes the style as instructions; SiliconFlow names its voices; Bailian links its audio', () async {
      final openai = await sentBy(
        const CompanionVoiceSettings(
          source: CompanionVoiceSource.preset,
          preset: 'openai',
          presetKeys: {'openai': 'sk-o'},
          presetStyle: '轻声细语',
        ),
        (_) => http.Response.bytes(_wav(quiet: 0, loud: 40), 200),
      );
      expect(openai.url.toString(), 'https://api.openai.com/v1/audio/speech');
      expect(jsonDecode(openai.body), containsPair('instructions', '轻声细语'));
      expect(jsonDecode(openai.body), containsPair('voice', 'coral'));

      final silicon = await sentBy(
        const CompanionVoiceSettings(
          source: CompanionVoiceSource.preset,
          preset: 'siliconflow',
          presetKeys: {'siliconflow': 'sk-s'},
          presetVoices: {'siliconflow': 'anna'},
        ),
        (_) => http.Response.bytes(_wav(quiet: 0, loud: 40), 200),
      );
      expect(silicon.url.toString(), 'https://api.siliconflow.cn/v1/audio/speech');
      expect(jsonDecode(silicon.body), containsPair('voice', 'FunAudioLLM/CosyVoice2-0.5B:anna'));
      expect(jsonDecode(silicon.body), isNot(contains('instructions')));

      final bailian = await sentBy(
        const CompanionVoiceSettings(
          source: CompanionVoiceSource.preset,
          preset: 'bailian',
          presetKeys: {'bailian': 'sk-b'},
        ),
        (_) => http.Response(
          jsonEncode({
            'output': {
              'audio': {'url': 'https://oss.example/a.wav'},
            },
          }),
          200,
        ),
      );
      expect(bailian.headers['Authorization'], 'Bearer sk-b');
      expect(jsonDecode(bailian.body), {
        'model': 'qwen3-tts-flash',
        'input': {'text': '你好呀', 'voice': 'Cherry'},
      });
    });

    test('MiMo cloning: the cloning model, the recording as the voice', () async {
      final folder = Directory.systemTemp.createTempSync('companion-clone');
      addTearDown(() => folder.deleteSync(recursive: true));
      final sample = File('${folder.path}/voice-sample.wav')..writeAsBytesSync(_wav(quiet: 0, loud: 200));
      final settings = CompanionVoiceSettings(
        source: CompanionVoiceSource.preset,
        presetKeys: const {'mimo': 'mimo-key'},
        cloneOn: true,
        cloneSample: sample.path,
      );
      expect(settings.cloning, isTrue);
      expect(settings.configured, isTrue);
      expect(settings.copyWith(cloneSample: '').configured, isFalse);
      final sent = await sentBy(
        settings,
        (_) => http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'audio': {'data': base64.encode(_wav(quiet: 0, loud: 40))},
                },
              },
            ],
          }),
          200,
        ),
      );
      final body = jsonDecode(sent.body) as Map;
      expect(body['model'], 'mimo-v2.5-tts-voiceclone');
      final voice = (body['audio'] as Map)['voice'] as String;
      expect(voice, startsWith('data:audio/wav;base64,'));
      expect(base64.decode(voice.substring(voice.indexOf(',') + 1)), sample.readAsBytesSync());
    });

    test('a kept recording: mp3 or wav only, 7 MB at most, nothing half-written left', () async {
      final folder = Directory.systemTemp.createTempSync('companion-keep');
      addTearDown(() => folder.deleteSync(recursive: true));
      final wav = _wav(quiet: 0, loud: 200);
      final kept = await companionKeepRecording(Stream.value(wav), folder);
      expect(kept.path, endsWith('voice-sample.wav'));
      expect(kept.readAsBytesSync(), wav);
      expect(
        companionRecordingLength(Uint8List.fromList(wav.take(44).toList()), wav.length),
        const Duration(milliseconds: 200),
      );

      Future<String> refused(Stream<List<int>> bytes) async {
        try {
          await companionKeepRecording(bytes, folder);
          return 'kept';
        } on CompanionVoiceError catch (error) {
          return error.reason;
        }
      }

      expect(await refused(Stream.value(utf8.encode('hello, not audio'))), 'not-audio');
      expect(await refused(Stream.fromIterable(List.generate(8, (_) => List.filled(1024 * 1024, 0)))), 'too-large');
      // The good one is still the one kept, and nothing else is lying around.
      expect(folder.listSync().map((f) => f.uri.pathSegments.last), ['voice-sample.wav']);
    });

    test('a preset without its key is not set up; keys stay out of plain preferences', () {
      const settings = CompanionVoiceSettings(source: CompanionVoiceSource.preset, presetKeys: {'openai': 'sk-o'});
      expect(settings.configured, isFalse); // MiMo is chosen, its key is missing.
      expect(jsonEncode(settings.plain()), isNot(contains('sk-o')));
    });
  });

  group('settings', () {
    test('keys and headers stay out of plain preferences', () {
      const settings = CompanionVoiceSettings(openaiKey: 'sk-secret', customHeaders: 'Authorization: Bearer x');
      expect(jsonEncode(settings.plain()), isNot(contains('sk-secret')));
      expect(jsonEncode(settings.plain()), isNot(contains('Bearer')));
      final back = CompanionVoiceSettings.fromPlain(jsonDecode(jsonEncode(settings.plain())), on: true);
      expect(back.on, isTrue);
      expect(back.openaiKey, '');
      expect(back.source, CompanionVoiceSource.system);
    });

    test('her persona: the person\'s part first, the app\'s rules always after', () {
      expect(companionPersona(), companionPersonaCore);
      expect(companionPersonaCore, startsWith(companionPersonaDefault));
      final own = companionPersona(custom: '你是一只猫娘。', name: '小蓝', callMe: '阿周');
      expect(own, startsWith('你的名字是「小蓝」。\n你是一只猫娘。\n称呼对方为「阿周」。'));
      expect(own, endsWith('你就去做。'));
      expect(own, contains(companionPersonaRules));
      expect(companionPersona(custom: '你是一只猫娘。', tools: true), isNot(contains('用不上工具')));
      expect(companionPersona(custom: '你是一只猫娘。', tools: true), endsWith('不念步骤、编号或工具名。'));
    });

    test('her persona under the name she was given', () {
      expect(companionPersona(name: null), companionPersonaCore);
      expect(companionPersona(name: '  '), companionPersonaCore);
      expect(companionPersona(name: '小蓝'), startsWith('你是小蓝，一只'));
    });

    test('tool-enabled chat remembers worthwhile details without waiting to be asked', () {
      for (final custom in [null, '你是一只猫娘。']) {
        final prompt = companionLightSystem(persona: companionPersona(custom: custom, tools: true));
        expect(prompt, contains('主动用 remember'));
        expect(prompt, contains('不用等对方说「记住」'));
        expect(prompt, contains('事实、喜好、计划、心情'));
        expect(prompt, contains('一起看屏'));
        expect(prompt, contains('不重复建卡'));
      }
      expect(companionPersona(), isNot(contains('主动用 remember')));
    });
  });

  group('speaker', () {
    const channel = MethodChannel('dsh/companion_voice');
    late List<MethodCall> calls;
    late Directory folder;

    setUp(() {
      calls = [];
      folder = Directory.systemTemp.createTempSync('companion-speaker');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'ready' || 'speak' || 'play' => true,
          _ => null,
        };
      });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      try {
        folder.deleteSync(recursive: true);
      } on FileSystemException {
        // The system clears temp.
      }
    });

    Future<void> native(String type, String id, {int? start, int? end}) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('event', {
              'type': type,
              'id': id,
              'start': ?start,
              'end': ?end,
            }),
          ),
          (_) {},
        );

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(done(), isTrue);
    }

    test('a fetched right-channel voice carries its levels when native playback starts', () async {
      final bytes = _wav(quiet: 80, loud: 80, gains: [0, 1]);
      final speaker = CompanionSpeaker(CompanionVoice(), () => MockClient((_) async => http.Response.bytes(bytes, 200)),
          () async => folder);
      addTearDown(speaker.dispose);
      final start = speaker.events.firstWhere((event) => event.type == CompanionVoiceEventType.start);
      await speaker.ready(const CompanionVoiceSettings(on: true, source: CompanionVoiceSource.openai));
      speaker.speak('stereo', '我听见了。');
      await until(() => calls.any((call) => call.method == 'play'));
      final play = calls.singleWhere((call) => call.method == 'play');
      expect(await File((play.arguments as Map)['path'] as String).readAsBytes(), bytes);
      await native('start', 'stereo');
      final levels = (await start).loudness!;
      await native('done', 'stereo');
      expect(levels, hasLength(4));
      expect(levels.take(2), everyElement(0));
      expect(levels.skip(2), everyElement(greaterThan(0.6)));
    });

    test('fetched sentences play in order, each after the one before; a failed one is read by the phone', () async {
      final client = MockClient((request) async {
        final text = (jsonDecode(request.body) as Map)['input'];
        if (text == '坏的。') return http.Response('nope', 500);
        return http.Response.bytes(_wav(quiet: 0, loud: 80), 200);
      });
      final speaker = CompanionSpeaker(CompanionVoice(), () => client, () async => folder);
      addTearDown(speaker.dispose);
      final events = <CompanionVoiceEvent>[];
      speaker.events.listen(events.add);
      expect(await speaker.ready(const CompanionVoiceSettings(on: true, source: CompanionVoiceSource.openai)), isTrue);
      await until(() => calls.any((c) => c.method == 'ready'));

      speaker
        ..speak('a', '第一句。')
        ..speak('b', '坏的。')
        ..speak('c', '第三句。');
      await until(() => calls.where((c) => c.method == 'play').length == 1);
      expect((calls.lastWhere((c) => c.method == 'play').arguments as Map)['id'], 'a');
      await native('start', 'a');
      await until(() => events.any((e) => e.type == CompanionVoiceEventType.start && e.id == 'a'));
      expect(events.firstWhere((e) => e.id == 'a').loudness, isNotEmpty);

      await native('done', 'a');
      // b couldn't be fetched: the phone's voice reads it, and says so.
      await until(() => calls.any((c) => c.method == 'speak'));
      expect((calls.lastWhere((c) => c.method == 'speak').arguments as Map)['text'], '坏的。');
      expect(events.map((e) => (e.type, e.id)), contains((CompanionVoiceEventType.fallback, 'b')));
      expect(calls.where((c) => c.method == 'play'), hasLength(1));

      await native('done', 'b');
      await until(() => calls.where((c) => c.method == 'play').length == 2);
      expect((calls.lastWhere((c) => c.method == 'play').arguments as Map)['id'], 'c');
      await native('done', 'c');
      // Played files don't stay.
      await until(() => folder.listSync().isEmpty);
    });

    for (final external in [false, true]) {
      test('a flushed sentence can start before the retired admission answers (external: $external)', () async {
        final first = Completer<void>(), rejected = Completer<bool>();
        final events = <CompanionVoiceEvent>[];
        final speaker = CompanionSpeaker(
          CompanionVoice(), () => MockClient((_) async => http.Response('unavailable', 503)), () async => folder,
        );
        addTearDown(() {
          if (!rejected.isCompleted) rejected.complete(false);
          speaker.dispose();
        });
        speaker.events.listen(events.add);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'speak' && (call.arguments as Map)['id'] == 'old') {
            first.complete();
            return rejected.future;
          }
          return call.method == 'ready' || call.method == 'speak';
        });
        await speaker.ready(CompanionVoiceSettings(
          on: true, source: external ? CompanionVoiceSource.openai : CompanionVoiceSource.system,
        ));
        speaker.speak('old', '旧句。');
        await first.future.timeout(const Duration(seconds: 2));
        speaker.speak('new', '新句。', flush: true);
        await until(() => calls.any((c) => c.method == 'speak' && (c.arguments as Map)['id'] == 'new'));
        rejected.complete(false);
        await native('done', 'new');
        await until(() => events.any((e) => e.id == 'new' && e.type == CompanionVoiceEventType.done));
        expect(events.where((e) => e.id == 'old' && e.type == CompanionVoiceEventType.error), isEmpty);
      });
    }

    test('disposing a short phone fallback while its admission is pending retires its refusal', () async {
      final first = Completer<void>(), rejected = Completer<bool>();
      final speaker = CompanionSpeaker(
        CompanionVoice(), () => MockClient((_) async => http.Response('unavailable', 503)), () async => folder,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'speak') {
          first.complete();
          return rejected.future;
        }
        return call.method == 'ready';
      });
      await speaker.ready(const CompanionVoiceSettings(on: true, source: CompanionVoiceSource.openai));
      speaker.speak('retired', '这句很短。');
      await first.future.timeout(const Duration(seconds: 2));
      final closed = speaker.events.drain<void>();
      speaker.dispose();
      await closed;
      rejected.complete(false);
      await Future<void>.delayed(Duration.zero);
    });

    test('a cold phone fallback waits for startup without holding a stopped queue', () async {
      final phoneReady = Completer<bool>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'ready' => phoneReady.future,
          'speak' || 'play' => true,
          _ => null,
        };
      });
      final client = MockClient((request) async {
        final text = (jsonDecode(request.body) as Map)['input'];
        return text == '接着说。' ? http.Response.bytes(_wav(quiet: 0, loud: 40), 200) : http.Response('', 503);
      });
      final speaker = CompanionSpeaker(CompanionVoice(), () => client, () async => folder);
      addTearDown(() {
        if (!phoneReady.isCompleted) phoneReady.complete(false);
        speaker.dispose();
      });
      final events = <CompanionVoiceEvent>[];
      speaker.events.listen(events.add);
      expect(await speaker.ready(const CompanionVoiceSettings(on: true, source: CompanionVoiceSource.openai)), isTrue);

      speaker.speak('stopped', '停下这句。');
      await until(() => speaker.lastError == 'HTTP 503');
      speaker.stop();
      speaker.speak('next', '接着说。');
      await until(() => calls.any((c) => c.method == 'play' && (c.arguments as Map)['id'] == 'next'));
      await native('done', 'next');

      speaker.speak('fallback', '手机读这一句。');
      await until(() => speaker.lastError == 'HTTP 503');
      phoneReady.complete(true);
      await until(
        () =>
            calls.any((c) => c.method == 'speak') ||
            events.any((e) => e.id == 'fallback' && e.type == CompanionVoiceEventType.error),
      );
      expect(
        [
          for (final call in calls)
            if (call.method == 'play' || call.method == 'speak')
              (call.method, (call.arguments as Map)['id'], (call.arguments as Map)['text']),
        ],
        [('play', 'next', null), ('speak', 'fallback', '手机读这一句。')],
      );
      await native('done', 'fallback');
    });

    test(
      "the phone's voice set without ready (chosen mid-call): the engine starts first; a refused line ends",
      () async {
        final client = MockClient((_) async => http.Response('', 500));
        final speaker = CompanionSpeaker(CompanionVoice(), () => client, () async => folder);
        addTearDown(speaker.dispose);
        final events = <CompanionVoiceEvent>[];
        speaker.events.listen(events.add);
        speaker.settings = const CompanionVoiceSettings(on: true);
        speaker
          ..speak('a', '一。')
          ..speak('b', '二。');
        await until(() => calls.where((c) => c.method == 'speak').length == 2);
        expect(calls.map((c) => c.method).where((m) => m != 'stop'), ['ready', 'speak', 'speak']);
        expect(calls.where((c) => c.method == 'speak').map((c) => (c.arguments as Map)['id']), ['a', 'b']);

        // The engine won't take it: no progress will come, so it ends here.
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async => false,
        );
        speaker.speak('c', '三。');
        await until(() => events.any((e) => e.id == 'c'));
        expect(events.singleWhere((e) => e.id == 'c').type, CompanionVoiceEventType.error);
      },
    );

    for (final character in ['か\u3099', '👩‍🔬', '🇸🇬', '。\uFE00']) {
      test('system speech keeps a written character together at the input limit ($character)', () {
        final prefix = '甲' * (3999 - String.fromCharCode(character.runes.first).length);
        expect(companionSystemSpeechParts('$prefix$character后文'), [prefix, '$character后文']);
      });
    }

    for (final separator in ['\u000b', '\u000c', '\u2028', '\u2029']) {
      final code = separator.codeUnitAt(0).toRadixString(16);
      test('a displayed hard break speaks the completed line once (U+$code)', () {
        final lines = CompanionPhoneLines();
        final partial = '第一行$separator下一';
        expect(lines.read(partial, steps: 0, running: true).say, '第一行');
        expect(lines.read(partial, steps: 0, running: true).say, isEmpty);
        expect(lines.read('$partial句话', steps: 0, running: false).say, '下一句话');
      });
    }

    test('displayed hard breaks keep the same step cut as a newline through streaming corrections', () {
      for (final separator in ['\u000b', '\u000c', '\u2028', '\u2029']) {
        final expected = CompanionPhoneLines();
        final actual = CompanionPhoneLines();
        for (final (words, steps, running) in [
          ('南\n北\n', 1, true),
          ('大海\n北\n后', 1, true),
          ('大海\n北\n后\n北\n', 1, true),
          ('大海\n北\n后\n北\n余下', 1, true),
          ('大海\n北\n后\n北\n余下', 1, false),
        ]) {
          final reference = expected.read(words, steps: steps, running: running);
          final replay = actual.read(words.replaceAll('\n', separator), steps: steps, running: running);
          expect(replay.line.replaceAll(separator, '\n'), reference.line);
          expect(replay.say.replaceAll(separator, '\n'), reference.say);
        }
      }
    });

    test('inline whitespace does not finish an utterance while its line is arriving', () {
      for (final separator in [' ', '\t', '\r', '\u0085', '\u00a0']) {
        final words = '第一行$separator下一';
        expect(companionSpeakable(words, 0, final_: false), ('', 0));
        expect(companionSpeakable(words, 0, final_: true), (words, words.length));
      }
    });

    test('a decorated sentence stop stays on its spoken sentence', () {
      expect(companionSystemSpeechParts('好。\uFE00过后还有', limit: 5), ['好。\uFE00', '过后还有']);
    });

    test('a single family emoji longer than one utterance preserves every scalar', () {
      const text = '👩‍👩‍👧‍👦好';
      final parts = companionSystemSpeechParts(text, limit: 5).toList();
      expect(parts.join(), text);
      for (final part in parts) {
        expect(part.length, inInclusiveRange(1, 5));
        expect(utf8.decode(utf8.encode(part)), part);
      }
    });

    test('one failed long fetch reads the whole line once, with its original progress and terminal ID', () async {
      final long = '${'甲' * 119}🐳${'乙' * 117}が${'乙' * 3900}。';
      final fetched = <String>[];
      final voice = CompanionVoice();
      final speaker = CompanionSpeaker(
        voice,
        () => MockClient((request) async {
          final text = (jsonDecode(request.body) as Map)['input'] as String;
          fetched.add(text);
          return text == long ? http.Response('unavailable', 503) : http.Response.bytes(_wav(), 200);
        }),
        () async => folder,
      );
      final other = CompanionSpeaker(voice, () => throw StateError('no fetch'), () async => folder);
      addTearDown(speaker.dispose);
      addTearDown(other.dispose);
      final events = <CompanionVoiceEvent>[];
      final unrelated = <CompanionVoiceEvent>[];
      speaker.events.listen(events.add);
      other.events.listen(unrelated.add);
      await speaker.ready(const CompanionVoiceSettings(on: true, source: CompanionVoiceSource.openai));
      expect(await speaker.warmPhone(), isTrue);
      speaker
        ..speak('long', long)
        ..speak('next', '下一句。');

      final heard = StringBuffer();
      final ids = <String>{};
      var count = 0;
      while (heard.length < long.length) {
        count++;
        await until(() => calls.where((c) => c.method == 'speak').length == count);
        expect(calls.where((c) => c.method == 'play'), isEmpty);
        final args = calls.lastWhere((c) => c.method == 'speak').arguments as Map;
        final id = args['id'] as String;
        final text = args['text'] as String;
        expect(ids.add(id), isTrue);
        expect(text.length, inInclusiveRange(1, 3999));
        if (count == 1) expect(text, '甲' * 119);
        if (count == 2) expect(text, '🐳${'乙' * 117}');
        await native('start', id);
        await native('range', id, start: 0, end: text.length);
        await until(() => events.any((e) => e.type == CompanionVoiceEventType.range && e.start == heard.length));
        expect(events.last.end, heard.length + text.length);
        expect(events.any((e) => e.type == CompanionVoiceEventType.done), isFalse);
        heard.write(text);
        await native('done', id);
        await native('done', id); // Duplicate receipts can arrive after the next piece is admitted.
      }
      await until(() => calls.any((c) => c.method == 'play'));
      expect(heard.toString(), long);
      expect(fetched, unorderedEquals([long, '下一句。']));
      expect(events.every((e) => e.id == 'long'), isTrue);
      for (final type in [
        CompanionVoiceEventType.fallback,
        CompanionVoiceEventType.start,
        CompanionVoiceEventType.done,
      ]) {
        expect(events.where((e) => e.type == type), hasLength(1));
      }
      expect(unrelated, isEmpty);
      expect(calls.singleWhere((c) => c.method == 'play').arguments['id'], 'next');
      await native('done', 'next');
      await until(() => folder.listSync().isEmpty);
    });

    testWidgets('ongoing fallback progress renews the minute guard; a silent engine errors without advancing', (
      tester,
    ) async {
      final speaker = CompanionSpeaker(
        CompanionVoice(),
        () => MockClient((_) async => http.Response('', 503)),
        () async => folder,
      );
      addTearDown(speaker.dispose);
      final events = <CompanionVoiceEvent>[];
      speaker.events.listen(events.add);
      await speaker.ready(const CompanionVoiceSettings(on: true, source: CompanionVoiceSource.openai));
      expect(await speaker.warmPhone(), isTrue);
      speaker.speak('slow', '读' * 4000);
      await tester.pump();
      final first = calls.singleWhere((c) => c.method == 'speak').arguments['id'] as String;
      await tester.pump(const Duration(seconds: 59));
      await native('range', first, start: 0, end: 2);
      await tester.pump();
      await tester.pump(const Duration(seconds: 59));
      expect(events.map((e) => e.type), [CompanionVoiceEventType.fallback, CompanionVoiceEventType.range]);
      await tester.pump(const Duration(seconds: 1));
      await native('done', first);
      await tester.pump();
      expect(events.last.id, 'slow');
      expect(events.last.type, CompanionVoiceEventType.error);
      expect(events.where((e) => e.type == CompanionVoiceEventType.done), isEmpty);
      expect(calls.where((c) => c.method == 'speak'), hasLength(1));
    });

    for (final cancel in [false, true]) {
      test('a long clip refused by native stops between parts (explicit stop: $cancel)', () async {
        var fetched = 0;
        final speaker = CompanionSpeaker(
          CompanionVoice(),
          () => MockClient((_) async {
            fetched++;
            return http.Response.bytes(_wav(), 200);
          }),
          () async => folder,
        );
        addTearDown(speaker.dispose);
        final events = <CompanionVoiceEvent>[];
        speaker.events.listen(events.add);
        final secondAdmission = Completer<bool>();
        var admitted = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
          call,
        ) async {
          calls.add(call);
          if (call.method == 'ready') return true;
          if (call.method == 'play') return false;
          if (call.method == 'speak') return ++admitted == 1 ? true : secondAdmission.future;
          return null;
        });
        await speaker.ready(const CompanionVoiceSettings(on: true, source: CompanionVoiceSource.openai));
        expect(await speaker.warmPhone(), isTrue);
        speaker.speak('long', '答' * 4000);
        await until(() => admitted == 1);
        final first = calls.lastWhere((c) => c.method == 'speak').arguments['id'] as String;
        await native('start', first);
        await native('done', first);
        await until(() => admitted == 2);
        final second = calls.lastWhere((c) => c.method == 'speak').arguments['id'] as String;
        if (cancel) speaker.stop();
        secondAdmission.complete(cancel);
        final terminal = cancel ? CompanionVoiceEventType.stopped : CompanionVoiceEventType.error;
        await until(() => events.any((e) => e.type == terminal));
        await native('start', second);
        await native('done', second);
        await Future<void>.delayed(Duration.zero);
        expect(events.map((e) => (e.id, e.type)), [
          ('long', CompanionVoiceEventType.fallback),
          ('long', CompanionVoiceEventType.start),
          ('long', terminal),
        ]);
        expect(admitted, 2);
        expect(fetched, 1);
        expect(calls.where((c) => c.method == 'play'), hasLength(1));
        await until(() => folder.listSync().isEmpty);
      });
    }

    test('each fetched preview keeps its own file until native admission answers', () async {
      const external = CompanionVoiceSettings(on: true, source: CompanionVoiceSource.openai);
      final nativeVoice = CompanionVoice();
      final wav = _wav(quiet: 0, loud: 40);
      http.Client client() => MockClient((_) async => http.Response.bytes(wav, 200));
      final room = CompanionSpeaker(nativeVoice, client, () async => folder);
      final shared = CompanionSpeaker(nativeVoice, client, () async => folder);
      addTearDown(room.dispose);
      addTearDown(shared.dispose);
      final firstAnswer = Completer<bool>();
      final files = <File>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'play') return null;
        final args = call.arguments as Map;
        final file = File(args['path'] as String);
        files.add(file);
        if (files.length == 1) return firstAnswer.future;
        return false;
      });
      final first = room.preview(external, '小屋试听。');
      try {
        await until(() => files.isNotEmpty);
        expect(files[0].readAsBytesSync(), wav);
        expect(await shared.preview(external, '通用试听。'), 'cannot play wav');
        expect(files, hasLength(2));
        expect(files[1].path, isNot(files[0].path));
        await until(() => !files[1].existsSync());
        expect(files[0].readAsBytesSync(), wav);
      } finally {
        firstAnswer.complete(true);
      }
      expect(await first, isNull);
      await until(() => !files[0].existsSync());
    });

    for (final dispose in [false, true]) {
      test('retiring voice downloads closes only this speaker before a linked clip (dispose: $dispose)', () async {
        const source = CompanionVoiceSettings(
          on: true, source: CompanionVoiceSource.custom,
          customUrl: 'https://tts.example/speech/{text}', customPost: false, customField: 'audio',
        );
        final metadata = Completer<void>();
        final requested = <String>[];
        final clients = <String, _VoiceTestClient>{};
        http.Client client() {
          late _VoiceTestClient current;
          current = _VoiceTestClient((request) async {
            final path = request.url.pathSegments;
            requested.add(path.join('/'));
            if (path.first == 'clip') return http.Response.bytes(_wav(), 200);
            clients[path.last] = current;
            await metadata.future;
            return http.Response(jsonEncode({'audio': 'https://tts.example/clip/${path.last}'}), 200);
          });
          return current;
        }
        final nativeVoice = CompanionVoice();
        final room = CompanionSpeaker(nativeVoice, client, () async => folder);
        final other = CompanionSpeaker(nativeVoice, client, () async => folder);
        addTearDown(other.dispose);
        if (!dispose) addTearDown(room.dispose);
        room.settings = source;
        final preview = room.preview(source, 'sample');
        room.speak('old', 'old');
        final live = other.preview(source, 'live');
        await until(() => clients.length == 3);
        if (dispose) {
          room.dispose();
        } else {
          room.stop();
          room.speak('new', 'new');
        }
        final closesAtStop = [clients['sample']!.closes, clients['old']!.closes, clients['live']!.closes];
        metadata.complete();
        expect(await preview, 'cancelled');
        expect(await live, isNull);
        if (!dispose) await until(() => calls.any((c) => c.method == 'play' && (c.arguments as Map)['id'] == 'new'));
        expect(closesAtStop, [1, 1, 0]);
        expect(requested.where((path) => path.startsWith('clip/')), unorderedEquals(['clip/live', if (!dispose) 'clip/new']));
        expect(clients.values.map((c) => c.closes), everyElement(1));
        expect(calls.where((c) => c.method == 'play' && (c.arguments as Map)['id'] == 'old'), isEmpty);
        if (!dispose) await native('done', 'new');
      });
    }

    test('retiring voice downloads during an audio link resolves the preview before its transport', () async {
      final linked = Completer<void>();
      final lateFailure = Completer<void>();
      final client = _VoiceTestClient((request) async {
        if (request.url.path == '/speech') return http.Response('{"audio":"https://tts.example/clip"}', 200);
        linked.complete();
        await lateFailure.future;
        throw http.ClientException('old transport closed', request.url);
      });
      final speaker = CompanionSpeaker(CompanionVoice(), () => client, () async => folder);
      addTearDown(speaker.dispose);
      const source = CompanionVoiceSettings(
        on: true, source: CompanionVoiceSource.custom,
        customUrl: 'https://tts.example/speech', customPost: false, customField: 'audio',
      );
      final result = speaker.preview(source, 'sample').then<Object?>((value) => value, onError: (Object e) => e);
      await linked.future;
      speaker.stop();
      String? first;
      try {
        first = await result.then((v) => v.toString()).timeout(const Duration(seconds: 1), onTimeout: () => 'still waiting');
      } finally {
        lateFailure.complete();
      }
      final finalResult = await result;
      expect(first, 'cancelled');
      expect(finalResult, 'cancelled');
      expect(client.closes, 1);
      expect(calls.where((c) => c.method == 'play'), isEmpty);
    });

    const deepseekPreview = CompanionVoiceSettings(on: true, source: CompanionVoiceSource.deepseek);

    for (final dispose in [false, true]) {
      test('a retired DeepSeek preview releases a late speech resolver without synthesizing (dispose=$dispose)', () async {
        final entered = Completer<void>();
        final resolved = Completer<DeepSeekSpeech?>();
        final speech = _PreviewSpeech(() => Stream.value(Uint8List(2)));
        final speaker = CompanionSpeaker(CompanionVoice(), http.Client.new, () async => folder, () {
          entered.complete();
          return resolved.future;
        });
        if (!dispose) addTearDown(speaker.dispose);
        final result = speaker.preview(deepseekPreview, '试听一句。');
        await entered.future;
        if (dispose) {
          speaker.dispose();
        } else {
          speaker.stop();
        }
        final beforeResolution = await Future.any([result, Future<String?>.delayed(Duration.zero, () => 'still waiting')]);
        resolved.complete(speech);
        final outcome = await result;
        await until(() => speech.closes != 0);
        expect(beforeResolution, 'cancelled');
        expect(outcome, 'cancelled');
        expect(speech.starts, 0);
        expect(speech.closes, 1);
        expect(calls.where((c) => c.method == 'play'), isEmpty);
      });
    }

    test('a DeepSeek preview reports a transport failure from its speech resolver', () async {
      final speaker = CompanionSpeaker(CompanionVoice(), http.Client.new, () async => folder,
          () async => throw http.ClientException('credential probe failed'));
      addTearDown(speaker.dispose);
      expect(await speaker.preview(deepseekPreview, '试听一句。'), 'credential probe failed');
      expect(calls.where((c) => c.method == 'play'), isEmpty);
    });

    for (final partial in [false, true]) {
      test('stopping a DeepSeek preview cancels its live PCM subscription (partial=$partial)', () async {
        final started = Completer<void>();
        var cancellations = 0;
        final body = StreamController<Uint8List>(
          onListen: started.complete,
          onCancel: () { cancellations++; },
        );
        final original = _PreviewSpeech(() => body.stream);
        final next = _PreviewSpeech(() => Stream.value(Uint8List.fromList([1, 0])));
        var requests = 0;
        final speaker = CompanionSpeaker(CompanionVoice(), http.Client.new, () async => folder,
            () async => requests++ == 0 ? original : next);
        addTearDown(speaker.dispose);
        final result = speaker.preview(deepseekPreview, '第一句。');
        await started.future;
        if (partial) body.add(Uint8List.fromList([1, 0]));
        await Future<void>.delayed(Duration.zero);
        speaker.stop();
        final beforeEnd = await Future.any([result, Future<String?>.delayed(Duration.zero, () => 'still waiting')]);
        final closesBeforeEnd = original.closes;
        final cancelsBeforeEnd = cancellations;
        await body.close();
        expect(await result, 'cancelled');
        expect(beforeEnd, 'cancelled');
        expect([closesBeforeEnd, cancelsBeforeEnd, original.closes], [1, 1, 1]);
        expect(calls.where((c) => c.method == 'play'), isEmpty);
        expect(await speaker.preview(deepseekPreview, '第二句。'), isNull);
        expect(next.starts, 1);
        expect(calls.where((c) => c.method == 'play'), hasLength(1));
      });
    }

    test('a stopped DeepSeek credential probe releases its GET and the next preview can resolve', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final connection = DshConnection(Uri.parse('http://127.0.0.1:${server.port}'));
        final host = DshClient.withCarrier(DshHttpCarrier(connection));
        final scope = ProviderContainer(overrides: [
          activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: host, isLocal: true))),
          settingsProvider.overrideWith(_PreviewSettings.new),
        ]);
        final entered = Completer<void>();
        final release = Completer<void>();
        final ended = Completer<void>();
        var probes = 0;
        final posted = <String>[];
        server.listen((request) async {
          try {
            if (request.method == 'GET' && request.uri.path.endsWith('/speech')) {
              if (probes++ == 0) {
                entered.complete();
                await release.future;
              }
              request.response.write('{"credential":"account"}');
            } else if (request.method == 'POST') {
              final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
              posted.add(body['text'] as String);
              request.response.add([1, 0]);
            }
            await request.response.close();
          } on IOException {
            // The first capability request may have lost its client.
          }
        });
        final original = scope.read(deepSeekSpeechProvider);
        Future<DeepSeekSpeech?> observed({DshHttpAbort? abort}) async {
          try {
            if (original is Future<DeepSeekSpeech?> Function({DshHttpAbort? abort})) {
              return await original(abort: abort);
            }
            return await original();
          } finally {
            if (!ended.isCompleted) ended.complete();
          }
        }
        final speaker = CompanionSpeaker(CompanionVoice(), http.Client.new, () async => folder, observed);
        try {
          final first = speaker.preview(deepseekPreview, '不应合成。');
          await entered.future.timeout(const Duration(seconds: 4));
          speaker.stop();
          final endedBeforeHeaders = await ended.future.then((_) => true)
              .timeout(const Duration(seconds: 1), onTimeout: () => false);
          release.complete();
          expect(await first, 'cancelled');
          expect(endedBeforeHeaders, isTrue);
          expect(await speaker.preview(deepseekPreview, '仍可试听。'), isNull);
          expect(probes, 2);
          expect(posted, ['仍可试听。']);
        } finally {
          if (!release.isCompleted) release.complete();
          speaker.dispose();
          scope.dispose();
          invalidateDeepSeekSpeech();
          connection.close(force: true);
          await server.close(force: true);
        }
      }, _PreviewLoopback());
    });

    test('a cancelled speech upload leaves the loopback Host ready for the next complete request', () async {
      final host = await NotesPeer.open();
      addTearDown(host.close);
      host.respond = (request, body) => NotesPeer.json(request, {'received': body?['text']});
      const path = '/dsh-go/v1/speech/tts';
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, host.server.port);
      addTearDown(socket.destroy);
      socket.write('POST $path HTTP/1.1\r\nHost: localhost\r\nContent-Length: 42\r\n\r\n{');
      await socket.flush();
      await socket.close();
      await socket.drain<void>();
      final next = await host.connection.postJson(path, {'text': '下一句'});
      expect(jsonDecode(next.text), {'received': '下一句'});
      expect(host.calls.map((call) => call.body?['text']), ['下一句']);
    });

    test('a stopped DeepSeek bridge preview ends the owned POST and keeps its Host connection', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final wire = _PreviewLoopback().createHttpClient(null);
      addTearDown(() => wire.close(force: true));
      final connection = DshConnection(Uri.parse('http://127.0.0.1:${server.port}'), httpClient: wire);
      final bridge = _ObservedBridgeSpeech(connection);
      final held = Completer<void>();
      final release = Completer<void>();
      final posted = <String>[];
      server.listen((request) async {
        if (request.method == 'POST') {
          final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          posted.add(body['text']! as String);
          held.complete();
          await release.future;
        }
        try {
          request.response.add([2, 0]);
          await request.response.close();
        } on HttpException {
          // The owning preview can abort the request before any response headers.
        } on SocketException {
          // The same boundary is reported as a socket close on some platforms.
        }
      });
      final speaker = CompanionSpeaker(CompanionVoice(), http.Client.new, () async => folder, () async => bridge);
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        speaker.dispose();
        connection.close(force: true);
        await server.close(force: true);
      });
      final result = speaker.preview(deepseekPreview, '一条真实的本地请求。');
      await held.future.timeout(const Duration(seconds: 4));
      speaker.stop();
      final drainedBeforeRelease = await bridge.ended.future.then((_) => true)
          .timeout(const Duration(seconds: 2), onTimeout: () => false);
      final health = await connection.get('/still-open');
      release.complete();
      expect(await result, 'cancelled');
      expect(drainedBeforeRelease, isTrue);
      expect(health.statusCode, 200);
      expect(posted, ['一条真实的本地请求。']);
      expect(calls.where((c) => c.method == 'play'), isEmpty);
    });

    test('stop: nothing queued plays after it', () async {
      final gate = Completer<void>();
      final client = MockClient((request) async {
        await gate.future;
        return http.Response.bytes(_wav(quiet: 0, loud: 40), 200);
      });
      var holdFolder = false;
      final folderEntered = Completer<void>();
      final folderReady = Completer<Directory>();
      final speaker = CompanionSpeaker(CompanionVoice(), () => client, () {
        if (!holdFolder) return Future.value(folder);
        folderEntered.complete();
        return folderReady.future;
      });
      addTearDown(speaker.dispose);
      const external = CompanionVoiceSettings(on: true, source: CompanionVoiceSource.openai);
      await speaker.ready(external);
      final fetchedPreview = speaker.preview(external, '试听。');
      speaker
        ..speak('a', '一。')
        ..speak('b', '二。')
        ..stop();
      gate.complete();
      expect(await fetchedPreview, 'cancelled');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(calls.where((c) => c.method == 'play'), isEmpty);
      expect(calls.map((c) => c.method), contains('stop'));

      // The response already arrived, but the original file write is pending.
      holdFolder = true;
      final writingPreview = speaker.preview(external, '写入中的试听。');
      await folderEntered.future;
      speaker.stop();
      folderReady.complete(folder);
      expect(await writingPreview, 'cancelled');
      expect(calls.where((c) => c.method == 'play'), isEmpty);

      // Android's first system-voice initialization can also finish after stop.
      final readyEntered = Completer<void>();
      final ready = Completer<bool>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'ready') {
          readyEntered.complete();
          return ready.future;
        }
        return switch (call.method) {
          'speak' || 'play' => true,
          _ => null,
        };
      });
      final systemPreview = speaker.preview(const CompanionVoiceSettings(on: true), '系统试听。');
      await readyEntered.future;
      speaker.stop();
      ready.complete(true);
      expect(await systemPreview, 'cancelled');
      expect(calls.where((c) => c.method == 'speak'), isEmpty);
    });
  });
}

// Deliberately permits late replies after close, as well as counting transport releases.
class _VoiceTestClient extends MockClient {
  _VoiceTestClient(super.handler);

  int closes = 0;

  @override
  void close() {
    closes++;
    super.close();
  }
}
