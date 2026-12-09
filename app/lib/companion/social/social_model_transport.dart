import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/companion_agent_state.dart' show companionAgentMemoryTransportProvider;
import '../../state/settings_state.dart' show settingsProvider;
import '../../usage/usage_stats.dart';
import '../companion_light.dart' show CompanionUsage;
import '../companion_memory_worker.dart' show CompanionAuxiliaryError;
import 'social_generation.dart';
import 'social_types.dart' show SocialException, SocialFailure;

String socialLanguage() => appL10n.localeName;

SocialModel socialModel(Ref ref) {
  return ({required system, required input, required maxTokens, cancelled}) async {
    final transport = ref.read(companionAgentMemoryTransportProvider);
    if (!transport.configured) throw const SocialException(SocialFailure.noModel);
    int? status;
    String? rejection;
    try {
      final reply = await transport.call(
        requestId: 'social-${_request++}',
        reservedModel: ref.read(settingsProvider).companionLightModel,
        category: 'companion_social',
        system: system,
        input: input,
        maxTokens: maxTokens,
        cancelled: cancelled ?? Completer<void>().future,
        onDispatchUncertain: () {},
        onSent: () {},
        onUsage: (raw) {
          final receipt = CompanionUsage.fromReceipt(raw);
          status = receipt.httpStatus;
          rejection = receipt.initialProviderRejection;
          if (ref.mounted) {
            ref
                .read(usageStatsProvider.notifier)
                .tokenUsage(UsageTokenSource.companion, receipt.telemetry, partial: !receipt.complete);
          }
        },
      );
      // A budget stop can still finish a JSON value. Callers validate its fields.
      if (!reply.complete || (reply.terminal != 'complete' && reply.terminal != 'max_tokens')) {
        throw const SocialReplyUnavailable();
      }
      return reply.text;
    } on CompanionAuxiliaryError catch (error) {
      if (status == 429 || rejection != null) throw const SocialException(SocialFailure.rateLimited);
      if (status == 413) throw const SocialReplyUnavailable();
      throw SocialException(error.configuration ? SocialFailure.noModel : SocialFailure.offline);
    }
  };
}

int _request = 0;
