import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:dsh_client/dsh_client.dart';

import 'phone_operator_model.dart';

PhoneOperatorModel? officialPhoneOperatorModel(ModelInfo model, String key, {required bool verified}) {
  if (!verified || key.trim().isEmpty || model.provider != 'deepseek-official') return null;
  final level = _requiredThinking(model);
  return PhoneOperatorModel(
    endpoint: Uri.parse('https://api.deepseek.com/anthropic/v1/messages'),
    thinkingOptions: level == null
        ? const {}
        : {
            'thinking': {'type': 'enabled'},
            'output_config': {'effort': level},
          },
    protocol: ProviderApi.anthropicMessages,
    model: model.id,
    apiKey: key.trim(),
    supportsImages: model.id == 'deepseek-flash',
  );
}

bool keyedPhoneOperatorRoute(ProviderProfile profile) =>
    profile.handDeclared && (profile.apiKeyEnv?.trim().isNotEmpty ?? false);

/// Verify this local credential once per route. Each lookup takes an entry from the actual host catalog.
typedef PhoneOperatorModelLookup = PhoneOperatorModel? Function(ModelInfo model);

PhoneOperatorModelLookup? bindPhoneOperatorRoute(
  ProviderProfile profile,
  String? key,
  PhoneOperatorCredentialBinding? binding,
  Map<String, Object?> providerCompat,
) {
  if (key == null || key.trim().isEmpty || !keyedPhoneOperatorRoute(profile)) return null;
  final endpoint = binding?.endpointFor(profile, key);
  if (endpoint == null) return null;
  final protocol = profile.protocol!;
  final compat = {..._knownCompatibility(endpoint), ...providerCompat};
  // First declared model wins, as in the engine settings lookup.
  final declaredById = {for (final item in profile.models.reversed) item.id: item};
  return (model) {
    final declared = declaredById[model.id];
    if (model.provider != profile.route || declared == null) return null;
    final modelCompat = declared.extra['compat'];
    final options = modelCompat is Map<String, Object?> ? {...compat, ...modelCompat} : compat;
    final ceiling = declared.maxTokens ?? profile.defaultMaxTokens ?? piAiDefaultMaxTokens;
    if (ceiling <= 0) return null;
    final level = _requiredThinking(model);
    final adaptive = model.minimumReasoning?.adaptive ?? options['forceAdaptiveThinking'];
    final settings = level == null || protocol == ProviderApi.anthropicMessages && adaptive is! bool
        ? (fields: _thinkingOff(protocol, endpoint, declared, options), limit: math.min(2000, ceiling))
        : _enabledThinking(
            protocol,
            declared,
            options,
            level,
            math.min(ceiling, model.minimumReasoning?.maxTokens ?? ceiling),
            model.minimumReasoning?.effort,
            adaptive == true,
          );
    final thinking = settings.fields;
    if (thinking == null) return null;
    final maxTokensField = options['maxTokensField'];
    final openRouterRouting = options['openRouterRouting'];
    final gateway = options['vercelGatewayRouting'];
    final completionsOptions = <String, Object?>{
      if (openRouterRouting is Map<String, Object?>) 'provider': openRouterRouting,
      if (gateway is Map && (gateway['only'] != null || gateway['order'] != null))
        'providerOptions': {
          'gateway': {'only': ?gateway['only'], 'order': ?gateway['order']},
        },
    };
    return PhoneOperatorModel(
      endpoint: endpoint,
      protocol: protocol,
      model: model.id,
      apiKey: key,
      headers: profile.headers,
      thinkingOptions: thinking,
      maxTokensField: maxTokensField == 'max_tokens' ? 'max_tokens' : 'max_completion_tokens',
      maxOutputTokens: settings.limit,
      supportsStore: options['supportsStore'] != false,
      supportsUsageInStreaming: options['supportsUsageInStreaming'] != false,
      requiresFinishReason: options['supportsFinishReason'] != false,
      completionsOptions: completionsOptions,
      supportsImages: declared.acceptsImages(routeDefault: profile.defaultInput ?? const ['text']),
    );
  };
}

