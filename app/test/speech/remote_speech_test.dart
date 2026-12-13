import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/deepseek_speech.dart';
import 'package:dsh_app/speech/voice_cloud.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/voice_settings.dart';
import 'package:dsh_app/ui/chat/voice/voice_controller.dart';
import 'package:dsh_app/ui/settings/voice_settings_page.dart';
import 'package:dsh_remote/dsh_remote.dart' as remote;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/composer_fakes.dart';
import '../chat/support/harness.dart';
import '../phone/support.dart' show FixedActiveHost;
import 'speech_fakes.dart';

const _model = 'sensevoice-local';

// Keep the real tunnel allowlist, RPC envelope, error folding and client API.
class _Host implements remote.RemoteRpcClient {
  final _closed = Completer<remote.SecureChannelClosed>();
  final calls = <(String, Map<String, Object?>)>[];
  String phase = 'unprepared';
  String selected = 'cloud';
  String? unavailable;
  Duration? recognitionBudget;

  late final client = remote.DshClient.withCarrier(
    remote.RemoteTunnelCarrier(
      hostId: 'pc',
      open: (_) async => remote.RemoteHostSession(rpc: this, capabilities: const []),
    ),
  );

  @override
  bool get isClosed => _closed.isCompleted;
  @override
  Future<remote.SecureChannelClosed> get done => _closed.future;
  @override
  Future<void> close() async => _closed.complete(const remote.SecureChannelClosed('CLIENT_CLOSED', 'test'));

  @override
  Future<Object?> call(String method, Object? params, {Duration? timeout}) async {
    expect(method, 'harness.remote.call');
    final wire = params! as Map;
    final endpoint = wire['endpoint'] as String;
    final args = (wire['payload'] as Map)['args'] as Map<String, Object?>;
    calls.add((endpoint, args));
    switch (endpoint) {
      case 'speech/catalog':
        if (unavailable case final code?) {
          if (code == 'METHOD_NOT_ALLOWED') throw remote.RemoteRpcException(code, 'old Host');
          return {
            'ok': false,
            'error': {'code': code, 'message': 'disabled'},
          };
        }
        final catalog = readySpeechCatalog(phase: phase);
        (catalog['providers'] as List).add({'id': 'cloud', 'name': 'Cloud', 'location': 'cloud'});
        catalog['selection'] = {'providerId': selected, 'language': 'zh'};
        return {'ok': true, 'value': catalog};
      case 'speech/prepare':
        phase = 'downloading';
      case 'speech/cancelPreparation':
        phase = 'cancelled';
      case 'speech/configure':
        selected = (args['patch'] as Map)['providerId'] as String;
      case 'speech/transcribe':
        recognitionBudget = timeout;
        return {
          'ok': true,
          'value': {'text': ' host words ', 'audioSeconds': 1},
        };
      default:
        fail('Unexpected call: $endpoint');
    }
    return {'ok': true};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<ProviderContainer> _page(WidgetTester tester, _Host host, {VoiceCloud? fallback}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 1800);
  addTearDown(tester.view.reset);
  final link = HostConnection(client: host.client, isLocal: false, kind: HostKind.relay, hostId: 'pc');
  await tester.pumpWidget(
    testApp(
      const VoiceSettingsPage(),
      overrides: [
        activeHostProvider.overrideWith(() => FixedActiveHost(const HostRef.relay('pc'))),
        activeConnectionProvider.overrideWithValue(AsyncData(link)),
        voiceCloudProvider.overrideWithValue((_) async => fallback),
      ],
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(VoiceSettingsPage)));
}

Future<void> _close(WidgetTester tester, _Host host) async {
  await tester.pumpWidget(const SizedBox.shrink());
  // RemoteTunnelCarrier.close yields one event turn for the final mux state.
  final closing = host.client.close();
  await tester.pump();
  await tester.pump(Duration.zero);
  await closing;
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({VoiceSettingsController.preferenceKey: 'system'}));

