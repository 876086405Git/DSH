import 'package:dsh_app/phone/operator/phone_operator_config.dart';
import 'package:dsh_app/phone/operator/phone_operator_model.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

const _model = ModelInfo(provider: 'local-route', id: 'configured-model', name: 'Configured model');
const _spec = ProviderModelSpec(
  id: 'configured-model',
  extra: {
    'reasoningEfforts': {'off': 'none', 'high': 'high'},
    'compat': {'maxTokensField': 'max_completion_tokens'},
  },
);
const _profile = ProviderProfile(
  route: 'local-route',
  api: 'openai-completions',
  baseUrl: 'https://gateway.example.invalid/v1',
  apiKeyEnv: 'LOCAL_MODEL_KEY',
  models: [_spec],
  headers: {'X-Tenant': 'account-a'},
);

PhoneOperatorCredentialBinding _binding({
  String endpoint = 'https://gateway.example.invalid/v1',
  String ref = 'LOCAL_MODEL_KEY',
  String key = 'local-secret',
  Map<String, String> headers = const {'X-Tenant': 'account-a'},
}) => PhoneOperatorCredentialBinding.saved(
  api: ProviderApi.openaiCompletions,
  baseUrl: endpoint,
  keyRef: ref,
  key: key,
  headers: headers,
)!;

PhoneOperatorModel? _resolve(
  PhoneOperatorCredentialBinding? binding, {
  ProviderProfile profile = _profile,
  String? key = 'local-secret',
  ModelInfo model = _model,
  Map<String, Object?> compat = const {},
}) => bindPhoneOperatorRoute(profile, key, binding, compat)?.call(model);

PhoneOperatorModel? _at(
  String base,
  ProviderApi api,
  ProviderModelSpec spec, {
  List<String> offered = const [],
  Map<String, Object?> compat = const {},
}) {
  const route = 'custom';
  const ref = 'LOCAL_MODEL_KEY';
  const key = 'fixture';
  final profile = ProviderProfile(route: route, api: api.wire, baseUrl: base, apiKeyEnv: ref, models: [spec]);
  final binding = PhoneOperatorCredentialBinding.saved(api: api, baseUrl: base, keyRef: ref, key: key);
  return bindPhoneOperatorRoute(profile, key, binding, compat)?.call(
    ModelInfo(
      provider: route,
      id: spec.id,
      name: spec.id,
      efforts: [for (final level in offered) ReasoningEffort(level, level, null)],
    ),
  );
}

