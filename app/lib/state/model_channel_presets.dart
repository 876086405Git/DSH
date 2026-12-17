// Well-known services a channel can start from, and what the form knows of
// protocols. A preset only fills the form: name, addresses and models stay the
// person's to change, and a saved channel is matched back to one by its
// addresses alone.

import 'package:dsh_client/dsh_client.dart';

/// Where a well-known service answers, per protocol, and what its key is to
/// pi. [models]: what Claude Code is told to ask it for (its own guide's
/// name, context tag included); the service's other agents know its models.
typedef ChannelPreset = ({
  String id,
  String name,
  Map<String, String> endpoints,
  List<String> models,
  String? piProvider,
});

const channelPresets = <ChannelPreset>[
  (
    id: 'deepseek',
    name: 'DeepSeek',
    endpoints: {'anthropic': 'https://api.deepseek.com/anthropic', 'openai': 'https://api.deepseek.com'},
    models: ['deepseek-flash[1m]'],
    piProvider: 'deepseek',
  ),
  (
    id: 'anthropic',
    name: 'Anthropic',
    endpoints: {'anthropic': 'https://api.anthropic.com'},
    models: [],
    piProvider: 'anthropic',
  ),
  (
    id: 'openai',
    name: 'OpenAI',
    endpoints: {'responses': 'https://api.openai.com/v1', 'openai': 'https://api.openai.com/v1'},
    models: [],
    piProvider: 'openai',
  ),
  (id: 'gemini', name: 'Gemini', endpoints: {'gemini': ''}, models: [], piProvider: 'google'),
  (
    id: 'openrouter',
    name: 'OpenRouter',
    endpoints: {'openai': 'https://openrouter.ai/api/v1'},
    models: [],
    piProvider: 'openrouter',
  ),
  (
    id: 'kimi',
    name: 'Kimi',
    endpoints: {'anthropic': 'https://api.moonshot.cn/anthropic', 'openai': 'https://api.moonshot.cn/v1'},
    models: ['kimi-k3[1m]'],
    piProvider: 'moonshotai-cn',
  ),
  (
    id: 'zhipu',
    name: '智谱 GLM',
    endpoints: {'anthropic': 'https://open.bigmodel.cn/api/anthropic'},
    models: ['glm-5.4[1m]'],
    piProvider: 'zai-coding-cn',
  ),
  (
    id: 'siliconflow',
    name: '硅基流动',
    endpoints: {'openai': 'https://api.siliconflow.cn/v1'},
    models: [],
    piProvider: null,
  ),
];

/// The protocols a channel can answer on, in the order the form lists them.
const channelProtocols = ['anthropic', 'openai', 'responses', 'gemini'];

String channelProtocolLabel(String protocol) => switch (protocol) {
  'anthropic' => 'Anthropic',
  'responses' => 'OpenAI Responses',
  'gemini' => 'Gemini',
  _ => 'OpenAI',
};

/// Model slots Claude Code asks for by tier, in the form's order (the Host's six).
const channelModelSlots = ['default', 'opus', 'sonnet', 'haiku', 'fast', 'subagent'];

/// How the key goes upstream; `auto` lets the Host pick per protocol.
const channelAuthHeaders = ['auto', 'bearer', 'x-api-key', 'x-goog-api-key'];

/// The preset [endpoints] were made from; null for an address of the person's own.
ChannelPreset? presetOfEndpoints(Map<String, String> endpoints) => channelPresets
    .where((preset) => preset.endpoints.length == endpoints.length)
    .where((preset) => preset.endpoints.entries.every((entry) => endpoints[entry.key] == entry.value))
    .firstOrNull;

/// The preset [channel] was made from, by its addresses; null for a custom one.
ChannelPreset? presetOf(ModelChannel channel) => presetOfEndpoints(channel.endpoints);

/// An address the channel answers on: a URL, or Gemini's empty one (Google's own).
bool _answers(String protocol, String url) => url.isNotEmpty || protocol == 'gemini';

/// Whether [target] could run on a channel as the form has it. Through the
/// Host's gateway any address serves any agent; a direct channel has to speak
/// the agent's own protocol. The Host has the last word once it is saved
/// ([ModelChannel.fits]).
bool channelCouldServe(
  ModelChannelTarget target, {
  required Map<String, String> endpoints,
  required String transport,
  required List<String> models,
  Map<String, String> modelSlots = const {},
  String? piProvider,
}) {
  if (!endpoints.entries.any((entry) => _answers(entry.key, entry.value))) return false;
  // pi holds the channel as one of its providers: through the gateway by the
  // models named (its own provider name is not used there), directly also by
  // that name.
  if (target.many) {
    final named = models.isNotEmpty || (modelSlots['default']?.isNotEmpty ?? false);
    return transport == 'gateway' ? named : piProvider != null || named;
  }
  if (transport == 'gateway' || target.nativeProtocol == 'multi') return true;
  final url = endpoints[target.nativeProtocol];
  return url != null && _answers(target.nativeProtocol, url);
}

/// Whether [target] reaches [channel] through the gateway translating its own
/// protocol into one the channel speaks.
bool channelTranslatesFor(ModelChannelTarget target, ModelChannel channel) =>
    channel.transport == 'gateway' &&
    target.nativeProtocol != 'multi' &&
    !channel.endpoints.containsKey(target.nativeProtocol);

/// The host of the first address a channel has, for its row.
String? channelHostOf(Map<String, String> endpoints) {
  for (final url in endpoints.values) {
    final host = Uri.tryParse(url)?.host;
    if (host != null && host.isNotEmpty) return host;
  }
  return null;
}
