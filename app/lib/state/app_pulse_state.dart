// How many people have DSH Go open right now, and how many came by today: the
// Ocean Pulse the companion porch shows (services/share-worker/src/ocean-pulse.ts),
// with every open app counted, not only those sitting on the porch.
//
// While the app is in front it reads the count every few minutes and, if the
// person is counted, posts the anonymous heartbeat with it (a code that changes
// every day; no IP is kept). They are counted while usage statistics are on (so
// never on HarmonyOS, which sends none) and, once they use the porch, while its
// 参与同频统计 is on and they are not diving.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../companion/social/social_models.dart';
import '../companion/social/social_pulse.dart';
import '../usage/usage_stats.dart';
import 'android_features.dart' show operatingSystemProvider;

/// The latest count, kept through a lost request or a spell in the background;
/// null until the first one arrives. The home keeps it running (ModeHome).
final appPulseProvider = StreamProvider<OceanPulse>(
  (ref) => watchSocialPulse(ref, enabled: () => true, heartbeat: () => _counted(ref)).where((p) => p != null).cast(),
);

bool _counted(Ref ref) {
  // HarmonyOS sends no usage statistics (its switch shows off): no heartbeat.
  if (ref.read(operatingSystemProvider) == 'ohos' || !ref.read(usageStatsProvider).collecting) return false;
  // The porch's own switches apply once it has been opened this run (the
  // startup link host opens it for anyone who has used it).
  if (!ref.exists(companionSocialProvider)) return true;
  final social = ref.read(companionSocialProvider);
  return social.ready && social.sharePulse && !social.hidden;
}
