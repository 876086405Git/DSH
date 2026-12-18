// Every companion window shares the phone model/tool loop. Full mode resolves
// each model round through its Host; Light retains the direct phone route, to
// what the person has her think with (AppSettings.companionMind).

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../companion/companion_agent.dart';
import '../companion/companion_mind.dart';
import '../companion/companion_memory_worker.dart';
import '../companion/companion_state.dart';
import '../usage/usage_stats.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'provider_keys.dart';
import 'settings_state.dart';

/// A mode or connection change does not create a second chat runtime. Windows
/// attach to this owner; disposing a window does not dispose the provider.
final companionAgentProvider = Provider<CompanionAgent>((ref) {
  final agent = CompanionAgent(
    ref: ref,
    memoryTransport: () => ref.read(companionAgentMemoryTransportProvider),
    host: () => ref.read(companionAgentHostProvider),
    client: () {
      if (!ref.mounted) {
        throw const DshClosedException('Companion agent closed');
      }
      return ref.read(companionLightClientProvider)();
    },
    mind: () => ref.read(settingsProvider).companionMind,
    onUsage: (usage) {
      if (!ref.mounted) return;
      final input = usage.reportedInputTokens;
      if (input != null || usage.outputTokens != null) {
        ref.read(usageStatsProvider.notifier).tokens(input ?? 0, usage.outputTokens ?? 0);
      }
    },
    onUsageSettled: (usage, {required partial}) {
      if (ref.mounted) {
        ref.read(usageStatsProvider.notifier).tokenUsage(UsageTokenSource.companion, usage, partial: partial);
      }
    },
  );
  ref.onDispose(agent.dispose);
  return agent;
});

/// Light mode keeps its existing phone transport, including the unset offline default.
/// Full-mode chat and maintenance resolve their captured Host asynchronously.
final companionAgentMemoryTransportProvider = Provider<CompanionMemoryTransport>((ref) {
  return CompanionLightMemoryTransport(
    mind: ref.watch(settingsProvider.select((settings) => settings.companionMind)),
    client: () => ref.read(companionLightClientProvider)(),
  );
});

/// The models of this phone's own engine she can ask without it, by provider:
/// the address as the engine has it, the key as this phone keeps it. A key only
/// the engine holds stays there, and while the engine is off there is no list.
final companionProviderMindsProvider = FutureProvider.autoDispose<List<CompanionMind>>((ref) async {
  final local = await ref.watch(localConnectionProvider.future);
  if (local == null) return const [];
  final (settings, keys) = await (
    local.client.providerSettings(),
    ref.watch(providerKeyVaultProvider).readAll(),
  ).wait;
  final minds = <CompanionMind>[];
  for (final profile in settings?.profiles ?? const <ProviderProfile>[]) {
    final keyRef = (profile.apiKeyEnv?.isEmpty ?? true) ? null : profile.route;
    final key = keyRef == null ? '' : keys[keyRef];
    if (key == null || !profile.handDeclared || !companionSpeaks(profile.protocol)) continue;
    minds.addAll([
      for (final model in profile.models)
        CompanionMind(
          provider: profile.route,
          service: profile.label,
          label: model.label,
          api: profile.protocol!,
          baseUrl: profile.baseUrl!,
          model: model.id,
          readsImages: model.acceptsImages(routeDefault: profile.defaultInput ?? const ['text']),
          headers: profile.headers,
          keyRef: keyRef,
          apiKey: key,
        ),
    ]);
  }
  return minds;
});

/// The porch's text-only model route (her card, her visits): her own, so whatever model she talks
/// with (a third-party one the engine serves included) works there too; the phone's own
/// route when she has no Host session. Throws CompanionHostError when there is neither.
final companionSocialRouteProvider = Provider<Future<CompanionMemoryTransport> Function()>((ref) {
  return () async =>
      await ref.read(companionAgentProvider).auxiliaryRoute() ?? ref.read(companionAgentMemoryTransportProvider);
});

typedef CompanionAgentHost = ({HostRef host, DshClient? client});

/// The existing unset preference means full with a connection, light without
/// one. A disconnected selected Host only identifies saved originals for the
/// three offline queue tools; it is not a live capability or a Host session.
/// Explicit light mode continues to offer only phone tools.
final companionAgentHostProvider = Provider<CompanionAgentHost?>((ref) {
  final mode = ref.watch(companionModeProvider);
  final connection = ref.watch(activeConnectionProvider).value;
  final host = ref.watch(activeHostProvider);
  if (mode == CompanionMode.light) return null;
  return (host: host, client: connection?.client);
});
