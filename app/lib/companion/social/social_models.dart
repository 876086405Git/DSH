// 伙伴小屋的邻里（docs/design/companion-social.md）: what the room's pages
// show and ask for. The pages read [companionSocialProvider] and call its
// controller; how cards are signed, carried and stored stays behind it.
//
// Nothing here is private to the person: a [SocialCard] is what friends see,
// a [VisitPostcard] is what both homes keep.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/slim_mode_state.dart';
import 'companion_social_controller.dart';
import 'diplomatic_runner.dart';
import 'social_card_drafter.dart';
import 'social_identity.dart';
import 'social_model_transport.dart';
import 'social_pulse.dart';
import 'social_store.dart' show SocialStore;
import 'social_types.dart';

export 'social_types.dart';

final socialCardDrafterProvider = Provider<SocialCardDrafter>(
  (ref) => ModelSocialCardDrafter(socialModel(ref), socialLanguage),
);
final visitRunnerProvider = Provider<VisitRunner>((ref) => DiplomaticRunner(socialModel(ref), socialLanguage));

/// The room reads this provider and calls its notifier for social actions.
final companionSocialProvider = NotifierProvider<CompanionSocialController, CompanionSocialState>(
  () => RealCompanionSocialController(socialCardDrafterProvider, visitRunnerProvider),
);

/// Called from the startup link host. First-time users create keys only when
/// they first use the room's social feature; with her room put away
/// (精简模式) the porch waits until it is back.
Future<void> resumeExistingSocial(WidgetRef ref) async {
  try {
    await ref.read(slimModeProvider.notifier).ready;
    if (!ref.context.mounted || !ref.read(slimModeProvider).shows(SlimFeature.companion)) return;
    final storage = ref.read(socialIdentityStoreProvider);
    final identity = await storage.read(socialIdentityKey);
    // Put away while that was read: leave it be.
    if (identity != null && ref.context.mounted && ref.read(slimModeProvider).shows(SlimFeature.companion)) {
      ref.read(companionSocialProvider.notifier);
    }
  } on Exception {
    // Local startup remains available offline. Opening the room retries sync.
  }
}

// Keep the porch's mail timer running when the person changes pulse sharing.
final _porchMailProvider = Provider.autoDispose<void Function()>((ref) {
  final controller = ref.read(companionSocialProvider.notifier);
  void sync() => unawaited(controller.sync().catchError((Object _) {}));
  scheduleMicrotask(() {
    if (ref.mounted) sync();
  });
  final mail = Timer.periodic(SocialStore.pulseInterval, (_) => sync());
  ref.onDispose(mail.cancel);
  return sync;
});

/// The room's subscription also refreshes incoming mail when the room opens.
final oceanPulseProvider = StreamProvider.autoDispose<OceanPulse?>((ref) {
  ref.onResume(ref.watch(_porchMailProvider));
  final sharing = companionSocialProvider.select((s) => s.ready && s.sharePulse && !s.hidden);
  final enabled = ref.watch(sharing);
  return enabled ? watchSocialPulse(ref, enabled: () => ref.read(sharing)) : Stream.value(null);
});
