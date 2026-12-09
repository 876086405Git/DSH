// 酒馆 on DeepSeek's own channel with no key there, while the app already talks to a third-party
// model: that provider (自定义渠道) becomes a tavern channel, key and all — the same copy 添加渠道 ›
// 从 App 复制 makes — and the tavern uses it. Nobody has to set a model up twice, and nobody is
// told a DeepSeek key is the only way in.

import 'package:flutter/foundation.dart' show mapEquals;

import '../state/providers_state.dart';
import 'tavern_channels.dart';
import 'tavern_settings.dart';

/// What the tavern can take from the on-device engine's [providers]: an OpenAI-compatible one with
/// a model, whose key the phone keeps in [keys] (by provider id) — or, failing that, one that
/// needs no key. Null when none can serve it.
({TavernChannel channel, String key})? tavernChannelFromApp(
  List<CustomProvider> providers,
  Map<String, String> keys, {
  required String id,
}) {
  ({TavernChannel channel, String key})? keyless;
  for (final p in providers) {
    if (p.api != ProviderApi.openaiCompletions || p.models.isEmpty) continue;
    final baseUrl = p.baseUrl.trim();
    if (baseUrl.isEmpty || tavernBaseUrlProblem(baseUrl) != null) continue;
    final key = keys[p.id]?.trim() ?? '';
    final needsKey = p.apiKeyEnv?.isNotEmpty ?? false;
    // A key only the engine holds can't go out from the tavern.
    if (key.isEmpty && needsKey) continue;
    final found = (
      channel: TavernChannel(
        id: id,
        name: p.displayName.trim().isEmpty ? p.host : p.displayName.trim(),
        baseUrl: baseUrl,
        model: p.models.first.id,
        headers: p.headers,
      ),
      key: key,
    );
    if (key.isNotEmpty) return found;
    keyless ??= found;
  }
  return keyless;
}

/// Puts the tavern on an app provider's channel: a copy made before (same endpoint, model,
/// headers and key, by [storedKey]) is picked again; otherwise a copy is added with the phone's
/// key, leaving any other channel's credentials as they are. The channel's name, or null when
/// there was nothing to take.
Future<String?> adoptTavernAppChannel(
  TavernSettingsController controller,
  TavernSettings settings,
  List<CustomProvider> providers,
  Map<String, String> keys, {
  required Future<String?> Function(String channelId) storedKey,
}) async {
  final found = tavernChannelFromApp(providers, keys, id: 'c${DateTime.now().microsecondsSinceEpoch}');
  if (found == null) return null;
  final (:channel, :key) = found;
  for (final c in settings.channels) {
    if (c.baseUrl != channel.baseUrl || c.model != channel.model || !mapEquals(c.headers, channel.headers)) continue;
    if (((await storedKey(c.id))?.trim() ?? '') != key) continue;
    await controller.setChannel(c.id);
    return c.name;
  }
  await controller.saveChannel(channel, key: key);
  await controller.setChannel(channel.id);
  return channel.name;
}
