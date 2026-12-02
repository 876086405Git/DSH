import 'dart:async';

import 'package:dsh_app/phone/operator/phone_operator_session_model.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/provider_keys.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../plugins/support/fake_plugin_host.dart' show FakePluginCarrier, fakeHost;
import '../../providers/support.dart' show MemoryProviderKeyVault;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a failed binding keeps a verified model available and remains retryable if there is none', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final carrier = FakePluginCarrier();
    carrier.handlers['session/modelCatalog'] = (_) => {
      'groups': [
        for (final route in ['broken', 'deepseek-official'])
          {
            'id': route,
            'models': [
              {'id': 'demo'},
            ],
          },
      ],
    };
    carrier.handlers['settings/describe'] = (_) => {
      'namespaces': [
        {
          'ns': 'llm-deepseek',
          'value': {'baseURL': 'https://api.deepseek.com/anthropic'},
        },
        {
          'ns': piAiSettingsNs,
          'value': {
            'providers': {
              'broken': {
                'api': 'openai-completions',
                'baseURL': 'https://example.invalid',
                'apiKeyEnv': 'BROKEN_KEY',
                'models': [
                  {'id': 'demo'},
                ],
              },
            },
          },
        },
      ],
    };
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'read');
      expect(call.arguments['key'], 'phone_operator_binding_broken');
      reads++;
      throw PlatformException(code: 'fixture_read_failed');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final models = FutureProvider<List<ModelInfo>>(listPhoneOperatorModels);
    Future<List<String>> routes(String officialKey) async {
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          localConnectionProvider.overrideWithBuild((_, _) => fakeHost(client)),
          settingsProvider.overrideWithBuild((_, _) => AppSettings(apiKey: officialKey)),
          providerKeyVaultProvider.overrideWithValue(MemoryProviderKeyVault({'broken': 'fixture-key'})),
        ],
      );
      try {
        return (await container.read(models.future)).map((model) => model.provider).toList();
      } finally {
        container.dispose();
      }
    }

    expect(await routes('fixture-official'), ['deepseek-official']);
    await expectLater(routes(''), throwsA(isA<ParallelWaitError>()));
    expect(reads, 2);
  });
}
