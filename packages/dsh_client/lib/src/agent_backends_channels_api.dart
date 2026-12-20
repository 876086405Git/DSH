part of 'agent_backends_api.dart';

/// Model-channel and loopback-gateway operations on [AgentChannel].
extension AgentChannelModelChannelsApi on AgentChannel {
  /// The Host's model channels, target agents, and optional loopback gateway status.
  Future<ModelChannels> modelChannels() async => ModelChannels.fromJson(await request('channels', {}));

  /// Creates a channel (no [id]; [key] required) or replaces one whole: the stored key is kept when [key] is null.
  /// Optional fields are only sent when explicitly provided, keeping older Hosts unaffected.
  Future<ModelChannel> saveModelChannel({
    String? id,
    required String name,
    required Map<String, String> endpoints,
    List<String> models = const [],
    String? key,
    String? piProvider,
    String? note,
    Map<String, String>? modelSlots,
    String? authHeader,
    Map<String, String>? headers,
    Map<String, String>? extraEnv,
    String? transport,
    List<String>? fallbackIds,
  }) async => ModelChannel.fromJson(
    asMapOrEmpty(
      await request('channel-save', {
        'channelId': ?id,
        'name': name,
        'endpoints': endpoints,
        'models': models,
        'key': ?key,
        'piProvider': ?piProvider,
        'note': ?note,
        'modelSlots': ?modelSlots,
        'authHeader': ?authHeader,
        'headers': ?headers,
        'extraEnv': ?extraEnv,
        'transport': ?transport,
        'fallbackIds': ?fallbackIds,
      }, timeout: const Duration(minutes: 2)),
    )['channel'],
  );

  /// Hands the channel to [backend], or takes it back. An agent that runs on one route switches to it; taken
  /// back, it returns to its account sign-in.
  Future<ModelChannel> useModelChannel(String id, String backend, {required bool on}) async {
    final reply = asMapOrEmpty(
      await request('channel-use', {
        'channelId': id,
        'backend': backend,
        'on': on,
      }, timeout: const Duration(minutes: 2)),
    );
    if (asMap(reply['channel']) case final channel?) {
      return ModelChannel.fromJson(channel);
    }
    return ModelChannels.fromJson(reply).channels.where((each) => each.id == id).firstOrNull ??
        ModelChannel.fromJson(reply['channel']);
  }

  /// Switches [backend] to [channelId], or back to its official OAuth sign-in when [channelId] is null.
  /// With [restartLive], live sessions of [backend] that require a restart are closed so new ones pick up the route.
  Future<ModelChannelUseResult> switchModelChannel({
    String? channelId,
    required String backend,
    bool restartLive = false,
  }) async => ModelChannelUseResult.fromJson(
    await request('channel-use', {
      'channelId': channelId,
      'backend': backend,
      'on': channelId != null,
      'restartLive': restartLive,
    }, timeout: const Duration(minutes: 2)),
  );

  /// Forgets the channel, taking it back from every agent first.
  Future<void> removeModelChannel(String id) =>
      request('channel-remove', {'channelId': id}, timeout: const Duration(minutes: 2));

  /// The models the service at [endpoints] lists, asked by the Host with [key], or with the saved channel's key
  /// when [channelId] (or legacy [id]) is given. When [endpoints] is empty for a saved channel, `endpoints` is
  /// omitted so the Host queries the channel's stored endpoints. Throws `agent-backends/models-unavailable` when
  /// none are listed.
  Future<List<String>> listChannelModels(
    Map<String, String> endpoints, {
    String? key,
    String? id,
    String? channelId,
    String? authHeader,
    Map<String, String>? headers,
  }) async {
    final resolvedId = channelId ?? id;
    final omitEndpoints = resolvedId != null && resolvedId.isNotEmpty && endpoints.isEmpty;
    return [
      ...?asList(
        asMapOrEmpty(
          await request('channel-models', {
            'channelId': ?resolvedId,
            if (!omitEndpoints) 'endpoints': endpoints,
            'key': ?key,
            'authHeader': ?authHeader,
            'headers': ?headers,
          }, timeout: const Duration(seconds: 40)),
        )['models'],
      )?.whereType<String>(),
    ];
  }

  /// Records the DSH engine route the App also gave the channel to (null: none any more).
  Future<ModelChannel> noteModelChannelDsh(String id, String? route) async =>
      ModelChannel.fromJson(asMapOrEmpty(await request('channel-dsh', {'channelId': id, 'route': route}))['channel']);

  /// Probes reachability and latency for a saved [channelId] or unsaved endpoint draft.
  /// [probe] is `auto`, `models` or `chat`.
  Future<ModelChannelTestResult> testModelChannel({
    String? channelId,
    String? protocol,
    String? baseUrl,
    String? key,
    String? model,
    String? authHeader,
    Map<String, String>? headers,
    String probe = 'auto',
  }) async => ModelChannelTestResult.fromJson(
    await request('channel-test', {
      'channelId': ?channelId,
      'protocol': ?protocol,
      'baseUrl': ?baseUrl,
      'key': ?key,
      'model': ?model,
      'authHeader': ?authHeader,
      'headers': ?headers,
      'probe': probe,
    }, timeout: const Duration(seconds: 40)),
  );

  /// Current runtime status and per-backend route stats of the Host's loopback gateway.
  Future<AgentGatewayStatus> gatewayStatus() async =>
      AgentGatewayStatus.fromJson(await request('gateway-status', {}));
}
