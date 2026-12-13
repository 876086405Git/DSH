import 'dart:async';
import 'dart:math';

import 'package:dsh_client/dsh_client.dart' show DshClosedException;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/companion_agent_state.dart' show companionSocialRouteProvider;
import '../../state/settings_state.dart' show settingsProvider;
import '../../usage/usage_stats.dart';
import '../companion_light.dart' show CompanionHostError, CompanionHostFailure, CompanionUsage;
import '../companion_memory_worker.dart' show CompanionAuxiliaryError, CompanionMemoryTransport;
import 'social_generation.dart';
import 'social_types.dart' show SocialException, SocialFailure, VisitCancelled;

String socialLanguage() => appL10n.localeName;

SocialModel socialModel(Ref ref) {
  return ({required system, required input, required maxTokens, cancelled}) async {
    var wasCancelled = false;
    unawaited(cancelled?.then((_) {
      wasCancelled = true;
    }));
    // Her own route: a third-party model she talks with works here too, not only a DeepSeek key.
    final CompanionMemoryTransport transport;
    try {
      transport = await ref.read(companionSocialRouteProvider)();
    } on CompanionHostError catch (error) {
      throw SocialException(
        error.hostFailure == CompanionHostFailure.busy ? SocialFailure.rateLimited : SocialFailure.offline,
      );
    } on DshClosedException {
      throw const SocialException(SocialFailure.offline);
    }
    if (wasCancelled) throw const VisitCancelled();
    if (!transport.configured) throw const SocialException(SocialFailure.noModel);
    int? status;
    String? rejection;
    ({Map<String, Object?> tokens, bool partial})? pendingUsage;
    var definitelyNotSent = false;
    try {
      // A Host keeps request IDs across app launches, even when the wall clock repeats.
      final random = Random.secure();
      final requestId = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      final reply = await transport.call(
        requestId: 'social-$requestId',
        reservedModel: ref.read(settingsProvider).companionLightModel,
        // A Host's text-only round takes the memory kinds; a card or a visit is a plain followup.
        category: 'followup',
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
            // A Host settles its receipt before its error can prove no model request was sent.
            pendingUsage = (tokens: CompanionUsage.normalizedTelemetry(raw) ?? receipt.telemetry, partial: !receipt.complete);
          }
        },
      );
      // A budget stop can still finish a JSON value. Callers validate its fields.
      if (!reply.complete || (reply.terminal != 'complete' && reply.terminal != 'max_tokens')) {
        throw const SocialReplyUnavailable();
      }
      return reply.text;
    } on DshClosedException {
      // Her Host route changed mid-request (a reconnect): nothing to retry on its own.
      throw const SocialException(SocialFailure.offline);
    } on CompanionAuxiliaryError catch (error) {
      definitelyNotSent = error.notSent;
      status ??= error.httpStatus;
      if (const {'companion/auxiliary-busy', 'RATE_LIMIT'}.contains(error.code) || status == 429 || rejection != null) {
        throw const SocialException(SocialFailure.rateLimited);
      }
      if (status == 413 || error.code == 'request-limit') throw const SocialReplyUnavailable();
      throw SocialException(error.configuration ? SocialFailure.noModel : SocialFailure.offline);
    } finally {
      final usage = pendingUsage;
      if (usage != null && !definitelyNotSent && ref.mounted) {
        ref
            .read(usageStatsProvider.notifier)
            .tokenUsage(UsageTokenSource.companion, usage.tokens, partial: usage.partial);
      }
    }
  };
}