  testWidgets('Host preparation, cancellation and selection do not change the phone recognition mode', (tester) async {
    final host = _Host();
    final scope = await _page(tester, host);
    expect(find.byType(VoiceModelCard), findsNothing);
    final model = find.byKey(const ValueKey('remote-speech-$_model'));
    Future<void> action() async {
      await tester.tap(find.descendant(of: model, matching: find.byType(TextButton)));
      await tester.pumpAndSettle();
    }

    await action();
    expect(host.phase, 'downloading');
    await action();
    expect(host.phase, 'cancelled');
    await action();
    host.phase = 'standby';
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(host.selected, 'cloud');
    await action();
    expect(host.selected, _model);
    expect(scope.read(voiceSettingsProvider), VoiceMode.system);
    expect([for (final (e, a) in host.calls) if (e != 'speech/catalog') [e, a]], [
      ['speech/prepare', {'providerId': _model}],
      ['speech/cancelPreparation', {'providerId': _model}],
      ['speech/prepare', {'providerId': _model}],
      [
        'speech/configure',
        {
          'patch': {'providerId': _model},
        },
      ],
    ]);

    // Changing the Host default is not consent to send a recording there.
    expect(await scope.read(callRecognizerProvider)(), isNull);
    final settings = scope.read(voiceSettingsProvider.notifier);
    final input = TextEditingController();
    final wav = silentWav(1);
    final voice = VoiceInputController(
      input: input,
      bridge: FakeVoiceBridge()..recording = wav,
      allowRemote: settings.allowsRemote,
      client: () => scope.read(activeConnectionProvider).value?.client,
      mode: settings.ready,
      observeLifecycle: false,
    );
    await tester.tap(find.byKey(const ValueKey('voice-mode-engine')));
    await tester.pumpAndSettle();
    expect(settings.allowsRemote(host.client), isTrue);
    expect((await SharedPreferences.getInstance()).getString(VoiceSettingsController.preferenceKey), 'system');
    await voice.start();
    expect(voice.engine, VoiceEngine.engine);
    await voice.stop();
    expect(input.text, 'host words');
    expect(host.recognitionBudget, const Duration(seconds: 180));
    expect(host.calls.where((c) => c.$1 == 'speech/transcribe').single.$2, {
      'request': {'audioBase64': base64Encode(wav), 'providerId': _model, 'language': 'zh'},
    });
    final call = await scope.read(callRecognizerProvider)();
    expect(call, isA<EngineVoiceCloud>());
    await settings.setMode(VoiceMode.system);
    await expectLater(call!.transcribe(wav), throwsA(isA<DeepSeekSpeechError>()));
    expect(host.calls.where((c) => c.$1 == 'speech/transcribe'), hasLength(1));
    voice.dispose();
    input.dispose();
    await _close(tester, host);
  });

  testWidgets('a remembered phone model cannot send dictation or call audio to a Remote Host', (tester) async {
    SharedPreferences.setMockInitialValues({VoiceSettingsController.preferenceKey: 'engine'});
    final host = _Host()..phase = 'ready';
    final scope = await _page(tester, host);
    final settings = scope.read(voiceSettingsProvider.notifier);
    final bridge = FakeVoiceBridge()..recording = silentWav(1);
    final input = TextEditingController();
    final voice = VoiceInputController(
      input: input,
      bridge: bridge,
      client: () => host.client,
      allowRemote: settings.allowsRemote,
      mode: settings.ready,
      observeLifecycle: false,
    );
    await voice.start();
    expect(voice.phase, VoicePhase.idle);
    expect(await scope.read(callRecognizerProvider)(), isNull);
    expect(host.calls.map((c) => c.$1), ['speech/catalog']);
    voice.dispose();
    input.dispose();
    await _close(tester, host);
  });

  for (final error in ['METHOD_NOT_ALLOWED', 'gateway/lookup-not-found']) {
    testWidgets('no preparation controls and calls keep the existing fallback on $error', (tester) async {
      final host = _Host()..unavailable = error;
      final fallback = FakeCloud();
      final scope = await _page(tester, host, fallback: fallback);
      expect(find.text(appL10n.voiceRemoteUnavailable), findsOneWidget);
      expect(find.byKey(const ValueKey('remote-speech-$_model')), findsNothing);
      await scope.read(voiceSettingsProvider.notifier).setMode(VoiceMode.engine, remote: host.client);
      expect(await scope.read(callRecognizerProvider)(), same(fallback));
      expect(host.calls.map((call) => call.$1), ['speech/catalog', 'speech/catalog']);
      await _close(tester, host);
    });
  }
}
