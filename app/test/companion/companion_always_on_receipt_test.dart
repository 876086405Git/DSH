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
import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/companion/companion_residency.dart';
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/pets/overlay_channel.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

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

http.Response _reply() {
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
      'delta': {'type': 'text_delta', 'text': _line},
    },
    {'type': 'content_block_stop', 'index': 0},
    {
      'type': 'message_delta',
      'delta': {'stop_reason': 'end_turn'},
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

  test('a shown screen line is recorded before voice preparation settles', () async {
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
    final displayed = <String>[];
    final spoken = <String>[];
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
        return true;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(voiceChannel, (call) async {
      if (call.method == 'ready') {
        if (!preparing.isCompleted) preparing.complete();
        return ready.future;
      }
      if (call.method == 'speak') spoken.add((call.arguments! as Map)['text']! as String);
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
      if (call.method == 'capabilities') return {'executorId': 'receipt-phone'};
      return null;
    });
    messenger.setMockMethodCallHandler(CompanionResidency.channel, (_) async => {'enabled': false, 'epoch': 0});
    final voice = CompanionVoice(voiceChannel);
    final speaker = CompanionSpeaker(voice, () => MockClient((_) async => _reply()), () async => root);
    final background = CompanionLightMemoryTransport(apiKey: () => '');
    final provider = Provider<({CompanionAgent agent, CompanionAlwaysOnOwner owner})>((ref) {
      final agent = CompanionAgent(
        ref: ref,
        memoryTransport: () => background,
        host: () => null,
        apiKey: () => 'controlled-screen-key',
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
        companionEffectiveVoiceProvider.overrideWithValue(
          const CompanionVoiceSettings(on: true, source: CompanionVoiceSource.system),
        ),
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
      await preparing.future;
      await Future<void>.delayed(Duration.zero);
      expect(displayed, [_line]);
      expect(ready.isCompleted, isFalse);
      final rows = memory.store.messages().where((row) => (row['id']! as String).startsWith('screen:')).toList();
      expect(rows, hasLength(1), reason: 'a real window acknowledgement must not wait for optional TTS preparation');
      expect(rows.single['text'], _line);
      expect(rows.single['said_at_utc'], _at);

      // Retire the old visit across midnight while the voice is still warming.
      now += 3000;
      resident.owner.synchronize(const CompanionAlwaysOnStatus(epoch: 2));
      ready.complete(true);
      expect(await observation, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(spoken, isEmpty, reason: 'the existing voice generation still cancels late speech');
      expect(memory.store.messages().where((row) => (row['id']! as String).startsWith('screen:')), hasLength(1));
    } finally {
      if (!ready.isCompleted) ready.complete(false);
      if (observation != null) await observation;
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
  });
}