// Match known endpoint defaults of the locked pi-ai adapter; explicit route
// and model compatibility settings always take precedence.
Map<String, Object?> _knownCompatibility(Uri endpoint) {
  final host = endpoint.host.toLowerCase();
  return switch (host) {
    'api.deepseek.com' => {'thinkingFormat': 'deepseek', 'maxTokensField': 'max_tokens', 'supportsStore': false},
    'api.z.ai' || 'open.bigmodel.cn' => {
      'thinkingFormat': 'zai',
      'maxTokensField': 'max_tokens',
      'supportsReasoningEffort': false,
      'supportsStore': false,
    },
    'api.together.ai' || 'api.together.xyz' => {
      'thinkingFormat': 'together',
      'maxTokensField': 'max_tokens',
      'supportsReasoningEffort': false,
      'supportsStore': false,
    },
    'openrouter.ai' => {'thinkingFormat': 'openrouter'},
    'api.moonshot.ai' || 'api.moonshot.cn' || 'integrate.api.nvidia.com' || 'gateway.ai.cloudflare.com' => {
      'maxTokensField': 'max_tokens',
      'supportsReasoningEffort': false,
      'supportsStore': false,
    },
    'api.ant-ling.com' => {'thinkingFormat': 'ant-ling', 'maxTokensField': 'max_tokens', 'supportsStore': false},
    'chutes.ai' || 'api.chutes.ai' => {'maxTokensField': 'max_tokens', 'supportsStore': false},
    'api.x.ai' => {'supportsReasoningEffort': false, 'supportsStore': false},
    'api.cloudflare.com' || 'api.cerebras.ai' => {'supportsStore': false},
    'generativelanguage.googleapis.com'
        when endpoint.scheme == 'https' && endpoint.port == 443 && endpoint.path == '/v1beta/openai/chat/completions' =>
      {'supportsStore': false},
    'api.mistral.ai'
        when endpoint.scheme == 'https' && endpoint.port == 443 && endpoint.path == '/v1/chat/completions' =>
      {'supportsStore': false},
    _ => const {},
  };
}

// A missing catalog declaration leaves the existing route behavior intact.
String? _requiredThinking(ModelInfo model) {
  final offered = model.efforts.map((effort) => effort.id).toSet();
  if (offered.isEmpty || offered.contains('off')) return null;
  return piAiThinkingLevels.where(offered.contains).firstOrNull;
}

({Map<String, Object?>? fields, int limit}) _enabledThinking(
  ProviderApi api,
  ProviderModelSpec spec,
  Map<String, Object?> compat,
  String level,
  int ceiling,
  String? materializedEffort,
  bool adaptive,
) {
  final limit = math.min(2000, ceiling);
  final mapped = materializedEffort ?? spec.reasoningEfforts?[level];
  final effort = mapped ?? level;
  if (api == ProviderApi.anthropicMessages) {
    if (adaptive) {
      return (
        fields: {
          'thinking': {'type': 'adaptive'},
          'output_config': {'effort': mapped ?? (level == 'minimal' ? 'low' : level)},
        },
        limit: limit,
      );
    }
    // Extended thinking shares the output ceiling with the answer and needs at least 1024 budget tokens.
    if (ceiling <= 1024) return (fields: null, limit: limit);
    final budget = switch (level) {
      'minimal' => 1024,
      'low' => 2048,
      'medium' => 8192,
      _ => 16384,
    };
    final total = math.min(2000 + budget, ceiling);
    final available = math.max(1024, math.min(budget, total - 1024));
    return (
      fields: {
        'thinking': {'type': 'enabled', 'budget_tokens': available},
      },
      limit: total,
    );
  }
  if (api == ProviderApi.openaiResponses) {
    return (
      fields: {
        'reasoning': {'effort': effort},
      },
      limit: limit,
    );
  }
  final supportsEffort = compat['supportsReasoningEffort'] != false;
  final extra = <String, Object?>{if (supportsEffort) 'reasoning_effort': effort};
  final fields = switch (compat['thinkingFormat'] ?? 'openai') {
    'openai' => supportsEffort ? extra : null,
    'deepseek' => {
      'thinking': {'type': 'enabled'},
      ...extra,
    },
    'zai' => {
      'thinking': {'type': 'enabled', 'clear_thinking': false},
      ...extra,
    },
    'qwen' => {'enable_thinking': true, ...extra},
    'qwen-chat-template' => {
      'chat_template_kwargs': {'enable_thinking': true, 'preserve_thinking': true},
    },
    'together' => {
      'reasoning': {'enabled': true},
      ...extra,
    },
    'openrouter' || 'ant-ling' => {
      'reasoning': {'effort': effort},
    },
    'string-thinking' => {'thinking': effort},
    _ => null,
  };
  return (fields: fields, limit: limit);
}

