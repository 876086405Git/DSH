import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../companion/companion_appearance.dart';

export '../companion/companion_appearance.dart';

/// Global Riverpod state for 伙伴小屋's per-room brightness, accent, and backdrop.
final companionAppearanceProvider = NotifierProvider<CompanionAppearanceController, CompanionAppearance>(
  CompanionAppearanceController.new,
);