void main() {
  test('selects the lowest catalog effort when off is unavailable', () {
    const spec = ProviderModelSpec(
      id: 'custom-model',
      extra: {
        'reasoningEfforts': {'low': 'lite', 'high': 'full'},
      },
    );
    Map<String, Object?> body(
      ProviderApi api,
      Map<String, Object?> compat, {
      List<String> levels = const ['high', 'low'],
    }) => _at('https://example.invalid', api, spec, offered: levels, compat: compat)!.body('rules', 'screen');
    expect(body(ProviderApi.openaiResponses, {})['reasoning'], {'effort': 'lite'});
    expect(body(ProviderApi.openaiCompletions, {})['reasoning_effort'], 'lite');
    final adaptive = body(ProviderApi.anthropicMessages, {'forceAdaptiveThinking': true});
    expect(adaptive['thinking'], {'type': 'adaptive'});
    expect(adaptive['output_config'], {'effort': 'lite'});
    expect(adaptive['max_tokens'], 2000);
    for (final levels in [
      <String>[],
      ['high', 'off'],
    ]) {
      expect(body(ProviderApi.anthropicMessages, {'forceAdaptiveThinking': true}, levels: levels)['thinking'], {
        'type': 'disabled',
      });
    }
  });

  test('a budget shares the configured output ceiling and leaves room for text', () {
    PhoneOperatorModel? route(int cap) => _at(
      'https://example.invalid',
      ProviderApi.anthropicMessages,
      ProviderModelSpec(id: 'budget-route', maxTokens: cap),
      offered: ['minimal'],
      compat: {'forceAdaptiveThinking': false},
    );
    for (final cap in [3024, 2000, 1824, 1300, 1025]) {
      final body = route(cap)!.body('rules', 'screen');
      expect(body['thinking'], {'type': 'enabled', 'budget_tokens': 1024});
      expect(body['max_tokens'], cap);
    }
    expect(route(4096)!.body('rules', 'screen')['max_tokens'], 3024);
    expect(route(1024), isNull);
  });

  test('the effective lowest catalog spelling takes precedence over an inherited profile', () {
    const profile = ProviderProfile(
      route: 'local-route',
      api: 'openai-completions',
      baseUrl: 'https://gateway.example.invalid/v1',
      apiKeyEnv: 'LOCAL_MODEL_KEY',
      models: [ProviderModelSpec(id: 'effective')],
      headers: {'X-Tenant': 'account-a'},
    );
    final model = ModelCatalog.fromJson({
      'groups': [
        {
          'id': 'local-route',
          'models': [
            {
              'id': 'effective',
              'reasoning': {
                'efforts': [
                  {'id': 'low'},
                  {'id': 'high'},
                ],
                'minimum': {'effort': 'provider-lite', 'maxTokens': 512},
              },
            },
          ],
        },
      ],
    }).models.single;
    final body = _resolve(_binding(), profile: profile, model: model)!.body('rules', 'screen');
    expect(body['reasoning_effort'], 'provider-lite');
    expect(body['max_completion_tokens'], 512);
  });

  test('mandatory thinking takes precedence over the official completions off default', () {
    const spec = ProviderModelSpec(id: 'configured');
    final body = _at(
      'https://api.deepseek.com',
      ProviderApi.openaiCompletions,
      spec,
      offered: ['medium', 'low'],
    )!.body('rules', 'screen');
    expect(body['thinking'], {'type': 'enabled'});
    expect(body['reasoning_effort'], 'low');
  });

  test('official DeepSeek completions disable thinking even without an off mapping', () {
    const api = ProviderApi.openaiCompletions;
    const id = 'deepseek-v4-pro';
    for (final levels in [
      null,
      {'off': null, 'high': 'high'},
      {'off': 'none', 'high': 'high'},
    ]) {
      final spec = ProviderModelSpec(id: id, extra: {'reasoningEfforts': ?levels});
      for (final base in ['https://api.deepseek.com', 'https://API.DEEPSEEK.COM:443/v1/']) {
        expect(_at(base, api, spec)!.body('rules', 'screen')['thinking'], {'type': 'disabled'});
      }
    }
    const spec = ProviderModelSpec(
      id: id,
      extra: {
        'reasoningEfforts': {'off': null, 'high': 'high'},
      },
    );
    for (final base in [
      'https://api.deepseek.com.example.invalid/v1',
      'https://api.deepseek.com:8443/v1',
      'https://api.deepseek.com/gateway',
      'http://api.deepseek.com/v1',
    ]) {
      expect(
        _at(base, api, spec, compat: {'thinkingFormat': 'deepseek'})!.body('rules', 'screen'),
        isNot(contains('thinking')),
      );
    }
  });

  test('the official route requires its actual endpoint and key reference', () {
    expect(phoneOperatorUsesOfficialEndpoint({}, baseEnvironmentAbsent: true), isTrue);
    expect(phoneOperatorUsesOfficialEndpoint({}, baseEnvironmentAbsent: false), isFalse);
    expect(
      phoneOperatorUsesOfficialEndpoint({
        'baseURL': 'https://api.deepseek.com/anthropic/v1',
      }, baseEnvironmentAbsent: false),
      isTrue,
    );
    expect(
      phoneOperatorUsesOfficialEndpoint({'baseURL': 'https://other.example.invalid'}, baseEnvironmentAbsent: true),
      isFalse,
    );
    expect(phoneOperatorUsesOfficialEndpoint({'apiKeyEnv': 'OTHER_KEY'}, baseEnvironmentAbsent: true), isFalse);
    const official = ModelInfo(provider: 'deepseek-official', id: 'deepseek-flash', name: 'Flash');
    expect(officialPhoneOperatorModel(official, 'local', verified: false), isNull);
    final resolved = officialPhoneOperatorModel(official, 'local', verified: true)!;
    expect(officialPhoneOperatorModel(official, ' ', verified: true), isNull);
    expect(resolved.endpoint.toString(), 'https://api.deepseek.com/anthropic/v1/messages');
    expect(resolved.body('rules', 'screen')['thinking'], {'type': 'disabled'});
  });

  test('protocol suffixes retain configured gateway paths', () {
    expect(
      phoneOperatorEndpoint(ProviderApi.anthropicMessages, 'https://example.invalid/prefix')?.path,
      '/prefix/v1/messages',
    );
    expect(
      phoneOperatorEndpoint(ProviderApi.anthropicMessages, 'https://example.invalid/prefix/v1/')?.path,
      '/prefix/v1/messages',
    );
    expect(
      phoneOperatorEndpoint(ProviderApi.anthropicMessages, 'https://example.invalid/prefix/v1/messages')?.path,
      '/prefix/v1/messages',
    );
    expect(
      phoneOperatorEndpoint(ProviderApi.openaiCompletions, 'https://example.invalid/v1/')?.path,
      '/v1/chat/completions',
    );
    expect(phoneOperatorEndpoint(ProviderApi.openaiResponses, 'https://example.invalid/v1')?.path, '/v1/responses');
    expect(phoneOperatorEndpoint(ProviderApi.openaiResponses, 'file:///local'), isNull);
  });

  test('saved local credentials remain bound to destination, key reference and headers', () {
    expect(_resolve(null), isNull);
    expect(_resolve(_binding(endpoint: 'https://other.example.invalid/v1')), isNull);
    expect(_resolve(_binding(ref: 'OTHER_KEY')), isNull);
    expect(
      _resolve(PhoneOperatorCredentialBinding.fromJson({..._binding().toJson(), 'api': 'openai-responses'})),
      isNull,
    );
    expect(_resolve(_binding(key: 'old-key')), isNull);
    expect(_resolve(_binding(headers: {'X-Tenant': 'account-b'})), isNull);
    expect(_resolve(_binding(headers: {'x-tenant': 'account-a'})), isNotNull);
    final restored = PhoneOperatorCredentialBinding.fromJson(_binding().toJson());
    expect(_resolve(restored), isNotNull);
    expect(_binding().toJson().values, isNot(contains('local-secret')));
  });

  test('a configured off mapping and max token field reach the wire unchanged', () {
    final model = _resolve(_binding())!;
    expect(model.model, 'configured-model');
    expect(model.body('rules', 'screen')['reasoning_effort'], 'none');
    expect(model.body('rules', 'screen')['max_completion_tokens'], 2000);
    expect(model.body('rules', 'screen'), isNot(contains('max_tokens')));
  });

  test('keyless routes cannot borrow the official key or an old route credential', () {
    for (final keyRef in [null, '', ' ']) {
      final profile = ProviderProfile(
        route: 'local-route',
        api: 'openai-completions',
        baseUrl: 'https://gateway.example.invalid/v1',
        apiKeyEnv: keyRef,
        models: [_spec],
      );
      expect(
        _resolve(
          _binding(ref: keyRef ?? '', headers: {}),
          profile: profile,
        ),
        isNull,
      );
    }
  });

  test('a custom route cannot use a missing, empty or unrelated local key', () {
    for (final keys in <Map<String, String>>[
      {},
      {'local-route': ''},
      {'local-route': ' '},
      {'other-route': 'local-secret'},
    ]) {
      expect(_resolve(_binding(), key: keys[_model.provider]), isNull);
    }
  });

  test('missing configured model never falls back to a different provider', () {
    expect(
      _resolve(
        _binding(),
        model: const ModelInfo(provider: 'local-route', id: 'removed', name: 'Removed'),
      ),
      isNull,
    );
  });

  test('a bound route resolves only its own entries and uses the first matching declaration', () {
    const profile = ProviderProfile(
      route: 'local-route',
      api: 'openai-completions',
      baseUrl: 'https://gateway.example.invalid/v1',
      apiKeyEnv: 'LOCAL_MODEL_KEY',
      headers: {'X-Tenant': 'account-a'},
      models: [
        _spec,
        ProviderModelSpec(id: 'configured-model', maxTokens: 32),
      ],
    );
    final lookup = bindPhoneOperatorRoute(profile, 'local-secret', _binding(), {})!;
    expect(lookup(const ModelInfo(provider: 'other-route', id: 'configured-model', name: 'Other')), isNull);
    expect(lookup(_model)?.maxOutputTokens, 2000);
  });

  test('configured nonstandard thinking formats send their actual disabled fields', () {
    const expected = <String, Map<String, Object?>>{
      'qwen': {'enable_thinking': false},
      'qwen-chat-template': {
        'chat_template_kwargs': {'enable_thinking': false, 'preserve_thinking': true},
      },
      'zai': {
        'thinking': {'type': 'disabled'},
      },
      'deepseek': {
        'thinking': {'type': 'disabled'},
      },
      'together': {
        'reasoning': {'enabled': false},
      },
      'openrouter': {
        'reasoning': {'effort': 'none'},
      },
      'string-thinking': {'thinking': 'none'},
    };
    for (final entry in expected.entries) {
      final model = _resolve(_binding(), compat: {'thinkingFormat': entry.key})!;
      expect(model.thinkingOptions, entry.value, reason: entry.key);
      expect(model.body('rules', 'screen'), containsPair(entry.value.keys.single, entry.value.values.single));
    }
    expect(_resolve(_binding(), compat: {'thinkingFormat': 'chat-template'}), isNull);
  });

  test('effective model limits and inherited image capability reach the request', () {
    const profile = ProviderProfile(
      route: 'local-route',
      api: 'openai-completions',
      baseUrl: 'http://localhost:8080/v1',
      apiKeyEnv: 'LOCAL_MODEL_KEY',
      defaultMaxTokens: 256,
      defaultInput: ['text', 'image'],
      models: [
        ProviderModelSpec(
          id: 'configured-model',
          maxTokens: 512,
          input: [],
          extra: {
            'compat': {'supportsUsageInStreaming': true},
          },
        ),
      ],
    );
    final model = _resolve(
      _binding(endpoint: 'http://localhost:8080/v1', headers: {}),
      profile: profile,
      compat: {'maxTokensField': 'max_tokens', 'supportsUsageInStreaming': false},
    )!;
    expect(model.body('rules', 'screen')['max_tokens'], 512);
    expect(model.body('rules', 'screen'), isNot(contains('max_completion_tokens')));
    expect(model.supportsImages, isTrue);
    expect(model.body('rules', 'screen')['stream_options'], {'include_usage': true});
  });

  test('known endpoints inherit their actual thinking, token and store compatibility', () {
    PhoneOperatorModel resolve(String base, [Map<String, Object?> compat = const {}]) {
      final profile = ProviderProfile(
        route: 'local-route',
        api: 'openai-completions',
        baseUrl: base,
        apiKeyEnv: 'LOCAL_MODEL_KEY',
        models: [_spec],
      );
      return _resolve(
        _binding(endpoint: base, headers: {}),
        profile: profile,
        compat: compat,
      )!;
    }

    final deepseek = resolve('https://api.deepseek.com/v1').body('rules', 'screen');
    expect(deepseek['thinking'], {'type': 'disabled'});
    // A model override still wins over a detected endpoint default.
    expect(deepseek['max_completion_tokens'], 2000);
    expect(deepseek, isNot(contains('store')));
    final standard = resolve('https://api.openai.com/v1').body('rules', 'screen');
    expect(standard['store'], isFalse);
    expect(standard['reasoning_effort'], 'none');
    final google = resolve('https://generativelanguage.googleapis.com/v1beta/openai').body('rules', 'screen');
    expect(google, isNot(contains('store')));
    expect(resolve('http://generativelanguage.googleapis.com/v1beta/openai').body('rules', 'screen')['store'], isFalse);
    expect(
      resolve('https://generativelanguage.googleapis.com:8443/v1beta/openai').body('rules', 'screen')['store'],
      isFalse,
    );
    expect(
      resolve('https://generativelanguage.googleapis.com/v1beta/openai/proxy').body('rules', 'screen')['store'],
      isFalse,
    );
    expect(
      resolve('https://api.openai.com/v1', {'supportsStore': false}).body('rules', 'screen'),
      isNot(contains('store')),
    );
  });

  test('configured gateway routing is retained with thinking disabled', () {
    final model = _resolve(
      _binding(),
      compat: {
        'openRouterRouting': {
          'only': ['chosen-provider'],
        },
        'vercelGatewayRouting': {
          'order': ['chosen-provider'],
        },
        'supportsFinishReason': false,
        'supportsUsageInStreaming': false,
      },
    )!;
    final body = model.body('rules', 'screen');
    expect(body['provider'], {
      'only': ['chosen-provider'],
    });
    expect(body['providerOptions'], {
      'gateway': {
        'order': ['chosen-provider'],
      },
    });
    expect(body['reasoning_effort'], 'none');
    expect(model.requiresFinishReason, isFalse);
    expect(body, isNot(contains('stream_options')));
  });
}