Map<String, Object?>? _thinkingOff(
  ProviderApi api,
  Uri endpoint,
  ProviderModelSpec model,
  Map<String, Object?> compat,
) {
  if (api == ProviderApi.openaiCompletions &&
      const {
        'https://api.deepseek.com/chat/completions',
        'https://api.deepseek.com/v1/chat/completions',
      }.contains(endpoint.toString())) {
    // Thinking is on by default on the official API, including when the profile omits a thinking map.
    return const {
      'thinking': {'type': 'disabled'},
    };
  }
  if (api == ProviderApi.anthropicMessages || !model.thinks) return const {};
  final efforts = model.reasoningEfforts!;
  final off = efforts['off'];
  if (api == ProviderApi.openaiResponses) {
    return efforts.containsKey('off')
        ? {
            if (off != null) 'reasoning': {'effort': off},
          }
        : null;
  }
  // These are the configured wire formats of the locked pi-ai adapter. More
  // complex chat-template mappings remain unavailable instead of enabling thought.
  return switch (compat['thinkingFormat'] ?? 'openai') {
    'qwen' => {'enable_thinking': false},
    'qwen-chat-template' => {
      'chat_template_kwargs': {'enable_thinking': false, 'preserve_thinking': true},
    },
    'zai' => {
      'thinking': {'type': 'disabled'},
    },
    'deepseek' => {
      if (!efforts.containsKey('off') || off != null) 'thinking': {'type': 'disabled'},
    },
    'together' => {
      'reasoning': {'enabled': false},
    },
    'openrouter' => {
      if (!efforts.containsKey('off') || off != null) 'reasoning': {'effort': off ?? 'none'},
    },
    'string-thinking' => {if (!efforts.containsKey('off') || off != null) 'thinking': off ?? 'none'},
    'openai' when efforts.containsKey('off') && (off == null || compat['supportsReasoningEffort'] != false) => {
      'reasoning_effort': ?off,
    },
    _ => null,
  };
}

/// An official route name can still point at a configured gateway. A missing
/// baseURL also inherits DEEPSEEK_BASE_URL, so its absence must be read back.
bool phoneOperatorUsesOfficialEndpoint(Map<String, Object?> settings, {required bool baseEnvironmentAbsent}) {
  final keyRef = settings['apiKeyEnv'];
  if (keyRef != null && keyRef != 'DEEPSEEK_API_KEY') return false;
  final base = settings['baseURL'];
  if (base == null) return baseEnvironmentAbsent;
  return base is String &&
      const {
        'https://api.deepseek.com/anthropic',
        'https://api.deepseek.com/anthropic/',
        'https://api.deepseek.com/anthropic/v1',
        'https://api.deepseek.com/anthropic/v1/',
      }.contains(base);
}

Uri? phoneOperatorEndpoint(ProviderApi api, String baseUrl) {
  final base = Uri.tryParse(baseUrl);
  if (base == null || !const {'http', 'https'}.contains(base.scheme) || base.host.isEmpty) return null;
  final suffix = switch (api) {
    ProviderApi.anthropicMessages => '/v1/messages',
    ProviderApi.openaiCompletions => '/chat/completions',
    ProviderApi.openaiResponses => '/responses',
  };
  var path = base.path.replaceFirst(RegExp(r'/+$'), '');
  if (!path.endsWith(suffix)) {
    path += api == ProviderApi.anthropicMessages && path.endsWith('/v1') ? '/messages' : suffix;
  }
  return base.replace(path: path);
}

/// The old key vault is route-only. Record the destination when a key is
/// actually saved on this phone, so a later host edit cannot redirect it.
final class PhoneOperatorCredentialBinding {
  const PhoneOperatorCredentialBinding(this.endpoint, this.api, this.keyRef, this.digest, this.headersDigest);
  final String endpoint;
  final String api;
  final String keyRef;
  final String digest;
  final String headersDigest;

  static PhoneOperatorCredentialBinding? fromJson(Object? json) {
    if (json is! Map || !['endpoint', 'api', 'keyRef', 'digest', 'headersDigest'].every((key) => json[key] is String)) {
      return null;
    }
    return PhoneOperatorCredentialBinding(
      json['endpoint'] as String,
      json['api'] as String,
      json['keyRef'] as String,
      json['digest'] as String,
      json['headersDigest'] as String,
    );
  }

  static PhoneOperatorCredentialBinding? saved({
    required ProviderApi api,
    required String baseUrl,
    required String keyRef,
    required String key,
    Map<String, String> headers = const {},
  }) {
    final endpoint = phoneOperatorEndpoint(api, baseUrl);
    if (endpoint == null) return null;
    return PhoneOperatorCredentialBinding(
      endpoint.toString(),
      api.wire,
      keyRef,
      sha256.convert(utf8.encode(key)).toString(),
      _headersDigest(headers),
    );
  }

  Uri? endpointFor(ProviderProfile profile, String key) {
    final protocol = profile.protocol;
    if (protocol == null || api != profile.api || keyRef != profile.apiKeyEnv) return null;
    final destination = phoneOperatorEndpoint(protocol, profile.baseUrl ?? '');
    return destination?.toString() == endpoint &&
            headersDigest == _headersDigest(profile.headers) &&
            digest == sha256.convert(utf8.encode(key)).toString()
        ? destination
        : null;
  }

  static String _headersDigest(Map<String, String> headers) {
    final normalized = {for (final entry in headers.entries) entry.key.toLowerCase(): entry.value};
    final keys = normalized.keys.toList()..sort();
    return sha256.convert(utf8.encode(jsonEncode({for (final key in keys) key: normalized[key]}))).toString();
  }

  Map<String, String> toJson() => {
    'endpoint': endpoint,
    'api': api,
    'keyRef': keyRef,
    'digest': digest,
    'headersDigest': headersDigest,
  };
}
