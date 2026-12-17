// The resident, Agent, speaker and SQLite source are real. Native window/TTS
// acknowledgements and the auxiliary model reply are controlled boundaries.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_agent.dart';
import 'package:dsh_app/companion/companion_always_on.dart';
import 'package:dsh_app/companion/companion_float.dart';
import 'package:dsh_app/companion/companion_initiative.dart';
import 'package:dsh_app/companion/companion_initiative_owner.dart';
import 'package:dsh_app/companion/companion_local.dart';
import 'package:dsh_app/companion/companion_memory.dart';
import 'package:dsh_app/companion/companion_memory_worker.dart';
import 'package:dsh_app/companion/companion_mind.dart';
import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/companion/companion_residency.dart';
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/pets/overlay_channel.dart';
import 'package:dsh_app/speech/deepseek_speech.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/state/android_features.dart' show operatingSystemProvider;
import 'package:dsh_app/state/companion_agent_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../tooling/companion/offline_http.dart';

const _line = '这个报错终于少了一行，我陪你松口气。';
final _at = DateTime.utc(2026, 12, 1, 15, 59, 59).millisecondsSinceEpoch;

class _Host extends ActiveHostController {
  @override
  HostRef build() => HostRef.local;
}

class _ShownOverlay extends PetOverlayController {
  @override
  PetOverlayStatus build() => const PetOverlayStatus(showing: true);
}

class _Pack extends CompanionPackStore {
  _Pack(super.root);
  @override
  Future<({CompanionCharacter character, String? key})> characterIdentity() async =>
      (character: const CompanionCharacter(name: '伙伴'), key: 'receipt-character');
}

