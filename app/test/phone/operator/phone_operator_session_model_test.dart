import 'dart:async' as dart_async;

import 'package:dsh_app/phone/operator/phone_operator_session_model.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/phone_operator_settings.dart';
import 'package:dsh_app/state/provider_keys.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../plugins/support/fake_plugin_host.dart' show FakePluginCarrier, fakeHost;
import '../../providers/support.dart' show MemoryProviderKeyVault;

typedef _RouteErrors = dart_async.ParallelWaitError<Object?, (dart_async.AsyncError?, dart_async.AsyncError?)>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a stale task without an operator model does not query the caller or catalog', () async {
    final carrier = FakePluginCarrier();
    carrier.handlers['session/projections'] = (_) => {'values': <String, Object?>{}};
    carrier.handlers['session/modelCatalog'] = (_) => {'groups': <Object?>[]};
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    final container = ProviderContainer(
      overrides: [
        localConnectionProvider.overrideWithBuild((_, _) => fakeHost(client)),
        phoneOperatorModelPreferenceProvider.overrideWithBuild((_, _) => null),
        settingsProvider.overrideWithBuild((_, _) => AppSettings(apiKey: 'fixture')),
        providerKeyVaultProvider.overrideWithValue(MemoryProviderKeyVault({})),
      ],
    );
    addTearDown(container.dispose);
    await container.read(localConnectionProvider.future);
    final selected = FutureProvider((ref) => loadPhoneOperatorModel(ref, 'session'));
    expect(await container.read(selected.future), isNull);
    expect(carrier.argsOf('session/projections'), isEmpty);
    expect(carrier.argsOf('session/modelCatalog'), isEmpty);
  });

  testWidgets('failed routes keep a verified model or report the aggregate if none are available', (tester) async {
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
    final officialFailure = DshRemoteException('fixture/credential-status', 'unavailable');
    var bothFail = false;
    carrier.handlers['credentials/describe'] = (_) => throw officialFailure;
    carrier.handlers['settings/describe'] = (_) => {
      'namespaces': [
        {
          'ns': 'llm-deepseek',
          'value': {if (!bothFail) 'baseURL': 'https://api.deepseek.com/anthropic'},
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
      expectSync(call.method, 'read');
      expectSync(call.arguments['key'], 'phone_operator_binding_broken');
      reads++;
      throw PlatformException(code: 'fixture_read_failed');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final models = FutureProvider.autoDispose<List<ModelInfo>>(listPhoneOperatorModels);
    Future<AsyncValue<List<ModelInfo>>> routes(String officialKey) async {
      final container = ProviderContainer(
        overrides: [
          localConnectionProvider.overrideWithBuild((_, _) => fakeHost(client)),
          settingsProvider.overrideWithBuild((_, _) => AppSettings(apiKey: officialKey)),
          providerKeyVaultProvider.overrideWithValue(MemoryProviderKeyVault({'broken': 'fixture-key'})),
        ],
      );
      final active = container.listen(models, (_, _) {});
      try {
        await tester.pump(Duration.zero);
        return active.read();
      } finally {
        active.close();
        container.dispose();
      }
    }

    expect((await routes('fixture-official')).requireValue.map((model) => model.provider), ['deepseek-official']);
    final customOnly = await routes('');
    expect(customOnly.retrying, isFalse);
    expect(customOnly.error, isA<dart_async.ParallelWaitError>());
    bothFail = true;
    final allFailed = await routes('fixture-official');
    expect(allFailed.retrying, isFalse);
    final error = allFailed.error as _RouteErrors;
    expect(error.errors.$1?.error, same(officialFailure));
    expect(error.errors.$2?.error, isA<dart_async.ParallelWaitError>());
    expect(carrier.argsOf('credentials/describe'), hasLength(1));
    expect(reads, 3);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('official verification exposes manual retry after the first credential failure', (tester) async {
    final carrier = FakePluginCarrier();
    carrier.handlers['session/modelCatalog'] = (_) => {
      'groups': [
        {
          'id': 'deepseek-official',
          'models': [
            {'id': 'demo'},
          ],
        },
      ],
    };
    carrier.handlers['settings/describe'] = (_) => {
      'namespaces': [
        {'ns': 'llm-deepseek', 'value': <String, Object?>{}},
      ],
    };
    final failure = DshRemoteException('fixture/credential-status', 'unavailable');
    var fail = true;
    carrier.handlers['credentials/describe'] = (args) {
      expectSync(args['refs'], ['DEEPSEEK_BASE_URL']);
      if (fail) throw failure;
      return {
        'DEEPSEEK_BASE_URL': {'configured': false, 'writable': true},
      };
    };
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    final models = FutureProvider.autoDispose<List<ModelInfo>>(listPhoneOperatorModels);
    final container = ProviderContainer(
      overrides: [
        localConnectionProvider.overrideWithBuild((_, _) => fakeHost(client)),
        settingsProvider.overrideWithBuild((_, _) => AppSettings(apiKey: 'fixture-official')),
        providerKeyVaultProvider.overrideWithValue(MemoryProviderKeyVault({})),
      ],
    );
    final active = container.listen(models, (_, _) {});
    try {
      await tester.pump(Duration.zero);
      final state = active.read();
      expect(state.when(data: (_) => 'data', loading: () => 'loading', error: (_, _) => 'error'), 'error');
      expect(state.retrying, isFalse);
      final error = state.error as _RouteErrors;
      expect(error.errors.$1?.error, same(failure));
      expect(error.errors.$2, isNull);
      await tester.pump(const Duration(milliseconds: 201));
      expect(carrier.argsOf('credentials/describe'), hasLength(1));

      fail = false;
      container.invalidate(models);
      active.read();
      await tester.pump(Duration.zero);
      expect(active.read().requireValue.map((model) => model.provider), ['deepseek-official']);
      expect(carrier.argsOf('credentials/describe'), hasLength(2));
    } finally {
      active.close();
      container.dispose();
    }
  });
}
