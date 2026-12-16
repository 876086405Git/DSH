// Model channels: an API key entered once on the Host and handed to whichever
// agents can use it. The Host keeps them and writes each agent's own store;
// the DSH engine's routes are the App's to write, so giving a channel to DSH
// happens here, while the key is still in hand.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart';
import 'providers_state.dart';

/// The active Host's channels and the agents they can go to; null without a
/// connection, or from a Host that predates channels.
final modelChannelsProvider = FutureProvider.autoDispose<ModelChannels?>((ref) async {
  final connection = ref.watch(activeConnectionProvider.select((connection) => connection.value));
  if (connection == null) return null;
  final channel = connection.client.openAgentChannel();
  try {
    return await channel.modelChannels();
  } on DshRemoteException catch (error) {
    if (error.code == 'agent-backends/unknown-op') return null;
    rethrow;
  } finally {
    unawaited(channel.dispose());
  }
}, retry: (_, _) => null);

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
    id: 'openrouter',
    name: 'OpenRouter',
    endpoints: {'openai': 'https://openrouter.ai/api/v1'},
    models: [],
    piProvider: 'openrouter',
  ),
];

/// The protocols a channel can answer on, in the order the form lists them.
const channelProtocols = ['openai', 'anthropic', 'responses', 'gemini'];

String channelProtocolLabel(String protocol) => switch (protocol) {
  'anthropic' => 'Anthropic',
  'responses' => 'OpenAI Responses',
  'gemini' => 'Gemini',
  _ => 'OpenAI',
};

/// The preset [channel] was made from, by its addresses; null for a custom one.
ChannelPreset? presetOf(ModelChannel channel) => channelPresets
    .where((preset) => preset.endpoints.entries.every((entry) => channel.endpoints[entry.key] == entry.value))
    .where((preset) => preset.endpoints.length == channel.endpoints.length)
    .firstOrNull;

/// The DSH engine speaks these; the first one a channel has is the route's.
ProviderApi? dshApiOf(Map<String, String> endpoints) => switch (endpoints) {
  {'openai': final url} when url.isNotEmpty => ProviderApi.openaiCompletions,
  {'anthropic': final url} when url.isNotEmpty => ProviderApi.anthropicMessages,
  {'responses': final url} when url.isNotEmpty => ProviderApi.openaiResponses,
  _ => null,
};

String _dshProtocol(ProviderApi api) => switch (api) {
  ProviderApi.openaiCompletions => 'openai',
  ProviderApi.anthropicMessages => 'anthropic',
  ProviderApi.openaiResponses => 'responses',
};

/// Whether DSH can be given the channel as a route of its own: an address of
/// the person's own, whose models they named. A known service goes into DSH
/// on its own channels page, which asks the service for its models.
bool channelFitsDsh(Map<String, String> endpoints, List<String> models, {ChannelPreset? preset}) =>
    preset == null && dshApiOf(endpoints) != null && models.isNotEmpty;

/// What the App does to channels on the active Host. Each call opens its own
/// agent channel; the listing is read again afterwards.
class ModelChannelActions {
  ModelChannelActions(this._ref);

  final Ref _ref;

  Future<T> _host<T>(Future<T> Function(AgentChannel channel) run) async {
    final connection = _ref.read(activeConnectionProvider).value;
    if (connection == null) throw const DshTransportException('not connected');
    final channel = connection.client.openAgentChannel();
    try {
      return await run(channel);
    } finally {
      unawaited(channel.dispose());
      _ref.invalidate(modelChannelsProvider);
    }
  }

  Future<ModelChannel> save({
    String? id,
    required String name,
    required Map<String, String> endpoints,
    required List<String> models,
    String? key,
    String? piProvider,
  }) => _host(
    (channel) => channel.saveModelChannel(
      id: id,
      name: name,
      endpoints: endpoints,
      models: models,
      key: key,
      piProvider: piProvider,
    ),
  );

  /// The models the service lists; the Host asks, with [key] or the saved channel's.
  Future<List<String>> models(Map<String, String> endpoints, {String? key, String? id}) async {
    final connection = _ref.read(activeConnectionProvider).value;
    if (connection == null) throw const DshTransportException('not connected');
    final channel = connection.client.openAgentChannel();
    try {
      return await channel.listChannelModels(endpoints, key: key, id: id);
    } finally {
      unawaited(channel.dispose());
    }
  }

  Future<ModelChannel> use(String id, String backend, {required bool on}) =>
      _host((channel) => channel.useModelChannel(id, backend, on: on));

  Future<void> remove(ModelChannel channel) async {
    if (channel.dsh != null) await _dropDshRoute(channel.dsh!);
    await _host((host) => host.removeModelChannel(channel.id));
  }

  /// Gives [channel] to DSH as a route of its own, with [key] (the engine
  /// keeps its keys itself, so it has to be typed for this), or updates the
  /// route it already has.
  Future<ModelChannel> giveToDsh(ModelChannel channel, String key) async {
    final api = dshApiOf(channel.endpoints)!;
    final actions = _ref.read(providerActionsProvider);
    final existing = _dshRoute(channel.dsh);
    final route = await actions.save(
      ProviderDraft(
        name: channel.name,
        api: api,
        baseUrl: normalizeBaseUrl(channel.endpoints[_dshProtocol(api)]!, api),
        apiKey: key,
        // Claude Code's context tag (「[1m]」) is not part of the model's name.
        models: [
          for (final model in channel.models) ProviderModelSpec(id: model.replaceFirst(RegExp(r'\[[^\]]*\]$'), '')),
        ],
      ),
      existing: existing,
    );
    return _host((host) => host.noteModelChannelDsh(channel.id, route));
  }

  Future<ModelChannel> takeFromDsh(ModelChannel channel) async {
    if (channel.dsh != null) await _dropDshRoute(channel.dsh!);
    return _host((host) => host.noteModelChannelDsh(channel.id, null));
  }

  CustomProvider? _dshRoute(String? id) =>
      id == null ? null : _ref.read(customProvidersProvider).value?.providers.where((p) => p.id == id).firstOrNull;

  Future<void> _dropDshRoute(String id) async {
    final route = _dshRoute(id);
    if (route != null) await _ref.read(providerActionsProvider).delete(route);
  }
}

final modelChannelActionsProvider = Provider<ModelChannelActions>(ModelChannelActions.new);