/// [openApp]: the line comes before she opens an app on the phone.
http.Response _reply({String text = _line, bool openApp = false, String toolId = 'open'}) {
  final events = [
    {
      'type': 'message_start',
      'message': {
        'id': 'screen-receipt',
        'role': 'assistant',
        'content': [],
        'usage': {'input_tokens': 10, 'output_tokens': 0},
      },
    },
    {
      'type': 'content_block_start',
      'index': 0,
      'content_block': {'type': 'text', 'text': ''},
    },
    {
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': text},
    },
    {'type': 'content_block_stop', 'index': 0},
    if (openApp) ...[
      {
        'type': 'content_block_start',
        'index': 1,
        'content_block': {'type': 'tool_use', 'id': toolId, 'name': 'phone_open', 'input': <String, Object?>{}},
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {
          'type': 'input_json_delta',
          'partial_json': jsonEncode({'app': '计算器'}),
        },
      },
      {'type': 'content_block_stop', 'index': 1},
    ],
    {
      'type': 'message_delta',
      'delta': {'stop_reason': openApp ? 'tool_use' : 'end_turn'},
      'usage': {'input_tokens': 10, 'output_tokens': 12},
    },
    {'type': 'message_stop'},
  ];
  return http.Response.bytes(
    utf8.encode([for (final event in events) 'event: ${event['type']}\ndata: ${jsonEncode(event)}\n\n'].join()),
    200,
    headers: {'content-type': 'text/event-stream; charset=utf-8'},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (os, preparing) in const [
    ('android', false),
    ('android', true),
    ('ios', false),
    ('ohos', false),
    ('linux', false),
  ]) {
    test('$os screen-off status stops ${preparing ? 'pending' : 'playing'} resident speech only on Android', () async {
      SharedPreferences.setMockInitialValues({});
      final root = await Directory.systemTemp.createTemp('screen-off-speech-');
      final memory = CompanionMemoryOwner(
        CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => _at),
        CompanionLocal.at(root, nowMilliseconds: () => _at),
        nowMilliseconds: () => _at,
      );
      final warming = Completer<void>();
      final ready = Completer<bool>();
      final accepted = Completer<void>();
      final voiceCalls = <MethodCall>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const overlayChannel = MethodChannel('dsh/pet_overlay');
      const voiceChannel = MethodChannel('dsh/companion_voice');
      const phoneChannel = MethodChannel('dsh/phone');
      const screenEvents = MethodChannel('dsh/companion_screen/state');
      const widgetChannel = MethodChannel('dsh/companion_widget');
      const remindersChannel = MethodChannel('dsh/companion_reminders');
      const noticesChannel = MethodChannel('dsh/companion');
      messenger.setMockMethodCallHandler(overlayChannel, (call) async {
        if (call.method == 'companionLine') return true;
        if (call.method == 'status') return {'showing': true, 'interactive': true};
        return null;
      });
      messenger.setMockMethodCallHandler(voiceChannel, (call) async {
        voiceCalls.add(call);
        if (call.method == 'ready') {
          if (!warming.isCompleted) warming.complete();
          return preparing ? ready.future : true;
        }
        if (call.method == 'speak' && !accepted.isCompleted) accepted.complete();
        return true;
      });
      messenger.setMockMethodCallHandler(phoneChannel, (_) async => {'enabled': false, 'resident_active': true});
      messenger.setMockMethodCallHandler(screenEvents, (_) async => null);
      messenger.setMockMethodCallHandler(widgetChannel, (_) async => true);
      messenger.setMockMethodCallHandler(remindersChannel, (call) async {
        if (call.method == 'clock') return {'utcMs': _at, 'zoneId': 'Asia/Shanghai', 'offsetSeconds': 28800};
        if (call.method == 'capabilities') return {'executorId': 'receipt-phone'};
        return null;
      });
      messenger.setMockMethodCallHandler(noticesChannel, (_) async => {
        'enabled': false,
        'granted': false,
        'unlocked': true,
        'levels': <String, String>{},
        'received': 0,
        'judged': 0,
        'said': 0,
        'epoch': 1,
        'consentEpoch': 1,
      });
      messenger.setMockMethodCallHandler(CompanionResidency.channel, (_) async => {
        'enabled': true,
        'running': true,
        'epoch': 1,
      });
      final voice = CompanionVoice(voiceChannel);
      final speaker = CompanionSpeaker(voice, () => MockClient((_) async => _reply()), () async => root);
      final background = CompanionLightMemoryTransport(mind: const CompanionMind.deepseek());
      final container = ProviderContainer(overrides: [
        operatingSystemProvider.overrideWithValue(os),
        activeHostProvider.overrideWith(_Host.new),
        activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
        companionFloatStoreProvider.overrideWithValue(() async => _Pack(root)),
        companionMemoryOwnerProvider(root.absolute.path).overrideWith((ref) => memory),
        companionSpeakerProvider.overrideWithValue(speaker),
        companionEffectiveVoiceProvider.overrideWithValue(
          const CompanionVoiceSettings(on: true, source: CompanionVoiceSource.system),
        ),
        companionAgentProvider.overrideWith((ref) {
          final agent = CompanionAgent(
            ref: ref,
            memoryTransport: () => background,
            host: () => null,
            mind: () => const CompanionMind.deepseek(),
            client: () => MockClient((_) async => _reply()),
          );
          ref.onDispose(agent.dispose);
          return agent;
        }),
        companionInitiativeClockProvider.overrideWithValue(
          () => CompanionInitiativeClock(wallMs: _at, monoMs: 0, offsetMinutes: 480),
        ),
      ]);
      await container.read(companionModeProvider.notifier).choose(CompanionMode.light);
      final keep = container.listen(companionAlwaysOnOwnerProvider, (_, _) {});
      final owner = container.read(companionAlwaysOnOwnerProvider);
      final agent = container.read(companionAgentProvider);
      Future<void> screen(bool? interactive) async {
        await messenger.handlePlatformMessage(
          overlayChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            // Android keeps the window attached while the screen is paused.
            MethodCall('status', {'showing': true, 'interactive': ?interactive}),
          ),
          (_) {},
        );
        await pumpEventQueue();
      }

      try {
        await container.read(companionResidencyProvider.notifier).refresh();
        await owner.submit('');
        expect(owner.active, isTrue);
        expect(
          await agent.presentScreenQuip(
            text: _line,
            emotion: 'neutral',
            observedAtMs: _at,
            source: const ModelSelection(provider: 'deepseek', model: 'screen-fixture'),
          ),
          isTrue,
        );
        await warming.future.timeout(const Duration(seconds: 5));
        if (!preparing) await accepted.future.timeout(const Duration(seconds: 5));
        final stops = voiceCalls.where((call) => call.method == 'stop').length;
        await screen(null); // An older native host has no screen-state field.
        expect(voiceCalls.where((call) => call.method == 'stop'), hasLength(stops));
        await screen(false);
        expect(container.read(petOverlayProvider).showing, isTrue);
        expect(
          voiceCalls.where((call) => call.method == 'stop'),
          hasLength(stops + (os == 'android' && !preparing ? 1 : 0)),
        );
        ready.complete(true);
        await pumpEventQueue();
        final spoken = voiceCalls.where((call) => call.method == 'speak').toList();
        expect(spoken, hasLength(preparing ? 0 : 1));
        await screen(true);
        expect(
          voiceCalls.where((call) => call.method == 'speak'),
          hasLength(spoken.length),
          reason: 'waking the screen does not replay a stopped line',
        );
        expect(memory.store.messages().single['text'], _line);
      } finally {
        if (!ready.isCompleted) ready.complete(false);
        owner.close();
        await pumpEventQueue();
        keep.close();
        container.dispose();
        speaker.dispose();
        voice.dispose();
        memory.dispose();
        await root.delete(recursive: true);
        for (final channel in [
          overlayChannel,
          voiceChannel,
          phoneChannel,
          screenEvents,
          widgetChannel,
          remindersChannel,
          noticesChannel,
          CompanionResidency.channel,
        ]) {
          messenger.setMockMethodCallHandler(channel, null);
        }
      }
    });
  }

  for (final (os, interactive, preparing) in const <(String, bool?, bool)>[
    ('android', false, false),
    ('android', false, true),
    ('android', null, false),
    ('ios', false, false),
  ]) {
    test('$os interactive=$interactive ${preparing ? 'pending' : 'playing'} new phone speech respects known Android screen lock', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final root = await Directory.systemTemp.createTemp('locked-phone-speech-');
      final memory = CompanionMemoryOwner(
        CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => _at),
        CompanionLocal.at(root, nowMilliseconds: () => _at),
        nowMilliseconds: () => _at,
      );
      const opening = '我先打开计算器。';
      const whileLocked = '我再打开一次确认。';
      const afterUnlock = '计算器已经打开好了。';
      final muted = os == 'android' && interactive == false;
      final warming = Completer<void>();
      final firstReady = Completer<bool>();
      final openingAccepted = Completer<MethodCall>();
      final resumedAccepted = Completer<MethodCall>();
      final secondRequested = Completer<void>();
      final thirdRequested = Completer<void>();
      final secondReply = Completer<http.Response>();
      final finalReply = Completer<http.Response>();
      final lockedDisplayed = Completer<void>();
      final finished = Completer<void>();
      final voiceCalls = <MethodCall>[];
      final overlayCalls = <MethodCall>[];
      final phoneCalls = <MethodCall>[];
      final modelRequests = <Map<String, Object?>>[];
      bool? nativeInteractive = true;
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const overlayChannel = MethodChannel('dsh/pet_overlay');
      const voiceChannel = MethodChannel('dsh/companion_voice');
      const phoneChannel = MethodChannel('dsh/phone');
      const phoneEvents = MethodChannel('dsh/phone/events');
      const screenEvents = MethodChannel('dsh/companion_screen/state');
      const widgetChannel = MethodChannel('dsh/companion_widget');
      const remindersChannel = MethodChannel('dsh/companion_reminders');
      const noticesChannel = MethodChannel('dsh/companion');
      messenger.setMockMethodCallHandler(overlayChannel, (call) async {
        overlayCalls.add(call);
        if (call.method == 'companionLine') {
          if ((call.arguments as Map)['text'] == whileLocked && !lockedDisplayed.isCompleted) {
            lockedDisplayed.complete();
          }
          return true;
        }
        if (call.method == 'status') return {'showing': true, 'interactive': ?nativeInteractive};
        return null;
      });
      messenger.setMockMethodCallHandler(voiceChannel, (call) async {
        voiceCalls.add(call);
        if (call.method == 'ready') {
          if (!warming.isCompleted) {
            warming.complete();
            if (preparing) return firstReady.future;
          }
          return true;
        }
        if (call.method == 'speak') {
          final words = (call.arguments as Map)['text'];
          if (words == opening && !openingAccepted.isCompleted) openingAccepted.complete(call);
          if (words == afterUnlock && !resumedAccepted.isCompleted) resumedAccepted.complete(call);
        }
        return true;
      });
      messenger.setMockMethodCallHandler(phoneChannel, (call) async {
        switch (call.method) {
          case 'companionPhoneTools':
            return [
              {
                'name': 'open',
                'description': 'Open an app',
                'inputSchema': {'type': 'object'},
              },
            ];
          case 'companionPhoneBegin':
            return {'decision': 'allowed-once'};
          case 'companionPhoneCall':
            phoneCalls.add(call);
            return jsonEncode({
              'result': {
                'content': [
                  {'type': 'text', 'text': 'phone-open-${phoneCalls.length}-ack'},
                ],
              },
            });
          case 'companionPhoneEnd':
            return null;
          case 'companionScreenState':
            if ((call.arguments as Map?)?['op'] == 'cost') return null;
        }
        return {'enabled': false, 'resident_active': true};
      });
      messenger.setMockMethodCallHandler(phoneEvents, (_) async => null);
      messenger.setMockMethodCallHandler(screenEvents, (_) async => null);
      messenger.setMockMethodCallHandler(widgetChannel, (_) async => true);
      messenger.setMockMethodCallHandler(remindersChannel, (call) async {
        if (call.method == 'clock') return {'utcMs': _at, 'zoneId': 'Asia/Shanghai', 'offsetSeconds': 28800};
        if (call.method == 'capabilities') return {'executorId': 'receipt-phone'};
        return null;
      });
      messenger.setMockMethodCallHandler(noticesChannel, (_) async => {
        'enabled': false,
        'granted': false,
        'unlocked': true,
        'levels': <String, String>{},
        'received': 0,
        'judged': 0,
        'said': 0,
        'epoch': 1,
        'consentEpoch': 1,
      });
      messenger.setMockMethodCallHandler(CompanionResidency.channel, (call) async {
        if (call.method == 'update') return true;
        if (call.method == 'clear') return null;
        return {'enabled': true, 'running': true, 'epoch': 1};
      });
      final voice = CompanionVoice(voiceChannel);
      final speaker = CompanionSpeaker(voice, () => MockClient((_) async => _reply()), () async => root);
      final background = CompanionLightMemoryTransport(mind: const CompanionMind.deepseek());
      final container = ProviderContainer(overrides: [
        operatingSystemProvider.overrideWithValue(os),
        activeHostProvider.overrideWith(_Host.new),
        activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
        companionFloatStoreProvider.overrideWithValue(() async => _Pack(root)),
        companionMemoryOwnerProvider(root.absolute.path).overrideWith((ref) => memory),
        companionSpeakerProvider.overrideWithValue(speaker),
        companionEffectiveVoiceProvider.overrideWithValue(
          const CompanionVoiceSettings(on: true, source: CompanionVoiceSource.system),
        ),
        companionAgentProvider.overrideWith((ref) {
          final agent = CompanionAgent(
            ref: ref,
            memoryTransport: () => background,
            host: () => null,
            mind: () => const CompanionMind.deepseek(apiKey: 'controlled-phone-key'),
            client: () => MockClient((request) async {
              modelRequests.add(Map<String, Object?>.from(jsonDecode(request.body) as Map));
              if (modelRequests.length == 1) return _reply(text: opening, openApp: true, toolId: 'open-first');
              if (modelRequests.length == 2) {
                secondRequested.complete();
                return secondReply.future;
              }
              if (!thirdRequested.isCompleted) thirdRequested.complete();
              return finalReply.future;
            }),
          );
          ref.onDispose(agent.dispose);
          return agent;
        }),
        companionInitiativeClockProvider.overrideWithValue(
          () => CompanionInitiativeClock(wallMs: _at, monoMs: 0, offsetMinutes: 480),
        ),
      ]);
      await container.read(companionModeProvider.notifier).choose(CompanionMode.light);
      // Retain the real overlay listener as well as the resident and Agent.
      final keep = container.listen(companionAlwaysOnOwnerProvider, (_, _) {});
      final owner = container.read(companionAlwaysOnOwnerProvider);
      final agent = container.read(companionAgentProvider);
      Future<void> screen(bool? value) async {
        nativeInteractive = value;
        await messenger.handlePlatformMessage(
          overlayChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('status', {'showing': true, 'interactive': ?value}),
          ),
          (_) {},
        );
        await pumpEventQueue();
      }

      Future<void> voiceEvent(MethodCall accepted, String type) async {
        await messenger.handlePlatformMessage(
          voiceChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('event', {'type': type, 'id': (accepted.arguments as Map)['id']}),
          ),
          (_) {},
        );
        await pumpEventQueue();
      }

      void onFinished() {
        if (!agent.running && !finished.isCompleted) finished.complete();
      }

      List<String> spoken() => [
        for (final call in voiceCalls.where((call) => call.method == 'speak')) (call.arguments as Map)['text'] as String,
      ];

      try {
        await container.read(companionResidencyProvider.notifier).refresh();
        await owner.submit('');
        expect(owner.active, isTrue);
        expect(await owner.submit('打开计算器，再打开一次确认'), isTrue);
        await warming.future.timeout(const Duration(seconds: 5));
        await secondRequested.future.timeout(const Duration(seconds: 5));
        if (!preparing) {
          await voiceEvent(await openingAccepted.future.timeout(const Duration(seconds: 5)), 'start');
          expect(
            overlayCalls.where((call) => call.method == 'companionSpeech' && (call.arguments as Map)['speaking'] == true),
            isNotEmpty,
          );
        }
        expect(agent.phoneSteps, 1);
        expect(agent.running, isTrue);
        expect(jsonEncode(modelRequests[1]['messages']), contains('phone-open-1-ack'));
        final stops = voiceCalls.where((call) => call.method == 'stop').length;

        await screen(interactive);
        expect(container.read(petOverlayProvider).showing, isTrue);
        expect(container.read(petOverlayProvider).interactive, interactive);
        expect(voiceCalls.where((call) => call.method == 'stop'), hasLength(stops + (muted && !preparing ? 1 : 0)));
        firstReady.complete(true);
        await pumpEventQueue();
        expect(spoken(), [if (!preparing) opening]);
        final preparations = voiceCalls.where((call) => call.method == 'ready').length;

        secondReply.complete(_reply(text: whileLocked, openApp: true, toolId: 'open-second'));
        // Both actual tool receipt and native text acknowledgement precede the
        // negative voice assertions: absence is not inferred from a timeout.
        await thirdRequested.future.timeout(const Duration(seconds: 5));
        await lockedDisplayed.future.timeout(const Duration(seconds: 5));
        await pumpEventQueue();
        expect(agent.phoneSteps, 2);
        expect(agent.running, isTrue);
        expect(phoneCalls, hasLength(2));
        expect(jsonEncode(modelRequests[2]['messages']), contains('phone-open-2-ack'));
        expect(
          memory.store.messages().where((row) => row['role'] == 'assistant').map((row) => row['text']),
          [opening, whileLocked],
        );
        expect(
          voiceCalls.where((call) => call.method == 'ready'),
          hasLength(preparations + (muted ? 0 : 1)),
          reason: 'known noninteractive Android status must block even preparation of a new phone line',
        );
        expect(spoken(), [if (!preparing) opening, if (!muted) whileLocked]);

        await screen(true);
        expect(spoken(), [if (!preparing) opening, if (!muted) whileLocked], reason: 'unlock does not replay skipped words');
        expect(voiceCalls.where((call) => call.method == 'ready'), hasLength(preparations + (muted ? 0 : 1)));
        agent.addListener(onFinished);
        finalReply.complete(_reply(text: afterUnlock));
        final resumed = await resumedAccepted.future.timeout(const Duration(seconds: 5));
        await finished.future.timeout(const Duration(seconds: 5));
        await voiceEvent(resumed, 'done');
        expect(modelRequests, hasLength(3));
        expect(spoken(), [if (!preparing) opening, if (!muted) whileLocked, afterUnlock]);
        expect(
          memory.store.messages().where((row) => row['role'] == 'assistant').map((row) => row['text']),
          [opening, whileLocked, afterUnlock],
        );
      } finally {
        agent.removeListener(onFinished);
        owner.close();
        if (!firstReady.isCompleted) firstReady.complete(false);
        if (!secondReply.isCompleted) secondReply.complete(http.Response('closed', 503));
        if (!finalReply.isCompleted) finalReply.complete(http.Response('closed', 503));
        await pumpEventQueue();
        keep.close();
        container.dispose();
        speaker.dispose();
        voice.dispose();
        memory.dispose();
        await root.delete(recursive: true);
        for (final channel in [
          overlayChannel,
          voiceChannel,
          phoneChannel,
          phoneEvents,
          screenEvents,
          widgetChannel,
          remindersChannel,
          noticesChannel,
          CompanionResidency.channel,
        ]) {
          messenger.setMockMethodCallHandler(channel, null);
        }
      }
    });
  }

  Future<void> shownWhileVoiceWaits({bool checkScreenPace = false, bool preview = false, bool? lateDisplay}) async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('screen-display-receipt-');
    final database = sqlite3.openInMemory();
    var now = _at;
    final memory = CompanionMemoryOwner(
      CompanionMemoryStore(database, nowMilliseconds: () => now),
      CompanionLocal.at(root, nowMilliseconds: () => now),
      nowMilliseconds: () => now,
    );
    final preparing = Completer<void>();
    final ready = Completer<bool>();
    final fetching = Completer<void>();
    final audio = Completer<http.Response>();
    final settings = CompanionVoiceSettings(on: true,
        source: preview ? CompanionVoiceSource.openai : CompanionVoiceSource.system);
    final displayRequested = Completer<void>();
    final displayAnswer = Completer<bool>();
    var containerClosed = false;
    final displayed = <String>[];
    final bubbleIds = <String>[];
    final spoken = <String>[];
    final spokenCalls = <MethodCall>[];
    var screenEnabled = false;
    var screenResident = false;
    var lineVisible = false;
    var captures = 0;
    final captured = Completer<void>();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const overlayChannel = MethodChannel('dsh/pet_overlay');
    const voiceChannel = MethodChannel('dsh/companion_voice');
    const phoneChannel = MethodChannel('dsh/phone');
    const screenEvents = MethodChannel('dsh/companion_screen/state');
    const widgetChannel = MethodChannel('dsh/companion_widget');
    const remindersChannel = MethodChannel('dsh/companion_reminders');
    messenger.setMockMethodCallHandler(overlayChannel, (call) async {
      if (call.method == 'companionLine') {
        displayed.add((call.arguments! as Map)['text']! as String);
        bubbleIds.add((call.arguments! as Map)['id']! as String);
        if (lateDisplay != null) {
          displayRequested.complete();
          return displayAnswer.future;
        }
        return true;
      }
      if (call.method == 'status') {
        return {'showing': true, 'interactive': true, 'companionLineVisible': lineVisible};
      }
      return null;
    });
    messenger.setMockMethodCallHandler(voiceChannel, (call) async {
      if (call.method == 'ready') {
        if (!preparing.isCompleted) preparing.complete();
        return ready.future;
      }
      if (call.method == 'speak') {
        spoken.add((call.arguments! as Map)['text']! as String);
        spokenCalls.add(call);
      }
      return true;
    });
    messenger.setMockMethodCallHandler(phoneChannel, (call) async {
      final args = call.arguments as Map?;
      if (call.method == 'companionScreenState') {
        if (args?['op'] == 'cost') return null;
        if (args?['op'] == 'resident') screenResident = args?['active'] == true;
        if (args?['op'] == 'configure' && args?['enabled'] is bool) screenEnabled = args!['enabled'] as bool;
        return {'enabled': screenEnabled, 'resident_active': screenResident,
          'frequency': 'live', 'vision_enabled': false, 'generation': 1};
      }
      if (call.method == 'companionScreenSample') {
        if (args?['probe'] == true) return {'status': 'active', 'package_name': 'test.reader'};
        captures++;
        if (!captured.isCompleted) captured.complete();
        return {'status': 'unchanged'};
      }
      return null;
    });
    messenger.setMockMethodCallHandler(screenEvents, (_) async => null);
    messenger.setMockMethodCallHandler(widgetChannel, (_) async => true);
    messenger.setMockMethodCallHandler(remindersChannel, (call) async {
      if (call.method == 'clock') return {'utcMs': now, 'zoneId': 'Asia/Shanghai', 'offsetSeconds': 28800};
      if (call.method == 'capabilities') return {'executorId': 'receipt-phone'};
      return null;
    });
    messenger.setMockMethodCallHandler(CompanionResidency.channel, (_) async => {'enabled': false, 'epoch': 0});
    final voice = CompanionVoice(voiceChannel);
    final speaker = CompanionSpeaker(voice, () => MockClient((request) async {
      if ((jsonDecode(request.body) as Map)['input'] == _line) {
        fetching.complete();
        return audio.future;
      }
      return http.Response.bytes([0x49, 0x44, 0x33, 0x03, 0], 200);
    }), () async => root);
    final background = CompanionLightMemoryTransport(mind: const CompanionMind.deepseek());
    final provider = Provider<({CompanionAgent agent, CompanionAlwaysOnOwner owner})>((ref) {
      final agent = CompanionAgent(
        ref: ref,
        memoryTransport: () => background,
        host: () => null,
        mind: () => const CompanionMind.deepseek(apiKey: 'controlled-screen-key'),
        client: () => MockClient((_) async => _reply()),
      );
      final owner = CompanionAlwaysOnOwner(ref, agent, ref.read(companionResidencyProvider.notifier));
      ref.onDispose(owner.close);
      ref.onDispose(agent.dispose);
      return (agent: agent, owner: owner);
    });
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(_Host.new),
        activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
        companionFloatStoreProvider.overrideWithValue(() async => _Pack(root)),
        companionMemoryOwnerProvider(root.absolute.path).overrideWith((ref) => memory),
        companionSpeakerProvider.overrideWithValue(speaker),
        companionEffectiveVoiceProvider.overrideWithValue(settings),
        petOverlayProvider.overrideWith(_ShownOverlay.new),
        companionInitiativeClockProvider.overrideWithValue(
          () => CompanionInitiativeClock(wallMs: now, monoMs: now - _at, offsetMinutes: 480),
        ),
      ],
    );
    final keep = container.listen(provider, (_, _) {});
    final resident = container.read(provider);
    Future<bool>? observation;
    try {
      await container.read(companionModeProvider.notifier).choose(CompanionMode.light);
      resident.owner.synchronize(const CompanionAlwaysOnStatus(enabled: true, running: true, epoch: 1));
      // The public submit waits for resident opening, then rejects empty input.
      expect(await resident.owner.submit(''), isFalse);
      await resident.owner.screen.refresh();
      expect(resident.owner.active, isTrue);
      observation = resident.agent.observeScreen(
        context: {
          'type': 'screen_observation',
          'observed_at_ms': now,
          'text': 'A compiler error has just disappeared.',
        },
        isCurrentObservation: () async => true,
      );
      if (lateDisplay != null) {
        await Future.any<void>([displayRequested.future, observation.then((_) {})]);
        expect(displayed, [_line]);
        keep.close();
        container.dispose();
        containerClosed = true;
        displayAnswer.complete(lateDisplay);
        expect(await observation, lateDisplay);
        expect(memory.store.messages().map((row) => row['text']), [if (lateDisplay) _line]);
        expect(preparing.isCompleted, isFalse);
        return;
      }
      await preparing.future;
      await Future<void>.delayed(Duration.zero);
      expect(displayed, [_line]);
      expect(ready.isCompleted, isFalse);
      final rows = memory.store.messages().where((row) => (row['id']! as String).startsWith('screen:')).toList();
      expect(rows, hasLength(1), reason: 'a real window acknowledgement must not wait for optional TTS preparation');
      expect(rows.single['text'], _line);
      expect(rows.single['said_at_utc'], _at);
      expect(bubbleIds.single, startsWith('screen:'), reason: 'a screen aside uses the native screen reading time');
      expect(bubbleIds.single, isNot(rows.single['id']), reason: 'a transient bubble has its own identity');

      if (preview) {
        expect(await observation, isTrue);
        await fetching.future.timeout(const Duration(seconds: 5));
        await resident.owner.screen.configure(enabled: true);
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(captures, 0, reason: 'the pending sentence still owns its voice slot');
        expect(await speaker.preview(settings, '试听。'), isNull);
        await captured.future.timeout(const Duration(seconds: 5), onTimeout: () {});
        expect(captures, greaterThan(0), reason: 'preview stopped the sentence before native playback could report it');
        expect(spoken, isEmpty);
      } else if (checkScreenPace) {
        expect(await observation, isTrue);
        await resident.owner.screen.configure(enabled: true);
        expect(resident.owner.screen.state.value, containsPair('resident_active', true));
        // The bubble is absent in the first two controls, so native visibility
        // alone cannot hide an untracked voice warm-up or accepted speech.
        await Future<void>.delayed(const Duration(seconds: 3));
        await pumpEventQueue();
        expect(captures, 0, reason: 'preparing a real voice is still presenting this line');
        ready.complete(true);
        await pumpEventQueue();
        expect(spoken, [_line]);
        await Future<void>.delayed(const Duration(seconds: 3));
        await pumpEventQueue();
        expect(captures, 0, reason: 'accepted speech blocks another screen capture');
        // The bubble is still up when the voice finishes: no gap for a capture.
        lineVisible = true;
        await messenger.handlePlatformMessage(
          voiceChannel.name,
          voiceChannel.codec.encodeMethodCall(MethodCall('event', {
            'type': 'done', 'id': (spokenCalls.single.arguments as Map)['id'],
          })),
          (_) {},
        );
        await pumpEventQueue();
        await Future<void>.delayed(const Duration(seconds: 3));
        await pumpEventQueue();
        expect(captures, 0, reason: 'a remaining native bubble blocks capture after voice completion');
        lineVisible = false;
        await captured.future.timeout(const Duration(seconds: 5));
        await pumpEventQueue();
        expect(captures, greaterThan(0), reason: 'finishing both presentation surfaces resumes observing');
        expect(displayed, [_line]);
      } else {
        // Retire the old visit across midnight while the voice is still warming.
        now += 3000;
        resident.owner.synchronize(const CompanionAlwaysOnStatus(epoch: 2));
        ready.complete(true);
        expect(await observation, isTrue);
        await Future<void>.delayed(Duration.zero);
        expect(spoken, isEmpty, reason: 'the existing voice generation still cancels late speech');
      }
      expect(memory.store.messages().where((row) => (row['id']! as String).startsWith('screen:')), hasLength(1));
    } finally {
      if (!ready.isCompleted) ready.complete(false);
      if (!audio.isCompleted) audio.complete(http.Response('closed', 503));
      if (!displayAnswer.isCompleted) displayAnswer.complete(false);
      if (observation != null) await observation;
      if (!containerClosed) {
        keep.close();
        container.dispose();
      }
      speaker.dispose();
      voice.dispose();
      memory.dispose();
      await root.delete(recursive: true);
      for (final channel in [
        overlayChannel,
        voiceChannel,
        phoneChannel,
        screenEvents,
        widgetChannel,
        remindersChannel,
        CompanionResidency.channel,
      ]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    }
  }

  for (final shown in [false, true]) {
    test('the native overlay answer survives closing its provider: $shown', () => shownWhileVoiceWaits(lateDisplay: shown));
  }

  test('a shown screen line is recorded before voice preparation settles', () => shownWhileVoiceWaits());
  test('screen observing waits for voice warm-up, speech and the actual remaining bubble',
    () => shownWhileVoiceWaits(checkScreenPace: true));

  test('a same-voice preview releases screen capture while the old sentence is still fetching',
    () => shownWhileVoiceWaits(preview: true));

  test('an older screen voice preparation cannot replace a newer accepted line', () async {
    await HttpOverrides.runZoned(() async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      invalidateDeepSeekSpeech();
      final root = await Directory.systemTemp.createTemp('screen-voice-order-');
      var now = _at;
      final memory = CompanionMemoryOwner(
        CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => now),
        CompanionLocal.at(root, nowMilliseconds: () => now),
        nowMilliseconds: () => now,
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:${server.port}')));
      final probes = <HttpRequest>[];
      final firstProbe = Completer<HttpRequest>();
      final secondProbe = Completer<HttpRequest>();
      final listening = server.listen((request) {
        probes.add(request);
        if (probes.length == 1) firstProbe.complete(request);
        if (probes.length == 2) secondProbe.complete(request);
      });
      final answered = <HttpRequest>{};
      Future<void> answerProbe(HttpRequest request) async {
        if (!answered.add(request)) return;
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'credential': 'api-key'}));
        await request.response.close();
      }

      const earlier = '这一页的报错少了一行。';
      const later = '新页面已经显示编译成功了。';
      const key = 'sk-screen-voice-order-fixture';
      const wait = Duration(seconds: 3);
      final displayed = <String>[];
      final bubbleIds = <String>[];
      final nativeCalls = <MethodCall>[];
      final acceptedVoice = Completer<MethodCall>();
      final synthesized = <http.Request>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const overlayChannel = MethodChannel('dsh/pet_overlay');
      const voiceChannel = MethodChannel('dsh/companion_voice');
      const phoneChannel = MethodChannel('dsh/phone');
      const screenEvents = MethodChannel('dsh/companion_screen/state');
      const widgetChannel = MethodChannel('dsh/companion_widget');
      const remindersChannel = MethodChannel('dsh/companion_reminders');
      messenger.setMockMethodCallHandler(overlayChannel, (call) async {
        if (call.method == 'companionLine') {
          displayed.add((call.arguments! as Map)['text']! as String);
          bubbleIds.add((call.arguments! as Map)['id']! as String);
          return true;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(voiceChannel, (call) async {
        nativeCalls.add(call);
        if ((call.method == 'play' || call.method == 'speak') && !acceptedVoice.isCompleted) {
          acceptedVoice.complete(call);
        }
        // A successful output stays active: no done/error event before the
        // older ready returns. Windows may use the real file-error fallback.
        return true;
      });
      messenger.setMockMethodCallHandler(phoneChannel, (call) async {
        if (call.method == 'companionScreenState' && (call.arguments as Map?)?['op'] == 'cost') return null;
        return {'enabled': false, 'resident_active': true};
      });
      messenger.setMockMethodCallHandler(screenEvents, (_) async => null);
      messenger.setMockMethodCallHandler(widgetChannel, (_) async => true);
      messenger.setMockMethodCallHandler(remindersChannel, (call) async {
        if (call.method == 'clock') return {'utcMs': now, 'zoneId': 'Asia/Shanghai', 'offsetSeconds': 28800};
        if (call.method == 'capabilities') return {'executorId': 'voice-order-phone'};
        return null;
      });
      messenger.setMockMethodCallHandler(CompanionResidency.channel, (_) async => {'enabled': false, 'epoch': 0});

      late ProviderContainer container;
      var resolverCalls = 0;
      final readyOrder = <int>[];
      final readySettled = [Completer<void>(), Completer<void>()];
      Future<DeepSeekSpeech?> resolve() async {
        final ordinal = ++resolverCalls;
        try {
          // Observe the first two real resolver calls, without replacing
          // Speaker.ready, its HTTP producer, its result or its exceptions.
          return await container.read(deepSeekSpeechProvider)();
        } finally {
          if (ordinal <= 2) {
            readyOrder.add(ordinal);
            readySettled[ordinal - 1].complete();
          }
        }
      }

      final voice = CompanionVoice(voiceChannel);
      final speaker = CompanionSpeaker(voice, () => MockClient((_) async => _reply()), () async => root, resolve);
      final background = CompanionLightMemoryTransport(mind: const CompanionMind.deepseek());
      final provider = Provider<({CompanionAgent agent, CompanionAlwaysOnOwner owner})>((ref) {
        final agent = CompanionAgent(
          ref: ref,
          memoryTransport: () => background,
          host: () => null,
          mind: () => CompanionMind.deepseek(apiKey: key),
          client: () => MockClient((_) async => _reply()),
        );
        final owner = CompanionAlwaysOnOwner(ref, agent, ref.read(companionResidencyProvider.notifier));
        ref.onDispose(owner.close);
        ref.onDispose(agent.dispose);
        return (agent: agent, owner: owner);
      });
      container = ProviderContainer(
        overrides: [
          activeHostProvider.overrideWith(_Host.new),
          activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: client, isLocal: true))),
          companionFloatStoreProvider.overrideWithValue(() async => _Pack(root)),
          companionMemoryOwnerProvider(root.absolute.path).overrideWith((ref) => memory),
          companionSpeakerProvider.overrideWithValue(speaker),
          companionEffectiveVoiceProvider.overrideWithValue(
            const CompanionVoiceSettings(on: true, source: CompanionVoiceSource.deepseek),
          ),
          deepSeekSpeechHttpProvider.overrideWithValue(
            () => MockClient((request) async {
              synthesized.add(request);
              return http.Response.bytes(List<int>.filled(4800, 0), 200);
            }),
          ),
          petOverlayProvider.overrideWith(_ShownOverlay.new),
          companionInitiativeClockProvider.overrideWithValue(
            () => CompanionInitiativeClock(wallMs: now, monoMs: now - _at, offsetMinutes: 480),
          ),
        ],
      );
      final keep = container.listen(provider, (_, _) {});
      final resident = container.read(provider);
      try {
        await container.read(settingsProvider.notifier).reloadCredentials();
        await container.read(settingsProvider.notifier).setApiKey(key);
        await container.read(companionModeProvider.notifier).choose(CompanionMode.light);
        resident.owner.synchronize(const CompanionAlwaysOnStatus(enabled: true, running: true, epoch: 1));
        expect(await resident.owner.submit(''), isFalse);
        await resident.owner.screen.refresh();
        expect(resident.owner.active, isTrue);

        // These public calls start after Observer admission. They preserve
        // actual display/source writes; this case does not simulate sampling.
        const source = ModelSelection(provider: 'deepseek', model: 'screen-fixture');
        expect(
          await resident.agent.presentScreenQuip(text: earlier, emotion: 'neutral', observedAtMs: now, source: source),
          isTrue,
        );
        final a = await firstProbe.future.timeout(wait);
        now += 1000;
        expect(
          await resident.agent.presentScreenQuip(text: later, emotion: 'neutral', observedAtMs: now, source: source),
          isTrue,
        );
        final b = await secondProbe.future.timeout(wait);
        expect(displayed, [earlier, later]);
        expect(readyOrder, isEmpty);

        await answerProbe(b);
        final output = await acceptedVoice.future.timeout(wait);
        // The handler returns true; one event turn also lets the real ready
        // and native acknowledgement continuations finish before we inspect.
        await Future<void>.delayed(Duration.zero);
        expect(readyOrder, [2]);
        expect(readySettled.first.isCompleted, isFalse);
        expect(output.method, anyOf('play', 'speak'));
        if (output.method == 'speak') expect((output.arguments! as Map)['text'], later);
        final stopsBeforeA = nativeCalls.where((call) => call.method == 'stop').length;

        await answerProbe(a);
        await readySettled.first.future.timeout(wait);
        // The resolver marker precedes Owner._speak's continuation. Let that
        // continuation run; a late A must not hush B or start another fetch.
        await Future<void>.delayed(Duration.zero);
        expect(readyOrder, [2, 1]);
        expect(nativeCalls.where((call) => call.method == 'stop'), hasLength(stopsBeforeA));
        expect(synthesized.map((request) => (jsonDecode(request.body) as Map)['text']), [later]);
        expect(displayed, [earlier, later]);
        expect(bubbleIds, everyElement(startsWith('screen:')), reason: 'both quips use the native screen reading time');
        expect(bubbleIds.toSet(), hasLength(2), reason: 'tucking one screen line must not tuck the next');
      } finally {
        resident.owner.synchronize(const CompanionAlwaysOnStatus(epoch: 2));
        for (final request in probes) {
          await answerProbe(request).catchError((Object _) {});
        }
        for (var i = 0; i < 2 && i < resolverCalls; i++) {
          await readySettled[i].future;
        }
        keep.close();
        container.dispose();
        speaker.dispose();
        voice.dispose();
        memory.dispose();
        await client.close();
        await server.close(force: true);
        await listening.cancel();
        await Future<void>.delayed(Duration.zero);
        await root.delete(recursive: true);
        invalidateDeepSeekSpeech();
        FlutterSecureStorage.setMockInitialValues({});
        for (final channel in [
          overlayChannel,
          voiceChannel,
          phoneChannel,
          screenEvents,
          widgetChannel,
          remindersChannel,
          CompanionResidency.channel,
        ]) {
          messenger.setMockMethodCallHandler(channel, null);
        }
      }
    }, createHttpClient: CompanionOfflineHttpOverrides().createHttpClient);
  });

  test('changing the shared voice during phone work does not silence later screen lines', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('phone-voice-source-');
    final memory = CompanionMemoryOwner(
      CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => _at),
      CompanionLocal.at(root, nowMilliseconds: () => _at),
      nowMilliseconds: () => _at,
    );
    const opening = '我先打开计算器。';
    const screenLine = '这里的计算结果已经出来了。';
    final fetching = Completer<void>();
    final audio = Completer<http.Response>();
    final nextRound = Completer<void>();
    final finalReply = Completer<http.Response>();
    final accepted = Completer<MethodCall>();
    final finished = Completer<void>();
    final spoken = <String>[];
    var modelCalls = 0;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const overlayChannel = MethodChannel('dsh/pet_overlay');
    const voiceChannel = MethodChannel('dsh/companion_voice');
    const phoneChannel = MethodChannel('dsh/phone');
    const phoneEvents = MethodChannel('dsh/phone/events');
    const screenEvents = MethodChannel('dsh/companion_screen/state');
    const widgetChannel = MethodChannel('dsh/companion_widget');
    const remindersChannel = MethodChannel('dsh/companion_reminders');
    messenger.setMockMethodCallHandler(overlayChannel, (call) async => call.method == 'companionLine' ? true : null);
    messenger.setMockMethodCallHandler(voiceChannel, (call) async {
      if (call.method == 'speak') {
        spoken.add((call.arguments! as Map)['text']! as String);
        if (!accepted.isCompleted) accepted.complete(call);
      }
      return true;
    });
    messenger.setMockMethodCallHandler(phoneChannel, (call) async {
      switch (call.method) {
        case 'companionPhoneTools':
          return [
            {
              'name': 'open',
              'description': 'Open an app',
              'inputSchema': {'type': 'object'},
            },
          ];
        case 'companionPhoneBegin':
          return {'decision': 'allowed-once'};
        case 'companionPhoneCall':
          return jsonEncode({
            'result': {
              'content': [
                {'type': 'text', 'text': '已打开计算器'},
              ],
            },
          });
        case 'companionPhoneEnd':
          return null;
        case 'companionScreenState':
          if ((call.arguments as Map?)?['op'] == 'cost') return null;
      }
      return {'enabled': false, 'resident_active': true};
    });
    messenger.setMockMethodCallHandler(phoneEvents, (_) async => null);
    messenger.setMockMethodCallHandler(screenEvents, (_) async => null);
    messenger.setMockMethodCallHandler(widgetChannel, (_) async => true);
    messenger.setMockMethodCallHandler(remindersChannel, (call) async {
      if (call.method == 'clock') return {'utcMs': _at, 'zoneId': 'Asia/Shanghai', 'offsetSeconds': 28800};
      if (call.method == 'capabilities') return {'executorId': 'receipt-phone'};
      return null;
    });
    messenger.setMockMethodCallHandler(CompanionResidency.channel, (call) async {
      if (call.method == 'update') return true;
      if (call.method == 'clear') return null;
      return {'enabled': true, 'running': true, 'epoch': 1};
    });
    final voice = CompanionVoice(voiceChannel);
    final speaker = CompanionSpeaker(
      voice,
      () => MockClient((request) {
        if (!fetching.isCompleted) fetching.complete();
        return audio.future;
      }),
      () async => root,
    );
    final background = CompanionLightMemoryTransport(mind: const CompanionMind.deepseek());
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(_Host.new),
        activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
        companionFloatStoreProvider.overrideWithValue(() async => _Pack(root)),
        companionMemoryOwnerProvider(root.absolute.path).overrideWith((ref) => memory),
        companionSpeakerProvider.overrideWithValue(speaker),
        companionAgentProvider.overrideWith((ref) {
          final agent = CompanionAgent(
            ref: ref,
            memoryTransport: () => background,
            host: () => null,
            mind: () => const CompanionMind.deepseek(apiKey: 'controlled-phone-key'),
            client: () => MockClient((_) async {
              if (++modelCalls == 1) return _reply(text: opening, openApp: true);
              if (!nextRound.isCompleted) nextRound.complete();
              return finalReply.future;
            }),
          );
          ref.onDispose(agent.dispose);
          return agent;
        }),
        petOverlayProvider.overrideWith(_ShownOverlay.new),
        companionInitiativeClockProvider.overrideWithValue(
          () => CompanionInitiativeClock(wallMs: _at, monoMs: 0, offsetMinutes: 480),
        ),
      ],
    );
    final shared = container.read(speechVoiceSettingsProvider.notifier);
    final own = container.read(companionVoiceSettingsProvider.notifier);
    await shared.ready();
    await own.ready();
    const external = CompanionVoiceSettings(source: CompanionVoiceSource.openai, openaiBase: 'https://voice.test/v1');
    await shared.update(external);
    await own.update(const CompanionVoiceSettings(on: true, follow: true));
    await container.read(companionModeProvider.notifier).choose(CompanionMode.light);
    // Keep the production provider's shared-voice listener, not just its Owner.
    final keep = container.listen(companionAlwaysOnOwnerProvider, (_, _) {});
    final owner = container.read(companionAlwaysOnOwnerProvider);
    final agent = container.read(companionAgentProvider);
    void onFinished() {
      if (!agent.running && !finished.isCompleted) finished.complete();
    }

    try {
      await container.read(companionResidencyProvider.notifier).refresh();
      await owner.submit(''); // Wait for the real resident to open.
      expect(await owner.submit('打开计算器'), isTrue);
      // Her opening is still being fetched, never reached the native voice, as her phone work goes on.
      await fetching.future.timeout(const Duration(seconds: 5));
      await nextRound.future.timeout(const Duration(seconds: 5));
      expect(spoken, isEmpty);
      expect(agent.phoneSteps, 1);
      expect(agent.running, isTrue);

      await shared.update(external.copyWith(source: CompanionVoiceSource.system));
      await container.pump();
      agent.addListener(onFinished);
      finalReply.complete(_reply());
      final said = await accepted.future.timeout(const Duration(seconds: 5));
      await finished.future.timeout(const Duration(seconds: 5));
      await messenger.handlePlatformMessage(
        voiceChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('event', {'type': 'done', 'id': (said.arguments! as Map)['id']}),
        ),
        (_) {},
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        await agent.presentScreenQuip(
          text: screenLine,
          emotion: 'neutral',
          observedAtMs: _at,
          source: const ModelSelection(provider: 'deepseek', model: 'screen-fixture'),
        ),
        isTrue,
      );
      await Future<void>.delayed(Duration.zero);
      expect(spoken, [_line, screenLine]);
    } finally {
      agent.removeListener(onFinished);
      owner.close();
      if (!finalReply.isCompleted) finalReply.complete(http.Response('closed', 503));
      // The old HTTP fetch stays pending throughout the assertions.
      if (!audio.isCompleted) audio.complete(http.Response('closed', 503));
      await Future<void>.delayed(Duration.zero);
      keep.close();
      container.dispose();
      speaker.dispose();
      voice.dispose();
      memory.dispose();
      await root.delete(recursive: true);
      for (final channel in [
        overlayChannel,
        voiceChannel,
        phoneChannel,
        phoneEvents,
        screenEvents,
        widgetChannel,
        remindersChannel,
        CompanionResidency.channel,
      ]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    }
  });

  Future<void> checkFloatingReply(String mark) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('float-answer-once-');
    final memory = CompanionMemoryOwner(
      CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => _at),
      CompanionLocal.at(root, nowMilliseconds: () => _at),
      nowMilliseconds: () => _at,
    );
    const answer = '我在呢，刚才那段我也看到了。';
    final bubbles = <({String id, String text})>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const overlayChannel = MethodChannel('dsh/pet_overlay');
    const voiceChannel = MethodChannel('dsh/companion_voice');
    const phoneChannel = MethodChannel('dsh/phone');
    const screenEvents = MethodChannel('dsh/companion_screen/state');
    const widgetChannel = MethodChannel('dsh/companion_widget');
    const remindersChannel = MethodChannel('dsh/companion_reminders');
    messenger.setMockMethodCallHandler(overlayChannel, (call) async {
      if (call.method == 'companionLine') {
        final args = call.arguments! as Map;
        bubbles.add((id: args['id']! as String, text: args['text']! as String));
        return true;
      }
      if (call.method == 'status') return {'showing': true, 'interactive': true};
      return null;
    });
    messenger.setMockMethodCallHandler(voiceChannel, (_) async => true);
    messenger.setMockMethodCallHandler(phoneChannel, (call) async {
      if (call.method == 'companionScreenState' && (call.arguments as Map?)?['op'] == 'cost') return null;
      return {'enabled': false, 'resident_active': true};
    });
    messenger.setMockMethodCallHandler(screenEvents, (_) async => null);
    messenger.setMockMethodCallHandler(widgetChannel, (_) async => true);
    messenger.setMockMethodCallHandler(remindersChannel, (call) async {
      if (call.method == 'clock') return {'utcMs': _at, 'zoneId': 'Asia/Shanghai', 'offsetSeconds': 28800};
      if (call.method == 'capabilities') return {'executorId': 'receipt-phone'};
      return null;
    });
    messenger.setMockMethodCallHandler(CompanionResidency.channel, (call) async {
      if (call.method == 'update') return true;
      if (call.method == 'clear') return null;
      return {'enabled': true, 'running': true, 'epoch': 1};
    });
    final voice = CompanionVoice(voiceChannel);
    final speaker = CompanionSpeaker(voice, () => MockClient((_) async => http.Response('', 503)), () async => root);
    final background = CompanionLightMemoryTransport(mind: const CompanionMind.deepseek());
    late final CompanionAgent agent;
    var modelCalls = 0;
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(_Host.new),
        activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
        companionFloatStoreProvider.overrideWithValue(() async => _Pack(root)),
        companionMemoryOwnerProvider(root.absolute.path).overrideWith((ref) => memory),
        companionSpeakerProvider.overrideWithValue(speaker),
        companionEffectiveVoiceProvider.overrideWithValue(null),
        companionAgentProvider.overrideWith((ref) {
          final created = CompanionAgent(
            ref: ref,
            memoryTransport: () => background,
            host: () => null,
            mind: () => const CompanionMind.deepseek(apiKey: 'controlled-float-key'),
            client: () => MockClient((_) async {
              if (++modelCalls == 1) return _reply(text: '$mark$answer');
              // Anything else she notifies while looking at the screen.
              agent.notifyListeners();
              return _reply();
            }),
          );
          ref.onDispose(created.dispose);
          return created;
        }),
        petOverlayProvider.overrideWith(_ShownOverlay.new),
        companionInitiativeClockProvider.overrideWithValue(
          () => CompanionInitiativeClock(wallMs: _at, monoMs: 0, offsetMinutes: 480),
        ),
      ],
    );
    await container.read(companionModeProvider.notifier).choose(CompanionMode.light);
    final keep = container.listen(companionAlwaysOnOwnerProvider, (_, _) {});
    final owner = container.read(companionAlwaysOnOwnerProvider);
    agent = container.read(companionAgentProvider);
    final finished = Completer<void>();
    void onFinished() {
      if (!agent.running && agent.text.contains(answer) && !finished.isCompleted) finished.complete();
    }

    try {
      await container.read(companionResidencyProvider.notifier).refresh();
      await owner.submit(''); // Wait for the real resident to open.
      agent.addListener(onFinished);
      expect(await owner.submit('你在吗', fromFloat: true), isTrue);
      await finished.future.timeout(const Duration(seconds: 5));
      await pumpEventQueue();
      expect(modelCalls, 1);
      expect(memory.store.requests().where((row) => row['category'] == 'chat'), hasLength(1));
      final completed = bubbles.where((bubble) => bubble.text.contains(answer)).toList();
      expect(completed, isNotEmpty);
      final firstShown = completed.first;
      expect(completed.map((bubble) => bubble.text).toSet(), {answer});
      expect(completed.map((bubble) => bubble.id).toSet(), {firstShown.id});
      final before = bubbles.length;

      await owner.screen.refresh();
      expect(
        await agent.observeScreen(
          context: {
            'type': 'screen_observation',
            'observed_at_ms': _at,
            'text': 'A compiler error has just disappeared.',
          },
          isCurrentObservation: () async => true,
        ),
        isTrue,
      );
      agent.notifyListeners();
      await pumpEventQueue();
      expect(
        bubbles.skip(before).map((b) => b.text),
        [_line],
        reason: 'her answer stays put while she looks, and does not come back over her screen line',
      );

      // Opening her floating chat again: the screen line is part of the conversation.
      final callsBeforeOpening = modelCalls;
      final requestIdsBeforeOpening = memory.store.requests().map((row) => row['id']).toSet();
      final opened = Completer<Object?>();
      await messenger.handlePlatformMessage(
        overlayChannel.name,
        overlayChannel.codec.encodeMethodCall(const MethodCall('companionAskTarget')),
        (data) => opened.complete(data == null ? null : overlayChannel.codec.decodeEnvelope(data)),
      );
      final target = await opened.future.timeout(const Duration(seconds: 5));
      final recent = [for (final row in (target! as Map)['recent']! as List) ((row as Map)['role'], row['text'])];
      expect(recent, [('user', '你在吗'), ('assistant', answer), ('assistant', _line)]);
      expect(recent[1].$2, firstShown.text);
      expect(modelCalls, callsBeforeOpening);
      expect(memory.store.requests().map((row) => row['id']).toSet(), requestIdsBeforeOpening);
    } finally {
      agent.removeListener(onFinished);
      owner.close();
      await pumpEventQueue();
      keep.close();
      container.dispose();
      speaker.dispose();
      voice.dispose();
      memory.dispose();
      await root.delete(recursive: true);
      for (final channel in [
        overlayChannel,
        voiceChannel,
        phoneChannel,
        screenEvents,
        widgetChannel,
        remindersChannel,
        CompanionResidency.channel,
      ]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    }
  }

  test('her answer in the floating chat is not shown again while she looks at the screen', () => checkFloatingReply(''));
  for (final (kind, mark) in [('emotion', '[表情:开心]'), ('action', '[动作:点头]')]) {
    test('the Android floating Light reply hides its $kind mark on first display and reopening',
        () => checkFloatingReply(mark));
  }
}
